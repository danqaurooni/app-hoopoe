import AppKit
import SwiftUI

// MARK: - Settings and Feedback: windows over the app, like Claude's

struct SettingsWindow: View {
    @Environment(AppModel.self) private var model
    @FocusState private var listFocused: Bool

    var body: some View {
        let tab = model.settingsTab ?? "appearance"
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // As in System Settings: no title, the list starts just under the traffic lights.
                List(selection: Binding<String?>(get: { model.settingsTab }, set: { t in
                    if let t, t != model.settingsTab { model.leaveSettings { model.settingsTab = t } }
                })) {
                    ForEach(settingsPanes) { p in Label(p.title, systemImage: p.symbol).chosen(model.settingsTab == p.id, model.accent).tag(p.id) }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .focused($listFocused)
                .padding(.top, 34)
            }
            .frame(width: 200)
            .background(Surface.pane)
            Divider()
            Group {
                if tab == "hotkeys" {
                    HotkeysPane()   // native: a page in the window couldn't hear keys the menus take first
                } else if tab == "sound" {
                    SoundPane()     // native: the sounds play in the app
                } else if let url = model.webURL("settings&tab=\(tab)") {
                    WebPane(url: url, model: model, onClose: { model.closeSettings() })
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Surface.middle)
        }
        .ignoresSafeArea()   // the page and its scroll bar run to the top edge, under the (transparent) title bar
        .frame(width: 900, height: 620)
        .background(EscCloses { model.closeSettings() })
        .onAppear { listFocused = true }
        .onExitCommand { model.closeSettings() }
    }
}

struct FeedbackWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let page = model.feedbackPage, let url = model.webURL(page) {
                WebPane(url: url, model: model, onClose: { model.feedbackPage = nil })
                    .padding(.top, 28)   // clear of the traffic lights
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Surface.middle)
        .frame(width: 760, height: 580)
        .background(EscCloses { model.feedbackPage = nil })
        .onExitCommand { model.feedbackPage = nil }
    }
}

/// Esc closes the window it is in (an invisible button holding the Cancel shortcut).
struct EscCloses: View {
    let action: () -> Void
    var body: some View {
        Button("", action: action).keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

// MARK: - pages opened from the sidebar

/// Configure: what shapes every conversation, from the most general to the most particular. Principles (always on,
/// ranked), Skills, Contexts and Voices are each a list beside the open one (BinderPane, 0.38.5; all four 0.39.1);
/// Comments (how Hoopoe answers in the margin) is one page, so the card alone.
struct ConfigurePage: View {
    @Environment(AppModel.self) private var model
    let tab: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TabPills(tabs: [.init(id: "principles", title: "Principles"), .init(id: "skills", title: "Skills"), .init(id: "contexts", title: "Contexts"),
                            .init(id: "voices", title: "Voices"), .init(id: "comments", title: "Comments")],
                     selection: Binding(get: { tab }, set: { model.replacePage(.configure($0)) }))   // a tab is the same step: Back leaves Configure
            if tab == "comments" {   // one page, not a list: just the card
                Group {
                    if let url = model.webURL("settings&tab=commentary") {
                        WebPane(url: url, model: model, onClose: {}).id(tab)
                    } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .binderCard().padding(.bottom, 20)
            } else {
                BinderPane(kind: tab).padding(.bottom, 20)
            }
        }
        .page(maxWidth: 1100)
    }
}

/// Contexts: each context (a named set of sources) with the conversations that use it.
struct ProjectsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("A context is a named set of sources; its conversations draw on it.").foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: tileColumns, alignment: .leading, spacing: 14) {
                    Tile(symbol: "plus", title: "New context", sub: "A named set of sources", dashed: true, open: { model.newContext() }) { EmptyView() }
                    ForEach(model.contexts) { w in
                        let n = model.projectConversations(w.id).count
                        Tile(symbol: KindIcon.context, title: w.title, sub: "\(n == 1 ? "1 conversation" : "\(n) conversations") · \(w.nItems == 1 ? "1 source" : "\(w.nItems) sources")",
                             open: { model.go(.project(w.id)) }) {
                            Button("Open") { model.go(.project(w.id)) }
                            Button("New Conversation Here") { model.newConversation(inProject: w.id) }
                            Button("Use in This Conversation") { model.add(Attachment(type: "context", id: w.id)) }
                            Button(model.isPinned(project: w.id) ? "Unpin from the Sidebar" : "Pin to the Sidebar") { model.togglePin(project: w.id) }
                            Divider()
                            Button("Edit Sources…") { model.palette = .sources(w.id) }
                            Button("Context Settings…") { model.openContext(w.id) }
                            Button("Rename…") { model.renameContext(w.id) }
                            if w.nChanged > 0 { Button("Restore to Its Tags…") { model.restoreContext(w.id) } }
                            Divider()
                            Button("Delete…", role: .destructive) { model.deleteContext(w.id) }
                        }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .page(maxWidth: 1100)
    }
}

/// One context: its conversations, and a new one in it.
struct ProjectPage: View {
    @Environment(AppModel.self) private var model
    let id: String
    @Local private var selection: String? = nil

    var body: some View {
        let convs = model.projectConversations(id)
        VStack(alignment: .leading, spacing: 12) {
            // Words and icons when they fit; icons alone (named on hover) when the column is narrow.
            ViewThatFits(in: .horizontal) {
                projectButtons.labelStyle(.titleAndIcon)
                projectButtons.labelStyle(.iconOnly)
            }
            // Click (or ↵) opens a conversation; ↑↓ move.
            List(selection: $selection) {
                ForEach(convs) { c in
                    ConvRow(c: c, number: nil, highlighted: selection == c.id).tag(c.id)
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { model.open(c.id) })
                }
                if convs.isEmpty { Text("No conversations use this context yet.").foregroundStyle(.secondary) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .onKeyPress(.return) { if let s = selection { model.open(s); return .handled }; return .ignored }
        }
        .page()
    }

    private var projectButtons: some View {
        HStack(spacing: 10) {
            Button { model.newConversation(inProject: id) } label: { Label("New conversation", systemImage: "plus") }
                .help("New conversation with this context")
            Button { model.openContext(id) } label: { Label { Text("Sources and setup") } icon: { Symbol(KindIcon.context) } }
                .help("This context's sources and settings")
            Spacer(minLength: 10)
            Button { model.togglePin(project: id) } label: {
                Label(model.isPinned(project: id) ? "Unpin" : "Pin", systemImage: model.isPinned(project: id) ? "pin.slash" : "pin")
            }
            .help(model.isPinned(project: id) ? "Take this context off the sidebar" : "Keep this context under Pinned in the sidebar")
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// View all: every conversation, with a filter and the sort and filter menu.
struct AllConversationsPage: View {
    @Environment(AppModel.self) private var model
    @Local private var query = ""
    @Local private var hits: [Conversation]? = nil   // the server's full-text matches for the query (nil: none asked yet)
    @Local private var selection: String? = nil
    @FocusState private var listFocused: Bool
    @FocusState private var filterFocused: Bool

    /// Every word of the query, anywhere in a conversation (its title, its questions, its answers): the server's matches,
    /// in the order the sliders set; before they come, titles alone.
    private var shown: [Conversation] {
        let base = model.view.arrange(model.conversations.filter { !$0.isDeleted && !$0.archived })
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return base }
        if let hits {
            let snip = Dictionary(hits.map { ($0.id, $0.snippet) }, uniquingKeysWith: { a, _ in a })
            return base.filter { snip[$0.id] != nil }.map { c in var c = c; c.snippet = snip[c.id] ?? nil; return c }
        }
        let words = q.lowercased().split(separator: " ")
        return base.filter { c in words.allSatisfy { c.title.lowercased().contains($0) } }
    }

    var body: some View {
        let all = shown
        let grouped = model.view.group == "date" && model.view.sort != "title"
        let sections: [(String, [Conversation])] = grouped
            ? all.reduce(into: [(String, [Conversation])]()) { acc, c in
                let g = model.view.dateGroup(c)
                if acc.last?.0 == g { acc[acc.count - 1].1.append(c) } else { acc.append((g, [c])) }
              }
            : [("", all)]
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                // Type to search every word of every conversation; ↓ to the list; ↵ opens the chosen one, or the first;
                // Esc clears the search.
                TextField("Search conversations", text: $query).textFieldStyle(.plain)
                    .focused($filterFocused)
                    .onSubmit { if let id = (all.first { $0.id == selection } ?? all.first)?.id { model.open(id) } }
                    .onKeyPress(.downArrow) {
                        if selection == nil || !all.contains(where: { $0.id == selection }) { selection = all.first?.id }
                        listFocused = true; return .handled
                    }
                    .onKeyPress(.escape) { if query.isEmpty { return .ignored }; query = ""; return .handled }
                ViewMenu(grouping: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .fieldBox()
            Text(all.count == 1 ? "1 conversation" : "\(all.count) conversations").font(.caption).foregroundStyle(.secondary)
            // Click (or ↵) opens a conversation; ↑↓ move.
            List(selection: $selection) {
                ForEach(sections, id: \.0) { title, convs in
                    Section {
                        ForEach(convs) { c in
                            VStack(alignment: .leading, spacing: 2) {
                                ConvRow(c: c, number: nil, highlighted: selection == c.id)
                                if let s = c.snippet, !s.isEmpty {
                                    Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(2).padding(.leading, 2)
                                }
                            }
                            .tag(c.id)
                            .contentShape(Rectangle())
                            .simultaneousGesture(TapGesture().onEnded { model.open(c.id) })
                        }
                    } header: {
                        if !title.isEmpty { Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                    }
                }
                if all.isEmpty, !query.isEmpty { Text("Nothing has every word of “\(query)”.").foregroundStyle(.secondary) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .focused($listFocused)
            .onKeyPress(.return) { if let s = selection { model.open(s); return .handled }; return .ignored }
        }
        .page()
        .onAppear { filterFocused = true }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { hits = nil; return }
            try? await Task.sleep(for: .milliseconds(250))   // after a pause in typing
            guard !Task.isCancelled, let api = model.api else { return }
            if let found = try? await api.get("/api/conversations/search?q=\(q.urlQuery)", as: [Conversation].self), !Task.isCancelled { hits = found }
        }
    }
}



// MARK: - Skills and Principles: a list, and the open one beside it

/// The list on the left, the open item as a card on the right; the open item's tab joins the card, like a binder's
/// tab (0.38.5; the researcher chose B of three prototypes). Principles are numbered by rank and dragged to rerank. Skills,
/// Contexts and Voices (0.39.1) have a filter; a context's or a voice's card is its page from the server.
struct BinderPane: View {
    @Environment(AppModel.self) private var model
    let kind: String   // "principles" | "skills" | "contexts" | "voices"
    @Local private var filter = ""
    @FocusState private var listFocused: Bool

    /// One row: its id, name, the line under it.
    private struct Row { let id: String; let title: String; let sub: String }

    private func matches(_ t: String, _ sub: String) -> Bool {
        let f = filter.trimmingCharacters(in: .whitespaces)
        return f.isEmpty || t.localizedCaseInsensitiveContains(f) || sub.localizedCaseInsensitiveContains(f)
    }
    private var rows: [Row] {
        switch kind {
        case "principles":
            return model.principles.map { Row(id: $0.id, title: $0.name.isEmpty ? $0.text : $0.name, sub: $0.name.isEmpty ? "" : $0.text) }
        case "skills":
            return (model.skillOpen == "new" ? [Row(id: "new", title: "New skill", sub: "")] : [])
                + model.prompts.filter { matches($0.name, $0.summary) }.map { Row(id: $0.id, title: $0.name, sub: "/" + $0.slug) }
        case "contexts":
            return model.contexts.map { w -> Row in
                let n = model.projectConversations(w.id).count
                return Row(id: w.id, title: w.title, sub: n == 1 ? "1 conversation" : "\(n) conversations")
            }.filter { matches($0.title, "") }
        default:
            return model.voices.filter { matches($0.name, "") }
                .map { Row(id: $0.id, title: $0.name, sub: $0.nWorks == 1 ? "1 work" : "\($0.nWorks) works") }
        }
    }
    private var open: String? {
        switch kind {
        case "principles": return model.principleOpen
        case "skills": return model.skillOpen
        case "contexts": return model.contextOpen
        default: return model.voiceOpen
        }
    }
    private func select(_ id: String) {
        switch kind {
        case "principles": model.principleOpen = id
        case "skills": model.skillOpen = id
        case "contexts": model.contextOpen = id
        default: model.voiceOpen = id
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: -1) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    if kind == "principles" {
                        Text("Ranked: the higher one wins").font(.caption).foregroundStyle(.secondary)
                            .help("Stances Hoopoe holds in every answer and comment, in every conversation. Unlike a skill, a principle is never invoked: it is always on. Keep each short, and say what it rules out. Where two pull apart, the higher one wins. Drag one to change its rank.")
                        Spacer()
                    } else {
                        TextField("Filter", text: $filter).textFieldStyle(.plain).padding(.horizontal, 8).padding(.vertical, 4).fieldBox(radius: 6)
                    }
                    Button { add() } label: { Image(systemName: "plus").frame(width: 22, height: 20) }
                        .buttonStyle(.plain).fieldBox(radius: 6)
                        .help(["principles": "New principle", "skills": "Write a skill, or import a SKILL.md",
                               "contexts": "New context: library, vaults, web, a folder, whole or in part",
                               "voices": "New voice: an author's manner, from their works"][kind] ?? "New")
                }
                .padding(.trailing, 12)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                            row(i, r)
                        }
                    }
                    .padding(.top, 10)
                }
                .focusable().focused($listFocused).focusEffectDisabled()
                .onMoveCommand { d in   // ↑ ↓ go through the list, as in any Mac list
                    let ids = rows.map(\.id)
                    guard d == .up || d == .down, !ids.isEmpty else { return }
                    let i = open.flatMap { ids.firstIndex(of: $0) } ?? -1
                    select(ids[max(0, min(ids.count - 1, i + (d == .up ? -1 : 1)))])
                }
            }
            .frame(width: 230)
            .zIndex(1)   // the open tab covers the card's edge where they join
            card.binderCard(padded: kind == "principles" || kind == "skills")
        }
        .task(id: kind) {
            if kind == "principles" { await model.loadPrinciples() }
            // Nothing open (or what was open is gone): the first one.
            let ids = rows.map(\.id)
            if open == nil || (open != "new" && !ids.contains(open ?? "")), let first = ids.first(where: { $0 != "new" }) { select(first) }
        }
    }

    @ViewBuilder private func row(_ i: Int, _ r: Row) -> some View {
        let base = BinderRow(number: kind == "principles" ? i + 1 : nil, title: r.title, sub: r.sub, open: open == r.id) { select(r.id) }
        switch kind {
        case "principles":
            base.draggable(r.id)
                .dropDestination(for: String.self) { got, _ in
                    guard let from = got.first else { return false }
                    model.movePrinciple(from, to: r.id); return true
                }
                .contextMenu {
                    Button("Move Up") { model.movePrinciple(r.id, by: -1) }.disabled(i == 0)
                    Button("Move Down") { model.movePrinciple(r.id, by: 1) }.disabled(i == model.principles.count - 1)
                    Divider()
                    Button("Delete…", role: .destructive) { model.deletePrinciple(r.id) }
                }
        case "skills":
            base.contextMenu {
                if r.id != "new" {
                    Button("Use in This Conversation") { model.add(Attachment(type: "prompt", id: r.id)) }
                    Divider()
                    Button("Delete…", role: .destructive) { model.deleteSkill(r.id) }
                }
            }
        case "contexts":
            base.contextMenu {
                Button("New Conversation Here") { model.newConversation(inProject: r.id) }
                Button("Use in This Conversation") { model.setEnv(ContextChoice.use(model.env, context: r.id)) }
                Button(model.isPinned(project: r.id) ? "Unpin from the Sidebar" : "Pin to the Sidebar") { model.togglePin(project: r.id) }
                Divider()
                Button("Rename…") { model.renameContext(r.id) }
                Button("Delete…", role: .destructive) { model.deleteContext(r.id) }
            }
        default:
            base.contextMenu {
                Button("Use in This Conversation") { model.talk(withVoice: r.id) }
                Divider()
                Button("Delete…", role: .destructive) { model.deleteVoice(r.id) }
            }
        }
    }

    private func add() {
        switch kind {
        case "principles": model.newPrinciple()
        case "skills": PointerMenu.show([("New Skill…", { model.newSkill() }), ("Import Skill…", { model.importSkills() })])
        case "contexts": model.newContext()
        default: model.newVoice()
        }
    }

    @ViewBuilder private var card: some View {
        switch kind {
        case "principles":
            if let id = model.principleOpen, model.principles.contains(where: { $0.id == id }) { PrincipleEditor(id: id).id(id) }
            else { empty("No principles yet. Add one with +: a stance Hoopoe holds in every answer.") }
        case "skills":
            if model.skillOpen == "new" { SkillEditor(id: nil, prompt: nil).id("new") }
            else if let id = model.skillOpen, let p = model.prompts.first(where: { $0.id == id }) { SkillEditor(id: id, prompt: p).id(id) }
            else { empty("No skills yet. Write one with +, or import a SKILL.md.") }
        case "contexts":
            if let id = model.contextOpen, model.contexts.contains(where: { $0.id == id }), let url = model.webURL("context&id=\(id)") {
                WebPane(url: url, model: model, onClose: {}).id(id)
            } else { empty("No contexts yet. Make one with +: a named set of sources, whole or in part.") }
        default:
            if let id = model.voiceOpen, model.voices.contains(where: { $0.id == id }), let url = model.webURL("voice&id=\(id)") {
                WebPane(url: url, model: model, onClose: {}).id(id)
            } else { empty("No voices yet. Make one with +: an author's manner, from their works.") }
        }
    }
    private func empty(_ t: String) -> some View {
        Text(t).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// The card beside a Configure list (and Comments' page): the field's color, a hairline, round corners. A page
    /// from the server brings its own margins (padded: false).
    func binderCard(padded: Bool = false) -> some View {
        padding(padded ? 20 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Surface.field, in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)))
    }
}

/// One item in the list: a binder's tab when it's the open one (filled like the card, no line on the card's side).
struct BinderRow: View {
    let number: Int?
    let title: String
    let sub: String
    let open: Bool
    let select: () -> Void
    @Local private var hover = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let number {
                Text("\(number)").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 14, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title.isEmpty ? "Untitled" : title).lineLimit(1).foregroundStyle(title.isEmpty ? .secondary : .primary)
                if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7).padding(.leading, 10).padding(.trailing, 8)
        .background {
            if open {
                ZStack { TabShape().fill(Surface.field); TabShape().stroke(Color.primary.opacity(0.12)) }
            } else if hover {
                RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)).padding(.trailing, 12)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hover = $0 }
    }
}

/// A tab's outline, open on its right side, where it joins the card.
struct TabShape: Shape {
    func path(in r: CGRect) -> Path {
        let c: CGFloat = 9
        var p = Path()
        p.move(to: CGPoint(x: r.maxX, y: r.minY + 0.5))
        p.addLine(to: CGPoint(x: r.minX + c, y: r.minY + 0.5))
        p.addArc(center: CGPoint(x: r.minX + c, y: r.minY + c), radius: c - 0.5, startAngle: .degrees(-90), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: CGPoint(x: r.minX + 0.5, y: r.maxY - c))
        p.addArc(center: CGPoint(x: r.minX + c, y: r.maxY - c), radius: c - 0.5, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 0.5))
        return p
    }
}

/// A principle, as the card beside the list: its name, the stance, and what it rules out. Saved as you type.
struct PrincipleEditor: View {
    @Environment(AppModel.self) private var model
    let id: String
    @FocusState private var focused: Bool

    private func field(_ k: WritableKeyPath<Principle, String>) -> Binding<String> {
        Binding(get: { model.principles.first { $0.id == id }?[keyPath: k] ?? "" },
                set: { v in
                    guard let i = model.principles.firstIndex(where: { $0.id == id }), model.principles[i][keyPath: k] != v else { return }
                    model.principles[i][keyPath: k] = v
                    model.principlesEdited()
                })
    }

    var body: some View {
        let rank = (model.principles.firstIndex { $0.id == id } ?? 0) + 1
        VStack(alignment: .leading, spacing: 6) {
            Text("Principle \(rank) of \(model.principles.count)").font(.caption).foregroundStyle(.secondary).textCase(.uppercase)
            TextField("Name, e.g. Near before far", text: field(\.name))
                .textFieldStyle(.plain).font(.title2.weight(.semibold)).focused($focused)
            Text("The stance").font(.caption).foregroundStyle(.secondary).padding(.top, 10)
            TextField("e.g. Search my notes first, then what I've read, then the rest", text: field(\.text), axis: .vertical)
                .textFieldStyle(.plain).lineLimit(3...10).padding(8).fieldBox(radius: 8)
            Text("Rather than (what it rules out)").font(.caption).foregroundStyle(.secondary).padding(.top, 10)
            TextField("e.g. treating every source alike", text: field(\.not))
                .textFieldStyle(.plain).padding(8).fieldBox(radius: 8)
            HStack {
                Text(model.principlesStatus).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Delete…", role: .destructive) { model.deletePrinciple(id) }
            }
            .padding(.top, 10)
        }
        .onAppear { if model.principles.first(where: { $0.id == id })?.name.isEmpty ?? false { focused = true } }
    }
}
