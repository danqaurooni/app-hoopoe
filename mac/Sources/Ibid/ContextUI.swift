import SwiftUI
import AppKit
import UniformTypeIdentifiers

// The conversation's voice and context, at the top right of the window (and in the New conversation sheet):
// the voice as its icon and name; the context as a lopsided spiderweb, with a small dot when it isn't simply the
// whole library. The context's popover is one strip: Library, Vaults, Web (a preset, each whole) | saved contexts
// (the floppy disk) | a new context (+), which opens the context editor and comes back with it chosen.

/// The lopsided web ("F · Leaning"), drawn from the same numbers as the prototype, so it looks the same.
struct SpiderWeb: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24, ox = rect.minX, oy = rect.minY
        var seed: Int64 = 29
        func rnd() -> Double { seed = (seed * 16807) % 2147483647; return Double(seed - 1) / 2147483646 }
        let hub = (14.0, 12.0)
        let spokes: [(Double, Double)] = [(-100, 9), (-50, 8), (0, 7), (50, 8), (100, 9), (150, 12.5), (200, 12), (245, 10.5)]
        let rings = [0.3, 0.6, 0.9], sag = 0.8
        let pts = spokes.map { (a, l) -> (Double, Double, Double) in let t = a * .pi / 180; return (cos(t), sin(t), l) }
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var path = Path()
        for (x, y, l) in pts { path.move(to: p(hub.0, hub.1)); path.addLine(to: p(hub.0 + x * l, hub.1 + y * l)) }
        for f in rings {
            let P = pts.map { (x, y, l) -> (Double, Double) in let k = f * (0.85 + 0.3 * rnd()); return (hub.0 + x * l * k, hub.1 + y * l * k) }
            for i in 0..<P.count {
                let a = P[i], b = P[(i + 1) % P.count], mx = (a.0 + b.0) / 2, my = (a.1 + b.1) / 2, sg = sag * (0.6 + 0.8 * rnd())
                let qx = hub.0 + (mx - hub.0) * (1 - 0.22 * sg), qy = hub.1 + (my - hub.1) * (1 - 0.22 * sg) + 0.6 * sg * rnd()
                path.move(to: p(a.0, a.1))
                path.addQuadCurve(to: p(b.0, b.1), control: p(qx, qy))
            }
        }
        return path
    }
}

struct WebIcon: View {
    var size: CGFloat = 17
    var dot = false
    var body: some View {
        SpiderWeb().stroke(style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if dot {   // small, outside the web's lower-right corner, ringed so it never touches a thread
                    Circle().fill(Color.accentColor).frame(width: size >= 20 ? 5 : 4, height: size >= 20 ? 5 : 4)
                        .background(Circle().fill(Surface.middle).frame(width: size >= 20 ? 8 : 7, height: size >= 20 ? 8 : 7))
                        .offset(x: 3, y: 2)
                }
            }
    }
}

/// Context choices as pure functions on a list of attachments (the live conversation's, or the sheet's draft).
enum ContextChoice {
    static let presets = ["library", "vault", "web"]
    /// A preset: the whole library, vaults, web, each on or off; choosing one leaves any saved context.
    static func toggle(_ env: [Attachment], _ type: String) -> [Attachment] {
        let rest = env.filter { $0.type != "context" }
        return rest.contains { $0.type == type } ? rest.filter { $0.type != type } : rest + [Attachment(type: type)]
    }
    /// A saved context: in place of the presets and any other context.
    static func use(_ env: [Attachment], context id: String) -> [Attachment] {
        env.filter { !presets.contains($0.type) && $0.type != "context" } + [Attachment(type: "context", id: id)]
    }
    static func context(_ env: [Attachment]) -> String? { env.first { $0.type == "context" }?.id }
    static func isDefault(_ env: [Attachment]) -> Bool {
        context(env) == nil && Set(env.filter { presets.contains($0.type) }.map(\.type)) == ["library"]
    }
}

/// The strip: [Library][Vaults][Web] | [saved ▾] | [+].
struct ContextStrip: View {
    @Environment(AppModel.self) private var model
    let env: [Attachment]
    var padded = true        // in its popover; not in a sheet's row
    let set: ([Attachment]) -> Void

    var body: some View {
        let saved = ContextChoice.context(env)
        HStack(spacing: 5) {
            ForEach(ContextChoice.presets, id: \.self) { k in
                let on = saved == nil && env.contains { $0.type == k }
                let l = model.label(Attachment(type: k))
                Button { set(ContextChoice.toggle(env, k)) } label: {
                    StripTile(on: on) { if k == "vault" { VaultGlyph() } else { Image(systemName: l.symbol) } }
                }
                .buttonStyle(.plain)
                .focusable()   // Tab reaches it (from the sheet's fields), Space turns it on or off
                .onKeyPress(.space) { set(ContextChoice.toggle(env, k)); return .handled }
                .help(k == "library" ? "Library: your whole Zotero library" : k == "vault" ? "Vaults: your notes" : "Web")
            }
            Divider().frame(height: 26)
            Menu {
                ForEach(model.contexts) { w in
                    Button { set(ContextChoice.use(env, context: w.id)) } label: {
                        if saved == w.id { Label(w.title, systemImage: "checkmark") } else { Text(w.title) }
                    }
                }
                if model.contexts.isEmpty { Text("No saved contexts yet") }
            } label: {
                StripTile(on: saved != nil, wide: true) {
                    HStack(spacing: 3) { FloppyGlyph().stroke(style: StrokeStyle(lineWidth: 1.4, lineJoin: .round)).frame(width: 15, height: 15)
                                         Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)) }
                }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help(saved.flatMap { id in model.contexts.first { $0.id == id }?.title } ?? "A saved context")
            Divider().frame(height: 26)
            Button { model.newContextThen { id in set(ContextChoice.use(env, context: id)) } } label: {
                StripTile(on: false, dashed: true) { Image(systemName: "plus") }
            }
            .buttonStyle(.plain)
            .focusable()
            .onKeyPress(.space) { model.newContextThen { id in set(ContextChoice.use(env, context: id)) }; return .handled }
            .help("New context")
        }
        .padding(padded ? 7 : 0)
    }
}

struct StripTile<C: View>: View {
    @Environment(AppModel.self) private var model
    let on: Bool
    var wide = false
    var dashed = false
    var fit = false          // as wide as its content (an icon and a name, as in the Project and Voice menus)
    @ViewBuilder let content: () -> C
    var body: some View {
        content()
            .font(.system(size: fit ? 12 : 15))
            .foregroundStyle(on ? model.accent : dashed ? model.accent : Color.secondary)
            .padding(.horizontal, fit ? 10 : 0)
            .frame(width: fit ? nil : wide ? 50 : 38, height: 36)
            .frame(minWidth: 38)
            .background(RoundedRectangle(cornerRadius: 9).fill(on || dashed ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? model.accent : Color.primary.opacity(0.12),
                                                                     style: StrokeStyle(lineWidth: 1.5, dash: dashed ? [3, 2] : [])))
            .contentShape(Rectangle())
    }
}

/// The web in the title bar (and in the sheet): its popover holds the strip.
struct ContextButton: View {
    @Environment(AppModel.self) private var model
    let env: [Attachment]
    let set: ([Attachment]) -> Void
    @Local private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            WebIcon(size: 20, dot: !ContextChoice.isDefault(env))
                .foregroundStyle(.primary.opacity(0.8))
                .frame(width: 36, height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(shown ? Color.primary.opacity(0.08) : .clear))
                .hoverHighlight()
        }
        .buttonStyle(.plain)
        .help("Context: " + model.contextSummary(env))
        .popover(isPresented: $shown, arrowEdge: .bottom) { ContextStrip(env: env, set: set).environment(model) }
    }
}

/// The voice in the title bar: its icon and name; a menu of voices.
struct VoiceButton: View {
    @Environment(AppModel.self) private var model
    let voice: String
    let set: (String) -> Void
    var body: some View {
        Menu {
            Picker("Voice", selection: Binding(get: { voice }, set: { set($0) })) {
                Text("Neutral").tag("")
                ForEach(model.voices) { v in Text(v.name).tag(v.id) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "person.wave.2")
                Text(model.voiceName(voice)).lineLimit(1).truncationMode(.tail).frame(maxWidth: 160, alignment: .leading).fixedSize()
            }
            .font(.system(size: 13.5))
            .foregroundStyle(.primary.opacity(0.8))
            .padding(.horizontal, 7).frame(height: 30)
            .hoverHighlight()
        }
        .plainMenu()
        .help("Voice: " + model.voiceName(voice))
    }
}

/// A labeled step of the New conversation and New project sheets: "1 Name", then what it asks for.
private struct SheetRow<C: View>: View {
    let n: Int
    let label: String
    var top = false
    @ViewBuilder let content: () -> C
    var body: some View {
        HStack(alignment: top ? .top : .center, spacing: 10) {
            HStack(spacing: 6) {
                Text("\(n)").monospacedDigit().frame(width: 10, alignment: .trailing)
                Text(label)
            }
            .font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            .padding(.top, top ? 4 : 0)
            content()
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
    }
}

/// A menu drawn as one of the context strip's tiles (as its saved-contexts tile): an icon, a name, a chevron.
private struct TileMenu<M: View>: View {
    let on: Bool
    let symbol: String
    let title: String
    let help: String
    @ViewBuilder let items: () -> M
    var body: some View {
        Menu { items() } label: {
            StripTile(on: on, fit: true) {
                HStack(spacing: 5) {
                    Image(systemName: symbol).font(.system(size: 13))
                    Text(title).lineLimit(1).truncationMode(.tail).frame(maxWidth: 180, alignment: .leading).fixedSize()
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                }
            }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(help)
    }
}

/// The dashed + tile, as the strip's New context.
private struct NewTile: View {
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { StripTile(on: false, dashed: true) { Image(systemName: "plus") } }
            .buttonStyle(.plain).help(help)
    }
}

/// New conversation, step by step (prototype newsheets4.html): Name, Project (optional), Voice, Context.
/// Choosing a project sets the context to the project's; it can still be changed.
/// Both sheets are as wide as their Context row (label, then the strip's tiles), nothing more.
let sheetWidth: CGFloat = 362   // 16 + 84 label + 10 + 234 strip (3×38 + 1 + 50 + 1 + 38 + 6×5) + 16

struct NewConversationSheet: View {
    static let width = sheetWidth
    @Environment(AppModel.self) private var model
    @Local private var name = ""
    @Local private var voice = ""
    @Local private var env: [Attachment] = [.library]
    @Local private var project: String? = nil
    @Local private var fromProject = false
    @Local private var makingProject = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        let p = model.projects.first { $0.id == project }
        VStack(alignment: .leading, spacing: 0) {
            SheetRow(n: 1, label: "Name") {
                TextField("Name the conversation", text: $name)
                    .textFieldStyle(.plain).font(.system(size: 14, weight: .semibold))
                    .focused($nameFocused).onSubmit { start() }
            }
            Divider()
            SheetRow(n: 2, label: "Project") {
                HStack(spacing: 5) {
                    TileMenu(on: p != nil, symbol: p == nil ? "folder" : "folder.fill", title: p?.name ?? "None",
                             help: p.map { "Project: \($0.name)" } ?? "Put it in a project") {
                        Button { choose(nil) } label: { if project == nil { Label("None", systemImage: "checkmark") } else { Text("None") } }
                        if !model.projects.isEmpty { Divider() }
                        ForEach(model.projects) { q in
                            Button { choose(q.id) } label: { if project == q.id { Label(q.name, systemImage: "checkmark") } else { Text(q.name) } }
                        }
                    }
                    Divider().frame(height: 26)
                    NewTile(help: "New project") { makingProject = true }
                }
            }
            Divider()
            SheetRow(n: 3, label: "Voice") {
                TileMenu(on: !voice.isEmpty, symbol: "person.wave.2", title: model.voiceName(voice), help: "Voice: " + model.voiceName(voice)) {
                    Picker("Voice", selection: $voice) {
                        Text("Neutral").tag("")
                        ForEach(model.voices) { v in Text(v.name).tag(v.id) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                }
            }
            Divider()
            SheetRow(n: 4, label: "Context") {
                ContextStrip(env: env, padded: false) { env = $0; fromProject = false }
            }
            if fromProject, let p {
                Label("\(p.name)’s context", systemImage: "folder.fill").font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 94).padding(.bottom, 4)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { model.newConversationSheet = false }.keyboardShortcut(.cancelAction)
                Button("Start") { start() }.keyboardShortcut(.defaultAction)
            }
            .padding(.top, 10)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(width: Self.width)
        .onAppear {
            env = model.lastNewEnv
            voice = model.controls.voice
            if let pid = model.newConversationProject { choose(pid) }
            nameFocused = true
        }
        .sheet(isPresented: $makingProject) {
            NewProjectSheet { id in makingProject = false; if let id { choose(id) } }.environment(model).tint(model.accent)
        }
    }

    private func choose(_ pid: String?) {
        project = pid
        if let ctx = model.projects.first(where: { $0.id == pid })?.context, !ctx.isEmpty { env = ctx; fromProject = true }
        else if pid == nil, fromProject { env = model.lastNewEnv; fromProject = false }
    }

    private func start() {
        model.newConversationSheet = false
        if !fromProject { model.lastNewEnv = env }
        model.startConversation(name: name, description: "", voice: voice, env: env, project: project)
    }
}

/// New project: Name, Description, Context (its new conversations start there).
struct NewProjectSheet: View {
    static let width = sheetWidth
    @Environment(AppModel.self) private var model
    let done: (String?) -> Void
    @Local private var name = ""
    @Local private var about = ""
    @Local private var env: [Attachment] = [.library]
    @Local private var busy = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetRow(n: 1, label: "Name") {
                TextField("Name the project", text: $name)
                    .textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).focused($nameFocused)
            }
            Divider()
            SheetRow(n: 2, label: "Description", top: true) {
                // A text field, not a text editor: Tab moves on to Context instead of typing a tab.
                TextField("What it's about. Every conversation in it gets this.", text: $about, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(3, reservesSpace: true)
            }
            Divider()
            SheetRow(n: 3, label: "Context") { ContextStrip(env: env, padded: false) { env = $0 } }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Create") { create() }.keyboardShortcut(.defaultAction)
                    .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 10)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(width: Self.width)
        .onAppear { env = model.lastNewEnv; nameFocused = true }
    }

    private func create() {
        busy = true
        Task {
            let id = await model.createProject(name: name, description: about, env: env)
            busy = false
            done(id)
        }
    }
}

/// A tile in the sidebar's top row (New conversation, Search, Configure), as Arc and Dia have them.
struct SideTile: View {
    @Environment(AppModel.self) private var model
    let symbol: String
    let help: String
    let key: String?
    let active: Bool
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .regular))
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? model.accent.opacity(0.25) : Color.primary.opacity(hover ? 0.1 : 0.055)))
                .overlay(alignment: .topTrailing) { if model.cmdHeld, let key { ShortcutBadge(text: key).padding(3) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help + (key.map { " (\($0))" } ?? ""))
    }
}

extension AppModel {
    /// What a context choice draws on, in a few words ("Library, Web", or a saved context's name).
    func contextSummary(_ env: [Attachment]) -> String {
        if let id = ContextChoice.context(env) { return contexts.first { $0.id == id }?.title ?? "A saved context" }
        let on = ContextChoice.presets.filter { k in env.contains { $0.type == k } }
            .map { ["library": "Library", "vault": "Vaults", "web": "Web"][$0]! }
        return on.isEmpty ? "No sources: Claude alone" : on.joined(separator: ", ")
    }

    /// The New conversation sheet (⌘N, the + tile); from a project, already in it.
    func askNewConversation(project: String? = nil) {
        newConversationProject = project
        newConversationSheet = true
    }

    /// Start: a conversation made with its name, description, voice and context, opened, the question box ready.
    func startConversation(name: String, description: String, voice: String, env: [Attachment], project: String? = nil) {
        guard let api else { return }
        Task {
            var c = controls.dict
            c["voice"] = voice
            do {
                let made = try await api.call("/api/conversations", body: ["title": name, "description": description,
                                                                           "context": env.map(\.dict), "controls": c,
                                                                           "project": project ?? ""] as [String: Any])
                if let project { projectsOpen.insert(project) }
                await loadConversations()
                if let id = made["id"] as? String { open(id) }
                focusAsk += 1
            } catch {
                notify("Couldn't start the conversation: \(error.localizedDescription)", .error)
            }
        }
    }

    /// New context… from a context popover: the editor opens over the window; Save and Use comes back here with it.
    func newContextThen(_ use: @escaping (String) -> Void) {
        guard let url = webURL("newcontext&return=1&panel=1") else { return }
        contextSavedThen = use
        Panels.shared.show("newcontext", model: self, windowButtons: true, onClose: { [weak self] in self?.contextSavedThen = nil }) {
            WebPane(url: url, model: self, onClose: { Panels.shared.close("newcontext") })
                .frame(width: 640, height: min(700, (NSScreen.main?.visibleFrame.height ?? 800) - 80))
        }
    }

    /// The context editor saved a new context.
    func contextSaved(_ id: String) {
        Task {
            await reloadAll()
            if let use = contextSavedThen {
                contextSavedThen = nil
                Panels.shared.close("newcontext")
                use(id)
            }
        }
    }
}

/// Saved contexts: a floppy disk (Apple's symbols have none), drawn as a line icon.
struct FloppyGlyph: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height) / 24
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
        var path = Path()
        path.move(to: p(4, 3.5)); path.addLine(to: p(16.5, 3.5)); path.addLine(to: p(20.5, 7.5))
        path.addLine(to: p(20.5, 20.5)); path.addLine(to: p(3.5, 20.5)); path.addLine(to: p(3.5, 4)); path.closeSubpath()
        path.addRect(CGRect(origin: p(7.5, 3.5), size: CGSize(width: 8 * s, height: 5 * s)))      // the shutter
        path.addRect(CGRect(origin: p(6.5, 12.5), size: CGSize(width: 11 * s, height: 8 * s)))    // the label
        return path
    }
}

// MARK: - projects

extension AppModel {
    func loadProjects() async {
        guard let api else { return }
        if let list = try? await api.get("/api/projects", as: [Project].self) { projects = list }
    }
    func openProject(_ id: String) { go(.web("project&id=\(id)")) }
    func isProjectPage(_ id: String) -> Bool { if case .web(let e) = screen { return e == "project&id=\(id)" }; return false }
    /// The New project sheet; Create opens the new project's page.
    func newProject() { newProjectSheet = true }
    func createProject(name: String, description: String, env: [Attachment]) async -> String? {
        do {
            let r = try await api?.call("/api/projects", body: ["name": name, "description": description,
                                                                "context": env.map(\.dict)] as [String: Any])
            await loadProjects()
            guard let id = r?["id"] as? String else { return nil }
            projectsOpen.insert(id)
            return id
        } catch { fail(error); return nil }
    }
    func renameProject(_ id: String) {
        guard let p = projects.first(where: { $0.id == id }), let t = ask("Rename the project", value: p.name) else { return }
        Task { _ = try? await api?.call("/api/projects/\(id)", method: "PATCH", body: ["name": t]); await loadProjects() }
    }
    func deleteProject(_ id: String) {
        guard let p = projects.first(where: { $0.id == id }) else { return }
        let a = NSAlert()
        a.messageText = "Delete the project “\(p.name)”?"
        a.informativeText = "Its instructions, files and memory go. Its conversations stay, outside any project."
        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
        a.buttons.first?.hasDestructiveAction = true
        guard a.runModal() == .alertFirstButtonReturn else { return }
        Task { _ = try? await api?.call("/api/projects/\(id)", method: "DELETE"); await reloadAll() }
    }
    /// A conversation into a project (nil: out of any).
    func move(_ cid: String, toProject pid: String?) {
        Task {
            await patch(cid, ["project": pid ?? ""])
            await loadConversations()
            if let pid { projectsOpen.insert(pid) }
        }
    }
    func conversations(inProject pid: String) -> [Conversation] {
        conversations.filter { $0.project == pid && !$0.isDeleted && !$0.archived }.sorted { $0.time > $1.time }
    }
    /// Files for a project, chosen in an open panel, read like a conversation's attachments.
    func addProjectFiles(_ pid: String) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Add text, Markdown or PDF files to the project"
        guard panel.runModal() == .OK, let api else { return }
        Task {
            var files = (projects.first { $0.id == pid }?.files ?? []).map { ["id": $0.id, "name": $0.name ?? ""] }
            for url in panel.urls {
                guard let data = try? Data(contentsOf: url) else { continue }
                var body: [String: Any] = ["name": url.lastPathComponent]
                if url.pathExtension.lowercased() == "pdf" { body["base64"] = data.base64EncodedString() }
                else { body["text"] = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self) }
                if let r = try? await api.call("/api/files", body: body), let id = r["id"] as? String {
                    files.append(["id": id, "name": r["name"] as? String ?? url.lastPathComponent])
                }
            }
            _ = try? await api.call("/api/projects/\(pid)", method: "PATCH", body: ["files": files])
            await loadProjects()
            webChanged()
        }
    }
}

/// The sidebar's Projects: folders that open to show their conversations; the name opens the project's page.
struct ProjectFolder: View {
    @Environment(AppModel.self) private var model
    let p: Project
    @Local private var hover = false

    var body: some View {
        let open = model.projectsOpen.contains(p.id)
        HStack(spacing: 6) {
            Button {
                withAnimation(.snappy(duration: 0.18)) { if open { model.projectsOpen.remove(p.id) } else { model.projectsOpen.insert(p.id) } }
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help(open ? "Hide its conversations" : "Show its conversations")
            Image(systemName: open ? "folder" : "folder.fill").foregroundStyle(.secondary).frame(width: 16)
            Text(p.name).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(model.isProjectPage(p.id) ? model.accent.opacity(0.3) : hover ? Color.primary.opacity(0.065) : .clear)
                .padding(.horizontal, -8).padding(.vertical, -4)
        }
        .onTapGesture { model.openProject(p.id) }
        .help("Open “\(p.name)”")
        .contextMenu {
            Button("Open") { model.openProject(p.id) }
            Button("New Conversation in This Project") { model.askNewConversation(project: p.id) }
            Divider()
            Button("Rename…") { model.renameProject(p.id) }
            Button("Delete…", role: .destructive) { model.deleteProject(p.id) }
        }
        .dropDestination(for: String.self) { ids, _ in ids.forEach { model.move($0, toProject: p.id) }; return !ids.isEmpty }
    }
}


// MARK: - Markdown export

extension AppModel {
    /// The conversation as a Markdown file: its name, project and date, each question and answer, each answer's sources.
    func exportMarkdown(_ cid: String) {
        guard let c = conversations.first(where: { $0.id == cid }), let api else { return }
        Task {
            do {
                let msgs = try await api.get("/api/conversations/\(cid)/messages", as: [ChatMessage].self)
                let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: c.time), dateStyle: .long, timeStyle: .none)
                var md = "# \(c.title)\n\n"
                var meta: [String] = []
                if let pid = c.project, let p = projects.first(where: { $0.id == pid }) { meta.append("Project: \(p.name)") }
                meta.append(date)
                md += "*" + meta.joined(separator: " · ") + "*\n\n"
                for m in msgs {
                    if m.role == "user" {
                        md += "---\n\n## " + m.content.replacingOccurrences(of: "\n", with: " ") + "\n\n"
                    } else {
                        md += m.content.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n"
                        if let src = m.run?.sources, !src.isEmpty {
                            md += "**Sources**\n\n" + src.map { s in
                                let who = [s.authors, s.year].filter { !$0.isEmpty }.joined(separator: " ")
                                let pages = s.pages.isEmpty ? "" : ", p. " + s.pages.joined(separator: ", ")
                                return "- " + (who.isEmpty ? "" : who + ", ") + "*\(s.title)*" + pages
                            }.joined(separator: "\n") + "\n\n"
                        }
                    }
                }
                let panel = NSSavePanel()
                panel.nameFieldStringValue = c.title.replacingOccurrences(of: "/", with: "-") + ".md"
                panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
                panel.message = "Export the conversation as Markdown"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try md.write(to: url, atomically: true, encoding: .utf8)
                notify("Exported “\(c.title)” to \(url.lastPathComponent)", .ok)
            } catch { fail(error) }
        }
    }
}


// MARK: - the conversation's summary (prototype summary5.html, layout C)

extension AppModel {
    /// ↻: write the summary again now.
    func resummarize() {
        guard let cid = currentID, let api, !summarizing else { return }
        summarizing = true
        Task {
            struct S: Decodable { let summary: ConvSummary? }
            if let s = try? await api.send("/api/conversations/\(cid)/summary", method: "POST", as: S.self), currentID == cid, let v = s.summary { summary = v }
            summarizing = false
        }
    }
}

/// Under the ribbon: two pages, Abstract and Structure, swiped (two fingers or a drag) or chosen with the dots.
struct SummaryPanel: View {
    @Environment(AppModel.self) private var model
    let s: ConvSummary
    @Local private var drag: CGFloat = 0
    @Local private var hovering = false
    @Local private var monitor: Any? = nil
    @Local private var swipe: CGFloat = 0
    @Local private var locked = false

    var body: some View {
        let page = min(max(model.summaryPage, 0), 1)
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 8) {
                GeometryReader { g in
                    HStack(alignment: .top, spacing: 0) {
                        abstract.frame(width: g.size.width, alignment: .topLeading)
                        structure.frame(width: g.size.width, alignment: .topLeading)
                    }
                    .offset(x: -CGFloat(page) * g.size.width + drag)
                    .animation(.spring(response: 0.3, dampingFraction: 0.9), value: page)
                }
                .frame(height: height(page))
                .clipped()
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 12)
                    .onChanged { drag = $0.translation.width }
                    .onEnded { v in
                        let dx = v.translation.width
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
                            drag = 0
                            if dx < -50 { model.summaryPage = 1 } else if dx > 50 { model.summaryPage = 0 }
                        }
                    })
                HStack(spacing: 6) {
                    ForEach(0..<2, id: \.self) { i in
                        Circle().fill(Color.primary.opacity(i == page ? 0.55 : 0.18)).frame(width: 6, height: 6)
                            .contentShape(Rectangle().inset(by: -4))
                            .onTapGesture { withAnimation { model.summaryPage = i } }
                            .help(i == 0 ? "Abstract" : "Structure")
                    }
                }
                Text(footer).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)   // the whole width of the pane
            IconButton(model.summarizing ? "hourglass" : "arrow.clockwise", help: "Summarize again") { model.resummarize() }
                .disabled(model.summarizing)
        }
        .padding(.leading, 22).padding(.trailing, 16).padding(.top, 2).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { hovering = $0 }
        .onAppear {
            // A two-finger swipe over the panel turns the page: one page per gesture.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                guard hovering else { return e }
                // A gesture's start and end come first: the end has no movement, and was skipped by the test below,
                // so the page stayed locked after one swipe (back never worked).
                if e.phase == .began || e.phase == .mayBegin { swipe = 0; locked = false }
                if e.phase == .ended || e.phase == .cancelled { swipe = 0; locked = false; return e }
                if e.momentumPhase != [] { return locked ? nil : e }   // the coast after a swipe turns no more pages
                guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) else { return e }
                guard !locked else { return nil }
                swipe += e.scrollingDeltaX
                if abs(swipe) > 30 {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { model.summaryPage = swipe < 0 ? 1 : 0 }
                    swipe = 0; locked = true
                }
                return nil
            }
        }
        .onDisappear { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
    }

    private var footer: String {
        var parts: [String] = []
        if let n = s.answers { parts.append("After \(n) answer\(n == 1 ? "" : "s")") }
        if let t = s.at {
            let f = RelativeDateTimeFormatter(); f.unitsStyle = .full
            parts.append("updated " + f.localizedString(for: Date(timeIntervalSince1970: t), relativeTo: Date()))
        }
        return parts.joined(separator: " · ")
    }

    // The pages differ in height; the panel takes the one on screen's.
    @Local private var heights: [CGFloat] = [60, 90]
    private func height(_ p: Int) -> CGFloat { heights[p] }

    private var abstract: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Abstract").font(.system(size: 15, weight: .semibold))
            Text(s.abstract).font(.system(size: 13.5)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.trailing, 12)
        .background(GeometryReader { g in Color.clear.onAppear { heights[0] = g.size.height }.onChange(of: g.size.height) { heights[0] = $1 } })
    }

    private var structure: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Structure").font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 7) {
                step("Problem", s.problem, last: false)
                step("Progress", s.progress, last: false)
                step("Edge", s.edge, last: true)
            }
        }
        .padding(.trailing, 12)
        .background(GeometryReader { g in Color.clear.onAppear { heights[1] = g.size.height }.onChange(of: g.size.height) { heights[1] = $1 } })
    }

    /// A step on the path: a ring on the line down the margin (the edge's in the accent), its name, its text.
    private func step(_ name: String, _ text: String, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 9) {
            VStack(spacing: 0) {
                Circle().strokeBorder(last ? model.accent : Color.secondary, lineWidth: 1.5)
                    .background(Circle().fill(last ? model.accent.opacity(0.12) : Color.clear))
                    .frame(width: 9, height: 9).padding(.top, 4)
                if !last { Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 1.5).padding(.top, 2).padding(.bottom, -9) }
            }
            .frame(width: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                Text(text).font(.system(size: 13.5)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
