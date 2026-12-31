import AppKit
import SwiftUI

/// ⌘K: one window to do, open or find anything (0.44.81: it was four). First what can be done with whatever had the
/// keyboard (Keyboard.swift), then commands, conversations, scopes, voices, skills and the library's works; Tab shows one
/// kind only. ↑↓ move, ↵ acts, ⇧↑↓ or ⌘-click select several, ⌘K again shows what else can be done with a row, Esc clears
/// the selection or closes.
/// In a membership list (a conversation's sources) the boxes show what is in it: Space checks or unchecks, ⌫ unchecks.
struct PaletteView: View {
    @Environment(AppModel.self) private var model
    private var kind: PaletteKind { model.palette ?? .everything }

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
                    .onKeyPress(keys: Keys.backspace) { press in
                        guard membership, keyboardMode || query.isEmpty || press.modifiers.contains(.command), !targets.isEmpty else { return .ignored }
                        setChecked(targets, false); return .handled
                    }
                    .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { press in      // Tab, ⇧Tab: the next kind, or the one before
                        let all = PaletteKind.allCases, back = press.modifiers.contains(.shift) || press.key != .tab
                        let i = all.firstIndex(of: kind) ?? 0
                        model.palette = all[(i + (back ? all.count - 1 : 1)) % all.count]
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        if !picked.isEmpty { picked = [:]; return .handled }
                        model.palette = nil; return .handled
                    }
                if let scope = spec?.scope, !scope.isEmpty { Text(scope).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(14)
            HStack(spacing: 4) {
                ForEach(PaletteKind.allCases, id: \.self) { k in
                    Button { model.palette = k; focused = true } label: {
                        Text(k.title).font(.system(size: 12, weight: k == kind ? .semibold : .regular))
                            .foregroundStyle(k == kind ? .primary : .secondary)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(k == kind ? Color.primary.opacity(0.1) : .clear, in: Capsule()).contentShape(Capsule())
                    }
                    .buttonStyle(.plain).focusable(false)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.bottom, 9)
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
            focused = true
            refresh(debounce: false)
        }
        .onChange(of: kind) {
            guard model.palette != nil else { return }      // closing
            picked = [:]; keyboardMode = false; index = 0; items = []
            spec = model.paletteSpec(kind)
            refresh(debounce: false)
            focused = true
        }
        .onChange(of: model.paletteMore) { showActionMenu() }
        .onChange(of: query) { keyboardMode = false; index = 0; refresh(debounce: true) }   // a new search starts at its best match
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
            return (picked.isEmpty ? "" : "\(picked.count) selected · ") + "Space checks or unchecks · ⌫ removes · ⌘K more"
        }
        if !picked.isEmpty { return "\(picked.count) selected · Esc clears · ⌘K more" }
        return "⇥ one kind only · ⌘K more"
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
            if let more = spec.more {
                let rest = await more(q)
                guard !Task.isCancelled else { return }
                items = result + rest
            }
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
            case .close: model.palette = nil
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
            Symbol(item.symbol).frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).fixedSize(horizontal: false, vertical: true)   // in full, wrapped, as in the sidebar
                if !item.sub.isEmpty { Text(item.sub).font(.caption).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle).help(item.sub) }
            }
            Spacer(minLength: 8)
            if !item.key.isEmpty { KeyCap(text: item.key) }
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
        case .everything: return everythingSpec()
        case .conversations: return conversationsSpec()
        case .scopes: return scopesSpec()
        case .voices: return voicesSpec()
        case .commands: return commandsSpec()
        case .sources: return sourcesSpec()
        case .skills: return skillsSpec()
        }
    }

    /// Every kind at once. Nothing typed: what can be done here, the last conversations, the commands. Typed: what matches
    /// in each; the works of the library last, as they take a moment.
    private func everythingSpec() -> PalSpec {
        let commands = commandsSpec(), conversations = conversationsSpec(), scopes = scopesSpec(), voices = voicesSpec(), skills = skillsSpec(), sources = sourcesSpec()
        return PalSpec(placeholder: "Do, open or find anything", search: { q in
            let here = self.paletteSubject.filter { q.isEmpty || self.matches(q, $0.title) }
            if q.trimmingCharacters(in: .whitespaces).isEmpty {
                return here + Array(await conversations.search("").filter { $0.section == "Recent" }.prefix(5)) + (await commands.search(""))
            }
            var out = here + (await commands.search(q))
            out += await conversations.search(q).prefix(12)
            out += await scopes.search(q)
            out += await voices.search(q)
            out += await skills.search(q).filter { !$0.id.hasPrefix("pr:") }       // (New, Import: among the commands)
            return out
        }, more: { q in q.count > 1 ? Array(await sources.search(q).prefix(8)) : [] })
    }

    /// The saved scopes: ↵ gives this conversation that scope.
    private func scopesSpec() -> PalSpec {
        PalSpec(placeholder: "Search scopes", search: { q in
            let v = self.scopeView
            @MainActor func item(_ id: String, _ title: String, _ sub: String) -> PalItem {
                var acts = [PalAction(label: "Use in This Conversation", symbol: KindIcon.context) {
                    if self.screen != .chat { self.goSpace(.conversations) }
                    self.changeScope(["to": id]); return .close
                }]
                if !id.isEmpty { acts.append(PalAction(label: "Edit…", symbol: "pencil") { self.openContext(id); return .close }) }
                return PalItem(id: "context:" + id, section: "Scopes", symbol: KindIcon.context, title: title, sub: sub, checked: v?.from == id && v?.edited != true, actions: acts)
            }
            return ([item("", "Library and notebooks", "")] + self.contexts.map { item($0.id, $0.title, $0.nItems == 1 ? "1 source" : "\($0.nItems) sources") })
                .filter { q.isEmpty || self.matches(q, $0.title) }
        })
    }

    /// The voices: ↵ has one answer in this conversation.
    private func voicesSpec() -> PalSpec {
        PalSpec(placeholder: "Search voices", search: { q in
            @MainActor func item(_ id: String, _ name: String, _ sub: String) -> PalItem {
                var acts = [PalAction(label: "Use in This Conversation", symbol: KindIcon.voice) {
                    if self.screen != .chat { self.goSpace(.conversations) }
                    self.setControl("voice", id); self.lightOption("voice"); return .close
                }]
                if !id.isEmpty { acts.append(PalAction(label: "Edit…", symbol: "pencil") { self.openVoice(id); return .close }) }
                return PalItem(id: "voice:" + id, section: "Voices", symbol: KindIcon.voice, title: name, sub: sub, checked: self.controls.voice == id, actions: acts)
            }
            return ([item("", "Hoopoe", "")] + self.voices.map { item($0.id, $0.name, $0.nWorks == 1 ? "1 work" : "\($0.nWorks) works") })
                .filter { q.isEmpty || self.matches(q, $0.title) }
        })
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
            actions.append(PalAction(label: "Use in This Conversation", symbol: "square.stack.3d.up") { self.add(Attachment(type: "conversation", id: c.id)); return .keep })
        }
        actions.append(PalAction(label: "Move to Trash", symbol: "trash") { self.trash(c.id); return .keep })
        return PalItem(id: c.id, section: section, symbol: c.archived ? "archivebox" : c.pinned ? "pin" : "bubble.left", title: c.title,
                       sub: c.snippet ?? env(c), accessory: Self.when(c.time), key: numbered.firstIndex(of: c.id).map { "⌘\($0 + 1)" } ?? "", actions: actions)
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
        PalSpec(placeholder: "Search conversations", search: { q in
            let live = self.conversations.filter { !$0.isDeleted }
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
        }, empty: { q in q.isEmpty ? "No conversations yet" : "No matches" })
    }

    func commandsSpec() -> PalSpec {
        var cmds: [(String, String, String, () -> PalResult)] = [
            ("New conversation", "plus", "newConversation", { self.newConversation(); return .close }),
            ("Find in conversations", "magnifyingglass", "find", {
                Task { try? await Task.sleep(for: .milliseconds(250)); self.searchConversations() }   // once this window is gone
                return .close
            }),
            ("Add or remove sources…", "books.vertical", "", { self.palette = .sources; return .handled }),
            ("Add a skill…", "sparkles", "", { self.palette = .skills; return .handled }),
            ("Attach a file…", "paperclip", "attach", { self.attachFiles(); return .close }),
            ("New skill…", "sparkles", "newSkill", { self.newSkill(); return .close }),
            ("Import skill…", "square.and.arrow.down", "importSkill", { self.importSkills(); return .close }),
            ("Start dictation", "mic", "dictate", { self.dictate(); return .close }),
            (margin == .comments ? "Show citations" : "Show comments", "text.bubble", "rightSidebar", { self.swapMargin(); return .close }),
            ("All conversations", "list.bullet", "allConversations", { self.go(.allConversations); return .close }),
            ("Show voices", KindIcon.voice, "", { self.focusSection("voices"); return .close }),
            ("Show scopes", KindIcon.context, "", { self.focusSection("contexts"); return .close }),
            ("Show skills", KindIcon.skill, "", { self.focusSection("skills"); return .close }),
            ("New voice…", KindIcon.voice, "newVoice", { self.newVoice(); return .close }),
            ("New scope…", KindIcon.context, "newContext", { self.newContext(); return .close }),
            ("Show archived conversations", "archivebox", "archived", { self.showArchive(); return .close }),
            ("Show the trash", "trash", "trashList", { self.archiveMode = false; self.trashMode = true; self.screen = .chat; return .close }),
            ("Empty the trash", "trash", "", { self.emptyTrash(); return .close }),
            ("Settings", "gearshape", "settings", { self.showSettings(); return .close }),
            ("Corpus", "books.vertical", spaceOrder.firstIndex(of: .corpus).map { Self.spaceKeys[$0] } ?? "", { self.go(.corpus(self.lastCorpus)); return .close }),
            ("Activity log", "waveform.path.ecg", "", { self.showActivityLog(); return .close }),
            ("Hotkeys", "keyboard", "", { self.showSettings("hotkeys"); return .close }),
            ("Sound", "speaker.wave.2", "", { self.showSettings("sound"); return .close }),
            ("Snapshots", "externaldrive", "", { self.go(.corpus("snapshots")); return .close }),
            ("Corpus settings", "books.vertical", "", { self.showSettings("corpus"); return .close }),
            ("Status of connections", "checklist", "", { self.needsOpen = true; Task { await self.loadNeeds(fresh: true) }; return .close }),
            ("Send feedback", "flag", "feedback", { self.showFeedback(new: true); return .close }),
            ("AI model usage", "gauge.with.dots.needle.33percent", "", {
                Task { await self.loadUsage(force: true); self.notify(UsageText.summary(self)) }; return .close }),
        ]
        // The index update: pause it while it runs, continue it once stopped.
        if jobStopped != nil {
            cmds.insert(("Continue the update", "play", "", { self.pauseJob(false); return .close }), at: 0)
        } else if jobRunning, jobKind == "update" {
            cmds.insert(("Pause the update", "pause", "", { self.pauseJob(true); return .close }), at: 0)
        }
        // The conversation on screen, as in the Conversation menu.
        if let c = current {
            cmds.insert(contentsOf: [
                ("Rename this conversation…", "pencil", "rename", { self.rename(c.id); return .close }),
                (c.pinned ? "Unpin this conversation" : "Pin this conversation", "pin", "pin", { self.togglePin(c.id); return .close }),
                (c.archived ? "Unarchive this conversation" : "Archive this conversation", "archivebox", "archive", { self.toggleArchive(c.id); return .close }),
                ("Move this conversation to the trash", "trash", "trash", { self.trash(c.id); return .close }),
            ], at: 1)
        }
        return PalSpec(placeholder: "Run a command", search: { q in
            cmds.filter { q.isEmpty || self.matches(q, $0.0) }.map { c in
                PalItem(id: "cmd:" + c.0, section: "Commands", symbol: c.1, title: c.0, key: self.hotkeys.key(c.2)?.display ?? Self.fixedKeys[c.2] ?? "",
                        actions: [PalAction(label: "Run", symbol: c.1) { c.3() }])
            }
        })
    }

    private static let fixedKeys = ["settings": "⌘,"]

    /// The skills this conversation follows: ↵ or a click adds or removes one.
    func skillsSpec() -> PalSpec {
        PalSpec(placeholder: "Add a skill to this conversation",
                scope: currentID == nil ? "→ the new conversation" : "→ this conversation", search: { q in
            var out = self.prompts.filter { q.isEmpty || self.matches(q, $0.name, $0.body) }.map { p in
                let a = Attachment(type: "prompt", id: p.id), l = self.label(a), on = self.has(a)
                return PalItem(id: a.key, section: "Skills", symbol: l.symbol, title: l.title, sub: l.sub, checked: on,
                               actions: [PalAction(label: on ? "Remove from This Conversation" : "Add to This Conversation", symbol: on ? "minus" : "plus") { self.toggle(a); return .keep },
                                         PalAction(label: "Edit…", symbol: "pencil") { self.editSkill(p.id); return .close }])
            }
            if q.isEmpty || self.matches(q, "new skill") {
                out.append(PalItem(id: "pr:new", section: "Skills", symbol: "plus", title: "New skill…", sub: "Written like a SKILL.md",
                                   actions: [PalAction(label: "Write", symbol: "pencil") { self.newSkill(); return .close }]))
            }
            if q.isEmpty || self.matches(q, "import skill") {
                out.append(PalItem(id: "pr:import", section: "Skills", symbol: "square.and.arrow.down", title: "Import skill…", sub: "A .md file, e.g. a skill's SKILL.md",
                                   actions: [PalAction(label: "Choose a File…", symbol: "square.and.arrow.down") { self.importSkills(); return .close }]))
            }
            return out
        })
    }

    /// The voices the @ list offers, first: all of them, or those whose name has the words; none once the question names one.
    func voiceHits(_ q: String) -> [Source] {
        voiceNamed(in: draft) != nil ? [] : voices.filter { q.isEmpty || matches(q, $0.name) }.map { Source(voice: $0) }
    }

    /// The conversations the @ list offers beside the library's works: the last ones, or those whose title has the words.
    func conversationHits(_ q: String) -> [Source] {
        conversations.filter { $0.id != currentID && !$0.isDeleted && (q.isEmpty || matches(q, $0.title)) }
            .sorted { $0.time > $1.time }.prefix(q.isEmpty ? 5 : 3).map { Source(conversation: $0, when: Self.when($0.time)) }
    }

    /// Sources: Zotero search with /author: /year: /title: /context: /type:. In a context, its own items come
    /// first (searched with the same filters), then the rest of the library; add or remove one or many.
    func sourcesSpec() -> PalSpec {
        let held: (String) -> Bool = { self.scopeView?.holds($0) ?? false }
        func item(_ s: Source, _ section: String) -> PalItem {
            let on = held(s.key)
            // Opening comes first, so ↵ opens; adding and removing are Space, ⌫ and the box.
            return PalItem(id: section + "|" + s.key, section: section, symbol: "book.closed", title: s.line,
                           sub: s.via == "tag" ? "via a library tag" : "",   // no page numbers shown (0.44.45)
                           checked: on, selKey: s.key, actions: [
                PalAction(label: "Open the PDF", symbol: "doc.richtext") { self.openPDF(s.key); return .handled },
                PalAction(label: "Show in Library", symbol: "arrow.up.forward.app") { self.showInZotero(s.key); return .handled },
                PalAction(label: on ? "Remove from This Conversation" : "Add to This Conversation", symbol: on ? "minus" : "plus") {
                    await self.addSources([s.key], remove: on); return .keep
                }])
        }
        return PalSpec(placeholder: "Search your library · /author: /year: /title: /scope: /type:", scope: "→ this conversation", search: { q in
            let q = q.trimmingCharacters(in: .whitespaces)
            if q.isEmpty { return self.citations.map { item($0, "Citations") } }
            guard let api = self.api else { return [] }
            do {
                return try await api.get("/api/library/search?q=\(q.urlQuery)", as: [Source].self).map { item($0, "Your library") }
            } catch {
                return [PalItem(id: "err", section: "Search failed", symbol: "exclamationmark.triangle", title: AppModel.said(error), actions: [])]
            }
        }, many: { items in
            let keys = items.map(\.selKey), add = keys.filter { !held($0) }, rem = keys.filter(held)
            func n(_ k: [String]) -> String { "\(k.count) Source\(k.count == 1 ? "" : "s")" }
            var acts: [PalAction] = []
            if !rem.isEmpty {
                acts.append(PalAction(label: "Remove \(n(rem)) from This Conversation", symbol: "minus") { await self.addSources(rem, remove: true); return .keep })
            }
            if !add.isEmpty {
                acts.append(PalAction(label: "Add \(n(add)) to This Conversation", symbol: "plus") { await self.addSources(add); return .keep })
            }
            if rem.count < add.count { acts.reverse() }
            acts.append(PalAction(label: "Open \(keys.count == 1 ? "the PDF" : "the \(keys.count) PDFs")", symbol: "doc.richtext") {
                for k in keys { self.openPDF(k) }; return .handled
            })
            return acts
        }, setChecked: { items, on in await self.addSources(items.map(\.selKey), remove: !on) },
           empty: { q in q.isEmpty ? "Type to search, or narrow with /author: /year: /title:" : "No matches" })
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
