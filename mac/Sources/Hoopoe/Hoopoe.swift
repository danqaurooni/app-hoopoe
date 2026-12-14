import AppKit
import AVFoundation
import SwiftUI

/// The hoopoe's moving part: the opener at launch. Their layers
/// (one image per feather, one per split tip, the head) are drawn by mac/art/hoopoe.mjs, each on the same square,
/// so they line up; each feather turns about the crest's base.
enum HoopoeArt {
    static func layer(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Layers").flatMap(NSImage.init(contentsOf:))
    }
    /// The opener's bird: seven feathers from (560, 560), in a square from 160 to 920.
    static let openerBase = UnitPoint(x: 400.0 / 760, y: 400.0 / 760)
    static let openerAngles: [Double] = [-82, -55, -29, -2, 25, 51, 78]
    static let opener: [(feather: NSImage?, tip: NSImage?)] = (0..<7).map { (layer("opener-feather-\($0)"), layer("opener-tip-\($0)")) }
    static let openerHead = layer("opener-head")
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
    private static var call: Sound = .opens
    private static let clock = OpenerClock()

    static func show(splitTips: Bool, updated: Bool) {
        let size = NSSize(width: 250, height: 280)
        guard panel == nil, let screen = NSScreen.main else { return }
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .floating; p.isMovable = false; p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        let f = screen.visibleFrame
        p.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.midY - size.height / 2 + f.height * 0.08))
        call = updated ? .updated : .opens
        clock.player = Sounds.shared.opener(call)   // loaded and the audio woken now, before the animation starts
        // The calls in the sound, from its start (measured in the files): three in "opens", four in "updated" (the
        // rising call after an update, the one heard on every test of a new version: until 0.37.2 the bird bobbed only
        // three times to it, so the fourth call fell on a still bird).
        let calls: [Double] = updated ? [0, 0.3, 0.6, 0.91] : [0, 0.3, 0.6]
        p.contentView = NSHostingView(rootView: OpenerView(splitTips: splitTips, calls: calls, state: state, clock: clock,
                                                           over: { finish() }, skip: { finish() }))
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.28; p.animator().alphaValue = 1 }
        panel = p
        hideMainWindow(until: Date().addingTimeInterval(1.5))
        // The animation starts once frames come steadily (OpenerClock); from the first call on, it follows the sound.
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

/// The opener's clock. It starts only once frames come steadily (at launch the app is busy, and frames stall); at
/// 0.6 s the call starts, and from then until it ends the clock is the sound's own position, so a stalled frame can
/// make the picture skip but never fall behind or run ahead of the call.
@MainActor final class OpenerClock {
    var player: AVAudioPlayer?
    private var start: Date?
    private var last: Date?
    private var steady = 0
    private var anchor: (wall: Date, t: Double)?   // the last time read from the sound, and when
    private var called = false

    /// The animation's time at frame `d` (0 until frames are steady).
    func time(at d: Date) -> Double {
        guard let start else {
            if let l = last, d.timeIntervalSince(l) < 0.04 { steady += 1 } else { steady = 0 }
            last = d
            if steady >= 4 { self.start = d }   // four frames in a row, each within 40 ms
            return 0
        }
        if let p = player, called, p.isPlaying {
            anchor = (d, 0.6 + p.currentTime)
            return anchor!.t
        }
        if let a = anchor { return a.t + d.timeIntervalSince(a.wall) }   // after the call: on from where it ended
        let t = d.timeIntervalSince(start)
        if t >= 0.6 && !called {
            called = true
            if let p = player { p.play(); anchor = (d, 0.6) }
        }
        return t
    }
    /// With Reduce Motion: the call at once.
    func callNow() { if !called { called = true; player?.play() } }
}

private struct OpenerView: View {
    let splitTips: Bool
    let calls: [Double]      // the calls in the sound, from its start; the sound starts at 0.6 s
    let state: Opener.State
    let clock: OpenerClock   // the time: the frames', then the sound's
    let over: () -> Void     // the end: the box becomes the window
    let skip: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func easeOut(_ x: Double) -> Double { 1 - pow(1 - min(max(x, 0), 1), 3) }
    /// How far the crest is raised at `t`: a share more on each call, each over 0.22 s.
    private func raised(_ t: Double) -> Double {
        calls.reduce(0.0) { k, c in k + Self.easeOut((t - 0.6 - c) / 0.22) / Double(calls.count) }
    }
    /// The head's bob on each call: down and tilted, then back, over 0.24 s.
    private func bob(_ t: Double) -> Double {
        calls.reduce(0.0) { b, c in let p = (t - 0.6 - c) / 0.24; return b + (p > 0 && p < 1 ? sin(p * .pi) : 0) }
    }
    /// After the last call: when the tips come, the name, the end (3 calls: 1.25, 1.75, 2.7 s, as before).
    private var after: Double { (calls.last ?? 0.6) - 0.6 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: state.morphing ? 10 : 22, style: .continuous)
                .fill(Color(red: 246 / 255, green: 239 / 255, blue: 226 / 255).opacity(0.97))
                .overlay(RoundedRectangle(cornerRadius: state.morphing ? 10 : 22, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
            TimelineView(.animation(paused: state.morphing)) { tl in
                let t = reduceMotion ? 3 : clock.time(at: tl.date)
                let k = raised(t), bb = bob(t)
                let bird = Self.easeOut(t / 0.45), name = Self.easeOut((t - 1.75 - after) / 0.45)
                VStack(spacing: 0) {
                    ZStack {
                        ForEach(0..<7, id: \.self) { i in
                            let l = HoopoeArt.opener[i], ang = HoopoeArt.openerAngles[i]
                            let tipIn = Self.easeOut((t - 1.25 - after - Double(i) * 0.06) / 0.3)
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
                    .rotationEffect(.degrees(-4 * bb), anchor: HoopoeArt.openerBase)
                    .offset(y: 3 * bb + 9 * (1 - bird))
                    .opacity(bird)
                    Text("Hoopoe").font(.system(size: 24, weight: .semibold)).foregroundStyle(Color(red: 0.23, green: 0.17, blue: 0.13))
                        .opacity(name).offset(y: 4 * (1 - name) - 4)
                }
                // The end, on the same clock (the call is the clock's own, at 0.6 s).
                .onChange(of: t >= 2.7 + after) { _, now in if now && !reduceMotion { over() } }
            }
            .opacity(state.morphing ? 0 : 1)
        }
        .onAppear {
            if reduceMotion {   // no movement: the call at once, and the box goes a little later
                clock.callNow()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { over() }
            }
        }
        .animation(.easeOut(duration: 0.12), value: state.morphing)
        .frame(maxWidth: .infinity, maxHeight: .infinity)   // stretches with the box as it becomes the window
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        .help("Click to skip")
    }
}
