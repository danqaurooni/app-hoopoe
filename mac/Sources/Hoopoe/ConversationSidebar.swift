import SwiftUI
import AppKit

// The conversation's sidebar: Abstract, Commentary, Attachments. (The Compass became a skill in 0.34.)

extension AppModel {
    var answersSoFar: Int { messages.filter { $0.role == "assistant" }.count }

    /// "Updated 2 turns ago": how many turns (a question and its answer) since it was written.
    func turnsAgo(_ at: Int?) -> String {
        guard let at else { return "" }
        let n = max(0, answersSoFar - at)
        return n == 0 ? "Up to date" : "Updated \(n) turn\(n == 1 ? "" : "s") ago"
    }
}

struct RightSidebar: View {
    @Environment(AppModel.self) private var model
    static let tabs: [(id: String, name: String, symbol: String)] = [
        ("abstract", "Abstract", "text.alignleft"),
        ("commentary", "Commentary", "text.bubble"),
        ("attachments", "Attachments", "paperclip"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // The tabs as icons; the name on hover and under them.
            HStack(spacing: 2) {
                ForEach(Self.tabs, id: \.id) { t in
                    Button { model.rightTab = t.id } label: {
                        Image(systemName: t.symbol).font(.system(size: 13))
                            .frame(maxWidth: .infinity).frame(height: 26)
                            .background(RoundedRectangle(cornerRadius: 6).fill(model.rightTab == t.id ? Color(nsColor: .controlBackgroundColor) : .clear)
                                .shadow(color: .black.opacity(model.rightTab == t.id ? 0.12 : 0), radius: 1, y: 1))
                            .overlay(alignment: .topTrailing) {
                                if t.id == "commentary", model.openCommentCount > 0 {
                                    Text("\(model.openCommentCount)").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                                        .padding(.horizontal, 4).background(Capsule().fill(model.accent)).offset(x: -18, y: 1)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(model.rightTab == t.id ? Color.primary : Color.secondary)
                    .help(t.name)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            .padding(.horizontal, 12).padding(.top, 10)
            // One stack, from the top: a Group would give each of a tab's parts the whole height, centering them
            // (the abstract sat halfway down).
            VStack(spacing: 0) {
                switch model.rightTab {
                case "commentary": CommentaryTab()
                case "attachments": AttachmentsList()
                default: AbstractTab()
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Surface.middle)   // the ribbon's color: the sidebar extends it
    }
}

/// The one line under the tabs, centered: the tab's name, then (after a bar) how it stands, e.g. "Abstract | Up to date".
private struct UpdatedLine: View {
    @Environment(AppModel.self) private var model
    var text: String = ""
    var refresh: (() -> Void)? = nil
    var busy = false
    var body: some View {
        HStack(spacing: 4) {
            Text(RightSidebar.tabs.first { $0.id == model.rightTab }?.name ?? "")
            if !text.isEmpty { Text("|").foregroundStyle(.tertiary); Text(text) }
            if let refresh {
                Button(action: refresh) { Image(systemName: busy ? "hourglass" : "arrow.clockwise").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(HoverStyle(width: 20, height: 20, radius: 5)).disabled(busy).help("Write it again now")
            }
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity).padding(.top, 7).padding(.bottom, 5)
    }
}

private struct NotYet: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .padding(24).frame(maxWidth: .infinity)
    }
}

private struct AbstractTab: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let s = model.summary {
            UpdatedLine(text: model.turnsAgo(s.answers), refresh: { model.resummarize() }, busy: model.summarizing)
            ScrollView {
                Text(s.abstract).font(.system(size: 13.5)).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.bottom, 16)
            }
        } else if model.answersSoFar >= 3 {
            UpdatedLine(text: model.summarizing ? "Writing the abstract…" : "No abstract yet", refresh: { model.resummarize() }, busy: model.summarizing)
        } else {
            UpdatedLine()
            NotYet(text: "The abstract comes after three turns: three questions and their answers.")
        }
    }
}

/// The conversation's files and notes (what the paperclip tab showed).
private struct AttachmentsList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let files = model.env.filter { $0.type == "file" || $0.type == "note" }
        if files.isEmpty {
            UpdatedLine()
            NotYet(text: "No files or notes yet. Drop a file on the conversation, or use + by the question box.")
        } else {
            UpdatedLine(text: "\(files.count) attached")
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { ForEach(files, id: \.key) { a in AttachmentRow(a: a) } }
                    .padding(.horizontal, 16).padding(.bottom, 16)
            }
        }
    }
}

/// The edge between the conversation and the sidebar: a line, dragged to make the sidebar wider or narrower.
struct SidebarEdge: View {
    @Environment(AppModel.self) private var model
    @Local private var start: CGFloat? = nil
    @Local private var over = false
    var body: some View {
        Rectangle().fill(over || start != nil ? model.accent.opacity(0.6) : Color(nsColor: .separatorColor))
            .frame(width: over || start != nil ? 2 : 1)
            .frame(width: 7).contentShape(Rectangle())
            .padding(.horizontal, -3).zIndex(2)
            .onHover { h in over = h; if h { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if start == nil { start = model.rightWidth }
                    model.rightWidth = min(560, max(260, (start ?? 340) - v.translation.width))
                }
                .onEnded { _ in start = nil })
            .help("Drag to resize the sidebar")
    }
}

/// The conversation's comments (they were in a margin beside it): newest passage last, each card as before; a click
/// on a card brings its passage into view.
private struct CommentaryTab: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let order = Dictionary(uniqueKeysWithValues: model.messages.enumerated().map { ($1.id, $0) })
        let shown = model.comments.sorted { (order[$0.message_id] ?? 0, $0.start) < (order[$1.message_id] ?? 0, $1.start) }
        if shown.isEmpty && model.commentDraft == nil {
            UpdatedLine()
            NotYet(text: "No comments yet. Select words in an answer and choose Comment to ask about them.")
        } else {
            UpdatedLine(text: model.openCommentCount == 0 ? "All resolved" : "\(model.openCommentCount) open")
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let d = model.commentDraft { CommentDraftCard(draft: d) }
                    ForEach(shown) { c in
                        CommentCard(comment: c, compact: model.commentFolded[c.id] ?? c.resolved)
                            .simultaneousGesture(TapGesture().onEnded {
                                model.focusedComment = c.id
                                model.scrollToComment += 1
                            })
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 16)
            }
        }
    }
}
