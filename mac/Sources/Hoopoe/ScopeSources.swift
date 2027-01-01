import AppKit
import SwiftUI

// What a saved scope draws on, and the New Conversation sheet, where a scope can be chosen or made (0.44.78: native).

/// One thing a source is narrowed to ("+") or goes without ("-"): a tag, a work, a notebook, a site, a folder.
struct SourceRule: Hashable {
    var sign: String, kind: String, value: String, label: String, title: String
    init(sign: String, kind: String, value: String, label: String, title: String = "") {
        self.sign = sign; self.kind = kind; self.value = value; self.label = label; self.title = title
    }
    init(_ a: [String]) {
        func at(_ i: Int) -> String { a.indices.contains(i) ? a[i] : "" }
        self.init(sign: at(0), kind: at(1), value: at(2), label: at(3).isEmpty ? at(2) : at(3), title: at(4))
    }
    var array: [String] { [sign, kind, value, label, title] }
}

/// A scope's four sources: each used or not, all of it or narrowed by its rules.
struct ScopeSources: Hashable {
    struct One: Hashable { var on = false; var rules: [SourceRule] = []; var path = "" }
    static let kinds: [(id: String, name: String, symbol: String, empty: String)] = [
        ("library", "Library", "building.columns", "Library: all"),
        ("vault", "Notebooks", "text.book.closed", "Notebooks: all"),
        ("web", "Websites", "globe", "Websites: any site"),
        ("folder", "Folder", "folder", "Narrow to a subfolder or kind of file")]
    var of: [String: One] = ["library": One(on: true), "vault": One(), "web": One(), "folder": One()]

    init() {}
    init(_ j: J) {
        for k in Self.kinds {
            let s = j[k.id]
            of[k.id] = One(on: s["on"].bool, rules: s["rules"].list.map { SourceRule(($0.v as? [Any] ?? []).map { J($0).str }) }, path: s["path"].str)
        }
    }
    var dict: [String: Any] {
        var d: [String: Any] = [:]
        for (k, s) in of {
            var o: [String: Any] = ["on": s.on, "rules": s.rules.map(\.array)]
            if k == "folder" { o["path"] = s.path }
            d[k] = o
        }
        return d
    }

    /// What it draws on, as one plain phrase: "#face in your library and all your notebooks".
    var phrase: String {
        func part(_ k: String) -> String {
            guard let s = of[k], s.on else { return "" }
            let plus = s.rules.filter { $0.sign == "+" }.map(\.label), minus = s.rules.filter { $0.sign != "+" }.map(\.label)
            let not = minus.isEmpty ? "" : " but not " + minus.joined(separator: ", ")
            let some = plus.joined(separator: ", ")
            switch k {
            case "library": return (plus.isEmpty ? "all your library" : some + " in your library") + not
            case "vault": return (plus.isEmpty ? "all your notebooks" : "your notebooks " + some) + not
            case "web": return (plus.isEmpty ? "any website" : some) + not
            default:
                guard !s.path.isEmpty else { return "a folder, once you choose it" }
                return "the folder \((s.path as NSString).lastPathComponent)" + (plus.isEmpty ? "" : " (\(some))") + not
            }
        }
        let parts = Self.kinds.map { part($0.id) }.filter { !$0.isEmpty }
        let said = parts.count > 1 ? parts.dropLast().joined(separator: "; ") + " and " + parts.last! : parts.first ?? ""
        return said.isEmpty ? "Nothing: the AI model alone" : said.prefix(1).uppercased() + said.dropFirst()
    }
}

/// The sources, a row each: the icon uses the source or leaves it out; an empty field is all of it, and what's typed there
/// narrows it. A token's name switches it between taken in and left out.
struct SourcesEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var sources: ScopeSources

    private func change(_ k: String, _ f: (inout ScopeSources.One) -> Void) {
        var s = sources
        f(&s.of[k, default: .init()])
        sources = s
    }
    private func chooseFolder() {
        Task {
            guard let p = await choosePath(file: false, start: sources.of["folder"]?.path ?? "") else { return }
            change("folder") { $0.path = p; $0.on = true }
        }
    }
    private func search(_ k: String, _ q: String) async -> [Suggestion] {
        let path = sources.of["folder"]?.path ?? ""
        guard let api = model.api, let got = try? await api.json("/api/contexts-suggest?source=\(k)&q=\(q.urlQuery)&path=\(path.urlQuery)") else { return [] }
        let have = Set((sources.of[k]?.rules ?? []).map { $0.kind + "|" + $0.value })
        return J(got).list.map { o in
            Suggestion(id: o["kind"].str + "|" + o["value"].str, lead: o["kind"].str == "vault" ? "notebook" : o["kind"].str,
                       title: o["label"].str, sub: o["title"].str, count: o["count"].str)
        }.filter { !have.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(ScopeSources.kinds, id: \.id) { k in row(k) }
        }
    }

    private func row(_ k: (id: String, name: String, symbol: String, empty: String)) -> some View {
        let s = sources.of[k.id] ?? .init()
        return HStack(alignment: .top, spacing: 8) {
            Button {
                if k.id == "folder", !s.on, s.path.isEmpty { chooseFolder() } else { change(k.id) { $0.on.toggle() } }
            } label: {
                Image(systemName: k.symbol).foregroundStyle(s.on ? model.accent : Color.secondary.opacity(0.6)).frame(width: 22, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help((s.on ? "Leave out " : "Use ") + k.name).accessibilityLabel(k.name).accessibilityValue(s.on ? "used" : "left out")
            if k.id == "folder", !s.on || s.path.isEmpty {
                Button("Choose…") { chooseFolder() }.rowButton().frame(minHeight: 30)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    if k.id == "folder" {
                        Button { chooseFolder() } label: { PathText(path: s.path) }.buttonStyle(.plain).frame(minHeight: 22)
                    }
                    TokenField(label: k.name, placeholder: k.empty,
                               tokens: s.rules.map { Token(text: $0.label, lead: $0.kind == "item" ? "item" : "", out: $0.sign != "+") },
                               search: { await search(k.id, $0) },
                               pick: { r, out in
                                   let p = r.id.split(separator: "|", maxSplits: 1).map(String.init)
                                   change(k.id) { $0.rules.append(SourceRule(sign: out ? "-" : "+", kind: p.first ?? "", value: p.count > 1 ? p[1] : "", label: r.title, title: r.sub)) }
                               },
                               drop: { i in change(k.id) { if $0.rules.indices.contains(i) { $0.rules.remove(at: i) } } },
                               flip: { i in change(k.id) { if $0.rules.indices.contains(i) { $0.rules[i].sign = $0.rules[i].sign == "+" ? "-" : "+" } } })
                        .disabled(!s.on)
                }
            }
        }
    }
}

// MARK: - New Conversation

let sheetWidth: CGFloat = 560

/// Name, voice and scope in one sheet; the scope's sources open in it. A saved scope unchanged is used as it is; sources
/// changed here are saved as a scope (named as asked, or after the conversation); the library alone needs none.
struct NewConversationSheet: View {
    static let width = sheetWidth
    @Environment(AppModel.self) private var model
    @Local private var name = ""
    @Local private var voice = ""
    @Local private var saved = ""             // the scope chosen, "" when made here
    @Local private var sources = ScopeSources()
    @Local private var open = false
    @Local private var keep = false
    @Local private var keepName = ""
    @Local private var starting = false
    @FocusState private var focus: String?

    private func close() { model.newConversationSheet = false }
    private func use(_ id: String) async {
        saved = id
        guard !id.isEmpty else { sources = ScopeSources(); return }
        if let api = model.api, let d = try? await api.json("/api/contexts/\(id)"), saved == id { sources = ScopeSources(J(d)["sources"]) }
    }
    private func start() {
        guard !starting, let api = model.api else { return }
        starting = true
        Task {
            var scope = saved
            let wanted = keep ? keepName.trimmingCharacters(in: .whitespaces) : ""
            if scope.isEmpty, keep || sources != ScopeSources() {
                let title = [wanted, name.trimmingCharacters(in: .whitespaces), "Untitled scope"].first { !$0.isEmpty }!
                do { scope = try await api.call("/api/contexts", body: ["title": title, "sources": sources.dict] as [String: Any])["id"] as? String ?? "" }
                catch { model.fail(error); starting = false; return }
            }
            model.startFromSheet(name: name, voice: voice, scope: scope)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Name") {
                TextField("Name", text: $name, prompt: Text("Name the conversation")).textFieldStyle(.plain).labelsHidden()
                    .focused($focus, equals: "name").onSubmit { start() }
            }
            row("Voice") {
                Choice("Voice", [("", "Hoopoe")] + model.voices.map { ($0.id, $0.name) }, selection: voice) { voice = $0 }
                Spacer(minLength: 0)
            }
            row("Scope") {
                Choice("Scope", [("", "Custom")] + model.contexts.map { ($0.id, $0.title) }, selection: saved) { id in Task { await use(id) } }
                HStack(spacing: 8) {
                    Text(sources.phrase).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).opacity(open ? 0 : 1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0))
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
                .onTapGesture { withAnimation(Motion.snappy(0.2)) { open.toggle() } }
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(focus == "sources" && !open ? 0.06 : 0)).padding(.horizontal, -6).padding(.vertical, 7))
                .focusable(true, interactions: .edit).focused($focus, equals: "sources").focusEffectDisabled()
                .onKeyPress(keys: [.space, .return]) { _ in withAnimation(Motion.snappy(0.2)) { open.toggle() }; return .handled }
                .accessibilityElement(children: .ignore).accessibilityLabel("Sources").accessibilityValue(sources.phrase).accessibilityAddTraits(.isButton)
            }
            if open {
                VStack(alignment: .leading, spacing: 10) {
                    SourcesEditor(sources: Binding(get: { sources }, set: { sources = $0; saved = "" }))
                    if saved.isEmpty {
                        HStack(spacing: 8) {
                            Toggle("Save as", isOn: Binding(get: { keep }, set: { keep = $0; if keep { if keepName.isEmpty { keepName = name }; focus = "keep" } })).toggleStyle(TickStyle())
                            TextField("Scope name", text: $keepName, prompt: Text("Name the scope")).textFieldStyle(.plain).labelsHidden()
                                .focused($focus, equals: "keep").padding(.horizontal, 7).padding(.vertical, 4).fieldBox(radius: 6).disabled(!keep).opacity(keep ? 1 : 0.45)
                        }
                        .font(.system(size: 13))
                    }
                }
                .padding(.leading, 82).padding(.vertical, 12)
                .transition(.opacity)
                Divider()
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { close() }
                Button("Start") { start() }.buttonStyle(.borderedProminent).disabled(starting)
            }
            .controlSize(.large).padding(.top, 16)
        }
        .font(.system(size: 14))
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 18)
        .frame(width: Self.width)
        .background(Surface.middle)
        .escCloses { close() }
        .task {
            voice = model.controls.voice
            focus = "name"
            if let id = ContextChoice.context(model.lastNewEnv), model.contexts.contains(where: { $0.id == id }) { await use(id) }
        }
    }

    private func row<V: View>(_ label: String, @ViewBuilder _ control: () -> V) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
            control()
        }
        .frame(minHeight: 46)
        .overlay(alignment: .bottom) { Divider() }
    }
}
