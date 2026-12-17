import AppKit
import SwiftUI

/// The conversation's three fonts (Settings → Appearance), five choices each: your questions (a person writing, or
/// plain sans), Hoopoe's answers (machine type), and the comments in the margin. A choice is a named font, or one of the system's
/// designs (SF Pro, SF Mono, SF Rounded); a font that isn't on this Mac (The Artisan, before Font Book has it) falls
/// back to SF Pro.
enum ConversationFont {
    /// (font family or PostScript name, the system design when there's no name, points added to the text size).
    static let choices: [String: (name: String?, design: Font.Design, extra: CGFloat)] = [
        "newyork": (nil, .serif, 0),   // Apple's serif: one column, one face (0.36)
        "iowan": ("IowanOldStyle-Roman", .default, 0),   // a book face (0.44.18): what a browser shows for the prototypes' serif
        "charter": ("Charter-Roman", .default, 0),
        "georgia": ("Georgia", .default, 0),
        "sfpro": (nil, .default, 0),
        "sfmono": (nil, .monospaced, -1),
        "rounded": (nil, .rounded, 0),
        "artisan": ("The Artisan", .default, 1),
        "noteworthy": ("Noteworthy-Light", .default, 2),
        "helvetica": ("HelveticaNeue", .default, 0),
        "avenir": ("AvenirNext-Regular", .default, 0),
        "chalkboard": ("ChalkboardSE-Regular", .default, 0),
        "menlo": ("Menlo-Regular", .default, -1),
        "monaco": ("Monaco", .default, -2),
        "andale": ("AndaleMono", .default, -1),
    ]

    /// What LinkText takes: a font name (nil for a system design), the design, the size.
    static func resolve(_ id: String, size: CGFloat) -> (family: String?, design: Font.Design, size: CGFloat) {
        let c = choices[id] ?? choices["newyork"]!
        guard let n = c.name else { return (nil, c.design, size + c.extra) }
        return nsFont(named: n, size: size) == nil ? (nil, .default, size) : (n, .default, size + c.extra)
    }

    /// A font by PostScript name or by family name (an installed font such as The Artisan is known by its family).
    static func nsFont(named n: String, size: CGFloat) -> NSFont? {
        if let f = NSFont(name: n, size: size) { return f }
        let fm = NSFontManager.shared
        let family = fm.availableFontFamilies.first { $0.caseInsensitiveCompare(n) == .orderedSame }
            ?? fm.availableFontFamilies.first { $0.lowercased().contains(n.lowercased().replacingOccurrences(of: "the ", with: "")) }
        return family.flatMap { fm.font(withFamily: $0, traits: [], weight: 5, size: size) }
    }

    /// The same font for a SwiftUI text (the question box).
    static func swiftUI(_ id: String, size: CGFloat) -> Font {
        let r = resolve(id, size: size)
        if let n = r.family, let f = nsFont(named: n, size: r.size) { return Font(f) }
        return .system(size: r.size, design: r.design)
    }
}
