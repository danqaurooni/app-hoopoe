import AppKit
import SwiftUI

/// Claude usage, shown only when it matters (0.37.6): a ring around Send for the five-hour session and one for the
/// week, each appearing once it passes the share set in Settings → Appearance (75% unless changed); amber, red past
/// 95%. Their figures on hover, and any time from ⌘K → Claude usage. (The window's status bar, which showed the
/// usage always, is gone.)
struct UsageRings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let u = model.usage, from = Double(model.usageFrom)
        let s = u?.session.flatMap { $0.used >= from ? $0 : nil }, w = u?.week.flatMap { $0.used >= from ? $0 : nil }
        ZStack {
            if let s { ring(s.used, size: 34) }
            if let w { ring(w.used, size: 41) }
        }
        .opacity(u?.stale != nil ? 0.55 : 1)
        .animation(.easeOut(duration: 0.4), value: model.usage)
        .allowsHitTesting(false)
    }

    private func ring(_ used: Double, size: CGFloat) -> some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 2)
            Circle().trim(from: 0, to: min(1, used / 100))
                .stroke(used >= 95 ? Color.red : Color.orange, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

/// Claude usage in words: for the rings' tooltip and ⌘K → Claude usage.
enum UsageText {
    @MainActor static func summary(_ model: AppModel) -> String {
        guard let u = model.usage, u.error == nil, let s = u.session else {
            return "Claude usage isn't available: " + (model.usage?.error ?? "none reported yet.")
        }
        var lines = ["Session: \(Int(s.used.rounded()))% used. " + resets(s.resets)]
        if let w = u.week { lines.append("Week: \(Int(w.used.rounded()))% used. " + resets(w.resets)) }
        if u.stale != nil, let t = u.as_of {
            lines.append("As of " + Date(timeIntervalSince1970: t).formatted(date: .omitted, time: .shortened) + ". " + (u.stale ?? ""))
        }
        return lines.joined(separator: "\n")
    }

    /// "Resets in 2 hours (today at 23:30)", "Resets in 3 days (Thu 18 Nov at 09:00)".
    static func resets(_ d: Date?) -> String {
        guard let d else { return "Reset time not reported." }
        if d <= Date() { return "Resetting now." }
        let rel = RelativeDateTimeFormatter()
        rel.unitsStyle = .full
        let when: String
        if Calendar.current.isDateInToday(d) { when = "today at " + d.formatted(date: .omitted, time: .shortened) }
        else if Calendar.current.isDateInTomorrow(d) { when = "tomorrow at " + d.formatted(date: .omitted, time: .shortened) }
        else { when = d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " at " + d.formatted(date: .omitted, time: .shortened) }
        return "Resets " + rel.localizedString(for: d, relativeTo: Date()) + " (" + when + ")."
    }
}

/// The Corpus space's first line: when the index last finished updating, or "Updating · 24%" while it runs; a problem
/// (stopped, the server out of reach: click to retry) in its place. (Until 0.40, the Index at the sidebar's foot.)
struct CorpusStatus: View {
    @Environment(AppModel.self) private var model

    private var when: String {
        guard let t = model.indexUpdatedAt else { return "" }
        let d = Date(timeIntervalSince1970: t)
        let day = Calendar.current.isDateInToday(d) ? "today" : Calendar.current.isDateInYesterday(d) ? "yesterday"
            : d.formatted(.dateTime.month(.abbreviated).day())
        return "Updated \(day), \(d.formatted(date: .omitted, time: .shortened))"
    }
    private var line: String {
        if model.disconnected || model.statusBad { return model.disconnected ? "Not connected · click to retry" : model.statusText }
        if model.jobRunning { return "\(model.jobKind == "compact" ? "Compacting" : "Updating") · \(Int(model.jobPct ?? 0))%" }
        if let s = model.jobStopped { return s == "paused" ? "Update paused" : "Update stopped" }
        return when
    }

    var body: some View {
        Text(line).font(.system(size: 11.5)).lineLimit(1)
            .foregroundStyle(model.disconnected || model.statusBad ? Color.red : model.jobStopped != nil ? Color.orange : Color.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if model.disconnected || model.api == nil {   // the server is out of reach: try again
                    model.api = nil; model.disconnected = false
                    Task { await model.start() }
                }
            }
    }
}
