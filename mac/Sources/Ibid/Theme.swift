import AppKit
import SwiftUI

/// The three surfaces: grey side panes, an off-white middle, white fields. Each has a light and a dark value.
enum Surface {
    private static func adaptive(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
    static let pane = adaptive(light: (0.925, 0.925, 0.933), dark: (0.153, 0.153, 0.161))     // #ECECEE / #27272A
    static let middle = adaptive(light: (0.984, 0.984, 0.976), dark: (0.110, 0.110, 0.118))   // #FBFBF9 / #1C1C1E
    static let field = adaptive(light: (1, 1, 1), dark: (0.173, 0.173, 0.180))               // #FFFFFF / #2C2C2E
}

extension Color {
    /// "#2f6fed" → a colour; nil when the string isn't a 6-digit hex colour.
    init?(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
