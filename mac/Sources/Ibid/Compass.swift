import SwiftUI
import AppKit

// The conversation's sidebar (prototypes sumside.html, compass2.html): Abstract, Compass, Attachments.

extension AppModel {
    var answersSoFar: Int { messages.filter { $0.role == "assistant" }.count }

    /// "Updated 2 turns ago": how many turns (a question and its answer) since it was written.
    func turnsAgo(_ at: Int?) -> String {
        guard let at else { return "" }
        let n = max(0, answersSoFar - at)
        return n == 0 ? "Up to date" : "Updated \(n) turn\(n == 1 ? "" : "s") ago"
    }

    /// One direction asked again (its ↻), or the whole Compass from an edge the researcher wrote.
    func compassAgain(direction: String? = nil, edge: String? = nil) {
        guard let cid = currentID, let api else { return }
        let tag = direction ?? "all"
        guard !compassBusy.contains(tag) else { return }
        compassBusy.insert(tag)
        Task {
            struct K: Decodable { let compass: ConvCompass? }
            var body: [String: Any] = [:]
            if let direction { body["direction"] = direction }
            if let edge { body["edge"] = edge }
            do {
                let k = try await api.send("/api/conversations/\(cid)/compass", method: "POST", body: body, as: K.self)
                if currentID == cid, let v = k.compass { compass = v }
            } catch { fail(error) }
            compassBusy.remove(tag)
        }
    }

    /// A Compass question into the question box, to edit or ask.
    func useQuestion(_ q: String) {
        draft = q
        focusAsk += 1
    }
}

struct RightSidebar: View {
    @Environment(AppModel.self) private var model
    static let tabs: [(id: String, name: String, symbol: String)] = [
        ("abstract", "Abstract", "text.alignleft"),
        ("compass", "Compass", "arrow.up.and.down.and.arrow.left.and.right"),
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
                case "compass": CompassTab()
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

/// The one line under the tabs, centered: the tab's name, then (after a bar) how it stands, e.g. "Compass | Up to date".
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

private struct CompassTab: View {
    @Environment(AppModel.self) private var model
    @Local private var edgeText = ""
    @Local private var editing = false
    @FocusState private var edgeFocused: Bool

    static let order: [(key: String, arrow: String, name: String, help: String)] = [
        ("abstractly", "arrow.up", "Abstractly", "Toward abstraction: the principle behind it"),
        ("specifically", "arrow.down", "Specifically", "Toward details: texts, wording, cases"),
        ("antecedently", "arrow.left", "Antecedently", "Toward grounds: assumptions, causes, antecedents, precedents, conditions"),
        ("consequently", "arrow.right", "Consequently", "Toward consequences: implications, effects, follow-ups"),
        ("analogously", "equal", "Analogously", "Toward resonance: analogy, correlation, contrast, combination"),
        ("incidentally", "dice", "Incidentally", "A random connection, from a note or a work picked at random"),
    ]

    var body: some View {
        if let c = model.compass {
            UpdatedLine(text: model.turnsAgo(c.answers))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    edge(c)
                    ForEach(Self.order, id: \.key) { d in
                        if let v = c.directions[d.key] ?? (d.key == "antecedently" ? c.directions["basically"] : nil) { row(d, v) }
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 16)
            }
            .onAppear { edgeText = c.edge }
            .onChange(of: c.edge) { if !edgeFocused { edgeText = $1 } }
        } else if model.answersSoFar >= 3 {
            UpdatedLine(text: model.compassBusy.contains("all") ? "Setting the Compass…" : "No Compass yet")
            Button("Set the Compass") { model.compassAgain() }.disabled(model.compassBusy.contains("all")).frame(maxWidth: .infinity)
        } else {
            UpdatedLine()
            NotYet(text: "The Compass comes after three turns: three questions and their answers.")
        }
    }

    /// The edge: where the conversation stops. Editable; Regenerate sets the whole Compass from it.
    private func edge(_ c: ConvCompass) -> some View {
        let changed = edgeText.trimmingCharacters(in: .whitespacesAndNewlines) != c.edge
        return VStack(alignment: .leading, spacing: 4) {
            Text("The edge").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            TextField("Where the conversation stops", text: $edgeText, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 12.5)).lineSpacing(2).focused($edgeFocused)
            if changed {
                HStack(spacing: 6) {
                    Spacer()
                    Button("Undo") { edgeText = c.edge }
                    Button("Regenerate the Compass") { model.compassAgain(edge: edgeText) }
                        .keyboardShortcut(.defaultAction).disabled(model.compassBusy.contains("all"))
                }
                .controlSize(.small).padding(.top, 2)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(edgeFocused ? Color(nsColor: .textBackgroundColor) : Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(edgeFocused ? model.accent.opacity(0.35) : .clear))
        .padding(.top, 2).padding(.bottom, 8)
    }

    private func row(_ d: (key: String, arrow: String, name: String, help: String), _ v: ConvCompass.Direction) -> some View {
        let busy = model.compassBusy.contains(d.key) || model.compassBusy.contains("all")
        return VStack(alignment: .leading, spacing: 0) {
            Divider().opacity(0.6)
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: d.arrow).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 18).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).help(d.help)
                    Button { model.useQuestion(v.q) } label: {
                        Text(v.q).font(.system(size: 13)).lineSpacing(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).opacity(busy ? 0.4 : 1)
                    }
                    .buttonStyle(HoverStyle(height: nil, radius: 6)).padding(.horizontal, -7)
                    .help("Put it in the question box")
                    if let src = v.sources, !src.isEmpty {
                        HStack(spacing: 2) { ForEach(src, id: \.self) { s in SourceIcon(source: s) } }.padding(.top, 2)
                    }
                }
                IconButton(busy ? "hourglass" : "arrow.clockwise", help: "Another \(d.name.lowercased()) question") { model.compassAgain(direction: d.key) }
                    .disabled(busy)
            }
            .padding(.vertical, 8)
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


/// A source a Compass question draws on, as an icon: a page for a note, a book for a work, a globe for the web.
/// Hover: only its name (with the page) or address, clickable; a click on the icon opens it too.
struct SourceIcon: View {
    @Environment(AppModel.self) private var model
    let source: ConvCompass.Source
    @Local private var overIcon = false
    @Local private var overCard = false
    @Local private var shown = false

    private var symbol: String { source.kind == "work" ? "building.columns" : "globe" }
    private var tint: Color { source.kind == "note" ? .purple : source.kind == "work" ? .brown : .blue }
    private var name: String {
        if source.kind == "work", let p = source.page, !source.label.contains("p. ") { return source.label + ", p. \(p)" }
        return source.label
    }
    private var openable: Bool { source.kind == "note" || (source.kind == "work" && source.key != nil) || source.path?.hasPrefix("http") == true }

    var body: some View {
        Button { open() } label: {
            // The app's own icons: Obsidian's for a note, the library's columns for a work.
            Group {
                if source.kind == "note" { ObsidianShape().frame(width: 11, height: 11) }
                else { Image(systemName: symbol).font(.system(size: 11)) }
            }
            .foregroundStyle(tint).frame(width: 24, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(HoverStyle(width: 24, height: 22, radius: 5))
        .onHover { overIcon = $0; update() }
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Button { open() } label: {
                HStack(spacing: 5) {
                    Text(name).lineLimit(2).multilineTextAlignment(.leading)
                    if openable { Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)) }
                }
                .font(.system(size: 12)).foregroundStyle(openable ? model.accent : .primary)
            }
            .buttonStyle(.plain).disabled(!openable)
            .focusEffectDisabled()   // the card's link takes focus as it opens: no blue ring around it
            .padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: 280)
            .onHover { overCard = $0; update() }
        }
    }

    /// Shown while the pointer is on the icon or its card; a moment's grace to cross from one to the other.
    private func update() {
        if overIcon || overCard { shown = true; return }
        Task { try? await Task.sleep(for: .milliseconds(300)); if !overIcon && !overCard { shown = false } }
    }

    private func open() {
        shown = false
        switch source.kind {
        // By its path in its vault: the Compass's notes come from the whole vault, not only those the conversation used
        // (opening by name looked only among those, and refused: "isn't among the notes this conversation used").
        case "note":
            if let p = source.path, !p.isEmpty { model.openNotePath(p, vault: source.vault) } else { model.openNote(source.label) }
        case "work": if let key = source.key { model.citePreview = CitePreview(key: key, page: source.page.map(String.init) ?? "1", quote: "") }
        default: if let p = source.path, let u = URL(string: p), p.hasPrefix("http") { NSWorkspace.shared.open(u) }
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
