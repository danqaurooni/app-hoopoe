import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Everything the window shows, and every action, in one place. All of it runs on the main thread;
/// network calls are awaited.
@MainActor
@Observable
final class AppModel {
    // connection
    var api: API?
    var statusText = "Starting Hoopoe…"
    var statusBusy = true
    var statusBad = false
    var disconnected = false   // the server stopped answering after the app had connected
    private var starting = false
    private var loopsStarted = false
    var version = ""
    var vaultName = ""
    var usage: Usage?
    var notices: [Notice] = []

    // data
    var conversations: [Conversation] = []
    var contexts: [ContextSet] = []
    var voices: [Voice] = []
    var prompts: [Prompt] = []
    var principles: [Principle] = []
    var principlesStatus = ""
    @ObservationIgnored private var principlesSaving: Task<Void, Never>?
    /// What's open in Configure → Skills (an id, "new" for one being made) and → Principles (an id).
    var skillOpen: String?
    var principleOpen: String?
    var contextOpen: String?   // Configure → Contexts (0.39.1: no longer pages of their own)
    var voiceOpen: String?     // Configure → Voices
    var tags: [TagInfo]?
    var colItems: [String: [Source]] = [:]
    var ctxItems: [String: ContextItems] = [:]

    // this conversation
    var currentID: String?
    /// A new conversation was asked for (⌘N, New): its question box shows. With neither this nor a conversation open,
    /// the middle is empty: no voice, no sidebar, no box (at launch, after Esc, after the open one is trashed).
    var composing = false
    var usageFrom = 75                   // Claude usage shows around Send from this share used (Settings → Appearance; 101: never)
    /// Under Send's tooltip, once a ring shows: the figures.
    var usageHint: String {
        guard let u = usage, u.error == nil else { return "" }
        let shown = [u.session, u.week].contains { ($0?.used ?? 0) >= Double(usageFrom) }
        return shown ? "\n\n" + UsageText.summary(self) : ""
    }
    var makingConversation = false    // the sheet's new conversation is being made (startConversation)
    var sendWhenStarted = false       // a question asked meanwhile: sent once it exists
    var openFailed: (id: String, why: String)? = nil   // the conversation whose messages couldn't be read, and why
    var sidebarListWidth: CGFloat = 240   // the sidebar's list, as laid out: how many lines a name takes (titleLines)
    static let rowLine: CGFloat = ceil(NSLayoutManager().defaultLineHeight(for: NSFont.systemFont(ofSize: NSFont.systemFontSize)))
    /// How many lines (1–4) a conversation's name takes in the sidebar: measured, so the row's height is exact.
    func titleLines(_ title: String, voice: Bool) -> Int {
        // the list's insets (about 10 + 8 a side), the ⋯ (18 + 6), a voice's mark (about 16 + 6)
        let w = max(60, sidebarListWidth - 36 - 24 - (voice ? 22 : 0))
        let h = (title as NSString).boundingRect(with: NSSize(width: w, height: 10_000), options: [.usesLineFragmentOrigin],
                                                 attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).height
        return min(4, max(1, Int((h / Self.rowLine).rounded(.up))))
    }
    var idle: Bool { screen == .chat && currentID == nil && !composing }
    var messages: [ChatMessage] = []
    var env: [Attachment] = [.library]
    var controls = Controls()
    var memory: [MemoryEntry] = []
    var busy = false
    var busyIn: String? = nil   // the conversation the answer being written belongs to ("" = a new one)
    var showsBusy: Bool { busy && busyIn == (currentID ?? "") }
    var liveSteps: [Step] = []   // the steps of the answer being made, as they happen
    var busySince = Date()       // when the answer being made began
    var step = ""
    /// The question box: each conversation keeps its own unsent text ("" for the new one), kept on this Mac as you
    /// type, so it's there again when you come back, after quitting too.
    var draft = "" {
        didSet {
            guard draft != oldValue else { return }
            let key = currentID ?? ""
            if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { drafts[key] = nil } else { drafts[key] = draft }
            saveDraftsSoon()
        }
    }
    /// ⌘F: finding in the conversation open (0.42.1). The hits are in the text views (Transcript), marked there.
    var findOpen = false
    var findTerm = "" { didSet { if findTerm != oldValue { findAt = 0; runFind() } } }
    var findCount = 0
    var findAt = 0
    var findFocus = 0   // bumped to put the keyboard in the find field
    var composerMenu = false   // the @ or / list is open over the question box (Esc is its)
    @ObservationIgnored private var findHits: [(Int, NSRange)] = []
    func openFind() {
        guard screen == .chat, currentID != nil else { palette = .conversations; return }
        findOpen = true; findFocus += 1
        runFind()
    }
    func runFind() {
        findHits = Transcript.shared.find(findOpen ? findTerm : "", count: messages.count, in: NSApp.keyWindow)
        findCount = findHits.count
        findAt = findCount == 0 ? 0 : min(findAt, findCount - 1)
        Transcript.shared.show(findHits.isEmpty ? nil : findHits[findAt])
    }
    func stepFind(_ d: Int) {
        guard findOpen else { return }
        guard findCount > 0 else { NSSound.beep(); return }
        findAt = (findAt + d + findCount) % findCount
        Transcript.shared.show(findHits[findAt])
    }
    func closeFind() {
        findOpen = false
        findHits = []; findCount = 0
        _ = Transcript.shared.find("", count: 0, in: nil)
        Transcript.shared.show(nil)
    }
    /// Items named with @ in the question box: the text put in the box ("@Winner 1993") → its Zotero key. Sent with a
    /// question whose text still has it; in scope for that question only (0.42.0).
    @ObservationIgnored var mentions: [String: String] = [:]
    @ObservationIgnored var drafts: [String: String] = (UserDefaults.standard.dictionary(forKey: "drafts") as? [String: String]) ?? [:]
    @ObservationIgnored private var draftSave: Task<Void, Never>?
    private func saveDraftsSoon() {
        draftSave?.cancel()
        draftSave = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            saveDrafts()
        }
    }
    func saveDrafts() { UserDefaults.standard.set(drafts, forKey: "drafts") }
    /// The box shows the unsent text of the conversation now open.
    private func loadDraft() { draft = drafts[currentID ?? ""] ?? "" }

    // interface
    var trashMode = false
    var archiveMode = false
    var archiveRowShown = false
    var view = ViewOptions()
    var screen: Screen = .chat {
        didSet {   // where each space was last: switching back goes there
            if case .configure(let t) = screen { lastConfigure = t }
            if case .corpus(let p) = screen { lastCorpus = p }
        }
    }
    var lastConfigure = "principles"
    var spaceStep = 1                       // the last switch went to the next space (1) or the previous (-1): how it slides
    var pointerInSidebar = false
    @ObservationIgnored private var swipeX: CGFloat = 0
    @ObservationIgnored private var swiped = false
    var lastCorpus = "overview"
    var settingsTab: String?          // the Settings window is open on this pane
    /// Changes in the Settings page not yet saved (the page says how many), and the page itself, to save them from here.
    // Updates (Updates.swift)
    @ObservationIgnored var announcedUpdate: String? = nil   // the newest version a note has offered
    @ObservationIgnored var updateReady: String? = nil       // downloaded, to install by itself (Settings → Updates → Install it by itself)
    @ObservationIgnored var backgroundSince: Date? = nil
    weak var settingsWeb: WKWebView?
    let hotkeys = Hotkeys()                       // Settings → Hotkeys

    // ---------- preferences that follow you between Macs ----------
    // Appearance and the rest live in the server's settings, synced through the records; these three are the app's
    // own, kept on this Mac too (for a start without the server), and shared through /api/prefs.
    @ObservationIgnored var prefsSeen: Double? = nil
    @ObservationIgnored private var applyingPrefs = false
    @ObservationIgnored private var prefShares: [String: Task<Void, Never>] = [:]

    func sharePref(_ key: String, _ value: Any) {
        guard !applyingPrefs, let api else { return }
        prefShares[key]?.cancel()
        prefShares[key] = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            _ = try? await api.call("/api/prefs", body: [key: value])
        }
    }

    func loadPrefs() async {
        guard let api, let p = try? await api.json("/api/prefs") as? [String: Any] else { return }
        applyingPrefs = true
        defer { applyingPrefs = false }
        if let v = p["pinned_projects"] as? [String], v != pinnedProjects { pinnedProjects = v }
        if let v = p["pin_order"] as? [String], v != pinOrder { pinOrder = v }
        if let v = p["option_order"] as? [String], AppModel.validOrder(v) != optionOrder { optionOrder = AppModel.validOrder(v) }
        if let v = p["hotkeys"] as? [String: Any] { hotkeys.adopt(v) }
        else if !hotkeys.overrides.isEmpty {
            sharePrefNow("hotkeys", hotkeys.exported)   // this Mac's hotkeys, the first time
        }
    }
    private func sharePrefNow(_ key: String, _ value: Any) {
        guard let api else { return }
        Task { _ = try? await api.call("/api/prefs", body: [key: value]) }
    }
    @ObservationIgnored weak var mainWindow: NSWindow?
    /// Makes the main window wider by `extra` points, keeping it on its screen (it moves left if it must).
    func widenWindow(by extra: CGFloat) {
        guard let w = mainWindow, !w.styleMask.contains(.fullScreen) else { return }
        var f = w.frame
        f.size.width += extra
        if let vis = w.screen?.visibleFrame {
            f.size.width = min(f.size.width, vis.width)
            if f.maxX > vis.maxX { f.origin.x = max(vis.minX, vis.maxX - f.width) }
        }
        w.setFrame(f, display: true, animate: true)
    }
    @ObservationIgnored weak var pageWeb: WKWebView?   // the voice or context page in the middle pane
    var feedbackPage: String?         // the Feedback window is open on this page
    // The sidebar's two sections, open or folded (kept between launches).
    var pinnedOpen = UserDefaults.standard.object(forKey: "side.pinned") as? Bool ?? true { didSet { UserDefaults.standard.set(pinnedOpen, forKey: "side.pinned") } }
    var recentsOpen = UserDefaults.standard.object(forKey: "side.recents") as? Bool ?? true { didSet { UserDefaults.standard.set(recentsOpen, forKey: "side.recents") } }
    var history: [Nav] = [.conversation(nil)]
    var historyIndex = 0
    var pendingQuery = ""   // what the next palette opens with
    var palette: PaletteKind?
    var citePreview: CitePreview?
    var cmdHeld = false         // ⌘ held for a moment: rows show their shortcut
    var focusAsk = 0
    var focusSidebar = 0
    var columns: NavigationSplitViewVisibility = .all
    var webTyping = false            // a text field in a page from the server has the keyboard
    var accent: Color = .accentColor // from Settings → Appearance
    var fontDesign: Font.Design = .default
    let fontSize: CGFloat = 13         // the interface's text
    var answerFont = "newyork"           // Settings → Appearance (Fonts.swift)
    var questionFont = "newyork"
    var respSize: CGFloat = 15         // Transcript text size
    var eliFont = "helvetica"          // the comments in the margin (named for the ELI pane it was the font of)
    var vaultReady = false             // Obsidian's command line answers and knows a vault
    /// Which part of the window has the keyboard: ⌃⌘ and an arrow move between them.
    /// The five parts of the window the keyboard can be in (⌃⌘ + arrows move between them).
    enum Region { case sidebar, transcript, composer, options }
    var composerFocused = false
    var sidebarFocused = false

    // The options under the question box, always shown: attach and dictate on the left; on the right, groups in the
    // order chosen by dragging them (voice, depth, length, language, model, sources by default). ⌃⌘↓ from the
    // question box puts the keyboard in them.
    var optionsAlways = true
    var optionsFocused = false { didSet { if optionsFocused { optionsHover = false } } }
    var optionsHover = false
    var optionIndex = 0
    var cheatSheetShown = false        // the ⓘ card, opened from the keyboard
    var optionsShown: Bool { true }
    // Voice and sources moved to the title bar (0.24): the conversation's, not each answer's.
    static let optionGroups = ["depth", "length", "language", "model"]
    var optionOrder: [String] = AppModel.validOrder(UserDefaults.standard.stringArray(forKey: "optionOrder")) {
        didSet { UserDefaults.standard.set(optionOrder, forKey: "optionOrder"); sharePref("option_order", optionOrder) }
    }
    static func validOrder(_ v: [String]?) -> [String] {
        let known = (v ?? []).filter { optionGroups.contains($0) }
        return known + optionGroups.filter { !known.contains($0) }
    }
    /// Moves a group of options to just before another (dragged onto it), or to the end.
    func moveOptionGroup(_ id: String, before target: String?) {
        guard id != target, var o = Optional(optionOrder), let i = o.firstIndex(of: id) else { return }
        o.remove(at: i)
        if let target, let j = o.firstIndex(of: target) { o.insert(id, at: j) } else { o.append(id) }
        withAnimation(.snappy(duration: 0.25)) { optionOrder = o }
    }
    /// The keyboard's stops through the options, in the order they're shown.
    var optionStops: [String] {
        ["attach", "mic"] + optionOrder.flatMap { g -> [String] in
            switch g { case "sources": (messages.isEmpty && !contexts.isEmpty ? ["context"] : []) + ["web"]; case "model": ["model", "effort", "info"]; default: [g] }
        }
    }
    var optionStop: String? { optionsFocused && optionIndex < optionStops.count ? optionStops[optionIndex] : nil }
    var voiceSearches = 40             // library searches per round when drafting a voice's profile
    // Comments in the margin of Hoopoe's answers (see Comments.swift).
    var comments: [Comment] = []
    var commentDraft: CommentDraft? = nil          // a passage just chosen for a comment, waiting for its question
    var focusedComment: String? = nil              // the comment in front (its card raised, its passage darker)
    var commentAnswering: [String: String] = [:]   // comment id → Hoopoe's answer as it is written
    var commentWords = 200
    var scrollToComment = 0                        // bumped to bring the comment in front into view
    var transcriptScroll = TranscriptScroll()      // where the conversation is scrolled (the comment column follows it)
    var summary: ConvSummary? = nil          // the conversation on screen's Abstract
    var rightOpen = UserDefaults.standard.object(forKey: "rightOpen") as? Bool ?? true { didSet { UserDefaults.standard.set(rightOpen, forKey: "rightOpen") } }
    var rightTab = UserDefaults.standard.string(forKey: "rightTab") ?? "abstract" { didSet { UserDefaults.standard.set(rightTab, forKey: "rightTab") } }
    var rightWidth: CGFloat = {
        let w = UserDefaults.standard.double(forKey: "rightWidth"); return w > 0 ? CGFloat(w) : 340
    }() { didSet { UserDefaults.standard.set(Double(rightWidth), forKey: "rightWidth") } }
    var summarizing = false
    var askTask: Task<Void, Never>? = nil   // the answer being written: Stop (⌃C) cancels it
    var stopped = false
    var conversationLoaded = 0      // each time a conversation's messages arrive: the transcript opens at its end      // the New conversation sheet opened from a project
    var formOpen = false                           // New voice / New context, in a window over the app
    var newConversationSheet = false               // the New conversation sheet (⌘N, the + tile)
    var lastNewEnv: [Attachment] = [.library]      // its context starts as the last one chosen there
    var contextSavedThen: ((String) -> Void)? = nil   // New context… from a popover: what to do with the context once saved
    var signIn: SignInState? = nil                 // the Sign In to Claude sheet, while it's open
    var signInRetry: (question: String, conversation: String)? = nil
    var signedInAt: Date? = nil
    var commentFolded: [String: Bool] = [:]        // folded or unfolded by hand (otherwise: folded when not in front, if several)
    var textTops: [String: CGFloat] = [:]          // where each answer's text starts in the conversation (for the comments)
    static weak var live: AppModel?      // for the app delegate (quitting)
    var sourceProblems: [String: String] = [:]   // "library"/"web" → why it can't be used right now
    var vaultProblem = "Tick a vault first: the Corpus → Sources."
    var citeColor: Color? = nil        // Citation color; nil: the accent
    @ObservationIgnored var renderCache: [String: AttributedString] = [:]   // answers as drawn (see rendered)
    var citeDots = true                // citations as dots colored by circle (Settings → Appearance), or as text
    var transcriptWidth: CGFloat = 660 // the column with its names' margin: wide margins 560, medium 660, narrow 820
    var iconStyle = "head"     // the app icon: "head" (the hoopoe's head) or "crest"
    var splitTips = true       // the crest's tips fork, wherever the hoopoe appears (Settings → Appearance)
    var themeName = "grey"     // the theme: "grey" (and blue), "patina" or "sand" (Settings → Appearance; `palette` is the command palette)
    var columnWidth: CGFloat = 660      // the conversation's column as laid out now (narrow: the names go above the text)
    /// One ribbon across the window (as in Claude's desktop app): the sidebar's band and the pane header, the same height,
    /// with the traffic lights, sidebar toggle, Back and Forward in its middle and one line under it all.
    let ribbon: CGFloat = 52
    var headerHeight: CGFloat { ribbon }
    /// The conversation header: the traffic-light band plus half again below it, for breathing room.
    var mainHeaderHeight: CGFloat { ribbon }
    var trafficRight: CGFloat = 76   // where the traffic lights end

    init() {
        hotkeys.model = self
        AppModel.live = self
        if let d = UserDefaults.standard.data(forKey: "convview"), let v = try? JSONDecoder().decode(ViewOptions.self, from: d) { view = v }
        UserDefaults.standard.removeObject(forKey: "scratchpads")      // scratch pads are gone (0.21)
        UserDefaults.standard.removeObject(forKey: "showInspector")    // so is the right sidebar
        // The last appearance seen, applied before the first frame: no blue flash while the server answers.
        if let a = UserDefaults.standard.dictionary(forKey: "appearance") { applyAppearance(a) }
    }
    func saveView() { if let d = try? JSONEncoder().encode(view) { UserDefaults.standard.set(d, forKey: "convview") } }

    var current: Conversation? { conversations.first { $0.id == currentID } }

    // MARK: - start

    /// Finds (or starts) the server and loads everything. If that fails, the status line says why; clicking it tries again.
    func start() async {
        guard api == nil, !starting else { return }
        starting = true
        defer { starting = false }
        statusText = "Starting Hoopoe…"; statusBusy = true; statusBad = false
        if draft.isEmpty { loadDraft() }   // what was left unsent in the box last time
        do {
            let info = try await ServerManager.shared.connect()
            api = API(base: URL(string: "http://127.0.0.1:\(info.port)")!, token: info.token)
        } catch {
            statusText = error.localizedDescription + " Click to try again."; statusBad = true; statusBusy = false
            notify(error.localizedDescription, .error)
            return
        }
        await reloadAll()
        await loadAppearance()
        await loadVaultState()
        await loadSourceState()
        await refreshStatus()
        await loadUsage()
        // Every 20 s; every 3 s while an index task runs (its progress is in the status bar). Started once: after a
        // reconnect the same loops carry on with the new connection.
        guard !loopsStarted else { return }
        loopsStarted = true
        watchSources()
        watchUpdates()
        Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(jobRunning ? 3 : 20)); await refreshStatus() } }
        Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(300)); await loadUsage() } }
        Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)); if !busy { await loadConversations(); await loadContexts() } } }
    }

    func reloadAll() async {
        async let a: () = loadConversations()
        async let b: () = loadContexts()
        async let c: () = loadVoices()
        async let d: () = loadPrompts()
        _ = await (a, b, c, d)
    }

    func loadConversations() async {
        guard let api else { return }
        if let list = try? await api.get("/api/conversations", as: [Conversation].self) { conversations = list }
    }
    func loadContexts() async {
        guard let api else { return }
        if let list = try? await api.get("/api/workspaces", as: [ContextSet].self) { contexts = list }
    }
    func loadVoices() async {
        guard let api else { return }
        if let list = try? await api.get("/api/voices", as: [Voice].self) { voices = list }
        if !controls.voice.isEmpty, !voices.contains(where: { $0.id == controls.voice }) { controls.voice = "" }
    }
    func loadPrompts() async {
        guard let api else { return }
        if let list = try? await api.get("/api/prompts", as: [Prompt].self) { prompts = list }
    }
    func loadTags() async -> [TagInfo] {
        if let tags { return tags }
        struct R: Decodable { let tags: [TagInfo] }
        let t = (try? await api?.get("/api/tags", as: R.self))?.tags ?? []
        tags = t
        return t
    }

    func refreshStatus() async {
        guard let api else { return }
        guard let s = try? await api.json("/api/status") as? [String: Any] else {
            statusText = "Not connected. Click to reconnect."; statusBad = true; statusBusy = false; disconnected = true
            return
        }
        disconnected = false
        // A preference changed (here or on the other Mac, through iCloud): take them all again.
        if let ts = s["prefs_ts"] as? Double, ts != prefsSeen {
            let first = prefsSeen == nil
            prefsSeen = ts
            if !first { await loadAppearance() }
            await loadPrefs()
        }
        let engine = s["engine"] as? String ?? ""
        let pending = s["pending_downloads"] as? Int ?? 0
        pendingDownloads = pending
        let maint = s["maintenance"] as? String
        let updating = s["update_running"] as? Bool ?? false
        version = s["version"] as? String ?? ""
        vaultName = (s["notes"] as? [String: Any])?["vault_name"] as? String ?? vaultName
        let job = s["job"] as? [String: Any]
        followJob(job)
        jobPct = job?["pct"] as? Double
        indexUpdatedAt = s["index_updated"] as? Double ?? indexUpdatedAt
        statusText = [pending > 0 ? (pending == 1 ? "1 change syncing" : "\(pending) changes syncing") : "Synced",
                      maint.map { jobStatus($0, job) } ?? stoppedStatus(job) ?? (updating ? "Index updating" : "Index ready"),
                      engine == "test" ? "Test engine" : engine.contains("/") ? "Claude ready" : "Claude not found"].joined(separator: " · ")
        statusBusy = maint != nil || updating || pending > 0
        statusBad = engine == "claude not found"
    }

    /// "Updating the index: indexing 24 of 804 items · 3% · about 2 h left"
    private func jobStatus(_ title: String, _ job: [String: Any]?) -> String {
        var parts = [title]
        if let text = job?["text"] as? String, !text.isEmpty { parts[0] += ": " + (text.prefix(1).lowercased() + text.dropFirst()).replacingOccurrences(of: ": ", with: " ") }
        if let pct = job?["pct"] as? Double { parts.append("\(Int(pct))%") }
        if let eta = job?["eta"] as? Double { parts.append("about \(Self.duration(eta)) left") }
        return parts.joined(separator: " · ")
    }
    static func duration(_ s: Double) -> String {
        s < 90 ? "\(Int(s)) s" : s < 5400 ? "\(Int((s / 60).rounded())) min"
            : "\(Int(s / 3600)) h \(Int((s.truncatingRemainder(dividingBy: 3600) / 60).rounded())) min"
    }
    /// "Index update paused at 34%": an update that stopped (paused, interrupted, failed) and waits for Continue.
    private func stoppedStatus(_ job: [String: Any]?) -> String? {
        guard let state = job?["stopped"] as? String else { return nil }
        let how = ["paused": "paused", "interrupted": "interrupted", "failed": "stopped"][state] ?? "stopped"
        return "Index update \(how)" + ((job?["pct"] as? Double).map { " at \(Int($0))%" } ?? "")
    }
    var jobRunning = false
    var pendingDownloads = 0             // records iCloud hasn't downloaded yet (from the other Mac)
    var jobPct: Double? = nil            // the running index task, done so far (0–100)
    var indexUpdatedAt: Double? = nil    // when the index last finished updating
    var jobKind = ""
    /// A stopped index update ("paused", "interrupted", "failed"), kept across restarts until Continue or Cancel.
    var jobStopped: String?
    /// Pause the running index update, or continue the stopped one (the Corpus, the command palette).
    func pauseJob(_ pause: Bool) {
        guard let api else { return }
        Task {
            do { _ = try await api.call("/api/maintenance/\(pause ? "pause" : "resume")", body: [:]); await refreshStatus() }
            catch { fail(error) }
        }
    }
    private var jobSeen: (id: String, phase: String, step: Int, stages: [String: String], done: Bool)?
    /// Notifications for a long task, spaced out: every 10% of a phase, each step finished, and the end. Not when
    /// the app first sees a task (it was started earlier, or before the app opened).
    private func followJob(_ job: [String: Any]?) {
        let stopped = job?["stopped"] as? String
        if stopped != jobStopped, let stopped, jobSeen != nil {
            notify(stopped == "paused" ? "Index update paused. Continue it from the Corpus or the command palette, now or after a restart."
                   : "The index update stopped. Continue it from the Corpus.", stopped == "paused" ? .info : .warn)
        }
        jobStopped = stopped
        guard let job, stopped == nil, let id = job["id"] as? String else { jobRunning = false; if stopped != nil { jobSeen = ("stopped", "", 0, [:], true) }; return }
        let title = job["title"] as? String ?? "Task"
        let doing = job["doing"] as? String ?? title
        let done = job["finished"] as? Double != nil
        let text = job["text"] as? String ?? ""
        let phase = String(text.split(separator: ":").first ?? "")
        let step = (job["pct"] as? Double).map { Int($0 / 10) } ?? 0
        var stages: [String: String] = [:]
        for st in job["stages"] as? [[String: Any]] ?? [] { stages[st["name"] as? String ?? ""] = st["status"] as? String ?? "" }
        let wasRunning = jobRunning
        jobRunning = !done
        jobKind = job["kind"] as? String ?? ""
        if wasRunning != jobRunning {
            Task { try? await Task.sleep(for: .seconds(1)); await refreshStatus() }   // the faster pace starts at once
        }
        defer { jobSeen = (id, phase, step, stages, done) }
        guard let seen = jobSeen, seen.id == id else { return }
        if done {
            if !seen.done, job["result"] as? String != "paused" {
                let result = job["result"] as? String ?? ""
                let took = (job["finished"] as? Double ?? 0) - (job["started"] as? Double ?? 0)
                notify("\(title) finished\(result == "ok" ? "" : ": " + result) (\(Self.duration(took))).", result == "ok" ? .ok : result == "failed" ? .error : .warn)
                Sounds.shared.play(result == "failed" ? .needs : .index)
            }
            return
        }
        for (name, status) in stages where seen.stages[name] != status && ["done", "warning", "failed"].contains(status) {
            notify("\(doing): \(name) \(status == "done" ? "done" : status == "warning" ? "done, with warnings" : "failed")",
                   status == "done" ? .info : status == "warning" ? .warn : .error)
        }
        if phase == seen.phase, step > seen.step, step < 10 {
            let eta = (job["eta"] as? Double).map { " · about \(Self.duration($0)) left" } ?? ""
            notify("\(doing): \(phase.isEmpty ? "" : phase.lowercased() + " ")\(step * 10)%\(eta)")
        }
    }

    func loadUsage(force: Bool = false) async {
        guard let api else { return }
        usage = try? await api.get("/api/usage" + (force ? "?force=1" : ""), as: Usage.self)
        // Hoopoe's own sign-in runs out after a year: from a week before, once a day, a note with Sign In.
        if let a = try? await api.json("/api/claude/auth") as? [String: Any], let left = a["days_left"] as? Int, left <= 7 {
            let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
            if UserDefaults.standard.double(forKey: "signInWarned") < day {
                UserDefaults.standard.set(day, forKey: "signInWarned")
                notify(left == 0 ? "Hoopoe's sign-in to Claude has run out." : "Hoopoe's sign-in to Claude runs out in \(left) day\(left == 1 ? "" : "s").",
                       .info, action: (label: "Sign In", run: { [weak self] in self?.needSignIn() }), sticky: true)
            }
        }
    }

    // MARK: - notices

    /// A note in the app's corner. It goes by itself after a few seconds (longer with an Undo; errors stay until
    /// clicked), and stays while the pointer is on it.
    func notify(_ text: String, _ level: Notice.Level = .info, undo: (() -> Void)? = nil) {
        notify(text, level, action: undo.map { ("Undo", $0) })
    }
    /// `sticky`: stays until clicked or acted on (like an error).
    func notify(_ text: String, _ level: Notice.Level = .info, action: (label: String, run: () -> Void)?, sticky: Bool = false) {
        let n = Notice(text: text, level: level, action: action)
        notices.append(n)
        if level == .info || level == .ok { Sounds.shared.play(.calm) }
        if level != .error, !sticky { expire(n.id, after: action != nil ? 8 : level == .warn ? 7 : 4) }
    }
    func expire(_ id: UUID, after seconds: Double) {
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if hoveredNotice == id { expire(id, after: 2); return }
            notices.removeAll { $0.id == id }
        }
    }
    var hoveredNotice: UUID? = nil
    func fail(_ error: Error) { notify(error.localizedDescription, .error) }

    // MARK: - conversation list

    /// Every conversation (or, in the archive, every archived one), as "View all" sorts and filters them.
    func visible() -> [Conversation] {
        view.arrange(conversations.filter { !$0.isDeleted && $0.archived == archiveMode })
    }
    var trashed: [Conversation] { conversations.filter(\.isDeleted).sorted { $0.deleted > $1.deleted } }
    var archivedCount: Int { conversations.filter { $0.archived && !$0.isDeleted }.count }

    /// The first nine conversations as the list shows them: ⌘1–⌘9.
    var numbered: [String] {
        if trashMode { return [] }
        if archiveMode { return Array(visible().prefix(9).map(\.id)) }
        return Array(sidebarOrder.prefix(9))
    }

    /// The conversations opened last, newest first (their ids).
    /// Recents: the conversations with the latest activity, newest first (pinned ones are under Pinned). Opening one
    /// doesn't move it; a new question in it does. As many as fit the sidebar's height; View all when there are more.
    var recentsAll: [String] {
        // A conversation in a project is in Recents too, as in Claude Desktop (and in its project's folder).
        view.arrange(conversations.filter { !$0.isDeleted && !$0.archived && !$0.pinned }).map(\.id)
    }
    var recents: [String] {
        let all = recentsAll
        let pins = pinnedItems.count
        let used = 1 + (pins > 0 ? 1 + (pinnedOpen ? pins : 0) : 0) + (archiveRowShown && archivedCount > 0 ? 1 : 0)
        let fit = max(3, Int((sidebarHeight - 16) / max(sidebarRowHeight, 20)) - used)
        return all.count <= fit ? all : Array(all.prefix(fit - 1))   // the last place goes to View all
    }
    var recentsOverflow: Bool { recentsAll.count > recents.count }
    /// Measured by the sidebar's list: its height, and a row's.
    var sidebarHeight: CGFloat = 600
    var sidebarRowHeight: CGFloat = 28

    /// The pinned conversations and projects ("project:<id>"), in the order they were dragged into (a newly pinned
    /// one goes on top).
    var pinnedItems: [String] {
        let ps = conversations.filter { $0.pinned && !$0.isDeleted && !$0.archived }
        let projects = pinnedProjects.filter { id in contexts.contains { "project:" + $0.id == id } }
        let fresh = ps.filter { !pinOrder.contains($0.id) }.sorted { $0.time > $1.time }.map(\.id)
            + projects.filter { !pinOrder.contains($0) }
        return fresh + pinOrder.filter { id in projects.contains(id) || ps.contains { $0.id == id } }
    }
    /// Pinned projects, kept on this Mac ("project:<context id>").
    var pinnedProjects: [String] = UserDefaults.standard.stringArray(forKey: "pinnedProjects") ?? [] {
        didSet { UserDefaults.standard.set(pinnedProjects, forKey: "pinnedProjects"); sharePref("pinned_projects", pinnedProjects) }
    }
    func isPinned(project wid: String) -> Bool { pinnedProjects.contains("project:" + wid) }
    func togglePin(project wid: String) {
        let id = "project:" + wid
        withAnimation(.snappy) {
            if pinnedProjects.contains(id) { pinnedProjects.removeAll { $0 == id }; pinOrder.removeAll { $0 == id } }
            else { pinnedProjects.insert(id, at: 0) }
        }
    }
    /// A conversation is being dragged in the sidebar (Pinned shows a place to drop it, even when empty).
    var draggingConversation = false
    func watchDragEnd() {
        if NSEvent.pressedMouseButtons & 1 == 0 { draggingConversation = false }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.watchDragEnd() } }
    }
    var pinOrder: [String] = UserDefaults.standard.stringArray(forKey: "pinOrder") ?? [] {
        didSet { UserDefaults.standard.set(pinOrder, forKey: "pinOrder"); sharePref("pin_order", pinOrder) }
    }
    /// Dragged within Pinned.
    func movePinned(from: IndexSet, to: Int) {
        var a = pinnedItems
        a.move(fromOffsets: from, toOffset: to)
        withAnimation(.snappy) { pinOrder = a }
    }
    /// ⌥⌘↑ / ⌥⌘↓, or Move Up / Move Down: one place up or down Pinned.
    func movePinned(_ id: String, by d: Int) {
        var a = pinnedItems
        guard let i = a.firstIndex(of: id), a.indices.contains(i + d) else { return }
        a.swapAt(i, i + d)
        withAnimation(.snappy) { pinOrder = a }
    }
    /// A conversation dropped on Pinned (at that place), or on Recents (unpinned). Shown at once; saved after.
    func dropPinned(_ id: String, at index: Int?) {
        if id.hasPrefix("project:") {
            withAnimation(.snappy) {
                if let index {
                    if !pinnedProjects.contains(id) { pinnedProjects.append(id) }
                    var a = pinnedItems.filter { $0 != id }
                    a.insert(id, at: max(0, min(index, a.count)))
                    pinOrder = a
                } else { pinnedProjects.removeAll { $0 == id }; pinOrder.removeAll { $0 == id } }
            }
            return
        }
        guard let i = conversations.firstIndex(where: { $0.id == id }) else { return }
        let was = conversations[i].pinned
        withAnimation(.snappy) {
            if let index {
                var a = pinnedItems.filter { $0 != id }
                a.insert(id, at: max(0, min(index, a.count)))
                pinOrder = a
                conversations[i].pinned = true
            } else {
                pinOrder.removeAll { $0 == id }
                conversations[i].pinned = false
            }
        }
        if was != (index != nil) { Task { await patch(id, ["pinned": index != nil]) } }
    }
    /// A project is a context and the conversations that use it.
    func projectConversations(_ wid: String) -> [Conversation] {
        conversations.filter { c in !c.isDeleted && c.context.contains { $0.type == "context" && $0.id == wid } }.sorted { $0.time > $1.time }
    }
    /// A new conversation in a project: the library and the project's context.
    func newConversation(inProject wid: String) {
        newConversation()
        env = [Attachment(type: "context", id: wid)]
    }
    /// The sidebar's rows from top to bottom, each once: what ⌘1–⌘9 go by.
    var sidebarOrder: [String] {
        if trashMode { return [] }
        var out: [String] = []
        if pinnedOpen { out += pinnedItems }
        if recentsOpen { out += recents }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }
    func openNumbered(_ n: Int) { let ids = numbered; if n >= 1, n <= ids.count { open(ids[n - 1]) } }

    func voiceName(_ id: String) -> String { id.isEmpty ? "Neutral" : voices.first { $0.id == id }?.name ?? "a deleted voice" }

    // MARK: - opening and making conversations

    func open(_ id: String, record: Bool = true) {
        if id.hasPrefix("project:") { go(.project(String(id.dropFirst(8)))); return }
        guard let c = conversations.first(where: { $0.id == id }) else {
            activity("conversation.open", "Couldn't open a conversation: it isn't in the list (\(id.prefix(8)))", level: "warn"); return
        }
        if record { remember(.conversation(id)) }
        SelectionMenu.shared.close()   // the pop-up over a selection belongs to the conversation being left
        currentID = id
        composing = false
        openFailed = nil
        loadDraft()
        env = c.context
        controls = c.controls ?? Controls()
        if !controls.voice.isEmpty, !voices.contains(where: { $0.id == controls.voice }) { controls.voice = "" }
        messages = []
        summary = nil
        comments = []; commentDraft = nil; focusedComment = nil
        screen = .chat
        loadingConversation = id   // the transcript says "Opening …" until the messages are here, instead of a blank
        // Each opening has its own token: only the latest one fills the transcript, so a slower, earlier load (the same
        // conversation clicked twice, or another in between) can't empty it or leave it blank.
        let token = UUID()
        openToken = token
        Task {
            guard let api else { loadingConversation = nil; return }
            var msgs: [ChatMessage]? = nil
            for attempt in 0..<2 {   // once more after a short pause: a first request can fail while the server is busy
                do { msgs = try await api.get("/api/conversations/\(id)/messages", as: [ChatMessage].self); break }
                catch {
                    if attempt == 1 {
                        activity("conversation.open", "Couldn't open “\(c.title)”: \(error)", level: "warn")
                        if openToken == token { openFailed = (id, "\(error)") }
                    }
                    else { try? await Task.sleep(for: .milliseconds(400)) }
                }
                if openToken != token { return }
            }
            guard openToken == token, currentID == id else { return }
            if let msgs {
                withAnimation(.easeOut(duration: 0.18)) { messages = msgs }; conversationLoaded += 1
                if msgs.isEmpty, c.last != nil {
                    activity("conversation.open", "“\(c.title)” came back with no messages, though it has some", level: "warn")
                }
            }
            struct S: Decodable { let summary: ConvSummary? }
            if let s = try? await api.get("/api/conversations/\(id)/summary", as: S.self), openToken == token { summary = s.summary }
            loadingConversation = nil
            await loadComments()
            await loadMemory()
        }
    }
    /// The conversation whose messages are on their way (see open).
    var loadingConversation: String?
    var openToken = UUID()

    func newConversation(record: Bool = true) {
        if record { remember(.conversation(nil)) }
        SelectionMenu.shared.close()
        currentID = nil; messages = []; env = [.library]; controls = Controls(); memory = []; loadingConversation = nil
        comments = []; commentDraft = nil; focusedComment = nil
        composing = true
        loadDraft()
        Transcript.shared.forget()
        screen = .chat; trashMode = false
        focusAsk += 1
    }

    /// The keys of the menus Hoopoe no longer shows (Go, Format): Back, Forward, the lists, the palette; Markdown in the
    /// question box. Whether one was pressed and done.
    func menulessKey(_ e: NSEvent) -> Bool {
        let go: [(String, () -> Void)] = [
            ("back", { self.goBack() }), ("forward", { self.goForward() }),
            ("spaceConversations", { self.goSpace(.conversations) }), ("spaceConfigure", { self.goSpace(.configure) }),
            ("spaceCorpus", { self.goSpace(.corpus) }), ("nextSpace", { self.stepSpace(1) }), ("previousSpace", { self.stepSpace(-1) }),
            ("goConversations", { self.focusSection("conversations") }), ("allConversations", { self.go(.allConversations) }),
            ("goProjects", { self.focusSection("contexts") }), ("goVoices", { self.focusSection("voices") }),
            ("goSkills", { self.focusSection("skills") }), ("archived", { self.showArchive() }),
            ("trashList", { self.archiveMode = false; self.trashMode = true }), ("palette", { self.palette = .commands }),
        ]
        for (k, run) in go where hotkeys.matches(k, e) { run(); return true }
        if composerFocused && palette == nil {
            let marks: [(String, MarkdownStyle)] = [("bold", .bold), ("italic", .italic), ("code", .code), ("strike", .strike), ("link", .link)]
            for (k, m) in marks where hotkeys.matches(k, e) { format(m); return true }
        }
        return false
    }

    /// File → Rebuild from Saved Records: the conversations' cache made again from the records in iCloud Drive.
    func rebuildRecords() {
        let a = NSAlert.plain()
        a.messageText = "Rebuild the conversations from the saved records?"
        a.informativeText = "Hoopoe reads every record saved in iCloud Drive and makes its list of conversations and messages again. Nothing saved changes. It takes a few seconds. Hoopoe also checks this by itself at every launch."
        a.addButton(withTitle: "Rebuild"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn, let api else { return }
        Task {
            do {
                let r = try await api.call("/api/records/rebuild", method: "POST")
                await loadConversations()
                if let id = currentID { open(id, record: false) }
                notify("Rebuilt: \(r["conversations"] as? Int ?? 0) conversations, \(r["messages"] as? Int ?? 0) messages.", .ok)
            } catch {
                notify("Couldn't rebuild: \(error.localizedDescription)", .error)
            }
        }
    }

    /// Nothing open: the empty middle (see idle).
    func clearConversation() {
        SelectionMenu.shared.close()
        currentID = nil; messages = []; memory = []; loadingConversation = nil
        comments = []; commentDraft = nil; focusedComment = nil
        composing = false
        Transcript.shared.forget()
        screen = .chat; trashMode = false
    }

    // MARK: - back and forward

    /// Where you are now goes into the history; anything ahead of it is dropped, as in a browser.
    private func remember(_ n: Nav) {
        if history.indices.contains(historyIndex), history[historyIndex] == n { return }
        history = Array(history.prefix(historyIndex + 1)) + [n]
        if history.count > 200 { history.removeFirst(history.count - 200) }
        historyIndex = history.count - 1
    }
    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex < history.count - 1 }
    /// Esc, anywhere in the main window: one step back toward the conversation — out of the trash or the archive,
    /// then back through the pages you opened. On the conversation itself it does nothing (false).
    func escape() -> Bool {
        if optionsFocused { leaveOptions(); focusAsk += 1; return true }
        if trashMode { trashMode = false; return true }
        if archiveMode { archiveMode = false; return true }
        if screen != .chat {
            // Back to where you were, except an empty new conversation (nothing typed): that step is the empty middle
            // too, so Esc goes straight there (0.39.2: it showed the empty question box first, then needed a 2nd Esc).
            if canGoBack, history[historyIndex - 1] == .conversation(nil),
               (drafts[""] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                historyIndex -= 1
                clearConversation()
            } else if canGoBack { goBack() } else { clearConversation() }
            return true
        }
        // On a conversation (or a new one), one more Esc: nothing open.
        if currentID != nil || composing { clearConversation(); return true }
        return false
    }
    /// Back and Forward skip, quietly, any step whose conversation or page has gone since (a deleted voice, the form
    /// of a context that has been saved): they go on to the next one that's still there.
    func goBack() {
        while canGoBack {
            historyIndex -= 1
            if visit(history[historyIndex]) { return }
            history.remove(at: historyIndex)
        }
    }
    func goForward() {
        while canGoForward {
            historyIndex += 1
            if visit(history[historyIndex]) { return }
            history.remove(at: historyIndex)
            historyIndex -= 1
        }
    }
    private func visit(_ n: Nav) -> Bool {
        switch n {
        case .conversation(let id):
            if let id, conversations.contains(where: { $0.id == id && !$0.isDeleted }) { open(id, record: false); return true }
            if id == nil { newConversation(record: false); return true }
            return false
        case .page(let s):
            guard pageExists(s) else { return false }
            screen = s
            return true
        }
    }
    /// The archive: shown over the conversation, which becomes the step in the history (not the page you were on).
    func showArchive() {
        if screen != .chat { if let id = currentID { open(id) } else { newConversation() } }
        trashMode = false
        archiveMode = true
    }
    /// Whether what a page shows is still there (a voice, context or skill may have been deleted since).
    private func pageExists(_ s: Screen) -> Bool {
        switch s {
        case .project(let id): return contexts.contains { $0.id == id }
        default: return true
        }
    }

    // MARK: - pages and windows

    /// Voices, Contexts, a voice, a context: in the middle pane.
    func go(_ s: Screen) { SelectionMenu.shared.close(); remember(.page(s)); screen = s }
    /// What the sidebar shows as chosen: the conversation on screen.
    var sidebarSelection: String? {
        if case .project(let w) = screen { return "project:" + w }
        return screen == .chat ? currentID : nil
    }
    /// A page that takes another's place in the history (the new voice's page, instead of the sheet that made it).
    func replacePage(_ s: Screen) {
        if history.indices.contains(historyIndex), case .page = history[historyIndex] { history[historyIndex] = .page(s) } else { remember(.page(s)) }
        screen = s
    }
    func editSkill(_ id: String) {
        guard prompts.contains(where: { $0.id == id }) else { return }
        skillOpen = id
        if screen != .configure("skills") { go(.configure("skills")) }
    }
    func newSkill() {
        skillOpen = "new"
        if screen != .configure("skills") { go(.configure("skills")) }
    }
    /// True when it was deleted (not cancelled).
    @discardableResult
    func deleteSkill(_ id: String) -> Bool {
        guard let p = prompts.first(where: { $0.id == id }), confirm("Delete the skill “\(p.name)”?", "Conversations that use it stop using it.") else { return false }
        deleteInstruction(id)
        if skillOpen == id { skillOpen = prompts.first { $0.id != id }?.id }
        return true
    }
    /// The page on screen is gone (its skill or voice was deleted): back to the list it belongs to.
    func leavePage(to list: Screen) {
        history.removeAll { $0 == .page(screen) }
        historyIndex = min(historyIndex, history.count - 1)
        if history.isEmpty { history = [.conversation(nil)]; historyIndex = 0 }
        go(list)
    }

    /// ⌥⌘1–⌥⌘4 (the Go menu): the conversations in the sidebar, Contexts, or a tab of Configure.
    func focusSection(_ which: String) {
        trashMode = false; archiveMode = false
        switch which {
        case "projects": go(.configure("contexts"))
        case "contexts": go(.configure("contexts"))   // where the Configure tile goes: the tile shows this shortcut
        case "voices", "skills", "principles", "comments": go(.configure(which))
        default: goSpace(.conversations); focusSidebar += 1   // the list is in the Conversations space
        }
    }
    /// Conversation → Add Sources… (⌘R): on a voice or context page, that page's own sources; elsewhere, the conversation's.
    func addSourcesCommand() {
        if case .web(let e) = screen, e.hasPrefix("voice&") || e.hasPrefix("context&") || e == "newcontext", let web = pageWeb {
            web.evaluateJavaScript("run('sources.open')")
        } else {
            palette = .sources(nil)
        }
    }
    func openVoice(_ id: String) {
        voiceOpen = id
        if screen != .configure("voices") { go(.configure("voices")) }
    }
    func openContext(_ id: String) {
        contextOpen = id
        if screen != .configure("contexts") { go(.configure("contexts")) }
    }
    /// New voice, New context: a form in a window of its own over the app, which blurs behind it. Cancel leaves you
    /// where you were (Voices, Contexts); a voice or context made opens its page.
    func showForm(_ embed: String, width: CGFloat = 560, height: CGFloat = 600) {
        guard let url = webURL(embed + "&panel=1") else { return }
        formOpen = true
        Panels.shared.show("form", model: self, windowButtons: true, onClose: { [weak self] in self?.formOpen = false }) {
            WebPane(url: url, model: self, onClose: { Panels.shared.close("form") })
                .frame(width: width, height: min(height, (NSScreen.main?.visibleFrame.height ?? 800) - 80))
        }
    }
    func newVoice() { showForm("newvoice", height: 560) }
    func newContext() { showForm("newcontext", width: 660, height: 720) }
    /// Esc on a page from the server: back to where you were.
    func closePage() {   // (the Corpus, Configure's Comments page: the same as Esc anywhere else)
        guard screen != .chat else { return }
        _ = escape()
    }
    /// A page from the server asks to show something else: the voice or context it just made (in its own place in the
    /// history), or one of a context's conversations.
    func pageNavigates(_ kind: String, _ id: String) {
        Task {
            await reloadAll()
            if formOpen, kind == "voice" || kind == "context" {   // made in the form: the form goes, its page opens
                Panels.shared.close("form")
                formOpen = false
                if kind == "voice" { openVoice(id) } else { openContext(id) }
                return
            }
            switch kind {
            case "voice": openVoice(id)
            case "context": openContext(id)
            case "conversation": open(id)
            default: break
            }
        }
    }
    /// "Talk with this voice" on a voice's page: the voice goes to the conversation you were in, and you with it.
    func talk(withVoice id: String) {
        Task {
            await loadVoices()
            if let cid = currentID { open(cid) } else { screen = .chat; remember(.conversation(nil)) }
            setControl("voice", id)
            notify("Voice → \(voiceName(id)) for this conversation")
            focusAsk += 1
        }
    }
    func deleteVoice(_ id: String) {
        guard let v = voices.first(where: { $0.id == id }), confirm("Delete the voice “\(v.name)”?", "Conversations keep their answers.") else { return }
        Task {
            do { try await api?.call("/api/voices/\(id)", method: "DELETE") } catch { fail(error) }
            if controls.voice == id { controls.voice = "" }
            await loadVoices()
            if voiceOpen == id { voiceOpen = voices.first?.id }
        }
    }
    /// Leaving the Settings pane (closing it, or another pane): the box you were typing in is saved first, as if you
    /// had left it (settings save as you go; there is nothing to ask).
    func leaveSettings(then go: @escaping () -> Void, stay: @escaping () -> Void = {}) {
        guard let web = settingsWeb else { go(); return }
        web.callAsyncJavaScript("if (document.activeElement) document.activeElement.blur(); if (typeof saveIndexSettings === 'function') await saveIndexSettings();",
                                arguments: [:], in: nil, in: .page) { _ in MainActor.assumeIsolated { go() } }
    }
    func closeSettings() { leaveSettings(then: { self.settingsTab = nil }, stay: { Panels.shared.focus("settings") }) }
    func showSettings(_ tab: String = "appearance") {
        SelectionMenu.shared.close()
        if tab == "index" || tab == "snapshot" { go(.corpus(tab == "snapshot" ? "snapshots" : "overview")); return }   // the Index became the Corpus space (0.40)
        let t = tab
        if settingsTab != nil, settingsTab != t { leaveSettings { self.settingsTab = t } } else { settingsTab = t }
    }
    func showFeedback(new: Bool) {
        SelectionMenu.shared.close()
        feedbackPage = new ? "feedback&new=\(UUID().uuidString.prefix(6))" : "feedback"
    }
    /// The middle pane's title.
    var screenTitle: String {
        switch screen {
        case .chat: return current?.title ?? ""
        case .web(let e):
            return e == "newvoice" ? "New voice" : e == "newcontext" ? "New context" : ""
        case .allConversations: return "All conversations"
        case .project(let id): return contexts.first { $0.id == id }?.title ?? "Context"
        case .configure: return "Configure"
        case .corpus: return "Corpus"
        }
    }

    func patch(_ id: String, _ fields: [String: Any]) async {
        guard let api else { return }
        do { try await api.call("/api/conversations/\(id)", method: "PATCH", body: fields) } catch { fail(error) }
        await loadConversations()
    }
    func togglePin(_ id: String) { Task { let c = conversations.first { $0.id == id }; await patch(id, ["pinned": !(c?.pinned ?? false)]) } }
    func toggleArchive(_ id: String) {
        Task {
            let c = conversations.first { $0.id == id }
            let was = c?.archived ?? false, pinned = c?.pinned ?? false
            await patch(id, ["archived": !was, "pinned": false])
            notify(was ? "Back in your conversations." : "Archived. Scroll up past the top of the list to see the archive.",
                   undo: { Task { await self.patch(id, ["archived": was, "pinned": pinned]) } })
        }
    }
    func trash(_ id: String) {
        Task {
            let c = conversations.first { $0.id == id }
            let title = c?.title ?? "Conversation", pinned = c?.pinned ?? false, wasOpen = id == currentID
            await patch(id, ["deleted": true, "pinned": false])
            if wasOpen { clearConversation() }
            notify("Moved “\(title)” to the trash. It's deleted for good after 30 days.", .ok, undo: {
                Task {
                    await self.patch(id, ["deleted": false, "pinned": pinned])
                    if wasOpen { self.open(id) }
                }
            })
        }
    }
    func restore(_ id: String) { Task { await patch(id, ["deleted": false]); notify("Restored.", .ok) } }
    func purge(_ id: String) {
        Task {
            guard let api else { return }
            do { try await api.call("/api/conversations/\(id)", method: "DELETE"); drafts[id] = nil; saveDrafts() } catch { fail(error) }
            await loadConversations()
        }
    }
    func emptyTrash() {
        guard !trashed.isEmpty, confirm("Delete \(trashed.count == 1 ? "1 conversation" : "\(trashed.count) conversations") for good?", "This can't be undone.") else { return }
        Task {
            guard let api else { return }
            do {
                try await api.call("/api/trash/empty")
                notify("Trash emptied.", .ok)
            } catch { fail(error) }
            await loadConversations()
        }
    }
    func rename(_ id: String) {
        guard let c = conversations.first(where: { $0.id == id }) else { return }
        if let t = ask("Rename the conversation", value: c.title) { Task { await patch(id, ["title": t]) } }
    }

    // MARK: - asking

    /// A line in Settings → Activity, from the app (what the server doesn't see: a click that opened nothing).
    func activity(_ kind: String, _ text: String, level: String = "info") {
        Task { _ = try? await api?.call("/api/activity", body: ["kind": kind, "text": text, "level": level]) }
    }

    /// Stops the answer being written: the request is dropped, so the server stops Claude; the question stays.
    func stopAnswer() {
        guard busy, let t = askTask else { return }
        stopped = true
        t.cancel()
        notify("Stopped. The question stays; ask again or change it.")
    }

    /// Asks the question in the box; or, with `again`, the question that failed for want of Claude's sign-in, which is
    /// already in the conversation (the server doesn't add it a second time).
    func send(again: String? = nil) {
        let q = (again ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy, let api else { return }
        // The New conversation sheet's conversation isn't made yet: the question waits for it (startConversation).
        if makingConversation && again == nil { sendWhenStarted = true; return }
        if again == nil { draft = ""; messages.append(ChatMessage(role: "user", content: q)) }
        busy = true; step = "Reading the conversation…"; liveSteps = []; busySince = Date()
        Sounds.shared.play(.sent)
        let sentFrom = currentID
        var convID = currentID ?? ""
        busyIn = convID
        var body: [String: Any] = ["question": q, "context": env.map(\.dict)]
        body.merge(controls.dict) { _, b in b }
        if let id = currentID { body["conversation_id"] = id }
        if again != nil { body["retry"] = true }
        let named = mentions.filter { q.contains($0.key) }.map(\.value)
        if !named.isEmpty { body["mentions"] = Array(Set(named)) }
        stopped = false
        askTask = Task {
            var answered = false, failed = false
            do {
                for try await ev in api.stream("/api/ask", body: body) {
                    if Task.isCancelled { break }
                    switch ev["type"] as? String ?? "" {
                    case "conversation":
                        if let id = ev["id"] as? String {
                            // So is anything typed in the box since: it's this conversation's now.
                            if sentFrom == nil, currentID == nil, let d = drafts.removeValue(forKey: "") { drafts[id] = d; saveDraftsSoon() }
                            if currentID == sentFrom {
                                currentID = id
                                // The new conversation's place in the history now has its id.
                                if history.indices.contains(historyIndex), history[historyIndex] == .conversation(nil) { history[historyIndex] = .conversation(id) }
                                                    }
                            convID = id; busyIn = id
                            await loadConversations()
                        }
                    case "controls":
                        // The saved settings change only for an explicit /voice; "elaborate" and the like change this answer only.
                        if let c: Controls = decodeJSON(ev["controls"]), currentID == convID { controls = c }
                        if let changed = ev["changed"] as? [String], changed.contains("voice") {
                            notify("Voice → \(voiceName(controls.voice)) for this conversation")
                        }
                        if let once = ev["once"] as? [String], !once.isEmpty, let answer = ev["answer"] as? [String: Any] {
                            notify("This answer: " + once.map { k in "\(Controls.choices.first { $0.id == k }?.title ?? k.capitalized) → \(Controls.label(k, answer[k] as? String ?? ""))" }.joined(separator: ", "))
                        }
                    case "tool":
                        step = stepText(ev)
                        if let s: Step = decodeJSON(ev) { liveSteps.append(s) }   // one answer at a time
                    case "status": if let t = ev["text"] as? String { step = t }
                    case "unreadable":
                        activity("ask.unreadable", "A part of the answer's stream couldn't be read (\(ev["chars"] as? Int ?? 0) characters)", level: "warn")
                    case "error":
                        failed = true
                        if ev["kind"] as? String == "auth" {   // Claude's sign-in lapsed: sign in, then this question again
                            needSignIn(retry: (q, convID), detail: ev["detail"] as? String ?? "")
                        } else {
                            notify("The answer failed: \(ev["text"] as? String ?? "")", .error)
                        }
                        Sounds.shared.play(.needs)
                    case "done":
                        answered = true
                        Sounds.shared.play(.answer)
                        let answer = ev["answer"] as? String ?? ""
                        let run: RunInfo? = decodeJSON(ev["run"])
                        // If you have moved to another conversation meanwhile, the answer waits in its own.
                        guard (currentID ?? "") == convID else { break }
                        messages.append(ChatMessage(id: ev["message_id"] as? String ?? UUID().uuidString, role: "assistant",
                                                    content: answer.isEmpty ? "(no answer)" : answer, run: run))
                    case "summary":
                        if let id = ev["id"] as? String, id == currentID, let s: ConvSummary = decodeJSON(ev["summary"]) { summary = s }
                    case "title":
                        if let id = ev["id"] as? String, let t = ev["text"] as? String,
                           let i = conversations.firstIndex(where: { $0.id == id }) { conversations[i].title = t }
                    default: break
                    }
                }
            } catch {
                if !stopped {
                    fail(error)
                    Sounds.shared.play(.needs)
                    if (currentID ?? "") == convID { messages.append(ChatMessage(role: "assistant", content: "No answer: \(error.localizedDescription)")) }
                }
            }
            // The stream ended without its answer (unreadable, or cut): the server saved it, so it's fetched from there.
            if !answered && !failed && !stopped, (currentID ?? "") == convID, !convID.isEmpty,
               let msgs = try? await api.get("/api/conversations/\(convID)/messages", as: [ChatMessage].self),
               (currentID ?? "") == convID {
                if msgs.last?.role == "assistant" { messages = msgs }
                else { notify("No answer came back for this question. Ask it again.", .warn) }
            }
            askTask = nil
            busy = false; busyIn = nil; step = ""
            await loadConversations(); await loadMemory(); await loadUsage(force: true)
        }
    }

    /// The status line while answering: the latest step, in words (sources by title, never by key).
    private func stepText(_ ev: [String: Any]) -> String {
        guard let s: Step = decodeJSON(ev) else { return step }
        return s.text + "…"
    }

    func setControl(_ key: String, _ value: String) {
        controls[key] = value
        if key == "model" || key == "effort" { UserDefaults.standard.set(value, forKey: key) }
        if let id = currentID { Task { await patch(id, ["controls": controls.dict]) } }
    }

    func dictate() {
        focusAsk += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil)
        }
    }

    // MARK: - environment

    func has(_ type: String) -> Bool { env.contains { $0.type == type } }
    func has(_ a: Attachment) -> Bool { env.contains { $0.same(a) } }

    func setEnv(_ next: [Attachment]) {
        env = next
        guard let id = currentID else { return }
        Task {
            await patch(id, ["context": next.map(\.dict)])
            await loadMemory()
        }
    }
    func add(_ a: Attachment) { if !has(a) { setEnv(env + [a]) } }
    func remove(_ a: Attachment) { setEnv(env.filter { !$0.same(a) }) }
    func toggle(_ a: Attachment) { has(a) ? remove(a) : add(a) }

    func label(_ a: Attachment) -> (title: String, sub: String, symbol: String) {
        switch a.type {
        case "library": return ("Library", "Your whole Zotero library", "building.columns")
        case "web": return ("Web", "Hoopoe may search the web", "globe")
        case "vault": return ("Vault", "Your notes, searched as needed", "note.text")
        case "collection": return (a.id ?? "Collection", "Collection (Zotero tag)", "tag")
        case "context":
            let w = contexts.first { $0.id == a.id }
            return (w?.title ?? "A deleted context", w.map { "Context · \($0.nItems == 1 ? "1 source" : "\($0.nItems) sources")" } ?? "", KindIcon.context)
        case "conversation":
            return (conversations.first { $0.id == a.id }?.title ?? "A conversation", "Other conversation", "bubble.left.and.bubble.right")
        case "memory":
            return (conversations.first { $0.id == a.id }?.title ?? "A conversation", "Its memory", "brain")
        case "prompt":
            let p = prompts.first { $0.id == a.id }
            return (p?.name ?? "A deleted skill", p?.summary ?? "", "sparkles")
        case "note": return (a.title ?? a.path ?? "Note", "Obsidian note · \(a.path ?? "")", "note.text")
        case "file": return (a.name ?? "Attachment", "Attachment · read with each question", "doc")
        default: return (a.type, "", "square.stack.3d.up")
        }
    }

    // MARK: - files and skills

    func attachFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Attach text, Markdown or PDF files to this conversation"
        guard panel.runModal() == .OK else { return }
        Task { for url in panel.urls { await attach(url) } }
    }

    func attach(_ url: URL) async {
        guard let api else { return }
        do {
            let data = try Data(contentsOf: url)
            var body: [String: Any] = ["name": url.lastPathComponent]
            if url.pathExtension.lowercased() == "pdf" {
                body["base64"] = data.base64EncodedString()
            } else {
                body["text"] = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            }
            let r = try await api.call("/api/files", body: body)
            guard let id = r["id"] as? String else { return }
            add(Attachment(type: "file", id: id, name: r["name"] as? String ?? url.lastPathComponent))
            notify("Attached “\(url.lastPathComponent)” (\(r["chars"] as? Int ?? 0) characters).", .ok)
        } catch { fail(error) }
    }

    func importSkills() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        panel.message = "Import skills (.md files, e.g. a Claude skill's SKILL.md)"
        guard panel.runModal() == .OK else { return }
        Task {
            for url in panel.urls {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                var name = ""
                if let r = text.range(of: #"(?m)^name:\s*(.+)$"#, options: .regularExpression) {
                    name = String(text[r]).replacingOccurrences(of: #"^name:\s*"#, with: "", options: .regularExpression)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                }
                if name.isEmpty, let r = text.range(of: #"(?m)^#\s+(.+)$"#, options: .regularExpression) {
                    name = String(text[r]).replacingOccurrences(of: #"^#\s+"#, with: "", options: .regularExpression)
                }
                if name.isEmpty || name.lowercased() == "skill" { name = url.deletingPathExtension().lastPathComponent }
                await saveSkill(nil, name: name, body: text)
            }
            go(.configure("skills"))
        }
    }

    /// Saves a skill (a new one when `id` is nil) and returns its id. A conversation uses a skill once it is added to it
    /// (Conversation → Add a Skill…).
    @discardableResult
    func saveSkill(_ id: String?, name: String, body: String, quiet: Bool = false) async -> String? {
        guard let api else { return nil }
        do {
            let fields: [String: Any] = ["name": name, "body": body]
            let r = try await api.call(id.map { "/api/prompts/\($0)" } ?? "/api/prompts", method: id == nil ? "POST" : "PUT", body: fields)
            await loadPrompts()
            if !quiet { notify(id == nil ? "Skill “\(name)” made. Add it to a conversation from Conversation → Add a Skill…" : "“\(name)” saved.", .ok) }
            return id ?? r["id"] as? String
        } catch { fail(error); return nil }
    }

    func deleteInstruction(_ id: String) {
        Task {
            guard let api else { return }
            do { try await api.call("/api/prompts/\(id)", method: "DELETE") } catch { fail(error) }
            if env.contains(where: { $0.type == "prompt" && $0.id == id }) { setEnv(env.filter { !($0.type == "prompt" && $0.id == id) }) }
            await loadPrompts()
        }
    }

    // MARK: - principles

    func loadPrinciples() async {
        guard let api, let l = try? await api.get("/api/principles", as: [Principle].self) else { return }
        principles = l
        if principleOpen == nil || !l.contains(where: { $0.id == principleOpen }) { principleOpen = l.first?.id }
    }
    /// Saved a moment after the last change (a principle with no stance yet isn't saved, but stays in the list).
    func principlesEdited() {
        principlesStatus = "Edited"
        principlesSaving?.cancel()
        principlesSaving = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let api else { return }
            let body = principles.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .map { ["id": $0.id, "name": $0.name, "text": $0.text] }
            do {
                _ = try await api.send("/api/principles", method: "PUT", body: body, as: [Principle].self)
                principlesStatus = "Saved"
            } catch { principlesStatus = "Not saved"; fail(error) }
        }
    }
    func newPrinciple() {
        let p = Principle()
        principles.append(p)
        principleOpen = p.id
    }
    func deletePrinciple(_ id: String) {
        guard let p = principles.first(where: { $0.id == id }),
              p.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || confirm("Delete the principle “\(p.name.isEmpty ? p.text : p.name)”?", "Answers stop following it.") else { return }
        let at = principles.firstIndex { $0.id == id } ?? 0
        principles.removeAll { $0.id == id }
        if principleOpen == id { principleOpen = principles.isEmpty ? nil : principles[min(at, principles.count - 1)].id }
        principlesEdited()
    }
    /// Moves a principle to where another one is (its rank), or by one place up (-1) or down (+1).
    func movePrinciple(_ id: String, to target: String) {
        guard id != target, let from = principles.firstIndex(where: { $0.id == id }),
              let to = principles.firstIndex(where: { $0.id == target }) else { return }
        principles.insert(principles.remove(at: from), at: to)
        principlesEdited()
    }
    func movePrinciple(_ id: String, by d: Int) {
        guard let i = principles.firstIndex(where: { $0.id == id }), principles.indices.contains(i + d) else { return }
        principles.swapAt(i, i + d)
        principlesEdited()
    }

    // MARK: - contexts and sources

    func loadContextItems(_ wid: String, force: Bool = false) async {
        guard let api, force || ctxItems[wid] == nil else { return }
        if let d = try? await api.get("/api/workspaces/\(wid)/items", as: ContextItems.self) { ctxItems[wid] = d }
    }
    func loadCollectionItems(_ tag: String) async {
        guard let api, colItems[tag] == nil else { return }
        colItems[tag] = (try? await api.get("/api/collections/items?tag=\(tag.urlQuery)", as: [Source].self)) ?? []
    }

    /// Back to what the context's tags bring in: every item added or removed by hand is dropped.
    func restoreContext(_ wid: String) {
        let title = contexts.first { $0.id == wid }?.title ?? "this context"
        guard confirm("Restore “\(title)”?", "Items you added by hand are dropped and items you removed come back.") else { return }
        Task { await changeSources(wid, ["restore": true]) }
    }

    func changeSources(_ wid: String, _ change: [String: Any]) async {
        guard let api else { return }
        do {
            let r = try await api.call("/api/workspaces/\(wid)/sources", method: "PUT", body: change)
            await loadContexts(); await loadContextItems(wid, force: true)
            let title = contexts.first { $0.id == wid }?.title ?? "The context"
            notify("“\(title)” now has \(r["n_items"] as? Int ?? 0) sources.", .ok)
        } catch { fail(error) }
    }

    /// Adds sources to this conversation: into its first context, or into a new one named after it.
    func addSources(_ keys: [String]) async {
        if let wid = env.first(where: { $0.type == "context" })?.id { await changeSources(wid, ["add": keys]); return }
        guard let api else { return }
        let name = current?.title ?? "Sources"
        do {
            let r = try await api.call("/api/workspaces", body: ["title": name, "tags": [String](), "items": keys])
            await loadContexts()
            if let id = r["id"] as? String { add(Attachment(type: "context", id: id)); await loadContextItems(id, force: true) }
            notify("Made the context “\(name)” for this conversation's sources. Rename it any time.", .ok)
        } catch { fail(error) }
    }

    func renameContext(_ wid: String) {
        guard let w = contexts.first(where: { $0.id == wid }), let t = ask("Rename the context", value: w.title) else { return }
        Task {
            do { try await api?.call("/api/workspaces/\(wid)", method: "PATCH", body: ["title": t]) } catch { fail(error) }
            await loadContexts()
        }
    }
    func deleteContext(_ wid: String) {
        guard let w = contexts.first(where: { $0.id == wid }),
              confirm("Delete the context “\(w.title)”?", "Its memory goes with it; conversations that used it keep their messages.") else { return }
        Task {
            do { try await api?.call("/api/workspaces/\(wid)", method: "DELETE") } catch { fail(error) }
            if env.contains(where: { $0.type == "context" && $0.id == wid }) { setEnv(env.filter { !($0.type == "context" && $0.id == wid) }) }
            await loadContexts()
            if contextOpen == wid { contextOpen = contexts.first?.id }
        }
    }

    var citations: [Source] {
        var seen: [String: Source] = [:], order: [String] = []
        for m in messages where m.role == "assistant" {
            for s in m.run?.sources ?? [] {
                if var e = seen[s.key] { e.pages = Array(Set(e.pages + s.pages)).sorted(); seen[s.key] = e }
                else { seen[s.key] = s; order.append(s.key) }
            }
        }
        return order.compactMap { seen[$0] }
    }

    func setVoiceSearches(_ n: Int) {
        voiceSearches = n
        Task { try? await api?.call("/api/appearance", body: ["voice_searches": n]) }
    }

    /// ⌃⌘ + arrow: the part of the window in that direction. Left goes to the sidebar, right back to the question box. From the question box, up goes to the conversation (back where you
    /// were in it) and down to the options under the box. In the conversation, ⌃⌘↑ ⌃⌘↓ move between messages, and
    /// ⌃⌘↓ after the last one returns to the question box.
    func moveFocus(_ dir: String, window: NSWindow?) -> Bool {
        let here: Region = optionsFocused ? .options : composerFocused ? .composer : sidebarFocused ? .sidebar
            : (window?.firstResponder is TranscriptTextView ? .transcript : .composer)
        switch (here, dir) {
        case (.transcript, "up"): if !Transcript.shared.move(-1, in: window) { NSSound.beep() }
        case (.transcript, "down"): if !Transcript.shared.move(1, in: window) { focusAsk += 1 }
        case (.composer, "up"), (.sidebar, "up"):
            if screen != .chat || messages.isEmpty || !Transcript.shared.enter(window) { NSSound.beep() }
        case (.composer, "down"): enterOptions(window)
        case (.sidebar, "down"): focusAsk += 1
        case (.options, "up"): leaveOptions(); focusAsk += 1
        case (.options, "down"), (.sidebar, "left"): NSSound.beep()
        case (.sidebar, "right"): focusAsk += 1
        case (_, "left"): leaveOptions(); focusSidebar += 1
        case (_, "right"): leaveOptions(); focusAsk += 1
        default: return false
        }
        return true
    }

    // MARK: - the options under the question box, from the keyboard

    func enterOptions(_ window: NSWindow?) {
        guard screen == .chat else { NSSound.beep(); return }
        window?.makeFirstResponder(nil)   // the keys go to the options (see optionKey), not to the question box
        optionsFocused = true
    }
    func leaveOptions() { optionsFocused = false; cheatSheetShown = false }

    /// A key while the options have the keyboard. ← → Tab ⇧Tab: the next or previous option. ↑ ↓: change it (a voice,
    /// a setting, the model, the effort). Return or Space: do it (attach, dictate, switch a source on or off, open ⓘ).
    func optionKey(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let n = optionStops.count
        switch (e.keyCode, mods) {
        case (123, []), (48, .shift): cheatSheetShown = false; optionIndex = (optionIndex + n - 1) % n
        case (124, []), (48, []): cheatSheetShown = false; optionIndex = (optionIndex + 1) % n
        case (126, []): changeOption(1)
        case (125, []): changeOption(-1)
        case (36, []), (76, []), (49, []): activateOption()
        default: return false
        }
        return true
    }

    private func changeOption(_ d: Int) {
        func step(_ ids: [String], _ current: String) -> String {
            let i = ids.firstIndex(of: current) ?? 0
            return ids[max(0, min(ids.count - 1, i + d))]
        }
        switch optionStop {
        case "voice": setControl("voice", step([""] + voices.map(\.id), controls.voice))
        case let k? where ["depth", "length", "language"].contains(k):
            let ids = Controls.choices.first { $0.id == k }!.options.map(\.id)
            setControl(k, step(ids, controls[k]))
        case "model": setControl("model", step(Controls.models.map(\.id), controls.model))
        case "effort":
            if controls.model == "haiku" { notify("Haiku has no effort setting.", .warn); return }
            setControl("effort", step(Controls.efforts.map(\.id), controls.effort))
        default: NSSound.beep()
        }
    }

    private func activateOption() {
        switch optionStop {
        case "attach": attachFiles()
        case "mic": dictate()
        case "web":
            if let why = sourceProblems["web"] { notify(why, .warn) } else { toggle(.web) }
        case "context": go(.configure("contexts"))
        case "info": cheatSheetShown.toggle()
        default: changeOption(1)
        }
    }

    /// What the option under the keyboard is and what its keys do, shown under the options.
    var optionCaption: String {
        let ch = { (k: String) in Controls.label(k, self.controls[k]) }
        switch optionStop {
        case "attach": return "Attach a file · Return"
        case "mic": return "Dictate · Return"
        case "web": return "Web: \(has("web") ? "on" : "off") · Return to switch"
        case "context": return "The context this conversation starts in · click to choose"
        case "voice": return "Voice: \(voiceName(controls.voice)) · ↑↓ to change"
        case let k? where ["depth", "length", "language"].contains(k):
            return "\(Controls.choices.first { $0.id == k }!.title): \(ch(k)) · ↑↓ to change"
        case "model": return "Model: \(Controls.models.first { $0.id == controls.model }?.name ?? controls.model) · ↑↓ to change"
        case "effort": return controls.model == "haiku" ? "Effort: Haiku has none"
            : "Effort: \(Controls.efforts.first { $0.id == controls.effort }?.label ?? "Default") · ↑↓ to change"
        case "info": return "Which model to use · Return"
        default: return ""
        }
    }

    /// Quote: the passage goes into the question box as a quotation, and the box gets the keyboard.
    func quote(_ text: String) {
        let q = text.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
        draft = (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : draft + "\n\n") + q + "\n\n"
        focusAsk += 1
    }

    /// An item's file (PDF or EPUB), the link that opens it in Zotero's reader (at the page, for a PDF), and its title.
    func itemInfo(_ key: String, page: String = "") async -> ItemFile {
        guard let api, let d = try? await api.json("/api/items/\(key)/open?page=\(page.urlQuery)") as? [String: Any] else {
            return ItemFile(kind: nil, path: nil, title: key, authors: "", year: "")
        }
        return ItemFile(kind: d["kind"] as? String, path: d["path"] as? String, zotero: (d["zotero"] as? String).flatMap(URL.init(string:)),
                        title: d["title"] as? String ?? "", authors: d["authors"] as? String ?? "",
                        year: (d["year"] as? String) ?? (d["year"] as? Int).map(String.init) ?? "")
    }

    func openPDF(_ key: String, page: String = "") {
        Task {
            let f = await itemInfo(key, page: page)
            if let p = f.path { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
            else { notify("This item has no PDF or EPUB on this Mac.", .warn) }
        }
    }
    /// Opens the item in Zotero's reader, at the cited page when there is one (a PDF); else selects it in Zotero.
    func showInZotero(_ key: String, page: String = "") {
        Task {
            let f = await itemInfo(key, page: page)
            if let url = f.zotero ?? URL(string: "zotero://select/library/items/\(key)") { NSWorkspace.shared.open(url) }
        }
    }
    /// Opens a note in Obsidian, by its path in the vault. With notes from several vaults, a note's path is
    /// "vault:folder/note" (engine.py): the vault is taken from it (0.43.7: until then the link named every vault at
    /// once, "Notebook A, Notebook B", and Obsidian found none).
    func openNotePath(_ path: String, vault: String? = nil) {
        var v = vault?.isEmpty == false ? vault : nil, file = path
        if v == nil, let colon = path.firstIndex(of: ":"), !path[..<colon].contains("/") {
            v = String(path[..<colon]); file = String(path[path.index(after: colon)...])
        }
        let fallback = vaultName.components(separatedBy: ", ").first ?? vaultName
        var c = URLComponents(string: "obsidian://open")!
        c.queryItems = [URLQueryItem(name: "vault", value: v ?? fallback),
                        URLQueryItem(name: "file", value: file.replacingOccurrences(of: #"\.md$"#, with: "", options: .regularExpression))]
        if let url = c.url { NSWorkspace.shared.open(url) }
    }
    /// A [[Note title]] in an answer: the note this conversation used or has attached under that title.
    func openNote(_ title: String) {
        let path = messages.compactMap { $0.run?.notes.first { $0.title == title }?.path }.first
            ?? env.first { $0.type == "note" && ($0.title == title) }?.path
        guard let path else { notify("“\(title)” isn't among the notes this conversation used.", .warn); return }
        openNotePath(path)
    }

    // MARK: - memory (this conversation's notes, and those of the contexts it uses)

    func loadMemory() async {
        guard let api, let id = currentID else { memory = []; return }
        memory = (try? await api.get("/api/conversations/\(id)/memory", as: [MemoryEntry].self)) ?? []
    }
    func setMemory(_ id: String, _ fields: [String: Any]) {
        Task {
            do { try await api?.call("/api/memory/\(id)", method: "PATCH", body: fields) } catch { fail(error) }
            await loadMemory()
        }
    }
    func deleteMemory(_ id: String) {
        Task {
            do { try await api?.call("/api/memory/\(id)", method: "DELETE") } catch { fail(error) }
            await loadMemory()
        }
    }

    // MARK: - pages from the server (Settings, Feedback, a voice, a context)

    func webURL(_ embed: String) -> URL? {
        guard let api else { return nil }
        return URL(string: "/?t=\(api.token.urlQuery)&app=\(Self.appVersion)&embed=\(embed)", relativeTo: api.base)?.absoluteURL
    }
    /// A page from the server changed something: refresh what the app shows.
    func webChanged() {
        Task { await reloadAll(); await loadAppearance(); await loadVaultState(); ctxItems = [:]; colItems = [:] }
    }

    func loadVaultState() async {
        guard let api, let v = try? await api.json("/api/vaults") as? [String: Any] else { vaultReady = false; return }
        let cli = v["cli"] as? Bool ?? false, names = v["vaults"] as? [String] ?? [], err = v["error"] as? String
        vaultReady = cli && err == nil && !names.isEmpty
        vaultProblem = !cli ? "Turn on Obsidian's command line first (in Obsidian: Settings → General → Command line interface)."
            : err ?? (names.isEmpty ? "Obsidian doesn't know any vault yet." : "")
    }

    /// Library (Zotero running) and Web (online): checked at start, then every 30 seconds.
    func loadSourceState() async {
        guard let api, let d = try? await api.json("/api/sources/status") as? [String: Any] else { return }
        var p: [String: String] = [:]
        for (k, v) in d {
            if let v = v as? [String: Any], (v["ok"] as? Bool) == false { p[k] = v["why"] as? String ?? "Not available right now." }
        }
        if p != sourceProblems { sourceProblems = p }
    }
    func watchSources() {
        Task {
            while true {
                try? await Task.sleep(for: .seconds(30))
                await loadSourceState()
            }
        }
    }

    /// Accent color, color mode and interface font, as chosen in Settings → Appearance.
    func loadAppearance() async {
        guard let api, let a = try? await api.json("/api/appearance") as? [String: Any] else { return }
        let keep = a.filter { ["accent", "theme", "font", "font_size", "response_font", "question_font", "eli_font", "margins", "cite_color", "cite_style", "usage_from", "icon_color", "icon_font", "show_options", "notice_position", "split_tips", "palette"].contains($0.key) }
        UserDefaults.standard.set(keep, forKey: "appearance")
        applyAppearance(a)
    }

    private func applyAppearance(_ a: [String: Any]) {
        if let hex = a["accent"] as? String, let c = Color.accent(hex: hex) { accent = c; accentHex = hex }
        themeName = a["palette"] as? String ?? "grey"
        Surface.theme = themeName
        theme = a["theme"] as? String ?? "system"
        let designs: [String: Font.Design] = ["serif": .serif, "rounded": .rounded, "mono": .monospaced]
        let sizes: [String: CGFloat] = ["small": 13, "medium": 15, "large": 17]
        fontDesign = designs[a["font"] as? String ?? ""] ?? .default
        answerFont = a["response_font"] as? String ?? "newyork"
        questionFont = a["question_font"] as? String ?? "newyork"
        respSize = sizes[a["font_size"] as? String ?? ""] ?? 15
        eliFont = a["eli_font"] as? String ?? "helvetica"
        commentWords = a["comment_words"] as? Int ?? 200
        if let n = a["voice_searches"] as? Int { voiceSearches = n }
        noticePosition = a["notice_position"] as? String ?? "top-right"
        citeColor = (a["cite_color"] as? String).flatMap { $0 == "accent" ? nil : Color(hex: $0) }
        citeDots = (a["cite_style"] as? String ?? "dots") == "dots"
        usageFrom = a["usage_from"] as? Int ?? 75
        // Margins (Settings → Appearance): the column, names' margin included; wider margins, a narrower column.
        transcriptWidth = ["wide": 560, "narrow": 820][a["margins"] as? String ?? ""] ?? 660
        iconStyle = a["icon_style"] as? String ?? "head"
        splitTips = a["split_tips"] as? Bool ?? true
        applyToApp()
    }

    var theme = "system"
    /// Where notifications appear in the main window (Settings → Appearance).
    var noticePosition = "top-right"
    private var accentHex = ""
    /// Color mode and Dock icon belong to the application object, which doesn't exist yet while the model is first
    /// made at launch (touching it then crashed 0.10.5); the app delegate calls this again once launching is done.
    func applyToApp() {
        guard let app = NSApp else { return }
        switch theme {
        case "light": app.appearance = NSAppearance(named: .aqua)
        case "dark": app.appearance = NSAppearance(named: .darkAqua)
        default: app.appearance = nil
        }
        applyAppIcon()
    }

    func toggleSidebar() { columns = columns == .detailOnly ? .all : .detailOnly }

    /// Where the traffic lights are: the pane headers are as tall as their band, and the left toggle sits just past them.
    /// The traffic lights, moved to the ribbon's middle and drawn a little larger (macOS's own buttons, their bounds
    /// scaled: apps can't choose their size). Redone after resizing and full screen, when AppKit lays them out again.
    func measureTitleBar(_ w: NSWindow) {
        let full = w.styleMask.contains(.fullScreen)
        let size: CGFloat = 16, gap: CGFloat = 8, left: CGFloat = 18
        if !full, let close = w.standardWindowButton(.closeButton), let bar = close.superview, let container = bar.superview {
            // The title bar's own layer sits above the window's content and takes the pointer there (tooltips and hover
            // never reached the ribbon's buttons): it is kept to the traffic lights' corner only.
            var f = container.frame
            let width = left + 3 * size + 2 * gap + 6
            if abs(f.height - ribbon) > 0.5 || abs(f.maxY - w.frame.height) > 0.5 || abs(f.width - width) > 0.5 || f.minX != 0 {
                f = NSRect(x: 0, y: w.frame.height - ribbon, width: width, height: ribbon)
                container.frame = f
                bar.frame = container.bounds
            }
            for (i, t) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let b = w.standardWindowButton(t) else { continue }
                let target = NSRect(x: left + CGFloat(i) * (size + gap), y: ((ribbon - size) / 2).rounded(), width: size, height: size)
                if b.frame != target {
                    b.frame = target
                    b.bounds = NSRect(x: 0, y: 0, width: 14, height: 14)   // 16 pt drawn from the 14 pt button
                }
            }
        }
        let r: CGFloat = full ? 4 : left + 3 * size + 2 * gap
        if abs(r - trafficRight) > 0.5 { trafficRight = r }
    }

    /// The Dock icon: the drawing chosen in Settings → Appearance (the hoopoe's head, or its crest), from the app's
    /// own resources.
    func applyAppIcon() {
        let style = iconStyle == "crest" ? "Crest" : "Head"
        guard let url = Bundle.main.url(forResource: style + (splitTips ? "" : "Plain"), withExtension: "png", subdirectory: "Icons"),
              let big = NSImage(contentsOf: url), let app = NSApp else { return }
        // The small sizes never have split tips (they'd only blur): one image with each size drawn for itself.
        let img = NSImage(size: NSSize(width: 1024, height: 1024))
        big.representations.forEach { img.addRepresentation($0) }
        for px in [16, 32] {
            if let u = Bundle.main.url(forResource: "\(style)Small\(px)", withExtension: "png", subdirectory: "Icons"),
               let small = NSImage(contentsOf: u) { small.representations.forEach { $0.size = NSSize(width: px, height: px); img.addRepresentation($0) } }
        }
        app.applicationIconImage = img
        // The Dock shows the app's own icon while it launches, before any of this runs: give the app itself the
        // chosen icon too (as Finder's Get Info → paste would), so the next launch starts with it.
        // Only when it changed, or the app was replaced by an update.
        let stamp = "hoopoe3|\(iconStyle)|\(splitTips)"   // re-applied once after the move to local.hoopoe.app
        let bundle = Bundle.main.bundlePath
        guard bundle.hasSuffix(".app") else { return }
        // Kept as a file too, so `hoopoe update` can put it on the new copy of the app before it first opens.
        let saved = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hoopoe", isDirectory: true)
        let png = saved.appendingPathComponent("AppIcon.png")
        let has = FileManager.default.fileExists(atPath: bundle + "/Icon\r")
        if has, FileManager.default.fileExists(atPath: png.path), UserDefaults.standard.string(forKey: "bundleIcon") == stamp { return }
        try? FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: png)
        try? FileManager.default.copyItem(at: url, to: png)
        if NSWorkspace.shared.setIcon(img, forFile: bundle, options: []) {
            UserDefaults.standard.set(stamp, forKey: "bundleIcon")
            NSWorkspace.shared.noteFileSystemChanged(bundle)   // so Finder and the Dock pick it up
        } else {
            NSLog("Hoopoe: couldn't give the app its chosen icon (macOS refused to change the app)")
        }
    }

    /// The text cursor in the accent color.
    func tintCaret() {
        DispatchQueue.main.async {
            if let tv = NSApp.keyWindow?.firstResponder as? NSTextView { tv.insertionPointColor = NSColor(self.accent) }
        }
    }

    /// ↑↓ when no list or text field has the keyboard: move through what the window shows —
    /// the Settings panes, the voices or contexts beside the one open, or the sidebar's conversations.
    // MARK: - spaces (0.40)

    var space: Space {
        switch screen {
        case .configure: return .configure
        case .corpus: return .corpus
        default: return .conversations
        }
    }
    /// The control at the top of the sidebar: a space, where you were in it.
    func goSpace(_ s: Space) {
        guard s != space else { return }
        let all = Space.allCases
        spaceStep = (all.firstIndex(of: s) ?? 0) >= (all.firstIndex(of: space) ?? 0) ? 1 : -1
        switch s {
        case .conversations:
            if let id = currentID { open(id) } else if composing { screen = .chat } else { clearConversation() }
        case .configure: go(.configure(lastConfigure))
        case .corpus: go(.corpus(lastCorpus))
        }
    }
    /// The next (1) or previous (-1) space: ⌘⌥→ ⌘⌥←, or a swipe.
    func stepSpace(_ d: Int) {
        let all = Space.allCases, n = (all.firstIndex(of: space) ?? 0) + d
        if all.indices.contains(n) { goSpace(all[n]) }
    }
    /// A two-finger swipe over the sidebar, sideways: once it has gone far enough, the next or previous space (fingers to
    /// the left: the next, as in Arc). True while the swipe is the sidebar's (the list doesn't scroll sideways meanwhile).
    func swipe(_ e: NSEvent) -> Bool {
        guard pointerInSidebar, e.hasPreciseScrollingDeltas else { return false }
        if e.phase == .began { swipeX = 0; swiped = false }
        if e.phase == .ended || e.phase == .cancelled { swipeX = 0; swiped = false; return false }
        guard e.phase == .began || e.phase == .changed else { return false }
        if swiped { return true }
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        guard abs(dx) > abs(dy) * 1.5 else { return false }
        swipeX += e.isDirectionInvertedFromDevice ? dx : -dx   // how far the fingers went: right is positive
        if abs(swipeX) > 60 {
            swiped = true
            stepSpace(swipeX < 0 ? 1 : -1)
        }
        return true
    }
    static let corpusParts: [(id: String, title: String, symbol: String)] = [
        ("overview", "Overview", "square.grid.2x2"), ("sources", "Sources", "tray.full"), ("model", "Model", "sparkle"),
        ("snapshots", "Snapshots", "archivebox"), ("log", "Log", "clock.arrow.circlepath")]
    /// The Configure space's list: one section's rows.
    func configureRows(_ tab: String) -> [ConfigRow] {
        switch tab {
        case "principles":
            return principles.map { ConfigRow(id: $0.id, title: $0.name.isEmpty ? $0.text : $0.name, sub: "") }
        case "skills":
            return (skillOpen == "new" ? [ConfigRow(id: "new", title: "New skill", sub: "")] : [])
                + prompts.map { ConfigRow(id: $0.id, title: $0.name, sub: "/" + $0.slug) }
        case "contexts":
            return contexts.map { ConfigRow(id: $0.id, title: $0.title, sub: "") }
        case "voices":
            return voices.map { ConfigRow(id: $0.id, title: $0.name, sub: "") }
        default: return []
        }
    }
    func configureOpen(_ tab: String) -> String? {
        ["principles": principleOpen, "skills": skillOpen, "contexts": contextOpen, "voices": voiceOpen][tab] ?? nil
    }
    func configureSelect(_ tab: String, _ id: String) {
        switch tab {
        case "principles": principleOpen = id
        case "skills": skillOpen = id
        case "contexts": contextOpen = id
        default: voiceOpen = id
        }
        if screen != .configure(tab) { replacePage(.configure(tab)) }
    }

    func moveWithArrows(_ d: Int) {
        func step(_ ids: [String], _ current: String?, _ go: (String) -> Void) {
            guard !ids.isEmpty else { return }
            let i = current.flatMap { ids.firstIndex(of: $0) } ?? (d > 0 ? -1 : ids.count)
            go(ids[max(0, min(ids.count - 1, i + d))])
        }
        if let t = settingsTab { step(settingsPanes.map(\.id), t) { id in leaveSettings { self.settingsTab = id } }; return }
        switch screen {
        case .chat: step(archiveMode ? visible().map(\.id) : sidebarOrder, currentID) { open($0) }
        case .configure(let tab): step(configureRows(tab).map(\.id), configureOpen(tab)) { configureSelect(tab, $0) }
        case .corpus(let p): step(Self.corpusParts.map(\.id), p) { replacePage(.corpus($0)) }
        default: break
        }
    }

    var cmdDown = false         // ⌘ held now: the option groups under the question box can be dragged
    func cmdChanged(_ down: Bool) {
        cmdDown = down
        if !down { cmdHeld = false; return }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            // Only if ⌘ is still down, Hoopoe is in front, and no other key came with it (⌘C, ⌘-Tab…).
            if NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, NSApp.isActive { cmdHeld = true }
        }
    }

    // MARK: - small dialogs

    /// A name or a line of text. `lines` > 1: a taller box that wraps (↵ still answers OK; ⌥↵ starts a new line).
    func ask(_ message: String, value: String, lines: Int = 1) -> String? {
        TextQuestion.ask(message, value: value, lines: lines)
    }
    /// A question before something that can't be undone: the question, then what follows from it. The button says
    /// what it does ("Delete", "Clear"); Cancel (or Esc) backs out.
    func confirm(_ message: String, _ info: String = "") -> Bool { NSAlert.confirm(message, info) }
}

// MARK: - Claude's sign-in

extension AppModel {
    static let signedOut = "Claude's sign-in has expired."

    /// Opens the Sign In to Claude sheet (once), keeping the question to send again afterwards.
    func needSignIn(retry: (question: String, conversation: String)? = nil, detail: String = "") {
        if let retry { signInRetry = retry }
        // Refused again right after signing in: say what Claude said, instead of asking for the same thing again.
        if let t = signedInAt, Date().timeIntervalSince(t) < 300 {
            signedInAt = nil
            signIn = SignInState(phase: .failed, error: "You signed in, but Claude still refused it" + (detail.isEmpty ? "." : ": " + detail))
            return
        }
        if signIn == nil { signIn = SignInState() }
    }

    /// Sign In: Claude Code's `setup-token` runs on the server (your browser opens Claude's page); this waits for it.
    func startSignIn() {
        guard let api else { return }
        signIn = SignInState(phase: .waiting)
        Task {
            _ = try? await api.call("/api/claude/signin", body: [String: Any]())
            while let s = signIn, s.phase == .waiting {
                try? await Task.sleep(for: .seconds(1))
                guard let st = try? await api.json("/api/claude/signin") as? [String: Any] else { continue }
                signIn?.url = st["url"] as? String ?? ""
                signIn?.needsCode = st["needs_code"] as? Bool ?? false
                switch st["state"] as? String {
                case "done": signedIn(); return
                case "failed": signIn = SignInState(phase: .failed, error: st["error"] as? String ?? "Sign-in didn't finish.")
                case "idle": if signIn?.phase == .waiting { signIn = SignInState() }
                default: break
                }
            }
        }
    }

    func sendSignInCode(_ code: String) {
        guard let api, !code.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task { _ = try? await api.call("/api/claude/signin", body: ["code": code]) }
    }

    /// Later: the sheet goes; the question stays unanswered in its conversation.
    func cancelSignIn() {
        if signIn?.phase == .waiting, let api { Task { _ = try? await api.call("/api/claude/signin", method: "DELETE") } }
        signIn = nil
        signInRetry = nil
    }

    private func signedIn() {
        signIn = nil
        signedInAt = Date()
        notify("Signed in to Claude. Hoopoe's sign-in lasts a year.")
        Task { await loadUsage(force: true) }
        guard let r = signInRetry else { return }
        signInRetry = nil
        Task {
            if currentID != r.conversation, !r.conversation.isEmpty {
                open(r.conversation)
                try? await Task.sleep(for: .milliseconds(900))
            }
            send(again: r.question)
        }
    }
}

struct SignInState: Equatable {
    enum Phase { case idle, waiting, failed }
    var phase: Phase = .idle
    var error = ""
    var url = ""
    var needsCode = false   // Claude's page shows a code to paste back (the browser couldn't hand it over)
}

extension AppModel {
    /// Regenerate: the last answer goes, and its question is asked again.
    func regenerate(_ mid: String) {
        guard let api, let cid = currentID, !busy else { return }
        Task {
            do {
                let r = try await api.call("/api/conversations/\(cid)/messages/\(mid)", method: "DELETE")
                messages.removeAll { $0.id == mid }
                if let q = r["question"] as? String, !q.isEmpty { send(again: q) }
            } catch {
                notify("Couldn't regenerate: \(error.localizedDescription)", .error)
            }
        }
    }
}

