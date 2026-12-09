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

/// Faint, in the lower right corner behind the conversation (Settings → Appearance → Background). While Hodhod is
/// thinking a breeze blows through it: the feathers sway together, the outer ones a little later and further; when
/// the answer comes each feather settles from wherever it is. Still when macOS's Reduce Motion is on.
struct CornerCrest: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Local private var swayStart: Date? = nil
    @Local private var settleStart: Date? = nil
    @Local private var settleFrom: [Double] = []

    private static let n = 9, period = 2.2, settleTime = 0.7

    /// One feather's lean at time `t` into the breeze: out to 3–7°, back past rest to −1 to −2.5°, then rest.
    private static func sway(_ i: Int, _ t: Double) -> Double {
        let mid = Double(n - 1) / 2, d = abs(Double(i) - mid) / mid
        let t = t - d * 0.26
        guard t > 0 else { return 0 }
        let p = t.truncatingRemainder(dividingBy: period) / period
        let out = 3 + d * 4, back = -(1 + d * 1.5)
        func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }
        if p < 0.45 { return out * ease(p / 0.45) }
        if p < 0.8 { return out + (back - out) * ease((p - 0.45) / 0.35) }
        return back * (1 - ease((p - 0.8) / 0.2))
    }
    private func angles(at now: Date) -> [Double] {
        if let s = swayStart { return (0..<Self.n).map { Self.sway($0, now.timeIntervalSince(s)) } }
        if let s = settleStart, settleFrom.count == Self.n {
            let p = min(1, now.timeIntervalSince(s) / Self.settleTime), k = 1 - pow(1 - p, 3)
            return settleFrom.map { $0 * (1 - k) }
        }
        return Array(repeating: 0, count: Self.n)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: swayStart == nil && settleStart == nil)) { tl in
            let a = angles(at: tl.date)
            ZStack {
                ForEach(0..<Self.n, id: \.self) { i in
                    let l = HoopoeArt.corner[i]
                    ZStack {
                        if let f = l.feather { Image(nsImage: f).resizable() }
                        if model.splitTips, let t = l.tip { Image(nsImage: t).resizable() }
                    }
                    .rotationEffect(.degrees(a[i]), anchor: HoopoeArt.cornerBase)
                }
            }
            .frame(width: 330, height: 330)
        }
        .opacity(scheme == .dark ? 0.12 : 0.14)
        .offset(x: 40, y: 60)   // the base below the window's edge, as in the prototype
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: model.showsBusy, initial: true) { _, busy in
            if busy, !reduceMotion {
                swayStart = Date(); settleStart = nil
            } else if swayStart != nil {
                settleFrom = angles(at: Date()); settleStart = Date(); swayStart = nil
                let started = settleStart
                Task { try? await Task.sleep(for: .seconds(Self.settleTime + 0.05)); if settleStart == started { settleStart = nil } }
            }
        }
    }
}

// MARK: - The opener

/// At each launch a small box in the middle of the screen, over whatever is there: the hoopoe calls three times,
/// bobbing its head and raising its crest a third at a time; on the last call its split tips appear; then its
/// name; then the box goes. About three seconds; a click skips it. The first launch of a new version plays the
/// rising call (Updated) instead of the three calls.
@MainActor enum Opener {
    private static var panel: NSPanel?

    static func show(splitTips: Bool, updated: Bool) {
        let size = NSSize(width: 250, height: 280)
        guard panel == nil, let screen = NSScreen.main else { return }
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .floating; p.isMovable = false; p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        let f = screen.visibleFrame
        p.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.midY - size.height / 2 + f.height * 0.08))
        p.contentView = NSHostingView(rootView: OpenerView(splitTips: splitTips, start: Date(), close: close)
            .frame(width: size.width, height: size.height))
        p.alphaValue = 1
        p.orderFrontRegardless()
        panel = p
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        Task {
            try? await Task.sleep(for: .milliseconds(reduce ? 150 : 600))
            Sounds.shared.play(updated ? .updated : .opens)
            try? await Task.sleep(for: .milliseconds(reduce ? 1150 : 2200))
            close()
        }
    }
    static func close() {
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; p.animator().alphaValue = 0 }) { p.orderOut(nil) }
    }
}

private struct OpenerView: View {
    let splitTips: Bool
    let start: Date
    let close: () -> Void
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
        TimelineView(.animation) { tl in
            let t = reduceMotion ? 3 : tl.date.timeIntervalSince(start)
            let k = Self.raised(t), bob = Self.bob(t)
            let appear = Self.easeOut(t / 0.28), bird = Self.easeOut(t / 0.45), name = Self.easeOut((t - 1.75) / 0.45)
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(red: 246 / 255, green: 239 / 255, blue: 226 / 255).opacity(0.97))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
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
            .scaleEffect(0.92 + 0.08 * appear)
            .opacity(appear)
        }
        .contentShape(Rectangle())
        .onTapGesture { close() }
        .help("Click to skip")
    }
}
