import AppKit
import AVFoundation
import CoreAudio
import SwiftUI

/// The hoopoe's moving part: the opener at launch. Its layers (the body, each crest feather, each feather's orange
/// tip) are drawn by mac/art/hoopoe.mjs on the same 1024 square, so they line up; each feather turns about its own
/// root on the crown (0.44.49: the one-line bird).
enum HoopoeArt {
    static func layer(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Layers").flatMap(NSImage.init(contentsOf:))
    }
    // from `node mac/art/hoopoe.mjs` (its first line of output), in 1024ths of the square
    static let roots: [UnitPoint] = [(353.2, 557), (377.6, 528.2), (410.5, 509.8), (447.8, 504), (484.7, 511.7)].map { UnitPoint(x: $0.0 / 1024, y: $0.1 / 1024) }
    static let open: [Double] = [-48, -30, -12, 6, 24]      // each feather's angle when open (0 = up)
    static let fold: [Double] = [-100, -94, -88, -82, -76]  // folded: lying back along the head
    static let bobAnchor = UnitPoint(x: 445.0 / 1024, y: 650.0 / 1024)
    static let feathers: [(feather: NSImage?, tip: NSImage?)] = (0..<5).map { (layer("opener-feather-\($0)"), layer("opener-tip-\($0)")) }
    static let body = layer("opener-body")
}

// MARK: - The opener

/// At each launch, before the window: a small box in the middle of the screen, over whatever is there. The hoopoe
/// calls three times (four after an update), and the crest breathes with each call: it swells open and half shut,
/// a little wider each time, and stays open on the last, its tips turning orange (opener.html's E); nothing in the
/// crest moves without a call. Then its name. Then the box becomes the window: the bird and name fade, the box stretches to the window's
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

    static func show(updated: Bool) {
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
        clock.latency = OutputLatency.seconds()     // how long a sound takes to be heard (AirPods: about 0.2 s)
        // The calls in the sound, from its start (measured in the files): three in "opens", four in "updated" (the
        // rising call after an update, the one heard on every test of a new version: until 0.37.2 the bird bobbed only
        // three times to it, so the fourth call fell on a still bird).
        let calls: [Double] = updated ? [0, 0.3, 0.6, 0.91] : [0, 0.3, 0.6]
        p.contentView = NSHostingView(rootView: OpenerView(calls: calls, state: state, clock: clock,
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
    /// How long after the player's position a sound is heard: the output's latency (0.43.4). The player's position is
    /// where it has got to in the file, not what has reached the ear; through AirPods that is about 0.2 s later, so
    /// each raise of the crest came a fifth of a second before its call.
    var latency = 0.0
    private var shown = 0.0   // the time last shown: never goes back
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
            shown = max(shown, 0.6 + p.currentTime - latency)   // what is heard now
            anchor = (d, shown)
            return shown
        }
        if let a = anchor { shown = max(shown, a.t + d.timeIntervalSince(a.wall)); return shown }   // after the call
        // Until the call is heard, the picture waits at 0.6 s: the first raise comes with the first call, not before.
        let t = min(d.timeIntervalSince(start), 0.6)
        if d.timeIntervalSince(start) >= 0.6 && !called {
            called = true
            if let p = player { p.play(); anchor = (d.addingTimeInterval(latency), 0.6) }
        }
        shown = max(shown, t)
        return shown
    }
    /// With Reduce Motion: the call at once.
    func callNow() { if !called { called = true; player?.play() } }
}

private struct OpenerView: View {
    let calls: [Double]      // the calls in the sound, from its start; the sound starts at 0.6 s
    let state: Opener.State
    let clock: OpenerClock   // the time: the frames', then the sound's
    let over: () -> Void     // the end: the box becomes the window
    let skip: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
    private static func easeOut(_ x: Double) -> Double { 1 - pow(1 - clamp(x), 3) }
    /// Ease with an overshoot that settles: a move pushed by the sound, not stopped by it.
    private static func back(_ x: Double) -> Double { let u = clamp(x) - 1, s = 2.2; return 1 + (s + 1) * u * u * u + s * u * u }
    /// How open the crest is at `t` (seconds from the start of the sound): each call swells it open and half shut,
    /// opening a little wider each time; the last leaves it open. A move starts a hair before its call.
    private func opening(_ t: Double) -> Double {
        var v = 0.0
        for (j, c) in calls.enumerated() {
            let x = t - c + 0.04, top = Double(j + 1) / Double(calls.count)
            guard x > 0 else { continue }
            v = j == calls.count - 1 ? top * Self.back(x / 0.34) : top * (Self.easeOut(x / 0.14) - 0.45 * Self.easeOut((x - 0.14) / 0.16))
        }
        return max(0, v)
    }
    /// The head's bob on each call: down and tilted, then back.
    private func bob(_ t: Double) -> Double {
        calls.reduce(0.0) { b, c in let p = (t - c) / 0.3; return b + (p > 0 && p < 1 ? 0.5 * sin(p * .pi) : 0) }
    }
    private var last: Double { calls.last ?? 0 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: state.morphing ? 10 : 22, style: .continuous)
                .fill(Color(red: 246 / 255, green: 239 / 255, blue: 226 / 255).opacity(0.97))
                .overlay(RoundedRectangle(cornerRadius: state.morphing ? 10 : 22, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
            TimelineView(.animation(paused: state.morphing)) { tl in
                let T = reduceMotion ? 3.4 : clock.time(at: tl.date), t = T - 0.6
                let k = opening(t), bb = bob(t)
                let bird = Self.easeOut(T / 0.45), name = Self.easeOut((t - 0.55 - last) / 0.45), tips = Self.easeOut((t - last - 0.02) / 0.25)   // the name as before: 1.75 s, the end 2.7 s (3 calls)
                VStack(spacing: 0) {
                    ZStack {
                        ForEach(0..<5, id: \.self) { i in
                            let l = HoopoeArt.feathers[i], anchor = HoopoeArt.roots[i]
                            ZStack {
                                if let f = l.feather { Image(nsImage: f).resizable() }
                                if let tp = l.tip { Image(nsImage: tp).resizable().opacity(tips) }
                            }
                            // folded, a feather lies back along the head; opening, it turns up about its root and grows
                            .scaleEffect(0.62 + 0.38 * min(k, 1.08), anchor: anchor)
                            .rotationEffect(.degrees((HoopoeArt.fold[i] - HoopoeArt.open[i]) * (1 - k)), anchor: anchor)
                        }
                        if let b = HoopoeArt.body { Image(nsImage: b).resizable() }
                    }
                    .frame(width: 200, height: 200)
                    .rotationEffect(.degrees(6 * bb), anchor: HoopoeArt.bobAnchor)
                    .offset(y: 2 * bb + 10 * (1 - bird))
                    .opacity(bird)
                    Text("Hoopoe").font(.custom("Iowan Old Style", size: 25)).foregroundStyle(Color(red: 0.23, green: 0.17, blue: 0.13))
                        .opacity(name).offset(y: 4 * (1 - name) - 10)
                }
                // The end, on the same clock (the call is the clock's own, at 0.6 s).
                .onChange(of: T >= 2.1 + last) { _, now in if now && !reduceMotion { over() } }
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

/// How long a sound played now takes to be heard: the default output's latency, safety offset, buffer and stream
/// latency (Core Audio). A few milliseconds through the Mac's speakers; about 0.2 s through Bluetooth headphones.
enum OutputLatency {
    static func seconds() -> Double {
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev) == noErr else { return 0 }
        func frames(_ sel: AudioObjectPropertySelector) -> UInt32 {
            var v: UInt32 = 0
            var s = UInt32(MemoryLayout<UInt32>.size)
            var ad = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(dev, &ad, 0, nil, &s, &v) == noErr ? v : 0
        }
        var rate: Float64 = 0
        var rs = UInt32(MemoryLayout<Float64>.size)
        var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &ra, 0, nil, &rs, &rate) == noErr, rate > 0 else { return 0 }
        var stream: UInt32 = 0
        var sa = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput,
                                            mElement: kAudioObjectPropertyElementMain)
        var ss: UInt32 = 0
        if AudioObjectGetPropertyDataSize(dev, &sa, 0, nil, &ss) == noErr, ss >= UInt32(MemoryLayout<AudioStreamID>.size) {
            var ids = [AudioStreamID](repeating: 0, count: Int(ss) / MemoryLayout<AudioStreamID>.size)
            if AudioObjectGetPropertyData(dev, &sa, 0, nil, &ss, &ids) == noErr, let first = ids.first {
                var la = AudioObjectPropertyAddress(mSelector: kAudioStreamPropertyLatency, mScope: kAudioObjectPropertyScopeGlobal,
                                                    mElement: kAudioObjectPropertyElementMain)
                var s4 = UInt32(MemoryLayout<UInt32>.size)
                _ = AudioObjectGetPropertyData(first, &la, 0, nil, &s4, &stream)
            }
        }
        let total = frames(kAudioDevicePropertyLatency) + frames(kAudioDevicePropertySafetyOffset)
            + frames(kAudioDevicePropertyBufferFrameSize) + stream
        return min(Double(total) / rate, 0.5)
    }
}
