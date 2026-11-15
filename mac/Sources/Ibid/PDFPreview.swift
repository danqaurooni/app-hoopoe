import PDFKit
import SwiftUI

/// A PDF, opened at a page and scrollable through the whole document. ↑↓ scroll, ←→ turn pages.
struct PDFPreview: NSViewRepresentable {
    let path: String
    let page: Int              // 1-based
    @Binding var current: Int  // the page in view, 1-based

    func makeCoordinator() -> Coordinator { Coordinator(current: $current) }

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        v.backgroundColor = .clear
        if let doc = PDFDocument(url: URL(fileURLWithPath: path)) {
            v.document = doc
            if let p = doc.page(at: max(0, min(doc.pageCount - 1, page - 1))) {
                DispatchQueue.main.async {
                    v.go(to: p)
                    v.window?.makeFirstResponder(v)   // the arrow keys move through this document, not the window behind
                }
            }
        }
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.changed(_:)),
                                               name: .PDFViewPageChanged, object: v)
        return v
    }

    func updateNSView(_ v: PDFView, context: Context) {}

    final class Coordinator: NSObject {
        let current: Binding<Int>
        init(current: Binding<Int>) { self.current = current }
        @objc func changed(_ n: Notification) {
            guard let v = n.object as? PDFView, let p = v.currentPage, let doc = v.document else { return }
            current.wrappedValue = doc.index(for: p) + 1
        }
    }
}
