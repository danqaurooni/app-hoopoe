import AppKit
import SwiftUI

/// The question box's text, drawn by AppKit (0.42.5) so an item named with @ is a token: "@Winner 1993" in the
/// accent, on a tint, deleted whole by one ⌫. The text itself stays plain (the draft is a String): the tokens are only
/// how the names of chosen items look. Return sends (⇧↵ or ⌥↵ a new line); ↑ ↓ Tab Esc go to the @ and / lists first.
struct QuestionField: NSViewRepresentable {
    enum Key { case submit, up, down, tab, escape }

    @Binding var text: String
    let placeholder: String
    let font: NSFont
    let accent: NSColor
    let tokens: [String]          // the names of the items chosen with @ ("@Winner 1993")
    let voices: Set<String>       // those of them that are voices ("@Deleuze"), in their own color
    let focusToken: Int           // bumped: the box takes the keyboard
    let onFocus: (Bool) -> Void
    let place: String             // the conversation: another one's words aren't this one's typing
    let onTyped: (Bool) -> Void   // whether there is typing to undo
    let onKey: (Key) -> Bool      // true: handled
    var maxLines = 10

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = QuestionTextView()
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        let sv = NSScrollView()
        sv.documentView = tv
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.borderType = .noBorder
        context.coordinator.view = tv
        context.coordinator.parent = self
        context.coordinator.tellTyped()   // a new box: nothing typed in it yet
        DispatchQueue.main.async { tv.takeKeyboard() }
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? QuestionTextView else { return }
        let c = context.coordinator
        c.parent = self
        tv.placeholder = placeholder
        tv.onFocus = onFocus
        tv.insertionPointColor = accent
        tv.selectedTextAttributes = Accent.selection
        if tv.string != text {
            let before = c.place == place ? tv.string : ""
            if text.isEmpty || c.place != place {
                tv.string = text
                c.undo.removeAllActions()
            } else {   // put there by Hoopoe (an item picked from a list, a format): one step of the typing
                c.quiet = true
                let all = NSRange(location: 0, length: (tv.string as NSString).length)
                if tv.shouldChangeText(in: all, replacementString: text) { tv.textStorage?.replaceCharacters(in: all, with: text); tv.didChangeText() }
                c.quiet = false
            }
            // The cursor at the end; where words were taken out (a "/" choice), there.
            let at = (text as NSString).length < (before as NSString).length ? (text.commonPrefix(with: before) as NSString).length : (text as NSString).length
            tv.setSelectedRange(NSRange(location: at, length: 0))
            c.tellTyped()
        }
        if c.place != place { c.place = place; c.undo.removeAllActions(); c.tellTyped() }
        c.restyle()
        if c.focusToken != focusToken {
            c.focusToken = focusToken
            DispatchQueue.main.async { tv.takeKeyboard() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView sv: NSScrollView, context: Context) -> CGSize? {
        let width = max(40, proposal.width ?? 400)
        let line = NSLayoutManager().defaultLineHeight(for: font)
        let shown = text.isEmpty ? NSAttributedString(string: " ", attributes: [.font: font])
            : ((sv.documentView as? NSTextView)?.textStorage.map { NSAttributedString(attributedString: $0) }
               ?? NSAttributedString(string: text, attributes: [.font: font]))
        let h = LinkText.height(of: shown, width: width)
        return CGSize(width: width, height: min(max(h, line), line * CGFloat(maxLines)))
    }

    /// Where the tokens are in the text, in its order. The longest name wins: "@Deleuze 1990" isn't "@Deleuze".
    static func ranges(of tokens: [String], in s: String) -> [NSRange] {
        let ns = s as NSString
        var out: [NSRange] = []
        for t in tokens.sorted(by: { $0.count > $1.count }) where !t.isEmpty {
            var from = 0
            while from < ns.length {
                let r = ns.range(of: t, range: NSRange(location: from, length: ns.length - from))
                if r.location == NSNotFound { break }
                if !out.contains(where: { NSIntersectionRange($0, r).length > 0 }) { out.append(r) }
                from = NSMaxRange(r)
            }
        }
        return out.sorted { $0.location < $1.location }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: QuestionField?
        weak var view: QuestionTextView?
        var focusToken = -1
        var place = ""
        var quiet = false
        let undo = UndoManager()      // the box's own: sending or leaving the conversation empties it

        func undoManager(for view: NSTextView) -> UndoManager? { undo }
        func tellTyped() { DispatchQueue.main.async { [self] in parent?.onTyped(undo.canUndo) } }

        /// The whole text in the box's font; the tokens in the accent, on a tint. Attributes only: the text is unchanged.
        func restyle() {
            guard let p = parent, let tv = view, let ts = tv.textStorage else { return }
            let base: [NSAttributedString.Key: Any] = [.font: p.font, .foregroundColor: NSColor.labelColor]
            ts.beginEditing()
            ts.setAttributes(base, range: NSRange(location: 0, length: ts.length))
            for r in QuestionField.ranges(of: p.tokens, in: tv.string) {
                let tint = p.voices.contains((tv.string as NSString).substring(with: r)) ? Surface.voiceTint : p.accent
                ts.addAttributes([.foregroundColor: tint, .backgroundColor: tint.withAlphaComponent(0.15)], range: r)
            }
            ts.endEditing()
            tv.typingAttributes = base
            tv.font = p.font
            tv.needsDisplay = true
        }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView, !quiet else { return }
            parent?.text = tv.string
            tellTyped()
            restyle()
        }

        /// ⌫ or ⌦ into a token takes the whole token.
        func textView(_ tv: NSTextView, shouldChangeTextIn r: NSRange, replacementString s: String?) -> Bool {
            guard s?.isEmpty == true, let p = parent else { return true }
            for t in QuestionField.ranges(of: p.tokens, in: tv.string) where NSIntersectionRange(t, r).length > 0 {
                let whole = NSUnionRange(t, r)
                if whole == r { return true }
                tv.insertText("", replacementRange: whole)
                return false
            }
            return true
        }

        func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
            guard let p = parent else { return false }
            switch sel {
            case #selector(NSResponder.insertNewline(_:)):
                let m = NSApp.currentEvent?.modifierFlags ?? []
                if m.contains(.shift) || m.contains(.option) { tv.insertNewlineIgnoringFieldEditor(nil); return true }
                _ = p.onKey(.submit); return true
            case #selector(NSResponder.moveUp(_:)): return p.onKey(.up)
            case #selector(NSResponder.moveDown(_:)): return p.onKey(.down)
            case #selector(NSResponder.insertTab(_:)):
                if p.onKey(.tab) { return true }
                tv.window?.selectNextKeyView(nil); return true
            case #selector(NSResponder.cancelOperation(_:)): return p.onKey(.escape)
            default: return false
            }
        }
    }
}

/// The question box's text view: says when it has the keyboard, and shows the placeholder while it's empty.
final class QuestionTextView: NSTextView {
    var placeholder = ""
    var onFocus: (Bool) -> Void = { _ in }
    private var wanted = false      // asked for before it was in the window (a new conversation's box, fading in)

    func takeKeyboard() {
        guard let window else { wanted = true; return }
        wanted = false
        window.makeFirstResponder(self)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wanted, window != nil { DispatchQueue.main.async { [weak self] in self?.takeKeyboard() } }
    }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocus(true) }
        return ok
    }
    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocus(false) }
        return ok
    }
    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let f = font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        (placeholder as NSString).draw(at: NSPoint(x: textContainerInset.width, y: textContainerInset.height),
                                       withAttributes: [.font: f, .foregroundColor: NSColor.placeholderTextColor])
    }
}
