import AppKit
import SwiftUI

/// The hoopoe's moving parts: the crest in the corner of the conversation, and the opener at launch. Their layers
/// (one image per feather, one per split tip, the head) are drawn by mac/art/hoopoe.mjs, each on the same square,
/// so they line up; each feather turns about the crest's base.
enum HoopoeArt {
    static func layer(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Layers").flatMap(NSImage.init(contentsOf:))
    }
    /// The corner crest: nine feathers from a base at (512, 900) of 1024.
    static let cornerBase = UnitPoint(x: 512.0 / 1024, y: 900.0 / 1024)
    static let corner: [(feather: NSImage?, tip: NSImage?)] = (0..<9).map { (layer("corner-feather-\($0)"), layer("corner-tip-\($0)")) }
    /// The opener's bird: seven feathers from (560, 560), in a square from 160 to 920.
    static let openerBase = UnitPoint(x: 400.0 / 760, y: 400.0 / 760)
    static let openerAngles: [Double] = [-82, -55, -29, -2, 25, 51, 78]
    static let opener: [(feather: NSImage?, tip: NSImage?)] = (0..<7).map { (layer("opener-feather-\($0)"), layer("opener-tip-\($0)")) }
    static let openerHead = layer("opener-head")
}

// MARK: - The crest in the corner

/// Faint, in the lower right corner behind the conversation (Settings → Appearance → Background). It breathes while
/// Hodhod is idle: the crest opens and closes by a hair, once every 7 seconds. While Hodhod is thinking a breeze
/// takes over: the feathers sway together, the outer ones a little later and further (3–7°, every 2.2 s). Each
/// hands over to the other gradually (about 0.7 s), so neither starts or stops dead. Still with Reduce Motion.
struct CornerCrest: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Local private var breezeStart = Date()           // when the current (or last) breeze began
    @Local private var blendFrom = 0.0               // 1: all breeze; 0: all breathing
    @Local private var blendTo = 0.0
    @Local private var blendAt = Date()

    private static let n = 9
    /// Settings → Appearance → Crest size.
    private var size: CGFloat { ["large": 400, "larger": 480][model.crestSize] ?? 560 }

    /// One feather's lean in the breeze at `t`: out to 3–7°, back past rest to −1 to −2.5°, then rest.
    private static func breeze(_ i: Int, _ t: Double) -> Double {
        let mid = Double(n - 1) / 2, d = abs(Double(i) - mid) / mid
        let t = t - d * 0.26
        guard t > 0 else { return 0 }
        let p = t.truncatingRemainder(dividingBy: 2.2) / 2.2, out = 3 + d * 4, back = -(1 + d * 1.5)
        func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }
        if p < 0.45 { return out * ease(p / 0.45) }
        if p < 0.8 { return out + (back - out) * ease((p - 0.45) / 0.35) }
        return back * (1 - ease((p - 0.8) / 0.2))
    }
    /// Breathing: the feathers spread from the middle and gather again, the outer ones furthest (up to 1.3°).
    private static func breath(_ i: Int, _ t: Double) -> Double {
        let mid = Double(n - 1) / 2, side = Double(i) < mid ? -1.0 : Double(i) > mid ? 1.0 : 0, d = abs(Double(i) - mid) / mid
        return side * d * 1.3 * sin(t * 2 * .pi / 7)
    }
    private func blend(at now: Date) -> Double {
        blendTo + (blendFrom - blendTo) * exp(-now.timeIntervalSince(blendAt) / 0.25)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion)) { tl in
            let now = tl.date, b = blend(at: now)
            let tb = now.timeIntervalSince(breezeStart), tr = now.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<Self.n, id: \.self) { i in
                    let l = HoopoeArt.corner[i]
                    let a = reduceMotion ? 0 : Self.breeze(i, tb) * b + Self.breath(i, tr) * (1 - b)
                    ZStack {
                        if let f = l.feather { Image(nsImage: f).resizable() }
                        if model.splitTips, let t = l.tip { Image(nsImage: t).resizable() }
                    }
                    .rotationEffect(.degrees(a), anchor: HoopoeArt.cornerBase)
                }
            }
            .frame(width: size, height: size)
        }
        .opacity(scheme == .dark ? 0.11 : 0.13)
        .offset(x: size * 0.1, y: size * 0.13)   // the base below the window's edge
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: model.showsBusy, initial: true) { _, busy in
            let now = Date()
            blendFrom = blend(at: now); blendTo = busy ? 1 : 0; blendAt = now
            if busy { breezeStart = now }
        }
    }
}

// MARK: - The opener

/// At each launch, before the window: a small box in the middle of the screen, over whatever is there. The hoopoe
/// calls three times, bobbing its head and raising its crest a third at a time; on the last call its split tips
/// appear; then its name. Then the box becomes the window: the bird and name fade, the box stretches to the window's
/// frame, and the window shows through it. About three seconds; a click goes straight to the window. The first
/// launch of a new version plays the rising call (Updated) instead of the three calls.
@MainActor enum Opener {
    @Observable final class State { var morphing = false }
    private static var panel: NSPanel?
    private static let state = State()
    private static var hidden: NSWindow?    // the main window, kept out of sight until the box becomes it
    private static var done = false

    static func show(splitTips: Bool, updated: Bool) {
        let size = NSSize(width: 250, height: 280)
        guard panel == nil, let screen = NSScreen.main else { return }
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .floating; p.isMovable = false; p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        let f = screen.visibleFrame
        p.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.midY - size.height / 2 + f.height * 0.08))
        p.contentView = NSHostingView(rootView: OpenerView(splitTips: splitTips, start: Date(), state: state, skip: { finish() }))
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.28; p.animator().alphaValue = 1 }
        panel = p
        hideMainWindow(until: Date().addingTimeInterval(1.5))
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        Task {
            try? await Task.sleep(for: .milliseconds(reduce ? 150 : 600))
            if !done { Sounds.shared.play(updated ? .updated : .opens) }
            try? await Task.sleep(for: .milliseconds(reduce ? 1150 : 2100))
            finish()
        }
    }

    /// SwiftUI makes the main window a moment after launch: hide it as soon as it exists, until the box becomes it.
    private static func hideMainWindow(until deadline: Date) {
        if done { return }
        if let w = NSApp.windows.first(where: { !($0 is NSPanel) && $0.canBecomeMain && $0.contentView != nil }) {
            w.alphaValue = 0; hidden = w; return
        }
        guard Date() < deadline else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { hideMainWindow(until: deadline) }
    }

    /// The box becomes the window (or, with Reduce Motion or no window to become, simply fades).
    static func finish() {
        guard !done, let p = panel else { return }
        done = true
        let w = hidden ?? NSApp.windows.first(where: { !($0 is NSPanel) && $0.canBecomeMain && $0.contentView != nil })
        let showWindow = {
            guard let w else { return }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; w.animator().alphaValue = 1 }
            w.makeKeyAndOrderFront(nil)
        }
        let closeBox = { (delay: Double) in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; p.animator().alphaValue = 0 }) { p.orderOut(nil); panel = nil }
            }
        }
        guard let w, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { showWindow(); closeBox(0); return }
        state.morphing = true   // the bird and the name fade; the box's corners tighten
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.38
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.2, 1)
            p.animator().setFrame(w.frame, display: true)
        }) {
            showWindow()
            closeBox(0.12)
        }
    }
}

private struct OpenerView: View {
    let splitTips: Bool
    let start: Date
    let state: Opener.State
    let skip: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func easeOut(_ x: Double) -> Double { 1 - pow(1 - min(max(x, 0), 1), 3) }
    /// How far the crest is raised at `t`: a third more on each call (0.6, 0.9, 1.2 s), each over 0.22 s.
    private static func raised(_ t: Double) -> Double {
        (0..<3).reduce(0.0) { k, i in k + easeOut((t - 0.6 - Double(i) * 0.3) / 0.22) / 3 }
    }
    /// The head's bob on each call: down and tilted, then back, over 0.24 s.
    private static func bob(_ t: Double) -> Double {
        (0..<3).reduce(0.0) { b, i in let p = (t - 0.6 - Double(i) * 0.3) / 0.24; return b + (p > 0 && p < 1 ? sin(p * .pi) : 0) }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: state.morphing ? 10 : 22, style: .continuous)
                .fill(Color(red: 246 / 255, green: 239 / 255, blue: 226 / 255).opacity(0.97))
                .overlay(RoundedRectangle(cornerRadius: state.morphing ? 10 : 22, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
            TimelineView(.animation(paused: state.morphing)) { tl in
                let t = reduceMotion ? 3 : tl.date.timeIntervalSince(start)
                let k = Self.raised(t), bob = Self.bob(t)
                let bird = Self.easeOut(t / 0.45), name = Self.easeOut((t - 1.75) / 0.45)
                VStack(spacing: 0) {
                    ZStack {
                        ForEach(0..<7, id: \.self) { i in
                            let l = HoopoeArt.opener[i], ang = HoopoeArt.openerAngles[i]
                            let tipIn = Self.easeOut((t - 1.25 - Double(i) * 0.06) / 0.3)
                            ZStack {
                                if let f = l.feather { Image(nsImage: f).resizable() }
                                if splitTips, let tp = l.tip { Image(nsImage: tp).resizable().opacity(tipIn) }
                            }
                            // folded, the feathers lie back along the head; each call raises them a third
                            .scaleEffect(0.55 + 0.45 * k, anchor: HoopoeArt.openerBase)
                            .rotationEffect(.degrees((88 - ang) * (1 - k)), anchor: HoopoeArt.openerBase)
                        }
                        if let h = HoopoeArt.openerHead { Image(nsImage: h).resizable() }
                    }
                    .frame(width: 170, height: 170)
                    .rotationEffect(.degrees(-4 * bob), anchor: HoopoeArt.openerBase)
                    .offset(y: 3 * bob + 9 * (1 - bird))
                    .opacity(bird)
                    Text("Hodhod").font(.system(size: 24, weight: .semibold)).foregroundStyle(Color(red: 0.23, green: 0.17, blue: 0.13))
                        .opacity(name).offset(y: 4 * (1 - name) - 4)
                }
            }
            .opacity(state.morphing ? 0 : 1)
        }
        .animation(.easeOut(duration: 0.12), value: state.morphing)
        .frame(maxWidth: .infinity, maxHeight: .infinity)   // stretches with the box as it becomes the window
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        .help("Click to skip")
    }
}
