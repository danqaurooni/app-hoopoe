import AppKit
import SwiftUI

/// One search-and-act sheet for conversations, commands, sources, what a conversation carries, and collections.
/// ↑↓ move, ↵ acts, ⇧↑↓ or ⌘-click select several, ⌘K shows what can be done, Esc clears the selection or closes.
/// In a membership list (sources of a context) the boxes show what is in it: Space checks or unchecks, ⌫ unchecks.
struct PaletteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let kind: PaletteKind

    @Local private var query = ""
    @Local private var items: [PalItem] = []
    @Local private var index = 0
    @Local private var picked: [String: PalItem] = [:]   // by selKey
    @Local private var searching: Task<Void, Never>? = nil
    @Local private var spec: PalSpec? = nil
    @Local private var keyboardMode = false   // after ↑↓: Space checks, and hovering doesn't move the highlight
    @Local private var lastMouse: CGPoint? = nil
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(spec?.placeholder ?? "", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { runPrimary() }
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        move(press.key == .downArrow ? 1 : -1, extend: press.modifiers.contains(.shift))
                        return .handled
                    }
                    .onKeyPress(.space) {
                        guard keyboardMode, items.indices.contains(index), selectable(items[index]) else { return .ignored }
                        if membership { flip(targets) } else { toggle(items[index]) }
                        return .handled
                    }
                    // ⌫ unchecks (removes) — from the list, or with ⌘ from anywhere; in the search text it still deletes text.
                    .onKeyPress(keys: [.delete]) { press in
                        guard membership, keyboardMode || query.isEmpty || press.modifiers.contains(.command), !targets.isEmpty else { return .ignored }
                        setChecked(targets, false); return .handled
                    }
                    .onKeyPress(KeyEquivalent("k"), phases: .down) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        showActionMenu(); return .handled
                    }
                    .onKeyPress(.escape) {
                        if !picked.isEmpty { picked = [:]; return .handled }
                        dismiss(); return .handled
                    }
                if let scope = spec?.scope, !scope.isEmpty { Text(scope).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                            if i == 0 || items[i - 1].section != it.section {
                                Text(it.section).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 10).padding(.top, i == 0 ? 4 : 10).padding(.bottom, 3)
                            }
                            PalRow(item: it, on: i == index, picked: picked[it.selKey] != nil, selectable: selectable(it), membership: membership,
                                   flip: { setChecked([it], !it.checked) })
                                .id(it.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    // A second click of a double-click opens; a single click checks.
                                    if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { index = i; perform(it.actions.first) } else { click(i) }
                                }
                                .onHover { inside in if inside && !keyboardMode { index = i } }
                                .contextMenu {
                                    ForEach(contextActions(it)) { a in Button(a.label) { perform(a) } }
                                }
                        }
                        if items.isEmpty {
                            Text(spec?.empty(query) ?? "").foregroundStyle(.secondary).padding(20).frame(maxWidth: .infinity)
                        }
                    }
                    .padding(6)
                }
                .frame(height: 400)
                .onContinuousHover { phase in
                    // Only a real mouse movement hands the highlight back to the mouse (not rows scrolling under it).
                    if case .active(let p) = phase {
                        if let last = lastMouse, hypot(p.x - last.x, p.y - last.y) > 2 { keyboardMode = false }
                        lastMouse = p
                    }
                }
                .onChange(of: index) { _, i in if keyboardMode, items.indices.contains(i) { proxy.scrollTo(items[i].id) } }
            }
            Divider()
            HStack {
                Text(hint).foregroundStyle(.secondary)
                Spacer()
                if let a = actions.first { Text("\(a.label)  ↵") }
            }
            .font(.caption)
            .padding(.horizontal, 12).padding(.vertical, 7)
        }
        .frame(width: 660)
        .onAppear {
            spec = model.paletteSpec(kind)
            if !model.pendingQuery.isEmpty { query = model.pendingQuery; model.pendingQuery = "" }
            focused = true
            refresh(debounce: false)
        }
        .onChange(of: query) { keyboardMode = false; refresh(debounce: true) }
    }

    private func selectable(_ it: PalItem) -> Bool { (spec?.many != nil || membership) && !it.selKey.isEmpty }
    private var membership: Bool { spec?.setChecked != nil }

    /// The selected items, or the highlighted one when nothing is selected.
    private var targets: [PalItem] {
        if !picked.isEmpty { return Array(picked.values) }
        return items.indices.contains(index) && !items[index].selKey.isEmpty ? [items[index]] : []
    }

    private var hint: String {
        if membership {
            return (picked.isEmpty ? "" : "\(picked.count) selected · ") + "Space checks or unchecks · ⌫ removes · ↵ opens · ⌘K more"
        }
        if !picked.isEmpty { return "\(picked.count) selected · Esc clears · ⌘K more" }
        return spec?.many != nil ? "Click or Space checks · ⌘-click keeps others · ⇧↑↓ extends · ⌘K more" : "⌘K more"
    }

    /// What ↵ does. In a membership list: the highlighted item's first action (open it), never adding or removing.
    /// Elsewhere: act on the checked items when there are any, else on the highlighted one.
    private var actions: [PalAction] {
        if membership { return items.indices.contains(index) ? items[index].actions : [] }
        if !picked.isEmpty, let many = spec?.many { return many(Array(picked.values)) }
        return items.indices.contains(index) ? items[index].actions : []
    }

    private func setChecked(_ list: [PalItem], _ on: Bool) {
        guard let set = spec?.setChecked else { return }
        let change = list.filter { $0.checked != on }
        guard !change.isEmpty else { return }
        Task { await set(change, on); spec = model.paletteSpec(kind); refresh(debounce: false); focused = true }
    }
    /// Space: if every target is checked, uncheck them all; otherwise check them all.
    private func flip(_ list: [PalItem]) { setChecked(list, !list.allSatisfy(\.checked)) }

    /// ⌘K: what can be done with the selection, as a menu (↑↓ and ↵ work in it).
    private func showActionMenu() {
        let acts = targets.count > 1 ? (spec?.many?(targets) ?? []) : (targets.first ?? (items.indices.contains(index) ? items[index] : nil))?.actions ?? []
        ActionMenu.show(acts) { perform($0) }
    }
    private func contextActions(_ it: PalItem) -> [PalAction] {
        if picked[it.selKey] != nil, picked.count > 1, let many = spec?.many { return many(Array(picked.values)) }
        return it.actions
    }

    private func refresh(debounce: Bool) {
        searching?.cancel()
        let q = query
        searching = Task {
            if debounce { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled, let spec else { return }
            let result = await spec.search(q)
            guard !Task.isCancelled else { return }
            items = result
            index = min(index, max(0, result.count - 1))
            // Keep the selection, with fresh copies, for the items still listed; ones no longer listed drop out of it.
            var fresh: [String: PalItem] = [:]
            for k in picked.keys { if let it = result.first(where: { $0.selKey == k }) { fresh[k] = it } }
            picked = fresh
        }
    }

    private func move(_ d: Int, extend: Bool) {
        guard !items.isEmpty else { return }
        keyboardMode = true
        if extend, selectable(items[index]) { picked[items[index].selKey] = items[index] }
        index = max(0, min(items.count - 1, index + d))   // stops at the ends; no wrapping
        if extend, selectable(items[index]) { picked[items[index].selKey] = items[index] }
    }

    private func toggle(_ it: PalItem) {
        if picked[it.selKey] == nil { picked[it.selKey] = it } else { picked[it.selKey] = nil }
    }

    /// Finder-style: click checks only this one; ⌘-click adds or removes it, keeping the others.
    private func click(_ i: Int) {
        index = i
        let it = items[i]
        guard selectable(it) else { perform(it.actions.first); return }
        if membership && NSEvent.modifierFlags.contains(.shift), let anchor = items.firstIndex(where: { picked[$0.selKey] != nil }) {
            for j in min(anchor, i)...max(anchor, i) where selectable(items[j]) { picked[items[j].selKey] = items[j] }
            return
        }
        if NSEvent.modifierFlags.contains(.command) { toggle(it); return }
        if picked.count == 1, picked[it.selKey] != nil { picked = [:] } else { picked = [it.selKey: it] }
    }

    private func runPrimary() { perform(actions.first) }

    private func perform(_ a: PalAction?) {
        guard let a else { return }
        Task {
            switch await a.run() {
            case .keep: picked = [:]; spec = model.paletteSpec(kind); refresh(debounce: false); focused = true
            case .close: dismiss()
            case .handled: break
            }
        }
    }
}

struct PalRow: View {
    @Environment(AppModel.self) private var model
    let item: PalItem
    let on: Bool
    let picked: Bool
    let selectable: Bool
    var membership = false
    var flip: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            if membership {
                // The box is membership: checked = in it. Click it to add or remove; click the row to select.
                Button(action: flip) {
                    Image(systemName: item.checked ? "checkmark.square.fill" : "square")
                        .foregroundStyle(item.checked ? model.accent : .secondary)
                }
                .buttonStyle(.plain)
                .help(item.checked ? "Remove" : "Add")
            } else if selectable {
                Image(systemName: picked ? "checkmark.square.fill" : "square")
                    .foregroundStyle(picked ? model.accent : .secondary)
            }
            Image(systemName: item.symbol).frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                if !item.sub.isEmpty { Text(item.sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            if !item.accessory.isEmpty { Text(item.accessory).font(.caption).foregroundStyle(.secondary) }
            if item.checked && !membership { Image(systemName: "checkmark").foregroundStyle(model.accent) }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(on ? Color.primary.opacity(0.08) : picked ? model.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
    }
}

// MARK: - what each palette searches and does

extension AppModel {
    func paletteSpec(_ kind: PaletteKind) -> PalSpec {
        switch kind {
        case .conversations: return conversationsSpec()
        case .commands: return commandsSpec()
        case .collections: return collectionsSpec()
        case .sources(let wid): return sourcesSpec(wid)
        case .environment(let only): return environmentSpec(only)
        }
    }

    /// Opens another palette once this one has closed.
    func switchPalette(_ k: PaletteKind) -> PalResult {
        palette = nil
        Task { try? await Task.sleep(for: .milliseconds(250)); palette = k }
        return .handled
    }

    private func matches(_ q: String, _ fields: String...) -> Bool {
        let hay = fields.joined(separator: " ").lowercased()
        return q.lowercased().split(separator: " ").allSatisfy { hay.contains($0) }
    }

    private func convItem(_ c: Conversation, section: String) -> PalItem {
        var actions = [
            PalAction(label: "Open", symbol: "bubble.left") { self.open(c.id); return .close },
            PalAction(label: c.pinned ? "Unpin" : "Pin", symbol: "pin") { self.togglePin(c.id); return .keep },
            PalAction(label: "Rename…", symbol: "pencil") { self.rename(c.id); return .keep },
            PalAction(label: c.archived ? "Unarchive" : "Archive", symbol: "archivebox") { self.toggleArchive(c.id); return .keep },
        ]
        if c.id != currentID {
            actions.append(PalAction(label: "Add to This Conversation", symbol: "square.stack.3d.up") { self.add(Attachment(type: "conversation", id: c.id)); return .keep })
        }
        actions.append(PalAction(label: "Delete", symbol: "trash") { self.trash(c.id); return .keep })
        return PalItem(id: c.id, section: section, symbol: c.archived ? "archivebox" : c.pinned ? "pin" : "bubble.left", title: c.title,
                       sub: c.snippet ?? env(c), accessory: Self.when(c.time), actions: actions)
    }
    private func env(_ c: Conversation) -> String { c.context.map { label($0).title }.joined(separator: " · ") }
    static func when(_ t: Double) -> String {
        guard t > 0 else { return "" }
        let d = Date(timeIntervalSince1970: t)
        if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }

    func conversationsSpec() -> PalSpec {
        PalSpec(placeholder: "Search conversations, voices and contexts", search: { q in
            let live = self.conversations.filter { !$0.isDeleted }
            let voices = self.voices.filter { !q.isEmpty && self.matches(q, $0.name) }.map { v in
                PalItem(id: "voice:" + v.id, section: "Voices", symbol: "person.wave.2", title: v.name, sub: v.nWorks == 1 ? "1 work" : "\(v.nWorks) works",
                        actions: [PalAction(label: "Open", symbol: "person.wave.2") { self.openVoice(v.id); return .close }])
            }
            let contexts = self.contexts.filter { !q.isEmpty && self.matches(q, $0.title) }.map { w in
                PalItem(id: "context:" + w.id, section: "Contexts", symbol: "folder", title: w.title, sub: w.nItems == 1 ? "1 source" : "\(w.nItems) sources",
                        actions: [PalAction(label: "Open", symbol: "folder") { self.openContext(w.id); return .close }])
            }
            if q.trimmingCharacters(in: .whitespaces).isEmpty {
                let pinned = live.filter { $0.pinned && !$0.archived }.map { self.convItem($0, section: "Pinned") }
                let recent = live.filter { !$0.pinned && !$0.archived }.prefix(15).map { self.convItem($0, section: "Recent") }
                return pinned + recent
            }
            var found = live.filter { self.matches(q, $0.title) }
            if q.count >= 2, let hits = try? await self.api?.get("/api/conversations/search?q=\(q.urlQuery)", as: [Conversation].self) {
                let have = Set(found.map(\.id))
                found = found.map { c in var c = c; c.snippet = hits.first { $0.id == c.id }?.snippet; return c }
                    + hits.filter { !have.contains($0.id) && !$0.isDeleted }.compactMap { h in
                        guard var c = live.first(where: { $0.id == h.id }) else { return nil }
                        c.snippet = h.snippet
                        return c
                    }
            }
            return found.filter { !$0.archived }.prefix(30).map { self.convItem($0, section: "Conversations") }
                + found.filter(\.archived).prefix(15).map { self.convItem($0, section: "Archived conversations") }
                + voices + contexts
        }, empty: { q in q.isEmpty ? "No conversations yet." : "Nothing matches “\(q)”." })
    }

    func commandsSpec() -> PalSpec {
        let cmds: [(String, String, () -> PalResult)] = [
            ("New conversation", "plus", { self.newConversation(); return .close }),
            ("Find in conversations", "magnifyingglass", { self.switchPalette(.conversations) }),
            ("Sources: search, add, remove, open", "books.vertical", { self.switchPalette(.sources(nil)) }),
            ("Collections: add or remove", "tag", { self.switchPalette(.collections) }),
            ("Reference a conversation…", "bubble.left.and.bubble.right", { self.switchPalette(.environment("others")) }),
            ("Add an instruction…", "sparkles", { self.switchPalette(.environment("instructions")) }),
            ("Attach a file…", "doc", { self.attachFiles(); return .close }),
            ("New persistent instruction…", "sparkles", { self.instructionDraft = InstructionDraft(name: "", body: newInstructionTemplate); return .close }),
            ("Import skill…", "square.and.arrow.down", { self.importSkills(); return .close }),
            ("Dictate", "mic", { self.dictate(); return .close }),
            ("Show Scope", "sidebar.right", { self.showInspector = true; return .close }),
            ("Show voices", "person.wave.2", { self.focusSection("voices"); return .close }),
            ("Show contexts", "folder", { self.focusSection("contexts"); return .close }),
            ("New voice", "person.wave.2", { self.newVoice(); return .close }),
            ("New context…", "folder.badge.plus", { self.newContext(); return .close }),
            ("Show archived conversations", "archivebox", { self.screen = .chat; self.trashMode = false; self.archiveMode = true; return .close }),
            ("Show the trash", "trash", { self.archiveMode = false; self.trashMode = true; return .close }),
            ("Empty the trash", "trash", { if self.confirm("Empty the trash?", "This can't be undone.") { self.emptyTrash() }; return .close }),
            ("Settings", "gearshape", { self.showSettings(); return .close }),
            ("Hotkeys (web app)", "keyboard", { self.showSettings("hotkeys"); return .close }),
            ("Activity log", "waveform.path.ecg", { self.showSettings("activity"); return .close }),
            ("Snapshot", "externaldrive", { self.showSettings("snapshot"); return .close }),
            ("Send feedback", "flag", { self.showFeedback(new: true); return .close }),
            ("Refresh Claude usage", "gauge.with.dots.needle.33percent", { Task { await self.loadUsage(force: true) }; return .close }),
        ]
        return PalSpec(placeholder: "Run a command", search: { q in
            var out = cmds.filter { q.isEmpty || self.matches(q, $0.0) }.map { c in
                PalItem(id: "cmd:" + c.0, section: "Commands", symbol: c.1, title: c.0, actions: [PalAction(label: "Run", symbol: c.1) { c.2() }])
            }
            if !q.isEmpty {
                let voices = [("", "Neutral")] + self.voices.map { ($0.id, $0.name) }
                out += voices.filter { self.matches(q, "voice", $0.1) }.map { v in
                    PalItem(id: "voice:" + v.0, section: "Voices", symbol: "person.wave.2", title: "Voice: \(v.1)", checked: self.controls.voice == v.0,
                            actions: [PalAction(label: "Use in this conversation", symbol: "person.wave.2") { self.setControl("voice", v.0); return .close }])
                }
            }
            return out
        })
    }

    func environmentSpec(_ only: String?) -> PalSpec {
        let titles = ["scope": "Scope", "contexts": "Other contexts", "instructions": "Persistent instructions", "attachments": "Attachments", "others": "Other conversations"]
        return PalSpec(placeholder: only.map { "Add \(titles[$0]?.lowercased() ?? $0)" } ?? "Add to this conversation: scope, collections, contexts, instructions, attachments, conversations",
                       scope: currentID == nil ? "→ the new conversation" : "→ this conversation", search: { q in
            var out: [PalItem] = []
            func want(_ s: String) -> Bool { only == nil || only == s }
            @MainActor func toggleItem(_ a: Attachment, section: String, sub: String? = nil, extra: [PalAction] = []) -> PalItem {
                let l = self.label(a), on = self.has(a)
                return PalItem(id: section + a.key, section: section, symbol: l.symbol, title: l.title, sub: sub ?? l.sub, checked: on,
                               actions: [PalAction(label: on ? "Remove from this conversation" : "Add to this conversation", symbol: on ? "minus" : "plus") { self.toggle(a); return .keep }] + extra)
            }
            if want("scope") {
                out += [Attachment.library, .web, .vault].filter { q.isEmpty || self.matches(q, self.label($0).title) }.map { toggleItem($0, section: "Scope") }
                if q.isEmpty || self.matches(q, "collections tags") {
                    let n = self.env.filter { $0.type == "collection" }.count
                    out.append(PalItem(id: "scope:collections", section: "Scope", symbol: "tag", title: "Collections…", sub: "Zotero tags: pick one or several",
                                       accessory: n > 0 ? "\(n) added" : "", actions: [PalAction(label: "Choose collections", symbol: "tag") { self.switchPalette(.collections) }]))
                }
            }
            if want("contexts") {
                out += self.contexts.filter { q.isEmpty || self.matches(q, $0.title, $0.tags.joined(separator: " ")) }.map { w in
                    toggleItem(Attachment(type: "context", id: w.id), section: "Other contexts",
                               extra: [PalAction(label: "Edit its sources", symbol: "books.vertical") { self.switchPalette(.sources(w.id)) },
                                       PalAction(label: "Rename…", symbol: "pencil") { self.renameContext(w.id); return .keep }])
                }
                if q.isEmpty || self.matches(q, "new context") {
                    out.append(PalItem(id: "ctx:new", section: "Other contexts", symbol: "plus", title: "New context…", sub: "A named set of sources, with its own memory",
                                       actions: [PalAction(label: "Create", symbol: "plus") { self.newContext(); return .close }]))
                }
            }
            if want("instructions") {
                out += self.prompts.filter { q.isEmpty || self.matches(q, $0.name, $0.body) }.map { p in
                    toggleItem(Attachment(type: "prompt", id: p.id), section: "Persistent instructions",
                               extra: [PalAction(label: "Edit…", symbol: "pencil") { self.instructionDraft = InstructionDraft(existingID: p.id, name: p.name, body: p.body); return .close }])
                }
                if q.isEmpty || self.matches(q, "new persistent instruction") {
                    out.append(PalItem(id: "pr:new", section: "Persistent instructions", symbol: "plus", title: "New persistent instruction…", sub: "Written like a skill.md",
                                       actions: [PalAction(label: "Write", symbol: "pencil") { self.instructionDraft = InstructionDraft(name: "", body: newInstructionTemplate); return .close }]))
                }
                if q.isEmpty || self.matches(q, "import skill") {
                    out.append(PalItem(id: "pr:import", section: "Persistent instructions", symbol: "square.and.arrow.down", title: "Import skill…", sub: "A .md file, e.g. a Claude skill's SKILL.md",
                                       actions: [PalAction(label: "Choose a file", symbol: "square.and.arrow.down") { self.importSkills(); return .close }]))
                }
            }
            if want("attachments") {
                if q.isEmpty || self.matches(q, "attach a file") {
                    out.append(PalItem(id: "att:file", section: "Attachments", symbol: "doc", title: "Attach a file…", sub: "Any text or Markdown file, or a PDF (or drop it on the conversation)",
                                       actions: [PalAction(label: "Choose", symbol: "plus") { self.attachFiles(); return .close }]))
                }
                if q.count >= 2, let api = self.api {
                    do {
                        let notes = try await api.get("/api/vault/search?q=\(q.urlQuery)", as: [VaultNote].self)
                        out += notes.map { n in toggleItem(Attachment(type: "note", path: n.path, title: n.title), section: "Attachments", sub: "Obsidian note · " + (n.why ?? n.path)) }
                    } catch {
                        out.append(PalItem(id: "att:noteerr", section: "Attachments", symbol: "note.text", title: "Obsidian notes", sub: error.localizedDescription, actions: []))
                    }
                }
            }
            if want("others") {
                let others = self.conversations.filter { $0.id != self.currentID && !$0.isDeleted && (q.isEmpty || self.matches(q, $0.title)) }
                out += others.prefix(q.isEmpty ? 6 : 12).map { c in
                    toggleItem(Attachment(type: "conversation", id: c.id), section: "Other conversations", sub: Self.when(c.time))
                }
            }
            return out
        })
    }

    /// Collections: Zotero tags and contexts, checked on and off in batches.
    func collectionsSpec() -> PalSpec {
        PalSpec(placeholder: "Collections: your Zotero tags and contexts", scope: currentID == nil ? "→ the new conversation" : "→ this conversation", search: { q in
            let tags = await self.loadTags()
            let q = q.lowercased()
            @MainActor func tagItem(_ t: TagInfo, _ section: String) -> PalItem {
                let a = Attachment(type: "collection", id: t.tag), on = self.has(a)
                return PalItem(id: section + "|tag:" + t.tag, section: section, symbol: "tag", title: t.tag, accessory: t.count, checked: on, selKey: "tag:" + t.tag,
                               actions: [PalAction(label: on ? "Remove from this conversation" : "Add to this conversation", symbol: on ? "minus" : "plus") { self.toggle(a); return .keep },
                                         PalAction(label: "Show its items", symbol: "books.vertical") { self.pendingQuery = "/collection: \(t.tag)"; return self.switchPalette(.sources(nil)) }])
            }
            @MainActor func ctxItem(_ w: ContextSet, _ section: String) -> PalItem {
                let a = Attachment(type: "context", id: w.id), on = self.has(a)
                return PalItem(id: section + "|ctx:" + w.id, section: section, symbol: "folder", title: w.title, sub: "Context", accessory: "\(w.nItems)", checked: on, selKey: "ctx:" + w.id,
                               actions: [PalAction(label: on ? "Remove from this conversation" : "Add to this conversation", symbol: on ? "minus" : "plus") { self.toggle(a); return .keep },
                                         PalAction(label: "Edit its sources", symbol: "books.vertical") { self.switchPalette(.sources(w.id)) }])
            }
            let fits: (String) -> Bool = { q.isEmpty || $0.lowercased().contains(q) }
            let onCtx = self.contexts.filter { self.has(Attachment(type: "context", id: $0.id)) && fits($0.title) }
            let onTags = tags.filter { self.has(Attachment(type: "collection", id: $0.tag)) && fits($0.tag) }
            let otherCtx = self.contexts.filter { !self.has(Attachment(type: "context", id: $0.id)) && fits($0.title) }
            let otherTags = tags.filter { !self.has(Attachment(type: "collection", id: $0.tag)) && fits($0.tag) }
            return onCtx.map { ctxItem($0, "In this conversation") } + onTags.map { tagItem($0, "In this conversation") }
                + otherCtx.map { ctxItem($0, "Contexts") } + otherTags.prefix(300).map { tagItem($0, "Zotero tags") }
        }, many: { items in
            let picked = items.map { a -> Attachment in
                a.selKey.hasPrefix("ctx:") ? Attachment(type: "context", id: String(a.selKey.dropFirst(4))) : Attachment(type: "collection", id: String(a.selKey.dropFirst(4)))
            }
            let add = picked.filter { !self.has($0) }, rem = picked.filter { self.has($0) }
            func n(_ x: [Attachment]) -> String { "\(x.count) collection\(x.count == 1 ? "" : "s")" }
            var acts: [PalAction] = []
            if !add.isEmpty { acts.append(PalAction(label: "Add \(n(add))", symbol: "plus") { self.setEnv(self.env + add); return .keep }) }
            if !rem.isEmpty { acts.append(PalAction(label: "Remove \(n(rem))", symbol: "minus") { self.setEnv(self.env.filter { e in !rem.contains { $0.same(e) } }); return .keep }) }
            if rem.count > add.count { acts.reverse() }
            return acts
        }, empty: { q in "No collection matches “\(q)”." })
    }

    /// Sources: Zotero search with /author: /year: /title: /collection: /type:. In a context, its own items come
    /// first (searched with the same filters), then the rest of the library; add or remove one or many.
    func sourcesSpec(_ wid: String?) -> PalSpec {
        let target = wid ?? env.first { a in a.type == "context" && contexts.contains { $0.id == a.id } }?.id
        let title = target.flatMap { t in contexts.first { $0.id == t }?.title }
        let where_ = title.map { "“\($0)”" } ?? "this conversation"
        func members() -> Set<String> { Set(target.flatMap { ctxItems[$0]?.items.map(\.key) } ?? []) }
        // Everything this conversation already draws on: its contexts' sources and its collections' items.
        let attachedContexts = env.filter { $0.type == "context" }.compactMap(\.id)
        let attachedTags = env.filter { $0.type == "collection" }.compactMap(\.id)
        func inConversation() -> Set<String> {
            var keys = Set<String>()
            for c in attachedContexts { keys.formUnion(ctxItems[c]?.items.map(\.key) ?? []) }
            for t in attachedTags { keys.formUnion(colItems[t]?.map(\.key) ?? []) }
            return keys
        }
        func item(_ s: Source, _ section: String) -> PalItem {
            let inside = members().contains(s.key)
            let attached = inside || inConversation().contains(s.key)
            // Opening comes first, so ↵ opens; adding and removing are Space, ⌫ and the box.
            var acts = [PalAction(label: "Open the PDF", symbol: "doc.richtext") { self.openPDF(s.key); return .handled },
                        PalAction(label: "Show in Zotero", symbol: "arrow.up.forward.app") { self.showInZotero(s.key); return .handled }]
            if let t = target {
                acts.append(PalAction(label: inside ? "Remove from \(where_)" : "Add to \(where_)", symbol: inside ? "minus" : "plus") {
                    await self.changeSources(t, inside ? ["remove": [s.key]] : ["add": [s.key]]); return .keep
                })
            } else if !attached {
                acts.append(PalAction(label: "Add to this conversation", symbol: "plus") { await self.addSources([s.key]); return .keep })
            }
            let pages = s.pages.isEmpty ? "" : "p. " + s.pages.joined(separator: ", ")
            return PalItem(id: section + "|" + s.key, section: section, symbol: "book.closed", title: s.line,
                           sub: [s.via == "tag" ? "via collection" : "", pages].filter { !$0.isEmpty }.joined(separator: " · "),
                           checked: attached, selKey: s.key, actions: acts)
        }
        return PalSpec(placeholder: "Search your library · /author: /year: /title: /collection: /type:", scope: "→ \(where_)", search: { q in
            if let t = target { await self.loadContextItems(t) }
            for c in attachedContexts { await self.loadContextItems(c) }
            for t in attachedTags { await self.loadCollectionItems(t) }
            let q = q.trimmingCharacters(in: .whitespaces)
            if q.isEmpty {
                var out = self.citations.map { item($0, "Citations") }
                if let t = target { out += (self.ctxItems[t]?.items ?? []).prefix(500).map { item($0, "In \(where_)") } }
                return out
            }
            guard let api = self.api else { return [] }
            var out: [PalItem] = []
            do {
                if let t = target {
                    let mine = try await api.get("/api/library/search?q=\(q.urlQuery)&within=\(t)", as: [Source].self)
                    out += mine.map { item($0, "In \(where_)") }
                }
                let have = Set(out.map(\.selKey))
                let all = try await api.get("/api/library/search?q=\(q.urlQuery)", as: [Source].self)
                out += all.filter { !have.contains($0.key) }.map { item($0, "Your library") }
            } catch {
                out.append(PalItem(id: "err", section: "Search failed", symbol: "exclamationmark.triangle", title: error.localizedDescription, actions: []))
            }
            return out
        }, many: { items in
            let keys = items.map(\.selKey)
            let m = members(), add = keys.filter { !m.contains($0) }, rem = keys.filter { m.contains($0) }
            func n(_ k: [String]) -> String { "\(k.count) source\(k.count == 1 ? "" : "s")" }
            var acts: [PalAction] = []
            if let t = target, !rem.isEmpty {
                acts.append(PalAction(label: "Remove \(n(rem)) from \(where_)", symbol: "minus") { await self.changeSources(t, ["remove": rem]); return .keep })
            }
            if !add.isEmpty {
                acts.append(PalAction(label: "Add \(n(add)) to \(where_)", symbol: "plus") {
                    if let t = target { await self.changeSources(t, ["add": add]) } else { await self.addSources(add) }
                    return .keep
                })
            }
            if rem.count < add.count { acts.reverse() }
            acts.append(PalAction(label: "Open \(keys.count == 1 ? "the PDF" : "the \(keys.count) PDFs")", symbol: "doc.richtext") {
                for k in keys { self.openPDF(k) }; return .handled
            })
            return acts
        }, setChecked: { items, on in
            let keys = items.map(\.selKey)
            if let t = target {
                await self.changeSources(t, on ? ["add": keys] : ["remove": keys])
            } else if on {
                await self.addSources(keys)
            } else {
                self.notify("These come from a collection in Scope. Remove the collection there, or edit it.", .warn)
            }
        }, empty: { q in q.isEmpty ? "Type to search your library. Narrow it with /author: /year: /title: /collection: /type:, e.g. “/author: guattari /year: 1980”." : "No items match “\(q)”." })
    }
}

/// ⌘K: a menu of actions at the middle of the frontmost window. ↑↓ and ↵ work in it; Esc closes it.
@MainActor enum ActionMenu {
    private final class Target: NSObject {
        let fire: (Int) -> Void
        init(_ fire: @escaping (Int) -> Void) { self.fire = fire }
        @objc func run(_ sender: NSMenuItem) { fire(sender.tag) }
    }
    static func show(_ actions: [PalAction], perform: @escaping (PalAction) -> Void) {
        guard !actions.isEmpty, let view = NSApp.keyWindow?.contentView else { return }
        let target = Target { i in if actions.indices.contains(i) { perform(actions[i]) } }
        let menu = NSMenu()
        for (i, a) in actions.enumerated() {
            let item = NSMenuItem(title: a.label, action: #selector(Target.run(_:)), keyEquivalent: "")
            item.target = target
            item.tag = i
            item.image = NSImage(systemSymbolName: a.symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        menu.popUp(positioning: menu.items.first, at: NSPoint(x: view.bounds.midX - 120, y: view.bounds.midY + 60), in: view)
        withExtendedLifetime(target) {}
    }
}
