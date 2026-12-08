import AppKit
import CryptoKit
import Foundation
import QuartzCore
import WebKit
import ArkoBrowserCore

/// Hardware-clipped flipped NSView with continuous Apple corner curve (`cornerCurve = .continuous`).
/// Eliminates sharp 90-degree WebView bleed and decouples outer clip motion from inner WebSurface layout width!
@MainActor
final class SurfaceClipContainerView: NSView {
    override var isFlipped: Bool { true }

    init(cornerRadius: CGFloat = 10.0, isDark: Bool = true) {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        updateBackdrop(isDark: isDark, customHex: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateBackdrop(isDark: Bool, customHex: String?) {
        if let hex = customHex, let nsColor = NSColor.fromCssHex(hex) {
            layer?.backgroundColor = nsColor.cgColor
        } else {
            layer?.backgroundColor = (isDark
                ? NSColor(srgbRed: 0.067, green: 0.067, blue: 0.075, alpha: 1.0)
                : NSColor.white).cgColor
        }
    }
}

extension NSColor {
    static func fromCssHex(_ raw: String) -> NSColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let hex = String(trimmed.dropFirst())
        var value: UInt64 = 0
        guard Scanner(string: hex).scanHexInt64(&value) else { return nil }
        if hex.count == 6 {
            let r = CGFloat((value >> 16) & 0xFF) / 255.0
            let g = CGFloat((value >> 8) & 0xFF) / 255.0
            let b = CGFloat(value & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        }
        return nil
    }
}

// MARK: - Unified WebSurfaceBackend Abstraction (WKWebView 120Hz Default + CEF/Chromium Hot-Swap Slot)

struct ExtractedReaderPayload: Sendable, Equatable {
    let title: String
    let url: String
    let content: String
}

struct EditableTargetSnapshot: Sendable, Equatable {
    let currentText: String
    let selectedText: String
    let placeholder: String
    let viewportRect: NSRect?

    init(currentText: String, selectedText: String = "", placeholder: String, viewportRect: NSRect?) {
        self.currentText = currentText
        self.selectedText = selectedText
        self.placeholder = placeholder
        self.viewportRect = viewportRect
    }
}

struct FindInPageResult: Sendable, Equatable {
    let found: Bool
    let matchCount: Int
    let activeOrdinal: Int
}

struct CapturedPageSemanticData: Sendable {
    let selectedText: String
    let excerpt: String
    let nodes: [(id: Int32, role: String, label: String, value: String, interactive: Bool, editable: Bool)]
}

struct DownloadStatusItem: Identifiable, Sendable, Equatable {
    let id: String
    var fileName: String
    var destinationPath: String
    var receivedBytes: Int64
    var totalBytes: Int64
    var isFinished: Bool
    var failed: Bool
}

@MainActor
protocol WebSurfaceEventsDelegate: AnyObject {
    func surface(_ tabId: String, didUpdateTitle title: String)
    func surface(_ tabId: String, didUpdateURL url: String, canGoBack: Bool, canGoForward: Bool)
    func surface(_ tabId: String, didUpdateLoading isLoading: Bool, progress: Double)
    func surface(_ tabId: String, didExtractMeta favicons: [String], themeColor: String?)
    func surface(_ tabId: String, didUpdateAudioPlaying isPlaying: Bool)
    func surface(_ tabId: String, didTriggerSelectionAction action: String, selection: String, anchorX: Double, anchorY: Double)
    func surface(_ tabId: String, didRequestInlineWrite currentText: String, placeholder: String, viewportRect: NSRect?)
    func surface(_ tabId: String, didRequestOpenNewTab url: String, inBackground: Bool)
    func surface(_ tabId: String, didRequestPeekLink url: String, reason: String)
    func surface(_ tabId: String, didTriggerHostCommand command: String)
    func surfaceDidUpdateDownload(_ item: DownloadStatusItem)
}

extension WebSurfaceEventsDelegate {
    func surface(_ tabId: String, didTriggerHostCommand command: String) {}
    func surface(_ tabId: String, didRequestOpenNewTab url: String) {
        surface(tabId, didRequestOpenNewTab: url, inBackground: false)
    }
}

@MainActor
protocol WebSurfaceHandle: AnyObject {
    var tabId: String { get }
    var partition: String { get }
    var activeBackendKind: WebSurfaceBackendKind { get }
    var nativeView: NSView { get }
    var currentURL: String { get }
    var currentTitle: String { get }
    var canGoBack: Bool { get }
    var canGoForward: Bool { get }
    var isLoading: Bool { get }
    var estimatedProgress: Double { get }
    var pageZoom: CGFloat { get set }

    func rebind(tabId newTabId: String)
    func setPinnedNavigationContext(_ isPinnedOrFavorite: Bool)
    func load(url: String)
    func goBack()
    func goForward()
    func reload()
    func stopLoading()
    func focusResponder(in window: NSWindow?)
    func setAudioMuted(_ muted: Bool)
    func applyTheme(isDark: Bool, language: String, selectionToolbarEnabled: Bool)
    func findInPage(_ query: String, forward: Bool) async -> Bool
    func findInPageDetailed(_ query: String, forward: Bool) async -> FindInPageResult
    func clearFindSelection()
    func printPage()
    func openDevTools()
    func applyAdTrackerBlocking(enabled: Bool, disabledDomains: [String])
    func requestAutoPiPTransition(enteringBackground: Bool)
    func evaluateJavaScriptString(_ script: String) async throws -> String
    func evaluateIsolatedJavaScript(_ script: String) async throws -> String
    func captureSemanticData() async -> CapturedPageSemanticData
    func captureStructuredNetworkPayloads() async -> [CapturedNetworkAPIPayload]
    func extractReaderArticle() async -> ExtractedReaderPayload?
    func queryEditableTarget() async -> EditableTargetSnapshot?
    func applyInlineText(_ text: String, mode: String) async -> Bool
    func executeAgentAction(action: String, refId: Int?, value: String?, pressEnter: Bool) async -> Bool
    func captureViewportPNG() async -> Data?
    func exportInteractionStateData() -> Data?
    func restoreInteractionStateData(_ data: Data) -> Bool
    func syncGeometry()
    func teardown()
}

extension WebSurfaceHandle {
    func syncGeometry() {}
    func exportInteractionStateData() -> Data? { nil }
    func restoreInteractionStateData(_ data: Data) -> Bool { false }
}

@MainActor
protocol WebSurfaceBackend: AnyObject {
    var kind: WebSurfaceBackendKind { get }
    var isCefAvailable: Bool { get }
    var delegate: WebSurfaceEventsDelegate? { get set }
    func shutdown()

    func acquireSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        enginePreference: SpaceEnginePreference,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool,
        isPinnedTab: Bool,
        adBlockEnabled: Bool,
        adBlockDisabledDomains: [String]
    ) -> WebSurfaceHandle

    func acquireSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        enginePreference: SpaceEnginePreference,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) -> WebSurfaceHandle

    func acquireShadowSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        isDark: Bool,
        language: String
    ) -> WebSurfaceHandle

    func syncCookiesBetweenEngines(for partition: String) async

    func acquireSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) -> WebSurfaceHandle

    func acquireSurface(
        tabId: String,
        partition: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) -> WebSurfaceHandle

    func prewarmSurface(
        for partition: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    )

    func evictWarmPool()

    func preconnect(
        to url: String,
        partition: String,
        enginePreference: SpaceEnginePreference
    )

    func speculativePrerender(
        url: String,
        partition: String,
        enginePreference: SpaceEnginePreference,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool,
        adBlockEnabled: Bool,
        adBlockDisabledDomains: [String]
    )

    func consumeSpeculativeSurface(
        forTabId tabId: String,
        matchingURL url: String,
        partition: String,
        desiredBackend: WebSurfaceBackendKind
    ) -> WebSurfaceHandle?

    func cancelSpeculativePrerender()

    @discardableResult
    func openChromeRuntimeWindow(
        url: String,
        partition: String,
        title: String,
        width: Int,
        height: Int,
        showToolbar: Bool
    ) -> Bool
    @discardableResult
    func cancelDownload(id: String) -> Bool
}

extension WebSurfaceHandle {
    var activeBackendKind: WebSurfaceBackendKind { .nativeWebKit120Hz }

    func findInPageDetailed(_ query: String, forward: Bool) async -> FindInPageResult {
        let ok = await findInPage(query, forward: forward)
        return FindInPageResult(found: ok, matchCount: ok ? 1 : 0, activeOrdinal: ok ? 1 : 0)
    }

    func printPage() {}

    func applyAdTrackerBlocking(enabled: Bool, disabledDomains: [String]) {}

    func requestAutoPiPTransition(enteringBackground: Bool) {}

    func evaluateIsolatedJavaScript(_ script: String) async throws -> String {
        try await evaluateJavaScriptString(script)
    }

    func captureStructuredNetworkPayloads() async -> [CapturedNetworkAPIPayload] {
        []
    }
}

extension WebSurfaceBackend {
    var isCefAvailable: Bool { kind != .nativeWebKit120Hz }

    func acquireShadowSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        isDark: Bool,
        language: String
    ) -> WebSurfaceHandle {
        let shadowId = tabId.hasPrefix("shadow-") ? tabId : "shadow-\(tabId)"
        return acquireSurface(
            tabId: shadowId,
            partition: partition,
            initialURL: initialURL,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: false
        )
    }

    func syncCookiesBetweenEngines(for partition: String) async {}

    func evictWarmPool() {}

    func preconnect(
        to url: String,
        partition: String,
        enginePreference: SpaceEnginePreference
    ) {}

    func speculativePrerender(
        url: String,
        partition: String,
        enginePreference: SpaceEnginePreference,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool,
        adBlockEnabled: Bool,
        adBlockDisabledDomains: [String]
    ) {}

    func consumeSpeculativeSurface(
        forTabId tabId: String,
        matchingURL url: String,
        partition: String,
        desiredBackend: WebSurfaceBackendKind
    ) -> WebSurfaceHandle? {
        nil
    }

    func cancelSpeculativePrerender() {}

    func acquireSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        enginePreference: SpaceEnginePreference,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool,
        isPinnedTab: Bool,
        adBlockEnabled: Bool,
        adBlockDisabledDomains: [String]
    ) -> WebSurfaceHandle {
        let handle = acquireSurface(
            tabId: tabId,
            partition: partition,
            initialURL: initialURL,
            enginePreference: enginePreference,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
        handle.setPinnedNavigationContext(isPinnedTab)
        handle.applyAdTrackerBlocking(enabled: adBlockEnabled, disabledDomains: adBlockDisabledDomains)
        return handle
    }

    func acquireSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        enginePreference: SpaceEnginePreference,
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
            selectionToolbarEnabled: selectionToolbarEnabled
        )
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
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
    }

    @discardableResult
    func cancelDownload(id: String) -> Bool {
        false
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
        false
    }
}

// MARK: - Deterministic Per-Space DataStore Partitioning

enum SpaceDataStoreRegistry {
    @MainActor private static var cachedStores: [String: WKWebsiteDataStore] = [:]

    static func uuid(for partition: String) -> UUID {
        let digest = SHA256.hash(data: Data(("arko-space-store:" + partition).utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let tuple: uuid_t = (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: tuple)
    }

    @MainActor
    static func dataStore(for partition: String) -> WKWebsiteDataStore {
        if let existing = cachedStores[partition] {
            return existing
        }
        let lower = partition.lowercased()
        let store: WKWebsiteDataStore
        if lower.contains("incognito") || lower.contains("ephemeral") {
            store = .nonPersistent()
        } else {
            store = WKWebsiteDataStore(forIdentifier: uuid(for: partition))
        }
        cachedStores[partition] = store
        return store
    }

    @MainActor
    static func clearSiteData(forDomain domain: String, partition: String) async {
        let clean = domain.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "www.", with: "")
        guard !clean.isEmpty else { return }
        let store = dataStore(for: partition)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { rec in
            let disp = rec.displayName.lowercased()
            return disp == clean || disp.hasSuffix("." + clean) || clean.hasSuffix("." + disp)
        }
        if !matching.isEmpty {
            await store.removeData(ofTypes: types, for: matching)
        }
        let cookies = await store.httpCookieStore.allCookies()
        for cookie in cookies {
            let cDom = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if cDom == clean || cDom.hasSuffix("." + clean) {
                await store.httpCookieStore.deleteCookie(cookie)
            }
        }
    }
}

// MARK: - Native WebKit Ad & Tracker Content Blocker Registry

@MainActor
enum ArkoAdTrackerBlockerRegistry {
    private static var compiledCache: [String: WKContentRuleList] = [:]

    private static let blockedThirdPartyDomains: [String] = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com",
        "google-analytics.com", "googletagmanager.com", "googletagservices.com",
        "2mdn.net", "connect.facebook.net", "adnxs.com", "criteo.com", "criteo.net",
        "taboola.com", "outbrain.com", "rubiconproject.com", "pubmatic.com",
        "openx.net", "adsrvr.org", "moatads.com", "scorecardresearch.com",
        "quantserve.com", "hotjar.com", "clarity.ms", "amazon-adsystem.com",
        "bat.bing.com", "ads-twitter.com", "analytics.tiktok.com", "adroll.com",
        "casalemedia.com", "indexww.com", "3lift.com", "sharethrough.com",
        "teads.tv", "smartadserver.com", "liadm.com", "rlcdn.com",
        "krxd.net", "bluekai.com", "demdex.net", "omtrdc.net",
        "adform.net", "bidswitch.net", "advertising.com",
        "fullstory.com", "mouseflow.com", "luckyorange.net", "inspectlet.com",
        "hm.baidu.com", "pos.baidu.com", "cpro.baidu.com", "eclick.baidu.com",
        "dup.baidustatic.com", "cnzz.com", "umeng.com", "umengcloud.com",
        "tanx.com", "mmstat.com", "mediav.com", "miaozhen.com",
        "admaster.com.cn", "gridsumdissector.com", "allyes.com"
    ]

    static func normalizedCacheKey(disabledDomains: [String]) -> (key: String, normalizedAllow: [String]) {
        let normalizedAllow = Array(
            Set(
                disabledDomains
                    .map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "www.", with: "") }
                    .filter { !$0.isEmpty }
            )
        ).sorted()
        return ("arko-adblock-v2:" + normalizedAllow.joined(separator: ","), normalizedAllow)
    }

    static func cachedRuleList(disabledDomains: [String]) -> WKContentRuleList? {
        compiledCache[normalizedCacheKey(disabledDomains: disabledDomains).key]
    }

    static func ruleList(disabledDomains: [String]) async -> WKContentRuleList? {
        let (cacheKey, normalizedAllow) = normalizedCacheKey(disabledDomains: disabledDomains)
        if let hit = compiledCache[cacheKey] {
            return hit
        }

        let unlessClause: [String] = normalizedAllow.flatMap { [$0, "*." + $0] }
        var rules: [[String: Any]] = []
        for host in blockedThirdPartyDomains {
            let escaped = host.replacingOccurrences(of: ".", with: "\\\\.")
            var trigger: [String: Any] = [
                "url-filter": "^https?://([a-z0-9-]+\\\\.)*\(escaped)(/|:|$)",
                "load-type": ["third-party"]
            ]
            if !unlessClause.isEmpty {
                trigger["unless-domain"] = unlessClause
            }
            rules.append([
                "trigger": trigger,
                "action": ["type": "block"]
            ])
        }

        var cosmeticTrigger: [String: Any] = ["url-filter": ".*"]
        if !unlessClause.isEmpty {
            cosmeticTrigger["unless-domain"] = unlessClause
        }
        rules.append([
            "trigger": cosmeticTrigger,
            "action": [
                "type": "css-display-none",
                "selector": "ins.adsbygoogle, [id^='google_ads_iframe_'], iframe[src*='doubleclick.net'], [data-ad-slot]"
            ]
        ])

        guard let store = WKContentRuleListStore.default() else { return nil }

        // Fast path: check WebKit's mmap disk-cached bytecode rule list before re-compiling JSON from scratch!
        if let existingDiskList = try? await store.contentRuleList(forIdentifier: cacheKey) {
            compiledCache[cacheKey] = existingDiskList
            return existingDiskList
        }

        guard let jsonData = try? JSONSerialization.data(withJSONObject: rules),
              let jsonStr = String(data: jsonData, encoding: .utf8)
        else { return nil }

        if let compiled = try? await store.compileContentRuleList(forIdentifier: cacheKey, encodedContentRuleList: jsonStr) {
            compiledCache[cacheKey] = compiled
            return compiled
        }
        return nil
    }
}

// MARK: - 120Hz ProMotion Zero-Flash WKWebSurfaceBackend

@MainActor
private final class WeakPageBridgeProxy: NSObject, WKScriptMessageHandler {
    weak var owner: WKWebSurfaceHandleImpl?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.handleScriptMessage(message)
    }
}

@MainActor
final class WKWebSurfaceHandleImpl: NSObject, WebSurfaceHandle, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    static let isolatedAgentWorld: WKContentWorld = .world(name: "arko_isolated")

    var tabId: String
    let partition: String
    let activeBackendKind: WebSurfaceBackendKind = .nativeWebKit120Hz
    let webView: WKWebView
    weak var delegate: WebSurfaceEventsDelegate?

    var nativeView: NSView { webView }
    var currentURL: String { webView.url?.absoluteString ?? "" }
    var currentTitle: String { webView.title ?? "" }
    var canGoBack: Bool { webView.canGoBack }
    var canGoForward: Bool { webView.canGoForward }
    var isLoading: Bool { webView.isLoading }
    var estimatedProgress: Double { webView.estimatedProgress }

    var pageZoom: CGFloat {
        get { webView.pageZoom }
        set { webView.pageZoom = max(0.5, min(2.5, newValue)) }
    }

    fileprivate weak var backend: WKWebSurfaceBackend?
    private let bridgeProxy = WeakPageBridgeProxy()
    private var observations: [NSKeyValueObservation] = []
    private var downloadMeta = NSMapTable<WKDownload, NSDictionary>.weakToStrongObjects()
    private var activeDownloadsById: [String: WKDownload] = [:]
    private var downloadObservers: [String: NSKeyValueObservation] = [:]
    private var auxiliaryPopupWindows: [ObjectIdentifier: NSWindow] = [:]
    private var deferredBlankTabWebViews: [ObjectIdentifier: (webView: WKWebView, inBackground: Bool)] = [:]

    init(
        tabId: String,
        partition: String,
        configuration: WKWebViewConfiguration,
        chromiumVersion: String,
        isDark: Bool
    ) {
        self.tabId = tabId
        self.partition = partition
        configuration.userContentController.add(
            bridgeProxy,
            contentWorld: Self.isolatedAgentWorld,
            name: "arkoPageBridge"
        )

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: configuration)
        wv.wantsLayer = true
        // Eliminate initial white flash before first navigation commit!
        wv.setValue(false, forKey: "drawsBackground")
        wv.underPageBackgroundColor = isDark
            ? NSColor(srgbRed: 0.067, green: 0.067, blue: 0.075, alpha: 1.0)
            : .white
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsMagnification = true
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(chromiumVersion) Safari/537.36"
        if #available(macOS 13.3, *) {
            wv.isInspectable = true
        }
        self.webView = wv
        super.init()

        bridgeProxy.owner = self
        wv.navigationDelegate = self
        wv.uiDelegate = self
        installKVOObservers()
    }

    private func installKVOObservers() {
        observations.append(
            webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                let emit = { @MainActor [weak self] in
                    guard let self, !self.tabId.isEmpty else { return }
                    let t = wv.title ?? ""
                    if !t.isEmpty {
                        self.delegate?.surface(self.tabId, didUpdateTitle: t)
                    }
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated { emit() }
                } else {
                    Task { @MainActor in emit() }
                }
            }
        )
        observations.append(
            webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                let emit = { @MainActor [weak self] in
                    guard let self, !self.tabId.isEmpty else { return }
                    let u = wv.url?.absoluteString ?? ""
                    if !u.isEmpty {
                        self.delegate?.surface(
                            self.tabId,
                            didUpdateURL: u,
                            canGoBack: wv.canGoBack,
                            canGoForward: wv.canGoForward
                        )
                    }
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated { emit() }
                } else {
                    Task { @MainActor in emit() }
                }
            }
        )
        observations.append(
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                let emit = { @MainActor [weak self] in
                    guard let self, !self.tabId.isEmpty else { return }
                    self.delegate?.surface(self.tabId, didUpdateLoading: wv.isLoading, progress: wv.estimatedProgress)
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated { emit() }
                } else {
                    Task { @MainActor in emit() }
                }
            }
        )
        observations.append(
            webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                let emit = { @MainActor [weak self] in
                    guard let self, !self.tabId.isEmpty else { return }
                    self.delegate?.surface(self.tabId, didUpdateLoading: wv.isLoading, progress: wv.estimatedProgress)
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated { emit() }
                } else {
                    Task { @MainActor in emit() }
                }
            }
        )
    }

    private var isPinnedContext: Bool = false
    private var appliedAudioMuted: Bool = false
    private var appliedThemeSignature: String = ""
    private var appliedAdBlockSignature: String = "disabled"
    private var hasEnteredAutoPiPBackground: Bool = false
    private var initialDispatchedURL: String = ""
    private var didConsumeInitialLoadDedup: Bool = false
    private var cachedFindCountSignature: String = ""
    private var cachedFindMatchCount: Int = 1
    fileprivate var preconnectedOrigins = Set<String>()

    fileprivate func seedInitialThemeSignature(_ sig: String) {
        appliedThemeSignature = sig
    }

    func rebind(tabId newTabId: String) {
        let prevId = self.tabId
        self.tabId = newTabId
        backend?.rebindActiveHandle(from: prevId, to: newTabId, handle: self)
    }

    func setPinnedNavigationContext(_ isPinnedOrFavorite: Bool) {
        guard isPinnedContext != isPinnedOrFavorite else { return }
        isPinnedContext = isPinnedOrFavorite
        appliedThemeSignature = ""
        let flag = isPinnedOrFavorite ? "true" : "false"
        webView.evaluateJavaScript(
            "globalThis.$arko && globalThis.$arko.updateOverlayConfig({isPinnedTab:\(flag)});",
            in: nil,
            in: Self.isolatedAgentWorld,
            completionHandler: nil
        )
    }

    fileprivate func startInitialLoad(_ url: String) {
        guard !url.isEmpty, url != "about:blank", let parsed = URL(string: url) else { return }
        initialDispatchedURL = url
        didConsumeInitialLoadDedup = false
        preconnectedOrigins.removeAll()
        webView.load(URLRequest(url: parsed))
    }

    func load(url: String) {
        guard !url.isEmpty, let parsed = URL(string: url) else { return }
        if !didConsumeInitialLoadDedup && initialDispatchedURL == url && url != "about:blank" {
            didConsumeInitialLoadDedup = true
            return
        }
        didConsumeInitialLoadDedup = true
        initialDispatchedURL = url
        preconnectedOrigins.removeAll()
        webView.load(URLRequest(url: parsed))
    }

    func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    func reload() {
        webView.reload()
    }

    func stopLoading() {
        webView.stopLoading()
    }

    func focusResponder(in window: NSWindow?) {
        window?.makeFirstResponder(webView)
    }

    func setAudioMuted(_ muted: Bool) {
        guard appliedAudioMuted != muted else { return }
        appliedAudioMuted = muted
        let flag = muted ? "true" : "false"
        webView.evaluateJavaScript(
            "document.querySelectorAll('video,audio').forEach(e=>{e.muted=\(flag);});",
            completionHandler: nil
        )
    }

    func applyAdTrackerBlocking(enabled: Bool, disabledDomains: [String]) {
        let nextSig = enabled
            ? ArkoAdTrackerBlockerRegistry.normalizedCacheKey(disabledDomains: disabledDomains).key
            : "disabled"
        guard appliedAdBlockSignature != nextSig else { return }
        appliedAdBlockSignature = nextSig

        let controller = webView.configuration.userContentController
        guard enabled else {
            controller.removeAllContentRuleLists()
            return
        }
        if let cached = ArkoAdTrackerBlockerRegistry.cachedRuleList(disabledDomains: disabledDomains) {
            controller.removeAllContentRuleLists()
            controller.add(cached)
            return
        }
        Task { @MainActor [weak self] in
            guard let list = await ArkoAdTrackerBlockerRegistry.ruleList(disabledDomains: disabledDomains),
                  let self,
                  self.appliedAdBlockSignature == nextSig
            else { return }
            self.webView.configuration.userContentController.removeAllContentRuleLists()
            self.webView.configuration.userContentController.add(list)
        }
    }

    func requestAutoPiPTransition(enteringBackground: Bool) {
        if enteringBackground {
            hasEnteredAutoPiPBackground = true
        } else {
            guard hasEnteredAutoPiPBackground else { return }
            hasEnteredAutoPiPBackground = false
        }
        let js: String
        if enteringBackground {
            js = """
            (() => {
              const videos = Array.from(document.querySelectorAll('video'))
                .filter(v => !v.paused && !v.ended && v.readyState >= 2 && !v.disablePictureInPicture);
              const target = videos.sort((a, b) => (b.clientWidth * b.clientHeight) - (a.clientWidth * a.clientHeight))[0];
              if (!target) return false;
              target.dataset.arkoAutoPip = '1';
              if (typeof target.webkitSetPresentationMode === 'function' && target.webkitSupportsPresentationMode && target.webkitSupportsPresentationMode('picture-in-picture')) {
                try { target.webkitSetPresentationMode('picture-in-picture'); return true; } catch (_) {}
              }
              if (document.pictureInPictureEnabled && !document.pictureInPictureElement && typeof target.requestPictureInPicture === 'function') {
                target.requestPictureInPicture().catch(() => {});
                return true;
              }
              return false;
            })();
            """
        } else {
            js = """
            (() => {
              const pipVideo = document.querySelector('video[data-arko-auto-pip="1"]');
              if (pipVideo) {
                delete pipVideo.dataset.arkoAutoPip;
                if (typeof pipVideo.webkitSetPresentationMode === 'function' && pipVideo.webkitPresentationMode === 'picture-in-picture') {
                  try { pipVideo.webkitSetPresentationMode('inline'); } catch (_) {}
                }
              }
              if (document.pictureInPictureElement && typeof document.exitPictureInPicture === 'function') {
                document.exitPictureInPicture().catch(() => {});
              }
            })();
            """
        }
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func applyTheme(isDark: Bool, language: String, selectionToolbarEnabled: Bool) {
        let langEscaped = language == "en" ? "en" : "zh-CN"
        let sig = "\(isDark ? 1 : 0)|\(langEscaped)|\(selectionToolbarEnabled ? 1 : 0)|\(isPinnedContext ? 1 : 0)"
        guard appliedThemeSignature != sig else { return }
        appliedThemeSignature = sig
        webView.underPageBackgroundColor = isDark
            ? NSColor(srgbRed: 0.067, green: 0.067, blue: 0.075, alpha: 1.0)
            : .white
        let pinnedBool = isPinnedContext ? "true" : "false"
        let js = "globalThis.$arko && globalThis.$arko.updateOverlayConfig({isDark:\(isDark ? "true" : "false"),lang:'\(langEscaped)',selectionEnabled:\(selectionToolbarEnabled ? "true" : "false"),isPinnedTab:\(pinnedBool)});"
        webView.evaluateJavaScript(js, in: nil, in: Self.isolatedAgentWorld, completionHandler: nil)
    }

    func findInPage(_ query: String, forward: Bool) async -> Bool {
        let detailed = await findInPageDetailed(query, forward: forward)
        return detailed.found
    }

    func findInPageDetailed(_ query: String, forward: Bool) async -> FindInPageResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearFindSelection()
            return FindInPageResult(found: false, matchCount: 0, activeOrdinal: 0)
        }
        let cfg = WKFindConfiguration()
        cfg.backwards = !forward
        cfg.wraps = true
        let found = await withCheckedContinuation { cont in
            webView.find(trimmed, configuration: cfg) { result in
                cont.resume(returning: result.matchFound)
            }
        }
        guard found else {
            return FindInPageResult(found: false, matchCount: 0, activeOrdinal: 0)
        }
        let countSig = "\(webView.url?.absoluteString ?? "")|\(trimmed.lowercased())"
        if cachedFindCountSignature == countSig {
            return FindInPageResult(found: true, matchCount: cachedFindMatchCount, activeOrdinal: 1)
        }
        let total = (try? await webView.callAsyncJavaScript(
            """
            const q = String(needle || "").toLowerCase();
            if (!q || !document.body) return 1;
            const hay = (document.body.textContent || "").toLowerCase();
            let count = 0, pos = 0;
            while ((pos = hay.indexOf(q, pos)) !== -1 && count < 999) { count++; pos += q.length; }
            return Math.max(1, count);
            """,
            arguments: ["needle": trimmed],
            in: nil,
            contentWorld: .page
        ) as? Int) ?? 1
        cachedFindCountSignature = countSig
        cachedFindMatchCount = total
        return FindInPageResult(found: true, matchCount: total, activeOrdinal: 1)
    }

    func clearFindSelection() {
        webView.evaluateJavaScript("window.getSelection && window.getSelection().removeAllRanges();", completionHandler: nil)
    }

    func printPage() {
        let printInfo = NSPrintInfo.shared
        let op = webView.printOperation(with: printInfo)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        if let win = webView.window {
            op.runModal(for: win, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    func openDevTools() {
        // Safari Web Inspector attaches when `isInspectable == true`
    }

    private func evaluateInWorld(_ script: String, world: WKContentWorld) async throws -> String {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let isStatementBlock = trimmed.hasPrefix("return ") || trimmed.hasPrefix("const ") || trimmed.hasPrefix("let ") || trimmed.hasPrefix("var ")
        let body = isStatementBlock
            ? """
              const __r = await (async () => { \(trimmed) })();
              if (__r === undefined || __r === null) return "";
              return typeof __r === "string" ? __r : JSON.stringify(__r);
              """
            : """
              const __r = await (\(trimmed));
              if (__r === undefined || __r === null) return "";
              return typeof __r === "string" ? __r : JSON.stringify(__r);
              """
        let val = try await webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: world)
        return (val as? String) ?? ""
    }

    func evaluateJavaScriptString(_ script: String) async throws -> String {
        try await evaluateInWorld(script, world: .page)
    }

    func evaluateIsolatedJavaScript(_ script: String) async throws -> String {
        try await evaluateInWorld(script, world: Self.isolatedAgentWorld)
    }

    func captureSemanticData() async -> CapturedPageSemanticData {
        guard let rawJson = try? await evaluateIsolatedJavaScript("globalThis.$arko ? globalThis.$arko.capturePageSnapshot() : '{}'"),
              let data = rawJson.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return CapturedPageSemanticData(selectedText: "", excerpt: "", nodes: [])
        }
        let sel = (obj["selectedText"] as? String) ?? ""
        let excerpt = (obj["excerpt"] as? String) ?? ""
        let rawNodes = (obj["nodes"] as? [[String: Any]]) ?? []
        let parsedNodes = rawNodes.enumerated().map { idx, dict in
            (
                id: Int32((dict["id"] as? Int) ?? (idx + 1)),
                role: (dict["role"] as? String) ?? "element",
                label: (dict["label"] as? String) ?? "",
                value: (dict["value"] as? String) ?? "",
                interactive: (dict["interactive"] as? Bool) ?? true,
                editable: (dict["editable"] as? Bool) ?? false
            )
        }
        return CapturedPageSemanticData(selectedText: sel, excerpt: excerpt, nodes: parsedNodes)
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
        let res = try? await webView.callAsyncJavaScript(
            "return globalThis.$arko ? globalThis.$arko.applyInlineText(t, m) : false;",
            arguments: ["t": text, "m": mode],
            in: nil,
            contentWorld: Self.isolatedAgentWorld
        )
        return (res as? Bool) ?? false
    }

    func executeAgentAction(action: String, refId: Int?, value: String?, pressEnter: Bool) async -> Bool {
        let res = try? await webView.callAsyncJavaScript(
            "return globalThis.$arko ? globalThis.$arko.executeAgentAction(act, ref, val, enter) : false;",
            arguments: [
                "act": action,
                "ref": refId ?? -1,
                "val": value ?? "",
                "enter": pressEnter
            ],
            in: nil,
            contentWorld: Self.isolatedAgentWorld
        )
        return (res as? Bool) ?? false
    }

    func exportInteractionStateData() -> Data? {
        webView.interactionState as? Data
    }

    func restoreInteractionStateData(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        webView.interactionState = data
        didConsumeInitialLoadDedup = true
        return true
    }

    func captureViewportPNG() async -> Data? {
        let config = WKSnapshotConfiguration()
        if webView.bounds.width > 4 && webView.bounds.height > 4 {
            config.rect = webView.bounds
        }
        if let png = try? await withCheckedThrowingContinuation({ (cont: CheckedContinuation<Data, Error>) in
            webView.takeSnapshot(with: config) { image, error in
                // Encode directly from CGImage -> PNG without allocating a ~30MB uncompressed TIFF intermediate buffer!
                if let image,
                   let cgImg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                   let pngData = NSBitmapImageRep(cgImage: cgImg).representation(using: .png, properties: [:]) {
                    cont.resume(returning: pngData)
                } else {
                    cont.resume(throwing: error ?? NSError(domain: "WKWebSurfaceHandle", code: 1))
                }
            }
        }) {
            return png
        }

        let bounds = webView.bounds
        guard bounds.width > 4 && bounds.height > 4,
              let rep = webView.bitmapImageRepForCachingDisplay(in: bounds)
        else { return nil }
        webView.cacheDisplay(in: bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    func teardown() {
        backend?.unregisterSurface(tabId: tabId, handle: self)
        observations.removeAll()
        downloadObservers.removeAll()
        for (_, entry) in deferredBlankTabWebViews {
            entry.webView.stopLoading()
            entry.webView.navigationDelegate = nil
            entry.webView.uiDelegate = nil
        }
        deferredBlankTabWebViews.removeAll()
        for (_, popupWin) in auxiliaryPopupWindows {
            popupWin.close()
        }
        auxiliaryPopupWindows.removeAll()
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: "arkoPageBridge",
            contentWorld: Self.isolatedAgentWorld
        )
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    // MARK: - Webpage Script Messages

    fileprivate func handleScriptMessage(_ message: WKScriptMessage) {
        guard !tabId.isEmpty, let body = message.body as? [String: Any],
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
        default:
            break
        }
    }

    // MARK: - WKUIDelegate & WKNavigationDelegate

    private func presentAuxiliaryPopupPanel(for popupWebView: WKWebView, title: String, width: CGFloat, height: CGFloat) {
        let panel = NSPanel(
            contentRect: NSRect(x: 200, y: 160, width: width, height: height),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = title
        panel.contentView = popupWebView
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        auxiliaryPopupWindows[ObjectIdentifier(popupWebView)] = panel
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let target = navigationAction.request.url?.absoluteString ?? ""
        let hasPopupDimensions = windowFeatures.width != nil || windowFeatures.height != nil
        let isBlankTarget = target.isEmpty || target == "about:blank"
        let inBackground = (navigationAction.modifierFlags.contains(.command) && !navigationAction.modifierFlags.contains(.shift))
            || navigationAction.buttonNumber == 2

        // Deferred `const w = window.open('', '_blank'); await api(); w.location.href = url` buttons:
        // hold offscreen until the first `GET` http(s) navigation, then route into Peek / New Tab!
        if !hasPopupDimensions && isBlankTarget {
            let deferredWV = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 720), configuration: configuration)
            deferredWV.uiDelegate = self
            deferredWV.navigationDelegate = self
            deferredWV.customUserAgent = webView.customUserAgent
            let key = ObjectIdentifier(deferredWV)
            deferredBlankTabWebViews[key] = (deferredWV, inBackground)
            // Reclaim abandoned `window.open('', '_blank')` WebContent processes if JS never navigates within 15s
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, let orphan = self.deferredBlankTabWebViews.removeValue(forKey: key) else { return }
                orphan.webView.stopLoading()
                orphan.webView.navigationDelegate = nil
                orphan.webView.uiDelegate = nil
            }
            return deferredWV
        }

        if hasPopupDimensions {
            let w = max(360, CGFloat(windowFeatures.width?.doubleValue ?? 520))
            let h = max(420, CGFloat(windowFeatures.height?.doubleValue ?? 680))
            let popupWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: h), configuration: configuration)
            popupWebView.uiDelegate = self
            popupWebView.navigationDelegate = self
            popupWebView.customUserAgent = webView.customUserAgent
            presentAuxiliaryPopupPanel(
                for: popupWebView,
                title: navigationAction.request.url?.host ?? "Arko Sign In",
                width: w,
                height: h
            )
            return popupWebView
        }
        if !target.isEmpty {
            delegate?.surface(tabId, didRequestOpenNewTab: target, inBackground: inBackground)
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        deferredBlankTabWebViews.removeValue(forKey: ObjectIdentifier(webView))
        if let popupWin = auxiliaryPopupWindows.removeValue(forKey: ObjectIdentifier(webView)) {
            popupWin.close()
        }
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        if let win = webView.window {
            panel.beginSheetModal(for: win) { resp in
                completionHandler(resp == .OK ? panel.urls : nil)
            }
        } else {
            let resp = panel.runModal()
            completionHandler(resp == .OK ? panel.urls : nil)
        }
    }

    #if compiler(>=6.2)
    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        presentJavaScriptAlert(message: message, frame: frame, completionHandler: completionHandler)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        presentJavaScriptConfirm(message: message, frame: frame, completionHandler: completionHandler)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        presentJavaScriptPrompt(prompt: prompt, defaultText: defaultText, frame: frame, completionHandler: completionHandler)
    }
    #else
    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @Sendable () -> Void
    ) {
        presentJavaScriptAlert(message: message, frame: frame, completionHandler: completionHandler)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @Sendable (Bool) -> Void
    ) {
        presentJavaScriptConfirm(message: message, frame: frame, completionHandler: completionHandler)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @Sendable (String?) -> Void
    ) {
        presentJavaScriptPrompt(prompt: prompt, defaultText: defaultText, frame: frame, completionHandler: completionHandler)
    }
    #endif

    private func presentJavaScriptAlert(
        message: String,
        frame: WKFrameInfo,
        completionHandler: () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "Page Alert"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
        completionHandler()
    }

    private func presentJavaScriptConfirm(
        message: String,
        frame: WKFrameInfo,
        completionHandler: (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "Confirm"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    private func presentJavaScriptPrompt(
        prompt: String,
        defaultText: String?,
        frame: WKFrameInfo,
        completionHandler: (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "Prompt"
        alert.informativeText = prompt
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.stringValue = defaultText ?? ""
        alert.accessoryView = input
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn ? input.stringValue : nil)
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        let proto = origin.protocol.lowercased()
        let isLocal = origin.host == "localhost" || origin.host == "127.0.0.1"
        guard proto == "https" || isLocal else {
            decisionHandler(.deny)
            return
        }
        decisionHandler(.prompt)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        // Once first frame commits, allow opaque backing for fastest tile compositing
        webView.setValue(true, forKey: "drawsBackground")
        if let u = webView.url?.absoluteString {
            delegate?.surface(tabId, didUpdateURL: u, canGoBack: webView.canGoBack, canGoForward: webView.canGoForward)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let deferred = deferredBlankTabWebViews[ObjectIdentifier(webView)] {
            let currentURL = webView.url?.absoluteString ?? ""
            if currentURL.isEmpty || currentURL == "about:blank" {
                let title = (webView.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty && title != "about:blank" {
                    deferredBlankTabWebViews.removeValue(forKey: ObjectIdentifier(webView))
                    presentAuxiliaryPopupPanel(for: deferred.webView, title: title, width: 820, height: 640)
                }
            }
            return
        }
        guard webView === self.webView else { return }
        delegate?.surface(tabId, didUpdateLoading: false, progress: 1.0)
        if let t = webView.title, !t.isEmpty {
            delegate?.surface(tabId, didUpdateTitle: t)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        let wvKey = ObjectIdentifier(webView)
        if let deferred = deferredBlankTabWebViews[wvKey] {
            let target = navigationAction.request.url?.absoluteString ?? ""
            if !target.isEmpty && target != "about:blank" {
                let lower = target.lowercased()
                let isHTTP = lower.hasPrefix("http://") || lower.hasPrefix("https://")
                let method = (navigationAction.request.httpMethod ?? "GET").uppercased()
                deferredBlankTabWebViews.removeValue(forKey: wvKey)
                if isHTTP && method == "GET" {
                    deferred.webView.navigationDelegate = nil
                    deferred.webView.uiDelegate = nil
                    decisionHandler(.cancel, preferences)
                    delegate?.surface(tabId, didRequestOpenNewTab: target, inBackground: deferred.inBackground)
                    return
                }
                presentAuxiliaryPopupPanel(
                    for: deferred.webView,
                    title: navigationAction.request.url?.host ?? "Arko",
                    width: 960,
                    height: 720
                )
            }
        }

        if webView === self.webView,
           navigationAction.navigationType == .linkActivated,
           let target = navigationAction.request.url?.absoluteString,
           (target.lowercased().hasPrefix("http://") || target.lowercased().hasPrefix("https://")) {
            let isCmdOrMiddle = navigationAction.modifierFlags.contains(.command) || navigationAction.buttonNumber == 2
            let isShiftOnly = navigationAction.modifierFlags.contains(.shift) && !isCmdOrMiddle
            if isCmdOrMiddle || isShiftOnly {
                let inBg = isCmdOrMiddle && !navigationAction.modifierFlags.contains(.shift)
                decisionHandler(.cancel, preferences)
                delegate?.surface(tabId, didRequestOpenNewTab: target, inBackground: inBg)
                return
            }
        }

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
        attachDownload(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        attachDownload(download)
    }

    private func attachDownload(_ download: WKDownload) {
        let dlId = "dl-\(UUID().uuidString.lowercased())"
        downloadMeta.setObject(["id": dlId] as NSDictionary, forKey: download)
        activeDownloadsById[dlId] = download
        download.delegate = self
    }

    fileprivate func cancelActiveDownload(id: String) -> Bool {
        guard let dl = activeDownloadsById.removeValue(forKey: id) else { return false }
        downloadObservers.removeValue(forKey: id)
        dl.cancel { _ in }
        return true
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        let meta = downloadMeta.object(forKey: download)
        let dlId = (meta?["id"] as? String) ?? "dl-\(UUID().uuidString.lowercased())"

        let fm = FileManager.default
        let downloadsDir = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        try? fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        let baseName = suggestedFilename.isEmpty ? "download" : suggestedFilename
        let ext = (baseName as NSString).pathExtension
        let stem = (baseName as NSString).deletingPathExtension
        var destURL = downloadsDir.appendingPathComponent(baseName)
        var n = 1
        while fm.fileExists(atPath: destURL.path) && n < 200 {
            let next = ext.isEmpty ? "\(stem) (\(n))" : "\(stem) (\(n)).\(ext)"
            destURL = downloadsDir.appendingPathComponent(next)
            n += 1
        }

        let total = max(0, response.expectedContentLength)
        downloadMeta.setObject(["id": dlId, "name": destURL.lastPathComponent, "path": destURL.path] as NSDictionary, forKey: download)

        delegate?.surfaceDidUpdateDownload(
            DownloadStatusItem(
                id: dlId,
                fileName: destURL.lastPathComponent,
                destinationPath: destURL.path,
                receivedBytes: 0,
                totalBytes: total,
                isFinished: false,
                failed: false
            )
        )

        let fileName = destURL.lastPathComponent
        let destPath = destURL.path
        final class DownloadProgressThrottle: @unchecked Sendable {
            let lock = NSLock()
            var lastEmitTime: CFAbsoluteTime = 0
        }
        let throttle = DownloadProgressThrottle()
        downloadObservers[dlId] = download.progress.observe(\.completedUnitCount, options: [.new]) { [weak self] prog, _ in
            let done = prog.completedUnitCount
            let tot = max(0, prog.totalUnitCount)
            let now = CFAbsoluteTimeGetCurrent()
            throttle.lock.lock()
            let shouldEmit = (tot > 0 && done >= tot) || (now - throttle.lastEmitTime >= 0.08)
            if shouldEmit {
                throttle.lastEmitTime = now
            }
            throttle.lock.unlock()
            guard shouldEmit else { return }
            Task { @MainActor [weak self] in
                self?.delegate?.surfaceDidUpdateDownload(
                    DownloadStatusItem(
                        id: dlId,
                        fileName: fileName,
                        destinationPath: destPath,
                        receivedBytes: done,
                        totalBytes: tot,
                        isFinished: false,
                        failed: false
                    )
                )
            }
        }
        return destURL
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let meta = downloadMeta.object(forKey: download),
              let dlId = meta["id"] as? String
        else { return }
        activeDownloadsById.removeValue(forKey: dlId)
        downloadObservers.removeValue(forKey: dlId)
        delegate?.surfaceDidUpdateDownload(
            DownloadStatusItem(
                id: dlId,
                fileName: (meta["name"] as? String) ?? "download",
                destinationPath: (meta["path"] as? String) ?? "",
                receivedBytes: download.progress.completedUnitCount,
                totalBytes: max(download.progress.completedUnitCount, download.progress.totalUnitCount),
                isFinished: true,
                failed: false
            )
        )
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let meta = downloadMeta.object(forKey: download),
              let dlId = meta["id"] as? String
        else { return }
        activeDownloadsById.removeValue(forKey: dlId)
        downloadObservers.removeValue(forKey: dlId)
        delegate?.surfaceDidUpdateDownload(
            DownloadStatusItem(
                id: dlId,
                fileName: (meta["name"] as? String) ?? "download",
                destinationPath: (meta["path"] as? String) ?? "",
                receivedBytes: download.progress.completedUnitCount,
                totalBytes: download.progress.totalUnitCount,
                isFinished: true,
                failed: true
            )
        )
    }
}

@MainActor
final class WKWebSurfaceBackend: WebSurfaceBackend {
    let kind: WebSurfaceBackendKind = .nativeWebKit120Hz
    weak var delegate: WebSurfaceEventsDelegate?

    private let chromiumVersion: String
    private let unpackedExtensionDirs: [URL]
    private var activeHandlesByTab: [String: WKWebSurfaceHandleImpl] = [:]
    private var warmPoolByPartition: [String: WKWebSurfaceHandleImpl] = [:]
    private var extensionControllers: [String: AnyObject] = [:]
    private static var sharedUserScripts: [String: WKUserScript] = [:]

    private static func sharedAgentUserScript(
        language: String,
        isDark: Bool,
        selectionToolbarEnabled: Bool
    ) -> WKUserScript {
        let key = "\(language == "en" ? "en" : "zh")|\(isDark ? 1 : 0)|\(selectionToolbarEnabled ? 1 : 0)"
        if let cached = sharedUserScripts[key] {
            return cached
        }
        let scriptSource = WebPageAgentScript.source(
            language: language,
            isDark: isDark,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
        let userScript = WKUserScript(
            source: scriptSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: WKWebSurfaceHandleImpl.isolatedAgentWorld
        )
        sharedUserScripts[key] = userScript
        return userScript
    }

    func evictWarmPool() {
        for (_, warm) in warmPoolByPartition {
            warm.teardown()
        }
        warmPoolByPartition.removeAll()
    }

    init(chromiumVersion: String, autoloadExtensionPathsCSV: String = "") {
        self.chromiumVersion = chromiumVersion
        self.unpackedExtensionDirs = autoloadExtensionPathsCSV
            .split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        // Pre-compile default content blocker list off the critical navigation path!
        Task { @MainActor in
            _ = await ArkoAdTrackerBlockerRegistry.ruleList(disabledDomains: [])
        }
    }

    @available(macOS 15.4, *)
    private func extensionController(for partition: String) -> WKWebExtensionController {
        if let existing = extensionControllers[partition] as? WKWebExtensionController {
            return existing
        }
        let cfg = WKWebExtensionController.Configuration(identifier: SpaceDataStoreRegistry.uuid(for: partition))
        let ctrl = WKWebExtensionController(configuration: cfg)
        extensionControllers[partition] = ctrl

        // Mount unpacked MV3 extensions per-Profile so secondary Spaces (`Work`, `Research`)
        // enjoy isolated MV3 extension storage & content scripts on WebKit!
        let dirs = unpackedExtensionDirs
        if !dirs.isEmpty {
            Task { @MainActor in
                for dirURL in dirs {
                    if let ext = try? await WKWebExtension(resourceBaseURL: dirURL) {
                        let ctx = WKWebExtensionContext(for: ext)
                        for perm in ext.requestedPermissions {
                            ctx.setPermissionStatus(.grantedExplicitly, for: perm)
                        }
                        for pattern in ext.requestedPermissionMatchPatterns {
                            ctx.setPermissionStatus(.grantedExplicitly, for: pattern)
                        }
                        try? ctrl.load(ctx)
                    }
                }
            }
        }
        return ctrl
    }

    private func buildConfiguration(
        partition: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) -> WKWebViewConfiguration {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = SpaceDataStoreRegistry.dataStore(for: partition)
        if #available(macOS 15.4, *) {
            cfg.webExtensionController = extensionController(for: partition)
        }
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        cfg.preferences.isElementFullscreenEnabled = true
        if cfg.preferences.responds(to: NSSelectorFromString("setAllowsPictureInPictureMediaPlayback:")) {
            cfg.preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        }
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        cfg.applicationNameForUserAgent = "Chrome/\(chromiumVersion) Safari/537.36"

        let userScript = Self.sharedAgentUserScript(
            language: language,
            isDark: isDark,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
        cfg.userContentController.addUserScript(userScript)
        return cfg
    }

    func acquireSurface(
        tabId: String,
        partition: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) -> WebSurfaceHandle {
        if let warm = warmPoolByPartition.removeValue(forKey: partition) {
            warm.tabId = tabId
            warm.backend = self
            warm.delegate = delegate
            warm.applyTheme(isDark: isDark, language: language, selectionToolbarEnabled: selectionToolbarEnabled)
            activeHandlesByTab[tabId] = warm
            return warm
        }

        let cfg = buildConfiguration(
            partition: partition,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
        let langEscaped = language == "en" ? "en" : "zh-CN"
        let surface = WKWebSurfaceHandleImpl(
            tabId: tabId,
            partition: partition,
            configuration: cfg,
            chromiumVersion: chromiumVersion,
            isDark: isDark
        )
        surface.seedInitialThemeSignature(
            "\(isDark ? 1 : 0)|\(langEscaped)|\(selectionToolbarEnabled ? 1 : 0)|0"
        )
        surface.backend = self
        surface.delegate = delegate
        activeHandlesByTab[tabId] = surface
        return surface
    }

    fileprivate func rebindActiveHandle(from oldTabId: String, to newTabId: String, handle: WKWebSurfaceHandleImpl) {
        if !oldTabId.isEmpty, activeHandlesByTab[oldTabId] === handle {
            activeHandlesByTab.removeValue(forKey: oldTabId)
        }
        if !newTabId.isEmpty {
            activeHandlesByTab[newTabId] = handle
        }
    }

    fileprivate func unregisterSurface(tabId: String, handle: WKWebSurfaceHandleImpl) {
        if !tabId.isEmpty, activeHandlesByTab[tabId] === handle {
            activeHandlesByTab.removeValue(forKey: tabId)
        }
    }

    @discardableResult
    func cancelDownload(id: String) -> Bool {
        for (_, h) in activeHandlesByTab where h.cancelActiveDownload(id: id) {
            return true
        }
        return false
    }

    func prewarmSurface(
        for partition: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) {
        guard warmPoolByPartition[partition] == nil, warmPoolByPartition.count < 3 else { return }
        let cfg = buildConfiguration(
            partition: partition,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
        let langEscaped = language == "en" ? "en" : "zh-CN"
        let warm = WKWebSurfaceHandleImpl(
            tabId: "",
            partition: partition,
            configuration: cfg,
            chromiumVersion: chromiumVersion,
            isDark: isDark
        )
        warm.seedInitialThemeSignature(
            "\(isDark ? 1 : 0)|\(langEscaped)|\(selectionToolbarEnabled ? 1 : 0)|0"
        )
        warmPoolByPartition[partition] = warm
    }

    func preconnectOrigin(_ originURL: String, partition: String) {
        let hostHandle: WKWebSurfaceHandleImpl?
        if let warm = warmPoolByPartition[partition],
           (warm.currentURL.isEmpty || warm.currentURL == "about:blank") {
            hostHandle = warm
        } else {
            hostHandle = activeHandlesByTab.values.first(where: {
                $0.partition == partition && !$0.currentURL.isEmpty && $0.currentURL != "about:blank"
            })
        }
        guard let targetHandle = hostHandle,
              targetHandle.preconnectedOrigins.count < 8,
              targetHandle.preconnectedOrigins.insert(originURL).inserted,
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
        targetHandle.webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func shutdown() {
        for (_, warm) in warmPoolByPartition {
            warm.teardown()
        }
        warmPoolByPartition.removeAll()
    }
}

/// Hybrid Dual-Engine Router combining Safari-grade 120Hz Low-Power `WKWebSurfaceBackend`
/// (with isolated per-Profile `WKWebExtensionController` MV3) and full Blink/V8 `CEFWebSurfaceBackend`
/// inside the same window and Split View!
@MainActor
final class CompositeWebSurfaceBackend: WebSurfaceBackend {
    static let speculativeTabId = "__speculative_prerender__"

    private struct SpeculativePrerenderSlot {
        let handle: WebSurfaceHandle
        var requestedURL: String
        let partition: String
        let backendKind: WebSurfaceBackendKind
        var updatedAt: CFAbsoluteTime
    }

    let webkitBackend: WKWebSurfaceBackend
    let cefBackend: CEFWebSurfaceBackend?
    private var speculativeSlot: SpeculativePrerenderSlot?

    var kind: WebSurfaceBackendKind {
        cefBackend != nil ? .embeddedCEF : .nativeWebKit120Hz
    }

    var isCefAvailable: Bool {
        cefBackend != nil
    }

    weak var delegate: WebSurfaceEventsDelegate? {
        didSet {
            webkitBackend.delegate = delegate
            cefBackend?.delegate = delegate
        }
    }

    init(webkitBackend: WKWebSurfaceBackend, cefBackend: CEFWebSurfaceBackend?) {
        self.webkitBackend = webkitBackend
        self.cefBackend = cefBackend
    }

    func acquireSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        enginePreference: SpaceEnginePreference,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool,
        isPinnedTab: Bool,
        adBlockEnabled: Bool,
        adBlockDisabledDomains: [String]
    ) -> WebSurfaceHandle {
        let resolvedKind = ArkoNativeRuntime.resolveEngine(
            preference: enginePreference,
            url: initialURL,
            cefAvailable: cefBackend != nil
        )
        if resolvedKind != .nativeWebKit120Hz, let cef = cefBackend {
            return cef.acquireSurface(
                tabId: tabId,
                partition: partition,
                initialURL: initialURL,
                isDark: isDark,
                language: language,
                selectionToolbarEnabled: selectionToolbarEnabled,
                isPinnedTab: isPinnedTab,
                adBlockEnabled: adBlockEnabled,
                adBlockDisabledDomains: adBlockDisabledDomains
            )
        }
        let handle = webkitBackend.acquireSurface(
            tabId: tabId,
            partition: partition,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
        // Attach compiled `WKContentRuleList` & pinned navigation flag BEFORE firing `startInitialLoad`
        // so first-wave subresources are blocked immediately and WebKit avoids mid-navigation rule resync!
        handle.applyAdTrackerBlocking(enabled: adBlockEnabled, disabledDomains: adBlockDisabledDomains)
        if isPinnedTab {
            handle.setPinnedNavigationContext(true)
        }
        if !initialURL.isEmpty && initialURL != "about:blank" {
            if let wkHandle = handle as? WKWebSurfaceHandleImpl {
                wkHandle.startInitialLoad(initialURL)
            } else {
                handle.load(url: initialURL)
            }
        }
        return handle
    }

    func acquireSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        enginePreference: SpaceEnginePreference,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) -> WebSurfaceHandle {
        acquireSurface(
            tabId: tabId,
            partition: partition,
            initialURL: initialURL,
            enginePreference: enginePreference,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled,
            isPinnedTab: false,
            adBlockEnabled: true,
            adBlockDisabledDomains: []
        )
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
            enginePreference: .auto,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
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
            enginePreference: .auto,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
    }

    func prewarmSurface(
        for partition: String,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool
    ) {
        if let cef = cefBackend {
            cef.prewarmSurface(
                for: partition,
                isDark: isDark,
                language: language,
                selectionToolbarEnabled: selectionToolbarEnabled
            )
        }
        webkitBackend.prewarmSurface(
            for: partition,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled
        )
    }

    func evictWarmPool() {
        cancelSpeculativePrerender()
        cefBackend?.evictWarmPool()
        webkitBackend.evictWarmPool()
    }

    func speculativePrerender(
        url: String,
        partition: String,
        enginePreference: SpaceEnginePreference,
        isDark: Bool,
        language: String,
        selectionToolbarEnabled: Bool,
        adBlockEnabled: Bool,
        adBlockDisabledDomains: [String]
    ) {
        let lowerPart = partition.lowercased()
        guard !lowerPart.contains("incognito"), !lowerPart.contains("ephemeral") else { return }

        let desiredKind = ArkoNativeRuntime.resolveEngine(
            preference: enginePreference,
            url: url,
            cefAvailable: cefBackend != nil
        )
        let now = CFAbsoluteTimeGetCurrent()

        if var existing = speculativeSlot {
            if existing.partition == partition && existing.backendKind == desiredKind {
                if ArkoNativeRuntime.urlsMatchForSpeculativeAdoption(existing.requestedURL, url) {
                    return
                }
                existing.requestedURL = url
                existing.updatedAt = now
                speculativeSlot = existing
                existing.handle.applyAdTrackerBlocking(enabled: adBlockEnabled, disabledDomains: adBlockDisabledDomains)
                existing.handle.setAudioMuted(true)
                existing.handle.load(url: url)
                return
            }
            speculativeSlot = nil
            existing.handle.teardown()
        }

        let handle = acquireSurface(
            tabId: Self.speculativeTabId,
            partition: partition,
            initialURL: url,
            enginePreference: enginePreference,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: selectionToolbarEnabled,
            isPinnedTab: false,
            adBlockEnabled: adBlockEnabled,
            adBlockDisabledDomains: adBlockDisabledDomains
        )
        // Always mute speculative background prerenders so autoplay media never leaks sound before `Enter`!
        handle.setAudioMuted(true)
        speculativeSlot = SpeculativePrerenderSlot(
            handle: handle,
            requestedURL: url,
            partition: partition,
            backendKind: handle.activeBackendKind,
            updatedAt: now
        )
    }

    func consumeSpeculativeSurface(
        forTabId tabId: String,
        matchingURL url: String,
        partition: String,
        desiredBackend: WebSurfaceBackendKind
    ) -> WebSurfaceHandle? {
        guard let slot = speculativeSlot else { return nil }
        let age = CFAbsoluteTimeGetCurrent() - slot.updatedAt
        if age > 45.0 {
            speculativeSlot = nil
            slot.handle.teardown()
            return nil
        }
        guard slot.partition == partition,
              slot.backendKind == desiredBackend,
              (ArkoNativeRuntime.urlsMatchForSpeculativeAdoption(slot.requestedURL, url) ||
               ArkoNativeRuntime.urlsMatchForSpeculativeAdoption(slot.handle.currentURL, url))
        else {
            return nil
        }
        speculativeSlot = nil
        slot.handle.rebind(tabId: tabId)
        return slot.handle
    }

    func cancelSpeculativePrerender() {
        guard let slot = speculativeSlot else { return }
        speculativeSlot = nil
        slot.handle.teardown()
    }

    func preconnect(
        to url: String,
        partition: String,
        enginePreference: SpaceEnginePreference
    ) {
        guard let comps = URLComponents(string: url),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = comps.host?.lowercased(),
              !host.isEmpty,
              host != "localhost",
              host != "127.0.0.1",
              host != "0.0.0.0"
        else { return }
        let portSuffix = comps.port.map { ":\($0)" } ?? ""
        let originURL = "\(scheme)://\(host)\(portSuffix)"

        let resolvedKind = ArkoNativeRuntime.resolveEngine(
            preference: enginePreference,
            url: url,
            cefAvailable: cefBackend != nil
        )
        if resolvedKind != .nativeWebKit120Hz, let cef = cefBackend {
            cef.preconnectOrigin(originURL, partition: partition)
        } else {
            webkitBackend.preconnectOrigin(originURL, partition: partition)
        }
    }

    @discardableResult
    func openChromeRuntimeWindow(
        url: String,
        partition: String,
        title: String,
        width: Int,
        height: Int,
        showToolbar: Bool
    ) -> Bool {
        cefBackend?.openChromeRuntimeWindow(
            url: url,
            partition: partition,
            title: title,
            width: width,
            height: height,
            showToolbar: showToolbar
        ) ?? false
    }

    @discardableResult
    func cancelDownload(id: String) -> Bool {
        if cefBackend?.cancelDownload(id: id) == true {
            return true
        }
        return webkitBackend.cancelDownload(id: id)
    }

    func acquireShadowSurface(
        tabId: String,
        partition: String,
        initialURL: String,
        isDark: Bool,
        language: String
    ) -> WebSurfaceHandle {
        let shadowId = tabId.hasPrefix("shadow-") ? tabId : "shadow-\(tabId)"
        if let cef = cefBackend {
            return cef.acquireShadowSurface(
                tabId: shadowId,
                partition: partition,
                initialURL: initialURL,
                isDark: isDark,
                language: language
            )
        }
        let wk = webkitBackend.acquireSurface(
            tabId: shadowId,
            partition: partition,
            isDark: isDark,
            language: language,
            selectionToolbarEnabled: false
        )
        if !initialURL.isEmpty && initialURL != "about:blank" {
            wk.load(url: initialURL)
        }
        return wk
    }

    /// Bidirectional Cookie Hot-Sync between Apple WebKit (`WKHTTPCookieStore`) and Chromium (`CefCookieManager`)
    /// for a Space's Profile partition so engine switches preserve logged-in user sessions seamlessly!
    func syncCookiesBetweenEngines(for partition: String) async {
        guard let cef = cefBackend else { return }
        let lower = partition.lowercased()
        if lower.contains("incognito") || lower.contains("ephemeral") {
            return
        }

        let wkCookieStore = SpaceDataStoreRegistry.dataStore(for: partition).httpCookieStore

        // Snapshot current Chromium partition cookies first so we preserve `SameSite=None` & host-only flags
        // and avoid overwriting identical cookies already stored in Chromium.
        let cefCookies = await cef.exportPartitionCookies(for: partition)
        var cefIndex: [String: ExportedCefCookieRecord] = [:]
        for item in cefCookies {
            let cleanHost = item.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            let normPath = item.path.isEmpty ? "/" : item.path
            cefIndex["\(cleanHost)\u{1F}\(normPath)\u{1F}\(item.name)"] = item
        }

        // 1. Push new or updated WebKit cookies -> Chromium partition (preserving host-only & SameSite attributes!)
        let wkCookies = await withCheckedContinuation { (cont: CheckedContinuation<[HTTPCookie], Never>) in
            wkCookieStore.getAllCookies { list in
                cont.resume(returning: list)
            }
        }
        var wkIndex: [String: HTTPCookie] = [:]
        var didMutateCef = false

        for cookie in wkCookies {
            let cleanDomain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !cleanDomain.isEmpty, !cookie.name.isEmpty else { continue }
            let normPath = cookie.path.isEmpty ? "/" : cookie.path
            let lookupKey = "\(cleanDomain.lowercased())\u{1F}\(normPath)\u{1F}\(cookie.name)"
            wkIndex[lookupKey] = cookie

            if let existingCef = cefIndex[lookupKey], existingCef.value == cookie.value {
                continue
            }

            let isHostPrefixed = cookie.name.hasPrefix("__Host-")
            let domainAttr: String
            if let existingCef = cefIndex[lookupKey] {
                domainAttr = (!isHostPrefixed && !existingCef.isHostOnly) ? existingCef.domain : ""
            } else {
                domainAttr = (!isHostPrefixed && cookie.domain.hasPrefix(".")) ? cookie.domain : ""
            }

            let mappedSameSite: Int32
            if cookie.sameSitePolicy == HTTPCookieStringPolicy.sameSiteLax {
                mappedSameSite = 2
            } else if cookie.sameSitePolicy == HTTPCookieStringPolicy.sameSiteStrict {
                mappedSameSite = 3
            } else if let rawSS = (cookie.properties?[HTTPCookiePropertyKey("SameSite")] as? String)?.lowercased(),
                      rawSS == "none" {
                mappedSameSite = 1
            } else if let existingCef = cefIndex[lookupKey], existingCef.sameSite != 0 {
                mappedSameSite = existingCef.sameSite
            } else {
                mappedSameSite = 0
            }

            let effectiveSecure = cookie.isSecure || isHostPrefixed || cookie.name.hasPrefix("__Secure-") || mappedSameSite == 1
            let scheme = effectiveSecure ? "https" : "http"
            let url = "\(scheme)://\(cleanDomain)\(normPath)"
            let expiresMs = cookie.expiresDate.map { Int64($0.timeIntervalSince1970 * 1000.0) } ?? 0
            if cef.setPartitionCookie(
                partition: partition,
                url: url,
                name: cookie.name,
                value: cookie.value,
                domain: domainAttr,
                path: isHostPrefixed ? "/" : normPath,
                secure: effectiveSecure,
                httpOnly: cookie.isHTTPOnly,
                sameSite: mappedSameSite,
                expiresEpochMs: expiresMs
            ) {
                didMutateCef = true
            }
        }
        if didMutateCef {
            _ = await cef.flushPartitionCookiesAsync(partition: partition)
        }

        // 2. Pull new or updated Chromium partition cookies -> WebKit `WKHTTPCookieStore`
        for item in cefCookies {
            let cleanHost = item.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !cleanHost.isEmpty, !item.name.isEmpty else { continue }
            let normPath = item.path.isEmpty ? "/" : item.path
            let lookupKey = "\(cleanHost.lowercased())\u{1F}\(normPath)\u{1F}\(item.name)"
            if let existingWk = wkIndex[lookupKey], existingWk.value == item.value {
                continue
            }

            let effectiveDomain = item.isHostOnly ? cleanHost : item.domain
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: item.name,
                .value: item.value,
                .domain: effectiveDomain,
                .path: normPath
            ]
            if item.isHostOnly, let originURL = URL(string: "\(item.secure ? "https" : "http")://\(cleanHost)\(normPath)") {
                props[.originURL] = originURL
            }
            if item.secure {
                props[.secure] = "TRUE"
            }
            if item.httpOnly {
                props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
            }
            if item.expiresMs > 0 {
                props[.expires] = Date(timeIntervalSince1970: TimeInterval(item.expiresMs) / 1000.0)
            }
            if item.sameSite == 2 {
                props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax
            } else if item.sameSite == 3 {
                props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict
            }
            if let httpCookie = HTTPCookie(properties: props) {
                await wkCookieStore.setCookie(httpCookie)
            }
        }
    }

    func shutdown() {
        cancelSpeculativePrerender()
        cefBackend?.shutdown()
        webkitBackend.shutdown()
    }
}

/// Factory that initializes the Hybrid `CompositeWebSurfaceBackend` (pairing Low-Power 120Hz WebKit
/// with Embedded Chromium CEF when bundled inside `Arko.app`, or pure WebKit during `swift test`).
enum WebSurfaceBackendFactory {
    @MainActor
    static func makeBackend(
        runtime: ArkoNativeRuntime,
        language: String = "zh-CN",
        autoloadExtensionPathsCSV: String = ""
    ) -> WebSurfaceBackend {
        let forceWebKit = ProcessInfo.processInfo.environment["ARKO_BACKEND"]?.lowercased() == "webkit"
        let wk = WKWebSurfaceBackend(
            chromiumVersion: runtime.chromiumBaselineVersion,
            autoloadExtensionPathsCSV: autoloadExtensionPathsCSV
        )
        let cef: CEFWebSurfaceBackend? = forceWebKit ? nil : CEFWebSurfaceBackend(
            chromiumBaselineVersion: runtime.chromiumBaselineVersion,
            language: language,
            autoloadExtensionPathsCSV: autoloadExtensionPathsCSV
        )
        return CompositeWebSurfaceBackend(webkitBackend: wk, cefBackend: cef)
    }
}
