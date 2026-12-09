import AppKit
import CEFBridgeObjC
import Foundation
import Observation
import QuartzCore
import SwiftUI
import ArkoBrowserCore

// MARK: - 1. Arc-Style Peek Modal Preview State & Active Extension Popup State

struct ArkoPeekPreviewState: Equatable, Identifiable {
    let id: String
    let sourceTabId: String?
    var url: String
    var title: String
    var isLoading: Bool = true
    var progress: Double = 0.2
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    let reason: String // "shift-click" | "pinned-external" | "manual"

    var ephemeralSurfaceKey: String { id }
}

struct ActiveExtensionPopupState: Equatable, Identifiable {
    let id: String
    let extensionRecord: ArkoExtensionRecord
    let targetURL: String

    var ephemeralSurfaceKey: String { id }
}

/// Fine-Grained O(1) Per-Tab `@Observable` Telemetry Entity.
/// Stored in `@ObservationIgnored` lookup table on `ArkoSharedWorkspace` so mutating Tab B's progress/loading
/// NEVER invalidates SwiftUI views observing Tab A or the workspace tab topology!
@MainActor
@Observable
final class ArkoTabLiveSlot {
    let tabId: String
    var hasLiveSurface: Bool = false
    var isLoading: Bool = false
    var progress: Double = 0.0
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var isAudioPlaying: Bool = false
    var activeBackend: WebSurfaceBackendKind = .nativeWebKit120Hz

    init(tabId: String) {
        self.tabId = tabId
    }
}

// MARK: - 2. Global Shared Workspace Engine (`ArkoSharedWorkspace`)
// Decouples persistent & live Space/Tab/AI/Extension state from per-window `ArkoBrowserViewModel` sessions.

@MainActor
@Observable
final class ArkoSharedWorkspace: WebSurfaceEventsDelegate {
    let runtime = ArkoNativeRuntime()
    let store: ArkoSQLiteStore
    let persistence: ArkoPersistenceActor
    let extensionManager: ArkoExtensionManager
    let aiService = ArkoAIService()
    let surfaceBackend: WebSurfaceBackend
    @ObservationIgnored lazy var shadowAgentPool = ArkoShadowAgentPool(workspace: self)
    private var controlServer: ArkoLocalControlServer?
    var commandAuditLog: [BrowserCommandAuditEntry] = []

    // Shared Workspace Data (Synchronized live across all `⌘N` windows & Little Arc!)
    var preferences: ArkoNativePreferences {
        didSet {
            if preferences.language != cachedLanguage {
                cachedLanguage = preferences.language
            }
            if preferences.theme != cachedTheme {
                cachedTheme = preferences.theme
            }
        }
    }
    /// Fine-grained isolated locale/theme signals so mutating `preferences.sidebarWidth` or `preferences.activeTabBySpace`
    /// NEVER invalidates the 95% of SwiftUI views reading `vm.isZh` or `vm.effectiveIsDark`!
    private(set) var cachedLanguage: String
    private(set) var cachedTheme: ArkoThemePreference
    var profiles: [ArcProfileModel] = []
    var spaces: [ArcSpaceModel] = [] {
        didSet {
            spaceByIdDirty = true
        }
    }
    var tabs: [ArkoTabRecord] = [] {
        didSet {
            tabsGeneration &+= 1
            tabsIndexDirty = true
        }
    }
    var folders: [ArkoTabFolderRecord] = []
    var splitBySpace: [String: ArkoSplitViewRecord] = [:]
    var bookmarks: [ArkoBookmarkRecord] = [] {
        didSet {
            bookmarksGeneration &+= 1
            bookmarksIndexDirty = true
        }
    }
    var memories: [ArkoMemoryRecord] = []
    var archivedTabs: [ArkoArchivedTabRecord] = []
    var airTrafficRules: [ArkoAirTrafficRuleRecord] = []
    var siteBoosts: [ArkoSiteBoostRecord] = []
    var chatThreads: [ArkoChatThreadRecord] = []
    var installedExtensions: [ArkoExtensionRecord] = []
    var cachedRecentHistoryForTools: [ArkoHistoryRecord] = []
    private var maintenanceTask: Task<Void, Never>?
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    // Fine-Grained O(1) Per-Tab Live Telemetry Slots & Lazy Workspace Indexes (`@ObservationIgnored` prevents O(N*W) broadcasts!)
    @ObservationIgnored private var liveSlotsByTabId: [String: ArkoTabLiveSlot] = [:]
    @ObservationIgnored var liveLastActiveMsByTabId: [String: Int64] = [:]
    @ObservationIgnored var liveActiveTabBySpace: [String: String] = [:]
    @ObservationIgnored var hibernatedInteractionStateByTabId: [String: Data] = [:]
    @ObservationIgnored var pinnedHomeTitleByTabId: [String: String] = [:]
    @ObservationIgnored private(set) var tabsGeneration: UInt64 = 0
    @ObservationIgnored private(set) var bookmarksGeneration: UInt64 = 0
    @ObservationIgnored private var tabsIndexDirty: Bool = true
    @ObservationIgnored private var spaceByIdDirty: Bool = true
    @ObservationIgnored private var bookmarksIndexDirty: Bool = true
    @ObservationIgnored private var cachedTabIndexById: [String: Int] = [:]
    @ObservationIgnored private var cachedSortedTabsBySpaceId: [String: [ArkoTabRecord]] = [:]
    @ObservationIgnored private var cachedSpaceById: [String: ArcSpaceModel] = [:]
    @ObservationIgnored private var cachedBookmarkedURLs: Set<String> = []
    var downloads: [DownloadStatusItem] = []
    var closedTabStack: [ArkoTabRecord] = []

    private func rebuildTabIndexesIfNeeded() {
        guard tabsIndexDirty else { return }
        tabsIndexDirty = false
        cachedTabIndexById.removeAll(keepingCapacity: true)
        var grouped: [String: [ArkoTabRecord]] = [:]
        for (i, tab) in tabs.enumerated() {
            cachedTabIndexById[tab.id] = i
            grouped[tab.spaceId, default: []].append(tab)
        }
        for (spId, list) in grouped {
            grouped[spId] = list.sorted { $0.sortOrder < $1.sortOrder }
        }
        cachedSortedTabsBySpaceId = grouped
    }

    func tabIndex(for id: String) -> Int? {
        rebuildTabIndexesIfNeeded()
        if let idx = cachedTabIndexById[id], idx < tabs.count, tabs[idx].id == id {
            return idx
        }
        return nil
    }

    func tabById(_ id: String) -> ArkoTabRecord? {
        guard let idx = tabIndex(for: id) else { return nil }
        return tabs[idx]
    }

    func sortedTabs(forSpaceId spaceId: String) -> [ArkoTabRecord] {
        rebuildTabIndexesIfNeeded()
        return cachedSortedTabsBySpaceId[spaceId] ?? []
    }

    func spaceById(_ id: String) -> ArcSpaceModel? {
        if spaceByIdDirty {
            spaceByIdDirty = false
            cachedSpaceById.removeAll(keepingCapacity: true)
            for sp in spaces {
                cachedSpaceById[sp.id] = sp
            }
        }
        return cachedSpaceById[id]
    }

    func isURLBookmarked(_ url: String) -> Bool {
        if bookmarksIndexDirty {
            bookmarksIndexDirty = false
            cachedBookmarkedURLs.removeAll(keepingCapacity: true)
            for bm in bookmarks {
                cachedBookmarkedURLs.insert(bm.url)
            }
        }
        return cachedBookmarkedURLs.contains(url)
    }

    func pushClosedTabToUndoStack(_ tab: ArkoTabRecord) {
        closedTabStack.append(tab)
        if closedTabStack.count > 50 {
            closedTabStack.removeFirst(closedTabStack.count - 50)
        }
    }

    func effectiveLastActiveMs(for tab: ArkoTabRecord) -> Int64 {
        liveLastActiveMsByTabId[tab.id] ?? tab.lastActiveEpochMs
    }

    func tabSlot(for tabId: String) -> ArkoTabLiveSlot {
        if let existing = liveSlotsByTabId[tabId] {
            return existing
        }
        let created = ArkoTabLiveSlot(tabId: tabId)
        if let surf = surfacesByTabId[tabId] {
            created.hasLiveSurface = true
            created.activeBackend = surf.activeBackendKind
        }
        liveSlotsByTabId[tabId] = created
        return created
    }

    func peekTabSlot(for tabId: String) -> ArkoTabLiveSlot? {
        liveSlotsByTabId[tabId]
    }

    func removeTabSlot(for tabId: String) {
        liveSlotsByTabId.removeValue(forKey: tabId)
        liveLastActiveMsByTabId.removeValue(forKey: tabId)
        hibernatedInteractionStateByTabId.removeValue(forKey: tabId)
        runtime.removeTabTelemetry(for: tabId)
    }

    var audioPlayingTabIds: Set<String> {
        var ids = Set<String>()
        for (tid, slot) in liveSlotsByTabId where slot.isAudioPlaying {
            ids.insert(tid)
        }
        return ids
    }

    // Live WebSurface Handles (`@ObservationIgnored` prevents waking/hibernating one tab from invalidating
    // every Today tab row across all 3 carousel Space slides and all open windows; per-tab `ArkoTabLiveSlot.hasLiveSurface`
    // scopes sleep-badge invalidation strictly to the single affected tab!)
    @ObservationIgnored var surfacesByTabId: [String: WebSurfaceHandle] = [:] {
        didSet {
            for (tid, _) in oldValue where surfacesByTabId[tid] == nil {
                if let slot = liveSlotsByTabId[tid] {
                    if slot.hasLiveSurface { slot.hasLiveSurface = false }
                    if slot.isLoading { slot.isLoading = false }
                    if slot.progress != 0.0 { slot.progress = 0.0 }
                    if slot.isAudioPlaying { slot.isAudioPlaying = false }
                }
            }
            for (tid, handle) in surfacesByTabId where oldValue[tid] !== handle {
                let slot = tabSlot(for: tid)
                if !slot.hasLiveSurface { slot.hasLiveSurface = true }
                if slot.activeBackend != handle.activeBackendKind {
                    slot.activeBackend = handle.activeBackendKind
                }
            }
        }
    }

    // Registered Multi-Window Sessions & Ephemeral Surfaces (Peek / Little Arc / Extension Popups)
    private struct WeakWindowSession {
        weak var vm: ArkoBrowserViewModel?
    }
    private var registeredSessions: [UUID: WeakWindowSession] = [:]
    var ephemeralEventHandlers: [String: EphemeralSurfaceCallbacks] = [:]
    weak var windowCoordinator: ArkoWindowCoordinator?

    struct EphemeralSurfaceCallbacks {
        var onTitleChange: ((String) -> Void)?
        var onURLChange: ((String, Bool, Bool) -> Void)?
        var onLoadingChange: ((Bool, Double) -> Void)?
        var onOpenNewTab: ((String) -> Void)?
        var onOpenNewTabWithDisposition: ((String, Bool) -> Void)?
    }

    init(store: ArkoSQLiteStore? = nil, extensionManager: ArkoExtensionManager? = nil) {
        let resolvedStore = (try? (store ?? ArkoSQLiteStore())) ?? (try! ArkoSQLiteStore(
            databaseURL: FileManager.default.temporaryDirectory.appendingPathComponent("arko-fallback.sqlite3"),
            useSystemKeychain: false
        ))
        let resolvedExtMgr = extensionManager ?? ArkoExtensionManager()
        self.store = resolvedStore
        self.persistence = ArkoPersistenceActor(store: resolvedStore)
        self.extensionManager = resolvedExtMgr

        let loadedPrefs = resolvedStore.loadPreferences()
        self.preferences = loadedPrefs
        self.liveActiveTabBySpace = loadedPrefs.activeTabBySpace
        self.cachedLanguage = loadedPrefs.language
        self.cachedTheme = loadedPrefs.theme
        self.installedExtensions = resolvedExtMgr.loadInstalledExtensions()

        self.surfaceBackend = WebSurfaceBackendFactory.makeBackend(
            runtime: runtime,
            language: loadedPrefs.language,
            autoloadExtensionPathsCSV: resolvedExtMgr.autoloadExtensionPathsCSV()
        )
        self.surfaceBackend.delegate = self

        reloadFromStoreAndBootstrapRuntime()
        syncLocalControlBridgeState()
        startBackgroundLifecycleMonitors()
    }

    func registerSession(_ vm: ArkoBrowserViewModel) {
        registeredSessions[vm.sessionId] = WeakWindowSession(vm: vm)
    }

    func unregisterSession(id: UUID) {
        registeredSessions.removeValue(forKey: id)
    }

    var activeWindowSessions: [ArkoBrowserViewModel] {
        registeredSessions.values.compactMap(\.vm)
    }

    var primaryOrKeySession: ArkoBrowserViewModel? {
        if let coordKey = windowCoordinator?.keyOrPrimaryViewModel {
            return coordKey
        }
        return activeWindowSessions.first
    }

    func sessionDisplaying(tabId: String) -> ArkoBrowserViewModel? {
        if let key = primaryOrKeySession, key.visibleTabIdsInThisWindow.contains(tabId) {
            return key
        }
        return activeWindowSessions.first(where: { $0.visibleTabIdsInThisWindow.contains(tabId) })
            ?? primaryOrKeySession
    }

    func visibleTabIdsInOtherWindows(excluding sessionId: UUID) -> Set<String> {
        var ids = Set<String>()
        for session in activeWindowSessions where session.sessionId != sessionId {
            ids.formUnion(session.visibleTabIdsInThisWindow)
        }
        return ids
    }

    func notifyAllWindowsLayoutChanged(animated: Bool = false, lockPrimaryWidth: Bool = false) {
        for session in activeWindowSessions {
            session.onLayoutChangeRequested?(animated, lockPrimaryWidth)
        }
    }

    // MARK: - Domain Helpers for Arc Peek Routing

    static func registrableDomain(for rawURL: String) -> String {
        ArkoWindowRoutingPolicy.registrableDomain(for: rawURL)
    }

    static func isCrossRegistrableDomain(_ sourceURL: String, _ targetURL: String) -> Bool {
        ArkoWindowRoutingPolicy.isCrossRegistrableDomain(sourceURL, targetURL)
    }

    // MARK: - Boot & C++20 Registration

    func reloadFromStoreAndBootstrapRuntime() {
        profiles = store.loadProfiles()
        spaces = store.loadSpaces()
        let loadedTabs = store.loadTabs()

        // Auto-heal any Favorite / Pinned tabs previously overwritten by transient `about:blank` commits,
        // and purge broken `about:blank` ephemeral Today tabs left over from automated test runs.
        var cleanedTabs: [ArkoTabRecord] = []
        for var t in loadedTabs {
            if t.url == "about:blank" {
                if let pinned = t.pinnedUrl, !pinned.isEmpty, pinned != "about:blank" {
                    t.url = pinned
                    store.upsertTab(t)
                    cleanedTabs.append(t)
                } else if t.tier == .today {
                    store.deleteTab(id: t.id)
                } else {
                    cleanedTabs.append(t)
                }
            } else {
                cleanedTabs.append(t)
            }
        }
        tabs = cleanedTabs
        pinnedHomeTitleByTabId.removeAll(keepingCapacity: true)
        for t in cleanedTabs where t.tier != .today {
            if !ArkoBrowserViewModel.hasURLDivergedFromPinned(url: t.url, pinnedURL: t.pinnedUrl), !t.title.isEmpty {
                pinnedHomeTitleByTabId[t.id] = t.title
            }
        }
        folders = store.loadTabFolders()
        splitBySpace = store.loadSplitViews()
        bookmarks = store.loadBookmarks()
        memories = store.loadMemories()
        archivedTabs = store.loadArchivedTabs()
        airTrafficRules = store.loadAirTrafficRules()
        siteBoosts = store.loadSiteBoosts()
        chatThreads = store.loadChatThreads()
        Task { [weak self] in
            guard let self else { return }
            let rows = await self.persistence.searchHistory(query: "", limit: 150)
            self.cachedRecentHistoryForTools = rows
        }

        for sp in spaces {
            let spTabs = tabs.filter { $0.spaceId == sp.id }
            if spTabs.isEmpty {
                let starter = ArkoTabRecord(spaceId: sp.id, tier: .today, url: "arko://newtab", title: "New Tab")
                tabs.append(starter)
                store.upsertTab(starter)
                preferences.activeTabBySpace[sp.id] = starter.id
            } else if preferences.activeTabBySpace[sp.id] == nil {
                preferences.activeTabBySpace[sp.id] = spTabs[0].id
            }
        }

        for (spId, tid) in preferences.activeTabBySpace {
            liveActiveTabBySpace[spId] = tid
        }
        store.savePreferences(preferences)
        let defaultSpace = spaces.first(where: { $0.id == preferences.activeSpaceId }) ?? spaces.first
        let activeSpaceTabs = defaultSpace.map { sp in tabs.filter { $0.spaceId == sp.id } } ?? []
        ArkoFaviconCache.shared.hydrateFromDiskForStartup(
            activeSpaceTabs: activeSpaceTabs,
            allTabs: tabs,
            bookmarks: bookmarks
        )

        CEFWebSurfaceBackend.sharedActiveInstance?.updateGlobalAdBlockRules(
            enabled: preferences.blockAdsAndTrackersByDefault,
            disabledDomains: preferences.adBlockDisabledDomains
        )

        let willShowFirstRunOnboarding = !preferences.onboardingCompleted && spaces.count <= 3 && tabs.count <= 6
        if let defaultSpace, !willShowFirstRunOnboarding {
            let profDir = defaultSpace.profileDirectory
            let isDark = effectiveIsDark
            let lang = preferences.language
            let selToolbar = preferences.selectionToolbarEnabled
            // Prewarm standby renderer processes right after initial window layout (0.45s)
            // while skipping during first-run onboarding so Chromium profile directories stay unlocked for 0-relaunch Arc import!
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self else { return }
                let stillInOnboarding = self.activeWindowSessions.contains(where: { $0.onboardingMode != nil })
                guard !stillInOnboarding else { return }
                self.surfaceBackend.prewarmSurface(
                    for: profDir,
                    isDark: isDark,
                    language: lang,
                    selectionToolbarEnabled: selToolbar
                )
            }
        }
    }

    var effectiveIsDark: Bool {
        switch cachedTheme {
        case .dark: return true
        case .light: return false
        case .system:
            let match = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua
        }
    }

    var isZh: Bool {
        cachedLanguage != "en"
    }

    // MARK: - WebSurfaceEventsDelegate (Routes to Tabs + Peek + Little Arc + Injects Live MV3 Content Scripts)

    func surface(_ tabId: String, didUpdateTitle title: String) {
        if let eph = ephemeralEventHandlers[tabId] {
            eph.onTitleChange?(title)
            return
        }
        guard let idx = tabIndex(for: tabId),
              tabs[idx].title != title
        else { return }
        if tabs[idx].tier != .today {
            if !ArkoBrowserViewModel.hasURLDivergedFromPinned(url: tabs[idx].url, pinnedURL: tabs[idx].pinnedUrl) {
                pinnedHomeTitleByTabId[tabId] = title
            } else if pinnedHomeTitleByTabId[tabId] == nil, !tabs[idx].title.isEmpty {
                pinnedHomeTitleByTabId[tabId] = tabs[idx].title
            }
        }
        tabs[idx].title = title
        let updatedTab = tabs[idx]
        let visitURL = updatedTab.url
        Task {
            await persistence.upsertTab(updatedTab)
            await persistence.recordHistoryVisit(url: visitURL, title: title)
        }
    }

    func surface(_ tabId: String, didUpdateURL url: String, canGoBack: Bool, canGoForward: Bool) {
        if tabId.hasPrefix("__speculative") { return }
        if let eph = ephemeralEventHandlers[tabId] {
            eph.onURLChange?(url, canGoBack, canGoForward)
            return
        }
        let slot = tabSlot(for: tabId)
        let backendKind = surfacesByTabId[tabId]?.activeBackendKind ?? slot.activeBackend
        if runtime.upsertTabTelemetry(
            tabKey: tabId,
            isLoading: slot.isLoading,
            rawProgress: slot.progress,
            canGoBack: canGoBack,
            canGoForward: canGoForward,
            isAudioPlaying: slot.isAudioPlaying,
            activeBackend: backendKind
        ) {
            if slot.canGoBack != canGoBack { slot.canGoBack = canGoBack }
            if slot.canGoForward != canGoForward { slot.canGoForward = canGoForward }
            if slot.activeBackend != backendKind { slot.activeBackend = backendKind }
        }
        guard let idx = tabIndex(for: tabId) else { return }
        if url == "about:blank" && tabs[idx].url != "about:blank" {
            return
        }
        let urlChanged = (tabs[idx].url != url)
        if urlChanged {
            if tabs[idx].tier != .today,
               pinnedHomeTitleByTabId[tabId] == nil,
               !ArkoBrowserViewModel.hasURLDivergedFromPinned(url: tabs[idx].url, pinnedURL: tabs[idx].pinnedUrl),
               !tabs[idx].title.isEmpty {
                pinnedHomeTitleByTabId[tabId] = tabs[idx].title
            }
            tabs[idx].url = url
        }
        let isPinnedCtx = (tabs[idx].tier == .pinned || tabs[idx].tier == .favorites) && preferences.enablePeekOnPinnedExternalLinks
        surfacesByTabId[tabId]?.setPinnedNavigationContext(isPinnedCtx)

        if urlChanged {
            let updatedTab = tabs[idx]
            Task {
                await persistence.upsertTab(updatedTab)
                await persistence.recordHistoryVisit(url: url, title: updatedTab.title)
            }
        }
    }

    func surface(_ tabId: String, didUpdateLoading isLoading: Bool, progress: Double) {
        if tabId.hasPrefix("__speculative") { return }
        if let eph = ephemeralEventHandlers[tabId] {
            eph.onLoadingChange?(isLoading, progress)
            return
        }
        let slot = tabSlot(for: tabId)
        let backendKind = surfacesByTabId[tabId]?.activeBackendKind ?? slot.activeBackend
        if runtime.upsertTabTelemetry(
            tabKey: tabId,
            isLoading: isLoading,
            rawProgress: progress,
            canGoBack: slot.canGoBack,
            canGoForward: slot.canGoForward,
            isAudioPlaying: slot.isAudioPlaying,
            activeBackend: backendKind
        ) {
            let snap = runtime.tabTelemetry(for: tabId)
            if slot.isLoading != snap.isLoading { slot.isLoading = snap.isLoading }
            if Swift.abs(slot.progress - snap.quantizedProgress) >= 0.001 { slot.progress = snap.quantizedProgress }
            if slot.activeBackend != snap.activeBackend { slot.activeBackend = snap.activeBackend }
        }

        // Apply Arc Site Boosts inside Isolated World (MV3 extensions run natively via Chromium ExtensionSystem & WKWebExtensionController!)
        if !isLoading,
           let tab = tabById(tabId),
           let handle = surfacesByTabId[tabId] {
            let boostCss = matchingBoostStylesheet(for: tab.url)
            var fallbackExtScript: String? = nil
            if handle.activeBackendKind == .nativeWebKit120Hz {
                if #unavailable(macOS 15.4) {
                    fallbackExtScript = extensionManager.buildMatchingContentScriptPayload(for: tab.url)
                }
            }
            if fallbackExtScript != nil || !boostCss.isEmpty {
                Task { @MainActor in
                    if let fallbackExtScript {
                        _ = try? await handle.evaluateIsolatedJavaScript(fallbackExtScript)
                    }
                    if !boostCss.isEmpty {
                        self.applyBoostStylesheet(boostCss, to: handle)
                    }
                }
            }
        }
    }

    func matchingBoostStylesheet(for rawURL: String) -> String {
        guard let host = URL(string: rawURL)?.host?.lowercased(), !host.isEmpty else { return "" }
        return siteBoosts
            .filter { $0.enabled && $0.matchesHost(host) }
            .map(\.compiledStylesheet)
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    func applyBoostStylesheet(_ cssText: String, to handle: WebSurfaceHandle) {
        guard let encoded = try? JSONSerialization.data(withJSONObject: [cssText]),
              let arrStr = String(data: encoded, encoding: .utf8)
        else { return }
        let js = "(() => { const [c] = \(arrStr); return globalThis.$arko ? globalThis.$arko.applyBoostCss(c) : false; })()"
        Task { @MainActor in
            _ = try? await handle.evaluateIsolatedJavaScript(js)
        }
    }

    func resolveAirTrafficSpaceId(for rawURL: String) -> String? {
        guard rawURL.lowercased().hasPrefix("http://") || rawURL.lowercased().hasPrefix("https://") else {
            return nil
        }
        for rule in airTrafficRules where rule.enabled && rule.matches(url: rawURL) {
            if spaces.contains(where: { $0.id == rule.targetSpaceId }) {
                return rule.targetSpaceId
            }
        }
        return nil
    }

    func surface(_ tabId: String, didExtractMeta favicons: [String], themeColor: String?) {
        guard let idx = tabIndex(for: tabId) else { return }
        var item = tabs[idx]
        var changed = false
        if let firstIcon = favicons.first, !firstIcon.isEmpty, item.faviconURL != firstIcon {
            item.faviconURL = firstIcon
            changed = true
        }
        if let themeColor, !themeColor.isEmpty, item.themeHex != themeColor {
            item.themeHex = themeColor
            changed = true
        }
        guard changed else { return }
        tabs[idx] = item
        Task { await persistence.upsertTab(item) }
    }

    func surface(
        _ tabId: String,
        didTriggerSelectionAction action: String,
        selection: String,
        anchorX: Double,
        anchorY: Double
    ) {
        sessionDisplaying(tabId: tabId)?.handleSelectionAction(
            tabId: tabId,
            action: action,
            selection: selection,
            anchorX: anchorX,
            anchorY: anchorY
        )
    }

    func surface(_ tabId: String, didUpdateAudioPlaying isPlaying: Bool) {
        if tabId.hasPrefix("__speculative") { return }
        let slot = tabSlot(for: tabId)
        if runtime.upsertTabTelemetry(
            tabKey: tabId,
            isLoading: slot.isLoading,
            rawProgress: slot.progress,
            canGoBack: slot.canGoBack,
            canGoForward: slot.canGoForward,
            isAudioPlaying: isPlaying,
            activeBackend: slot.activeBackend
        ) {
            if slot.isAudioPlaying != isPlaying {
                slot.isAudioPlaying = isPlaying
            }
        }
    }

    func surface(_ tabId: String, didRequestInlineWrite currentText: String, placeholder: String, viewportRect: NSRect?) {
        sessionDisplaying(tabId: tabId)?.handleInlineWriteRequest(
            tabId: tabId,
            currentText: currentText,
            placeholder: placeholder,
            viewportRect: viewportRect
        )
    }

    func surface(_ tabId: String, didRequestPeekLink url: String, reason: String) {
        guard let owner = sessionDisplaying(tabId: tabId) else { return }
        _ = owner.createTab(url: url, tier: .today, activate: true)
    }

    func surface(_ tabId: String, didTriggerHostCommand command: String) {
        if command == "close-tab",
           let little = windowCoordinator?.littleArcControllers.first(where: { $0.model.id == tabId }) {
            little.window.performClose(nil)
            return
        }
        guard let comp = windowCoordinator?.compositorDisplaying(tabId: tabId) ?? windowCoordinator?.keyOrPrimaryCompositor else {
            return
        }
        let owner = comp.vm
        switch command {
        case "new-tab":
            owner.openCommandBar(forNewTab: true)
        case "focus-location":
            owner.openCommandBar(forNewTab: false)
        case "new-window":
            _ = windowCoordinator?.openNewMainWindow()
        case "new-incognito":
            owner.createSpace(name: owner.isZh ? "无痕空间" : "Incognito", emoji: "🕶️", themeHex: "#64748B", incognito: true)
        case "close-tab":
            if owner.activeExtensionPopup != nil {
                owner.closeExtensionActionPopup()
                comp.applyCompositorLayout(animated: false, lockPrimaryWidth: false)
            } else if owner.peekState != nil {
                owner.closePeek()
            } else if (windowCoordinator?.mainCompositors.count ?? 1) > 1 && owner.activeSpaceTabs.count <= 1 {
                comp.mainWindow.performClose(nil)
            } else if let active = owner.activeTab {
                if active.tier != .today {
                    owner.closePinnedTabSession(active.id)
                } else {
                    owner.closeTab(active.id)
                }
            }
        case "reopen-closed-tab":
            owner.reopenLastClosedTab()
        case "find":
            owner.openFindBar()
            comp.applyCompositorLayout(animated: false, lockPrimaryWidth: false)
        case "find-next":
            if !owner.findBarOpen { owner.openFindBar() }
            owner.runFindInPage(forward: true)
        case "find-prev":
            if !owner.findBarOpen { owner.openFindBar() }
            owner.runFindInPage(forward: false)
        case "open-library":
            owner.libraryOpen.toggle()
            comp.syncPresentedSheetsIfNeeded()
        case "bookmark-tab":
            owner.toggleBookmarkCurrentPage()
        case "open-settings":
            owner.settingsOpen.toggle()
            comp.syncPresentedSheetsIfNeeded()
        default:
            break
        }
    }

    func surface(_ tabId: String, didRequestOpenNewTab url: String, inBackground: Bool) {
        let flags = NSEvent.modifierFlags
        let shiftHeld = flags.contains(.shift)
        let explicitBackground = inBackground || (flags.contains(.command) && !shiftHeld)

        if let eph = ephemeralEventHandlers[tabId] {
            if let dispHandler = eph.onOpenNewTabWithDisposition {
                dispHandler(url, explicitBackground)
                return
            }
            if let handler = eph.onOpenNewTab {
                handler(url)
                return
            }
        }

        guard let owner = sessionDisplaying(tabId: tabId) else { return }
        _ = owner.createTab(url: url, tier: .today, activate: !explicitBackground)
    }

    func surfaceDidUpdateDownload(_ item: DownloadStatusItem) {
        if let idx = downloads.firstIndex(where: { $0.id == item.id }) {
            downloads[idx] = item
        } else {
            downloads.insert(item, at: 0)
        }
        if item.isFinished && !item.failed {
            primaryOrKeySession?.showToast(isZh ? "⬇️ 下载完成：\(item.fileName)" : "⬇️ Downloaded \(item.fileName)")
        }
    }

    // MARK: - Local `0600` Unix Domain Socket CLI/MCP Control Bridge & Background Lifecycle

    func syncLocalControlBridgeState() {
        if preferences.externalControlEnabled {
            guard controlServer == nil else { return }
            let liveChromium = CEFWebSurfaceBackend.liveChromiumVersionFallback(runtime.chromiumBaselineVersion)
            let server = ArkoLocalControlServer(
                appVersion: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.7.0",
                chromiumVersion: liveChromium
            ) { [weak self] name, argsJson in
                guard let self else { return "{}" }
                return try await self.dispatchExternalControlOnMainActor(name: name, argsJson: argsJson)
            }
            try? server.start()
            self.controlServer = server
        } else if let active = controlServer {
            active.stop()
            self.controlServer = nil
        }
    }

    private func startBackgroundLifecycleMonitors() {
        sweepAutoArchiveTodayTabs()
        maintenanceTask?.cancel()
        maintenanceTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard let self else { return }
                self.sweepAutoArchiveTodayTabs()
                self.hibernateIdleBackgroundTabs(underMemoryPressure: false)
            }
        }

        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            let flags = source?.data ?? .warning
            let isCritical = flags.contains(.critical)
            Task { @MainActor [weak self] in
                guard let self else { return }
                ArkoFaviconCache.shared.purgeMemoryCache()
                ArkoExtensionIconCache.shared.purgeMemoryCache()
                self.surfaceBackend.evictWarmPool()
                self.hibernateIdleBackgroundTabs(
                    underMemoryPressure: true,
                    criticalMemoryPressure: isCritical
                )
            }
        }
        source.resume()
        self.memoryPressureSource = source
    }

    func sweepAutoArchiveTodayTabs(nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        let hours = preferences.autoArchiveHours
        guard hours > 0 else { return }
        let thresholdMs = Int64(hours) * 3_600_000
        var visibleAcrossAll = Set<String>()
        for session in activeWindowSessions {
            visibleAcrossAll.formUnion(session.visibleTabIdsInThisWindow)
        }

        let stale = tabs.filter { tab in
            tab.tier == .today &&
            !ArkoBrowserViewModel.isInternalURL(tab.url) &&
            !visibleAcrossAll.contains(tab.id) &&
            peekTabSlot(for: tab.id)?.isAudioPlaying != true &&
            (nowEpochMs - effectiveLastActiveMs(for: tab)) >= thresholdMs
        }
        guard !stale.isEmpty else { return }

        let staleIds = Set(stale.map(\.id))
        var newArchives: [ArkoArchivedTabRecord] = []
        newArchives.reserveCapacity(stale.count)
        for victim in stale {
            let arch = ArkoArchivedTabRecord(
                spaceId: victim.spaceId,
                url: victim.url,
                title: victim.title,
                faviconURL: victim.faviconURL,
                archivedAtMs: nowEpochMs,
                reason: "auto-archive"
            )
            newArchives.append(arch)
            if let surf = surfacesByTabId.removeValue(forKey: victim.id) {
                surf.teardown()
            }
            removeTabSlot(for: victim.id)
        }
        archivedTabs.insert(contentsOf: newArchives.reversed(), at: 0)
        tabs.removeAll { staleIds.contains($0.id) }

        var prefsDirty = false
        for sp in spaces {
            let spTabs = sortedTabs(forSpaceId: sp.id)
            if spTabs.isEmpty {
                let fallback = ArkoTabRecord(spaceId: sp.id, tier: .today, url: "arko://newtab", title: "New Tab")
                tabs.append(fallback)
                preferences.activeTabBySpace[sp.id] = fallback.id
                prefsDirty = true
                Task { await persistence.upsertTab(fallback) }
            } else if let curActive = preferences.activeTabBySpace[sp.id], staleIds.contains(curActive) {
                preferences.activeTabBySpace[sp.id] = spTabs[0].id
                prefsDirty = true
            }
        }

        let idsToDelete = Array(staleIds)
        let savedPrefs = prefsDirty ? preferences : nil
        Task {
            for arch in newArchives {
                await persistence.upsertArchivedTab(arch)
            }
            await persistence.deleteTabsBatch(ids: idsToDelete)
            if let savedPrefs {
                await persistence.savePreferences(savedPrefs)
            }
        }
        notifyAllWindowsLayoutChanged(animated: false, lockPrimaryWidth: false)
    }

    func hibernateIdleBackgroundTabs(
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        underMemoryPressure: Bool,
        criticalMemoryPressure: Bool = false
    ) {
        let mins = preferences.tabSleepMinutes
        if !underMemoryPressure && mins <= 0 { return }
        let idleLimitMs: Int64
        if criticalMemoryPressure {
            idleLimitMs = 0
        } else if underMemoryPressure {
            idleLimitMs = 60_000
        } else {
            idleLimitMs = Int64(mins) * 60_000
        }

        var visibleAcrossAll = Set<String>()
        for session in activeWindowSessions {
            visibleAcrossAll.formUnion(session.visibleTabIdsInThisWindow)
        }

        for tab in tabs where surfacesByTabId[tab.id] != nil {
            if visibleAcrossAll.contains(tab.id) { continue }
            if peekTabSlot(for: tab.id)?.isAudioPlaying == true { continue }
            if tab.tier == .favorites && !underMemoryPressure { continue }
            if (nowEpochMs - effectiveLastActiveMs(for: tab)) >= idleLimitMs {
                if let handle = surfacesByTabId.removeValue(forKey: tab.id) {
                    if let snap = handle.exportInteractionStateData() {
                        hibernatedInteractionStateByTabId[tab.id] = snap
                    }
                    handle.teardown()
                }
            }
        }
    }

    @MainActor
    private func dispatchExternalControlOnMainActor(name: String, argsJson: String) async throws -> String {
        guard let session = primaryOrKeySession else { return "{}" }
        return try await session.handleExternalControlCommand(name: name, argsJson: argsJson)
    }

    func shutdown() {
        maintenanceTask?.cancel()
        memoryPressureSource?.cancel()
        controlServer?.stop()
        for (spId, tid) in preferences.activeTabBySpace {
            liveActiveTabBySpace[spId] = tid
        }
        store.savePreferences(preferences)
        ephemeralEventHandlers.removeAll()
        for surface in surfacesByTabId.values {
            surface.teardown()
        }
        surfacesByTabId.removeAll()
        surfaceBackend.shutdown()
    }
}

// MARK: - 3. Little Arko Floating Quick-Lookup Window (`LittleArcWindowController`)
// Triggered by external app URL opens (`application(_:open:)`) or `⌥⌘N`, with in-place Space/Profile switching & 1-click Zero-Reload Space handoff!

@MainActor
@Observable
final class LittleArcSessionModel {
    let id: String = "little-\(UUID().uuidString.lowercased())"
    let workspace: ArkoSharedWorkspace
    let initialURL: String
    var currentURL: String
    var currentTitle: String
    var isLoading: Bool = true
    var progress: Double = 0.25
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var targetSpaceId: String

    init(workspace: ArkoSharedWorkspace, initialURL: String, targetSpaceId: String) {
        self.workspace = workspace
        self.initialURL = initialURL
        self.currentURL = initialURL
        self.currentTitle = ArkoBrowserViewModel.displayDomain(for: initialURL)
        self.targetSpaceId = targetSpaceId
    }

    var targetSpace: ArcSpaceModel {
        workspace.spaces.first(where: { $0.id == targetSpaceId })
            ?? workspace.spaces.first
            ?? ArcSpaceModel(id: "space-personal", name: "Personal", iconEmoji: "🌿", themeHex: "#6366F1", profileDirectory: "Profile-Personal")
    }

    func profileBadge(for space: ArcSpaceModel) -> String? {
        if space.incognito {
            return workspace.isZh ? "无痕" : "Incognito"
        }
        guard workspace.profiles.count > 1 else { return nil }
        return workspace.profiles.first(where: { $0.id == space.profileId || $0.partitionKey == space.profileDirectory })?.name
    }
}

private struct LittleArcHeaderBarView: View {
    @Bindable var model: LittleArcSessionModel
    let onBack: () -> Void
    let onForward: () -> Void
    let onReload: () -> Void
    let onSwitchSpace: (String) -> Void
    let onPromoteToSpace: (String) -> Void
    let onClose: () -> Void

    var body: some View {
        let isZh = model.workspace.isZh
        let activeSpace = model.targetSpace
        let accent = Color(arkoHex: activeSpace.themeHex)
        let spaces = model.workspace.spaces

        ZStack(alignment: .bottom) {
            HStack(spacing: 6) {
                Spacer().frame(width: 68) // Traffic lights clearance

                HStack(spacing: 2) {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canGoBack)
                    .opacity(model.canGoBack ? 0.9 : 0.32)

                    Button(action: onForward) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canGoForward)
                    .opacity(model.canGoForward ? 0.9 : 0.32)

                    Button(action: onReload) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 5) {
                    Text("⚡ Little Arko")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(accent.opacity(0.14)))

                    Image(systemName: model.currentURL.hasPrefix("https://") ? "lock.fill" : "globe")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)

                    Text(model.currentTitle.isEmpty ? ArkoBrowserViewModel.displayDomain(for: model.currentURL) : model.currentTitle)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Arc-Style In-Place Space Switcher + 1-Click Promote Capsule
                HStack(spacing: 6) {
                    if spaces.count > 1 && spaces.count <= 5 {
                        HStack(spacing: 2) {
                            ForEach(Array(spaces.enumerated()), id: \.element.id) { idx, sp in
                                let isSelected = sp.id == activeSpace.id
                                let spColor = Color(arkoHex: sp.themeHex)
                                Button {
                                    onSwitchSpace(sp.id)
                                } label: {
                                    HStack(spacing: 3.5) {
                                        Text(sp.iconEmoji)
                                            .font(.system(size: 11.5))
                                        if isSelected {
                                            Text(sp.name)
                                                .font(.system(size: 11, weight: .semibold))
                                                .lineLimit(1)
                                        }
                                    }
                                    .foregroundStyle(isSelected ? spColor : .primary.opacity(0.72))
                                    .padding(.horizontal, isSelected ? 7.5 : 5.5)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        Capsule()
                                            .fill(isSelected ? spColor.opacity(0.18) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .help(
                                    isZh
                                        ? "切换到空间「\(sp.name)」\(model.profileBadge(for: sp).map { " (\($0))" } ?? "") (⌃\(idx + 1))"
                                        : "Switch Space to \(sp.name)\(model.profileBadge(for: sp).map { " (\($0))" } ?? "") (⌃\(idx + 1))"
                                )
                            }
                        }
                        .padding(2)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(0.06))
                        )
                    } else if spaces.count > 5 {
                        Menu {
                            Section(isZh ? "切换当前空间与登录态" : "Switch Space & Profile") {
                                ForEach(spaces) { sp in
                                    let badge = model.profileBadge(for: sp).map { " · \($0)" } ?? ""
                                    let prefix = (sp.id == activeSpace.id) ? "✓ " : ""
                                    Button("\(prefix)\(sp.iconEmoji) \(sp.name)\(badge)") {
                                        onSwitchSpace(sp.id)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(activeSpace.iconEmoji)
                                    .font(.system(size: 11.5))
                                Text(activeSpace.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(accent.opacity(0.15)))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }

                    HStack(spacing: 2) {
                        Button {
                            onPromoteToSpace(activeSpace.id)
                        } label: {
                            HStack(spacing: 4) {
                                Text(isZh ? "归入 \(activeSpace.name)" : "Open in \(activeSpace.name)")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .lineLimit(1)
                                Image(systemName: "arrow.up.forward")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(Capsule().fill(accent))
                        }
                        .buttonStyle(.plain)
                        .help(isZh ? "一键转入主窗口「\(activeSpace.name)」空间并保留页面状态 (⌘O)" : "Promote to \(activeSpace.name) in Main Window (⌘O)")

                        if spaces.count > 1 {
                            Menu {
                                Section(isZh ? "切换快查窗当前空间 (同步登录态)" : "Switch Space in Little Arko") {
                                    ForEach(spaces) { sp in
                                        let badge = model.profileBadge(for: sp).map { " · \($0)" } ?? ""
                                        let prefix = (sp.id == activeSpace.id) ? "✓ " : ""
                                        Button("\(prefix)\(sp.iconEmoji) \(sp.name)\(badge)") {
                                            onSwitchSpace(sp.id)
                                        }
                                    }
                                }
                                Divider()
                                Section(isZh ? "直接归入主窗口指定空间" : "Open in Main Window Space") {
                                    ForEach(spaces) { sp in
                                        Button("\(sp.iconEmoji) \(isZh ? "归入 " : "Open in ")\(sp.name) ↗") {
                                            model.targetSpaceId = sp.id
                                            onPromoteToSpace(sp.id)
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 22)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 40)

            if model.isLoading {
                GeometryReader { geo in
                    Rectangle()
                        .fill(accent)
                        .frame(width: geo.size.width * max(0.1, min(1.0, model.progress)), height: 2)
                }
                .frame(height: 2)
            } else {
                Divider()
            }
        }
    }
}

@MainActor
final class LittleArcWindowController: NSObject, NSWindowDelegate {
    let model: LittleArcSessionModel
    private(set) var window: NSWindow!
    private(set) var surfaceHandle: WebSurfaceHandle?
    private let rootView = NSView()
    private let vibrancyView = NSVisualEffectView()
    private let headerHost: NSHostingView<LittleArcHeaderBarView>
    private let webClipView: SurfaceClipContainerView
    var onDidClose: ((LittleArcWindowController) -> Void)?

    init(
        workspace: ArkoSharedWorkspace,
        initialURL: String,
        targetSpaceId: String? = nil
    ) {
        let resolvedSpaceId = targetSpaceId ?? workspace.preferences.activeSpaceId
        let decision = ArkoNativeRuntime.classifyOmnibox(initialURL, searchEngine: workspace.preferences.searchEngine)
        let cleanURL = decision.isSafe && !decision.normalizedTarget.isEmpty ? decision.normalizedTarget : "https://example.com"

        let sessionModel = LittleArcSessionModel(
            workspace: workspace,
            initialURL: cleanURL,
            targetSpaceId: resolvedSpaceId
        )
        self.model = sessionModel
        self.webClipView = SurfaceClipContainerView(cornerRadius: 10, isDark: workspace.effectiveIsDark)

        weak var controllerRef: LittleArcWindowController?
        self.headerHost = makeChromelessHostingView(
            rootView: LittleArcHeaderBarView(
                model: sessionModel,
                onBack: { controllerRef?.surfaceHandle?.goBack() },
                onForward: { controllerRef?.surfaceHandle?.goForward() },
                onReload: { controllerRef?.surfaceHandle?.reload() },
                onSwitchSpace: { spId in controllerRef?.switchSpace(to: spId) },
                onPromoteToSpace: { spId in controllerRef?.promoteToMainWindow(spaceId: spId) },
                onClose: { controllerRef?.window.performClose(nil) }
            )
        )
        super.init()
        controllerRef = self

        setupWindowAndSurface(cleanURL: cleanURL)
    }

    private func setupWindowAndSurface(cleanURL: String) {
        let rect = NSRect(x: 0, y: 0, width: 760, height: 580)
        let win = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Little Arko"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 500, height: 360)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.appearance = NSAppearance(named: model.workspace.effectiveIsDark ? .darkAqua : .aqua)
        win.delegate = self

        rootView.wantsLayer = true
        rootView.frame = rect
        rootView.autoresizingMask = [.width, .height]

        vibrancyView.frame = rect
        vibrancyView.material = .popover
        vibrancyView.blendingMode = .behindWindow
        vibrancyView.state = .active
        vibrancyView.autoresizingMask = [.width, .height]
        rootView.addSubview(vibrancyView)

        rootView.addSubview(headerHost)
        rootView.addSubview(webClipView)

        win.contentView = rootView
        win.center()
        self.window = win
        layoutSubviews()

        mountSurface(for: model.targetSpace, urlToLoad: cleanURL)
    }

    private func registerEphemeralCallbacks() {
        model.workspace.ephemeralEventHandlers[model.id] = ArkoSharedWorkspace.EphemeralSurfaceCallbacks(
            onTitleChange: { [weak self] t in self?.model.currentTitle = t },
            onURLChange: { [weak self] u, back, fwd in
                if u != "about:blank" {
                    self?.model.currentURL = u
                }
                self?.model.canGoBack = back
                self?.model.canGoForward = fwd
            },
            onLoadingChange: { [weak self] loading, prog in
                self?.model.isLoading = loading
                self?.model.progress = prog
            },
            onOpenNewTab: { [weak self] nextURL in
                self?.surfaceHandle?.load(url: nextURL)
            }
        )
    }

    private func mountSurface(for space: ArcSpaceModel, urlToLoad: String) {
        registerEphemeralCallbacks()
        let ws = model.workspace
        let handle = ws.surfaceBackend.acquireSurface(
            tabId: model.id,
            partition: space.profileDirectory,
            initialURL: urlToLoad,
            enginePreference: space.preferredEngine,
            isDark: ws.effectiveIsDark,
            language: ws.preferences.language,
            selectionToolbarEnabled: ws.preferences.selectionToolbarEnabled
        )
        self.surfaceHandle = handle
        webClipView.addSubview(handle.nativeView)
        layoutSubviews()
        handle.load(url: urlToLoad)
        handle.syncGeometry()
    }

    func handleWindowDidAppear() {
        layoutSubviews()
        surfaceHandle?.syncGeometry()
        surfaceHandle?.focusResponder(in: window)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutSubviews()
            self.surfaceHandle?.syncGeometry()
        }
    }

    private func preferredReloadURLForProfileSwitch() -> String {
        let cur = model.currentURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if cur.isEmpty || cur == "about:blank" {
            return model.initialURL
        }
        // When switching Profile/Space right on an initial OAuth login screen (e.g. Google Accounts),
        // replay the clean initial OAuth entry URL so session-bound query tokens don't mismatch the new cookie jar!
        if !model.canGoBack {
            let initHost = URL(string: model.initialURL)?.host?.lowercased() ?? ""
            let curHost = URL(string: cur)?.host?.lowercased() ?? ""
            if (!initHost.isEmpty && initHost == curHost && curHost.contains("accounts.google.com")) ||
                model.initialURL.lowercased().contains("oauth") ||
                model.initialURL.lowercased().contains("client_id=") {
                return model.initialURL
            }
        }
        return cur
    }

    /// Arc-style in-place Space switching inside Little Arko:
    /// - Updates target Space & window accent immediately.
    /// - If the new Space binds to a different Profile (`profileDirectory`) or rendering engine,
    ///   seamlessly hot-swaps the WebSurface to that Space's cookie/session partition!
    func switchSpace(to spaceId: String) {
        let ws = model.workspace
        guard let newSpace = ws.spaces.first(where: { $0.id == spaceId }),
              newSpace.id != model.targetSpaceId
        else { return }

        let oldSpace = model.targetSpace
        model.targetSpaceId = newSpace.id

        let targetURL = preferredReloadURLForProfileSwitch()
        let desiredEngine = ArkoNativeRuntime.resolveEngine(
            preference: newSpace.preferredEngine,
            url: targetURL,
            cefAvailable: ws.surfaceBackend.isCefAvailable
        )
        let partitionChanged = oldSpace.profileDirectory != newSpace.profileDirectory
        let engineChanged = surfaceHandle?.activeBackendKind != desiredEngine

        guard partitionChanged || engineChanged else {
            return
        }

        if let prev = surfaceHandle {
            surfaceHandle = nil
            prev.nativeView.removeFromSuperview()
            prev.teardown()
        }
        model.isLoading = true
        model.progress = 0.2

        Task { @MainActor [weak self] in
            await ws.surfaceBackend.syncCookiesBetweenEngines(for: newSpace.profileDirectory)
            guard let self, self.model.targetSpaceId == newSpace.id else { return }
            self.mountSurface(for: newSpace, urlToLoad: targetURL)
            self.surfaceHandle?.focusResponder(in: self.window)
        }
    }

    func cycleSpace(delta: Int) {
        let list = model.workspace.spaces
        guard list.count > 1 else { return }
        let curIdx = list.firstIndex(where: { $0.id == model.targetSpaceId }) ?? 0
        let nextIdx = ((curIdx + delta) % list.count + list.count) % list.count
        switchSpace(to: list[nextIdx].id)
    }

    func switchToSpaceAtIndex(_ oneBasedIndex: Int) {
        let list = model.workspace.spaces
        let idx = oneBasedIndex - 1
        guard idx >= 0 && idx < list.count else { return }
        switchSpace(to: list[idx].id)
    }

    func copyCurrentURL() {
        let u = model.currentURL.isEmpty ? model.initialURL : model.currentURL
        guard !u.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u, forType: .string)
    }

    func adjustZoom(delta: CGFloat?) {
        guard let surf = surfaceHandle else { return }
        if let delta {
            surf.pageZoom = max(0.5, min(2.5, surf.pageZoom + delta))
        } else {
            surf.pageZoom = 1.0
        }
    }

    private func layoutSubviews() {
        let size = rootView.bounds.size
        // Note: Standard AppKit `NSView` is unflipped (origin bottom-left) unless overridden!
        let headerH: CGFloat = 40
        let pad: CGFloat = 6
        headerHost.frame = NSRect(x: 0, y: size.height - headerH, width: size.width, height: headerH)
        let webRect = NSRect(
            x: pad,
            y: pad,
            width: max(100, size.width - pad * 2),
            height: max(100, size.height - headerH - pad)
        )
        webClipView.frame = webRect
        surfaceHandle?.nativeView.frame = NSRect(x: 0, y: 0, width: webRect.width, height: webRect.height)
        surfaceHandle?.syncGeometry()
    }

    /// Zero-reload handoff: promotes Little Arc's live WebSurface straight into the target Space in a Main Window!
    func promoteToMainWindow(spaceId: String? = nil) {
        let destSpaceId = spaceId ?? model.targetSpace.id
        let ws = model.workspace
        ws.ephemeralEventHandlers.removeValue(forKey: model.id)

        let targetSession = ws.windowCoordinator?.ensureMainWindowSession() ?? ws.primaryOrKeySession
        if let targetSession, let liveSurface = surfaceHandle {
            self.surfaceHandle = nil // Ownership transferred to `ArkoSharedWorkspace.surfacesByTabId`!
            _ = targetSession.adoptLiveSurfaceAsTab(
                liveSurface,
                url: model.currentURL,
                title: model.currentTitle,
                inSpace: destSpaceId,
                activate: true
            )
            ws.windowCoordinator?.bringMainWindowToFront(for: targetSession)
        }
        window.close()
    }

    func windowDidResize(_ notification: Notification) {
        layoutSubviews()
    }

    func windowWillClose(_ notification: Notification) {
        model.workspace.ephemeralEventHandlers.removeValue(forKey: model.id)
        if let surf = surfaceHandle {
            surfaceHandle = nil
            surf.teardown()
        }
        onDidClose?(self)
    }
}

// MARK: - 4. Multi-Window Coordinator (`ArkoWindowCoordinator`)

@MainActor
final class ArkoWindowCoordinator {
    let workspace: ArkoSharedWorkspace
    private(set) var mainCompositors: [NativeWindowCompositor] = []
    private(set) var littleArcControllers: [LittleArcWindowController] = []

    init(workspace: ArkoSharedWorkspace) {
        self.workspace = workspace
        workspace.windowCoordinator = self
    }

    private static func rootTopWindow(for window: NSWindow?) -> NSWindow? {
        var cur = window
        while let parent = cur?.parent {
            cur = parent
        }
        return cur
    }

    func compositorDisplaying(tabId: String) -> NativeWindowCompositor? {
        mainCompositors.first { comp in
            comp.vm.visibleTabIdsInThisWindow.contains(tabId) ||
                comp.vm.peekSurfaceHandle?.tabId == tabId ||
                comp.vm.extensionPopupSurfaceHandle?.tabId == tabId
        }
    }

    var keyOrPrimaryCompositor: NativeWindowCompositor? {
        if let rootKey = Self.rootTopWindow(for: NSApp?.keyWindow),
           let match = mainCompositors.first(where: { $0.mainWindow === rootKey }) {
            return match
        }
        if let rootMain = Self.rootTopWindow(for: NSApp?.mainWindow),
           let match = mainCompositors.first(where: { $0.mainWindow === rootMain }) {
            return match
        }
        return mainCompositors.first
    }

    var keyOrPrimaryViewModel: ArkoBrowserViewModel? {
        keyOrPrimaryCompositor?.vm
    }

    var keyLittleArcController: LittleArcWindowController? {
        guard let rootKey = Self.rootTopWindow(for: NSApp?.keyWindow) else { return nil }
        return littleArcControllers.first(where: { $0.window === rootKey })
    }

    var totalOpenWindowCount: Int {
        mainCompositors.count + littleArcControllers.count
    }

    @discardableResult
    func openNewMainWindow(initialSpaceId: String? = nil) -> NativeWindowCompositor {
        let baseSpaceId = initialSpaceId
            ?? keyOrPrimaryViewModel?.activeSpace.id
            ?? workspace.preferences.activeSpaceId
        let sessionVM = ArkoBrowserViewModel(workspace: workspace, initialSpaceId: baseSpaceId)
        let comp = NativeWindowCompositor(viewModel: sessionVM)
        comp.onWindowWillClose = { [weak self] closedComp in
            self?.handleMainWindowClosed(closedComp)
        }

        if let prevWin = mainCompositors.last?.mainWindow {
            let cascadedOrigin = prevWin.cascadeTopLeft(from: NSPoint(x: prevWin.frame.minX + 26, y: prevWin.frame.maxY - 26))
            comp.mainWindow.setFrameTopLeftPoint(cascadedOrigin)
        }

        mainCompositors.append(comp)
        comp.mainWindow.makeKeyAndOrderFront(nil)
        NSApp?.activate(ignoringOtherApps: true)
        return comp
    }

    func ensureMainWindowSession() -> ArkoBrowserViewModel {
        if let existing = keyOrPrimaryCompositor {
            return existing.vm
        }
        return openNewMainWindow().vm
    }

    func bringMainWindowToFront(for session: ArkoBrowserViewModel) {
        if let comp = mainCompositors.first(where: { $0.vm === session }) {
            comp.mainWindow.makeKeyAndOrderFront(nil)
            NSApp?.activate(ignoringOtherApps: true)
        }
    }

    @discardableResult
    func openLittleArcWindow(url: String, targetSpaceId: String? = nil) -> LittleArcWindowController {
        let ctrl = LittleArcWindowController(
            workspace: workspace,
            initialURL: url,
            targetSpaceId: targetSpaceId ?? keyOrPrimaryViewModel?.activeSpace.id
        )
        ctrl.onDidClose = { [weak self] closed in
            self?.littleArcControllers.removeAll { $0 === closed }
        }
        if let prev = littleArcControllers.last?.window {
            let pt = prev.cascadeTopLeft(from: NSPoint(x: prev.frame.minX + 22, y: prev.frame.maxY - 22))
            ctrl.window.setFrameTopLeftPoint(pt)
        }
        littleArcControllers.append(ctrl)
        ctrl.window.makeKeyAndOrderFront(nil)
        ctrl.handleWindowDidAppear()
        NSApp?.activate(ignoringOtherApps: true)
        return ctrl
    }

    func handleExternalOpenURLs(_ urls: [String]) {
        for raw in urls where !raw.isEmpty {
            let lower = raw.lowercased()
            let isHttp = lower.hasPrefix("http://") || lower.hasPrefix("https://")
            let routedSpaceId = workspace.resolveAirTrafficSpaceId(for: raw)
            if isHttp && workspace.preferences.openExternalLinksInLittleArc && routedSpaceId == nil {
                _ = openLittleArcWindow(url: raw)
            } else {
                let vm = ensureMainWindowSession()
                if let routedSpaceId, vm.windowActiveSpaceId != routedSpaceId {
                    vm.switchSpace(to: routedSpaceId)
                }
                _ = vm.createTab(url: raw, inSpace: routedSpaceId, activate: true)
                bringMainWindowToFront(for: vm)
            }
        }
    }

    private func handleMainWindowClosed(_ closed: NativeWindowCompositor) {
        closed.vm.teardownWindowSession()
        mainCompositors.removeAll { $0 === closed }
    }
}
