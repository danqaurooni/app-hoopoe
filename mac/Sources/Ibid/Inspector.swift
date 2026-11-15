import AppKit
import SwiftUI

/// Scope, the right pane: General Sources (Library, Web, Vault), Curated Collections, and File Attachments when there are any.
/// Instructions and referenced conversations show as chips above the question box.
struct Inspector: View {
    @Environment(AppModel.self) private var model
    @Local private var selection: String? = nil
    @AppStorage("scope.general") private var generalOpen = true
    @AppStorage("scope.collections") private var collectionsOpen = true
    @AppStorage("scope.files") private var filesOpen = true

    var body: some View {
        let collections = model.env.filter { a in a.type == "collection" || (a.type == "context" && model.contexts.contains { $0.id == a.id }) }
        let files = model.env.filter { $0.type == "file" || $0.type == "note" }
        List(selection: $selection) {
            Group {
                    HeadingRow { FoldTitle(title: "General Sources", open: $generalOpen) }
                if generalOpen {
                    ForEach([Attachment.library, .web, .vault], id: \.key) { a in
                        let l = model.label(a)
                        Toggle(isOn: Binding(get: { model.has(a.type) }, set: { _ in model.toggle(a) })) {
                            if a.type == "vault" {
                                Label { Text(l.title) } icon: { VaultGlyph() }
                            } else {
                                Label { Text(l.title) } icon: { Symbol(l.symbol) }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .chosen(selection == "scope:" + a.type, model.accent)
                        .tag("scope:" + a.type)
                    }
                }
            }
            Group {
                    HeadingRow {
                HStack {
                    FoldTitle(title: "Context", open: $collectionsOpen)
                    Spacer()
                    Button { model.palette = .collections } label: { Image(systemName: "plus").frame(width: 18, height: 18).contentShape(Rectangle()) }
                        .buttonStyle(.borderless).help("Add context")
                }
                .padding(.trailing, 8)   // keeps + clear of the pane's edge and scroller
            }
                if collectionsOpen {
                    ForEach(collections, id: \.key) { a in ScopeRow(a: a, edit: { edit(a) }).chosen(selection == a.key, model.accent).tag(a.key) }
                    if collections.isEmpty { Text("None").foregroundStyle(.tertiary) }
                }
            }
            if !files.isEmpty {
                Group {
                    HeadingRow { FoldTitle(title: "File Attachments", open: $filesOpen) }
                    if filesOpen { ForEach(files, id: \.key) { a in ScopeRow(a: a, edit: nil).chosen(selection == a.key, model.accent).tag(a.key) } }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Surface.pane)
        // Keyboard: ↑↓ move; Space or ↵ switches a source, edits a collection or opens a note; ⌫ removes from this conversation.
        .onKeyPress(.space) { act() }
        .onKeyPress(.return) { act() }
        .onDeleteCommand {
            if let s = selection, let a = model.env.first(where: { $0.key == s }) { model.remove(a); selection = nil }
        }
    }

    private func edit(_ a: Attachment) {
        if a.type == "context", let id = a.id { model.palette = .sources(id) }
        else { model.pendingQuery = "/context: \(a.id ?? "")"; model.palette = .sources(nil) }
    }

    private func act() -> KeyPress.Result {
        guard let s = selection else { return .ignored }
        if s.hasPrefix("scope:") { model.toggle(Attachment(type: String(s.dropFirst(6)))); return .handled }
        guard let a = model.env.first(where: { $0.key == s }) else { return .ignored }
        switch a.type {
        case "context", "collection": edit(a)
        case "note": model.openNotePath(a.path ?? "", title: a.title ?? "")
        default: return .ignored
        }
        return .handled
    }
}

/// A collection or an attachment: pencil to edit (collections), × to remove.
struct ScopeRow: View {
    @Environment(AppModel.self) private var model
    let a: Attachment
    let edit: (() -> Void)?

    var body: some View {
        let l = model.label(a)
        HStack(spacing: 8) {
            Symbol(l.symbol).foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(l.title).lineLimit(1)
                if !l.sub.isEmpty { Text(l.sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if let edit {
                Button(action: edit) { Image(systemName: "pencil") }
                    .buttonStyle(.borderless).help(a.type == "context" ? "Edit its sources" : "Show its items")
            }
            if a.type == "context", let id = a.id {
                let changed = model.contexts.first { $0.id == id }?.nChanged ?? 0
                Button { model.restoreContext(id) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.borderless)
                    .disabled(changed == 0)
                    .help(changed == 0 ? "Nothing to restore: it has only what its tags bring in" : "Restore: undo the \(changed) item(s) added or removed by hand")
            }
            Button { model.remove(a) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Remove from this conversation")
        }
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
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
            Button("Show Its Items…") { model.palette = .sources(nil); model.pendingQuery = "/context: \(a.id ?? "")" }
        case "prompt":
            if let id = a.id, let p = model.prompts.first(where: { $0.id == id }) {
                Button("Edit…") { model.editSkill(p.id) }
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
