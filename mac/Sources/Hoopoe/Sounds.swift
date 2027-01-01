import AppKit
import AVFoundation
import SwiftUI

/// The four moments Hoopoe sounds: what you wait for, or must know, while you look elsewhere, and its opening (0.44.82;
/// seven before). Nothing sounds for what you just did yourself. Glazed tiles in a courtyard: the files, made by
/// mac/art/sounds.mjs, are in Resources/Sounds, each in up to three takes, with softer ones for dark mode; the choices in
/// UserDefaults ("sound.…"), set in Settings → Sound.
enum Sound: String, CaseIterable, Identifiable {
    case opens, answer, index, needs
    var id: String { rawValue }
    var title: String {
        switch self {
        case .opens: return "Hoopoe opens"
        case .answer: return "An answer is ready"
        case .index: return "The Corpus finished updating"
        case .needs: return "Something failed"
        }
    }
    var detail: String {
        switch self {
        case .opens: return "Three tiles, each higher. Heard whether or not Hoopoe is in front."
        case .answer: return "A tile set in its place: an answer, a comment's answer, a voice's profile."
        case .index: return "A row of tiles, until the last one fits. Not for the updates Repeat starts."
        case .needs: return "A tile cracks: no answer came, or an update failed or stopped."
        }
    }
}

@MainActor
final class Sounds {
    static let shared = Sounds()
    private var playing: [NSSound] = []   // kept until they end: a sound let go of stops
    private var last: (sound: Sound, at: Date)?
    private var take: [Sound: Int] = [:]

    private let d = UserDefaults.standard
    var on: Bool { d.object(forKey: "sound.on") as? Bool ?? true }
    var volume: Double { d.object(forKey: "sound.volume") as? Double ?? 0.6 }
    var onlyInBackground: Bool { d.object(forKey: "sound.background") as? Bool ?? true }
    func isOn(_ s: Sound) -> Bool { d.object(forKey: "sound." + s.rawValue) as? Bool ?? true }

    private func file(_ s: Sound) -> URL? {
        let evening = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        func url(_ n: Int) -> URL? {
            Bundle.main.url(forResource: s.rawValue + (n > 1 ? "-\(n)" : "") + (evening ? "-evening" : ""), withExtension: "wav", subdirectory: "Sounds")
        }
        // Another take than the last time: nothing real lands twice the same.
        let n = (1...3).filter { $0 != take[s] && url($0) != nil }.randomElement() ?? 1
        take[s] = n
        return url(n)
    }

    /// The opener's call, ready to play: loaded and the audio hardware woken (prepareToPlay), so it starts the moment
    /// it is asked for; nil when it wouldn't sound. The opener follows its clock (currentTime) while it plays, so the
    /// picture keeps to the sound however busy the launch is.
    func opener() -> AVAudioPlayer? {
        guard on, isOn(.opens), let url = file(.opens),
              let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        p.volume = Float(volume)
        p.prepareToPlay()
        return p
    }

    /// Plays it if sounds are on, this one is on, and (if so set) Hoopoe isn't the app in front; the opener
    /// sounds in front too. One moment told twice (an update that failed, then stands stopped) sounds once. `preview`
    /// plays it anyway.
    func play(_ s: Sound, preview: Bool = false) {
        guard preview || (on && isOn(s) && (s == .opens || !(onlyInBackground && NSApp.isActive))) else { return }
        if !preview, let l = last, l.sound == s, Date().timeIntervalSince(l.at) < 2 { return }
        last = (s, Date())
        guard let sound = file(s).flatMap({ NSSound(contentsOf: $0, byReference: true) })
        else { return }
        playing.removeAll { !$0.isPlaying }   // the last one rings on: cut, it clicks
        sound.volume = Float(volume)
        playing.append(sound)
        sound.play()
    }
}

/// Settings → Sound: whether Hoopoe sounds, how loud, when, and for which moments.
struct SoundPane: View {
    @AppStorage("sound.on") private var on = true
    @AppStorage("sound.volume") private var volume = 0.6
    @AppStorage("sound.background") private var background = true
    @Local private var tab = 0

    static let tabs = ["General", "Events"]

    var body: some View {
        SettingsPage(title: "Sound", tabs: Self.tabs, tab: $tab) {
            if tab == 0 {
                SettingRow("Play sounds") { Toggle("Play sounds", isOn: $on) }
                SettingRow("Volume") {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: $volume, in: 0...1) { editing in if !editing { Sounds.shared.play(.answer, preview: true) } }.frame(width: 200)
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                }
                .disabled(!on)
                SettingRow("Only when Hoopoe is in the background") { Toggle("Only when Hoopoe is in the background", isOn: $background).disabled(!on) }.disabled(!on)
            } else {
                ForEach(Sound.allCases) { SoundRow(sound: $0) }.disabled(!on)
            }
        }
        .findsSetting("sound", tabs: Self.tabs, tab: $tab)
    }
}

/// A settings page's sections as tabs, centered under its title (0.44.49).
/// ⌘⇧] and ⌘⇧[ move between them.
struct SettingsTabs: View {
    let titles: [String]
    @Binding var selection: Int
    var body: some View {
        HStack {
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(titles.indices, id: \.self) { i in
                    if i > 0 { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1) }
                    Button { selection = i } label: {
                        Text(titles[i]).font(.system(size: 12.5, weight: selection == i ? .medium : .regular)).padding(.horizontal, 14)
                            .frame(maxHeight: .infinity).background(selection == i ? Color.primary.opacity(0.09) : .clear).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == i ? .isSelected : [])
                }
            }
            .frame(height: 26).fixedSize(horizontal: true, vertical: false)
            .background(Surface.field)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
            Spacer(minLength: 0)
            Button("") { selection = (selection + 1) % titles.count }.keyboardShortcut("]", modifiers: [.command, .shift]).hidden().frame(width: 0)
            Button("") { selection = (selection + titles.count - 1) % titles.count }.keyboardShortcut("[", modifiers: [.command, .shift]).hidden().frame(width: 0)
        }
    }
}

private struct SoundRow: View {
    let sound: Sound
    @AppStorage private var enabled: Bool
    init(sound: Sound) {
        self.sound = sound
        _enabled = AppStorage(wrappedValue: true, "sound." + sound.rawValue)
    }
    var body: some View {
        SettingRow(sound.title) {
            HStack(spacing: 12) {
                Button { Sounds.shared.play(sound, preview: true) } label: { Image(systemName: "play.fill").font(.system(size: 11)) }
                    .buttonStyle(.borderless).help("Play")
                Toggle(sound.title, isOn: $enabled)
            }
        }
        .help(sound.detail)
    }
}
