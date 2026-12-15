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

/// The Configure space's middle (0.40): the item chosen in the sidebar's list (ConfigureList), whole. Principles and
/// skills are edited here; a context's or a voice's page, and Comments, come from the server.
struct ConfigureDetail: View {
    @Environment(AppModel.self) private var model
    let tab: String

    var body: some View {
        Group {
            switch tab {
            case "principles":
                if let id = model.principleOpen, model.principles.contains(where: { $0.id == id }) { PrincipleEditor(id: id).id(id).page(maxWidth: 760) }
                else { empty("No principles yet. Add one with + beside Principles: a stance Hoopoe holds in every answer.") }
            case "skills":
                if model.skillOpen == "new" { SkillEditor(id: nil, prompt: nil).id("new").page(maxWidth: 900) }
                else if let id = model.skillOpen, let p = model.prompts.first(where: { $0.id == id }) { SkillEditor(id: id, prompt: p).id(id).page(maxWidth: 900) }
                else { empty("No skills yet. Write one with + beside Skills, or import a SKILL.md.") }
            case "contexts":
                if let id = model.contextOpen, model.contexts.contains(where: { $0.id == id }), let url = model.webURL("context&id=\(id)") {
                    WebPane(url: url, model: model, onClose: { model.closePage() }).id(id)
                } else { empty("No contexts yet. Make one with + beside Contexts: a named set of sources, whole or in part.") }
            case "voices":
                if let id = model.voiceOpen, model.voices.contains(where: { $0.id == id }), let url = model.webURL("voice&id=\(id)") {
                    WebPane(url: url, model: model, onClose: { model.closePage() }).id(id)
                } else { empty("No voices yet. Make one with + beside Voices: an author's manner, from their works.") }
            default:   // Comments: one page
                if let url = model.webURL("settings&tab=commentary") { WebPane(url: url, model: model, onClose: { model.closePage() }).id(tab) }
                else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        }
        .task(id: tab) {
            if tab == "principles" { await model.loadPrinciples() }
            // Nothing open (or what was open is gone): the first one.
            let ids = model.configureRows(tab).map(\.id)
            if let o = model.configureOpen(tab), o == "new" || ids.contains(o) { return }
            if let first = ids.first { model.configureSelect(tab, first) }
        }
    }
    private func empty(_ t: String) -> some View {
        Text(t).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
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



// MARK: - the Configure space's list (0.40)

/// The sidebar in the Configure space: Principles, Skills, Contexts, Voices and Comments, one section open at a time
/// (its items under it, + beside it); the others a line each with their count. Comments is one page: no items.
/// Principles are numbered by rank, and dragged to rerank.
struct ConfigureList: View {
    @Environment(AppModel.self) private var model
    static let sections: [(id: String, title: String)] = [("principles", "Principles"), ("skills", "Skills"), ("contexts", "Contexts"),
                                                         ("voices", "Voices"), ("comments", "Comments")]
    private var openTab: String { if case .configure(let t) = model.screen { return t }; return model.lastConfigure }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Self.sections, id: \.id) { sec in
                    let isOpen = sec.id == openTab
                    let rows = model.configureRows(sec.id)
                    SideRow(title: sec.title, trailing: isOpen || sec.id == "comments" ? nil : "\(rows.count)",
                            on: isOpen && sec.id == "comments", heading: true, open: isOpen) {
                        model.replacePage(.configure(sec.id))
                    }
                    .overlay(alignment: .trailing) {
                        if isOpen && sec.id != "comments" {
                            Button { add(sec.id) } label: { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 20) }
                                .buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 4)
                                .help(["principles": "New principle", "skills": "Write a skill, or import a SKILL.md",
                                       "contexts": "New context", "voices": "New voice"][sec.id] ?? "New")
                        }
                    }
                    if isOpen && sec.id != "comments" {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                            item(sec.id, i, r).padding(.leading, 14)
                        }
                        Color.clear.frame(height: 6)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
        }
    }

    @ViewBuilder private func item(_ tab: String, _ i: Int, _ r: ConfigRow) -> some View {
        let base = SideRow(title: r.title, number: tab == "principles" ? i + 1 : nil, on: model.configureOpen(tab) == r.id && model.screen == .configure(tab)) {
            model.configureSelect(tab, r.id)
        }
        switch tab {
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
                Button("Edit Sources…") { model.palette = .sources(r.id) }
                Button("Rename…") { model.renameContext(r.id) }
                if model.contexts.first(where: { $0.id == r.id })?.nChanged ?? 0 > 0 {
                    Button("Restore to Its Tags…") { model.restoreContext(r.id) }
                }
                Divider()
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

    private func add(_ tab: String) {
        switch tab {
        case "principles": model.newPrinciple()
        case "skills": PointerMenu.show([("New Skill…", { model.newSkill() }), ("Import Skill…", { model.importSkills() })])
        case "contexts": model.newContext()
        default: model.newVoice()
        }
    }
}

/// The sidebar in the Corpus space: the parts of the index (Overview, Sources, Model, Snapshots, Log), its state above.
struct CorpusList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(AppModel.corpusParts, id: \.id) { p in
                SideRow(title: p.title, symbol: p.symbol,
                        trailing: p.id == "log" && model.jobRunning ? "\(Int(model.jobPct ?? 0))%" : nil,
                        on: model.screen == .corpus(p.id)) { model.replacePage(.corpus(p.id)) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
    }
}

/// A row of the Configure and Corpus lists: the same look as a conversation's row (a soft fill when chosen).
struct SideRow: View {
    let title: String
    var symbol: String? = nil
    var number: Int? = nil
    var trailing: String? = nil
    var on = false
    var heading = false   // a section of Configure: muted, unless open
    var open = false
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 16) }
            if let number { Text("\(number)").font(.caption).monospacedDigit().foregroundStyle(.tertiary).frame(width: 12, alignment: .trailing) }
            Text(title.isEmpty ? "Untitled" : title).lineLimit(1)
                .fontWeight(heading && open ? .semibold : .regular)
                .foregroundStyle(heading && !open ? .secondary : .primary)
            Spacer(minLength: 4)
            if let trailing { Text(trailing).font(.caption).monospacedDigit().foregroundStyle(.tertiary) }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(on ? Color.primary.opacity(0.09) : hover ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hover = $0 }
    }
}

/// A principle, in the Configure space's middle: its name and the stance. Saved as you type.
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
