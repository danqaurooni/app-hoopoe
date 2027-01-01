import AppKit
import SwiftUI

// Configure (0.44.78: native): a section's items as cards that open in place, one at a time. A closed card is its name; open,
// its name can be edited where it stood, with everything about it under it. Changes save as they're made.

/// A card: a principle, a skill, a scope or a voice. `key` stays while it's on screen (a new voice gets its id once made).
struct ConfigCard: Identifiable, Equatable {
    let key: String
    var id: String
    var name: String
    var text = ""        // a principle's stance, a skill's instructions
    init(id: String, name: String, text: String = "") { key = id; self.id = id; self.name = name; self.text = text }
}

/// What the open card shows; each opening has its own, so the card folding away keeps what it had.
@MainActor @Observable final class CardDetail {
    let key: String
    var name: String
    var text: String
    var said = ""                     // "Edited", "Saved", why not
    var sources = ScopeSources()
    var voice = J(nil)
    var profile = ""
    var notes = ""
    var drafting = false
    var worksAsk = 0                  // bumped: the cursor in "Add a work"
    init(_ c: ConfigCard) { key = c.key; name = c.name; text = c.text }
}

@MainActor @Observable final class ConfigPage {
    var section = ""
    var cards: [ConfigCard] = []
    var open: String?                 // the open card's key
    var detail: CardDetail?
    var fresh: String?                // just made: the cursor goes in its name
    var problem = ""
    var cursor: String?               // the card the arrows are on
    var inCards = true                // ← leaves the cards for the sections
    var keyed = false                 // moved by keys: the ring shows where
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private let saver = SaveSoon()
    @ObservationIgnored private var turn = 0
    @ObservationIgnored var asked: (section: String, id: String)?
    @ObservationIgnored var heights: [String: CGFloat] = [:]          // the open bodies' heights
    @ObservationIgnored var shift: (CGFloat) -> Void = { _ in }       // scrolls with a card folding above the one opened

    private var api: API? { model?.api }
    static let skillStart = "---\nname: \ndescription: When these instructions apply\n---\n\n# Instructions\n\n- "

    // ---------- the list ----------

    func load(_ s: String) async {
        if section != s { finish(); section = s; cards = []; open = nil; detail = nil; fresh = nil; cursor = nil }
        guard let api else { return }
        do {
            let path = ["principles": "principles", "skills": "prompts", "contexts": "contexts", "voices": "voices"][s] ?? s
            let list = J(try await api.json("/api/\(path)")).list
            guard section == s else { return }
            cards = list.map { x in
                ConfigCard(id: x["id"].str, name: x["name"].isNil ? x["title"].str : x["name"].str, text: s == "principles" ? x["text"].str : x["body"].str)
            }
            problem = ""
        } catch { problem = AppModel.said(error) }
        if let a = asked, a.section == s { asked = nil; await go(to: a.id) }
    }
    /// A card asked for from elsewhere ("new": a new one).
    func ask(_ s: String, _ id: String) {
        asked = (s, id)
        if section == s, model?.screen == .configure(s) { Task { await load(s) } }
    }
    private func go(to id: String) async {
        if id == "new" { await new() } else if let c = cards.first(where: { $0.id == id }) { await show(c.key) }
    }
    /// After ⌘Z: the list as it is again, the open card open.
    func undone() async {
        saver.drop()
        let id = cards.first { $0.key == open }?.id
        let s = section
        open = nil; detail = nil
        await load(s)
        if let id, let c = cards.first(where: { $0.id == id }) { await show(c.key) }
    }

    // ---------- opening and closing ----------

    func show(_ key: String) async {
        guard open != key, let c = cards.first(where: { $0.key == key }) else { return }
        turn += 1
        let mine = turn
        saver.now()
        let d = CardDetail(c)
        if let api, section == "contexts" {
            do { d.sources = ScopeSources(J(try await api.json("/api/contexts/\(c.id)"))["sources"]) } catch { model?.fail(error); return }
        } else if let api, section == "voices", c.id != "new" {
            do { take(J(try await api.json("/api/voices/\(c.id)")), d) } catch { model?.fail(error); return }
        }
        guard mine == turn else { return }
        let was = open, gone = was.flatMap(leftover)
        let above = was.flatMap { w in cards.firstIndex { $0.key == w } }, here = cards.firstIndex { $0.key == key }
        withAnimation(Motion.snappy(0.26)) {
            if let above, let here, above < here { shift((heights[was!] ?? 0) + (gone == nil ? 0 : 52)) }
            open = key; detail = d; cursor = key; inCards = true; keyed = false
            if let gone { cards.removeAll { $0.key == gone } }
        }
    }
    /// Folds the open card; what was being typed is saved first. False when none is open.
    @discardableResult func close() -> Bool {
        guard let was = open else { return false }
        turn += 1
        saver.now()
        let gone = leftover(was)
        withAnimation(Motion.snappy(0.24)) {
            open = nil; detail = nil; fresh = nil
            if let gone { cards.removeAll { $0.key == gone } }
        }
        return true
    }
    /// Leaving the page: the same, at once.
    func finish() { saver.now(); if let o = open, let g = leftover(o) { cards.removeAll { $0.key == g } }; open = nil; detail = nil; fresh = nil }
    /// A principle without a stance, or a voice without an author, isn't kept.
    private func leftover(_ key: String) -> String? {
        guard let c = cards.first(where: { $0.key == key }) else { return nil }
        let blank = c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return (section == "principles" && blank) || c.id == "new" ? key : nil
    }
    private func remove(_ key: String) {
        saver.drop()
        if cursor == key, let i = cards.firstIndex(where: { $0.key == key }) {      // to the next card, or the one before
            cursor = cards.indices.contains(i + 1) ? cards[i + 1].key : i > 0 ? cards[i - 1].key : nil
        }
        withAnimation(Motion.snappy(0.26)) { if open == key { open = nil; detail = nil }; cards.removeAll { $0.key == key } }
    }

    // ---------- a new one, others imported ----------

    func new() async {
        guard let api else { return }
        var c: ConfigCard
        do {
            switch section {
            case "principles": c = ConfigCard(id: String(UUID().uuidString.lowercased().prefix(8)), name: "")
            case "skills":
                let r = J(try await api.call("/api/prompts", body: ["name": "New skill", "body": Self.skillStart]))
                c = ConfigCard(id: r["id"].str, name: r["name"].str, text: r["body"].str); changed()
            case "contexts":
                let r = J(try await api.call("/api/contexts", body: ["title": "New scope", "sources": ScopeSources().dict] as [String: Any]))
                c = ConfigCard(id: r["id"].str, name: r["title"].str); changed()
            default:
                if let n = cards.first(where: { $0.id == "new" }) { await show(n.key); return }
                c = ConfigCard(id: "new", name: "")
            }
        } catch { model?.fail(error); return }
        withAnimation(Motion.snappy(0.26)) { cards.append(c) }
        fresh = c.key
        await show(c.key)
    }

    // ---------- saving ----------

    private func changed() { Task { await model?.pageChanged() } }
    private func update(_ d: CardDetail) {
        guard let i = cards.firstIndex(where: { $0.key == d.key }) else { return }
        cards[i].name = d.name; cards[i].text = d.text
    }

    func typed(_ d: CardDetail) {
        update(d)
        guard let c = cards.first(where: { $0.key == d.key }), c.id != "new" else { return }
        d.said = "Edited"
        switch section {
        case "principles": saver.later(0.6) { await self.savePrinciples(d) }
        case "skills": saver.later(0.7) { await self.save(d, "/api/prompts/\(c.id)", "PUT", ["name": d.name.trimmingCharacters(in: .whitespaces), "body": d.text], one: "A skill") }
        case "contexts": saver.later(0.5) { await self.save(d, "/api/contexts/\(c.id)", "PUT", ["title": d.name.trimmingCharacters(in: .whitespaces), "sources": d.sources.dict], one: "A scope") }
        default: saver.later(0.9) { await self.save(d, "/api/voices/\(c.id)", "PATCH", ["name": d.name.trimmingCharacters(in: .whitespaces), "profile": d.profile, "notes": d.notes], one: "A voice") }
        }
    }
    func left() { saver.now() }      // a field was left: no need to wait

    private func save(_ d: CardDetail, _ path: String, _ method: String, _ body: [String: Any], one: String) async {
        guard let api else { return }
        guard !d.name.trimmingCharacters(in: .whitespaces).isEmpty else { d.said = "\(one) needs a name"; return }
        do { try await api.call(path, method: method, body: body); d.said = "Saved"; changed() }
        catch {
            d.said = "Not saved: \(AppModel.said(error))"
            if detail !== d { model?.notify("“\(d.name)” wasn't saved", .error) }
        }
    }
    private func savePrinciples(_ d: CardDetail?) async {
        guard let api else { return }
        let kept = cards.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        do {
            _ = try await api.data("/api/principles", method: "PUT", body: kept.map { ["id": $0.id, "name": $0.name, "text": $0.text] })
            if let d { d.said = d.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Kept once it has a stance" : "Saved" }
            changed()
        } catch { if let d { d.said = "Not saved: \(AppModel.said(error))" } else { model?.fail(error) } }
    }
    func reranked() { Task { await savePrinciples(nil) } }

    func delete(_ d: CardDetail) {
        guard let api, let model, let c = cards.first(where: { $0.key == d.key }) else { return }
        saver.drop()
        if section == "contexts" { model.deleteContext(c.id) { self.remove(c.key) }; return }
        if c.id == "new" { remove(c.key); return }
        let before = model.undoState.undo, name = c.name.isEmpty ? "The principle" : "“\(c.name)”"
        let blank = c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Task {
            do {
                if section == "principles" { remove(c.key); await savePrinciples(nil); if blank { return } }
                else { try await api.call(section == "skills" ? "/api/prompts/\(c.id)" : "/api/voices/\(c.id)", method: "DELETE"); remove(c.key) }
                await model.pageChanged()
                await model.said("\(name) deleted", before: before)
            } catch { model.fail(error) }
        }
    }

    // ---------- voices ----------

    private func take(_ v: J, _ d: CardDetail) { d.voice = v; d.profile = v["profile"].str; d.notes = v["notes"].str }

    /// A voice's authors or works changed; a new voice is made with its first author.
    func patch(_ d: CardDetail, _ fields: [String: Any]) {
        guard let api, let i = cards.firstIndex(where: { $0.key == d.key }) else { return }
        saver.now()
        let id = cards[i].id
        Task {
            do {
                if id == "new" {
                    let author = (fields["authors"] as? [String])?.first ?? ""
                    let name = d.name.trimmingCharacters(in: .whitespaces)
                    d.said = "Finding works…"
                    let v = J(try await api.call("/api/voices", body: ["name": name.isEmpty ? String(author.split(separator: ",").first ?? "") : name, "authors": [author]] as [String: Any]))
                    if let i = cards.firstIndex(where: { $0.key == d.key }) { cards[i].id = v["id"].str; cards[i].name = v["name"].str }
                    d.name = v["name"].str
                    withAnimation(Motion.snappy(0.26)) { take(v, d); d.said = "" }
                } else {
                    d.voice = J(try await api.call("/api/voices/\(id)", method: "PATCH", body: fields))
                }
                changed()
            } catch { d.said = AppModel.said(error) }
        }
    }
    func work(_ d: CardDetail, _ key: String, _ on: Bool) {
        var inc = Set(d.voice["include"].strings), exc = Set(d.voice["exclude"].strings)
        if on { exc.remove(key); if !d.voice["works"].list.contains(where: { $0["key"].str == key }) { inc.insert(key) } }
        else { inc.remove(key); exc.insert(key) }
        patch(d, ["include": inc.sorted(), "exclude": exc.sorted()])
    }
    /// The profile written from the works' texts: a few minutes.
    func draft(_ d: CardDetail) {
        guard let api, let c = cards.first(where: { $0.key == d.key }), !d.drafting else { return }
        guard d.profile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || NSAlert.confirm("Replace the profile with a new draft?") else { return }
        d.drafting = true
        Task {
            do {
                let r = J(try await api.call("/api/voices/\(c.id)/draft", body: [String: String](), timeout: 3600))
                d.profile = r["profile"].str
                await save(d, "/api/voices/\(c.id)", "PATCH", ["profile": d.profile], one: "A voice")
                Sounds.shared.play(.answer)
                if r["exhausted"].bool { model?.notify("Draft saved; some works are still unread", .warn) }
            } catch { model?.fail(error); Sounds.shared.play(.needs) }
            d.drafting = false
        }
    }
}

// MARK: - the page

struct ConfigureDetail: View {
    @Environment(AppModel.self) private var model
    let tab: String
    @Local private var place = ScrollPosition()
    @Local private var y: CGFloat = 0
    @Local private var room: CGFloat = 600
    @Local private var dropping = false
    // a principle being dragged: its key, how far, and where it was
    @Local private var held: String? = nil
    @Local private var pull: CGFloat = 0
    @Local private var from = 0
    private static let step: CGFloat = 52       // a closed card and the gap under it
    private static let one = ["principles": "principle", "skills": "skill", "contexts": "scope", "voices": "voice"]

    private var page: ConfigPage { model.config }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 8) {
                    if !page.problem.isEmpty { Text(page.problem).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading) }
                    ForEach(Array(page.cards.enumerated()), id: \.element.key) { i, c in
                        CardView(page: page, card: c, rank: tab == "principles" ? i + 1 : nil, drag: grip(c.key))
                            .offset(y: held == c.key ? pull - CGFloat(i - from) * Self.step : 0)
                            .zIndex(held == c.key ? 1 : 0)
                            .shadow(color: .black.opacity(held == c.key ? 0.2 : 0), radius: 12, y: 6)
                            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                            .id(c.key)
                    }
                    HStack(spacing: 8) {
                        Button { Task { await page.new() } } label: {
                            HStack(spacing: 9) { Image(systemName: "plus"); Text("New \(Self.one[tab] ?? "")"); Spacer(minLength: 0) }
                                .foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 40).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
                        .overlay { if ringed(ConfigPage.newRow) { RoundedRectangle(cornerRadius: 10).strokeBorder(model.accent, lineWidth: 2) } }
                        .keyHint(model.hotkeys.key("newConversation")?.display, .trailing, x: -10, y: 0)
                        .id(ConfigPage.newRow)
                        if tab == "skills" {
                            Button("Import…") { model.importSkills() }.rowButton().help("Import .md files, or drop them here")
                        }
                    }
                }
                .font(.system(size: 14))
                .frame(maxWidth: 844).padding(.horizontal, 28).padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
            .scrollPosition($place)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, v in y = v }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            .onChange(of: page.cursor) { if page.keyed, page.open == nil, let k = page.cursor { withAnimation(Motion.easeOut(0.12)) { proxy.scrollTo(k) } } }
            .onChange(of: page.open) {
                guard let k = page.open else { return }
                Task {      // once open: all of it in view, if it fits
                    try? await Task.sleep(for: .seconds(Motion.t(0.3)))
                    guard page.open == k, (page.heights[k] ?? 0) + 60 < room else { return }
                    withAnimation(Motion.easeOut(0.15)) { proxy.scrollTo(k) }
                }
            }
        }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 12).strokeBorder(model.accent, lineWidth: 2).padding(8).allowsHitTesting(false) } }
        .dropDestination(for: URL.self) { urls, _ in
            guard tab == "skills" else { return false }
            model.importSkills(urls); return true
        } isTargeted: { dropping = $0 && tab == "skills" }
        .task(id: tab) {
            page.model = model
            page.shift = { d in place.scrollTo(y: max(0, y - d)) }
            await page.load(tab)
        }
        .onDisappear { if page.section == tab { page.finish(); page.cursor = nil; page.inCards = true; page.keyed = false } }     // another section, already in its place, stays as it is
    }

    private func ringed(_ key: String) -> Bool { page.keyed && page.inCards && page.open == nil && page.cursor == key }

    /// Principles are dragged by their grip into another order, the others moving aside.
    private func grip(_ key: String) -> AnyGesture<Void>? {
        guard tab == "principles" else { return nil }
        return AnyGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { g in
                if held != key {
                    guard let i = page.cards.firstIndex(where: { $0.key == key }) else { return }
                    page.close(); held = key; from = i
                }
                pull = g.translation.height
                guard let now = page.cards.firstIndex(where: { $0.key == key }) else { return }
                let to = max(0, min(page.cards.count - 1, from + Int((pull / Self.step).rounded())))
                if to != now { withAnimation(Motion.snappy(0.16)) { page.cards.move(fromOffsets: IndexSet(integer: now), toOffset: to > now ? to + 1 : to) } }
            }
            .onEnded { _ in
                let now = page.cards.firstIndex { $0.key == key } ?? from, moved = now != from
                withAnimation(Motion.easeOut(0.14)) { held = nil; pull = 0; from = 0 }
                if moved { page.reranked() }
            }
            .map { _ in () })
    }
}

private struct CardView: View {
    @Environment(AppModel.self) private var model
    let page: ConfigPage
    let card: ConfigCard
    let rank: Int?
    let drag: AnyGesture<Void>?
    @Local private var over = false
    @FocusState private var naming: Bool

    var body: some View {
        let open = page.open == card.key, ring = !open && page.keyed && page.inCards && page.cursor == card.key
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                if let rank, let drag {
                    Image(systemName: "line.3.horizontal").font(.system(size: 11)).foregroundStyle(.tertiary).opacity(over ? 1 : 0)
                        .frame(width: 14, height: 30).contentShape(Rectangle()).gesture(drag).help("Drag to change its rank")
                    Text("\(rank)").foregroundStyle(.secondary).monospacedDigit()
                }
                if open, let d = page.detail {
                    TextField("Name", text: Binding(get: { d.name }, set: { d.name = $0; page.typed(d) }), prompt: Text("Name"))
                        .textFieldStyle(.plain).labelsHidden().focused($naming).onSubmit { page.left() }
                        .onAppear { if page.fresh == card.key { page.fresh = nil; naming = true } }
                } else {
                    Text(card.name.isEmpty ? "Untitled" : card.name).foregroundStyle(card.name.isEmpty ? .secondary : .primary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button { if open { page.close() } else { Task { await page.show(card.key) } } } label: {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 22, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(open ? "Close" : "Open").accessibilityLabel(open ? "Close" : "Open")
            }
            .fontWeight(.medium)
            .padding(.leading, rank == nil ? 14 : 8).padding(.trailing, 8).frame(height: 44)
            .contentShape(Rectangle())
            .onTapGesture { if !open { Task { await page.show(card.key) } } }
            if open, let d = page.detail {
                CardBody(page: page, detail: d, made: card.id != "new")
                    .padding(.horizontal, 14).padding(.bottom, 10)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { page.heights[card.key] = $0 }
                    .transition(.opacity)
            }
        }
        .background(Surface.field)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ring ? model.accent : open ? model.accent.opacity(0.7) : Color.primary.opacity(0.1), lineWidth: ring ? 2 : 1))
        .shadow(color: .black.opacity(open ? 0.08 : 0.03), radius: open ? 10 : 1, y: open ? 4 : 1)
        .opacity(page.open == nil || open || over ? 1 : 0.5)
        .onHover { over = $0 }
    }
}

/// The open card's fields, each named at its left.
private struct CardBody: View {
    @Environment(AppModel.self) private var model
    let page: ConfigPage
    @Bindable var detail: CardDetail
    let made: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch page.section {
            case "principles":
                field("Stance") { TextBox(label: "Stance", text: typed(\.text), placeholder: "What every answer should do", takesKeyboard: !detail.name.isEmpty) { page.left() } }
            case "skills":
                field("Instructions") { TextBox(label: "Instructions", text: typed(\.text), mono: true, minLines: 6) { page.left() } }
            case "contexts": scope
            default: voice
            }
            HStack {
                Text(detail.said).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                IconButton("trash", help: "Delete") { page.delete(detail) }
            }
        }
        .fontWeight(.regular)
    }

    private func typed(_ k: ReferenceWritableKeyPath<CardDetail, String>) -> Binding<String> {
        Binding(get: { detail[keyPath: k] }, set: { detail[keyPath: k] = $0; page.typed(detail) })
    }
    private func field<V: View>(_ label: String, @ViewBuilder _ content: () -> V) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).font(.system(size: 12.5)).foregroundStyle(.secondary).frame(width: 88, alignment: .leading).padding(.top, 7)
            VStack(alignment: .leading, spacing: 7) { content() }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // ---------- a scope: its sources, and the conversations that use it ----------
    @ViewBuilder private var scope: some View {
        field("Sources") { SourcesEditor(sources: Binding(get: { detail.sources }, set: { detail.sources = $0; page.typed(detail) })) }
        let id = page.cards.first { $0.key == detail.key }?.id ?? ""
        let using = model.conversations.filter { c in !c.isDeleted && c.context.contains { $0.type == "context" && $0.id == id } }
        if !using.isEmpty {
            field("Conversations") {
                VStack(spacing: 0) {
                    ForEach(using) { c in
                        Button { model.open(c.id) } label: {
                            HStack { Text(c.title).lineLimit(1); Spacer(minLength: 12); Text(AppModel.when(c.time)).foregroundStyle(.secondary) }
                                .font(.system(size: 13)).padding(.vertical, 5).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    // ---------- a voice: its authors, their works, how it speaks ----------
    @ViewBuilder private var voice: some View {
        let v = detail.voice, authors = v["authors"].strings
        field("Authors") {
            TokenField(label: "Authors", placeholder: "Add an author", tokens: authors.map { Token(text: $0) },
                       search: creators, pick: { r, _ in page.patch(detail, ["authors": authors + [r.id]]) },
                       drop: { i in page.patch(detail, ["authors": authors.enumerated().filter { $0.offset != i }.map(\.element)]) },
                       free: { page.patch(detail, ["authors": authors + [$0]]) }, icon: "person")
        }
        if made {
            field("Works") {
                works
                TokenField(label: "Add a work", placeholder: "Add a work", tokens: [], search: library, pick: { r, _ in page.work(detail, r.id, true) },
                           focusAsk: detail.worksAsk)
            }
            field("Profile") {
                TextBox(label: "Profile", text: typed(\.profile), minLines: 4) { page.left() }
                HStack(spacing: 8) {
                    Button("Draft from the Texts") { page.draft(detail) }.rowButton().disabled(detail.drafting).help("Uses your AI plan; takes a few minutes")
                    if detail.drafting { ProgressView().controlSize(.small) }
                }
            }
            field("Notes") { TextBox(label: "Notes", text: typed(\.notes), placeholder: "Yours; not given to the voice") { page.left() } }
        }
    }
    @ViewBuilder private var works: some View {
        let all = detail.voice["works"].list.map { ($0, true) } + detail.voice["excluded_works"].list.map { ($0, false) }
        if !all.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(all.enumerated()), id: \.offset) { _, w in
                        Toggle(isOn: Binding(get: { w.1 }, set: { page.work(detail, w.0["key"].str, $0) })) {
                            Text("\(w.0["authors"].str) (\(w.0["year"].str)) \(w.0["title"].str)").font(.system(size: 13))
                                .foregroundStyle(w.1 ? .primary : .secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        .toggleStyle(TickStyle())
                    }
                }
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(CGFloat(all.count) * 24 + 18, 200))
            .fieldBox(radius: 7)
        }
    }

    private func creators(_ q: String) async -> [Suggestion] {
        guard let api = model.api, let got = try? await api.json("/api/creators?q=\(q.urlQuery)") else { return [] }
        let have = Set(detail.voice["authors"].strings)
        return J(got).list.map { c in
            let roles = c["roles"].strings, n = c["count"].int ?? 0
            return Suggestion(id: c["name"].str, title: c["name"].str, sub: roles.contains("author") ? "" : roles.joined(separator: ", "), count: Say.count(n, "item"))
        }.filter { !have.contains($0.id) }
    }
    private func library(_ q: String) async -> [Suggestion] {
        guard let api = model.api, let got = try? await api.json("/api/library/search?q=\(q.urlQuery)&limit=12") else { return [] }
        let have = Set(detail.voice["works"].list.map { $0["key"].str })
        return J(got).list.map { s in
            Suggestion(id: s["key"].str, title: [s["authors"].str, s["year"].str].filter { !$0.isEmpty }.joined(separator: " "), sub: s["title"].str)
        }.filter { !have.contains($0.id) }
    }
}
