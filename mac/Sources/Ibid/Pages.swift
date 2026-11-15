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
                Text("Settings").font(.headline).padding(.horizontal, 16).padding(.top, 44).padding(.bottom, 8)
                List(selection: Binding<String?>(get: { model.settingsTab }, set: { if let t = $0 { model.settingsTab = t } })) {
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
                if tab == "skills" {
                    SkillsSettings()
                } else if let url = model.webURL("settings&tab=\(tab)") {
                    WebPane(url: url, onChange: { model.webChanged() }, onClose: { model.settingsTab = nil }, onTyping: { model.webTyping = $0 })
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Surface.middle)
        }
        .frame(width: 900, height: 620)
        .background(EscCloses { model.settingsTab = nil })
        .onAppear { listFocused = true }
        .onExitCommand { model.settingsTab = nil }
    }
}

/// Settings → Skills: every installed skill; new, import, edit, delete.
struct SkillsSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Skills").font(.title3.weight(.semibold))
                Spacer()
                Button("Import…") { model.importSkills() }
                Button("New…") { model.newSkill() }
            }
            Text("Instructions written like a SKILL.md. Use one in a conversation from the sidebar's Skills or the Conversation menu.")
                .foregroundStyle(.secondary)
            List {
                ForEach(model.prompts) { p in
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name)
                            if !p.summary.isEmpty { Text(p.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        Spacer()
                        Button { model.editSkill(p.id) } label: { Image(systemName: "pencil") }.buttonStyle(.borderless).help("Edit")
                        Button { model.deleteSkill(p.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Delete")
                    }
                    .padding(.vertical, 3)
                }
                if model.prompts.isEmpty { Text("No skills installed yet.").foregroundStyle(.secondary) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
        .padding(.horizontal, 28)
        .padding(.top, 48)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct FeedbackWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let page = model.feedbackPage, let url = model.webURL(page) {
                WebPane(url: url, onChange: { model.webChanged() }, onClose: { model.feedbackPage = nil }, onTyping: { model.webTyping = $0 },
                        onSettings: { model.showSettings($0) })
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
private struct EscCloses: View {
    let action: () -> Void
    var body: some View {
        Button("", action: action).keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

// MARK: - pages opened from the sidebar

/// A clickable tile: an icon, a name, a line under it. Hover lifts it; ↵ or Space opens it when it has the keyboard.
struct Tile<Menu: View>: View {
    @Environment(AppModel.self) private var model
    let symbol: String
    let title: String
    let sub: String
    var dashed = false
    let open: () -> Void
    @ViewBuilder var menu: () -> Menu
    @Local private var hover = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                Symbol(symbol).font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 22, height: 22)
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(dashed ? Color.clear : (hover ? Surface.field : Surface.pane), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(dashed ? Color.secondary.opacity(0.5) : Color.primary.opacity(hover ? 0.18 : 0.08), style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : [])))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .contextMenu { menu() }
    }
}

private let tileColumns = [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 14)]

/// Configure: Voices, Contexts and Skills as tiles. A tile opens that voice's, context's or skill's setup.
struct ConfigurePage: View {
    @Environment(AppModel.self) private var model
    let tab: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("", selection: Binding(get: { tab }, set: { model.screen = .configure($0) })) {
                Text("Voices").tag("voices")
                Text("Contexts").tag("contexts")
                Text("Skills").tag("skills")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360)
            ScrollView {
                LazyVGrid(columns: tileColumns, alignment: .leading, spacing: 14) {
                    switch tab {
                    case "contexts":
                        Tile(symbol: "plus", title: "New context", sub: "A named set of sources", dashed: true, open: { model.newContext() }) { EmptyView() }
                        ForEach(model.contexts) { w in
                            Tile(symbol: KindIcon.context, title: w.title, sub: w.nItems == 1 ? "1 source" : "\(w.nItems) sources", open: { model.openContext(w.id) }) {
                                Button("Edit Sources…") { model.palette = .sources(w.id) }
                                Button("Rename…") { model.renameContext(w.id) }
                                Divider()
                                Button("Delete…", role: .destructive) { model.deleteContext(w.id) }
                            }
                        }
                    case "skills":
                        Tile(symbol: "plus", title: "New skill", sub: "Write one, or import a SKILL.md", dashed: true,
                             open: { PointerMenu.show([("New Skill…", { model.newSkill() }), ("Import Skill…", { model.importSkills() })]) }) { EmptyView() }
                        ForEach(model.prompts) { p in
                            Tile(symbol: KindIcon.skill, title: p.name, sub: p.summary, open: { model.editSkill(p.id) }) {
                                Button("Edit…") { model.editSkill(p.id) }
                                Divider()
                                Button("Delete…", role: .destructive) { model.deleteSkill(p.id) }
                            }
                        }
                    default:
                        Tile(symbol: "plus", title: "New voice", sub: "An author's manner, from their works", dashed: true, open: { model.newVoice() }) { EmptyView() }
                        ForEach(model.voices) { v in
                            Tile(symbol: KindIcon.voice, title: v.name, sub: v.nWorks == 1 ? "1 work" : "\(v.nWorks) works", open: { model.openVoice(v.id) }) {
                                Button("Use in This Conversation") { model.setControl("voice", v.id) }
                                Button("Open") { model.openVoice(v.id) }
                            }
                        }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .frame(maxWidth: 1100, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity)
    }
}

/// Projects: each context with the conversations that use it.
struct ProjectsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("A project is a context and the conversations that draw on it.").foregroundStyle(.secondary)
                LazyVGrid(columns: tileColumns, alignment: .leading, spacing: 14) {
                    Tile(symbol: "plus", title: "New project", sub: "Starts with a new context", dashed: true, open: { model.newContext() }) { EmptyView() }
                    ForEach(model.contexts) { w in
                        let n = model.projectConversations(w.id).count
                        Tile(symbol: "folder", title: w.title, sub: "\(n == 1 ? "1 conversation" : "\(n) conversations") · \(w.nItems) sources",
                             open: { model.go(.project(w.id)) }) {
                            Button("New Conversation Here") { model.newConversation(inProject: w.id) }
                            Button("Edit Sources…") { model.palette = .sources(w.id) }
                            Button("Rename…") { model.renameContext(w.id) }
                        }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// One project: its conversations, and a new one in it.
struct ProjectPage: View {
    @Environment(AppModel.self) private var model
    let id: String
    @Local private var selection: String? = nil

    var body: some View {
        let convs = model.projectConversations(id)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { model.newConversation(inProject: id) } label: { Label("New conversation", systemImage: "plus") }
                Button { model.openContext(id) } label: { Label { Text("Sources and setup") } icon: { Symbol(KindIcon.context) } }
                Spacer()
            }
            // Click (or ↵) opens a conversation; ↑↓ move.
            List(selection: $selection) {
                ForEach(convs) { c in
                    ConvRow(c: c, number: nil, highlighted: selection == c.id).tag(c.id)
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { model.open(c.id) })
                }
                if convs.isEmpty { Text("No conversations in this project yet.").foregroundStyle(.secondary) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .onKeyPress(.return) { if let s = selection { model.open(s); return .handled }; return .ignored }
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .frame(maxWidth: 900, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity)
    }
}

/// View all: every conversation, with a filter and the sort and filter menu.
struct AllConversationsPage: View {
    @Environment(AppModel.self) private var model
    @Local private var query = ""
    @Local private var selection: String? = nil
    @FocusState private var listFocused: Bool

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = model.visible(nil).filter { q.isEmpty || $0.title.lowercased().contains(q) }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter by title", text: $query).textFieldStyle(.plain)
                    .onKeyPress(.downArrow) { listFocused = true; return .handled }
                ViewMenu()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Surface.field, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
            Text(all.count == 1 ? "1 conversation" : "\(all.count) conversations").font(.caption).foregroundStyle(.secondary)
            // Click (or ↵) opens a conversation; ↑↓ move.
            List(selection: $selection) {
                ForEach(all) { c in
                    ConvRow(c: c, number: nil, highlighted: selection == c.id).tag(c.id)
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { model.open(c.id) })
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .focused($listFocused)
            .onKeyPress(.return) { if let s = selection { model.open(s); return .handled }; return .ignored }
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .frame(maxWidth: 900, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity)
    }
}
