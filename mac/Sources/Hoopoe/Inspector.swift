import AppKit
import SwiftUI

/// A file or an Obsidian note attached to the conversation: × removes it.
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
            if let path = a.path { Button("Open Note") { model.openNotePath(path) } }
        default:
            EmptyView()
        }
        Divider()
        Button("Remove from This Conversation") { model.remove(a) }
    }
}
