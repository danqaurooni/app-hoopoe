import AppKit
import SwiftUI

/// Like Claude's: the window controls; New conversation, Search, Projects, Configure; then Pinned, Recents and View all;
/// Trash at the bottom. The sidebar is for conversations; voices, contexts and skills are under Configure.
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
                NavRow(symbol: "plus", title: "New conversation", key: "N", active: model.screen == .chat && model.currentID == nil) { model.newConversation() }
                NavRow(symbol: "magnifyingglass", title: "Search", key: "F", active: false) { model.palette = .conversations }
                NavRow(symbol: "folder", title: "Projects", key: nil, active: { if case .project = model.screen { return true }; return model.screen == .projects }()) { model.go(.projects) }
                NavRow(symbol: "slider.horizontal.3", title: "Configure", key: nil, active: { if case .configure = model.screen { return true }; return model.isVoicePage || model.isContextPage || { if case .skill = model.screen { return true }; return false }() }()) {
                    model.go(.configure("voices"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            SidebarList()
                .focused($listFocused)
                .onKeyPress(.escape) { model.focusAsk += 1; return .handled }
                .onChange(of: model.focusSidebar) { listFocused = true }
                .onChange(of: listFocused) { _, f in model.sidebarFocused = f }
            NavRow(symbol: "trash", title: "Trash", key: nil, active: model.trashMode) {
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

/// A row at the top or bottom of the sidebar: an icon and a name; while ⌘ is held, its key at the right.
struct NavRow: View {
    @Environment(AppModel.self) private var model
    let symbol: String
    let title: String
    let key: String?
    let active: Bool
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Symbol(symbol).frame(width: 18)
                Text(title)
                Spacer(minLength: 4)
                if model.cmdHeld, let key { ShortcutBadge(text: key) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(active ? model.accent.opacity(0.3) : hover ? Color.primary.opacity(0.05) : .clear,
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
                if model.archiveRowShown && model.archivedCount > 0 {
                    Button { model.archiveMode = true } label: {
                        HStack { Label("Archived", systemImage: "archivebox"); Spacer(); Text("\(model.archivedCount)").foregroundStyle(.secondary) }
                    }
                    .buttonStyle(.plain)
                }
                let pinned = model.pinnedItems
                if !pinned.isEmpty {
                    Group {
                        HeadingRow { SectionHeading(title: "Pinned", open: $model.pinnedOpen, shortcut: nil, newHelp: nil, new: nil) { EmptyView() } }
                        if model.pinnedOpen {
                            ForEach(pinned, id: \.self) { id in
                                if let c = model.conversations.first(where: { $0.id == id }) { ConvRow(c: c, number: numbered.firstIndex(of: id).map { $0 + 1 }).tag(id) }
                            }
                        }
                    }
                }
                Group {
                    HeadingRow { SectionHeading(title: "Recents", open: $model.recentsOpen, shortcut: nil, newHelp: nil, new: nil) { ViewMenu() } }
                    if model.recentsOpen {
                        ForEach(model.recents, id: \.self) { id in
                            if let c = model.conversations.first(where: { $0.id == id }) { ConvRow(c: c, number: numbered.firstIndex(of: id).map { $0 + 1 }).tag(id) }
                        }
                        if model.recents.isEmpty { Text("No conversations yet.").foregroundStyle(.secondary) }
                        Button { model.go(.allConversations) } label: {
                            HStack(spacing: 6) { Text("View all"); Image(systemName: "chevron.right").font(.caption2) }
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .selectionDisabled()
                        .chosen(model.screen == .allConversations, model.accent)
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
    var highlighted: Bool? = nil   // on a page's own list: its selection; in the sidebar: the conversation on screen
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
        .chosen(highlighted ?? (model.screen == .chat && model.currentID == c.id), model.accent)
    }
}

/// A row of Pinned or Recents: a conversation, voice, context or skill, each with its kind's icon.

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
