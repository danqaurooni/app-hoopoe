import AppKit
import SwiftUI

/// An answer's text, drawn by AppKit so links behave like links: the pointer becomes a hand over a citation or a
/// note, links take the citation color, and the text stays selectable. Bold, italic, code and strikethrough come
/// from the Markdown the text is written in.
struct LinkText: NSViewRepresentable {
    let text: AttributedString
    let size: CGFloat
    let design: Font.Design
    let linkColor: Color
    var question = false             // a question: italic, in the secondary color; its @ names marked
    var spacing: CGFloat = 0.2       // room between lines, as a share of the size (Settings → Appearance → Line spacing)
    var circles = false              // links in their circle's color: notes, library, web (citations as dots)
    var textColor: Color? = nil      // nil: the label color
    var index = -1                   // the message's place, so ⌃⌥↑ ⌃⌥↓ can find it
    var maxWidth: CGFloat? = nil     // never wider than this
    var hugs = false                 // as wide as its longest line (a question's bubble), not the whole width
    var family: String? = nil        // a named font (PostScript name) in place of the system font in `design`
    var messageID: String? = nil     // an answer's id: its text can be commented on (questions can't)
    var highlights: [Highlight] = [] // passages with comments, marked
    var onHighlight: (String) -> Void = { _ in }   // a click in a marked passage: its comment comes to the front
    var onMarks: (([Int: CGFloat]) -> Void)? = nil  // where each citation number first is (its line's top), for the sidenotes
    var anchors: [String: NSRange] = [:]            // the comments' passages …
    var onAnchors: (([String: CGFloat]) -> Void)? = nil   // … and where each starts (its line's top), for the margin
    let onLink: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        let tv = TranscriptTextView()
        tv.textContainer?.replaceLayoutManager(PencilLayout())   // no tint for a selection, the text's window in front or not
        // Not editable, so there is no caret (0.44.13): the keyboard's place in an answer is a word, underlined
        // (TranscriptTextView's word cursor). Selectable, by the mouse and by ⇧ and the arrows.
        tv.isEditable = false
        tv.selectedTextAttributes = [.backgroundColor: NSColor.clear]   // a selection is a pencil line under it, not a tint
        tv.isSelectable = true
        tv.allowsUndo = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.unregisterDraggedTypes()
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.delegate = context.coordinator
        return tv
    }

    func updateNSView(_ tv: NSTextView, context: Context) {
        context.coordinator.onLink = onLink
        context.coordinator.onHighlight = onHighlight
        context.coordinator.highlights = highlights
        Transcript.shared.register(tv, at: index)
        (tv as? TranscriptTextView)?.messageID = messageID
        (tv as? TranscriptTextView)?.onMarks = onMarks
        (tv as? TranscriptTextView)?.onAnchors = onAnchors
        (tv as? TranscriptTextView)?.anchors = anchors
        // With circles, each link carries its own color (see build); otherwise all take the citation color.
        tv.linkTextAttributes = circles ? [.cursor: NSCursor.pointingHand] : [.foregroundColor: NSColor(linkColor), .cursor: NSCursor.pointingHand]
        let built = build()
        if tv.textStorage?.isEqual(to: built) != true {
            tv.textStorage?.setAttributedString(built)
            DispatchQueue.main.async { (tv as? TranscriptTextView)?.refreshTips() }
        }
        mark(highlights, in: tv)
        let hs = highlights
        (tv as? TranscriptTextView)?.remark = { [weak tv] in if let tv { mark(hs, in: tv) } }
    }

    /// The commented passages, tinted (darker for the comment in front). Drawn over the text, not part of it, so
    /// copying and the text itself are unchanged.
    private func mark(_ hs: [Highlight], in tv: NSTextView) {
        guard let lm = tv.layoutManager else { return }
        let all = NSRange(location: 0, length: (tv.string as NSString).length)
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
        let tint = NSColor.systemYellow
        for h in hs {
            let r = NSIntersectionRange(h.range, all)
            guard r.length > 0 else { continue }
            lm.addTemporaryAttribute(.backgroundColor, value: tint.withAlphaComponent(h.focused ? 0.55 : 0.28), forCharacterRange: r)
        }
        Transcript.shared.markFound(in: tv, at: index)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: NSTextView, context: Context) -> CGSize? {
        var width = max(50, proposal.width ?? 600)
        if let m = maxWidth { width = min(width, m) }
        if hugs {
            // A question's bubble: as wide as its longest line. Measured on the text itself (the text view's own
            // layout reports the whole width it was given). +2 so the narrower box doesn't wrap the last word again.
            let r = (tv.textStorage ?? build()).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                                            options: [.usesLineFragmentOrigin, .usesFontLeading])
            return CGSize(width: min(width, ceil(r.width) + 2), height: ceil(r.height))
        }
        // Measured on a copy of the text, never on the view's own layout: SwiftUI asks for several widths before it
        // settles on one, and narrowing the view's container for a trial width left the text wrapped at that width
        // (and overlapping what follows) when the view itself ended up wider.
        return CGSize(width: width, height: Self.height(of: tv.textStorage ?? build(), width: width))
    }

    static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        let storage = NSTextStorage(attributedString: text)
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height)
    }

    private func build() -> NSAttributedString {
        let systemDesign: NSFontDescriptor.SystemDesign = switch design {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
        let base = NSFont.systemFont(ofSize: size)
        var font = family.flatMap { ConversationFont.nsFont(named: $0, size: size) }
            ?? base.fontDescriptor.withDesign(systemDesign).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        if question { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        let para = NSMutableParagraphStyle()
        para.lineSpacing = (size * spacing).rounded()
        para.paragraphSpacing = (size * spacing * 0.6).rounded()
        let out = NSMutableAttributedString()
        for run in text.runs {
            var f = font
            if let i = run.inlinePresentationIntent {
                if i.contains(.stronglyEmphasized) { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
                if i.contains(.emphasized) { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
                if i.contains(.code) { f = NSFont.monospacedSystemFont(ofSize: size * 0.92, weight: .regular) }
            }
            var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: textColor.map { NSColor($0) } ?? (question ? NSColor.secondaryLabelColor : NSColor.labelColor), .paragraphStyle: para]
            if let i = run.inlinePresentationIntent, i.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attrs[.link] = link
                if circles {
                    attrs[.foregroundColor] = Circles.color(of: link)
                    let q = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
                    if let t = q.first(where: { $0.name == "t" })?.value {   // a citation's number: its source on hover
                        attrs[.toolTip] = t
                        // On the line, not raised: an old-style figure of the text's own font, in its source's color
                        // (lighter when only the record was seen), a hair apart from the word before it.
                        attrs[.font] = Self.oldStyle(f)
                        if q.contains(where: { $0.name == "r" && $0.value == "0" }) {
                            attrs[.foregroundColor] = Circles.color(of: link).withAlphaComponent(0.55)
                        }
                        if out.length > 0 { out.addAttribute(.kern, value: size * 0.14, range: NSRange(location: out.length - 1, length: 1)) }
                    }
                }
            }
            out.append(NSAttributedString(string: String(text[run.range].characters), attributes: attrs))
        }
        // A question's items named with @ ("@Winner 1993"), in the accent.
        if question, let rx = try? NSRegularExpression(pattern: #"@\p{Lu}[^\n@]{0,80}?(?:\b\d{4}[a-z]?|n\.d\.)(?:\s\[[A-Z0-9]{8}\])?"#) {
            let accent = NSColor(linkColor)
            for m in rx.matches(in: out.string, range: NSRange(location: 0, length: out.length)) {
                out.addAttribute(.foregroundColor, value: accent, range: m.range)   // its color alone: a tint filled the line's spacing too
            }
            // Another conversation's title, likewise.
            let all = out.string as NSString
            if all.contains("@") {
                let titles = MainActor.assumeIsolated { AppModel.live?.conversations.map { "@" + $0.title.prefix(60) } ?? [] }
                for t in titles where t.count > 1 {
                    let r = all.range(of: t)
                    if r.location != NSNotFound { out.addAttribute(.foregroundColor, value: accent, range: r) }
                }
            }
        }
        return out
    }

    /// The font with old-style (lowercase) figures, where it has them (New York does).
    static func oldStyle(_ f: NSFont) -> NSFont {
        let d = f.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: 21,       // number case
                                                                       NSFontDescriptor.FeatureKey.selectorIdentifier: 0]]]) // lowercase numbers
        return NSFont(descriptor: d, size: f.pointSize) ?? f
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var onLink: (URL) -> Void = { _ in }
        var onHighlight: (String) -> Void = { _ in }
        var highlights: [Highlight] = []
        private var pending: DispatchWorkItem?

        /// A selection that stays put for a moment gets the pop-up; an empty one closes it. A click (no selection)
        /// in a commented passage brings its comment to the front.
        func textViewDidChangeSelection(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            pending?.cancel()
            let r = tv.selectedRange()
            if r.length == 0 {
                SelectionMenu.shared.close()
                if let h = highlights.first(where: { $0.id != "draft" && NSLocationInRange(r.location, $0.range) }) { onHighlight(h.id) }
                return
            }
            let work = DispatchWorkItem { [weak tv] in
                guard let tv, tv.selectedRange() == r, r.length > 0 else { return }
                SelectionMenu.shared.show(for: tv)
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL { onLink(url); return true }
            if let s = link as? String, let url = URL(string: s) { onLink(url); return true }
            return false
        }
    }
}

/// The answers' and questions' text views, by their place in the conversation, so ⌃⌥↑ ⌃⌥↓ can move between them.
@MainActor final class Transcript {
    static let shared = Transcript()
    private var views: [Int: WeakView] = [:]
    private struct WeakView { weak var view: NSTextView? }
    private var last: (index: Int, range: NSRange)?   // where the keyboard was in the conversation
    func register(_ tv: NSTextView, at i: Int) { if i >= 0 { views[i] = WeakView(view: tv) } }
    /// Where a passage of message `i` starts, down from the top of its text (for the margin's cards); nil before the
    /// text has been laid out.
    func top(of range: NSRange, at i: Int) -> CGFloat? {
        guard let tv = views[i]?.view, let lm = tv.layoutManager, let tc = tv.textContainer else { return nil }
        let len = (tv.string as NSString).length
        guard len > 0 else { return nil }
        let r = NSRange(location: min(range.location, len - 1), length: max(1, min(range.length, len - min(range.location, len - 1))))
        let g = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
        return lm.boundingRect(forGlyphRange: g, in: tc).minY + tv.textContainerInset.height
    }
    /// The text view of message `i`, to scroll a comment's passage into view.
    func view(at i: Int) -> NSTextView? { views[i]?.view }
    /// Remembered as the keyboard leaves a message, so coming back puts the cursor where it was.
    func remember(_ tv: NSTextView) {
        if let i = views.first(where: { $0.value.view === tv })?.key { last = (i, tv.selectedRange()) }
    }
    func forget() { last = nil; home = nil }
    /// The word Tab was pressed on, before the citations: Esc goes back to it.
    var home: (index: Int, word: NSRange?)?
    /// One selection in the conversation: a new one in `tv` ends any left in another message or question.
    func only(_ tv: NSTextView) {
        for w in views.values {
            if let v = w.view, v !== tv, v.window === tv.window, v.selectedRange().length > 0 {
                v.setSelectedRange(NSRange(location: v.selectedRange().location, length: 0))
            }
        }
    }

    // ⌘F (0.42.1): what was found, by message, and the hit in front; drawn over the text like the comments' tints.
    private var found: [Int: [NSRange]] = [:]
    private var current: (index: Int, range: NSRange)?
    /// Every place `term` is (any case, any accents) in the conversation's text, in order; marked. "" clears.
    func find(_ term: String, count: Int, in window: NSWindow?) -> [(Int, NSRange)] {
        var hits: [(Int, NSRange)] = []
        if !term.isEmpty {
            for i in 0..<count {
                guard let tv = views[i]?.view, tv.window == window else { continue }
                let s = tv.string as NSString
                var from = 0
                while from < s.length {
                    let f = s.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: s.length - from))
                    if f.location == NSNotFound { break }
                    hits.append((i, f)); from = f.location + max(f.length, 1)
                }
            }
        }
        found = Dictionary(grouping: hits, by: \.0).mapValues { $0.map(\.1) }
        repaint()
        return hits
    }
    /// The hit in front: marked more strongly, and scrolled into view.
    func show(_ hit: (Int, NSRange)?) {
        current = hit.map { (index: $0.0, range: $0.1) }
        repaint()
        if let h = current, let tv = views[h.index]?.view {
            tv.scrollRangeToVisible(h.range)
            // A little room above and below it, not flush with the edge.
            if let lm = tv.layoutManager, let tc = tv.textContainer {
                let g = lm.glyphRange(forCharacterRange: h.range, actualCharacterRange: nil)
                tv.scrollToVisible(lm.boundingRect(forGlyphRange: g, in: tc).insetBy(dx: 0, dy: -80))
            }
        }
    }
    func markFound(in tv: NSTextView, at i: Int) {
        guard let lm = tv.layoutManager, let rs = found[i] else { return }
        let len = (tv.string as NSString).length
        for r in rs where NSMaxRange(r) <= len {
            let front = current?.index == i && current?.range == r
            lm.addTemporaryAttribute(.backgroundColor, value: front ? NSColor.findHighlightColor : NSColor.systemOrange.withAlphaComponent(0.25), forCharacterRange: r)
        }
    }
    private func repaint() { for w in views.values { (w.view as? TranscriptTextView)?.remark?() } }

    /// Back into the conversation: where you were, or the end of the last message.
    func enter(_ window: NSWindow?) -> Bool {
        if let l = last, let tv = views[l.index]?.view as? TranscriptTextView, tv.messageID != nil, tv.window == window {
            window?.makeFirstResponder(tv)
            let len = (tv.string as NSString).length
            let r = NSRange(location: min(l.range.location, len), length: min(l.range.length, max(0, len - min(l.range.location, len))))
            tv.setSelectedRange(r)
            tv.scrollRangeToVisible(r)
            return true
        }
        return move(-1, in: window)
    }

    /// The message to move to from the one with the keyboard (or from the question box: the last one). Answers only:
    /// the keyboard passes over the questions.
    func move(_ d: Int, in window: NSWindow?) -> Bool {
        let live = answers(in: window)
        guard !live.isEmpty else { return false }
        let current = live.first { views[$0]?.view === window?.firstResponder }
        let target: Int?
        if let c = current, let i = live.firstIndex(of: c) {
            let j = i + d
            target = live.indices.contains(j) ? live[j] : nil
        } else {
            target = d < 0 ? live.last : nil
        }
        guard let t = target, let tv = views[t]?.view as? TranscriptTextView else { return false }
        window?.makeFirstResponder(tv)
        // The word cursor goes to the last word of an earlier answer, the first of a later one.
        tv.place(atEnd: d < 0)
        return true
    }

    /// The answers' text views in this window, in the conversation's order (their places).
    func answers(in window: NSWindow?) -> [Int] {
        views.filter { ($0.value.view as? TranscriptTextView)?.messageID != nil && $0.value.view?.window != nil && $0.value.view?.window == window }
            .keys.sorted()
    }
    func place(of tv: NSTextView) -> Int? { views.first { $0.value.view === tv }?.key }

    /// The next or previous answer from this one, with the keyboard put on its first or last word. False at the ends.
    func step(from tv: TranscriptTextView, _ d: Int, lineX: CGFloat? = nil) -> Bool {
        let live = answers(in: tv.window)
        guard let c = place(of: tv), let i = live.firstIndex(of: c), live.indices.contains(i + d),
              let next = views[live[i + d]]?.view as? TranscriptTextView else { return false }
        tv.window?.makeFirstResponder(next)
        next.place(atEnd: d < 0, lineX: lineX)
        return true
    }

    // Type to find (0.44.13): letters typed in an answer look for those words, in the answers, from where the keyboard
    // is; the words found become the word cursor. Tab goes to the next place; ⌫ takes a letter back; Esc ends it.
    private(set) var query = ""
    private var origin: (index: Int, location: Int)?
    func typed(_ s: String, in tv: TranscriptTextView) {
        if query.isEmpty, let i = place(of: tv) { origin = (i, tv.word?.location ?? 0) }
        query += s
        seek(next: false)
    }
    func backspace(in tv: TranscriptTextView) {
        guard !query.isEmpty else { return }
        query.removeLast()
        if query.isEmpty { endQuery(); return }
        seek(next: false)
    }
    func nextFound() { if !query.isEmpty { seek(next: true) } }
    func endQuery() { query = ""; origin = nil; SelectionMenu.shared.model?.keyFind = "" }

    private func seek(next: Bool) {
        SelectionMenu.shared.model?.keyFind = query
        guard let o = origin, let win = (views[o.index]?.view)?.window else { return }
        let live = answers(in: win)
        guard !live.isEmpty else { return }
        // From the origin (or, for Tab, just after the words in front), through the answers, round to the start.
        var startIndex = o.index, startLoc = o.location
        if next, let fr = win.firstResponder as? TranscriptTextView, let i = place(of: fr), let w = fr.word {
            startIndex = i; startLoc = NSMaxRange(w)
        }
        let first = live.firstIndex(of: startIndex) ?? 0
        let order = Array(live[first...]) + Array(live[..<first]) + [live[first]]
        for (k, i) in order.enumerated() {
            guard let tv = views[i]?.view as? TranscriptTextView else { continue }
            let s = tv.string as NSString
            let from = k == 0 ? min(startLoc, s.length) : 0
            let to = k == order.count - 1 ? min(startLoc, s.length) : s.length
            guard to > from || (k == 0 && k != order.count - 1) else { continue }
            let r = s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: max(0, (k == 0 ? s.length : to) - from)))
            if r.location != NSNotFound {
                if win.firstResponder !== tv { win.makeFirstResponder(tv) }
                tv.showFound(r)
                return
            }
        }
        NSSound.beep()   // nowhere in the answers
    }
}

/// The conversation's layout: as AppKit's, except that a selection is never tinted (its pencil line is drawn by
/// TranscriptTextView), not even the grey AppKit gives a selection once the keyboard has gone elsewhere (after Quote,
/// say). Comments' and found words' tints, which are other colors, are drawn as before.
final class PencilLayout: NSLayoutManager {
    override func fillBackgroundRectArray(_ rects: UnsafePointer<NSRect>, count: Int, forCharacterRange range: NSRange, color: NSColor) {
        let selection = color == .selectedTextBackgroundColor || color == .unemphasizedSelectedTextBackgroundColor
            || (color.type == .catalog && color.colorNameComponent.hasSuffix("electedTextBackgroundColor"))
        if selection || (color.type == .componentBased && color.alphaComponent == 0) || Self.isSelectionGrey(color) { return }
        // A tint covers the words, not the room between the lines, which AppKit counts to the line above it (0.44.75).
        let style = range.location < (textStorage?.length ?? 0) ? textStorage?.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle : nil
        let room = style?.lineSpacing ?? 0
        let fitted = (0..<count).map { i -> NSRect in var r = rects[i]; if r.height > room + 8 { r.size.height -= room }; return r }
        fitted.withUnsafeBufferPointer { if let p = $0.baseAddress { super.fillBackgroundRectArray(p, count: count, forCharacterRange: range, color: color) } }
    }
    /// The grey of a selection left without the keyboard, when it comes as plain numbers instead of by its name.
    private static func isSelectionGrey(_ c: NSColor) -> Bool {
        guard let a = c.usingColorSpace(.sRGB), let b = NSColor.unemphasizedSelectedTextBackgroundColor.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.02 && abs(a.greenComponent - b.greenComponent) < 0.02
            && abs(a.blueComponent - b.blueComponent) < 0.02 && abs(a.alphaComponent - b.alphaComponent) < 0.02
    }
}

/// A transcript text view: selectable, never changed (typing, pasting, cutting and dropping are refused), with no
/// caret. In an answer the keyboard is on a word, underlined in the accent (0.44.13): ← → a word, ↑ ↓ a line, past
/// either end into the next answer (questions are passed over); with ⇧ they select. Letters typed look for those words
/// (Transcript's type to find).
final class TranscriptTextView: NSTextView, NSViewToolTipOwner {
    var messageID: String?   // set on an answer's text: it takes comments
    var remark: (() -> Void)?   // draws its tints again (comments, then what ⌘F found)
    private var tips: [NSView.ToolTipTag: String] = [:]

    /// A citation dot's source on hover: a tooltip over each run that carries one. (NSTextView doesn't show the text's
    /// tooltip attribute itself in a view like this one, so the places are laid out by hand, again when the text or
    /// its width changes.)
    var onAnchors: (([String: CGFloat]) -> Void)?
    var anchors: [String: NSRange] = [:] { didSet { if anchors != oldValue { DispatchQueue.main.async { [weak self] in self?.refreshTips() } } } }
    private var anchored: [String: CGFloat] = [:]
    var onMarks: (([Int: CGFloat]) -> Void)?
    private var marks: [Int: CGFloat] = [:]
    /// Each citation number's link with room around it: a number is one small figure, so a click a little beside it
    /// counts (6 points either side, 4 above and below).
    private var pads: [(rect: NSRect, url: URL, at: Int)] = []

    func refreshTips() {
        removeAllToolTips(); tips = [:]
        guard let ts = textStorage, let lm = layoutManager, let tc = textContainer, ts.length > 0 else { return }
        lm.ensureLayout(for: tc)
        let o = textContainerOrigin
        pads = []
        ts.enumerateAttribute(.link, in: NSRange(location: 0, length: ts.length)) { v, range, _ in
            guard let url = v as? URL, URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "n" }) == true else { return }
            let g = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let r = lm.boundingRect(forGlyphRange: g, in: tc).offsetBy(dx: o.x, dy: o.y).insetBy(dx: -6, dy: -4)
            pads.append((r, url, range.location))
        }
        window?.invalidateCursorRects(for: self)
        // Where each citation number first is: the top of its line, for its sidenote to sit level with it.
        if let onMarks {
            var found: [Int: CGFloat] = [:]
            ts.enumerateAttribute(.link, in: NSRange(location: 0, length: ts.length)) { v, range, _ in
                guard let url = v as? URL, let n = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first(where: { $0.name == "n" })?.value.flatMap(Int.init), found[n] == nil else { return }
                let g = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                found[n] = lm.lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil).minY + o.y
            }
            if found != marks { marks = found; onMarks(found) }
        }
        if let onAnchors {
            var found: [String: CGFloat] = [:]
            for (id, r) in anchors where r.location < ts.length {
                found[id] = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: r.location), effectiveRange: nil).minY + o.y
            }
            if found != anchored { anchored = found; onAnchors(found) }
        }
        ts.enumerateAttribute(.toolTip, in: NSRange(location: 0, length: ts.length)) { v, range, _ in
            guard let t = v as? String else { return }
            let g = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            lm.enumerateEnclosingRects(forGlyphRange: g, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc) { r, _ in
                let tag = self.addToolTip(r.offsetBy(dx: o.x, dy: o.y).insetBy(dx: -3, dy: -2), owner: self, userData: nil)
                self.tips[tag] = t
            }
        }
    }
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        tips[tag] ?? ""
    }
    // MARK: the word cursor

    /// Where the keyboard is: a word (or the words found), underlined while this view has the keyboard.
    var word: NSRange? { didSet { drawWord() } }
    private var anchor: NSRange?   // where a ⇧-selection began

    /// The citation the keyboard is on (Keyboard.swift): shaded, instead of a word's line.
    var stop: NSRange? { didSet { needsDisplay = true } }
    func word(at i: Int) -> NSRange? { wordRange(at: i) ?? wordRange(at: i, forward: false) }

    private var hasKeyboard: Bool { window?.firstResponder === self }

    private func drawWord() { needsDisplay = true }

    /// The pencil line (underline.html's Pencil, 0.44.13): under what is selected, or, with nothing selected, under the
    /// word the keyboard is on (while this text has the keyboard). One line per line of text, from the first word's
    /// start to the last's end, over the gaps; drawn by hand: it wavers a little and thins at its ends. Each stretch
    /// keeps its own wobble as it grows (its noise is seeded by where it is), so a longer selection only lengthens it.
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        let sel = selectedRange()
        if let s = stop, hasKeyboard, let lm = layoutManager, let tc = textContainer, NSMaxRange(s) <= (string as NSString).length {
            let o = textContainerOrigin, color = SelectionMenu.shared.model.map { NSColor($0.accent) } ?? .controlAccentColor
            lm.enumerateEnclosingRects(forGlyphRange: lm.glyphRange(forCharacterRange: s, actualCharacterRange: nil),
                                       withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc) { r, _ in
                let room = (self.textStorage?.attribute(.paragraphStyle, at: s.location, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
                var box = r.offsetBy(dx: o.x, dy: o.y)
                if box.height > room + 8 { box.size.height -= room }
                let p = NSBezierPath(roundedRect: box.insetBy(dx: -3.5, dy: 0.5), xRadius: 4, yRadius: 4)
                color.withAlphaComponent(0.2).setFill(); p.fill()
                color.setStroke(); p.lineWidth = 1.5; p.stroke()
            }
            return
        }
        let r: NSRange? = sel.length > 0 ? sel : (hasKeyboard ? word : nil)
        guard let r, r.length > 0, let lm = layoutManager, let tc = textContainer, NSMaxRange(r) <= (string as NSString).length else { return }
        let o = textContainerOrigin
        let accent = SelectionMenu.shared.model.map { NSColor($0.accent) } ?? .controlAccentColor
        accent.withAlphaComponent(0.9).setFill()
        let g = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
        let text = string as NSString
        var k = 0
        // Line by line (AppKit's enclosing rects run a selection's first line to the margin and join its middle lines
        // into one block): on each, from the first word taken to the last, the spaces and line end after it left out.
        lm.enumerateLineFragments(forGlyphRange: g) { line, _, _, lineGlyphs, _ in
            let part = NSIntersectionRange(lineGlyphs, g)
            guard part.length > 0 else { return }
            var chars = lm.characterRange(forGlyphRange: part, actualGlyphRange: nil)
            while chars.length > 0, let u = UnicodeScalar(text.character(at: NSMaxRange(chars) - 1)),
                  CharacterSet.whitespacesAndNewlines.contains(u) { chars.length -= 1 }
            guard chars.length > 0 else { return }
            let gl = lm.glyphRange(forCharacterRange: chars, actualCharacterRange: nil)
            let box = lm.boundingRect(forGlyphRange: gl, in: tc)
            let y = line.minY + lm.location(forGlyphAt: gl.location).y + 2.5 + o.y
            Self.pencil(from: box.minX + o.x - 1.5, to: box.maxX + o.x + 1.5, y: y, seed: Double(r.location * 31 + k * 97) + y.rounded()).fill()
            k += 1
        }
    }

    /// A pencil stroke as a filled shape: points every 6 along it, each a little off the line, the stroke 1.7 wide at
    /// its start and 1.3 at its end, tapering at both tips, its edges a little uneven.
    static func pencil(from x0: CGFloat, to x1: CGFloat, y: CGFloat, seed: Double) -> NSBezierPath {
        func rnd(_ s: Double) -> CGFloat { let x = sin(s * 12.9898) * 43758.5453; return CGFloat(x - floor(x)) }
        var xs: [CGFloat] = Array(stride(from: x0, through: x1, by: 6))
        if (xs.last ?? x0) < x1 - 0.5 { xs.append(x1) }
        if xs.count < 2 { xs = [x0, x1] }
        let n = xs.count
        var top: [NSPoint] = [], bottom: [NSPoint] = []
        for (i, x) in xs.enumerated() {
            let t = CGFloat(i) / CGFloat(n - 1)
            let mid = y + (rnd(seed + Double(x.rounded())) - 0.5) * 1.1
            let taper = min(1, t * 6, (1 - t) * 6 + 0.15)
            let w = (1.7 + (1.3 - 1.7) * t) * (0.55 + 0.45 * taper) + (rnd(Double(x) * 3.1) - 0.5) * 0.35
            top.append(NSPoint(x: x, y: mid - w / 2)); bottom.append(NSPoint(x: x, y: mid + w / 2))
        }
        let p = NSBezierPath()
        p.move(to: top[0]); top.dropFirst().forEach { p.line(to: $0) }
        bottom.reversed().forEach { p.line(to: $0) }
        p.close()
        return p
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        needsDisplay = true   // the line follows the selection as it is made
        if ranges.contains(where: { $0.rangeValue.length > 0 }) { Transcript.shared.only(self) }
    }

    /// The word at or after `i` (letters or figures; punctuation and spaces are passed over), or before it.
    private func wordRange(at i: Int, forward: Bool = true) -> NSRange? {
        guard let ts = textStorage, ts.length > 0 else { return nil }
        let s = ts.string as NSString
        let wordy = CharacterSet.alphanumerics
        var j = max(0, min(i, s.length - 1))
        while j >= 0, j < s.length, let u = UnicodeScalar(s.character(at: j)), !wordy.contains(u) { j += forward ? 1 : -1 }
        guard j >= 0, j < s.length else { return nil }
        return ts.doubleClick(at: j)
    }
    /// The keyboard to the first or last word (or, from a line above or below, the word nearest `lineX` on its
    /// first or last line).
    func place(atEnd: Bool, lineX: CGFloat? = nil) {
        anchor = nil
        let len = (string as NSString).length
        if let x = lineX, let lm = layoutManager, let tc = textContainer, len > 0 {
            let used = lm.usedRect(for: tc)
            let y = atEnd ? used.maxY - 4 : used.minY + 4
            let i = lm.characterIndex(for: NSPoint(x: x, y: y), in: tc, fractionOfDistanceBetweenInsertionPoints: nil)
            word = wordRange(at: i) ?? wordRange(at: i, forward: false)
        } else {
            word = atEnd ? wordRange(at: len - 1, forward: false) : wordRange(at: 0)
        }
        setSelectedRange(NSRange(location: word?.location ?? 0, length: 0))
        if let w = word { scrollRangeToVisible(w) }
    }
    /// Words found by typing: the cursor on the whole words they are in.
    func showFound(_ r: NSRange) {
        anchor = nil
        let a = wordRange(at: r.location) ?? r, b = wordRange(at: max(r.location, NSMaxRange(r) - 1), forward: false) ?? r
        word = NSUnionRange(a, b)
        if selectedRange().length > 0 { setSelectedRange(NSRange(location: r.location, length: 0)) }
        scrollRangeToVisible(word!)
        if let lm = layoutManager, let tc = textContainer {
            let g = lm.glyphRange(forCharacterRange: word!, actualCharacterRange: nil)
            scrollToVisible(lm.boundingRect(forGlyphRange: g, in: tc).insetBy(dx: 0, dy: -80))
        }
    }

    /// The pop-up over a selection takes Tab, the arrows, Return and Esc while it's open. Then: in an answer, the word
    /// cursor and type to find.
    override func keyDown(with event: NSEvent) {
        if MainActor.assumeIsolated({ SelectionMenu.shared.handle(event) }) { return }
        guard messageID != nil else { super.keyDown(with: event); return }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let shift = mods == .shift, plain = mods.isEmpty
        let t = MainActor.assumeIsolated { Transcript.shared }
        if stop != nil, MainActor.assumeIsolated({ stopKey(event) }) { return }
        switch event.keyCode {
        case 48 where (plain || shift) && t.query.isEmpty:   // Tab, ⇧Tab: the next or previous citation
            MainActor.assumeIsolated { t.cite(shift ? -1 : 1, from: self) }
            return
        case 123, 124, 125, 126 where [[], [.option], [.command]].contains(mods.subtracting(.shift)):   // ← → ↓ ↑
            MainActor.assumeIsolated { t.endQuery() }
            let unit: Unit = mods.contains(.option) ? .sentence : mods.contains(.command) ? .edge : .word
            moveWord(event.keyCode, select: mods.contains(.shift), unit: unit)
            return
        case 48 where plain && !t.query.isEmpty:        // Tab: the next place the words are
            MainActor.assumeIsolated { t.nextFound() }
            return
        case 51 where plain && !t.query.isEmpty:        // ⌫: a letter back
            MainActor.assumeIsolated { t.backspace(in: self) }
            return
        case 53 where !t.query.isEmpty:                 // Esc: the finding ends; the cursor stays where it is
            MainActor.assumeIsolated { t.endQuery() }
            return
        default: break
        }
        // Letters, figures and spaces (and ⇧ for capitals): looked for.
        if plain || shift, let c = event.characters, !c.isEmpty, c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }),
           !(c == " " && t.query.isEmpty) {
            MainActor.assumeIsolated { t.typed(c, in: self) }
            return
        }
        super.keyDown(with: event)
    }

    /// How far an arrow goes: a word (no modifier); with ⌥ a sentence (← →) or a paragraph (↑ ↓); with ⌘ the line's
    /// first or last word (← →) or the answer's (↑ ↓). ⇧ with any of them takes the words passed.
    enum Unit { case word, sentence, edge }

    /// The sentences or paragraphs of the text, in order.
    func pieces(_ by: NSString.EnumerationOptions) -> [NSRange] {
        let s = string as NSString
        var out: [NSRange] = []
        s.enumerateSubstrings(in: NSRange(location: 0, length: s.length), options: [by, .substringNotRequired]) { _, r, _, _ in out.append(r) }
        return out
    }

    /// Where ⌥ or ⌘ and an arrow go from word `w`. Taking (⇧): to the end (or start) of the sentence or paragraph it is
    /// in, then of the next; moving: to the first word of the next (or this, then the previous) one.
    private func far(_ key: UInt16, from w: NSRange, unit: Unit, select: Bool) -> NSRange? {
        let len = (string as NSString).length
        let forward = key == 124 || key == 125
        if unit == .edge {
            if key == 126 { return wordRange(at: 0) }
            if key == 125 { return wordRange(at: len - 1, forward: false) }
            guard let lm = layoutManager else { return nil }
            var line = NSRange()
            _ = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: w.location), effectiveRange: &line)
            let chars = lm.characterRange(forGlyphRange: line, actualGlyphRange: nil)
            let n = forward ? wordRange(at: NSMaxRange(chars) - 1, forward: false) : wordRange(at: chars.location)
            return n == w ? nil : n
        }
        let ps = pieces(key == 123 || key == 124 ? .bySentences : .byParagraphs)
        guard let i = ps.firstIndex(where: { NSLocationInRange(w.location, $0) }) ?? (ps.isEmpty ? nil : 0) else { return nil }
        let lastOf = { (r: NSRange) in self.wordRange(at: NSMaxRange(r) - 1, forward: false) }
        let firstOf = { (r: NSRange) in self.wordRange(at: r.location) }
        if forward {
            if select {
                if let e = lastOf(ps[i]), NSMaxRange(e) > NSMaxRange(w) { return e }
                return i + 1 < ps.count ? lastOf(ps[i + 1]) : nil
            }
            return i + 1 < ps.count ? firstOf(ps[i + 1]) : nil
        }
        if let f = firstOf(ps[i]), f.location < w.location { return f }
        return i > 0 ? firstOf(ps[i - 1]) : nil
    }

    private func moveWord(_ key: UInt16, select: Bool, unit: Unit = .word) {
        let len = (string as NSString).length
        guard len > 0 else { return }
        let w = word ?? wordRange(at: selectedRange().location) ?? NSRange(location: 0, length: 0)
        if select, anchor == nil { anchor = selectedRange().length > 0 ? selectedRange() : w }
        if !select { anchor = nil }
        if unit != .word {
            guard let n = far(key, from: w, unit: unit, select: select) else {
                // ⌥ past the last sentence or paragraph: into the next answer (not while taking words).
                if !select, unit == .sentence, MainActor.assumeIsolated({ Transcript.shared.step(from: self, key == 123 || key == 126 ? -1 : 1) }) { return }
                NSSound.beep(); return
            }
            word = n
            if let a = anchor { setSelectedRange(NSUnionRange(a, n)) }
            else if selectedRange().length > 0 { setSelectedRange(NSRange(location: n.location, length: 0)) }
            scrollRangeToVisible(n)
            return
        }
        var next: NSRange?
        switch key {
        case 124: next = NSMaxRange(w) < len ? wordRange(at: NSMaxRange(w)) : nil
        case 123: next = w.location > 0 ? wordRange(at: w.location - 1, forward: false) : nil
        default:   // a line up or down, at the same place along it
            guard let lm = layoutManager, let tc = textContainer else { return }
            let g = lm.glyphRange(forCharacterRange: w, actualCharacterRange: nil)
            let box = lm.boundingRect(forGlyphRange: g, in: tc), line = lm.lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil)
            let y = key == 126 ? line.minY - 2 : line.maxY + 2
            if y >= 0, y <= lm.usedRect(for: tc).maxY {
                let i = lm.characterIndex(for: NSPoint(x: box.midX, y: y), in: tc, fractionOfDistanceBetweenInsertionPoints: nil)
                next = wordRange(at: i) ?? wordRange(at: i, forward: false)
                if let n = next, n == w { next = nil }
            }
            if next == nil, !select {
                if MainActor.assumeIsolated({ Transcript.shared.step(from: self, key == 126 ? -1 : 1, lineX: box.midX) }) { return }
                NSSound.beep(); return
            }
        }
        guard let n = next else {
            // Past the first or last word: into the answer before or after (a selection stays within its answer).
            if !select, MainActor.assumeIsolated({ Transcript.shared.step(from: self, key == 123 || key == 126 ? -1 : 1) }) { return }
            NSSound.beep(); return
        }
        word = n
        if let a = anchor { setSelectedRange(NSUnionRange(a, n)) }
        else if selectedRange().length > 0 { setSelectedRange(NSRange(location: n.location, length: 0)) }
        scrollRangeToVisible(n)
    }
    /// A click in the conversation takes the comment column out of focus (its Show Resolved goes), as in Google Docs.
    override func mouseDown(with event: NSEvent) {
        NotificationCenter.default.post(name: .transcriptClicked, object: self)
        MainActor.assumeIsolated { leaveStop() }
        // A click near a citation number (not on other words' letters, and not a drag to select) opens it.
        let p = convert(event.locationInWindow, from: nil)
        if event.clickCount == 1, let pad = pads.first(where: { $0.rect.contains(p) }) {
            let i = characterIndexForInsertion(at: p)
            let onOtherLink = i < (textStorage?.length ?? 0) && textStorage?.attribute(.link, at: i, effectiveRange: nil) != nil
                && (textStorage?.attribute(.link, at: i, effectiveRange: nil) as? URL) != pad.url
            if !onOtherLink, let d = delegate, d.textView?(self, clickedOnLink: pad.url, at: pad.at) == true { return }
        }
        MainActor.assumeIsolated { Transcript.shared.endQuery() }
        super.mouseDown(with: event)
        // A click puts the keyboard on the word clicked (a drag leaves the selection it made).
        if messageID != nil, selectedRange().length == 0 { anchor = nil; word = wordRange(at: selectedRange().location) }
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        for p in pads { addCursorRect(p.rect, cursor: .pointingHand) }
    }
    /// The text wraps at the view's own width, whatever width it was last measured at.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let c = textContainer, c.containerSize.width != newSize.width { c.containerSize = NSSize(width: newSize.width, height: .greatestFiniteMagnitude) }
        DispatchQueue.main.async { [weak self] in self?.refreshTips() }
    }
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool { false }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [] }
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if let a = item.action, [#selector(cut(_:)), #selector(paste(_:)), #selector(delete(_:)), #selector(pasteAsPlainText(_:))].contains(a) { return false }
        return super.validateUserInterfaceItem(item)
    }
    // Return and Tab would otherwise try to insert; leave them to the window.
    override func insertNewline(_ sender: Any?) {}
    override func insertTab(_ sender: Any?) { window?.selectNextKeyView(self) }
    override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(self) }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if messageID != nil, word == nil { word = wordRange(at: selectedRange().location) }
        DispatchQueue.main.async { [weak self] in self?.drawWord() }
        needsDisplay = true; return ok
    }
    override func resignFirstResponder() -> Bool {
        MainActor.assumeIsolated { leaveStop(); Transcript.shared.remember(self) }
        let ok = super.resignFirstResponder()
        DispatchQueue.main.async { [weak self] in self?.drawWord() }   // the underline goes with the keyboard
        return ok
    }
}

/// What the pop-up shows: which item the keyboard is on (nil: the keyboard is still in the text), and whether it
/// offers Comment (on an answer's text; not on your own questions).
@Observable @MainActor final class SelectionMenuState {
    var highlighted: Int? = nil
    var commentable = false
}

/// The pop-up over selected text: Copy, Quote, Comment. It never takes the keyboard from the text: Tab moves into it,
/// ← → choose, Return does it, Esc goes back to the text.
@MainActor final class SelectionMenu {
    static let shared = SelectionMenu()
    var model: AppModel?
    let state = SelectionMenuState()
    private var popover: NSPopover?
    private var actions: [() -> Void] = []

    var isOpen: Bool { popover?.isShown == true }

    func show(for tv: NSTextView) {
        guard let model else { return }
        let r = tv.selectedRange()
        let s = tv.string as NSString
        let exact = s.substring(with: r)
        // Quote and Comment take whole words, so a selection that starts or ends mid-word isn't cut off.
        let snapped = tv.selectionRange(forProposedRange: r, granularity: .selectByWord)
        let words = s.substring(with: NSIntersectionRange(snapped, NSRange(location: 0, length: s.length)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let passage = words.isEmpty ? exact : words
        let wordRange = words.isEmpty ? r : NSIntersectionRange(snapped, NSRange(location: 0, length: s.length))
        let mid = (tv as? TranscriptTextView)?.messageID
        close()
        state.highlighted = nil
        state.commentable = mid != nil
        actions = [
            { copyText(exact); self.close() },
            { model.quote(passage); self.close() },
        ]
        if let mid {
            actions.append({
                self.close()
                tv.setSelectedRange(NSRange(location: wordRange.location, length: 0))
                model.startComment(messageID: mid, range: wordRange, quote: (tv.string as NSString).substring(with: wordRange))
            })
        }
        let pop = NSPopover()
        pop.behavior = .semitransient
        pop.animates = false
        let host = NSHostingController(rootView: SelectionActions(state: state, accent: model.accent) { [weak self] i in
            self?.actions[i]()
        }.tint(model.accent))
        host.sizingOptions = .preferredContentSize
        pop.contentViewController = host
        // under the selection's first line
        var rect = tv.firstRect(forCharacterRange: r, actualRange: nil)
        if let w = tv.window {
            rect = w.convertFromScreen(rect)
            rect = tv.convert(rect, from: nil)
        }
        pop.show(relativeTo: rect, of: tv, preferredEdge: .maxY)
        popover = pop
        watch(tv.window)
        // the selection keeps the keyboard
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
    }

    /// A key typed in the text while the pop-up is open. True: the pop-up used it.
    func handle(_ e: NSEvent) -> Bool {
        guard isOpen else { return false }
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        guard mods.isEmpty || (mods == .shift && e.keyCode == 48) else { return false }
        let n = actions.count
        guard let h = state.highlighted else {
            switch e.keyCode {
            case 48 where mods.isEmpty: state.highlighted = 0; return true      // Tab: into the pop-up
            case 36, 76: state.highlighted = 0; return true                     // Return: into it too
            case 53: close(); return true                                       // Esc: close it, keep the selection
            default: return false
            }
        }
        switch e.keyCode {
        case 123: state.highlighted = (h + n - 1) % n                            // ←
        case 124: state.highlighted = (h + 1) % n                                // →
        case 48: state.highlighted = mods == .shift ? (h + n - 1) % n : (h + 1) % n   // Tab, ⇧Tab
        case 36, 76: actions[h]()                                               // Return
        case 53: state.highlighted = nil                                        // Esc: back to the text
        default: state.highlighted = nil; return false                          // anything else: back to the text
        }
        return true
    }

    func close() {
        popover?.close(); popover = nil; state.highlighted = nil
        for o in watchers { NotificationCenter.default.removeObserver(o) }
        watchers = []
    }

    /// The pop-up belongs to the selection in front of you: it goes when its window stops being the one you're in
    /// (Settings, a palette or a preview opens over it, or another window is chosen), when Hoopoe isn't the active
    /// app, and when the page under it changes.
    private var watchers: [NSObjectProtocol] = []
    private func watch(_ w: NSWindow?) {
        let nc = NotificationCenter.default
        let go: @Sendable (Notification) -> Void = { _ in MainActor.assumeIsolated { SelectionMenu.shared.close() } }
        // A window losing the keyboard: closed unless the keyboard went to the pop-up itself or came straight back.
        let resigned: @Sendable (Notification) -> Void = { _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let m = SelectionMenu.shared, k = NSApp.keyWindow
                    if k != nil, k === w || k === m.popover?.contentViewController?.view.window { return }
                    m.close()
                }
            }
        }
        if let w {
            watchers.append(nc.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: .main, using: resigned))
            watchers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main, using: go))
        }
        watchers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main, using: go))
    }
}

private struct SelectionActions: View {
    let state: SelectionMenuState
    let accent: Color
    let run: (Int) -> Void
    var body: some View {
        HStack(spacing: 2) {
            item(0, "doc.on.doc", "Copy")
            item(1, "text.quote", "Quote")
            if state.commentable { item(2, "text.bubble", "Comment") }
        }
        .padding(4)
        .fixedSize()
    }
    private func item(_ i: Int, _ symbol: String, _ title: String) -> some View {
        let on = state.highlighted == i
        return Button { run(i) } label: {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                Text(title)
            }
            .fixedSize()
            .font(.system(size: 12))
            .foregroundStyle(.primary)   // full strength: the pop-up's window never has the keyboard, so the
                                         // standard button style would draw it dimmed, as if disabled
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(on ? accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("Tab to choose with the keyboard")
    }
}

extension Notification.Name { static let transcriptClicked = Notification.Name("HoopoeTranscriptClicked") }

/// The circles around a conversation, near to far: the researcher's notes, their library, the web. Their colors mark
/// the links that reach into each (and the citation dots).
enum Circles {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> NSColor {
        func c(_ v: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
        }
        return NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? c(dark) : c(light) }
    }
    static let notes = dynamic(0x6f8a5b, 0x9fb98a)
    static let library = dynamic(0xb0714f, 0xd39573)
    static let web = dynamic(0x5f7a93, 0x93abc2)
    static func color(of url: URL) -> NSColor {
        switch (url.scheme ?? "", url.host ?? "") {
        case ("hoopoe", "note"), ("obsidian", _): notes
        case ("hoopoe", _), ("zotero", _): library
        default: web
        }
    }
}
