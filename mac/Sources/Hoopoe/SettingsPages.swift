import AppKit
import SwiftUI

// Settings → Appearance and Settings → Corpus (0.44.78: native). Sound is in Sounds.swift, Hotkeys in Hotkeys.swift.

struct AppearancePane: View {
    @Environment(AppModel.self) private var model
    @Local private var now: [String: Any] = [:]
    @Local private var tab = 0
    static let tabs = ["Window", "Conversations", "App icon"]
    private static let colors: [(hex: String, name: String)] = [
        ("#2f6fed", "Blue"), ("#8e4ec6", "Purple"), ("#e0457b", "Pink"), ("#e5484d", "Red"), ("#f2771a", "Orange"), ("#e6b800", "Yellow"),
        ("#30a46c", "Green"), ("#12a5a5", "Teal"), ("#6e6e73", "Graphite"), ("#b27a5f", "Faded terracotta"), ("#9f7666", "Dusty clay"),
        ("#8c7a6c", "Warm taupe"), ("#bd8a63", "Muted cinnamon"), ("#ad8a57", "Ochre"), ("#a8724f", "Soft sienna")]
    private static let themeAccent = ["grey": "#2f6fed", "patina": "#b27a5f", "sand": "#bd8a63"]     // a theme brings its own accent

    private func value(_ k: String) -> String { J(now[k]).str }
    private func set(_ change: [String: Any]) {
        now.merge(change) { $1 }
        Task {
            do { try await model.api?.call("/api/appearance", body: change); await model.loadAppearance() }
            catch { model.fail(error); await load() }
        }
    }
    private func load() async { if let d = try? await model.api?.json("/api/appearance") as? [String: Any] { now = d } }
    private func menu(_ name: String, _ key: String, _ options: [(String, String)]) -> some View {
        SettingRow(name) { Choice(name, options, selection: value(key)) { set([key: $0]) } }
    }

    var body: some View {
        SettingsPage(title: "Appearance", tabs: Self.tabs, tab: $tab) {
            if now.isEmpty { EmptyView() } else if tab == 0 { window } else if tab == 1 { conversations } else { icon }
        }
        .task { await load() }
        .findsSetting("appearance", tabs: Self.tabs, tab: $tab)
    }

    @ViewBuilder private var window: some View {
        SettingRow("Light or dark") {
            Picker("Light or dark", selection: Binding(get: { value("theme") }, set: { set(["theme": $0]) })) {
                Image(systemName: "display").help("As the Mac").tag("system")
                Image(systemName: "sun.max").help("Light").tag("light")
                Image(systemName: "moon").help("Dark").tag("dark")
            }
            .pickerStyle(.segmented).controlSize(.regular).fixedSize()
        }
        SettingRow("Theme") {
            Choice("Theme", [("grey", "Grey and blue"), ("patina", "Patina"), ("sand", "Sand")], selection: value("palette")) {
                set(["palette": $0, "accent": Self.themeAccent[$0] ?? "#2f6fed"])
            }
        }
        menu("Interface font", "font", [("system", "System"), ("serif", "Serif"), ("rounded", "Rounded"), ("mono", "Monospaced")])
        menu("Notifications", "notice_position", [("top-right", "Top right"), ("top-left", "Top left"), ("bottom-right", "Bottom right"), ("bottom-left", "Bottom left")])
        SettingRow("Usage meter") {
            Choice("Usage meter", [(0, "Always"), (50, "From 50% used"), (60, "From 60% used"), (75, "From 75% used"), (85, "From 85% used"), (95, "From 95% used"), (101, "Never")],
                   selection: J(now["usage_from"]).int ?? 75) { set(["usage_from": $0]) }
        }
        SettingRow("Accent") { Swatches(label: "Accent", colors: Self.colors, selection: value("accent")) { set(["accent": $0]) } }
    }
    @ViewBuilder private var conversations: some View {
        menu("Your questions", "question_font", [("newyork", "New York"), ("iowan", "Iowan Old Style"), ("charter", "Charter"), ("georgia", "Georgia"), ("sfpro", "SF Pro"),
                                                 ("artisan", "The Artisan"), ("noteworthy", "Noteworthy"), ("helvetica", "Helvetica Neue"), ("sfmono", "SF Mono")])
        menu("Hoopoe's answers", "response_font", [("newyork", "New York"), ("iowan", "Iowan Old Style"), ("charter", "Charter"), ("georgia", "Georgia"), ("sfpro", "SF Pro"),
                                                   ("sfmono", "SF Mono"), ("menlo", "Menlo"), ("monaco", "Monaco"), ("andale", "Andale Mono")])
        menu("Margin comments", "eli_font", [("helvetica", "Helvetica Neue"), ("avenir", "Avenir Next"), ("rounded", "SF Rounded"), ("noteworthy", "Noteworthy"), ("chalkboard", "Chalkboard SE")])
        menu("Text size", "font_size", [("small", "Small"), ("medium", "Medium"), ("large", "Large")])
        menu("Margins", "margins", [("wide", "Wide"), ("medium", "Medium"), ("narrow", "Narrow")])
        menu("Line spacing", "line_spacing", [("compact", "Compact"), ("medium", "Medium"), ("airy", "Airy")])
        menu("Citations", "cite_style", [("sidenotes", "Numbers, sources in the margin"), ("text", "Author and year, in the text")])
        SettingRow("Citation color") {
            Swatches(label: "Citation color", colors: Array(Self.colors.prefix(9)), selection: value("cite_color"), accentFirst: true) { set(["cite_color": $0]) }
        }
    }
    private var icon: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dock icon").font(.system(size: 13, weight: .medium))
            HStack(spacing: 14) {
                ForEach(AppModel.iconStyles, id: \.self) { s in
                    let on = value("icon_style") == s, name = s.prefix(1).uppercased() + s.dropFirst()
                    Button { set(["icon_style": s]) } label: {
                        VStack(spacing: 6) {
                            if let u = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Icons"), let img = NSImage(contentsOf: u) {
                                Image(nsImage: img).resizable().interpolation(.high).frame(width: 72, height: 72)
                            }
                            Text(name).font(.system(size: 12)).foregroundStyle(on ? .primary : .secondary)
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(on ? 0.07 : 0)))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? model.accent : .clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Settings' search opened a setting of this page: its tab is chosen and its row lit for a moment.
private struct FindsSetting: ViewModifier {
    @Environment(AppModel.self) private var model
    let pane: String
    let tabs: [String]
    @Binding var tab: Int
    private func find() {
        guard let l = model.settingsFind, let e = SettingsIndex.entries.first(where: { $0.pane == pane && $0.label == l }) else { return }
        tab = tabs.firstIndex(of: e.tab) ?? 0
        model.settingsFind = nil
        model.light(l)
    }
    func body(content: Content) -> some View { content.onAppear { find() }.onChange(of: model.settingsFind) { find() } }
}
extension View {
    func findsSetting(_ pane: String, tabs: [String], tab: Binding<Int>) -> some View { modifier(FindsSetting(pane: pane, tabs: tabs, tab: tab)) }
}
extension AppModel {
    func light(_ name: String) {
        settingLit = name
        Task { try? await Task.sleep(for: .seconds(1.2)); if settingLit == name { withAnimation(Motion.easeOut(0.3)) { settingLit = nil } } }
    }
}

// MARK: - how the Corpus is read and kept

/// The Corpus's settings, kept in the index's own file: read once, saved one by one. Settings → Corpus and the Corpus's
/// Sources show the same ones.
@MainActor @Observable final class CorpusSettings {
    private(set) var values: [String: String] = [:]
    private var rebuild: Set<String> = []
    var loaded = false
    var available = true
    var rerank = ""                 // how the reranker is doing, when it isn't just ready
    var bridgeSet = false
    var bridgeProblem = ""
    var models: [String: [Choice<String>.Option]] = [:]
    @ObservationIgnored weak var model: AppModel?

    func on(_ k: String) -> Bool { values[k] == "yes" }
    subscript(_ k: String) -> String { values[k] ?? "" }
    func flag(_ k: String) -> Binding<Bool> { Binding(get: { self.on(k) }, set: { self.set(k, $0 ? "yes" : "no") }) }

    func load(_ m: AppModel) async {
        model = m
        guard let api = m.api, let d = try? await api.json("/api/index/settings") else { return }
        let j = J(d)
        available = j["available"].bool
        values = Dictionary(j["settings"].list.map { ($0["key"].str, $0["value"].str) }, uniquingKeysWith: { a, _ in a })
        rebuild = Set(j["settings"].list.filter { $0["needs_rebuild"].bool }.map { $0["key"].str })
        loaded = true
    }
    func set(_ k: String, _ v: String) {
        guard let model, let api = model.api, values[k] != v else { return }
        if rebuild.contains(k), !NSAlert.confirm("Save anyway?", "It applies after a full rebuild of the Corpus, which takes many hours.") { return }
        let was = values[k]
        values[k] = v
        Task {
            do { try await api.call("/api/index/settings", body: ["key": k, "value": v]) }
            catch { values[k] = was; model.fail(error) }
            if k.hasPrefix("RERANK") { try? await Task.sleep(for: .milliseconds(500)); await loadRerank() }
        }
    }
    /// The models to choose from, looked up now.
    func loadModels(_ kind: String) async {
        guard models[kind] == nil, let d = try? await model?.api?.json("/api/index/models?kind=\(kind)") else { return }
        models[kind] = J(d)["options"].list.map { Choice<String>.Option(id: $0["id"].str, title: $0["id"].str.split(separator: "/").last.map(String.init) ?? "", note: $0["note"].str) }
    }
    func loadRerank() async {
        while !Task.isCancelled {
            guard let d = try? await model?.api?.json("/api/status") else { return }
            let r = J(d)["rerank"], state = r["state"].str
            rerank = !on("RERANK") ? "" : state == "loading" ? "Getting it ready…" : state == "failed" ? "Couldn't load: \(r["error"].str)" : ""
            guard on("RERANK"), state == "loading" else { return }
            try? await Task.sleep(for: .seconds(3))
        }
    }
    func loadBridge() async { if let d = try? await model?.api?.json("/api/zotero/bridge") { bridgeSet = J(d)["set"].bool } }
    func saveBridge(_ token: String) {
        Task {
            do {
                guard let r = try await model?.api?.call("/api/zotero/bridge", body: ["token": token]) else { return }
                let b = J(r)
                bridgeSet = b["set"].bool
                bridgeProblem = b["set"].bool && !b["works"].bool ? (b["error"].str.isEmpty ? "Not accepted" : b["error"].str) : ""
            } catch { model?.fail(error) }
        }
    }

    // ---------- what may be typed ----------
    nonisolated static func tag(_ s: String) -> String { let t = s.trimmingCharacters(in: .whitespaces); return t.isEmpty ? "The tag needs a name" : t.count > 100 ? "At most 100 characters" : "" }
    nonisolated static func number(_ lo: Double, _ hi: Double, whole: Bool = true) -> (String) -> String {
        { s in
            guard let n = Double(s), n >= lo, n <= hi, !whole || n == n.rounded() else { return whole ? "A whole number from \(Int(lo)) to \(Int(hi))" : "A number from \(lo.formatted()) to \(hi.formatted())" }
            return ""
        }
    }
    nonisolated static func languages(_ s: String) -> String {
        wrong(s.split(separator: "+").map(String.init), "a Tesseract code, like eng, fra or fas") { $0.range(of: #"^[A-Za-z]{3}(_[A-Za-z]+)*$"#, options: .regularExpression) != nil }
    }
    nonisolated static func folders(_ s: String) -> String { wrong(s.split(separator: ",").map(String.init), "a folder's name: no paths") { !$0.contains("/") } }
    nonisolated static func sites(_ s: String) -> String {
        wrong(s.components(separatedBy: .newlines), "a site, like iep.utm.edu") {
            $0.range(of: #"^(https?://)?([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,}(:\d+)?(/[^\s;]*)?$"#, options: .regularExpression) != nil
        }
    }
    private nonisolated static func wrong(_ parts: [String], _ what: String, _ ok: (String) -> Bool) -> String {
        let bad = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !ok($0) }
        return bad.isEmpty ? "" : bad.map { "“\($0)”" }.joined(separator: ", ") + (bad.count == 1 ? " isn't " : " aren't ") + what
    }
}

struct CorpusPane: View {
    @Environment(AppModel.self) private var model
    @Local private var tab = 0
    @Local private var token = ""
    @FocusState private var tokenFocused: Bool
    static let tabs = ["Library tags", "Reading", "Search", "Upkeep"]
    private var s: CorpusSettings { model.corpusSettings }

    var body: some View {
        SettingsPage(title: "Corpus", tabs: Self.tabs, tab: $tab) {
            if !s.loaded { EmptyView() }
            else if !s.available { Text("The Corpus isn't set up on this Mac yet").foregroundStyle(.secondary).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading) }
            else if tab == 0 { tags } else if tab == 1 { reading } else if tab == 2 { search } else { upkeep }
        }
        .task { await s.load(model); await s.loadBridge(); await s.loadRerank() }
        .task { s.model = model; await s.loadModels("embed"); await s.loadModels("rerank") }
        .findsSetting("corpus", tabs: Self.tabs, tab: $tab)
    }

    private func tagged(_ name: String, note: String = "", _ tag: String, _ flag: String) -> some View {
        SettingRow(name, note: note) {
            HStack(spacing: 10) {
                CheckedField(label: name, value: s[tag], mono: true, check: CorpusSettings.tag) { s.set(tag, $0) }.disabled(!s.on(flag)).opacity(s.on(flag) ? 1 : 0.45)
                Toggle(name, isOn: s.flag(flag))
            }
        }
    }
    private func saveToken() {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        token = ""; s.saveBridge(t)
    }
    @ViewBuilder private var tags: some View {
        tagged("Tag items with no attachment", note: "Web snapshots and links don't count", "NOTEXT_TAG", "ZOTERO_TAGS")
        tagged("Tag items with poor text", "MISREAD_TAG", "MISREAD_TAGGING")
        tagged("Tag items your notebooks cite", "READ_TAG", "READ_TAGGING")
        SettingRow("Debug Bridge token", note: s.bridgeProblem.isEmpty ? "Zotero → Settings → Advanced → Config Editor → extensions.zotero.debug-bridge.token" : s.bridgeProblem, sub: true) {
            SecureField("Debug Bridge token", text: $token, prompt: Text(s.bridgeSet ? "••••••" : "Paste the token")).textFieldStyle(.plain)
                .focused($tokenFocused).onSubmit { saveToken() }
                .onChange(of: tokenFocused) { if !tokenFocused { saveToken() } }
                .onChange(of: token) { was, now in if now.count > was.count + 5 { saveToken() } }     // pasted
                .onDisappear { saveToken() }
                .padding(.horizontal, 7).padding(.vertical, 4).fieldBox(radius: 6).frame(width: 150)
        }
        .disabled(!["ZOTERO_TAGS", "MISREAD_TAGGING", "READ_TAGGING"].contains { s.on($0) })
    }
    @ViewBuilder private var reading: some View {
        SettingRow("Fix EPUBs that open blank") { Toggle("Fix EPUBs that open blank", isOn: s.flag("FIX_EPUBS")) }
        SettingRow("OCR scanned PDFs") { Toggle("OCR scanned PDFs", isOn: s.flag("OCR_ENABLED")) }
        Group {
            SettingRow("Engine", sub: true) {
                Choice("Engine", [("apple", "Apple · Latin scripts"), ("tesseract", "Tesseract · more languages")], selection: s["OCR_ENGINE"] == "tesseract" ? "tesseract" : "apple") { s.set("OCR_ENGINE", $0) }
            }
            SettingRow("Languages", sub: true) {
                CheckedField(label: "Languages", value: s["OCR_LANGS"], width: 140, mono: true, placeholder: "eng+fra+fas", check: CorpusSettings.languages) { s.set("OCR_LANGS", $0) }
            }
            .disabled(s["OCR_ENGINE"] != "tesseract")
            SettingRow("Keep originals", sub: true) { Toggle("Keep originals", isOn: s.flag("BACKUP_ENABLED")) }
            SettingRow("Originals' folder", sub: true) { FolderSetting(key: "BACKUP_DIR") }.disabled(!s.on("BACKUP_ENABLED"))
        }
        .disabled(!s.on("OCR_ENABLED"))
        SettingRow("Read again below") {
            HStack(spacing: 6) {
                CheckedField(label: "Read again below", value: s["MISREAD_BELOW"], width: 48, check: CorpusSettings.number(50, 100)) { s.set("MISREAD_BELOW", $0) }
                Text("% text quality").font(.system(size: 13))
            }
        }
    }
    private func modelMenu(_ name: String, _ key: String, _ kind: String, _ example: String) -> some View {
        let cur = s[key], listed = s.models[kind] ?? []
        let short = cur.split(separator: "/").last.map(String.init) ?? cur
        let options = (listed.contains { $0.id == cur } ? listed : [Choice<String>.Option(id: cur, title: short)] + listed) + [Choice<String>.Option(id: "\u{1}", title: "Other…")]
        return Choice(name, options: options, selection: cur) { v in
            if v != "\u{1}" { s.set(key, v); return }
            guard let typed = TextQuestion.ask(name, value: "", info: example) else { return }
            s.set(key, typed)
        }
    }
    @ViewBuilder private var search: some View {
        SettingRow("Embedding model") { modelMenu("Embedding model", "EMBED_MODEL", "embed", "An Ollama model, like bge-m3") }
        SettingRow("Rerank results") { Toggle("Rerank results", isOn: s.flag("RERANK")) }
        SettingRow("Reranker", note: s.rerank, sub: true) { modelMenu("Reranker", "RERANK_MODEL", "rerank", "A Hugging Face model, like BAAI/bge-reranker-v2-m3") }
            .disabled(!s.on("RERANK"))
    }
    @ViewBuilder private var upkeep: some View {
        SettingRow("Compact after each update") { Toggle("Compact after each update", isOn: s.flag("COMPACT")) }
        SettingRow("Compact when deleted passages reach", sub: true) {
            HStack(spacing: 6) {
                CheckedField(label: "Share of the Corpus", value: s["COMPACT_SHARE"], width: 44, check: CorpusSettings.number(1, 90)) { s.set("COMPACT_SHARE", $0) }
                Text("% of the Corpus and").font(.system(size: 13))
                CheckedField(label: "Size", value: s["COMPACT_GB"], width: 44, check: CorpusSettings.number(0.1, 100, whole: false)) { s.set("COMPACT_GB", $0) }
                Text("GB").font(.system(size: 13))
            }
        }
        .disabled(!s.on("COMPACT"))
    }
}

/// A folder among the Corpus's settings: its path, and a button to choose another.
struct FolderSetting: View {
    @Environment(AppModel.self) private var model
    let key: String
    var body: some View {
        let path = model.corpusSettings[key]
        HStack(spacing: 10) {
            if !path.isEmpty { PathText(path: path) }
            Button(path.isEmpty ? "Choose…" : "Change…") {
                Task { if let p = await choosePath(file: false, start: path) { model.corpusSettings.set(key, p) } }
            }
            .rowButton()
        }
    }
}
