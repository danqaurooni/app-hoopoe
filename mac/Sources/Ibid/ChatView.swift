import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ChatView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(model.messages.enumerated()), id: \.element.id) { i, m in MessageRow(message: m, index: i).id(m.id) }
                        if model.showsBusy {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(model.step).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(.leading, 4)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .frame(maxWidth: model.transcriptWidth + 56)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: model.messages.count) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: model.busy) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            Composer()
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .frame(maxWidth: model.transcriptWidth + 40)
                .frame(maxWidth: .infinity)
        }
        .overlay {
            if model.messages.isEmpty && !model.showsBusy { EmptyChat().allowsHitTesting(false) }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in await model.attach(url) } }
                }
            }
            return true
        }
    }
}

struct EmptyChat: View {
    var body: some View {
        Image(systemName: "bubble.left.and.bubble.right")
            .font(.system(size: 68))
            .foregroundStyle(.tertiary)
            .accessibilityLabel("New conversation")
    }
}

struct MessageRow: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage
    var index = 0   // its place in the conversation: ⌃↑ ⌃↓ move through messages by it

    var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 80)
                LinkText(text: AttributedString(message.content), size: model.respSize, design: model.respDesign ?? model.fontDesign,
                         linkColor: .white, textColor: .white, index: index, maxWidth: model.transcriptWidth * 0.75, hugs: true) { _ in }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(model.accent, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if let v = message.run?.voice, !v.isEmpty {
                    Label(model.voiceName(v), systemImage: "person.wave.2").font(.caption).foregroundStyle(.secondary)
                }
                // AppKit-drawn, so the pointer turns into a hand over citations and note links.
                LinkText(text: Self.render(message.content), size: model.respSize, design: model.respDesign ?? model.fontDesign,
                         linkColor: model.citeColor ?? model.accent, index: index) { url in
                    if !handle(url) { NSWorkspace.shared.open(url) }
                }
                if let run = message.run, !run.sources.isEmpty { SourcesList(sources: run.sources) }
            }
            .padding(.trailing, 40)
        }
    }

    /// Settings → General: the response font (or the interface's) at the transcript's text size.
    private var responseFont: Font { .system(size: model.respSize, design: model.respDesign ?? model.fontDesign) }

    /// Ibid.'s own links (citations, notes); false for any other, which the system opens.
    private func handle(_ url: URL) -> Bool {
        guard url.scheme == "ibid" else { return false }
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host == "cite", let key = parts.first {
            let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value ?? ""
            if page.isEmpty { model.palette = .sources(nil) }
            else { model.citePreview = CitePreview(key: key, page: page) }
        } else if url.host == "note", let title = parts.first {
            model.openNote(title)
        }
        return true
    }

    /// Markdown with Ibid.'s citation forms made clickable: [ABCD1234] (a Zotero item, with the page
    /// named just before it) and [[Note title]] (an Obsidian note).
    static func render(_ text: String) -> AttributedString {
        var s = text
        if let rx = try? NSRegularExpression(pattern: #"\[\[([^\]|#]+)(?:#[^\]|]+)?\]\]"#) {
            let ns = s as NSString
            var out = "", last = 0
            for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let title = ns.substring(with: m.range(at: 1))
                out += "[\(title)](ibid://note/\(title.urlPath))"
                last = m.range.location + m.range.length
            }
            s = out + ns.substring(from: last)
        }
        // "(Goffman & Lemert 2007, p. 78) [EFAFL2VK]": the citation itself becomes the link (in the citation color);
        // the item keys after it are dropped. The page, if the citation gives one, goes with the link.
        if let rx = try? NSRegularExpression(pattern: #"\(([^()\[\]]{3,200})\)((?:\s*\[[A-Z0-9]{8}\])+)"#),
           let keyRx = try? NSRegularExpression(pattern: #"[A-Z0-9]{8}"#),
           let pageRx = try? NSRegularExpression(pattern: #"\bpp?\.\s*(\d+)"#) {
            let ns = s as NSString
            var out = "", last = 0
            for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let cite = ns.substring(with: m.range(at: 1))
                let keys = ns.substring(with: m.range(at: 2)) as NSString
                let key = keyRx.firstMatch(in: keys as String, range: NSRange(location: 0, length: keys.length)).map { keys.substring(with: $0.range) } ?? ""
                let cns = cite as NSString
                let page = pageRx.matches(in: cite, range: NSRange(location: 0, length: cns.length)).last.map { cns.substring(with: $0.range(at: 1)) } ?? ""
                out += "[(\(cite))](ibid://cite/\(key)?page=\(page))"
                last = m.range.location + m.range.length
            }
            s = out + ns.substring(from: last)
        }
        // A key on its own, with no citation before it: a small "(source)" link instead of the code.
        if let rx = try? NSRegularExpression(pattern: #"\[([A-Z0-9]{8})\](?!\()"#),
           let pageRx = try? NSRegularExpression(pattern: #"\bpp?\.\s*(\d+)"#) {
            let ns = s as NSString
            var out = "", last = 0
            for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let key = ns.substring(with: m.range(at: 1))
                let from = max(0, m.range.location - 70)
                let before = ns.substring(with: NSRange(location: from, length: m.range.location - from))
                let bns = before as NSString
                let page = pageRx.matches(in: before, range: NSRange(location: 0, length: bns.length)).last.map { bns.substring(with: $0.range(at: 1)) } ?? ""
                out += "[(source)](ibid://cite/\(key)?page=\(page))"
                last = m.range.location + m.range.length
            }
            s = out + ns.substring(from: last)
        }
        // Inline Markdown only keeps line breaks; give lists and headings a plain-text form first.
        s = s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var l = String(line)
            if let r = l.range(of: #"^(\s*)[-*+] "#, options: .regularExpression) { l.replaceSubrange(r, with: l[r].replacingOccurrences(of: #"[-*+] "#, with: "• ", options: .regularExpression)) }
            if let r = l.range(of: #"^#{1,6}\s+"#, options: .regularExpression) { l = "**" + l[r.upperBound...] + "**" }
            return l
        }.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: options)) ?? AttributedString(text)
    }
}

// MARK: - the question box

struct Composer: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                AttachedChips()
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Ask about your sources", text: $model.draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .lineLimit(1...10)
                        .focused($focused)
                        .onSubmit { model.send() }
                        .padding(.vertical, 4)
                    Button { model.send() } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(canSend ? model.accent : Color.secondary.opacity(0.4)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("Send (↵)")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Surface.field, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.12)))

            // Under the box: add and dictate on the left; Vault, Library and Web in the middle; the voice and the
            // answer settings on the right.
            HStack(spacing: 6) {
                Button { model.attachFiles() } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("Attach a file… (⇧⌘A)")
                Button { model.dictate() } label: { Image(systemName: "mic") }
                    .buttonStyle(.borderless).help("Dictate (⌥⌘D)")
                Menu {
                    Button("Start Dictation") { model.dictate() }
                    Button("Dictation Language and Shortcut…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                } label: { Image(systemName: "chevron.down").font(.caption2) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Dictation options")
                Spacer(minLength: 8)
                VoiceMenu()
                AnswerChip(key: "depth")
                AnswerChip(key: "length")
                AnswerChip(key: "language")
                ModelMenu()
                ModelInfo()
            }
            .padding(.horizontal, 8)
            .foregroundStyle(.secondary)
            .overlay { SourceToggles() }   // centred under the box, whatever is on either side
        }
        .onChange(of: model.focusAsk) { focused = true }
        .onChange(of: focused) { _, f in model.composerFocused = f }
        .onAppear { focused = true }
    }

    private var canSend: Bool { !model.busy && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Vault, Library and Web: what this conversation may draw on. Each is only its picture: bright on a light tile when on,
/// dimmed when off. Click, or Space when it has the keyboard, to switch it.
struct SourceToggles: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 4) {
            ForEach([Attachment.vault, .library, .web], id: \.key) { a in
                // Usable only when it can be reached: a connected vault, Zotero running, an internet connection.
                let why = a.type == "vault" ? (model.vaultReady ? nil : model.vaultProblem) : model.sourceProblems[a.type]
                let off = why != nil
                let on = model.has(a.type) && !off
                let l = model.label(a)
                Button { model.toggle(a) } label: {
                    Group {
                        if a.type == "vault" { VaultGlyph() } else { Symbol(l.symbol) }
                    }
                    .foregroundStyle(on ? Color.primary : Color.secondary.opacity(0.45))
                    .frame(width: 30, height: 24)
                    .background(on ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(off)
                .opacity(off ? 0.5 : 1)
                .help(off ? "\(l.title): \(why ?? "")" : "\(l.title): \(on ? "on" : "off")")
                .accessibilityLabel(l.title)
                .accessibilityValue(on ? "On" : "Off")
                .accessibilityAddTraits(.isToggle)
            }
        }
    }
}

/// Who answers: Neutral, or a voice. Its own control, apart from the answer settings.
/// Model and effort, as in Claude Desktop: the model's name at the right of the composer, a menu of models and
/// effort levels. The choice stays with the conversation and becomes the default for new ones.
struct ModelMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let c = model.controls
        let name = Controls.models.first { $0.id == c.model }?.name ?? c.model.capitalized
        let effort = c.model == "haiku" ? "" : c.effort
        Menu {
            Section("Model") {
                ForEach(Controls.models) { m in
                    Toggle(isOn: Binding(get: { c.model == m.id }, set: { if $0 { model.setControl("model", m.id) } })) {
                        Text(m.name)
                        Text(m.about)
                    }
                }
            }
            Section("Effort") {
                ForEach(Controls.efforts) { e in
                    Toggle(e.label, isOn: Binding(get: { c.effort == e.id }, set: { if $0 { model.setControl("effort", e.id) } }))
                        .disabled(c.model == "haiku" && !e.id.isEmpty)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(name)
                if !effort.isEmpty {
                    Text(Controls.efforts.first { $0.id == effort }?.label ?? effort).foregroundStyle(.tertiary)
                }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Model: \(name)" + (effort.isEmpty ? "" : " · effort: \(effort)") + (c.model == "haiku" ? " (Haiku has no effort setting)" : ""))
    }
}

/// The ⓘ beside the model menu: which model and effort to use, as a card that shows while the pointer is on it
/// (a click keeps it open until you click elsewhere).
struct ModelInfo: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    @State private var pinned = false
    @State private var shown = false

    var body: some View {
        Button { pinned.toggle(); shown = pinned || hovering } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(shown ? model.accent : .secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Which model to use")
        .onHover { h in
            hovering = h
            if h {
                // a short pause, so passing over it doesn't flash the card
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if hovering { shown = true } }
            } else if !pinned {
                shown = false
            }
        }
        .popover(isPresented: Binding(get: { shown }, set: { shown = $0; if !$0 { pinned = false } }), arrowEdge: .top) {
            ModelCheatSheet()
        }
    }
}

private struct ModelCheatSheet: View {
    private let lines: [(String, String)] = [
        ("Opus", "for most questions. Anthropic's “strongest daily driver”."),
        ("Turn effort up", "before switching models. Medium is Claude Code's default."),
        ("Fable", "when Opus falls short: long research, hard synthesis, a finished piece of writing. Twice Opus's price."),
        ("Sonnet, Haiku", "for quick lookups."),
        ("Max effort", "costs the most; save it for questions that need it."),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Which model?").font(.system(size: 12, weight: .semibold))
            ForEach(lines, id: \.0) { l in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•").foregroundStyle(.secondary)
                    (Text(l.0).bold() + Text(" " + l.1))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 12))
        .padding(14)
        .frame(width: 320, alignment: .leading)
    }
}

struct VoiceMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let v = model.controls.voice
        Menu {
            Picker("Voice", selection: Binding(get: { model.controls.voice }, set: { model.setControl("voice", $0) })) {
                Text("Neutral").tag("")
                ForEach(model.voices) { v in Text(v.name).tag(v.id) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "person.wave.2")
                Text(model.voiceName(v)).lineLimit(1)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Voice: " + model.voiceName(v))
    }
}

/// Instructions and referenced conversations, above the question: × removes one. Files are in Scope.
struct AttachedChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.env.filter { $0.type == "prompt" || $0.type == "conversation" }
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items, id: \.key) { a in
                        let l = model.label(a)
                        HStack(spacing: 5) {
                            Symbol(l.symbol).foregroundStyle(.secondary)
                            Text(l.title).lineLimit(1).frame(maxWidth: 180, alignment: .leading)
                            Button { model.remove(a) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                                .buttonStyle(.borderless).help("Remove from this conversation")
                        }
                        .font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .contentShape(Capsule())
                        .onTapGesture(count: 2) { openChip(a) }
                        .contextMenu { AttachmentActions(a: a) }
                        .help(l.sub.isEmpty ? l.title : l.sub)
                    }
                }
            }
        }
    }

    private func openChip(_ a: Attachment) {
        switch a.type {
        case "prompt":
            if let id = a.id { model.editSkill(id) }
        case "conversation": if let id = a.id { model.open(id) }
        case "note": model.openNotePath(a.path ?? "", title: a.title ?? "")
        default: break
        }
    }
}

/// Depth, Length or Language as a wordless chip showing the conversation's default. Hover (or focus it) and the other
/// choices slide out beside it; click one. ←→ change it from the keyboard. Asking for more or less in a question
/// ("elaborate", "briefly") changes that one answer and leaves this default alone.
struct AnswerChip: View {
    @Environment(AppModel.self) private var model
    let key: String
    @Local private var hover = false
    @FocusState private var focused: Bool

    var body: some View {
        let choice = Controls.choices.first { $0.id == key }!
        let current = model.controls[key]
        let open = hover || focused
        HStack(spacing: 2) {
            ForEach(choice.options) { o in
                if open || o.id == current {
                    Button { model.setControl(key, o.id) } label: {
                        AnswerGlyph(key: key, value: o.id)
                            .frame(width: 26, height: 22)
                            .foregroundStyle(o.id == current ? Color.primary : Color.secondary)
                            .background(o.id == current && open ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(choice.title): \(o.label)")
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
        }
        .padding(2)
        .background(open ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .animation(.snappy(duration: 0.18), value: open)
        .onHover { hover = $0 }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1, choice) }
        .onKeyPress(.rightArrow) { step(1, choice) }
        .help("\(choice.title): \(Controls.label(key, current)), this conversation's default. Ask for more or less in a question to change one answer.")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(choice.title): \(Controls.label(key, current))")
    }

    private func step(_ d: Int, _ choice: Controls.Choice) -> KeyPress.Result {
        let ids = choice.options.map(\.id)
        guard let i = ids.firstIndex(of: model.controls[key]) else { return .ignored }
        let j = max(0, min(ids.count - 1, i + d))
        if j != i { model.setControl(key, ids[j]) }
        return .handled
    }
}

/// The pictures on the chips. Depth: one layer, two, three. Length: a line and a half, a paragraph, two paragraphs.
/// Language: "ab" and "Ab" in a plain face, and a very serif "Ab" for technical.
struct AnswerGlyph: View {
    let key: String
    let value: String

    var body: some View {
        switch key {
        case "depth":
            // Layers stacked upward: one for Fast, two for Standard, three for Deep.
            if value == "fast" {
                Path { p in
                    p.move(to: CGPoint(x: 1, y: 8)); p.addLine(to: CGPoint(x: 8, y: 4.5)); p.addLine(to: CGPoint(x: 15, y: 8))
                    p.addLine(to: CGPoint(x: 8, y: 11.5)); p.closeSubpath()
                }
                .stroke(style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                .frame(width: 16, height: 16)
            } else {
                Image(systemName: value == "standard" ? "square.2.layers.3d" : "square.3.layers.3d")
                    .font(.system(size: 14))
                    .frame(width: 18, height: 16)
            }
        case "length":
            let blocks: [[CGFloat]] = value == "sentence" ? [[14, 7]] : value == "paragraph" ? [[14, 14, 14, 8]] : [[14, 14, 8], [14, 14, 6]]
            VStack(alignment: .leading, spacing: 3) {
                ForEach(blocks.indices, id: \.self) { b in
                    VStack(alignment: .leading, spacing: 1.6) {
                        ForEach(blocks[b].indices, id: \.self) { l in Capsule().frame(width: blocks[b][l], height: 1.6) }
                    }
                }
            }
            .frame(width: 16, height: 16)
        default:
            // Simple and Standard in a plain sans; Technical in a high-contrast Didone, for detail.
            Text(value == "simple" ? "ab" : "Ab")
                .font(value == "technical"
                      ? (NSFont(name: "Bodoni 72", size: 14) != nil ? .custom("Bodoni 72", size: 14).weight(.bold) : .system(size: 14, weight: .bold, design: .serif))
                      : .system(size: 12, weight: .medium))
                .frame(width: 20, height: 16)
        }
    }
}

// MARK: - a cited page

/// Under an answer: the sources it drew on, folded to one line; unfolded, each source with its pages.
/// A source opens in the preview at its first page.
struct SourcesList: View {
    @Environment(AppModel.self) private var model
    let sources: [Source]
    @Local private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.snappy(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 4) {
                    Text("Sources (\(sources.count))")
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide the sources" : "The sources this answer drew on")
            if open {
                ForEach(sources) { s in
                    Button {
                        if let p = s.pages.first { model.citePreview = CitePreview(key: s.key, page: p) } else { model.showInZotero(s.key) }
                    } label: {
                        (Text(s.authors.isEmpty ? "—" : s.authors) + Text(s.year.isEmpty ? "" : " (\(s.year))") + Text(s.title.isEmpty ? "" : ". ")
                         + Text(s.title).italic() + Text(s.pages.isEmpty ? "" : ", p. " + s.pages.prefix(6).joined(separator: ", ")))
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help(s.pages.isEmpty ? "Show in Zotero" : "Open at page \(s.pages[0])")
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }
}

/// A citation's source, opened where it was cited: a PDF at its page (scroll or ←→ through the whole document),
/// an EPUB at the cited passage (←→ to the passages before and after). One button: open it in Zotero.
struct CitePreviewView: View {
    @Environment(AppModel.self) private var model
    let cite: CitePreview
    @Local private var info: ItemFile? = nil
    @Local private var passagePage = 0
    @Local private var passage: String? = nil
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.map { $0.title.isEmpty ? "Untitled" : $0.title } ?? " ")
                        .font(.headline).lineLimit(2)
                    Text(info.map { [$0.authors, $0.year].filter { !$0.isEmpty }.joined(separator: " · ") } ?? " ")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                ZoteroButton { model.showInZotero(cite.key, page: info?.kind == "pdf" ? currentPDFPage : "\(passagePage)") }
            }
            .padding(.horizontal, 16)
            .padding(.top, 30)   // clear of the window's top edge, where it is dragged
            .padding(.bottom, 10)
            Divider()
            Group {
                if let info {
                    if info.kind == "pdf", let path = info.path {
                        PDFPreview(path: path, page: Int(cite.page) ?? 1, current: $pdfPage)
                    } else {
                        epub(info)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: 680, height: 820)
        .task {
            passagePage = Int(cite.page) ?? 1
            info = await model.itemInfo(cite.key, page: cite.page)
            if info?.kind != "pdf" { await loadPassage() }
        }
    }

    @Local private var pdfPage = 0
    private var currentPDFPage: String { pdfPage > 0 ? "\(pdfPage)" : cite.page }

    @ViewBuilder private func epub(_ info: ItemFile) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(passage ?? (info.kind == nil ? "This item has no PDF or EPUB on this Mac." : "Reading…"))
                    .font(.system(size: model.respSize, design: model.respDesign ?? model.fontDesign))
                    .textSelection(.enabled)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            if info.kind != nil {
                Divider()
                HStack {
                    Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 28, height: 22) }
                        .buttonStyle(.borderless).disabled(passagePage <= 1).help("Before (←)")
                    Text("Location \(passagePage)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 28, height: 22) }
                        .buttonStyle(.borderless).help("After (→)")
                }
                .padding(8)
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.upArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.downArrow) { step(1); return .handled }
    }

    private func step(_ d: Int) {
        let n = max(1, passagePage + d)
        guard n != passagePage else { return }
        passagePage = n
        Task { await loadPassage() }
    }

    private func loadPassage() async {
        passage = nil
        guard let api = model.api,
              let d = try? await api.json("/api/items/\(cite.key)/passage/\(passagePage)") as? [String: Any] else {
            passage = "Nothing more here."
            return
        }
        passage = (d["text"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Nothing more here."
    }
}

/// "Show in Zotero": Zotero's red Z and an arrow out, in a pill (option D).
struct ZoteroButton: View {
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ZoteroMark().fill(Color(red: 0.8, green: 0.16, blue: 0.21)).frame(width: 14, height: 14)
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.primary.opacity(hover ? 0.14 : 0.08), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Show in Zotero")
        .accessibilityLabel("Show in Zotero")
    }
}

/// Zotero's Z (its shape from Simple Icons, CC0).
struct ZoteroMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 21.231, y: 2.462))
        p.addLine(to: CGPoint(x: 7.180, y: 20.923))
        p.addLine(to: CGPoint(x: 21.744, y: 20.923))
        p.addLine(to: CGPoint(x: 21.744, y: 24.000))
        p.addLine(to: CGPoint(x: 2.256, y: 24.000))
        p.addLine(to: CGPoint(x: 2.256, y: 21.538))
        p.addLine(to: CGPoint(x: 16.308, y: 3.076))
        p.addLine(to: CGPoint(x: 2.975, y: 3.076))
        p.addLine(to: CGPoint(x: 2.975, y: 0.000))
        p.addLine(to: CGPoint(x: 21.231, y: 0.000))
        p.addLine(to: CGPoint(x: 21.231, y: 2.462))
        p.closeSubpath()
        let k = min(rect.width, rect.height) / 24
        return p.applying(CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

// MARK: - persistent instructions

/// A skill, in the middle pane: its name and its SKILL.md text. ⌘S saves.
struct SkillPage: View {
    @Environment(AppModel.self) private var model
    let id: String?
    @Local private var name: String
    @Local private var text: String

    /// Made with the skill's text already in hand, so the page appears complete.
    init(id: String?, prompt: Prompt?) {
        self.id = id
        _name = Local(wrappedValue: prompt?.name ?? "")
        _text = Local(wrappedValue: prompt?.body ?? newInstructionTemplate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Name, e.g. Close reading", text: $name)
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(Surface.field, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
            HStack {
                Text("Written like a SKILL.md: Ibid. follows it in every answer of the conversations it's used in.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let id { Button("Delete…", role: .destructive) { model.deleteSkill(id) } }
                Button("Save") { save() }
                    .keyboardShortcut("s")
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(maxWidth: 900, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
    }

    private func save() {
        let d = InstructionDraft(existingID: id, name: name, body: text)
        Task {
            await model.saveInstruction(d)
            // A new skill: show it under its own id, so saving again updates it.
            if id == nil, let p = model.prompts.last(where: { $0.name == d.name }) { model.editSkill(p.id) }
        }
    }
}
