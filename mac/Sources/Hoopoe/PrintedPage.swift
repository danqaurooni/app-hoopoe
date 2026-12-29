import PDFKit

/// The page number printed on a PDF's page, which is what a citation needs: the PDF's own page 118 is often printed 103
/// (0.44.67). From the file's page labels where it has them; else from the numbers at the top and foot of the pages
/// around it, when most of them agree by how much the two counts differ. Nil when neither says.
@MainActor final class PrintedPages {
    private let doc: PDFDocument
    private let labelled: Bool
    private var numbers: [Int: Set<Int>] = [:]   // each page's candidates, read once

    init(_ doc: PDFDocument) {
        self.doc = doc
        var o: CGPDFObjectRef?
        labelled = doc.documentRef?.catalog.map { CGPDFDictionaryGetObject($0, "PageLabels", &o) } ?? false
    }

    /// `i`: from 0.
    func number(at i: Int) -> String? {
        guard i >= 0, i < doc.pageCount else { return nil }
        // Labels that only count the PDF's pages say nothing: the pages themselves are asked.
        if labelled, let l = doc.page(at: i)?.label, !l.isEmpty, l != "\(i + 1)" { return l }
        var votes: [Int: Int] = [:]
        let near = max(0, i - 4)...min(doc.pageCount - 1, i + 4)
        for j in near { for n in read(j) { votes[j + 1 - n, default: 0] += 1 } }
        guard let best = votes.max(by: { ($0.value, -abs($0.key)) < ($1.value, -abs($1.key)) }), best.value >= 3,
              votes.filter({ $0.value == best.value }).count == 1, i + 1 - best.key > 0 else { return nil }
        return "\(i + 1 - best.key)"
    }

    private func read(_ j: Int) -> Set<Int> {
        if let n = numbers[j] { return n }
        let n = Self.candidates(doc.page(at: j)?.string ?? "")
        numbers[j] = n
        return n
    }

    /// The numbers that start or end the first two and last two lines of a page's text.
    nonisolated static func candidates(_ text: String) -> Set<Int> {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var out = Set<Int>()
        for l in lines.prefix(2) + lines.suffix(2) {
            let words = l.split(whereSeparator: \.isWhitespace)
            for w in [words.first, words.last] {
                let d = (w ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[]()|·•–—-."))
                if d.count <= 4, let n = Int(d), n > 0 { out.insert(n) }
            }
        }
        return out
    }
}
