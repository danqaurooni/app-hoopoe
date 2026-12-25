import AppKit
import SwiftUI

// MARK: - Settings and Feedback: windows over the app, like Claude's

struct SettingsWindow: View {
    @Environment(AppModel.self) private var model
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @Local private var query = ""

    var body: some View {
        let tab = model.settingsTab ?? "appearance"
        let q = query.trimmingCharacters(in: .whitespaces)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // As in System Settings: the search field just under the traffic lights, then the list. ⌘F goes to it.
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search", text: $query).textFieldStyle(.plain).focused($searchFocused)
                        .onSubmit { if let first = SettingsIndex.search(q).first { open(first) } }
                        .onExitCommand { if query.isEmpty { model.closeSettings() } else { query = "" } }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain).help("Clear")
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5).fieldBox()
                .padding(.horizontal, 10).padding(.top, 38).padding(.bottom, 6)
                Button("") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).hidden().frame(width: 0, height: 0)
                List(selection: Binding<String?>(get: { model.settingsTab }, set: { t in
                    query = ""   // a page chosen in the list shows, not the search's results
                    if let t, t != model.settingsTab { model.settingsFind = nil; model.leaveSettings { model.settingsTab = t } }
                })) {
                    ForEach(settingsPanes) { p in Label(p.title, systemImage: p.symbol).chosen(model.settingsTab == p.id, model.accent).tag(p.id) }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .focused($listFocused)
            }
            .frame(width: 200)
            .background(Surface.pane)
            Divider()
            Group {
                if !q.isEmpty {
                    SettingsResults(results: SettingsIndex.search(q), query: q, open: open)
                } else if tab == "hotkeys" {
                    HotkeysPane()   // native: a page in the window couldn't hear keys the menus take first
                } else if tab == "sound" {
                    SoundPane()     // native: the sounds play in the app
                } else if let url = model.webURL((tab == "corpus" ? "settings&tab=index&part=settings" : "settings&tab=\(tab)")
                                                 + (model.settingsFind.map { "&find=" + $0.urlQuery } ?? "")) {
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

    /// A search result: its page, its tab chosen and the setting flashed (web pages: &find=; the native ones read it).
    private func open(_ e: SettingEntry) {
        query = ""
        model.settingsFind = e.label
        if model.settingsTab != e.pane { model.leaveSettings { model.settingsTab = e.pane } }
    }
}

/// Settings' search results: each setting found, with where it is; a click opens it there.
struct SettingsResults: View {
    let results: [SettingEntry]
    let query: String
    let open: (SettingEntry) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Results for “\(query)”").font(.title2.weight(.semibold))
            if results.isEmpty {
                Text("No setting matches.").foregroundStyle(.secondary)
            } else {
                List(results) { e in
                    Button { open(e) } label: {
                        HStack {
                            Text(e.label)
                            Spacer()
                            Text((settingsPanes.first { $0.id == e.pane }?.title ?? e.pane) + " › " + e.tab).foregroundStyle(.secondary).font(.callout)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
            }
        }
        .padding(.horizontal, 28).padding(.top, 25).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    /// A section's page (0.44): its items as cards that open in place, one at a time (the page's own, from the server,
    /// as the Corpus's parts are). The page tells the app which card is open (cfgopen); the app asks for one by
    /// address (configureAsk: a card opened from elsewhere, or a new one), which loads the page again.
    var body: some View {
        Group {
            if let url = model.webURL("configure&section=\(tab)&open=\((model.configureAsk[tab] ?? "").urlQuery)") {
                // Opened at a card only when asked (a new one, or one chosen elsewhere); come back to a section and
                // its cards are all folded (0.44.20: the card open when you left opened again).
                WebPane(url: url, model: model, onClose: { model.closePage() }).id(tab)
                    .onDisappear { model.configureAsk[tab] = nil }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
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
                if convs.isEmpty { Text("No conversations use this scope yet.").foregroundStyle(.secondary) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .onKeyPress(.return) { if let s = selection { model.open(s); return .handled }; return .ignored }
        }
        .page()
    }

    private var projectButtons: some View {
        HStack(spacing: 10) {
            Button { model.newConversation(inProject: id) } label: { Label("New Conversation", systemImage: "plus") }
                .help("New conversation with this scope")
            Button { model.openContext(id) } label: { Label { Text("Sources and setup") } icon: { Symbol(KindIcon.context) } }
                .help("This scope's sources and settings")
            Spacer(minLength: 10)
            Button { model.togglePin(project: id) } label: {
                Label(model.isPinned(project: id) ? "Unpin" : "Pin", systemImage: model.isPinned(project: id) ? "pin.slash" : "pin")
            }
            .help(model.isPinned(project: id) ? "Take this scope off the sidebar" : "Keep this scope under Pinned in the sidebar")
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
/// (its items under it, + beside it); the others a line each with their count.
/// Principles are numbered by rank, and dragged to rerank.
struct ConfigureList: View {
    @Environment(AppModel.self) private var model
    static let sections: [(id: String, title: String)] = [("principles", "Principles"), ("skills", "Skills"), ("contexts", "Scopes"),
                                                         ("voices", "Voices")]

    /// The sections, as the Corpus lists its parts (0.44): the items are cards on the section's page, opened there.
    /// No counts; + at the right of a section while the pointer is over it.
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Self.sections, id: \.id) { sec in
                SectionRow(title: sec.title, on: model.screen == .configure(sec.id),
                           add: ["principles": "New principle", "skills": "New skill, or import a SKILL.md",
                                                               "contexts": "New scope", "voices": "New voice"][sec.id],
                           onAdd: { add(sec.id) }) { model.replacePage(.configure(sec.id)) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
    }

    private func add(_ tab: String) {
        switch tab {
        case "principles": model.newPrinciple()
        case "skills": PointerMenu.show([("New Skill", { model.newSkill() }), ("Import Skill…", { model.importSkills() })])
        case "contexts": model.newContext()
        default: model.newVoice()
        }
    }
}

/// A section of Configure in the sidebar: its name, and + at the right while the pointer is over it.
struct SectionRow: View {
    let title: String
    let on: Bool
    let add: String?
    let onAdd: () -> Void
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(1)
            Spacer(minLength: 4)
            if let add {
                Button(action: onAdd) { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 18) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(add)
                    .opacity(hover ? 1 : 0)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(on ? Color.primary.opacity(0.09) : hover ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hover = $0 }
    }
}

/// The sidebar in the Corpus space: the parts of the index (Sources, Model, Snapshots, Log); its state is on the page.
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

