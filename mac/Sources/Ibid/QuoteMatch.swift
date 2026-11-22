import Foundation

/// Finding a quotation in a source's text, though the two never match letter for letter: a PDF's text has line
/// breaks, hyphens split across lines, ligatures (ﬁ), curly quotes and stray spaces; the answer may have dropped
/// a passage ("…") or changed a capital. Both sides are compared by their letters and digits alone, lowercased and
/// without accents, and the match is mapped back to the source's own characters.
enum QuoteMatch {
    /// The quotation's pieces (split at ellipses), each long enough to find with confidence.
    static func pieces(_ quote: String) -> [String] {
        quote.replacingOccurrences(of: "[…]", with: "…").replacingOccurrences(of: "[...]", with: "…").replacingOccurrences(of: "...", with: "…")
            .components(separatedBy: "…")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { key($0).count >= 12 }
    }

    /// Letters and digits, lowercased, accents and ligatures undone.
    static func key(_ s: String) -> String {
        String(s.decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) && !CharacterSet.nonBaseCharacters.contains($0) }
            .map(Character.init))
    }

    /// Where each piece of `quote` sits in `text` (UTF-16 ranges, as NSString and PDFKit count). A piece that isn't
    /// there whole is tried by its first and last twelve words, so a word the answer changed in the middle doesn't
    /// lose the whole highlight.
    static func ranges(of quote: String, in text: String) -> [NSRange] {
        let ns = text as NSString
        // The text's letters and digits, each with the UTF-16 range of the character it came from.
        var keys: [Character] = [], from: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byComposedCharacterSequences) { sub, r, _, _ in
            guard let sub else { return }
            for c in key(sub) { keys.append(c); from.append(r) }
        }
        guard !keys.isEmpty else { return [] }
        let hay = String(keys)
        func find(_ needle: String) -> NSRange? {
            guard needle.count >= 12, let r = hay.range(of: needle) else { return nil }
            let a = hay.distance(from: hay.startIndex, to: r.lowerBound), b = hay.distance(from: hay.startIndex, to: r.upperBound) - 1
            return NSRange(location: from[a].location, length: NSMaxRange(from[b]) - from[a].location)
        }
        var out: [NSRange] = []
        for p in pieces(quote) {
            if let r = find(key(p)) { out.append(r); continue }
            let words = p.split(whereSeparator: \.isWhitespace)
            guard words.count >= 16 else { continue }
            if let a = find(key(words.prefix(12).joined(separator: " "))), let b = find(key(words.suffix(12).joined(separator: " "))),
               NSMaxRange(b) > a.location, NSMaxRange(b) - a.location < (p as NSString).length * 3 {
                out.append(NSRange(location: a.location, length: NSMaxRange(b) - a.location))
            } else if let a = find(key(words.prefix(12).joined(separator: " "))) {
                out.append(a)
            }
        }
        return out
    }

    /// The quotation an answer gives just before a citation at `location` in `text`, if it gives one:
    /// “…” (or "…", «…», ‘…’) ending right before it, or a Markdown block quote (> …) on the lines above.
    static func before(_ location: Int, in text: NSString) -> String? {
        let start = max(0, location - 1200)
        var s = text.substring(with: NSRange(location: start, length: location - start))
        if let gap = s.range(of: "\n\n", options: .backwards), !s[gap.upperBound...].contains(where: { "“\"«‘".contains($0) }),
           !s[gap.upperBound...].hasPrefix(">") {
            // The quotation may sit in a block quote that ends a paragraph above the citation's line.
            let lines = s[..<gap.lowerBound].split(separator: "\n").reversed().prefix { $0.hasPrefix(">") }
            if !lines.isEmpty, s[gap.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).count < 80 {
                return lines.reversed().map { $0.drop { $0 == ">" || $0 == " " } }.joined(separator: " ")
            }
            s = String(s[gap.upperBound...])
        }
        // Block quote lines right above the citation's line.
        let lines = s.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count > 1, lines.last.map({ !$0.contains("“") && !$0.contains("\"") }) ?? false {
            let quoted = lines.dropLast().reversed().prefix { $0.hasPrefix(">") }
            if !quoted.isEmpty {
                return quoted.reversed().map { $0.drop { $0 == ">" || $0 == " " } }.joined(separator: " ")
            }
        }
        // A quotation closing just before the citation (a comma, a full stop or a few spaces may come between).
        let trimmed = s.replacingOccurrences(of: #"[\s,.;:*_]+$"#, with: "", options: .regularExpression)
        let pairs: [(Character, Character)] = [("“", "”"), ("\"", "\""), ("«", "»"), ("‘", "’")]
        for (open, close) in pairs where trimmed.last == close {
            let body = trimmed.dropLast()
            guard let o = body.lastIndex(of: open) else { continue }
            let q = String(body[body.index(after: o)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if key(q).count >= 12 { return q }
        }
        return nil
    }
}
