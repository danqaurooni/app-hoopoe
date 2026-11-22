import AppKit
import SwiftUI

/// The right sidebar, in four tabs: ELI (a selected passage explained, as it is written), the conversation's scratch
/// pad (typed in, or filled from the question box with /scratchpad), its attachments, and its memory.
struct Inspector: View {
    @Environment(AppModel.self) private var model
    enum Field: Hashable { case eli, pad, files, memory }
    @FocusState private var focus: Field?

    var body: some View {
        @Bindable var model = model
        let files = model.env.filter { $0.type == "file" || $0.type == "note" }
        let padHasNotes = !(model.pads[model.padKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let waiting = model.memory.filter(\.waits).count
        VStack(spacing: 0) {
            HStack {
                TabPills(tabs: [
                    .init(id: "eli", title: "ELI", symbol: "lightbulb", help: "Explanations of passages you select"),
                    .init(id: "pad", title: "Scratch Pad", symbol: "square.and.pencil", badge: padHasNotes ? "•" : nil,
                          help: "This conversation's scratch pad. From the question box: /scratchpad and what to add"),
                    .init(id: "files", title: "Attachments", symbol: "paperclip", badge: files.isEmpty ? nil : "\(files.count)",
                          help: "Files and notes attached to this conversation"),
                    .init(id: "memory", title: "Memory", symbol: "brain", badge: waiting > 0 ? "\(waiting)" : nil,
                          help: waiting > 0 ? "Memory: \(waiting) waiting for your approval" : "What Ibid. keeps from this conversation's answers for later ones"),
                ], selection: $model.inspectorTab, compact: true, accent: model.accent)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            switch model.inspectorTab {
            case "pad": pad
            case "files": scroll(.files) { attachments(files) }
            case "memory": scroll(.memory) { MemoryList() }
            default: scroll(.eli) { eli }
            }
        }
        .background(Surface.pane)
        .onChange(of: model.focusInspector) {
            focus = ["pad": Field.pad, "files": .files, "memory": .memory][model.inspectorTab] ?? .eli
        }
        .onChange(of: focus) { _, f in model.inspectorFocused = f != nil }
    }

    /// A tab's content, scrolling, and able to hold the keyboard (⌃⌘→ from anywhere): ↑↓ scroll it.
    private func scroll<Content: View>(_ field: Field, @ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .focusable()
        .focused($focus, equals: field)
        .focusEffectDisabled()
    }

    private var textFont: Font { .system(size: model.respSize, design: model.respDesign ?? model.fontDesign) }

    /// The ELI font: a font that comes with macOS (a little larger: hand-drawn letters run small), or a system design.
    private var eliFont: (family: String?, design: Font.Design, size: CGFloat) {
        let named: [String: (String, CGFloat)] = ["noteworthy": ("Noteworthy-Light", 2), "chalkboard": ("ChalkboardSE-Regular", 0),
                                                  "marker": ("MarkerFelt-Thin", 1), "bradley": ("BradleyHandITCTT-Bold", 2),
                                                  "comic": ("ComicSansMS", 0)]
        let s = model.respSize
        if let n = named[model.eliFont] { return (n.0, .default, s + n.1) }
        switch model.eliFont {
        case "rounded": return (nil, .rounded, s)
        case "system": return (nil, .default, s)
        case "serif": return (nil, .serif, s)
        case "mono": return (nil, .monospaced, s - 1)
        default: return (nil, model.respDesign ?? model.fontDesign, s)   // match: the responses' font
        }
    }

    // ---------- ELI ----------

    @ViewBuilder private var eli: some View {
        if let e = model.explanation {
            VStack(alignment: .leading, spacing: 8) {
                // One row when the sidebar is wide enough; else the ages go on a line of their own.
                let title = HStack(spacing: 8) {
                    Text("ELI\(e.age)").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    if e.running { ProgressView().controlSize(.mini) }
                }
                let ages = Picker("Age", selection: Binding(get: { e.age }, set: { model.reExplain(age: $0) })) {
                    ForEach(SelectionMenu.ages, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                .help("Explain it again for another age")
                let buttons = HStack(spacing: 8) {
                    IconButton("doc.on.doc", help: "Copy the explanation") { copyText(e.text) }.disabled(e.text.isEmpty)
                    IconButton("xmark", help: "Close") { model.explanation = nil }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { title; Spacer(minLength: 8); ages; buttons }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) { title; Spacer(minLength: 8); buttons }
                        ages
                    }
                }
                Text(e.passage)
                    .font(.callout).italic().foregroundStyle(.secondary).lineLimit(4)
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 2) }
                // Markdown (bold, italics, code, lists, headings, links), in the ELI font (Settings → Appearance).
                let f = eliFont
                LinkText(text: MessageRow.render(e.text.isEmpty ? " " : e.text), size: f.size, design: f.design,
                         linkColor: model.citeColor ?? model.accent, family: f.family) { url in
                    if url.scheme != "ibid" { NSWorkspace.shared.open(url) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .animation(.easeOut(duration: 0.15), value: e.text)
            }
        } else {
            Hint("Select text in the conversation, then choose ELI15 (or press Tab and use the arrows): the explanation appears here.")
        }
    }

    // ---------- Attachments ----------

    @ViewBuilder private func attachments(_ files: [Attachment]) -> some View {
        if files.isEmpty {
            Hint("Nothing attached. Attach a file with + under the question box, or drop one on the conversation.")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(files, id: \.key) { a in AttachmentRow(a: a) }
            }
        }
    }

    // ---------- Scratch pad ----------

    private var pad: some View {
        let key = model.padKey
        let text = Binding(get: { model.pads[key] ?? "" }, set: { model.pads[key] = $0 })
        let busy = model.padBusy == key
        let empty = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.mini); Text("Writing…").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                IconButton("doc.on.doc", help: "Copy the scratch pad") { copyText(text.wrappedValue) }.disabled(empty)
                IconButton("trash", help: "Clear the scratch pad") {
                    if model.confirm("Clear this scratch pad?", "Its notes can't be brought back.") { model.pads[key] = nil }
                }
                .disabled(empty || busy)
            }
            .padding(.horizontal, 14).padding(.top, 8).frame(height: 30)
            ZStack(alignment: .topLeading) {
                TextEditor(text: text)
                    .font(textFont)
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .pad)
                if empty && !busy {
                    Hint("Notes for this conversation. Type here, or from the question box:\n/scratchpad list what I still need to read")
                        .padding(.leading, 5).padding(.top, 1)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 10)
        }
    }
}

/// The line that says what an empty tab is for.
private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary) }
}

// MARK: - memory

/// This conversation's memory notes (and those of the contexts it uses): what waits for approval first, then the rest.
/// Approve, pin, edit or delete each; a note is used in later answers as its line says.
struct MemoryList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let live = model.memory.filter { $0.state != "archived" }
        let waiting = live.filter(\.waits), rest = live.filter { !$0.waits }
        if live.isEmpty {
            Hint(model.currentID == nil ? "Memory starts with the conversation's first answer."
                 : "Nothing yet. As you talk, Ibid. proposes notes to keep for later answers: findings with their sources, syntheses, your interpretations, open questions. Say “remember that …” to save one yourself.")
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if !waiting.isEmpty {
                    Text("Waiting for your approval").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(waiting) { MemoryRow(m: $0) }
                    if !rest.isEmpty { Divider() }
                }
                ForEach(rest) { MemoryRow(m: $0) }
            }
        }
    }
}

struct MemoryRow: View {
    @Environment(AppModel.self) private var model
    let m: MemoryEntry
    @Local private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if m.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(model.accent) }
                Text(status).font(.caption).foregroundStyle(m.flagged ? .orange : .secondary).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    if m.state == "proposed" { IconButton("checkmark", help: "Approve: use it in later answers") { model.setMemory(m.id, ["state": "approved"]) } }
                    IconButton(m.pinned ? "pin.slash" : "pin", help: m.pinned ? "Unpin" : "Pin: always given to answers") { model.setMemory(m.id, ["pinned": !m.pinned]) }
                    IconButton("pencil", help: "Edit") { edit() }
                    IconButton("trash", help: "Delete") { model.deleteMemory(m.id) }
                }
                .opacity(hover || m.waits ? 1 : 0)
            }
            Text(m.text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if !m.evidence.isEmpty {
                Text(m.evidence.prefix(4).map { $0.key + ($0.page.map { " p. \($0)" } ?? "") }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .contextMenu {
            if m.state == "proposed" { Button("Approve") { model.setMemory(m.id, ["state": "approved"]) } }
            Button(m.pinned ? "Unpin" : "Pin") { model.setMemory(m.id, ["pinned": !m.pinned]) }
            Button("Edit…") { edit() }
            if m.flagged { Button("Clear the Flag") { model.setMemory(m.id, ["flagged": false]) } }
            Divider()
            Button("Delete", role: .destructive) { model.deleteMemory(m.id) }
        }
    }

    /// "Source · used, unreviewed", "Open question · waiting", "Synthesis · from the context Goffman".
    private var status: String {
        var parts = [m.kind]
        if m.flagged { parts.append(m.flagReason.isEmpty ? "flagged for review" : m.flagReason) }
        else if m.waits { parts.append("waiting") }
        else if m.state == "proposed" { parts.append("used, unreviewed") }
        if let w = model.contexts.first(where: { $0.id == m.home }) { parts.append("from “\(w.title)”") }
        return parts.joined(separator: " · ")
    }

    private func edit() {
        if let t = model.ask("Edit the memory note", value: m.text, lines: 6), t != m.text { model.setMemory(m.id, ["text": t]) }
    }
}

// MARK: - attachments

/// A file or an Obsidian note attached to the conversation: × removes it.
struct AttachmentRow: View {
    @Environment(AppModel.self) private var model
    let a: Attachment

    var body: some View {
        let l = model.label(a)
        HStack(spacing: 8) {
            Symbol(l.symbol).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(l.title).lineLimit(1)
                if !l.sub.isEmpty {
                    Text(l.sub).font(.caption).foregroundStyle(.secondary).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
            IconButton("xmark", help: "Remove from this conversation") { model.remove(a) }
        }
        .contentShape(Rectangle())
        .contextMenu { AttachmentActions(a: a) }
    }
}

/// The right-click menu of something attached to the conversation (a skill, a referenced conversation, a file, a note).
struct AttachmentActions: View {
    @Environment(AppModel.self) private var model
    let a: Attachment

    var body: some View {
        switch a.type {
        case "prompt":
            if let id = a.id, model.prompts.contains(where: { $0.id == id }) { Button("Edit…") { model.editSkill(id) } }
        case "conversation":
            if let id = a.id { Button("Open") { model.open(id) } }
        case "note":
            if let path = a.path { Button("Open in Obsidian") { model.openNotePath(path) } }
        default:
            EmptyView()
        }
        Divider()
        Button("Remove from This Conversation") { model.remove(a) }
    }
}
