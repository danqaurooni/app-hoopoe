import AppKit
import SwiftUI

/// The window controls; the three spaces' control (0.40: Conversations, Configure, Corpus, as spaces in Arc and Dia);
/// then the space: the conversations (Search; Pinned, Recents, View all; New at the foot), Configure's list, or the Corpus's parts.
/// A two-finger swipe over the sidebar slides to the next or previous space; ⌃1 ⌃2 ⌃3 or ⌘⌥← ⌘⌥→ too.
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
            .frame(height: model.ribbon)
            .dragsWindow()
            Divider()   // continues the pane header's line to the window's left edge
            SpaceControl().padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
            ZStack(alignment: .top) {
                switch model.space {
                case .conversations: conversations.transition(slide)
                case .configure: ConfigureList().transition(slide)
                case .corpus: CorpusList().transition(slide)   // its state: on its page's first line (0.44)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .clipped()
            .animation(Motion.smooth(0.28), value: model.space)
            StatusLine()   // what Hoopoe needs, in every space (0.44.29)
        }
        .ignoresSafeArea(.container, edges: .top)
        .scrollContentBackground(.hidden)
        .background(Surface.pane.ignoresSafeArea())
        .onHover { model.pointerInSidebar = $0 }
    }

    /// The space slides in from the side it lies on (the next one from the right).
    private var slide: AnyTransition {
        let forward = model.spaceStep >= 0
        return .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                           removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
    }

    private var conversations: some View {
        VStack(spacing: 0) {
            SidebarSearch().padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 6)
            SidebarList()
                .focused($listFocused)
                .onKeyPress(.escape) { model.focusAsk += 1; return .handled }
                .onChange(of: model.focusSidebar) { listFocused = true }
                .onChange(of: listFocused) { _, f in model.sidebarFocused = f }
                .overlay(alignment: .bottomTrailing) { NewButton().padding(.trailing, 12).padding(.bottom, 8) }
        }
    }
}

/// The three spaces, a button each (0.44.59, sidebar.html's Chosen one opens): the one you're in is wide and named, the
/// others show their icon. Drag one to put them in another order; the keys follow the order. The Corpus's icon carries a
/// ring of progress while the index updates, and a dot when something needs you (stopped, or the server out of reach).
struct SpaceControl: View {
    @Environment(AppModel.self) private var model
    @Local private var dragging: Space? = nil
    @Local private var dragX: CGFloat = 0      // how far the dragged one is from its place
    @Local private var shift: CGFloat = 0      // how far its place has moved since the drag began
    private let gap: CGFloat = 7

    var body: some View {
        GeometryReader { g in
            let w = widths(g.size.width)
            HStack(spacing: gap) {
                ForEach(model.spaceOrder) { sp in
                    let on = model.space == sp
                    Group {
                        if on {
                            name(sp).minimumScaleFactor(0.7).padding(.horizontal, 6)
                        } else { icon(sp) }
                    }
                    .frame(width: w[sp], height: 38)
                    .foregroundStyle(on ? .primary : .secondary)
                    .background(on || dragging == sp ? AnyShapeStyle(Surface.field) : AnyShapeStyle(Color.primary.opacity(0.06)), in: RoundedRectangle(cornerRadius: 11))
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .shadow(color: .black.opacity(dragging == sp ? 0.3 : on ? 0.18 : 0), radius: dragging == sp ? 8 : 2, y: 1)
                    .contentShape(Rectangle())
                    .offset(x: dragging == sp ? dragX : 0)
                    .zIndex(dragging == sp ? 1 : 0)
                    .onTapGesture { model.goSpace(sp) }
                    .keyHint(key(sp), .topTrailing, x: 3, y: -6)
                    .accessibilityElement().accessibilityLabel(sp.title).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { model.goSpace(sp) }
                    .help(help(sp))
                }
            }
            // On the row, which stays put: on a button, the gesture was lost as the button changed places, and it stuck there.
            .simultaneousGesture(DragGesture(minimumDistance: 5).onChanged { v in
                guard NSEvent.pressedMouseButtons != 0 else { return }   // a last report after letting go
                if dragging == nil {
                    guard let sp = button(at: v.startLocation.x, w) else { return }
                    dragging = sp; shift = 0
                    watch()
                }
                drag(v.translation.width, w)
            })
        }
        .frame(height: 38)
        .animation(Motion.smooth(0.28), value: model.space)
    }

    private func name(_ sp: Space) -> some View { Text(sp.title).font(.system(size: 13, weight: .semibold)).lineLimit(1) }

    /// The one you're in takes what its name needs, at least; the others share the rest, up to a point.
    private func widths(_ all: CGFloat) -> [Space: CGFloat] {
        let room = max(0, all - 2 * gap), other = min(48, max(28, (room - 134) / 2))
        return Dictionary(uniqueKeysWithValues: Space.allCases.map { ($0, $0 == model.space ? room - 2 * other : other) })
    }

    /// Let go when the mouse button comes up, wherever that is: the gesture doesn't always say it has ended.
    private func watch() {
        guard NSEvent.pressedMouseButtons & 1 == 0 else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { watch() }; return }
        withAnimation(Motion.snappy(0.18)) { dragX = 0; dragging = nil }
    }

    private func button(at x: CGFloat, _ w: [Space: CGFloat]) -> Space? {
        var left: CGFloat = 0
        for sp in model.spaceOrder {
            let right = left + (w[sp] ?? 0)
            if x >= left - gap / 2, x <= right + gap / 2 { return sp }
            left = right + gap
        }
        return nil
    }

    /// The dragged one follows the pointer, within the row; past the middle of its neighbour, they change places.
    private func drag(_ x: CGFloat, _ w: [Space: CGFloat]) {
        guard let sp = dragging, let i = model.spaceOrder.firstIndex(of: sp) else { return }
        dragX = x - shift
        let j = dragX > 0 ? i + 1 : i - 1
        guard model.spaceOrder.indices.contains(j) else { dragX = 0; return }   // at the row's end: no further
        guard let next = w[model.spaceOrder[j]], abs(dragX) > (next + gap) / 2 else { return }
        let step = (dragX > 0 ? 1 : -1) * (next + gap)
        shift += step; dragX -= step
        withAnimation(Motion.snappy(0.2)) { model.spaceOrder.swapAt(i, j) }
    }

    /// "Corpus (⌃3)": the space's name and the key of its place (Settings → Hotkeys).
    private func help(_ sp: Space) -> String { sp.title + (key(sp).map { " (" + $0 + ")" } ?? "") }
    private func key(_ sp: Space) -> String? {
        model.spaceOrder.firstIndex(of: sp).flatMap { model.hotkeys.key(AppModel.spaceKeys[$0])?.display }
    }

    @ViewBuilder private func icon(_ sp: Space) -> some View {
        if sp == .corpus && model.jobRunning {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1.8)
                Circle().trim(from: 0, to: max(0.03, (model.jobPct ?? 0) / 100))
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 1.8, lineCap: .round)).rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: model.jobPct)
            }
            .frame(width: 15, height: 15)
        } else {
            Image(systemName: sp.symbol).font(.system(size: 14))
                .overlay(alignment: .topTrailing) {
                    if sp == .corpus && (model.statusBad || model.disconnected || model.jobStopped != nil) {
                        Circle().fill(model.statusBad || model.disconnected ? Color.red : Color.orange).frame(width: 5, height: 5).offset(x: 3, y: -2)
                    }
                }
        }
    }
}

/// Search, over the conversations (0.44.63; until then a row that opened a window): the list below becomes what matches,
/// by title at once, then by any word said in them. ↓ goes to the list, ↵ opens the first; Esc clears, then leaves.
struct SidebarSearch: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $model.sideQuery).textFieldStyle(.plain).focused($focused)
                .onSubmit { if let id = model.sideFound.first?.id { model.open(id) } }
                .onKeyPress(.downArrow) {
                    guard let id = model.sidebarOrder.first else { return .handled }
                    model.open(id); model.focusSidebar += 1; return .handled
                }
            // both in the same place, so nothing moves
            ZStack(alignment: .trailing) {
                if model.cmdHeld, let key = model.hotkeys.key("find")?.display { ShortcutBadge(text: key) }
                else if !model.sideQuery.isEmpty {
                    Button { model.sideQuery = ""; focused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain).help("Clear")
                }
            }
            .frame(height: 16)
        }
        .padding(.horizontal, 9).frame(height: 30)
        .background(focused ? AnyShapeStyle(Surface.field) : AnyShapeStyle(Color.primary.opacity(0.06)), in: RoundedRectangle(cornerRadius: 9))
        .overlay { if focused { RoundedRectangle(cornerRadius: 9).strokeBorder(model.accent, lineWidth: 1.5) } }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onChange(of: focused) { _, f in
            // The window gives its first text field the keyboard when it opens: not this one, unasked.
            if f, !model.sideSearchAsked, ![.leftMouseDown, .leftMouseUp, .keyDown].contains(NSApp.currentEvent?.type) {
                DispatchQueue.main.async { focused = false; NSApp.keyWindow?.makeFirstResponder(nil) }
                return
            }
            model.sideSearchAsked = true; model.sideSearchFocused = f
        }
        .onChange(of: model.focusSearch) { focused = true }
        .onAppear {   // ⇧⌘F from another space: once this one is in place
            guard model.searchWanted else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = true; model.searchWanted = false }
        }
        .task(id: model.sideQuery) {
            let q = model.sideWords
            guard !q.isEmpty else { model.sideHits = [:]; return }
            if model.trashMode { model.trashMode = false }
            if model.archiveMode { model.archiveMode = false }
            try? await Task.sleep(for: .milliseconds(250))   // after a pause in typing
            guard !Task.isCancelled, let api = model.api else { return }
            if let hits = try? await api.get("/api/conversations/search?q=\(q.urlQuery)", as: [Conversation].self), !Task.isCancelled {
                model.sideHits = Dictionary(hits.map { ($0.id, $0.snippet ?? "") }, uniquingKeysWith: { a, _ in a })
            }
        }
    }
}

/// New Conversation, at the foot of the list (0.44.63).
struct NewButton: View {
    @Environment(AppModel.self) private var model
    @Local private var hover = false

    var body: some View {
        let key = model.hotkeys.key("newConversation")?.display
        Button { model.askNewConversation() } label: {
            Image(systemName: "plus").font(.system(size: 16, weight: .medium))
                .foregroundStyle(hover ? model.accent : Color.primary)
                .frame(width: 38, height: 38)
                .background(Surface.field, in: Circle())
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New Conversation")
        .help(key.map { "New Conversation (\($0))" } ?? "New Conversation")
        .onHover { hover = $0 }
        .overlay(alignment: .leading) { if model.cmdHeld, let key { ShortcutBadge(text: key).offset(x: -38) } }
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
        let byID = Dictionary(model.conversations.map { ($0.id, $0) }) { a, _ in a }
        let groups = model.recentGroups   // worked out once for the whole list
        List(selection: selection) {
            if model.trashMode {
                Group {
                    HeadingRow {
                        HStack {
                            Button { model.trashMode = false } label: { Label("Trash", systemImage: "chevron.left") }.buttonStyle(.plain)
                                .help("Back to your conversations")
                            Spacer()
                            if !model.trashed.isEmpty { Button("Empty") { model.emptyTrash() }.buttonStyle(WordsStyle()) }
                        }
                    }
                    ForEach(model.trashed) { c in TrashRow(c: c) }
                    if model.trashed.isEmpty { Text("The trash is empty").foregroundStyle(.secondary) }
                    FootRow { Text("Deleted for good after 30 days").font(.caption).foregroundStyle(.secondary) }
                }
            } else if model.archiveMode {
                Group {
                    HeadingRow {
                        Button { model.archiveMode = false } label: { Label("Archived conversations", systemImage: "chevron.left") }.buttonStyle(.plain)
                            .help("Back to your conversations")
                    }
                    ForEach(model.visible()) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                    if model.visible().isEmpty { Text("Nothing archived").foregroundStyle(.secondary) }
                }
            } else if model.searching {
                let found = model.sideFound
                ForEach(model.sideGroups, id: \.0) { group, list in
                    HeadingRow { Text(group) }
                    ForEach(list) { c in ConvRow(c: c, number: numbered.firstIndex(of: c.id).map { $0 + 1 }).tag(c.id) }
                }
                if found.isEmpty { Text("No matches").foregroundStyle(.secondary) }
            } else {
                if model.archiveRowShown && model.archivedCount > 0 {
                    Button { model.archiveMode = true } label: {
                        HStack { Label("Archived", systemImage: "archivebox"); Spacer(); Text("\(model.archivedCount)").foregroundStyle(.secondary) }
                    }
                    .buttonStyle(.plain)
                    .help("Archived conversations")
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
                                } else if let c = byID[id] {
                                    ConvRow(c: c, number: numbered.firstIndex(of: id).map { $0 + 1 }).tag(id).draggedAs(id)
                                }
                            }
                            .onMove { model.movePinned(from: $0, to: $1) }
                            .onInsert(of: [.plainText]) { index, items in dropped(items) { model.dropPinned($0, at: index) } }
                        }
                    }
                }
                Group {
                    // Recents, under Today, This Week and Earlier (latest activity first): dragging only starts a pin,
                    // and a pinned row dropped on a heading is unpinned.
                    ForEach(groups, id: \.0) { group, ids in
                        HeadingRow {
                            HStack {
                                Text(group)
                                Spacer()
                                if group == groups.first?.0 { ViewMenu(sorting: false) }   // filters Recents
                            }
                        }
                            .dropDestination(for: String.self) { ids, _ in
                                ids.forEach { model.dropPinned($0, at: nil) }
                                return !ids.isEmpty
                            }
                        ForEach(ids, id: \.self) { id in
                            if let c = byID[id] {
                                ConvRow(c: c, number: numbered.firstIndex(of: id).map { $0 + 1 }).tag(id).draggedAs(id)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                                        if id == groups.first?.1.first, h > 10, abs(h - model.sidebarRowHeight) > 0.5 { model.sidebarRowHeight = h }
                                    }
                            }
                        }
                    }
                    Group {
                        if groups.isEmpty {
                            // filtered to nothing: the menu stays, to take the filter off
                            HeadingRow { HStack { Text("Recents"); Spacer(); ViewMenu(sorting: false) } }
                            Text(model.view.filters ? "No conversations match the filter" : "No conversations yet").foregroundStyle(.secondary)
                        }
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
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - model.sidebarListWidth) > 0.5 { model.sidebarListWidth = w }
        }
        .listStyle(.sidebar)
        .contentMargins(.bottom, model.listFoot, for: .scrollContent)   // the last row clears the New button
        // A fresh list whenever the pins change. Pinning or unpinning moves rows between sections, and the list's own
        // selection then pointed at the wrong row: a click on that row "was already selected" and did nothing.
        .id(model.pinnedItems.joined(separator: "|") + (model.searching ? "?" : ""))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
            if abs(h - model.sidebarHeight) > 1 { model.sidebarHeight = h }
        }
        .animation(Motion.snappy(), value: model.draggingConversation)
        // The archive row waits above the top of the list: pull down past the top to reveal it.
        .onScrollGeometryChange(for: CGFloat.self) { g in g.contentOffset.y + g.contentInsets.top } action: { _, y in
            if y < -28, !model.archiveRowShown { withAnimation(Motion.snappy()) { model.archiveRowShown = true } }
            else if y > 60, model.archiveRowShown { withAnimation(Motion.snappy()) { model.archiveRowShown = false } }
        }
    }
}

/// A pinned scope in the sidebar: its icon and name; click opens it, right-click for more.
struct ProjectRow: View {
    @Environment(AppModel.self) private var model
    let w: ContextSet
    let number: Int?

    var body: some View {
        HStack(spacing: 8) {
            Symbol(KindIcon.context).foregroundStyle(.secondary).frame(width: 16)
            Text(w.title).lineLimit(1)
            Spacer(minLength: 4)
        }
        .overlay(alignment: .trailing) { if model.cmdHeld, let number { ShortcutBadge(text: "\(number)") } }   // over the row, not in it, so nothing moves
        .contentShape(Rectangle())
        .contextMenu {
            Button("Open") { model.go(.project(w.id)) }
            Button("New Conversation Here") { model.newConversation(inProject: w.id) }
            if let i = model.pinnedItems.firstIndex(of: "project:" + w.id) {
                Button("Move Up") { model.movePinned("project:" + w.id, by: -1) }.disabled(i == 0)
                Button("Move Down") { model.movePinned("project:" + w.id, by: 1) }.disabled(i == model.pinnedItems.count - 1)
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
        // As wide as its key needs: "1" fits a square, "⌥⌘1" doesn't (a fixed 18 points cut it to "…").
        Text(text)
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.black.opacity(0.85))      // a keycap: dark on light, in dark mode too
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color(white: 0.97), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.2), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
    }
}

/// A heading's name followed by its fold arrow; clicking either folds or opens the section.
struct FoldTitle: View {
    let title: String
    @Binding var open: Bool
    var body: some View {
        Button { withAnimation(Motion.snappy(0.18)) { open.toggle() } } label: {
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
/// The filter menu over Recents and View all: filter by last activity and voice, the archive and the trash, as in
/// Claude Desktop; over View all, sort and group too (Recents are always by last activity, under dates).
struct ViewMenu: View {
    @Environment(AppModel.self) private var model
    var grouping = false   // View all: group by date or not
    var sorting = true     // View all: sort by activity, date created or title

    var body: some View {
        @Bindable var model = model
        Menu {
            if sorting {
                Picker("Sort by", selection: $model.view.sort) {
                    Text("Last activity").tag("activity")
                    Text("Date created").tag("created")
                    Text("Title").tag("title")
                }
                .pickerStyle(.inline)
            }
            Picker("Last activity", selection: $model.view.since) {
                Text("Any time").tag("any")
                Text("Today").tag("day")
                Text("Past week").tag("week")
                Text("Past month").tag("month")
            }
            .pickerStyle(.inline)
            Picker("Voice", selection: $model.view.voice) {
                Text("All voices").tag("*")
                Text("Hoopoe only").tag("")
                ForEach(model.voices) { v in Text("\(v.name) only").tag(v.id) }
            }
            .pickerStyle(.inline)
            if grouping {
                Picker("Group by", selection: $model.view.group) {
                    Text("Date").tag("date")
                    Text("None").tag("none")
                }
                .pickerStyle(.inline)
            }
            Divider()
            if model.view != ViewOptions() { Button("Reset") { model.view = ViewOptions() } }
            Button("Archived Conversations") { model.showArchive() }
            Button("Trash") { model.archiveMode = false; model.trashMode = true }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")   // a filter; Configure has the sliders
                .foregroundStyle(model.view.filters ? model.accent : .secondary)
                .frame(width: 18, height: 18)
        }
        .plainMenu()
        .menuIndicator(.hidden)
        .frame(width: 18, height: 18)
        .help((sorting ? "Sort and filter" : "Filter") + (model.view.filters ? " (filtered)" : ""))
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
            // text left its heights stale, so rows went undrawn (all of Recents, once) and one hid another's clicks. Not
            // with lineLimit(1...4) alone either: that still let a row's height lag its text, and a long name covered the
            // row under it, which then took no clicks (0.36.6). The lines are counted here, from the sidebar's width,
            // and the row is given exactly that height.
            let lines = model.titleLines(c.title, voice: !(c.controls?.voice ?? "").isEmpty)
            VStack(alignment: .leading, spacing: 0) {
                Text(c.title).lineLimit(lines)
                    .frame(height: CGFloat(lines) * AppModel.rowLine, alignment: .topLeading)
                if let s = c.found {   // the words searched for, where they were said
                    Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(height: 15, alignment: .leading)
                }
            }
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
        // The conversation on screen, marked in the accent. Drawn behind the row's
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
            Button("Move Up") { model.movePinned(c.id, by: -1) }.disabled(i == 0)
            Button("Move Down") { model.movePinned(c.id, by: 1) }.disabled(i == model.pinnedItems.count - 1)
        }
        Button("Open") { model.open(c.id) }
        Divider()
        Button("Rename…") { model.rename(c.id) }
        Button("Export as Markdown…") { model.exportMarkdown(c.id) }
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
