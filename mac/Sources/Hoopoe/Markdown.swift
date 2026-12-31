import AppKit

/// Markdown in the question box: Format → Bold (⌘B), Italic (⌘I), Code (⌘E), Strikethrough (⇧⌘X), Link (⇧⌘K).
/// Each wraps the selection in its marks, or takes them off when the selection is already wrapped; with nothing
/// selected it puts the marks down with the cursor between them. Undo (⌘Z) takes it back. The question's bubble
/// shows the formatting once it's asked.
enum MarkdownStyle: String, CaseIterable {
    case bold, italic, code, strike, link

    var marks: (String, String) {
        switch self {
        case .bold: ("**", "**")
        case .italic: ("*", "*")
        case .code: ("`", "`")
        case .strike: ("~~", "~~")
        case .link: ("[", "](url)")
        }
    }
}

extension AppModel {
    /// The question box's text view, while it has the keyboard in the main window.
    var composerTextView: NSTextView? {
        guard composerFocused, palette == nil, let w = mainWindow, w.isKeyWindow else { return nil }
        return w.firstResponder as? NSTextView
    }

    func format(_ style: MarkdownStyle) {
        guard let tv = composerTextView else { return }
        let ns = tv.string as NSString
        let sel = tv.selectedRange()
        let (open, close) = style.marks
        let o = (open as NSString).length, c = (close as NSString).length
        // Already wrapped, marks inside the selection ("**word**" selected) or just outside it: unwrap.
        let inner = ns.substring(with: sel)
        if style != .link, inner.count >= o + c, inner.hasPrefix(open), inner.hasSuffix(close),
           !(style == .italic && inner.hasPrefix("**") && !inner.hasPrefix("***")) {
            let bare = String(inner.dropFirst(open.count).dropLast(close.count))
            replace(in: tv, sel, with: bare, select: NSRange(location: sel.location, length: (bare as NSString).length))
            return
        }
        if style != .link, sel.location >= o, NSMaxRange(sel) + c <= ns.length,
           ns.substring(with: NSRange(location: sel.location - o, length: o)) == open,
           ns.substring(with: NSRange(location: NSMaxRange(sel), length: c)) == close,
           !(style == .italic && sel.location >= 2 && ns.substring(with: NSRange(location: sel.location - 2, length: 2)) == "**"
             && !(sel.location >= 3 && ns.substring(with: NSRange(location: sel.location - 3, length: 3)) == "***")) {
            let whole = NSRange(location: sel.location - o, length: sel.length + o + c)
            replace(in: tv, whole, with: inner, select: NSRange(location: whole.location, length: sel.length))
            return
        }
        // Wrap. A link selects "url", ready to be typed over; empty marks put the cursor between them.
        let text = open + inner + close
        let select: NSRange
        if style == .link {
            select = NSRange(location: sel.location + o + sel.length + 2, length: 3)
        } else {
            select = NSRange(location: sel.location + o, length: sel.length)
        }
        replace(in: tv, sel, with: text, select: select)
    }

    private func replace(in tv: NSTextView, _ r: NSRange, with s: String, select: NSRange) {
        guard tv.shouldChangeText(in: r, replacementString: s) else { return }
        tv.textStorage?.replaceCharacters(in: r, with: s)
        tv.didChangeText()   // the question box's text follows, and ⌘Z can take it back
        tv.setSelectedRange(select)
    }
}
