import AppKit
import SwiftUI

/// The right pane: Scope. The three switches (Library, Web, Vault) and the collections this conversation draws on.
/// Instructions, attachments and referenced conversations show as chips above the question box.
struct Inspector: View {
    @Environment(AppModel.self) private var model
    @Local private var selection: String? = nil

    var body: some View {
        let collections = model.env.filter { a in a.type == "collection" || (a.type == "context" && model.contexts.contains { $0.id == a.id }) }
        VStack(spacing: 0) {
            // Level with the traffic lights; × closes the pane, the globe in the middle pane brings it back.
            HStack {
                Text("Scope").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { model.showInspector = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("Close (⌃⌘I)")
            }
            .font(.system(size: 13))
            .padding(.horizontal, 14)
            .frame(height: model.headerHeight)
            .dragsWindow()
            List(selection: $selection) {
                Section {
                    ForEach([Attachment.library, .web, .vault], id: \.key) { a in
                        let l = model.label(a)
                        Toggle(isOn: Binding(get: { model.has(a.type) }, set: { _ in model.toggle(a) })) {
                            Label(l.title, systemImage: l.symbol)
                        }
                        .toggleStyle(ScopeSwitch(tint: model.accent))
                        .tag("scope:" + a.type)
                    }
                }
                Section {
                    ForEach(collections, id: \.key) { a in AttachmentRow(a: a).tag(a.key) }
                } header: {
                    HStack {
                        Text("Collections")
                        Spacer()
                        Button { model.palette = .collections } label: { Image(systemName: "plus") }
                            .buttonStyle(.borderless).help("Add a collection")
                    }
                    .padding(.trailing, 8)   // keeps + clear of the pane's edge and scroller
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            // Keyboard: ↑↓ move, Space or ↵ switches a scope or opens a collection, ⌫ removes it from this conversation.
            .onKeyPress(.space) { act() }
            .onKeyPress(.return) { act() }
            .onDeleteCommand {
                if let s = selection, let a = model.env.first(where: { $0.key == s }) { model.remove(a); selection = nil }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Surface.pane.ignoresSafeArea())
    }

    private func act() -> KeyPress.Result {
        guard let s = selection else { return .ignored }
        if s.hasPrefix("scope:") { model.toggle(Attachment(type: String(s.dropFirst(6)))); return .handled }
        guard let a = model.env.first(where: { $0.key == s }) else { return .ignored }
        switch a.type {
        case "context": if let id = a.id { model.palette = .sources(id) }
        case "collection": model.pendingQuery = "/collection: \(a.id ?? "")"; model.palette = .sources(nil)
        default: return .ignored
        }
        return .handled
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
