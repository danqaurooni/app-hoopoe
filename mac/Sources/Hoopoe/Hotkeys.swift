import AppKit
import Observation
import SwiftUI

/// A key and its modifiers: what a command answers to. `key` is a character ("p", "[", "1") or a named key
/// ("up", "down", "left", "right", "delete", "tab", "return", "escape", "space", "f1"…).
struct Hotkey: Codable, Equatable, Hashable {
    var key: String
    var command = false, shift = false, option = false, control = false

    static func cmd(_ k: String, shift: Bool = false, option: Bool = false, control: Bool = false) -> Hotkey {
        Hotkey(key: k, command: true, shift: shift, option: option, control: control)
    }

    private static let named: [String: (code: UInt16, glyph: String, eq: KeyEquivalent)] = [
        "up": (126, "↑", .upArrow), "down": (125, "↓", .downArrow), "left": (123, "←", .leftArrow), "right": (124, "→", .rightArrow),
        "delete": (51, "⌫", .delete), "tab": (48, "⇥", .tab), "return": (36, "↩", .return), "escape": (53, "⎋", .escape),
        "space": (49, "Space", .space), "home": (115, "↖", .home), "end": (119, "↘", .end),
        "pageup": (116, "⇞", .pageUp), "pagedown": (121, "⇟", .pageDown), "forwarddelete": (117, "⌦", .deleteForward),
    ]
    private static let fkeys: [UInt16: Int] = [122: 1, 120: 2, 99: 3, 118: 4, 96: 5, 97: 6, 98: 7, 100: 8, 101: 9, 109: 10, 103: 11, 111: 12]

    /// "⌃⌥⇧⌘P", in the Mac's order.
    var display: String {
        let mods = (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "")
        if let n = Self.named[key] { return mods + n.glyph }
        return mods + key.uppercased()
    }

    var shortcut: KeyboardShortcut? {
        var m: EventModifiers = []
        if command { m.insert(.command) }; if shift { m.insert(.shift) }; if option { m.insert(.option) }; if control { m.insert(.control) }
        if let n = Self.named[key] { return KeyboardShortcut(n.eq, modifiers: m) }
        if key.hasPrefix("f"), key.count > 1, let n = Int(key.dropFirst()), let scalar = UnicodeScalar(0xF703 + n) {
            return KeyboardShortcut(KeyEquivalent(Character(scalar)), modifiers: m)   // NSF1FunctionKey = 0xF704
        }
        guard let c = key.first, key.count == 1 else { return nil }
        return KeyboardShortcut(KeyEquivalent(c), modifiers: m)
    }

    /// From a key press (while recording); nil for a press that can't be a shortcut.
    init?(event e: NSEvent) {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        command = f.contains(.command); shift = f.contains(.shift); option = f.contains(.option); control = f.contains(.control)
        if let name = Self.named.first(where: { $0.value.code == e.keyCode })?.key { key = name }
        else if let n = Self.fkeys[e.keyCode] { key = "f\(n)" }
        else if let c = e.characters(byApplyingModifiers: [])?.lowercased(), c.count == 1, !c.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { key = c }
        else { return nil }
        // Letters, digits and signs need ⌘, ⌃ or ⌥ (a bare letter would stop typing); function keys may stand alone.
        if !(command || control || option), !Self.fkeys.keys.contains(e.keyCode) { return nil }
    }

    init(key: String, command: Bool = false, shift: Bool = false, option: Bool = false, control: Bool = false) {
        self.key = key; self.command = command; self.shift = shift; self.option = option; self.control = control
    }

    func matches(_ e: NSEvent) -> Bool {
        guard let other = Hotkey(eventAny: e) else { return false }
        return other == self
    }

    /// Any key press, without the rule that letters need a modifier (for matching).
    private init?(eventAny e: NSEvent) {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        command = f.contains(.command); shift = f.contains(.shift); option = f.contains(.option); control = f.contains(.control)
        if let name = Self.named.first(where: { $0.value.code == e.keyCode })?.key { key = name }
        else if let n = Self.fkeys[e.keyCode] { key = "f\(n)" }
        else if let c = e.characters(byApplyingModifiers: [])?.lowercased(), c.count == 1 { key = c }
        else { return nil }
    }
}

/// Every command whose key can be changed (Settings → Hotkeys): its menu, its name, the key it starts with.
/// Menus and the window's own key handling both ask here, so a change takes effect at once.
@Observable @MainActor final class Hotkeys {
    struct Command: Identifiable { let id: String; let group: String; let title: String; let initial: Hotkey? }

    static let commands: [Command] = [
        .init(id: "newConversation", group: "File", title: "New Conversation", initial: .cmd("n")),
        .init(id: "newVoice", group: "File", title: "New Voice…", initial: .cmd("n", shift: true)),
        .init(id: "newContext", group: "File", title: "New Scope…", initial: .cmd("n", option: true)),
        .init(id: "findHere", group: "Edit", title: "Find in This Conversation…", initial: .cmd("f")),
        .init(id: "findNext", group: "Edit", title: "Find Next", initial: .cmd("g")),
        .init(id: "findPrevious", group: "Edit", title: "Find Previous", initial: .cmd("g", shift: true)),
        .init(id: "find", group: "Edit", title: "Search Conversations", initial: .cmd("f", shift: true)),   // id kept: saved hotkeys
        .init(id: "rightSidebar", group: "View", title: "Swap Citations and Comments", initial: .cmd("i", option: true)),   // id kept: saved hotkeys
        .init(id: "comment", group: "View", title: "Comment on the Selection", initial: .cmd("m", option: true)),   // as in Google Docs
        .init(id: "nextComment", group: "View", title: "Next Comment", initial: .cmd("]", option: true)),
        .init(id: "previousComment", group: "View", title: "Previous Comment", initial: .cmd("[", option: true)),
        .init(id: "back", group: "Go", title: "Back", initial: .cmd("[")),
        .init(id: "forward", group: "Go", title: "Forward", initial: .cmd("]")),
        .init(id: "spaceConversations", group: "Go", title: "First Space", initial: Hotkey(key: "1", control: true)),
        .init(id: "spaceConfigure", group: "Go", title: "Second Space", initial: Hotkey(key: "2", control: true)),
        .init(id: "spaceCorpus", group: "Go", title: "Third Space", initial: Hotkey(key: "3", control: true)),
        .init(id: "nextSpace", group: "Go", title: "Next Space", initial: .cmd("right", option: true)),
        .init(id: "previousSpace", group: "Go", title: "Previous Space", initial: .cmd("left", option: true)),
        .init(id: "goConversations", group: "Go", title: "Conversations", initial: .cmd("1", option: true)),
        .init(id: "allConversations", group: "Go", title: "All Conversations", initial: nil),
        .init(id: "archived", group: "Go", title: "Archived Conversations", initial: nil),
        .init(id: "trashList", group: "Go", title: "Trash", initial: nil),
        .init(id: "palette", group: "Go", title: "Command Palette…", initial: .cmd("k")),
        .init(id: "focusUp", group: "Conversation", title: "Go Up", initial: Hotkey(key: "up", option: true, control: true)),
        .init(id: "focusDown", group: "Conversation", title: "Go Down", initial: Hotkey(key: "down", option: true, control: true)),
        .init(id: "focusLeft", group: "Conversation", title: "Go Left", initial: Hotkey(key: "left", option: true, control: true)),
        .init(id: "focusRight", group: "Conversation", title: "Go Right", initial: Hotkey(key: "right", option: true, control: true)),
        .init(id: "copyAnswer", group: "Conversation", title: "Copy the Answer", initial: .cmd("c", shift: true)),
        .init(id: "quote", group: "Conversation", title: "Quote in the Question", initial: .cmd("u", shift: true)),
        .init(id: "regenerate", group: "Conversation", title: "Regenerate", initial: .cmd("r", shift: true)),
        .init(id: "showInLibrary", group: "Conversation", title: "Show the Source in the Library", initial: .cmd("l", option: true)),
        .init(id: "attach", group: "Conversation", title: "Attach a File…", initial: .cmd("a", shift: true)),
        .init(id: "stop", group: "Conversation", title: "Stop the Answer", initial: Hotkey(key: "c", control: true)),
        .init(id: "newSkill", group: "Conversation", title: "New Skill…", initial: nil),
        .init(id: "importSkill", group: "Conversation", title: "Import Skill…", initial: nil),
        .init(id: "dictate", group: "Conversation", title: "Start Dictation", initial: nil),
        .init(id: "pin", group: "Conversation", title: "Pin or Unpin", initial: nil),
        .init(id: "rename", group: "Conversation", title: "Rename…", initial: nil),
        .init(id: "archive", group: "Conversation", title: "Archive or Unarchive", initial: nil),
        .init(id: "trash", group: "Conversation", title: "Move to Trash", initial: .cmd("delete")),
        .init(id: "bold", group: "Format", title: "Bold", initial: .cmd("b")),
        .init(id: "italic", group: "Format", title: "Italic", initial: .cmd("i")),
        .init(id: "code", group: "Format", title: "Code", initial: .cmd("e")),
        .init(id: "strike", group: "Format", title: "Strikethrough", initial: .cmd("x", shift: true)),
        .init(id: "link", group: "Format", title: "Link", initial: .cmd("k", shift: true)),
        .init(id: "nextWindow", group: "Window", title: "Next Hoopoe Window", initial: Hotkey(key: "tab", control: true)),
        .init(id: "previousWindow", group: "Window", title: "Previous Hoopoe Window", initial: Hotkey(key: "tab", shift: true, control: true)),
        .init(id: "pressNote", group: "Hoopoe", title: "Press a Note's Button", initial: .cmd("return", option: true)),
        .init(id: "checkUpdates", group: "Hoopoe", title: "Check for Updates…", initial: nil),
        .init(id: "feedback", group: "Help", title: "Send Feedback…", initial: nil),
    ]
    /// Keys the app keeps for itself (shown, not changeable).
    static let fixed: [(String, String)] = [
        ("⌘,", "Settings"), ("⌃⌘S", "Show or hide the sidebar"), ("⌘1 … ⌘9", "The conversations the sidebar numbers while ⌘ is held"),
        ("⌥⌘↑  ⌥⌘↓", "Move a pinned conversation, or a principle, up or down"), ("Esc", "One step back toward the conversation"),
        ("⌘K", "In the command palette: more for the row chosen"), ("⇥", "In the command palette: one kind only"),
        ("⇥  ⇧⇥", "In an answer: the next or previous citation"), ("Space", "On a citation: its passage"), ("↵", "On a citation: its page"),
        ("⌘⌫", "On a citation: its source out of the scope, or back"), ("/", "In the question: how it's answered"),
        ("↑  ↓  ↵", "In Configure: choose a card, open it"), ("⌘Z  ⇧⌘Z", "Undo or redo typing, then what was done"),
    ]

    /// Changed keys: the command's id → its key, or nil for "no key".
    private(set) var overrides: [String: Hotkey?] = [:]
    var recording: String? = nil   // the command waiting for its new key

    init() {
        if let data = UserDefaults.standard.data(forKey: "hotkeys"),
           let saved = try? JSONDecoder().decode([String: Hotkey?].self, from: data) { overrides = saved }
    }

    func key(_ id: String) -> Hotkey? {
        if let o = overrides[id] { return o }
        return Self.commands.first { $0.id == id }?.initial
    }
    func shortcut(_ id: String) -> KeyboardShortcut? { key(id)?.shortcut }
    /// "Back (⌘[)": a tooltip with the command's key as it is now, or the bare text when it has none.
    func hint(_ text: String, _ id: String) -> String { key(id).map { "\(text) (\($0.display))" } ?? text }
    func isChanged(_ id: String) -> Bool { overrides[id] != nil }
    func matches(_ id: String, _ e: NSEvent) -> Bool { key(id)?.matches(e) ?? false }

    /// The command already answering to `k`, if any (other than `except`).
    func owner(of k: Hotkey, except: String) -> Command? {
        Self.commands.first { $0.id != except && key($0.id) == k }
    }

    /// Gives `id` the key `k` (nil: none). A command that had it before loses it. Returns that command's name.
    @discardableResult
    func set(_ id: String, _ k: Hotkey?) -> String? {
        var took: String? = nil
        if let k, let other = owner(of: k, except: id) { overrides[other.id] = .some(nil); took = other.title }
        let initial = Self.commands.first { $0.id == id }?.initial
        overrides[id] = k == initial ? nil : .some(k)
        save()
        return took
    }
    func reset(_ id: String) { overrides[id] = nil; save() }
    func resetAll() { overrides = [:]; save() }

    /// Kept on this Mac and shared with the other (AppModel.sharePref).
    weak var model: AppModel?
    private func save() {
        if let data = try? JSONEncoder().encode(overrides) { UserDefaults.standard.set(data, forKey: "hotkeys") }
        model?.sharePref("hotkeys", exported)
    }
    /// The changed keys as plain JSON values, for the server.
    var exported: Any {
        (try? JSONEncoder().encode(overrides)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [String: Any]()
    }
    /// Keys changed on the other Mac.
    func adopt(_ json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let o = try? JSONDecoder().decode([String: Hotkey?].self, from: data), o != overrides else { return }
        overrides = o
        UserDefaults.standard.set(data, forKey: "hotkeys")
    }
}

/// Settings → Hotkeys: every command, its key, and a button to change it. ↑↓ choose; ↵ or a click records a new key
/// (press it; Esc cancels; ⌫ leaves the command without a key); the arrow at the end of a changed row puts it back.
struct HotkeysPane: View {
    @Environment(AppModel.self) private var model
    @Local private var filter = ""
    @Local private var selection: String? = nil
    @Local private var note = ""
    @Local private var monitor: Any? = nil
    @Local private var tab = 0
    @FocusState private var listFocused: Bool

    private var hk: Hotkeys { model.hotkeys }

    /// Five tabs, a few menus in each (0.44.56): one per menu made ten, too wide for the window, which pushed
    /// Settings' own list off its left edge.
    static let tabs: [(String, [String])] = [("App", ["Hoopoe", "File", "Window", "Help"]), ("Edit", ["Edit", "Format"]),
                                             ("Navigate", ["View", "Go"]), ("Conversation", ["Conversation"]), ("Fixed", [])]
    static func tab(of group: String) -> Int { tabs.firstIndex { $0.1.contains(group) } ?? 0 }
    /// From Settings' search: its tab, its row chosen.
    private func find() {
        guard let l = model.settingsFind, let c = Hotkeys.commands.first(where: { $0.title == l }) else { return }
        tab = Self.tab(of: c.group); selection = c.id; model.settingsFind = nil
    }

    var body: some View {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = Hotkeys.commands.filter {
            q.isEmpty || $0.title.lowercased().contains(q) || $0.group.lowercased().contains(q)
                || (hk.key($0.id)?.display.lowercased().contains(q) ?? false)
        }
        let titles = Self.tabs.map(\.0), t = min(tab, titles.count - 1), inTab = Self.tabs[t].1
        VStack(alignment: .leading, spacing: 12) {
            Text("Hotkeys").font(.title2.weight(.semibold))
            SettingsTabs(titles: titles, selection: $tab)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter by name or key", text: $filter).textFieldStyle(.plain)
                    .onKeyPress(.downArrow) { selection = selection ?? shown.first?.id; listFocused = true; return .handled }
                    .onSubmit { selection = shown.first?.id; listFocused = true }
                Spacer()
                Button("Reset All") {
                    if NSAlert.confirm("Reset all hotkeys?") { hk.resetAll(); note = "" }
                }
                .disabled(hk.overrides.isEmpty)
            }
            .padding(8).fieldBox()
            if !note.isEmpty {
                Text(note).font(.callout).foregroundStyle(.orange).transition(.opacity)
            }
            // One tab's commands; a filter looks through all of them (each under its group)
            List(selection: $selection) {
                if !q.isEmpty {
                    ForEach(groups(shown), id: \.0) { group, rows in
                        Section(group) { ForEach(rows) { c in row(c).tag(c.id) } }
                    }
                } else if !inTab.isEmpty {
                    let gs = groups(Hotkeys.commands).filter { inTab.contains($0.0) }
                    ForEach(gs, id: \.0) { group, rows in
                        Section { ForEach(rows) { c in row(c).tag(c.id) } } header: { if gs.count > 1 { Text(group) } }
                    }
                } else {
                    ForEach(Hotkeys.fixed, id: \.0) { k, what in
                        HStack { Text(what).foregroundStyle(.secondary); Spacer(); KeyCap(text: k, dim: true) }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .focused($listFocused)
            .onKeyPress(.return) { if let s = selection { record(s) }; return .handled }
            .onKeyPress(keys: Keys.backspace) { _ in
                guard let s = selection, hk.recording == nil else { return .ignored }
                hk.set(s, nil); return .handled
            }
        }
        .padding(.horizontal, 28).padding(.top, 25).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { find() }
        .onChange(of: model.settingsFind) { find() }
        .onDisappear { stopRecording() }
        .animation(Motion.easeOut(0.15), value: note)
    }

    private func groups(_ cs: [Hotkeys.Command]) -> [(String, [Hotkeys.Command])] {
        var order: [String] = [], by: [String: [Hotkeys.Command]] = [:]
        for c in cs { if by[c.group] == nil { order.append(c.group) }; by[c.group, default: []].append(c) }
        return order.map { ($0, by[$0]!) }
    }

    private func row(_ c: Hotkeys.Command) -> some View {
        HStack(spacing: 8) {
            Text(c.title)
            Spacer()
            if hk.recording == c.id {
                KeyCap(text: "Press a key…", recording: true)
            } else {
                Button { record(c.id) } label: { KeyCap(text: hk.key(c.id)?.display ?? "None", dim: hk.key(c.id) == nil) }
                    .buttonStyle(.plain)
                    .help("Click, then press the new key")
            }
            Button { hk.reset(c.id) } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless)
                .help("Back to \(c.initial?.display ?? "no key")")
                .opacity(hk.isChanged(c.id) ? 1 : 0)
                .disabled(!hk.isChanged(c.id))
        }
        .padding(.vertical, 2)
    }

    private func record(_ id: String) {
        stopRecording()
        selection = id
        note = ""
        hk.recording = id
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard hk.recording == id else { return e }
            let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            if e.keyCode == 53, f.isEmpty { stopRecording(); return nil }                 // Esc: cancel
            if e.keyCode == 51, f.isEmpty { hk.set(id, nil); stopRecording(); return nil } // ⌫: no key
            guard let k = Hotkey(event: e) else { NSSound.beep(); return nil }
            if let took = hk.set(id, k) { note = "\(k.display) was “\(took)”'s key; that command now has none." }
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        hk.recording = nil
        listFocused = true
    }
}

/// A key shown as a keycap.
struct KeyCap: View {
    @Environment(AppModel.self) private var model
    let text: String
    var dim = false
    var recording = false
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit()
            .foregroundStyle(recording ? model.accent : dim ? .secondary : .primary)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .frame(minWidth: 54)
            .background(RoundedRectangle(cornerRadius: 6).fill(recording ? model.accent.opacity(0.12) : Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(recording ? model.accent : Color.primary.opacity(0.12), lineWidth: 1))
    }
}

extension AppModel {
    /// ⌃Tab, ⌃⇧Tab: the next or previous of Hoopoe's open windows (the main window, Settings, Feedback, a citation
    /// preview), in the order they were opened. Notes and palettes aren't windows to switch to.
    func cycleWindows(_ d: Int) {
        let wins = NSApp.windows
            .filter { $0.isVisible && !$0.isMiniaturized && $0.styleMask.contains(.titled) && $0.canBecomeKey }
            .sorted { $0.windowNumber < $1.windowNumber }
        guard wins.count > 1 else { NSSound.beep(); return }
        let i = NSApp.keyWindow.flatMap { k in wins.firstIndex { $0 === k } } ?? 0
        let next = wins[(i + d + wins.count) % wins.count]
        next.makeKeyAndOrderFront(nil)
    }
}
