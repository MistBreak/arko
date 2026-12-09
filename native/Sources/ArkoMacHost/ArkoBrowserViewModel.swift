import AppKit
import CEFBridgeObjC
import Foundation
import Observation
import ArkoBrowserCore

struct SpaceSwitchHUDState: Equatable {
    let space: ArcSpaceModel
    let profileName: String?
    let profileEmoji: String?
    let direction: String // "left" | "right"
    let token: UUID

    init(
        space: ArcSpaceModel,
        profileName: String? = nil,
        profileEmoji: String? = nil,
        direction: String,
        token: UUID
    ) {
        self.space = space
        self.profileName = profileName
        self.profileEmoji = profileEmoji
        self.direction = direction
        self.token = token
    }
}

struct InlineWriteHUDState: Equatable {
    let tabId: String
    var currentText: String
    var selectedText: String = ""
    var placeholder: String
    var viewportRect: NSRect? = nil
    var instruction: String = ""
    var generatedPreview: String = ""
    var isStreaming: Bool = false
}

struct QuickSelectionInsightHUDState: Equatable {
    let tabId: String
    let tabTitle: String
    let tabURL: String
    let action: String // "explain" | "translate" | "summarize"
    let selectionText: String
    let anchorX: Double
    let anchorY: Double
    var resultMarkdown: String = ""
    var isStreaming: Bool = true
}

struct OmniboxSuggestionItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case directNavigate
        case webSearch
        case askArkoAI
        case switchToTab(tabId: String)
        case slashSkill(command: String)
        case workspaceCommand(actionId: String)
        case bookmark
        case history
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let targetValue: String
    let iconSystemName: String
}

/// Per-Window Swift 6 `@Observable` Session Coordinator backed by `ArkoSharedWorkspace`.
@MainActor
@Observable
final class ArkoBrowserViewModel {
    let sessionId = UUID()
    let workspace: ArkoSharedWorkspace

    var runtime: ArkoNativeRuntime { workspace.runtime }
    var store: ArkoSQLiteStore { workspace.store }
    var persistence: ArkoPersistenceActor { workspace.persistence }
    var extensionManager: ArkoExtensionManager { workspace.extensionManager }
    var aiService: ArkoAIService { workspace.aiService }
    var surfaceBackend: WebSurfaceBackend { workspace.surfaceBackend }

    var commandAuditLog: [BrowserCommandAuditEntry] {
        get { workspace.commandAuditLog }
        set { workspace.commandAuditLog = newValue }
    }

    var preferences: ArkoNativePreferences { get { workspace.preferences } set { workspace.preferences = newValue } }
    var profiles: [ArcProfileModel] { get { workspace.profiles } set { workspace.profiles = newValue } }
    var spaces: [ArcSpaceModel] { get { workspace.spaces } set { workspace.spaces = newValue } }
    var tabs: [ArkoTabRecord] { get { workspace.tabs } set { workspace.tabs = newValue } }
    var folders: [ArkoTabFolderRecord] { get { workspace.folders } set { workspace.folders = newValue } }
    var splitBySpace: [String: ArkoSplitViewRecord] { get { workspace.splitBySpace } set { workspace.splitBySpace = newValue } }
    var bookmarks: [ArkoBookmarkRecord] { get { workspace.bookmarks } set { workspace.bookmarks = newValue } }
    var memories: [ArkoMemoryRecord] { get { workspace.memories } set { workspace.memories = newValue } }
    var archivedTabs: [ArkoArchivedTabRecord] { get { workspace.archivedTabs } set { workspace.archivedTabs = newValue } }
    var airTrafficRules: [ArkoAirTrafficRuleRecord] { get { workspace.airTrafficRules } set { workspace.airTrafficRules = newValue } }
    var siteBoosts: [ArkoSiteBoostRecord] { get { workspace.siteBoosts } set { workspace.siteBoosts = newValue } }
    var chatThreads: [ArkoChatThreadRecord] { get { workspace.chatThreads } set { workspace.chatThreads = newValue } }
    var installedExtensions: [ArkoExtensionRecord] { get { workspace.installedExtensions } set { workspace.installedExtensions = newValue } }

    var downloads: [DownloadStatusItem] { workspace.downloads }
    var surfacesByTabId: [String: WebSurfaceHandle] { workspace.surfacesByTabId }
    func tabSlot(for tabId: String) -> ArkoTabLiveSlot { workspace.tabSlot(for: tabId) }

    // Per-Window Independent Navigation & Overlay State
    var windowActiveSpaceId: String
    var windowActiveTabBySpace: [String: String]
    var activeThreadId: String?

    var commandBarOpen = false {
        didSet { if commandBarOpen != oldValue { onOverlayStateChanged?() } }
    }
    var commandBarCreatesNewTab = true
    var commandBarInitialURL = ""
    var commandBarDisplayInitialURL = ""
    var commandBarHasEdited = false
    var commandBarForceSuggestions = false
    var commandBarFocusTrigger: Int = 0
    var commandBarQuery = "" {
        didSet {
            if commandBarQuery != oldValue {
                refreshOmniboxHistorySuggestionsAsync()
                if commandBarOpen {
                    scheduleSpeculativePreconnect(forRawInput: commandBarQuery)
                }
            }
        }
    }
    var commandBarSelectedIndex = 0 {
        didSet {
            if commandBarSelectedIndex != oldValue && commandBarOpen {
                scheduleSpeculativePrerenderForCurrentOmniboxState(delayNs: 85_000_000)
            }
        }
    }
    var cachedOmniboxHistory: [ArkoHistoryRecord] = [] {
        didSet {
            omniboxHistoryGeneration &+= 1
        }
    }
    @ObservationIgnored private(set) var omniboxHistoryGeneration: UInt64 = 0
    @ObservationIgnored var memoizedOmniboxKey: String = ""
    @ObservationIgnored var memoizedOmniboxSuggestions: [OmniboxSuggestionItem] = []
    @ObservationIgnored var memoizedDecisionKey: String = ""
    @ObservationIgnored var memoizedDecision: OmniboxDecision?

    var mruSwitcherOpen = false {
        didSet { if mruSwitcherOpen != oldValue { onOverlayStateChanged?() } }
    }
    var mruSelectedIndex = 0
    var siteBoostPopoverOpen = false {
        didSet { if siteBoostPopoverOpen != oldValue { onOverlayStateChanged?() } }
    }
    var siteControlsMenuOpen = false {
        didSet { if siteControlsMenuOpen != oldValue { onOverlayStateChanged?() } }
    }
    var siteControlsAnchorRect: NSRect? = nil

    var sidebarHoverPeekOpen = false {
        didSet { if sidebarHoverPeekOpen != oldValue { onOverlayStateChanged?() } }
    }
    /// Discrete midpoint preview Space ID for the top header pill (flips at most ONCE per swipe — zero 120Hz SwiftUI churn!)
    var spaceSwipeHeaderPreviewSpaceId: String? = nil
    var lastActiveSpaceByProfile: [String: String] = [:]
    var spaceSwitchHUD: SpaceSwitchHUDState? {
        didSet { if (spaceSwitchHUD != nil) != (oldValue != nil) { onOverlayStateChanged?() } }
    }
    var toastMessage: String? {
        didSet { if (toastMessage != nil) != (oldValue != nil) { onOverlayStateChanged?() } }
    }

    // MARK: - External Agent (Claude Code / Codex / `arko` CLI / MCP) Permission Gate
    /// Approval requests waiting for the user. Resolved **only** from the browser UI —
    /// no CLI or MCP tool can approve them, otherwise an agent could approve its own writes.
    var pendingAgentApprovals: [ArkoPendingAgentApproval] = [] {
        didSet { if pendingAgentApprovals.isEmpty != oldValue.isEmpty { onOverlayStateChanged?() } }
    }
    var agentPermissionPolicy: ArkoAgentPermissionPolicy = ArkoAgentPermissionPolicy.loadPersisted()
    /// Bounded audit trail of what external agents attempted and how it was resolved.
    /// Persisted across launches so a session's agent activity stays reviewable.
    var agentAuditLog: [ArkoAgentAuditEntry] = [ArkoAgentAuditEntry].loadPersisted()
    @ObservationIgnored var agentApprovalWaiters: [String: CheckedContinuation<Bool, Never>] = [:]
    @ObservationIgnored var agentApprovalTimeoutTasks: [String: Task<Void, Never>] = [:]

    var findBarOpen = false {
        didSet { if findBarOpen != oldValue { onOverlayStateChanged?() } }
    }
    var findFocusGeneration: UInt64 = 0
    var findQuery = ""
    var findMatched: Bool?
    var findMatchCount: Int = 0
    var findActiveOrdinal: Int = 0

    var settingsOpen = false {
        didSet { if settingsOpen != oldValue { onOverlayStateChanged?() } }
    }
    var settingsSelectedTab: String = "general"
    var libraryOpen = false {
        didSet { if libraryOpen != oldValue { onOverlayStateChanged?() } }
    }
    var connectToolsOpen = false {
        didSet { if connectToolsOpen != oldValue { onOverlayStateChanged?() } }
    }
    var onboardingMode: String? = nil {
        didSet {
            if oldValue != nil && onboardingMode == nil {
                ensureActiveSurfacesLoaded()
                onLayoutChangeRequested?(false, false)
            }
        }
    }
    var updateState = ArkoUpdateState(
        currentVersion: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.7.0"
    )
    var spaceEditorTargetId: String? = nil
    var spaceEditorMode: String = "menu"
    var spaceEditorAnchorRect: NSRect? = nil
    var omniboxAnchorRect: NSRect? = nil
    var extensionPopoverAnchorRect: NSRect? = nil
    var draggingTabId: String? = nil
    var draggingFolderId: String? = nil
    var sidebarRenamingFolderId: String? = nil
    var hasPendingLiveTabOrderChanges: Bool = false
    var downloadsPopoverOpen = false
    var extensionsPopoverOpen = false {
        didSet { if extensionsPopoverOpen != oldValue { onOverlayStateChanged?() } }
    }
    var activeExtensionPopup: ActiveExtensionPopupState? {
        didSet { if (activeExtensionPopup != nil) != (oldValue != nil) { onOverlayStateChanged?() } }
    }
    var extensionPopupSurfaceHandle: WebSurfaceHandle?

    // Arc-Style Modal Peek Card State (Triggered by Shift+Click or Pinned External Links)
    var peekState: ArkoPeekPreviewState? {
        didSet { if (peekState != nil) != (oldValue != nil) { onOverlayStateChanged?() } }
    }
    var peekSurfaceHandle: WebSurfaceHandle?

    var readerPayload: ExtractedReaderPayload? {
        didSet { if readerPayload != oldValue { onOverlayStateChanged?() } }
    }
    var inlineWriteHUD: InlineWriteHUDState? {
        didSet { if (inlineWriteHUD != nil) != (oldValue != nil) { onOverlayStateChanged?() } }
    }
    var quickSelectionHUD: QuickSelectionInsightHUDState? {
        didSet { if (quickSelectionHUD != nil) != (oldValue != nil) { onOverlayStateChanged?() } }
    }
    var quotedSelectionText: String = ""
    var quotedTabTitle: String = ""
    var sidebarIntentMode: ArkoAssistantIntentMode = .ask
    var forceBlankDraft: Bool = false
    var isStreamingChat = false
    var isAgentOperatingPage = false
    var aiComposerFocusTick: Int = 0
    @ObservationIgnored var aiSidebarFocusPending: Bool = false

    /// True only when the right Chat sidebar is open AND explicitly pinned — compresses browser viewport.
    var isAISidebarDocked: Bool {
        preferences.aiSidebarOpen && preferences.aiSidebarPinned
    }

    /// True when the right Chat sidebar is open in unpinned floating overlay mode — floats over browser content without compressing it.
    var isAISidebarFloating: Bool {
        preferences.aiSidebarOpen && !preferences.aiSidebarPinned
    }

    // Non-observable internal async tasks & memoized Space theme cache (zero 120Hz observation churn!)
    @ObservationIgnored let sidebarCarousel = SidebarCarouselDriver()
    @ObservationIgnored var deferredSpaceSurfaceTask: Task<Void, Never>?
    @ObservationIgnored var pendingSwipeSettleSpaceId: String? = nil
    @ObservationIgnored var omniboxHistoryTask: Task<Void, Never>?
    @ObservationIgnored var speculativePreconnectTask: Task<Void, Never>?
    @ObservationIgnored var speculativePrerenderTask: Task<Void, Never>?
    @ObservationIgnored var tabHoverPrewarmTask: Task<Void, Never>?
    @ObservationIgnored var lastHoveredPrewarmTabId: String = ""
    @ObservationIgnored var mruAutoCommitTask: Task<Void, Never>?
    @ObservationIgnored var streamingTask: Task<Void, Never>?
    @ObservationIgnored var quickSelectionTask: Task<Void, Never>?
    @ObservationIgnored var hudDismissTask: Task<Void, Never>?
    @ObservationIgnored var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored private var themeTokensByKey: [String: ArcSpaceThemeTokens] = [:]

    @ObservationIgnored var onLayoutChangeRequested: ((_ animated: Bool, _ lockPrimaryWidth: Bool) -> Void)?
    @ObservationIgnored var onOverlayStateChanged: (() -> Void)?
    @ObservationIgnored var onSurfaceFocusRequested: ((WebSurfaceHandle) -> Void)?
    @ObservationIgnored var onSpaceCarouselAnimateRequested: ((_ initialOffsetPx: Double, _ previousSpace: ArcSpaceModel?) -> Void)?
    @ObservationIgnored private var idlePrewarmWorkItem: DispatchWorkItem?

    convenience init(store: ArkoSQLiteStore? = nil, extensionManager: ArkoExtensionManager? = nil) {
        let shared = ArkoSharedWorkspace(store: store, extensionManager: extensionManager)
        self.init(workspace: shared, initialSpaceId: nil)
    }

    init(workspace: ArkoSharedWorkspace, initialSpaceId: String? = nil) {
        self.workspace = workspace
        let startSpaceId = initialSpaceId ?? workspace.preferences.activeSpaceId
        self.windowActiveSpaceId = startSpaceId
        var initialTabMap = workspace.preferences.activeTabBySpace
        for (spId, tid) in workspace.liveActiveTabBySpace {
            initialTabMap[spId] = tid
        }
        self.windowActiveTabBySpace = initialTabMap
        if let startSp = workspace.spaces.first(where: { $0.id == startSpaceId }) {
            self.lastActiveSpaceByProfile[startSp.profileId] = startSp.id
        }
        self.sidebarIntentMode = workspace.preferences.defaultIntentMode
        self.activeThreadId = workspace.chatThreads.first(where: { $0.isPinned })?.id

        workspace.registerSession(self)

        let otherVisible = workspace.visibleTabIdsInOtherWindows(excluding: sessionId)
        if let curSelected = windowActiveTabBySpace[startSpaceId], otherVisible.contains(curSelected) {
            if let freeTab = workspace.tabs.first(where: { $0.spaceId == startSpaceId && !otherVisible.contains($0.id) }) {
                windowActiveTabBySpace[startSpaceId] = freeTab.id
            } else {
                let fresh = ArkoTabRecord(spaceId: startSpaceId, tier: .today, url: "arko://newtab", title: workspace.isZh ? "新标签页" : "New Tab")
                workspace.tabs.append(fresh)
                workspace.store.upsertTab(fresh)
                windowActiveTabBySpace[startSpaceId] = fresh.id
            }
        }

        if !workspace.preferences.onboardingCompleted && workspace.activeWindowSessions.count <= 1 {
            if workspace.spaces.count > 3 || workspace.tabs.count > 6 {
                workspace.preferences.onboardingCompleted = true
                workspace.store.savePreferences(workspace.preferences)
            } else {
                self.onboardingMode = "onboarding"
            }
        }

        if self.onboardingMode == nil {
            ensureActiveSurfacesLoaded()
        }
        refreshOmniboxHistorySuggestionsAsync()
    }

    func classifyOmniboxMemoized(_ rawInput: String) -> OmniboxDecision {
        let eng = preferences.searchEngine
        let key = "\(eng)|\(rawInput)"
        if memoizedDecisionKey == key, let hit = memoizedDecision {
            return hit
        }
        let computed = ArkoNativeRuntime.classifyOmnibox(rawInput, searchEngine: eng)
        memoizedDecisionKey = key
        memoizedDecision = computed
        return computed
    }

    func refreshOmniboxHistorySuggestionsAsync() {
        let q = commandBarQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let lim = q.isEmpty ? 4 : 5
        omniboxHistoryTask?.cancel()
        guard commandBarOpen || cachedOmniboxHistory.isEmpty else { return }
        omniboxHistoryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if !q.isEmpty {
                try? await Task.sleep(nanoseconds: 32_000_000)
                guard !Task.isCancelled else { return }
            }
            let rows = await self.persistence.searchHistory(query: q, limit: lim)
            if !Task.isCancelled {
                self.cachedOmniboxHistory = rows
                if self.commandBarOpen && !q.isEmpty {
                    self.scheduleSpeculativePreconnect(forRawInput: q)
                    self.scheduleSpeculativePrerenderForCurrentOmniboxState(delayNs: 90_000_000)
                }
            }
        }
    }

    func prewarmActiveSpaceSurfaceIfNeeded() {
        guard onboardingMode == nil else { return }
        let sp = activeSpace
        surfaceBackend.prewarmSurface(
            for: sp.profileDirectory,
            isDark: effectiveIsDark,
            language: preferences.language,
            selectionToolbarEnabled: preferences.selectionToolbarEnabled
        )
    }

    func scheduleSpeculativePreconnect(forRawInput raw: String) {
        speculativePreconnectTask?.cancel()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard onboardingMode == nil,
              trimmed.count >= 3,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("?"),
              !trimmed.hasPrefix("@")
        else { return }

        speculativePreconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 24_000_000)
            guard let self, !Task.isCancelled, self.onboardingMode == nil else { return }
            let sp = self.activeSpace
            let decision = self.classifyOmniboxMemoized(trimmed)
            if decision.intent == .directUrl {
                self.surfaceBackend.preconnect(
                    to: decision.normalizedTarget,
                    partition: sp.profileDirectory,
                    enginePreference: sp.preferredEngine
                )
            } else if decision.intent == .webSearch {
                // Preconnect to active search engine origin while user is still typing a search query!
                self.surfaceBackend.preconnect(
                    to: decision.normalizedTarget,
                    partition: sp.profileDirectory,
                    enginePreference: sp.preferredEngine
                )
            }
            if self.commandBarOpen,
               let topSuggestion = self.commandBarSuggestions.first {
                switch topSuggestion.kind {
                case .directNavigate, .bookmark, .history:
                    if topSuggestion.targetValue != decision.normalizedTarget {
                        self.surfaceBackend.preconnect(
                            to: topSuggestion.targetValue,
                            partition: sp.profileDirectory,
                            enginePreference: sp.preferredEngine
                        )
                    }
                default:
                    break
                }
            }
            if self.commandBarOpen {
                self.scheduleSpeculativePrerenderForCurrentOmniboxState(delayNs: 115_000_000)
            }
        }
    }

    func scheduleSpeculativePrerenderForCurrentOmniboxState(delayNs: UInt64 = 125_000_000) {
        speculativePrerenderTask?.cancel()
        guard commandBarOpen,
              onboardingMode == nil,
              !activeSpace.incognito,
              !isCommandBarUnchangedInitialURL
        else { return }
        let rawQuery = commandBarQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rawQuery.count >= 3 else { return }

        speculativePrerenderTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard let self,
                  !Task.isCancelled,
                  self.commandBarOpen,
                  self.onboardingMode == nil,
                  !self.isCommandBarUnchangedInitialURL
            else { return }
            let sp = self.activeSpace
            guard !sp.incognito else { return }

            let q = self.commandBarQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let list = self.commandBarSuggestions
            var candidateURL = ""
            var isFromHistOrBookmark = false

            if list.indices.contains(self.commandBarSelectedIndex) {
                let chosen = list[self.commandBarSelectedIndex]
                switch chosen.kind {
                case .bookmark, .history:
                    candidateURL = chosen.targetValue
                    isFromHistOrBookmark = true
                case .directNavigate:
                    candidateURL = chosen.targetValue
                    isFromHistOrBookmark = false
                default:
                    return
                }
            } else {
                let dec = self.classifyOmniboxMemoized(q)
                if dec.intent == .directUrl {
                    candidateURL = dec.normalizedTarget
                } else {
                    return
                }
            }

            if let cur = self.activeTab,
               ArkoNativeRuntime.urlsMatchForSpeculativeAdoption(cur.url, candidateURL),
               self.workspace.surfacesByTabId[cur.id] != nil {
                return
            }

            guard ArkoNativeRuntime.shouldSpeculativelyPrerender(
                rawQuery: q,
                targetURL: candidateURL,
                isFromHistoryOrBookmark: isFromHistOrBookmark,
                isIncognito: sp.incognito
            ) else {
                return
            }

            self.surfaceBackend.speculativePrerender(
                url: candidateURL,
                partition: sp.profileDirectory,
                enginePreference: sp.preferredEngine,
                isDark: self.effectiveIsDark,
                language: self.preferences.language,
                selectionToolbarEnabled: self.preferences.selectionToolbarEnabled,
                adBlockEnabled: self.preferences.blockAdsAndTrackersByDefault,
                adBlockDisabledDomains: self.preferences.adBlockDisabledDomains
            )
        }
    }

    /// Prewarms standby renderer & preconnects DNS/TLS socket when pointer hovers over a sleeping tab for 55ms,
    /// shaving 100–250ms off cold/hibernated tab-bar clicks!
    func notifyTabHoverChanged(tab: ArkoTabRecord, isHovered: Bool) {
        if !isHovered {
            if lastHoveredPrewarmTabId == tab.id {
                tabHoverPrewarmTask?.cancel()
                tabHoverPrewarmTask = nil
                lastHoveredPrewarmTabId = ""
            }
            return
        }
        guard onboardingMode == nil,
              !Self.isInternalURL(tab.url),
              workspace.surfacesByTabId[tab.id] == nil
        else { return }

        lastHoveredPrewarmTabId = tab.id
        tabHoverPrewarmTask?.cancel()
        let targetURL = tab.url
        let targetSpaceId = tab.spaceId
        let hoveredId = tab.id
        tabHoverPrewarmTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 55_000_000)
            guard let self,
                  !Task.isCancelled,
                  self.lastHoveredPrewarmTabId == hoveredId,
                  self.workspace.surfacesByTabId[hoveredId] == nil
            else { return }
            let sp = self.workspace.spaceById(targetSpaceId) ?? self.activeSpace
            self.surfaceBackend.prewarmSurface(
                for: sp.profileDirectory,
                isDark: self.effectiveIsDark,
                language: self.preferences.language,
                selectionToolbarEnabled: self.preferences.selectionToolbarEnabled
            )
            self.surfaceBackend.preconnect(
                to: targetURL,
                partition: sp.profileDirectory,
                enginePreference: sp.preferredEngine
            )
        }
    }

    func profile(for space: ArcSpaceModel) -> ArcProfileModel {
        profiles.first(where: { $0.id == space.profileId })
            ?? ArcProfileModel(
                id: space.profileId,
                name: space.incognito ? "Incognito" : space.name,
                iconEmoji: space.iconEmoji,
                partitionKey: space.profileDirectory,
                incognito: space.incognito
            )
    }

    var visibleTabIdsInThisWindow: Set<String> {
        var set = Set<String>()
        if activeSplitView.enabled {
            if let l = leftSplitTab, !Self.isInternalURL(l.url) { set.insert(l.id) }
            if let r = rightSplitTab, !Self.isInternalURL(r.url) { set.insert(r.id) }
        } else if let cur = activeTab, !Self.isInternalURL(cur.url) {
            set.insert(cur.id)
        }
        return set
    }

    var activeEngineDisplaySummary: String {
        let curSlotBackend = activeTab.flatMap { surfacesByTabId[$0.id]?.activeBackendKind }
        if surfaceBackend.isCefAvailable {
            let ver = CEFWebSurfaceBackend.liveChromiumVersionFallback("156.0.8078.129")
            let sbSuffix = arko_cef_is_sandbox_enabled() ? " · Sandboxed" : ""
            if curSlotBackend == .nativeWebKit120Hz || activeSpace.preferredEngine == .webkitLowPower {
                return "Hybrid Dual-Engine · Active: WebKit 120Hz Low-Power (+ CEF \(ver))"
            }
            return "Hybrid Dual-Engine · Active: Chromium CEF \(ver)\(sbSuffix)"
        }
        return "macOS WebKit (WKWebView 120Hz Low-Power · Isolated World)"
    }

    var pinnedToolbarExtensions: [ArkoExtensionRecord] {
        installedExtensions.filter { $0.enabled && $0.pinnedInToolbar }
    }

    /// Default number of pinned extension icons shown directly inline in the top toolbar before collapsing into the overflow trigger.
    var inlineToolbarExtensionLimit: Int { 3 }

    var visibleToolbarExtensions: [ArkoExtensionRecord] {
        Array(pinnedToolbarExtensions.prefix(inlineToolbarExtensionLimit))
    }

    var overflowExtensionsCount: Int {
        max(0, installedExtensions.count - visibleToolbarExtensions.count)
    }

    var activeTabChromeWebStoreExtensionId: String? {
        guard let url = activeTab?.url else { return nil }
        return ArkoExtensionManager.parseChromeWebStoreDetailExtensionId(from: url)
    }

    var isActiveTabWebStoreExtensionInstalled: Bool {
        guard let extId = activeTabChromeWebStoreExtensionId else { return false }
        return installedExtensions.contains { $0.id == extId || $0.webStoreId == extId }
    }

    // MARK: - Computed Space, Theme & Tab Projections

    var isZh: Bool {
        workspace.isZh
    }

    var effectiveIsDark: Bool {
        workspace.effectiveIsDark
    }

    var activeSpace: ArcSpaceModel {
        spaces.first(where: { $0.id == windowActiveSpaceId })
            ?? spaces.first(where: { $0.id == preferences.activeSpaceId })
            ?? spaces.first
            ?? ArcSpaceModel(id: "space-personal", name: "Personal", iconEmoji: "🌿", themeHex: "#4F46E5", profileDirectory: "Profile-Personal")
    }

    var effectiveSpaceHex: String {
        ArcSpaceThemeEngine.normalizeSpaceHex(activeSpace.themeHex)
    }

    /// Memoized theme lookup for any Space accent hex without touching `windowActiveSpaceId` / `activeSpace`.
    func spaceTheme(forHex rawHex: String, isDark explicitDark: Bool? = nil) -> ArcSpaceThemeTokens {
        let norm = ArcSpaceThemeEngine.normalizeSpaceHex(rawHex)
        let dark = explicitDark ?? effectiveIsDark
        let key = "\(norm)|\(dark ? 1 : 0)"
        if let hit = themeTokensByKey[key] {
            return hit
        }
        let computed = ArcSpaceThemeEngine.computeTheme(accentHex: norm, isDark: dark)
        if themeTokensByKey.count >= 32 {
            themeTokensByKey.removeAll(keepingCapacity: true)
        }
        themeTokensByKey[key] = computed
        return computed
    }

    var currentSpaceTheme: ArcSpaceThemeTokens {
        spaceTheme(forHex: effectiveSpaceHex)
    }

    /// Anchors Favorites above the carousel ONLY when all Spaces share one Browser Profile.
    /// When multiple Profiles exist, Favorites stay inside each Space slide permanently so horizontal swipes never reflow height!
    var shouldAnchorFavoritesAboveCarousel: Bool {
        guard profiles.count <= 1 else { return false }
        var firstProfId: String? = nil
        for sp in spaces {
            if let first = firstProfId {
                if sp.profileId != first { return false }
            } else {
                firstProfId = sp.profileId
            }
        }
        return true
    }

    var activeSpaceTabs: [ArkoTabRecord] {
        tabs(forSpace: activeSpace)
    }

    func tabs(forSpace space: ArcSpaceModel) -> [ArkoTabRecord] {
        _ = tabs
        return workspace.sortedTabs(forSpaceId: space.id)
    }

    var favoriteTabs: [ArkoTabRecord] {
        favoriteTabs(forSpace: activeSpace)
    }

    func favoriteTabs(forSpace space: ArcSpaceModel) -> [ArkoTabRecord] {
        _ = tabs
        let curProfId = space.profileId
        var sameProfileSpaceIds = Set<String>()
        for s in spaces where s.profileId == curProfId {
            sameProfileSpaceIds.insert(s.id)
        }
        var candidates: [ArkoTabRecord] = []
        for spId in sameProfileSpaceIds {
            for t in workspace.sortedTabs(forSpaceId: spId) where t.tier == .favorites {
                candidates.append(t)
            }
        }
        candidates.sort {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.id < $1.id
        }
        var seenURLs = Set<String>()
        return candidates.filter { seenURLs.insert($0.url).inserted }
    }

    var pinnedTabs: [ArkoTabRecord] {
        pinnedTabs(forSpace: activeSpace)
    }

    func pinnedTabs(forSpace space: ArcSpaceModel) -> [ArkoTabRecord] {
        tabs(forSpace: space).filter { $0.tier == .pinned }
    }

    var todayTabs: [ArkoTabRecord] {
        todayTabs(forSpace: spaceForActiveToday)
    }

    private var spaceForActiveToday: ArcSpaceModel {
        activeSpace
    }

    func todayTabs(forSpace space: ArcSpaceModel) -> [ArkoTabRecord] {
        tabs(forSpace: space).filter { $0.tier == .today }
    }

    var activeSpaceFolders: [ArkoTabFolderRecord] {
        folders(forSpace: activeSpace)
    }

    func folders(forSpace space: ArcSpaceModel) -> [ArkoTabFolderRecord] {
        folders.filter { $0.spaceId == space.id }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    var activeSplitView: ArkoSplitViewRecord {
        let spId = activeSpace.id
        return splitBySpace[spId] ?? ArkoSplitViewRecord(spaceId: spId)
    }

    /// Resolves the selected tab ID for `space` WITHOUT reading `windowActiveSpaceId` or `activeSpace`,
    /// preventing carousel slides from invalidating their SwiftUI body on Space commit!
    func resolvedActiveTabId(forSpace space: ArcSpaceModel) -> String? {
        _ = tabs
        let spId = space.id
        if let preferredId = windowActiveTabBySpace[spId]
            ?? workspace.liveActiveTabBySpace[spId]
            ?? preferences.activeTabBySpace[spId] {
            if preferredId.isEmpty {
                return nil
            }
            if let hit = workspace.tabById(preferredId) {
                if hit.spaceId == spId {
                    return hit.id
                }
                if hit.tier == .favorites,
                   workspace.spaceById(hit.spaceId)?.profileId == space.profileId {
                    return hit.id
                }
            }
        }
        return workspace.sortedTabs(forSpaceId: spId).first?.id ?? favoriteTabs(forSpace: space).first?.id
    }

    var activeTab: ArkoTabRecord? {
        _ = tabs
        let curSpace = activeSpace
        guard let tid = resolvedActiveTabId(forSpace: curSpace) else { return nil }
        return workspace.tabById(tid)
    }

    var leftSplitTab: ArkoTabRecord? {
        _ = tabs
        let sp = activeSplitView
        guard sp.enabled, let id = sp.leftTabId, let hit = workspace.tabById(id) else { return nil }
        return (hit.spaceId == sp.spaceId || hit.tier == .favorites) ? hit : nil
    }

    var rightSplitTab: ArkoTabRecord? {
        _ = tabs
        let sp = activeSplitView
        guard sp.enabled, let id = sp.rightTabId, let hit = workspace.tabById(id) else { return nil }
        return (hit.spaceId == sp.spaceId || hit.tier == .favorites) ? hit : nil
    }

    var activeSpaceChatThreads: [ArkoChatThreadRecord] {
        let spId = activeSpace.id
        return chatThreads.filter { $0.spaceId == nil || $0.spaceId == spId }
            .sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return $0.updatedAtMs > $1.updatedAtMs
            }
    }

    var currentSidebarThread: ArkoChatThreadRecord? {
        if forceBlankDraft {
            return nil
        }
        if let id = activeThreadId, let hit = chatThreads.first(where: { $0.id == id }) {
            return hit
        }
        if let curTab = activeTab, !Self.isInternalURL(curTab.url) {
            if let companion = activeSpaceChatThreads.first(where: { $0.anchorTabId == curTab.id }) {
                return companion
            }
        }
        return nil
    }

    var activeChatThread: ArkoChatThreadRecord {
        if let cur = currentSidebarThread {
            return cur
        }
        if let first = activeSpaceChatThreads.first {
            return first
        }
        return ArkoChatThreadRecord(spaceId: activeSpace.id, title: isZh ? "新对话" : "New Chat")
    }

    var isCurrentTabBookmarked: Bool {
        _ = bookmarks
        guard let url = activeTab?.url, !Self.isInternalURL(url) else { return false }
        return workspace.isURLBookmarked(url)
    }

    var isTopBarDark: Bool {
        guard let tab = activeTab else { return effectiveIsDark }
        if Self.isInternalURL(tab.url) { return effectiveIsDark }
        if let hex = tab.themeHex, !hex.isEmpty {
            return ArkoNativeRuntime.isDarkCssColor(hex, fallbackDark: effectiveIsDark)
        }
        return effectiveIsDark
    }

    var activeInteractiveSurface: WebSurfaceHandle? {
        if peekState != nil, let ps = peekSurfaceHandle {
            return ps
        }
        guard let tab = activeTab else { return nil }
        return surfacesByTabId[tab.id]
    }

    static func isInternalURL(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasPrefix("arko://") || lower.hasPrefix("dia://") || lower.isEmpty
    }

    static func isChatURL(_ url: String) -> Bool {
        let norm = ArkoNativeRuntime.normalizeInternalURL(url)
        return norm.lowercased().hasPrefix("arko://chat")
    }

    static func threadIdFromChatURL(_ url: String) -> String? {
        let norm = ArkoNativeRuntime.normalizeInternalURL(url)
        guard norm.lowercased().hasPrefix("arko://chat/") else { return nil }
        let suffix = String(norm.dropFirst("arko://chat/".count)).trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return suffix.isEmpty ? nil : suffix
    }

    static func displayDomain(for rawURL: String) -> String {
        if rawURL == "arko://newtab" { return "New Tab" }
        if isChatURL(rawURL) { return "Arko Chat" }
        guard let u = URL(string: rawURL), let host = u.host else { return rawURL }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        toastDismissTask?.cancel()
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_100_000_000)
            if self?.toastMessage == msg {
                self?.toastMessage = nil
            }
        }
    }

    /// Central command dispatcher for UI gestures, keyboard chords, AI Agent actions, and CLI/MCP calls.
    @discardableResult
    func dispatch(_ command: BrowserCommand) -> Bool {
        commandAuditLog.append(BrowserCommandAuditEntry(command: command))
        if commandAuditLog.count > 128 {
            commandAuditLog.removeFirst(commandAuditLog.count - 128)
        }
        switch command {
        case .switchSpace(let spaceId, let direction):
            switchSpace(to: spaceId, direction: direction)
        case .createSpace(let name, let emoji, let themeHex, let incognito):
            createSpace(name: name, emoji: emoji, themeHex: themeHex, incognito: incognito)
        case .deleteSpace(let spaceId):
            deleteSpaceAndSwitch(id: spaceId)
        case .createTab(let url, let tier, let activate, let inSpaceId):
            _ = createTab(url: url, tier: tier, inSpace: inSpaceId, activate: activate)
        case .selectTab(let tabId):
            selectTab(tabId)
        case .closeTab(let tabId):
            closeTab(tabId)
        case .reopenLastClosedTab:
            reopenLastClosedTab()
        case .setTabTier(let tabId, let tier):
            setTabTier(tabId, tier: tier)
        case .clearTodayTabs:
            clearTodayTabs()
        case .toggleSplitView:
            toggleSplitView()
        case .openInSplitRight(let tabId):
            toggleSplitView(with: tabId)
        case .toggleBookmarkCurrentPage:
            toggleBookmarkCurrentPage()
        case .toggleSidebarCollapsed:
            toggleSidebarCollapsed()
        case .toggleAISidebar:
            toggleAISidebar()
        case .openNewWindow:
            _ = workspace.windowCoordinator?.openNewMainWindow(initialSpaceId: activeSpace.id)
        case .openLittleArc(let url):
            _ = workspace.windowCoordinator?.openLittleArcWindow(url: url, targetSpaceId: activeSpace.id)
        case .openPeek(let url, let sourceTabId):
            openPeek(url: url, sourceTabId: sourceTabId, reason: "command")
        case .promotePeekToTab:
            promotePeekToFullTab()
        case .closePeek:
            closePeek()
        }
        return true
    }

    // MARK: - Surface Lifecycle & Zero-Detach Warm Pool

    @discardableResult
    func ensureSurface(for tab: ArkoTabRecord) -> WebSurfaceHandle? {
        ensureSurfaceWithStatus(for: tab).handle
    }

    @discardableResult
    func ensureSurfaceWithStatus(for tab: ArkoTabRecord) -> (handle: WebSurfaceHandle?, createdNew: Bool) {
        guard !Self.isInternalURL(tab.url) else { return (nil, false) }
        let sp = spaces.first(where: { $0.id == tab.spaceId }) ?? activeSpace
        let existingSurface = workspace.surfacesByTabId[tab.id]
        let desiredBackend = ArkoNativeRuntime.resolveEngine(
            preference: sp.preferredEngine,
            url: tab.url,
            cefAvailable: surfaceBackend.isCefAvailable,
            existingBackend: existingSurface?.activeBackendKind
        )
        let isPinnedCtx = (tab.tier == .pinned || tab.tier == .favorites) && preferences.enablePeekOnPinnedExternalLinks

        // P2 Fast-Path: Check if Omnibox Speculative Prerender already rendered `tab.url` in the background!
        let coldDesiredBackend = ArkoNativeRuntime.resolveEngine(
            preference: sp.preferredEngine,
            url: tab.url,
            cefAvailable: surfaceBackend.isCefAvailable
        )
        if let prerendered = surfaceBackend.consumeSpeculativeSurface(
            forTabId: tab.id,
            matchingURL: tab.url,
            partition: sp.profileDirectory,
            desiredBackend: coldDesiredBackend
        ) {
            if let existing = existingSurface {
                let prevKind = existing.activeBackendKind
                existing.teardown()
                if prevKind != prerendered.activeBackendKind {
                    let syncPart = sp.profileDirectory
                    Task { await surfaceBackend.syncCookiesBetweenEngines(for: syncPart) }
                }
            }
            workspace.hibernatedInteractionStateByTabId.removeValue(forKey: tab.id)
            workspace.surfacesByTabId[tab.id] = prerendered
            prerendered.setAudioMuted(tab.isAudioMuted)
            prerendered.setPinnedNavigationContext(isPinnedCtx)
            let slot = workspace.tabSlot(for: tab.id)
            slot.activeBackend = prerendered.activeBackendKind
            slot.isLoading = prerendered.isLoading
            slot.progress = prerendered.isLoading ? max(0.1, prerendered.estimatedProgress) : 1.0
            slot.canGoBack = prerendered.canGoBack
            slot.canGoForward = prerendered.canGoForward

            let liveTitle = prerendered.currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let liveURL = (!prerendered.currentURL.isEmpty && prerendered.currentURL != "about:blank")
                ? prerendered.currentURL
                : tab.url
            if let tIdx = workspace.tabIndex(for: tab.id) {
                var mutated = false
                if !liveTitle.isEmpty && liveTitle != "about:blank" && tabs[tIdx].title != liveTitle {
                    tabs[tIdx].title = liveTitle
                    mutated = true
                }
                if tabs[tIdx].url != liveURL {
                    tabs[tIdx].url = liveURL
                    mutated = true
                }
                let snapTab = tabs[tIdx]
                Task {
                    if mutated {
                        await persistence.upsertTab(snapTab)
                    }
                    await persistence.recordHistoryVisit(url: liveURL, title: snapTab.title)
                }
            }
            if !prerendered.isLoading {
                let boostCss = workspace.matchingBoostStylesheet(for: liveURL)
                if !boostCss.isEmpty {
                    workspace.applyBoostStylesheet(boostCss, to: prerendered)
                }
            }
            scheduleIdleWarmPoolReplenish(forPartition: sp.profileDirectory)
            evictColdSurfacesIfNeeded(protecting: tab.id)
            return (prerendered, true)
        }

        if let existing = existingSurface {
            if existing.activeBackendKind == desiredBackend {
                existing.setPinnedNavigationContext(isPinnedCtx)
                return (existing, false)
            }
            existing.teardown()
            workspace.surfacesByTabId.removeValue(forKey: tab.id)
            let syncPart = sp.profileDirectory
            Task { await surfaceBackend.syncCookiesBetweenEngines(for: syncPart) }
        }

        let savedState = workspace.hibernatedInteractionStateByTabId.removeValue(forKey: tab.id)
        let acquireInitialURL = (savedState != nil) ? "about:blank" : tab.url
        let handle = surfaceBackend.acquireSurface(
            tabId: tab.id,
            partition: sp.profileDirectory,
            initialURL: acquireInitialURL,
            enginePreference: sp.preferredEngine,
            isDark: effectiveIsDark,
            language: preferences.language,
            selectionToolbarEnabled: preferences.selectionToolbarEnabled,
            isPinnedTab: isPinnedCtx,
            adBlockEnabled: preferences.blockAdsAndTrackersByDefault,
            adBlockDisabledDomains: preferences.adBlockDisabledDomains
        )
        workspace.surfacesByTabId[tab.id] = handle
        workspace.tabSlot(for: tab.id).activeBackend = handle.activeBackendKind
        handle.setAudioMuted(tab.isAudioMuted)
        if let savedState, handle.restoreInteractionStateData(savedState) {
            // Restored full WKWebView back-forward list & scroll position without firing a duplicate initial load!
        } else {
            handle.load(url: tab.url)
        }

        scheduleIdleWarmPoolReplenish(forPartition: sp.profileDirectory)
        evictColdSurfacesIfNeeded(protecting: tab.id)
        return (handle, true)
    }

    private func scheduleIdleWarmPoolReplenish(forPartition profDir: String) {
        let dark = effectiveIsDark
        let lang = preferences.language
        let selEnabled = preferences.selectionToolbarEnabled
        idlePrewarmWorkItem?.cancel()
        let prewarmWork = DispatchWorkItem { [weak self] in
            guard let self, self.onboardingMode == nil else { return }
            self.surfaceBackend.prewarmSurface(
                for: profDir,
                isDark: dark,
                language: lang,
                selectionToolbarEnabled: selEnabled
            )
        }
        idlePrewarmWorkItem = prewarmWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: prewarmWork)
    }

    func ensureActiveSurfacesLoaded(immediateWarmOnly: Bool = false) {
        deferredSpaceSurfaceTask?.cancel()
        deferredSpaceSurfaceTask = nil
        if immediateWarmOnly {
            if activeSplitView.enabled {
                if let left = leftSplitTab, workspace.surfacesByTabId[left.id] != nil { _ = ensureSurface(for: left) }
                if let right = rightSplitTab, workspace.surfacesByTabId[right.id] != nil { _ = ensureSurface(for: right) }
            } else if let cur = activeTab, workspace.surfacesByTabId[cur.id] != nil {
                _ = ensureSurface(for: cur)
            }
            return
        }
        if activeSplitView.enabled {
            if let left = leftSplitTab { _ = ensureSurface(for: left) }
            if let right = rightSplitTab { _ = ensureSurface(for: right) }
        } else if let cur = activeTab {
            _ = ensureSurface(for: cur)
        }
    }

    func evictColdSurfacesIfNeeded(protecting extraTabId: String? = nil) {
        guard workspace.surfacesByTabId.count > 16 else { return }

        var protectedRecordIds = workspace.visibleTabIdsInOtherWindows(excluding: sessionId)
        protectedRecordIds.formUnion(visibleTabIdsInThisWindow)
        if let extraTabId { protectedRecordIds.insert(extraTabId) }
        // Only exempt `.favorites` belonging to Profiles currently displayed in open windows
        // so 3+ imported Arc Profiles don't pin 24+ background renderer processes forever.
        var activeProfileIds = Set<String>([activeSpace.profileId])
        for session in workspace.activeWindowSessions {
            activeProfileIds.insert(session.activeSpace.profileId)
        }
        var activeProfileSpaceIds = Set<String>()
        for sp in spaces where activeProfileIds.contains(sp.profileId) {
            activeProfileSpaceIds.insert(sp.id)
        }
        for fav in tabs where fav.tier == .favorites && activeProfileSpaceIds.contains(fav.spaceId) {
            protectedRecordIds.insert(fav.id)
        }
        protectedRecordIds.formUnion(workspace.audioPlayingTabIds)

        let liveTabs = workspace.surfacesByTabId.keys.map { tid -> (id: String, lastActiveEpochMs: Int64) in
            let ts = workspace.tabById(tid).map { workspace.effectiveLastActiveMs(for: $0) } ?? 0
            return (id: tid, lastActiveEpochMs: ts)
        }
        let coldIds = ArkoNativeRuntime.selectColdTabIdsForHibernation(
            liveTabs: liveTabs,
            protectedTabIds: protectedRecordIds,
            maxLiveSurfaces: 16
        )
        for rid in coldIds {
            if let handle = workspace.surfacesByTabId.removeValue(forKey: rid) {
                if let snap = handle.exportInteractionStateData() {
                    workspace.hibernatedInteractionStateByTabId[rid] = snap
                }
                handle.teardown()
            }
        }
    }

    func isTabSleeping(_ tab: ArkoTabRecord) -> Bool {
        !Self.isInternalURL(tab.url) && !workspace.tabSlot(for: tab.id).hasLiveSurface
    }

    static func hasURLDivergedFromPinned(url: String, pinnedURL: String?) -> Bool {
        guard let pinned = pinnedURL, !pinned.isEmpty else { return false }
        let normA = pinned.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normB = url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return normA != normB && url != "about:blank"
    }

    func isPinnedTabOpen(
        _ tab: ArkoTabRecord,
        hasLiveSurface: Bool? = nil,
        isSelected: Bool? = nil,
        inSplit: Bool? = nil
    ) -> Bool {
        let live = hasLiveSurface ?? workspace.tabSlot(for: tab.id).hasLiveSurface
        if live {
            return true
        }
        if workspace.hibernatedInteractionStateByTabId[tab.id] != nil {
            return true
        }
        let sel = isSelected ?? (resolvedActiveTabId(forSpace: workspace.spaceById(tab.spaceId) ?? activeSpace) == tab.id)
        if sel {
            return true
        }
        let splitHit = inSplit ?? {
            guard let sp = splitBySpace[tab.spaceId], sp.enabled else { return false }
            return sp.leftTabId == tab.id || sp.rightTabId == tab.id
        }()
        if splitHit {
            return true
        }
        if workspace.visibleTabIdsInOtherWindows(excluding: sessionId).contains(tab.id) {
            return true
        }
        if Self.hasURLDivergedFromPinned(url: tab.url, pinnedURL: tab.pinnedUrl) {
            return true
        }
        return false
    }

    func hibernateTab(_ tabId: String) {
        guard let tab = workspace.tabById(tabId),
              !visibleTabIdsInThisWindow.contains(tabId),
              !workspace.visibleTabIdsInOtherWindows(excluding: sessionId).contains(tabId)
        else {
            showToast(isZh ? "当前可见标签页无法休眠，请先切换到其他标签页" : "Switch away from this tab first to hibernate it")
            return
        }
        if let handle = workspace.surfacesByTabId.removeValue(forKey: tab.id) {
            if let snap = handle.exportInteractionStateData() {
                workspace.hibernatedInteractionStateByTabId[tab.id] = snap
            }
            handle.teardown()
            showToast(isZh ? "🌙 已休眠「\(tab.title)」释放渲染进程内存" : "🌙 Hibernated \"\(tab.title)\" to free memory")
        }
    }

    // MARK: - Window Session & App Shutdown

    func teardownWindowSession() {
        idlePrewarmWorkItem?.cancel()
        speculativePreconnectTask?.cancel()
        speculativePrerenderTask?.cancel()
        tabHoverPrewarmTask?.cancel()
        deferredSpaceSurfaceTask?.cancel()
        if let pendingSpaceId = pendingSwipeSettleSpaceId {
            pendingSwipeSettleSpaceId = nil
            if preferences.activeSpaceId != pendingSpaceId {
                preferences.activeSpaceId = pendingSpaceId
                workspace.store.savePreferences(preferences)
            }
        }
        stopStreamingChat()
        closePeek(notifyLayout: false)
        closeExtensionActionPopup(notifyLayout: false)
        workspace.unregisterSession(id: sessionId)
    }

    func shutdown() {
        teardownWindowSession()
        workspace.shutdown()
    }
}
