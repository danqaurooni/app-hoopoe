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
    let onLink: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        let tv = NSTextView()
        tv.isEditable = false
        tv.isSelectable = true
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
            var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor.labelColor, .paragraphStyle: para]
            if let link = run.link { attrs[.link] = link }
            out.append(NSAttributedString(string: String(text[run.range].characters), attributes: attrs))
        }
        return out
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var onLink: (URL) -> Void = { _ in }
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL { onLink(url); return true }
            if let s = link as? String, let url = URL(string: s) { onLink(url); return true }
            return false
        }
    }
}
