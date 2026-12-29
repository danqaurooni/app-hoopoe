import AppKit
import SwiftUI

// A conversation's scope (0.44.68): the menu `\` opens in the question box changes it, for this conversation only; the ribbon
// holds its count and pulls down to its works and the conversation's summary; a line in the conversation says what
// changed since the last question. The rules are the server's (hoopoe/scope.py): the app sends the attachments, and
// gets them back changed.

/// Any JSON, kept as it came: what the server put among a conversation's attachments and the app only carries.
enum JSONValue: Codable, Hashable {
    case null, bool(Bool), int(Int), double(Double), string(String), array([JSONValue]), object([String: JSONValue])
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
    var any: Any {
        switch self {
        case .null: NSNull()
        case .bool(let v): v
        case .int(let v): v
        case .double(let v): v
        case .string(let v): v
        case .array(let v): v.map(\.any)
        case .object(let v): v.mapValues(\.any)
        }
    }
}

struct ScopeWork: Decodable, Hashable { let key: String; let label: String; let title: String }

/// What brings works in, or leaves them out: the whole library, a tag, a work, the notebooks, the web, a folder.
struct ScopeTerm: Decodable, Hashable, Identifiable {
    let sign: String, kind: String, id: String, name: String
    let n: Int
    let works: [ScopeWork]
    var row: String { "\(sign)\(kind)\(id)" }
}

/// One change to the scope: ["+", "tag", "face", "#face", 12]. "=": another saved scope.
struct ScopeOp: Decodable, Hashable {
    let sign: String, kind: String, id: String, name: String
    let n: Int?
    init(from d: Decoder) throws {
        var c = try d.unkeyedContainer()
        sign = try c.decode(String.self); kind = try c.decode(String.self); id = try c.decode(String.self); name = try c.decode(String.self)
        n = try c.decodeIfPresent(Int.self)
    }
}

/// What changed by itself in the scope: a work new in the library, one with a new file, one deleted, a note edited.
struct ScopeNews: Decodable, Hashable {
    let k: String, key: String, by: String, title: String
    var tag: String?
    var said: String {
        switch k {
        case "new": return "\(by) is new" + ((tag ?? "").isEmpty ? "" : " in #\(tag!)")
        case "file": return "\(by) has a new file"
        case "note": return "“\(by)” was edited"
        default: return "\(by) was deleted"
        }
    }
}

struct ScopeView: Decodable, Hashable {
    let n: Int
    let whole: Bool
    let keys: [String]        // the works in it; with the whole library, those left out
    let terms: [ScopeTerm]
    let from: String, name: String
    let edited: Bool
    let ops: [ScopeOp]
    let news: [ScopeNews]
    func holds(_ key: String) -> Bool { keys.contains(key) != whole }
}

/// A row of the scope menu.
struct ScopeRow: Decodable, Hashable {
    let kind: String, id: String, name: String, sub: String
    var state: String       // in, out, or part of it
    /// What Return does: what is in goes out; what is out, or only partly in, comes in.
    var sign: String { state == "in" ? "-" : "+" }
    /// The notebooks, the web, and the library with its tags and works.
    var group: Int { kind == "notebook" ? 0 : kind == "web" ? 1 : 2 }
    var heading: String? { kind == "tag" ? "Tags" : kind == "item" ? "Items" : nil }
}

extension AppModel {
    private var scopeBody: [String: Any] {
        var b: [String: Any] = ["context": env.map(\.dict)]
        if let id = currentID { b["conversation"] = id }
        return b
    }

    /// The scope as it stands, for the ribbon and the conversation's lines.
    func loadScope() async {
        guard let api else { return }
        let id = currentID, e = env
        guard let v = try? await api.send("/api/scope", body: scopeBody, as: ScopeView.self), currentID == id, env == e else { return }
        let was = scopeOf == (id ?? "") ? scopeView : nil
        scopeOf = id ?? ""
        guard v != scopeView else { return }
        withAnimation(Motion.smooth(0.3)) { scopeView = v }
        if let was, was.n != v.n || was.terms.map(\.row) != v.terms.map(\.row) { scopeLit += 1 }
    }

    /// The scope menu's rows: what matches the words, or (`of`) the same rows as they are now.
    func scopeRows(_ q: String, of rows: [ScopeRow]? = nil) async -> [ScopeRow]? {
        guard let api else { return nil }
        var b = scopeBody
        b["q"] = q
        if let rows { b["of"] = rows.map { [$0.kind, $0.id] } }
        return try? await api.send("/api/scope/menu", body: b, as: [ScopeRow].self)
    }

    /// Changes this conversation's scope; one at a time, in the order asked.
    func changeScope(_ change: [String: Any]) {
        let before = scopeTask
        scopeTask = Task {
            await before?.value
            guard let api else { return }
            let id = currentID
            do {
                let r = try await api.call("/api/scope/change", body: scopeBody.merging(change) { $1 })
                guard currentID == id, let next: [Attachment] = decodeJSON(r["context"]) else { return }
                if next == env { notify("The scope is as it was", .info); return }
                env = next
                if let id { await patch(id, ["context": next.map(\.dict)]) }
            } catch { fail(error) }
        }
    }
    func changeScope(_ sign: String, _ kind: String, _ id: String) { changeScope(["sign": sign, "kind": kind, "id": id]) }

    /// The conversation's own changes saved: into the saved scope it started in, or as a new one.
    func keepScope(new: Bool) {
        var body = scopeBody, into = scopeView?.from ?? ""
        if new {
            guard let name = ask("Name this scope", value: "")?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }
            body["title"] = name; into = "new"
        }
        let id = currentID
        Task {
            guard let api else { return }
            do {
                let r = try await api.call("/api/contexts/\(into)/keep", body: body)
                await loadContexts()
                guard currentID == id, let next: [Attachment] = decodeJSON(r["context"]) else { return }
                env = next
                if let id { await patch(id, ["context": next.map(\.dict)]) }
            } catch { fail(error) }
        }
    }

    func setRibbon(_ open: Bool) {
        guard open != ribbonOpen else { return }
        withAnimation(Motion.smooth(0.26)) { ribbonOpen = open; ribbonDrag = 0 }
        if open, summary == nil, messages.contains(where: { $0.role == "assistant" }), !busy { resummarize() }   // one from before 0.44.68
    }

}

extension AppModel {
    /// How many changes the live line has: the conversation scrolls to it as it grows.
    var scopeLines: Int { scopeView?.ops.count ?? 0 }
}

/// Reads the scope when it may have changed, on coming back to the app, and once a minute (the library's news).
struct ReadsScope: ViewModifier {
    @Environment(AppModel.self) private var model
    private struct Now: Hashable { let id: String?; let env: [Attachment] }
    func body(content: Content) -> some View {
        content
            .task(id: Now(id: model.currentID, env: model.env)) {
                while !Task.isCancelled {
                    if model.api != nil { await model.loadScope() }
                    try? await Task.sleep(for: .seconds(model.scopeView == nil ? 2 : 60))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await model.loadScope() }
            }
    }
}

// MARK: - the ribbon

/// The conversation's name in the ribbon: a click pulls the ribbon down (or drag it); Rename edits it here.
struct RibbonTitle: View {
    @Environment(AppModel.self) private var model
    @Local private var editing = false
    @Local private var title = ""
    @Local private var over = false
    @FocusState private var focused: Bool

    private func keep() {
        guard editing else { return }
        editing = false
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let c = model.current, !t.isEmpty, t != c.title { Task { await model.patch(c.id, ["title": t]) } }
    }

    var body: some View {
        Group {
            if editing {
                TextField("Name", text: $title)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { keep() }
                    .onExitCommand { editing = false }
                    .onChange(of: focused) { if !focused { keep() } }
                    .frame(maxWidth: 420)
            } else {
                Button { model.setRibbon(!model.ribbonOpen) } label: {
                    HStack(spacing: 7) {
                        Text(model.screenTitle).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(model.ribbonOpen ? 180 : 0))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(over ? 0.05 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { over = $0 }
                .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .onChanged { model.ribbonDrag = model.ribbonOpen ? min(0, $0.translation.height) : max(0, $0.translation.height) }
                    .onEnded { model.ribbonDropped($0.translation.height) })
                .contextMenu { if model.currentID != nil { Button("Rename…") { model.renameHere += 1 } } }
                .help(model.ribbonOpen ? "Hide the scope and summary" : "Show the scope and summary")
                .padding(.leading, -8)
            }
        }
        .font(.system(size: 15, weight: .semibold))
        .onChange(of: model.renameHere) { title = model.current?.title ?? ""; editing = true; focused = true }
        .onChange(of: model.currentID) { editing = false }
    }
}

extension AppModel {
    /// The ribbon let go after a drag: past a quarter of a pull, it goes the way it was pulled.
    func ribbonDropped(_ y: CGFloat) {
        let open = ribbonOpen ? y > -40 : y > 60
        withAnimation(Motion.smooth(0.26)) { ribbonOpen = open; ribbonDrag = 0 }
    }
}

/// How many works are in scope; it lights up when that changes.
struct RibbonCount: View {
    @Environment(AppModel.self) private var model
    @Local private var lit = false
    var body: some View {
        if let v = model.scopeView {
            Button { model.setRibbon(!model.ribbonOpen) } label: {
                Text(v.n == 1 ? "1 work" : "\(v.n.formatted()) works").monospacedDigit()
                    .contentTransition(.numericText(value: Double(v.n)))
                    .font(.system(size: 12.5))
                    .foregroundStyle(lit ? model.accent : Color.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(model.accent.opacity(lit ? 0.16 : 0)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Works in scope")
            .task(id: model.scopeLit) {
                guard model.scopeLit > 0 else { return }
                withAnimation(Motion.easeOut(0.12)) { lit = true }
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(Motion.easeOut(0.4)) { lit = false }
            }
        }
    }
}

/// The ribbon pulled down over the conversation: the scope's name, when it started and its voice; then the summary, and
/// beside it what is in scope.
struct RibbonPullDown: View {
    @Environment(AppModel.self) private var model
    @Local private var tall: CGFloat = 0      // the content's own height (it doesn't depend on the height given here)

    var body: some View {
        let full = min(tall, 400, max(160, model.transcriptScroll.height * 0.75)) + 14
        let h = max(0, min(full + 12, (model.ribbonOpen ? full : 0) + model.ribbonDrag))
        VStack(spacing: 0) {
            ScrollView { content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 } }
                .scrollBounceBehavior(.basedOnSize)
            Capsule().fill(Color.primary.opacity(0.18)).frame(width: 34, height: 4).padding(.vertical, 5)
                .frame(maxWidth: .infinity).contentShape(Rectangle())
                .onTapGesture { model.setRibbon(false) }
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { model.ribbonDrag = min(0, $0.translation.height) }
                    .onEnded { model.ribbonDropped($0.translation.height) })
        }
        .frame(height: full)
        .frame(height: h, alignment: .bottom)
        .clipped()
        .background(Surface.middle.shadow(.drop(color: .black.opacity(h > 0 ? 0.16 : 0), radius: 14, y: 8)))
        .overlay(alignment: .bottom) { if h > 0 { Divider() } }
        .allowsHitTesting(h > 0)
        .accessibilityHidden(h == 0)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            head
            HStack(alignment: .top, spacing: 22) {
                summary.frame(maxWidth: .infinity, alignment: .topLeading)
                Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1).frame(maxHeight: .infinity)
                sources.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var head: some View {
        HStack(spacing: 7) {
            Symbol(KindIcon.context).scaleEffect(0.8)
            Menu {
                let v = model.scopeView
                Button { model.changeScope(["to": ""]) } label: { mark("Library and notebooks", (v?.from ?? "") == "") }
                ForEach(model.contexts) { w in Button { model.changeScope(["to": w.id]) } label: { mark(w.title, v?.from == w.id) } }
                Divider()
                if v?.edited == true {
                    if v?.from != "" { Button("Save to “\(v?.name ?? "")”") { model.keepScope(new: false) } }
                    Button("Save as New Scope…") { model.keepScope(new: true) }
                    Button("Discard the Changes") { model.changeScope(["to": v?.from ?? ""]) }
                    Divider()
                }
                Button("Edit Scopes…") { model.go(.configure("contexts")) }
            } label: {
                Text((model.scopeView?.name ?? " ") + (model.scopeView?.edited == true ? ", edited" : "")).lineLimit(1)
            }
            .plainMenu().fixedSize()
            .help("This conversation's scope")
            if let c = model.current { dot; Text(started(c)).fixedSize() }
            dot
            Menu {
                Picker("Voice", selection: Binding(get: { model.controls.voice }, set: { model.setControl("voice", $0) })) {
                    Text("Neutral").tag("")
                    ForEach(model.voices) { v in Text(v.name).tag(v.id) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(model.controls.voice.isEmpty ? "Neutral voice" : model.voiceName(model.controls.voice))
            }
            .plainMenu().fixedSize()
            .help("The voice of this conversation's answers")
        }
        .font(.system(size: 12.5))
        .foregroundStyle(.secondary)
    }
    private var dot: some View { Circle().fill(.tertiary).frame(width: 3, height: 3) }
    @ViewBuilder private func mark(_ t: String, _ on: Bool) -> some View {
        if on { Label(t, systemImage: "checkmark") } else { Text(t) }
    }
    private func started(_ c: Conversation) -> String {
        let d = Date(timeIntervalSince1970: c.created), cal = Calendar.current
        if cal.isDateInToday(d) { return "Started today" }
        if cal.isDateInYesterday(d) { return "Started yesterday" }
        return "Started " + (cal.isDate(d, equalTo: Date(), toGranularity: .year)
                             ? d.formatted(.dateTime.month(.abbreviated).day()) : d.formatted(.dateTime.month(.abbreviated).day().year()))
    }

    @ViewBuilder private var summary: some View {
        if let s = model.summary {
            Text(s.abstract).font(.system(size: 13)).lineSpacing(3).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(model.busy && model.busyIn == model.currentID ? 0.45 : 1)
        } else {
            Text(model.summarizing ? "Summarizing…" : "The summary comes with the first answer").font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var sources: some View {
        if let v = model.scopeView {
            VStack(alignment: .leading, spacing: 9) {
                // Files sent with an earlier question: read with every question since. First: a tag's works can be a long list.
                let files = model.env.filter { ["file", "note"].contains($0.type) && !model.justAttached.contains($0.key) }
                if !files.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Attached").fontWeight(.medium)
                        ForEach(files, id: \.key) { AttachedLine(a: $0) }
                    }
                }
                ForEach(v.terms, id: \.row) { ScopeTermRow(term: $0) }
                if v.terms.isEmpty { Text("Nothing in scope").foregroundStyle(.secondary) }
            }
            .font(.system(size: 12.5))
        }
    }
}

/// A file attached to the conversation; the pointer over it offers to take it out.
struct AttachedLine: View {
    @Environment(AppModel.self) private var model
    let a: Attachment
    @Local private var over = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(model.label(a).title).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button { model.remove(a) } label: {
                Image(systemName: "minus").font(.system(size: 10, weight: .semibold)).frame(width: 18, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary).opacity(over ? 1 : 0).help("Remove from this conversation")
        }
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .contextMenu { AttachmentActions(a: a) }
    }
}

/// "#face 12", and under it all its works: "Goffman 1955, Hu 1944, …". The pointer over it offers to take it out (or back in).
struct ScopeTermRow: View {
    @Environment(AppModel.self) private var model
    let term: ScopeTerm
    @Local private var over = false

    private var works: AttributedString {
        var out = AttributedString()
        for (i, w) in term.works.enumerated() {
            var t = AttributedString(w.label)
            if !w.key.isEmpty { t.link = URL(string: "hoopoe://cite/\(w.key)") }
            t.foregroundColor = .secondary
            out += (i == 0 ? AttributedString() : AttributedString(", ")) + t
        }
        return out
    }

    var body: some View {
        let out = term.sign == "-"
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text((out ? "−" : "") + term.name).fontWeight(out ? .regular : .medium).fixedSize(horizontal: false, vertical: true)
                if term.n > 0, term.kind != "item" { Text(term.n.formatted()).foregroundStyle(.tertiary).monospacedDigit() }
                Spacer(minLength: 4)
                if term.kind != "folder" {
                    Button { model.changeScope(out ? "+" : "-", term.kind, term.id) } label: {
                        Image(systemName: out ? "plus" : "minus").font(.system(size: 10, weight: .semibold)).frame(width: 18, height: 14).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .opacity(over ? 1 : 0)
                    .help(out ? "Put back in scope" : "Take out of scope")
                }
            }
            .foregroundStyle(out ? Color.secondary : Color.primary)
            if !term.works.isEmpty {
                Text(term.kind == "item" ? AttributedString(term.works[0].title) : works)
                    .foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    .environment(\.openURL, OpenURLAction { url in
                        if let key = url.pathComponents.last { model.citePreview = CitePreview(key: key, page: "1") }
                        return .handled
                    })
            }
        }
        .contentShape(Rectangle())
        .onHover { over = $0 }
    }
}

// MARK: - the line in the conversation

/// What changed in the scope between two questions, in one sentence on a rule; the caret unfolds each change.
struct ScopeLine: View {
    @Environment(AppModel.self) private var model
    let ops: [ScopeOp]
    let news: [ScopeNews]
    var live = false       // since the last question: each change can still be undone
    @Local private var open = false

    private static func and(_ a: [String]) -> String { a.count < 2 ? a.joined() : a.dropLast().joined(separator: ", ") + " and " + a.last! }
    private static func some(_ a: [String]) -> String { and(a.count > 3 ? Array(a.prefix(2)) + ["\(a.count - 2) more"] : a) }
    static func digest(_ ops: [ScopeOp], _ news: [ScopeNews]) -> String {
        var out: [String] = []
        var rest = ops
        if let i = ops.lastIndex(where: { $0.sign == "=" }) { out.append("Scope changed to \(ops[i].name)"); rest = Array(ops[(i + 1)...]) }
        let cut = rest.contains { $0.sign == "-" && $0.kind == "all" }
        rest.removeAll { $0.sign == "-" && $0.kind == "all" }
        let plus = rest.filter { $0.sign == "+" }.map(\.name), minus = rest.filter { $0.sign == "-" }.map(\.name)
        if cut {
            out.append(plus.isEmpty ? "Library removed" : "Narrowed to \(some(plus))")
            if !minus.isEmpty { out[out.count - 1] += ", without \(some(minus))" }
        } else {
            if !plus.isEmpty { out.append("Added \(some(plus))") }
            if !minus.isEmpty { out.append((plus.isEmpty ? "Removed " : "removed ") + some(minus)) }
        }
        if !news.isEmpty { out.append(news.count == 1 ? news[0].said : "\(news.count.formatted()) sources changed") }
        return out.joined(separator: "; ")
    }

    var body: some View {
        let cited = Set(live ? model.messages.last { $0.role == "assistant" }?.run?.sources.map(\.key) ?? [] : [])
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button { withAnimation(Motion.snappy(0.2)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(Self.digest(ops, news)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1).frame(minWidth: 24)
            }
            if open {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(ops.enumerated()), id: \.offset) { i, o in
                        line(o.sign == "-" ? "−" : o.sign == "=" ? "→" : "+", o.name + (o.n.map { ", \($0.formatted())" } ?? "")) {
                            if live { act("Undo") { model.changeScope(["drop": i]) } }
                        }
                    }
                    ForEach(Array(news.enumerated()), id: \.offset) { _, n in
                        line(ops.isEmpty ? nil : "", n.said) {
                            if cited.contains(n.key), n.k != "gone", !model.busy, let q = model.messages.last(where: { $0.role == "user" })?.content {
                                act("Ask Again") { model.draft = q; model.send() }
                            }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .frame(width: model.textWidth, alignment: .leading)
        .padding(.top, live ? 6 : 10)
    }

    private func line<V: View>(_ mark: String?, _ text: String, @ViewBuilder _ then: () -> V) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let mark { Text(mark).frame(width: 12) }
            Text(text).fixedSize(horizontal: false, vertical: true)
            then()
        }
    }
    private func act(_ t: String, _ run: @escaping () -> Void) -> some View {
        Button(t, action: run).buttonStyle(.plain).foregroundStyle(model.accent)
    }
}

// MARK: - the scope menu

/// The list `\` opens over the question box, with its search field: the notebooks, the web, the library with its tags and
/// its works. What is in scope is in ink, what is out is grey. Return (or a click) adds the row chosen, or takes it out,
/// and the list stays as it is, for the next one; Esc closes it. Its sizes are fixed, never measured (see MentionMenu).
struct ScopeMenu: View {
    @Environment(AppModel.self) private var model
    let width: CGFloat
    let room: CGFloat
    let close: (_ keep: String?) -> Void   // what is left in the box: `\` and more, or nothing (nil)
    let left: () -> Void                   // the keyboard went elsewhere
    static let key = "\\"
    @Local private var text = ""
    @Local private var rows: [ScopeRow] = []
    @Local private var index = 0
    @Local private var looked = false
    @Local private var asked = 0
    @FocusState private var focused: Bool
    private static let high: CGFloat = 26, head: CGFloat = 24, gap: CGFloat = 11

    private func look(_ q: String) async {
        if looked { try? await Task.sleep(for: .milliseconds(50)) }
        guard !Task.isCancelled else { return }
        await model.scopeTask?.value
        let got = await model.scopeRows(q) ?? []
        guard !Task.isCancelled else { return }
        rows = got; index = 0; looked = true
    }
    private func toggle(_ i: Int) {
        guard rows.indices.contains(i) else { return }
        index = i
        let r = rows[i]
        model.changeScope(r.sign, r.kind, r.id)
        rows[i].state = r.state == "in" ? "out" : "in"     // at once; the others when the server has said
        asked += 1
        let mine = asked, shown = text
        Task {
            await model.scopeTask?.value
            guard mine == asked, shown == text, let now = await model.scopeRows("", of: rows), mine == asked, shown == text, now.count == rows.count else { return }
            rows = now
        }
    }
    private func line(_ i: Int) -> Bool { i > 0 && rows[i].group != rows[i - 1].group }
    private func heading(_ i: Int) -> String? { i == 0 || rows[i].kind != rows[i - 1].kind ? rows[i].heading : nil }
    private var tall: CGFloat {
        rows.indices.reduce(0) { $0 + Self.high + (line($1) ? Self.gap : 0) + (heading($1) == nil ? 0 : Self.head) }
    }

    var body: some View {
        let inner = max(200, width - 28)
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text(looked ? "No matches" : "Looking…").font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 6)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(rows.indices, id: \.self) { i in
                                VStack(alignment: .leading, spacing: 0) {
                                    if line(i) {
                                        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: inner, height: 1).padding(.horizontal, 10).padding(.vertical, 5)
                                    }
                                    if let h = heading(i) {
                                        Text(h).font(.system(size: 11)).foregroundStyle(.secondary)
                                            .padding(.horizontal, 10).padding(.top, 4).frame(height: Self.head, alignment: .leading)
                                    }
                                    row(rows[i], inner, chosen: i == index)
                                        .onTapGesture { toggle(i) }
                                }
                                .id(i)
                            }
                        }
                    }
                    .frame(height: min(tall, max(104, min(390, room - 70))))
                    .onChange(of: index) { proxy.scrollTo(index) }
                }
            }
            Divider().padding(.vertical, 3)
            HStack(spacing: 6) {
                Text(Self.key).font(.system(size: 14, weight: .semibold)).foregroundStyle(model.accent)
                TextField("Find a notebook, tag or work", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 13)).focused($focused)
                    .onSubmit { toggle(index) }
                    .onKeyPress(keys: [.return, KeyEquivalent("\u{03}")]) { _ in toggle(index); return .handled }
                    .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { p in
                        index = p.key == .upArrow ? max(0, index - 1) : min(max(rows.count - 1, 0), index + 1)
                        return .handled
                    }
                    .onKeyPress(.tab) { .handled }
                    .onKeyPress(.escape) { close(nil); return .handled }
                    .onKeyPress(.delete) { if text.isEmpty { close(nil); return .handled }; return .ignored }
                    .onChange(of: text) { old, new in
                        // "\ " and "\1" are text, not a search
                        if old.isEmpty, new.count == 1, let c = new.first, c.isWhitespace || c.isNumber { close(Self.key + new) }
                    }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
        .onAppear { focused = true }
        .onChange(of: focused) { was, now in if was, !now { Task { try? await Task.sleep(for: .milliseconds(250)); if !focused, NSApp.isActive { left() } } } }
        .task(id: text) { await look(text) }
    }

    private func row(_ r: ScopeRow, _ inner: CGFloat, chosen: Bool) -> some View {
        HStack(spacing: 10) {
            Text(r.name).font(.system(size: 13, weight: r.state == "in" ? .semibold : .regular))
                .foregroundStyle(r.state == "out" ? Color.secondary : Color.primary).lineLimit(1)
                .frame(maxWidth: r.sub.isEmpty ? .infinity : (inner * 0.34).rounded(), alignment: .leading)
            if !r.sub.isEmpty {
                Text(r.sub).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            if chosen {
                Text(r.sign == "-" ? "−" : "+").font(.system(size: 14, weight: .semibold)).foregroundStyle(model.accent).fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .frame(width: inner + 20, height: Self.high)
        .background(chosen ? model.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .help(r.sub.isEmpty ? r.name : "\(r.name): \(r.sub)")
        .accessibilityElement(children: .combine)
        .accessibilityValue(r.state == "in" ? "In scope" : r.state == "part" ? "Partly in scope" : "Not in scope")
    }
}
