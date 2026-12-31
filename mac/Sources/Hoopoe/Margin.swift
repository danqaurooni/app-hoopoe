import SwiftUI

// The column right of an answer (0.44.71): its citations, or its comments, one or the other. The side not shown is a
// tab clinging to the window's right edge (ribbon-v2.html's 1, after Dia's windows): a click swaps them. Clicking a
// commented passage brings the comments, clicking a citation's number the citations. (The right sidebar is gone.)

enum MarginSide { case cites, comments }

extension AppModel {
    /// Brings one side of the margin in; the other goes to the edge.
    func showMargin(_ side: MarginSide) {
        guard side != margin else { return }
        withAnimation(Motion.smooth(0.3)) { margin = side }
    }
    func swapMargin() { showMargin(margin == .cites ? .comments : .cites) }

    /// A comment in front, with its column.
    func showComment(_ id: String) {
        showMargin(.comments)
        focusedComment = id
    }
}

/// The side that isn't shown, at the window's edge. The comments' tab counts the open ones; without any comment
/// there is no tab.
struct MarginTab: View {
    @Environment(AppModel.self) private var model
    @Local private var over = false
    var body: some View {
        let toComments = model.margin == .cites
        ZStack {
            if !toComments || !model.comments.isEmpty || model.commentDraft != nil {
                Button { model.swapMargin() } label: {
                    VStack(spacing: 3) {
                        Image(systemName: toComments ? "text.bubble" : "list.number").font(.system(size: 13))
                        if toComments, model.openCommentCount > 0 { Text("\(model.openCommentCount)").font(.system(size: 11)).monospacedDigit() }
                    }
                    .foregroundStyle(over ? model.accent : Color.secondary)
                    .padding(.vertical, 9).padding(.leading, 8).padding(.trailing, over ? 10 : 6)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10).fill(Surface.field)
                        .shadow(color: .black.opacity(0.12), radius: 5, x: -1, y: 1))
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { h in withAnimation(Motion.easeOut(0.15)) { over = h } }
                .help(toComments ? "Comments" : "Citations")
                .keyHint(model.hotkeys.key("rightSidebar")?.display, .topLeading, x: -10, y: -9)
                .accessibilityLabel(toComments ? "Comments" : "Citations")
                .id(toComments)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.top, 34)
    }
}

/// An answer's comments, each level with its passage, pushed down only as far as the one above needs (as Sidenotes).
struct MarginComments: View {
    @Environment(AppModel.self) private var model
    let messageID: String
    let lines: [String: CGFloat]                       // each comment's passage: the top of its line in the text
    @Local private var heights: [String: CGFloat] = [:]

    var body: some View {
        let draft = model.commentDraft.flatMap { $0.messageID == messageID ? $0 : nil }
        let ids = (model.comments(on: messageID).map { ($0.id, $0.start) } + (draft.map { [("draft", $0.start)] } ?? [])).sorted { $0.1 < $1.1 }.map(\.0)
        var floor: CGFloat = 0
        var tops: [String: CGFloat] = [:]
        for id in ids { let y = max(lines[id] ?? floor, floor); tops[id] = y; floor = y + (heights[id] ?? 60) + 14 }
        return ZStack(alignment: .topLeading) {
            ForEach(ids, id: \.self) { id in
                Group {
                    if id == "draft" { if let draft { CommentDraftCard(draft: draft) } }
                    else if let c = model.comments.first(where: { $0.id == id }) {
                        CommentCard(comment: c, compact: model.commentFolded[c.id] ?? c.resolved)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[id] = $0 }
                .padding(.top, tops[id] ?? 0)
                .zIndex(model.focusedComment == id ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
