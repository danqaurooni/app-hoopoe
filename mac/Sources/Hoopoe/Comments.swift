import AppKit
import SwiftUI

// Comments in the margin of Hoopoe's answers, as in Google Docs: select words in an answer, choose Comment (or ⌥⌘M),
// ask; Hoopoe answers in a few sentences beside the passage. Reply to go on, resolve to put a thread away (it can be
// reopened), edit or delete your own words. The passage stays highlighted while its comment is open.

struct CommentEntry: Codable, Identifiable, Hashable {
    let id: String
    var role: String          // "user", or "hoopoe" for Hoopoe's reply ("ibid" before 0.44.44)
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
    var text = ""                // the question being written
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
        comments.filter { $0.message_id == messageID }.sorted { $0.start < $1.start }
    }

    /// An answer as drawn: citations as dots or text (Settings → Appearance), the dots filled for sources read.
    func rendered(_ m: ChatMessage) -> AttributedString {
        let key = "\(m.id)|\(citeDots)|\(m.content.count)"
        if let r = renderCache[key] { return r }
        let read = m.run.map { Set($0.sources.filter { !$0.pages.isEmpty }.map(\.key)) }
        let r = MessageRow.render(m.content, dots: citeDots, read: read, sources: m.run?.sources ?? [], curly: true)
        renderCache[key] = r
        return r
    }

    /// Where a comment's passage is in the answer as drawn now: where it was made, or, if the text moved (citations
    /// drawn another way; a comment made by a skill from the answer's Markdown), where its words are, the nearest
    /// to where it was. Nil when the words can't be found: better no mark than a wrong one.
    func passageRange(_ c: Comment) -> NSRange? {
        guard let m = messages.first(where: { $0.id == c.message_id }) else { return nil }
        let text = String(rendered(m).characters) as NSString
        let at = NSRange(location: c.start, length: c.length)
        if NSMaxRange(at) <= text.length, text.substring(with: at) == c.quote { return at }
        // (a comment made before 0.44.14 quotes the straight marks the answer then showed)
        for q in [c.quote, MessageRow.curl(c.quote), c.quote.replacingOccurrences(of: #"[*_`]"#, with: "", options: .regularExpression)] {
            var found: [NSRange] = [], from = 0
            while from < text.length {
                let r = text.range(of: q, range: NSRange(location: from, length: text.length - from))
                if r.location == NSNotFound { break }
                found.append(r); from = NSMaxRange(r)
            }
            if let best = found.min(by: { abs($0.location - c.start) < abs($1.location - c.start) }) { return best }
        }
        return nil
    }

    /// The passages to mark in an answer.
    func highlights(on messageID: String) -> [Highlight] {
        var out = comments.filter { $0.message_id == messageID && !$0.resolved }
            .compactMap { c in passageRange(c).map { Highlight(id: c.id, range: $0, focused: focusedComment == c.id) } }
        if let d = commentDraft, d.messageID == messageID {
            out.append(Highlight(id: "draft", range: NSRange(location: d.start, length: d.length), focused: true))
        }
        return out
    }

    var openCommentCount: Int { comments.filter { !$0.resolved }.count }

    func loadComments() async {
        guard let api, let id = currentID else { comments = []; return }
        if let list = try? await api.get("/api/conversations/\(id)/comments", as: [Comment].self), currentID == id { comments = list }
    }

    /// Comment on a passage of an answer: the margin opens with a card for the question.
    func startComment(messageID: String, range: NSRange, quote: String) {
        focusedComment = nil
        let opened = !rightOpen || rightTab != "commentary"
        commentDraft = CommentDraft(messageID: messageID, start: range.location, length: range.length, quote: quote)
        if opened { draftLeft = (rightOpen, rightTab) }
        rightOpen = true; rightTab = "commentary"   // comments live in the sidebar's Commentary tab
    }

    /// The comment being written, dropped (Cancel, Esc, or a click elsewhere in the conversation before a word of it
    /// was written): its passage is no longer marked, and the sidebar goes back to how it was before.
    func cancelDraft() {
        guard commentDraft != nil else { return }
        commentDraft = nil
        if let (open, tab) = draftLeft { rightTab = tab; rightOpen = open }
        draftLeft = nil
    }

    /// The draft's question: the comment is made, then asked.
    func submitDraft(_ text: String) {
        guard let d = commentDraft, let api, let cid = currentID else { return }
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        commentDraft = nil; draftLeft = nil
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

    /// A question on a comment (the first, or a reply): it goes into the thread at once, and Hoopoe's answer is written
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
                    case "error":
                        if (ev["text"] as? String)?.hasPrefix(AppModel.signedOut) == true { needSignIn() }   // ask the comment again after
                        else { notify(ev["text"] as? String ?? "Couldn't answer the comment", .error) }
                    default: break
                    }
                }
            } catch { fail(error) }
            commentAnswering[commentID] = nil
        }
    }

    func resolveComment(_ id: String, _ resolved: Bool = true) {
        guard let api, let i = comments.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.smooth(0.32)) {   // resolved: it folds to its question; reopened: it unfolds
            comments[i].resolved = resolved
            commentFolded[id] = nil
            if resolved, focusedComment == id { focusedComment = nil }
        }
        Task { do { _ = try await api.call("/api/comments/\(id)", method: "PATCH", body: ["resolved": resolved]) } catch { fail(error) } }
    }

    func deleteComment(_ id: String) {
        guard let api else { return }
        let before = undoState.undo
        comments.removeAll { $0.id == id }
        if focusedComment == id { focusedComment = nil }
        Task {
            do { _ = try await api.call("/api/comments/\(id)", method: "DELETE"); await said("Comment deleted", before: before) }
            catch { fail(error); await loadComments() }
        }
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

/// Where the conversation is scrolled: the comment column follows it.
struct TranscriptScroll: Equatable { var offset: CGFloat = 0; var height: CGFloat = 0; var content: CGFloat = 0 }

/// The comments' column, right of the conversation and in its scroll, as in Google Docs: each card sits level with its
/// passage (pushed down only as far as the card above needs), so it slides with the text and is out of view when its
/// passage is. The comment in front is brought level with its passage if cards above pushed it down.
/// Resolved comments stay, folded to their question.
struct CommentCard: View {
    @Environment(AppModel.self) private var model
    let comment: Comment
    var compact = false   // several comments on show and this one not in front: its first question and answer, shortened
    @Local private var hovering = false
    @Local private var reply = ""
    @Local private var editing: String? = nil
    @Local private var editText = ""
    @FocusState private var replyFocused: Bool

    var body: some View {
        let focused = model.focusedComment == comment.id
        let font = ConversationFont.swiftUI(model.eliFont, size: max(11, model.respSize - 2))
        // Folded: a resolved comment shows only its question; an open one its first question and answer, shortened.
        let thread = compact ? Array(comment.thread.prefix(comment.resolved ? 1 : 2)) : comment.thread
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(thread.enumerated()), id: \.element.id) { i, e in
                if i > 0 { Divider() }
                entry(e, font: font, first: i == 0)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if compact && !comment.resolved && comment.thread.count > 2 {
                let n = (comment.thread.count - 2 + 1) / 2
                Text(n == 1 ? "1 more reply" : "\(n) more replies").font(.caption).foregroundStyle(.secondary)
            }
            if let partial = model.commentAnswering[comment.id], !compact {
                Divider()
                if partial.isEmpty { ProgressView().controlSize(.small) }
                else { Text(markdown(partial)).font(font).fixedSize(horizontal: false, vertical: true) }
            }
            if comment.resolved && !compact {
                HStack {
                    Label("Resolved", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reopen") { model.resolveComment(comment.id, false) }.controlSize(.small)
                }
            } else if !compact && model.commentAnswering[comment.id] == nil {
                // Always there under an open thread, so a thread can go on as long as you like (it used to show only
                // while the card was in front, and a click that didn't bring it to front left no way to reply).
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
        .opacity(comment.resolved && !focused ? 0.7 : 1)

        .animation(Motion.snappy(0.18), value: focused)
        .contentShape(Rectangle())
        .onTapGesture { model.focusedComment = comment.id }
        .onHover { hovering = $0 }
        .contextMenu { actions }
    }

    private func send() {
        let t = reply
        reply = ""
        model.ask(comment.id, t)
    }

    /// One question or answer: your words a little heavier than Hoopoe's, the same size. The card's actions show while it is in front.
    @ViewBuilder private func entry(_ e: CommentEntry, font: Font, first: Bool) -> some View {
        HStack(alignment: .top, spacing: 4) {
            if editing == e.id {
                TextField("", text: $editText, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...6)
                    .onSubmit { model.editEntry(comment.id, e.id, editText); editing = nil }
                    .onKeyPress(.escape) { editing = nil; return .handled }
            } else {
                Text(markdown(e.text)).font(font).fontWeight(e.role == "user" ? .semibold : .regular)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Folded: the text is cut to a few lines by its frame, fading out at the foot, rather than
                    // truncated, so folding and unfolding glide (a line limit can only jump).
                    .frame(maxHeight: compact ? foldedHeight(e) : nil, alignment: .top)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                 .init(color: .black, location: cut(e) ? 0.6 : 1),
                                                 .init(color: cut(e) ? .clear : .black, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .contextMenu {
                        if e.role == "user" { Button("Edit") { editText = e.text; editing = e.id } }
                        Button("Copy") { copyText(e.text) }
                    }
            }
            if first {
                // Every card has its controls (Fold, Resolve, More), faint until the pointer is over it or it is in front.
                HStack(spacing: 2) {
                    if foldable {
                        IconButton(compact ? "chevron.down" : "chevron.up", help: compact ? "Unfold" : "Fold") {
                            withAnimation(Motion.smooth(0.32)) { model.commentFolded[comment.id] = !compact }
                        }
                    }
                    if comment.resolved {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).frame(width: 18, height: 18)
                            .help("Resolved (⋯ → Reopen)")
                    } else {
                        IconButton("checkmark", help: "Resolve") {
                            model.resolveComment(comment.id)
                        }
                    }
                    Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 18, height: 18) }
                        .plainMenu().menuIndicator(.hidden).frame(width: 18).help("More")
                }
                .opacity(hovering || model.focusedComment == comment.id ? 1 : 0.45)
            }
        }
    }

    /// Whether folding cuts this entry short (only then does its foot fade).
    private func cut(_ e: CommentEntry) -> Bool { compact && e.text.count > (e.role == "user" ? 55 : 170) }

    /// A folded question shows two lines, a folded answer four.
    private func foldedHeight(_ e: CommentEntry) -> CGFloat {
        let size = max(11, model.respSize - 2)
        return ceil(size * 1.32) * (e.role == "user" ? 2 : 4)
    }

    /// Long enough to be worth folding: more than one question, or an answer past a few lines.
    private var foldable: Bool {
        comment.resolved || comment.thread.count > 2 || comment.thread.contains { $0.role != "user" && $0.text.count > 220 } || comment.thread.first.map { $0.text.count > 90 } == true
    }

    @ViewBuilder private var actions: some View {
        if comment.resolved { Button("Reopen") { model.resolveComment(comment.id, false) } }
        else { Button("Resolve") { model.resolveComment(comment.id) } }
        if let mine = comment.thread.last(where: { $0.role == "user" }) {
            Button("Edit Your Last Question") { editText = mine.text; editing = mine.id }
        }
        Button("Copy Thread") {
            copyText("> " + comment.quote + "\n\n" + comment.thread.map { ($0.role == "user" ? "You: " : "Hoopoe: ") + $0.text }.joined(separator: "\n\n"))
        }
        Divider()
        Button("Delete…", role: .destructive) { model.deleteComment(comment.id) }
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// The card for a passage just chosen: the passage, the question box, Cancel and Ask. Return asks (⌥Return: a new
/// line), Esc or Cancel drops it; so does a click elsewhere in the conversation while nothing is written yet.
struct CommentDraftCard: View {
    @Environment(AppModel.self) private var model
    let draft: CommentDraft
    @FocusState private var focused: Bool

    var body: some View {
        let font = ConversationFont.swiftUI(model.eliFont, size: max(11, model.respSize - 2))
        let text = Binding(get: { model.commentDraft?.text ?? "" }, set: { model.commentDraft?.text = $0 })
        let empty = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Text(draft.quote).font(font).italic().foregroundStyle(.secondary).lineLimit(3)
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.yellow.opacity(0.7)).frame(width: 2) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                IconButton("xmark", help: "Cancel (Esc)") { model.cancelDraft() }
            }
            TextField("Ask about this…", text: text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(font)
                .lineLimit(1...12)
                .focused($focused)
                .onSubmit { model.submitDraft(text.wrappedValue) }
                .onKeyPress(.escape) { model.cancelDraft(); return .handled }
            HStack {
                Spacer()
                Button("Cancel") { model.cancelDraft() }
                Button("Ask") { model.submitDraft(text.wrappedValue) }
                    .buttonStyle(.borderedProminent).disabled(empty)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Surface.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(model.accent.opacity(0.6), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: draft.start) { DispatchQueue.main.async { focused = true } }   // another passage chosen: its question
    }
}
