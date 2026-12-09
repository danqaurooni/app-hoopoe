import AppKit
import SwiftUI

/// The moments Hodhod can sound, each the hoopoe's call ("oop-oop-oop") in its own shape. The files are in
/// Resources/Sounds; the choices in UserDefaults ("sound.…"), set in Settings → Sound.
enum Sound: String, CaseIterable, Identifiable {
    case answer, needs, index, sent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .answer: return "An answer is ready"
        case .needs: return "Hodhod needs you"
        case .index: return "The index finished updating"
        case .sent: return "A question is sent"
        }
    }
    var detail: String {
        switch self {
        case .answer: return "Three calls."
        case .needs: return "Two falling calls: an answer failed, a sign-in lapsed, an update failed."
        case .index: return "Three rising calls."
        case .sent: return "One soft call. Only heard when Hodhod is in front, so it's off when sounds play only in the background."
        }
    }
    var initiallyOn: Bool { self != .sent }
}

@MainActor
final class Sounds {
    static let shared = Sounds()
    private var playing: NSSound?   // kept until it ends: a sound let go of stops

    private let d = UserDefaults.standard
    var on: Bool { d.object(forKey: "sound.on") as? Bool ?? true }
    var volume: Double { d.object(forKey: "sound.volume") as? Double ?? 0.6 }
    var onlyInBackground: Bool { d.object(forKey: "sound.background") as? Bool ?? true }
    func isOn(_ s: Sound) -> Bool { d.object(forKey: "sound." + s.rawValue) as? Bool ?? s.initiallyOn }

    /// Plays it if sounds are on, this one is on, and (if so set) Hodhod isn't the app in front. `preview` plays it anyway.
    func play(_ s: Sound, preview: Bool = false) {
        guard preview || (on && isOn(s) && !(onlyInBackground && NSApp.isActive)) else { return }
        guard let url = Bundle.main.url(forResource: s.rawValue, withExtension: "wav", subdirectory: "Sounds"),
              let sound = NSSound(contentsOf: url, byReference: true) else { return }
        playing?.stop()
        sound.volume = Float(volume)
        playing = sound
        sound.play()
    }
}

/// Settings → Sound: whether Hodhod sounds, how loud, when, and for which moments.
struct SoundPane: View {
    @AppStorage("sound.on") private var on = true
    @AppStorage("sound.volume") private var volume = 0.6
    @AppStorage("sound.background") private var background = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sound").font(.title2.weight(.semibold))
            Text("The hoopoe's call, “oop-oop-oop”, for the moments you'd want to hear about from another window.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                Section {
                    Toggle("Play sounds", isOn: $on)
                    LabeledContent("Volume") {
                        HStack(spacing: 8) {
                            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                            Slider(value: $volume, in: 0...1) { editing in if !editing { Sounds.shared.play(.answer, preview: true) } }
                            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!on)
                    Toggle("Only when Hodhod is in the background", isOn: $background).disabled(!on)
                }
                Section("Sound when") {
                    ForEach(Sound.allCases) { SoundRow(sound: $0) }
                }
                .disabled(!on)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, -20)
        }
        .padding(.horizontal, 28).padding(.top, 40).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct SoundRow: View {
    let sound: Sound
    @AppStorage private var enabled: Bool
    init(sound: Sound) {
        self.sound = sound
        _enabled = AppStorage(wrappedValue: sound.initiallyOn, "sound." + sound.rawValue)
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Toggle(isOn: $enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sound.title)
                    Text(sound.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Button { Sounds.shared.play(sound, preview: true) } label: { Image(systemName: "play.fill") }
                .buttonStyle(.borderless).help("Play It")
        }
    }
}
