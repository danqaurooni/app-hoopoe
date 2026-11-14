import AppKit
import SwiftUI

// MARK: - Voices and Contexts: pages in the middle pane, like Claude's Projects

/// A list page: a title, a New button, and rows. Click a row (or ↵) to open it; ↑↓ move.
private struct ListPage<Row: Identifiable & Hashable, Content: View, Menu: View>: View where Row.ID == String {
    @Environment(AppModel.self) private var model
    let title: String
    let blurb: String
    let newLabel: String
    let empty: String
    let rows: [Row]
    let onNew: () -> Void
    let onOpen: (String) -> Void
    @ViewBuilder let row: (Row) -> Content
    @ViewBuilder let menu: (Row) -> Menu
    @Local private var selection: String? = nil
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.weight(.semibold))
                    Text(blurb).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onNew) { Label(newLabel, systemImage: "plus") }
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            .padding(.bottom, 10)
            List(selection: $selection) {
                ForEach(rows) { r in
                    row(r)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { onOpen(r.id) })
                        .tag(r.id)
                        .contextMenu { menu(r) }
                }
                if rows.isEmpty { Text(empty).foregroundStyle(.secondary) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .focused($focused)
            .onKeyPress(.return) { if let s = selection { onOpen(s); return .handled }; return .ignored }
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { focused = true; if selection == nil { selection = rows.first?.id } }
    }
}

struct VoicesPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ListPage(title: "Voices", blurb: "A voice answers in an author's manner, from their works.", newLabel: "New voice",
                 empty: "No voices yet.", rows: model.voices, onNew: { model.newVoice() }, onOpen: { model.openVoice($0) }) { v in
            HStack {
                Image(systemName: "person.wave.2").foregroundStyle(.secondary).frame(width: 20)
                Text(v.name)
                Spacer()
                Text(v.nWorks == 1 ? "1 work" : "\(v.nWorks) works").foregroundStyle(.secondary).font(.callout)
            }
        } menu: { v in
            Button("Use in This Conversation") { model.setControl("voice", v.id) }
            Button("Open") { model.openVoice(v.id) }
        }
    }
}

struct ContextsPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ListPage(title: "Contexts", blurb: "A context is a named set of sources with its own memory.", newLabel: "New context",
                 empty: "No contexts yet.", rows: model.contexts, onNew: { model.newContext() }, onOpen: { model.openContext($0) }) { w in
            HStack {
                Image(systemName: "folder").foregroundStyle(.secondary).frame(width: 20)
                Text(w.title)
                Spacer()
                Text(w.nItems == 1 ? "1 source" : "\(w.nItems) sources").foregroundStyle(.secondary).font(.callout)
            }
        } menu: { w in
            let on = model.env.contains { $0.type == "context" && $0.id == w.id }
            Button(on ? "Remove from This Conversation" : "Add to This Conversation") { model.toggle(Attachment(type: "context", id: w.id)) }
            Button("Edit Sources…") { model.palette = .sources(w.id) }
            Button("Rename…") { model.renameContext(w.id) }
            Divider()
            Button("Delete…", role: .destructive) { model.deleteContext(w.id) }
        }
    }
}

// MARK: - Settings and Feedback: windows over the app, like Claude's

struct SettingsWindow: View {
    @Environment(AppModel.self) private var model
    @FocusState private var listFocused: Bool

    var body: some View {
        let tab = model.settingsTab ?? "appearance"
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings").font(.headline).padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 8)
                List(selection: Binding<String?>(get: { model.settingsTab }, set: { if let t = $0 { model.settingsTab = t } })) {
                    ForEach(settingsPanes) { p in Label(p.title, systemImage: p.symbol).tag(p.id) }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .focused($listFocused)
            }
            .frame(width: 200)
            .background(Surface.pane)
            Divider()
            Group {
                if let url = model.webURL("settings&tab=\(tab)") {
                    WebPane(url: url, onChange: { model.webChanged() }, onClose: { model.settingsTab = nil }, onTyping: { model.webTyping = $0 })
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Surface.middle)
        }
        .frame(width: 900, height: 620)
        .overlay(alignment: .topTrailing) { CloseButton { model.settingsTab = nil }.padding(12) }
        .onAppear { listFocused = true }
        .onExitCommand { model.settingsTab = nil }
    }
}

struct FeedbackWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let page = model.feedbackPage, let url = model.webURL(page) {
                WebPane(url: url, onChange: { model.webChanged() }, onClose: { model.feedbackPage = nil }, onTyping: { model.webTyping = $0 })
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Surface.middle)
        .frame(width: 760, height: 580)
        .overlay(alignment: .topTrailing) { CloseButton { model.feedbackPage = nil }.padding(12) }
        .onExitCommand { model.feedbackPage = nil }
    }
}

private struct CloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 22, height: 22) }
            .buttonStyle(.borderless)
            .keyboardShortcut(.cancelAction)
            .help("Close (Esc)")
    }
}
