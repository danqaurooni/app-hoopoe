import AppKit
import SwiftUI

/// The window controls; three folding sections, folded at first — Conversations, Voices, Contexts — each with +;
/// then Pinned and Recents; Trash at the bottom. ⌃1 ⌃2 ⌃3 open a section; ↑↓ move through it all; ⌃Tab goes row to row.
struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Color.clear.frame(width: max(0, model.trafficRight - 2))
                WindowControls()
                Spacer(minLength: 0)
            }
            .frame(height: model.headerHeight)
            .dragsWindow()
            SidebarList()
                .focused($listFocused)
                .onKeyPress(.escape) { model.focusAsk += 1; return .handled }
                .onChange(of: model.focusSidebar) { listFocused = true }
            NavRow(symbol: "trash", title: "Trash", shortcut: nil, active: model.trashMode) {
                model.archiveMode = false
                model.trashMode.toggle()
            }
            .help("Deleted conversations, kept for 30 days")
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .ignoresSafeArea(.container, edges: .top)
        .scrollContentBackground(.hidden)
        .background(Surface.pane.ignoresSafeArea())
    }
}

/// A row at the top or bottom of the sidebar: an icon, a name, and its shortcut (or a count) on the right.
struct NavRow: View {
    let symbol: String
    let title: String
    let shortcut: String?
    let active: Bool
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Symbol(symbol).frame(width: 18)
                Text(title)
                Spacer(minLength: 4)
                if let shortcut { Text(shortcut).font(.caption).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(active ? Color.primary.opacity(0.1) : hover ? Color.primary.opacity(0.05) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - conversations

struct SidebarList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // One selection for the whole list: a conversation's id, "voice:<id>" or "context:<id>". Choosing one opens it.
        let selection = Binding<String?>(get: { model.sidebarSelection }, set: { if let s = $0, s != model.sidebarSelection { model.openFromSidebar(s) } })
        let numbered = model.numbered
        List(selection: selection) {
            if model.trashMode {
                Group {
                    HeadingRow {
                    HStack {
                        Button { model.trashMode = false } label: { Label("Trash", systemImage: "chevron.left") }.buttonStyle(.plain)
                        Spacer()
                        if !model.trashed.isEmpty { Button("Empty") { if model.confirm("Delete \(model.trashed.count) conversation(s) for good?", "This can't be undone.") { model.emptyTrash() } }.buttonStyle(.link) }
                    }
                }
                    ForEach(model.trashed) { c in TrashRow(c: c) }
                    if model.trashed.isEmpty { Text("The trash is empty.").foregroundStyle(.secondary) }
                
                    FootRow {
                    Text("Deleted for good after 30 days.").font(.caption).foregroundStyle(.secondary)
                }}
            } else if model.archiveMode {
                Group {
                    HeadingRow {
                    Button { model.archiveMode = false } label: { Label("Archived conversations", systemImage: "chevron.left") }.buttonStyle(.plain)
                }
                    ForEach(model.visible(nil)) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                    if model.visible(nil).isEmpty { Text("Nothing archived.").foregroundStyle(.secondary) }
                }
            } else {
                Group {
                    HeadingRow {
                    SectionHeading(icon: KindIcon.conversation, title: "Conversations", open: $model.convOpen, shortcut: "1", newHelp: "New conversation (⌘N)", new: { model.newConversation() }) { ViewMenu() }
                }
                    if model.convOpen {
                        if model.archiveRowShown && model.archivedCount > 0 {
                            Button { model.archiveMode = true } label: {
                                HStack { Label("Archived", systemImage: "archivebox"); Spacer(); Text("\(model.archivedCount)").foregroundStyle(.secondary) }
                            }
                            .buttonStyle(.plain)
                        }
                        let all = model.visible(nil)
                        if model.view.group.isEmpty {
                            ForEach(all) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                        } else {
                            ForEach(model.grouped(all)) { g in
                                SubHeading(text: g.id)
                                ForEach(g.items) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                            }
                        }
                        if all.isEmpty { Text(model.view.voice == "*" ? "No conversations yet." : "No conversations in this voice.").foregroundStyle(.secondary) }
                    }
                }
                Group {
                    HeadingRow {
                    SectionHeading(icon: KindIcon.voice, title: "Voices", open: $model.voicesOpen, shortcut: "2", newHelp: "New voice (⇧⌘N)", new: { model.newVoice() }) { EmptyView() }
                }
                    if model.voicesOpen {
                        ForEach(model.voices) { v in VoiceRow(v: v).tag("voice:" + v.id) }
                        if model.voices.isEmpty { Text("No voices yet.").foregroundStyle(.secondary) }
                    }
                }
                Group {
                    HeadingRow {
                    SectionHeading(icon: KindIcon.context, title: "Contexts", open: $model.contextsOpen, shortcut: "3", newHelp: "New context (⌥⌘N)", new: { model.newContext() }) { EmptyView() }
                }
                    if model.contextsOpen {
                        ForEach(model.contexts) { w in ContextRow(w: w).tag("context:" + w.id) }
                        if model.contexts.isEmpty { Text("No contexts yet.").foregroundStyle(.secondary) }
                    }
                }
                Group {
                    HeadingRow {
                    SectionHeading(icon: KindIcon.skill, title: "Skills", open: $model.skillsOpen, shortcut: "4", newHelp: "New or imported skill",
                                   new: { PointerMenu.show([("New Skill…", { model.newSkill() }), ("Import Skill…", { model.importSkills() })]) }) { EmptyView() }
                }
                    if model.skillsOpen {
                        ForEach(model.prompts) { p in SkillRow(p: p).tag("skill:" + p.id) }
                        if model.prompts.isEmpty { Text("No skills yet.").foregroundStyle(.secondary) }
                    }
                }
                let pinned = model.pinnedItems
                if !pinned.isEmpty {
                    Group {
                    HeadingRow {
                        SectionHeading(title: "Pinned", open: $model.pinnedOpen, shortcut: nil, newHelp: nil, new: nil) { EmptyView() }
                    }
                        if model.pinnedOpen {
                            ForEach(pinned, id: \.self) { item in ItemRow(item: item, numbered: numbered).tag(item) }
                        }
                    }
                }
                Group {
                    HeadingRow {
                    SectionHeading(title: "Recents", open: $model.recentsOpen, shortcut: nil, newHelp: nil, new: nil) { EmptyView() }
                }
                    if model.recentsOpen {
                        ForEach(model.recents, id: \.self) { item in ItemRow(item: item, numbered: numbered).tag(item) }
                        if model.recents.isEmpty { Text("Nothing opened yet.").foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // The archive row waits above the top of the list: pull down past the top to reveal it.
        .onScrollGeometryChange(for: CGFloat.self) { g in g.contentOffset.y + g.contentInsets.top } action: { _, y in
            if y < -28, !model.archiveRowShown { withAnimation(.snappy) { model.archiveRowShown = true } }
            else if y > 60, model.archiveRowShown { withAnimation(.snappy) { model.archiveRowShown = false } }
        }
    }
}

/// A section's heading, as in Claude: the name with its fold arrow right after it; on the right, the ⌃ shortcut
/// (only while ⌃ is held), anything extra (the sort and filter menu), and + for a new one.
struct SectionHeading<Extra: View>: View {
    @Environment(AppModel.self) private var model
    var icon: String? = nil
    let title: String
    @Binding var open: Bool
    let shortcut: String?
    let newHelp: String?
    let new: (() -> Void)?
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        HStack(spacing: 6) {
            FoldTitle(icon: icon, title: title, open: $open)
            Spacer()
            // While ⌃ is held, the heading's number takes the place of its buttons, at the right.
            if model.ctrlHeld, let shortcut {
                ShortcutBadge(text: shortcut)
            } else {
                extra()
                if let new {
                    Button(action: new) { Image(systemName: "plus").frame(width: 18, height: 18).contentShape(Rectangle()) }
                        .buttonStyle(.borderless)
                        .help(newHelp ?? "New")
                }
            }
        }
        .padding(.trailing, 2)
    }
}

/// The number shown at the right of a row or heading while ⌘ (or ⌃) is held.
struct ShortcutBadge: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.secondary)
            .frame(width: 18, height: 18)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// A heading's name followed by its fold arrow; clicking either folds or opens the section.
struct FoldTitle: View {
    var icon: String? = nil
    let title: String
    @Binding var open: Bool
    var body: some View {
        Button { withAnimation(.snappy(duration: 0.18)) { open.toggle() } } label: {
            HStack(spacing: 5) {
                if let icon { Symbol(icon).font(.system(size: 12)).frame(width: 18) }
                Text(title).font(.system(size: 13, weight: .semibold))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(open ? "Fold" : "Open")
    }
}

/// Pinned / Recents (or a group's name) inside Conversations.
struct SubHeading: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 6)
            .selectionDisabled()
    }
}

/// A skill: click to open it; right-click to add it to this conversation or delete it.
struct SkillRow: View {
    @Environment(AppModel.self) private var model
    let p: Prompt
    var body: some View {
        let on = model.env.contains { $0.type == "prompt" && $0.id == p.id }
        Label(p.name, systemImage: KindIcon.skill)
            .lineLimit(1)
            .help(p.summary)
            .chosen(model.screen == .skill(p.id), model.accent)
            .contextMenu {
                Button("Edit…") { model.editSkill(p.id) }
                Button(on ? "Remove from This Conversation" : "Use in This Conversation") { model.toggle(Attachment(type: "prompt", id: p.id)) }
                Divider()
                Button("Delete…", role: .destructive) { model.deleteSkill(p.id) }
            }
    }
}

/// A voice; right-click to use it here or pin it.
struct VoiceRow: View {
    @Environment(AppModel.self) private var model
    let v: Voice
    var body: some View {
        Label(v.name, systemImage: KindIcon.voice)
            .lineLimit(1)
            .chosen(model.sidebarSelection == "voice:" + v.id, model.accent)
            .contextMenu {
                Button("Use in This Conversation") { model.setControl("voice", v.id) }
                Button(model.isPinned("voice:" + v.id) ? "Unpin" : "Pin") { model.togglePinItem("voice:" + v.id) }
            }
    }
}

/// A context: on hover (or when chosen), edit its sources, rename it, delete it.
struct ContextRow: View {
    @Environment(AppModel.self) private var model
    let w: ContextSet
    @Local private var hover = false

    var body: some View {
        let isChosen = model.sidebarSelection == "context:" + w.id
        HStack(spacing: 6) {
            Label { Text(w.title) } icon: { Symbol(KindIcon.context) }.lineLimit(1)
            Spacer(minLength: 4)
            if hover || isChosen {
                Button { model.palette = .sources(w.id) } label: { Image(systemName: "pencil") }.help("Edit its sources")
                Button { model.renameContext(w.id) } label: { Image(systemName: "character.cursor.ibeam") }.help("Rename")
                Button { model.deleteContext(w.id) } label: { Image(systemName: "trash") }.help("Delete")
            }
        }
        .buttonStyle(.borderless)
        .onHover { hover = $0 }
        .chosen(isChosen, model.accent)
        .contextMenu {
            Button("Edit Sources…") { model.palette = .sources(w.id) }
            Button("Rename…") { model.renameContext(w.id) }
            Button(model.isPinned("context:" + w.id) ? "Unpin" : "Pin") { model.togglePinItem("context:" + w.id) }
            Divider()
            Button("Delete…", role: .destructive) { model.deleteContext(w.id) }
        }
    }
}

struct ViewMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let filtered = model.view != ViewOptions()
        Menu {
            Picker("Sort", selection: $model.view.sort) {
                Text("Newest first").tag("new")
                Text("Oldest first").tag("old")
            }
            .pickerStyle(.inline)
            Picker("Group", selection: $model.view.group) {
                Text("None").tag("")
                Text("By context").tag("context")
                Text("By voice").tag("voice")
            }
            .pickerStyle(.inline)
            Picker("Show", selection: $model.view.voice) {
                Text("All voices").tag("*")
                Text("Neutral only").tag("")
                ForEach(model.voices) { v in Text("\(v.name) only").tag(v.id) }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Archived Conversations") { model.archiveMode = true }
            Button("Trash") { model.trashMode = true }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .foregroundStyle(filtered ? model.accent : .secondary)
                .frame(width: 18, height: 18)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 18, height: 18)
        .help("Sort, group and filter")
    }
}

struct ConvRow: View {
    @Environment(AppModel.self) private var model
    let c: Conversation
    let number: Int?
    var showIcon = false
    @Local private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            if showIcon { Image(systemName: KindIcon.conversation).foregroundStyle(.secondary).frame(width: 18) }
            Text(c.title).lineLimit(1)
            if let v = c.controls?.voice, !v.isEmpty { Image(systemName: KindIcon.voice).foregroundStyle(.secondary).font(.caption) }
            Spacer(minLength: 0)
            // Right: its ⌘ number while ⌘ is held, otherwise ⋯ on hover.
            if model.cmdHeld, let n = number {
                ShortcutBadge(text: "\(n)")
            } else {
                Menu { ConvActions(c: c) } label: { Image(systemName: "ellipsis").frame(width: 18, height: 18) }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 18, height: 18)
                    .opacity(hover ? 1 : 0)
                    .help("More")
            }
        }
        .onHover { hover = $0 }
        .contextMenu { ConvActions(c: c) }
        .chosen(model.screen == .chat && model.currentID == c.id, model.accent)
    }
}

/// A row of Pinned or Recents: a conversation, voice, context or skill, each with its kind's icon.
struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: String
    let numbered: [String]

    var body: some View {
        if item.hasPrefix("voice:"), let v = model.voices.first(where: { "voice:" + $0.id == item }) { VoiceRow(v: v) }
        else if item.hasPrefix("context:"), let w = model.contexts.first(where: { "context:" + $0.id == item }) { ContextRow(w: w) }
        else if item.hasPrefix("skill:"), let p = model.prompts.first(where: { "skill:" + $0.id == item }) { SkillRow(p: p) }
        else if let c = model.conversations.first(where: { $0.id == item }) {
            ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }, showIcon: true)
        }
    }
}

struct ConvActions: View {
    @Environment(AppModel.self) private var model
    let c: Conversation

    var body: some View {
        Button(c.pinned ? "Unpin" : "Pin") { model.togglePin(c.id) }
        Button("Rename…") { model.rename(c.id) }
        Button(c.archived ? "Unarchive" : "Archive") { model.toggleArchive(c.id) }
        if c.id != model.currentID {
            Button("Add to This Conversation") { model.add(Attachment(type: "conversation", id: c.id)) }
        }
        Divider()
        Button("Delete", role: .destructive) { model.trash(c.id) }
    }
}

struct TrashRow: View {
    @Environment(AppModel.self) private var model
    let c: Conversation

    var body: some View {
        let days = max(0, 30 - Int((Date().timeIntervalSince1970 - c.deleted) / 86400))
        HStack {
            Text(c.title).lineLimit(1)
            Spacer()
            Text("\(days) d").font(.caption).foregroundStyle(.secondary).help("Days until it's deleted for good")
        }
        .contextMenu {
            Button("Restore") { model.restore(c.id) }
            Button("Delete for Good…", role: .destructive) {
                if model.confirm("Delete “\(c.title)” for good?", "This can't be undone.") { model.purge(c.id) }
            }
        }
    }
}
