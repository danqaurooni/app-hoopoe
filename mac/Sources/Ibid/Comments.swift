import AppKit
import SwiftUI

// Comments in the margin of Ibid.'s answers, as in Google Docs: select words in an answer, choose Comment (or ⌥⌘M),
// ask; Ibid. answers in a few sentences beside the passage. Reply to go on, resolve to put a thread away (it can be
// reopened), edit or delete your own words. The passage stays highlighted while its comment is open.

struct CommentEntry: Codable, Identifiable, Hashable {
    let id: String
    var role: String          // "user" or "ibid"
    var text: String
    var ts: Double = 0
    var edited: Double? = nil
}

struct Comment: Codable, Identifiable, Hashable {
    let id: String
    var message_id: String
    var quote: String
    var start: Int
    var length: Int
    var thread: [CommentEntry]
    var resolved: Bool
    var created: Double
}

/// A passage chosen for a comment, waiting for its first question.
struct CommentDraft: Equatable {
    let messageID: String
    let start: Int
    let length: Int
    let quote: String
}

/// A passage marked in an answer's text: a comment's (or the draft's), and whether it is the one in front.
struct Highlight: Equatable {
    let id: String
    let range: NSRange
    let focused: Bool
}

extension AppModel {
    /// The open comments on one answer (and the resolved ones too, when they are shown), in the order of their passages.
    func comments(on messageID: String) -> [Comment] {
        comments.filter { $0.message_id == messageID && (showResolved || !$0.resolved) }.sorted { $0.start < $1.start }
    }

    /// The passages to mark in an answer.
    func highlights(on messageID: String) -> [Highlight] {
        guard commentsShown else { return [] }
        var out = comments.filter { $0.message_id == messageID && !$0.resolved }
            .map { Highlight(id: $0.id, range: NSRange(location: $0.start, length: $0.length), focused: focusedComment == $0.id) }
        if let d = commentDraft, d.messageID == messageID {
            out.append(Highlight(id: "draft", range: NSRange(location: d.start, length: d.length), focused: true))
        }
        return out
    }

    var openCommentCount: Int { comments.filter { !$0.resolved }.count }

    /// Whether the conversation needs the margin: a comment on show, or one being written.
    var conversationHasMargin: Bool { commentDraft != nil || comments.contains { showResolved || !$0.resolved } }

    func loadComments() async {
        guard let api, let id = currentID else { comments = []; return }
        if let list = try? await api.get("/api/conversations/\(id)/comments", as: [Comment].self), currentID == id { comments = list }
    }

    /// Comment on a passage of an answer: the margin opens with a card for the question.
    func startComment(messageID: String, range: NSRange, quote: String) {
        commentsShown = true
        focusedComment = nil
        commentDraft = CommentDraft(messageID: messageID, start: range.location, length: range.length, quote: quote)
    }

    /// The draft's question: the comment is made, then asked.
    func submitDraft(_ text: String) {
        guard let d = commentDraft, let api, let cid = currentID else { return }
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        commentDraft = nil
        Task {
            do {
                let r = try await api.call("/api/conversations/\(cid)/comments",
                                           body: ["message_id": d.messageID, "quote": d.quote, "start": d.start, "length": d.length])
                let c = try JSONDecoder().decode(Comment.self, from: JSONSerialization.data(withJSONObject: r))
                comments.append(c)
                focusedComment = c.id
                ask(c.id, q)
            } catch { fail(error) }
        }
    }

    /// A question on a comment (the first, or a reply): it goes into the thread at once, and Ibid.'s answer is written
    /// into the card as it comes.
    func ask(_ commentID: String, _ text: String) {
        guard let api else { return }
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, commentAnswering[commentID] == nil else { return }
        commentAnswering[commentID] = ""
        Task {
            do {
                for try await ev in api.stream("/api/comments/\(commentID)/ask", body: ["text": q]) {
                    switch ev["type"] as? String {
                    case "entry", "done":
                        if let e = ev["entry"] as? [String: Any], let entry = CommentEntry(e), let i = comments.firstIndex(where: { $0.id == commentID }),
                           !comments[i].thread.contains(where: { $0.id == entry.id }) {
                            comments[i].thread.append(entry)
                        }
                        if ev["type"] as? String == "done" { commentAnswering[commentID] = nil }
                    case "text": commentAnswering[commentID, default: ""] += ev["text"] as? String ?? ""
                    case "error": notify(ev["text"] as? String ?? "Couldn't answer the comment.", .error)
                    default: break
                    }
                }
            } catch { fail(error) }
            commentAnswering[commentID] = nil
        }
    }

    func resolveComment(_ id: String, _ resolved: Bool = true) {
        guard let api, let i = comments.firstIndex(where: { $0.id == id }) else { return }
        comments[i].resolved = resolved
        if resolved, focusedComment == id { focusedComment = nil }
        Task { do { _ = try await api.call("/api/comments/\(id)", method: "PATCH", body: ["resolved": resolved]) } catch { fail(error) } }
    }

    func deleteComment(_ id: String) {
        guard let api, confirm("Delete this comment?", "Its whole thread goes, Ibid.'s answers too.") else { return }
        comments.removeAll { $0.id == id }
        if focusedComment == id { focusedComment = nil }
        Task { do { _ = try await api.call("/api/comments/\(id)", method: "DELETE") } catch { fail(error) } }
    }

    func editEntry(_ commentID: String, _ entryID: String, _ text: String) {
        guard let api, let i = comments.firstIndex(where: { $0.id == commentID }),
              let j = comments[i].thread.firstIndex(where: { $0.id == entryID }) else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != comments[i].thread[j].text else { return }
        comments[i].thread[j].text = t
        Task { do { _ = try await api.call("/api/comments/\(commentID)/entries/\(entryID)", method: "PATCH", body: ["text": t]) } catch { fail(error) } }
    }

    /// The comment selected text would get, from the keyboard (⌥⌘M) or the menu.
    func commentOnSelection(in window: NSWindow?) {
        guard let tv = window?.firstResponder as? TranscriptTextView, let mid = tv.messageID else { NSSound.beep(); return }
        let r = tv.selectedRange()
        guard r.length > 0 else { NSSound.beep(); return }
        SelectionMenu.shared.close()
        startComment(messageID: mid, range: r, quote: (tv.string as NSString).substring(with: r))
    }

    /// ⌥⌘] ⌥⌘[: the next or previous open comment, in the order of the conversation.
    func stepComment(_ d: Int) {
        let order = messages.map(\.id)
        let list = comments.filter { !$0.resolved }.sorted {
            let a = order.firstIndex(of: $0.message_id) ?? 0, b = order.firstIndex(of: $1.message_id) ?? 0
            return a == b ? $0.start < $1.start : a < b
        }
        guard !list.isEmpty else { NSSound.beep(); return }
        commentsShown = true
        let i = focusedComment.flatMap { f in list.firstIndex { $0.id == f } }
        let next = i.map { ($0 + d + list.count) % list.count } ?? (d > 0 ? 0 : list.count - 1)
        focusedComment = list[next].id
        scrollToComment += 1
    }
}

extension CommentEntry {
    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String, let role = d["role"] as? String, let text = d["text"] as? String else { return nil }
        self.init(id: id, role: role, text: text, ts: d["ts"] as? Double ?? Date().timeIntervalSince1970)
    }
}

// MARK: - the margin

/// The comments' column, right of the conversation: every comment on show (and one being written), each card level with
/// its passage, pushed down only as far as the card above needs (as Google Docs does). It never changes the
/// conversation's own layout.
struct CommentColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let order = Dictionary(uniqueKeysWithValues: model.messages.enumerated().map { ($1.id, $0) })
        let shown = model.comments.filter { model.showResolved || !$0.resolved }
            .sorted { (order[$0.message_id] ?? 0, $0.start) < (order[$1.message_id] ?? 0, $1.start) }
        CommentStack {
            ForEach(shown) { c in CommentCard(comment: c).layoutValue(key: CommentStack.Want.self, value: y(c.message_id, c.start, c.length, order)) }
            if let d = model.commentDraft {
                CommentDraftCard(draft: d).layoutValue(key: CommentStack.Want.self, value: y(d.messageID, d.start, d.length, order))
            }
        }
    }

    /// Where a passage is, down from the top of the conversation: its answer's top, plus the passage's line in it.
    private func y(_ mid: String, _ start: Int, _ length: Int, _ order: [String: Int]) -> CGFloat {
        let top = model.textTops[mid] ?? 0
        let inside = order[mid].flatMap { Transcript.shared.top(of: NSRange(location: start, length: length), at: $0) } ?? 0
        return top + inside
    }
}

/// Cards stacked down a column, each as near as it can be to where it wants to be.
struct CommentStack: Layout {
    var spacing: CGFloat = 8
    struct Want: LayoutValueKey { static let defaultValue: CGFloat = 0 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 250
        return CGSize(width: w, height: places(w, subviews).map { $0.y + $0.h }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, places(bounds.width, subviews)) {
            v.place(at: CGPoint(x: bounds.minX, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: p.h))
        }
    }

    private func places(_ w: CGFloat, _ subviews: Subviews) -> [(y: CGFloat, h: CGFloat)] {
        var floor: CGFloat = 0, out: [(y: CGFloat, h: CGFloat)] = []
        for v in subviews {
            let h = v.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
            let y = max(floor, v[Want.self] - 6)
            out.append((y, h))
            floor = y + h + spacing
        }
        return out
    }
}

/// One comment's card: the thread, and while it is in front, a reply box and its actions.
struct CommentCard: View {
    @Environment(AppModel.self) private var model
    let comment: Comment
    @Local private var reply = ""
    @Local private var editing: String? = nil
    @Local private var editText = ""
    @FocusState private var replyFocused: Bool

    var body: some View {
        let focused = model.focusedComment == comment.id
        let font = ConversationFont.swiftUI(model.eliFont, size: max(11, model.respSize - 2))
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(comment.thread.enumerated()), id: \.element.id) { i, e in
                if i > 0 { Divider() }
                entry(e, font: font, first: i == 0)
            }
            if let partial = model.commentAnswering[comment.id] {
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    who("Ibid.", nil, working: true)
                    if !partial.isEmpty { Text(markdown(partial)).font(font).fixedSize(horizontal: false, vertical: true) }
                }
            }
            if comment.resolved {
                HStack {
                    Label("Resolved", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reopen") { model.resolveComment(comment.id, false) }.controlSize(.small)
                }
            } else if focused && model.commentAnswering[comment.id] == nil {
                TextField("Reply…", text: $reply, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...6)
                    .focused($replyFocused)
                    .onSubmit(send)
                    .onKeyPress(.escape) { model.focusedComment = nil; return .handled }
            }
        }
        .padding(10)
        .background(Surface.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(focused ? model.accent.opacity(0.6) : Color.primary.opacity(0.1), lineWidth: focused ? 1.5 : 1))
        .shadow(color: .black.opacity(focused ? 0.14 : 0), radius: 10, y: 3)
        .opacity(comment.resolved ? 0.65 : 1)
        .offset(x: focused ? -8 : 0)
        .animation(.snappy(duration: 0.18), value: focused)
        .contentShape(Rectangle())
        .onTapGesture { model.focusedComment = comment.id }
        .contextMenu { actions }
    }

    private func send() {
        let t = reply
        reply = ""
        model.ask(comment.id, t)
    }

    @ViewBuilder private func entry(_ e: CommentEntry, font: Font, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                who(e.role == "user" ? "You" : "Ibid.", e.ts, working: false)
                if e.edited != nil { Text("· edited").font(.caption2).foregroundStyle(.tertiary) }
                Spacer(minLength: 4)
                if first && !comment.resolved {
                    IconButton("checkmark", help: "Resolve (the passage's highlight goes; the comment can be reopened)") {
                        model.resolveComment(comment.id)
                    }
                    Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 18, height: 18) }
                        .plainMenu().menuIndicator(.hidden).frame(width: 18).help("More")
                }
            }
            if editing == e.id {
                TextField("", text: $editText, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...6)
                    .onSubmit { model.editEntry(comment.id, e.id, editText); editing = nil }
                    .onKeyPress(.escape) { editing = nil; return .handled }
            } else {
                Text(markdown(e.text)).font(font)   // your words and Ibid.'s, the same size
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .contextMenu {
                        if e.role == "user" { Button("Edit") { editText = e.text; editing = e.id } }
                        Button("Copy") { copyText(e.text) }
                    }
            }
        }
    }

    private func who(_ name: String, _ ts: Double?, working: Bool) -> some View {
        HStack(spacing: 5) {
            Text(name).font(.caption.weight(.semibold))
            if working { ProgressView().controlSize(.mini); Text("writing…").font(.caption).foregroundStyle(.secondary) }
            else if let ts { Text(Date(timeIntervalSince1970: ts), format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var actions: some View {
        if comment.resolved { Button("Reopen") { model.resolveComment(comment.id, false) } }
        else { Button("Resolve") { model.resolveComment(comment.id) } }
        if let mine = comment.thread.last(where: { $0.role == "user" }) {
            Button("Edit Your Last Question") { editText = mine.text; editing = mine.id }
        }
        Button("Copy Thread") {
            copyText("> " + comment.quote + "\n\n" + comment.thread.map { ($0.role == "user" ? "You: " : "Ibid.: ") + $0.text }.joined(separator: "\n\n"))
        }
        Divider()
        Button("Delete…", role: .destructive) { model.deleteComment(comment.id) }
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// The card for a passage just chosen: what was selected, the question box, Cancel and Comment.
struct CommentDraftCard: View {
    @Environment(AppModel.self) private var model
    let draft: CommentDraft
    @Local private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("“\(draft.quote.count > 90 ? String(draft.quote.prefix(90)) + "…" : draft.quote)”")
                .font(.caption).foregroundStyle(.secondary).lineLimit(3)
            TextField("Ask about this…", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...8)
                .focused($focused)
                .onSubmit { model.submitDraft(text) }
                .onKeyPress(.escape) { model.commentDraft = nil; return .handled }
            HStack {
                Text("About \(model.commentWords) words (Settings → Commentary)").font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Button("Cancel") { model.commentDraft = nil }.controlSize(.small)
                Button("Comment") { model.submitDraft(text) }
                    .controlSize(.small).buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(10)
        .background(Surface.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(model.accent.opacity(0.6), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        .offset(x: -8)
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}
