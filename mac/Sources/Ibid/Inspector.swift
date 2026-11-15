import AppKit
import SwiftUI

/// The right pane: room for what happens around a conversation. An explanation (ELI15 on a selected passage)
/// is written here as it comes; files attached to the conversation are listed under it.
struct Inspector: View {
    @Environment(AppModel.self) private var model
    @AppStorage("scope.files") private var filesOpen = true
    @FocusState private var focused: Bool

    var body: some View {
        let files = model.env.filter { $0.type == "file" || $0.type == "note" }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let e = model.explanation {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("ELI15", systemImage: "lightbulb").font(.system(size: 13, weight: .semibold))
                            if e.running { ProgressView().controlSize(.mini) }
                            Spacer()
                            Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(e.text, forType: .string) } label: {
                                Image(systemName: "doc.on.doc").frame(width: 18, height: 18)
                            }
                            .buttonStyle(.borderless).help("Copy the explanation").disabled(e.text.isEmpty)
                            Button { model.explanation = nil } label: { Image(systemName: "xmark").frame(width: 18, height: 18) }
                                .buttonStyle(.borderless).help("Close")
                        }
                        Text(e.passage)
                            .font(.callout).italic().foregroundStyle(.secondary).lineLimit(4)
                            .padding(.leading, 8)
                            .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 2) }
                        Text(e.text.isEmpty ? " " : e.text)
                            .font(.system(size: model.respSize, design: model.respDesign ?? model.fontDesign))
                            .textSelection(.enabled)
                            .lineSpacing(3)
                            .animation(.easeOut(duration: 0.15), value: e.text)
                    }
                } else if files.isEmpty {
                    Text("Select text in the conversation and choose ELI15: the explanation appears here.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if !files.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        FoldTitle(title: "File Attachments", open: $filesOpen)
                        if filesOpen { ForEach(files, id: \.key) { a in ScopeRow(a: a, edit: nil) } }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Surface.pane)
        // The pane can hold the keyboard (⌃→ from anywhere): ↑↓ scroll it.
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onChange(of: model.focusInspector) { focused = true }
        .onChange(of: focused) { _, f in model.inspectorFocused = f }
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
