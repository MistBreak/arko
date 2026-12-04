import AppKit
import Foundation
import WebKit
import ArkoBrowserCore

/// Coordinates the 3-layer zero-copy AppKit Multi-Surface Compositor:
/// - Layer 0: Arko Shell Chrome (`index.html` + `shell-preload.iife.js`)
/// - Layer 1: Isolated per-Space Tab WebSurfaces (`WKWebView` + `web-preload.iife.js` + C++20 `ChromiumHostEngine`)
/// - Layer 2: Transparent Zero-Copy `OverlayPortalHost` (`window.open('about:blank', 'arko-overlay-layer')`)
@MainActor
private final class ShellInvokeMessageHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var compositor: NativeBrowserCompositor?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        compositor?.handleShellInvoke(message: message, replyHandler: replyHandler)
    }
}

@MainActor
final class NativeBrowserCompositor: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate {
    let runtime = ArkoNativeRuntime()
    let daemon = EngineDaemonProcess()
    private let invokeHandler = ShellInvokeMessageHandler()

    private let shellPreloadJS: String
    private let webPreloadJS: String

    private(set) var mainWindow: NSWindow!
    private let rootContainer = FlippedCompositorView()
    private let tabsContainer = FlippedCompositorView()
    private let overlayContainer = FlippedCompositorView()

    private var shellWebView: WKWebView!
    private var overlayWebView: WKWebView?
    private var tabViews: [Int: WKWebView] = [:]
    private var tabPartitions: [Int: String] = [:]
    private var popupWindows: [Int: NSWindow] = [:]
    private var titleObservers: [Int: NSKeyValueObservation] = [:]
    private var urlObservers: [Int: NSKeyValueObservation] = [:]
    private var wcIdByWebView = NSMapTable<WKWebView, NSNumber>.weakToStrongObjects()

    private var extensionControllers: [String: AnyObject] = [:]
    private var extensionContexts: [String: AnyObject] = [:]
    private var downloadMetaByObject = NSMapTable<WKDownload, NSDictionary>.weakToStrongObjects()
    private var downloadProgressObservers: [String: NSKeyValueObservation] = [:]

    init(shellPreloadJS: String, webPreloadJS: String) {
        self.shellPreloadJS = shellPreloadJS
        self.webPreloadJS = webPreloadJS
        super.init()
        invokeHandler.compositor = self
        setupMainWindowAndLayers()
        installKeyboardShortcutMonitor()
        daemon.onDaemonCommand = { [weak self] cmd in
            self?.handleDaemonMessage(cmd)
        }
    }

    private func setupMainWindowAndLayers() {
        let rect = NSRect(x: 0, y: 0, width: 1440, height: 920)
        let win = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Arko"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 920, height: 600)
        win.backgroundColor = .clear
        win.isOpaque = false
        win.delegate = self

        // Unified compact toolbar insets native macOS traffic lights cleanly at ~(16, 14) matching Arko's 40px top bar
        let toolbar = NSToolbar(identifier: "ArkoUnifiedToolbar")
        toolbar.showsBaselineSeparator = false
        win.toolbar = toolbar
        win.toolbarStyle = .unifiedCompact

        rootContainer.frame = rect
        rootContainer.autoresizingMask = [.width, .height]

        let vibrancy = NSVisualEffectView(frame: rect)
        vibrancy.material = .underWindowBackground
        vibrancy.blendingMode = .behindWindow
        vibrancy.state = .active
        vibrancy.autoresizingMask = [.width, .height]
        rootContainer.addSubview(vibrancy)

        // Layer 0: Shell Chrome WebView
        let shellConfig = WKWebViewConfiguration()
        shellConfig.preferences.javaScriptCanOpenWindowsAutomatically = true
        shellConfig.defaultWebpagePreferences.allowsContentJavaScript = true

        let ucc = shellConfig.userContentController
        let preloadScript = WKUserScript(
            source: shellPreloadJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        ucc.addUserScript(preloadScript)
        ucc.addScriptMessageHandler(invokeHandler, contentWorld: .page, name: "arkoShellInvoke")
        ucc.add(self, name: "arkoShellSend")
        ucc.add(self, name: "arkoWindowDrag")

        shellWebView = WKWebView(frame: rect, configuration: shellConfig)
        shellWebView.autoresizingMask = [.width, .height]
        shellWebView.navigationDelegate = self
        shellWebView.uiDelegate = self
        shellWebView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 13.3, *) {
            shellWebView.isInspectable = true
        }
        wcIdByWebView.setObject(NSNumber(value: 1), forKey: shellWebView)
        rootContainer.addSubview(shellWebView)

        // Layer 1: Native Tab Surfaces Container
        tabsContainer.frame = rect
        tabsContainer.autoresizingMask = [.width, .height]
        rootContainer.addSubview(tabsContainer)

        // Layer 2: Top-Most Zero-Copy Overlay Portal Container
        overlayContainer.frame = rect
        overlayContainer.autoresizingMask = [.width, .height]
        rootContainer.addSubview(overlayContainer)

        win.contentView = rootContainer
        win.center()
        self.mainWindow = win
    }

    // MARK: - Keyboard Shortcut Interceptor (mirrors Electron before-input-event)

    private func installKeyboardShortcutMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let meta = flags.contains(.command)
            let ctrl = flags.contains(.control)
            let alt = flags.contains(.option)
            let shift = flags.contains(.shift)

            // Let standard text editing chords pass natively to focused WKWebView / NSText
            if meta && !ctrl && !alt && !shift,
               let chars = event.charactersIgnoringModifiers?.lowercased(),
               ["c", "v", "x", "a", "z"].contains(chars) {
                return event
            }
            if meta && shift && !ctrl && !alt,
               event.charactersIgnoringModifiers?.lowercased() == "z" {
                return event
            }

            guard meta || ctrl else { return event }

            let keyName = Self.mapKeyName(event)
            guard Self.shouldInterceptShortcut(key: keyName, meta: meta, ctrl: ctrl, alt: alt, shift: shift) else {
                return event
            }

            self.daemon.sendFrame([
                "type": "wc-event",
                "wcId": 1,
                "event": "before-input-event",
                "input": [
                    "type": "keyDown",
                    "key": keyName,
                    "meta": meta,
                    "control": ctrl,
                    "alt": alt,
                    "shift": shift
                ]
            ])
            return nil
        }
    }

    private static func mapKeyName(_ event: NSEvent) -> String {
        switch event.keyCode {
        case 48: return "Tab"
        case 123: return "ArrowLeft"
        case 124: return "ArrowRight"
        case 125: return "ArrowDown"
        case 126: return "ArrowUp"
        case 53: return "Escape"
        default:
            return event.charactersIgnoringModifiers ?? ""
        }
    }

    private static func shouldInterceptShortcut(key: String, meta: Bool, ctrl: Bool, alt: Bool, shift: Bool) -> Bool {
        if ctrl && !meta && !alt && key == "Tab" { return true }
        if ctrl && alt && !meta && !shift && (key == "ArrowLeft" || key == "ArrowRight") { return true }
        if ctrl && !meta && !alt && !shift && key.range(of: "^[1-9]$", options: .regularExpression) != nil { return true }
        guard meta else { return false }

        let lower = key.lowercased()
        if !shift && !alt && lower.range(of: "^[1-9]$", options: .regularExpression) != nil { return true }
        let singleCmdKeys: Set<String> = ["e", "j", "l", "k", "t", "w", "\\", ",", "r", "[", "]", "=", "+", "-", "0", "f"]
        if !shift && !alt && singleCmdKeys.contains(lower) { return true }
        if shift && !alt && ["t", "\\", "s", "r", "[", "]", "{", "}"].contains(lower) { return true }
        if alt && !shift && ["\\", "s"].contains(lower) { return true }
        return false
    }

    // MARK: - Daemon -> Swift Command Execution

    private func handleDaemonMessage(_ msg: [String: Any]) {
        guard let type = msg["type"] as? String else { return }

        switch type {
        case "window.configureMain":
            let w = CGFloat((msg["width"] as? Double) ?? 1440)
            let h = CGFloat((msg["height"] as? Double) ?? 920)
            let minW = CGFloat((msg["minWidth"] as? Double) ?? 920)
            let minH = CGFloat((msg["minHeight"] as? Double) ?? 600)
            mainWindow.minSize = NSSize(width: minW, height: minH)
            mainWindow.setContentSize(NSSize(width: w, height: h))
            mainWindow.center()

        case "window.show":
            let wcId = (msg["wcId"] as? Int) ?? 1
            if wcId == 1 {
                mainWindow.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                let contentSize = mainWindow.contentView?.bounds.size ?? NSSize(width: 1440, height: 920)
                daemon.sendFrame([
                    "type": "window-resize",
                    "width": Int(contentSize.width),
                    "height": Int(contentSize.height)
                ])
            } else if let pop = popupWindows[wcId] {
                pop.makeKeyAndOrderFront(nil)
            }

        case "window.focus":
            let wcId = (msg["wcId"] as? Int) ?? 1
            if wcId == 1 {
                mainWindow.makeKeyAndOrderFront(nil)
            } else if let pop = popupWindows[wcId] {
                pop.makeKeyAndOrderFront(nil)
            }

        case "window.restore":
            if mainWindow.isMiniaturized {
                mainWindow.deminiaturize(nil)
            }

        case "app.setDefaultProtocol":
            if let scheme = msg["scheme"] as? String {
                let appUrl = Bundle.main.bundleURL
                NSWorkspace.shared.setDefaultApplication(at: appUrl, toOpenURLsWithScheme: scheme) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.syncDefaultBrowserStatusToDaemon()
                    }
                }
            }

        case "window.close":
            let wcId = (msg["wcId"] as? Int) ?? 1
            if wcId == 1 {
                mainWindow.close()
            } else if let pop = popupWindows.removeValue(forKey: wcId) {
                pop.close()
            }

        case "window.createPopup":
            guard let wcId = msg["wcId"] as? Int else { return }
            let partition = (msg["partition"] as? String) ?? "default"
            let w = CGFloat((msg["width"] as? Double) ?? 520)
            let h = CGFloat((msg["height"] as? Double) ?? 680)
            let title = (msg["title"] as? String) ?? "Sign In"
            createPopupWindow(wcId: wcId, partition: partition, width: w, height: h, title: title)

        case "view.createTab":
            guard let wcId = msg["wcId"] as? Int else { return }
            let partition = (msg["partition"] as? String) ?? "default"
            createTabWebView(wcId: wcId, partition: partition)

        case "window.addChildView":
            guard let wcId = msg["wcId"] as? Int else { return }
            if wcId == 2, let ov = overlayWebView {
                if ov.superview !== overlayContainer {
                    overlayContainer.addSubview(ov)
                }
            } else if let tv = tabViews[wcId] {
                tv.removeFromSuperview()
                tabsContainer.addSubview(tv)
            }

        case "window.removeChildView":
            guard let wcId = msg["wcId"] as? Int else { return }
            if wcId == 2 {
                overlayWebView?.isHidden = true
            } else {
                tabViews[wcId]?.removeFromSuperview()
            }

        case "view.setBounds":
            guard let wcId = msg["wcId"] as? Int,
                  let b = msg["bounds"] as? [String: Any]
            else { return }
            let rect = NSRect(
                x: CGFloat((b["x"] as? Double) ?? 0),
                y: CGFloat((b["y"] as? Double) ?? 0),
                width: max(0, CGFloat((b["width"] as? Double) ?? 0)),
                height: max(0, CGFloat((b["height"] as? Double) ?? 0))
            )
            if wcId == 2 {
                overlayWebView?.frame = rect
            } else if let tv = tabViews[wcId] {
                tv.frame = rect
            }

        case "view.setVisible":
            guard let wcId = msg["wcId"] as? Int,
                  let visible = msg["visible"] as? Bool
            else { return }
            if wcId == 2 {
                overlayWebView?.isHidden = !visible
            } else if let tv = tabViews[wcId] {
                tv.isHidden = !visible
            }

        case "wc.loadURL":
            guard let wcId = msg["wcId"] as? Int,
                  let urlStr = msg["url"] as? String,
                  let url = URL(string: urlStr),
                  let wv = resolveWebView(wcId)
            else { return }
            wv.load(URLRequest(url: url))

        case "wc.goBack":
            if let wcId = msg["wcId"] as? Int, let wv = resolveWebView(wcId) {
                wv.goBack()
            }

        case "wc.goForward":
            if let wcId = msg["wcId"] as? Int, let wv = resolveWebView(wcId) {
                wv.goForward()
            }

        case "wc.reload":
            if let wcId = msg["wcId"] as? Int, let wv = resolveWebView(wcId) {
                wv.reload()
            }

        case "wc.focus":
            if let wcId = msg["wcId"] as? Int, let wv = resolveWebView(wcId) {
                mainWindow.makeFirstResponder(wv)
            }

        case "wc.setZoom":
            if let wcId = msg["wcId"] as? Int,
               let factor = msg["factor"] as? Double,
               let wv = resolveWebView(wcId) {
                wv.pageZoom = CGFloat(factor)
            }

        case "wc.setAudioMuted":
            if let wcId = msg["wcId"] as? Int,
               let muted = msg["muted"] as? Bool,
               let wv = resolveWebView(wcId) {
                let js = "document.querySelectorAll('video, audio').forEach(el => { el.muted = \(muted ? "true" : "false"); });"
                wv.evaluateJavaScript(js, completionHandler: nil)
            }

        case "wc.findInPage":
            if let wcId = msg["wcId"] as? Int,
               let text = msg["text"] as? String,
               let reqId = msg["requestId"] as? Int,
               let wv = resolveWebView(wcId) {
                let cfg = WKFindConfiguration()
                cfg.backwards = !((msg["forward"] as? Bool) ?? true)
                cfg.wraps = true
                wv.find(text, configuration: cfg) { [weak self] result in
                    self?.daemon.sendFrame([
                        "type": "wc-event",
                        "wcId": wcId,
                        "event": "found-in-page",
                        "result": [
                            "requestId": reqId,
                            "activeMatchOrdinal": result.matchFound ? 1 : 0,
                            "matches": result.matchFound ? 1 : 0,
                            "finalUpdate": true
                        ]
                    ])
                }
            }

        case "wc.stopFindInPage":
            if let wcId = msg["wcId"] as? Int, let wv = resolveWebView(wcId) {
                wv.evaluateJavaScript("window.getSelection && window.getSelection().removeAllRanges();", completionHandler: nil)
            }

        case "wc.send":
            guard let wcId = msg["wcId"] as? Int,
                  let channel = msg["channel"] as? String,
                  let wv = resolveWebView(wcId)
            else { return }
            let args = (msg["args"] as? [Any]) ?? []
            if let argsData = try? JSONSerialization.data(withJSONObject: args),
               let argsJson = String(data: argsData, encoding: .utf8),
               let chanData = try? JSONSerialization.data(withJSONObject: [channel]),
               let chanJson = String(data: chanData, encoding: .utf8) {
                let js = "window.__arkoIpcDispatch && window.__arkoIpcDispatch((\(chanJson))[0], \(argsJson));"
                wv.evaluateJavaScript(js, completionHandler: nil)
            }

        case "wc.destroy":
            guard let wcId = msg["wcId"] as? Int else { return }
            titleObservers.removeValue(forKey: wcId)
            urlObservers.removeValue(forKey: wcId)
            tabPartitions.removeValue(forKey: wcId)
            if let tv = tabViews.removeValue(forKey: wcId) {
                tv.stopLoading()
                tv.removeFromSuperview()
            }
            if let pop = popupWindows.removeValue(forKey: wcId) {
                pop.close()
            }

        case "shell.showItemInFolder":
            if let path = msg["fullPath"] as? String {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }

        case "extension.unload":
            if #available(macOS 15.4, *),
               let partition = msg["partition"] as? String,
               let extId = msg["extId"] as? String {
                let key = "\(partition)::\(extId)"
                if let ctx = extensionContexts.removeValue(forKey: key) as? WKWebExtensionContext,
                   let ctrl = extensionControllers[partition] as? WKWebExtensionController {
                    try? ctrl.unload(ctx)
                }
            }

        case "app.quit":
            NSApp.terminate(nil)

        case "host-call":
            handleHostCall(msg)

        default:
            break
        }
    }

    private func handleHostCall(_ msg: [String: Any]) {
        guard let reqId = msg["reqId"] as? Int,
              let cmd = msg["cmd"] as? String
        else { return }
        let params = (msg["params"] as? [String: Any]) ?? [:]

        switch cmd {
        case "wc.executeJS":
            guard let wcId = params["wcId"] as? Int,
                  let code = params["code"] as? String,
                  let wv = resolveWebView(wcId)
            else {
                replyHostCall(reqId: reqId, ok: true, result: NSNull())
                return
            }
            let wrapper = """
            const __arkoEvalResult = await (0, eval)(__arkoCode);
            if (__arkoEvalResult === undefined) return null;
            return JSON.stringify(__arkoEvalResult);
            """
            wv.callAsyncJavaScript(wrapper, arguments: ["__arkoCode": code], in: nil, in: .page) { [weak self] res in
                switch res {
                case .success(let val):
                    if let jsonStr = val as? String,
                       let data = jsonStr.data(using: .utf8),
                       let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                        self?.replyHostCall(reqId: reqId, ok: true, result: parsed)
                    } else {
                        self?.replyHostCall(reqId: reqId, ok: true, result: NSNull())
                    }
                case .failure(let err):
                    self?.replyHostCall(reqId: reqId, ok: false, error: err.localizedDescription)
                }
            }

        case "wc.capturePage":
            guard let wcId = params["wcId"] as? Int,
                  let wv = resolveWebView(wcId)
            else {
                replyHostCall(reqId: reqId, ok: true, result: NSNull())
                return
            }
            let snapCfg = WKSnapshotConfiguration()
            wv.takeSnapshot(with: snapCfg) { [weak self] image, _ in
                guard let image,
                      let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78])
                else {
                    self?.replyHostCall(reqId: reqId, ok: true, result: NSNull())
                    return
                }
                self?.replyHostCall(reqId: reqId, ok: true, result: jpeg.base64EncodedString())
            }

        case "cookies.get":
            let partition = (params["partition"] as? String) ?? "default"
            let filter = (params["filter"] as? [String: Any]) ?? [:]
            let filterDomain = (filter["domain"] as? String)?.lowercased()
            let store = PartitionStoreIdentifier.dataStore(for: partition).httpCookieStore
            store.getAllCookies { [weak self] cookies in
                let mapped: [[String: Any]] = cookies.compactMap { c in
                    if let fd = filterDomain, !c.domain.lowercased().contains(fd) {
                        return nil
                    }
                    return [
                        "name": c.name,
                        "value": c.value,
                        "domain": c.domain,
                        "path": c.path,
                        "secure": c.isSecure,
                        "httpOnly": c.isHTTPOnly,
                        "expirationDate": c.expiresDate?.timeIntervalSince1970 ?? 0
                    ]
                }
                self?.replyHostCall(reqId: reqId, ok: true, result: mapped)
            }

        case "cookies.set":
            let partition = (params["partition"] as? String) ?? "default"
            let details = (params["details"] as? [String: Any]) ?? [:]
            let store = PartitionStoreIdentifier.dataStore(for: partition).httpCookieStore
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: (details["name"] as? String) ?? "",
                .value: (details["value"] as? String) ?? "",
                .path: (details["path"] as? String) ?? "/"
            ]
            if let domain = details["domain"] as? String, !domain.isEmpty {
                props[.domain] = domain
            } else if let urlStr = details["url"] as? String, let u = URL(string: urlStr), let host = u.host {
                props[.domain] = host
            }
            if (details["secure"] as? Bool) == true {
                props[.secure] = "TRUE"
            }
            if let exp = details["expirationDate"] as? Double, exp > 0 {
                props[.expires] = Date(timeIntervalSince1970: exp)
            }
            if let cookie = HTTPCookie(properties: props) {
                store.setCookie(cookie) { [weak self] in
                    self?.replyHostCall(reqId: reqId, ok: true, result: true)
                }
            } else {
                replyHostCall(reqId: reqId, ok: true, result: false)
            }

        case "dialog.open":
            let opts = (params["options"] as? [String: Any]) ?? [:]
            let props = (opts["properties"] as? [String]) ?? []
            let panel = NSOpenPanel()
            panel.canChooseDirectories = props.contains("openDirectory")
            panel.canChooseFiles = props.contains("openFile") || !panel.canChooseDirectories
            panel.allowsMultipleSelection = props.contains("multiSelections")
            if let title = opts["title"] as? String { panel.title = title }
            let resp = panel.runModal()
            if resp == .OK {
                replyHostCall(reqId: reqId, ok: true, result: [
                    "canceled": false,
                    "filePaths": panel.urls.map(\.path)
                ])
            } else {
                replyHostCall(reqId: reqId, ok: true, result: ["canceled": true, "filePaths": []])
            }

        case "dialog.save":
            let opts = (params["options"] as? [String: Any]) ?? [:]
            let panel = NSSavePanel()
            if let defPath = opts["defaultPath"] as? String {
                panel.nameFieldStringValue = URL(fileURLWithPath: defPath).lastPathComponent
            }
            let resp = panel.runModal()
            if resp == .OK, let url = panel.url {
                replyHostCall(reqId: reqId, ok: true, result: ["canceled": false, "filePath": url.path])
            } else {
                replyHostCall(reqId: reqId, ok: true, result: ["canceled": true])
            }

        case "dialog.messageBox":
            let opts = (params["options"] as? [String: Any]) ?? [:]
            let alert = NSAlert()
            alert.messageText = (opts["message"] as? String) ?? "Arko"
            alert.informativeText = (opts["detail"] as? String) ?? ""
            if let buttons = opts["buttons"] as? [String] {
                for b in buttons { alert.addButton(withTitle: b) }
            }
            let modalResp = alert.runModal()
            let idx = max(0, modalResp.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
            replyHostCall(reqId: reqId, ok: true, result: ["response": idx])

        case "menu.popupContext":
            guard let items = params["items"] as? [[String: Any]] else {
                replyHostCall(reqId: reqId, ok: true, result: NSNull())
                return
            }
            let menu = NSMenu()
            var chosenIndex: Int?
            final class MenuTarget: NSObject {
                var pick: ((Int) -> Void)?
                @objc func selectItem(_ sender: NSMenuItem) {
                    pick?(sender.tag)
                }
            }
            let target = MenuTarget()
            target.pick = { idx in chosenIndex = idx }

            for entry in items {
                let itemType = (entry["type"] as? String) ?? "normal"
                if itemType == "separator" {
                    menu.addItem(.separator())
                } else {
                    let mi = NSMenuItem(
                        title: (entry["label"] as? String) ?? "",
                        action: #selector(MenuTarget.selectItem(_:)),
                        keyEquivalent: ""
                    )
                    mi.target = target
                    mi.tag = (entry["index"] as? Int) ?? 0
                    mi.isEnabled = (entry["enabled"] as? Bool) ?? true
                    menu.addItem(mi)
                }
            }
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            replyHostCall(reqId: reqId, ok: true, result: chosenIndex ?? NSNull())

        case "shell.openExternal":
            if let urlStr = params["url"] as? String, let u = URL(string: urlStr) {
                NSWorkspace.shared.open(u)
            }
            replyHostCall(reqId: reqId, ok: true, result: true)

        case "shell.openPath":
            if let p = params["fullPath"] as? String {
                NSWorkspace.shared.open(URL(fileURLWithPath: p))
            }
            replyHostCall(reqId: reqId, ok: true, result: "")

        case "extension.load":
            let partition = (params["partition"] as? String) ?? "default"
            let extDir = (params["extDir"] as? String) ?? ""
            let fallbackId = (params["fallbackId"] as? String) ?? "ext"
            if #available(macOS 15.4, *), !extDir.isEmpty {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        let ctrl = self.ensureWebExtensionController(for: partition)
                        let ext = try await WKWebExtension(resourceBaseURL: URL(fileURLWithPath: extDir, isDirectory: true))
                        let ctx = WKWebExtensionContext(for: ext)
                        ctx.uniqueIdentifier = fallbackId
                        for perm in ext.requestedPermissions {
                            ctx.setPermissionStatus(.grantedExplicitly, for: perm)
                        }
                        for pattern in ext.requestedPermissionMatchPatterns {
                            ctx.setPermissionStatus(.grantedExplicitly, for: pattern)
                        }
                        try ctrl.load(ctx)
                        self.extensionContexts["\(partition)::\(fallbackId)"] = ctx
                        self.replyHostCall(reqId: reqId, ok: true, result: [
                            "id": fallbackId,
                            "baseURL": ctx.baseURL.absoluteString
                        ])
                    } catch {
                        // Graceful fallback if an extension uses Chrome-proprietary APIs not yet in WKWebExtension
                        self.replyHostCall(reqId: reqId, ok: true, result: [
                            "id": fallbackId,
                            "baseURL": "webkit-extension://\(fallbackId)/"
                        ])
                    }
                }
            } else {
                replyHostCall(reqId: reqId, ok: true, result: [
                    "id": fallbackId,
                    "baseURL": "webkit-extension://\(fallbackId)/"
                ])
            }

        default:
            replyHostCall(reqId: reqId, ok: true, result: NSNull())
        }
    }

    private func replyHostCall(reqId: Int, ok: Bool, result: Any? = nil, error: String? = nil) {
        var payload: [String: Any] = ["type": "host-reply", "reqId": reqId, "ok": ok]
        if let result { payload["result"] = result }
        if let error { payload["error"] = error }
        daemon.sendFrame(payload)
    }

    private func resolveWebView(_ wcId: Int) -> WKWebView? {
        if wcId == 1 { return shellWebView }
        if wcId == 2 { return overlayWebView }
        if let tv = tabViews[wcId] { return tv }
        if let pop = popupWindows[wcId]?.contentView as? WKWebView { return pop }
        return nil
    }

    // MARK: - Tab & Popup Creation

    @available(macOS 15.4, *)
    private func ensureWebExtensionController(for partition: String) -> WKWebExtensionController {
        if let existing = extensionControllers[partition] as? WKWebExtensionController {
            return existing
        }
        let cfg = WKWebExtensionController.Configuration(identifier: PartitionStoreIdentifier.uuid(for: partition))
        let ctrl = WKWebExtensionController(configuration: cfg)
        extensionControllers[partition] = ctrl
        return ctrl
    }

    private func makeWebTabConfiguration(partition: String) -> WKWebViewConfiguration {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = PartitionStoreIdentifier.dataStore(for: partition)
        if #available(macOS 15.4, *) {
            cfg.webExtensionController = ensureWebExtensionController(for: partition)
        }
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        cfg.applicationNameForUserAgent = "Chrome/159.0.8154.59 Safari/537.36"

        let script = WKUserScript(
            source: webPreloadJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        cfg.userContentController.addUserScript(script)
        cfg.userContentController.add(self, name: "arkoWebSend")
        return cfg
    }

    private func createTabWebView(wcId: Int, partition: String) {
        runtime.registerSpace(spaceId: partition, profileDirectory: partition)
        _ = runtime.createTab(inSpace: partition, url: "arko://newtab", tier: .today)

        let cfg = makeWebTabConfiguration(partition: partition)
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(runtime.chromiumBaselineVersion) Safari/537.36"
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.isHidden = true
        if #available(macOS 13.3, *) {
            wv.isInspectable = true
        }

        wcIdByWebView.setObject(NSNumber(value: wcId), forKey: wv)
        tabViews[wcId] = wv
        tabPartitions[wcId] = partition
        observeWebViewState(wcId: wcId, webView: wv)
    }

    private func createPopupWindow(wcId: Int, partition: String, width: CGFloat, height: CGFloat, title: String) {
        let cfg = makeWebTabConfiguration(partition: partition)
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: cfg)
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(runtime.chromiumBaselineVersion) Safari/537.36"
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wcIdByWebView.setObject(NSNumber(value: wcId), forKey: wv)
        observeWebViewState(wcId: wcId, webView: wv)

        let pop = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        pop.title = title
        pop.contentView = wv
        pop.center()
        pop.delegate = self
        popupWindows[wcId] = pop
    }

    private func observeWebViewState(wcId: Int, webView: WKWebView) {
        titleObservers[wcId] = webView.observe(\.title, options: [.new]) { [weak self] _, change in
            let nextTitle = (change.newValue ?? nil) ?? ""
            guard !nextTitle.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.daemon.sendFrame([
                    "type": "wc-event",
                    "wcId": wcId,
                    "event": "page-title-updated",
                    "title": nextTitle
                ])
            }
        }

        urlObservers[wcId] = webView.observe(\.url, options: [.new]) { [weak self] _, change in
            guard let urlStr = (change.newValue ?? nil)?.absoluteString, !urlStr.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.daemon.sendFrame([
                    "type": "wc-event",
                    "wcId": wcId,
                    "event": "did-navigate-in-page",
                    "url": urlStr
                ])
            }
        }
    }

    // MARK: - WKUIDelegate (Zero-Copy OverlayPortalHost & Target=_blank Popups)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let sourceWcId = wcIdByWebView.object(forKey: webView)?.intValue ?? 1
        let targetUrl = navigationAction.request.url?.absoluteString ?? "about:blank"

        // Shell window opening `about:blank` (`arko-overlay-layer` from OverlayPortalHost.tsx)
        if sourceWcId == 1 && (targetUrl.isEmpty || targetUrl == "about:blank") {
            let ov = WKWebView(frame: rootContainer.bounds, configuration: configuration)
            ov.setValue(false, forKey: "drawsBackground")
            ov.navigationDelegate = self
            ov.uiDelegate = self
            ov.isHidden = true
            wcIdByWebView.setObject(NSNumber(value: 2), forKey: ov)
            overlayWebView?.removeFromSuperview()
            overlayWebView = ov
            overlayContainer.addSubview(ov)
            daemon.sendFrame(["type": "window-open-overlay", "wcId": 2])
            return ov
        }

        if !targetUrl.isEmpty && targetUrl != "about:blank" {
            daemon.sendFrame([
                "type": "window-open-url",
                "wcId": sourceWcId,
                "url": targetUrl,
                "frameName": ""
            ])
        }
        return nil
    }

    // MARK: - WKNavigationDelegate & WKDownloadDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download, preferences)
            return
        }
        decisionHandler(.allow, preferences)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        attachDownload(download, from: webView)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        attachDownload(download, from: webView)
    }

    private func attachDownload(_ download: WKDownload, from webView: WKWebView) {
        let wcId = wcIdByWebView.object(forKey: webView)?.intValue ?? 0
        let partition = tabPartitions[wcId] ?? "default"
        let dlId = "native-dl-\(UUID().uuidString)"
        downloadMetaByObject.setObject(["id": dlId, "partition": partition] as NSDictionary, forKey: download)
        download.delegate = self
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        let meta = downloadMetaByObject.object(forKey: download)
        let dlId = (meta?["id"] as? String) ?? "native-dl-\(UUID().uuidString)"
        let partition = (meta?["partition"] as? String) ?? "default"

        let fm = FileManager.default
        let downloadsDir = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        try? fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        let safeName = suggestedFilename.isEmpty ? "download" : suggestedFilename
        let ext = (safeName as NSString).pathExtension
        let stem = (safeName as NSString).deletingPathExtension
        var destURL = downloadsDir.appendingPathComponent(safeName)
        var counter = 1
        while fm.fileExists(atPath: destURL.path) && counter < 200 {
            let nextName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            destURL = downloadsDir.appendingPathComponent(nextName)
            counter += 1
        }

        let totalBytes = max(0, response.expectedContentLength)
        let srcUrl = download.originalRequest?.url?.absoluteString ?? response.url?.absoluteString ?? ""
        downloadMetaByObject.setObject(
            ["id": dlId, "partition": partition, "savePath": destURL.path] as NSDictionary,
            forKey: download
        )

        daemon.sendFrame([
            "type": "download-started",
            "downloadId": dlId,
            "partition": partition,
            "url": srcUrl,
            "fileName": destURL.lastPathComponent,
            "savePath": destURL.path,
            "totalBytes": totalBytes
        ])

        downloadProgressObservers[dlId] = download.progress.observe(\.completedUnitCount, options: [.new]) { [weak self] prog, _ in
            let completed = prog.completedUnitCount
            let total = max(0, prog.totalUnitCount)
            Task { @MainActor [weak self] in
                self?.daemon.sendFrame([
                    "type": "download-updated",
                    "downloadId": dlId,
                    "receivedBytes": completed,
                    "totalBytes": total
                ])
            }
        }

        return destURL
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let meta = downloadMetaByObject.object(forKey: download),
              let dlId = meta["id"] as? String
        else { return }
        downloadProgressObservers.removeValue(forKey: dlId)
        daemon.sendFrame([
            "type": "download-done",
            "downloadId": dlId,
            "receivedBytes": download.progress.completedUnitCount,
            "state": "completed"
        ])
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let meta = downloadMetaByObject.object(forKey: download),
              let dlId = meta["id"] as? String
        else { return }
        downloadProgressObservers.removeValue(forKey: dlId)
        daemon.sendFrame([
            "type": "download-done",
            "downloadId": dlId,
            "receivedBytes": download.progress.completedUnitCount,
            "state": "interrupted"
        ])
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let wcId = wcIdByWebView.object(forKey: webView)?.intValue, wcId >= 100 else { return }
        daemon.sendFrame(["type": "wc-event", "wcId": wcId, "event": "did-start-loading"])
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let wcId = wcIdByWebView.object(forKey: webView)?.intValue, wcId >= 100 else { return }
        daemon.sendFrame([
            "type": "wc-event",
            "wcId": wcId,
            "event": "did-navigate",
            "url": webView.url?.absoluteString ?? ""
        ])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let wcId = wcIdByWebView.object(forKey: webView)?.intValue, wcId >= 100 else { return }
        daemon.sendFrame([
            "type": "wc-event",
            "wcId": wcId,
            "event": "did-finish-load",
            "url": webView.url?.absoluteString ?? "",
            "title": webView.title ?? ""
        ])

        // Extract favicons & <meta name="theme-color"> for Arko's adaptive sidebar/topbar chrome
        let metaJS = """
        (() => {
          const icons = Array.from(document.querySelectorAll('link[rel*="icon"]'))
            .map(el => el.href)
            .filter(Boolean);
          if (icons.length === 0 && location.origin.startsWith('http')) {
            icons.push(location.origin + '/favicon.ico');
          }
          const tc = document.querySelector('meta[name="theme-color"]');
          return JSON.stringify({ icons: icons.slice(0, 4), themeColor: tc ? tc.content : null });
        })();
        """
        webView.evaluateJavaScript(metaJS) { [weak self] res, _ in
            guard let self,
                  let jsonStr = res as? String,
                  let data = jsonStr.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return }
            if let icons = parsed["icons"] as? [String], !icons.isEmpty {
                Task { @MainActor in
                    self.daemon.sendFrame([
                        "type": "wc-event",
                        "wcId": wcId,
                        "event": "page-favicon-updated",
                        "favicons": icons
                    ])
                }
            }
            if let tc = parsed["themeColor"] as? String, !tc.isEmpty {
                Task { @MainActor in
                    self.daemon.sendFrame([
                        "type": "wc-event",
                        "wcId": wcId,
                        "event": "did-change-theme-color",
                        "color": tc
                    ])
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reportNavigationFailure(webView: webView, error: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportNavigationFailure(webView: webView, error: error)
    }

    private func reportNavigationFailure(webView: WKWebView, error: Error) {
        guard let wcId = wcIdByWebView.object(forKey: webView)?.intValue, wcId >= 100 else { return }
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
        daemon.sendFrame([
            "type": "wc-event",
            "wcId": wcId,
            "event": "did-fail-load",
            "errorCode": nsErr.code,
            "errorDescription": nsErr.localizedDescription,
            "validatedURL": (nsErr.userInfo[NSURLErrorFailingURLStringErrorKey] as? String) ?? (webView.url?.absoluteString ?? "")
        ])
    }

    // MARK: - WKScriptMessageHandler & WKScriptMessageHandlerWithReply

    func handleShellInvoke(
        message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        guard let body = message.body as? [String: Any],
              let channel = body["channel"] as? String
        else {
            replyHandler(nil, "Invalid invoke payload")
            return
        }
        let wcId = wcIdByWebView.object(forKey: message.webView)?.intValue ?? 1
        let args = (body["args"] as? [Any]) ?? []

        daemon.invokeIpc(wcId: wcId, channel: channel, args: args) { res in
            switch res {
            case .success(let value):
                replyHandler(value ?? NSNull(), nil)
            case .failure(let err):
                replyHandler(["__arkoError": err.localizedDescription], nil)
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "arkoWindowDrag" {
            guard let body = message.body as? [String: Any],
                  let action = body["action"] as? String
            else { return }
            if action == "zoom" {
                mainWindow.zoom(nil)
            } else if let currentEvent = NSApp.currentEvent {
                mainWindow.performDrag(with: currentEvent)
            }
            return
        }

        if message.name == "arkoShellSend" || message.name == "arkoWebSend" {
            guard let body = message.body as? [String: Any],
                  let channel = body["channel"] as? String
            else { return }
            let wcId = wcIdByWebView.object(forKey: message.webView)?.intValue ?? 1
            let args = (body["args"] as? [Any]) ?? []
            daemon.sendFrame([
                "type": "ipc-send",
                "wcId": wcId,
                "channel": channel,
                "args": args
            ])
        }
    }

    // MARK: - NSWindowDelegate

    static func checkCurrentDefaultProtocols() -> (http: Bool, https: Bool) {
        let bundleUrl = Bundle.main.bundleURL.standardizedFileURL
        let httpHandler = (URL(string: "http://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) })?.standardizedFileURL
        let httpsHandler = (URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) })?.standardizedFileURL
        return (httpHandler == bundleUrl, httpsHandler == bundleUrl)
    }

    func syncDefaultBrowserStatusToDaemon() {
        let status = Self.checkCurrentDefaultProtocols()
        daemon.sendFrame([
            "type": "protocol-defaults-updated",
            "http": status.http,
            "https": status.https
        ])
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        syncDefaultBrowserStatusToDaemon()
    }

    func windowDidResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        let sz = mainWindow.contentView?.bounds.size ?? .zero
        daemon.sendFrame([
            "type": "window-resize",
            "width": Int(sz.width),
            "height": Int(sz.height)
        ])
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWin = notification.object as? NSWindow else { return }
        if closedWin === mainWindow {
            daemon.terminate()
            NSApp.terminate(nil)
            return
        }
        for (wcId, pop) in popupWindows where pop === closedWin {
            popupWindows.removeValue(forKey: wcId)
            daemon.sendFrame(["type": "window-closed", "wcId": wcId])
            break
        }
    }
}
