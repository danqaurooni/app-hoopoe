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
                        if model.messages.isEmpty && !model.showsBusy { EmptyChat() }
                        ForEach(model.messages) { m in MessageRow(message: m).id(m.id) }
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
                    .frame(maxWidth: 820)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: model.messages.count) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: model.busy) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            Composer()
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
        }
        .navigationTitle(model.current?.title ?? "New conversation")
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar {
            ToolbarItem {
                Button { model.palette = .conversations } label: { Image(systemName: "magnifyingglass") }.help("Search conversations (⌘O)")
            }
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
        VStack(spacing: 8) {
            Image(systemName: "bubble.left").font(.largeTitle).foregroundStyle(.tertiary)
            Text("New conversation").font(.title3).foregroundStyle(.secondary)
            Text("⌘E add to the environment · ⌘R sources · ⌘O conversations · ⌘P commands")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
    }
}

struct MessageRow: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage

    var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 80)
                Text(message.content)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if let v = message.run?.voice, !v.isEmpty {
                    Label(model.voiceName(v), systemImage: "person.wave.2").font(.caption).foregroundStyle(.secondary)
                }
                Text(Self.render(message.content))
                    .textSelection(.enabled)
                    .lineSpacing(3)
                    .environment(\.openURL, OpenURLAction { url in handle(url) })
                if let run = message.run, !run.sources.isEmpty {
                    Text("\(run.sources.count) source\(run.sources.count == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(.secondary)
                        .onTapGesture { model.palette = .sources(nil) }
                        .help("Citations and sources (⌘R)")
                }
            }
            .padding(.trailing, 40)
        }
    }

    private func handle(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == "ibid" else { return .systemAction }
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host == "cite", let key = parts.first {
            let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value ?? ""
            if page.isEmpty { model.palette = .sources(nil) }
            else { model.citePreview = CitePreview(key: key, page: page) }
        } else if url.host == "note", let title = parts.first {
            model.openNote(title)
        }
        return .handled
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
                out += "[[\(key)]](ibid://cite/\(key)?page=\(page))"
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
        VStack(alignment: .leading, spacing: 6) {
            TextField("Ask about your sources", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(1...10)
                .focused($focused)
                .onSubmit { model.send() }
                .padding(.horizontal, 4)
            HStack(spacing: 2) {
                Menu {
                    Button("Attach a File…") { model.attachFiles() }
                    Button("Add to the Environment…") { model.palette = .environment(nil) }
                    Button("Collections…") { model.palette = .collections }
                    Button("Sources…") { model.palette = .sources(nil) }
                    Divider()
                    Button("New Persistent Instruction…") { model.instructionDraft = InstructionDraft(name: "", body: newInstructionTemplate) }
                    Button("Import Skill…") { model.importSkills() }
                } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Attach, add to the environment, import a skill")
                Button { model.dictate() } label: { Image(systemName: "mic") }
                    .buttonStyle(.borderless).help("Dictate (macOS Dictation)")
                Menu {
                    Button("Start Dictation") { model.dictate() }
                    Button("Dictation Language and Shortcut…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                } label: { Image(systemName: "chevron.down").font(.caption2) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Dictation options")
                Spacer(minLength: 8)
                Text("Ibid. is AI and can make mistakes. Check the citations.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                SettingsMenu()
                Button { model.send() } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(canSend ? Color.accentColor : Color.secondary.opacity(0.4)))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help("Send (↵)")
            }
        }
        .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.12)))
        .onChange(of: model.focusAsk) { focused = true }
        .onAppear { focused = true }
    }

    private var canSend: Bool { !model.busy && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Depth · Length · Language · Voice, as choices.
struct SettingsMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let c = model.controls
        Menu {
            ForEach(Controls.choices) { ch in
                Picker(ch.title, selection: Binding(get: { model.controls[ch.id] }, set: { model.setControl(ch.id, $0) })) {
                    ForEach(ch.options) { o in Text(o.label).tag(o.id) }
                }
                .pickerStyle(.inline)
            }
            Picker("Voice", selection: Binding(get: { model.controls.voice }, set: { model.setControl("voice", $0) })) {
                Text("Neutral").tag("")
                ForEach(model.voices) { v in Text(v.name).tag(v.id) }
            }
            .pickerStyle(.inline)
            Button("New Voice…") { model.selectLeft(.voices); model.newInLeftTab() }
        } label: {
            HStack(spacing: 4) {
                if !c.voice.isEmpty { Image(systemName: "person.wave.2"); Text(model.voiceName(c.voice)); Text("·").foregroundStyle(.secondary) }
                Text(Controls.label("depth", c.depth))
                Text("·").foregroundStyle(.secondary)
                Text(Controls.label("length", c.length))
                Text("·").foregroundStyle(.secondary)
                Text(Controls.label("language", c.language))
            }
            .font(.callout)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Conversation settings: depth, length, language, voice")
    }
}

// MARK: - a cited page

struct CitePreviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let cite: CitePreview

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("\(cite.key) · p. \(cite.page)").font(.headline)
                Spacer()
                Button("Open PDF") { model.openPDF(cite.key, page: cite.page) }
                Button("Show in Zotero") { model.showInZotero(cite.key) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let url = model.pageImageURL(cite.key, cite.page) {
                ScrollView {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let img): img.resizable().scaledToFit()
                        case .failure: Text("Couldn't render that page.").foregroundStyle(.secondary).padding(40)
                        default: ProgressView().padding(60)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 620, height: 760)
    }
}

// MARK: - persistent instructions

struct InstructionEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Local var draft: InstructionDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(draft.existingID == nil ? "New persistent instruction" : "Edit persistent instruction").font(.headline)
            TextField("Name, e.g. Close reading", text: $draft.name)
            TextEditor(text: $draft.body)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 280)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
            Text("Written like a skill.md: Ibid. follows it in every answer of the conversations it's added to.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if let id = draft.existingID {
                    Button("Delete", role: .destructive) { model.deleteInstruction(id); dismiss() }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let d = draft
                    Task { await model.saveInstruction(d) }
                    dismiss()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 640)
    }
}
