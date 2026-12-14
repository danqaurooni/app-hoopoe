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

/// The foot of the left sidebar (not the window's status bar, which stays as it was): the Index, a place of its own
/// (0.37). Its icon with a dot (green: ready; orange: busy; red: a problem), or a ring of progress while a task runs;
/// "Index" over when it last finished ("Updating · 24%" alone while it runs). A click opens the Index.
struct IndexFoot: View {
    @Environment(AppModel.self) private var model
    @Local private var hover = false

    private var updating: Bool { model.jobRunning }   // any index task: update, OCR, rebuild
    private var when: String {
        guard let t = model.indexUpdatedAt else { return "" }
        let d = Date(timeIntervalSince1970: t)
        let day = Calendar.current.isDateInToday(d) ? "today" : Calendar.current.isDateInYesterday(d) ? "yesterday"
            : d.formatted(.dateTime.month(.abbreviated).day())
        return "Updated \(day), \(d.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        Button { model.go(.index) } label: {
            HStack(spacing: 9) {
                ZStack(alignment: .bottomTrailing) {
                    if updating {
                        ZStack {
                            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2)
                            Circle().trim(from: 0, to: max(0.03, (model.jobPct ?? 0) / 100))
                                .stroke(Color.orange, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(.easeOut(duration: 0.4), value: model.jobPct)
                        }
                        .frame(width: 17, height: 17)
                    } else {
                        Image(systemName: "cylinder.split.1x2").font(.system(size: 16)).frame(width: 20, height: 20)
                        Circle().fill(model.jobStopped != nil ? Color.orange : Color.green)   // orange: an update paused or stopped
                            .frame(width: 7, height: 7)
                            .overlay(Circle().stroke(Surface.pane, lineWidth: 1.5))
                            .offset(x: 2, y: 1)
                    }
                }
                .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    if updating {
                        Text("Updating · \(Int(model.jobPct ?? 0))%").font(.system(size: 12.5, weight: .semibold))
                    } else {
                        Text("Index").font(.system(size: 12.5, weight: .semibold))
                        if model.jobStopped != nil {
                            Text(model.jobStopped == "paused" ? "Update paused" : "Update stopped").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        } else if !when.isEmpty {
                            Text(when).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(model.screen == .index ? model.accent.opacity(0.3) : hover ? Color.primary.opacity(0.065) : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(model.jobRunning ? "Updating the index · click for the Index" : "The index · click for the Index")
    }
}
