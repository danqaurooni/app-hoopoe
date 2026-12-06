import AppKit
import SwiftUI

/// The conversation's attachments, as a tab on the right edge (a paperclip and how many there are; no tab when there
/// are none). Point at the tab and the list slides out over the conversation; move away and it slides back.
struct AttachmentsTab: View {
    @Environment(AppModel.self) private var model
    @Local private var open = false
    @Local private var closing: Task<Void, Never>?

    var body: some View {
        let files = model.env.filter { $0.type == "file" || $0.type == "note" }
        if !files.isEmpty {
            ZStack(alignment: .topTrailing) {
                if open {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Attachments").font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text("\(files.count)").foregroundStyle(.secondary).monospacedDigit()
                        }
                        Divider()
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) { ForEach(files, id: \.key) { a in AttachmentRow(a: a) } }
                        }
                        Text("Drop a file on the conversation to add it.").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(width: 290)
                    .frame(maxHeight: 420, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                    .shadow(color: .black.opacity(0.15), radius: 18, x: -4, y: 6)
                    .padding(.trailing, 8)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .onHover { hover($0) }
                } else {
                    VStack(spacing: 5) {
                        Image(systemName: "paperclip").font(.system(size: 13))
                        Text("\(files.count)").font(.caption2.monospacedDigit())
                    }
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 64)
                    .background(.regularMaterial, in: UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8))
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
                    .contentShape(Rectangle())
                    .onHover { hover($0) }
                    .help("Attachments (\(files.count))")
                    .accessibilityLabel("Attachments, \(files.count)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { withAnimation(.snappy(duration: 0.2)) { open = true } }
                }
            }
            .padding(.top, 60)
            .animation(.snappy(duration: 0.2), value: open)
        }
    }

    /// Open at once; close a moment after the pointer leaves (so a pass over the gap doesn't close it).
    private func hover(_ inside: Bool) {
        closing?.cancel()
        if inside { open = true; return }
        closing = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { open = false }
        }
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
