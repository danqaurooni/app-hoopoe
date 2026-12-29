import Foundation

// SQLite gives 0/1 for booleans and the server sometimes sends numbers as strings: decode leniently.
extension KeyedDecodingContainer {
    func flexBool(_ key: Key) -> Bool {
        if let b = try? decode(Bool.self, forKey: key) { return b }
        if let i = try? decode(Int.self, forKey: key) { return i != 0 }
        if let d = try? decode(Double.self, forKey: key) { return d != 0 }
        return false
    }
    func flexDouble(_ key: Key) -> Double? {
        if let d = try? decode(Double.self, forKey: key) { return d }
        if let s = try? decode(String.self, forKey: key) { return Double(s) }
        return nil
    }
    func flexString(_ key: Key) -> String? {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        if let d = try? decode(Double.self, forKey: key) { return String(Int(d)) }
        return nil
    }
    func flexStrings(_ key: Key) -> [String] {
        if let a = try? decode([String].self, forKey: key) { return a }
        if let a = try? decode([Int].self, forKey: key) { return a.map(String.init) }
        return []
    }
}

/// One thing a conversation draws on: Library, Web, the vault, a Zotero tag ("collection"), a context,
/// a skill ("prompt"), an attachment (file or Obsidian note), or another conversation.
/// A project: a folder of conversations sharing instructions, files and memory (as in Claude).
/// A conversation's summary, about 100 words, written again after each answer.
struct ConvSummary: Decodable, Equatable {
    var abstract: String
    var answers: Int?
    var at: Double?
}

struct Attachment: Codable, Hashable {
    var type: String
    var id: String? = nil
    var path: String? = nil
    var title: String? = nil
    var name: String? = nil
    var sources: JSONValue? = nil   // "own": the scope this conversation changed for itself (Scope.swift)
    var ops: JSONValue? = nil       // "changes": what was changed since the last question, and from what
    var at: JSONValue? = nil
    var text: String? = nil   // a "brief": the conversation's description, as written in New conversation

    var key: String { "\(type):\(id ?? path ?? "")" }
    var dict: [String: Any] {
        var d: [String: Any] = ["type": type]
        if let id { d["id"] = id }
        if let path { d["path"] = path }
        if let title { d["title"] = title }
        if let name { d["name"] = name }
        if let text { d["text"] = text }
        if let sources { d["sources"] = sources.any }
        if let ops { d["ops"] = ops.any }
        if let at { d["at"] = at.any }
        return d
    }
    static let library = Attachment(type: "library")
    static let web = Attachment(type: "web")
    static let vault = Attachment(type: "vault")
    func same(_ o: Attachment) -> Bool { key == o.key }
}

struct Controls: Codable, Hashable {
    var depth = "standard"
    var length = "paragraph"
    var language = "standard"
    var voice = ""
    // As in Claude Desktop, the last model and effort chosen carry over to new conversations.
    var model = UserDefaults.standard.string(forKey: "model") ?? ""     // "" = Claude Code's default
    var effort = UserDefaults.standard.string(forKey: "effort") ?? ""   // "" = the model's default

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        depth = (try? c.decode(String.self, forKey: .depth)) ?? "standard"
        length = (try? c.decode(String.self, forKey: .length)) ?? "paragraph"
        language = (try? c.decode(String.self, forKey: .language)) ?? "standard"
        voice = (try? c.decode(String.self, forKey: .voice)) ?? ""
        if let m = try? c.decode(String.self, forKey: .model) { model = m }
        if let e = try? c.decode(String.self, forKey: .effort) { effort = e }
    }
    var dict: [String: Any] { ["depth": depth, "length": length, "language": language, "voice": voice, "model": model, "effort": effort] }

    struct ModelChoice: Identifiable { let id: String; let name: String; let about: String }
    static let models = [
        ModelChoice(id: "", name: "Default", about: "Claude Code's own choice"),
        ModelChoice(id: "fable", name: "Fable", about: "When Opus falls short: long, hard work"),
        ModelChoice(id: "opus", name: "Opus", about: "Start here for most questions"),
        ModelChoice(id: "sonnet", name: "Sonnet", about: "Smart and quick, for everyday questions"),
        ModelChoice(id: "haiku", name: "Haiku", about: "Fastest, for quick lookups"),
    ]
    static let efforts: [Option] = [
        Option(id: "", label: "Default"), Option(id: "low", label: "Low"), Option(id: "medium", label: "Medium"),
        Option(id: "high", label: "High"), Option(id: "xhigh", label: "Extra high"), Option(id: "max", label: "Max"),
    ]

    struct Option: Identifiable { let id: String; let label: String }
    struct Choice: Identifiable { let id: String; let title: String; let symbol: String; let options: [Option] }
    static let choices: [Choice] = [
        Choice(id: "depth", title: "Register", symbol: "square.stack.3d.down.right",   // the ids stay: saved conversations use them
               options: [Option(id: "fast", label: "Skim"), Option(id: "standard", label: "Read"), Option(id: "deep", label: "Study")]),
        Choice(id: "length", title: "Length", symbol: "text.alignleft",
               options: [Option(id: "sentence", label: "Sentence"), Option(id: "paragraph", label: "Paragraph"), Option(id: "multi", label: "Several paragraphs")]),
        Choice(id: "language", title: "Language", symbol: "textformat",
               options: [Option(id: "simple", label: "Simple"), Option(id: "standard", label: "Standard"), Option(id: "technical", label: "Technical")]),
    ]
    static func label(_ key: String, _ value: String) -> String {
        choices.first { $0.id == key }?.options.first { $0.id == value }?.label ?? value
    }
    subscript(key: String) -> String {
        get { key == "depth" ? depth : key == "length" ? length : key == "language" ? language
              : key == "model" ? model : key == "effort" ? effort : voice }
        set {
            switch key {
            case "depth": depth = newValue
            case "length": length = newValue
            case "language": language = newValue
            case "model": model = newValue
            case "effort": effort = newValue
            default: voice = newValue
            }
        }
    }
}

struct Conversation: Decodable, Identifiable, Hashable {
    let id: String
    var title: String
    var created: Double
    var pinned: Bool
    var archived: Bool
    var deleted: Double
    var controls: Controls?
    var context: [Attachment]
    var last: Double?
    var snippet: String?
    var found: String? = nil   // in the sidebar's search: where the words were said (when the title hasn't them)

    enum CodingKeys: String, CodingKey { case id, title, created, pinned, archived, deleted, controls, context, last, snippet }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? "Conversation"
        created = c.flexDouble(.created) ?? 0
        pinned = c.flexBool(.pinned)
        archived = c.flexBool(.archived)
        deleted = c.flexDouble(.deleted) ?? 0
        controls = try? c.decode(Controls.self, forKey: .controls)
        context = (try? c.decode([Attachment].self, forKey: .context)) ?? [.library]
        last = c.flexDouble(.last)
        snippet = try? c.decode(String.self, forKey: .snippet)
    }
    var time: Double { last ?? created }
    var isDeleted: Bool { deleted > 0 }
}

struct ContextSet: Decodable, Identifiable, Hashable {
    let id: String
    var title: String
    var tags: [String]
    var nItems: Int
    var notebooks: Bool // it draws on the notebooks
    var nChanged: Int   // items added or removed by hand
    enum CodingKeys: String, CodingKey { case id, title, tags, notebooks, n_items, n_added, n_removed }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? "Scope"
        tags = c.flexStrings(.tags)
        notebooks = c.flexBool(.notebooks)
        nItems = Int(c.flexDouble(.n_items) ?? 0)
        nChanged = Int(c.flexDouble(.n_added) ?? 0) + Int(c.flexDouble(.n_removed) ?? 0)
    }
}

struct Voice: Decodable, Identifiable, Hashable {
    let id: String
    var name: String
    var slug: String
    var nWorks: Int
    enum CodingKeys: String, CodingKey { case id, name, slug, n_works }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Voice"
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        nWorks = Int(c.flexDouble(.n_works) ?? 0)
    }
}

struct Prompt: Decodable, Identifiable, Hashable {
    let id: String
    var name: String
    var body: String
    /// What invokes it at the start of a question: "/compass" (as the server reads the name).
    var slug: String {
        name.lowercased().replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
    /// The skill.md description line, else the first line of text.
    var summary: String {
        if let r = body.range(of: #"(?m)^description:\s*(.+)$"#, options: .regularExpression) {
            return String(body[r]).replacingOccurrences(of: #"^description:\s*"#, with: "", options: .regularExpression)
        }
        return body.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# -").union(.whitespaces)) }
            .first { !$0.isEmpty && $0 != "---" } ?? ""
    }
}

struct Source: Decodable, Identifiable, Hashable {
    let key: String
    var authors: String
    var year: String
    var title: String
    var pages: [String]
    var via: String?
    var id: String { key }
    enum CodingKeys: String, CodingKey { case key, authors, year, title, pages, via }
    /// Pages as numbers go, not as text ("57, 109, 230", not "109, 230, 57"); a page that isn't a number ("xii") first.
    static func inOrder<S: Sequence>(_ pages: S) -> [String] where S.Element == String {
        Array(Set(pages)).sorted { a, b in
            switch (Int(a), Int(b)) {
            case let (x?, y?): x < y
            case (nil, _?): true
            case (_?, nil): false
            default: a.localizedStandardCompare(b) == .orderedAscending
            }
        }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        authors = (try? c.decode(String.self, forKey: .authors)) ?? ""
        year = c.flexString(.year) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        pages = c.flexStrings(.pages)
        via = try? c.decode(String.self, forKey: .via)
    }
    /// A conversation in the @ list, beside the library's works.
    init(conversation c: Conversation, when: String) {
        key = c.id; authors = when; year = ""; title = c.title; pages = []; via = "conversation"
    }
    var isConversation: Bool { via == "conversation" }
    var line: String { "\(authors.isEmpty ? "—" : authors) (\(year.isEmpty ? "n.d." : year)) \(title)" }
}

struct NoteRef: Decodable, Hashable {
    var path: String
    var title: String
}

struct RunInfo: Decodable, Hashable {
    var sources: [Source] = []
    var notes: [NoteRef] = []
    var voice: String?
    var log: [Step] = []          // what Hoopoe did to answer, in order (shown above the answer)
    var duration: Double?         // how long it took, in seconds (Hoopoe's preparing included, since 0.44.35)
    var timing: Timing?           // where that time went (the foot's breakdown)
    var ops: [ScopeOp] = []       // a question's: what was changed in the scope since the one before
    var news: [ScopeNews] = []    // … and what changed by itself
    enum CodingKeys: String, CodingKey { case sources, notes, voice, log, timing, ops, news, duration = "duration_s" }

    /// Where an answer's time went, in seconds: Hoopoe preparing, Claude Code starting, searching and reading (Hoopoe's
    /// tools), and Claude thinking and writing (the rest), with its turns and the tools' calls.
    struct Timing: Decodable, Hashable {
        var prepare: Double? = nil
        var start: Double? = nil
        var search: Double? = nil
        var searches: Int? = nil
        var read: Double? = nil
        var reads: Int? = nil
        var claude: Double? = nil
        var turns: Int? = nil
        enum CodingKeys: String, CodingKey {
            case searches, reads, turns
            case prepare = "prepare_s", start = "start_s", search = "search_s", read = "read_s", claude = "claude_s"
        }
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sources = (try? c.decode([Source].self, forKey: .sources)) ?? []
        notes = (try? c.decode([NoteRef].self, forKey: .notes)) ?? []
        voice = try? c.decode(String.self, forKey: .voice)
        log = (try? c.decode([Step].self, forKey: .log)) ?? []
        duration = try? c.decode(Double.self, forKey: .duration)
        timing = try? c.decode(Timing.self, forKey: .timing)
        ops = (try? c.decode([ScopeOp].self, forKey: .ops)) ?? []
        news = (try? c.decode([ScopeNews].self, forKey: .news)) ?? []
    }
}

/// One step of an answer (a search, a reading, a lookup): its kind and what it was about. Sources are named by their
/// title, never by their Zotero key.
struct Step: Decodable, Hashable, Identifiable {
    var id: String { "\(t)|\(kind)|\(query ?? term ?? key ?? path ?? "")" }
    var t: Double = 0
    var kind: String = ""
    var query: String?
    var term: String?
    var key: String?
    var title: String?
    var path: String?
    var pages: String?
    var results: Int?
    var read: Int?        // of a search's results, how many from sources you've read
    var error: String?
    var thought: String?          // a thought: what Claude was weighing (its own summary)
    enum CodingKeys: String, CodingKey { case t, kind, query, term, key, title, path, pages, results, read, error, thought = "text" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        t = (try? c.decode(Double.self, forKey: .t)) ?? 0
        kind = (try? c.decode(String.self, forKey: .kind)) ?? ""
        query = try? c.decode(String.self, forKey: .query)
        term = try? c.decode(String.self, forKey: .term)
        key = try? c.decode(String.self, forKey: .key)
        title = try? c.decode(String.self, forKey: .title)
        path = try? c.decode(String.self, forKey: .path)
        pages = try? c.decode(String.self, forKey: .pages)
        results = try? c.decode(Int.self, forKey: .results)
        read = try? c.decode(Int.self, forKey: .read)
        error = try? c.decode(String.self, forKey: .error)
        thought = try? c.decode(String.self, forKey: .thought)
    }
    var isThought: Bool { kind == "thought" }
    private var source: String { (title?.isEmpty == false ? title! : "a source") }
    private func quoted(_ s: String?) -> String { "“\(s ?? "")”" }
    /// The step in words: "Read The Social Construction of Facts and Artefacts, pp. 11–23".
    var text: String {
        switch kind {
        case "search": return "Searched your library for \(quoted(query))" + (read.map { ", \($0) from sources you've read" } ?? "")
        case "outside": return "Searched beyond this conversation's sources for \(quoted(query))"
        case "exact": return "Looked for the exact words \(quoted(term))"
        case "find": return "Looked for \(quoted(term)) in \(source)"
        case "read":   // "pp. 22–24", or "p. 22" for one page
            return "Read \(source)" + (pages.map { p in
                let ends = p.split(separator: "-").map(String.init)
                return ends.count == 2 && ends[0] == ends[1] ? ", p. \(ends[0])" : ", pp. " + p.replacingOccurrences(of: "-", with: "–")
            } ?? "")
        case "metadata": return "Checked the record of \(source)"
        case "notes": return "Searched your notebooks for \(quoted(query))"
        case "note": return "Read the note " + ((path as NSString?)?.lastPathComponent.replacingOccurrences(of: ".md", with: "") ?? "")
        case "sites": return "Searched the web for \(quoted(query))"
        case "folder": return "Searched the folder for \(quoted(query))"
        case "folder_file": return "Read " + ((path as NSString?)?.lastPathComponent ?? "a file")
        case "conversation": return "Read an earlier conversation"
        case "file": return "Read an attachment"
        case "scope": return "Listed the sources it may use"
        case "memory": return "Noted something for memory"
        case "thought": return thought ?? ""
        default: return kind.capitalized
        }
    }
    /// What it found, when that's a count.
    var found: String? {
        if error != nil { return "failed" }
        guard let n = results else { return nil }
        let unit = ["search": "passage", "outside": "passage", "exact": "item", "notes": "note", "sites": "page", "folder": "file", "scope": "source"][kind] ?? "result"
        return "\(n) \(unit)\(n == 1 ? "" : "s")"
    }
    var symbol: String {
        ["search": "magnifyingglass", "outside": "magnifyingglass", "exact": "quote.opening", "find": "text.magnifyingglass",
         "read": "doc.text", "metadata": "info.circle", "notes": "note.text", "note": "note.text", "sites": "globe",
         "folder": "folder", "folder_file": "doc", "conversation": "bubble.left", "file": "paperclip", "scope": "list.bullet",
         "memory": "bookmark", "thought": "asterisk"][kind] ?? "circle"
    }
}

struct ChatMessage: Decodable, Identifiable, Hashable {
    let id: String
    var role: String
    var content: String
    var created: Double
    var run: RunInfo?
    enum CodingKeys: String, CodingKey { case id, role, content, created, run }
    init(id: String = UUID().uuidString, role: String, content: String, created: Double = Date().timeIntervalSince1970, run: RunInfo? = nil) {
        self.id = id; self.role = role; self.content = content; self.created = created; self.run = run
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        role = (try? c.decode(String.self, forKey: .role)) ?? "assistant"
        content = (try? c.decode(String.self, forKey: .content)) ?? ""
        created = c.flexDouble(.created) ?? 0
        run = try? c.decode(RunInfo.self, forKey: .run)
    }
}

/// A memory note: something an answer established, kept for later ones. Hoopoe proposes them; interpretations and open
/// questions are used only once approved, findings and syntheses while still proposed (marked unreviewed).
struct MemoryEntry: Decodable, Identifiable, Hashable {
    let id: String
    var home: String        // the context it belongs to, or the conversation
    var text: String
    var state: String       // proposed | approved | archived
    var provenance: String  // source_evidence | assistant_synthesis | user_interpretation | open_question
    var pinned: Bool
    var flagged: Bool
    var flagReason: String
    var evidence: [Evidence]
    struct Evidence: Decodable, Hashable { var key: String; var page: String? }
    enum CodingKeys: String, CodingKey { case id, workspace_id, text, state, provenance, pinned, flagged, flag_reason, evidence }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        home = (try? c.decode(String.self, forKey: .workspace_id)) ?? ""
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        state = (try? c.decode(String.self, forKey: .state)) ?? "approved"
        provenance = (try? c.decode(String.self, forKey: .provenance)) ?? ""
        pinned = c.flexBool(.pinned)
        flagged = c.flexBool(.flagged)
        flagReason = (try? c.decode(String.self, forKey: .flag_reason)) ?? ""
        evidence = (try? c.decode([Evidence].self, forKey: .evidence)) ?? []
    }
    var kind: String {
        ["source_evidence": "Source", "assistant_synthesis": "Synthesis", "user_interpretation": "Your interpretation",
         "open_question": "Open question"][provenance] ?? "Note"
    }
    /// Interpretations and open questions wait for approval before Hoopoe uses them.
    var waits: Bool { state == "proposed" && (provenance == "user_interpretation" || provenance == "open_question") }
}

struct TagInfo: Decodable, Hashable {
    var tag: String
    var count: String
    enum CodingKeys: String, CodingKey { case tag, numItems }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tag = (try? c.decode(String.self, forKey: .tag)) ?? ""
        count = c.flexString(.numItems) ?? ""
    }
}

struct ContextItems: Decodable {
    var items: [Source]
    var tags: [String]
    enum CodingKeys: String, CodingKey { case items, rule }
    enum RuleKeys: String, CodingKey { case tags }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decode([Source].self, forKey: .items)) ?? []
        if let r = try? c.nestedContainer(keyedBy: RuleKeys.self, forKey: .rule) { tags = r.flexStrings(.tags) } else { tags = [] }
    }
}

struct UsageBar: Decodable, Hashable {
    var used: Double
    var resetsAt: String?
    var resets: Date?
    enum CodingKeys: String, CodingKey { case used, resets_at, resets_ts }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        used = c.flexDouble(.used) ?? 0
        resetsAt = try? c.decode(String.self, forKey: .resets_at)
        if let t = c.flexDouble(.resets_ts) { resets = Date(timeIntervalSince1970: t) }
        else if let iso = resetsAt {
            // An older server: trim the fraction to milliseconds, which the parser accepts.
            let trimmed = iso.replacingOccurrences(of: #"(\.\d{3})\d+"#, with: "$1", options: .regularExpression)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            resets = f.date(from: trimmed) ?? ISO8601DateFormatter().date(from: trimmed)
        }
    }
    var left: Double { max(0, min(100, 100 - used)) }
}

struct Usage: Decodable, Hashable {
    var session: UsageBar?
    var week: UsageBar?
    var error: String?
    var stale: String?     // the last good reading, shown because this one failed: why
    var as_of: Double?     // when that reading was taken
}

// MARK: - UI state

/// A page of Settings, shown in the Settings window.
struct SettingsPane: Identifiable, Hashable { let id: String; let title: String; let symbol: String }
let settingsPanes = [SettingsPane(id: "appearance", title: "Appearance", symbol: "paintpalette"),
                     SettingsPane(id: "corpus", title: "Corpus", symbol: "books.vertical"),   // how the Corpus reads and searches (0.44.27)
                     SettingsPane(id: "sound", title: "Sound", symbol: "speaker.wave.2"),
                     SettingsPane(id: "hotkeys", title: "Hotkeys", symbol: "keyboard")]
// (0.44.50: Updates went (Hoopoe checks by itself; Hoopoe → Check for Updates asks at once), and Activity is a log,
// not a setting: Help → Activity Log.)

/// What Settings' search looks through: every setting by its name, its page and its tab, and a few other words it
/// may be looked for by. The web pages' names must match theirs (bench/basics.py checks each one is here).
struct SettingEntry: Identifiable, Hashable {
    let label: String, pane: String, tab: String, also: String
    var id: String { pane + "/" + label }
}
enum SettingsIndex {
    static let entries: [SettingEntry] = {
        func e(_ pane: String, _ tab: String, _ rows: [(String, String)]) -> [SettingEntry] { rows.map { SettingEntry(label: $0.0, pane: pane, tab: tab, also: $0.1) } }
        return e("appearance", "Window", [("Light or dark", "dark mode light mode theme"), ("Theme", "colours colors palette"), ("Interface font", "typeface"),
                                          ("Notifications", "notices toast corner"), ("Usage meter", "plan limit AI usage"), ("Accent", "colour color")])
            + e("appearance", "Conversations", [("Your questions", "font"), ("Hoopoe's answers", "font"), ("Margin comments", "font"), ("Text size", "font size bigger smaller"),
                                                ("Margins", "width"), ("Line spacing", "leading"), ("Citations", "references footnotes sidenotes"), ("Citation color", "colour")])
            + e("appearance", "App icon", [("Dock icon", "app icon hoopoe")])
            + e("corpus", "Library tags", [("Tag items with no attachment", "zotero tags"), ("Tag items with poor text", "misread zotero tags"),
                                          ("Tag items your notebooks cite", "read obsidian zotero tags"), ("Debug Bridge token", "zotero password key")])
            + e("corpus", "Reading", [("Fix EPUBs that open blank", "ebook XML"), ("OCR scanned PDFs", "text recognition scan"), ("Engine", "OCR apple tesseract"),
                                     ("Languages", "OCR tesseract persian french"), ("Keep originals", "OCR backup"), ("Originals' folder", "OCR backup folder"),
                                     ("Read again below", "text quality misread threshold")])
            + e("corpus", "Search", [("Embedding model", "ollama bge-m3 meaning"), ("Rerank results", "reranker"), ("Reranker", "rerank model")])
            + e("corpus", "Upkeep", [("Compact after each update", "size disk space"), ("Compact when deleted passages reach", "size disk space")])
            + e("sound", "General", [("Play sounds", "audio mute"), ("Volume", "loud quiet"), ("Only when Hoopoe is in the background", "audio")])
            + e("sound", "Events", Sound.allCases.map { ($0.title, "sound " + $0.detail) })
            + Hotkeys.commands.map { SettingEntry(label: $0.title, pane: "hotkeys", tab: HotkeysPane.tabs[HotkeysPane.tab(of: $0.group)].0, also: "hotkey shortcut key") }
    }()
    static func search(_ q: String) -> [SettingEntry] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return entries.filter { e in let hay = (e.label + " " + e.tab + " " + e.also).lowercased(); return words.allSatisfy { hay.contains($0) } }
    }
}

/// One stop in the back/forward history: a conversation (nil = the new one) or a page.
enum Nav: Equatable {
    case conversation(String?)
    case page(Screen)
}

/// The app's three spaces (0.40, as spaces in Arc and Dia): what the sidebar holds, switched by the control at its top
/// (or ⌃1 ⌃2 ⌃3).
enum Space: String, CaseIterable, Identifiable {
    case conversations, configure, corpus
    var id: String { rawValue }
    var title: String { ["conversations": "Conversations", "configure": "Configure", "corpus": "Corpus"][rawValue]! }
    var symbol: String { ["conversations": "text.bubble", "configure": "slider.vertical.3", "corpus": "books.vertical"][rawValue]! }   // books: the Corpus; the columns are the library's (0.44.44)
}


enum Screen: Equatable {
    case chat
    case allConversations  // "View all": every conversation
    case project(String)   // one context: its conversations
    case configure(String) // Principles, Skills, Contexts, Voices ("principles", "skills", "contexts", "voices"; comments are a skill since 0.44.20)
    case web(String)       // a page shown from Hoopoe's server: "voice&id=…", "context&id=…", "newvoice", "newcontext"
    case corpus(String)    // the Corpus space: a part of the index page: "sources", "snapshots", "log" (0.44: no Overview; 0.44.27: no Model)
}

enum PaletteKind: Identifiable, Hashable {
    case conversations, commands
    case collections           // contexts and Zotero tags, for this conversation
    case sources(String?)      // a context's id, or nil for this conversation's
    case skills                // skills this conversation follows
    var id: String {
        switch self {
        case .conversations: return "conversations"
        case .commands: return "commands"
        case .collections: return "collections"
        case .sources(let w): return "sources:\(w ?? "")"
        case .skills: return "skills"
        }
    }
}

/// How "View all" lists conversations.
/// How the conversations are listed (the sliders over Recents and on View all), as in Claude Desktop: sorted, filtered,
/// grouped. Kept on this Mac.
struct ViewOptions: Codable, Equatable {
    var sort = "activity"   // activity (last message) | created | title
    var since = "any"       // any | day | week | month: last activity within
    var voice = "*"         // * = all; "" = neutral; else a voice id
    var group = "date"      // date | none (View all)
    init() {}
    init(from decoder: Decoder) throws {   // a missing key (saved by an earlier version) keeps its default
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let s = (try? c.decode(String.self, forKey: .sort)) ?? "activity"
        sort = ["activity", "created", "title"].contains(s) ? s : "activity"   // "new" and "old" before 0.34.1
        since = (try? c.decode(String.self, forKey: .since)) ?? "any"
        voice = (try? c.decode(String.self, forKey: .voice)) ?? "*"
        group = (try? c.decode(String.self, forKey: .group)) ?? "date"
    }
    /// Different from the defaults in what it shows (the sliders are tinted then).
    var filters: Bool { since != "any" || voice != "*" }

    func arrange(_ list: [Conversation], now: Date = Date()) -> [Conversation] {
        var out = list
        if voice != "*" { out = out.filter { ($0.controls?.voice ?? "") == voice } }
        let days = ["day": 1.0, "week": 7.0, "month": 30.0][since]
        if let days { let cut = now.timeIntervalSince1970 - days * 86400; out = out.filter { $0.time >= cut } }
        switch sort {
        case "created": out.sort { $0.created > $1.created }
        case "title": out.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        default: out.sort { $0.time > $1.time }
        }
        return out
    }

    /// The date a conversation is grouped under: Today, Yesterday, Previous 7 days, Previous 30 days, then by month.
    func dateGroup(_ c: Conversation, now: Date = Date()) -> String {
        let d = Date(timeIntervalSince1970: sort == "created" ? c.created : c.time), cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        let age = now.timeIntervalSince(d) / 86400
        if age < 7 { return "Previous 7 days" }
        if age < 30 { return "Previous 30 days" }
        return d.formatted(.dateTime.month(.wide).year())
    }
}

struct CitePreview: Identifiable {
    var id: String { "\(key)#\(page)#\(quote.hashValue)" }
    let key: String
    let page: String
    var quote = ""   // the words the answer quotes from it, highlighted in the preview
}

struct Notice: Identifiable, Equatable {
    enum Level { case info, ok, warn, error }
    let id = UUID()
    let text: String
    let level: Level
    var action: (label: String, run: () -> Void)? = nil   // Undo, Update Now…
    static func == (a: Notice, b: Notice) -> Bool { a.id == b.id }
}

enum PalResult { case keep, close, handled }

struct PalAction: Identifiable {
    let id = UUID()
    let label: String
    let symbol: String
    let run: @MainActor () async -> PalResult
}

struct PalItem: Identifiable {
    var id: String
    var section: String
    var symbol: String
    var title: String
    var sub: String = ""
    var accessory: String = ""
    var checked = false
    var selKey = ""   // non-empty: the item can be checked, for acting on several at once
    var actions: [PalAction]
}

struct PalSpec {
    var placeholder: String
    var scope: String = ""
    var search: @MainActor (String) async -> [PalItem]
    var many: (@MainActor ([PalItem]) -> [PalAction])? = nil
    /// Set: the boxes show membership (checked = in it). Space checks or unchecks, ⌫ unchecks, ↵ runs the first action.
    var setChecked: (@MainActor ([PalItem], Bool) async -> Void)? = nil
    var empty: (String) -> String = { q in q.isEmpty ? "Nothing here yet" : "Nothing matches “\(q)”" }
}

/// An item as the preview shows it: its file, the link that opens it in Zotero, and who wrote what when.
struct ItemFile: Equatable {
    let kind: String?   // "pdf", "epub", or nil (no file on this Mac)
    let path: String?
    var zotero: URL? = nil
    let title: String
    let authors: String
    let year: String
}

