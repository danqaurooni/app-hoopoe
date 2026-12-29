import AppKit
import SwiftUI

/// Undo and redo (0.44.66). What's being typed first; then what was done in Hoopoe, latest first, since it opened: the
/// server keeps the journal (hoopoe/undo.py), so a change made in a Configure page and one made in the sidebar are
/// undone alike.
struct UndoState: Decodable, Equatable {
    struct Step: Decodable, Equatable { let id: String; let name: String }
    var undo: Step?
    var redo: Step?
}

extension AppModel {
    /// The undo of the text that has the keyboard, if it has anything to undo (or redo).
    private func typing(redo: Bool) -> UndoManager? {
        guard let r = NSApp.keyWindow?.firstResponder else { return nil }
        let text = (r as? NSTextView)?.isEditable == true || (webTyping && String(describing: Swift.type(of: r)).hasPrefix("WK"))
        guard text, let u = r.undoManager, redo ? u.canRedo : u.canUndo else { return nil }
        return u
    }

    var undoTitle: String {
        if composerFocused, typedInBox { return "Undo Typing" }
        return webTyping ? "Undo" : undoState.undo.map { "Undo \($0.name)" } ?? "Undo"
    }
    var redoTitle: String { composerFocused || webTyping ? "Redo" : undoState.redo.map { "Redo \($0.name)" } ?? "Redo" }

    /// ⌘Z.
    func undoKey() {
        if let u = typing(redo: false) { u.undo(); undoneInApp.append(false) }
        else if NSApp.modalWindow == nil, undoState.undo != nil { undoneInApp.append(true); undoStep() }
        else { NSSound.beep() }
    }
    /// ⇧⌘Z: the last thing undone comes back first, typed or not.
    func redoKey() {
        let app = undoneInApp.popLast() ?? false
        if !(app && undoState.redo != nil), let u = typing(redo: true) { u.redo() }
        else if NSApp.modalWindow == nil, undoState.redo != nil { undoStep(redo: true) }
        else { NSSound.beep() }
    }

    func loadUndo() async {
        guard let api, let s = try? await api.get("/api/undo", as: UndoState.self), s != undoState else { return }
        undoState = s
    }

    /// Says what was just done, with an Undo for that and nothing else, however much is done after it.
    func said(_ text: String, before: UndoState.Step?) async {
        await loadUndo()
        let step = undoState.undo == before ? nil : undoState.undo
        notify(text, .ok, undo: step.map { s in { [weak self] in self?.undoStep(s.id) } })
        if let step { saidOf[step.id] = notices.last?.id }
    }

    /// Undoes the last thing done (or the one named), and shows it.
    func undoStep(_ id: String? = nil, redo: Bool = false) {
        guard let api else { return }
        Task {
            var body: [String: Any] = ["redo": redo]
            if let id { body["id"] = id }
            let r: [String: Any]
            do { r = try await api.call("/api/undo", body: body) } catch { fail(error); return }
            guard let did = r["did"] as? [String: Any] else { await loadUndo(); return }
            let name = did["name"] as? String ?? "", cid = did["conversation"] as? String
            let changed = did["changed"] as? [[String: Any]] ?? []
            let tables = Set(changed.compactMap { $0["table"] as? String })
            let fields = Set(changed.filter { $0["table"] as? String == "conversations" }.flatMap { $0["fields"] as? [String] ?? [] })
            if let id = did["id"] as? String, let n = saidOf.removeValue(forKey: id) { notices.removeAll { $0.id == n } }
            // The answer to a question taken back isn't wanted any more.
            if busy, !redo, let cid, busyIn == cid, tables.contains("messages") { stopAnswer() }
            await loadUndo()
            await reloadAll()
            ctxItems = [:]
            if let cid { await show(cid, tables, fields, text: did["text"] as? String, redo: redo) }
            if case .configure = screen { _ = try? await pageWeb?.evaluateJavaScript("undone(); 0") }
            else if !tables.isDisjoint(with: ["workspaces", "prompts", "voices", "memories", "principles"]) {
                notify("\(redo ? "Done again" : "Undone"): \(name.lowercased())", .ok)   // nothing on screen shows it
            }
        }
    }

    /// The conversation an undo changed, as it is again: opened if what changed is in its text.
    private func show(_ cid: String, _ tables: Set<String>, _ fields: Set<String>, text: String?, redo: Bool) async {
        guard let api, let c = conversations.first(where: { $0.id == cid }) else { return }
        if c.isDeleted { if currentID == cid { closedByTrash.insert(cid); clearConversation() }; return }
        let inText = tables.contains("messages") || tables.contains("comments")
        if currentID != cid || screen != .chat {
            if inText || (fields.contains("deleted") && closedByTrash.remove(cid) != nil) { open(cid) } else { return }
        }
        env = c.context
        await loadScope()
        controls = c.controls ?? Controls()
        if tables.contains("messages"), let m = try? await api.get("/api/conversations/\(cid)/messages", as: [ChatMessage].self), currentID == cid {
            messages = m
            struct S: Decodable { let summary: ConvSummary? }
            if let s = try? await api.get("/api/conversations/\(cid)/summary", as: S.self), currentID == cid { summary = s.summary }
        }
        if inText { await loadComments() }
        if redo { if draft == text { draft = "" } }
        else if let text, currentID == cid, draft.isEmpty { draftsReturned += 1; draft = text; focusAsk += 1 }
        if tables.contains("memories") { await loadMemory() }
    }
}
