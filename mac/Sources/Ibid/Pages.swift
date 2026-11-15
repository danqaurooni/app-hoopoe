import AppKit
import SwiftUI

// MARK: - Settings and Feedback: windows over the app, like Claude's

struct SettingsWindow: View {
    @Environment(AppModel.self) private var model
    @FocusState private var listFocused: Bool

    var body: some View {
        let tab = model.settingsTab ?? "appearance"
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings").font(.headline).padding(.horizontal, 16).padding(.top, 44).padding(.bottom, 8)
                List(selection: Binding<String?>(get: { model.settingsTab }, set: { if let t = $0 { model.settingsTab = t } })) {
                    ForEach(settingsPanes) { p in Label(p.title, systemImage: p.symbol).chosen(model.settingsTab == p.id, model.accent).tag(p.id) }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .focused($listFocused)
            }
            .frame(width: 200)
            .background(Surface.pane)
            Divider()
            Group {
                if tab == "skills" {
                    SkillsSettings()
                } else if let url = model.webURL("settings&tab=\(tab)") {
                    WebPane(url: url, onChange: { model.webChanged() }, onClose: { model.settingsTab = nil }, onTyping: { model.webTyping = $0 })
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Surface.middle)
        }
        .frame(width: 900, height: 620)
        .background(EscCloses { model.settingsTab = nil })
        .onAppear { listFocused = true }
        .onExitCommand { model.settingsTab = nil }
    }
}

/// Settings → Skills: every installed skill; new, import, edit, delete.
struct SkillsSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Skills").font(.title3.weight(.semibold))
                Spacer()
                Button("Import…") { model.importSkills() }
                Button("New…") { model.newSkill() }
            }
            Text("Instructions written like a SKILL.md. Use one in a conversation from the sidebar's Skills or the Conversation menu.")
                .foregroundStyle(.secondary)
            List {
                ForEach(model.prompts) { p in
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name)
                            if !p.summary.isEmpty { Text(p.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        Spacer()
                        Button { model.editSkill(p.id) } label: { Image(systemName: "pencil") }.buttonStyle(.borderless).help("Edit")
                        Button { model.deleteSkill(p.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Delete")
                    }
                    .padding(.vertical, 3)
                }
                if model.prompts.isEmpty { Text("No skills installed yet.").foregroundStyle(.secondary) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
        .padding(.horizontal, 28)
        .padding(.top, 48)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct FeedbackWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let page = model.feedbackPage, let url = model.webURL(page) {
                WebPane(url: url, onChange: { model.webChanged() }, onClose: { model.feedbackPage = nil }, onTyping: { model.webTyping = $0 },
                        onSettings: { model.showSettings($0) })
                    .padding(.top, 28)   // clear of the traffic lights
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Surface.middle)
        .frame(width: 760, height: 580)
        .background(EscCloses { model.feedbackPage = nil })
        .onExitCommand { model.feedbackPage = nil }
    }
}

/// Esc closes the window it is in (an invisible button holding the Cancel shortcut).
private struct EscCloses: View {
    let action: () -> Void
    var body: some View {
        Button("", action: action).keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}
