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
    let app: String?   // its app's bundle identifier: the status line shows that app's own icon

    /// For what has no app of its own (OCR), or an app not installed: a symbol.
    var symbol: String { ["ocr": "doc.text.viewfinder", "claude": "terminal"][id] ?? "app.dashed" }
    /// Where its app usually is, when Launch Services doesn't know the identifier.
    var appName: String { ["zotero": "Zotero", "bridge": "Zotero", "obsidian": "Obsidian", "ollama": "Ollama", "claude": "Claude"][id] ?? name }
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

/// The icon of what is checked: its own app's icon, as Finder shows it (the Bridge: Zotero's, with a tag badge), else
/// a symbol. Grey and faint while fine, fainter when not in use; in its colors, with an amber dot, when it needs you.
struct Glyph: View {
    let item: NeedItem
    var size: CGFloat = 16

    @MainActor private static var icons: [String: NSImage] = [:]
    @MainActor private static func icon(_ bundle: String, _ name: String) -> NSImage? {
        if let i = icons[bundle] { return i }
        let fallback = URL(fileURLWithPath: "/Applications/\(name).app")
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
                ?? (FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil) else { return nil }
        let i = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundle] = i
        return i
    }

    var body: some View {
        let warn = item.state == "warn"
        Group {
            if let b = item.app, let img = Self.icon(b, item.appName) {
                Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
                    .saturation(warn ? 1 : 0)
                    .opacity(warn ? 1 : item.state == "off" ? 0.3 : 0.6)
            } else {
                Symbol(item.symbol).font(.system(size: size - 3))
                    .foregroundStyle(warn ? AnyShapeStyle(Color.orange) : AnyShapeStyle(Color.secondary.opacity(item.state == "off" ? 0.35 : 0.7)))
                    .frame(width: size, height: size)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if item.id == "bridge" {   // Zotero's icon, told apart by a tag
                Image(systemName: "tag.fill").font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
                    .padding(1.5).background(Circle().fill(warn ? Color.orange : Color.secondary)).offset(x: 3, y: 2)
            }
        }
        .overlay(alignment: .topTrailing) {
            if warn { Circle().fill(Color.orange).frame(width: 6, height: 6).overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.2)).offset(x: 3, y: -2) }
        }
        .frame(width: size + 4, height: size + 4)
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
                    Glyph(item: n, size: 18).padding(.top, 1)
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
