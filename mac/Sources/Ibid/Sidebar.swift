import AppKit
import SwiftUI

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Level with the traffic lights: the pane toggle just past them; new (with its shortcut) on the right.
            HStack(spacing: 8) {
                Color.clear.frame(width: max(0, model.trafficRight - 4))
                SidebarToggle()
                Spacer(minLength: 4)
                if let label = model.leftTab.newLabel {
                    Button { model.newInLeftTab() } label: {
                        HStack(spacing: 6) {
                            if let k = newShortcut { Text(k).font(.caption).foregroundStyle(.secondary) }
                            Image(systemName: "plus")
                        }
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(label)
                }
            }
            .font(.system(size: 13))
            .padding(.trailing, 12)
            .frame(height: model.headerHeight)
            .dragsWindow()
            Group {
                switch model.leftTab {
                case .conversations: ConversationList()
                case .voices: VoiceList()
                case .contexts: ContextList()
                case .settings: SettingsNav()
                case .feedback: FeedbackNav()
                }
            }
            // The list takes the keyboard whenever its tab is chosen: ↑↓ move through it at once; Esc goes to the question box.
            .focused($listFocused)
            .onKeyPress(.escape) { model.focusAsk += 1; return .handled }
            .onChange(of: model.leftTab) { listFocused = true }
            .onChange(of: model.focusSidebar) { listFocused = true }
            // Conversations, voices, contexts. Settings and feedback are in the status bar.
            HStack(spacing: 2) {
                ForEach([LeftTab.conversations, .voices, .contexts]) { t in
                    Button { model.selectLeft(t) } label: {
                        Image(systemName: t.symbol)
                            .frame(width: 30, height: 24)
                            .background(model.leftTab == t ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t.title)
                    .accessibilityLabel(t.title)
                }
            }
            .frame(maxWidth: .infinity)   // centred under the list
            .padding(.vertical, 6)
        }
        .ignoresSafeArea(.container, edges: .top)
        .scrollContentBackground(.hidden)
        .background(Surface.pane.ignoresSafeArea())
    }

    private var newShortcut: String? {
        switch model.leftTab {
        case .conversations: "⌘N"
        case .voices: "⇧⌘N"
        case .contexts: "⌥⌘N"
        default: nil
        }
    }
}

// MARK: - conversations

struct ConversationList: View {
    @Environment(AppModel.self) private var model
    @AppStorage("pinnedOpen") private var pinnedOpen = true
    @AppStorage("recentsOpen") private var recentsOpen = true

    var body: some View {
        @Bindable var model = model
        let selection = Binding<String?>(get: { model.currentID ?? (model.screen == .chat ? newRowID : nil) },
                                         set: { if let id = $0, id != newRowID, id != model.currentID { model.open(id) } })
        let numbered = model.numbered
        List(selection: selection) {
            if model.trashMode {
                Section {
                    ForEach(model.trashed) { c in TrashRow(c: c) }
                    if model.trashed.isEmpty { Text("The trash is empty.").foregroundStyle(.secondary) }
                } header: {
                    HStack {
                        Button { model.trashMode = false } label: { Label("Trash", systemImage: "chevron.left") }.buttonStyle(.plain)
                        Spacer()
                        if !model.trashed.isEmpty { Button("Empty") { if model.confirm("Delete \(model.trashed.count) conversation(s) for good?", "This can't be undone.") { model.emptyTrash() } }.buttonStyle(.link) }
                    }
                } footer: {
                    Text("Deleted for good after 30 days.").font(.caption).foregroundStyle(.secondary)
                }
            } else if model.archiveMode {
                Section {
                    ForEach(model.visible(nil)) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                    if model.visible(nil).isEmpty { Text("Nothing archived.").foregroundStyle(.secondary) }
                } header: {
                    Button { model.archiveMode = false } label: { Label("Archived conversations", systemImage: "chevron.left") }.buttonStyle(.plain)
                }
            } else {
                if model.archiveRowShown && model.archivedCount > 0 {
                    Button { model.archiveMode = true } label: {
                        HStack { Label("Archived", systemImage: "archivebox"); Spacer(); Text("\(model.archivedCount)").foregroundStyle(.secondary) }
                    }
                    .buttonStyle(.plain)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                let pinned = model.visible(true)
                if !pinned.isEmpty {
                    Section("Pinned", isExpanded: $pinnedOpen) {
                        ForEach(pinned) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                    }
                }
                Section(isExpanded: $recentsOpen) {
                    let rest = model.visible(false)
                    if model.currentID == nil && model.screen == .chat {
                        Text("New conversation").foregroundStyle(.secondary).tag(newRowID)
                    }
                    if model.view.group.isEmpty {
                        ForEach(rest) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                    } else {
                        ForEach(model.grouped(rest)) { g in
                            Text(g.id.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                            ForEach(g.items) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                        }
                    }
                    if rest.isEmpty && pinned.isEmpty && model.currentID != nil { Text(model.view.voice == "*" ? "No conversations yet." : "No conversations in this voice.").foregroundStyle(.secondary) }
                } header: {
                    HStack {
                        Text("Recents")
                        Spacer()
                        ViewMenu()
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

private let newRowID = "__new"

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
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sort, group and filter")
    }
}

struct ConvRow: View {
    @Environment(AppModel.self) private var model
    let c: Conversation
    let number: Int?
    @Local private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            if model.cmdHeld, let n = number {
                Text("⌘\(n)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal, 4).background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }
            if let v = c.controls?.voice, !v.isEmpty { Image(systemName: "person.wave.2").foregroundStyle(.secondary).font(.caption) }
            Text(c.title).lineLimit(1)
            Spacer(minLength: 0)
            Menu { ConvActions(c: c) } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hover ? 1 : 0)
                .help("More")
        }
        .tag(c.id)
        .onHover { hover = $0 }
        .contextMenu { ConvActions(c: c) }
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

// MARK: - voices, contexts, settings, feedback

struct VoiceList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(selection: Binding<String?>(get: { model.webSelection }, set: { if let id = $0 { model.showWeb("voice&id=\(id)", selection: id) } })) {
            ForEach(model.voices) { v in
                HStack { Text(v.name); Spacer(); Text("\(v.nWorks)").foregroundStyle(.secondary).font(.caption) }
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { model.showWeb("voice&id=\(v.id)", selection: v.id) })
                    .tag(v.id)
                    .contextMenu {
                        Button("Use in This Conversation") { model.setControl("voice", v.id) }
                        Button("Edit") { model.showWeb("voice&id=\(v.id)", selection: v.id) }
                    }
            }
            if model.voices.isEmpty { Text("No voices yet. A voice answers in an author's manner, from their works.").foregroundStyle(.secondary) }
        }
        .listStyle(.sidebar)
    }
}

struct ContextList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(selection: Binding<String?>(get: { model.webSelection }, set: { if let id = $0 { model.showWeb("context&id=\(id)", selection: id) } })) {
            ForEach(model.contexts) { w in
                HStack { Text(w.title); Spacer(); Text("\(w.nItems)").foregroundStyle(.secondary).font(.caption) }
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { model.showWeb("context&id=\(w.id)", selection: w.id) })
                    .tag(w.id)
                    .contextMenu {
                        let on = model.env.contains { $0.type == "context" && $0.id == w.id }
                        Button(on ? "Remove from This Conversation" : "Add to This Conversation") { model.toggle(Attachment(type: "context", id: w.id)) }
                        Button("Edit Sources…") { model.palette = .sources(w.id) }
                        Button("Rename…") { model.renameContext(w.id) }
                        Divider()
                        Button("Delete…", role: .destructive) { model.deleteContext(w.id) }
                    }
            }
            if model.contexts.isEmpty { Text("No contexts yet. A context is a named set of sources with its own memory.").foregroundStyle(.secondary) }
        }
        .listStyle(.sidebar)
    }
}

struct SettingsNav: View {
    @Environment(AppModel.self) private var model
    private struct Pane: Identifiable { let id: String; let title: String; let symbol: String }
    private let sections = [Pane(id: "appearance", title: "Appearance", symbol: "paintpalette"), Pane(id: "hotkeys", title: "Hotkeys", symbol: "keyboard"),
                            Pane(id: "snapshot", title: "Snapshot", symbol: "externaldrive"), Pane(id: "index", title: "Index", symbol: "slider.horizontal.3"),
                            Pane(id: "activity", title: "Activity", symbol: "waveform.path.ecg")]

    var body: some View {
        List(selection: Binding<String?>(get: { model.webSelection }, set: { if let k = $0 { model.showWeb("settings&tab=\(k)", selection: k) } })) {
            ForEach(sections) { s in Label(s.title, systemImage: s.symbol).tag(s.id) }
        }
        .listStyle(.sidebar)
    }
}

struct FeedbackNav: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            ForEach(model.reports) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.text.split(separator: "\n").first.map(String.init) ?? "Report").lineLimit(2)
                    Text(r.heading).font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture { model.showWeb("feedback") }
            }
            if model.reports.isEmpty { Text("No reports yet.").foregroundStyle(.secondary) }
        }
        .listStyle(.sidebar)
        .task { await model.loadReports() }
    }
}
