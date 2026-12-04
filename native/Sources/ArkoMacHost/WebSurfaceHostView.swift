import AppKit
import SwiftUI
import WebKit
import ArkoBrowserCore

/// Isolated per-Space native WebSurface host bridging live DOM/AX semantic nodes into C++20 ChromiumHostEngine.
struct WebSurfaceHostView: NSViewRepresentable {
    let tab: ArcTabItem
    let spaceProfileUUID: UUID
    let reloadNonce: UUID
    let onSurfaceSync: (
        _ url: String,
        _ title: String,
        _ selectedText: String,
        _ nodes: [(id: Int32, role: String, label: String, value: String, interactive: Bool, editable: Bool)]
    ) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        if #available(macOS 14.0, *) {
            config.websiteDataStore = WKWebsiteDataStore(forIdentifier: spaceProfileUUID)
        }
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.lastLoadedUrl = tab.url
        context.coordinator.lastReloadNonce = reloadNonce

        if let url = URL(string: tab.url), url.scheme == "http" || url.scheme == "https" {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastReloadNonce != reloadNonce {
            context.coordinator.lastReloadNonce = reloadNonce
            webView.reload()
            return
        }
        if context.coordinator.lastLoadedUrl != tab.url,
           let url = URL(string: tab.url),
           url.scheme == "http" || url.scheme == "https" {
            context.coordinator.lastLoadedUrl = tab.url
            if webView.url?.absoluteString != tab.url {
                webView.load(URLRequest(url: url))
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: WebSurfaceHostView
        var lastLoadedUrl: String = ""
        var lastReloadNonce: UUID = UUID()

        init(parent: WebSurfaceHostView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let currentUrl = webView.url?.absoluteString ?? parent.tab.url
            lastLoadedUrl = currentUrl
            let currentTitle = (webView.title?.isEmpty == false) ? webView.title! : currentUrl

            let harvestJS = """
            (() => {
              const sel = (window.getSelection && window.getSelection().toString()) || '';
              const els = Array.from(document.querySelectorAll('a, button, input, textarea, select, [role="button"]')).slice(0, 48);
              const nodes = els.map((el, i) => {
                const tag = el.tagName.toLowerCase();
                const type = (el.getAttribute('type') || '').toLowerCase();
                const role = type === 'password' ? 'password' : (el.getAttribute('role') || tag);
                const label = (el.innerText || el.getAttribute('aria-label') || el.getAttribute('placeholder') || el.getAttribute('name') || '').trim().slice(0, 80);
                const editable = tag === 'input' || tag === 'textarea' || el.isContentEditable;
                return { id: i + 1, role, label: label || tag, value: '', interactive: true, editable };
              });
              return JSON.stringify({ sel: sel.slice(0, 600), nodes });
            })();
            """

            webView.evaluateJavaScript(harvestJS) { [weak self] result, _ in
                guard let self else { return }
                var selected = ""
                var parsedNodes: [(id: Int32, role: String, label: String, value: String, interactive: Bool, editable: Bool)] = []

                if let jsonStr = result as? String,
                   let data = jsonStr.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    selected = (obj["sel"] as? String) ?? ""
                    if let arr = obj["nodes"] as? [[String: Any]] {
                        parsedNodes = arr.compactMap { item in
                            guard let id = item["id"] as? Int,
                                  let role = item["role"] as? String,
                                  let label = item["label"] as? String else { return nil }
                            let editable = (item["editable"] as? Bool) ?? false
                            return (Int32(id), role, label, "", true, editable)
                        }
                    }
                }

                Task { @MainActor in
                    self.parent.onSurfaceSync(currentUrl, currentTitle, selected, parsedNodes)
                }
            }
        }
    }
}
