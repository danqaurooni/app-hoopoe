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
    var textColor: Color? = nil      // nil: the label color
    var index = -1                   // the message's place, so ⌃⌘↑ ⌃⌘↓ can find it
    var maxWidth: CGFloat? = nil     // never wider than this
    var hugs = false                 // as wide as its longest line (a question's bubble), not the whole width
    var family: String? = nil        // a named font (PostScript name) in place of the system font in `design`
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
        var width = max(50, proposal.width ?? 600)
        if let m = maxWidth { width = min(width, m) }
        if hugs {
            // A question's bubble: as wide as its longest line. Measured on the text itself (the text view's own
            // layout reports the whole width it was given). +2 so the narrower box doesn't wrap the last word again.
            let r = (tv.textStorage ?? build()).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                                            options: [.usesLineFragmentOrigin, .usesFontLeading])
            return CGSize(width: min(width, ceil(r.width) + 2), height: ceil(r.height))
        }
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
        let font = family.flatMap { ConversationFont.nsFont(named: $0, size: size) }
            ?? base.fontDescriptor.withDesign(systemDesign).flatMap { NSFont(descriptor: $0, size: size) } ?? base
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
            if let i = run.inlinePresentationIntent, i.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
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

/// The answers' and questions' text views, by their place in the conversation, so ⌃⌘↑ ⌃⌘↓ can move between them.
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
    /// The pop-up over a selection takes Tab, the arrows, Return and Esc while it's open.
    override func keyDown(with event: NSEvent) {
        if MainActor.assumeIsolated({ SelectionMenu.shared.handle(event) }) { return }
        super.keyDown(with: event)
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

/// What the pop-up shows: which item the keyboard is on (nil: the keyboard is still in the text) and the ELI age.
@Observable @MainActor final class SelectionMenuState {
    var highlighted: Int? = nil
    var age = 15
}

/// The pop-up over selected text: Copy, Quote, ELI15. It never takes the keyboard from the text: Tab moves into it,
/// ← → choose, ↑ ↓ on ELI change the age (5, 10, 15, 20), Return does it, Esc goes back to the text.
@MainActor final class SelectionMenu {
    static let shared = SelectionMenu()
    static let ages = [5, 10, 15, 20]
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
        // Quote and ELI take whole words, so a selection that starts or ends mid-word isn't cut off.
        let snapped = tv.selectionRange(forProposedRange: r, granularity: .selectByWord)
        let words = s.substring(with: NSIntersectionRange(snapped, NSRange(location: 0, length: s.length)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let passage = words.isEmpty ? exact : words
        let around = tv.string
        close()
        state.highlighted = nil
        state.age = 15
        actions = [
            { copyText(exact); self.close() },
            { model.quote(passage); self.close() },
            { model.explain(passage, around: around, age: self.state.age); self.close() },
        ]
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
        case 126, 125:                                                          // ↑ ↓: the ELI age
            guard h == 2, let i = Self.ages.firstIndex(of: state.age) else { return true }
            state.age = Self.ages[max(0, min(Self.ages.count - 1, i + (e.keyCode == 126 ? 1 : -1)))]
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
    /// (Settings, a palette or a preview opens over it, or another window is chosen), when Ibid. isn't the active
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
            item(2, "lightbulb", "ELI\(state.age)", ages: true)
        }
        .padding(4)
        .fixedSize()
    }
    private func item(_ i: Int, _ symbol: String, _ title: String, ages: Bool = false) -> some View {
        let on = state.highlighted == i
        return Button { run(i) } label: {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                // As wide as "ELI20" exactly, so changing the age never changes the size.
                ZStack(alignment: .leading) {
                    if ages { Text("ELI20").hidden() }
                    Text(title)
                }
                .monospacedDigit()
                if ages {
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(.secondary)
                        .opacity(on ? 1 : 0)
                }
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
        .help("Tab: choose with the keyboard (← → to move, ↑ ↓ for the ELI age, Return to do it)")
    }
}
