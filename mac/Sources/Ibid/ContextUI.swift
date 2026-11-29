import SwiftUI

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
                    Circle().fill(Color.accentColor).frame(width: 4, height: 4)
                        .background(Circle().fill(Surface.middle).frame(width: 7, height: 7))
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
            .help("New context")
        }
        .padding(7)
    }
}

private struct StripTile<C: View>: View {
    @Environment(AppModel.self) private var model
    let on: Bool
    var wide = false
    var dashed = false
    @ViewBuilder let content: () -> C
    var body: some View {
        content()
            .font(.system(size: 15))
            .foregroundStyle(on ? model.accent : dashed ? model.accent : Color.secondary)
            .frame(width: wide ? 50 : 38, height: 36)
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
            WebIcon(dot: !ContextChoice.isDefault(env))
                .foregroundStyle(.primary.opacity(0.8))
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(shown ? Color.primary.opacity(0.08) : .clear))
                .contentShape(Rectangle())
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
            HStack(spacing: 4) {
                Image(systemName: "person.wave.2")
                Text(model.voiceName(voice)).lineLimit(1).truncationMode(.tail).frame(maxWidth: 160, alignment: .leading).fixedSize()
            }
            .foregroundStyle(.primary.opacity(0.8))
        }
        .plainMenu()
        .help("Voice: " + model.voiceName(voice))
    }
}

/// New conversation: the window in miniature. The name where the title goes, the voice and the web at the top right,
/// the description where the conversation goes; no labels, only grey text in the fields.
struct NewConversationSheet: View {
    @Environment(AppModel.self) private var model
    @Local private var name = ""
    @Local private var about = ""
    @Local private var voice = ""
    @Local private var env: [Attachment] = [.library]
    @Local private var project: String? = nil
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Name the conversation", text: $name)
                    .textFieldStyle(.plain).font(.system(size: 14, weight: .semibold))
                    .focused($nameFocused)
                    .onSubmit { start() }
                // The project (folder) it goes in: none, or one of yours.
                Menu {
                    Button { project = nil } label: { if project == nil { Label("No Project", systemImage: "checkmark") } else { Text("No Project") } }
                    if !model.projects.isEmpty { Divider() }
                    ForEach(model.projects) { p in
                        Button { project = p.id } label: { if project == p.id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) } }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: project == nil ? "folder" : "folder.fill")
                        if let p = model.projects.first(where: { $0.id == project }) { Text(p.name).lineLimit(1).frame(maxWidth: 120).fixedSize() }
                    }
                    .foregroundStyle(.primary.opacity(0.8))
                }
                .plainMenu()
                .help(model.projects.first { $0.id == project }.map { "Project: \($0.name)" } ?? "Put it in a project")
                VoiceButton(voice: voice) { voice = $0 }
                ContextButton(env: env) { env = $0 }
            }
            .padding(.horizontal, 14).frame(height: 46)
            Divider()
            ZStack(alignment: .topLeading) {
                if about.isEmpty {
                    Text("Description (optional): what you want to work out").foregroundStyle(.tertiary)
                        .padding(.horizontal, 14).padding(.vertical, 12).allowsHitTesting(false)
                }
                TextEditor(text: $about).scrollContentBackground(.hidden).font(.system(size: 13))
                    .padding(.horizontal, 9).padding(.vertical, 12)
            }
            .frame(height: 150)
            Divider()
            HStack(spacing: 8) {
                Text("\(model.voiceName(voice)) · \(model.contextSummary(env))").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)
                Spacer()
                Button("Cancel") { model.newConversationSheet = false }.keyboardShortcut(.cancelAction)
                Button("Start") { start() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 480)
        .onAppear {
            env = model.lastNewEnv
            voice = model.controls.voice
            project = model.newConversationProject
            nameFocused = true
        }
    }

    private func start() {
        model.newConversationSheet = false
        model.lastNewEnv = env
        model.startConversation(name: name, description: about, voice: voice, env: env, project: project)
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
    func newProject() {
        guard let name = ask("New project", value: "") else { return }
        Task {
            do {
                let r = try await api?.call("/api/projects", body: ["name": name])
                await loadProjects()
                if let id = r?["id"] as? String { projectsOpen.insert(id); openProject(id) }
            } catch { fail(error) }
        }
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
            Image(systemName: open ? "folder" : "folder.fill").foregroundStyle(.secondary).frame(width: 16)
            Text(p.name).lineLimit(1)
            Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.openProject(p.id) }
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
