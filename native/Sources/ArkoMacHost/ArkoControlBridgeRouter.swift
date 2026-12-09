import AppKit
import CEFBridgeObjC
import Foundation
import UniformTypeIdentifiers
import WebKit
import ArkoBrowserCore

struct BrowserImportPreloadProgress: Equatable {
    enum Phase: Int, Comparable {
        case structureAndSessions = 0
        case preloadingFavicons = 1
        case warmingWorkspace = 2
        case ready = 3

        static func < (lhs: Phase, rhs: Phase) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    let phase: Phase
    let fraction: Double
    let detailZh: String
    let detailEn: String
    var iconsCompleted: Int = 0
    var iconsTotal: Int = 0
}

// MARK: - Local `127.0.0.1` CLI/MCP Control Router, Chrome MV3 Extensions, Importer & Updater

@MainActor
extension ArkoBrowserViewModel {
    // MARK: - Connected Tools, Downloads & Updater

    var evaluatedConnectedTools: [ArkoConnectedToolItem] {
        ArkoConnectedToolsService.evaluateTools(
            tabs: activeSpaceTabs,
            recentHistory: workspace.cachedRecentHistoryForTools,
            preferences: preferences
        )
    }

    func connectTool(_ spec: ArkoConnectedToolSpec) {
        preferences.disconnectedToolIds.removeAll { $0 == spec.id }
        store.savePreferences(preferences)
        if let existing = activeSpaceTabs.first(where: { tab in
            spec.hostKeywords.contains(where: { tab.url.lowercased().contains($0) })
        }) {
            selectTab(existing.id)
        } else {
            _ = createTab(url: spec.loginURL, tier: .today, activate: true)
            showToast(isZh ? "请在打开的页面完成登录，Arko 将自动完成连接" : "Sign in on the opened tab — Arko will connect automatically")
        }
    }

    func disconnectTool(_ toolId: String) {
        if !preferences.disconnectedToolIds.contains(toolId) {
            preferences.disconnectedToolIds.append(toolId)
            store.savePreferences(preferences)
        }
        showToast(isZh ? "已断开工具连接" : "Disconnected tool")
    }

    func askAIWithConnectedTool(_ spec: ArkoConnectedToolSpec) {
        setAISidebarOpen(true)
        let chip = ArkoMentionChip(kind: .connectedTool, toolId: spec.id, title: spec.name, url: spec.homeURL)
        sendChatPrompt(
            isZh ? "请结合我的 \(spec.name) 最新上下文帮我梳理待处理事项。" : "Summarize my recent items and priorities from \(spec.name).",
            includeActiveTab: true,
            mentions: [chip]
        )
    }

    func clearCompletedDownloads() {
        workspace.downloads.removeAll { $0.isFinished || $0.failed }
    }

    func checkForAppUpdates() {
        let curVer = updateState.currentVersion
        updateState.status = .checking
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.updateState = await ArkoNativeUpdater.checkLatestRelease(currentVersion: curVer)
            if self.updateState.status == .upToDate {
                self.showToast(self.isZh ? "✓ 当前已是最新版本" : "✓ Arko is up to date")
            }
        }
    }

    func downloadAvailableUpdate() {
        guard let url = updateState.downloadURL else { return }
        let fileName = updateState.assetName ?? "Arko-Update.dmg"
        let expectedHash = updateState.expectedSHA512Base64
        updateState.status = .downloading
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let dest = try await ArkoNativeUpdater.downloadAsset(
                    from: url,
                    fileName: fileName,
                    expectedSHA512Base64: expectedHash
                )
                self.updateState.status = .downloaded
                self.updateState.downloadedFilePath = dest.path
                self.showToast(self.isZh ? "⬇️ 更新包已通过 SHA-512 校验并下载完成" : "⬇️ Verified SHA-512 & downloaded update")
            } catch {
                self.updateState.status = .error
                self.updateState.errorMessage = error.localizedDescription
            }
        }
    }

    func isCurrentDefaultBrowser() -> Bool {
        guard let probeURL = URL(string: "https://arko.browser"),
              let defaultAppURL = NSWorkspace.shared.urlForApplication(toOpen: probeURL)
        else { return false }
        let myBundleURL = Bundle.main.bundleURL.standardizedFileURL
        if defaultAppURL.standardizedFileURL == myBundleURL {
            return true
        }
        if let defaultBundle = Bundle(url: defaultAppURL),
           let defaultId = defaultBundle.bundleIdentifier {
            let myId = Bundle.main.bundleIdentifier ?? "com.mistbreak.arko"
            return defaultId.caseInsensitiveCompare(myId) == .orderedSame
        }
        return false
    }

    func promptSetDefaultBrowser(onResult: (@MainActor (Bool, String?) -> Void)? = nil) {
        let appURL = Bundle.main.bundleURL
        guard appURL.pathExtension == "app" else {
            let msg = isZh ? "请在打包后的 Arko.app 中设为默认浏览器" : "Run packaged Arko.app to set default browser"
            showToast(msg)
            onResult?(false, msg)
            return
        }
        NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "https") { [weak self] err in
            Task { @MainActor in
                if let err {
                    self?.showToast("⚠️ \(err.localizedDescription)")
                    onResult?(false, err.localizedDescription)
                } else {
                    NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "http", completion: { _ in })
                    let okMsg = self?.isZh == true ? "已在系统弹窗中请求将 Arko 设为默认浏览器" : "Requested Arko as default browser in macOS"
                    self?.showToast("✓ \(okMsg)")
                    onResult?(true, okMsg)
                }
            }
        }
    }

    // MARK: - Chrome MV3 Extensions Management & Popups

    func installUnpackedExtensionViaPanel() {
        let panel = NSOpenPanel()
        panel.title = isZh ? "选择本地已解压的 Chrome MV3 扩展目录（含 manifest.json）" : "Select Unpacked Chrome MV3 Extension Directory"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = isZh ? "加载扩展" : "Load Extension"

        guard panel.runModal() == .OK, let folderURL = panel.url else { return }
        do {
            let ext = try extensionManager.installUnpackedExtension(from: folderURL)
            installedExtensions = extensionManager.loadInstalledExtensions()
            injectInstalledExtensionsIntoLiveTabs()
            showToast(isZh ? "🧩 已加载扩展：\(ext.name) (v\(ext.version))" : "🧩 Loaded extension: \(ext.name) (v\(ext.version))")
        } catch {
            showToast("⚠️ \(error.localizedDescription)")
        }
    }

    func installCRXFileViaPanel() {
        let panel = NSOpenPanel()
        panel.title = isZh ? "选择 Chrome 扩展安装包 (.crx / .zip)" : "Select Chrome Extension Package (.crx / .zip)"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if let crxType = UTType(filenameExtension: "crx") {
            panel.allowedContentTypes = [crxType, .zip]
        }
        guard panel.runModal() == .OK, let fileURL = panel.url else { return }
        do {
            let rawData = try Data(contentsOf: fileURL)
            let ext = try extensionManager.unpackAndInstallCRXData(rawData)
            installedExtensions = extensionManager.loadInstalledExtensions()
            injectInstalledExtensionsIntoLiveTabs()
            showToast(isZh ? "🧩 已解包安装扩展：\(ext.name)" : "🧩 Installed CRX extension: \(ext.name)")
        } catch {
            showToast("⚠️ \(error.localizedDescription)")
        }
    }

    func installExtensionFromWebStoreAsync(
        input: String,
        onComplete: (@MainActor (Result<ArkoExtensionRecord, Error>) -> Void)? = nil
    ) {
        let chromiumVer = CEFWebSurfaceBackend.liveChromiumVersionFallback("156.0.8078.129")
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let ext = try await self.extensionManager.installFromChromeWebStore(
                    input: input,
                    chromiumVersion: chromiumVer
                )
                self.installedExtensions = self.extensionManager.loadInstalledExtensions()
                self.injectInstalledExtensionsIntoLiveTabs()
                self.showToast(self.isZh ? "🧩 已从 Chrome 应用商店安装：\(ext.name)" : "🧩 Installed from Web Store: \(ext.name)")
                onComplete?(.success(ext))
            } catch {
                self.showToast("⚠️ \(error.localizedDescription)")
                onComplete?(.failure(error))
            }
        }
    }

    func openChromeExtensionsNativeManager() {
        guard surfaceBackend.isCefAvailable else {
            settingsSelectedTab = "extensions"
            settingsOpen = true
            onLayoutChangeRequested?(false, false)
            return
        }
        settingsOpen = false
        extensionsPopoverOpen = false
        let targetURL = "chrome://extensions"
        if let existing = activeSpaceTabs.first(where: { $0.url.lowercased().hasPrefix("chrome://extensions") }) {
            selectTab(existing.id)
        } else if let cur = activeTab, cur.url == "arko://newtab" {
            navigateActiveOrTargetTab(input: targetURL, targetTabId: cur.id)
        } else {
            _ = createTab(url: targetURL, tier: .today, activate: true)
        }
    }

    func openChromePasswordManager(forPartition explicitPartition: String? = nil, profileLabel: String? = nil) {
        guard surfaceBackend.isCefAvailable else {
            showToast(
                isZh
                    ? "当前运行在纯 WebKit 轻量模式，请使用打包后的 Arko.app 以打开 Chromium 密码管理器"
                    : "Chromium Password Manager requires the bundled CEF runtime inside Arko.app"
            )
            return
        }
        let targetPartition = explicitPartition ?? activeSpace.profileDirectory
        settingsOpen = false
        if activeSpace.profileDirectory != targetPartition,
           let matchingSpace = spaces.first(where: { $0.profileDirectory == targetPartition }) {
            switchSpace(to: matchingSpace.id)
        }
        if activeSpace.profileDirectory == targetPartition {
            let targetURL = "chrome://password-manager/passwords"
            if let existing = activeSpaceTabs.first(where: { $0.url.lowercased().hasPrefix("chrome://password-manager") }) {
                selectTab(existing.id)
            } else if let cur = activeTab, cur.url == "arko://newtab" {
                navigateActiveOrTargetTab(input: targetURL, targetTabId: cur.id)
            } else {
                _ = createTab(url: targetURL, tier: .today, activate: true)
            }
            return
        }
        let titleSuffix = (profileLabel?.isEmpty == false) ? " (\(profileLabel!))" : ""
        _ = surfaceBackend.openChromeRuntimeWindow(
            url: "chrome://password-manager/passwords",
            partition: targetPartition,
            title: (isZh ? "Arko — 密码管理器" : "Arko — Password Manager") + titleSuffix,
            width: 980,
            height: 700,
            showToolbar: false
        )
    }

    func openChromeWebStoreWindow() {
        let storeURL = "https://chromewebstore.google.com/category/extensions"
        if let cur = activeTab, cur.url == "arko://newtab" {
            navigateActiveOrTargetTab(input: storeURL, targetTabId: cur.id)
        } else {
            _ = createTab(url: storeURL, tier: .today, activate: true)
        }
    }

    func openExtensionOptionsPage(_ ext: ArkoExtensionRecord) {
        let optionsURL: String?
        if surfaceBackend.isCefAvailable, let chromeOpts = ext.chromeExtensionOptionsURL {
            optionsURL = chromeOpts
        } else if let localOpts = ext.localOptionsFileURL {
            optionsURL = localOpts.absoluteString
        } else {
            optionsURL = ext.chromeExtensionOptionsURL
        }
        guard let targetURL = optionsURL else { return }
        extensionsPopoverOpen = false
        _ = createTab(url: targetURL, tier: .today, activate: true)
    }

    func syncExtensionsFromLocalBrowserAsync(
        preferredCandidate: DetectedBrowserCandidate? = nil,
        onComplete: (@MainActor (Int, ImportSourceBrowserKind?) -> Void)? = nil
    ) {
        let extMgr = self.extensionManager
        let hasArcSpaces = self.spaces.contains(where: { $0.id.hasPrefix("arc-") })
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await Task.detached(priority: .userInitiated) { () -> (Int, ImportSourceBrowserKind?) in
                if let cand = preferredCandidate {
                    let c = ArkoNativeImporter.importExtensionsFromBrowser(cand, into: extMgr)
                    return (c, cand.kind)
                }
                let res = ArkoNativeImporter.backfillExtensionsFromDetectedBrowsers(
                    into: extMgr,
                    preferArc: hasArcSpaces
                )
                return (res.count, res.sourceBrowser)
            }.value

            self.installedExtensions = self.extensionManager.reloadInstalledExtensions()
            self.injectInstalledExtensionsIntoLiveTabs()
            if result.0 > 0 {
                let bName = result.1?.displayName ?? (self.isZh ? "本地浏览器" : "Browser")
                self.showToast(
                    self.isZh
                        ? "🧩 已从 \(bName) 同步 \(result.0) 个扩展插件"
                        : "🧩 Imported \(result.0) extensions from \(bName)"
                )
            } else {
                self.showToast(
                    self.isZh
                        ? "未在本机浏览器中发现新的可迁入扩展"
                        : "No new extensions found in local browsers"
                )
            }
            onComplete?(result.0, result.1)
        }
    }

    func openExtensionActionPopup(_ ext: ArkoExtensionRecord) {
        closeExtensionActionPopup(notifyLayout: false)
        let popupURL: String?
        if surfaceBackend.isCefAvailable, let chromePopup = ext.chromeExtensionPopupURL {
            popupURL = chromePopup
        } else if let localFile = ext.localPopupFileURL {
            popupURL = localFile.absoluteString
        } else {
            popupURL = ext.chromeExtensionPopupURL
        }

        guard let targetURL = popupURL else {
            if ext.optionsRelativePath != nil {
                openExtensionOptionsPage(ext)
                return
            }
            showToast(
                isZh
                    ? "🧩「\(ext.name)」已在后台自动生效"
                    : "🧩 \(ext.name) is active on matching pages"
            )
            return
        }

        let popId = "extpopup-\(ext.id)"
        let handle = surfaceBackend.acquireSurface(
            tabId: popId,
            partition: activeSpace.profileDirectory,
            initialURL: targetURL,
            enginePreference: surfaceBackend.isCefAvailable ? .chromiumFull : activeSpace.preferredEngine,
            isDark: effectiveIsDark,
            language: preferences.language,
            selectionToolbarEnabled: false
        )
        handle.load(url: targetURL)
        extensionPopupSurfaceHandle = handle
        extensionsPopoverOpen = false
        activeExtensionPopup = ActiveExtensionPopupState(
            id: popId,
            extensionRecord: ext,
            targetURL: targetURL
        )
        onLayoutChangeRequested?(false, false)
        onSurfaceFocusRequested?(handle)
    }

    func closeExtensionActionPopup(notifyLayout: Bool = true) {
        let hadPopup = (activeExtensionPopup != nil || extensionPopupSurfaceHandle != nil)
        activeExtensionPopup = nil
        if let h = extensionPopupSurfaceHandle {
            extensionPopupSurfaceHandle = nil
            h.teardown()
        }
        if notifyLayout && hadPopup {
            onLayoutChangeRequested?(false, false)
            if let curTab = activeTab, let mainHandle = surfacesByTabId[curTab.id] {
                onSurfaceFocusRequested?(mainHandle)
            }
        }
    }

    func toggleExtensionEnabled(_ id: String) {
        guard let cur = installedExtensions.first(where: { $0.id == id }) else { return }
        extensionManager.setExtensionEnabled(id, enabled: !cur.enabled)
        installedExtensions = extensionManager.loadInstalledExtensions()
        if !cur.enabled {
            injectInstalledExtensionsIntoLiveTabs()
        }
    }

    func toggleExtensionPinned(_ id: String) {
        guard let cur = installedExtensions.first(where: { $0.id == id }) else { return }
        extensionManager.setExtensionPinned(id, pinned: !cur.pinnedInToolbar)
        installedExtensions = extensionManager.loadInstalledExtensions()
    }

    func removeExtension(_ id: String) {
        if activeExtensionPopup?.extensionRecord.id == id {
            closeExtensionActionPopup()
        }
        extensionManager.removeExtension(id)
        installedExtensions = extensionManager.loadInstalledExtensions()
        showToast(isZh ? "已移除扩展" : "Removed extension")
    }

    func injectInstalledExtensionsIntoLiveTabs() {
        for tab in tabs where !Self.isInternalURL(tab.url) {
            if let handle = surfacesByTabId[tab.id],
               let payload = extensionManager.buildMatchingContentScriptPayload(for: tab.url) {
                Task { @MainActor in
                    _ = try? await handle.evaluateJavaScriptString(payload)
                }
            }
        }
    }

    // MARK: - DevTools & Browser Data Migration

    func openDevToolsForActiveTab() {
        if let peekHandle = peekSurfaceHandle {
            peekHandle.openDevTools()
            return
        }
        let targetTab = activeSplitView.enabled
            ? (activeSplitView.activePane == "right" ? rightSplitTab : leftSplitTab) ?? activeTab
            : activeTab
        guard let tab = targetTab, let surface = surfacesByTabId[tab.id] else {
            showToast(isZh ? "请先打开一个网页标签页以检查元素" : "Open a web tab first to launch DevTools")
            return
        }
        surface.openDevTools()
        if surfaceBackend.kind == .embeddedCEF {
            showToast(isZh ? "🔧 已打开 Chrome DevTools" : "🔧 Opened Chrome DevTools")
        }
    }

    func importBrowserDataAsync(
        _ candidate: DetectedBrowserCandidate,
        includeCookies: Bool = true,
        includePasswords: Bool = true,
        replaceStarterSpaces: Bool = true,
        onlySessionsAndPasswords: Bool = false,
        onProgress: (@MainActor (BrowserImportPreloadProgress) -> Void)? = nil,
        onComplete: @escaping @MainActor (NativeBrowserImportSummary) -> Void
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }

            onProgress?(
                BrowserImportPreloadProgress(
                    phase: .structureAndSessions,
                    fraction: 0.10,
                    detailZh: onlySessionsAndPasswords
                        ? "正在请求钥匙串授权并解密登录态与密码库…"
                        : "正在解析空间、多级目录、书签与登录凭证…",
                    detailEn: onlySessionsAndPasswords
                        ? "Requesting Keychain access & decrypting sessions and passwords…"
                        : "Parsing Spaces, nested folders, bookmarks & credentials…"
                )
            )
            try? await Task.sleep(nanoseconds: 60_000_000)

            let cefAvailable = self.surfaceBackend.isCefAvailable || self.surfaceBackend.kind == .embeddedCEF
            let isChromiumSource = candidate.kind != .safari
            let previousExtIds = Set(self.installedExtensions.map(\.id))
            let summary = await self.persistence.runBrowserImport(
                candidate: candidate,
                includeCookies: includeCookies && isChromiumSource,
                includePasswords: includePasswords && cefAvailable && isChromiumSource,
                includeSiteStorage: includeCookies && cefAvailable && isChromiumSource,
                includeExtensions: false,
                replaceStarterSpaces: replaceStarterSpaces,
                onlySessionsAndPasswords: onlySessionsAndPasswords,
                extensionManager: nil,
                isCefPartitionLoaded: { part in
                    part.withCString { cPart in
                        arko_cef_is_partition_context_loaded(cPart)
                    }
                }
            )
            if !onlySessionsAndPasswords {
                self.installedExtensions = self.extensionManager.reloadInstalledExtensions()
                if summary.importedExtensions > 0 {
                    self.injectInstalledExtensionsIntoLiveTabs()
                }
            }
            let addedNewBackgroundExt = !onlySessionsAndPasswords && cefAvailable && self.installedExtensions.contains {
                !previousExtIds.contains($0.id) && ($0.serviceWorkerPath != nil || $0.popupRelativePath != nil)
            }

            if !summary.decryptedCookies.isEmpty {
                onProgress?(
                    BrowserImportPreloadProgress(
                        phase: .structureAndSessions,
                        fraction: 0.28,
                        detailZh: "正在同步 \(summary.decryptedCookies.count) 项多档案登录态（Cookies）…",
                        detailEn: "Syncing \(summary.decryptedCookies.count) multi-Profile login cookies…"
                    )
                )
            }

            var injectedCookies = 0
            var touchedPartitions = Set<String>()
            var loadedCefPartitions = Set<String>()

            if cefAvailable {
                // Only hot-inject via Mojo `SetCookie` into partitions ALREADY loaded in CEF memory!
                // Unloaded partitions already received a 100% lossless re-encrypted `Cookies` SQLite file on disk
                // (preserving CHIPS `top_frame_site_key` & session cookies without spinning up inactive BrowserContexts).
                var loadedByPart: [String: Bool] = [:]
                var opsSinceYield = 0

                for ck in summary.decryptedCookies {
                    touchedPartitions.insert(ck.partitionId)
                    let isLoaded: Bool
                    if let cached = loadedByPart[ck.partitionId] {
                        isLoaded = cached
                    } else {
                        let flag = ck.partitionId.withCString { arko_cef_is_partition_context_loaded($0) }
                        loadedByPart[ck.partitionId] = flag
                        isLoaded = flag
                    }
                    guard isLoaded else {
                        injectedCookies += 1
                        continue
                    }

                    let ok = ck.partitionId.withCString { cPart in
                        ck.url.withCString { cUrl in
                            ck.name.withCString { cName in
                                ck.value.withCString { cVal in
                                    ck.domain.withCString { cDom in
                                        ck.path.withCString { cPath in
                                            arko_cef_set_partition_cookie_ex(
                                                cPart,
                                                cUrl,
                                                cName,
                                                cVal,
                                                cDom,
                                                cPath,
                                                ck.isSecure,
                                                ck.isHttpOnly,
                                                ck.sameSite,
                                                ck.expiresEpochMs
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if ok {
                        injectedCookies += 1
                        loadedCefPartitions.insert(ck.partitionId)
                    }
                    opsSinceYield += 1
                    if opsSinceYield >= 200 {
                        opsSinceYield = 0
                        await Task.yield()
                    }
                }

                // Wait for CEF `FlushStore` completion callbacks so zero cookies remain queued in Mojo pipes if the app relaunches!
                if let activeCef = CEFWebSurfaceBackend.sharedActiveInstance {
                    for part in loadedCefPartitions {
                        _ = await activeCef.flushPartitionCookiesAsync(partition: part)
                    }
                } else {
                    for part in loadedCefPartitions {
                        part.withCString { cPart in
                            arko_cef_flush_partition_cookies(cPart)
                        }
                    }
                }
            }

            // Mirror all decrypted cookies into per-Space WebKit `WKHTTPCookieStore` in one pipelined IPC burst
            // so 120Hz WebKit Low-Power surfaces and pure WebKit runtimes share identical logged-in sessions!
            var wkCookiesByPartition: [String: [HTTPCookie]] = [:]
            for ck in summary.decryptedCookies {
                let effectiveDomain = ck.domain.isEmpty ? ck.host : ck.domain
                guard !effectiveDomain.isEmpty else { continue }
                var props: [HTTPCookiePropertyKey: Any] = [
                    .name: ck.name,
                    .value: ck.value,
                    .domain: effectiveDomain,
                    .path: ck.path.isEmpty ? "/" : ck.path
                ]
                if ck.domain.isEmpty, let originURL = URL(string: ck.url) {
                    props[.originURL] = originURL
                }
                if ck.isSecure {
                    props[.secure] = "TRUE"
                }
                if ck.isHttpOnly {
                    props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
                }
                if ck.expiresEpochMs > 0 {
                    props[.expires] = Date(timeIntervalSince1970: TimeInterval(ck.expiresEpochMs) / 1000.0)
                }
                if ck.sameSite == 2 {
                    props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax
                } else if ck.sameSite == 3 {
                    props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict
                }
                if let httpCookie = HTTPCookie(properties: props) {
                    wkCookiesByPartition[ck.partitionId, default: []].append(httpCookie)
                }
            }

            var wkInjectedCount = 0
            for (part, list) in wkCookiesByPartition where !list.isEmpty {
                touchedPartitions.insert(part)
                let wkCookieStore = SpaceDataStoreRegistry.dataStore(for: part).httpCookieStore
                let pendingTasks = list.map { httpCookie in
                    Task { @MainActor in
                        await wkCookieStore.setCookie(httpCookie)
                    }
                }
                for task in pendingTasks {
                    await task.value
                }
                wkInjectedCount += list.count
            }

            var finalSummary = summary
            finalSummary.importedCookies = max(summary.importedCookies, cefAvailable ? max(injectedCookies, wkInjectedCount) : wkInjectedCount)
            if addedNewBackgroundExt {
                finalSummary.hasPendingStartupMigrations = true
            }

            if onlySessionsAndPasswords {
                if !touchedPartitions.isEmpty {
                    for surf in self.workspace.surfacesByTabId.values where touchedPartitions.contains(surf.partition) {
                        let lower = surf.currentURL.lowercased()
                        if (lower.hasPrefix("https://") || lower.hasPrefix("http://")) && !surf.isLoading {
                            surf.reload()
                        }
                    }
                }
                onProgress?(
                    BrowserImportPreloadProgress(
                        phase: .ready,
                        fraction: 1.0,
                        detailZh: "登录态与密码同步完成！",
                        detailEn: "Login sessions & passwords synced!"
                    )
                )
                try? await Task.sleep(nanoseconds: 140_000_000)
                onComplete(finalSummary)
                return
            }

            let reloadedProfiles = self.store.loadProfiles()
            let reloadedSpaces = self.store.loadSpaces()
            let reloadedTabs = self.store.loadTabs()
            let reloadedFolders = self.store.loadTabFolders()
            let reloadedBookmarks = self.store.loadBookmarks()
            let reloadedPrefs = self.store.loadPreferences()

            // Stage 2: Extract offline favicons from source browser's SQLite `Favicons` DB & batch-preload all Space icons + brand tints
            onProgress?(
                BrowserImportPreloadProgress(
                    phase: .preloadingFavicons,
                    fraction: 0.38,
                    detailZh: "正在从本机图标库提取并预加载全空间站点图标…",
                    detailEn: "Extracting offline icons & preloading site brand tints…"
                )
            )

            let targetIconURLs = reloadedTabs.map(\.url) + reloadedBookmarks.prefix(96).map(\.url)
            let offlinePNGs = await self.persistence.extractOfflineFavicons(
                candidate: candidate,
                targetURLs: targetIconURLs
            )

            await ArkoFaviconCache.shared.preloadWorkspaceAssets(
                tabs: reloadedTabs,
                bookmarks: reloadedBookmarks,
                offlinePNGsByKey: offlinePNGs
            ) { completed, total in
                let ratio = total > 0 ? Double(completed) / Double(total) : 1.0
                let mappedFraction = 0.42 + (0.46 * min(1.0, max(0.0, ratio)))
                onProgress?(
                    BrowserImportPreloadProgress(
                        phase: .preloadingFavicons,
                        fraction: mappedFraction,
                        detailZh: "正在预加载站点图标与品牌主题色（\(completed) / \(total)）…",
                        detailEn: "Preloading site icons & brand colors (\(completed) / \(total))…",
                        iconsCompleted: completed,
                        iconsTotal: total
                    )
                )
            }

            // Stage 3: Swap workspace state, pre-mount adjacent Space slides & warm active engine partition BEFORE entering browser
            onProgress?(
                BrowserImportPreloadProgress(
                    phase: .warmingWorkspace,
                    fraction: 0.92,
                    detailZh: "正在预热空间侧边栏画布与渲染引擎缓存…",
                    detailEn: "Pre-mounting Spatial Sidebar slides & browser engine…"
                )
            )

            // Tear down web surfaces & runtime handles belonging to pruned starter spaces or replaced tabs
            let validTabIds = Set(reloadedTabs.map(\.id))
            let staleSurfaceIds = self.workspace.surfacesByTabId.keys.filter { !validTabIds.contains($0) }
            for tid in staleSurfaceIds {
                if let surf = self.workspace.surfacesByTabId.removeValue(forKey: tid) {
                    surf.teardown()
                }
                self.workspace.removeTabSlot(for: tid)
            }

            let validSpaceIds = Set(reloadedSpaces.map(\.id))
            self.splitBySpace = self.splitBySpace.filter { validSpaceIds.contains($0.key) }

            self.profiles = reloadedProfiles
            self.spaces = reloadedSpaces
            self.tabs = reloadedTabs
            self.folders = reloadedFolders
            self.bookmarks = reloadedBookmarks
            self.preferences = reloadedPrefs

            let targetActiveSpaceId = reloadedSpaces.contains(where: { $0.id == reloadedPrefs.activeSpaceId })
                ? reloadedPrefs.activeSpaceId
                : (reloadedSpaces.first?.id ?? self.windowActiveSpaceId)

            for session in self.workspace.activeWindowSessions {
                if !validSpaceIds.contains(session.windowActiveSpaceId) || (replaceStarterSpaces && summary.importedSpaces > 0) {
                    session.windowActiveSpaceId = targetActiveSpaceId
                }
                for (spId, tabId) in reloadedPrefs.activeTabBySpace {
                    if let cur = session.windowActiveTabBySpace[spId], validTabIds.contains(cur) && !(replaceStarterSpaces && summary.importedSpaces > 0) {
                        continue
                    }
                    session.windowActiveTabBySpace[spId] = tabId
                }
                session.windowActiveTabBySpace = session.windowActiveTabBySpace.filter { validSpaceIds.contains($0.key) }
                session.refreshOmniboxHistorySuggestionsAsync()
            }

            // Reload any pre-existing live web surfaces in touched partitions so newly imported login cookies apply immediately
            if !touchedPartitions.isEmpty {
                for surf in self.workspace.surfacesByTabId.values where touchedPartitions.contains(surf.partition) {
                    let lower = surf.currentURL.lowercased()
                    if (lower.hasPrefix("https://") || lower.hasPrefix("http://")) && !surf.isLoading {
                        surf.reload()
                    }
                }
            }

            self.workspace.notifyAllWindowsLayoutChanged()
            try? await Task.sleep(nanoseconds: 75_000_000)

            for session in self.workspace.activeWindowSessions {
                session.sidebarCarousel.prewarmAdjacentSlidesNow()
                if session.onboardingMode == nil {
                    session.ensureActiveSurfacesLoaded()
                }
            }

            if !finalSummary.hasPendingStartupMigrations,
               let activeSp = reloadedSpaces.first(where: { $0.id == targetActiveSpaceId }) ?? reloadedSpaces.first {
                self.surfaceBackend.prewarmSurface(
                    for: activeSp.profileDirectory,
                    isDark: self.effectiveIsDark,
                    language: reloadedPrefs.language,
                    selectionToolbarEnabled: reloadedPrefs.selectionToolbarEnabled
                )
            }

            onProgress?(
                BrowserImportPreloadProgress(
                    phase: .ready,
                    fraction: 1.0,
                    detailZh: "全量图标与空间预加载已完成，随时丝滑启程！",
                    detailEn: "All icons & Spaces preloaded — ready for smooth browsing!"
                )
            )
            try? await Task.sleep(nanoseconds: 240_000_000)
            onComplete(finalSummary)
        }
    }

    func relaunchApplicationToFinalizeMigration() {
        if !preferences.onboardingCompleted {
            preferences.onboardingCompleted = true
            store.savePreferences(preferences)
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let bundleURL = Bundle.main.bundleURL
        let targetPath: String
        let openCommand: String
        if bundleURL.pathExtension.lowercased() == "app" {
            targetPath = bundleURL.path
            openCommand = #"open "$2""#
        } else {
            targetPath = CommandLine.arguments.first ?? bundleURL.path
            openCommand = #""$2" >/dev/null 2>&1 &"#
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [
            "-c",
            "while kill -0 \"$1\" 2>/dev/null; do sleep 0.08; done; \(openCommand)",
            "--",
            "\(pid)",
            targetPath
        ]
        try? proc.run()
        NSApp.terminate(nil)
    }

    func promptRelaunchToActivateMigratedSessions(summary: NativeBrowserImportSummary) {
        guard summary.hasPendingStartupMigrations else { return }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = isZh
            ? "立即重启以激活全部登录态与保存密码？"
            : "Relaunch Arko to Activate All Sessions & Passwords?"

        var detailParts: [String] = []
        if summary.importedCookies > 0 {
            detailParts.append(isZh ? "\(summary.importedCookies) 项登录态 Cookie" : "\(summary.importedCookies) login cookies")
        }
        if summary.importedPasswords > 0 {
            detailParts.append(isZh ? "\(summary.importedPasswords) 项保存密码" : "\(summary.importedPasswords) saved passwords")
        }
        if summary.importedStorageProfiles > 0 {
            detailParts.append(isZh ? "\(summary.importedStorageProfiles) 个档案的本地站点存储（Local Storage / IndexedDB）" : "\(summary.importedStorageProfiles) profile site-storage vaults")
        }
        let metricsSummary = detailParts.isEmpty
            ? (isZh ? "新导入的登录凭证与站点数据" : "Newly imported credentials & site storage")
            : detailParts.joined(separator: isZh ? "、" : ", ")

        alert.informativeText = isZh
            ? "已成功解密并就绪 \(metricsSummary)。由于运行中档案被浏览器内核锁定，平滑重启后将自动恢复当前窗口与标签页，并使全部 SPA 登录状态与网页密码自动填充立即完整生效。"
            : "Migrated \(metricsSummary). Because active browser profiles are locked while running, a quick relaunch will restore your open windows & tabs and activate all SPA login tokens and password autofill."

        alert.addButton(withTitle: isZh ? "立即平滑重启" : "Relaunch Now")
        alert.addButton(withTitle: isZh ? "稍后手动重启" : "Later")

        if let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: hostWindow) { [weak self] response in
                if response == .alertFirstButtonReturn {
                    Task { @MainActor in
                        self?.relaunchApplicationToFinalizeMigration()
                    }
                }
            }
        } else {
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                relaunchApplicationToFinalizeMigration()
            }
        }
    }

    // MARK: - Local `127.0.0.1` CLI/MCP Control Bridge Handler

    func resolveTargetTab(from args: [String: Any]) -> ArkoTabRecord? {
        if let tid = args["tabId"] as? String, !tid.isEmpty {
            return tabs.first(where: { $0.id == tid })
        }
        if activeSplitView.enabled {
            let splitTab = (activeSplitView.activePane == "right" ? rightSplitTab : leftSplitTab)
            if let splitTab, !Self.isInternalURL(splitTab.url) { return splitTab }
            if let other = (activeSplitView.activePane == "right" ? leftSplitTab : rightSplitTab), !Self.isInternalURL(other.url) {
                return other
            }
        }
        return activeTab
    }

    func handleExternalControlCommand(name: String, argsJson: String) async throws -> String {
        let args = (argsJson.data(using: .utf8))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]

        // External-agent permission gate (Claude Code / Codex / CLI / MCP clients).
        // Reads and reversible browser-state changes run immediately; page mutations suspend
        // here until the user answers the approval card, or are refused by policy.
        let agentDescriptor = makeAgentDescriptor(tool: name, args: args)
        if case .denied(let reason) = await authorizeExternalAgentAction(agentDescriptor) {
            let deniedObj: [String: Any] = [
                "ok": false,
                "error": reason,
                "output": reason,
                "blocked": true,
                "tool": name
            ]
            let deniedData = (try? JSONSerialization.data(withJSONObject: deniedObj)) ?? Data("{}".utf8)
            return String(data: deniedData, encoding: .utf8) ?? "{}"
        }

        let resultObj: Any
        switch name {
        case "browser.status":
            let sp = activeSplitView
            resultObj = [
                "activeSpaceId": activeSpace.id,
                "activeProfileId": activeSpace.id,
                "activeProfile": [
                    "id": activeSpace.id,
                    "name": activeSpace.name,
                    "emoji": activeSpace.iconEmoji,
                    "profileId": activeSpace.profileId
                ],
                "activeTabId": activeTab?.id ?? "",
                "activeUrl": activeTab?.url ?? "",
                "activeTab": activeTab.map { ["id": $0.id, "title": $0.title, "url": $0.url] } as Any,
                "splitView": [
                    "enabled": sp.enabled,
                    "leftTabId": sp.leftTabId ?? "",
                    "rightTabId": sp.rightTabId ?? ""
                ],
                "tabCount": activeSpaceTabs.count,
                "totalTabCount": tabs.count,
                "spaceCount": spaces.count,
                "extensionCount": installedExtensions.count,
                "windowCount": workspace.activeWindowSessions.count,
                "backendKind": surfaceBackend.kind.rawValue,
                "sandboxEnabled": arko_cef_is_sandbox_enabled(),
                "engineSummary": activeEngineDisplaySummary
            ]
        case "tabs.list", "list_open_tabs":
            let list = activeSpaceTabs.map { t -> [String: Any] in
                [
                    "id": t.id,
                    "spaceId": t.spaceId,
                    "tier": t.tier.rawValue,
                    "url": t.url,
                    "title": t.title,
                    "sleeping": isTabSleeping(t),
                    "active": t.id == activeTab?.id
                ]
            }
            let summaryLines = activeSpaceTabs.map { t in
                let marker = (t.id == activeTab?.id) ? "*" : " "
                let sleepTag = isTabSleeping(t) ? " [sleeping]" : ""
                return "\(marker) [\(t.id)] (\(t.tier.rawValue)) \(t.title) — \(t.url)\(sleepTag)"
            }.joined(separator: "\n")
            if name == "tabs.list" {
                resultObj = list
            } else {
                resultObj = ["ok": true, "tabs": list, "output": summaryLines.isEmpty ? "No open tabs" : summaryLines]
            }
        case "run_shadow_task", "shadow.run":
            var urls: [String] = []
            if let arr = args["urls"] as? [String] {
                urls.append(contentsOf: arr)
            }
            if let single = args["url"] as? String, !single.isEmpty {
                urls.append(single)
            }
            let extractMode = (args["extractMode"] as? String) ?? "full"
            let promote = (args["promoteToTab"] as? Bool) ?? false
            let items = await workspace.shadowAgentPool.runParallelShadowHarvest(
                urls: urls,
                inSpace: activeSpace,
                extractMode: extractMode,
                promoteFirstToTabIn: promote ? self : nil
            )
            let serializedItems: [[String: Any]] = items.map { item in
                var entry: [String: Any] = [
                    "url": item.url,
                    "finalURL": item.finalURL,
                    "title": item.title,
                    "excerpt": item.excerpt,
                    "interactiveCount": item.interactiveCount,
                    "interactiveNodes": item.interactiveNodesPreview.map {
                        [
                            "ref": $0.ref,
                            "role": $0.role,
                            "label": $0.label,
                            "editable": $0.editable
                        ]
                    },
                    "networkAPIs": item.networkAPIs.map {
                        [
                            "url": $0.url,
                            "method": $0.method,
                            "status": $0.status,
                            "mimeType": $0.mimeType,
                            "bodyPreview": $0.bodyPreview
                        ]
                    },
                    "webMCPToolsJSON": item.webMCPToolsJSON
                ]
                if let pid = item.promotedTabId {
                    entry["promotedTabId"] = pid
                }
                return entry
            }
            let summaryText = items.map { item in
                "[Shadow] \(item.title.isEmpty ? item.finalURL : item.title) (\(item.finalURL))\nAPIs captured: \(item.networkAPIs.count) | AX interactive: \(item.interactiveCount)\n\(item.excerpt.prefix(1200))"
            }.joined(separator: "\n\n---\n\n")
            resultObj = [
                "ok": !items.isEmpty,
                "count": items.count,
                "results": serializedItems,
                "output": summaryText.isEmpty ? "No valid HTTP/HTTPS URLs provided for shadow task" : summaryText
            ]
        case "capture_network_apis", "page.apis":
            guard let tab = resolveTargetTab(from: args), let surface = surfacesByTabId[tab.id] else {
                resultObj = ["ok": true, "apis": [], "output": "[]"]
                break
            }
            let apis = await surface.captureStructuredNetworkPayloads()
            let list: [[String: Any]] = apis.map {
                [
                    "url": $0.url,
                    "method": $0.method,
                    "status": $0.status,
                    "mimeType": $0.mimeType,
                    "bodyPreview": $0.bodyPreview
                ]
            }
            let jsonOut = (try? JSONSerialization.data(withJSONObject: list))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            resultObj = ["ok": true, "count": list.count, "apis": list, "output": jsonOut]
        case "read_workspace_oplog", "workspace.oplog":
            let since = (args["sinceSeq"] as? Int64) ?? Int64((args["sinceSeq"] as? Int) ?? 0)
            let limit = (args["limit"] as? Int) ?? 50
            let ops = await persistence.loadWorkspaceOpLog(sinceSeq: since, limit: limit)
            let list: [[String: Any]] = ops.map {
                [
                    "seq": $0.seq,
                    "hlc": $0.hlcTimestamp,
                    "actorId": $0.actorId,
                    "entityKind": $0.entityKind,
                    "entityId": $0.entityId,
                    "opKind": $0.opKind,
                    "createdAtMs": $0.createdAtMs
                ]
            }
            let jsonOut = (try? JSONSerialization.data(withJSONObject: list))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            resultObj = ["ok": true, "count": list.count, "ops": list, "output": jsonOut]
        case "tabs.open", "open_or_navigate_tab":
            let urlOrQuery = (args["urlOrQuery"] as? String) ?? (args["url"] as? String) ?? "arko://newtab"
            let targetMode = (args["target"] as? String) ?? "new-tab"
            if targetMode == "current-tab" {
                navigateActiveOrTargetTab(input: urlOrQuery, targetTabId: args["tabId"] as? String)
                resultObj = ["ok": true, "tabId": activeTab?.id ?? "", "url": activeTab?.url ?? urlOrQuery, "output": "Navigated to \(activeTab?.url ?? urlOrQuery)"]
            } else if targetMode == "split-right" {
                let created = createTab(url: urlOrQuery, activate: false)
                toggleSplitView(with: created.id)
                resultObj = ["ok": true, "tabId": created.id, "url": created.url, "output": "Opened in Split View: \(created.url)"]
            } else {
                let activate = (targetMode != "background-tab")
                let created = createTab(url: urlOrQuery, activate: activate)
                resultObj = ["ok": true, "tabId": created.id, "url": created.url, "output": "Opened [\(created.id)] \(created.url)"]
            }
        case "tabs.switch":
            if let tid = args["tabId"] as? String {
                selectTab(tid)
                resultObj = ["ok": true, "tabId": tid]
            } else {
                resultObj = ["ok": false]
            }
        case "tabs.close":
            if let tid = args["tabId"] as? String {
                closeTab(tid)
                resultObj = ["ok": true]
            } else {
                resultObj = ["ok": false]
            }
        case "manage_tabs":
            let action = ((args["action"] as? String) ?? "switch").lowercased()
            var targetId = args["tabId"] as? String
            if targetId == nil, let mq = (args["matchQuery"] as? String)?.lowercased(), !mq.isEmpty {
                targetId = activeSpaceTabs.first(where: { $0.title.lowercased().contains(mq) || $0.url.lowercased().contains(mq) })?.id
            }
            let effectiveId = targetId ?? activeTab?.id ?? ""
            switch action {
            case "switch": selectTab(effectiveId)
            case "close": closeTab(effectiveId)
            case "close_others": closeOtherTabs(keeping: effectiveId)
            case "clear_unpinned": clearTodayTabs()
            case "reopen_closed": reopenLastClosedTab()
            case "duplicate": duplicateTab(effectiveId)
            case "pin": setTabTier(effectiveId, tier: .pinned)
            case "unpin": setTabTier(effectiveId, tier: .today)
            case "favorite": setTabTier(effectiveId, tier: .favorites)
            case "mute": toggleMuteTab(effectiveId)
            case "hibernate", "sleep": hibernateTab(effectiveId)
            case "organize_ai": organizeOpenTabsIntoTopicFolders()
            default: break
            }
            resultObj = ["ok": true, "action": action, "tabId": effectiveId, "output": "Executed tab.\(action)"]
        case "spaces.list":
            resultObj = spaces.map { s in
                ["id": s.id, "name": s.name, "emoji": s.iconEmoji, "profileId": s.profileId, "active": s.id == activeSpace.id]
            }
        case "spaces.switch":
            if let sid = args["spaceId"] as? String {
                switchSpace(to: sid)
                resultObj = ["ok": true, "spaceId": sid]
            } else {
                resultObj = ["ok": false]
            }
        case "manage_spaces":
            let act = ((args["action"] as? String) ?? "list").lowercased()
            if act == "switch", let query = (args["space"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
                if let hit = spaces.first(where: { $0.id.lowercased() == query.lowercased() || $0.name.lowercased() == query.lowercased() }) {
                    switchSpace(to: hit.id)
                    resultObj = ["ok": true, "spaceId": hit.id, "output": "Switched to Space \(hit.iconEmoji) \(hit.name)"]
                } else {
                    resultObj = ["ok": false, "output": "Space not found: \(query)"]
                }
            } else {
                let text = spaces.map { s in
                    let mark = s.id == activeSpace.id ? "*" : " "
                    let count = tabs.filter { $0.spaceId == s.id }.count
                    return "\(mark) \(s.iconEmoji) \(s.name) (\(s.id)) — \(count) tabs"
                }.joined(separator: "\n")
                resultObj = ["ok": true, "output": text]
            }
        case "page.snapshot", "inspect_page_elements":
            let target = resolveTargetTab(from: args)
            let filterKw = ((args["filter"] as? String) ?? "").lowercased()
            let collected = await collectArkoContextsWithRefs(
                includeActive: target == nil,
                includeAll: false,
                explicitTabIds: target.map { [$0.id] } ?? [],
                overrideQuote: ""
            )
            let ctx = collected.payloads.first
            var elemLines = (ctx?.elements ?? []).map { el -> String in
                let valSuffix = el.value.isEmpty ? "" : " val=\"\(el.value)\""
                return "\(el.refTag) <\(el.role)> \(el.label)\(valSuffix)"
            }
            if !filterKw.isEmpty {
                elemLines = elemLines.filter { $0.lowercased().contains(filterKw) }
            }
            let block = ctx?.renderAgentPromptBlock() ?? ""
            resultObj = [
                "ok": true,
                "url": target?.url ?? activeTab?.url ?? "",
                "title": target?.title ?? activeTab?.title ?? "",
                "promptBlock": block,
                "output": elemLines.isEmpty ? block : elemLines.joined(separator: "\n")
            ]
        case "read_tab_content":
            if let tab = resolveTargetTab(from: args) {
                let surface = surfacesByTabId[tab.id]
                if let reader = await surface?.extractReaderArticle() {
                    let md = "# \(reader.title)\nSource: \(reader.url)\n\n\(reader.content)"
                    resultObj = ["ok": true, "title": reader.title, "url": reader.url, "output": md]
                } else {
                    let collected = await collectArkoContextsWithRefs(includeActive: false, includeAll: false, explicitTabIds: [tab.id], overrideQuote: "")
                    let body = collected.payloads.first?.pageExcerpt ?? ""
                    resultObj = ["ok": true, "title": tab.title, "url": tab.url, "output": "# \(tab.title)\nSource: \(tab.url)\n\n\(body)"]
                }
            } else {
                resultObj = ["ok": false, "output": "No active tab"]
            }
        case "extract_page_data":
            guard let tab = resolveTargetTab(from: args),
                  let surface = surfacesByTabId[tab.id] ?? ensureSurface(for: tab)
            else {
                resultObj = ["ok": false, "output": "Target webpage surface unavailable"]
                break
            }
            let mode = (args["mode"] as? String) ?? "links"
            let sel = (args["selector"] as? String) ?? ""
            let flt = (args["filter"] as? String) ?? ""
            if let argData = try? JSONSerialization.data(withJSONObject: [mode, sel, flt]),
               let argStr = String(data: argData, encoding: .utf8) {
                let js = "(() => { const [m, s, f] = \(argStr); return globalThis.$arko ? globalThis.$arko.extractStructuredData(m, s, f) : '{}'; })()"
                let out = (try? await surface.evaluateIsolatedJavaScript(js)) ?? "{}"
                resultObj = ["ok": true, "output": out]
            } else {
                resultObj = ["ok": false, "output": "{}"]
            }
        case "page.eval", "evaluate_page_script":
            let code = (args["expression"] as? String) ?? (args["code"] as? String) ?? ""
            guard !code.isEmpty,
                  let tab = resolveTargetTab(from: args),
                  let surface = surfacesByTabId[tab.id]
            else {
                resultObj = ["ok": false, "result": "", "output": ""]
                break
            }
            if ArkoAIService.isHighRiskDomain(tab.url) {
                resultObj = [
                    "ok": false,
                    "error": "Blocked script evaluation on sensitive financial/credential domain",
                    "output": "Blocked by Arko Security Gate: sensitive domain (\(Self.displayDomain(for: tab.url)))"
                ]
                break
            }
            let out = try await surface.evaluateJavaScriptString(code)
            resultObj = ["ok": true, "result": out, "output": out]
        case "read_browser_console":
            guard let tab = resolveTargetTab(from: args), let surface = surfacesByTabId[tab.id] else {
                resultObj = ["ok": true, "output": "[]"]
                break
            }
            let rawLogs = (try? await surface.evaluateIsolatedJavaScript("globalThis.$arko ? globalThis.$arko.captureConsoleLogs() : '[]'")) ?? "[]"
            resultObj = ["ok": true, "output": rawLogs]
        case "capture_page_screenshot":
            guard let tab = resolveTargetTab(from: args),
                  !Self.isInternalURL(tab.url),
                  let surface = surfacesByTabId[tab.id] ?? ensureSurface(for: tab)
            else {
                resultObj = ["ok": false, "output": "Target webpage viewport is not currently rendered"]
                break
            }
            if let pngData = await surface.captureViewportPNG() {
                let dataUrl = "data:image/png;base64,\(pngData.base64EncodedString())"
                resultObj = [
                    "ok": true,
                    "imageDataUrl": dataUrl,
                    "newReferencedUrl": tab.url,
                    "summary": "Captured \(Int(surface.nativeView.bounds.width))x\(Int(surface.nativeView.bounds.height)) PNG of \(tab.title)"
                ]
            } else {
                resultObj = ["ok": false, "output": "PNG encoding failed"]
            }
        case "control_browser_view":
            let act = ((args["action"] as? String) ?? "reload").lowercased()
            switch act {
            case "go_back": goBack()
            case "go_forward": goForward()
            case "reload": reload()
            case "open_split": toggleSplitView()
            case "close_split": closeSplitPane(sideToClose: ((args["keepSide"] as? String) == "right") ? "left" : "right")
            case "swap_split": swapSplitPanes()
            case "zoom_in": adjustZoom(delta: 0.1)
            case "zoom_out": adjustZoom(delta: -0.1)
            case "zoom_reset": resetZoom()
            case "find_in_page":
                if let ft = args["findText"] as? String, !ft.isEmpty {
                    findBarOpen = true
                    findQuery = ft
                    runFindInPage(forward: true)
                    onLayoutChangeRequested?(false, false)
                }
            case "clear_find": closeFindBar()
            default: break
            }
            resultObj = ["ok": true, "output": "Executed view.\(act)"]
        case "read_connected_tool":
            let toolId = ((args["toolId"] as? String) ?? "").lowercased()
            let query = (args["query"] as? String) ?? ""
            if let spec = ArkoConnectedToolsService.allSpecs.first(where: { $0.id == toolId }) {
                if let openHit = tabs.first(where: { t in spec.hostKeywords.contains(where: { t.url.lowercased().contains($0) }) }) {
                    let collected = await collectArkoContextsWithRefs(includeActive: false, includeAll: false, explicitTabIds: [openHit.id], overrideQuote: "")
                    let text = collected.payloads.first?.pageExcerpt ?? ""
                    resultObj = ["ok": true, "output": "# \(spec.name) (\(openHit.url))\n\n\(text)"]
                } else {
                    let targetURL = spec.buildQueryURL(query)
                    let fetched = await Self.fetchLightweightPageExcerpt(url: targetURL)
                    resultObj = ["ok": true, "output": "# \(spec.name) (\(targetURL))\n\n\(fetched)"]
                }
            } else {
                resultObj = ["ok": false, "output": "Unknown connected tool: \(toolId)"]
            }
        case "search_browsing_history":
            let q = (args["query"] as? String) ?? ""
            let rawRows = await persistence.searchHistory(query: q, limit: 40)
            let forceInc = preferences.aiHistoryForceIncludedDomains
            let excDom = preferences.aiHistoryExcludedDomains
            let rows = Array(
                rawRows.filter {
                    ArkoAIService.shouldIncludeInAIHistory(
                        $0.url,
                        forceIncludedDomains: forceInc,
                        excludedDomains: excDom
                    )
                }.prefix(25)
            )
            let formatted = rows.map { "- \($0.title) (\($0.url)) [visits: \($0.visitCount)]" }.joined(separator: "\n")
            resultObj = ["ok": true, "count": rows.count, "output": formatted.isEmpty ? "No matching history" : formatted]
        case "manage_bookmarks":
            let act = ((args["action"] as? String) ?? "list").lowercased()
            if act == "add" {
                let url = (args["url"] as? String) ?? activeTab?.url ?? ""
                let title = (args["title"] as? String) ?? activeTab?.title ?? url
                if !url.isEmpty {
                    let bm = ArkoBookmarkRecord(url: url, title: title)
                    bookmarks.insert(bm, at: 0)
                    Task { await persistence.upsertBookmark(bm) }
                    resultObj = ["ok": true, "output": "Bookmarked \(title) (\(url))"]
                } else {
                    resultObj = ["ok": false, "output": "Missing URL"]
                }
            } else if act == "remove" {
                let url = (args["url"] as? String) ?? (args["query"] as? String) ?? ""
                bookmarks.removeAll { $0.url == url || $0.id == url }
                store.removeBookmark(url: url)
                resultObj = ["ok": true, "output": "Removed bookmark \(url)"]
            } else {
                let q = ((args["query"] as? String) ?? "").lowercased()
                let filtered = q.isEmpty ? bookmarks : bookmarks.filter { $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q) }
                let text = filtered.prefix(40).map { "★ \($0.title) — \($0.url)" }.joined(separator: "\n")
                resultObj = ["ok": true, "output": text.isEmpty ? "No bookmarks" : text]
            }
        case "window.new":
            let comp = workspace.windowCoordinator?.openNewMainWindow(initialSpaceId: activeSpace.id)
            resultObj = [
                "ok": comp != nil,
                "windowCount": workspace.activeWindowSessions.count
            ]
        case "window.little_arc":
            let url = (args["url"] as? String) ?? "https://example.com"
            let ctrl = workspace.windowCoordinator?.openLittleArcWindow(url: url, targetSpaceId: activeSpace.id)
            resultObj = [
                "ok": ctrl != nil,
                "littleArcCount": workspace.windowCoordinator?.littleArcControllers.count ?? 0
            ]
        case "peek.open":
            let url = (args["url"] as? String) ?? "https://example.com"
            openPeek(url: url, sourceTabId: activeTab?.id, reason: "control")
            resultObj = [
                "ok": peekState != nil,
                "peekUrl": peekState?.url ?? ""
            ]
        case "peek.promote":
            promotePeekToFullTab()
            resultObj = [
                "ok": peekState == nil,
                "activeTabUrl": activeTab?.url ?? ""
            ]
        case "agent.act", "interact_with_page":
            let actName = ((args["action"] as? String) ?? "click").lowercased()
            let parsedRef: Int? = {
                if let n = args["refId"] as? Int { return n }
                if let n = args["ref"] as? Int { return n }
                if let s = args["ref"] as? String {
                    let digits = s.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)
                    return Int(digits)
                }
                return nil
            }()
            if actName == "wait" {
                let ms = min(8000, max(200, (args["waitMs"] as? Int) ?? Int((args["value"] as? String) ?? "600") ?? 600))
                try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                resultObj = ["ok": true, "output": "Waited \(ms)ms"]
                break
            }
            guard let tab = resolveTargetTab(from: args),
                  let surface = surfacesByTabId[tab.id] ?? ensureSurface(for: tab)
            else {
                resultObj = ["ok": false, "output": "No active webpage tab"]
                break
            }
            if ArkoAIService.isHighRiskDomain(tab.url) && ["click", "double_click", "fill", "select", "check", "press_key"].contains(actName) {
                resultObj = [
                    "ok": false,
                    "error": "Blocked external agent mutation on sensitive financial/credential domain",
                    "output": "Blocked by Arko Security Gate on \(Self.displayDomain(for: tab.url))"
                ]
                break
            }
            let resolvedVal: String?
            if actName == "scroll" {
                resolvedVal = (args["scrollDirection"] as? String) ?? (args["value"] as? String) ?? "down"
            } else if actName == "press_key" {
                resolvedVal = (args["key"] as? String) ?? (args["value"] as? String) ?? "Enter"
            } else if actName == "check", let chk = args["checked"] as? Bool {
                resolvedVal = chk ? "true" : "false"
            } else {
                resolvedVal = args["value"] as? String
            }
            let enter = (args["pressEnter"] as? Bool) ?? false
            let ok = await surface.executeAgentAction(action: actName, refId: parsedRef, value: resolvedVal, pressEnter: enter)
            resultObj = ["ok": ok, "output": ok ? "Executed \(actName)" : "Failed \(actName)"]
        case "get_agent_permission_policy":
            return agentPermissionPolicyJSON()
        case "read_agent_audit_log":
            return agentAuditLogJSON(limit: (args["limit"] as? Int) ?? 50)
        default:
            resultObj = ["ok": false, "error": "Unknown tool: \(name)", "output": "Unknown tool: \(name)"]
        }
        let data = (try? JSONSerialization.data(withJSONObject: resultObj)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
