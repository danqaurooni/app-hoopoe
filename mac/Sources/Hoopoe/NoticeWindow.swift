import AppKit
import SwiftUI

/// The app's notes ("Exported…", "Moved to the trash", progress, errors) in a window of their own, kept in the main
/// window's chosen corner (Settings → Appearance) and above every other Hoopoe window: Settings, palettes, the
/// citation preview. It floats only while Hoopoe is the active app, and is just as big as the notes it shows, so
/// clicks elsewhere reach the windows beneath.
@MainActor final class NoticeWindow {
    static let shared = NoticeWindow()
    private var panel: NSPanel?
    private var host: NSHostingView<AnyView>?
    private weak var main: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var size = CGSize.zero
    private weak var model: AppModel?

    /// The main window: called whenever it is reported (WindowReader).
    func attach(to window: NSWindow, model: AppModel) {
        self.model = model
        guard window !== main else { return }
        main = window
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification]
            .map { NotificationCenter.default.addObserver(forName: $0, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.place() }
            } }
        build()
    }

    private func build() {
        guard panel == nil, let model else { return }
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false                 // each note draws its own
        p.level = .floating                 // above Settings and the palettes
        p.hidesOnDeactivate = true          // but not above other apps
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        let view = NSHostingView(rootView: AnyView(
            NoticeColumn()
                .padding(14)                // room for the shadows
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] s in self?.resized(s) }
                .environment(model)
        ))
        p.contentView = view
        panel = p; host = view
    }

    private func resized(_ s: CGSize) { size = s; place() }

    /// Size and corner from the notes and the setting; shown only while there are notes and the main window is on screen.
    func place() {
        guard let panel, let main, let model else { return }
        let empty = model.notices.isEmpty || size.width < 30 || size.height < 30
        guard !empty, main.isVisible, !main.isMiniaturized else { panel.orderOut(nil); return }
        let f = main.frame, pos = model.noticePosition
        let inset = pos.hasPrefix("top") ? model.ribbon + 8 - 14 : 36 - 14   // the 14 is the shadow room
        let x = pos.hasSuffix("left") ? f.minX + 12 - 14 : f.maxX - 12 + 14 - size.width
        let y = pos.hasPrefix("top") ? f.maxY - inset - size.height : f.minY + inset
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        if !panel.isVisible { panel.orderFront(nil) }
    }
}

/// The notes, 360 points wide at most, against the side of the corner they sit in.
private struct NoticeColumn: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        NoticesView().frame(width: 360, alignment: model.noticePosition.hasSuffix("left") ? .leading : .trailing)
            .tint(model.accent)       // a window of its own: the main one's tint doesn't reach it
    }
}
