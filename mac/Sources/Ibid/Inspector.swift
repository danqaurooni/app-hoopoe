import AppKit
import SwiftUI

/// The right pane, one list: Scope · Collections · Persistent instructions · Attachments · Other conversations · Memory.
/// Empty sections show only their heading (with +). Citations live in the sources palette (⌘R).
struct Inspector: View {
    @Environment(AppModel.self) private var model
    @AppStorage("env.instructions") private var instructionsOpen = true
    @AppStorage("env.attachments") private var attachmentsOpen = true
    @AppStorage("env.others") private var othersOpen = true
    @AppStorage("env.memory") private var memoryOpen = true
    @Local private var selection: String? = nil

    var body: some View {
        let instructions = model.env.filter { $0.type == "prompt" }
        let attachments = model.env.filter { $0.type == "file" || $0.type == "note" }
        let others = model.env.filter { $0.type == "conversation" }
        let collections = model.env.filter { a in a.type == "collection" || (a.type == "context" && model.contexts.contains { $0.id == a.id }) }
        let memory = model.memory.filter { $0.state != "archived" }
        List(selection: $selection) {
            Section("Scope") {
                ForEach([Attachment.library, .web, .vault], id: \.key) { a in
                    let l = model.label(a)
                    Toggle(isOn: Binding(get: { model.has(a.type) }, set: { _ in model.toggle(a) })) {
                        Label { VStack(alignment: .leading, spacing: 1) { Text(l.title); Text(l.sub).font(.caption).foregroundStyle(.secondary) } } icon: { Image(systemName: l.symbol) }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tag("scope:" + a.type)
                }
            }
            Section {
                ForEach(collections, id: \.key) { a in AttachmentRow(a: a).tag(a.key) }
            } header: { header("Collections", collections.count) { model.palette = .collections } }
            Section(isExpanded: open($instructionsOpen, instructions)) {
                ForEach(instructions, id: \.key) { a in AttachmentRow(a: a).tag(a.key) }
            } header: { header("Persistent instructions", instructions.count) { model.palette = .environment("instructions") } }
            Section(isExpanded: open($attachmentsOpen, attachments)) {
                ForEach(attachments, id: \.key) { a in AttachmentRow(a: a).tag(a.key) }
            } header: { header("Attachments", attachments.count) { model.palette = .environment("attachments") } }
            Section(isExpanded: open($othersOpen, others)) {
                ForEach(others, id: \.key) { a in AttachmentRow(a: a).tag(a.key) }
            } header: { header("Other conversations", others.count) { model.palette = .environment("others") } }
            if !memory.isEmpty {
                Section(isExpanded: $memoryOpen) {
                    ForEach(memory) { m in MemoryRow(m: m).tag("mem:" + m.id) }
                } header: { Text("Memory \(memory.count)") }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .textBackgroundColor))
        // Keyboard: ↑↓ move, Space or ↵ switches a scope or opens an item, ⌫ removes it from this conversation.
        .onKeyPress(.space) { act() }
        .onKeyPress(.return) { act() }
        .onDeleteCommand {
            if let s = selection, let a = model.env.first(where: { $0.key == s }) { model.remove(a); selection = nil }
        }
    }

    private func act() -> KeyPress.Result {
        guard let s = selection else { return .ignored }
        if s.hasPrefix("scope:") { model.toggle(Attachment(type: String(s.dropFirst(6)))); return .handled }
        if s.hasPrefix("mem:") { return .ignored }
        guard let a = model.env.first(where: { $0.key == s }) else { return .ignored }
        switch a.type {
        case "context": if let id = a.id { model.palette = .sources(id) }
        case "collection": model.pendingQuery = "/collection: \(a.id ?? "")"; model.palette = .sources(nil)
        case "prompt":
            if let p = model.prompts.first(where: { $0.id == a.id }) { model.instructionDraft = InstructionDraft(existingID: p.id, name: p.name, body: p.body) }
        case "conversation": if let id = a.id { model.open(id) }
        case "note": model.openNotePath(a.path ?? "", title: a.title ?? "")
        default: return .ignored
        }
        return .handled
    }

    /// An empty section stays closed; one with items opens and closes as the reader left it.
    private func open(_ stored: Binding<Bool>, _ items: [Attachment]) -> Binding<Bool> {
        Binding(get: { !items.isEmpty && stored.wrappedValue }, set: { if !items.isEmpty { stored.wrappedValue = $0 } })
    }

    private func header(_ title: String, _ n: Int, add: @escaping () -> Void) -> some View {
        HStack {
            Text(n > 0 ? "\(title) \(n)" : title)
            Spacer()
            Button(action: add) { Image(systemName: "plus") }
                .buttonStyle(.borderless)
                .help("Add")
        }
        .padding(.trailing, 8)   // keeps + clear of the pane's edge and scroller
    }
}

/// One attached thing; ⋯ on hover (or right-click) for what can be done with it.
struct AttachmentRow: View {
    @Environment(AppModel.self) private var model
    let a: Attachment
    @Local private var hover = false

    var body: some View {
        let l = model.label(a)
        HStack(spacing: 8) {
            Image(systemName: l.symbol).foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(l.title).lineLimit(1)
                if !l.sub.isEmpty { Text(l.sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Menu { AttachmentActions(a: a) } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hover ? 1 : 0)
                .help("More")
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .contextMenu { AttachmentActions(a: a) }
    }
}

struct AttachmentActions: View {
    @Environment(AppModel.self) private var model
    let a: Attachment

    var body: some View {
        switch a.type {
        case "context":
            if let id = a.id {
                Button("Edit Sources…") { model.palette = .sources(id) }
                Button("Rename…") { model.renameContext(id) }
            }
        case "collection":
            Button("Show Its Items…") { model.palette = .sources(nil); model.pendingQuery = "/collection: \(a.id ?? "")" }
        case "prompt":
            if let id = a.id, let p = model.prompts.first(where: { $0.id == id }) {
                Button("Edit…") { model.instructionDraft = InstructionDraft(existingID: p.id, name: p.name, body: p.body) }
            }
        case "conversation":
            if let id = a.id { Button("Open It") { model.open(id) } }
        case "note":
            if let t = a.title { Button("Open in Obsidian") { model.openNotePath(a.path ?? "", title: t) } }
        default:
            EmptyView()
        }
        Divider()
        Button("Remove from This Conversation") { model.remove(a) }
    }
}

struct MemoryRow: View {
    @Environment(AppModel.self) private var model
    let m: MemoryEntry
    @Local private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                if m.state == "proposed" || m.pinned {
                    HStack(spacing: 6) {
                        if m.state == "proposed" { Text("To review").font(.caption2).foregroundStyle(.orange) }
                        if m.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary) }
                    }
                }
                Text(m.text).font(.callout).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            Menu {
                if m.state == "proposed" { Button("Approve") { model.setMemory(m.id, ["state": "approved"]) } }
                Button(m.pinned ? "Unpin" : "Pin: Always in the Brief") { model.setMemory(m.id, ["pinned": !m.pinned]) }
                Button("Archive") { model.setMemory(m.id, ["state": "archived"]) }
                Divider()
                Button("Delete", role: .destructive) { model.deleteMemory(m.id) }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hover ? 1 : 0)
        }
        .onHover { hover = $0 }
    }
}
