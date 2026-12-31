import AppKit
import SwiftUI

// The Corpus's pages (0.44.78: native): its card (how up to date it is, an update's progress, when it repeats) over
// Sources, Snapshots and Log.

/// What the server says of the Corpus, read again while a page shows it: every second while a task runs.
@MainActor @Observable final class CorpusState {
    private(set) var d = J(nil)
    private(set) var repeating = J(nil)
    private(set) var others: [J] = []         // updates or OCR running outside Hoopoe
    private(set) var noText: Int?             // items that gave no text
    var problem = ""
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var last = Data()

    var job: J? { let j = d["job"]; return j.isNil || !j["finished"].isNil ? nil : j }
    var stopped: J? { let u = d["unfinished"]; return u.isNil || job != nil ? nil : u }
    var index: J { d["snapshot"]["index"] }
    var history: [J] { d["history"].list }
    var busy: Bool { job != nil || d["snapshot"]["busy"].bool }
    var known: Bool { !d.isNil }
    var lastUpdate: Double? {
        ([d["job"]] + history).first { $0["kind"].str == "update" && $0["finished"].num != nil && $0["result"].str != "cancelled" }?["finished"].num
    }

    func read() async {
        guard let api = model?.api else { return }
        do {
            let data = try await api.data("/api/maintenance")
            problem = ""
            guard data != last else { return }
            last = data
            d = J(try JSONSerialization.jsonObject(with: data))
        } catch { if !(error is CancellationError), (error as? URLError)?.code != .cancelled { problem = AppModel.said(error) } }
    }
    func follow(_ m: AppModel) async {
        model = m
        await read()
        if let r = try? await m.api?.json("/api/index/repeat") { repeating = J(r) }
        var counted = false, turn = 0
        while !Task.isCancelled {
            let running = job != nil
            if running { counted = false } else if !counted, let f = try? await m.api?.json("/api/index/failed") { noText = J(f)["count"].int; counted = true }
            if busy { if turn % 5 == 0 { await readOthers() } } else if !others.isEmpty { others = [] }
            turn += 1
            try? await Task.sleep(for: .seconds(running ? 1 : d["snapshot"]["stamping"].bool ? 2.5 : 5))
            guard !Task.isCancelled else { return }
            await read()
        }
    }
    private func readOthers() async {
        guard let got = try? await model?.api?.json("/api/index/jobs") else { return }
        let mine = job != nil
        others = J(got).list.filter { j in
            let o = j["origin"].str
            return !(o == "hoopoe" || (mine && o != "terminal" && o != "scheduled"))
        }
    }

    func act(_ path: String, _ body: [String: Any] = [:]) {
        Task {
            do { try await model?.api?.call(path, body: body) } catch { model?.fail(error) }
            await read()
            await model?.refreshStatus()
        }
    }
    /// Try again the items that gave no text: for the next update only.
    var retry = UserDefaults.standard.bool(forKey: "retryOnce") { didSet { UserDefaults.standard.set(retry, forKey: "retryOnce") } }
    func update() { let r = retry; retry = false; act("/api/maintenance/update", ["retry_failed": r]) }
    func save(_ rule: [String: Any]) async -> String {
        do { if let r = try await model?.api?.call("/api/index/repeat", body: ["rule": rule]) { repeating = J(r) }; return "" } catch { return AppModel.said(error) }
    }
}

struct CorpusPage: View {
    @Environment(AppModel.self) private var model
    let part: String
    var body: some View {
        let c = model.corpusState
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CorpusCard(c: c)
                if !c.problem.isEmpty { Text(c.problem).foregroundStyle(.red) }
                ForEach(notes(c), id: \.self) { Text($0).font(.system(size: 12.5)).foregroundStyle(.secondary) }
                if !c.others.isEmpty { OtherJobs(c: c) }
                switch part {
                case "snapshots": SnapshotsPart(c: c)
                case "log": LogPart(c: c)
                default: SourcesPart(c: c)
                }
            }
            .font(.system(size: 13))
            .frame(maxWidth: 844, alignment: .leading).padding(.horizontal, 28).padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .id(part)      // each part from its top
        .task { await c.follow(model) }
    }
    private func notes(_ c: CorpusState) -> [String] {
        guard c.known else { return [] }
        let id = c.index["id"].str, copy = c.d["snapshot"]["read_copy"]["id"].str
        if id.isEmpty { return c.d["snapshot"]["stamping"].bool ? [] : ["The Corpus has no version: Update gives it one"] }
        if copy.isEmpty { return ["Hoopoe has no copy of its own yet: searches use the working copy"] }
        return copy == id ? [] : ["Searches still read the copy of \(Say.version(copy)), until the update finishes"]
    }
}

/// How the Corpus stands, and what can be done now: update, pause, continue, stop, start over; when it repeats.
private struct CorpusCard: View {
    @Environment(AppModel.self) private var model
    let c: CorpusState
    @Local private var repeating = false

    private var version: String {
        let id = c.index["id"].str
        return id.isEmpty ? (!c.known ? " " : c.d["snapshot"]["stamping"].bool ? "Giving the Corpus its version…" : "No version yet") : "Corpus of \(Say.version(id))"
    }
    private var line: String {
        if let j = c.job {
            let p = j["progress"], name = j["kind"].str == "update" ? "" : j["title"].str + " · "
            return name + (p["pct"].num.map { "\(Int($0))%" } ?? "Starting") + (p["eta"].num.map { " · about \(Say.took($0)) left" } ?? "")
        }
        if let u = c.stopped {
            let how = ["paused": "Paused", "interrupted": "Stopped when Hoopoe or the Mac shut down", "failed": "Stopped by an error"][u["state"].str] ?? "Stopped"
            return how + (u["pct"].num.map { " at \(Int($0))%" } ?? "") + (u["at"].num.map { " · \(Say.time($0))" } ?? "")
        }
        guard c.known else { return " " }
        let i = c.index, sites = model.corpusSettings["WEB_DOMAINS"].split(separator: ";").contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var out: [String] = []
        if let n = i["items"].int { out.append(Say.count(n, "item")) }
        if i["notes"].isNil { out.append("no notebooks") } else if let n = i["notes"]["notes"].int { out.append(Say.count(n, "note")) }
        if let n = i["web"]["pages"].int, n > 0 { out.append(Say.count(n, "web page")) } else { out.append(sites ? "websites at the next update" : "no websites") }
        return out.joined(separator: " · ")
    }

    var body: some View {
        let running = c.job != nil, update = c.job?["kind"].str == "update", paused = c.stopped != nil
        let pct = (c.job?["progress"]["pct"] ?? c.stopped?["pct"])?.num
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Circle().fill(!c.known ? Color.secondary : running ? model.accent : paused ? .orange : .green).frame(width: 7, height: 7)
                        Text(version).font(.system(size: 14, weight: .semibold))
                    }
                    Text(line).foregroundStyle(running || paused ? .primary : .secondary).monospacedDigit()
                        .help([c.d["snapshot"]["size"].num.map(Say.bytes), c.d["snapshot"]["ocr"]["quality"]["median"].int.map { "text quality \($0)%" }].compactMap { $0 }.joined(separator: " · "))
                }
                Spacer(minLength: 12)
                if running || paused {
                    IconButton("stop.fill", help: paused ? "Drop the stopped update" : update ? "Stop the update" : "Stop the task") {
                        if NSAlert.confirm(paused ? "Drop the stopped update?" : "Stop the running task?", "The Corpus keeps what it already did.") { c.act("/api/maintenance/cancel") }
                    }
                }
                if paused {
                    IconButton("arrow.counterclockwise", help: "Start over") {
                        if NSAlert.confirm("Start the update over?", "Items already indexed stay.") { c.update() }
                    }
                }
                if !running || update {
                    Button {
                        if running { c.act("/api/maintenance/pause") } else if paused { c.act("/api/maintenance/resume") } else { c.update() }
                    } label: {
                        Image(systemName: running ? "pause.fill" : "play.fill").font(.system(size: 13)).foregroundStyle(.white)
                            .frame(width: 34, height: 34).background(Circle().fill(model.accent)).contentShape(Circle())
                    }
                    .buttonStyle(.plain).disabled(!c.known || (!running && c.busy)).opacity(!c.known || (!running && c.busy) ? 0.45 : 1)
                    .help(running ? "Pause the update" : paused ? "Continue the update" : "Update now")
                    .accessibilityLabel(running ? "Pause the update" : paused ? "Continue the update" : "Update now")
                }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(paused ? Color.orange : model.accent).frame(width: g.size.width * min(1, max(0, (pct ?? 0) / 100)))
                }
            }
            .frame(height: 4).opacity(running || paused ? 1 : 0)
            HStack {
                Text(last).foregroundStyle(.secondary)
                Spacer()
                Button { repeating = true } label: { Label(c.repeating["rule"]["kind"].str == "never" || c.repeating.isNil ? "Repeat…" : c.repeating["text"].str.prefix(1).uppercased() + c.repeating["text"].str.dropFirst(), systemImage: "calendar") }
                    .buttonStyle(HoverStyle(height: 24)).foregroundStyle(.secondary)
                    .popover(isPresented: $repeating, arrowEdge: .bottom) { RepeatEditor(c: c).closesOnEsc { repeating = false } }
            }
            .font(.system(size: 12))
        }
        .padding(14)
        .background(Surface.field, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1)))
    }
    /// The last update, unless the version's own date says it already.
    private var last: String {
        guard c.known, c.job == nil else { return "" }
        guard let t = c.lastUpdate else { return "No update yet" }
        let v = Say.version(c.index["id"].str)
        return [0.0, 60, 120, 180].contains { Say.time(t - $0) == v } ? "" : "Last update \(Say.day(t))"
    }
}

/// When the Corpus updates by itself, set like a repeating to-do: every change is kept, and the next times shown.
private struct RepeatEditor: View {
    let c: CorpusState
    @Local private var kind = "never"
    @Local private var every = 1
    @Local private var time = Date()
    @Local private var days: [Int] = [0]
    @Local private var nth = 1              // of a month: a day's number, or first to fourth (-1: last)
    @Local private var weekday = -1         // -1: a day of the month
    @Local private var unit = "days"
    @Local private var login = false
    @Local private var problem = ""
    @Local private var ready = false
    @Local private var saver = SaveSoon()
    private static let week = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    private var rule: [String: Any] {
        var r: [String: Any] = ["kind": kind]
        if kind == "never" { return r }
        r["every"] = every; r["login"] = login
        let t = Calendar.current.dateComponents([.hour, .minute], from: time)
        if kind != "after" { r["time"] = String(format: "%02d:%02d", t.hour ?? 3, t.minute ?? 0) } else { r["unit"] = unit }
        if kind == "weekly" { r["days"] = days }
        if kind == "monthly" { r["on"] = weekday < 0 ? ["day": nth] : ["nth": [1, 2, 3, 4, -1].contains(nth) ? nth : 1, "weekday": weekday] }
        let anchor = c.repeating["rule"]["anchor"]
        if let v = anchor.v { r["anchor"] = v }
        return r
    }
    private func read() {
        let r = c.repeating["rule"]
        kind = r["kind"].str.isEmpty ? "never" : r["kind"].str
        every = r["every"].int ?? 1; login = r["login"].bool; unit = r["unit"].str.isEmpty ? "days" : r["unit"].str
        let at = (r["time"].str.isEmpty ? "03:00" : r["time"].str).split(separator: ":").compactMap { Int($0) }
        time = Calendar.current.date(bySettingHour: at.first ?? 3, minute: at.count > 1 ? at[1] : 0, second: 0, of: Date()) ?? Date()
        let d = r["days"].list.compactMap(\.int); days = d.isEmpty ? [0] : d
        let on = r["on"]
        weekday = on["weekday"].int ?? -1; nth = on["weekday"].isNil ? on["day"].int ?? 1 : on["nth"].int ?? 1
        DispatchQueue.main.async { ready = true }
    }
    private struct Now: Equatable { let kind: String, every: Int, time: Date, days: [Int], nth: Int, weekday: Int, unit: String, login: Bool }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("Repeat").fontWeight(.medium)
                Choice("Repeat", [("never", "never"), ("daily", "daily"), ("weekly", "weekly"), ("monthly", "monthly"), ("after", "after completion")], selection: kind, takesKeyboard: true) { kind = $0 }
            }
            if kind == "never" { Text("Only when you press Update").foregroundStyle(.secondary) } else {
                Flow(gap: 6) { line }
                if let next = nextTimes { Text("Next: \(next)").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Toggle("Also when I log in", isOn: $login).toggleStyle(.checkbox)
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
        }
        .font(.system(size: 13)).padding(16).frame(width: 380, alignment: .leading)
        .onAppear { read() }
        .onChange(of: Now(kind: kind, every: every, time: time, days: days, nth: nth, weekday: weekday, unit: unit, login: login)) {
            guard ready else { return }
            let r = rule
            saver.later(0.5) { problem = await c.save(r) }
        }
        .onDisappear { saver.now() }
    }
    private var nextTimes: String? {
        let n = c.repeating["next"].list.compactMap(\.num)
        guard !n.isEmpty, c.repeating["rule"]["kind"].str == kind else { return nil }
        return n.map { t in kind == "after" ? Say.time(t) : Date(timeIntervalSince1970: t).formatted(.dateTime.month(.abbreviated).day()) }.joined(separator: ", ") + (kind == "after" ? "" : ", …")
    }
    private func number(_ one: String, _ many: String) -> some View {
        HStack(spacing: 5) {
            TextField("Every", value: Binding(get: { every }, set: { every = max(1, min(999, $0)) }), format: .number).labelsHidden().frame(width: 38).multilineTextAlignment(.trailing)
            Stepper("Every", value: $every, in: 1...999).labelsHidden()
            if !one.isEmpty { Text(every == 1 ? one : many) }
        }
    }
    private var at: some View { HStack(spacing: 5) { Text("at"); DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).labelsHidden() } }

    @ViewBuilder private var line: some View {
        switch kind {
        case "daily": Text("Every"); number("day", "days"); at
        case "weekly":
            Text("Every"); number("week", "weeks"); Text("on")
            ForEach(days.indices, id: \.self) { i in
                HStack(spacing: 0) {
                    Choice("Day", Array(Self.week.enumerated()).map { ($0.offset, $0.element) }, selection: days.indices.contains(i) ? days[i] : 0) { days[i] = $0 }
                    if days.count > 1 { IconButton("minus", help: "Remove this day") { days.remove(at: i) } }
                }
            }
            if days.count < 7 { IconButton("plus", help: "Add a day") { days.append((0...6).first { !days.contains($0) } ?? 0) } }
            at
        case "monthly":
            Text("Every"); number("month", "months"); Text("on the")
            Choice("Which", weekday < 0 ? (1...31).map { ($0, Self.ordinal($0)) } + [(-1, "last")] : [(1, "first"), (2, "second"), (3, "third"), (4, "fourth"), (-1, "last")], selection: nth) { nth = $0 }
            Choice("Day", [(-1, "day")] + Array(Self.week.enumerated()).map { ($0.offset, $0.element) }, selection: weekday) { v in
                if v >= 0, ![1, 2, 3, 4, -1].contains(nth) { nth = 1 }
                weekday = v
            }
            at
        default:
            number("", "")
            Choice("Unit", ["hours", "days", "weeks", "months"].map { ($0, every == 1 ? String($0.dropLast()) : $0) }, selection: unit) { unit = $0 }
            Text("after the last update finished")
        }
    }
    private static func ordinal(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .ordinal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}

/// Updates or OCR started outside Hoopoe, which keep the Corpus busy: what they are, since when, and a way to stop them.
private struct OtherJobs: View {
    let c: CorpusState
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Also running on this Mac").foregroundStyle(.orange)
            ForEach(Array(c.others.enumerated()), id: \.offset) { _, j in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text((["orphan": "Hoopoe's update, cut off when Hoopoe restarted", "scheduled": "Hoopoe's scheduled update", "terminal": "Started in Terminal"][j["origin"].str] ?? "An update")
                             + " · for \(j["elapsed"].str)").foregroundStyle(.secondary)
                        Text(j["short"].str.isEmpty ? j["command"].str : j["short"].str).font(.system(size: 12, design: .monospaced)).lineLimit(2).textSelection(.enabled).help(j["command"].str)
                    }
                    Spacer(minLength: 0)
                    Button("Stop") { if NSAlert.confirm("Stop this process?") { c.act("/api/index/jobs/stop", ["pid": j["pid"].int ?? 0]) } }.rowButton()
                }
            }
        }
    }
}

// MARK: - Sources

private struct SourcesPart: View {
    @Environment(AppModel.self) private var model
    let c: CorpusState
    @Local private var tab = 0
    @Local private var vaults = J(nil)
    @Local private var sites = ""
    @Local private var sitesRead = false
    private var s: CorpusSettings { model.corpusSettings }

    private func readVaults() async {
        guard let d = try? await model.api?.json("/api/vaults") else { return }
        let j = J(d)
        if j["vaults"].strings != vaults["vaults"].strings || j["chosen"].strings != vaults["chosen"].strings || j["error"].str != vaults["error"].str || j["cli"].bool != vaults["cli"].bool || vaults.isNil { vaults = j }
    }
    private func choose(_ name: String, _ on: Bool) {
        let names = vaults["vaults"].strings.filter { $0 == name ? on : vaults["chosen"].strings.contains($0) }
        Task {
            do { try await model.api?.call("/api/vaults/select", body: ["names": names]) } catch { model.fail(error) }
            await readVaults(); await model.loadVaultState()
        }
    }
    private func lines(_ v: String) -> String { v.components(separatedBy: CharacterSet(charactersIn: ";\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n") }
    private func saveSites() {
        guard sitesRead, CorpusSettings.sites(sites).isEmpty else { return }
        let v = lines(sites).replacingOccurrences(of: "\n", with: "; ")
        if v != lines(s["WEB_DOMAINS"]).replacingOccurrences(of: "\n", with: "; ") { s.set("WEB_DOMAINS", v) }
    }

    var body: some View {
        VStack(spacing: 12) {
            SettingsTabs(titles: ["Library", "Notebooks", "Websites"], selection: $tab)
            if s.loaded, !s.available { Text("The Corpus isn't set up on this Mac yet").foregroundStyle(.secondary) } else {
                VStack(spacing: 0) {
                    Divider()
                    if tab == 0 { library } else if tab == 1 { notebooks } else { websites }
                }
            }
        }
        .task {
            await s.load(model)
            if !sitesRead { sites = lines(s["WEB_DOMAINS"]); sitesRead = s.loaded }
            while !Task.isCancelled { await readVaults(); try? await Task.sleep(for: .seconds(3)) }     // opening the notebook app shows at once
        }
        .onDisappear { saveSites() }
    }
    @ViewBuilder private var library: some View {
        SettingRow("PDF and EPUB folder") { FolderSetting(key: "PDF_DIR") }
        SettingRow("Read whole books", note: "Past Zotero's 200-page limit") { Toggle("Read whole books", isOn: s.flag("WHOLE_TEXT")) }
        SettingRow("Retry the items that gave no text" + (c.noText.map { $0 > 0 ? " (\($0))" : "" } ?? ""), note: "In the next update only") {
            Toggle("Retry the items that gave no text", isOn: Binding(get: { c.retry }, set: { c.retry = $0 }))
        }
        .disabled(c.busy)
    }
    @ViewBuilder private var notebooks: some View {
        let names = vaults["vaults"].strings, chosen = vaults["chosen"].strings
        let problem = vaults.isNil ? "" : !vaults["cli"].bool ? "Obsidian's command line is off. Turn it on in Obsidian: Settings → General → Command line interface."
            : !vaults["error"].str.isEmpty ? vaults["error"].str : names.isEmpty ? "Your notebook app knows no notebook" : ""
        if !problem.isEmpty { Text(problem).foregroundStyle(.secondary).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading) } else if !vaults.isNil {
            ForEach(names, id: \.self) { n in
                SettingRow(n) { Toggle(n, isOn: Binding(get: { chosen.contains(n) }, set: { choose(n, $0) })) }
            }
            SettingRow("Skip folders") {
                CheckedField(label: "Skip folders", value: s["NOTES_EXCLUDE"], width: 260, placeholder: ".obsidian, .trash, Templates", check: CorpusSettings.folders) { s.set("NOTES_EXCLUDE", $0) }
            }
        }
    }
    @ViewBuilder private var websites: some View {
        let bad = CorpusSettings.sites(sites)
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text("Sites").fontWeight(.medium); Spacer(); if !bad.isEmpty { Mistake(says: bad) } }
            TextBox(label: "Sites", text: $sites, placeholder: "iep.utm.edu\nplato.stanford.edu/entries/", mono: true, minLines: 6) { saveSites() }
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(bad.isEmpty ? .clear : Color.red.opacity(0.7)))
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Snapshots

private struct SnapshotsPart: View {
    @Environment(AppModel.self) private var model
    let c: CorpusState
    @Local private var seen: (path: String, info: J)? = nil      // a snapshot looked into

    private var files: J { c.d["files"] }
    private var folder: String { files["folder"].str }
    private func name(_ file: String) -> String {
        guard let r = file.range(of: #"\d{8}-\d{6}[^.]*"#, options: .regularExpression) else { return file }
        return "Corpus of " + Say.version(String(file[r]))
    }
    private func inspect(_ path: String) async -> J? {
        do {
            guard let api = model.api else { return nil }
            let j = J(try await api.call("/api/snapshot/inspect", body: ["path": path], timeout: 600))
            if !j["error"].str.isEmpty { model.notify(j["error"].str, .error); return nil }
            return j
        } catch { model.fail(error); return nil }
    }
    private func export() {
        Task {
            guard let dir = await choosePath(file: false, start: folder) else { return }
            c.act("/api/snapshot/export", ["path": dir])
        }
    }
    private func choose() async -> String? { await choosePath(file: true, start: folder, message: "Choose a snapshot file (.hoopoesnap)") }
    private func install(_ file: String?) {
        Task {
            var path = file
            if path == nil { path = await choose() }
            guard let path, let i = await inspect(path) else { return }
            let sn = i["snapshot"], mine = i["current"]["id"].str
            let what = "\(Say.count(sn["items"].int ?? 0, "item")), \(Say.count(sn["passages"].int ?? 0, "passage")), made on \(sn["host"].str).\n\nThis Mac: \(mine.isEmpty ? "no version yet" : "Corpus of \(Say.version(mine))"). It is kept."
            let ask = ["older": "Install an older snapshot?", "same": "Reinstall this snapshot?"][i["relation"].str] ?? "Install this snapshot?"
            guard NSAlert.confirm(ask, "Corpus of \(Say.version(sn["id"].str)): " + what) else { return }
            c.act("/api/snapshot/import", ["path": path, "force": ["older", "same"].contains(i["relation"].str)])
        }
    }
    private func look(_ file: String?) {
        Task {
            var path = file
            if path == nil { path = await choose() }
            guard let path, let i = await inspect(path) else { return }
            seen = (path, i)
        }
    }
    private func reveal(_ p: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(spacing: 0) {
                Divider()
                SettingRow("Save the Corpus to a file") { Button("Export…") { export() }.rowButton().disabled(c.busy) }
                SettingRow("Install a snapshot") { Button("Import…") { install(nil) }.rowButton().disabled(c.busy) }
                SettingRow("Look inside a snapshot") { Button("Inspect…") { look(nil) }.rowButton().disabled(c.busy) }
                if let seen { inside(seen.path, seen.info) }
                let last = files["last"]["file"].str, dir = !folder.isEmpty ? folder : (last as NSString).deletingLastPathComponent
                let there = !folder.isEmpty ? files["exists"].bool : !last.isEmpty
                SettingRow("Snapshot folder", note: dir.isEmpty ? "No snapshot yet" : there ? Say.path(dir) : "Not found: is its drive connected?") {
                    Button("Show in Finder") { reveal(dir) }.rowButton().disabled(!there)
                }
            }
            list
            let last = files["last"]
            if !last.isNil, last["result"].str != "ok" {
                Text("The last export \(last["result"].str == "cancelled" ? "was cancelled" : "didn't finish") (\(Say.time(last["finished"].num ?? 0)))" + (last["detail"].str.isEmpty ? "" : ": \(last["detail"].str)"))
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func inside(_ path: String, _ i: J) -> some View {
        let sn = i["snapshot"], rel = ["older": "older than this Mac's", "same": "the one this Mac has", "newer": "newer than this Mac's"][i["relation"].str] ?? ""
        return SettingRow("Corpus of \(Say.version(sn["id"].str))" + (rel.isEmpty ? "" : " · \(rel)"),
                          note: "Made on \(sn["host"].str) · \(Say.count(sn["items"].int ?? 0, "item")) · \(Say.count(sn["passages"].int ?? 0, "passage")) · \(Say.bytes((sn["size_kb"].num ?? 0) * 1024))", sub: true) {
            HStack(spacing: 6) {
                Button("Import…") { install(path) }.rowButton().disabled(c.busy)
                IconButton("xmark", help: "Close") { seen = nil }
            }
        }
    }
    @ViewBuilder private var list: some View {
        let all = files["files"].list
        let writing = c.job?["kind"].str == "export" && all.first?["partial"].bool == true ? all.first?["path"].str : nil
        if !folder.isEmpty, all.isEmpty { Text("No snapshot file in this folder").foregroundStyle(.secondary) }
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("In the folder").fontWeight(.semibold)
                VStack(spacing: 0) {
                    Divider()
                    ForEach(Array(all.enumerated()), id: \.offset) { _, f in
                        let p = f["path"].str, partial = f["partial"].bool, size = Say.bytes(f["bytes"].num ?? 0)
                        SettingRow(name(f["name"].str), note: p == writing ? "Being exported · \(size) so far" : (partial ? "Stopped before the end · " : "") + "\(size) · saved \(Say.time(f["modified"].num ?? 0))") {
                            if p != writing {
                                Menu {
                                    Button("Inspect…") { look(p) }.disabled(partial)
                                    Button("Install…") { install(p) }.disabled(partial || c.busy)
                                    Divider()
                                    Button("Show in Finder") { reveal(p) }
                                } label: { Image(systemName: "ellipsis").frame(width: 20, height: 20) }
                                .plainMenu().accessibilityLabel("More")
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Log

/// Every update and task, newest first, the one running over them; a row opens on its steps and its log.
private struct LogPart: View {
    let c: CorpusState
    @Local private var open: Set<String> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let j = c.job { Running(j: j).padding(.bottom, 16) }
            if c.known, c.history.isEmpty, c.job == nil { Text("No tasks yet").foregroundStyle(.secondary) }
            ForEach(Array(c.history.enumerated()), id: \.element["id"].str) { _, r in row(r) }
        }
    }
    private func row(_ r: J) -> some View {
        let id = r["id"].str, on = open.contains(id), result = r["result"].str
        let word = ["ok": "done", "warnings": "done, with warnings"][result] ?? result
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Motion.snappy(0.2)) { if on { open.remove(id) } else { open.insert(id) } } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(on ? 90 : 0))
                    Text(r["title"].str).fontWeight(.medium)
                    Spacer()
                    Text(Say.time(r["started"].num ?? 0) + (r["finished"].num.map { " · " + Say.took($0 - (r["started"].num ?? 0)) } ?? "")).foregroundStyle(.secondary)
                    Text(word).font(.system(size: 12)).foregroundStyle(result == "ok" ? Color.secondary : result == "failed" ? .red : .orange)
                }
                .frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if on { VStack(alignment: .leading, spacing: 10) { Steps(stages: r["stages"].list); LogText(id: id) }.padding(.leading, 20).padding(.bottom, 12).transition(.opacity) }
        }
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct Steps: View {
    let stages: [J]
    private static let marks: [String: (String, Color)] = ["done": ("checkmark", .green), "failed": ("xmark", .red), "warning": ("exclamationmark", .orange), "running": ("circle.dotted", .accentColor),
                                                           "skipped": ("minus", .secondary), "cancelled": ("minus", .secondary)]
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(stages.enumerated()), id: \.offset) { _, s in
                let m = Self.marks[s["status"].str] ?? ("clock", .secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: m.0).font(.system(size: 10, weight: .semibold)).foregroundStyle(m.1).frame(width: 14)
                    Text(s["name"].str)
                    Text(s["message"].str).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A task's log, whole, from its file; again while it runs, staying at the end.
private struct LogText: View {
    @Environment(AppModel.self) private var model
    let id: String
    var live = false
    @Local private var text: String? = nil
    var body: some View {
        ScrollView {
            Text(text.map { $0.isEmpty ? "This task left no log" : $0 } ?? " ").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(9)
        }
        .defaultScrollAnchor(live ? .bottom : .top)
        .frame(height: 240).fieldBox(radius: 7)
        .task(id: id) {
            repeat {
                if let d = try? await model.api?.data("/api/maintenance/log/\(id)"), let t = String(data: d, encoding: .utf8) {
                    let now = String(t.suffix(200_000)).trimmingCharacters(in: .newlines)      // a very long one: its end
                    if now != text { text = now }
                }
                if live { try? await Task.sleep(for: .seconds(2)) }
            } while live && !Task.isCancelled
        }
    }
}

/// The task running now: what it did so far, a sentence each, what it is doing, and its steps and log if asked.
private struct Running: View {
    let j: J
    @Local private var more = false
    var body: some View {
        let p = j["progress"]
        let said = j["stages"].list.flatMap { s in s["said"].strings.map { (s["ended"].num ?? 0, $0) } }.sorted { $0.0 < $1.0 }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(j["title"].str).fontWeight(.semibold)
                Spacer()
                Text((p["pct"].num.map { "\(Int($0))% · " } ?? "") + (p["eta"].num.map { "about \(Say.took($0)) left · " } ?? (p["late"].bool ? "taking longer than it looked · " : ""))
                     + "running \(Say.took(Date().timeIntervalSince1970 - (j["started"].num ?? 0)))").foregroundStyle(.secondary).monospacedDigit()
            }
            ForEach(Array(said.enumerated()), id: \.offset) { _, x in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Date(timeIntervalSince1970: x.0).formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary).frame(width: 62, alignment: .leading)
                    Text(x.1.hasPrefix("!") ? String(x.1.dropFirst()) : x.1).foregroundStyle(x.1.hasPrefix("!") ? .orange : .primary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !p["text"].str.isEmpty { Text(p["text"].str).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Button { withAnimation(Motion.snappy(0.2)) { more.toggle() } } label: {
                HStack(spacing: 6) { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(more ? 90 : 0)); Text("Steps and log") }
                    .foregroundStyle(.secondary).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if more { Steps(stages: j["stages"].list); LogText(id: j["id"].str, live: true) }
        }
        .padding(14)
        .background(Surface.field, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
    }
}
