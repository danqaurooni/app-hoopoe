import AppKit
import SwiftUI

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
