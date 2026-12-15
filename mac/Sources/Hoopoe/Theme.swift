import AppKit
import CoreImage
import SwiftUI

/// The three surfaces: grey side panes, an off-white middle, white fields. Each has a light and a dark value.
enum Surface {
    /// The theme (Settings → Appearance): "grey" (with blue), "patina" or "sand". The colors below look it up each
    /// time they're drawn, so a change shows at the next redraw (the window redraws itself when the theme changes).
    nonisolated(unsafe) static var theme = "grey"
    /// Each surface in each theme, light and dark (hex).
    private static let colors: [String: [String: (String, String)]] = [
        "grey":   ["pane": ("ECECEE", "27272A"), "middle": ("FBFBF9", "1C1C1E"), "field": ("FFFFFF", "2C2C2E")],
        "patina": ["pane": ("EEE9E2", "2A2623"), "middle": ("FCFAF6", "1E1B19"), "field": ("FFFEFB", "2E2A26")],
        "sand":   ["pane": ("F0E6D5", "2E2721"), "middle": ("FBF7F0", "211C18"), "field": ("FFFCF7", "322B25")],
    ]
    private static func surface(_ name: String) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let pair = (colors[theme] ?? colors["grey"]!)[name]!
            return NSColor(hex: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? pair.1 : pair.0)
        })
    }
    static let pane = surface("pane")
    static let middle = surface("middle")
    static let field = surface("field")
}

/// The earth accents of the warm themes, each with a lighter shade for dark mode (so links stay readable).
let earthAccents: [String: String] = ["b27a5f": "c9937a", "9f7666": "b98f7f", "8c7a6c": "a8978a",
                                      "bd8a63": "d3a27c", "ad8a57": "c7a673", "a8724f": "c28d6b"]

extension NSColor {
    convenience init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0
        self.init(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}

/// The icons of the kinds of things Hoopoe keeps.
enum KindIcon {
    static let conversation = "bubble.left.and.bubble.right"
    static let voice = "person.wave.2"
    static let context = "hoopoe.web"   // drawn by Hoopoe (WebGlyph): Apple has no spider web
    static let skill = "sparkles"
}

/// An icon by name: Apple's symbols, plus the ones Hoopoe draws itself ("hoopoe.web").
struct Symbol: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        if name == "hoopoe.web" { WebGlyph() }
        else if name == "hoopoe.copy" { CopyGlyph().stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).frame(width: 14, height: 14) }
        else { Image(systemName: name) }
    }
}

/// Copy, as in Claude's desktop app: two rounded squares, the front one whole, the back one showing its top-left corner.
struct CopyGlyph: Shape {
    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 24
        var p = Path()
        p.addRoundedRect(in: CGRect(x: r.minX + 8 * k, y: r.minY + 8 * k, width: 14 * k, height: 14 * k), cornerSize: CGSize(width: 2 * k, height: 2 * k))
        p.move(to: CGPoint(x: r.minX + 4 * k, y: r.minY + 16 * k))
        p.addCurve(to: CGPoint(x: r.minX + 2 * k, y: r.minY + 14 * k), control1: CGPoint(x: r.minX + 2.9 * k, y: r.minY + 16 * k), control2: CGPoint(x: r.minX + 2 * k, y: r.minY + 15.1 * k))
        p.addLine(to: CGPoint(x: r.minX + 2 * k, y: r.minY + 4 * k))
        p.addCurve(to: CGPoint(x: r.minX + 4 * k, y: r.minY + 2 * k), control1: CGPoint(x: r.minX + 2 * k, y: r.minY + 2.9 * k), control2: CGPoint(x: r.minX + 2.9 * k, y: r.minY + 2 * k))
        p.addLine(to: CGPoint(x: r.minX + 14 * k, y: r.minY + 2 * k))
        p.addCurve(to: CGPoint(x: r.minX + 16 * k, y: r.minY + 4 * k), control1: CGPoint(x: r.minX + 15.1 * k, y: r.minY + 2 * k), control2: CGPoint(x: r.minX + 16 * k, y: r.minY + 2.9 * k))
        return p
    }
}

/// Contexts: the lopsided spider web of the title bar (SpiderWeb, in ContextUI.swift), at symbol size.
struct WebGlyph: View {
    var body: some View {
        SpiderWeb().stroke(style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)).frame(width: 16, height: 16)
    }
}

/// The Vault: Obsidian's own logo (its shape from Simple Icons, CC0), in the text color like the other symbols.
struct VaultGlyph: View {
    var body: some View {
        ObsidianShape().fill(.foreground).frame(width: 15, height: 15).frame(width: 16, height: 16)
    }
}

struct ObsidianShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
            p.move(to: CGPoint(x: 19.355, y: 18.538))
            p.addCurve(to: CGPoint(x: 21.213, y: 15.584), control1: CGPoint(x: 19.999, y: 17.569), control2: CGPoint(x: 20.619, y: 16.584))
            p.addCurve(to: CGPoint(x: 21.151, y: 14.684), control1: CGPoint(x: 21.376, y: 15.300), control2: CGPoint(x: 21.352, y: 14.943))
            p.addCurve(to: CGPoint(x: 19.109, y: 11.322), control1: CGPoint(x: 20.635, y: 13.999), control2: CGPoint(x: 19.647, y: 12.609))
            p.addCurve(to: CGPoint(x: 18.469, y: 6.945), control1: CGPoint(x: 18.556, y: 10.001), control2: CGPoint(x: 18.473, y: 7.947))
            p.addCurve(to: CGPoint(x: 18.111, y: 5.895), control1: CGPoint(x: 18.470, y: 6.565), control2: CGPoint(x: 18.344, y: 6.195))
            p.addLine(to: CGPoint(x: 14.913, y: 1.831))
            p.addCurve(to: CGPoint(x: 14.837, y: 2.374), control1: CGPoint(x: 14.901, y: 2.014), control2: CGPoint(x: 14.876, y: 2.195))
            p.addCurve(to: CGPoint(x: 14.301, y: 3.874), control1: CGPoint(x: 14.731, y: 2.877), control2: CGPoint(x: 14.530, y: 3.378))
            p.addCurve(to: CGPoint(x: 13.855, y: 4.788), control1: CGPoint(x: 14.167, y: 4.164), control2: CGPoint(x: 14.011, y: 4.474))
            p.addLine(to: CGPoint(x: 13.545, y: 5.414))
            p.addCurve(to: CGPoint(x: 12.413, y: 9.004), control1: CGPoint(x: 13.029, y: 6.482), control2: CGPoint(x: 12.548, y: 7.641))
            p.addCurve(to: CGPoint(x: 13.228, y: 13.485), control1: CGPoint(x: 12.289, y: 10.264), control2: CGPoint(x: 12.459, y: 11.734))
            p.addCurve(to: CGPoint(x: 13.614, y: 13.529), control1: CGPoint(x: 13.356, y: 13.496), control2: CGPoint(x: 13.485, y: 13.510))
            p.addCurve(to: CGPoint(x: 16.940, y: 15.034), control1: CGPoint(x: 14.846, y: 13.695), control2: CGPoint(x: 16.002, y: 14.218))
            p.addCurve(to: CGPoint(x: 19.355, y: 18.534), control1: CGPoint(x: 17.856, y: 15.824), control2: CGPoint(x: 18.684, y: 16.956))
            p.addLine(to: CGPoint(x: 19.355, y: 18.538))
            p.closeSubpath()
            p.move(to: CGPoint(x: 8.199, y: 22.569))
            p.addCurve(to: CGPoint(x: 8.419, y: 22.589), control1: CGPoint(x: 8.272, y: 22.581), control2: CGPoint(x: 8.345, y: 22.589))
            p.addCurve(to: CGPoint(x: 11.579, y: 22.879), control1: CGPoint(x: 9.199, y: 22.613), control2: CGPoint(x: 10.514, y: 22.681))
            p.addCurve(to: CGPoint(x: 15.589, y: 23.934), control1: CGPoint(x: 12.449, y: 23.039), control2: CGPoint(x: 14.172, y: 23.519))
            p.addCurve(to: CGPoint(x: 17.944, y: 22.270), control1: CGPoint(x: 16.672, y: 24.250), control2: CGPoint(x: 17.787, y: 23.386))
            p.addCurve(to: CGPoint(x: 18.669, y: 19.690), control1: CGPoint(x: 18.058, y: 21.456), control2: CGPoint(x: 18.274, y: 20.535))
            p.addLine(to: CGPoint(x: 18.659, y: 19.695))
            p.addCurve(to: CGPoint(x: 16.243, y: 15.846), control1: CGPoint(x: 17.989, y: 17.825), control2: CGPoint(x: 17.137, y: 16.617))
            p.addCurve(to: CGPoint(x: 13.465, y: 14.589), control1: CGPoint(x: 15.460, y: 15.164), control2: CGPoint(x: 14.494, y: 14.727))
            p.addCurve(to: CGPoint(x: 9.625, y: 15.039), control1: CGPoint(x: 11.925, y: 14.373), control2: CGPoint(x: 10.513, y: 14.779))
            p.addCurve(to: CGPoint(x: 8.200, y: 22.570), control1: CGPoint(x: 10.157, y: 17.257), control2: CGPoint(x: 9.993, y: 19.868))
            p.addLine(to: CGPoint(x: 8.199, y: 22.569))
            p.closeSubpath()
            p.move(to: CGPoint(x: 5.533, y: 9.938))
            p.addCurve(to: CGPoint(x: 5.435, y: 10.228), control1: CGPoint(x: 5.510, y: 10.038), control2: CGPoint(x: 5.477, y: 10.135))
            p.addLine(to: CGPoint(x: 2.820, y: 16.059))
            p.addCurve(to: CGPoint(x: 3.133, y: 17.831), control1: CGPoint(x: 2.552, y: 16.657), control2: CGPoint(x: 2.676, y: 17.361))
            p.addLine(to: CGPoint(x: 7.249, y: 22.071))
            p.addCurve(to: CGPoint(x: 8.085, y: 13.771), control1: CGPoint(x: 9.352, y: 18.970), control2: CGPoint(x: 9.045, y: 16.051))
            p.addCurve(to: CGPoint(x: 5.535, y: 9.940), control1: CGPoint(x: 7.357, y: 12.041), control2: CGPoint(x: 6.253, y: 10.690))
            p.addLine(to: CGPoint(x: 5.533, y: 9.938))
            p.closeSubpath()
            p.move(to: CGPoint(x: 9.320, y: 14.010))
            p.addCurve(to: CGPoint(x: 12.065, y: 13.476), control1: CGPoint(x: 9.935, y: 13.827), control2: CGPoint(x: 10.926, y: 13.545))
            p.addCurve(to: CGPoint(x: 11.349, y: 8.899), control1: CGPoint(x: 11.382, y: 11.751), control2: CGPoint(x: 11.217, y: 10.243))
            p.addCurve(to: CGPoint(x: 12.584, y: 4.949), control1: CGPoint(x: 11.503, y: 7.347), control2: CGPoint(x: 12.049, y: 6.052))
            p.addCurve(to: CGPoint(x: 12.912, y: 4.285), control1: CGPoint(x: 12.697, y: 4.714), control2: CGPoint(x: 12.807, y: 4.495))
            p.addCurve(to: CGPoint(x: 13.331, y: 3.425), control1: CGPoint(x: 13.061, y: 3.988), control2: CGPoint(x: 13.200, y: 3.708))
            p.addCurve(to: CGPoint(x: 13.791, y: 2.155), control1: CGPoint(x: 13.548, y: 2.955), control2: CGPoint(x: 13.710, y: 2.540))
            p.addCurve(to: CGPoint(x: 13.777, y: 1.112), control1: CGPoint(x: 13.871, y: 1.775), control2: CGPoint(x: 13.871, y: 1.435))
            p.addCurve(to: CGPoint(x: 13.097, y: 0.052), control1: CGPoint(x: 13.682, y: 0.787), control2: CGPoint(x: 13.480, y: 0.437))
            p.addCurve(to: CGPoint(x: 11.622, y: 0.412), control1: CGPoint(x: 12.577, y: -0.084), control2: CGPoint(x: 12.021, y: 0.052))
            p.addLine(to: CGPoint(x: 6.672, y: 4.864))
            p.addCurve(to: CGPoint(x: 6.159, y: 5.816), control1: CGPoint(x: 6.396, y: 5.112), control2: CGPoint(x: 6.214, y: 5.449))
            p.addLine(to: CGPoint(x: 5.732, y: 8.646))
            p.addCurve(to: CGPoint(x: 9.067, y: 13.357), control1: CGPoint(x: 6.404, y: 9.236), control2: CGPoint(x: 8.060, y: 10.962))
            p.addCurve(to: CGPoint(x: 9.320, y: 14.010), control1: CGPoint(x: 9.157, y: 13.567), control2: CGPoint(x: 9.242, y: 13.787))
            p.addLine(to: CGPoint(x: 9.320, y: 14.010))
            p.closeSubpath()
        let k = min(rect.width, rect.height) / 24
        return p.applying(CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

/// macOS draws a list's chosen row in the system accent (blue); that is switched off for every list in a window,
/// and rows draw their own, in the app's accent color (see `chosen`).
@MainActor enum ListHighlight {
    static func off(in view: NSView?) {
        guard let view else { return }
        if let t = view as? NSTableView, t.selectionHighlightStyle != .none { t.selectionHighlightStyle = .none }
        for v in view.subviews { off(in: v) }
    }
}
extension View {
    /// The chosen row of a list, in the accent color.
    func chosen(_ on: Bool, _ accent: Color) -> some View {
        listRowBackground(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(on ? accent.opacity(0.3) : Color.clear)
            .padding(.horizontal, 8))
    }
}

/// A small menu at the pointer, for a + that offers more than one thing.
@MainActor enum PointerMenu {
    private final class Target: NSObject {
        let actions: [() -> Void]
        init(_ a: [() -> Void]) { actions = a }
        @objc func run(_ sender: NSMenuItem) { actions[sender.tag]() }
    }
    static func show(_ items: [(String, () -> Void)]) {
        let target = Target(items.map(\.1))
        let menu = NSMenu()
        for (i, it) in items.enumerated() {
            let m = NSMenuItem(title: it.0, action: #selector(Target.run(_:)), keyEquivalent: "")
            m.target = target; m.tag = i
            menu.addItem(m)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        withExtendedLifetime(target) {}
    }
}

extension Color {
    /// "#2f6fed" → a color; nil when the string isn't a 6-digit hex color.
    init?(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
    /// An accent: the color as given, except an earth accent, which takes its lighter shade in dark mode.
    static func accent(hex: String) -> Color? {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).lowercased()
        guard let dark = earthAccents[h] else { return Color(hex: hex) }
        return Color(nsColor: NSColor(name: nil) { a in NSColor(hex: a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : h) })
    }
}

/// Reports the window, so the pane headers can sit level with the traffic lights.
struct WindowReader: NSViewRepresentable {
    let onChange: (NSWindow) -> Void
    func makeNSView(context: Context) -> Probe { let p = Probe(); p.onChange = onChange; return p }
    func updateNSView(_ v: Probe, context: Context) { v.onChange = onChange }
    final class Probe: NSView {
        var onChange: ((NSWindow) -> Void)?
        private var observers: [NSObjectProtocol] = []
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for o in observers { NotificationCenter.default.removeObserver(o) }
            observers = []
            if let w = window {
                for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didExitFullScreenNotification,
                             NSWindow.didBecomeKeyNotification] {
                    observers.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.report() }
                    })
                }
            }
            report()
        }
        override func layout() { super.layout(); report() }
        private func report() {
            guard let w = window else { return }
            DispatchQueue.main.async { [weak self] in self?.onChange?(w) }
        }
    }
}

/// A header row: its empty space drags the window, like a title bar.
extension View {
    func dragsWindow() -> some View {
        background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
    }
}

/// Settings, Feedback, the palettes and the editors open in a window of their own above the main one:
/// drag it anywhere by its background; click the main window (or press Esc) and it closes.
@MainActor final class Panels {
    static let shared = Panels()
    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
    private struct Open {
        let panel: NSPanel; let onClose: () -> Void; let observer: NSObjectProtocol; let closing: NSObjectProtocol
        let guardClose: ((@escaping () -> Void) -> Void)?; let delegate: CloseAsker
        var backdrop: NSView? = nil
    }
    /// Behind Settings and Feedback: the main window blurs and dims (as Spotlight's backdrop), fading in and out. A
    /// Gaussian blur of what is there, so the window stays recognizable (a visual-effect material turned it flat gray).
    private func makeBackdrop(over parent: NSWindow) -> NSView? {
        guard let content = parent.contentView else { return nil }
        let cover = NSView(frame: content.bounds)
        cover.autoresizingMask = [.width, .height]
        cover.wantsLayer = true
        cover.layerUsesCoreImageFilters = true
        if let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 5]) {
            cover.layer?.backgroundFilters = [blur]
        }
        cover.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.12).cgColor
        cover.alphaValue = 0
        content.addSubview(cover, positioned: .above, relativeTo: nil)
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.22; c.timingFunction = CAMediaTimingFunction(name: .easeOut); cover.animator().alphaValue = 1 }
        return cover
    }
    /// The red button asks the panel's guard (unsaved changes) before the panel goes.
    final class CloseAsker: NSObject, NSWindowDelegate {
        var ask: (() -> Bool)?
        func windowShouldClose(_ sender: NSWindow) -> Bool { ask?() ?? true }
    }
    private var open: [String: Open] = [:]
    private var order: [String] = []      // the most recently shown last: Esc closes that one first
    var anyOpen: Bool { !open.isEmpty }
    /// Esc with the main window in front while panels are up: the newest one closes (asking first if it guards changes).
    func closeTop() { if let id = order.last(where: { open[$0] != nil }) { request(id) } }

    /// guardClose: called instead of closing at once (a click on the main window, the red button); it calls its
    /// argument when the panel may close (e.g. after Save / Don't Save), or leaves the panel open.
    func show<V: View>(_ id: String, model: AppModel, windowButtons: Bool = false, closeButton: Bool = false, onClose: @escaping () -> Void,
                       guardClose: ((@escaping () -> Void) -> Void)? = nil, @ViewBuilder content: () -> V) {
        close(id, notify: false)
        guard let parent = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible && $0.contentView != nil && $0.canBecomeMain }) else { return }
        let host = NSHostingController(rootView: content()
            .environment(model).tint(model.accent).fontDesign(model.fontDesign).font(.system(size: model.fontSize)))
        host.sizingOptions = [.preferredContentSize]
        let panel = KeyPanel(contentViewController: host)
        panel.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        // Settings and Feedback have the traffic lights (only the red one acts); the quick pickers have none.
        // The citation preview has them too, for its red button (closeButton), without Settings' blurred backdrop.
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = !(windowButtons || closeButton) }
        panel.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        panel.standardWindowButton(.zoomButton)?.isEnabled = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.layoutIfNeeded()
        // Opens in the middle of the main window; from there it can be dragged anywhere. The content's size is only
        // known after layout (before it, the window grew from its bottom-left corner), so size it first, then centre,
        // and centre again once SwiftUI has settled its size, unless it has been moved by then.
        host.view.layoutSubtreeIfNeeded()
        let fit = host.view.fittingSize
        // Never bigger than the window it opens over (it stood out past its top and bottom): at most its size less a margin.
        let room = NSSize(width: parent.frame.width - 40, height: parent.frame.height - 40)
        if fit.width > 50, fit.height > 50 { panel.setContentSize(NSSize(width: min(fit.width, room.width), height: min(fit.height, room.height))) }
        panel.title = ["settings": "Settings", "feedback": "Feedback", "palette": "Search", "cite": "Source"][id] ?? id.capitalized
        func centre() {
            let pf = parent.frame, size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: (pf.midX - size.width / 2).rounded(), y: (pf.midY - size.height / 2).rounded()))
        }
        centre()
        // Settings and Feedback come in gently: the window behind blurs and dims, and the panel fades in while it
        // grows from 96% (it used to appear at once, then jump as it settled its size). The quick pickers just appear.
        let backdrop = windowButtons ? makeBackdrop(over: parent) : nil
        if windowButtons { panel.alphaValue = 0 }
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        let placed = panel.frame.origin
        DispatchQueue.main.async {
            if panel.frame.origin == placed { centre() }
            guard windowButtons else { return }
            let full = panel.frame
            let small = full.insetBy(dx: full.width * 0.02, dy: full.height * 0.02)
            panel.setFrame(small, display: false)
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.22
                c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.0)
                panel.animator().setFrame(full, display: true)
                panel.animator().alphaValue = 1
            }
        }
        DispatchQueue.main.async { ListHighlight.off(in: panel.contentView) }
        // A click on the main window makes it key again: that closes this one (asking first, if it has a guard).
        let obs = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: parent, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.request(id) }
        }
        let asker = CloseAsker()
        if guardClose != nil {
            asker.ask = { [weak self] in self?.request(id); return false }   // closed (or not) by request
        }
        panel.delegate = asker
        // The red traffic light closes it too.
        let closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(id, notify: true) }
        }
        open[id] = Open(panel: panel, onClose: onClose, observer: obs, closing: closing, guardClose: guardClose, delegate: asker,
                        backdrop: backdrop)
        order.removeAll { $0 == id }; order.append(id)
    }

    /// Close, through the panel's guard when it has one.
    func request(_ id: String) {
        guard let o = open[id] else { return }
        if let g = o.guardClose { g { [weak self] in self?.close(id, notify: true) } } else { close(id, notify: true) }
    }

    /// Bring a panel back to the front with the keyboard (after "Cancel").
    func focus(_ id: String) { open[id]?.panel.makeKeyAndOrderFront(nil) }

    func close(_ id: String, notify: Bool = false) {
        guard let o = open.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        NotificationCenter.default.removeObserver(o.observer)
        NotificationCenter.default.removeObserver(o.closing)
        if let b = o.backdrop {   // fade out together: panel and backdrop
            let panel = o.panel
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = 0.15; c.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
                b.animator().alphaValue = 0
            }, completionHandler: {
                b.removeFromSuperview()
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            })
        } else {
            o.panel.parent?.removeChildWindow(o.panel)
            o.panel.orderOut(nil)
        }
        if notify { o.onClose() }
    }
}

/// Tabs as pills, like the Corpus: each a rounded button, the chosen one bold on a lighter fill.
/// ←→ move between them when one has the keyboard. With `compact`, only the chosen tab shows its name and the
/// others their icon (for a narrow pane); `badge` puts a count or a dot after a tab.
struct TabPills: View {
    struct Tab: Identifiable {
        let id: String
        let title: String
        var symbol: String? = nil
        var badge: String? = nil    // a count; "•" for a dot in the accent color
        var help: String? = nil
    }
    let tabs: [Tab]
    @Binding var selection: String
    var compact = false
    var accent: Color = .accentColor
    @FocusState private var focused: String?

    var body: some View {
        HStack(spacing: compact ? 6 : 8) {
            ForEach(tabs) { t in
                let on = t.id == selection
                Button { selection = t.id } label: {
                    HStack(spacing: 5) {
                        if let symbol = t.symbol { Symbol(symbol) }
                        if on || !compact || t.symbol == nil { Text(t.title) }
                        if let b = t.badge {
                            if b == "•" { if !on { Circle().fill(accent).frame(width: 5, height: 5) } }
                            else { Text(b).foregroundStyle(.secondary).monospacedDigit() }
                        }
                    }
                    .font(.system(size: compact ? 12 : 13, weight: on ? .semibold : .regular))
                    .padding(.horizontal, compact ? 10 : 14).padding(.vertical, compact ? 5 : 6)
                    .background(Color.primary.opacity(on ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .focusable()
                .focused($focused, equals: t.id)
                .onKeyPress(.leftArrow) { move(-1) }
                .onKeyPress(.rightArrow) { move(1) }
                .help(t.help ?? t.title)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
    }

    private func move(_ d: Int) -> KeyPress.Result {
        guard let i = tabs.firstIndex(where: { $0.id == selection }) else { return .ignored }
        let j = max(0, min(tabs.count - 1, i + d))
        selection = tabs[j].id
        focused = tabs[j].id
        return .handled
    }
}

/// A small button that is only an icon: the same 18-point square everywhere, so rows of them line up.
/// Under the pointer, anything clickable gets a light grey tile; pressed, a darker one (as in Claude's desktop app).
struct HoverStyle: ButtonStyle {
    var width: CGFloat? = nil      // nil: as wide as the label, with a little room
    var height: CGFloat? = 28      // nil: as tall as the label (several lines of text), with a little room
    var radius: CGFloat = 6
    func makeBody(configuration: Configuration) -> some View {
        HoverBody(label: configuration.label, pressed: configuration.isPressed, width: width, height: height, radius: radius)
    }
    private struct HoverBody<L: View>: View {
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false
        let label: L
        let pressed: Bool
        let width: CGFloat?
        let height: CGFloat?
        let radius: CGFloat
        var body: some View {
            label
                .padding(.horizontal, width == nil ? 7 : 0)
                .padding(.vertical, height == nil ? 4 : 0)
                .frame(width: width, height: height)
                .frame(minWidth: height ?? 0)
                .background(RoundedRectangle(cornerRadius: radius)
                    .fill(Color.primary.opacity(!enabled ? 0 : pressed ? 0.12 : hover ? 0.065 : 0)))
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// The same light grey under the pointer, for things that aren't Buttons (a menu's label, a tile).
private struct HoverHighlight: ViewModifier {
    let radius: CGFloat
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius).fill(Color.primary.opacity(hover ? 0.065 : 0)))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}
extension View {
    func hoverHighlight(radius: CGFloat = 6) -> some View { modifier(HoverHighlight(radius: radius)) }
}

struct IconButton: View {
    let symbol: String
    let help: String
    var tint: Color? = nil
    let action: () -> Void
    init(_ symbol: String, help: String, tint: Color? = nil, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.tint = tint; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Symbol(symbol).foregroundStyle(tint ?? .secondary).frame(width: 18, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(HoverStyle(width: 24, height: 24, radius: 5))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// An icon that is on or off (a pane shown, a source in use): bright on a light tile when on, dimmed when off.
struct ToggleTile<Icon: View>: View {
    let on: Bool
    @ViewBuilder let icon: () -> Icon
    var body: some View {
        icon()
            .foregroundStyle(on ? Color.primary : Color.secondary.opacity(0.6))
            .padding(.horizontal, 6)
            .frame(minWidth: 28, minHeight: 24, maxHeight: 24)   // wider only when it carries a count
            .background(on ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .hoverHighlight()
    }
}

extension View {
    /// A menu shown as its label only (⋯, a voice's name, the model). Plain, so its label keeps the color around it:
    /// the borderless style draws it dimmed in lists, as if it were disabled.
    func plainMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .padding(.horizontal, 3).padding(.vertical, 2).hoverHighlight(radius: 5)
    }
    /// A white field with a hairline border: the question box, a filter, an editor.
    func fieldBox(radius: CGFloat = 10) -> some View {
        background(Surface.field, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Color.primary.opacity(0.12)))
    }
    /// A page in the middle pane: the same margins everywhere, centred, no wider than `maxWidth`.
    func page(maxWidth: CGFloat = 900) -> some View {
        padding(.horizontal, 28).padding(.top, 20)
            .frame(maxWidth: maxWidth, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity)
    }
}

extension NSAlert {
    /// An alert with Hoopoe's icon as chosen in Settings → Appearance (the one in the Dock), not the one it shipped with.
    static func plain() -> NSAlert {
        let a = NSAlert()
        if let icon = NSApp?.applicationIconImage { a.icon = icon }
        return a
    }

    /// A question before an action: the button names the action, taken from the question ("Delete the voice …?" →
    /// Delete, "Go on with another round?" → Go On), with Cancel beside it, which Esc chooses. True for the action.
    static func confirm(_ message: String, _ info: String = "") -> Bool {
        let a = plain()
        a.messageText = message; a.informativeText = info
        let words = message.split(separator: " ").map { String($0).trimmingCharacters(in: .punctuationCharacters) }
        let first = words.first ?? "", second = words.count > 1 ? words[1].lowercased() : ""
        let verbs: Set = ["Delete", "Remove", "Replace", "Clear", "Restore", "Empty", "Stop", "Install", "Reinstall", "Discard", "Save", "Go", "Quit", "Import", "Export", "Reset"]
        var title = verbs.contains(first) ? first : "OK"
        if (first == "Go" && second == "on") || (first == "Save" && second == "anyway") { title += " " + second.capitalized }
        a.addButton(withTitle: title)
        a.addButton(withTitle: "Cancel")   // AppKit gives a button named Cancel the Esc key
        a.buttons.first?.hasDestructiveAction = ["Delete", "Remove", "Replace", "Clear", "Empty", "Discard"].contains(first)
        return a.runModal() == .alertFirstButtonReturn
    }
}

/// Puts text on the clipboard.
@MainActor func copyText(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// A heading inside a list, as an ordinary row: lists in a sidebar give real section headings a fold arrow of their
/// own (on the right, on hover), on top of the one after the name, so Hoopoe doesn't use them.
struct HeadingRow<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .selectionDisabled()
            .listRowBackground(Color.clear)
    }
}

/// A note under a list's rows (the trash's 30 days), not selectable.
struct FootRow<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        content().selectionDisabled().listRowBackground(Color.clear)
    }
}

/// A question that wants a line of text (a name, a rename), laid out like a macOS alert: the icon centred above the
/// question, the field, then the buttons side by side. NSAlert puts the icon on the left as soon as it carries a field
/// (its accessory view), so Hoopoe draws this one itself (0.38.4). ↵ answers OK (⌥↵ a new line in a tall box); Esc,
/// Cancel.
@MainActor enum TextQuestion {
    static func ask(_ message: String, value: String, info: String = "", lines: Int = 1) -> String? {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 200), styleMask: [.titled, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { panel.standardWindowButton($0)?.isHidden = true }
        var answer: String?
        let host = NSHostingController(rootView: TextQuestionView(message: message, info: info, lines: lines, text: value) { a in
            answer = a
            NSApp.stopModal()
        })
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host
        panel.setContentSize(host.view.fittingSize)
        if let w = NSApp.keyWindow ?? NSApp.mainWindow {   // over the window it's about, a little above the middle
            let f = w.frame, s = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: f.midX - s.width / 2, y: f.midY - s.height / 2 + f.height * 0.12))
        } else { panel.center() }
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        guard let t = answer?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}

private struct TextQuestionView: View {
    let message: String
    let info: String
    let lines: Int
    @State var text: String
    let done: (String?) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            Text(message).font(.system(size: 13, weight: .bold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if !info.isEmpty {
                Text(info).font(.system(size: 11)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if lines > 1 {
                    TextField("", text: $text, axis: .vertical).lineLimit(lines...(lines + 8))
                } else {
                    TextField("", text: $text)
                }
            }
            .textFieldStyle(.roundedBorder).focused($focused).onSubmit { done(text) }
            .padding(.top, 2)
            HStack(spacing: 8) {
                Button { done(nil) } label: { Text("Cancel").frame(maxWidth: .infinity) }.keyboardShortcut(.cancelAction)
                Button { done(text) } label: { Text("OK").frame(maxWidth: .infinity) }.keyboardShortcut(.defaultAction)
            }
            .controlSize(.large).padding(.top, 4)
        }
        .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 16)
        .frame(width: lines > 1 ? 340 : 260)
        .onAppear { focused = true }
    }
}
