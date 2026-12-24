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

/// The foot of the sidebar, in every space: a mark per connection, grey while it works, red when it's broken.
/// Pointing at one names it; a click opens the list, each line with its state and its fix. Esc closes it.
struct StatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Button { model.needsOpen.toggle(); if model.needsOpen { Task { await model.loadNeeds(fresh: true) } } } label: {
            HStack(spacing: 10) {   // centered under the sidebar
                Spacer(minLength: 0)
                ForEach(model.needs) { n in
                    Glyph(item: n).help(n.hover + (n.state == "warn" ? " · " + n.says : ""))
                }
                if model.needs.isEmpty { Text("Checking…").font(.system(size: 11)).foregroundStyle(.tertiary) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 6).fill(model.needsOpen ? Color.primary.opacity(0.06) : .clear))
        .padding(.horizontal, 8).padding(.bottom, 8)
        .popover(isPresented: $model.needsOpen, arrowEdge: .top) { NeedsList().environment(model) }
    }
}

/// The mark of a connection, drawn by Hoopoe (not the apps' logos), solid: a Z (Zotero), a key (the Debug Bridge), a
/// faceted rock (Obsidian), a llama's head (Ollama), a spark (the AI model). Grey while it works, red when broken.
struct Glyph: View {
    let item: NeedItem
    var size: CGFloat = 15

    var body: some View {
        let color: Color = item.state == "warn" ? .red : Color.secondary.opacity(0.75)
        Canvas { ctx, sz in NeedMark.draw(item.id, in: &ctx, size: sz, color: color) }
            .frame(width: size, height: size)
            .frame(width: size + 4, height: size + 4)
    }
}

/// The six marks, on a 16-point grid, scaled to the canvas.
enum NeedMark {
    static func draw(_ id: String, in ctx: inout GraphicsContext, size: CGSize, color: Color) {
        let k = min(size.width, size.height) / 16
        ctx.scaleBy(x: k, y: k)
        func poly(_ pts: [(CGFloat, CGFloat)]) -> Path {
            var p = Path(); p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
            for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
            p.closeSubpath(); return p
        }
        func cut(_ p: Path) { ctx.blendMode = .destinationOut; ctx.fill(p, with: .color(.black)); ctx.blendMode = .normal }
        switch id {
        case "zotero":
            ctx.fill(poly([(3.8, 3), (12.4, 3), (12.4, 5), (6.9, 11), (12.5, 11), (12.5, 13), (3.6, 13), (3.6, 11), (9.1, 5), (3.8, 5)]), with: .color(color))
        case "bridge":
            ctx.fill(Path(ellipseIn: CGRect(x: 1.8, y: 4.8, width: 6.4, height: 6.4)), with: .color(color))
            ctx.fill(poly([(7.6, 7), (14.2, 7), (14.2, 8.9), (13.3, 8.9), (13.3, 10.9), (11.5, 10.9), (11.5, 8.9), (10.9, 8.9),
                           (10.9, 10.3), (9.2, 10.3), (9.2, 8.9), (7.6, 8.9)]), with: .color(color))
            cut(Path(ellipseIn: CGRect(x: 3.9, y: 6.9, width: 2.2, height: 2.2)))
        case "obsidian":
            ctx.fill(poly([(6, 2.3), (11.7, 4.3), (13.8, 10), (8.6, 13.8), (2.8, 11.2), (2.3, 6)]), with: .color(color))
            var f = Path()
            f.move(to: CGPoint(x: 6, y: 2.3)); f.addLine(to: CGPoint(x: 8, y: 8.5)); f.addLine(to: CGPoint(x: 13.8, y: 10))
            f.move(to: CGPoint(x: 8, y: 8.5)); f.addLine(to: CGPoint(x: 2.8, y: 11.2))
            ctx.blendMode = .destinationOut
            ctx.stroke(f, with: .color(.black), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
            ctx.blendMode = .normal
        case "ollama":
            var p = Path()
            p.move(to: CGPoint(x: 4.8, y: 14.8)); p.addLine(to: CGPoint(x: 4.8, y: 6.6))
            p.addCurve(to: CGPoint(x: 5.2, y: 2.7), control1: CGPoint(x: 4.8, y: 5), control2: CGPoint(x: 4.9, y: 3.8))
            p.addLine(to: CGPoint(x: 4.6, y: 0.4)); p.addLine(to: CGPoint(x: 6.8, y: 2.2))
            p.addLine(to: CGPoint(x: 7.5, y: 0.4)); p.addLine(to: CGPoint(x: 8.4, y: 2.2))
            p.addCurve(to: CGPoint(x: 13.8, y: 5.5), control1: CGPoint(x: 11, y: 2.5), control2: CGPoint(x: 13.6, y: 3.6))
            p.addCurve(to: CGPoint(x: 11.2, y: 8.2), control1: CGPoint(x: 14, y: 7.1), control2: CGPoint(x: 12.9, y: 8.2))
            p.addCurve(to: CGPoint(x: 9.4, y: 9.3), control1: CGPoint(x: 10.2, y: 8.2), control2: CGPoint(x: 9.6, y: 8.6))
            p.addLine(to: CGPoint(x: 9.4, y: 14.8)); p.closeSubpath()
            ctx.fill(p, with: .color(color))
            cut(Path(ellipseIn: CGRect(x: 8.3, y: 4.3, width: 1.2, height: 1.2)))
        case "claude":
            var p = Path()
            for (a, b) in [((8.0, 2.2), (8.0, 13.8)), ((3.0, 5.1), (13.0, 10.9)), ((3.0, 10.9), (13.0, 5.1))] {
                p.move(to: CGPoint(x: a.0, y: a.1)); p.addLine(to: CGPoint(x: b.0, y: b.1))
            }
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        default:   // ocr: a page, two lines of text read off it
            ctx.fill(Path(roundedRect: CGRect(x: 3.5, y: 2.5, width: 9, height: 11), cornerRadius: 0.8), with: .color(color))
            cut(Path(CGRect(x: 5.2, y: 5.6, width: 5.6, height: 1.3)))
            cut(Path(CGRect(x: 5.2, y: 8.6, width: 4, height: 1.3)))
        }
    }
}

/// The list: one line per connection, its mark, name, one short fact on the right and, when broken, its fix in the
/// same line (status-sheet.html). The time of the last check is the refresh button's hover text. Esc closes it.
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
            ForEach(Array(model.needs.enumerated()), id: \.element.id) { i, n in
                if i > 0 { Divider() }
                let warn = n.state == "warn"
                HStack(spacing: 10) {
                    Glyph(item: n, size: 16)
                    Text(n.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(warn ? Color.red : Color.primary)
                    Spacer(minLength: 8)
                    Text(n.says).font(.system(size: 12)).foregroundStyle(warn ? Color.red : Color.secondary).lineLimit(1).truncationMode(.tail)
                    if let f = n.fix, warn {
                        Button(f.label) { model.needFix(f.action) }.buttonStyle(.borderedProminent).controlSize(.small)
                    }
                }
                .frame(height: 34)
                .help(n.hover)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: 330)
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
