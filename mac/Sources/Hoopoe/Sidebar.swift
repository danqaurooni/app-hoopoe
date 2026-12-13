import AppKit
import SwiftUI

/// Like Claude's: the window controls; New conversation, Search, Contexts, Configure; then Pinned, Recents and View all;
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
            Divider()   // continues the pane header's line to the window's left edge
            Color.clear.frame(height: 6)
            // The top row: three tiles (as in Arc and Dia). Contexts, voices and skills are under Configure.
            HStack(spacing: 6) {
                SideTile(symbol: "plus", help: "New conversation", key: model.hotkeys.key("newConversation")?.display,
                         active: model.newConversationSheet) { model.askNewConversation() }
                SideTile(symbol: "magnifyingglass", help: "Search", key: model.hotkeys.key("find")?.display, active: false) { model.palette = .conversations }
                SideTile(symbol: "slider.horizontal.3", help: "Configure: principles, skills, contexts, voices, comments", key: model.hotkeys.key("goProjects")?.display,
                         active: { if case .configure = model.screen { return true }
                                   if case .project = model.screen { return true }
                                   return model.screen == .projects || model.isContextPage || model.isVoicePage || { if case .skill = model.screen { return true }; return false }() }()) {
                    model.go(.configure("contexts"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 6)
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
            }
            // Over the row, not in it: a badge in the row made it 2 pt taller while ⌘ was held, and the whole sidebar jiggled.
            .overlay(alignment: .trailing) { if model.cmdHeld, let key { ShortcutBadge(text: key) } }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(active ? model.accent.opacity(0.3) : hover ? Color.primary.opacity(0.065) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(key.map { "\(title) (\($0))" } ?? title)
        .onHover { hover = $0 }
    }
}

// MARK: - conversations

struct SidebarList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // The list's selection is the conversation on screen; choosing another opens it.
        let selection = Binding<String?>(get: { model.sidebarSelection }, set: { if let s = $0, s != model.sidebarSelection { model.open(s) } })
        let numbered = model.numbered
        List(selection: selection) {
            if model.trashMode {
                Group {
                    HeadingRow {
                        HStack {
                            Button { model.trashMode = false } label: { Label("Trash", systemImage: "chevron.left") }.buttonStyle(.plain)
                                .help("Back to your conversations")
                            Spacer()
                            if !model.trashed.isEmpty { Button("Empty") { model.emptyTrash() }.buttonStyle(.link) }
                        }
                    }
                    ForEach(model.trashed) { c in TrashRow(c: c) }
                    if model.trashed.isEmpty { Text("The trash is empty.").foregroundStyle(.secondary) }
                    FootRow { Text("Deleted for good after 30 days.").font(.caption).foregroundStyle(.secondary) }
                }
            } else if model.archiveMode {
                Group {
                    HeadingRow {
                        Button { model.archiveMode = false } label: { Label("Archived conversations", systemImage: "chevron.left") }.buttonStyle(.plain)
                            .help("Back to your conversations")
                    }
                    ForEach(model.visible()) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                    if model.visible().isEmpty { Text("Nothing archived.").foregroundStyle(.secondary) }
                }
            } else {
                if model.archiveRowShown && model.archivedCount > 0 {
                    Button { model.archiveMode = true } label: {
                        HStack { Label("Archived", systemImage: "archivebox"); Spacer(); Text("\(model.archivedCount)").foregroundStyle(.secondary) }
                    }
                    .buttonStyle(.plain)
                    .help("Archived conversations")
                }
                // Topics: conversations sharing instructions, files and memory; one conversation can be in several.
                Group {
                    HeadingRow {
                        HStack {
                            FoldTitle(title: "Topics", open: $model.projectsSectionOpen)
                            Spacer()
                            Button { model.newProject() } label: { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)) }
                                .buttonStyle(HoverStyle(width: 20, height: 20, radius: 5)).foregroundStyle(.secondary).help("New topic")
                        }
                    }
                    if model.projectsSectionOpen {
                        ForEach(model.projects) { p in
                            ProjectFolder(p: p).tag("projectfolder:" + p.id).selectionDisabled()
                            if model.projectsOpen.contains(p.id) {
                                ForEach(model.conversations(inProject: p.id)) { c in
                                    ConvRow(c: c, number: nil).tag(c.id).draggedAs(c.id).padding(.leading, 18)
                                }
                                if model.conversations(inProject: p.id).isEmpty {
                                    Text("No conversations yet").font(.caption).foregroundStyle(.tertiary).padding(.leading, 36).selectionDisabled()
                                }
                            }
                        }
                    }
                }
                let pinned = model.pinnedItems
                if pinned.isEmpty && model.draggingConversation {
                    // While a conversation is dragged and nothing is pinned yet: a place to drop it.
                    HeadingRow { Text("Drop here to pin").font(.caption).foregroundStyle(.secondary) }
                        .dropDestination(for: String.self) { ids, _ in ids.first.map { model.dropPinned($0, at: 0) } != nil }
                        .transition(.opacity)
                }
                if !pinned.isEmpty {
                    Group {
                        HeadingRow { FoldTitle(title: "Pinned", open: $model.pinnedOpen) }
                        if model.pinnedOpen {
                            // Drag to rearrange (the rows part to make room); drop a conversation from Recents
                            // here to pin it at that place, or drag one down to Recents to unpin it.
                            ForEach(pinned, id: \.self) { id in
                                if id.hasPrefix("project:"), let w = model.contexts.first(where: { "project:" + $0.id == id }) {
                                    ProjectRow(w: w, number: numbered.firstIndex(of: id).map { $0 + 1 }).tag(id).draggedAs(id)
                                } else if let c = model.conversations.first(where: { $0.id == id }) {
                                    ConvRow(c: c, number: numbered.firstIndex(of: id).map { $0 + 1 }).tag(id).draggedAs(id)
                                }
                            }
                            .onMove { model.movePinned(from: $0, to: $1) }
                            .onInsert(of: [.plainText]) { index, items in dropped(items) { model.dropPinned($0, at: index) } }
                        }
                    }
                }
                Group {
                    // Recents keep their order (latest activity first): dragging only starts a pin, and a pinned row
                    // dropped on this heading is unpinned.
                    HeadingRow { FoldTitle(title: "Recents", open: $model.recentsOpen) }
                        .dropDestination(for: String.self) { ids, _ in
                            ids.forEach { model.dropPinned($0, at: nil) }
                            return !ids.isEmpty
                        }
                    if model.recentsOpen {
                        ForEach(model.recents, id: \.self) { id in
                            if let c = model.conversations.first(where: { $0.id == id }) {
                                ConvRow(c: c, number: numbered.firstIndex(of: id).map { $0 + 1 }).tag(id).draggedAs(id)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                                        if id == model.recents.first, h > 10, abs(h - model.sidebarRowHeight) > 0.5 { model.sidebarRowHeight = h }
                                    }
                            }
                        }
                        if model.recents.isEmpty { Text("No conversations yet.").foregroundStyle(.secondary) }
                        if model.recentsOverflow { Button { model.go(.allConversations) } label: {
                            HStack(spacing: 6) { Text("View all"); Image(systemName: "chevron.right").font(.caption2) }
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("All your conversations")
                        .selectionDisabled()
                        .chosen(model.screen == .allConversations, model.accent)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // A fresh list whenever the pins change. Pinning or unpinning moves rows between sections, and the list's own
        // selection then pointed at the wrong row: a click on that row "was already selected" and did nothing.
        .id(model.pinnedItems.joined(separator: "|"))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
            if abs(h - model.sidebarHeight) > 1 { model.sidebarHeight = h }
        }
        .animation(.snappy, value: model.draggingConversation)
        // The archive row waits above the top of the list: pull down past the top to reveal it.
        .onScrollGeometryChange(for: CGFloat.self) { g in g.contentOffset.y + g.contentInsets.top } action: { _, y in
            if y < -28, !model.archiveRowShown { withAnimation(.snappy) { model.archiveRowShown = true } }
            else if y > 60, model.archiveRowShown { withAnimation(.snappy) { model.archiveRowShown = false } }
        }
    }
}

/// A pinned context in the sidebar: its icon and name; click opens it, right-click for more.
struct ProjectRow: View {
    @Environment(AppModel.self) private var model
    let w: ContextSet
    let number: Int?

    var body: some View {
        HStack(spacing: 8) {
            Symbol("folder").foregroundStyle(.secondary).frame(width: 16)
            Text(w.title).lineLimit(1)
            Spacer(minLength: 4)
        }
        .overlay(alignment: .trailing) { if model.cmdHeld, let number { ShortcutBadge(text: "\(number)") } }   // see NavRow
        .contentShape(Rectangle())
        .contextMenu {
            Button("Open") { model.go(.project(w.id)) }
            Button("New Conversation Here") { model.newConversation(inProject: w.id) }
            if let i = model.pinnedItems.firstIndex(of: "project:" + w.id) {
                Button("Move Up (⌥⌘↑)") { model.movePinned("project:" + w.id, by: -1) }.disabled(i == 0)
                Button("Move Down (⌥⌘↓)") { model.movePinned("project:" + w.id, by: 1) }.disabled(i == model.pinnedItems.count - 1)
            }
            Divider()
            Button("Unpin") { model.togglePin(project: w.id) }
        }
    }
}

/// The ids carried by rows dropped on a section, one at a time on the main thread.
@MainActor private func dropped(_ items: [NSItemProvider], _ each: @escaping @MainActor (String) -> Void) {
    for item in items {
        _ = item.loadObject(ofClass: NSString.self) { obj, _ in
            guard let id = obj as? String else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { each(id) } }
        }
    }
}

extension View {
    /// A conversation row that can be dragged: within Pinned to rearrange, between Pinned and Recents to pin or unpin.
    func draggedAs(_ id: String) -> some View { modifier(DraggedAs(id: id)) }
}

private struct DraggedAs: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: String
    func body(content: Content) -> some View {
        content.itemProvider {
            DispatchQueue.main.async {
                model.draggingConversation = true
                // Over when the mouse comes up, wherever it was dropped.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.watchDragEnd() }
            }
            return NSItemProvider(object: id as NSString)
        }
    }
}

/// A row's shortcut, shown at its right while ⌘ is held.
struct ShortcutBadge: View {
    let text: String
    var body: some View {
        // As wide as its key needs: "1" fits a square, "⌥⌘2" doesn't (a fixed 18 points cut it to "…").
        Text(text)
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// A heading's name followed by its fold arrow; clicking either folds or opens the section.
struct FoldTitle: View {
    let title: String
    @Binding var open: Bool
    var body: some View {
        Button { withAnimation(.snappy(duration: 0.18)) { open.toggle() } } label: {
            HStack(spacing: 5) {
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

/// View all: newest or oldest first, one voice or all; and the way to the archive and the trash.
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
            Picker("Show", selection: $model.view.voice) {
                Text("All voices").tag("*")
                Text("Neutral only").tag("")
                ForEach(model.voices) { v in Text("\(v.name) only").tag(v.id) }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Archived Conversations") { model.showArchive() }
            Button("Trash") { model.archiveMode = false; model.trashMode = true }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .foregroundStyle(filtered ? model.accent : .secondary)
                .frame(width: 18, height: 18)
        }
        .plainMenu()
        .menuIndicator(.hidden)
        .frame(width: 18, height: 18)
        .help("Sort and filter")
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
            // A long name wraps (up to four lines). Not with fixedSize: the list measures rows ahead, and self-sizing
            // text left its heights stale, so rows went undrawn (all of Recents, once) and one hid another's clicks.
            Text(c.title).lineLimit(1...4)
            if let v = c.controls?.voice, !v.isEmpty { Image(systemName: KindIcon.voice).foregroundStyle(.secondary).font(.caption) }
            Spacer(minLength: 0)
            // Right: ⋯ on hover; its ⌘ number over the same spot while ⌘ is held. The ⋯ always keeps its place, so
            // holding ⌘ never changes the row's size (swapping one for the other made the sidebar jiggle).
            let badge = model.cmdHeld ? number : nil
            Menu { ConvActions(c: c) } label: { Image(systemName: "ellipsis").frame(width: 18, height: 18).contentShape(Rectangle()) }
                .plainMenu()
                .foregroundStyle(.primary)
                .frame(width: 18, height: 18)
                .opacity(hover && badge == nil ? 1 : 0)
                .help("More")
                .overlay { if let n = badge { ShortcutBadge(text: "\(n)") } }
        }
        .contentShape(Rectangle())   // the whole row, gaps included, answers the pointer
        .help(c.title)               // the full name, when the row cuts it short
        .onHover { hover = $0 }
        // Opens on a click even if the list's own selection has lost track (see SidebarList's .id).
        // …and opens it again if it is on screen but empty (a load that never arrived).
        .simultaneousGesture(TapGesture().onEnded {
            if model.currentID != c.id || model.screen != .chat || (model.messages.isEmpty && model.loadingConversation == nil) { model.open(c.id) }
        })
        .contextMenu { ConvActions(c: c) }
        // The conversation on screen, marked like the rows above (New conversation, Contexts…). Drawn behind the row's
        // own content: as a list row background (.chosen) it often kept the previous conversation's mark.
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill((highlighted ?? (model.screen == .chat && model.currentID == c.id)) ? model.accent.opacity(0.3)
                      : hover ? Color.primary.opacity(0.065) : Color.clear)   // under the pointer: a light grey
                .padding(.horizontal, -8).padding(.vertical, -4)
        }
    }
}

/// What can be done with a conversation, from its ⋯ and its right-click menu.
struct ConvActions: View {
    @Environment(AppModel.self) private var model
    let c: Conversation

    var body: some View {
        Button(c.pinned ? "Unpin" : "Pin") { model.togglePin(c.id) }
        if c.pinned, let i = model.pinnedItems.firstIndex(of: c.id) {
            Button("Move Up (⌥⌘↑)") { model.movePinned(c.id, by: -1) }.disabled(i == 0)
            Button("Move Down (⌥⌘↓)") { model.movePinned(c.id, by: 1) }.disabled(i == model.pinnedItems.count - 1)
        }
        Button("Open") { model.open(c.id) }
        Divider()
        Button("Rename…") { model.rename(c.id) }
        Button("Export as Markdown…") { model.exportMarkdown(c.id) }
        Menu("Topics") {   // checked: in it; choosing one adds or removes it, the others stay
            ForEach(model.projects) { p in
                let on = c.topics.contains(p.id)
                Button { model.setTopic(c.id, p.id, !on) } label: { if on { Label(p.name, systemImage: "checkmark") } else { Text(p.name) } }
            }
            if !model.projects.isEmpty { Divider() }
            Button("New Topic…") { model.newProject() }
        }
        Button(c.archived ? "Unarchive" : "Archive") { model.toggleArchive(c.id) }
        if c.id != model.currentID {
            Button("Use in This Conversation") { model.add(Attachment(type: "conversation", id: c.id)) }
        }
        Divider()
        Button("Move to Trash", role: .destructive) { model.trash(c.id) }
    }
}

struct TrashRow: View {
    @Environment(AppModel.self) private var model
    let c: Conversation

    var body: some View {
        let days = max(0, 30 - Int((Date().timeIntervalSince1970 - c.deleted) / 86400))
        HStack(spacing: 6) {
            Text(c.title).lineLimit(1)
            Spacer()
            Text("\(days) d").font(.caption).foregroundStyle(.secondary).help("Days until it's deleted for good")
            IconButton("arrow.uturn.backward", help: "Restore") { model.restore(c.id) }
        }
        .contextMenu {
            Button("Restore") { model.restore(c.id) }
            Divider()
            Button("Delete for Good…", role: .destructive) {
                if model.confirm("Delete “\(c.title)” for good?", "This can't be undone.") { model.purge(c.id) }
            }
        }
    }
}
