import Foundation

/// Dedicated background persistence actor that moves all SQLite3 WAL disk writes and FTS5 searches
/// completely off `@MainActor`, guaranteeing zero main-thread I/O frame drops at 120Hz ProMotion.
public actor ArkoPersistenceActor {
    private let store: ArkoSQLiteStore

    // Write-coalescing buffers for rapid navigation / tab-click / preference bursts (~120ms window)
    private var pendingTabsById: [String: ArkoTabRecord] = [:]
    private var pendingTabOrderedIds: [String] = []
    private var pendingTouchTabMs: [String: Int64] = [:]
    private var pendingActiveTabBySpace: [String: String] = [:]
    private var pendingPreferences: ArkoNativePreferences?
    private var flushTask: Task<Void, Never>?

    public init(store: ArkoSQLiteStore) {
        self.store = store
    }

    private func scheduleCoalescedFlushIfNeeded() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await self?.flushPendingWrites()
        }
    }

    /// Immediately flushes all coalesced tab, MRU timestamp, and preferences mutations in batched SQLite transactions.
    public func flushPendingWrites() {
        flushTask?.cancel()
        flushTask = nil

        if !pendingTabsById.isEmpty {
            var batch: [ArkoTabRecord] = []
            batch.reserveCapacity(pendingTabsById.count)
            for id in pendingTabOrderedIds {
                if let tab = pendingTabsById[id] {
                    batch.append(tab)
                    pendingTouchTabMs.removeValue(forKey: id)
                }
            }
            pendingTabsById.removeAll(keepingCapacity: true)
            pendingTabOrderedIds.removeAll(keepingCapacity: true)
            if batch.count == 1 {
                store.upsertTab(batch[0])
            } else if !batch.isEmpty {
                store.upsertTabsTransaction(batch)
            }
        }

        if !pendingTouchTabMs.isEmpty {
            let updates = pendingTouchTabMs.map { (id: $0.key, epochMs: $0.value) }
            pendingTouchTabMs.removeAll(keepingCapacity: true)
            if updates.count == 1 {
                store.touchTabLastActive(id: updates[0].id, epochMs: updates[0].epochMs)
            } else {
                store.touchTabsLastActiveTransaction(updates)
            }
        }

        if var prefs = pendingPreferences {
            pendingPreferences = nil
            if !pendingActiveTabBySpace.isEmpty {
                for (spId, tid) in pendingActiveTabBySpace {
                    prefs.activeTabBySpace[spId] = tid
                }
                pendingActiveTabBySpace.removeAll(keepingCapacity: true)
            }
            store.savePreferences(prefs)
        } else if !pendingActiveTabBySpace.isEmpty {
            var prefs = store.loadPreferences()
            var mutated = false
            for (spId, tid) in pendingActiveTabBySpace where prefs.activeTabBySpace[spId] != tid {
                prefs.activeTabBySpace[spId] = tid
                mutated = true
            }
            pendingActiveTabBySpace.removeAll(keepingCapacity: true)
            if mutated {
                store.savePreferences(prefs)
            }
        }
    }

    public func savePreferences(_ prefs: ArkoNativePreferences) {
        var merged = prefs
        if !pendingActiveTabBySpace.isEmpty {
            for (spId, tid) in pendingActiveTabBySpace where merged.activeTabBySpace[spId] == nil {
                merged.activeTabBySpace[spId] = tid
            }
            pendingActiveTabBySpace.removeAll(keepingCapacity: true)
        }
        pendingPreferences = merged
        scheduleCoalescedFlushIfNeeded()
    }

    /// Persists active tab selection for a Space off `@MainActor` without mutating `@Observable` `workspace.preferences` on tab clicks.
    public func recordActiveTabSelection(spaceId: String, tabId: String) {
        guard !spaceId.isEmpty, !tabId.isEmpty else { return }
        if var prefs = pendingPreferences {
            prefs.activeTabBySpace[spaceId] = tabId
            pendingPreferences = prefs
        } else {
            pendingActiveTabBySpace[spaceId] = tabId
        }
        scheduleCoalescedFlushIfNeeded()
    }

    public func upsertProfile(_ profile: ArcProfileModel, sortOrder: Int) {
        store.upsertProfile(profile, sortOrder: sortOrder)
    }

    public func deleteProfile(id: String) {
        flushPendingWrites()
        store.deleteProfile(id: id)
    }

    public func upsertSpace(_ space: ArcSpaceModel, sortOrder: Int) {
        store.upsertSpace(space, sortOrder: sortOrder)
    }

    public func deleteSpace(id: String) {
        flushPendingWrites()
        store.deleteSpace(id: id)
    }

    public func upsertTab(_ tab: ArkoTabRecord) {
        if pendingTabsById[tab.id] == nil {
            pendingTabOrderedIds.append(tab.id)
        }
        pendingTabsById[tab.id] = tab
        pendingTouchTabMs.removeValue(forKey: tab.id)
        if pendingTabsById.count >= 24 {
            flushPendingWrites()
        } else {
            scheduleCoalescedFlushIfNeeded()
        }
    }

    public func touchTabLastActive(id: String, epochMs: Int64) {
        if var pending = pendingTabsById[id] {
            pending.lastActiveEpochMs = epochMs
            pendingTabsById[id] = pending
        } else {
            pendingTouchTabMs[id] = epochMs
        }
        scheduleCoalescedFlushIfNeeded()
    }

    public func upsertTabsBatch(_ tabs: [ArkoTabRecord]) {
        for tab in tabs {
            pendingTabsById.removeValue(forKey: tab.id)
            pendingTouchTabMs.removeValue(forKey: tab.id)
        }
        store.upsertTabsTransaction(tabs)
    }

    public func deleteTab(id: String) {
        pendingTabsById.removeValue(forKey: id)
        pendingTouchTabMs.removeValue(forKey: id)
        flushPendingWrites()
        store.deleteTab(id: id)
    }

    public func deleteTabsBatch(ids: [String]) {
        for id in ids {
            pendingTabsById.removeValue(forKey: id)
            pendingTouchTabMs.removeValue(forKey: id)
        }
        flushPendingWrites()
        store.deleteTabsTransaction(ids)
    }

    public func upsertTabFolder(_ folder: ArkoTabFolderRecord) {
        store.upsertTabFolder(folder)
    }

    public func upsertTabFoldersBatch(_ folders: [ArkoTabFolderRecord]) {
        store.upsertTabFoldersTransaction(folders)
    }

    public func deleteTabFolder(id: String) {
        store.deleteTabFolder(id: id)
    }

    public func saveSplitView(_ split: ArkoSplitViewRecord) {
        store.upsertSplitView(split)
    }

    public func upsertBookmark(_ bookmark: ArkoBookmarkRecord) {
        store.upsertBookmark(bookmark)
    }

    public func deleteBookmark(url: String) {
        store.removeBookmark(url: url)
    }

    public func deleteBookmarkById(id: String) {
        store.removeBookmarkById(id: id)
    }

    public func clearHistory() {
        store.clearHistory()
    }

    public func recordHistoryVisit(url: String, title: String) {
        store.recordHistoryVisit(url: url, title: title)
    }

    public func searchHistory(query: String, limit: Int = 20) -> [ArkoHistoryRecord] {
        store.searchHistory(query: query, limit: limit)
    }

    public func upsertMemory(_ memory: ArkoMemoryRecord) {
        store.upsertMemory(memory)
    }

    public func deleteMemory(id: String) {
        store.deleteMemory(id: id)
    }

    public func searchRelevantMemories(query: String, limit: Int = 14) -> [ArkoMemoryRecord] {
        store.searchRelevantMemories(query: query, limit: limit)
    }

    public func upsertArchivedTab(_ item: ArkoArchivedTabRecord) {
        store.upsertArchivedTab(item)
    }

    public func deleteArchivedTab(id: String) {
        store.deleteArchivedTab(id: id)
    }

    public func clearArchivedTabs() {
        store.clearArchivedTabs()
    }

    public func upsertAirTrafficRule(_ rule: ArkoAirTrafficRuleRecord) {
        store.upsertAirTrafficRule(rule)
    }

    public func deleteAirTrafficRule(id: String) {
        store.deleteAirTrafficRule(id: id)
    }

    public func upsertSiteBoost(_ boost: ArkoSiteBoostRecord) {
        store.upsertSiteBoost(boost)
    }

    public func deleteSiteBoost(id: String) {
        store.deleteSiteBoost(id: id)
    }

    public func upsertChatThread(_ thread: ArkoChatThreadRecord) {
        store.upsertChatThread(thread)
    }

    public func deleteChatThread(id: String) {
        store.deleteChatThread(id: id)
    }

    public func loadWorkspaceOpLog(sinceSeq: Int64 = 0, limit: Int = 100) -> [ArkoWorkspaceOpRecord] {
        flushPendingWrites()
        return store.loadWorkspaceOpLog(sinceSeq: sinceSeq, limit: limit)
    }

    public func runBrowserImport(
        candidate: DetectedBrowserCandidate,
        includeCookies: Bool = true,
        includePasswords: Bool = true,
        includeSiteStorage: Bool? = nil,
        includeExtensions: Bool = false,
        replaceStarterSpaces: Bool = true,
        onlySessionsAndPasswords: Bool = false,
        extensionManager: ArkoExtensionManager? = nil,
        isCefPartitionLoaded: (@Sendable (String) -> Bool)? = nil
    ) -> NativeBrowserImportSummary {
        flushPendingWrites()
        return ArkoNativeImporter.importFromBrowser(
            candidate,
            into: store,
            includeSafeStorageCookies: includeCookies,
            includeSavedPasswords: includePasswords,
            includeSiteStorage: includeSiteStorage,
            includeExtensions: includeExtensions,
            replaceStarterSpaces: replaceStarterSpaces,
            onlySessionsAndPasswords: onlySessionsAndPasswords,
            extensionManager: extensionManager,
            isCefPartitionLoaded: isCefPartitionLoaded
        )
    }

    public func inspectCefProfileCredentials(
        partitions: [String]
    ) -> [String: CefProfileCredentialStats] {
        ArkoNativeImporter.inspectCefProfileCredentialStats(for: partitions)
    }

    public func extractOfflineFavicons(
        candidate: DetectedBrowserCandidate,
        targetURLs: [String]
    ) -> [String: Data] {
        ArkoNativeImporter.extractOfflineFaviconPNGs(
            from: candidate,
            forTargetURLs: targetURLs
        )
    }
}
