import AppKit
import SwiftUI

/// The right pane, in two tabs: ELI (a selected passage explained, as it is written) and the conversation's
/// scratch pad (typed in, or filled from the question box with /scratchpad). Files attached to the conversation
/// are listed under the ELI tab.
struct Inspector: View {
    @Environment(AppModel.self) private var model
    enum Field: Hashable { case eli, pad, files }
    @FocusState private var focus: Field?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                tab("eli", "ELI", "lightbulb")
                tab("pad", "Scratch Pad", "square.and.pencil")
                tab("files", "Attachments", "paperclip")
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            switch model.inspectorTab {
            case "pad": pad
            case "files": attachments
            default: eli
            }
        }
        .background(Surface.pane)
        .onChange(of: model.focusInspector) { focus = model.inspectorTab == "pad" ? .pad : model.inspectorTab == "files" ? .files : .eli }
        .onChange(of: focus) { _, f in model.inspectorFocused = f != nil }
    }

    private func tab(_ id: String, _ title: String, _ symbol: String) -> some View {
        let on = model.inspectorTab == id
        let dot = id == "pad" && !(model.pads[model.padKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let count = id == "files" ? model.env.filter { $0.type == "file" || $0.type == "note" }.count : 0
        return Button { model.inspectorTab = id } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                // the chosen tab is named; the others are icons, so three fit in a narrow pane
                if on { Text(title) }
                if dot && !on { Circle().fill(model.accent).frame(width: 5, height: 5) }
                if count > 0 { Text("\(count)").foregroundStyle(.secondary).monospacedDigit() }
            }
            .font(.system(size: 12, weight: on ? .semibold : .regular))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.primary.opacity(on ? 0.14 : 0.05), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(id == "pad" ? "This conversation's scratch pad. From the question box: /scratchpad and what to add"
              : id == "files" ? "Files and notes attached to this conversation" : "Explanations of passages you select")
    }

    // ---------- ELI ----------

    private var eli: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let e = model.explanation {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("ELI\(e.age)").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            if e.running { ProgressView().controlSize(.mini) }
                            Spacer()
                            Picker("Age", selection: Binding(get: { e.age }, set: { model.reExplain(age: $0) })) {
                                ForEach([5, 10, 15, 20], id: \.self) { Text("\($0)").tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                            .help("Explain it again for another age")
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
                } else {
                    Text("Select text in the conversation, then choose ELI15 (or press Tab and use the arrows): the explanation appears here.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The pane can hold the keyboard (⌃⌥→ from anywhere): ↑↓ scroll it.
        .focusable()
        .focused($focus, equals: .eli)
        .focusEffectDisabled()
    }

    // ---------- Attachments ----------

    private var attachments: some View {
        let files = model.env.filter { $0.type == "file" || $0.type == "note" }
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if files.isEmpty {
                    Text("Nothing attached. Attach a file with + under the question box, or drop one on the conversation.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(files, id: \.key) { a in ScopeRow(a: a, edit: nil) }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .focusable()
        .focused($focus, equals: .files)
        .focusEffectDisabled()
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
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text.wrappedValue, forType: .string) } label: {
                    Image(systemName: "doc.on.doc").frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless).help("Copy the scratch pad").disabled(empty)
                Button {
                    if model.confirm("Clear this scratch pad?", "Its notes can't be brought back.") { model.pads[key] = nil }
                } label: { Image(systemName: "trash").frame(width: 18, height: 18) }
                .buttonStyle(.borderless).help("Clear the scratch pad").disabled(empty || busy)
            }
            .padding(.horizontal, 12).padding(.top, 8).frame(height: 30)
            ZStack(alignment: .topLeading) {
                TextEditor(text: text)
                    .font(.system(size: model.respSize, design: model.respDesign ?? model.fontDesign))
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .pad)
                if empty && !busy {
                    Text("Notes for this conversation. Type here, or from the question box:\n/scratchpad list what I still need to read")
                        .font(.callout).foregroundStyle(.tertiary)
                        .padding(.leading, 5).padding(.top, 1)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 10)
        }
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
