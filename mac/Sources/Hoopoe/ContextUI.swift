import SwiftUI
import AppKit
import UniformTypeIdentifiers

// The scope's icon, the New Conversation sheet, and a conversation's export.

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

/// Context choices as pure functions on a list of attachments (the live conversation's, or the sheet's draft).
enum ContextChoice {
    /// A saved context: in place of the presets and any other context.
    static func use(_ env: [Attachment], context id: String) -> [Attachment] {
        env.filter { $0.type != "library" && $0.type != "vault" && $0.type != "context" } + [Attachment(type: "context", id: id)]   // the web stays as it was
    }
    static func context(_ env: [Attachment]) -> String? { env.first { $0.type == "context" }?.id }
}

let sheetWidth: CGFloat = 560   // the New Conversation sheet (its page)

struct NewConversationSheet: View {
    static let width = sheetWidth
    @Environment(AppModel.self) private var model

    /// The sheet is a page (0.44.55, newconvo.html's A with scope1x.html's 2): name, voice and the scope in one place,
    /// the scope's sources opening in the sheet itself (a second window went behind it). The page says how tall it
    /// is (height:), and Start sends what to make (newconv:).
    var body: some View {
        let ctx = ContextChoice.context(model.lastNewEnv) ?? ""
        if let url = model.webURL("newconv&panel=1&voice=\(model.controls.voice.urlQuery)&context=\(ctx.urlQuery)") {
            WebPane(url: url, model: model, onClose: { model.newConversationSheet = false })
                .frame(width: Self.width, height: min(model.newConvHeight, (NSScreen.main?.visibleFrame.height ?? 800) - 120))
                .onExitCommand { model.newConversationSheet = false }
        }
    }
}

extension AppModel {
    /// The New conversation sheet (⌘N, the New conversation row).
    func askNewConversation() { sideQuery = ""; newConvHeight = 300; newConversationSheet = true }

    /// Start, from the sheet's page: {name, voice, context} (context: a scope's id, or none for the library alone).
    func startFromSheet(_ json: String) {
        guard let d = json.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        newConversationSheet = false
        let ctx = o["context"] as? String ?? ""
        let plain: [Attachment] = lastNewEnv.filter { $0.type != "context" }
        let env: [Attachment] = ctx.isEmpty ? plain + (plain.contains { $0.type == "library" } ? [] : [Attachment.library])
                              : ContextChoice.use(lastNewEnv, context: ctx)
        lastNewEnv = env
        Task { await reloadAll() }   // a scope made in the sheet: in the lists
        startConversation(name: o["name"] as? String ?? "", description: "", voice: o["voice"] as? String ?? "", env: env)
    }

    /// Start: a conversation made with its name, description, voice and context, opened, the question box ready.
    /// The sheet's conversation is made on the server, which takes a moment. A question asked in that moment used to
    /// go out with no conversation, so the server started another, named from the question, and the named one stayed
    /// empty ("Conversation A", 0.37.5). Now the question waits for it (makingConversation, sendWhenStarted) and goes there.
    func startConversation(name: String, description: String, voice: String, env: [Attachment]) {
        guard let api else { return }
        makingConversation = true
        Task {
            var c = controls.dict
            c["voice"] = voice
            do {
                let made = try await api.call("/api/conversations", body: ["title": name, "description": description,
                                                                           "context": env.map(\.dict), "controls": c] as [String: Any])
                await loadConversations()
                let typed = draft   // what was typed meanwhile comes along (opening loads the conversation's own draft)
                if let id = made["id"] as? String { open(id) }
                if !typed.isEmpty { draft = typed }
                makingConversation = false
                focusAsk += 1
                if sendWhenStarted { sendWhenStarted = false; send() }
            } catch {
                makingConversation = false; sendWhenStarted = false
                notify("Couldn't start the conversation: \(AppModel.said(error))", .error)
            }
        }
    }

    /// The context editor saved a new context.
    func contextSaved(_ id: String) {
        Task { await reloadAll() }
    }
}

// MARK: - Markdown export

extension AppModel {
    /// The conversation as a Markdown file: its name and date, each question and answer, each answer's sources.
    func exportMarkdown(_ cid: String) {
        guard let c = conversations.first(where: { $0.id == cid }), let api else { return }
        Task {
            do {
                let msgs = try await api.get("/api/conversations/\(cid)/messages", as: [ChatMessage].self)
                let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: c.time), dateStyle: .long, timeStyle: .none)
                var md = "# \(c.title)\n\n"
                var meta: [String] = []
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
                                let pages = s.pages.isEmpty ? "" : ", p. " + Source.inOrder(s.pages).joined(separator: ", ")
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
                notify("Exported", .ok, action: ("Show in Finder", { NSWorkspace.shared.activateFileViewerSelecting([url]) }))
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
