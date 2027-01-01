import AppKit
import SwiftUI

// Help's windows (0.44.78: native): the Activity Log, Feedback, How Hoopoe Works.

// MARK: - Activity Log

/// Everything Hoopoe has told you and done, newest first; with its technical steps too, if asked.
struct ActivityPage: View {
    @Environment(AppModel.self) private var model
    @Local private var tab = 0
    @Local private var rows: [Row] = []
    @Local private var folder = ""
    @Local private var read = false
    @Local private var asked = 0
    private struct Row: Identifiable { let id: Int; let t: Double; let level: String; let said: String; let tech: String; let trace: String; var times = 1 }

    private func load() async {
        let technical = tab == 1
        guard let got = try? await model.api?.json("/api/activity?limit=500&technical=\(technical)") else { return }
        let d = J(got)
        var out: [Row] = []
        for e in d["events"].list {
            let msg = e["msg"].str, level = e["level"].str
            if !technical, let l = out.last, l.said == msg, l.level == level { out[out.count - 1].times += 1; continue }
            var tech = ""
            if technical, let o = e.v as? [String: Any] {
                tech = e["kind"].str + " " + o.filter { !["t", "kind", "level", "msg", "trace"].contains($0.key) }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            }
            out.append(Row(id: out.count, t: e["t"].num ?? 0, level: level, said: msg, tech: String(tech.prefix(300)), trace: e["trace"].str))
        }
        rows = out; folder = d["folder"].str; read = true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Activity Log").font(.title2.weight(.semibold))
            SettingsTabs(titles: ["Events", "With technical"], selection: $tab)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Divider()
                    if read, rows.isEmpty { Text("Nothing yet").foregroundStyle(.secondary).padding(.vertical, 12) }
                    ForEach(rows) { row($0) }
                }
            }
            HStack {
                Spacer()
                Button("Show in Finder") {
                    let f = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.filter { $0.hasPrefix("activity-") }.max()
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder + (f.map { "/" + $0 } ?? ""))])
                }
                .rowButton().disabled(folder.isEmpty)
                Button("Refresh") { asked += 1 }.rowButton().keyboardShortcut("r", modifiers: .command)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 18)
        .frame(width: 760, height: 640, alignment: .topLeading)
        .background(Surface.middle)
        .task(id: "\(tab) \(asked)") { await load() }
    }
    private func row(_ e: Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(Say.time(e.t)).foregroundStyle(.secondary).frame(width: 122, alignment: .leading)
            Circle().fill(e.level == "error" ? Color.red : e.level == "warn" ? .orange : Color.secondary.opacity(0.4)).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                .accessibilityLabel(e.level)
            VStack(alignment: .leading, spacing: 3) {
                if !e.said.isEmpty { Text(e.said + (e.times > 1 ? " ×\(e.times)" : "")) }
                if !e.tech.isEmpty { Text(e.tech).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary) }
                if !e.trace.isEmpty { DisclosureGroup("Traceback") { Text(e.trace).font(.system(size: 11, design: .monospaced)) }.foregroundStyle(.secondary) }
            }
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { Divider() }
    }
}

// MARK: - Feedback

struct FeedbackWindow: View {
    @Environment(AppModel.self) private var model
    @Local private var reports: [J] = []
    @Local private var read = false
    @Local private var chosen: Set<String> = []
    @Local private var logs = true
    @Local private var text = ""
    @Local private var back = false          // the report was begun from the list: it goes back there

    private func leave() { if writing, back { back = false; model.feedbackPage = "list" } else { model.feedbackPage = nil } }
    private var writing: Bool { model.feedbackPage == "new" }
    private func load() async {
        guard let d = try? await model.api?.json("/api/feedback") else { return }
        reports = J(d).list; read = true
        chosen.formIntersection(reports.map { $0["id"].str })
    }
    private func done(_ then: @escaping () async -> Void, _ path: String, _ body: [String: Any]) {
        Task { do { try await model.api?.call(path, body: body); await then() } catch { model.fail(error) } }
    }
    private func create() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let w = model.mainWindow?.frame.size ?? .zero
        let view: [String: Any] = ["screen": "\(model.screen)", "window": [Int(w.width), Int(w.height)], "app": AppModel.appVersion]
        done({ text = ""; leave(); model.notify("Report saved", .ok) }, "/api/feedback", ["text": t, "client_log": [Any](), "view": view])
    }

    var body: some View {
        Group { if writing { form } else { list } }
            .font(.system(size: 13))
            .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 20)
            .frame(width: 640, height: 480, alignment: .topLeading)
            .background(Surface.middle)
            .escCloses { leave() }
            .task(id: writing) { if !writing { await load() } }
    }
    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What happened?").font(.title2.weight(.semibold))
            ScrollView { TextBox(label: "What happened?", text: $text, minLines: 14, takesKeyboard: true) }.scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 8) {
                Text("Saved on this Mac, with the app's logs. Nothing is sent.").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { leave() }
                Button("Create") { create() }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.large)
        }
    }
    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Feedback Reports").font(.title2.weight(.semibold))
            if read, reports.isEmpty { Text("No reports yet").foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !reports.isEmpty { Divider() }
                    ForEach(Array(reports.enumerated()), id: \.offset) { _, r in
                        let id = r["id"].str
                        Toggle(isOn: Binding(get: { chosen.contains(id) }, set: { if $0 { chosen.insert(id) } else { chosen.remove(id) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r["text"].str).fixedSize(horizontal: false, vertical: true)
                                Text(r["heading"].str + (r["logs"].bool ? " · logs attached" : "")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            }
                            .padding(.leading, 4)
                        }
                        .toggleStyle(TickStyle()).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .bottom) { Divider() }
                    }
                }
            }
            HStack(spacing: 8) {
                if !reports.isEmpty {
                    let ids = reports.map { $0["id"].str }
                    Toggle("Select all", isOn: Binding(get: { chosen.count == ids.count }, set: { chosen = $0 ? Set(ids) : [] })).toggleStyle(TickStyle())
                    Toggle("Include logs when exporting", isOn: $logs).toggleStyle(TickStyle())
                }
                Spacer()
                if !reports.isEmpty {
                    Button("Delete…") {
                        if NSAlert.confirm("Delete \(chosen.count == 1 ? "this report" : "\(chosen.count) reports")?") { done({ await load() }, "/api/feedback/delete", ["ids": Array(chosen)]) }
                    }
                    .rowButton().disabled(chosen.isEmpty)
                    Button("Export") { done({ }, "/api/feedback/export", ["ids": Array(chosen), "logs": logs]) }.rowButton().disabled(chosen.isEmpty).help("One document and a zip, shown in Finder")
                }
                Button("New Report…") { back = true; model.feedbackPage = "new" }.rowButton()
            }
        }
    }
}

// MARK: - How Hoopoe Works

/// The parts of Hoopoe and how they talk: a click on one says what it is; the two walkthroughs light the parts step by step.
struct HowItWorksPage: View {
    @Environment(AppModel.self) private var model
    @Local private var tab = 0
    @Local private var part = "server"
    @Local private var step: Int? = nil

    private struct Part { let id: String, name: String, sub: String; let frame: CGRect; let title: String, about: String, place: String }
    private struct Arrow { let id: String; let points: [[CGPoint]]; var both = false; var dash = false }
    private struct Step { let text: String; let parts: [String], arrows: [String] }

    private static func p(_ id: String, _ name: String, _ sub: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ title: String, _ about: String, _ place: String) -> Part {
        Part(id: id, name: name, sub: sub, frame: CGRect(x: x, y: y, width: w, height: h), title: title, about: about, place: place)
    }
    private static let parts: [Part] = [
        p("app", "The Mac app", "what you see", 200, 16, 240, 56, "The Mac app", "Everything you see: your conversations, the sidebar's spaces (Conversations, Configure, the Corpus) and the status line at its foot.", "Hoopoe in /Applications."),
        p("records", "Records", "in iCloud Drive", 8, 136, 150, 64, "Records", "Your conversations and scopes. Each change is a small file in iCloud Drive, so your other Mac gets it; each Mac keeps its own cache to read them fast. Update starts by fetching what the other Mac wrote.", "iCloud Drive › Hoopoe · cache: ~/Library/Application Support/Hoopoe"),
        p("server", "The server", "on this Mac only", 200, 136, 240, 64, "The server", "Hoopoe's engine: a Python program that runs on this Mac only and answers only it. The app starts it when it opens and stops it when it quits. It keeps your conversations, scopes, skills and voices, prepares each question for the AI model, and runs its searches.", "~/.local/share/hoopoe · log: ~/Library/Logs/Hoopoe-server.log"),
        p("claude", "AI model", "writes the answers", 482, 136, 150, 64, "The AI model", "Writes the answers, through your signed-in Claude Code and your Claude plan. It never sees your library whole: it asks the server to search and read, and gets back only the passages found.", "In the status line: the spark. When the sign-in lapses, Hoopoe asks you to sign in again."),
        p("copy", "Hoopoe's copy", "what is searched", 164, 292, 144, 50, "Hoopoe's copy", "What every search reads: an instant clone of the working copy, swapped in when an update finishes, so an update never gets in the way of a search.", "~/.local/share/hoopoe/index/read-index"),
        p("working", "Working copy", "what Update writes", 328, 292, 144, 50, "The working copy", "What Update writes to: it reads new and changed items, cuts their text into passages and stores each with its meaning.", "~/.config/zotero-mcp (your library) · ~/.config/hoopoe/index (your notebooks)"),
        p("models", "Models", "Ollama, reranker", 512, 284, 120, 64, "Models on this Mac", "Ollama turns passages and questions into meanings (bge-m3 by default). If you turn it on, a second model, the reranker, rereads what a search found and keeps the best.", "Settings → Corpus → Search."),
        p("folder", "A folder", "in a scope", 8, 410, 144, 56, "A folder", "A folder of files that a scope can include. It isn't in the Corpus: the server searches it by its words when you ask, and the AI model can read a file from it.", "Configure → Scopes."),
        p("zotero", "Library", "items and files", 168, 410, 144, 56, "Your library", "Items with their PDFs, EPUBs and other files. Update reads them through your library app's connection for other apps (in Zotero: Settings → Advanced → Allow other applications), so it must be open. Hoopoe writes its tags back through Zotero's Debug Bridge plugin.", "The Corpus → Sources; tags in Settings → Corpus."),
        p("obsidian", "Notebooks", "notes", 328, 410, 144, 56, "Your notebooks", "Read through your notebook app's command line (in Obsidian: Settings → General → Command line interface; it must be running). The AI model can also open a whole note when it needs one.", "The Corpus → Sources → Notebooks."),
        p("websites", "Websites", "the sites you list", 488, 410, 144, 56, "Websites", "The sites you list, read into the Corpus like your library.", "The Corpus → Sources → Websites."),
    ]
    private static let corpus = p("corpus", "The Corpus", "on this Mac", 150, 258, 330, 100, "The Corpus", "Everything Hoopoe can search: your library's items, your notebooks and the websites you list, cut into passages, each stored with its meaning (an embedding) so a search can find it by sense, not only by its words. It stays on this Mac. Saved whole to a file, it is a snapshot.", "The Corpus space: Sources, Snapshots, Log.")
    private static func pt(_ a: [CGFloat]) -> [CGPoint] { stride(from: 0, to: a.count, by: 2).map { CGPoint(x: a[$0], y: a[$0 + 1]) } }
    private static let arrows: [Arrow] = [
        Arrow(id: "app-server", points: [pt([320, 74, 320, 134])], both: true), Arrow(id: "server-claude", points: [pt([442, 160, 480, 160])]),
        Arrow(id: "claude-server", points: [pt([480, 180, 442, 180])]), Arrow(id: "server-records", points: [pt([198, 168, 160, 168])], both: true),
        Arrow(id: "server-copy", points: [pt([236, 202, 236, 290])]), Arrow(id: "working-copy", points: [pt([326, 316, 310, 316])]),
        Arrow(id: "models-working", points: [pt([510, 316, 474, 316])], both: true),
        Arrow(id: "sources-working", points: [pt([240, 408, 240, 386, 400, 386, 400, 344]), pt([560, 408, 560, 386, 400, 386, 400, 344]), pt([400, 408, 400, 344])]),
        Arrow(id: "folder-server", points: [pt([80, 408, 80, 228, 216, 228, 216, 204])], dash: true),
    ]
    private static let ask: [Step] = [
        Step(text: "You ask a question in a conversation.", parts: ["app"], arrows: ["app-server"]),
        Step(text: "The server adds what the conversation draws on (its scope), your principles, any skill or voice, and sends it all to the AI model.", parts: ["server", "claude"], arrows: ["server-claude"]),
        Step(text: "The AI model asks the server to search, as often as it needs.", parts: ["claude", "server"], arrows: ["claude-server"]),
        Step(text: "The server searches Hoopoe's copy of the Corpus by meaning: Ollama turns the question into one, the reranker can reorder what comes back. A folder in the scope is searched by its words.", parts: ["server", "copy", "models", "folder"], arrows: ["server-copy", "folder-server"]),
        Step(text: "The AI model reads the pages it needs and writes the answer, citing each source.", parts: ["claude", "server"], arrows: ["claude-server", "server-claude"]),
        Step(text: "The answer appears as it's written, and the conversation is saved as records, for your other Mac too.", parts: ["app", "records"], arrows: ["app-server", "server-records"]),
    ]
    private static let update: [Step] = [
        Step(text: "Fetch what your other Mac wrote: its conversations and scopes.", parts: ["records", "server"], arrows: ["server-records"]),
        Step(text: "Fix the EPUBs your library can't open, and read the text of scanned PDFs (OCR).", parts: ["zotero"], arrows: []),
        Step(text: "Read new and changed items, your notebooks and the websites you list into the working copy; Ollama stores each passage's meaning.", parts: ["zotero", "obsidian", "websites", "working", "models"], arrows: ["sources-working", "models-working"]),
        Step(text: "Compact the working copy if enough of it is deleted passages.", parts: ["working"], arrows: []),
        Step(text: "Swap the working copy in as Hoopoe's copy: from now on, searches read the new one.", parts: ["working", "copy"], arrows: ["working-copy"]),
        Step(text: "Tag items in your library (no attachment, poor text, what your notebooks cite), refresh scopes, and check that all is well.", parts: ["zotero", "server"], arrows: []),
    ]
    private var steps: [Step] { tab == 1 ? Self.ask : tab == 2 ? Self.update : [] }

    var body: some View {
        let lit = step.map { [steps[$0]] } ?? steps
        let parts = Set(lit.flatMap(\.parts)), arrows = Set(lit.flatMap(\.arrows))
        ScrollView {
        VStack(alignment: .leading, spacing: 12) {
            Text("How Hoopoe Works").font(.title2.weight(.semibold))
            SettingsTabs(titles: ["The parts", "When you ask", "When the Corpus updates"], selection: Binding(get: { tab }, set: { step = nil; tab = $0 }))
            ZStack(alignment: .topLeading) {
                group
                ForEach(Self.arrows, id: \.id) { a in
                    let on = arrows.contains(a.id)
                    ArrowShape(lines: a.points, both: a.both).stroke(on ? model.accent : Color.secondary, style: StrokeStyle(lineWidth: on ? 1.8 : 1.1, lineCap: .round, lineJoin: .round, dash: a.dash ? [4, 4] : []))
                        .opacity(tab == 0 || on ? 1 : 0.3)
                }
                Group {
                    Text("Update reads").offset(x: 500, y: 366)
                    Text("searches").offset(x: 246, y: 234)
                    Text("read when you ask").offset(x: 92, y: 234)
                }
                .font(.system(size: 10.5)).foregroundStyle(.secondary).allowsHitTesting(false)
                ForEach(Self.parts, id: \.id) { p in box(p, on: tab == 0 ? part == p.id : parts.contains(p.id), dim: tab != 0 && !parts.contains(p.id)) }
                ForEach(badges, id: \.0) { n, at in
                    Text("\(n)").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white).frame(width: 18, height: 18).background(Circle().fill(model.accent))
                        .offset(x: at.x - 9, y: at.y - 9).allowsHitTesting(false)
                }
            }
            .frame(width: 640, height: 476, alignment: .topLeading)
            .frame(maxWidth: .infinity)
            panel
        }
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 720, height: min(830, (NSScreen.main?.visibleFrame.height ?? 900) - 60))
        .background(Surface.middle)
    }
    /// The number of each step on the part it starts from.
    private var badges: [(Int, CGPoint)] {
        var seen: [String: Int] = [:]
        return steps.enumerated().compactMap { i, s in
            guard step == nil || step == i, let f = Self.parts.first(where: { $0.id == s.parts[0] })?.frame else { return nil }
            let k = seen[s.parts[0], default: 0]
            seen[s.parts[0]] = k + 1
            return (i + 1, CGPoint(x: f.minX + 4 + CGFloat(k) * 22, y: f.minY + 4))
        }
    }
    private var group: some View {
        let g = Self.corpus, on = tab == 0 && part == g.id
        return Button { tab = 0; part = g.id } label: {
            RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? model.accent : .clear, lineWidth: 1.8))
                .overlay(alignment: .top) {
                    HStack { Text(g.name).font(.system(size: 12.5, weight: .semibold)); Spacer(); Text(g.sub).font(.system(size: 10.5)).foregroundStyle(.secondary) }.padding(.leading, 106).padding(.trailing, 16).padding(.top, 9)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).frame(width: g.frame.width, height: g.frame.height).offset(x: g.frame.minX, y: g.frame.minY)
    }
    private func box(_ p: Part, on: Bool, dim: Bool) -> some View {
        Button { step = nil; tab = 0; part = p.id } label: {
            VStack(spacing: 3) {
                Text(p.name).font(.system(size: 13, weight: .semibold))
                Text(p.sub).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            .frame(width: p.frame.width, height: p.frame.height)
            .background(Surface.field, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? model.accent : Color.primary.opacity(0.14), lineWidth: on ? 1.8 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(dim ? 0.4 : 1).offset(x: p.frame.minX, y: p.frame.minY)
    }
    @ViewBuilder private var panel: some View {
        VStack(alignment: .leading, spacing: 6) {
            if tab == 0 {
                let p = part == "corpus" ? Self.corpus : Self.parts.first { $0.id == part } ?? Self.corpus
                Text(p.title).font(.system(size: 14, weight: .semibold))
                Text(p.about).fixedSize(horizontal: false, vertical: true)
                Text(p.place).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).").foregroundStyle(.secondary).monospacedDigit()
                        Text(s.text).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(model.accent.opacity(step == i ? 0.14 : 0)))
                    .contentShape(Rectangle())
                    .onHover { if $0 { step = i } else if step == i { step = nil } }
                }
            }
        }
        .font(.system(size: 13)).lineSpacing(2)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.field, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
    }
}

/// Lines with a head at their end, or at both.
private struct ArrowShape: Shape {
    let lines: [[CGPoint]]
    let both: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        func head(_ tip: CGPoint, _ from: CGPoint) {
            let a = atan2(tip.y - from.y, tip.x - from.x)
            for s in [2.6, -2.6] { p.move(to: tip); p.addLine(to: CGPoint(x: tip.x + 6 * cos(a + s), y: tip.y + 6 * sin(a + s))) }
        }
        for l in lines where l.count > 1 {
            p.addLines(l)
            head(l[l.count - 1], l[l.count - 2])
            if both { head(l[0], l[1]) }
        }
        return p
    }
}
