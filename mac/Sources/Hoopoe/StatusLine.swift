import AppKit
import SwiftUI

/// One of the six things outside Hoopoe that it needs (GET /api/needs): Zotero, its Debug Bridge, Obsidian, Ollama,
/// Claude and OCR, always in that order. state: "ok", "warn" (needs you) or "off" (not in use).
struct NeedItem: Decodable, Identifiable, Equatable {
    struct Fix: Decodable, Equatable { let label: String; let action: String }
    let id: String
    let name: String
    let serves: String
    let state: String
    let says: String
    let fix: Fix?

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

/// The foot of the sidebar, in every space: the six glyphs, faint while fine; one that needs you in amber with a dot
/// at its corner. Pointing at one names it; a click opens the checklist, each line with its state and its fix.
struct StatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Button { model.needsOpen.toggle(); if model.needsOpen { Task { await model.loadNeeds(fresh: true) } } } label: {
            HStack(spacing: 10) {   // centered under the sidebar
                Spacer(minLength: 0)
                ForEach(model.needs) { n in
                    Glyph(item: n).help(n.name + " · " + n.serves + (n.state == "warn" ? ": needs you" : ""))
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

/// The mark of what is checked: each app reduced to one thing, drawn by Hoopoe (not the apps' logos), solid: a Z
/// (Zotero), a key (the Debug Bridge), a faceted rock (Obsidian), a llama's head (Ollama), a spark (Claude), a scanned
/// page (OCR). Grey while fine, fainter when not in use, amber with a dot when it needs you. (statusess.html's 2)
struct Glyph: View {
    let item: NeedItem
    var size: CGFloat = 15

    var body: some View {
        let warn = item.state == "warn"
        let color: Color = warn ? .orange : Color.secondary.opacity(item.state == "off" ? 0.35 : 0.75)
        Canvas { ctx, sz in NeedMark.draw(item.id, in: &ctx, size: sz, color: color) }
            .frame(width: size, height: size)
            .overlay(alignment: .topTrailing) {
                if warn { Circle().fill(Color.orange).frame(width: 6, height: 6).overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.2)).offset(x: 3, y: -2) }
            }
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

/// The checklist: what Hoopoe needs, each line its glyph, name, what it serves, what it says and the one fix.
struct NeedsList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("What Hoopoe needs").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Check Again") { Task { await model.loadNeeds(fresh: true) } }
                    .buttonStyle(.link).font(.system(size: 12))
            }
            .padding(.bottom, 2)
            if let t = model.needsChecked {
                Text("Checked at " + Date(timeIntervalSince1970: t).formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.bottom, 6)
            }
            ForEach(Array(model.needs.enumerated()), id: \.element.id) { i, n in
                if i > 0 { Divider() }
                HStack(alignment: .top, spacing: 10) {
                    Glyph(item: n, size: 16).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(n.name).font(.system(size: 12.5, weight: .medium))
                            Text(n.serves).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Text(n.says).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if let f = n.fix, n.state != "ok" {
                        if n.state == "warn" {
                            Button(f.label) { model.needFix(f.action) }.buttonStyle(.borderedProminent).controlSize(.small)
                        } else {
                            Button(f.label) { model.needFix(f.action) }.controlSize(.small)
                        }
                    }
                }
                .padding(.vertical, 7)
            }
        }
        .padding(14)
        .frame(width: 380)
    }
}
