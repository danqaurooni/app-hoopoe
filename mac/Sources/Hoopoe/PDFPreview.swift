import PDFKit
import SwiftUI

/// A PDF, opened at a page and scrollable through the whole document. ↑↓ scroll, ←→ turn pages.
/// With a quotation: it is looked for on the cited page, then the pages around it, then the whole document, and
/// highlighted where it is found, which is where the preview opens.
struct PDFPreview: NSViewRepresentable {
    let path: String
    let page: Int              // 1-based
    var quote = ""
    @Binding var current: Int  // the page in view, 1-based
    @Binding var printed: String   // the number printed on it ("" when nothing says)
    @Binding var found: Bool?  // nil: nothing to look for, or still looking

    func makeCoordinator() -> Coordinator { Coordinator(current: $current, printed: $printed) }

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        // An opaque ground under the pages, as Preview has (0.44.45: with a clear one, and the search below reading the
        // same file at the same time, scanned pages could stay blank; Preview showed them)
        v.backgroundColor = .windowBackgroundColor
        v.pageShadowsEnabled = true
        if let doc = PDFDocument(url: URL(fileURLWithPath: path)) {
            v.document = doc
            context.coordinator.pages = PrintedPages(doc)
            if let p = doc.page(at: max(0, min(doc.pageCount - 1, page - 1))) {
                DispatchQueue.main.async {
                    v.go(to: p)
                    context.coordinator.tell(v)
                    v.window?.makeFirstResponder(v)   // the arrow keys move through this document, not the window behind
                }
            }
            if !QuoteMatch.pieces(quote).isEmpty { highlight(in: v, doc: doc) }
        }
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.changed(_:)),
                                               name: .PDFViewPageChanged, object: v)
        return v
    }

    func updateNSView(_ v: PDFView, context: Context) {}

    /// Searches page by page, nearest the cited page first, off the main thread (a long book takes a moment).
    private func highlight(in v: PDFView, doc: PDFDocument) {
        let url = URL(fileURLWithPath: path), quote = quote, n = doc.pageCount, start = max(0, min(n - 1, page - 1))
        let binding = $found
        Task.detached(priority: .utility) {
            // Its own copy of the bytes, so the search doesn't share the file's page cache with the pages being drawn
            guard let data = try? Data(contentsOf: url), let search = PDFDocument(data: data) else { return }
            var order = [start]
            for d in 1...max(1, n) { for i in [start - d, start + d] where i >= 0 && i < n { order.append(i) } }
            for i in order {
                guard let text = search.page(at: i)?.string, !text.isEmpty else { continue }
                let ranges = QuoteMatch.ranges(of: quote, in: text)
                if !ranges.isEmpty {
                    await MainActor.run { show(ranges, page: i, in: v, doc: doc); binding.wrappedValue = true }
                    return
                }
            }
            await MainActor.run { binding.wrappedValue = false }
        }
    }

    @MainActor private func show(_ ranges: [NSRange], page i: Int, in v: PDFView, doc: PDFDocument) {
        guard let p = doc.page(at: i) else { return }
        let sels = ranges.compactMap { p.selection(for: $0) }
        for s in sels { s.color = NSColor.systemYellow.withAlphaComponent(0.55) }
        v.highlightedSelections = sels
        if let first = sels.first {
            v.go(to: first)
            // A little above the quotation, so the lines before it show too.
            let b = first.bounds(for: p)
            v.go(to: CGRect(x: b.minX, y: b.maxY + 120, width: b.width, height: 1), on: p)
        }
    }

    final class Coordinator: NSObject {
        let current: Binding<Int>
        let printed: Binding<String>
        var pages: PrintedPages?
        init(current: Binding<Int>, printed: Binding<String>) { self.current = current; self.printed = printed }
        @objc func changed(_ n: Notification) {
            guard let v = n.object as? PDFView else { return }
            MainActor.assumeIsolated { tell(v) }
        }
        @MainActor func tell(_ v: PDFView) {
            guard let p = v.currentPage, let doc = v.document else { return }
            let i = doc.index(for: p)
            current.wrappedValue = i + 1
            printed.wrappedValue = pages?.number(at: i) ?? ""
        }
    }
}
