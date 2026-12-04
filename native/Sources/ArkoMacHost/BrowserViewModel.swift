import AppKit
import SwiftUI
import WebKit
import ArkoBrowserCore

@MainActor
final class BrowserViewModel: ObservableObject {
    let runtime = ArkoNativeRuntime()
    let store = ArkoWorkspaceStore()
    let aiService = DiaAIService()

    @Published var spaces: [ArcSpaceModel] = []
    @Published var activeSpaceId: String = "space-personal"
    @Published var activeTabId: UInt64?
    @Published var splitSecondaryTabId: UInt64?
    @Published var tabs: [ArcTabItem] = []

    @Published var isSidebarVisible: Bool = true
    @Published var isDiaSidebarVisible: Bool = true
    @Published var isCommandBarPresented: Bool = false
    @Published var isAISettingsPresented: Bool = false

    @Published var commandInput: String = ""
    @Published var aiInput: String = ""
    @Published var isAIGenerating: Bool = false
    @Published var chatMessages: [DiaChatMessage] = []
    @Published var aiSettings: DiaAISettings = DiaAISettings()
    @Published var reloadNonce: UUID = UUID()

    init() {
        let snapshot = store.loadOrDefault()
        self.spaces = snapshot.spaces
        self.activeSpaceId = snapshot.activeSpaceId
        self.aiSettings = snapshot.settings
        self.chatMessages = snapshot.chatHistory

        for space in snapshot.spaces {
            runtime.registerSpace(
                spaceId: space.id,
                profileDirectory: space.profileDirectory,
                incognito: space.incognito
            )
        }

        for rec in snapshot.tabs {
            _ = runtime.createTab(
                inSpace: rec.spaceId,
                url: rec.url,
                tier: rec.tier,
                nowEpochMs: rec.lastActiveEpochMs
            )
            if let lastCreated = runtime.allTabs().last, !rec.title.isEmpty {
                runtime.navigate(tabId: lastCreated.id, to: rec.url, title: rec.title, nowEpochMs: rec.lastActiveEpochMs)
            }
        }

        refreshTabs()
        selectInitialTabForActiveSpace()
    }

    var activeSpace: ArcSpaceModel {
        spaces.first(where: { $0.id == activeSpaceId }) ?? spaces[0]
    }

    var currentSpaceTabs: [ArcTabItem] {
        tabs.filter { $0.spaceId == activeSpaceId }
    }

    var favoriteTabs: [ArcTabItem] {
        currentSpaceTabs.filter { $0.tier == .favorites }
    }

    var pinnedTabs: [ArcTabItem] {
        currentSpaceTabs.filter { $0.tier == .pinned }
    }

    var todayTabs: [ArcTabItem] {
        currentSpaceTabs.filter { $0.tier == .today }
    }

    var activeTab: ArcTabItem? {
        guard let id = activeTabId else { return nil }
        return tabs.first(where: { $0.id == id })
    }

    var splitSecondaryTab: ArcTabItem? {
        guard let id = splitSecondaryTabId else { return nil }
        return tabs.first(where: { $0.id == id })
    }

    func switchSpace(_ spaceId: String) {
        activeSpaceId = spaceId
        splitSecondaryTabId = nil
        selectInitialTabForActiveSpace()
        persist()
    }

    func selectInitialTabForActiveSpace() {
        if let current = activeTab, current.spaceId == activeSpaceId {
            return
        }
        activeTabId = currentSpaceTabs.first?.id
        if activeTabId == nil {
            createNewTab(url: "arko://newtab", tier: .today)
        }
    }

    func createNewTab(url: String = "arko://newtab", tier: ArcTabTier = .today) {
        guard let created = runtime.createTab(inSpace: activeSpaceId, url: url, tier: tier) else { return }
        refreshTabs()
        activeTabId = created.id
        persist()
    }

    func closeTab(_ tabId: UInt64) {
        runtime.closeTab(tabId: tabId)
        if splitSecondaryTabId == tabId {
            splitSecondaryTabId = nil
        }
        refreshTabs()
        if activeTabId == tabId {
            activeTabId = currentSpaceTabs.first?.id
            if activeTabId == nil {
                createNewTab()
            }
        }
        persist()
    }

    func toggleTabPin(_ tab: ArcTabItem) {
        let nextTier: ArcTabTier = (tab.tier == .today) ? .pinned : .today
        runtime.setTabTier(tabId: tab.id, tier: nextTier)
        refreshTabs()
        persist()
    }

    func toggleSplitView() {
        if splitSecondaryTabId != nil {
            splitSecondaryTabId = nil
            return
        }
        if let candidate = currentSpaceTabs.first(where: { $0.id != activeTabId }) {
            splitSecondaryTabId = candidate.id
        } else if let created = runtime.createTab(inSpace: activeSpaceId, url: "arko://newtab", tier: .today) {
            refreshTabs()
            splitSecondaryTabId = created.id
            persist()
        }
    }

    func archiveIdleTodayTabs() {
        // Manual trigger archives Today tabs idle > 0ms except currently active tab
        for tab in todayTabs where tab.id != activeTabId && tab.id != splitSecondaryTabId {
            runtime.closeTab(tabId: tab.id)
        }
        refreshTabs()
        persist()
    }

    func submitOmnibox(_ raw: String, openInNewTab: Bool = false) {
        let decision = ArkoNativeRuntime.classifyOmnibox(raw, searchEngine: aiSettings.searchEngine)
        isCommandBarPresented = false
        commandInput = ""

        guard decision.isSafe else { return }

        if decision.intent == .diaAiPrompt {
            isDiaSidebarVisible = true
            sendDiaMessage(decision.displayQuery)
            return
        }

        if openInNewTab || activeTabId == nil {
            createNewTab(url: decision.normalizedTarget, tier: .today)
        } else if let id = activeTabId {
            runtime.navigate(tabId: id, to: decision.normalizedTarget)
            refreshTabs()
            persist()
        }
    }

    func didWebSurfaceUpdate(
        tabId: UInt64,
        url: String,
        title: String,
        selectedText: String,
        domNodes: [(id: Int32, role: String, label: String, value: String, interactive: Bool, editable: Bool)]
    ) {
        runtime.navigate(tabId: tabId, to: url, title: title)
        runtime.seedSemanticAXNodes(tabId: tabId, selectedText: selectedText, nodes: domNodes)
        refreshTabs()
        persist()
    }

    func goBackActive() {
        guard let id = activeTabId else { return }
        runtime.goBack(tabId: id)
        refreshTabs()
    }

    func goForwardActive() {
        guard let id = activeTabId else { return }
        runtime.goForward(tabId: id)
        refreshTabs()
    }

    func reloadActive() {
        reloadNonce = UUID()
    }

    func sendDiaMessage(_ promptText: String) {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAIGenerating else { return }

        aiInput = ""
        chatMessages.append(DiaChatMessage(role: "user", content: trimmed))
        isAIGenerating = true

        var contexts: [DiaTabContextPayload] = []
        if let primaryId = activeTabId, let ctx = runtime.captureDiaContext(tabId: primaryId) {
            contexts.append(ctx)
        }
        if let secondaryId = splitSecondaryTabId, let ctx2 = runtime.captureDiaContext(tabId: secondaryId) {
            contexts.append(ctx2)
        }
        let settingsSnapshot = aiSettings
        let service = aiService

        Task {
            do {
                let reply = try await service.generateReply(
                    userPrompt: trimmed,
                    contexts: contexts,
                    settings: settingsSnapshot
                )
                self.chatMessages.append(DiaChatMessage(role: "assistant", content: reply))
            } catch {
                self.chatMessages.append(
                    DiaChatMessage(role: "assistant", content: "⚠️ AI 请求失败：\(error.localizedDescription)")
                )
            }
            self.isAIGenerating = false
            self.persist()
        }
    }

    func refreshTabs() {
        tabs = runtime.allTabs()
    }

    func persist() {
        let records = runtime.allTabs().map {
            PersistedTabRecord(
                spaceId: $0.spaceId,
                tier: $0.tier,
                url: $0.url,
                title: $0.title,
                lastActiveEpochMs: $0.lastActiveEpochMs
            )
        }
        let snap = ArkoWorkspaceSnapshot(
            activeSpaceId: activeSpaceId,
            spaces: spaces,
            tabs: records,
            settings: aiSettings,
            chatHistory: Array(chatMessages.suffix(60))
        )
        try? store.save(snap)
    }
}
