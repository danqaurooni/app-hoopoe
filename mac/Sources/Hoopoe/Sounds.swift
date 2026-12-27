import AppKit
import AVFoundation
import SwiftUI

/// The moments Hoopoe can sound, on felt keys (0.44.64; the hoopoe's call before). The files, made by mac/art/sounds.py,
/// are in Resources/Sounds, each with an evening one (lower, softer, darker) for dark mode; the choices in UserDefaults ("sound.…"), set in Settings → Sound.
enum Sound: String, CaseIterable, Identifiable {
    case answer, needs, index, calm, opens, updated, sent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .answer: return "An answer is ready"
        case .needs: return "Hoopoe needs you"
        case .index: return "The index finished updating"
        case .calm: return "Other notices"
        case .opens: return "Hoopoe opens"
        case .updated: return "Hoopoe was updated"
        case .sent: return "A question is sent"
        }
    }
    var detail: String {
        switch self {
        case .answer: return "Three falling notes."
        case .needs: return "Two falling notes: an answer failed, a sign-in lapsed, an update failed."
        case .index: return "Three rising notes."
        case .calm: return "One low, quiet note, for small things you needn't act on."
        case .opens: return "Three rising notes, with the opener. Heard whether or not Hoopoe is in front."
        case .updated: return "Four rising notes, with the opener, the first time a new version opens."
        case .sent: return "One soft note. Only heard when Hoopoe is in front, so it's off when sounds play only in the background."
        }
    }
    var initiallyOn: Bool { self != .sent }
}

@MainActor
final class Sounds {
    static let shared = Sounds()
    private var playing: [NSSound] = []   // kept until they end: a sound let go of stops
    private var lastPlayed = Date.distantPast

    private let d = UserDefaults.standard
    var on: Bool { d.object(forKey: "sound.on") as? Bool ?? true }
    var volume: Double { d.object(forKey: "sound.volume") as? Double ?? 0.6 }
    var onlyInBackground: Bool { d.object(forKey: "sound.background") as? Bool ?? true }
    func isOn(_ s: Sound) -> Bool { d.object(forKey: "sound." + s.rawValue) as? Bool ?? s.initiallyOn }

    private func file(_ s: Sound) -> URL? {
        let evening = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return Bundle.main.url(forResource: s.rawValue + (evening ? "-evening" : ""), withExtension: "wav", subdirectory: "Sounds")
    }

    /// The opener's call, ready to play: loaded and the audio hardware woken (prepareToPlay), so it starts the moment
    /// it is asked for; nil when it wouldn't sound. The opener follows its clock (currentTime) while it plays, so the
    /// picture keeps to the sound however busy the launch is.
    func opener(_ s: Sound) -> AVAudioPlayer? {
        guard on, isOn(s), let url = file(s),
              let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        p.volume = Float(volume)
        p.prepareToPlay()
        return p
    }

    /// Plays it if sounds are on, this one is on, and (if so set) Hoopoe isn't the app in front; the opener's sounds
    /// play in front too. A calm notice right after another sound is left out. `preview` plays it anyway.
    func play(_ s: Sound, preview: Bool = false) {
        let anywhere = s == .opens || s == .updated
        guard preview || (on && isOn(s) && (anywhere || !(onlyInBackground && NSApp.isActive))) else { return }
        if !preview, s == .calm, Date().timeIntervalSince(lastPlayed) < 2 { return }
        lastPlayed = Date()
        guard let sound = file(s).flatMap({ NSSound(contentsOf: $0, byReference: true) })
        else { return }
        playing.removeAll { !$0.isPlaying }   // the last one rings on: cut, a note clicks
        sound.volume = Float(volume)
        playing.append(sound)
        sound.play()
    }
}

/// Settings → Sound: whether Hoopoe sounds, how loud, when, and for which moments.
struct SoundPane: View {
    @Environment(AppModel.self) private var model
    @AppStorage("sound.on") private var on = true
    @AppStorage("sound.volume") private var volume = 0.6
    @AppStorage("sound.background") private var background = true
    @Local private var tab = 0

    /// From Settings' search: the tab that holds it.
    private func find() {
        guard let l = model.settingsFind, let e = SettingsIndex.entries.first(where: { $0.pane == "sound" && $0.label == l }) else { return }
        tab = e.tab == "General" ? 0 : 1; model.settingsFind = nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sound").font(.title2.weight(.semibold))
            SettingsTabs(titles: ["General", "Events"], selection: $tab)
            ScrollView {
                VStack(spacing: 0) {   // rows between lines, as the web pages'
                    Divider()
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
            }
        }
        .padding(.horizontal, 28).padding(.top, 25).padding(.bottom, 20)   // 25: level with the web pages' titles
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { find() }
        .onChange(of: model.settingsFind) { find() }
    }
}

/// A settings page's sections as tabs, centered under its title, as the web pages' (0.44.49, settings.html's Tabs).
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

/// A setting: its name, its control at the right, a line under it.
struct SettingRow<Control: View>: View {
    let name: String
    let control: Control
    @Environment(\.isEnabled) private var enabled
    init(_ name: String, @ViewBuilder control: () -> Control) { self.name = name; self.control = control() }
    var body: some View {
        HStack(spacing: 18) {
            Text(name).font(.system(size: 13, weight: .medium)).opacity(enabled ? 1 : 0.45)
            Spacer()
            control.labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
        .frame(minHeight: 40)
        .overlay(alignment: .bottom) { Divider() }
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
