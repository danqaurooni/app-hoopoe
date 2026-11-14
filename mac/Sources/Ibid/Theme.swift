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

/// Other apps' icons, read from the apps themselves.
enum AppIcons {
    /// Obsidian's own icon, for the Vault; nil when Obsidian isn't installed.
    @MainActor static let obsidian: NSImage? = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "md.obsidian")
        .map { NSWorkspace.shared.icon(forFile: $0.path) }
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
    private struct Open { let panel: NSPanel; let onClose: () -> Void; let observer: NSObjectProtocol }
    private var open: [String: Open] = [:]

    func show<V: View>(_ id: String, model: AppModel, onClose: @escaping () -> Void, @ViewBuilder content: () -> V) {
        close(id, notify: false)
        guard let parent = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible && $0.contentView != nil && $0.canBecomeMain }) else { return }
        let host = NSHostingController(rootView: content()
            .environment(model).tint(model.accent).fontDesign(model.fontDesign).font(.system(size: model.fontSize)))
        host.sizingOptions = [.preferredContentSize]
        let panel = KeyPanel(contentViewController: host)
        panel.styleMask = [.titled, .closable, .fullSizeContentView]
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = true }
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.layoutIfNeeded()
        let pf = parent.frame, size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: pf.midX - size.width / 2, y: min(pf.maxY - size.height - 40, pf.midY - size.height / 2 + pf.height * 0.08)))
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        // A click on the main window makes it key again: that closes this one.
        let obs = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: parent, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(id, notify: true) }
        }
        open[id] = Open(panel: panel, onClose: onClose, observer: obs)
    }

    func close(_ id: String, notify: Bool = false) {
        guard let o = open.removeValue(forKey: id) else { return }
        NotificationCenter.default.removeObserver(o.observer)
        o.panel.parent?.removeChildWindow(o.panel)
        o.panel.orderOut(nil)
        if notify { o.onClose() }
    }
}
