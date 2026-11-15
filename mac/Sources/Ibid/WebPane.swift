import AppKit
import SwiftUI
import WebKit

/// One page of the web app (Settings, Feedback, a voice, a context) inside the native window.
struct WebPane: NSViewRepresentable {
    let url: URL
    let onChange: () -> Void
    var onClose: () -> Void = {}
    var onTyping: (Bool) -> Void = { _ in }
    var onSettings: (String) -> Void = { _ in }   // the page asked for Settings: open the app's Settings window

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange, onClose: onClose, onTyping: onTyping, onSettings: onSettings) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "ibid")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator   // the page's alert(), confirm() and prompt() as Mac dialogs
        view.setValue(false, forKey: "drawsBackground")
        view.load(URLRequest(url: url))
        context.coordinator.loaded = url
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        if context.coordinator.loaded != url {
            context.coordinator.loaded = url
            view.load(URLRequest(url: url))
        }
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "ibid")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        let onChange: () -> Void
        let onClose: () -> Void
        let onTyping: (Bool) -> Void
        let onSettings: (String) -> Void
        var loaded: URL?
        init(onChange: @escaping () -> Void, onClose: @escaping () -> Void, onTyping: @escaping (Bool) -> Void, onSettings: @escaping (String) -> Void) {
            self.onChange = onChange; self.onClose = onClose; self.onTyping = onTyping; self.onSettings = onSettings
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            switch message.body as? String {
            case "close": onClose()
            case "typing": onTyping(true)
            case "idle": onTyping(false)
            case let s? where s.hasPrefix("settings:"): onSettings(String(s.dropFirst(9)))
            default: onChange()
            }
        }

        // Without these, a page's confirm() quietly answers no and prompt() nothing (so "Rename" or "Replace?" did nothing).
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping () -> Void) {
            let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK"); a.runModal()
            completionHandler()
        }
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (Bool) -> Void) {
            let parts = message.components(separatedBy: "\n\n")
            let a = NSAlert()
            a.messageText = parts[0]
            a.informativeText = parts.dropFirst().joined(separator: "\n\n")
            a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
            completionHandler(a.runModal() == .alertFirstButtonReturn)
        }
        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            let a = NSAlert(); a.messageText = prompt
            let field = NSTextField(string: defaultText ?? ""); field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
            a.accessoryView = field
            a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
            a.window.initialFirstResponder = field
            completionHandler(a.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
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
