import AppKit
import SwiftUI

// What the app's forms and settings are made of (0.44.78): rows, menus, fields that check what's typed, a field that takes
// tokens with a list of suggestions, text boxes as tall as their text. Every page uses these, so they look and work alike.

/// A JSON answer read by name, without a type for each: j["snapshot"]["index"]["id"].str.
struct J {
    let v: Any?
    init(_ v: Any?) { self.v = v is NSNull ? nil : v }
    subscript(_ k: String) -> J { J((v as? [String: Any])?[k]) }
    var list: [J] { (v as? [Any] ?? []).map { J($0) } }
    var strings: [String] { v as? [String] ?? [] }
    var str: String { v as? String ?? (v as? NSNumber)?.stringValue ?? "" }
    var num: Double? { (v as? NSNumber)?.doubleValue }
    var int: Int? { num.map { Int($0) } }
    var bool: Bool { (v as? NSNumber)?.boolValue ?? false }
    var isNil: Bool { v == nil }
}

/// Keys SwiftUI names in more than one way.
enum Keys {
    /// ⌫: the Mac sends a different character for it than the one `.delete` stands for.
    static let backspace: Set<KeyEquivalent> = [.delete, KeyEquivalent("\u{7F}")]
}

/// Times, sizes and paths, said the same way everywhere.
enum Say {
    /// "Dec 25, 3:14 AM"
    static func time(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t)
        return d.formatted(.dateTime.month(.abbreviated).day()) + ", " + d.formatted(date: .omitted, time: .shortened)
    }
    static func day(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t), at = d.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(d) { return "today at \(at)" }
        if Calendar.current.isDateInYesterday(d) { return "yesterday at \(at)" }
        return "\(d.formatted(.dateTime.month(.abbreviated).day())) at \(at)"
    }
    static func took(_ s: Double) -> String { AppModel.duration(max(0, s)) }
    static func bytes(_ b: Double) -> String { b >= 1e9 ? String(format: "%.1f GB", b / 1e9) : "\(Int((b / 1e6).rounded())) MB" }
    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n.formatted()) \(n == 1 ? one : many ?? one + "s")" }
    /// A Corpus version's id ("20261224-234423-studio", in UTC) as its date here.
    static func version(_ id: String) -> String {
        let p = id.split(separator: "-")
        guard p.count >= 2 else { return id }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyyMMdd-HHmmss"
        guard let d = f.date(from: "\(p[0])-\(p[1])") else { return id }
        return time(d.timeIntervalSince1970)
    }
    /// The home folder as ~, iCloud Drive by its name.
    static func path(_ p: String) -> String {
        let home = NSHomeDirectory()
        var s = p == home || p.hasPrefix(home + "/") ? "~" + p.dropFirst(home.count) : p
        let cloud = "~/Library/Mobile Documents/com~apple~CloudDocs"
        if s == cloud || s.hasPrefix(cloud + "/") { s = "iCloud Drive" + s.dropFirst(cloud.count) }
        return s
    }
}

/// A path, on one line: without room, its middle gives way, never its last part. Whole on hover.
struct PathText: View {
    let path: String
    var body: some View {
        Text(Say.path(path)).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle).help(path)
    }
}

/// A Mac open panel over the window in front; nil when cancelled.
@MainActor func choosePath(file: Bool, start: String = "", message: String = "") async -> String? {
    let panel = NSOpenPanel()
    if !start.isEmpty { panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
    panel.canChooseFiles = file; panel.canChooseDirectories = !file
    panel.allowsMultipleSelection = false; panel.canCreateDirectories = !file
    panel.prompt = "Choose"
    if !message.isEmpty { panel.message = message }
    guard let w = NSApp.keyWindow else { return panel.runModal() == .OK ? panel.url?.path : nil }
    return await panel.beginSheetModal(for: w) == .OK ? panel.url?.path : nil
}

// MARK: - Esc

/// Esc in the window the view is in, before anything else there takes it: what `act` handled (true) goes no further.
struct OnEsc: ViewModifier {
    let act: () -> Bool
    private final class Held { weak var window: NSWindow?; var monitor: Any? }
    @State private var held = Held()
    private struct Finder: NSViewRepresentable {
        let found: (NSWindow?) -> Void
        final class Probe: NSView {
            var found: ((NSWindow?) -> Void)?
            override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); found?(window) }
        }
        func makeNSView(context: Context) -> Probe { let p = Probe(); p.found = found; return p }
        func updateNSView(_ v: Probe, context: Context) {}
    }
    func body(content: Content) -> some View {
        let held = held
        content
            .background(Finder { held.window = $0 })
            .onAppear {
                guard held.monitor == nil else { return }
                held.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                    guard e.keyCode == 53, let w = held.window, e.window === w, w.attachedSheet == nil, NSApp.modalWindow == nil else { return e }
                    return act() ? nil : e
                }
            }
            .onDisappear { if let m = held.monitor { NSEvent.removeMonitor(m); held.monitor = nil } }
    }
}

extension View {
    func onEsc(_ act: @escaping () -> Bool) -> some View { modifier(OnEsc(act: act)) }
    /// Esc closes the window: first a list of suggestions, or a field's mistake, then the window.
    func escCloses(_ close: @escaping () -> Void) -> some View {
        onEsc { if !FieldEsc.take() { close() }; return true }
    }
}

/// What Esc does first, while a field has something of its own to undo (its list, a mistake).
@MainActor enum FieldEsc {
    private static var asks: [(id: UUID, act: () -> Bool)] = []
    static func set(_ id: UUID, _ act: (() -> Bool)?) {
        asks.removeAll { $0.id == id }
        if let act { asks.append((id, act)) }
    }
    static func take() -> Bool { asks.reversed().contains { $0.act() } }
}

// MARK: - settings rows

/// A settings page: its title, its sections as tabs, the rows of the one chosen.
struct SettingsPage<Rows: View>: View {
    let title: String
    let tabs: [String]
    @Binding var tab: Int
    @ViewBuilder let rows: () -> Rows
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.weight(.semibold))
            SettingsTabs(titles: tabs, selection: $tab)
            ScrollView { VStack(spacing: 0) { Divider(); rows() } }
        }
        .padding(.horizontal, 28).padding(.top, 25).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A setting: its name, a short note under it when it needs one, its control at the right, a line under it. `sub`: what
/// depends on the switch over it. Lit for a moment when Settings' search opened it.
struct SettingRow<Control: View>: View {
    let name: String
    let note: String
    let sub: Bool
    let control: Control
    @Environment(\.isEnabled) private var enabled
    @Environment(AppModel.self) private var model
    init(_ name: String, note: String = "", sub: Bool = false, @ViewBuilder control: () -> Control) {
        self.name = name; self.note = note; self.sub = sub; self.control = control()
    }
    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium))
                if !note.isEmpty {
                    Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(enabled ? 1 : 0.45)
            Spacer(minLength: 0)
            control.labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
        .padding(.leading, sub ? 18 : 0).padding(.vertical, note.isEmpty ? 0 : 7)
        .frame(minHeight: 40)
        .background(model.accent.opacity(model.settingLit == name ? 0.18 : 0))
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// A button on a settings row or a page: the Mac's own, small.
extension View {
    func rowButton() -> some View { buttonStyle(.bordered).controlSize(.regular).fixedSize() }
}

/// A menu that shows its choice: the Mac's own pop-up, without its box, as wide as what it shows. Tab reaches it, whatever
/// System Settings says about keyboard navigation.
struct Choice<T: Hashable>: NSViewRepresentable {
    struct Option { let id: T; let title: String; var note = "" }
    let label: String
    let options: [Option]
    let selection: T
    var takesKeyboard = false      // it has the keyboard from the start (a popover's first control)
    let pick: (T) -> Void
    @Environment(\.isEnabled) private var enabled

    init(_ label: String, _ options: [(T, String)], selection: T, takesKeyboard: Bool = false, pick: @escaping (T) -> Void) {
        self.init(label, options: options.map { Option(id: $0.0, title: $0.1) }, selection: selection, takesKeyboard: takesKeyboard, pick: pick)
    }
    init(_ label: String, options: [Option], selection: T, takesKeyboard: Bool = false, pick: @escaping (T) -> Void) {
        self.takesKeyboard = takesKeyboard; self.label = label; self.options = options; self.selection = selection; self.pick = pick
    }

    final class PopUp: NSPopUpButton {
        var takes = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard takes, window != nil else { return }
            takes = false
            DispatchQueue.main.async { [weak self] in
                guard let self, let window else { return }
                window.makeKey(); window.makeFirstResponder(self)
            }
        }
        override var acceptsFirstResponder: Bool { isEnabled }
        override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
        // The keyboard's ring in the accent, not the system's blue.
        override func becomeFirstResponder() -> Bool { needsDisplay = true; return super.becomeFirstResponder() }
        override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }
        override func draw(_ r: NSRect) {
            super.draw(r)
            guard window?.firstResponder === self, window?.isKeyWindow == true else { return }
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            p.lineWidth = 2; Accent.now.setStroke(); p.stroke()
        }
        override var intrinsicContentSize: NSSize {
            var s = super.intrinsicContentSize
            let t = titleOfSelectedItem ?? ""
            s.width = min(280, (t as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 13)]).width.rounded(.up) + 30)
            return s
        }
    }
    @MainActor final class Coordinator: NSObject {
        var me: Choice
        init(_ me: Choice) { self.me = me }
        @objc func chosen(_ sender: NSPopUpButton) {
            let i = sender.indexOfSelectedItem
            if me.options.indices.contains(i) { me.pick(me.options[i].id) }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> PopUp {
        let p = PopUp(frame: .zero, pullsDown: false)
        p.isBordered = false; p.focusRingType = .none; p.font = .systemFont(ofSize: 13)
        p.target = context.coordinator; p.action = #selector(Coordinator.chosen(_:))
        p.setAccessibilityLabel(label); p.takes = takesKeyboard
        p.setContentHuggingPriority(.required, for: .horizontal)
        return p
    }
    func updateNSView(_ p: PopUp, context: Context) {
        context.coordinator.me = self
        let titles = options.map(\.title), notes = options.map(\.note)
        if p.menu?.items.map(\.title) != titles || p.menu?.items.map({ $0.subtitle ?? "" }) != notes {
            let m = NSMenu()
            for o in options {
                let i = NSMenuItem(title: o.title, action: nil, keyEquivalent: "")
                if !o.note.isEmpty { i.subtitle = o.note }
                m.addItem(i)
            }
            p.menu = m
        }
        let i = options.firstIndex { $0.id == selection } ?? -1
        if p.indexOfSelectedItem != i { p.selectItem(at: i) }
        if p.isEnabled != enabled { p.isEnabled = enabled }
        p.invalidateIntrinsicContentSize()
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView p: PopUp, context: Context) -> CGSize? { p.intrinsicContentSize }
}

/// The colors to choose from, and one of your own.
struct Swatches: View {
    let label: String
    let colors: [(hex: String, name: String)]
    let selection: String          // "accent", or a color
    var accentFirst = false        // the first follows the accent
    let pick: (String) -> Void
    @Environment(AppModel.self) private var model
    @Local private var waiting: Task<Void, Never>? = nil

    var body: some View {
        HStack(spacing: 8) {
            if accentFirst { dot(model.accent, "As the accent", on: selection == "accent") { pick("accent") } }
            ForEach(colors, id: \.hex) { c in
                dot(Color.accent(hex: c.hex) ?? .gray, c.name, on: selection.lowercased() == c.hex) { pick(c.hex) }
            }
            ColorPicker("Custom \(label.lowercased())", selection: Binding(
                get: { Color(hex: selection) ?? model.accent },
                set: { c in      // the wheel says each step of a drag: the last one counts
                    guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
                    let hex = String(format: "#%02x%02x%02x", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
                    waiting?.cancel()
                    waiting = Task { try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled, hex != selection.lowercased() { pick(hex) } }
                }), supportsOpacity: false)
                .labelsHidden().help("Custom")
        }
    }
    private func dot(_ c: Color, _ name: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Circle().fill(c).frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(on ? Color.primary : .clear, lineWidth: 1.5).padding(-3))
                .padding(1).contentShape(Circle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - fields

/// A box that saves on Return or when it's left, if what's in it is right: a mistake turns its edge red, with a ! that says
/// what's wrong, and nothing is saved; Esc puts the saved value back.
struct CheckedField: View {
    let label: String
    let value: String
    var width: CGFloat = 170
    var mono = false
    var placeholder = ""
    var check: (String) -> String = { _ in "" }
    let save: (String) -> Void
    @Local private var text = ""
    @Local private var id = UUID()
    @FocusState private var focused: Bool

    private var wrong: String { check(text) }
    private func done() {
        FieldEsc.set(id, nil)
        guard text != value, check(text).isEmpty else { return }
        save(text)
    }
    var body: some View {
        let bad = wrong
        HStack(spacing: 5) {
            if !bad.isEmpty { Mistake(says: bad) }
            TextField(label, text: $text, prompt: Text(placeholder)).textFieldStyle(.plain).labelsHidden()
                .font(.system(size: 12.5, design: mono ? .monospaced : .default))
                .focused($focused).onSubmit { done() }
                .padding(.horizontal, 7).padding(.vertical, 4).fieldBox(radius: 6)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(bad.isEmpty ? .clear : Color.red.opacity(0.7)))
                .frame(width: width)
        }
        .onAppear { text = value }
        .onChange(of: value) { if !focused { text = value } }
        .onChange(of: focused) {
            if focused { FieldEsc.set(id) { guard text != value else { return false }; text = value; return true } } else { done() }
        }
        .onDisappear { done() }
    }
}

struct Mistake: View {
    let says: String
    @Local private var shown = false
    var body: some View {
        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).font(.system(size: 12))
            .help(says).accessibilityLabel(says)
            .onTapGesture { shown = true }
            .popover(isPresented: $shown) { Text(says).font(.system(size: 12)).padding(10).frame(maxWidth: 260).closesOnEsc { shown = false } }
    }
}

/// A text box as tall as its text, for more than a line. Tab goes to the next field.
struct GrowingText: NSViewRepresentable {
    let label: String
    @Binding var text: String
    var mono = false
    var minLines = 2
    var takesKeyboard = false
    var left: () -> Void = {}
    @Environment(\.isEnabled) private var enabled
    private static let inset = NSSize(width: 8, height: 6)

    final class Box: NSTextView {
        var kept: NSTextStorage?       // a text view made from parts doesn't hold its storage itself
        var left: () -> Void = {}
        var takes = false
        override func insertTab(_ sender: Any?) { window?.selectNextKeyView(self) }
        override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(self) }
        override func resignFirstResponder() -> Bool {
            let ok = super.resignFirstResponder()
            if ok { DispatchQueue.main.async { [weak self] in self?.left() } }
            return ok
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard takes, window != nil else { return }
            takes = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                window?.makeFirstResponder(self)
                setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
            }
        }
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var me: GrowingText
        init(_ me: GrowingText) { self.me = me }
        func textDidChange(_ n: Notification) { if let v = n.object as? NSTextView { me.text = v.string } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    private var attributes: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle(); p.lineSpacing = mono ? 2 : 3
        return [.font: mono ? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) : NSFont.systemFont(ofSize: 13.5), .paragraphStyle: p, .foregroundColor: NSColor.labelColor]
    }
    func makeNSView(context: Context) -> Box {
        let storage = NSTextStorage(), lm = NSLayoutManager(), c = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(lm); lm.addTextContainer(c)
        c.widthTracksTextView = true; c.lineFragmentPadding = 0
        let v = Box(frame: NSRect(x: 0, y: 0, width: 300, height: 40), textContainer: c)
        v.kept = storage
        v.isRichText = false; v.drawsBackground = false; v.allowsUndo = true
        v.textContainerInset = Self.inset
        v.isVerticallyResizable = false; v.isHorizontallyResizable = false
        v.isAutomaticQuoteSubstitutionEnabled = !mono; v.isAutomaticDashSubstitutionEnabled = !mono
        v.isAutomaticTextReplacementEnabled = !mono
        v.typingAttributes = attributes; v.defaultParagraphStyle = attributes[.paragraphStyle] as? NSParagraphStyle
        v.font = attributes[.font] as? NSFont
        v.string = text
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        v.delegate = context.coordinator
        v.setAccessibilityLabel(label)
        v.takes = takesKeyboard
        return v
    }
    func updateNSView(_ v: Box, context: Context) {
        context.coordinator.me = self
        v.left = left
        v.insertionPointColor = Accent.now; v.selectedTextAttributes = Accent.selection
        if v.string != text, !v.hasMarkedText() {
            v.string = text
            v.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: (text as NSString).length))
            v.undoManager?.removeAllActions(withTarget: v.textStorage as Any)
        }
        v.typingAttributes = attributes
        if v.isEditable != enabled { v.isEditable = enabled; v.isSelectable = enabled; v.alphaValue = enabled ? 1 : 0.45 }
    }
    /// Gone from the window with the keyboard still in it (another tab chosen): it was left all the same.
    static func dismantleNSView(_ v: Box, coordinator: Coordinator) { let left = v.left; DispatchQueue.main.async { left() } }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Box, context: Context) -> CGSize? {
        let w = proposal.width.map { $0.isFinite ? max(40, $0) : 300 } ?? 300
        func high(_ s: String) -> CGFloat {
            NSAttributedString(string: s, attributes: attributes)
                .boundingRect(with: NSSize(width: w - 2 * Self.inset.width, height: CGFloat.greatestFiniteMagnitude),
                              options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        }
        let least = high(Array(repeating: "x", count: max(1, minLines)).joined(separator: "\n"))
        let full = high(text.hasSuffix("\n") || text.isEmpty ? text + "x" : text)
        return CGSize(width: w, height: (max(least, full) + 2 * Self.inset.height + 3).rounded(.up))
    }
}

/// The text box in its field, with what to write there while it's empty.
struct TextBox: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var mono = false
    var minLines = 2
    var takesKeyboard = false
    var left: () -> Void = {}
    var body: some View {
        GrowingText(label: label, text: $text, mono: mono, minLines: minLines, takesKeyboard: takesKeyboard, left: left)
            .background(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).font(mono ? .system(size: 12, design: .monospaced) : .system(size: 13.5)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 8).padding(.vertical, 6).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .fieldBox(radius: 7)
    }
}

// MARK: - tokens, and a list of suggestions

/// One after another, on as many lines as they need; the last takes what is left of its line.
struct Flow: Layout {
    var gap: CGFloat = 5
    var lastMin: CGFloat = 0       // the last one's least width; it then fills its line (0: like the others)
    private func place(_ width: CGFloat, _ subs: Subviews) -> (frames: [CGRect], height: CGFloat) {
        var out: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, start = 0
        func centre() { for i in start..<out.count { out[i].origin.y = y + (line - out[i].height) / 2 } }
        for (i, s) in subs.enumerated() {
            let last = i == subs.count - 1 && lastMin > 0
            var size = last ? s.sizeThatFits(ProposedViewSize(width: lastMin, height: nil)) : s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            size.width = last ? lastMin : min(size.width, width)
            if x > 0, x + size.width > width { centre(); start = out.count; y += line + gap; x = 0; line = 0 }
            if last { size.width = max(lastMin, width - x) }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + gap; line = max(line, size.height)
        }
        centre()
        return (out, y + line)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width.map { $0.isFinite ? $0 : 300 } ?? 300
        return CGSize(width: w, height: place(w, subviews).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, f) in zip(subviews, place(bounds.width, subviews).frames) {
            s.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}

struct Suggestion: Identifiable, Equatable {
    let id: String
    var lead = ""      // what kind of thing: tag, item, folder
    let title: String
    var sub = ""
    var count = ""
}

struct Token: Hashable { var text: String; var lead = ""; var out = false }

/// A field that holds tokens and takes more: typing lists what there is, in a window of its own under the field (nothing
/// moves, and no edge cuts it). ↑↓ choose, Return or Tab takes, ⌫ in the empty field drops the last token, Esc closes the
/// list. A leading − takes it as left out.
struct TokenField: View {
    let label: String
    var placeholder = ""
    let tokens: [Token]
    let search: (String) async -> [Suggestion]
    let pick: (Suggestion, Bool) -> Void
    var drop: (Int) -> Void = { _ in }
    var flip: ((Int) -> Void)? = nil
    var free: ((String) -> Void)? = nil      // Return with nothing in the list: what's typed itself
    var icon = ""
    var takesKeyboard = false
    var focusAsk = 0                         // bumped: the cursor goes in it
    @Environment(\.isEnabled) private var enabled
    @Local private var text = ""
    @Local private var rows: [Suggestion] = []
    @Local private var index = 0
    @Local private var none = false          // looked, and nothing matches
    @Local private var id = UUID()
    @FocusState private var focused: Bool

    private func close() { rows = []; none = false; index = 0 }
    private func take(_ i: Int) {
        guard rows.indices.contains(i) else { return }
        let r = rows[i], out = text.hasPrefix("-") || text.hasPrefix("−")
        text = ""; close(); focused = true
        pick(r, out)
    }
    private func enter() {
        if !rows.isEmpty { take(index); return }
        let t = text.trimmingCharacters(in: .whitespaces)
        if let free, !t.isEmpty { text = ""; close(); free(t) }
    }
    private var bare: String { text.trimmingCharacters(in: CharacterSet(charactersIn: "+-− ")) }

    var body: some View {
        Flow(lastMin: 120) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { i, t in chip(i, t) }
            TextField(label, text: $text, prompt: Text(tokens.isEmpty ? placeholder : "")).textFieldStyle(.plain).labelsHidden()
                .font(.system(size: 13)).focused($focused).padding(.vertical, 2)
                .onSubmit { enter() }
                .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { p in
                    guard !rows.isEmpty else { return .ignored }
                    index = (index + (p.key == .downArrow ? 1 : rows.count - 1)) % rows.count
                    return .handled
                }
                .onKeyPress(.tab) { if rows.isEmpty { return .ignored }; take(index); return .handled }
                .onKeyPress(keys: Keys.backspace) { _ in
                    guard text.isEmpty, !tokens.isEmpty else { return .ignored }
                    drop(tokens.count - 1); return .handled
                }
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .frame(minHeight: 30)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .fieldBox(radius: 7)
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.tint.opacity(focused ? 0.8 : 0)))
        .background(SuggestAnchor(rows: rows, index: index, none: none, pick: take, close: { text = ""; close() }))
        .opacity(enabled ? 1 : 0.45)
        .task(id: text) {
            let q = bare
            guard focused, !q.isEmpty else { close(); return }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let got = Array(await search(q).prefix(12))
            guard !Task.isCancelled else { return }
            rows = got; index = 0; none = got.isEmpty && free == nil
        }
        .onChange(of: focused) {
            if focused { FieldEsc.set(id) { guard !text.isEmpty || !rows.isEmpty else { return false }; text = ""; close(); return true } }
            else { FieldEsc.set(id, nil); close() }
        }
        .onChange(of: focusAsk) { focused = true }
        .onAppear { if takesKeyboard { focused = true } }
        .onDisappear { FieldEsc.set(id, nil) }
    }

    private func chip(_ i: Int, _ t: Token) -> some View {
        HStack(spacing: 4) {
            if !icon.isEmpty { Image(systemName: icon).font(.system(size: 10)).foregroundStyle(.secondary) }
            if !t.lead.isEmpty { Text(t.lead).font(.system(size: 11)).foregroundStyle(.secondary) }
            if let flip {
                Button { flip(i) } label: { Text(t.text).strikethrough(t.out).lineLimit(1) }.buttonStyle(.plain)
                    .help(t.out ? "Take it in" : "Leave it out")
            } else { Text(t.text).lineLimit(1) }
            Button { drop(i) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary).padding(3).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Remove").accessibilityLabel("Remove \(t.text)")
        }
        .font(.system(size: 12.5)).foregroundStyle(t.out ? Color.red : Color.primary)
        .padding(.leading, 7).padding(.trailing, 3).padding(.vertical, 2)
        .background((t.out ? Color.red : Color.primary).opacity(t.out ? 0.1 : 0.07), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Where the list of suggestions hangs from: it is a window of its own that never takes the keyboard.
struct SuggestAnchor: NSViewRepresentable {
    let rows: [Suggestion]
    let index: Int
    let none: Bool
    let pick: (Int) -> Void
    let close: () -> Void

    private final class ListPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private final class ListHost: NSHostingView<SuggestList> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    @MainActor final class Coordinator {
        private var panel: ListPanel?
        private var host: ListHost?
        private var scrolling: NSObjectProtocol?
        func show(_ me: SuggestAnchor, _ v: NSView) {
            guard !me.rows.isEmpty || me.none, let w = v.window else { hide(); return }
            let r = w.convertToScreen(v.convert(v.bounds, to: nil))
            let width = max(300, min(r.width, 460)), n = max(1, me.rows.count)
            let high = CGFloat(min(n, 9)) * SuggestList.row + 8
            let list = SuggestList(rows: me.rows, index: me.index, pick: me.pick)
            if let host { host.rootView = list } else {
                let p = ListPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
                p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.isReleasedWhenClosed = false
                let h = ListHost(rootView: list)
                p.contentView = h; panel = p; host = h
                scrolling = NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: nil, queue: .main) { [weak self] n in
                    MainActor.assumeIsolated {      // the page scrolled away from under the list
                        guard let self, let s = n.object as? NSView, s.window !== self.panel, self.panel?.isVisible == true else { return }
                        me.close()
                    }
                }
            }
            guard let panel else { return }
            let floor = w.screen?.visibleFrame.minY ?? 0
            let y = r.minY - 4 - high < floor ? r.maxY + 4 : r.minY - 4 - high
            panel.setFrame(NSRect(x: r.minX, y: y, width: width, height: high), display: true)
            if panel.parent !== w { panel.parent?.removeChildWindow(panel); w.addChildWindow(panel, ordered: .above) }
        }
        func hide() {
            guard let panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        func end() {
            hide()
            if let scrolling { NotificationCenter.default.removeObserver(scrolling) }
            scrolling = nil; panel = nil; host = nil
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        let c = context.coordinator, me = self
        DispatchQueue.main.async { [weak v] in if let v { c.show(me, v) } }
    }
    static func dismantleNSView(_ v: NSView, coordinator: Coordinator) { MainActor.assumeIsolated { coordinator.end() } }
}

struct SuggestList: View {
    static let row: CGFloat = 26
    let rows: [Suggestion]
    let index: Int
    let pick: (Int) -> Void
    @Local private var over = -1
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    if rows.isEmpty { Text("No matches").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).frame(height: Self.row) }
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                        HStack(spacing: 8) {
                            if !r.lead.isEmpty { Text(r.lead).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading) }
                            Text(r.title).lineLimit(1).layoutPriority(1)
                            if !r.sub.isEmpty { Text(r.sub).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer(minLength: 0)
                            if !r.count.isEmpty { Text(r.count).font(.system(size: 11)).foregroundStyle(.secondary) }
                        }
                        .padding(.horizontal, 9).frame(height: Self.row)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(i == index ? 0.1 : i == over ? 0.05 : 0)))
                        .contentShape(Rectangle())
                        .onTapGesture { pick(i) }
                        .onHover { if $0 { over = i } else if over == i { over = -1 } }
                        .id(i)
                    }
                }
                .font(.system(size: 13)).padding(4)
            }
            .onChange(of: index) { proxy.scrollTo(index) }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
    }
}

// MARK: - saving as you go

/// Saves a moment after the last change: `later` replaces what was waiting; `now` does it at once; `drop` forgets it.
@MainActor final class SaveSoon {
    private var task: Task<Void, Never>?
    private var job: (() async -> Void)?
    var waiting: Bool { job != nil }
    func later(_ seconds: Double, _ job: @escaping () async -> Void) {
        task?.cancel(); self.job = job
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.now() }
        }
    }
    func now() {
        task?.cancel(); task = nil
        guard let job else { return }
        self.job = nil
        Task { await job() }
    }
    func drop() { task?.cancel(); task = nil; job = nil }
}
