import AppKit
import SwiftUI
import WebKit

/// One page from Hoopoe's server (a Settings pane, Feedback, a voice, a context) inside a window of the app.
/// The page talks to the app in short messages: "close" (Esc with nothing open, or nothing left to show),
/// "typing"/"idle" (a text field has the keyboard), "focus" (it put its cursor in one itself), "nav:<voice|context|conversation>:<id>",
/// and others below; anything else means it changed something, so the app's lists refresh.
struct WebPane: NSViewRepresentable {
    let url: URL
    let model: AppModel
    var onClose: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(model: model, onClose: onClose) }

    /// The page inside a holder: while it loads, the page is hidden and, after a moment, a spinner says so; when it
    /// has loaded it fades in (it used to show a blank pane, then pop in).
    final class Holder: NSView {
        let web: WKWebView
        let spinner = NSProgressIndicator()
        init(web: WKWebView) {
            self.web = web
            super.init(frame: .zero)
            web.translatesAutoresizingMaskIntoConstraints = false
            addSubview(web)
            spinner.style = .spinning; spinner.controlSize = .small; spinner.isDisplayedWhenStopped = false
            spinner.translatesAutoresizingMaskIntoConstraints = false
            addSubview(spinner)
            NSLayoutConstraint.activate([web.leadingAnchor.constraint(equalTo: leadingAnchor), web.trailingAnchor.constraint(equalTo: trailingAnchor),
                                         web.topAnchor.constraint(equalTo: topAnchor), web.bottomAnchor.constraint(equalTo: bottomAnchor),
                                         spinner.centerXAnchor.constraint(equalTo: centerXAnchor), spinner.centerYAnchor.constraint(equalTo: centerYAnchor)])
        }
        required init?(coder: NSCoder) { fatalError() }
        private var pending: DispatchWorkItem?
        func loading() {
            web.alphaValue = 0
            pending?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.spinner.startAnimation(nil) }
            pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
        }
        func loaded() {
            pending?.cancel(); spinner.stopAnimation(nil)
            NSAnimationContext.runAnimationGroup { c in c.duration = Motion.t(0.18); web.animator().alphaValue = 1 }
        }
    }

    func makeNSView(context: Context) -> Holder {
        let config = WKWebViewConfiguration()
        config.preferences.tabFocusesLinks = true   // Tab reaches every control, not only the text fields (0.44.77)
        config.userContentController.add(context.coordinator, name: "hoopoe")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator   // the page's alert(), confirm() and prompt() as Mac dialogs
        view.setValue(false, forKey: "drawsBackground")
        let holder = Holder(web: view)
        context.coordinator.holder = holder
        holder.loading()
        view.load(URLRequest(url: url))
        context.coordinator.loaded = url
        if !url.absoluteString.contains("embed=settings"), !url.absoluteString.contains("embed=feedback") { model.pageWeb = view }
        return holder
    }

    func updateNSView(_ holder: Holder, context: Context) {
        context.coordinator.onClose = onClose
        if context.coordinator.loaded != url {
            // The Corpus's parts are one page: another part is shown in it, not loaded anew (0.44.20).
            if let old = context.coordinator.loaded, Self.corpusPart(old) != nil, let part = Self.corpusPart(url),
               old.absoluteString.replacingOccurrences(of: "part=" + (Self.corpusPart(old) ?? ""), with: "") ==
               url.absoluteString.replacingOccurrences(of: "part=" + part, with: "") {
                context.coordinator.loaded = url
                holder.web.evaluateJavaScript("setPart('\(part)')")
                return
            }
            context.coordinator.loaded = url
            holder.loading()
            holder.web.load(URLRequest(url: url))
        }
    }

    /// The Corpus part an address shows ("…tab=index&part=model"), if it is one.
    static func corpusPart(_ u: URL) -> String? {
        guard u.absoluteString.contains("tab=index") else { return nil }
        return URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "part" }?.value
    }

    /// A page that is a window of its own (a sheet, a form, Feedback): it has the keyboard from the start (0.44.77). The page's
    /// own cursor isn't enough: until the web view is the window's first responder, keys go past it, to the window behind.
    static func ownWindow(_ u: URL?) -> Bool {
        let s = u?.absoluteString ?? ""
        return s.contains("panel=1") || s.contains("embed=feedback")
    }
    static func takeKeyboard(_ web: WKWebView?) {
        guard let web, let w = web.window, w.firstResponder !== web else { return }
        w.makeFirstResponder(web)
    }

    static func dismantleNSView(_ holder: Holder, coordinator: Coordinator) {
        holder.web.configuration.userContentController.removeScriptMessageHandler(forName: "hoopoe")
        MainActor.assumeIsolated { coordinator.model.webTyping = false }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        let model: AppModel
        var onClose: () -> Void
        var loaded: URL?
        weak var holder: Holder?
        init(model: AppModel, onClose: @escaping () -> Void) { self.model = model; self.onClose = onClose }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            MainActor.assumeIsolated {
                holder?.loaded()
                if WebPane.ownWindow(loaded) { WebPane.takeKeyboard(webView) }
            }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { MainActor.assumeIsolated { holder?.loaded() } }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { MainActor.assumeIsolated { holder?.loaded() } }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let text = message.body as? String ?? ""
            MainActor.assumeIsolated {
                switch text {
                case "close": onClose()
                case "focus": WebPane.takeKeyboard(message.webView)     // the page put its cursor in a field
                case let s where s.hasPrefix("deleted:"):   // a page deleted something: said here, with its Undo
                    let name = String(s.dropFirst(8))
                    Task { await model.said(name + " deleted", before: nil) }
                case "typing": model.webTyping = true
                case "idle":
                    if model.webTyping { message.webView?.undoManager?.removeAllActions() }   // the field is left: its typing is done with
                    model.webTyping = false
                case let s where s.hasPrefix("contextSaved:"): model.contextSaved(String(s.dropFirst(13)))
                case let s where s.hasPrefix("newconv:"): model.startFromSheet(String(s.dropFirst(8)))
                case let s where s.hasPrefix("height:"):   // the New Conversation page's height, for its sheet
                    if let h = Double(s.dropFirst(7)), abs(CGFloat(h) - model.newConvHeight) > 1 { model.newConvHeight = CGFloat(h) }
                case let s where s.hasPrefix("ctxdelete:"):   // a scope deleted from its card: the card goes
                    let id = String(s.dropFirst(10)).filter { $0.isLetter || $0.isNumber || $0 == "-" }
                    let web = message.webView
                    model.deleteContext(id) { web?.evaluateJavaScript("cfgGone('\(id)')") }
                case let s where s.hasPrefix("nav:"):
                    let parts = s.dropFirst(4).split(separator: ":", maxSplits: 1).map(String.init)
                    if parts.count == 2 { model.pageNavigates(parts[0], parts[1]) }
                case let s where s.hasPrefix("pick:"):
                    // "pick:<kind>:<id>" or "pick:<kind>:<id>:<folder to start in>"
                    let parts = s.dropFirst(5).split(separator: ":", maxSplits: 2).map(String.init)
                    if parts.count >= 2, let web = message.webView { pick(parts[0], id: parts[1], start: parts.count == 3 ? parts[2] : nil, in: web) }
                case let s where s.hasPrefix("notify:"):
                    // "notify:<level>:<text>": a page's notice, shown by the main window like the app's own.
                    let parts = s.dropFirst(7).split(separator: ":", maxSplits: 1).map(String.init)
                    if parts.count == 2 {
                        let level: Notice.Level = ["ok": .ok, "warn": .warn, "error": .error][parts[0]] ?? .info
                        model.notify(parts[1], level)
                    }
                case "appearance": Task { await model.loadAppearance() }
                case "settings":   // the Settings page, ready: saved from before it closes (see leaveSettings)
                    model.settingsWeb = message.webView
                case let s where s.hasPrefix("reveal:"):
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: String(s.dropFirst(7)))])
                default: model.webChanged()
                }
            }
        }

        /// The page asks for a folder or a file: an open panel attached to its own window, so cancelling closes only the
        /// panel (the window behind stays where it was). The answer goes back to the page's pickDone(id, path or null).
        @MainActor private func pick(_ kind: String, id: String, start: String?, in web: WKWebView) {
            let panel = NSOpenPanel()
            if let start, !start.isEmpty { panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
            panel.canChooseFiles = kind == "file"
            panel.canChooseDirectories = kind != "file"
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = kind != "file"
            panel.prompt = "Choose"
            if kind == "file" { panel.message = "Choose a snapshot file (.cqsnap)" }
            let reply: (NSApplication.ModalResponse) -> Void = { [weak web] r in
                let path = r == .OK ? panel.url?.path : nil
                let arg = path.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed) }
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
                let safeID = id.filter { $0.isLetter || $0.isNumber }
                web?.evaluateJavaScript("pickDone('\(safeID)', \(arg))")
            }
            if let window = web.window { panel.beginSheetModal(for: window, completionHandler: reply) }
            else { reply(panel.runModal()) }
        }

        // Without these, a page's confirm() quietly answers no and prompt() nothing (so "Rename" or "Replace?" did nothing).
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping () -> Void) {
            let a = NSAlert.plain(); a.messageText = message; a.addButton(withTitle: "OK"); a.runModal()
            completionHandler()
        }
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (Bool) -> Void) {
            // The page's question: a short title, then the detail after a blank line; the button names the action.
            let parts = message.components(separatedBy: "\n\n")
            completionHandler(NSAlert.confirm(parts[0], parts.dropFirst().joined(separator: "\n\n")))
        }
        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            completionHandler(TextQuestion.ask(prompt, value: defaultText ?? ""))
        }

        // zotero://, obsidian:// and web links open in their own apps.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url, let scheme = url.scheme, !(scheme == "http" && url.host == "127.0.0.1"), scheme != "about", scheme != "blob", scheme != "data" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
