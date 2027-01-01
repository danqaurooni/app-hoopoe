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
    /// A voice: its name in a question, and its icon while someone other than Hoopoe answers.
    static let voice = Color(nsColor: voiceTint)
    static let voiceTint = NSColor(name: nil) { NSColor(hex: $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "9FC4B7" : "3F7A69") }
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

/// The accent everywhere (Settings → Appearance): nothing in Hoopoe is blue unless the accent is.
@MainActor enum Accent {
    private(set) static var now = NSColor.controlAccentColor
    /// A field's selected words.
    static var selection: [NSAttributedString.Key: Any] { [.backgroundColor: now.withAlphaComponent(0.3)] }

    static func set(_ c: Color) {
        now = NSColor(c)
        guard let s = now.usingColorSpace(.sRGB) else { return }
        // What macOS draws itself (a menu's highlighted row, the ring round a field, an alert's button) takes no color of
        // ours, only one of the system's eight: the nearest, for Hoopoe alone. macOS reads it as an app starts.
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        s.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
        let steps: [(CGFloat, Int)] = [(0.03, 0), (0.115, 1), (0.19, 2), (0.46, 3), (0.70, 4), (0.84, 5), (0.95, 6), (2, 0)]
        let near = sat < 0.12 ? -1 : steps.first { h < $0.0 }?.1 ?? 4
        let light = [s.redComponent, s.greenComponent, s.blueComponent].map { String(format: "%.6f", 1 - (1 - $0) * 0.35) }
        let d = UserDefaults.standard, words = light.joined(separator: " ") + " Other"
        if d.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleAccentColor"] as? Int != near { d.set(near, forKey: "AppleAccentColor") }
        if d.string(forKey: "AppleHighlightColor") != words { d.set(words, forKey: "AppleHighlightColor") }
    }
}

/// A window's or popover's own root: the accent of now, not of when it opened.
struct Tinted: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View { content.tint(model.accent) }
}

/// A button that is only words, in the accent (SwiftUI's .link is always the system's blue).
struct WordsStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.tint).opacity(configuration.isPressed ? 0.6 : 1).contentShape(Rectangle())
    }
}

/// A checkbox in the accent (the system's own takes only the system's colors).
struct TickStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3.5).fill(c.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Surface.field))
                    RoundedRectangle(cornerRadius: 3.5).strokeBorder(Color.primary.opacity(c.isOn ? 0 : 0.25))
                    if c.isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
                }
                .frame(width: 14, height: 14).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                c.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

/// The icons of the kinds of things Hoopoe keeps.
enum KindIcon {
    static let conversation = "bubble.left.and.bubble.right"
    static let voice = "person.wave.2"
    static let context = "hoopoe.books"   // drawn by Hoopoe (BooksGlyph): lying down, so not the Corpus's standing books
    static let skill = "sparkles"
}

/// An icon by name: Apple's symbols, plus the ones Hoopoe draws itself ("hoopoe.books").
struct Symbol: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        if name == "hoopoe.books" { BooksGlyph().stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)).frame(width: 16, height: 16) }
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

/// Scopes: three books in a pile, their spines banded, of uneven lengths (ribbon options, icon 2).
struct BooksGlyph: Shape {
    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 16
        var p = Path()
        for (x, y, w, h) in [(2.8, 2.6, 9.4, 3.4), (4.2, 6.0, 9.8, 3.4), (1.8, 9.4, 11.4, 3.9)] {
            p.addRoundedRect(in: CGRect(x: r.minX + x * k, y: r.minY + y * k, width: w * k, height: h * k), cornerSize: CGSize(width: 0.8 * k, height: 0.8 * k))
        }
        for (x, y, h) in [(5.0, 2.6, 3.4), (11.6, 6.0, 3.4), (4.2, 9.4, 3.9), (6.0, 9.4, 3.9)] {
            p.move(to: CGPoint(x: r.minX + x * k, y: r.minY + y * k)); p.addLine(to: CGPoint(x: r.minX + x * k, y: r.minY + (y + h) * k))
        }
        return p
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
        NSAnimationContext.runAnimationGroup { c in c.duration = Motion.t(0.22); c.timingFunction = CAMediaTimingFunction(name: .easeOut); cover.animator().alphaValue = 1 }
        return cover
    }
    private var open: [String: Open] = [:]
    private var order: [String] = []      // the most recently shown last: Esc closes that one first
    var anyOpen: Bool { !open.isEmpty }
    /// Esc with the main window in front while panels are up: the newest one closes.
    func closeTop() { if let id = order.last(where: { open[$0] != nil }) { request(id) } }

    func show<V: View>(_ id: String, model: AppModel, windowButtons: Bool = false, closeButton: Bool = false, onClose: @escaping () -> Void,
                       @ViewBuilder content: () -> V) {
        close(id, notify: false)
        guard let parent = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible && $0.contentView != nil && $0.canBecomeMain }) else { return }
        let host = NSHostingController(rootView: content()
            .modifier(Tinted()).environment(model).fontDesign(model.fontDesign).font(.system(size: model.fontSize)))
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
                c.duration = Motion.t(0.22)
                c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.0)
                panel.animator().setFrame(full, display: true)
                panel.animator().alphaValue = 1
            }
        }
        DispatchQueue.main.async { ListHighlight.off(in: panel.contentView) }
        // A click on the main window makes it key again: that closes this one.
        let obs = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: parent, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.request(id) }
        }
        // The red traffic light closes it too.
        let closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(id, notify: true) }
        }
        open[id] = Open(panel: panel, onClose: onClose, observer: obs, closing: closing, backdrop: backdrop)
        order.removeAll { $0 == id }; order.append(id)
    }

    func request(_ id: String) { close(id, notify: true) }

    func close(_ id: String, notify: Bool = false) {
        guard let o = open.removeValue(forKey: id) else { return }
        o.panel.makeFirstResponder(nil)      // a box being typed in is left, which saves it
        order.removeAll { $0 == id }
        NotificationCenter.default.removeObserver(o.observer)
        NotificationCenter.default.removeObserver(o.closing)
        if let b = o.backdrop {   // fade out together: panel and backdrop
            let panel = o.panel
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = Motion.t(0.15); c.timingFunction = CAMediaTimingFunction(name: .easeIn)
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
        let verbs: Set = ["Delete", "Remove", "Replace", "Clear", "Restore", "Empty", "Stop", "Install", "Reinstall", "Discard", "Save", "Go", "Quit", "Import", "Export", "Reset", "Drop", "Start"]
        var title = verbs.contains(first) ? first : "OK"
        if (first == "Go" && second == "on") || (first == "Save" && second == "anyway") { title += " " + second.capitalized }
        a.addButton(withTitle: title)
        a.addButton(withTitle: "Cancel")   // AppKit gives a button named Cancel the Esc key
        let destroys = ["Delete", "Remove", "Replace", "Clear", "Empty", "Discard"].contains(first)
        a.buttons.first?.hasDestructiveAction = destroys
        if !destroys { a.buttons.first?.bezelColor = Accent.now }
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
        }.tint(Color(nsColor: Accent.now)))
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
                Button { done(text) } label: { Text("OK").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large).padding(.top, 4)
        }
        .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 16)
        .frame(width: lines > 1 ? 340 : 260)
        .onAppear { focused = true }
    }
}
