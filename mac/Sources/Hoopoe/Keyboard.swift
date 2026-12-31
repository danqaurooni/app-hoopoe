import AppKit
import PDFKit
import SwiftUI

// Worked from the keyboard (0.45): the citations of an answer as stops, a look at the passage behind one, what ⌘K offers for
// whatever has the keyboard, Configure's cards by the arrows, the answer set by typing "/", and the keys shown while ⌘ is held.

// MARK: - citations as stops

/// The citation the keyboard is on.
struct CiteStop: Equatable {
    let messageID: String
    let url: URL
    var note: Bool { url.host == "note" }
    private func q(_ n: String) -> String { URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == n }?.value ?? "" }
    var key: String { url.pathComponents.first { $0 != "/" } ?? "" }
    var n: Int? { Int(q("n")) }
    var label: String { let t = q("t"); return t.isEmpty ? key : t }
}

extension TranscriptTextView {
    /// The citations and note links in this answer, in order.
    func stops() -> [(range: NSRange, url: URL)] {
        guard let ts = textStorage else { return [] }
        var out: [(NSRange, URL)] = []
        ts.enumerateAttribute(.link, in: NSRange(location: 0, length: ts.length)) { v, r, _ in
            if let u = v as? URL, u.scheme == "hoopoe", u.host == "cite" || u.host == "note" { out.append((r, u)) }
        }
        return out
    }

    /// The keyboard onto a citation; an open look follows it.
    func halt(at s: (range: NSRange, url: URL)) {
        guard let id = messageID else { return }
        if selectedRange().length > 0 { setSelectedRange(NSRange(location: s.range.location, length: 0)) }
        stop = s.range
        SelectionMenu.shared.model?.citeStop = CiteStop(messageID: id, url: s.url)
        scrollRangeToVisible(s.range)
        if Peek.shared.isOpen { Peek.shared.show(for: self) }
    }

    /// Off the citation; the word cursor is left on it.
    func leaveStop() {
        guard let s = stop else { return }
        stop = nil
        word = word(at: s.location) ?? word
        SelectionMenu.shared.model?.citeStop = nil
        Peek.shared.close()
    }

    /// A key while on a citation. True: used up.
    func stopKey(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift]), t = Transcript.shared
        switch (e.keyCode, mods) {
        case (48, []): t.cite(1, from: self); return true
        case (48, .shift): t.cite(-1, from: self); return true
        case (49, []): Peek.shared.isOpen ? Peek.shared.close() : Peek.shared.show(for: self); return true
        case (36, []), (76, []): openStop(); return true
        case (53, []): if Peek.shared.isOpen { Peek.shared.close() } else { t.goHome(from: self) }; return true
        default: leaveStop(); t.home = nil; return false       // an arrow or a letter: from here, as in the text
        }
    }
    func openStop() {
        guard let s = stop, let u = stops().first(where: { $0.range == s })?.url else { return }
        Peek.shared.close()
        _ = delegate?.textView?(self, clickedOnLink: u, at: s.location)
    }

    /// The sentence the keyboard is in.
    var sentenceRange: NSRange? {
        let at = stop?.location ?? word?.location ?? 0, s = string as NSString
        guard var r = pieces(.bySentences).first(where: { NSLocationInRange(at, $0) }) else { return nil }
        while r.length > 0, let u = UnicodeScalar(s.character(at: NSMaxRange(r) - 1)), CharacterSet.whitespacesAndNewlines.contains(u) { r.length -= 1 }
        return r
    }
    var sentence: String {
        guard let r = sentenceRange else { return "" }
        let s = string as NSString
        // without its citation numbers
        let out = NSMutableString(string: s.substring(with: r))
        for c in stops().reversed() where NSIntersectionRange(c.range, r).length == c.range.length && URLComponents(url: c.url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "n" }) == true {
            out.deleteCharacters(in: NSRange(location: c.range.location - r.location, length: c.range.length))
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Transcript {
    /// Tab, ⇧Tab: the next or previous citation, on into the other answers and round.
    func cite(_ d: Int, from tv: TranscriptTextView) {
        let live = answers(in: tv.window)
        guard let c = place(of: tv), let a = live.firstIndex(of: c) else { return }
        let at = tv.stop?.location ?? tv.word?.location ?? 0, own = tv.stops()
        var to: (TranscriptTextView, (range: NSRange, url: URL))?
        if let s = d > 0 ? own.first(where: { $0.range.location > at }) : own.last(where: { $0.range.location < at }) { to = (tv, s) }
        else {
            for k in 1...live.count {
                let i = live[((a + d * k) % live.count + live.count) % live.count]
                guard let v = view(at: i) as? TranscriptTextView, let s = d > 0 ? v.stops().first : v.stops().last else { continue }
                to = (v, s); break
            }
        }
        guard let (v, s) = to else { NSSound.beep(); return }
        if tv.stop == nil { home = (c, tv.word) }
        if v !== tv {
            let looking = Peek.shared.isOpen, h = home
            tv.window?.makeFirstResponder(v)
            home = h
            v.halt(at: s)
            if looking { Peek.shared.show(for: v) }
        } else { v.halt(at: s) }
    }

    /// Esc on a citation: back to the word Tab was pressed on.
    func goHome(from tv: TranscriptTextView) {
        let h = home
        tv.leaveStop()
        home = nil
        guard let h, let v = view(at: h.index) as? TranscriptTextView, v.window != nil else { return }
        if v !== tv { tv.window?.makeFirstResponder(v) }
        if let w = h.word, NSMaxRange(w) <= (v.string as NSString).length { v.word = w; v.scrollRangeToVisible(w) }
    }
}

// MARK: - a look at the passage

/// A passage: the words around it, and the quotation in it, if the answer gave one that was found.
struct Passage: Equatable { var before = "", hit = "", after = "" }

/// Space on a citation: the passage it stands on, over the text; the keyboard stays where it is.
@Observable @MainActor final class Peek {
    static let shared = Peek()
    private(set) var title = ""
    private(set) var by = ""
    private(set) var passage: Passage?
    private(set) var said = ""            // instead of a passage: why there is none
    @ObservationIgnored private var popover: NSPopover?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var kept: [String: (String, String, Passage?, String)] = [:]
    @ObservationIgnored private var watcher: NSObjectProtocol?

    var isOpen: Bool { popover?.isShown == true }

    func show(for tv: TranscriptTextView) {
        guard let model = SelectionMenu.shared.model, let stop = model.citeStop, let r = tv.stop, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let g = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil), o = tv.textContainerOrigin
        let rect = lm.boundingRect(forGlyphRange: g, in: tc).offsetBy(dx: o.x, dy: o.y)
        if let p = popover, p.isShown, (p.contentViewController?.representedObject as? NSView) === tv { look(stop, claim: tv.sentence, model); p.positioningRect = rect; return }
        close()          // (it ends a look under way, so the new one starts after it)
        look(stop, claim: tv.sentence, model)
        let p = NSPopover()
        p.behavior = .applicationDefined
        p.animates = false
        let host = NSHostingController(rootView: PeekView(peek: self).environment(model).tint(model.accent))
        host.sizingOptions = .preferredContentSize
        host.representedObject = tv
        p.contentViewController = host
        p.show(relativeTo: rect, of: tv, preferredEdge: .maxY)
        popover = p
        let w = tv.window
        w?.makeFirstResponder(tv)
        // It belongs to the text: it goes when another window takes the keyboard.
        watcher = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: .main) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { if NSApp.keyWindow !== w { Peek.shared.close() } } }
        }
    }

    func close() {
        looking?.cancel(); looking = nil
        popover?.close(); popover = nil
        if let w = watcher { NotificationCenter.default.removeObserver(w); watcher = nil }
    }

    private func look(_ stop: CiteStop, claim: String, _ model: AppModel) {
        looking?.cancel()
        title = stop.label; by = ""; passage = nil; said = ""
        if stop.note { said = "A note of yours"; return }
        guard let c = model.citation(stop.url, in: stop.messageID) else { return }
        let id = c.id + claim
        if let k = kept[id] { (title, by, passage, said) = k; return }
        looking = Task {
            let info = await model.itemInfo(c.key, page: c.page)
            guard !Task.isCancelled else { return }
            title = info.title.isEmpty ? stop.label : info.title
            by = [info.authors, info.year].filter { !$0.isEmpty }.joined(separator: " · ")
            var got: Passage?, why = ""
            if info.kind == "pdf", let path = info.path {
                let page = Int(c.page) ?? 1, quote = c.quote
                let job = Task.detached(priority: .userInitiated) { Self.inPDF(path, page: page, quote: quote, claim: claim) }
                got = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
                if got == nil { why = "This page has no text to show" }
            } else if info.kind != nil, let api = model.api {
                let q = c.quote.isEmpty ? "" : "?quote=\(c.quote.urlQuery)"
                do {
                    let d = try await api.json("/api/items/\(c.key)/passage/\(Int(c.page) ?? 0)\(q)") as? [String: Any]
                    got = (d?["text"] as? String).flatMap { Self.excerpt($0, quote: c.quote, claim: claim) }
                    if got == nil { why = "Nothing to show here" }
                } catch { why = AppModel.said(error) }
            } else { why = "No PDF or EPUB on this Mac" }
            guard !Task.isCancelled else { return }
            passage = got; said = why
            if kept.count > 60 { kept = [:] }
            if got != nil { kept[id] = (title, by, got, why) }
        }
    }

    /// The quotation on the cited page or a page near it; else the words of that page nearest what the answer says.
    nonisolated private static func inPDF(_ path: String, page: Int, quote: String, claim: String) -> Passage? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let doc = PDFDocument(data: data), doc.pageCount > 0 else { return nil }
        let at = max(0, min(doc.pageCount - 1, page - 1))
        if !QuoteMatch.pieces(quote).isEmpty {
            for d in 0...max(1, min(doc.pageCount, 40)) {
                for i in d == 0 ? [at] : [at - d, at + d] where (0..<doc.pageCount).contains(i) {
                    if Task.isCancelled { return nil }
                    if let t = doc.page(at: i)?.string, !QuoteMatch.ranges(of: quote, in: t).isEmpty { return excerpt(t, quote: quote, claim: claim) }
                }
            }
        }
        return (doc.page(at: at)?.string).flatMap { excerpt($0, quote: "", claim: claim) }
    }

    /// About 400 letters of `text` around the quotation (marked), or around the sentence that shares most words with
    /// what the answer says (not marked: a guess).
    nonisolated static func excerpt(_ text: String, quote: String, claim: String) -> Passage? {
        let ns = text as NSString
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        func clean(_ a: Int, _ b: Int) -> String {
            guard b > a else { return "" }
            return ns.substring(with: NSRange(location: a, length: b - a)).replacingOccurrences(of: #"(\p{L})-\s*\n\s*(\p{Ll})"#, with: "$1$2", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        }
        /// To the nearest space, so no word is cut.
        func edge(_ i: Int, _ d: Int) -> Int {
            var j = max(0, min(ns.length, i))
            while j > 0, j < ns.length, let u = UnicodeScalar(ns.character(at: j)), !CharacterSet.whitespacesAndNewlines.contains(u) { j += d }
            return j
        }
        if let r = quote.isEmpty ? nil : QuoteMatch.ranges(of: quote, in: text).first {
            let a = edge(r.location - 170, -1), b = edge(NSMaxRange(r) + 170, 1)
            return Passage(before: (a > 0 ? "… " : "") + clean(a, r.location), hit: clean(r.location, NSMaxRange(r)), after: clean(NSMaxRange(r), b) + (b < ns.length ? " …" : ""))
        }
        func words(_ s: String) -> Set<String> { Set(s.lowercased().split { !$0.isLetter }.filter { $0.count > 3 }.map(String.init)) }
        let want = words(claim)
        var best = (score: 0, range: NSRange(location: 0, length: 0))
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .bySentences) { s, r, _, _ in
            let n = s.map { words($0).intersection(want).count } ?? 0
            if n > best.score { best = (n, r) }
        }
        let a = edge(best.score > 0 ? best.range.location - 60 : 0, -1), b = edge(max(a + 400, min(NSMaxRange(best.range), a + 700)), 1)
        return Passage(before: (a > 0 ? "… " : "") + clean(a, b) + (b < ns.length ? " …" : ""))
    }
}

private struct PeekView: View {
    @Environment(AppModel.self) private var model
    let peek: Peek
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(peek.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                if !peek.by.isEmpty { Text(peek.by).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
            }
            if let p = peek.passage {
                (Text(p.before) + Text(marked(p.hit)) + Text(p.after))
                    .font(.system(size: 14, design: .serif)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(peek.said.isEmpty ? "Reading…" : peek.said).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            HStack(spacing: 14) { Text("↵ Open"); Text("⇥ Next") }.font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 400, alignment: .leading)
    }
    private func marked(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        a.backgroundColor = Color.yellow.opacity(0.4)
        return a
    }
}

// MARK: - what can be done from the keyboard

extension AppModel {
    /// A citation's link as the source it opens: always the source itself, at the page cited; with no page named, the
    /// first page Hoopoe read in it.
    func citation(_ url: URL, in messageID: String) -> CitePreview? {
        guard url.host == "cite", let key = url.pathComponents.first(where: { $0 != "/" }) else { return nil }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let page = q.first { $0.name == "page" }?.value ?? "", quote = q.first { $0.name == "q" }?.value ?? ""
        let read = messages.first { $0.id == messageID }?.run?.sources.first { $0.key == key }.map { Source.inOrder($0.pages) }?.first
        return CitePreview(key: key, page: page.isEmpty ? (read ?? "1") : page, quote: quote)
    }

    /// The answer's text that has the keyboard in the main window.
    var answerText: TranscriptTextView? {
        guard screen == .chat, let tv = mainWindow?.firstResponder as? TranscriptTextView, tv.messageID != nil else { return nil }
        return tv
    }
    /// The answer with the keyboard, or the last one.
    private var answerHere: ChatMessage? {
        if let id = answerText?.messageID { return messages.first { $0.id == id } }
        return messages.last { $0.role == "assistant" }
    }

    func copyAnswer() {
        guard screen == .chat, let m = answerHere else { NSSound.beep(); return }
        copyText(m.content)
        notify("Answer copied", .ok)
    }
    /// The sentence the keyboard is in, or what is selected, as a quotation in the question box.
    func quoteHere() {
        guard let tv = answerText else { NSSound.beep(); return }
        let r = tv.selectedRange(), s = r.length > 0 ? (tv.string as NSString).substring(with: r) : tv.sentence
        guard !s.isEmpty else { NSSound.beep(); return }
        SelectionMenu.shared.close()
        quote(s)
    }
    func regenerateLast() {
        guard screen == .chat, !busy, let m = messages.last, m.role == "assistant" else { NSSound.beep(); return }
        regenerate(m.id)
    }
    func showSourceInLibrary() {
        guard let s = citeStop, !s.note, let c = citation(s.url, in: s.messageID) else { NSSound.beep(); return }
        showInZotero(s.key, page: c.page)
    }
    /// ⌘⌫ on a citation: its source out of this conversation's scope, or back in.
    func leaveOut() {
        guard let s = citeStop, !s.note else { NSSound.beep(); return }
        let inIt = scopeView?.holds(s.key) ?? true
        Task {
            await addSources([s.key], remove: inIt)
            notify("\(s.label) \(inIt ? "is out of" : "is back in") the scope")
        }
    }
    /// The source under the keyboard named in the question: "@Bijker 1995".
    func askAboutSource() {
        guard let s = citeStop, !s.note else { return }
        let label = "@" + s.label
        mentions[label] = s.key
        draft += (draft.isEmpty || draft.last?.isWhitespace == true ? "" : " ") + label + " "
        focusAsk += 1
    }
    /// ⌥⌘↵: the button of the newest note that has one.
    func pressNote() {
        guard let n = notices.last(where: { $0.action != nil }) else { NSSound.beep(); return }
        notices.removeAll { $0.id == n.id }
        n.action?.run()
    }

    // MARK: ⌘K

    /// ⌘K: the window opens; in it, what can be done with the row chosen.
    func paletteKey() {
        if palette == nil { paletteSubject = subjectItems(); palette = .everything } else { paletteMore += 1 }
    }

    /// What ⌘K offers first: what can be done with what has the keyboard in the main window.
    func subjectItems() -> [PalItem] {
        func hk(_ id: String) -> String { hotkeys.key(id)?.display ?? "" }
        var section = ""
        /// `after`: once this window is gone and the main one has the keyboard again.
        func row(_ title: String, _ symbol: String, _ key: String = "", after: Bool = false, _ run: @escaping () -> Void) -> PalItem {
            PalItem(id: "here:" + title, section: section, symbol: symbol, title: title, key: key, actions: [PalAction(label: "Run", symbol: symbol) {
                if after { Task { try? await Task.sleep(for: .milliseconds(250)); run() } } else { run() }
                return .close
            }])
        }
        if case .configure(let tab) = screen {
            let page = config, one = ["principles": "principle", "skills": "skill", "contexts": "scope", "voices": "voice"][tab] ?? ""
            var out: [PalItem] = []
            if let k = page.open ?? (page.inCards ? page.cursor : nil), let c = page.cards.first(where: { $0.key == k }) {
                section = c.name.isEmpty ? "Untitled" : c.name
                if page.open == k {
                    out.append(row("Close", "chevron.up", "Esc") { page.close() })
                    if tab == "voices", page.detail != nil { out.append(row("Add a work…", "plus", after: true) { page.detail?.worksAsk += 1 }) }
                } else { out.append(row("Open", "chevron.down", "↵", after: true) { Task { await page.openByKey() } }) }
                if tab == "principles" {
                    out.append(row("Move up", "arrow.up", "⌥⌘↑") { page.move(-1) })
                    out.append(row("Move down", "arrow.down", "⌥⌘↓") { page.move(1) })
                }
                out.append(row("Delete", "trash", "⌘⌫") { page.delete(CardDetail(c)) })
            } else { section = ConfigureList.sections.first { $0.id == tab }?.title ?? "" }
            out.append(row("New \(one)", "plus", hk("newConversation"), after: true) { Task { await page.new() } })
            return out
        }
        guard screen == .chat else { return [] }
        if let s = citeStop, let tv = answerText {
            section = s.label
            if s.note { return [row("Open the note", "arrow.up.forward.app", "↵", after: true) { tv.openStop() }] }
            let inIt = scopeView?.holds(s.key) ?? true
            return [row("Look at the passage", "text.magnifyingglass", "Space", after: true) { Peek.shared.show(for: tv) },
                    row("Open the page", "doc.richtext", "↵", after: true) { tv.openStop() },
                    row("Name it in the question", "at") { self.askAboutSource() },
                    row(inIt ? "Leave it out of the scope" : "Put it back in the scope", inIt ? "minus" : "plus", "⌘⌫") { self.leaveOut() },
                    row("Show in the library", "arrow.up.forward.app", hk("showInLibrary")) { self.showSourceInLibrary() }]
        }
        if let tv = answerText {
            section = "This answer"
            var out = [row(tv.selectedRange().length > 0 ? "Comment on the selection" : "Comment on this sentence", "text.bubble", hk("comment"), after: true) { self.commentOnSelection(in: self.mainWindow) },
                       row(tv.selectedRange().length > 0 ? "Quote the selection" : "Quote this sentence", "text.quote", hk("quote")) { self.quoteHere() },
                       row("Copy the answer", "hoopoe.copy", hk("copyAnswer")) { self.copyAnswer() }]
            if !tv.stops().isEmpty { out.insert(row("Next citation", "number", "⇥", after: true) { Transcript.shared.cite(1, from: tv) }, at: 0) }
            if messages.last?.id == tv.messageID, !busy { out.append(row("Regenerate", "arrow.triangle.2.circlepath", hk("regenerate")) { self.regenerateLast() }) }
            return out
        }
        if sidebarFocused, let id = sidebarSelection, let c = conversations.first(where: { $0.id == id }) {
            section = c.title
            return [row("Rename…", "pencil", hk("rename")) { self.rename(id) },
                    row(c.pinned ? "Unpin" : "Pin", "pin", hk("pin")) { self.togglePin(id) },
                    row(c.archived ? "Unarchive" : "Archive", "archivebox", hk("archive")) { self.toggleArchive(id) },
                    row("Move to the trash", "trash", hk("trash")) { self.trash(id) }]
        }
        guard currentID != nil || composing else { return [] }
        section = "Your question"
        return [row("Set how it's answered…", "slider.horizontal.3", "/", after: true) { self.typeSlash() },
                row("Change the scope…", KindIcon.context, after: true) { self.scopeMenuOpen = true },
                row("Attach a file…", "paperclip", hk("attach"), after: true) { self.attachFiles() }]
    }

    /// "/" at the end of the question, as if typed: the list opens.
    func typeSlash() {
        if !draft.hasSuffix("/") { draft += (draft.isEmpty || draft.last?.isWhitespace == true ? "" : " ") + "/" }
        focusAsk += 1
    }

    /// The icon of an option just set from the "/" list, lit for a moment.
    func lightOption(_ option: String) {
        optionLit = option
        Task { try? await Task.sleep(for: .seconds(1.6)); if optionLit == option { optionLit = nil } }
    }

    // MARK: Configure's cards

    /// A key in Configure, when no text is being typed: ↑↓ through the cards (or, from ←, the sections), ↵ opens, ⌥⌘↑↓
    /// reorders principles, ⌘⌫ deletes, ⌘N makes a new one.
    func cardKey(_ e: NSEvent) -> Bool {
        guard case .configure = screen else { return false }
        let page = config, mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if hotkeys.matches("newConversation", e) { page.keyed = true; Task { await page.new() }; return true }
        if NSApp.keyWindow?.firstResponder is NSTextView { return false }
        switch (e.keyCode, mods) {
        case (125, []), (126, []):
            guard page.inCards else { return false }          // the sections: moveWithArrows
            page.step(e.keyCode == 125 ? 1 : -1)
        case (125, [.option, .command]), (126, [.option, .command]): page.keyed = true; page.move(e.keyCode == 125 ? 1 : -1)
        case (51, .command):
            guard let k = page.open ?? page.cursor, let c = page.cards.first(where: { $0.key == k }) else { return true }
            page.delete(CardDetail(c))
        case (123, []) where page.open == nil: page.inCards = false; page.keyed = true
        case (124, []) where page.open == nil && !page.inCards, (36, []) where page.open == nil && !page.inCards:
            page.inCards = true; page.keyed = true
            if page.cursor == nil { page.step(1) }
        case (36, []) where page.open == nil, (76, []) where page.open == nil:
            guard page.cursor != nil else { return false }
            Task { await page.openByKey() }
        default: return false
        }
        return true
    }
}

extension ConfigPage {
    static let newRow = "+"

    /// The next or previous card, then the row that makes a new one.
    func step(_ d: Int) {
        let keys = cards.map(\.key) + [Self.newRow]
        keyed = true
        guard let c = cursor, let i = keys.firstIndex(of: c) else { cursor = d > 0 ? keys.first : keys.last; return }
        cursor = keys[max(0, min(keys.count - 1, i + d))]
    }
    func openByKey() async {
        guard let k = cursor else { return }
        keyed = true
        if k == Self.newRow { await new(); return }
        if section != "principles" { fresh = k }       // the cursor goes in its name; a principle's, in what it says
        await show(k)
        keyed = true
    }
    /// A principle one place up or down.
    func move(_ d: Int) {
        guard section == "principles", let k = open ?? cursor, let i = cards.firstIndex(where: { $0.key == k }), cards.indices.contains(i + d) else { NSSound.beep(); return }
        withAnimation(Motion.snappy(0.16)) { cards.swapAt(i, i + d) }
        reranked()
    }
}

// MARK: - the keys, while ⌘ is held

extension View {
    /// This control's key over its corner while ⌘ is held; nothing moves.
    func keyHint(_ key: String?, _ at: Alignment = .topTrailing, x: CGFloat = 6, y: CGFloat = -7) -> some View {
        modifier(KeyHint(key: key, at: at, x: x, y: y))
    }
}

private struct KeyHint: ViewModifier {
    @Environment(AppModel.self) private var model
    let key: String?, at: Alignment, x: CGFloat, y: CGFloat
    func body(content: Content) -> some View {
        content.overlay(alignment: at) {
            if model.cmdHeld, let key { ShortcutBadge(text: key).offset(x: x, y: y).allowsHitTesting(false) }
        }
    }
}
