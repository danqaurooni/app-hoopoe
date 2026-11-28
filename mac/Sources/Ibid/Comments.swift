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

/// Where the conversation is scrolled: the comment column follows it.
struct TranscriptScroll: Equatable { var offset: CGFloat = 0; var height: CGFloat = 0; var content: CGFloat = 0 }

/// The comments' column, right of the conversation, with its own scroll: every comment on show (and one being
/// written), each card as near its passage as the cards above let it be. When a commented passage comes into view in
/// the conversation (or a comment is brought to the front), the column scrolls to put its card level with it; in
/// between, it scrolls by itself. Clicked into, it shows Show Resolved at its top.
struct CommentColumn: View {
    @Environment(AppModel.self) private var model
    @Local private var position = ScrollPosition(edge: .top)
    @Local private var offset: CGFloat = 0
    @Local private var anchor: String? = nil   // the comment the column was last brought level with

    var body: some View {
        let order = Dictionary(uniqueKeysWithValues: model.messages.enumerated().map { ($1.id, $0) })
        let shown = model.comments.filter { model.showResolved || !$0.resolved }
            .sorted { (order[$0.message_id] ?? 0, $0.start) < (order[$1.message_id] ?? 0, $1.start) }
        let compact = shown.count + (model.commentDraft == nil ? 0 : 1) > 1
        ScrollView {
            CommentStack {
                ForEach(shown) { c in
                    CommentCard(comment: c, compact: model.commentFolded[c.id] ?? (compact && model.focusedComment != c.id))
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("comments")).minY } action: { model.commentTops[c.id] = $0 }
                        // Last, so the stack sees it (a modifier after it would hide it: every card then wanted the top).
                        .layoutValue(key: CommentStack.Want.self, value: y(c.message_id, c.start, c.length, order))
                }
                if let d = model.commentDraft {
                    CommentDraftCard(draft: d)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("comments")).minY } action: { model.commentTops["draft"] = $0 }
                        .layoutValue(key: CommentStack.Want.self, value: y(d.messageID, d.start, d.length, order))
                }
            }
            .coordinateSpace(name: "comments")
            // As tall as the conversation, at least, so the column can scroll as far as it does.
            .frame(minHeight: max(0, model.transcriptScroll.content - 2 * ChatView.inset), alignment: .top)
            .padding(.vertical, ChatView.inset)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .onTapGesture { model.commentColumnSelected = true }
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, new in offset = new }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.commentColumnSelected && model.comments.contains(where: \.resolved) {
                HStack {
                    Toggle("Show Resolved", isOn: Binding(get: { model.showResolved }, set: { model.showResolved = $0 }))
                        .toggleStyle(.checkbox).controlSize(.small)
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.bar)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.commentColumnSelected)
        .animation(.smooth(duration: 0.32), value: model.focusedComment)   // cards fold and unfold as another comes to the front
        .onChange(of: model.transcriptScroll) { follow(shown, order, force: false) }
        .onChange(of: model.focusedComment) { follow(shown, order, force: true) }
        .onChange(of: model.commentDraft) { follow(shown, order, force: true) }
        .onChange(of: model.focusedComment) { if model.focusedComment != nil { model.commentColumnSelected = true } }
        .onAppear { follow(shown, order, force: true) }
    }

    /// Keeps the column moving with the conversation, as in Google Docs: the card of the comment in front (or of the
    /// one being written, or else of the first commented passage on screen) stays level with its passage. When that
    /// card changes, the column glides to it; while it stays the same, the column scrolls along with the conversation.
    /// Scrolling the column by hand holds until the conversation moves again.
    private func follow(_ shown: [Comment], _ order: [String: Int], force: Bool) {
        let t = model.transcriptScroll
        func passage(_ mid: String, _ start: Int, _ length: Int) -> CGFloat { y(mid, start, length, order) }   // in the conversation
        func inView(_ v: CGFloat) -> Bool { let s = v + ChatView.inset - t.offset; return s >= -10 && s <= t.height - 30 }
        var pick: (id: String, passage: CGFloat)? = nil
        if let d = model.commentDraft { pick = ("draft", passage(d.messageID, d.start, d.length)) }
        else if let f = model.focusedComment, let c = shown.first(where: { $0.id == f }), inView(passage(c.message_id, c.start, c.length)) {
            pick = (f, passage(c.message_id, c.start, c.length))
        } else if let c = shown.first(where: { inView(passage($0.message_id, $0.start, $0.length)) }) {
            pick = (c.id, passage(c.message_id, c.start, c.length))
        }
        guard let p = pick, let top = model.commentTops[p.id] else { return }
        // The card is `top - passage` lower in its column than the passage is in the conversation (cards above can push
        // it down): scroll the column that much further than the conversation.
        let target = max(0, t.offset + top - p.passage + 6)
        let changed = p.id != anchor
        anchor = p.id
        guard abs(target - offset) > 0.5 else { return }
        if changed || force { withAnimation(.snappy(duration: 0.3)) { position.scrollTo(y: target) } }
        else { position.scrollTo(y: target) }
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
    var compact = false   // several comments on show and this one not in front: its first question and answer, shortened
    @Local private var hovering = false
    @Local private var reply = ""
    @Local private var editing: String? = nil
    @Local private var editText = ""
    @FocusState private var replyFocused: Bool

    var body: some View {
        let focused = model.focusedComment == comment.id
        let font = ConversationFont.swiftUI(model.eliFont, size: max(11, model.respSize - 2))
        let thread = compact ? Array(comment.thread.prefix(2)) : comment.thread
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(thread.enumerated()), id: \.element.id) { i, e in
                if i > 0 { Divider() }
                entry(e, font: font, first: i == 0)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if compact && comment.thread.count > 2 {
                let n = (comment.thread.count - 2 + 1) / 2
                Text(n == 1 ? "1 more reply" : "\(n) more replies").font(.caption).foregroundStyle(.secondary)
            }
            if let partial = model.commentAnswering[comment.id], !compact {
                Divider()
                if partial.isEmpty { ProgressView().controlSize(.small) }
                else { Text(markdown(partial)).font(font).fixedSize(horizontal: false, vertical: true) }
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

        .animation(.snappy(duration: 0.18), value: focused)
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

    /// One question or answer: your words a little heavier than Ibid.'s, the same size. The card's actions show while it is in front.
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
                            withAnimation(.smooth(duration: 0.32)) { model.commentFolded[comment.id] = !compact }
                        }
                    }
                    if !comment.resolved {
                        IconButton("checkmark", help: "Resolve (the passage's highlight goes; the comment can be reopened)") {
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
        comment.thread.count > 2 || comment.thread.contains { $0.role == "ibid" && $0.text.count > 220 } || comment.thread.first.map { $0.text.count > 90 } == true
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
        // Just the question box, growing with the question: Return asks (⌥Return: a new line), Esc cancels.
        TextField("Ask about this…", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(ConversationFont.swiftUI(model.eliFont, size: max(11, model.respSize - 2)))
            .lineLimit(1...12)
            .focused($focused)
            .onSubmit { model.submitDraft(text) }
            .onKeyPress(.escape) { model.commentDraft = nil; return .handled }
        .padding(10)
        .background(Surface.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(model.accent.opacity(0.6), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)

        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}
