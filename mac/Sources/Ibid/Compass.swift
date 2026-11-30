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

    var body: some View {
        @Bindable var m = model
        VStack(spacing: 0) {
            Picker("", selection: $m.rightTab) {
                Text("Abstract").tag("abstract")
                Text("Compass").tag("compass")
                Text("Attachments").tag("attachments")
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 14).padding(.top, 12)
            // One stack, from the top: a Group would give each of a tab's parts the whole height, centering them
            // (the abstract sat halfway down).
            VStack(spacing: 0) {
                switch model.rightTab {
                case "compass": CompassTab()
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

/// The line under the tabs, centered: how many turns ago it was written.
private struct UpdatedLine: View {
    let text: String
    var refresh: (() -> Void)? = nil
    var busy = false
    var body: some View {
        HStack(spacing: 4) {
            Text(text)
            if let refresh {
                Button(action: refresh) { Image(systemName: busy ? "hourglass" : "arrow.clockwise").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(HoverStyle(width: 20, height: 20, radius: 5)).disabled(busy).help("Write it again now")
            }
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity).padding(.top, 6).padding(.bottom, 4)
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
        ("basically", "arrow.left", "Basically", "Toward grounds: assumptions, causes, precedents, conditions"),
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
                        if let v = c.directions[d.key] { row(d, v) }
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
                        HStack(spacing: 8) {
                            ForEach(src, id: \.self) { s in
                                Label(s.label, systemImage: s.kind == "note" ? "note.text" : s.kind == "work" ? "book.closed" : "globe")
                                    .labelStyle(.titleAndIcon).lineLimit(1)
                                    .foregroundStyle(s.kind == "note" ? Color.purple : s.kind == "work" ? Color.brown : Color.secondary)
                                    .help(s.kind == "note" ? "From your notes" : s.kind == "work" ? "From your library" : "From the web")
                            }
                        }
                        .font(.system(size: 11)).padding(.top, 1)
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
