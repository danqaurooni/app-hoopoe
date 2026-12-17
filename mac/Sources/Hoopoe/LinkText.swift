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
    let onLink: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        let tv = TranscriptTextView()
        // Editable so AppKit draws and blinks the caret (it never does in read-only text);
        // TranscriptTextView refuses every change, so the text can't actually be edited.
        tv.isEditable = true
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
        para.lineSpacing = 3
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
        // A question's items named with @ ("@Winner 1993"), drawn as the question box draws them (0.42.5).
        if question, let rx = try? NSRegularExpression(pattern: #"@\p{Lu}[^\n@]{0,80}?(?:\b\d{4}[a-z]?|n\.d\.)(?:\s\[[A-Z0-9]{8}\])?"#) {
            let accent = NSColor(linkColor)
            for m in rx.matches(in: out.string, range: NSRange(location: 0, length: out.length)) {
                out.addAttributes([.foregroundColor: accent, .backgroundColor: accent.withAlphaComponent(0.15)], range: m.range)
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
    func forget() { last = nil }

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
        if let l = last, let tv = views[l.index]?.view, tv.window == window {
            window?.makeFirstResponder(tv)
            let len = (tv.string as NSString).length
            let r = NSRange(location: min(l.range.location, len), length: min(l.range.length, max(0, len - min(l.range.location, len))))
            tv.setSelectedRange(r)
            tv.scrollRangeToVisible(r)
            return true
        }
        return move(-1, in: window)
    }

    /// The message to move to from the one with the keyboard (or from the question box: the last one).
    func move(_ d: Int, in window: NSWindow?) -> Bool {
        let live = views.filter { $0.value.view?.window != nil && $0.value.view?.window == window }.keys.sorted()
        guard !live.isEmpty else { return false }
        let current = live.first { views[$0]?.view === window?.firstResponder }
        let target: Int?
        if let c = current, let i = live.firstIndex(of: c) {
            let j = i + d
            target = live.indices.contains(j) ? live[j] : nil
        } else {
            target = d < 0 ? live.last : nil
        }
        guard let t = target, let tv = views[t]?.view else { return false }
        window?.makeFirstResponder(tv)
        // The caret goes to the end of an earlier message, the start of a later one; shift-arrows then select.
        let at = d < 0 ? (tv.string as NSString).length : 0
        tv.setSelectedRange(NSRange(location: at, length: 0))
        tv.scrollRangeToVisible(NSRange(location: at, length: 0))
        return true
    }
}

/// A transcript text view that shows a blinking caret while it has the keyboard, but can't be changed:
/// typing, pasting, cutting and dropping are all refused.
final class TranscriptTextView: NSTextView, NSViewToolTipOwner {
    var messageID: String?   // set on an answer's text: it takes comments
    var remark: (() -> Void)?   // draws its tints again (comments, then what ⌘F found)
    private var tips: [NSView.ToolTipTag: String] = [:]

    /// A citation dot's source on hover: a tooltip over each run that carries one. (NSTextView doesn't show the text's
    /// tooltip attribute itself in a view like this one, so the places are laid out by hand, again when the text or
    /// its width changes.)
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
    /// The pop-up over a selection takes Tab, the arrows, Return and Esc while it's open.
    override func keyDown(with event: NSEvent) {
        if MainActor.assumeIsolated({ SelectionMenu.shared.handle(event) }) { return }
        super.keyDown(with: event)
    }
    /// A click in the conversation takes the comment column out of focus (its Show Resolved goes), as in Google Docs.
    override func mouseDown(with event: NSEvent) {
        NotificationCenter.default.post(name: .transcriptClicked, object: self)
        // A click near a citation number (not on other words' letters, and not a drag to select) opens it.
        let p = convert(event.locationInWindow, from: nil)
        if event.clickCount == 1, let pad = pads.first(where: { $0.rect.contains(p) }) {
            let i = characterIndexForInsertion(at: p)
            let onOtherLink = i < (textStorage?.length ?? 0) && textStorage?.attribute(.link, at: i, effectiveRange: nil) != nil
                && (textStorage?.attribute(.link, at: i, effectiveRange: nil) as? URL) != pad.url
            if !onOtherLink, let d = delegate, d.textView?(self, clickedOnLink: pad.url, at: pad.at) == true { return }
        }
        super.mouseDown(with: event)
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
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); needsDisplay = true; return ok }
    override func resignFirstResponder() -> Bool {
        MainActor.assumeIsolated { Transcript.shared.remember(self) }
        return super.resignFirstResponder()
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
