import AppKit
import CEFBridgeObjC
import Foundation
import ArkoBrowserCore

// MARK: - Route A Pure `CEF_RUNTIME_STYLE_CHROME` Multi-Process WebSurfaceBackend

struct ExportedCefCookieRecord: Sendable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let secure: Bool
    let httpOnly: Bool
    let sameSite: Int32
    let isHostOnly: Bool
    let expiresMs: Int64
}

@MainActor
final class CEFWebSurfaceHandleImpl: WebSurfaceHandle {
    var tabId: String
    let partition: String
    let activeBackendKind: WebSurfaceBackendKind = .embeddedCEF
    let isShadowAgentSurface: Bool
    fileprivate weak var backend: CEFWebSurfaceBackend?
    fileprivate var rawSurface: ArkoCefSurfaceRef?

    private let fallbackEmptyView = NSView(frame: .zero)
    private var isDarkTheme: Bool
    private var currentLanguage: String
    private var selectionToolbarEnabled: Bool
    private var isPinnedContext: Bool = false
    private var appliedAudioMuted: Bool = false
    fileprivate var preconnectedOrigins = Set<String>()

    private(set) var currentURL: String = ""
    private(set) var currentTitle: String = ""
    private(set) var canGoBack: Bool = false
    private(set) var canGoForward: Bool = false
    private(set) var isLoading: Bool = false
    private(set) var estimatedProgress: Double = 0.0

    var nativeView: NSView {
        if let rawSurface, let ptr = arko_cef_surface_get_nsview(rawSurface) {
            return Unmanaged<NSView>.fromOpaque(ptr).takeUnretainedValue()
        }
        return fallbackEmptyView
    }

    var pageZoom: CGFloat {
        get {
            guard let rawSurface else { return 1.0 }
            return CGFloat(arko_cef_surface_get_zoom_factor(rawSurface))
        }
        set {
            guard let rawSurface else { return }
            arko_cef_surface_set_zoom_factor(rawSurface, Double(max(0.5, min(2.5, newValue))))
        }
    }

    init(
        tabId: String,
        partition: String,
        initialURL: String = "about:blank",
        backend: CEFWebSurfaceBackend,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool,
        isPinnedTab: Bool = false,
        isShadowAgent: Bool = false
    ) {
        self.tabId = tabId
        self.partition = partition
        self.backend = backend
        self.isDarkTheme = isDark
        self.currentLanguage = language
        self.selectionToolbarEnabled = isShadowAgent ? false : selectionToolbarEnabled
        self.isPinnedContext = isShadowAgent ? false : isPinnedTab
        self.isShadowAgentSurface = isShadowAgent
        let resolvedInitial = initialURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "about:blank" : initialURL
        self.currentURL = resolvedInitial == "about:blank" ? "" : resolvedInitial

        let script = WebPageAgentScript.source(
            language: language,
            isDark: isDark,
            selectionToolbarEnabled: isShadowAgent ? false : selectionToolbarEnabled,
            isPinnedTab: self.isPinnedContext,
            isShadowAgent: isShadowAgent
        )
        self.rawSurface = tabId.withCString { cTab in
            partition.withCString { cPart in
                resolvedInitial.withCString { cUrl in
                    script.withCString { cScript in
                        arko_cef_surface_create_ex(cTab, cPart, cUrl, cScript, isDark, isShadowAgent)
                    }
                }
            }
        }
    }

    func rebind(tabId newTabId: String) {
        let prevId = self.tabId
        self.tabId = newTabId
        backend?.rebindActiveHandle(from: prevId, to: newTabId, handle: self)
        guard let rawSurface else { return }
        newTabId.withCString { cTab in
            arko_cef_surface_rebind_tab_id(rawSurface, cTab)
        }
    }

    func setPinnedNavigationContext(_ isPinnedOrFavorite: Bool) {
        guard isPinnedContext != isPinnedOrFavorite else { return }
        isPinnedContext = isPinnedOrFavorite
        guard let rawSurface else { return }
        let updatedBootstrap = WebPageAgentScript.source(
            language: currentLanguage,
            isDark: isDarkTheme,
            selectionToolbarEnabled: selectionToolbarEnabled,
            isPinnedTab: isPinnedContext,
            isShadowAgent: isShadowAgentSurface
        )
        updatedBootstrap.withCString { cScript in
            arko_cef_surface_set_bootstrap_script(rawSurface, cScript)
        }
        let flag = isPinnedOrFavorite ? "true" : "false"
        let js = "globalThis.$arko && globalThis.$arko.updateOverlayConfig({isPinnedTab:\(flag)});"
        js.withCString { cJs in
            arko_cef_surface_execute_js(rawSurface, cJs)
        }
    }

    fileprivate func recordTitle(_ title: String) {
        currentTitle = title
    }

    fileprivate func recordURL(_ url: String, canGoBack: Bool, canGoForward: Bool) {
        if url == "about:blank" && !currentURL.isEmpty && currentURL != "about:blank" {
            self.canGoBack = canGoBack
            self.canGoForward = canGoForward
            return
        }
        currentURL = url
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
    }

    fileprivate func recordLoading(_ loading: Bool, progress: Double, canGoBack: Bool, canGoForward: Bool) {
        isLoading = loading
        estimatedProgress = progress
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
    }

    private var didExplicitlyLoadInitialURL: Bool = false

    fileprivate func startInitialLoadFromWarmPool(url: String) {
        guard let rawSurface, !url.isEmpty, url != "about:blank" else { return }
        didExplicitlyLoadInitialURL = false
        currentURL = url
        preconnectedOrigins.removeAll()
        url.withCString { cUrl in
            arko_cef_surface_load_url(rawSurface, cUrl)
        }
    }

    func load(url: String) {
        guard let rawSurface, !url.isEmpty else { return }
        if !didExplicitlyLoadInitialURL && currentURL == url && url != "about:blank" {
            didExplicitlyLoadInitialURL = true
            return
        }
        didExplicitlyLoadInitialURL = true
        currentURL = url
        preconnectedOrigins.removeAll()
        url.withCString { cUrl in
            arko_cef_surface_load_url(rawSurface, cUrl)
        }
    }

    func goBack() {
        guard let rawSurface else { return }
        arko_cef_surface_go_back(rawSurface)
    }

    func goForward() {
        guard let rawSurface else { return }
        arko_cef_surface_go_forward(rawSurface)
    }

    func reload() {
        guard let rawSurface else { return }
        arko_cef_surface_reload(rawSurface)
    }

    func stopLoading() {
        guard let rawSurface else { return }
        arko_cef_surface_stop_loading(rawSurface)
    }

    func focusResponder(in window: NSWindow?) {
        guard !isShadowAgentSurface else { return }
        if let window {
            window.makeFirstResponder(nativeView)
        }
        if let rawSurface {
            arko_cef_surface_focus(rawSurface)
        }
    }

    func setAudioMuted(_ muted: Bool) {
        guard appliedAudioMuted != muted else { return }
        appliedAudioMuted = muted
        guard let rawSurface else { return }
        arko_cef_surface_set_audio_muted(rawSurface, muted)
    }

    func applyAdTrackerBlocking(enabled: Bool, disabledDomains: [String]) {
        backend?.updateGlobalAdBlockRules(enabled: enabled, disabledDomains: disabledDomains)
    }

    func applyTheme(isDark: Bool, language: String, selectionToolbarEnabled: Bool) {
        let effectiveSelection = isShadowAgentSurface ? false : selectionToolbarEnabled
        guard self.isDarkTheme != isDark ||
            self.currentLanguage != language ||
            self.selectionToolbarEnabled != effectiveSelection
        else { return }
        self.isDarkTheme = isDark
        self.currentLanguage = language
        self.selectionToolbarEnabled = effectiveSelection
        guard let rawSurface else { return }
        arko_cef_surface_set_dark_theme(rawSurface, isDark)
        let updatedBootstrap = WebPageAgentScript.source(
            language: language,
            isDark: isDark,
            selectionToolbarEnabled: effectiveSelection,
            isPinnedTab: isPinnedContext,
            isShadowAgent: isShadowAgentSurface
        )
        updatedBootstrap.withCString { cScript in
            arko_cef_surface_set_bootstrap_script(rawSurface, cScript)
        }
        let langEscaped = language == "en" ? "en" : "zh-CN"
        let pinnedBool = isPinnedContext ? "true" : "false"
        let js = "globalThis.$arko && globalThis.$arko.updateOverlayConfig({isDark:\(isDark ? "true" : "false"),lang:'\(langEscaped)',selectionEnabled:\(effectiveSelection ? "true" : "false"),isPinnedTab:\(pinnedBool)});"
        js.withCString { cJs in
            arko_cef_surface_execute_js(rawSurface, cJs)
        }
    }

    func findInPage(_ query: String, forward: Bool) async -> Bool {
        let detailed = await findInPageDetailed(query, forward: forward)
        return detailed.found
    }

    func findInPageDetailed(_ query: String, forward: Bool) async -> FindInPageResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawSurface, let backend, !tabId.isEmpty else {
            return FindInPageResult(found: false, matchCount: 0, activeOrdinal: 0)
        }
        if trimmed.isEmpty {
            arko_cef_surface_stop_finding(rawSurface, true)
            backend.resetFindQuery(for: tabId)
            return FindInPageResult(found: false, matchCount: 0, activeOrdinal: 0)
        }
        return await backend.performFindDetailed(on: rawSurface, tabId: tabId, query: trimmed, forward: forward)
    }

    func clearFindSelection() {
        backend?.resetFindQuery(for: tabId)
        guard let rawSurface else { return }
        arko_cef_surface_stop_finding(rawSurface, true)
    }

    func printPage() {
        guard let rawSurface, !isShadowAgentSurface else { return }
        arko_cef_surface_print(rawSurface)
    }

    func openDevTools() {
        guard let rawSurface else { return }
        arko_cef_surface_open_devtools(rawSurface)
    }

    func evaluateJavaScriptString(_ script: String) async throws -> String {
        guard let rawSurface, let backend else { return "" }
        return try await backend.evaluateJS(on: rawSurface, script: script, isolatedWorld: false)
    }

    func evaluateIsolatedJavaScript(_ script: String) async throws -> String {
        guard let rawSurface, let backend else { return "" }
        return try await backend.evaluateJS(on: rawSurface, script: script, isolatedWorld: true)
    }

    func captureStructuredNetworkPayloads() async -> [CapturedNetworkAPIPayload] {
        guard let rawSurface else { return [] }
        guard let cJson = arko_cef_surface_export_network_apis_json(rawSurface) else {
            return []
        }
        defer { arko_cef_free_utf8(cJson) }
        let jsonStr = String(cString: cJson)
        guard let data = jsonStr.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            return []
        }
        return arr.compactMap { item in
            guard let url = item["url"] as? String,
                  let body = item["bodyPreview"] as? String,
                  !url.isEmpty
            else { return nil }
            let method = (item["method"] as? String) ?? "GET"
            let status = (item["status"] as? Int) ?? 200
            let mime = (item["mimeType"] as? String) ?? "application/json"
            return CapturedNetworkAPIPayload(
                url: url,
                method: method,
                status: status,
                mimeType: mime,
                bodyPreview: body
            )
        }
    }

    func captureSemanticData() async -> CapturedPageSemanticData {
        var axExcerpt = ""
        var axNodes: [(id: Int32, role: String, label: String, value: String, interactive: Bool, editable: Bool)] = []

        if let rawSurface, let backend {
            let axJson = await backend.captureAXSnapshot(on: rawSurface)
            if let data = axJson.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (obj["ok"] as? Bool) == true {
                axExcerpt = (obj["excerpt"] as? String) ?? ""
                let rawNodes = (obj["nodes"] as? [[String: Any]]) ?? []
                axNodes = rawNodes.enumerated().map { idx, dict in
                    (
                        id: Int32((dict["id"] as? Int) ?? (idx + 1)),
                        role: (dict["role"] as? String) ?? "element",
                        label: (dict["label"] as? String) ?? "",
                        value: (dict["value"] as? String) ?? "",
                        interactive: (dict["interactive"] as? Bool) ?? true,
                        editable: (dict["editable"] as? Bool) ?? false
                    )
                }
            }
        }

        if !axNodes.isEmpty || !axExcerpt.isEmpty {
            let selOnly = (try? await evaluateIsolatedJavaScript(
                "((window.getSelection&&window.getSelection().toString())||'').trim().slice(0,2000)"
            )) ?? ""
            return CapturedPageSemanticData(
                selectedText: selOnly,
                excerpt: axExcerpt,
                nodes: axNodes
            )
        }

        let jsSnapshotRaw = (try? await evaluateIsolatedJavaScript(
            "globalThis.$arko ? globalThis.$arko.capturePageSnapshot() : JSON.stringify({selectedText:(window.getSelection&&window.getSelection().toString())||'',excerpt:'',nodes:[]})"
        )) ?? "{}"

        var jsSelected = ""
        var jsExcerpt = ""
        var jsNodes: [(id: Int32, role: String, label: String, value: String, interactive: Bool, editable: Bool)] = []

        if let data = jsSnapshotRaw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            jsSelected = (obj["selectedText"] as? String) ?? ""
            jsExcerpt = (obj["excerpt"] as? String) ?? ""
            let rawNodes = (obj["nodes"] as? [[String: Any]]) ?? []
            jsNodes = rawNodes.enumerated().map { idx, dict in
                (
                    id: Int32((dict["id"] as? Int) ?? (idx + 1)),
                    role: (dict["role"] as? String) ?? "element",
                    label: (dict["label"] as? String) ?? "",
                    value: (dict["value"] as? String) ?? "",
                    interactive: (dict["interactive"] as? Bool) ?? true,
                    editable: (dict["editable"] as? Bool) ?? false
                )
            }
        }

        return CapturedPageSemanticData(
            selectedText: jsSelected,
            excerpt: !axExcerpt.isEmpty ? axExcerpt : jsExcerpt,
            nodes: !axNodes.isEmpty ? axNodes : jsNodes
        )
    }

    func extractReaderArticle() async -> ExtractedReaderPayload? {
        guard let rawJson = try? await evaluateIsolatedJavaScript("globalThis.$arko ? globalThis.$arko.extractReader() : '{}'"),
              let data = rawJson.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["ok"] as? Bool) == true,
              let content = obj["content"] as? String,
              !content.isEmpty
        else {
            return nil
        }
        return ExtractedReaderPayload(
            title: (obj["title"] as? String) ?? currentTitle,
            url: (obj["url"] as? String) ?? currentURL,
            content: content
        )
    }

    func queryEditableTarget() async -> EditableTargetSnapshot? {
        guard let rawJson = try? await evaluateIsolatedJavaScript("globalThis.$arko ? globalThis.$arko.queryEditableTarget() : '{}'"),
              let data = rawJson.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["ok"] as? Bool) == true
        else {
            return nil
        }
        let x = (obj["anchorX"] as? Double) ?? Double((obj["anchorX"] as? Int) ?? 0)
        let y = (obj["anchorY"] as? Double) ?? Double((obj["anchorY"] as? Int) ?? 0)
        let w = (obj["anchorW"] as? Double) ?? Double((obj["anchorW"] as? Int) ?? 0)
        let h = (obj["anchorH"] as? Double) ?? Double((obj["anchorH"] as? Int) ?? 0)
        let rect = (w > 4 && h > 4) ? NSRect(x: x, y: y, width: w, height: h) : nil
        return EditableTargetSnapshot(
            currentText: (obj["currentText"] as? String) ?? "",
            selectedText: (obj["selectedText"] as? String) ?? "",
            placeholder: (obj["placeholder"] as? String) ?? "",
            viewportRect: rect
        )
    }

    func applyInlineText(_ text: String, mode: String) async -> Bool {
        guard let jsonArg = try? JSONSerialization.data(withJSONObject: [text, mode]),
              let arrStr = String(data: jsonArg, encoding: .utf8)
        else { return false }
        let code = "(() => { const [t, m] = \(arrStr); return globalThis.$arko ? globalThis.$arko.applyInlineText(t, m) : false; })()"
        let out = (try? await evaluateIsolatedJavaScript(code)) ?? "false"
        return out == "true"
    }

    func executeAgentAction(action: String, refId: Int?, value: String?, pressEnter: Bool) async -> Bool {
        if let rawSurface, let backend {
            let cdpOutcome = await backend.executeAXAction(
                on: rawSurface,
                action: action,
                refId: Int32(refId ?? -1),
                value: value ?? "",
                pressEnter: pressEnter
            )
            if cdpOutcome.ok {
                return true
            }
            if cdpOutcome.detail == "blocked_sensitive_ax_node" {
                return false
            }
        }

        let payload: [String: Any] = [
            "act": action,
            "ref": refId ?? -1,
            "val": value ?? "",
            "enter": pressEnter
        ]
        guard let jsonArg = try? JSONSerialization.data(withJSONObject: payload),
              let argStr = String(data: jsonArg, encoding: .utf8)
        else { return false }
        let code = "(() => { const p = \(argStr); return globalThis.$arko ? globalThis.$arko.executeAgentAction(p.act, p.ref, p.val, p.enter) : false; })()"
        let out = (try? await evaluateIsolatedJavaScript(code)) ?? "false"
        return out == "true"
    }

    func teardown() {
        backend?.unregisterSurface(tabId: tabId)
        if let surf = rawSurface {
            rawSurface = nil
            arko_cef_surface_destroy(surf)
        }
    }

    func syncGeometry() {
        guard let rawSurface else { return }
        arko_cef_surface_sync_geometry(rawSurface)
    }

    func captureViewportPNG() async -> Data? {
        guard let rawSurface, let backend else { return nil }
        return await backend.captureScreenshotPNG(on: rawSurface)
    }
}

@MainActor
final class CEFWebSurfaceBackend: WebSurfaceBackend {
    let kind: WebSurfaceBackendKind = .embeddedCEF
    weak var delegate: WebSurfaceEventsDelegate?

    private var activeHandles: [String: CEFWebSurfaceHandleImpl] = [:]
    private var warmPoolByPartition: [String: CEFWebSurfaceHandleImpl] = [:]
    private var nextEvalRequestId: Int64 = 1
    private var pendingEvals: [Int64: CheckedContinuation<String, Error>] = [:]
    private var pendingAxSnapshots: [Int64: CheckedContinuation<String, Never>] = [:]
    private var pendingScreenshots: [Int64: CheckedContinuation<Data?, Never>] = [:]
    private var pendingAxActions: [Int64: CheckedContinuation<(ok: Bool, detail: String), Never>] = [:]
    private var pendingCookieExports: [Int64: CheckedContinuation<String, Never>] = [:]
    private var pendingCookieFlushes: [Int64: CheckedContinuation<Bool, Never>] = [:]
    private var nextFindGeneration: UInt64 = 1
    private var pendingFinds: [String: (generation: UInt64, cont: CheckedContinuation<FindInPageResult, Never>)] = [:]
    private var lastFindQueryByTab: [String: String] = [:]
    private var appliedAdBlockSignature: String = ""

    static var sharedActiveInstance: CEFWebSurfaceBackend?

    init?(chromiumBaselineVersion: String, language: String, autoloadExtensionPathsCSV: String = "") {
        guard arko_cef_is_framework_bundled() else {
            return nil
        }

        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let rootCacheURL = appSupport
            .appendingPathComponent("Arko", isDirectory: true)
            .appendingPathComponent("CEFUserData", isDirectory: true)
        try? fm.createDirectory(at: rootCacheURL, withIntermediateDirectories: true)

        // Apply any staged `Login Data` / `Local Storage` / `IndexedDB` migrations before `CefInitialize` locks profiles!
        ArkoNativeImporter.applyPendingCefProfileMigrations(cefUserDataRoot: rootCacheURL)

        if !autoloadExtensionPathsCSV.isEmpty {
            autoloadExtensionPathsCSV.withCString { cCsv in
                arko_cef_set_autoload_extension_paths(cCsv)
            }
        }

        CEFWebSurfaceBackend.sharedActiveInstance = self

        var cbs = ArkoCefCallbacks()
        cbs.context = Unmanaged.passUnretained(self).toOpaque()

        cbs.on_title_change = { ctx, cTabId, cTitle in
            guard let ctx, let cTabId, let cTitle else { return }
            let tabId = String(cString: cTabId)
            let title = String(cString: cTitle)
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                backend.activeHandles[tabId]?.recordTitle(title)
                backend.delegate?.surface(tabId, didUpdateTitle: title)
            }
        }

        cbs.on_url_change = { ctx, cTabId, cUrl, back, fwd in
            guard let ctx, let cTabId, let cUrl else { return }
            let tabId = String(cString: cTabId)
            let url = String(cString: cUrl)
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                backend.activeHandles[tabId]?.recordURL(url, canGoBack: back, canGoForward: fwd)
                backend.delegate?.surface(tabId, didUpdateURL: url, canGoBack: back, canGoForward: fwd)
            }
        }

        cbs.on_loading_state = { ctx, cTabId, loading, progress, back, fwd in
            guard let ctx, let cTabId else { return }
            let tabId = String(cString: cTabId)
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                backend.activeHandles[tabId]?.recordLoading(loading, progress: progress, canGoBack: back, canGoForward: fwd)
                backend.delegate?.surface(tabId, didUpdateLoading: loading, progress: progress)
            }
        }

        cbs.on_open_new_tab = { ctx, cTabId, cTargetUrl, inBackground in
            guard let ctx, let cTabId, let cTargetUrl else { return }
            let tabId = String(cString: cTabId)
            let targetUrl = String(cString: cTargetUrl)
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                backend.delegate?.surface(tabId, didRequestOpenNewTab: targetUrl, inBackground: inBackground)
            }
        }

        cbs.on_page_bridge_message = { ctx, cTabId, cJson in
            guard let ctx, let cTabId, let cJson else { return }
            let tabId = String(cString: cTabId)
            let jsonText = String(cString: cJson)
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                backend.dispatchPageBridgeJSON(tabId: tabId, jsonText: jsonText)
            }
        }

        cbs.on_download_update = { ctx, cDlId, cName, cPath, received, total, finished, failed in
            guard let ctx, let cDlId, let cName, let cPath else { return }
            let item = DownloadStatusItem(
                id: String(cString: cDlId),
                fileName: String(cString: cName),
                destinationPath: String(cString: cPath),
                receivedBytes: received,
                totalBytes: total,
                isFinished: finished,
                failed: failed
            )
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                backend.delegate?.surfaceDidUpdateDownload(item)
            }
        }

        cbs.on_find_result = { ctx, cTabId, matchCount, activeOrdinal, finalUpdate in
            guard let ctx, let cTabId else { return }
            let tabId = String(cString: cTabId)
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                if finalUpdate, let entry = backend.pendingFinds.removeValue(forKey: tabId) {
                    let count = max(0, Int(matchCount))
                    let ord = count > 0 ? max(1, Int(activeOrdinal)) : 0
                    entry.cont.resume(returning: FindInPageResult(found: count > 0, matchCount: count, activeOrdinal: ord))
                }
            }
        }

        cbs.on_favicon_change = { ctx, cTabId, cIconUrl in
            guard let ctx, let cTabId, let cIconUrl else { return }
            let tabId = String(cString: cTabId)
            let iconUrl = String(cString: cIconUrl)
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                if !iconUrl.isEmpty {
                    backend.delegate?.surface(tabId, didExtractMeta: [iconUrl], themeColor: nil)
                }
            }
        }

        cbs.on_js_eval_result = { ctx, reqId, ok, cRes in
            guard let ctx else { return }
            let text = cRes.map { String(cString: $0) } ?? ""
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                guard let cont = backend.pendingEvals.removeValue(forKey: reqId) else { return }
                if ok {
                    cont.resume(returning: text)
                } else {
                    cont.resume(throwing: NSError(
                        domain: "CEFWebSurfaceBackend",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: text]
                    ))
                }
            }
        }

        cbs.on_ax_snapshot_result = { ctx, reqId, ok, cJson in
            guard let ctx else { return }
            let json = (ok && cJson != nil) ? String(cString: cJson!) : "{}"
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                if let cont = backend.pendingAxSnapshots.removeValue(forKey: reqId) {
                    cont.resume(returning: json)
                }
            }
        }

        cbs.on_ax_action_result = { ctx, reqId, ok, cDetail in
            guard let ctx else { return }
            let detail = cDetail.map { String(cString: $0) } ?? ""
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                if let cont = backend.pendingAxActions.removeValue(forKey: reqId) {
                    cont.resume(returning: (ok: ok, detail: detail))
                }
            }
        }

        cbs.on_cookies_export_result = { ctx, reqId, cJson in
            guard let ctx else { return }
            let json = cJson.map { String(cString: $0) } ?? "[]"
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                if let cont = backend.pendingCookieExports.removeValue(forKey: reqId) {
                    cont.resume(returning: json)
                }
            }
        }

        cbs.on_cookies_flush_result = { ctx, reqId, ok in
            guard let ctx else { return }
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                if let cont = backend.pendingCookieFlushes.removeValue(forKey: reqId) {
                    cont.resume(returning: ok)
                }
            }
        }

        cbs.on_screenshot_result = { ctx, reqId, ok, cBase64 in
            guard let ctx else { return }
            let pngData: Data?
            if ok, let cBase64 {
                let b64 = String(cString: cBase64)
                pngData = Data(base64Encoded: b64, options: .ignoreUnknownCharacters)
            } else {
                pngData = nil
            }
            MainActor.assumeIsolated {
                let backend = Unmanaged<CEFWebSurfaceBackend>.fromOpaque(ctx).takeUnretainedValue()
                if let cont = backend.pendingScreenshots.removeValue(forKey: reqId) {
                    cont.resume(returning: pngData)
                }
            }
        }

        let acceptLang = language == "en" ? "en-US,en" : "zh-CN,zh,en-US,en"
        let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(Self.liveChromiumVersionFallback(chromiumBaselineVersion)) Safari/537.36"

        let ok = rootCacheURL.path.withCString { cCache in
            ua.withCString { cUa in
                acceptLang.withCString { cLang in
                    arko_cef_initialize(cCache, cUa, cLang, cbs)
                }
            }
        }

        if !ok {
            CEFWebSurfaceBackend.sharedActiveInstance = nil
            return nil
        }
    }

    static func liveChromiumVersionFallback(_ fallback: String) -> String {
        if let cVer = arko_cef_runtime_chromium_version() {
            let s = String(cString: cVer)
            if !s.isEmpty && s != "0.0.0.0" {
                return s
            }
        }
        return fallback
    }

    var loadedChromiumVersion: String {
        Self.liveChromiumVersionFallback("156.0.8078.129")
    }

    func acquireSurface(
        tabId: String,
        partition: String,
        initialURL: String = "about:blank",
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool,
        isPinnedTab: Bool = false,
        adBlockEnabled: Bool = true,
        adBlockDisabledDomains: [String] = []
    ) -> WebSurfaceHandle {
        updateGlobalAdBlockRules(enabled: adBlockEnabled, disabledDomains: adBlockDisabledDomains)
        if !tabId.hasPrefix("shadow-"), let warm = warmPoolByPartition.removeValue(forKey: partition) {
            warm.rebind(tabId: tabId)
            warm.setPinnedNavigationContext(isPinnedTab)
            warm.applyTheme(isDark: isDark, language: language, selectionToolbarEnabled: selectionToolbarEnabled)
            activeHandles[tabId] = warm
            if !initialURL.isEmpty && initialURL != "about:blank" {
                warm.startInitialLoadFromWarmPool(url: initialURL)
            }
            return warm
        }

        let handle = CEFWebSurfaceHandleImpl(
            tabId: tabId,
            partition: partition,
            initialURL: initialURL,
            backend: self,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled,
            isPinnedTab: isPinnedTab,
            isShadowAgent: tabId.hasPrefix("shadow-")
        )
        activeHandles[tabId] = handle
        return handle
    }

    func acquireSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) -> WebSurfaceHandle {
        acquireSurface(
            tabId: tabId,
            partition: partition,
            initialURL: initialURL,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled,
            isPinnedTab: false,
            adBlockEnabled: true,
            adBlockDisabledDomains: []
        )
    }

    func acquireShadowSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        isDark: Bool,
        language: String
    ) -> WebSurfaceHandle {
        let shadowId = tabId.hasPrefix("shadow-") ? tabId : "shadow-\(tabId)"
        let handle = CEFWebSurfaceHandleImpl(
            tabId: shadowId,
            partition: partition,
            initialURL: initialURL,
            backend: self,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: false,
            isShadowAgent: true
        )
        activeHandles[shadowId] = handle
        return handle
    }

    func acquireSurface(
        tabId: String,
        partition: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) -> WebSurfaceHandle {
        acquireSurface(
            tabId: tabId,
            partition: partition,
            initialURL: "about:blank",
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
    }

    private var lastPreconnectTimestampByKey: [String: CFAbsoluteTime] = [:]

    func evictWarmPool() {
        for (_, warm) in warmPoolByPartition {
            warm.teardown()
        }
        warmPoolByPartition.removeAll()
        lastPreconnectTimestampByKey.removeAll()
    }

    func prewarmSurface(
        for partition: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) {
        guard warmPoolByPartition[partition] == nil, warmPoolByPartition.count < 3 else { return }
        let warm = CEFWebSurfaceHandleImpl(
            tabId: "",
            partition: partition,
            backend: self,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled,
            isShadowAgent: false
        )
        warmPoolByPartition[partition] = warm
    }

    func updateGlobalAdBlockRules(enabled: Bool, disabledDomains: [String]) {
        let normalizedCSV = Array(
            Set(
                disabledDomains
                    .map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "www.", with: "") }
                    .filter { !$0.isEmpty }
            )
        ).sorted().joined(separator: ",")
        let sig = "\(enabled ? 1 : 0)|\(normalizedCSV)"
        guard appliedAdBlockSignature != sig else { return }
        appliedAdBlockSignature = sig
        normalizedCSV.withCString { cCsv in
            arko_cef_set_adblock_rules(enabled, cCsv)
        }
    }

    func preconnectOrigin(_ originURL: String, partition: String) {
        let dedupKey = "\(partition)|\(originURL)"
        let now = CFAbsoluteTimeGetCurrent()
        if let prev = lastPreconnectTimestampByKey[dedupKey], (now - prev) < 25.0 {
            return
        }
        if lastPreconnectTimestampByKey.count > 64 {
            lastPreconnectTimestampByKey = lastPreconnectTimestampByKey.filter { (now - $0.value) < 25.0 }
        }
        lastPreconnectTimestampByKey[dedupKey] = now

        partition.withCString { cPart in
            originURL.withCString { cOrigin in
                arko_cef_preconnect_origin(cPart, cOrigin)
            }
        }
        let targetHandle: CEFWebSurfaceHandleImpl?
        if let warm = warmPoolByPartition[partition],
           (warm.currentURL.isEmpty || warm.currentURL == "about:blank") {
            targetHandle = warm
        } else {
            targetHandle = activeHandles.values.first(where: {
                !$0.isShadowAgentSurface && $0.partition == partition && !$0.currentURL.isEmpty && $0.currentURL != "about:blank"
            })
        }
        guard let hostHandle = targetHandle,
              let rawSurface = hostHandle.rawSurface,
              hostHandle.preconnectedOrigins.count < 8,
              hostHandle.preconnectedOrigins.insert(originURL).inserted,
              let encoded = try? JSONSerialization.data(withJSONObject: [originURL]),
              let arrJson = String(data: encoded, encoding: .utf8)
        else { return }
        // Warm BOTH the credentialed main-frame socket pool (no `crossOrigin` attribute, matching top-level
        // document navigation with cookies!) AND the anonymous CORS subresource socket pool!
        let js = """
        (() => {
          const [href] = \(arrJson);
          const root = document.head || document.documentElement;
          if (!root) return;
          const l1 = document.createElement('link');
          l1.rel = 'dns-prefetch';
          l1.href = href;
          root.appendChild(l1);
          const l2 = document.createElement('link');
          l2.rel = 'preconnect';
          l2.href = href;
          root.appendChild(l2);
          const l3 = document.createElement('link');
          l3.rel = 'preconnect';
          l3.href = href;
          l3.crossOrigin = 'anonymous';
          root.appendChild(l3);
        })();
        """
        js.withCString { cJs in
            arko_cef_surface_execute_js(rawSurface, cJs)
        }
    }

    @discardableResult
    func openChromeRuntimeWindow(
        url: String,
        partition: String,
        title: String,
        width: Int = 960,
        height: Int = 680,
        showToolbar: Bool = true
    ) -> Bool {
        url.withCString { cUrl in
            partition.withCString { cPart in
                title.withCString { cTitle in
                    arko_cef_open_chrome_runtime_window(
                        cUrl,
                        cPart,
                        cTitle,
                        Int32(width),
                        Int32(height),
                        showToolbar
                    )
                }
            }
        }
    }

    @discardableResult
    func setPartitionCookie(
        partition: String,
        url: String,
        name: String,
        value: String,
        domain: String,
        path: String,
        secure: Bool,
        httpOnly: Bool,
        sameSite: Int32 = 0,
        expiresEpochMs: Int64
    ) -> Bool {
        partition.withCString { cPart in
            url.withCString { cUrl in
                name.withCString { cName in
                    value.withCString { cVal in
                        domain.withCString { cDom in
                            path.withCString { cPath in
                                arko_cef_set_partition_cookie_ex(
                                    cPart, cUrl, cName, cVal, cDom, cPath, secure, httpOnly, sameSite, expiresEpochMs
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    func flushPartitionCookies(partition: String) {
        partition.withCString { cPart in
            arko_cef_flush_partition_cookies(cPart)
        }
    }

    @discardableResult
    func flushPartitionCookiesAsync(partition: String) async -> Bool {
        let reqId = nextEvalRequestId
        nextEvalRequestId += 1

        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            pendingCookieFlushes[reqId] = cont
            partition.withCString { cPart in
                arko_cef_flush_partition_cookies_async(cPart, reqId)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if let stale = self?.pendingCookieFlushes.removeValue(forKey: reqId) {
                    stale.resume(returning: false)
                }
            }
        }
    }

    func exportPartitionCookies(for partition: String) async -> [ExportedCefCookieRecord] {
        let reqId = nextEvalRequestId
        nextEvalRequestId += 1

        let rawJson = await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            pendingCookieExports[reqId] = cont
            partition.withCString { cPart in
                arko_cef_export_partition_cookies_async(cPart, reqId)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if let stale = self?.pendingCookieExports.removeValue(forKey: reqId) {
                    stale.resume(returning: "[]")
                }
            }
        }

        guard let data = rawJson.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }

        return arr.compactMap { item in
            guard let name = item["name"] as? String,
                  let value = item["value"] as? String,
                  let domain = item["domain"] as? String
            else { return nil }
            let path = (item["path"] as? String) ?? "/"
            let secure = (item["secure"] as? Bool) ?? false
            let httpOnly = (item["httpOnly"] as? Bool) ?? false
            let sameSite = Int32((item["sameSite"] as? Int) ?? 0)
            let isHostOnly = (item["isHostOnly"] as? Bool) ?? !domain.hasPrefix(".")
            let expiresMs = (item["expiresMs"] as? Int64) ?? Int64((item["expiresMs"] as? Int) ?? 0)
            return ExportedCefCookieRecord(
                name: name,
                value: value,
                domain: domain,
                path: path,
                secure: secure,
                httpOnly: httpOnly,
                sameSite: sameSite,
                isHostOnly: isHostOnly,
                expiresMs: expiresMs
            )
        }
    }

    func shutdown() {
        for (_, cont) in pendingEvals {
            cont.resume(returning: "")
        }
        pendingEvals.removeAll()
        for (_, cont) in pendingAxSnapshots {
            cont.resume(returning: "{}")
        }
        pendingAxSnapshots.removeAll()
        for (_, cont) in pendingScreenshots {
            cont.resume(returning: nil)
        }
        pendingScreenshots.removeAll()
        for (_, cont) in pendingAxActions {
            cont.resume(returning: (ok: false, detail: "shutdown"))
        }
        pendingAxActions.removeAll()
        for (_, cont) in pendingCookieExports {
            cont.resume(returning: "[]")
        }
        pendingCookieExports.removeAll()
        for (_, cont) in pendingCookieFlushes {
            cont.resume(returning: false)
        }
        pendingCookieFlushes.removeAll()
        for (_, entry) in pendingFinds {
            entry.cont.resume(returning: FindInPageResult(found: false, matchCount: 0, activeOrdinal: 0))
        }
        pendingFinds.removeAll()

        for (_, h) in warmPoolByPartition {
            h.teardown()
        }
        warmPoolByPartition.removeAll()

        let live = Array(activeHandles.values)
        activeHandles.removeAll()
        for h in live {
            h.teardown()
        }

        arko_cef_shutdown()
        if CEFWebSurfaceBackend.sharedActiveInstance === self {
            CEFWebSurfaceBackend.sharedActiveInstance = nil
        }
    }

    fileprivate func rebindActiveHandle(from oldTabId: String, to newTabId: String, handle: CEFWebSurfaceHandleImpl) {
        if !oldTabId.isEmpty {
            activeHandles.removeValue(forKey: oldTabId)
        }
        if !newTabId.isEmpty {
            activeHandles[newTabId] = handle
        }
    }

    fileprivate func unregisterSurface(tabId: String) {
        guard !tabId.isEmpty else { return }
        activeHandles.removeValue(forKey: tabId)
        lastFindQueryByTab.removeValue(forKey: tabId)
        if let pending = pendingFinds.removeValue(forKey: tabId) {
            pending.cont.resume(returning: FindInPageResult(found: false, matchCount: 0, activeOrdinal: 0))
        }
    }

    @discardableResult
    func cancelDownload(id: String) -> Bool {
        id.withCString { cId in
            arko_cef_cancel_download(cId)
        }
    }

    fileprivate func resetFindQuery(for tabId: String) {
        lastFindQueryByTab.removeValue(forKey: tabId)
    }

    fileprivate func evaluateJS(
        on rawSurface: ArkoCefSurfaceRef,
        script: String,
        isolatedWorld: Bool
    ) async throws -> String {
        let reqId = nextEvalRequestId
        nextEvalRequestId += 1

        return try await withCheckedThrowingContinuation { cont in
            pendingEvals[reqId] = cont
            script.withCString { cScript in
                arko_cef_surface_eval_js_world_async(rawSurface, reqId, cScript, isolatedWorld)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if let stale = self?.pendingEvals.removeValue(forKey: reqId) {
                    stale.resume(returning: "")
                }
            }
        }
    }

    fileprivate func captureAXSnapshot(on rawSurface: ArkoCefSurfaceRef) async -> String {
        let reqId = nextEvalRequestId
        nextEvalRequestId += 1

        return await withCheckedContinuation { cont in
            pendingAxSnapshots[reqId] = cont
            arko_cef_surface_capture_ax_snapshot_async(rawSurface, reqId)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if let stale = self?.pendingAxSnapshots.removeValue(forKey: reqId) {
                    stale.resume(returning: "{}")
                }
            }
        }
    }

    fileprivate func executeAXAction(
        on rawSurface: ArkoCefSurfaceRef,
        action: String,
        refId: Int32,
        value: String,
        pressEnter: Bool
    ) async -> (ok: Bool, detail: String) {
        let reqId = nextEvalRequestId
        nextEvalRequestId += 1

        return await withCheckedContinuation { cont in
            pendingAxActions[reqId] = cont
            action.withCString { cAction in
                value.withCString { cVal in
                    arko_cef_surface_execute_ax_action_async(
                        rawSurface,
                        reqId,
                        cAction,
                        refId,
                        cVal,
                        pressEnter
                    )
                }
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                if let stale = self?.pendingAxActions.removeValue(forKey: reqId) {
                    stale.resume(returning: (ok: false, detail: "timeout"))
                }
            }
        }
    }

    fileprivate func captureScreenshotPNG(on rawSurface: ArkoCefSurfaceRef) async -> Data? {
        let reqId = nextEvalRequestId
        nextEvalRequestId += 1

        return await withCheckedContinuation { cont in
            pendingScreenshots[reqId] = cont
            arko_cef_surface_capture_screenshot_async(rawSurface, reqId)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if let stale = self?.pendingScreenshots.removeValue(forKey: reqId) {
                    stale.resume(returning: nil)
                }
            }
        }
    }

    fileprivate func performFindDetailed(
        on rawSurface: ArkoCefSurfaceRef,
        tabId: String,
        query: String,
        forward: Bool
    ) async -> FindInPageResult {
        if let prev = pendingFinds.removeValue(forKey: tabId) {
            prev.cont.resume(returning: FindInPageResult(found: false, matchCount: 0, activeOrdinal: 0))
        }
        let findNext = (lastFindQueryByTab[tabId] == query)
        lastFindQueryByTab[tabId] = query
        let gen = nextFindGeneration
        nextFindGeneration &+= 1

        return await withCheckedContinuation { cont in
            pendingFinds[tabId] = (generation: gen, cont: cont)
            query.withCString { cQuery in
                arko_cef_surface_find(rawSurface, cQuery, forward, findNext)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self,
                      let cur = self.pendingFinds[tabId],
                      cur.generation == gen
                else { return }
                self.pendingFinds.removeValue(forKey: tabId)
                cur.cont.resume(returning: FindInPageResult(found: false, matchCount: 0, activeOrdinal: 0))
            }
        }
    }

    private func dispatchPageBridgeJSON(tabId: String, jsonText: String) {
        guard !tabId.isEmpty,
              let data = jsonText.data(using: .utf8),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = body["type"] as? String
        else { return }

        switch type {
        case "page-meta":
            let icons = (body["favicons"] as? [String]) ?? []
            let tc = body["themeColor"] as? String
            delegate?.surface(tabId, didExtractMeta: icons, themeColor: tc)
        case "audio-state":
            let playing = (body["isPlaying"] as? Bool) ?? false
            delegate?.surface(tabId, didUpdateAudioPlaying: playing)
        case "selection-action":
            if let action = body["action"] as? String,
               let selection = body["selection"] as? String {
                let ax = (body["anchorX"] as? Double) ?? Double((body["anchorX"] as? Int) ?? 260)
                let ay = (body["anchorY"] as? Double) ?? Double((body["anchorY"] as? Int) ?? 120)
                delegate?.surface(tabId, didTriggerSelectionAction: action, selection: selection, anchorX: ax, anchorY: ay)
            }
        case "inline-write-request":
            let cur = (body["currentText"] as? String) ?? ""
            let ph = (body["placeholder"] as? String) ?? ""
            let x = (body["anchorX"] as? Double) ?? Double((body["anchorX"] as? Int) ?? 0)
            let y = (body["anchorY"] as? Double) ?? Double((body["anchorY"] as? Int) ?? 0)
            let w = (body["anchorW"] as? Double) ?? Double((body["anchorW"] as? Int) ?? 0)
            let h = (body["anchorH"] as? Double) ?? Double((body["anchorH"] as? Int) ?? 0)
            let rect = (w > 4 && h > 4) ? NSRect(x: x, y: y, width: w, height: h) : nil
            delegate?.surface(tabId, didRequestInlineWrite: cur, placeholder: ph, viewportRect: rect)
        case "peek-link":
            if let url = body["url"] as? String, !url.isEmpty {
                let reason = (body["reason"] as? String) ?? "shift-click"
                delegate?.surface(tabId, didRequestPeekLink: url, reason: reason)
            }
        case "host-command":
            if let cmd = body["command"] as? String, !cmd.isEmpty {
                delegate?.surface(tabId, didTriggerHostCommand: cmd)
            }
        default:
            break
        }
    }
}
