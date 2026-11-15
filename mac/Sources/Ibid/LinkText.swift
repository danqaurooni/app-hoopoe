import AppKit
import SwiftUI

/// An answer's text, drawn by AppKit so links behave like links: the pointer becomes a hand over a citation or a
/// note, links take the citation color, and the text stays selectable. Bold, italic and code come from the
/// Markdown the answer is written in.
struct LinkText: NSViewRepresentable {
    let text: AttributedString
    let size: CGFloat
    let design: Font.Design
    let linkColor: Color
    var textColor: Color? = nil      // nil: the label color
    var index = -1                   // the message's place, so ⌃↑ ⌃↓ can find it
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
        Transcript.shared.register(tv, at: index)
        tv.linkTextAttributes = [.foregroundColor: NSColor(linkColor), .cursor: NSCursor.pointingHand]
        let built = build()
        if tv.textStorage?.isEqual(to: built) != true { tv.textStorage?.setAttributedString(built) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: NSTextView, context: Context) -> CGSize? {
        let width = max(50, proposal.width ?? 600)
        guard let container = tv.textContainer, let layout = tv.layoutManager else { return nil }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }

    private func build() -> NSAttributedString {
        let systemDesign: NSFontDescriptor.SystemDesign = switch design {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
        let base = NSFont.systemFont(ofSize: size)
        let font = base.fontDescriptor.withDesign(systemDesign).flatMap { NSFont(descriptor: $0, size: size) } ?? base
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
            var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: textColor.map { NSColor($0) } ?? NSColor.labelColor, .paragraphStyle: para]
            if let link = run.link { attrs[.link] = link }
            out.append(NSAttributedString(string: String(text[run.range].characters), attributes: attrs))
        }
        return out
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var onLink: (URL) -> Void = { _ in }
        private var pending: DispatchWorkItem?

        /// A selection that stays put for a moment gets the pop-up; an empty one closes it.
        func textViewDidChangeSelection(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            pending?.cancel()
            let r = tv.selectedRange()
            if r.length == 0 { SelectionMenu.shared.close(); return }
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

/// The answers' and questions' text views, by their place in the conversation, so ⌃↑ ⌃↓ can move between them.
@MainActor final class Transcript {
    static let shared = Transcript()
    private var views: [Int: WeakView] = [:]
    private struct WeakView { weak var view: NSTextView? }
    private var last: (index: Int, range: NSRange)?   // where the keyboard was in the conversation
    func register(_ tv: NSTextView, at i: Int) { if i >= 0 { views[i] = WeakView(view: tv) } }
    /// Remembered as the keyboard leaves a message, so coming back puts the cursor where it was.
    func remember(_ tv: NSTextView) {
        if let i = views.first(where: { $0.value.view === tv })?.key { last = (i, tv.selectedRange()) }
    }
    func forget() { last = nil }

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
final class TranscriptTextView: NSTextView {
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

/// The pop-up over selected text: Copy, Quote, ELI15. It never takes the keyboard from the text.
@MainActor final class SelectionMenu {
    static let shared = SelectionMenu()
    var model: AppModel?
    private var popover: NSPopover?

    func show(for tv: NSTextView) {
        guard let model else { return }
        let r = tv.selectedRange()
        let text = (tv.string as NSString).substring(with: r)
        let around = tv.string
        close()
        let pop = NSPopover()
        pop.behavior = .semitransient
        pop.animates = false
        pop.contentViewController = NSHostingController(rootView: SelectionActions(
            copy: { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); self.close() },
            quote: { model.quote(text); self.close() },
            explain: { model.explain(text, around: around); self.close() })
            .tint(model.accent))
        // under the selection's first line
        var rect = tv.firstRect(forCharacterRange: r, actualRange: nil)
        if let w = tv.window {
            rect = w.convertFromScreen(rect)
            rect = tv.convert(rect, from: nil)
        }
        pop.show(relativeTo: rect, of: tv, preferredEdge: .maxY)
        popover = pop
        // the selection keeps the keyboard
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
    }

    func close() { popover?.close(); popover = nil }
}

private struct SelectionActions: View {
    let copy: () -> Void
    let quote: () -> Void
    let explain: () -> Void
    var body: some View {
        HStack(spacing: 2) {
            item("doc.on.doc", "Copy", copy)
            item("text.quote", "Quote", quote)
            item("lightbulb", "ELI15", explain)
        }
        .padding(4)
    }
    private func item(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).labelStyle(.titleAndIcon).font(.system(size: 12)).padding(.horizontal, 8).padding(.vertical, 4)
        }
        .buttonStyle(.borderless)
    }
}
