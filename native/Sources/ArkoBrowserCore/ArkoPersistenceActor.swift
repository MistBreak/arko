import Foundation

/// Dedicated background persistence actor that moves all SQLite3 WAL disk writes and FTS5 searches
/// completely off `@MainActor`, guaranteeing zero main-thread I/O frame drops at 120Hz ProMotion.
public actor ArkoPersistenceActor {
    private let store: ArkoSQLiteStore

    public init(store: ArkoSQLiteStore) {
        self.store = store
    }

    public func savePreferences(_ prefs: ArkoNativePreferences) {
        store.savePreferences(prefs)
    }

    public func upsertProfile(_ profile: ArcProfileModel, sortOrder: Int) {
        store.upsertProfile(profile, sortOrder: sortOrder)
    }

    public func deleteProfile(id: String) {
        store.deleteProfile(id: id)
    }

    public func upsertSpace(_ space: ArcSpaceModel, sortOrder: Int) {
        store.upsertSpace(space, sortOrder: sortOrder)
    }

    public func deleteSpace(id: String) {
        store.deleteSpace(id: id)
    }

    public func upsertTab(_ tab: ArkoTabRecord) {
        store.upsertTab(tab)
    }

    public func upsertTabsBatch(_ tabs: [ArkoTabRecord]) {
        store.upsertTabsTransaction(tabs)
    }

    public func deleteTab(id: String) {
        store.deleteTab(id: id)
    }

    public func deleteTabsBatch(ids: [String]) {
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

    public func upsertMemory(_ memory: DiaMemoryRecord) {
        store.upsertMemory(memory)
    }

    public func deleteMemory(id: String) {
        store.deleteMemory(id: id)
    }

    public func searchRelevantMemories(query: String, limit: Int = 14) -> [DiaMemoryRecord] {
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

    public func upsertChatThread(_ thread: DiaChatThreadRecord) {
        store.upsertChatThread(thread)
    }

    public func deleteChatThread(id: String) {
        store.deleteChatThread(id: id)
    }

    public func loadWorkspaceOpLog(sinceSeq: Int64 = 0, limit: Int = 100) -> [ArkoWorkspaceOpRecord] {
        store.loadWorkspaceOpLog(sinceSeq: sinceSeq, limit: limit)
    }

    public func runBrowserImport(
        candidate: DetectedBrowserCandidate,
        includeCookies: Bool = true,
        includePasswords: Bool = true,
        includeSiteStorage: Bool? = nil,
        includeExtensions: Bool = true,
        replaceStarterSpaces: Bool = true,
        onlySessionsAndPasswords: Bool = false,
        extensionManager: ArkoExtensionManager? = nil,
        isCefPartitionLoaded: (@Sendable (String) -> Bool)? = nil
    ) -> NativeBrowserImportSummary {
        ArkoNativeImporter.importFromBrowser(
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
