import AppKit
import SwiftUI

/// Claude-style: the window controls; New, Search, Voices, Contexts; pinned and recent conversations; Trash at the bottom.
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
            VStack(spacing: 1) {
                // Not highlighted: the unsent new conversation is the chosen row in Recents.
                NavRow(symbol: "plus", title: "New conversation", shortcut: "⌘N", active: false) { model.newConversation() }
                NavRow(symbol: "magnifyingglass", title: "Search", shortcut: "⌘F", active: false) { model.palette = .conversations }
                NavRow(symbol: "person.wave.2", title: "Voices", shortcut: "⌃2", active: model.screen == .voices || model.isVoicePage) { model.showVoices() }
                NavRow(symbol: "folder", title: "Contexts", shortcut: "⌃3", active: model.screen == .contexts || model.isContextPage) { model.showContexts() }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 4)
            ConversationList()
                // ↑↓ move through it whenever it has the keyboard; Esc goes to the question box.
                .focused($listFocused)
                .onKeyPress(.escape) { model.focusAsk += 1; return .handled }
                .onChange(of: model.focusSidebar) { listFocused = true }
            NavRow(symbol: "trash", title: "Trash", shortcut: model.trashed.isEmpty ? nil : "\(model.trashed.count)", active: model.trashMode) {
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
                Image(systemName: symbol).frame(width: 18)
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

struct ConversationList: View {
    @Environment(AppModel.self) private var model
    @AppStorage("pinnedOpen") private var pinnedOpen = true
    @AppStorage("recentsOpen") private var recentsOpen = true

    var body: some View {
        @Bindable var model = model
        // Only a conversation on screen is chosen; on the Voices or Contexts page a click on any conversation opens it.
        let selection = Binding<String?>(get: { model.screen == .chat ? (model.currentID ?? newRowID) : nil },
                                         set: { if let id = $0, id != newRowID, id != model.currentID || model.screen != .chat { model.open(id) } })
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
