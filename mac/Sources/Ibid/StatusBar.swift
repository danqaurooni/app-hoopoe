import AppKit
import SwiftUI

/// Along the bottom of the window: settings, feedback and trash; sync and the activity log; Claude usage.
struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                barButton("gearshape", "Settings") { model.selectLeft(.settings) }
                barButton("flag", "Report a problem") { model.selectLeft(.feedback); model.newInLeftTab() }
                ZStack(alignment: .topTrailing) {
                    barButton("trash", "Trash: emptied after 30 days") { model.selectLeft(.conversations); model.trashMode = true }
                    if !model.trashed.isEmpty {
                        Text("\(model.trashed.count)").font(.system(size: 8, weight: .semibold)).padding(.horizontal, 3)
                            .background(Capsule().fill(Color.secondary)).foregroundStyle(.white).offset(x: 2, y: -1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { model.selectLeft(.settings); model.showWeb("settings&tab=activity", selection: "activity") } label: {
                HStack(spacing: 6) {
                    Circle().fill(model.statusBad ? Color.red : model.statusBusy ? Color.orange : Color.green).frame(width: 7, height: 7)
                    Text(model.statusText).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Activity log\(model.version.isEmpty ? "" : " · Ibid. \(model.version)")")

            UsageView()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Surface.pane)
    }

    private func barButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 22, height: 18) }
            .buttonStyle(.borderless)
            .help(help)
    }
}

struct UsageView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { Task { await model.loadUsage(force: true) } } label: {
            if let u = model.usage, u.error == nil, let s = u.session {
                HStack(spacing: 14) {
                    bar("Session", s)
                    if let w = u.week { bar("Week", w) }
                }
            } else {
                Text("Claude usage unavailable").foregroundStyle(.secondary)
                    .help(model.usage?.error ?? "No usage reported yet.")
            }
        }
        .buttonStyle(.plain)
    }

    private func bar(_ label: String, _ b: UsageBar) -> some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(.secondary)
            ProgressView(value: b.left, total: 100)
                .progressViewStyle(.linear)
                .tint(b.left < 15 ? .red : b.left < 35 ? .orange : .green)
                .frame(width: 70)
            Text("\(Int(b.left.rounded()))% left")
        }
        .help("\(label): \(Int(b.used.rounded()))% used\(resets(b.resetsAt)) · click to refresh")
    }

    private func resets(_ iso: String?) -> String {
        guard let iso else { return "" }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let d = f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return "" }
        return " · resets " + RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date())
    }
}
