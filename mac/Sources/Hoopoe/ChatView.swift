import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ChatView: View {
    @Environment(AppModel.self) private var model
    static let inset: CGFloat = 20   // above the first message

    @ViewBuilder private var messages: some View {
        // A plain stack, not a lazy one: a lazy stack anchored at the bottom sometimes drew nothing when a conversation
        // opened (from Configure, say) until it was scrolled.
        VStack(alignment: .leading, spacing: 22) { rows }
    }

    @ViewBuilder private var rows: some View {
        // Never a blank page: a conversation that couldn't be read says so; one with no questions yet says that.
        if model.messages.isEmpty && model.loadingConversation == nil && !model.showsBusy, let id = model.currentID {
            if let f = model.openFailed, f.id == id {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Couldn't open this conversation").font(.headline)
                    Text(f.why).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Button("Try Again") { model.open(id, record: false) }
                }
                .frame(width: model.textWidth, alignment: .leading)
                .padding(.top, 40)
            } else if model.pendingDownloads > 0 || (model.current?.last != nil) {
                // It has messages somewhere: iCloud hasn't brought them yet (from the other Mac), or they are on their way.
                VStack(alignment: .leading, spacing: 8) {
                    Text("This conversation's messages haven't arrived yet").font(.headline)
                    Text(model.pendingDownloads > 0
                         ? "iCloud is still downloading \(model.pendingDownloads) record\(model.pendingDownloads == 1 ? "" : "s") from your other Mac; Hoopoe has asked for them. They'll show here when they come."
                         : "Hoopoe has no messages for it on this Mac.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Look Again") { model.open(model.currentID ?? "", record: false) }
                }
                .frame(width: model.textWidth, alignment: .leading)
                .padding(.top, 40)
            } else {
                Text("No questions yet").foregroundStyle(.secondary).padding(.top, 40)
            }
        }
        // (the rows keep to the text's width; an answer's sidenotes go right of it)
        ForEach(Array(model.messages.enumerated()), id: \.element.id) { i, m in
            if let r = m.run, m.role == "user", !(r.ops.isEmpty && r.news.isEmpty) { ScopeLine(ops: r.ops, news: r.news) }
            MessageRow(message: m, index: i).id(m.id)
        }
        if let v = model.scopeView, !model.showsBusy, !model.messages.isEmpty, !(v.ops.isEmpty && v.news.isEmpty) {
            ScopeLine(ops: v.ops, news: v.news, live: true).transition(.opacity)
        }
        if model.showsBusy {
            // The steps so far, as they happen (as in Claude's desktop app); the last one still going.
            VStack(alignment: .leading, spacing: 6) {
                if !model.liveSteps.isEmpty { StepList(steps: model.liveSteps) }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.liveSteps.isEmpty ? model.step : "Working…").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    // how long so far, so a slow start reads as time passing, not as being stuck
                    Text(timerInterval: model.busySince...Date.distantFuture, countsDown: false)
                        .font(.callout.monospacedDigit()).foregroundStyle(.tertiary)
                }
            }
            .frame(width: model.textWidth, alignment: .leading)
        }
        Color.clear.frame(height: 1).id("bottom")
    }

    var body: some View {
        if model.idle {
            Color.clear   // nothing open, nothing asked for: an empty page
        } else {
            conversation
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // The text's column, and right of it the sidenotes' margin, part of the page (so a click reaches a
                // note); placed so the text sits centered, or moved left to make the margin's room.
                let notes = model.sidenotes, extra = notes.width > 0 ? notes.width + 28 : 0
                messages
                    .frame(width: model.textWidth + extra, alignment: .leading)
                    .coordinateSpace(name: "transcript")
                    .offset(x: notes.shift + extra / 2)
                    .padding(.horizontal, 28)
                    .padding(.vertical, ChatView.inset)
                    .frame(maxWidth: .infinity)
            }
            .onScrollGeometryChange(for: TranscriptScroll.self) {
                TranscriptScroll(offset: $0.contentOffset.y, height: $0.containerSize.height, content: $0.contentSize.height)
            } action: { _, new in model.transcriptScroll = new }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                if abs(w - model.pageWidth) > 1 { model.pageWidth = w }
            }
            .overlay(alignment: .trailing) { TurnRail(proxy: proxy).padding(.trailing, 8) }
            .overlay(alignment: .topTrailing) { MarginTab() }
            // The words being typed to find them in the answers.
            .overlay(alignment: .top) {
                if !model.keyFind.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "text.magnifyingglass").foregroundStyle(.secondary)
                        Text(model.keyFind).fontWeight(.medium)
                        Text("⇥ next · ⇧→ take more · esc").foregroundStyle(.tertiary)
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
                    .padding(.top, 10)
                    .offset(x: model.sidenotes.shift)     // over the text, not the margin
                    .transition(.opacity)
                }
            }
            .defaultScrollAnchor(.bottom)
            .id(model.currentID ?? "new")   // each conversation its own scroll view, laid out afresh
            .onChange(of: model.messages.count) { withAnimation(Motion.smooth()) { proxy.scrollTo("bottom", anchor: .bottom) } }
            // A conversation opens at its end, at once; again once long answers have been laid out.
            .onChange(of: model.conversationLoaded) {
                proxy.scrollTo("bottom", anchor: .bottom)
                Task { try? await Task.sleep(for: .milliseconds(250)); proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: model.busy) { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: model.scopeLines) { if model.scopeLines > 0 { withAnimation(Motion.smooth()) { proxy.scrollTo("bottom", anchor: .bottom) } } }
            // ⌥⌘] ⌥⌘[: the answer with the comment now in front comes into view.
            .onChange(of: model.scrollToComment) {
                if let id = model.focusedComment, let c = model.comments.first(where: { $0.id == id }) {
                    withAnimation(Motion.snappy()) { proxy.scrollTo(c.message_id, anchor: .center) }
                }
            }
        }
    }

    // The conversation, then the question box under it (comments are in the margin: Margin.swift).
    @ViewBuilder private var conversation: some View {
        VStack(spacing: 0) {
            if model.findOpen { FindBar() }
            // The ribbon pulls down over the conversation, under the question box's lists.
            transcript.overlay(alignment: .top) { RibbonPullDown() }
            Composer()
                .offset(x: model.sidenotes.shift)   // under the column, wherever it is
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .frame(maxWidth: model.textWidth + 40)
                .frame(maxWidth: .infinity)
        }
        .onReceive(NotificationCenter.default.publisher(for: .transcriptClicked)) { _ in
            model.setRibbon(false)
            model.focusedComment = nil   // a click on a passage's highlight puts its comment back in front
            // A comment begun but not written: a click elsewhere in the conversation drops it (one with words stays).
            if let d = model.commentDraft, d.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { model.cancelDraft() }
        }
        .onChange(of: model.currentID) { model.composerOpen = model.composerFocused }
        .modifier(ReadsScope())
        .overlay {
            if model.messages.isEmpty && !model.showsBusy {
                if let id = model.loadingConversation, id == model.currentID {
                    OpeningChat(title: model.conversations.first { $0.id == id }?.title ?? "").allowsHitTesting(false)
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in await model.attach(url) } }
                }
            }
            return true
        }
    }
}

/// The turns, at the right edge of the conversation, as in Gemini: a short line for each question, the one in view
/// longer and brighter. The pointer over it opens the list of questions; a click goes to that turn.
struct TurnRail: View {
    @Environment(AppModel.self) private var model
    let proxy: ScrollViewProxy
    @Local private var open = false
    @Local private var listHeight: CGFloat = 0

    var body: some View {
        let qs = model.messages.filter { $0.role == "user" }
        if qs.count >= 2 {
            // The turn in view: the last whose question has reached the top; at the end of the conversation, the last
            // one, which may never reach the top (nothing below it to scroll up).
            let sc = model.transcriptScroll
            let atEnd = sc.content > 0 && sc.offset + sc.height >= sc.content - 40
            let now = atEnd ? qs.count - 1 : (qs.lastIndex { (model.questionTops[$0.id] ?? .infinity) <= sc.offset + 80 } ?? 0)
            HStack(alignment: .center, spacing: 6) {
                if open {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(qs.enumerated()), id: \.element.id) { i, q in
                                Button { go(q.id) } label: {
                                    Text(q.content.replacingOccurrences(of: "\n", with: " "))
                                        .font(.system(size: 12.5))
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(i == now ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 7))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(5)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    }
                    .frame(width: 290, height: min(max(listHeight, 40), 380))   // as tall as the list, scrolling past 380
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1)))
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .trailing)))
                }
                VStack(alignment: .trailing, spacing: 5) {
                    ForEach(Array(qs.enumerated()), id: \.element.id) { i, q in
                        Capsule().fill(i == now ? Color.primary.opacity(0.75) : Color.secondary.opacity(0.35))
                            .frame(width: i == now ? 16 : 10, height: 2.5)
                            .contentShape(Rectangle().inset(by: -3))
                            .onTapGesture { go(q.id) }
                    }
                }
                .padding(.vertical, 9).padding(.horizontal, 5)
                .background(Capsule().fill(.regularMaterial).opacity(open ? 1 : 0))
                // Scrolling over the lines steps from turn to turn.
                .overlay(WheelSteps { d in
                    let i = max(0, min(qs.count - 1, now + d))
                    if i != now { go(qs[i].id) }
                })
            }
            .onHover { h in withAnimation(Motion.easeOut(0.15)) { open = h } }
            .animation(Motion.snappy(0.2), value: now)
        }
    }

    private func go(_ id: String) { withAnimation(Motion.snappy()) { proxy.scrollTo(id, anchor: .top) } }
}

/// Scroll-wheel and trackpad scrolling over a view, as steps: one per notch, or per 40 points of a trackpad's glide
/// (its momentum ignored), down = +1. Clicks pass through.
struct WheelSteps: NSViewRepresentable {
    let step: (Int) -> Void
    final class V: NSView {
        var step: (Int) -> Void = { _ in }
        private var sum: CGFloat = 0
        override func scrollWheel(with e: NSEvent) {
            if e.momentumPhase != [] { return }
            if !e.hasPreciseScrollingDeltas { step(e.scrollingDeltaY > 0 ? -1 : 1); return }
            sum += e.scrollingDeltaY
            if abs(sum) >= 40 { step(sum > 0 ? -1 : 1); sum = 0 }
            if e.phase == .ended || e.phase == .cancelled { sum = 0 }
        }
        override func hitTest(_ p: NSPoint) -> NSView? {
            // only scrolling is ours: clicks go to the lines under it
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(p) : nil
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.step = step; return v }
    func updateNSView(_ v: V, context: Context) { v.step = step }
}

/// ⌘F: a bar over the conversation, as in Safari: what to find, which hit of how many, previous and next, Done.
/// ↵ next, ⇧↵ previous (⌘G ⇧⌘G too), Esc closes. Finds in this conversation only; ⇧⌘F searches them all.
struct FindBar: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 11))
                TextField("Find in this conversation", text: $model.findTerm)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { model.stepFind(NSEvent.modifierFlags.contains(.shift) ? -1 : 1); focused = true }
                if !model.findTerm.isEmpty {
                    Text(model.findCount == 0 ? "Not found" : "\(model.findAt + 1) of \(model.findCount)")
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: 360)
            .fieldBox(radius: 7)
            ControlGroup {
                Button { model.stepFind(-1) } label: { Image(systemName: "chevron.left") }
                    .help(model.hotkeys.hint("Previous", "findPrevious"))
                Button { model.stepFind(1) } label: { Image(systemName: "chevron.right") }
                    .help(model.hotkeys.hint("Next", "findNext"))
            }
            .controlSize(.small).fixedSize()
            .disabled(model.findCount == 0)
            Spacer()
            Button("Done") { model.closeFind() }.controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .onAppear { focused = true }
        .onChange(of: model.findFocus) { focused = true }
        .onChange(of: model.messages.count) { DispatchQueue.main.async { model.runFind() } }
        .onChange(of: model.currentID) { model.closeFind() }
    }
}

/// While a conversation's messages load: a spinner and its name, shown after a moment (a quick load shows nothing,
/// rather than a flash), fading in.
struct OpeningChat: View {
    let title: String
    @Local private var shown = false
    var body: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(title.isEmpty ? "Opening the conversation…" : "Opening “\(title)”…").foregroundStyle(.secondary)
        }
        .opacity(shown ? 1 : 0)
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(Motion.easeOut(0.2)) { shown = true }
        }
    }
}

/// A source in the margin: its number, the citation as the answer gave it, and the item's title.
struct Sidenote: Identifiable {
    let n: Int
    let url: URL
    let label: String
    let title: String
    let unread: Bool
    var id: Int { n }

    /// The numbered citations of an answer as drawn, each source once, in order.
    static func of(_ text: AttributedString, sources: [Source]) -> [Sidenote] {
        var out: [Sidenote] = [], seen = Set<Int>()
        for run in text.runs {
            guard let url = run.link, let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  let n = q.first(where: { $0.name == "n" })?.value.flatMap(Int.init), seen.insert(n).inserted else { continue }
            let key = url.pathComponents.filter { $0 != "/" }.first ?? ""
            let s = sources.first { $0.key == key }
            out.append(Sidenote(n: n, url: url, label: q.first { $0.name == "t" }?.value ?? key,
                                title: s?.title ?? "", unread: q.contains { $0.name == "r" && $0.value == "0" }))
        }
        return out.sorted { $0.n < $1.n }
    }
}

/// An answer's sidenotes: each level with its number's line, pushed down only as far as the one above needs; serif,
/// in the answer's font, a size smaller; the number old-style in the source's color. A click opens the source.
struct Sidenotes: View {
    @Environment(AppModel.self) private var model
    let notes: [Sidenote]
    let lines: [Int: CGFloat]
    let messageID: String
    let open: (URL) -> Void
    @Local private var heights: [Int: CGFloat] = [:]   // each note as laid out: in full, wrapped

    var body: some View {
        let af = ConversationFont.resolve(model.answerFont, size: max(11, model.respSize - 3.5))
        let base = af.family.flatMap { ConversationFont.nsFont(named: $0, size: af.size) }
            ?? NSFont.systemFont(ofSize: af.size).fontDescriptor.withDesign(af.design == .serif ? .serif : .default)
                .flatMap { NSFont(descriptor: $0, size: af.size) } ?? NSFont.systemFont(ofSize: af.size)
        let font = Font(LinkText.oldStyle(base))
        let step = ceil(af.size * 1.3) * 2   // until measured: two lines
        var floor: CGFloat = 0
        var tops: [Int: CGFloat] = [:]
        for s in notes { let y = max(lines[s.n] ?? floor, floor); tops[s.n] = y; floor = y + (heights[s.n] ?? step) + 8 }
        let here = model.citeStop.flatMap { $0.messageID == messageID ? $0.n : nil }      // the keyboard's citation
        return ZStack(alignment: .topLeading) {
            ForEach(notes) { s in
                Button { open(s.url) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        (Text("\(s.n)").foregroundColor(Color(nsColor: s.unread ? Circles.library.withAlphaComponent(0.55) : Circles.library))
                         + Text("  " + s.label + (s.unread ? " · record only" : "")))
                            .fixedSize(horizontal: false, vertical: true)
                        if !s.title.isEmpty { Text(s.title).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true) }
                    }
                    .font(font)
                    .foregroundStyle(here == s.n ? .primary : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { if here == s.n { RoundedRectangle(cornerRadius: 6).fill(model.accent.opacity(0.14)).padding(.horizontal, -7).padding(.vertical, -4) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[s.n] = $0 }
                .help(s.unread ? "Hoopoe saw only this source's record. Click to open it." : "Open the source")
                .padding(.top, tops[s.n] ?? 0)   // placed, not offset: the margin is as tall as its notes, and takes clicks
                .opacity(lines[s.n] == nil ? 0 : 1)
            }
        }
    }
}

struct MessageRow: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage
    var index = 0   // its place in the conversation: ⌃⌥↑ ⌃⌥↓ move through messages by it
    @Local private var hover = false
    @Local private var marks: [Int: CGFloat] = [:]   // each citation number's line, in the text
    @Local private var passages: [String: CGFloat] = [:]   // each comment's

    var body: some View {
        // One page (0.44.3): no bubbles, no names in a margin. The question in a lower voice (0.44.6, qa.html's E):
        // italic, in the secondary color; the answer under it in full ink, both on the same left edge. The short
        // accent dash hangs in the margin before the question: it marks where a turn begins.
        if message.role == "user" {
            let qf = ConversationFont.resolve(model.questionFont, size: model.respSize)
            LinkText(text: Self.render(message.content), size: qf.size, design: qf.design, linkColor: model.accent, question: true, spacing: model.lineSpacing,
                     index: index, family: qf.family) { url in
                if url.scheme != "hoopoe" { NSWorkspace.shared.open(url) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: model.textWidth, alignment: .leading)
            .overlay(alignment: .topLeading) {
                Capsule().fill(model.accent).frame(width: 14, height: 1.5).offset(x: -23, y: qf.size * 0.72)
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("transcript")).minY } action: { model.questionTops[message.id] = $0 }
            .padding(.top, 16)
        } else {
            // What surrounds an answer (how long it took and its steps; its sources, Copy, when) shows on the last
            // answer, and on any other only while the pointer is over it.
            let chrome = model.messages.last?.id == message.id || hover
            VStack(alignment: .leading, spacing: 6) {
                if let v = message.run?.voice {      // someone other than Hoopoe answered
                    Text(v).font(.system(size: 13, weight: .semibold)).foregroundStyle(Surface.voice)
                }
                // AppKit-drawn, so the pointer turns into a hand over citations and note links. Its comments sit in a
                // margin beside it, each card level with its passage.
                let af = ConversationFont.resolve(model.answerFont, size: model.respSize)
                let text = LinkText(text: model.rendered(message), size: af.size, design: af.design,
                                    linkColor: model.citeColor ?? model.accent, spacing: model.lineSpacing, circles: model.citeDots, index: index, family: af.family,
                                    messageID: message.id, highlights: model.highlights(on: message.id),
                                    onHighlight: { model.showComment($0) },
                                    onMarks: model.citeDots ? { marks = $0 } : nil,
                                    anchors: model.passages(in: message.id), onAnchors: { passages = $0 }) { url in
                    if !handle(url) { NSWorkspace.shared.open(url) }
                }
                let room = model.sidenotes.width
                // The text, and right of it the sources in the margin, each level with the line its number is on
                // (Tufte's sidenotes): in the layout, not drawn over it, so a click reaches them.
                HStack(alignment: .top, spacing: 28) {
                text
                    .frame(width: model.textWidth, alignment: .leading)
                    // Where this answer's text starts in the conversation: its comments' cards line up with it.
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("transcript")).minY } action: { model.textTops[message.id] = $0 }
                    if room > 0 {
                        // Its citations or its comments, one or the other (Margin.swift).
                        ZStack(alignment: .topLeading) {
                            if model.margin == .comments {
                                MarginComments(messageID: message.id, lines: passages)
                                    .transition(.offset(x: 46).combined(with: .opacity))
                            } else {
                                Sidenotes(notes: Sidenote.of(model.rendered(message), sources: message.run?.sources ?? []),
                                          lines: marks, messageID: message.id, open: { if !handle($0) { NSWorkspace.shared.open($0) } })
                                    .transition(.offset(x: 46).combined(with: .opacity))
                            }
                        }
                        .frame(width: room, alignment: .topLeading)
                    }
                }
                AnswerFoot(message: message).frame(width: model.textWidth, alignment: .leading).opacity(chrome ? 1 : 0)   // under the text, not the margin
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onHover { h in withAnimation(Motion.easeOut(h ? 0.12 : 0.3)) { hover = h } }
        }
    }

    /// Hoopoe's own links (citations, notes); false for any other, which the system opens.
    private func handle(_ url: URL) -> Bool {
        guard url.scheme == "hoopoe" else { return false }
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host == "cite" {
            model.showMargin(.cites)
            model.citePreview = model.citation(url, in: message.id)
        } else if url.host == "note", let title = parts.first {
            model.openNote(title)
        }
        return true
    }

    /// Markdown with Hoopoe's citation forms made clickable: [ABCD1234] (a Zotero item, with the page
    /// named just before it) and [[Note title]] (an Obsidian note).
    /// "&q=…": the quotation for the preview to highlight (at most 600 characters).
    static func quoteParam(_ q: String?) -> String {
        guard let q, !q.isEmpty else { return "" }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return "&q=" + (String(q.prefix(600)).addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }

    /// The page a citation's link opens: the PDF's page. "(Della Rocca 2008, PDF p. 118, printed p. 103)" opens 118;
    /// the last number (the printed page) opened PDF page 103, printed 88. Without "PDF", the first page not
    /// marked "printed" (the index's pages are the PDF's).
    static func citedPage(_ cite: String, last: Bool = false) -> String {
        let ns = cite as NSString, all = NSRange(location: 0, length: ns.length)
        if let rx = try? NSRegularExpression(pattern: #"PDF\s+pp?\.\s*(\d+)"#, options: .caseInsensitive),
           let m = rx.firstMatch(in: cite, range: all) { return ns.substring(with: m.range(at: 1)) }
        guard let rx = try? NSRegularExpression(pattern: #"(printed\s+|print\s+)?\bpp?\.\s*(\d+)"#, options: .caseInsensitive) else { return "" }
        let ms = rx.matches(in: cite, range: all)
        let pdf = ms.filter { $0.range(at: 1).location == NSNotFound }
        if let m = last ? pdf.last : pdf.first { return ns.substring(with: m.range(at: 2)) }
        return ms.last.map { ns.substring(with: $0.range(at: 2)) } ?? ""
    }

    /// A citation's words without its pages: "Bijker 1995, pp. 301–302" → "Bijker 1995". Pages are only the link's
    /// (0.44.45: shown page numbers confused; the link opens the page).
    static func unpaged(_ cite: String) -> String {
        cite.replacingOccurrences(of: #",?\s*(?:PDF\s+|printed\s+|print\s+)?(?<![A-Za-z])pp?\.\s*[\d\-–, ]+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;"))
    }

    /// "&t=…": a dot's source, shown when the pointer rests on it.
    static func tipParam(_ t: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return "&t=" + (String(t.prefix(300)).addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }

    /// Straight quotation marks made curly (0.44.14): “ ” and ‘ ’, an apostrophe ’; not in `code`, a link's address or
    /// a [[note's name]].
    /// Opening after the start, a space or an opening bracket or dash; closing otherwise.
    static func curl(_ t: String) -> String {
        var out = "", code = false, address = false, wiki = false, prev: Character? = nil
        for ch in t {
            if ch == "`" { code.toggle() }
            if !code, prev == "]", ch == "(" { address = true }
            if address, ch == ")" { address = false }
            if !code, prev == "[", ch == "[" { wiki = true }   // a note's name, [[as it is in the vault]]
            if wiki, ch == "]" { wiki = false }
            if code || address || wiki || (ch != "\"" && ch != "'") { out.append(ch); prev = ch; continue }
            let opening = prev.map { $0.isWhitespace || "([{—–-/“‘".contains($0) } ?? true
            out.append(ch == "\"" ? (opening ? "“" : "”") : (opening ? "‘" : "’"))
            prev = out.last
        }
        return out
    }

    /// Numbers side by side name each source once: "2, 2" (two pages of one source) is "2", the first page's (0.44.74).
    static func once(_ s: String) -> String {
        let mark = #"\[\d+\]\(hoopoe://cite/[^)\s]*\)"#
        guard let runs = try? NSRegularExpression(pattern: "\(mark)(?:[\\s,;]*\(mark))+"), let one = try? NSRegularExpression(pattern: mark) else { return s }
        let ns = s as NSString
        var out = "", last = 0
        for m in runs.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let marks = one.matches(in: s, range: m.range).map { ns.substring(with: $0.range) }
            var seen = Set<Substring>()
            let kept = marks.filter { seen.insert($0.prefix { $0 != "]" }).inserted }
            guard kept.count < marks.count else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + kept.joined(separator: ",")
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    /// With `dots` (Settings → Appearance: sidenotes, 0.44.7), a Zotero citation is a number right after the words it
    /// supports, one per source in the order they first come (a source cited again keeps its number); the margin
    /// names each source (Sidenotes). "&n=": the number; "&r=0": Hoopoe saw only the source's record or abstract,
    /// not its text (`read`: the keys it read; nil: unknown, taken as read).
    static func render(_ text: String, dots: Bool = false, read: Set<String>? = nil, sources: [Source] = [], curly: Bool = false) -> AttributedString {
        var numbers: [String: Int] = [:]
        // Which key a citation means. A parenthesis can cite several sources ("Qi 2011; Jacobsen et al. 2022") with
        // their keys after it, and the keys aren't always in the same order, or the right ones: each part goes to
        // the key whose authors it names (among its keys, then among the sources the answer used), else to the key
        // in its place.
        func surnames(_ authors: String) -> [String] {
            authors.components(separatedBy: CharacterSet(charactersIn: " ,;&")).filter { $0.count >= 2 && $0 != "et" && $0 != "al." && $0 != "and" }.map { $0.lowercased() }
        }
        func names(_ part: String, _ key: String) -> Bool {
            guard let s = sources.first(where: { $0.key == key }) else { return false }
            let p = part.lowercased()
            return surnames(s.authors).contains { p.contains($0) } && (s.year.isEmpty || !p.contains(where: \.isNumber) || p.contains(s.year))
        }
        func keyFor(_ part: String, among keys: [String], at i: Int) -> String {
            keys.first { names(part, $0) } ?? sources.map(\.key).first { names(part, $0) } ?? (i < keys.count ? keys[i] : keys.first ?? "")
        }
        func mark(_ key: String, _ link: String, _ tip: String) -> String {
            let n = numbers[key] ?? { let n = numbers.count + 1; numbers[key] = n; return n }()
            let unread = read != nil && !read!.contains(key)
            return "[\(n)](\(link)\(tipParam(tip))&n=\(n)\(unread ? "&r=0" : ""))"
        }
        var s = curly ? curl(text) : text
        if let rx = try? NSRegularExpression(pattern: #"\[\[([^\]|#]+)(?:#[^\]|]+)?\]\]"#) {
            let ns = s as NSString
            var out = "", last = 0
            for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let title = ns.substring(with: m.range(at: 1))
                out += "[\(title)](hoopoe://note/\(title.urlPath))"
                last = m.range.location + m.range.length
            }
            s = out + ns.substring(from: last)
        }
        // A bare "(p. 75)" after a quotation: the source cited last before it, so it becomes that source's link too
        if let bare = try? NSRegularExpression(pattern: #"\((?:PDF\s+)?pp?\.\s*\d+(?:[\-–]\d+)?\)(?!\s*\[[A-Z0-9]{8}\])"#),
           let anyKey = try? NSRegularExpression(pattern: #"\[([A-Z0-9]{8})\]"#) {
            let ns = s as NSString
            var out = "", last = 0
            for m in bare.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                let head = ns.substring(to: m.range.location) as NSString
                guard let k = anyKey.matches(in: head as String, range: NSRange(location: 0, length: head.length)).last else { continue }
                out += ns.substring(with: NSRange(location: last, length: m.range.location + m.range.length - last)) + " [" + head.substring(with: k.range(at: 1)) + "]"
                last = m.range.location + m.range.length
            }
            s = out + ns.substring(from: last)
        }
        // "(Goffman & Lemert 2007, p. 78) [EFAFL2VK]": the citation itself becomes the link (in the citation color);
        // the item keys after it are dropped. The page, if the citation gives one, goes with the link.
        if let rx = try? NSRegularExpression(pattern: #"\(([^()\[\]]{3,200})\)((?:\s*\[[A-Z0-9]{8}\])+)"#),
           let keyRx = try? NSRegularExpression(pattern: #"[A-Z0-9]{8}"#) {
            let ns = s as NSString
            var out = "", last = 0
            for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let cite = ns.substring(with: m.range(at: 1))
                let ks = ns.substring(with: m.range(at: 2)) as NSString
                let keys = keyRx.matches(in: ks as String, range: NSRange(location: 0, length: ks.length)).map { ks.substring(with: $0.range) }
                let quote = quoteParam(QuoteMatch.before(m.range.location, in: ns))
                if dots {   // the number keeps to its claim, never a line of its own; one per source cited
                    while out.last?.isWhitespace == true { out.removeLast() }
                    let parts = cite.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    var done = Set<String>()
                    let marks = parts.enumerated().compactMap { i, part -> String? in
                        let key = keyFor(part, among: keys, at: i)
                        guard !key.isEmpty, done.insert(key).inserted else { return nil }
                        let words = unpaged(part)   // shown without its pages; with none left, the source's own name
                        let src = sources.first { $0.key == key }
                        let tip = words.isEmpty ? [src.map { surnames($0.authors).first?.capitalized ?? "" } ?? "", src?.year ?? ""].filter { !$0.isEmpty }.joined(separator: " ") : words
                        return mark(key, "hoopoe://cite/\(key)?page=\(citedPage(part))\(quote)", tip.isEmpty ? key : tip)
                    }
                    out += marks.joined(separator: ",")
                } else {
                    let key = keyFor(cite.components(separatedBy: ";").first ?? cite, among: keys, at: 0)
                    let shown = unpaged(cite)
                    out += "[(\(shown.isEmpty ? "source" : shown))](hoopoe://cite/\(key)?page=\(citedPage(cite))\(quote))"
                }
                last = m.range.location + m.range.length
            }
            s = out + ns.substring(from: last)
        }
        // A key on its own, with no bracketed citation before it. The words that name the source just before it
        // become the link: "O'Hara 2019 [KEY]", "O'Hara (2019) [KEY]", a title in quotes or italics. With nothing
        // to hang it on, a small ↗.
        if let rx = try? NSRegularExpression(pattern: #"\s*\[([A-Z0-9]{8})\](?!\()"#),
           let nameRx = try? NSRegularExpression(pattern: #"(\(?(?:\p{Lu}[\p{L}'’\-]+)(?:\s+(?:&|and)\s+\p{Lu}[\p{L}'’\-]+|\s+et al\.)?(?:['’]s)?,?\s+\(?\d{4}[a-z]?(?:,\s*pp?\.\s*[\d\-–]+)?\)?)$"#),
           let titleRx = try? NSRegularExpression(pattern: #"(\*[^*\n]{3,160}\*|"[^"\n]{3,160}"|“[^”\n]{3,160}”)$"#) {
            let ns = s as NSString
            var out = "", last = 0
            for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                var seg = ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let key = ns.substring(with: m.range(at: 1))
                let from = max(0, m.range.location - 70)
                let before = ns.substring(with: NSRange(location: from, length: m.range.location - from))
                let page = citedPage(before, last: true)   // the words just before the key: the nearest page
                let link = "hoopoe://cite/\(key)?page=\(page)\(quoteParam(QuoteMatch.before(m.range.location, in: ns)))"
                let sns = seg as NSString
                let whole = NSRange(location: 0, length: sns.length)
                if dots {   // the words naming the source stay prose; the dot follows them
                    let n = nameRx.firstMatch(in: seg, range: whole) ?? titleRx.firstMatch(in: seg, range: whole)
                    let tip = n.map { unpaged(sns.substring(with: $0.range(at: 1))) } ?? key
                    let k = n == nil ? key : keyFor(tip, among: [key], at: 0)   // the source the words name
                    while seg.last?.isWhitespace == true { seg.removeLast() }
                    out += seg + mark(k, k == key ? link : link.replacingOccurrences(of: "cite/\(key)?", with: "cite/\(k)?"), tip)
                } else if let n = nameRx.firstMatch(in: seg, range: whole) ?? titleRx.firstMatch(in: seg, range: whole) {
                    let label = sns.substring(with: n.range(at: 1))
                    seg = sns.substring(to: n.range(at: 1).location) + "[\(label)](\(link))"
                    out += seg
                } else {
                    out += seg + " [↗](\(link))"
                }
                last = m.range.location + m.range.length
            }
            s = out + ns.substring(from: last)
        }
        if dots { s = once(s) }
        // Inline Markdown only keeps line breaks; give lists and headings a plain-text form first.
        s = s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var l = String(line)
            if let r = l.range(of: #"^(\s*)[-*+] "#, options: .regularExpression) { l.replaceSubrange(r, with: l[r].replacingOccurrences(of: #"[-*+] "#, with: "• ", options: .regularExpression)) }
            if let r = l.range(of: #"^#{1,6}\s+"#, options: .regularExpression) { l = "**" + l[r.upperBound...] + "**" }
            return l
        }.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: options)) ?? AttributedString(text)
    }
}

// MARK: - the question box

struct Composer: View {
    @Environment(AppModel.self) private var model
    @Local private var slashIndex = 0
    @Local private var slashClosed = ""   // the box's text when Esc closed the / list (it stays closed for it)
    @Local private var caret = 0          // how far into the text the last change was
    @Local private var atHits: [Source] = []   // "@": the Zotero items matching what's typed in its search field
    @Local private var atIndex = 0
    @Local private var atOpen = false           // the @ list is open; the keyboard is in its search field (0.42.9)
    @Local private var atText = ""
    @Local private var atDone = ""             // the words last looked up (so "nothing matches" isn't "looking")

    /// An "@" just typed, at the start or after a space: the list opens, and the keyboard goes to its search field,
    /// where any words (spaces too: "logic of sense") look for an item.
    private func draftChanged(from old: String, to new: String) {
        slashIndex = 0
        // Where the change was: past what both have at the start, by what was put in.
        let same = zip(old, new).prefix { $0 == $1 }.count
        caret = min(new.count, same + max(0, new.count - old.count))
        // "/study " typed out: set, as if chosen from the list.
        if new.count == old.count + 1, let typed = new.dropFirst(caret - 1).first, typed.isWhitespace, let t = slashToken(in: new, before: caret - 1),
           let exact = settings.first(where: { $0.key == t.word }) { apply(exact, from: t.start, to: caret); return }
        if !new.isEmpty, model.composerFocused { model.setRibbon(false) }
        guard !atOpen, new.count == old.count + 1, new.hasSuffix("@"),
              new.dropLast().last.map({ $0.isWhitespace }) ?? true else { return }
        atText = ""; atHits = model.voiceHits("") + model.conversationHits(""); atIndex = 0; atDone = ""
        atOpen = true
    }
    private func closeScope(returns: Bool = true) {
        guard model.scopeMenuOpen else { return }
        model.scopeMenuOpen = false
        if returns { model.focusAsk += 1 }
    }
    /// Looks the words up in the library (title, author, year), a moment after typing stops. The words are handed in,
    /// and a later word cancels it (0.44.75): it used to read the field itself, sometimes a letter late, then dropped
    /// its own answer as out of date, and the list said "Looking…" for good.
    private func lookUp(_ q: String) async {
        guard q.count >= 2, let api = model.api else { atHits = model.voiceHits(q) + model.conversationHits(q); atIndex = 0; atDone = q; return }
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }
        let hits = (try? await api.get("/api/library/search?q=\(q.urlQuery)&limit=40", as: [Source].self)) ?? []
        guard !Task.isCancelled else { return }
        // Voices first (few, and called by name). Conversations come after the first works, where the arrows reach them.
        atHits = model.voiceHits(q) + Array(hits.prefix(5)) + model.conversationHits(q) + Array(hits.dropFirst(5)); atIndex = 0; atDone = q
    }
    /// The list closed: Esc leaves the "@" as typed; ⌫ in the empty search field takes it back. The keyboard returns.
    private func closeAt(removeAt: Bool, returns: Bool = true) {
        guard atOpen else { return }
        atOpen = false; atHits = []
        if removeAt, model.draft.hasSuffix("@") { model.draft.removeLast() }
        if returns { model.focusAsk += 1 }
    }
    /// The item chosen: the "@" becomes "@Author Year", sent with the question as that item's key.
    private func mention(_ s: Source) {
        if s.isVoice {      // asked by name: "@Deleuze: …" at the start of a question
            var d = model.draft
            if d.hasSuffix("@") { d.removeLast() }
            model.mentions["@" + s.title] = s.key
            model.draft = d + "@" + s.title + (d.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? ": " : " ")
            atOpen = false; atHits = []; atIndex = 0
            model.focusAsk += 1
            return
        }
        let who = s.authors.isEmpty || s.isConversation ? String(s.title.prefix(s.isConversation ? 60 : 30)) : s.authors
        var label = "@" + who + (s.year.isEmpty ? "" : " " + s.year)
        if let other = model.mentions[label], other != s.key { label += " [" + s.key.prefix(8) + "]" }   // two items, one name
        model.mentions[label] = s.key
        var d = model.draft
        if d.hasSuffix("@") { d.removeLast() }
        model.draft = d + label + " "
        atOpen = false; atHits = []; atIndex = 0
        model.focusAsk += 1
    }

    /// The box's font: the question's, as the question will look.
    private var questionFont: NSFont {
        let r = ConversationFont.resolve(model.questionFont, size: NSFont.systemFontSize + 1)
        if let n = r.family, let f = ConversationFont.nsFont(named: n, size: r.size) { return f }
        let base = NSFont.systemFont(ofSize: r.size)
        let d: NSFontDescriptor.SystemDesign = switch r.design {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
        return base.fontDescriptor.withDesign(d).flatMap { NSFont(descriptor: $0, size: r.size) } ?? base
    }

    /// Return, ↑ ↓, Tab, Esc in the box: the @ list's first, then the / list's; Return otherwise sends.
    private func key(_ k: QuestionField.Key) -> Bool {
        let items = slashItems
        switch k {
        case .submit:
            // the @ list open but the keyboard still in the box: Return adds the chosen item, never sends
            if atOpen { if atHits.indices.contains(atIndex) { mention(atHits[atIndex]) }; return true }
            if !items.isEmpty { choose(items[min(slashIndex, items.count - 1)]) } else { model.send() }
            return true
        case .up:
            if atOpen { atIndex = max(0, atIndex - 1); return true }
            guard !items.isEmpty else { return false }
            slashIndex = max(0, slashIndex - 1); return true
        case .down:
            if atOpen { atIndex = min(max(atHits.count - 1, 0), atIndex + 1); return true }
            guard !items.isEmpty else { return false }
            slashIndex = min(items.count - 1, slashIndex + 1); return true
        case .tab:
            guard !items.isEmpty else { return false }
            choose(items[min(slashIndex, items.count - 1)]); return true
        case .escape:
            guard !items.isEmpty else { return false }
            slashClosed = model.draft; return true
        }
    }

    // ---------- "/": how the question is answered ----------

    /// The "/word" that ends at `at`, at the start of the question or after a space.
    private func slashToken(in d: String, before at: Int) -> (start: Int, word: String)? {
        let word = String(d.prefix(at).reversed().prefix { !$0.isWhitespace }.reversed())
        guard word.hasPrefix("/"), at == d.count || d.dropFirst(at).first?.isWhitespace == true else { return nil }
        return (at - word.count, word.dropFirst().lowercased())
    }
    /// What "/" sets, for the whole conversation, as the icons under the question do.
    private var settings: [SlashItem] {
        let c = model.controls
        let answer = Controls.choices.flatMap { ch in
            ch.options.map { SlashItem(kind: ch.id, value: $0.id, key: $0.label.lowercased().split(separator: " ").first.map(String.init) ?? $0.id, sub: ch.title, on: c[ch.id] == $0.id) }
        }
        let voices = ([("", "Hoopoe")] + model.voices.map { ($0.id, $0.name) })
            .map { SlashItem(kind: "voice", value: $0.0, key: SlashItem.slug($0.1), sub: "Voice", on: c.voice == $0.0) }
        return answer + voices + Controls.models.map { SlashItem(kind: "model", value: $0.id, key: $0.name.lowercased(), sub: "AI model", on: c.model == $0.id) }
    }
    /// The settings and skills whose name has what follows the "/", those starting with it first. A skill is for one
    /// question, at its start: none are listed once the question has one.
    private var slashItems: [SlashItem] {
        let d = model.draft
        guard d != slashClosed, let t = slashToken(in: d, before: min(caret, d.count)) else { return [] }
        let skills = d.hasPrefix("/") && t.start > 0 ? [] : model.prompts.filter { $0.id != "skill-comments" }   // (that one answers comments, not questions)
            .map { SlashItem(kind: "skill", value: $0.id, key: $0.slug, sub: "Skill, for this question", on: false) }
        let all = settings + skills
        return all.filter { $0.key.hasPrefix(t.word) } + all.filter { !$0.key.hasPrefix(t.word) && $0.key.contains(t.word) }
    }
    private func choose(_ item: SlashItem) {
        let at = min(caret, model.draft.count)
        guard let t = slashToken(in: model.draft, before: at) else { return }
        apply(item, from: t.start, to: at)
    }
    /// The typed "/word" goes; the setting is made, or the skill put at the question's start.
    private func apply(_ item: SlashItem, from a: Int, to b: Int) {
        let d = model.draft, before = d.prefix(a)
        var after = d.dropFirst(b)
        if after.first == " ", before.isEmpty || before.last?.isWhitespace == true { after = after.dropFirst() }
        model.draft = (item.kind == "skill" ? item.label + " " : "") + before + after
        slashIndex = 0
        model.focusAsk += 1
        guard item.kind != "skill" else { return }
        if !item.on { model.setControl(item.kind, item.value) }
        model.lightOption(item.kind)
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                AttachedChips()
                HStack(alignment: .bottom, spacing: 8) {
                    QuestionField(text: $model.draft, placeholder: model.controls.voice.isEmpty ? "Ask about your sources" : "Ask \(model.voiceName(model.controls.voice)) about your sources", font: questionFont,
                                  accent: NSColor(model.accent), tokens: Array(model.mentions.keys),
                                  voices: Set(model.mentions.filter { $0.value.hasPrefix("voice:") }.keys), focusToken: model.focusAsk,
                                  onFocus: { f in model.composerFocused = f; if f { model.leaveOptions() } },
                                  place: "\(model.currentID ?? "") \(model.draftsReturned)",
                                  onTyped: { model.typedInBox = $0 },
                                  onKey: key)
                        .onChange(of: model.draft) { old, new in draftChanged(from: old, to: new) }
                        .onChange(of: atOpen || model.scopeMenuOpen || !slashItems.isEmpty, initial: true) { model.composerMenu = $1 }
                        .padding(.vertical, 4)
                    if model.busy && model.busyIn == (model.currentID ?? "") {
                        // While the answer is being written, the send button stops it.
                        Button { model.stopAnswer() } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(model.accent))
                        }
                        .buttonStyle(.plain)
                        .overlay { UsageRings() }
                        .keyHint(model.hotkeys.key("stop")?.display)
                        .help(model.hotkeys.hint("Stop", "stop") + model.usageHint)
                    } else {
                        Button { model.send() } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(canSend ? model.accent : Color.secondary.opacity(0.4)))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSend)
                        .overlay { UsageRings() }
                        .keyHint("↵")
                        .help("Send (↵)" + model.usageHint)
                    }
                }
                // In the box, while it is open: attach and dictate on the left; the groups of options right-aligned,
                // in the order chosen by dragging them.
                if model.optionsShown {
                    ComposerOptions()
                        .padding(.horizontal, -8)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .fieldBox(radius: 16)
            .shadow(color: .black.opacity(model.optionsShown ? 0.07 : 0), radius: 12, y: 4)   // lifted while open

            if model.optionsFocused {
                Text(model.optionCaption).font(.caption).foregroundStyle(.secondary)
                    .transition(.opacity)
            }
        }
        .animation(Motion.easeOut(0.18), value: model.optionsShown)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.composerFrame = $0 }
        .overlay(alignment: .top) { lists }
        .onChange(of: model.draft) { if !model.draft.isEmpty && model.composerFocused { model.composerOpen = true } }
        .animation(Motion.easeOut(0.15), value: model.optionsFocused)
    }

    /// The @ and / lists, over the conversation, just above the box: ↑↓ to move, Return or Tab to choose, Esc to close.
    /// They take no room (0.44.65: in the layout, a long list squeezed the conversation and pushed the box off the
    /// window), so nothing moves as they open and close.
    private var lists: some View {
        VStack(spacing: 0) {
            let items = slashItems, typed = atText.trimmingCharacters(in: .whitespaces)
            if atOpen {
                MentionMenu(text: $atText, index: $atIndex, hits: atHits, done: atDone == typed,
                            width: model.composerFrame.width > 0 ? min(model.composerFrame.width, model.textWidth) : model.textWidth,
                            room: model.composerFrame.minY - 60,
                            pick: { mention($0) }, close: { closeAt(removeAt: $0) }, left: { closeAt(removeAt: false, returns: false) })
                    .task(id: typed) { await lookUp(typed) }
            } else if model.scopeMenuOpen {
                ScopeMenu(width: model.composerFrame.width > 0 ? min(model.composerFrame.width, model.textWidth) : model.textWidth,
                          room: model.composerFrame.minY - 60, close: { closeScope() }, left: { closeScope(returns: false) })
            } else if !items.isEmpty {
                SlashMenu(items: items, index: min(slashIndex, items.count - 1)) { choose($0) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: 0, alignment: .bottom)
        .offset(y: -8)
    }

    private var canSend: Bool { !model.busy && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// The row of options under the question box: attach and dictate on the left; to the right, right-aligned, the groups
/// (scope, voice, depth, length, language, model by default), which ⌘-drag puts in another order. Each stop has
/// a ring while the keyboard is on it.
struct ComposerOptions: View {
    @Environment(AppModel.self) private var model
    // ⌘-drag moves a group, as with the icons in the menu bar (a plain drag would fight the menus and buttons in them).
    @Local private var dragging: String? = nil
    @Local private var dragX: CGFloat = 0
    @Local private var target: String? = nil      // the group the dragged one would go before ("" : the end)
    @Local private var frames: [String: CGRect] = [:]

    var body: some View {
        OptionsRow(spacing: 10) {
            HStack(spacing: 6) {
                IconButton("paperclip", help: model.hotkeys.hint("Attach a file", "attach")) { model.attachFiles() }.optionRing("attach").keyHint(model.hotkeys.key("attach")?.display, .topLeading, x: -8, y: -10)
                IconButton("mic", help: "Dictate") { model.dictate() }.optionRing("mic")
                    .contextMenu {
                        Button("Dictation Language and Shortcut…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
                        }
                    }
            }
            .fixedSize()
            ForEach(model.optionOrder, id: \.self) { g in
                group(g)
                    .fixedSize()
                    .padding(.horizontal, 2)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("options")) } action: { frames[g] = $0 }
                    // Where the dragged group would land: a line on this one's left (or the last one's right).
                    .overlay(alignment: .leading) { marker.offset(x: -7).opacity(target == g ? 1 : 0) }
                    .overlay(alignment: .trailing) { marker.offset(x: 7).opacity(target == "" && g == model.optionOrder.last ? 1 : 0) }
                    .overlay {
                        // While ⌘ is held, a cover takes the drag from the menus and buttons beneath.
                        if model.cmdDown || dragging == g {
                            Color.clear.contentShape(Rectangle())
                                .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
                                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("options"))
                                    .onChanged { v in
                                        if dragging == nil { NSCursor.closedHand.push() }
                                        dragging = g; dragX = v.translation.width
                                        target = landing(at: v.location.x, moving: g)
                                    }
                                    .onEnded { _ in
                                        if let t = target { model.moveOptionGroup(g, before: t.isEmpty ? nil : t) }
                                        NSCursor.pop()
                                        withAnimation(Motion.snappy(0.2)) { dragging = nil; dragX = 0; target = nil }
                                    })
                        }
                    }
                    .keyHint(g == model.optionOrder.first ? "/" : nil, .topLeading, x: -6, y: -10)      // one for them all
                    .offset(x: dragging == g ? dragX : 0)
                    .zIndex(dragging == g ? 1 : 0)
                    .shadow(color: .black.opacity(dragging == g ? 0.18 : 0), radius: 4, y: 1)
            }
        }
        .coordinateSpace(name: "options")
        .padding(.horizontal, 8)
        .foregroundStyle(.secondary)
        .help(model.cmdDown ? "Drag to move" : "")
    }

    private var marker: some View { Capsule().fill(model.accent).frame(width: 2).padding(.vertical, -2) }

    /// The group a dragged one would go before, at this x: the first other group whose middle is right of it ("" for
    /// the end); nil where it would stay put.
    private func landing(at x: CGFloat, moving g: String) -> String? {
        let others = model.optionOrder.filter { $0 != g }
        let before = others.first { (frames[$0]?.midX ?? .infinity) > x } ?? ""
        let now = model.optionOrder.firstIndex(of: g).flatMap { i in i + 1 < model.optionOrder.count ? model.optionOrder[i + 1] : "" }
        return before == now ? nil : before
    }

    @ViewBuilder private func group(_ g: String) -> some View {
        switch g {
        case "scope": ScopeButton().optionRing("scope")
        case "voice": VoiceMenu().optionRing("voice")
        case "model":
            HStack(spacing: 6) {
                ModelMenu()
                ModelInfo().optionRing("info")
            }
        default: AnswerChip(key: g).optionRing(g)
        }
    }
}

/// Attach and dictate at the left; the rest right-aligned at the right, in order. When they don't fit on one row, the
/// right-hand groups wrap onto more rows below, each right-aligned.
struct OptionsRow: Layout {
    var spacing: CGFloat = 10
    var rowSpacing: CGFloat = 6

    private func rows(_ z: [CGSize], width: CGFloat) -> [[Int]] {
        guard z.count > 1 else { return [] }
        var out: [[Int]] = [[]], used = z[0].width + spacing   // the first row also holds attach and dictate
        for i in 1..<z.count {
            let w = z[i].width + (out[out.count - 1].isEmpty ? 0 : spacing)
            if used + w > width, !out[out.count - 1].isEmpty { out.append([i]); used = z[i].width }
            else { out[out.count - 1].append(i); used += w }
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let z = subviews.map { $0.sizeThatFits(.unspecified) }
        let w = proposal.width ?? z.map(\.width).reduce(0, +) + spacing * CGFloat(max(0, z.count - 1))
        let r = rows(z, width: w)
        let hs = r.enumerated().map { k, row in (row.map { z[$0].height } + (k == 0 && !z.isEmpty ? [z[0].height] : [])).max() ?? 0 }
        return CGSize(width: w, height: hs.reduce(0, +) + rowSpacing * CGFloat(max(0, hs.count - 1)))
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let z = subviews.map { $0.sizeThatFits(.unspecified) }
        guard !z.isEmpty else { return }
        var y = b.minY
        for (k, row) in rows(z, width: b.width).enumerated() {
            let h = (row.map { z[$0].height } + (k == 0 ? [z[0].height] : [])).max() ?? 0
            if k == 0 { subviews[0].place(at: CGPoint(x: b.minX, y: y + (h - z[0].height) / 2), proposal: ProposedViewSize(z[0])) }
            var x = b.maxX
            for i in row.reversed() {
                x -= z[i].width
                subviews[i].place(at: CGPoint(x: x, y: y + (h - z[i].height) / 2), proposal: ProposedViewSize(z[i]))
                x -= spacing
            }
            y += h + rowSpacing
        }
    }
}

extension View {
    /// The accent ring around an option under the question box while the keyboard is on it.
    func optionRing(_ id: String) -> some View { modifier(OptionRing(id: id)) }
}

private struct OptionRing: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: String
    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(model.accent, lineWidth: 2)
                .padding(-3)
                .opacity(model.optionStop == id || model.optionLit == id ? 1 : 0)
                .animation(Motion.easeOut(0.3), value: model.optionLit)
                .allowsHitTesting(false)
        }
    }
}

/// Model and effort, as in Claude Desktop: the model's name at the right of the composer, a menu of models and
/// effort levels. The choice stays with the conversation and becomes the default for new ones.
struct ModelMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let c = model.controls
        let name = Controls.models.first { $0.id == c.model }?.name ?? c.model.capitalized
        let effort = c.model == "haiku" ? "" : c.effort
        Menu {
            Section("Model") {
                ForEach(Controls.models) { m in
                    Toggle(isOn: Binding(get: { c.model == m.id }, set: { if $0 { model.setControl("model", m.id) } })) {
                        Text(m.name)
                        Text(m.about)
                    }
                }
            }
            Section("Effort") {
                ForEach(Controls.efforts) { e in
                    Toggle(e.label, isOn: Binding(get: { c.effort == e.id }, set: { if $0 { model.setControl("effort", e.id) } }))
                        .disabled(c.model == "haiku" && !e.id.isEmpty)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(name).optionRing("model")
                // The effort shows when one is chosen, or while the keyboard is on it.
                if !effort.isEmpty || model.optionStop == "effort" {
                    Text(Controls.efforts.first { $0.id == effort }?.label ?? "Default effort").foregroundStyle(.tertiary)
                        .optionRing("effort")
                }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 12))
        }
        .plainMenu()
        .help("Model: \(name)" + (effort.isEmpty ? "" : " · effort: \(effort)") + (c.model == "haiku" ? " (Haiku has no effort setting)" : ""))
    }
}

/// The ⓘ beside the model menu: which model and effort to use, as a card that shows while the pointer is on it
/// (a click keeps it open until you click elsewhere).
struct ModelInfo: View {
    @Environment(AppModel.self) private var model
    @Local private var hovering = false
    @Local private var pinned = false
    @Local private var shown = false

    var body: some View {
        IconButton("info.circle", help: "Which model to use", tint: shown ? model.accent : nil) { pinned.toggle(); shown = pinned || hovering }
        .onHover { h in
            hovering = h
            if h {
                // a short pause, so passing over it doesn't flash the card
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if hovering { shown = true } }
            } else if !pinned {
                shown = false
            }
        }
        .popover(isPresented: Binding(get: { shown || model.cheatSheetShown },
                                      set: { shown = $0; if !$0 { pinned = false; model.cheatSheetShown = false } }), arrowEdge: .top) {
            ModelCheatSheet().closesOnEsc { shown = false; pinned = false; model.cheatSheetShown = false }
        }
    }
}

private struct ModelCheatSheet: View {
    private let lines: [(String, String)] = [
        ("Opus", "for most questions."),
        ("Turn effort up", "before switching models. Medium is the default."),
        ("Fable", "when Opus falls short: long research, hard synthesis, a finished piece of writing. Twice Opus's price."),
        ("Sonnet, Haiku", "for quick lookups."),
        ("Max effort", "costs the most; save it for questions that need it."),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Which model?").font(.system(size: 12, weight: .semibold))
            ForEach(lines, id: \.0) { l in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•").foregroundStyle(.secondary)
                    (Text(l.0).bold() + Text(" " + l.1))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 12))
        .padding(14)
        .frame(width: 320, alignment: .leading)
    }
}

/// The scope, as an icon: what it is shows on hover, a click opens its list. The books light up when the scope changes.
struct ScopeButton: View {
    @Environment(AppModel.self) private var model
    @Local private var lit = false

    var body: some View {
        IconButton(KindIcon.context, help: "Scope: " + model.scopeSaid, tint: lit || model.scopeMenuOpen ? model.accent : .primary) {
            if model.scopeMenuOpen { model.focusAsk += 1 }
            model.scopeMenuOpen.toggle()
        }
        .task(id: model.scopeLit) {
            guard model.scopeLit > 0 else { return }
            withAnimation(Motion.easeOut(0.12)) { lit = true }
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(Motion.easeOut(0.4)) { lit = false }
        }
    }
}

/// Who answers, as an icon: Hoopoe, or a voice, and then in the voices' color; so too while the question names one with @.
struct VoiceMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let once = model.voiceNamed(in: model.draft), v = once ?? model.controls.voice
        let said = "Voice: " + model.voiceName(v) + (once == nil ? "" : ", for this question")
        Menu {
            Picker("Voice", selection: Binding(get: { model.controls.voice }, set: { model.setControl("voice", $0) })) {
                Text("Hoopoe").tag("")
                ForEach(model.voices) { v in Text(v.name).tag(v.id) }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Edit Voices…") { model.go(.configure("voices")) }
        } label: {
            Image(systemName: KindIcon.voice).foregroundStyle(v.isEmpty ? Color.primary : Surface.voice)
                .frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .plainMenu()
        .help(said)
        .accessibilityLabel(said)
    }
}

/// Skills, referenced conversations and the files attached since the last question, above the question: × removes one. Once
/// a question has taken the files, the scope's list has them.
struct AttachedChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.env.filter { $0.type == "prompt" || $0.type == "conversation" || (["file", "note"].contains($0.type) && model.justAttached.contains($0.key)) }
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items, id: \.key) { a in
                        let l = model.label(a)
                        HStack(spacing: 5) {
                            Symbol(l.symbol).foregroundStyle(.secondary)
                            Text(l.title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220, alignment: .leading).help(l.sub.isEmpty ? l.title : l.title + "\n" + l.sub)
                            Button { model.remove(a) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).frame(width: 14, height: 14).contentShape(Rectangle()) }
                                .buttonStyle(.borderless).help("Remove from this conversation")
                        }
                        .font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .contentShape(Capsule())
                        .onTapGesture(count: 2) { openChip(a) }
                        .contextMenu { AttachmentActions(a: a) }
                        .help(l.sub.isEmpty ? l.title : l.sub)
                    }
                }
            }
        }
    }

    private func openChip(_ a: Attachment) {
        switch a.type {
        case "prompt": if let id = a.id { model.editSkill(id) }
        case "conversation": if let id = a.id { model.open(id) }
        default: break
        }
    }
}

/// Depth, Length or Language as a wordless chip showing the conversation's default. Hover (or focus it) and the other
/// choices slide out beside it; click one. ←→ change it from the keyboard. Asking for more or less in a question
/// ("elaborate", "briefly") changes that one answer and leaves this default alone.
struct AnswerChip: View {
    @Environment(AppModel.self) private var model
    let key: String
    @Local private var hover = false
    @FocusState private var focused: Bool

    var body: some View {
        let choice = Controls.choices.first { $0.id == key }!
        let current = model.controls[key]
        let open = hover || focused
        HStack(spacing: 2) {
            ForEach(choice.options) { o in
                if open || o.id == current {
                    Button { model.setControl(key, o.id) } label: {
                        AnswerGlyph(key: key, value: o.id)
                            .frame(width: 26, height: 22)
                            .foregroundStyle(o.id == current ? Color.primary : Color.secondary)
                            .background(o.id == current && open ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(choice.title): \(o.label)")
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
        }
        .padding(2)
        .background(open ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .animation(Motion.snappy(0.18), value: open)
        .onHover { hover = $0 }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1, choice) }
        .onKeyPress(.rightArrow) { step(1, choice) }
        .help("\(choice.title): \(Controls.label(key, current))")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(choice.title): \(Controls.label(key, current))")
    }

    private func step(_ d: Int, _ choice: Controls.Choice) -> KeyPress.Result {
        let ids = choice.options.map(\.id)
        guard let i = ids.firstIndex(of: model.controls[key]) else { return .ignored }
        let j = max(0, min(ids.count - 1, i + d))
        if j != i { model.setControl(key, ids[j]) }
        return .handled
    }
}

/// The pictures on the chips. Depth: one layer, two, three. Length: a line and a half, a paragraph, two paragraphs.
/// Language: "ab" and "Ab" in a plain face, and the AB monogram (TechnicalAB) for technical.
struct AnswerGlyph: View {
    let key: String
    let value: String

    var body: some View {
        switch key {
        case "depth":
            // Layers stacked upward: one for Fast, two for Standard, three for Deep.
            if value == "fast" {
                Path { p in
                    p.move(to: CGPoint(x: 1, y: 8)); p.addLine(to: CGPoint(x: 8, y: 4.5)); p.addLine(to: CGPoint(x: 15, y: 8))
                    p.addLine(to: CGPoint(x: 8, y: 11.5)); p.closeSubpath()
                }
                .stroke(style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                .frame(width: 16, height: 16)
            } else {
                Image(systemName: value == "standard" ? "square.2.layers.3d" : "square.3.layers.3d")
                    .font(.system(size: 14))
                    .frame(width: 18, height: 16)
            }
        case "length":
            let blocks: [[CGFloat]] = value == "sentence" ? [[14, 7]] : value == "paragraph" ? [[14, 14, 14, 8]] : [[14, 14, 8], [14, 14, 6]]
            VStack(alignment: .leading, spacing: 3) {
                ForEach(blocks.indices, id: \.self) { b in
                    VStack(alignment: .leading, spacing: 1.6) {
                        ForEach(blocks[b].indices, id: \.self) { l in Capsule().frame(width: blocks[b][l], height: 1.6) }
                    }
                }
            }
            .frame(width: 16, height: 16)
        default:
            // Simple and Standard: "ab" and "Ab" in a plain sans. Technical: the AB monogram with its swash.
            if value == "technical" {
                TechnicalAB().fill(style: FillStyle(eoFill: true))
                    .frame(width: 13 * TechnicalAB.aspect, height: 13)
            } else {
                Text(value == "simple" ? "ab" : "Ab").font(.system(size: 12, weight: .medium))
                    .frame(width: 20, height: 16)
            }
        }
    }
}

// MARK: - a cited page

/// A citation's source, opened where it was cited: a PDF at its page (scroll or ←→ through the whole document),
/// an EPUB at the cited passage (←→ to the passages before and after). One button: open it in Zotero.
struct CitePreviewView: View {
    @Environment(AppModel.self) private var model
    let cite: CitePreview
    @Local private var info: ItemFile? = nil
    @Local private var passagePage = 0
    @Local private var passage: String? = nil
    @Local private var locations = 0   // how many an EPUB has (0: not known)
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.map { $0.title.isEmpty ? "Untitled" : $0.title } ?? " ")
                        .font(.headline).lineLimit(2)
                    Text(info.map { [$0.authors, $0.year, pageLine].filter { !$0.isEmpty }.joined(separator: " · ") } ?? " ")
                        .font(.subheadline).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if !cite.quote.isEmpty, found == false {
                    Label("Quotation not found in this file", systemImage: "text.badge.xmark")
                        .font(.caption).foregroundStyle(.secondary)
                        .help("Not found in the PDF's text; opens at the cited page")
                }
                ZoteroButton { model.showInZotero(cite.key, page: info?.kind == "pdf" ? currentPDFPage : "\(passagePage)") }
            }
            // On the traffic lights' row, to their right: no empty band above the title.
            .padding(.leading, 78).padding(.trailing, 12)
            .padding(.top, 5)
            .padding(.bottom, 8)
            Divider()
            Group {
                if let info {
                    if info.kind == "pdf", let path = info.path {
                        PDFPreview(path: path, page: Int(cite.page) ?? 1, quote: cite.quote, current: $pdfPage, printed: $printed, found: $found)
                    } else {
                        epub(info)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        // As tall as the screen allows (a 13-inch MacBook has less than 820 points to spare).
        .frame(width: 680, height: min(820, (NSScreen.main?.visibleFrame.height ?? 900) - 40))
        .escCloses { model.citePreview = nil }
        .task {
            passagePage = Int(cite.page) ?? 0   // 0: no page cited; the quotation finds the location
            info = await model.itemInfo(cite.key, page: cite.page)
            if info?.kind != "pdf" { await loadPassage(seek: true) }
        }
    }

    @Local private var pdfPage = 0
    @Local private var printed = ""
    /// The page in view, as printed and as the PDF counts: "p. 103 · PDF p. 118"; one number when they're the same.
    private var pageLine: String {
        guard pdfPage > 0 else { return "" }
        return printed == "\(pdfPage)" ? "p. \(printed)" : (printed.isEmpty ? "" : "p. \(printed) · ") + "PDF p. \(pdfPage)"
    }
    @Local private var found: Bool? = nil   // whether the quotation was found (nil: none to find, or still looking)
    private var currentPDFPage: String { pdfPage > 0 ? "\(pdfPage)" : cite.page }

    @ViewBuilder private func epub(_ info: ItemFile) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(marked(passage ?? (info.kind == nil ? "This item has no PDF or EPUB on this Mac." : "Reading…")))
                    .font(.system(size: model.respSize))
                    .textSelection(.enabled)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            if info.kind != nil {
                Divider()
                HStack {
                    Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 28, height: 22) }
                        .buttonStyle(.borderless).disabled(passagePage <= 1).help("Before (←)")
                    Text(locations > 0 ? "Location \(passagePage) of \(locations)" : "Location \(max(passagePage, 1))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 28, height: 22) }
                        .buttonStyle(.borderless).disabled(locations > 0 && passagePage >= locations).help("After (→)")
                }
                .padding(8)
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.upArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.downArrow) { step(1); return .handled }
    }

    /// The passage with the quotation highlighted, when it is in it.
    private func marked(_ text: String) -> AttributedString {
        var a = AttributedString(text)
        guard !cite.quote.isEmpty, passage != nil else { return a }
        for r in QuoteMatch.ranges(of: cite.quote, in: text) {
            guard let sr = Range(r, in: text), let lo = AttributedString.Index(sr.lowerBound, within: a),
                  let hi = AttributedString.Index(sr.upperBound, within: a) else { continue }
            a[lo..<hi].backgroundColor = Color.yellow.opacity(0.45)
        }
        return a
    }

    private func step(_ d: Int) {
        var n = max(1, passagePage + d)
        if locations > 0 { n = min(n, locations) }
        guard n != passagePage else { return }
        passagePage = n
        Task { await loadPassage() }
    }

    /// The text at this location. `seek`: the first load, which goes to the location holding the quotation.
    private func loadPassage(seek: Bool = false) async {
        passage = nil
        let q = seek && !cite.quote.isEmpty ? "?quote=\(cite.quote.urlQuery)" : ""
        guard let api = model.api else { return }
        let d: [String: Any]
        do {
            d = (try await api.json("/api/items/\(cite.key)/passage/\(passagePage)\(q)") as? [String: Any]) ?? [:]
        } catch {
            passage = AppModel.said(error)   // the server says why: no file attached, a file it can't read…
            return
        }
        if let loc = d["loc"] as? Int { passagePage = loc }
        if let of = d["of"] as? Int { locations = of }
        passage = (d["text"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Nothing more here"
    }
}

/// "Show in Library": Zotero's red Z and an arrow out, in a pill (option D).
struct ZoteroButton: View {
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ZoteroMark().fill(Color(red: 0.8, green: 0.16, blue: 0.21)).frame(width: 14, height: 14)
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.primary.opacity(hover ? 0.14 : 0.08), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Show in Library")
        .accessibilityLabel("Show in Library")
    }
}

/// Zotero's Z (its shape from Simple Icons, CC0).
struct ZoteroMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 21.231, y: 2.462))
        p.addLine(to: CGPoint(x: 7.180, y: 20.923))
        p.addLine(to: CGPoint(x: 21.744, y: 20.923))
        p.addLine(to: CGPoint(x: 21.744, y: 24.000))
        p.addLine(to: CGPoint(x: 2.256, y: 24.000))
        p.addLine(to: CGPoint(x: 2.256, y: 21.538))
        p.addLine(to: CGPoint(x: 16.308, y: 3.076))
        p.addLine(to: CGPoint(x: 2.975, y: 3.076))
        p.addLine(to: CGPoint(x: 2.975, y: 0.000))
        p.addLine(to: CGPoint(x: 21.231, y: 0.000))
        p.addLine(to: CGPoint(x: 21.231, y: 2.462))
        p.closeSubpath()
        let k = min(rect.width, rect.height) / 24
        return p.applying(CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

// MARK: - An answer's steps

/// Under an answer, its apparatus, in one line (apparatus.html's A, 0.44.19): what it read and how ("1 source ›",
/// "7 steps ›", "16 seconds"), then Copy and Regenerate (the last answer's), then when. One size, one color, a › only
/// on what opens; the sources or the steps open under the line, one at a time.
struct AnswerFoot: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage
    @Local private var open: String? = nil   // "sources" | "steps" | "time"
    @Local private var copied = false

    private func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    var body: some View {
        let run = message.run
        let sources = run?.sources ?? [], steps = (run?.log ?? []).filter { !$0.isThought }
        let last = model.messages.last?.id == message.id
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) { row(sources, steps, last, ago: true); row(sources, steps, last, ago: false) }
            if open == "sources" {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sources) { s in
                        Button {
                            if let p = Source.inOrder(s.pages).first { model.citePreview = CitePreview(key: s.key, page: p) } else { model.showInZotero(s.key) }
                        } label: {
                            (Text(s.authors.isEmpty ? (s.title.isEmpty ? "Library item \(s.key)" : "—") : s.authors) + Text(s.year.isEmpty ? "" : " (\(s.year))") + Text(s.title.isEmpty ? "" : ". ")
                             + Text(s.title).italic())   // no page numbers shown (0.44.45): the link opens the page
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                        .help(s.pages.isEmpty ? "Show in Library" : "Open where the answer cites it")
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1.5) }
                .transition(.opacity)
            }
            if open == "steps", let run { StepList(steps: run.log).transition(.opacity) }
            if open == "time", let t = run?.timing, let d = run?.duration { TimeBreakdown(t: t, total: d).transition(.opacity) }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }

    private func row(_ sources: [Source], _ steps: [Step], _ last: Bool, ago: Bool) -> some View {
        let run = message.run
        return HStack(spacing: 4) {
            if !sources.isEmpty { opener("sources", count(sources.count, "source", "sources")) }
            if !sources.isEmpty && !steps.isEmpty { dot }
            if !steps.isEmpty { opener("steps", count(steps.count, "step", "steps")) }
            if let d = run?.duration, d >= 1 {
                dot
                let said = d < 60 ? count(Int(d.rounded()), "second", "seconds")
                    : count(Int(d) / 60, "minute", "minutes") + (Int(d) % 60 > 0 ? " " + count(Int(d) % 60, "second", "seconds") : "")
                if run?.timing?.claude != nil { opener("time", said) } else { Text(said) }
            }
            Spacer(minLength: 12)
            IconButton(copied ? "checkmark" : "hoopoe.copy", help: last ? model.hotkeys.hint("Copy the answer", "copyAnswer") : "Copy the answer") {
                copyText(message.content)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
            }
            .keyHint(last ? model.hotkeys.key("copyAnswer")?.display : nil, .top, x: 0, y: -14)
            if last && !model.busy {
                IconButton("arrow.triangle.2.circlepath", help: model.hotkeys.hint("Regenerate", "regenerate")) { model.regenerate(message.id) }
                    .keyHint(model.hotkeys.key("regenerate")?.display, .bottom, x: 0, y: 14)
            }
            if ago { TimelineView(.periodic(from: .now, by: 60)) { _ in
                Text(Self.ago(message.created))
                    .padding(.leading, 4)
                    .help(Date(timeIntervalSince1970: message.created).formatted(date: .complete, time: .shortened))
            } }
        }
        .lineLimit(1)
    }

    private var dot: some View { Text("·").foregroundStyle(.tertiary) }

    /// An item that opens: its words, and a › that turns down while it is open.
    private func opener(_ key: String, _ label: String) -> some View {
        Button { withAnimation(Motion.snappy(0.15)) { open = open == key ? nil : key } } label: {
            HStack(spacing: 3) {
                Text(label)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(open == key ? 90 : 0))
            }
            .padding(.horizontal, 5).padding(.vertical, 2)
            .contentShape(Rectangle())
            .hoverHighlight()
        }
        .buttonStyle(.plain)
        .help(open == key ? "Hide" : key == "sources" ? "The sources this answer drew on" : key == "time" ? "Where the time went" : "What Hoopoe did to answer")
    }

    static func ago(_ t: Double) -> String {
        let s = Date().timeIntervalSince1970 - t
        if s < 60 { return "just now" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: Date(timeIntervalSince1970: t), relativeTo: Date())
    }
}

/// Where an answer's time went (0.44.35), one part a line, largest first: its seconds, a bar to scale, and what it was.
struct TimeBreakdown: View {
    let t: RunInfo.Timing
    let total: Double

    private func n(_ k: Int?, _ one: String, _ many: String) -> String { k.map { "\($0) \($0 == 1 ? one : many)" } ?? "" }

    var body: some View {
        let rows: [(String, Double, String)] = [
            ("AI model", t.claude ?? 0, "thinking and writing" + (t.turns.map { ", over \($0) turn\($0 == 1 ? "" : "s")" } ?? "")),
            ("Searching", t.search ?? 0, (t.searches ?? 0) > 0 ? n(t.searches, "search", "searches") + " in your library and notebooks" : "no searches"),
            ("Reading", t.read ?? 0, (t.reads ?? 0) > 0 ? n(t.reads, "reading", "readings") + " of pages and notes" : "nothing read in full"),
            ("Starting", t.start ?? 0, "The AI model getting ready"),
            ("Preparing", t.prepare ?? 0, "Hoopoe gathering what the scope draws on and the conversation so far"),
        ].filter { $0.1 >= 0.05 || $0.0 == "AI model" }.sorted { $0.1 > $1.1 }
        let top = max(rows.map(\.1).max() ?? 1, 0.1)
        VStack(alignment: .leading, spacing: 5) {
            ForEach(rows, id: \.0) { r in
                HStack(spacing: 8) {
                    Text(r.0).frame(width: 70, alignment: .leading).foregroundStyle(Color.primary.opacity(0.8))
                    Text(r.1 < 10 ? String(format: "%.1f s", r.1) : "\(Int(r.1.rounded())) s")
                        .monospacedDigit().frame(width: 42, alignment: .trailing)
                    Capsule().fill(Color.accentColor.opacity(0.45))
                        .frame(width: max(2, 90 * r.1 / top), height: 4).frame(width: 90, alignment: .leading)
                    Text(r.2).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1.5) }
    }
}

/// The steps, one per line, with a thin line down their left side.
struct StepList: View {
    let steps: [Step]
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(steps) { s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: s.symbol).font(.caption).foregroundStyle(.tertiary).frame(width: 14)
                    Text(s.text).font(.callout).italic(s.isThought).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    if let f = s.found { Text(f).font(.caption).foregroundStyle(s.error != nil ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary)) }
                }
            }
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(.quaternary).frame(width: 1.5) }
        .padding(.leading, 4)
    }
}

/// A row of the "/" list: a setting (its option and value) or a skill.
struct SlashItem: Identifiable, Hashable {
    let kind: String         // depth, length, language, voice, model or skill
    let value: String
    let key: String          // what typing matches
    let sub: String
    let on: Bool             // set already
    var label: String { "/" + key }
    var id: String { kind + ":" + value }
    static func slug(_ s: String) -> String {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
    }
}

/// The list "@" opens above the question box (0.42.9): a search field of its own, with the keyboard, so any words
/// can be typed ("logic of sense", "deleuze 1990"); the items that match, best first, titles in full. ↑↓ choose,
/// ↵ or Tab add, Esc closes (the "@" stays), ⌫ in the empty field closes and takes the "@" back.
struct MentionMenu: View {
    @Environment(AppModel.self) private var model
    @Binding var text: String
    @Binding var index: Int
    let hits: [Source]
    let done: Bool   // looked up already: no hits means nothing matches
    let width: CGFloat   // the question box's
    let room: CGFloat    // from the window's bar to the box: the list is never taller
    let pick: (Source) -> Void
    let close: (Bool) -> Void
    let left: () -> Void     // the keyboard went elsewhere (a click in the conversation): the list closes (0.44.75)
    @FocusState private var focused: Bool

    // Every size here is worked out from the width given, never measured from what is drawn (0.44.65): the list used to
    // measure itself to size its rows, and on macOS 27 the app hung, sizing them without end.
    private var inner: CGFloat { max(200, width - 28) }          // less the list's own edge (4) and a row's (10)
    private var names: CGFloat { (inner * 0.36).rounded() }
    private var titles: CGFloat { inner - names - 12 }
    private static let titleFont = NSFont.systemFont(ofSize: 13), nameFont = NSFont.systemFont(ofSize: 12)
    private static func high(_ s: String, _ font: NSFont, _ width: CGFloat) -> CGFloat {
        ceil((s as NSString).boundingRect(with: NSSize(width: width, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                          attributes: [.font: font]).height)
    }
    private func by(_ s: Source) -> String { s.authors + (s.year.isEmpty ? "" : " " + s.year) }
    private func rowHeight(_ s: Source) -> CGFloat {
        max(16, Self.high(s.title, Self.titleFont, titles), Self.high(by(s), Self.nameFont, s.isConversation || s.isVoice ? names - 20 : names)) + 11
    }

    var body: some View {
        let typed = text.trimmingCharacters(in: .whitespaces)
        let at = min(index, max(hits.count - 1, 0))
        let rows = hits.map(rowHeight)
        VStack(alignment: .leading, spacing: 0) {
            if hits.isEmpty {
                Text(typed.count < 2 ? "A voice, title, author, year or conversation"
                     : done ? "No matches" : "Looking…")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 6)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(hits.indices, id: \.self) { i in
                                let s = hits[i]
                                Button { pick(s) } label: {
                                    HStack(alignment: .top, spacing: 12) {
                                        Text(s.title).font(.system(size: 13)).frame(width: titles, alignment: .leading)   // in full, wrapped
                                        (s.isConversation || s.isVoice ? Text(Image(systemName: s.isVoice ? KindIcon.voice : "bubble.left")) + Text(" " + by(s)) : Text(by(s))).font(.system(size: 12)).foregroundStyle(.secondary)
                                            .multilineTextAlignment(.trailing).frame(width: names, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 10).padding(.top, 5)
                                    .frame(width: inner + 20, height: rows[i], alignment: .topLeading)
                                    .background(i == at ? model.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(height: min(rows.reduce(0, +), max(100, min(400, room - 70))))
                    .onChange(of: index) { proxy.scrollTo(at) }
                }
            }
            Divider().padding(.vertical, 3)
            HStack(spacing: 6) {
                Text("@").font(.system(size: 13, weight: .semibold)).foregroundStyle(model.accent)
                TextField("Search voices, your library and conversations", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focused)
                    .onSubmit { if hits.indices.contains(at) { pick(hits[at]) } }
                    // Return and the keypad's Enter add the item before the field's own submit can be lost (0.44.43:
                    // with an item chosen with the arrows, Return did nothing)
                    .onKeyPress(keys: [.return, KeyEquivalent("\u{03}")]) { _ in
                        guard hits.indices.contains(at) else { return .ignored }
                        pick(hits[at]); return .handled
                    }
                    // Held down, the arrows repeat (as in any Mac list), not one step per press.
                    .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { p in
                        index = p.key == .upArrow ? max(0, at - 1) : min(max(hits.count - 1, 0), at + 1)
                        return .handled
                    }
                    .onKeyPress(.tab) { if hits.indices.contains(at) { pick(hits[at]) }; return .handled }
                    .onKeyPress(.escape) { close(false); return .handled }
                    .onKeyPress(keys: Keys.backspace) { _ in if text.isEmpty { close(true); return .handled }; return .ignored }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)   // as wide as the question box
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
        .onAppear { focused = true }
        .onChange(of: focused) { was, now in if was, !now { Task { try? await Task.sleep(for: .milliseconds(250)); if !focused, NSApp.isActive { left() } } } }
    }
}

/// The list "/" opens above the question box: names only, the chosen one marked; a click chooses.
struct SlashMenu: View {
    @Environment(AppModel.self) private var model
    private static let row: CGFloat = 26
    let items: [SlashItem]
    let index: Int
    let pick: (SlashItem) -> Void

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                        Button { pick(item) } label: {
                            HStack(spacing: 10) {
                                Text(item.label).font(.system(size: 13, design: .monospaced))
                                Text(item.sub).font(.system(size: 12)).foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                                if item.on { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(model.accent) }
                            }
                                .lineLimit(1)
                                .padding(.horizontal, 10).frame(height: Self.row)
                                .background(i == index ? model.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: Self.row * CGFloat(min(items.count, 8)))   // eight at a time; the arrows bring up the rest
            .onChange(of: index) { scroll.scrollTo(index) }
        }
        .padding(4)
        .frame(width: 340, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
    }
}
