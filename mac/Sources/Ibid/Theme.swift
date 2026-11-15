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

/// The icons of the kinds of things in the sidebar (and in Recents and Pinned).
enum KindIcon {
    static let conversation = "bubble.left.and.bubble.right"
    static let voice = "person.wave.2"
    static let context = "ibid.web"   // drawn by Ibid. (WebGlyph): Apple has no spider web
    static let skill = "sparkles"
}

/// An icon by name: Apple's symbols, plus the ones Ibid. draws itself ("ibid.web").
struct Symbol: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        if name == "ibid.web" { WebGlyph() } else { Image(systemName: name) }
    }
}

/// Contexts: a spider web hanging from a corner, drawn as a line icon to sit with Apple's symbols.
struct WebGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 16
            let o = CGPoint(x: 1.5 * s, y: 1.5 * s), R = 13.0 * s
            let angles = [0.0, 22.5, 45.0, 67.5, 90.0].map { $0 * .pi / 180 }
            func at(_ r: CGFloat, _ a: Double) -> CGPoint { CGPoint(x: o.x + r * CGFloat(cos(a)), y: o.y + r * CGFloat(sin(a))) }
            var p = Path()
            for a in angles { p.move(to: o); p.addLine(to: at(R, a)) }
            for k in 1...3 {
                let r = R * CGFloat(k) / 3.4
                p.move(to: at(r, angles[0]))
                for a in angles.dropFirst() { p.addLine(to: at(r, a)) }
            }
            ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: max(1, 0.85 * s), lineCap: .round, lineJoin: .round))
        }
        .frame(width: 16, height: 16)
    }
}

/// The Vault: Obsidian's faceted stone, drawn as a line icon to sit with the other symbols.
struct VaultGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 16
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            var outline = Path()
            outline.addLines([pt(6.2, 1), pt(11.6, 4.2), pt(12.8, 10.4), pt(9, 15), pt(4, 12.8), pt(3.2, 7)])
            outline.closeSubpath()
            var facets = Path()
            facets.addLines([pt(6.2, 1), pt(7.6, 8.2), pt(9, 15)])
            facets.move(to: pt(3.2, 7)); facets.addLine(to: pt(7.6, 8.2)); facets.addLine(to: pt(12.8, 10.4))
            let style = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
            ctx.stroke(outline, with: .foreground, style: style)
            ctx.stroke(facets, with: .foreground, style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 16, height: 16)
    }
}

/// macOS draws a list's chosen row in the system accent (blue); that is switched off for every list in a window,
/// and rows draw their own, in the app's accent colour (see `chosen`).
@MainActor enum ListHighlight {
    static func off(in view: NSView?) {
        guard let view else { return }
        if let t = view as? NSTableView, t.selectionHighlightStyle != .none { t.selectionHighlightStyle = .none }
        for v in view.subviews { off(in: v) }
    }
}
extension View {
    /// The chosen row of a list, in the accent colour.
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
    /// "#2f6fed" → a colour; nil when the string isn't a 6-digit hex colour.
    init?(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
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

/// The app icon, drawn like the bundled one (a rounded tile, two rules, "Ibid."), in any colour and interface font.
struct AppIconView: View {
    let color: Color
    let font: String

    var body: some View {
        let wordmark: Font = switch font {
        case "system": .system(size: 168, weight: .medium)
        case "rounded": .system(size: 168, weight: .medium, design: .rounded)
        case "mono": .system(size: 140, weight: .medium, design: .monospaced)
        default: NSFont(name: "EBGaramond-Medium", size: 180) != nil ? .custom("EBGaramond-Medium", size: 180) : .system(size: 176, weight: .medium, design: .serif)
        }
        let cream = Color(red: 0.965, green: 0.953, blue: 0.925)
        ZStack {
            RoundedRectangle(cornerRadius: 186, style: .continuous)
                .fill(color)
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.28), radius: 12, y: 10)
            VStack(spacing: 46) {
                Rectangle().fill(cream).frame(width: 346, height: 7)
                Text("Ibid.").font(wordmark).tracking(font == "mono" ? 10 : 21).foregroundStyle(cream).padding(.leading, 21).offset(y: -4)
                Rectangle().fill(cream).frame(width: 346, height: 7)
            }
        }
        .frame(width: 1024, height: 1024)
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
    private struct Open { let panel: NSPanel; let onClose: () -> Void; let observer: NSObjectProtocol; let closing: NSObjectProtocol }
    private var open: [String: Open] = [:]

    func show<V: View>(_ id: String, model: AppModel, windowButtons: Bool = false, onClose: @escaping () -> Void, @ViewBuilder content: () -> V) {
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
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = !windowButtons }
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
        if fit.width > 50, fit.height > 50 { panel.setContentSize(fit) }
        func centre() {
            let pf = parent.frame, size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: (pf.midX - size.width / 2).rounded(), y: (pf.midY - size.height / 2).rounded()))
        }
        centre()
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        let placed = panel.frame.origin
        DispatchQueue.main.async { if panel.frame.origin == placed { centre() } }
        DispatchQueue.main.async { ListHighlight.off(in: panel.contentView) }
        // A click on the main window makes it key again: that closes this one.
        let obs = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: parent, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(id, notify: true) }
        }
        // The red traffic light closes it too.
        let closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(id, notify: true) }
        }
        open[id] = Open(panel: panel, onClose: onClose, observer: obs, closing: closing)
    }

    func close(_ id: String, notify: Bool = false) {
        guard let o = open.removeValue(forKey: id) else { return }
        NotificationCenter.default.removeObserver(o.observer)
        NotificationCenter.default.removeObserver(o.closing)
        o.panel.parent?.removeChildWindow(o.panel)
        o.panel.orderOut(nil)
        if notify { o.onClose() }
    }
}

/// A heading inside a list, as an ordinary row: lists in a sidebar give real section headings a fold arrow of their
/// own (on the right, on hover), on top of the one after the name, so Ibid. doesn't use them.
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
