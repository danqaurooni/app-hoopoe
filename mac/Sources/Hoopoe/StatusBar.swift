import AppKit
import SwiftUI

/// Along the bottom of the window: sync and the activity log on the left; Claude usage on the right.
struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            Button {
                if model.disconnected { model.api = nil; model.disconnected = false }
                if model.api == nil { Task { await model.start() } } else { model.showSettings("activity") }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(model.statusBad ? Color.red : model.statusBusy ? Color.orange : Color.green).frame(width: 7, height: 7)
                    Text(model.statusText).lineLimit(1).truncationMode(.middle)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(model.api == nil || model.disconnected ? "Try to connect again" : model.statusText + "\nClick for the activity log\(model.version.isEmpty ? "" : " · Hoopoe \(model.version)")")

            UsageView()
                .fixedSize()   // the usage meter keeps its size; a long status line shortens in the middle instead
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Surface.pane)
    }
}

struct UsageView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let u = model.usage, u.error == nil, let s = u.session {
            HStack(spacing: 14) {
                bar("Session", s)
                if let w = u.week { bar("Week", w) }
            }
            .opacity(u.stale != nil ? 0.55 : 1)   // a kept reading, not a fresh one (its tooltip says when)
        } else {
            Button { Task { await model.loadUsage(force: true) } } label: {
                Text("Claude usage unavailable").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help((model.usage?.error ?? "No usage reported yet.") + "\nClick to try again.")
        }
    }

    /// Each bar is its own button, so its tooltip (when it resets) shows on hover.
    private func bar(_ label: String, _ b: UsageBar) -> some View {
        Button { Task { await model.loadUsage(force: true) } } label: {
            HStack(spacing: 6) {
                Text(label).foregroundStyle(.secondary)
                ProgressView(value: b.left, total: 100)
                    .progressViewStyle(.linear)
                    .tint(b.left < 15 ? .red : b.left < 35 ? .orange : .green)
                    .frame(width: 70)
                Text("\(Int(b.left.rounded()))% left")
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(label): \(Int(b.used.rounded()))% used\n\(resets(b.resets))" + staleNote + "\nClick to refresh")
    }

    /// A reading kept from before, because the last request failed: when it was taken, and why it's not newer.
    private var staleNote: String {
        guard let u = model.usage, u.stale != nil else { return "" }
        let when = u.as_of.map { "\nAs of " + Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened) + "." } ?? ""
        return when + ((u.stale ?? "").isEmpty ? "" : " " + (u.stale ?? ""))
    }

    /// "Resets in 2 hours (today at 23:30)", "Resets in 3 days (Thu 18 Nov at 09:00)".
    private func resets(_ d: Date?) -> String {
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
