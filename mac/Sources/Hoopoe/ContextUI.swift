import SwiftUI
import AppKit
import UniformTypeIdentifiers

// A new conversation from its sheet (ScopeSources.swift), and a conversation's export.

/// Context choices as pure functions on a list of attachments (the live conversation's, or the sheet's draft).
enum ContextChoice {
    /// A saved context: in place of the presets and any other context.
    static func use(_ env: [Attachment], context id: String) -> [Attachment] {
        env.filter { $0.type != "library" && $0.type != "vault" && $0.type != "context" } + [Attachment(type: "context", id: id)]   // the web stays as it was
    }
    static func context(_ env: [Attachment]) -> String? { env.first { $0.type == "context" }?.id }
}

extension AppModel {
    /// The New conversation sheet (⌘N, the New conversation row).
    func askNewConversation() { sideQuery = ""; newConversationSheet = true }

    /// Start, from the sheet (scope: a saved scope's id, or none for the library alone).
    func startFromSheet(name: String, voice: String, scope: String) {
        newConversationSheet = false
        let plain: [Attachment] = lastNewEnv.filter { $0.type != "context" }
        let env: [Attachment] = scope.isEmpty ? plain + (plain.contains { $0.type == "library" } ? [] : [Attachment.library])
                              : ContextChoice.use(lastNewEnv, context: scope)
        lastNewEnv = env
        Task { await reloadAll() }   // a scope made in the sheet: in the lists
        startConversation(name: name.trimmingCharacters(in: .whitespacesAndNewlines), description: "", voice: voice, env: env)
    }

    /// Start: a conversation made with its name, description, voice and context, opened, the question box ready.
    /// The sheet's conversation is made on the server, which takes a moment. A question asked in that moment used to
    /// go out with no conversation, so the server started another, named from the question, and the named one stayed
    /// empty ("Conversation A", 0.37.5). Now the question waits for it (makingConversation, sendWhenStarted) and goes there.
    func startConversation(name: String, description: String, voice: String, env: [Attachment]) {
        guard let api else { return }
        makingConversation = true
        Task {
            var c = controls.dict
            c["voice"] = voice
            do {
                let made = try await api.call("/api/conversations", body: ["title": name, "description": description,
                                                                           "context": env.map(\.dict), "controls": c] as [String: Any])
                await loadConversations()
                let typed = draft   // what was typed meanwhile comes along (opening loads the conversation's own draft)
                if let id = made["id"] as? String { open(id) }
                if !typed.isEmpty { draft = typed }
                makingConversation = false
                focusAsk += 1
                if sendWhenStarted { sendWhenStarted = false; send() }
            } catch {
                makingConversation = false; sendWhenStarted = false
                notify("Couldn't start the conversation: \(AppModel.said(error))", .error)
            }
        }
    }
}

// MARK: - Markdown export

extension AppModel {
    /// The conversation as a Markdown file: its name and date, each question and answer, each answer's sources.
    func exportMarkdown(_ cid: String) {
        guard let c = conversations.first(where: { $0.id == cid }), let api else { return }
        Task {
            do {
                let msgs = try await api.get("/api/conversations/\(cid)/messages", as: [ChatMessage].self)
                let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: c.time), dateStyle: .long, timeStyle: .none)
                var md = "# \(c.title)\n\n"
                var meta: [String] = []
                meta.append(date)
                md += "*" + meta.joined(separator: " · ") + "*\n\n"
                for m in msgs {
                    if m.role == "user" {
                        md += "---\n\n## " + m.content.replacingOccurrences(of: "\n", with: " ") + "\n\n"
                    } else {
                        md += m.content.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n"
                        if let src = m.run?.sources, !src.isEmpty {
                            md += "**Sources**\n\n" + src.map { s in
                                let who = [s.authors, s.year].filter { !$0.isEmpty }.joined(separator: " ")
                                let pages = s.pages.isEmpty ? "" : ", p. " + Source.inOrder(s.pages).joined(separator: ", ")
                                return "- " + (who.isEmpty ? "" : who + ", ") + "*\(s.title)*" + pages
                            }.joined(separator: "\n") + "\n\n"
                        }
                    }
                }
                let panel = NSSavePanel()
                panel.nameFieldStringValue = c.title.replacingOccurrences(of: "/", with: "-") + ".md"
                panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
                panel.message = "Export the conversation as Markdown"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try md.write(to: url, atomically: true, encoding: .utf8)
                notify("Exported", .ok, action: ("Show in Finder", { NSWorkspace.shared.activateFileViewerSelecting([url]) }))
            } catch { fail(error) }
        }
    }
}


// MARK: - the conversation's summary (prototype summary5.html, layout C)

extension AppModel {
    /// ↻: write the summary again now.
    func resummarize() {
        guard let cid = currentID, let api, !summarizing else { return }
        summarizing = true
        Task {
            struct S: Decodable { let summary: ConvSummary? }
            if let s = try? await api.send("/api/conversations/\(cid)/summary", method: "POST", as: S.self), currentID == cid, let v = s.summary { summary = v }
            summarizing = false
        }
    }
}
