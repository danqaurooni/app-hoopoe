import AppKit
import SwiftUI

/// One of the connections Hoopoe uses (GET /api/needs): Zotero, its Debug Bridge, Obsidian, Ollama, the AI model,
/// in that order; one not in use isn't sent. state: "ok" or "warn" (broken).
struct NeedItem: Decodable, Identifiable, Equatable {
    struct Fix: Decodable, Equatable { let label: String; let action: String }
    let id: String
    let name: String
    let serves: String
    let state: String
    let says: String
    let detail: String?
    let fix: Fix?
    var hover: String { [name + ": " + serves, detail].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ". ") }
}

extension AppModel {
    func loadNeeds(fresh: Bool = false) async {
        struct R: Decodable { let items: [NeedItem]; let checked: Double }
        guard let api, let r = try? await api.get("/api/needs" + (fresh ? "?fresh=true" : ""), as: R.self) else { return }
        if r.items != needs { needs = r.items }
        needsChecked = r.checked
    }

    /// The connections to show now: in a conversation whose sources leave the notebooks out, not theirs.
    var needsNow: [NeedItem] {
        guard screen == .chat, !drawsOnNotebooks else { return needs }
        return needs.filter { $0.id != "obsidian" }
    }
    private var drawsOnNotebooks: Bool {
        env.contains { a in
            a.type == "vault" || a.type == "note" || (a.type == "context" && (contexts.first { $0.id == a.id }?.notebooks ?? true))
        }
    }

    /// A fix's action: "open:<bundle id>|<app name>", "settings:<pane>", "corpus:<part>" or "signin"; then a fresh
    /// check, once the app has had a moment to start.
    func needFix(_ action: String) {
        if action.hasPrefix("open:") {
            let parts = action.dropFirst(5).split(separator: "|").map(String.init)
            let ws = NSWorkspace.shared
            if let url = ws.urlForApplication(withBundleIdentifier: parts[0]) ?? parts.dropFirst().first.map({ URL(fileURLWithPath: "/Applications/\($0).app") }),
               FileManager.default.fileExists(atPath: url.path) {
                ws.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            } else {
                notify("Couldn't find \(parts.dropFirst().first ?? parts[0]) on this Mac.", .warn)
            }
        } else if action.hasPrefix("settings:") {
            needsOpen = false
            showSettings(String(action.dropFirst(9)))
        } else if action.hasPrefix("corpus:") {
            needsOpen = false
            go(.corpus(String(action.dropFirst(7))))
        } else if action == "signin" {
            startSignIn()
        }
        Task {
            for wait in [3, 6, 12] {   // apps take a few seconds to answer
                try? await Task.sleep(for: .seconds(wait))
                await loadNeeds(fresh: true)
            }
        }
    }
}

/// The foot of the sidebar, in every space: a mark per connection, grey while it works, red when it's broken (0.44.59,
/// sidebar.html's Marks). In a conversation, only what it draws on. A click opens the list. Esc closes it.
struct StatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let needs = model.needsNow
        Button { model.needsOpen.toggle(); if model.needsOpen { Task { await model.loadNeeds(fresh: true) } } } label: {
            HStack(spacing: 13) {   // centered under the sidebar
                Spacer(minLength: 0)
                ForEach(needs) { n in NeedMark(item: n).help(n.hover + (n.state == "warn" ? " · " + n.says : "")) }
                if model.needs.isEmpty { Text("Checking…").font(.system(size: 11)).foregroundStyle(.tertiary) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 6).fill(model.needsOpen ? Color.primary.opacity(0.06) : .clear))
        .padding(.horizontal, 8).padding(.bottom, 8)
        .animation(Motion.smooth(0.2), value: needs)
        .popover(isPresented: $model.needsOpen, arrowEdge: .top) { NeedsList().environment(model) }
    }
}

/// A connection's mark: what it is to you (your library, your notebooks), not the app behind it.
struct NeedMark: View {
    let item: NeedItem
    var body: some View {
        Image(systemName: ["zotero": "building.columns", "bridge": "key", "obsidian": "book.closed", "ollama": "magnifyingglass"][item.id] ?? "asterisk")
            .font(.system(size: 13))
            .foregroundStyle(item.state == "warn" ? Color.red : Color.secondary)
            .frame(width: 18, height: 18)
    }
}

/// The list: a tick for each connection that works, nothing more; for a broken one, what you've lost and its fix. The
/// time of the last check is the refresh button's hover text. Esc closes it.
struct NeedsList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Status").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { Task { await model.loadNeeds(fresh: true) } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help(model.needsChecked.map { "Check again (last checked " + Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened) + ")" } ?? "Check again")
            }
            .frame(height: 22).padding(.bottom, 4)
            ForEach(Array(model.needsNow.enumerated()), id: \.element.id) { i, n in
                if i > 0 { Divider() }
                let warn = n.state == "warn"
                HStack(spacing: 10) {
                    NeedMark(item: n)
                    Text(warn ? n.says : n.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(warn ? Color.red : Color.primary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if !warn { Image(systemName: "checkmark").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary) }
                    if let f = n.fix, warn {
                        Button(f.label) { model.needFix(f.action) }.buttonStyle(.borderedProminent).controlSize(.small).fixedSize()
                    }
                }
                .frame(minHeight: 34)
                .help(n.hover)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: 345)
        .closesOnEsc { model.needsOpen = false }
    }
}

/// Esc closes a popover whether or not anything in it has focus: its buttons don't take focus, so Esc went to the
/// window under it. While shown, a key monitor takes Esc and calls `close`.
struct ClosesOnEsc: ViewModifier {
    let close: () -> Void
    @State private var monitor: Any?
    func body(content: Content) -> some View {
        content
            .onExitCommand(perform: close)
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                    guard e.keyCode == 53 else { return e }
                    close()
                    return nil
                }
            }
            .onDisappear { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
    }
}

extension View {
    func closesOnEsc(_ close: @escaping () -> Void) -> some View { modifier(ClosesOnEsc(close: close)) }
}
