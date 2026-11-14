import AppKit
import SwiftUI
import WebKit

/// One page of the web app (Settings, Feedback, a voice, a context) inside the native window.
struct WebPane: NSViewRepresentable {
    let url: URL
    let onChange: () -> Void
    var onClose: () -> Void = {}
    var onTyping: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange, onClose: onClose, onTyping: onTyping) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "ibid")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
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

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let onChange: () -> Void
        let onClose: () -> Void
        let onTyping: (Bool) -> Void
        var loaded: URL?
        init(onChange: @escaping () -> Void, onClose: @escaping () -> Void, onTyping: @escaping (Bool) -> Void) {
            self.onChange = onChange; self.onClose = onClose; self.onTyping = onTyping
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            switch message.body as? String {
            case "close": onClose()
            case "typing": onTyping(true)
            case "idle": onTyping(false)
            default: onChange()
            }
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
