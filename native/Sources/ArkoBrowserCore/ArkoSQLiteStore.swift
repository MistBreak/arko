import Foundation
import Security
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum ArkoThemePreference: String, Codable, Sendable, CaseIterable {
    case system
    case light
    case dark
}

public struct ArkoTabFolderRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var spaceId: String
    public var title: String
    public var colorHex: String
    public var isCollapsed: Bool
    public var sortOrder: Int
    public var parentId: String?
    public var zone: String // "pinned" | "unpinned"
    public var keepEmpty: Bool

    public var groupColor: ArkoTabGroupColor {
        get { ArkoTabGroupColor.from(hex: colorHex) }
        set { colorHex = newValue.hex }
    }

    public init(
        id: String = "folder-\(UUID().uuidString.lowercased())",
        spaceId: String,
        title: String,
        colorHex: String = "#6366F1",
        isCollapsed: Bool = false,
        sortOrder: Int = 0,
        parentId: String? = nil,
        zone: String = "pinned",
        keepEmpty: Bool = true
    ) {
        self.id = id
        self.spaceId = spaceId
        self.title = title
        self.colorHex = colorHex
        self.isCollapsed = isCollapsed
        self.sortOrder = sortOrder
        self.parentId = parentId
        self.zone = zone
        self.keepEmpty = keepEmpty
    }
}

public struct ArkoTabRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var spaceId: String
    public var tier: ArcTabTier
    public var folderId: String?
    public var url: String
    public var pinnedUrl: String?
    public var title: String
    public var faviconURL: String?
    public var themeHex: String?
    public var isAudioMuted: Bool
    public var lastActiveEpochMs: Int64
    public var sortOrder: Int

    public init(
        id: String = "tab-\(UUID().uuidString.lowercased())",
        spaceId: String,
        tier: ArcTabTier = .today,
        folderId: String? = nil,
        url: String = "arko://newtab",
        pinnedUrl: String? = nil,
        title: String = "New Tab",
        faviconURL: String? = nil,
        themeHex: String? = nil,
        isAudioMuted: Bool = false,
        lastActiveEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        sortOrder: Int = 0
    ) {
        self.id = id
        self.spaceId = spaceId
        self.tier = tier
        self.folderId = folderId
        self.url = ArkoNativeRuntime.normalizeInternalURL(url)
        self.pinnedUrl = pinnedUrl
        self.title = title
        self.faviconURL = faviconURL
        self.themeHex = themeHex
        self.isAudioMuted = isAudioMuted
        self.lastActiveEpochMs = lastActiveEpochMs
        self.sortOrder = sortOrder
    }
}

public struct ArkoSplitViewRecord: Codable, Sendable, Equatable {
    public var spaceId: String
    public var enabled: Bool
    public var leftTabId: String?
    public var rightTabId: String?
    public var activePane: String // "left" | "right"
    public var ratio: Double

    public init(
        spaceId: String,
        enabled: Bool = false,
        leftTabId: String? = nil,
        rightTabId: String? = nil,
        activePane: String = "left",
        ratio: Double = 0.5
    ) {
        self.spaceId = spaceId
        self.enabled = enabled
        self.leftTabId = leftTabId
        self.rightTabId = rightTabId
        self.activePane = activePane
        self.ratio = min(0.78, max(0.22, ratio))
    }
}

public struct ArkoBookmarkRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var url: String
    public var title: String
    public var faviconURL: String?
    public var createdAtMs: Int64

    public init(
        id: String = "bm-\(UUID().uuidString.lowercased())",
        url: String,
        title: String,
        faviconURL: String? = nil,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.faviconURL = faviconURL
        self.createdAtMs = createdAtMs
    }
}

public struct ArkoHistoryRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String { url }
    public var url: String
    public var title: String
    public var visitCount: Int
    public var lastVisitMs: Int64

    public init(
        url: String,
        title: String,
        visitCount: Int = 1,
        lastVisitMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.url = url
        self.title = title
        self.visitCount = visitCount
        self.lastVisitMs = lastVisitMs
    }
}

/// Event-Sourced Hybrid Logical Clock (HLC) CRDT Workspace Operation Log Entry.
public struct ArkoWorkspaceOpRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: Int64 { seq }
    public var seq: Int64
    public var hlcTimestamp: String
    public var actorId: String
    public var entityKind: String // "space" | "tab" | "folder" | "split"
    public var entityId: String
    public var opKind: String // "upsert" | "delete"
    public var payloadJSON: String
    public var createdAtMs: Int64

    public init(
        seq: Int64,
        hlcTimestamp: String,
        actorId: String,
        entityKind: String,
        entityId: String,
        opKind: String,
        payloadJSON: String,
        createdAtMs: Int64
    ) {
        self.seq = seq
        self.hlcTimestamp = hlcTimestamp
        self.actorId = actorId
        self.entityKind = entityKind
        self.entityId = entityId
        self.opKind = opKind
        self.payloadJSON = payloadJSON
        self.createdAtMs = createdAtMs
    }
}

public struct ArkoArchivedTabRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var spaceId: String
    public var url: String
    public var title: String
    public var faviconURL: String?
    public var archivedAtMs: Int64
    public var reason: String // "auto-archive" | "closed" | "cleared"

    public init(
        id: String = "arch-\(UUID().uuidString.lowercased())",
        spaceId: String,
        url: String,
        title: String,
        faviconURL: String? = nil,
        archivedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        reason: String = "closed"
    ) {
        self.id = id
        self.spaceId = spaceId
        self.url = url
        self.title = title
        self.faviconURL = faviconURL
        self.archivedAtMs = archivedAtMs
        self.reason = reason
    }
}

public struct ArkoAirTrafficRuleRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var pattern: String // e.g. "github.com/org/*" or "linear.app"
    public var targetSpaceId: String
    public var enabled: Bool
    public var createdAtMs: Int64

    public init(
        id: String = "atc-\(UUID().uuidString.lowercased())",
        pattern: String,
        targetSpaceId: String,
        enabled: Bool = true,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        self.targetSpaceId = targetSpaceId
        self.enabled = enabled
        self.createdAtMs = createdAtMs
    }

    public func matches(url: String) -> Bool {
        guard enabled, !pattern.isEmpty,
              let parsed = URL(string: url),
              let host = parsed.host?.lowercased()
        else { return false }
        let cleanPattern = pattern
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
        let fullTarget = host + parsed.path.lowercased()
        if cleanPattern.contains("*") {
            let parts = cleanPattern.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
            var searchIndex = fullTarget.startIndex
            for (idx, part) in parts.enumerated() where !part.isEmpty {
                if idx == 0 && !cleanPattern.hasPrefix("*") {
                    guard fullTarget.hasPrefix(part) || ("www." + fullTarget).hasPrefix(part) else { return false }
                    if let r = fullTarget.range(of: part) { searchIndex = r.upperBound }
                } else if let r = fullTarget.range(of: part, range: searchIndex..<fullTarget.endIndex) {
                    searchIndex = r.upperBound
                } else {
                    return false
                }
            }
            return true
        }
        if cleanPattern.contains("/") {
            return fullTarget.hasPrefix(cleanPattern) || fullTarget.contains(cleanPattern)
        }
        return host == cleanPattern || host.hasSuffix("." + cleanPattern)
    }
}

public struct ArkoSiteBoostRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var domain: String
    public var title: String
    public var cssCode: String
    public var hideSelectorsCSV: String
    public var enabled: Bool
    public var updatedAtMs: Int64

    public init(
        id: String = "boost-\(UUID().uuidString.lowercased())",
        domain: String,
        title: String = "Custom Boost",
        cssCode: String = "",
        hideSelectorsCSV: String = "",
        enabled: Bool = true,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.domain = domain.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "www.", with: "")
        self.title = title
        self.cssCode = cssCode
        self.hideSelectorsCSV = hideSelectorsCSV
        self.enabled = enabled
        self.updatedAtMs = updatedAtMs
    }

    public var compiledStylesheet: String {
        guard enabled else { return "" }
        var chunks: [String] = []
        let selectors = hideSelectorsCSV
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !selectors.isEmpty {
            chunks.append("\(selectors.joined(separator: ", ")) { display: none !important; }")
        }
        let trimmedCss = cssCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCss.isEmpty {
            chunks.append(trimmedCss)
        }
        return chunks.joined(separator: "\n")
    }

    public func matchesHost(_ host: String) -> Bool {
        let cleanHost = host.lowercased().replacingOccurrences(of: "www.", with: "")
        return !domain.isEmpty && (cleanHost == domain || cleanHost.hasSuffix("." + domain))
    }
}

public struct ArkoMemoryRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var content: String
    public var category: String
    public var enabled: Bool
    public var createdAtMs: Int64

    public init(
        id: String = "mem-\(UUID().uuidString.lowercased())",
        content: String,
        category: String = "fact",
        enabled: Bool = true,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.content = content
        self.category = category
        self.enabled = enabled
        self.createdAtMs = createdAtMs
    }
}

public enum ArkoAssistantIntentMode: String, Codable, Sendable, Equatable, CaseIterable {
    case ask
    case agent
}

public struct ArkoMentionChip: Identifiable, Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, Equatable {
        case tab
        case allTabs
        case space
        case bookmarks
        case history
        case memory
        case connectedTool
    }

    public var id: String
    public var kind: Kind
    public var tabId: String?
    public var spaceId: String?
    public var toolId: String?
    public var title: String
    public var url: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        kind: Kind,
        tabId: String? = nil,
        spaceId: String? = nil,
        toolId: String? = nil,
        title: String,
        url: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.tabId = tabId
        self.spaceId = spaceId
        self.toolId = toolId
        self.title = title
        self.url = url
    }
}

public struct ArkoReferencedTab: Identifiable, Codable, Sendable, Equatable {
    public var id: String { "\(tabId ?? "")|\(url)" }
    public var tabId: String?
    public var title: String
    public var url: String

    public init(tabId: String? = nil, title: String, url: String) {
        self.tabId = tabId
        self.title = title
        self.url = url
    }
}

public struct ArkoTraceStep: Identifiable, Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable, Equatable {
        case running
        case done
        case awaitingApproval
        case skipped
        case error
    }

    public var id: String
    public var label: String
    public var detail: String?
    public var status: Status

    public init(
        id: String = "step-\(UUID().uuidString.lowercased())",
        label: String,
        detail: String? = nil,
        status: Status = .done
    ) {
        self.id = id
        self.label = label
        self.detail = detail
        self.status = status
    }
}

public struct ArkoProposedAgentAction: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var action: String // "click" | "double_click" | "hover" | "fill" | "select" | "check" | "press_key" | "scroll" | "navigate" | "wait" | "go_back" | "open_tab" | "split_view" | "done"
    public var refId: Int?
    public var value: String?
    public var pressEnter: Bool
    public var targetTabId: String?
    public var stepIndex: Int
    public var originalGoal: String?
    public var summary: String
    public var requiresApproval: Bool
    public var resolution: String // "pending" | "approved" | "skipped" | "executed" | "failed"

    public init(
        id: String = "act-\(UUID().uuidString.lowercased())",
        action: String,
        refId: Int? = nil,
        value: String? = nil,
        pressEnter: Bool = false,
        targetTabId: String? = nil,
        stepIndex: Int = 1,
        originalGoal: String? = nil,
        summary: String,
        requiresApproval: Bool = true,
        resolution: String = "pending"
    ) {
        self.id = id
        self.action = action
        self.refId = refId
        self.value = value
        self.pressEnter = pressEnter
        self.targetTabId = targetTabId
        self.stepIndex = stepIndex
        self.originalGoal = originalGoal
        self.summary = summary
        self.requiresApproval = requiresApproval
        self.resolution = resolution
    }

    enum CodingKeys: String, CodingKey {
        case id, action, refId, value, pressEnter, targetTabId, stepIndex, originalGoal, summary, requiresApproval, resolution
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        action = try c.decode(String.self, forKey: .action)
        refId = try c.decodeIfPresent(Int.self, forKey: .refId)
        value = try c.decodeIfPresent(String.self, forKey: .value)
        pressEnter = try c.decodeIfPresent(Bool.self, forKey: .pressEnter) ?? false
        targetTabId = try c.decodeIfPresent(String.self, forKey: .targetTabId)
        stepIndex = try c.decodeIfPresent(Int.self, forKey: .stepIndex) ?? 1
        originalGoal = try c.decodeIfPresent(String.self, forKey: .originalGoal)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? action
        requiresApproval = try c.decodeIfPresent(Bool.self, forKey: .requiresApproval) ?? true
        resolution = try c.decodeIfPresent(String.self, forKey: .resolution) ?? "pending"
    }
}

public struct ArkoThreadMessageRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var role: String // "user" | "assistant"
    public var content: String
    public var quotedText: String?
    public var mentions: [ArkoMentionChip]
    public var followUps: [String]
    public var referencedUrls: [String]
    public var referencedTabs: [ArkoReferencedTab]
    public var traceSteps: [ArkoTraceStep]
    public var pendingAction: ArkoProposedAgentAction?
    public var modelLabel: String?
    public var mode: ArkoAssistantIntentMode
    public var createdAtMs: Int64

    public init(
        id: String = "msg-\(UUID().uuidString.lowercased())",
        role: String,
        content: String,
        quotedText: String? = nil,
        mentions: [ArkoMentionChip] = [],
        followUps: [String] = [],
        referencedUrls: [String] = [],
        referencedTabs: [ArkoReferencedTab] = [],
        traceSteps: [ArkoTraceStep] = [],
        pendingAction: ArkoProposedAgentAction? = nil,
        modelLabel: String? = nil,
        mode: ArkoAssistantIntentMode = .ask,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.quotedText = quotedText
        self.mentions = mentions
        self.followUps = followUps
        self.referencedUrls = referencedUrls
        self.referencedTabs = referencedTabs
        self.traceSteps = traceSteps
        self.pendingAction = pendingAction
        self.modelLabel = modelLabel
        self.mode = mode
        self.createdAtMs = createdAtMs
    }

    enum CodingKeys: String, CodingKey {
        case id, role, content, quotedText, mentions, followUps, referencedUrls
        case referencedTabs, traceSteps, pendingAction, modelLabel, mode, createdAtMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = try c.decode(String.self, forKey: .role)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        quotedText = try c.decodeIfPresent(String.self, forKey: .quotedText)
        mentions = try c.decodeIfPresent([ArkoMentionChip].self, forKey: .mentions) ?? []
        followUps = try c.decodeIfPresent([String].self, forKey: .followUps) ?? []
        referencedUrls = try c.decodeIfPresent([String].self, forKey: .referencedUrls) ?? []
        referencedTabs = try c.decodeIfPresent([ArkoReferencedTab].self, forKey: .referencedTabs) ?? []
        traceSteps = try c.decodeIfPresent([ArkoTraceStep].self, forKey: .traceSteps) ?? []
        pendingAction = try c.decodeIfPresent(ArkoProposedAgentAction.self, forKey: .pendingAction)
        modelLabel = try c.decodeIfPresent(String.self, forKey: .modelLabel)
        mode = try c.decodeIfPresent(ArkoAssistantIntentMode.self, forKey: .mode) ?? .ask
        createdAtMs = try c.decodeIfPresent(Int64.self, forKey: .createdAtMs) ?? Int64(Date().timeIntervalSince1970 * 1000)
    }
}

public struct ArkoChatThreadRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var spaceId: String?
    public var anchorTabId: String?
    public var isPinned: Bool
    public var title: String
    public var updatedAtMs: Int64
    public var messages: [ArkoThreadMessageRecord]

    public init(
        id: String = "thread-\(UUID().uuidString.lowercased())",
        spaceId: String? = nil,
        anchorTabId: String? = nil,
        isPinned: Bool = false,
        title: String = "New Chat",
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        messages: [ArkoThreadMessageRecord] = []
    ) {
        self.id = id
        self.spaceId = spaceId
        self.anchorTabId = anchorTabId
        self.isPinned = isPinned
        self.title = title
        self.updatedAtMs = updatedAtMs
        self.messages = messages
    }
}

public struct ArkoNativePreferences: Codable, Sendable, Equatable {
    public var activeSpaceId: String
    public var activeTabBySpace: [String: String]
    public var layoutMode: ArkoLayoutMode
    public var compactTopBar: Bool
    public var onboardingCompleted: Bool
    public var autoConnectTools: Bool
    public var disconnectedToolIds: [String]
    public var customSlashSkills: [ArkoCustomSlashSkill]
    public var theme: ArkoThemePreference
    public var language: String // "en" | "zh-CN"
    public var searchEngine: String
    public var sidebarWidth: Double
    public var aiSidebarWidth: Double
    public var sidebarCollapsed: Bool
    public var aiSidebarOpen: Bool
    public var aiSidebarPinned: Bool
    public var selectionToolbarEnabled: Bool
    public var externalControlEnabled: Bool
    public var includeActiveTabByDefault: Bool
    public var defaultIntentMode: ArkoAssistantIntentMode
    public var aiProvider: ArkoAIProviderKind
    public var aiBaseURL: String
    public var aiModel: String
    public var localCLIPaths: [String: String]
    public var openExternalLinksInLittleArc: Bool
    public var enablePeekOnPinnedExternalLinks: Bool
    public var autoArchiveHours: Int // 12 | 24 | 168 (7d) | 0 (never)
    public var tabSleepMinutes: Int // 15 | 30 | 60 | 0 (never)
    public var blockAdsAndTrackersByDefault: Bool
    public var adBlockDisabledDomains: [String]
    public var automaticPiPByDefault: Bool
    public var automaticPiPDisabledDomains: [String]
    public var aiHistoryForceIncludedDomains: [String]
    public var aiHistoryExcludedDomains: [String]

    public init(
        activeSpaceId: String = "space-personal",
        activeTabBySpace: [String: String] = [:],
        layoutMode: ArkoLayoutMode = .vertical,
        compactTopBar: Bool = false,
        onboardingCompleted: Bool = false,
        autoConnectTools: Bool = true,
        disconnectedToolIds: [String] = [],
        customSlashSkills: [ArkoCustomSlashSkill] = [],
        theme: ArkoThemePreference = .system,
        language: String = "zh-CN",
        searchEngine: String = "google",
        sidebarWidth: Double = 236.0,
        aiSidebarWidth: Double = 388.0,
        sidebarCollapsed: Bool = false,
        aiSidebarOpen: Bool = false,
        aiSidebarPinned: Bool = false,
        selectionToolbarEnabled: Bool = true,
        externalControlEnabled: Bool = true,
        includeActiveTabByDefault: Bool = true,
        defaultIntentMode: ArkoAssistantIntentMode = .ask,
        aiProvider: ArkoAIProviderKind = .claudeLocal,
        aiBaseURL: String = "",
        aiModel: String = "claude-default",
        localCLIPaths: [String: String] = [:],
        openExternalLinksInLittleArc: Bool = true,
        enablePeekOnPinnedExternalLinks: Bool = false,
        autoArchiveHours: Int = 12,
        tabSleepMinutes: Int = 30,
        blockAdsAndTrackersByDefault: Bool = true,
        adBlockDisabledDomains: [String] = [],
        automaticPiPByDefault: Bool = true,
        automaticPiPDisabledDomains: [String] = [],
        aiHistoryForceIncludedDomains: [String] = [],
        aiHistoryExcludedDomains: [String] = []
    ) {
        self.activeSpaceId = activeSpaceId
        self.activeTabBySpace = activeTabBySpace
        self.layoutMode = layoutMode
        self.compactTopBar = compactTopBar
        self.onboardingCompleted = onboardingCompleted
        self.autoConnectTools = autoConnectTools
        self.disconnectedToolIds = disconnectedToolIds
        self.customSlashSkills = customSlashSkills
        self.theme = theme
        self.language = language
        self.searchEngine = searchEngine
        self.sidebarWidth = min(420.0, max(176.0, sidebarWidth))
        self.aiSidebarWidth = min(560.0, max(300.0, aiSidebarWidth))
        self.sidebarCollapsed = sidebarCollapsed
        self.aiSidebarOpen = aiSidebarOpen
        self.aiSidebarPinned = aiSidebarPinned
        self.selectionToolbarEnabled = selectionToolbarEnabled
        self.externalControlEnabled = externalControlEnabled
        self.includeActiveTabByDefault = includeActiveTabByDefault
        self.defaultIntentMode = defaultIntentMode
        self.aiProvider = aiProvider
        self.aiBaseURL = ArkoAISettings.sanitizeLegacyCloudURL(aiBaseURL)
        self.aiModel = aiModel
        self.localCLIPaths = localCLIPaths
        self.openExternalLinksInLittleArc = openExternalLinksInLittleArc
        self.enablePeekOnPinnedExternalLinks = enablePeekOnPinnedExternalLinks
        self.autoArchiveHours = max(0, autoArchiveHours)
        self.tabSleepMinutes = max(0, tabSleepMinutes)
        self.blockAdsAndTrackersByDefault = blockAdsAndTrackersByDefault
        self.adBlockDisabledDomains = adBlockDisabledDomains
        self.automaticPiPByDefault = automaticPiPByDefault
        self.automaticPiPDisabledDomains = automaticPiPDisabledDomains
        self.aiHistoryForceIncludedDomains = aiHistoryForceIncludedDomains
        self.aiHistoryExcludedDomains = aiHistoryExcludedDomains
    }

    enum CodingKeys: String, CodingKey {
        case activeSpaceId, activeTabBySpace, layoutMode, compactTopBar
        case onboardingCompleted, autoConnectTools, disconnectedToolIds, customSlashSkills
        case theme, language, searchEngine
        case sidebarWidth, aiSidebarWidth, sidebarCollapsed, aiSidebarOpen, aiSidebarPinned
        case selectionToolbarEnabled, externalControlEnabled
        case includeActiveTabByDefault, defaultIntentMode
        case aiProvider, aiBaseURL, aiModel, localCLIPaths
        case openExternalLinksInLittleArc, enablePeekOnPinnedExternalLinks
        case autoArchiveHours, tabSleepMinutes
        case blockAdsAndTrackersByDefault, adBlockDisabledDomains
        case automaticPiPByDefault, automaticPiPDisabledDomains
        case aiHistoryForceIncludedDomains, aiHistoryExcludedDomains
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activeSpaceId = try c.decodeIfPresent(String.self, forKey: .activeSpaceId) ?? "space-personal"
        activeTabBySpace = try c.decodeIfPresent([String: String].self, forKey: .activeTabBySpace) ?? [:]
        layoutMode = try c.decodeIfPresent(ArkoLayoutMode.self, forKey: .layoutMode) ?? .vertical
        compactTopBar = try c.decodeIfPresent(Bool.self, forKey: .compactTopBar) ?? false
        onboardingCompleted = try c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted) ?? false
        autoConnectTools = try c.decodeIfPresent(Bool.self, forKey: .autoConnectTools) ?? true
        disconnectedToolIds = try c.decodeIfPresent([String].self, forKey: .disconnectedToolIds) ?? []
        customSlashSkills = try c.decodeIfPresent([ArkoCustomSlashSkill].self, forKey: .customSlashSkills) ?? []
        theme = try c.decodeIfPresent(ArkoThemePreference.self, forKey: .theme) ?? .system
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "zh-CN"
        searchEngine = try c.decodeIfPresent(String.self, forKey: .searchEngine) ?? "google"
        let sw = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 236.0
        let aw = try c.decodeIfPresent(Double.self, forKey: .aiSidebarWidth) ?? 388.0
        sidebarWidth = min(420.0, max(176.0, sw))
        aiSidebarWidth = min(560.0, max(300.0, aw))
        sidebarCollapsed = try c.decodeIfPresent(Bool.self, forKey: .sidebarCollapsed) ?? false
        aiSidebarOpen = try c.decodeIfPresent(Bool.self, forKey: .aiSidebarOpen) ?? false
        aiSidebarPinned = try c.decodeIfPresent(Bool.self, forKey: .aiSidebarPinned) ?? false
        selectionToolbarEnabled = try c.decodeIfPresent(Bool.self, forKey: .selectionToolbarEnabled) ?? true
        externalControlEnabled = try c.decodeIfPresent(Bool.self, forKey: .externalControlEnabled) ?? true
        includeActiveTabByDefault = try c.decodeIfPresent(Bool.self, forKey: .includeActiveTabByDefault) ?? true
        defaultIntentMode = try c.decodeIfPresent(ArkoAssistantIntentMode.self, forKey: .defaultIntentMode) ?? .ask
        let decodedProvider = try c.decodeIfPresent(ArkoAIProviderKind.self, forKey: .aiProvider) ?? .claudeLocal
        aiProvider = decodedProvider
        aiBaseURL = ArkoAISettings.sanitizeLegacyCloudURL(try c.decodeIfPresent(String.self, forKey: .aiBaseURL) ?? "")
        aiModel = try c.decodeIfPresent(String.self, forKey: .aiModel) ?? decodedProvider.defaultModelId
        localCLIPaths = try c.decodeIfPresent([String: String].self, forKey: .localCLIPaths) ?? [:]
        openExternalLinksInLittleArc = try c.decodeIfPresent(Bool.self, forKey: .openExternalLinksInLittleArc) ?? true
        enablePeekOnPinnedExternalLinks = try c.decodeIfPresent(Bool.self, forKey: .enablePeekOnPinnedExternalLinks) ?? false
        autoArchiveHours = max(0, try c.decodeIfPresent(Int.self, forKey: .autoArchiveHours) ?? 12)
        tabSleepMinutes = max(0, try c.decodeIfPresent(Int.self, forKey: .tabSleepMinutes) ?? 30)
        blockAdsAndTrackersByDefault = try c.decodeIfPresent(Bool.self, forKey: .blockAdsAndTrackersByDefault) ?? true
        adBlockDisabledDomains = try c.decodeIfPresent([String].self, forKey: .adBlockDisabledDomains) ?? []
        automaticPiPByDefault = try c.decodeIfPresent(Bool.self, forKey: .automaticPiPByDefault) ?? true
        automaticPiPDisabledDomains = try c.decodeIfPresent([String].self, forKey: .automaticPiPDisabledDomains) ?? []
        aiHistoryForceIncludedDomains = try c.decodeIfPresent([String].self, forKey: .aiHistoryForceIncludedDomains) ?? []
        aiHistoryExcludedDomains = try c.decodeIfPresent([String].self, forKey: .aiHistoryExcludedDomains) ?? []
    }
}

/// Native macOS Keychain wrapper with automatic in-memory / file-safe fallback for headless tests.
public enum ArkoKeychainVault {
    private static let serviceName = "com.mistbreak.arko.ai-keys"

    public static func saveAPIKey(_ apiKey: String, for provider: ArkoAIProviderKind, allowKeychain: Bool = true) {
        guard allowKeychain else { return }
        let account = provider.rawValue
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        _ = SecItemAdd(addQuery as CFDictionary, nil)
    }

    public static func loadAPIKey(for provider: ArkoAIProviderKind, allowKeychain: Bool = true) -> String {
        guard allowKeychain else { return "" }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: provider.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8)
        else {
            return ""
        }
        return str
    }
}

/// High-throughput single-process SQLite3 WAL persistence engine for Arko Native.
/// Replaces legacy multi-file Node JSON serialization with sub-millisecond indexed queries.
public final class ArkoSQLiteStore: @unchecked Sendable {
    public let databaseURL: URL
    private let lock = NSLock()
    private var db: OpaquePointer?
    private let useSystemKeychain: Bool
    private var inMemoryKeys: [ArkoAIProviderKind: String] = [:]
    private let localActorId: String = String(UUID().uuidString.prefix(8)).lowercased()
    private var lastHlcPhysicalMs: Int64 = 0
    private var lastHlcLogicalCounter: UInt32 = 0
    private var opLogInsertCountSinceCompact: Int = 0
    private var archivedInsertCountSincePrune: Int = 0
    private var statementCache: [String: OpaquePointer] = [:]

    public init(databaseURL: URL? = nil, legacyStoreDirectory: URL? = nil, useSystemKeychain: Bool = true) throws {
        self.useSystemKeychain = useSystemKeychain
        let fm = FileManager.default
        if let explicit = databaseURL {
            self.databaseURL = explicit
        } else {
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.databaseURL = appSupport
                .appendingPathComponent("Arko", isDirectory: true)
                .appendingPathComponent("arko-native.sqlite3")
        }

        let parentDir = self.databaseURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        // `self.lock` strictly serializes every operation on `db`, so `SQLITE_OPEN_NOMUTEX`
        // eliminates ~30-60 redundant internal pthread_mutex lock/unlock calls per SQLite query.
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX
        if sqlite3_open_v2(self.databaseURL.path, &handle, flags, nil) != SQLITE_OK {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
            if let handle { sqlite3_close(handle) }
            throw NSError(domain: "ArkoSQLiteStore", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        if let handle {
            sqlite3_busy_timeout(handle, 5000)
        }
        self.db = handle

        try bootstrapSchemaAndPragmas()
        seedOrMigrateInitialDataIfNeeded(explicitLegacyDirectory: legacyStoreDirectory)
        backfillProfilesFromSpacesIfNeeded()
        let initialSpaces = loadSpaces()
        if databaseURL == nil,
           initialSpaces.contains(where: { $0.id.hasPrefix("arc-") && $0.profileId.hasPrefix("profile-persist-") }),
           let arcCandidate = ArkoNativeImporter.detectInstalledBrowsers().first(where: { $0.kind == .arc }) {
            _ = ArkoNativeImporter.importFromBrowser(
                arcCandidate,
                into: self,
                includeSafeStorageCookies: false,
                replaceStarterSpaces: true
            )
        } else if initialSpaces.contains(where: { $0.id.hasPrefix("arc-") }) {
            pruneUntouchedStarterSpacesAndOrphanProfiles()
        }
    }

    deinit {
        lock.lock()
        for (_, stmt) in statementCache {
            sqlite3_finalize(stmt)
        }
        statementCache.removeAll()
        if let db {
            sqlite3_close_v2(db)
        }
        lock.unlock()
    }

    private func cachedStatementUnlocked(_ sql: String) -> OpaquePointer? {
        guard let db else { return nil }
        if let existing = statementCache[sql] {
            sqlite3_reset(existing)
            sqlite3_clear_bindings(existing)
            return existing
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let compiled = stmt else {
            sqlite3_finalize(stmt)
            return nil
        }
        if statementCache.count >= 64 {
            for (_, old) in statementCache {
                sqlite3_finalize(old)
            }
            statementCache.removeAll(keepingCapacity: true)
        }
        statementCache[sql] = compiled
        return compiled
    }

    private func resetStatementUnlocked(_ stmt: OpaquePointer?) {
        guard let stmt else { return }
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
    }

    @inline(__always)
    private func withTransactionUnlocked(_ body: () -> Void) {
        guard let db else { return }
        let startTx = sqlite3_get_autocommit(db) != 0
        if startTx {
            _ = sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil)
        }
        body()
        if startTx {
            _ = sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        }
    }

    private func bootstrapSchemaAndPragmas() throws {
        let ddl = """
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        PRAGMA temp_store = MEMORY;
        PRAGMA foreign_keys = ON;
        PRAGMA cache_size = -16384;
        PRAGMA mmap_size = 67108864;
        PRAGMA journal_size_limit = 33554432;

        CREATE TABLE IF NOT EXISTS kv_meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS workspace_oplog (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            hlc_ts TEXT NOT NULL,
            actor_id TEXT NOT NULL,
            entity_kind TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            op_kind TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            created_ms INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_oplog_entity ON workspace_oplog(entity_kind, entity_id, seq);

        CREATE TABLE IF NOT EXISTS profiles (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            icon_emoji TEXT NOT NULL,
            partition_key TEXT NOT NULL,
            incognito INTEGER NOT NULL DEFAULT 0,
            sort_order INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS spaces (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            icon_emoji TEXT NOT NULL,
            theme_hex TEXT NOT NULL,
            profile_id TEXT NOT NULL DEFAULT 'profile-personal',
            profile_dir TEXT NOT NULL,
            profile_uuid TEXT NOT NULL,
            incognito INTEGER NOT NULL DEFAULT 0,
            preferred_engine TEXT NOT NULL DEFAULT 'auto',
            sort_order INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS tab_folders (
            id TEXT PRIMARY KEY,
            space_id TEXT NOT NULL,
            title TEXT NOT NULL,
            color_hex TEXT NOT NULL,
            is_collapsed INTEGER NOT NULL DEFAULT 0,
            sort_order INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS tabs (
            id TEXT PRIMARY KEY,
            space_id TEXT NOT NULL,
            tier TEXT NOT NULL,
            folder_id TEXT,
            url TEXT NOT NULL,
            pinned_url TEXT,
            title TEXT NOT NULL,
            favicon_url TEXT,
            theme_hex TEXT,
            is_audio_muted INTEGER NOT NULL DEFAULT 0,
            last_active_ms INTEGER NOT NULL DEFAULT 0,
            sort_order INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_tabs_space_tier ON tabs(space_id, tier, sort_order);
        CREATE INDEX IF NOT EXISTS idx_tabs_sort_active ON tabs(sort_order ASC, last_active_ms ASC);
        CREATE INDEX IF NOT EXISTS idx_tabs_folder ON tabs(folder_id) WHERE folder_id IS NOT NULL;
        CREATE INDEX IF NOT EXISTS idx_tab_folders_space_sort ON tab_folders(space_id, sort_order ASC);

        CREATE TABLE IF NOT EXISTS split_views (
            space_id TEXT PRIMARY KEY,
            enabled INTEGER NOT NULL DEFAULT 0,
            left_tab_id TEXT,
            right_tab_id TEXT,
            active_pane TEXT NOT NULL DEFAULT 'left',
            ratio REAL NOT NULL DEFAULT 0.5
        );

        CREATE TABLE IF NOT EXISTS bookmarks (
            id TEXT PRIMARY KEY,
            url TEXT NOT NULL UNIQUE,
            title TEXT NOT NULL,
            favicon_url TEXT,
            created_at_ms INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_bookmarks_created ON bookmarks(created_at_ms DESC);

        CREATE TABLE IF NOT EXISTS history (
            url TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            visit_count INTEGER NOT NULL DEFAULT 1,
            last_visit_ms INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_history_last_visit ON history(last_visit_ms DESC);
        CREATE INDEX IF NOT EXISTS idx_history_visits_ts ON history(visit_count DESC, last_visit_ms DESC);

        CREATE VIRTUAL TABLE IF NOT EXISTS history_fts USING fts5(
            url,
            title,
            tokenize = 'unicode61'
        );

        CREATE TABLE IF NOT EXISTS memories (
            id TEXT PRIMARY KEY,
            content TEXT NOT NULL,
            category TEXT NOT NULL,
            enabled INTEGER NOT NULL DEFAULT 1,
            created_at_ms INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_memories_enabled_cat_ts ON memories(enabled, category, created_at_ms DESC);

        CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
            id UNINDEXED,
            content,
            category,
            tokenize = 'unicode61'
        );

        CREATE TABLE IF NOT EXISTS archived_tabs (
            id TEXT PRIMARY KEY,
            space_id TEXT NOT NULL,
            url TEXT NOT NULL,
            title TEXT NOT NULL,
            favicon_url TEXT,
            archived_at_ms INTEGER NOT NULL,
            reason TEXT NOT NULL DEFAULT 'closed'
        );
        CREATE INDEX IF NOT EXISTS idx_archived_tabs_ts ON archived_tabs(archived_at_ms DESC);

        CREATE TABLE IF NOT EXISTS air_traffic_rules (
            id TEXT PRIMARY KEY,
            pattern TEXT NOT NULL,
            target_space_id TEXT NOT NULL,
            enabled INTEGER NOT NULL DEFAULT 1,
            created_at_ms INTEGER NOT NULL
        );

        CREATE TABLE IF NOT EXISTS site_boosts (
            id TEXT PRIMARY KEY,
            domain TEXT NOT NULL UNIQUE,
            title TEXT NOT NULL,
            css_code TEXT NOT NULL DEFAULT '',
            hide_selectors_csv TEXT NOT NULL DEFAULT '',
            enabled INTEGER NOT NULL DEFAULT 1,
            updated_at_ms INTEGER NOT NULL
        );

        CREATE TABLE IF NOT EXISTS chat_threads (
            id TEXT PRIMARY KEY,
            space_id TEXT,
            anchor_tab_id TEXT,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            title TEXT NOT NULL,
            updated_at_ms INTEGER NOT NULL,
            messages_json TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_threads_updated ON chat_threads(updated_at_ms DESC);
        """
        try execRaw(ddl)
        ensureColumnExists(table: "spaces", column: "profile_id", definition: "TEXT NOT NULL DEFAULT 'profile-personal'")
        ensureColumnExists(table: "spaces", column: "preferred_engine", definition: "TEXT NOT NULL DEFAULT 'auto'")
        ensureColumnExists(table: "chat_threads", column: "space_id", definition: "TEXT")
        ensureColumnExists(table: "chat_threads", column: "anchor_tab_id", definition: "TEXT")
        ensureColumnExists(table: "chat_threads", column: "is_pinned", definition: "INTEGER NOT NULL DEFAULT 0")
        ensureColumnExists(table: "tab_folders", column: "parent_id", definition: "TEXT")
        ensureColumnExists(table: "tab_folders", column: "zone", definition: "TEXT NOT NULL DEFAULT 'pinned'")
        ensureColumnExists(table: "tab_folders", column: "keep_empty", definition: "INTEGER NOT NULL DEFAULT 1")
        rebuildHistoryFTSIfNeeded()
        rebuildMemoriesFTSIfNeeded()
        alignFTSRowIdsOnceIfNeeded()
    }

    private func alignFTSRowIdsOnceIfNeeded() {
        guard getMeta("fts_rowid_aligned_v2") != "1" else { return }
        lock.lock()
        if let db {
            _ = sqlite3_exec(
                db,
                """
                BEGIN IMMEDIATE TRANSACTION;
                DELETE FROM history_fts;
                INSERT INTO history_fts(rowid, url, title) SELECT rowid, url, title FROM history;
                DELETE FROM memories_fts;
                INSERT INTO memories_fts(rowid, id, content, category) SELECT rowid, id, content, category FROM memories WHERE enabled = 1;
                COMMIT;
                """,
                nil,
                nil,
                nil
            )
        }
        lock.unlock()
        setMeta("fts_rowid_aligned_v2", value: "1")
    }

    private func rebuildMemoriesFTSIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var memCount = 0
        var ftsCount = 0
        var s1: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM memories WHERE enabled = 1;", -1, &s1, nil) == SQLITE_OK,
           sqlite3_step(s1) == SQLITE_ROW {
            memCount = Int(sqlite3_column_int(s1, 0))
        }
        sqlite3_finalize(s1)
        guard memCount > 0 else { return }

        var s2: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM memories_fts;", -1, &s2, nil) == SQLITE_OK,
           sqlite3_step(s2) == SQLITE_ROW {
            ftsCount = Int(sqlite3_column_int(s2, 0))
        }
        sqlite3_finalize(s2)

        if ftsCount == 0 {
            _ = sqlite3_exec(
                db,
                "INSERT INTO memories_fts(rowid, id, content, category) SELECT rowid, id, content, category FROM memories WHERE enabled = 1;",
                nil,
                nil,
                nil
            )
        }
    }

    private func backfillProfilesFromSpacesIfNeeded() {
        let spaces = loadSpaces()
        var existingProfiles = loadProfiles()
        if existingProfiles.isEmpty && spaces.isEmpty {
            for (idx, p) in ArcProfileModel.defaultProfiles().enumerated() {
                upsertProfile(p, sortOrder: idx)
                existingProfiles.append(p)
            }
        }
        var knownIds = Set(existingProfiles.map(\.id))
        var nextOrder = existingProfiles.count
        for sp in spaces where !knownIds.contains(sp.profileId) {
            let cleanName = sp.incognito ? "\(sp.name) (Incognito)" : sp.name
            let cleanEmoji = (sp.iconEmoji.isEmpty || sp.iconEmoji == "🌈") ? "💼" : sp.iconEmoji
            let derived = ArcProfileModel(
                id: sp.profileId,
                name: cleanName,
                iconEmoji: cleanEmoji,
                partitionKey: sp.profileDirectory,
                incognito: sp.incognito
            )
            upsertProfile(derived, sortOrder: nextOrder)
            knownIds.insert(derived.id)
            nextOrder += 1
        }
    }

    public static let builtinStarterSpaceIds: Set<String> = [
        "space-personal",
        "space-work",
        "space-research"
    ]

    public static func isBuiltinStarterDemoURL(_ rawURL: String) -> Bool {
        let lower = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if lower.isEmpty || lower.hasPrefix("arko://") || lower.hasPrefix("dia://") || lower == "about:blank" {
            return true
        }
        return lower == "https://github.com/mistbreak/arko"
            || lower.hasPrefix("https://chromiumdash.appspot.com/releases")
            || lower == "https://news.ycombinator.com"
    }

    /// Removes untouched built-in starter demo spaces (`Personal`, `Work`, `Research`) once real imported spaces exist,
    /// re-indexes space & profile sort orders, and removes unused orphaned profiles so space/profile counts stay 1:1.
    @discardableResult
    public func pruneUntouchedStarterSpacesAndOrphanProfiles(prioritizeSpaceIds: [String] = []) -> Int {
        let allSpaces = loadSpaces()
        let nonStarterSpaces = allSpaces.filter { !Self.builtinStarterSpaceIds.contains($0.id) }
        guard !nonStarterSpaces.isEmpty else { return 0 }

        let allFolders = loadTabFolders()
        let allTabs = loadTabs()
        var removedSpaces = 0

        for sp in allSpaces where Self.builtinStarterSpaceIds.contains(sp.id) {
            let spFolders = allFolders.filter { $0.spaceId == sp.id }
            guard spFolders.isEmpty else { continue }
            let persistentTabs = allTabs.filter { $0.spaceId == sp.id && ($0.tier == .favorites || $0.tier == .pinned) }
            let hasCustomPinnedOrFav = persistentTabs.contains { tab in
                let target = tab.pinnedUrl ?? tab.url
                return !Self.isBuiltinStarterDemoURL(target)
            }
            if !hasCustomPinnedOrFav {
                deleteSpace(id: sp.id)
                removedSpaces += 1
            }
        }

        var remainingSpaces = loadSpaces()
        if !prioritizeSpaceIds.isEmpty {
            let priorityMap = Dictionary(uniqueKeysWithValues: prioritizeSpaceIds.enumerated().map { ($1, $0) })
            let prioritized = remainingSpaces
                .filter { priorityMap[$0.id] != nil }
                .sorted { (priorityMap[$0.id] ?? .max) < (priorityMap[$1.id] ?? .max) }
            let others = remainingSpaces.filter { priorityMap[$0.id] == nil }
            remainingSpaces = prioritized + others
        }
        for (idx, sp) in remainingSpaces.enumerated() {
            upsertSpace(sp, sortOrder: idx)
        }

        if let firstSpace = remainingSpaces.first {
            var prefs = loadPreferences()
            let validIds = Set(remainingSpaces.map(\.id))
            if !validIds.contains(prefs.activeSpaceId) {
                prefs.activeSpaceId = firstSpace.id
            }
            prefs.activeTabBySpace = prefs.activeTabBySpace.filter { validIds.contains($0.key) }
            savePreferences(prefs)
        }

        pruneOrphanProfiles(referencingSpaces: remainingSpaces)
        return removedSpaces
    }

    public func pruneOrphanProfiles(referencingSpaces: [ArcSpaceModel]? = nil) {
        let spaces = referencingSpaces ?? loadSpaces()
        guard !spaces.isEmpty else { return }
        let usedProfileIds = Set(spaces.map(\.profileId))
        let existingProfiles = loadProfiles()
        var keptProfiles: [ArcProfileModel] = []
        for prof in existingProfiles {
            if usedProfileIds.contains(prof.id) {
                keptProfiles.append(prof)
            } else {
                deleteProfile(id: prof.id, force: true)
            }
        }
        for (idx, prof) in keptProfiles.enumerated() {
            upsertProfile(prof, sortOrder: idx)
        }
    }

    private func rebuildHistoryFTSIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var histCount = 0
        var ftsCount = 0
        var s1: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM history;", -1, &s1, nil) == SQLITE_OK,
           sqlite3_step(s1) == SQLITE_ROW {
            histCount = Int(sqlite3_column_int(s1, 0))
        }
        sqlite3_finalize(s1)
        guard histCount > 0 else { return }

        var s2: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM history_fts;", -1, &s2, nil) == SQLITE_OK,
           sqlite3_step(s2) == SQLITE_ROW {
            ftsCount = Int(sqlite3_column_int(s2, 0))
        }
        sqlite3_finalize(s2)

        if ftsCount == 0 {
            _ = sqlite3_exec(db, "INSERT INTO history_fts(url, title) SELECT url, title FROM history;", nil, nil, nil)
        }
    }

    private func ensureColumnExists(table: String, column: String, definition: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        var exists = false
        if sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if colString(stmt, 1) == column {
                    exists = true
                    break
                }
            }
        }
        sqlite3_finalize(stmt)
        if !exists {
            _ = sqlite3_exec(db, "ALTER TABLE \(table) ADD COLUMN \(column) \(definition);", nil, nil, nil)
        }
    }

    private func execRaw(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQL execution failed"
            if let errMsg { sqlite3_free(errMsg) }
            throw NSError(domain: "ArkoSQLiteStore", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    // MARK: - Seamless Legacy JSON Migration + Default Workspace Seeding

    private func seedOrMigrateInitialDataIfNeeded(explicitLegacyDirectory: URL?) {
        if !loadSpaces().isEmpty {
            return
        }

        let fm = FileManager.default
        var candidateDirs: [URL] = []
        if let explicitLegacyDirectory {
            candidateDirs.append(explicitLegacyDirectory)
        } else if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            candidateDirs.append(appSupport.appendingPathComponent("Arko/arko-browser-store", isDirectory: true))
            candidateDirs.append(appSupport.appendingPathComponent("arko/arko-browser-store", isDirectory: true))
            candidateDirs.append(appSupport.appendingPathComponent("Dia Browser/dia-browser-store", isDirectory: true))
        }

        for dir in candidateDirs where fm.fileExists(atPath: dir.path) {
            if migrateFromLegacyBrowserStore(at: dir) {
                return
            }
        }

        // Seed clean default Arc Profiles, Spaces & starter tabs
        for (idx, prof) in ArcProfileModel.defaultProfiles().enumerated() {
            upsertProfile(prof, sortOrder: idx)
        }
        let def = ArkoWorkspaceSnapshot.defaultWorkspace()
        for (idx, sp) in def.spaces.enumerated() {
            upsertSpace(sp, sortOrder: idx)
        }
        var prefs = ArkoNativePreferences(activeSpaceId: def.activeSpaceId)
        for (idx, t) in def.tabs.enumerated() {
            let rec = ArkoTabRecord(
                spaceId: t.spaceId,
                tier: t.tier,
                url: t.url,
                pinnedUrl: t.tier != .today ? t.url : nil,
                title: t.title,
                lastActiveEpochMs: t.lastActiveEpochMs,
                sortOrder: idx
            )
            upsertTab(rec)
            if prefs.activeTabBySpace[t.spaceId] == nil {
                prefs.activeTabBySpace[t.spaceId] = rec.id
            }
        }
        savePreferences(prefs)
    }

    @discardableResult
    public func migrateFromLegacyBrowserStore(at dir: URL) -> Bool {
        let fm = FileManager.default
        let profilesURL = dir.appendingPathComponent("profiles.json")
        let sessionsURL = dir.appendingPathComponent("sessions.json")
        guard fm.fileExists(atPath: profilesURL.path) || fm.fileExists(atPath: sessionsURL.path) else {
            return false
        }

        var migratedSpaces: [ArcSpaceModel] = []
        if let data = try? Data(contentsOf: profilesURL),
           let rawProfiles = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for (idx, item) in rawProfiles.enumerated() {
                guard let id = item["id"] as? String, !id.isEmpty else { continue }
                let name = (item["name"] as? String) ?? id.capitalized
                let icon = (item["icon"] as? String) ?? "🌐"
                let accent = (item["accentColor"] as? String) ?? "#6366F1"
                let partition = (item["partition"] as? String) ?? "persist:profile-\(id)"
                let space = ArcSpaceModel(
                    id: id,
                    name: name,
                    iconEmoji: icon,
                    themeHex: accent,
                    profileDirectory: partition
                )
                upsertSpace(space, sortOrder: idx)
                migratedSpaces.append(space)
            }
        }

        if migratedSpaces.isEmpty {
            let fallback = ArcSpaceModel(
                id: "work",
                name: "Work",
                iconEmoji: "⚡️",
                themeHex: "#6366F1",
                profileDirectory: "persist:profile-work"
            )
            upsertSpace(fallback, sortOrder: 0)
            migratedSpaces.append(fallback)
        }

        var prefs = ArkoNativePreferences(activeSpaceId: migratedSpaces[0].id)

        if let sData = try? Data(contentsOf: sessionsURL),
           let sObj = try? JSONSerialization.jsonObject(with: sData) as? [String: Any] {
            if let activePid = sObj["activeProfileId"] as? String,
               migratedSpaces.contains(where: { $0.id == activePid }) {
                prefs.activeSpaceId = activePid
            }
            if let activeByP = sObj["activeTabByProfile"] as? [String: String] {
                prefs.activeTabBySpace = activeByP
            }
            if let rawGroups = sObj["tabGroups"] as? [[String: Any]] {
                for (idx, g) in rawGroups.enumerated() {
                    guard let gid = g["id"] as? String,
                          let pid = g["profileId"] as? String,
                          let title = g["title"] as? String
                    else { continue }
                    let folder = ArkoTabFolderRecord(
                        id: gid,
                        spaceId: pid,
                        title: title,
                        colorHex: "#6366F1",
                        isCollapsed: (g["collapsed"] as? Bool) ?? false,
                        sortOrder: idx
                    )
                    upsertTabFolder(folder)
                }
            }
            if let rawTabs = sObj["tabs"] as? [[String: Any]] {
                for (idx, t) in rawTabs.enumerated() {
                    guard let tid = t["id"] as? String,
                          let pid = t["profileId"] as? String,
                          let url = t["url"] as? String
                    else { continue }
                    let isFav = (t["isFavorite"] as? Bool) ?? false
                    let isPin = (t["isPinned"] as? Bool) ?? false
                    let tier: ArcTabTier = isFav ? .favorites : (isPin ? .pinned : .today)
                    let rec = ArkoTabRecord(
                        id: tid,
                        spaceId: pid,
                        tier: tier,
                        folderId: t["groupId"] as? String,
                        url: url,
                        pinnedUrl: (t["pinnedUrl"] as? String) ?? (tier != .today ? url : nil),
                        title: (t["title"] as? String) ?? url,
                        faviconURL: t["favicon"] as? String,
                        sortOrder: idx
                    )
                    upsertTab(rec)
                }
            }
        }

        // Migrate Bookmarks
        let bmURL = dir.appendingPathComponent("bookmarks.json")
        if let bmData = try? Data(contentsOf: bmURL),
           let rawBms = try? JSONSerialization.jsonObject(with: bmData) as? [[String: Any]] {
            for item in rawBms {
                guard let url = item["url"] as? String, !url.isEmpty else { continue }
                let title = (item["title"] as? String) ?? url
                let createdAt = (item["createdAt"] as? Int64) ?? Int64(Date().timeIntervalSince1970 * 1000)
                upsertBookmark(ArkoBookmarkRecord(url: url, title: title, faviconURL: item["favicon"] as? String, createdAtMs: createdAt))
            }
        }

        // Migrate History
        let histURL = dir.appendingPathComponent("history.json")
        if let hData = try? Data(contentsOf: histURL),
           let rawHist = try? JSONSerialization.jsonObject(with: hData) as? [[String: Any]] {
            for item in rawHist.prefix(1500) {
                guard let url = item["url"] as? String, !url.isEmpty else { continue }
                let title = (item["title"] as? String) ?? url
                let count = (item["visitCount"] as? Int) ?? 1
                let ts = (item["lastVisit"] as? Int64) ?? Int64(Date().timeIntervalSince1970 * 1000)
                recordHistoryVisit(url: url, title: title, explicitVisitCount: count, timestampMs: ts)
            }
        }

        // Migrate Personal Memories
        let memURL = dir.appendingPathComponent("memories.json")
        if let mData = try? Data(contentsOf: memURL),
           let rawMems = try? JSONSerialization.jsonObject(with: mData) as? [[String: Any]] {
            for item in rawMems {
                guard let content = item["content"] as? String, !content.isEmpty else { continue }
                let rec = ArkoMemoryRecord(
                    id: (item["id"] as? String) ?? "mem-\(UUID().uuidString.lowercased())",
                    content: content,
                    category: (item["category"] as? String) ?? "fact",
                    enabled: (item["enabled"] as? Bool) ?? true
                )
                upsertMemory(rec)
            }
        }

        // Migrate Settings
        let setURL = dir.appendingPathComponent("settings.json")
        if let setData = try? Data(contentsOf: setURL),
           let setObj = try? JSONSerialization.jsonObject(with: setData) as? [String: Any] {
            if let lang = setObj["language"] as? String {
                prefs.language = lang
            }
            if let themeStr = setObj["theme"] as? String,
               let parsedTheme = ArkoThemePreference(rawValue: themeStr) {
                prefs.theme = parsedTheme
            }
            if let se = setObj["searchEngine"] as? String {
                prefs.searchEngine = se
            }
            if let sw = setObj["sidebarWidth"] as? Double {
                prefs.sidebarWidth = sw
            }
            if let sc = setObj["sidebarCollapsed"] as? Bool {
                prefs.sidebarCollapsed = sc
            }
            if let lm = setObj["layoutMode"] as? String,
               let parsedMode = ArkoLayoutMode(rawValue: lm) {
                prefs.layoutMode = parsedMode
            }
            if let compact = setObj["compactTopBar"] as? Bool {
                prefs.compactTopBar = compact
            }
            if let ob = setObj["onboardingCompleted"] as? Bool {
                prefs.onboardingCompleted = ob
            } else {
                prefs.onboardingCompleted = true
            }
        }

        // Purge any legacy 711token / Arko Cloud account.json file left over by old Electron builds
        let legacyCloudAccountURL = dir.appendingPathComponent("account.json")
        if fm.fileExists(atPath: legacyCloudAccountURL.path) {
            try? fm.removeItem(at: legacyCloudAccountURL)
        }

        savePreferences(prefs)
        return true
    }

    // MARK: - API Key Management

    public func setAPIKey(_ key: String, for provider: ArkoAIProviderKind) {
        lock.lock()
        inMemoryKeys[provider] = key
        lock.unlock()
        ArkoKeychainVault.saveAPIKey(key, for: provider, allowKeychain: useSystemKeychain)
    }

    public func apiKey(for provider: ArkoAIProviderKind) -> String {
        lock.lock()
        let cached = inMemoryKeys[provider]
        lock.unlock()
        if let cached { return cached }
        let loaded = ArkoKeychainVault.loadAPIKey(for: provider, allowKeychain: useSystemKeychain)
        lock.lock()
        inMemoryKeys[provider] = loaded
        lock.unlock()
        return loaded
    }

    // MARK: - Preferences

    public func loadPreferences() -> ArkoNativePreferences {
        let decodedOpt: ArkoNativePreferences? = {
            lock.lock()
            defer { lock.unlock() }
            guard let stmt = cachedStatementUnlocked("SELECT value FROM kv_meta WHERE key = ? LIMIT 1;") else {
                return nil
            }
            defer { resetStatementUnlocked(stmt) }
            sqlite3_bind_text(stmt, 1, "preferences", 11, nil)
            guard sqlite3_step(stmt) == SQLITE_ROW,
                  let ptr = sqlite3_column_blob(stmt, 0)
            else { return nil }
            let len = Int(sqlite3_column_bytes(stmt, 0))
            guard len > 0 else { return nil }
            let view = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: ptr), count: len, deallocator: .none)
            return try? JSONDecoder().decode(ArkoNativePreferences.self, from: view)
        }()
        guard var decoded = decodedOpt else {
            return ArkoNativePreferences()
        }
        // Seamless auto-upgrade: if user still had the unconfigured old OpenAI placeholder (no API key),
        // switch directly to local subscription apps so local Claude / Codex / Grok works out of the box.
        if decoded.aiProvider == .openaiCompatible,
           (decoded.aiBaseURL.isEmpty || decoded.aiBaseURL == "https://api.openai.com/v1"),
           decoded.aiModel == "gpt-4.1",
           apiKey(for: .openaiCompatible).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let preferredLocal = ArkoAIService.preferredInstalledLocalProvider(customPaths: decoded.localCLIPaths)
            decoded.aiProvider = preferredLocal
            decoded.aiModel = preferredLocal.defaultModelId
            decoded.aiBaseURL = ""
            savePreferences(decoded)
        }
        return decoded
    }

    public func savePreferences(_ prefs: ArkoNativePreferences) {
        guard let data = try? JSONEncoder().encode(prefs) else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let stmt = cachedStatementUnlocked(
            "INSERT INTO kv_meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;"
        ) else { return }
        defer { resetStatementUnlocked(stmt) }
        sqlite3_bind_text(stmt, 1, "preferences", 11, nil)
        data.withUnsafeBytes { raw in
            let ptr = raw.baseAddress?.assumingMemoryBound(to: CChar.self)
            sqlite3_bind_text(stmt, 2, ptr, Int32(raw.count), nil)
            _ = sqlite3_step(stmt)
        }
    }

    private func getMeta(_ key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let stmt = cachedStatementUnlocked("SELECT value FROM kv_meta WHERE key = ? LIMIT 1;") else {
            return nil
        }
        defer { resetStatementUnlocked(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        if sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) {
            return String(cString: cStr)
        }
        return nil
    }

    private func setMeta(_ key: String, value: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let stmt = cachedStatementUnlocked(
            "INSERT INTO kv_meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;"
        ) else { return }
        defer { resetStatementUnlocked(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 2, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        _ = sqlite3_step(stmt)
    }

    // MARK: - Profiles & Spaces

    public func loadProfiles() -> [ArcProfileModel] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT id, name, icon_emoji, partition_key, incognito FROM profiles ORDER BY sort_order ASC;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return [] }
        var out: [ArcProfileModel] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(
                ArcProfileModel(
                    id: colString(stmt, 0),
                    name: colString(stmt, 1),
                    iconEmoji: colString(stmt, 2),
                    partitionKey: colString(stmt, 3),
                    incognito: sqlite3_column_int(stmt, 4) != 0
                )
            )
        }
        return out
    }

    public func upsertProfile(_ profile: ArcProfileModel, sortOrder: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        INSERT INTO profiles(id, name, icon_emoji, partition_key, incognito, sort_order)
        VALUES(?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            icon_emoji = excluded.icon_emoji,
            partition_key = excluded.partition_key,
            incognito = excluded.incognito,
            sort_order = excluded.sort_order;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, profile.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 2, profile.name, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 3, profile.iconEmoji, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 4, profile.partitionKey, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_int(stmt, 5, profile.incognito ? 1 : 0)
        sqlite3_bind_int(stmt, 6, Int32(sortOrder))
        _ = sqlite3_step(stmt)
    }

    public func deleteProfile(id: String, force: Bool = false) {
        if !force && id == "profile-personal" { return }
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM profiles WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            _ = sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }

    public func loadSpaces() -> [ArcSpaceModel] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT id, name, icon_emoji, theme_hex, profile_id, profile_dir, profile_uuid, incognito, preferred_engine FROM spaces ORDER BY sort_order ASC;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return [] }

        var out: [ArcSpaceModel] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = colString(stmt, 0)
            let name = colString(stmt, 1)
            let icon = colString(stmt, 2)
            let hex = colString(stmt, 3)
            let profId = colString(stmt, 4)
            let profDir = colString(stmt, 5)
            let uuidStr = colString(stmt, 6)
            let incog = sqlite3_column_int(stmt, 7) != 0
            let prefEng = SpaceEnginePreference.fromRaw(colString(stmt, 8))
            out.append(
                ArcSpaceModel(
                    id: id,
                    name: name,
                    iconEmoji: icon,
                    themeHex: hex,
                    profileId: profId.isEmpty ? nil : profId,
                    profileDirectory: profDir,
                    profileUUID: UUID(uuidString: uuidStr) ?? UUID(),
                    incognito: incog,
                    preferredEngine: prefEng
                )
            )
        }
        return out
    }

    public func upsertSpace(_ space: ArcSpaceModel, sortOrder: Int) {
        let encodedJson = (try? JSONEncoder().encode(space)).flatMap { String(data: $0, encoding: .utf8) }
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        INSERT INTO spaces(id, name, icon_emoji, theme_hex, profile_id, profile_dir, profile_uuid, incognito, preferred_engine, sort_order)
        VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            icon_emoji = excluded.icon_emoji,
            theme_hex = excluded.theme_hex,
            profile_id = excluded.profile_id,
            profile_dir = excluded.profile_dir,
            incognito = excluded.incognito,
            preferred_engine = excluded.preferred_engine,
            sort_order = excluded.sort_order;
        """
        withTransactionUnlocked {
            if let stmt = cachedStatementUnlocked(sql) {
                sqlite3_bind_text(stmt, 1, space.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 2, space.name, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 3, space.iconEmoji, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 4, space.themeHex, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 5, space.profileId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 6, space.profileDirectory, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 7, space.profileUUID.uuidString, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_int(stmt, 8, space.incognito ? 1 : 0)
                sqlite3_bind_text(stmt, 9, space.preferredEngine.rawValue, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_int(stmt, 10, Int32(sortOrder))
                _ = sqlite3_step(stmt)
                resetStatementUnlocked(stmt)
            }
            if let json = encodedJson {
                appendOpLogUnlocked(entityKind: "space", entityId: space.id, opKind: "upsert", payloadJSON: json)
            }
        }
    }

    public func clearSpaceTabsAndFolders(spaceId: String) {
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            for sql in [
                "DELETE FROM tabs WHERE space_id = ?;",
                "DELETE FROM tab_folders WHERE space_id = ?;",
                "DELETE FROM split_views WHERE space_id = ?;"
            ] {
                if let stmt = cachedStatementUnlocked(sql) {
                    sqlite3_bind_text(stmt, 1, spaceId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    _ = sqlite3_step(stmt)
                    resetStatementUnlocked(stmt)
                }
            }
            appendOpLogUnlocked(entityKind: "space", entityId: spaceId, opKind: "clear_children", payloadJSON: "{}")
        }
    }

    public func deleteSpace(id: String) {
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            for sql in [
                "DELETE FROM tabs WHERE space_id = ?;",
                "DELETE FROM tab_folders WHERE space_id = ?;",
                "DELETE FROM split_views WHERE space_id = ?;",
                "DELETE FROM spaces WHERE id = ?;"
            ] {
                if let stmt = cachedStatementUnlocked(sql) {
                    sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    _ = sqlite3_step(stmt)
                    resetStatementUnlocked(stmt)
                }
            }
            appendOpLogUnlocked(entityKind: "space", entityId: id, opKind: "delete", payloadJSON: "{}")
        }
    }

    // MARK: - Tabs & Folders

    public func loadTabs() -> [ArkoTabRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        SELECT id, space_id, tier, folder_id, url, pinned_url, title, favicon_url, theme_hex, is_audio_muted, last_active_ms, sort_order
        FROM tabs
        ORDER BY sort_order ASC, last_active_ms ASC;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        var out: [ArkoTabRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let tierRaw = colString(stmt, 2)
            out.append(
                ArkoTabRecord(
                    id: colString(stmt, 0),
                    spaceId: colString(stmt, 1),
                    tier: ArcTabTier(rawValue: tierRaw) ?? .today,
                    folderId: colNullableString(stmt, 3),
                    url: colString(stmt, 4),
                    pinnedUrl: colNullableString(stmt, 5),
                    title: colString(stmt, 6),
                    faviconURL: colNullableString(stmt, 7),
                    themeHex: colNullableString(stmt, 8),
                    isAudioMuted: sqlite3_column_int(stmt, 9) != 0,
                    lastActiveEpochMs: sqlite3_column_int64(stmt, 10),
                    sortOrder: Int(sqlite3_column_int(stmt, 11))
                )
            )
        }
        return out
    }

    private static let upsertTabSQL = """
    INSERT INTO tabs(id, space_id, tier, folder_id, url, pinned_url, title, favicon_url, theme_hex, is_audio_muted, last_active_ms, sort_order)
    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
        space_id = excluded.space_id,
        tier = excluded.tier,
        folder_id = excluded.folder_id,
        url = excluded.url,
        pinned_url = excluded.pinned_url,
        title = excluded.title,
        favicon_url = excluded.favicon_url,
        theme_hex = excluded.theme_hex,
        is_audio_muted = excluded.is_audio_muted,
        last_active_ms = excluded.last_active_ms,
        sort_order = excluded.sort_order;
    """

    public func upsertTab(_ tab: ArkoTabRecord) {
        let encodedJson = (try? JSONEncoder().encode(tab)).flatMap { String(data: $0, encoding: .utf8) }
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            if let stmt = cachedStatementUnlocked(Self.upsertTabSQL) {
                sqlite3_bind_text(stmt, 1, tab.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 2, tab.spaceId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 3, tab.tier.rawValue, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                bindNullableText(stmt, 4, tab.folderId)
                sqlite3_bind_text(stmt, 5, tab.url, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                bindNullableText(stmt, 6, tab.pinnedUrl)
                sqlite3_bind_text(stmt, 7, tab.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                bindNullableText(stmt, 8, tab.faviconURL)
                bindNullableText(stmt, 9, tab.themeHex)
                sqlite3_bind_int(stmt, 10, tab.isAudioMuted ? 1 : 0)
                sqlite3_bind_int64(stmt, 11, tab.lastActiveEpochMs)
                sqlite3_bind_int(stmt, 12, Int32(tab.sortOrder))
                _ = sqlite3_step(stmt)
                resetStatementUnlocked(stmt)
            }
            if let json = encodedJson {
                appendOpLogUnlocked(entityKind: "tab", entityId: tab.id, opKind: "upsert", payloadJSON: json)
            }
        }
    }

    /// Lightweight MRU timestamp update that avoids 12-column rewrites, JSON encoding, and `workspace_oplog` churn on tab clicks.
    public func touchTabLastActive(id: String, epochMs: Int64) {
        lock.lock()
        defer { lock.unlock() }
        guard let stmt = cachedStatementUnlocked("UPDATE tabs SET last_active_ms = ? WHERE id = ?;") else { return }
        defer { resetStatementUnlocked(stmt) }
        sqlite3_bind_int64(stmt, 1, epochMs)
        sqlite3_bind_text(stmt, 2, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        _ = sqlite3_step(stmt)
    }

    public func touchTabsLastActiveTransaction(_ updates: [(id: String, epochMs: Int64)]) {
        guard !updates.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            guard let stmt = cachedStatementUnlocked("UPDATE tabs SET last_active_ms = ? WHERE id = ?;") else { return }
            defer { resetStatementUnlocked(stmt) }
            for item in updates {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_int64(stmt, 1, item.epochMs)
                sqlite3_bind_text(stmt, 2, item.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                _ = sqlite3_step(stmt)
            }
        }
    }

    public func upsertTabsTransaction(_ tabs: [ArkoTabRecord]) {
        guard !tabs.isEmpty else { return }
        let enc = JSONEncoder()
        let encodedPayloads: [(String, String)] = tabs.compactMap { tab in
            guard let data = try? enc.encode(tab), let json = String(data: data, encoding: .utf8) else { return nil }
            return (tab.id, json)
        }
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            if let stmt = cachedStatementUnlocked(Self.upsertTabSQL) {
                for tab in tabs {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_text(stmt, 1, tab.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    sqlite3_bind_text(stmt, 2, tab.spaceId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    sqlite3_bind_text(stmt, 3, tab.tier.rawValue, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    bindNullableText(stmt, 4, tab.folderId)
                    sqlite3_bind_text(stmt, 5, tab.url, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    bindNullableText(stmt, 6, tab.pinnedUrl)
                    sqlite3_bind_text(stmt, 7, tab.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    bindNullableText(stmt, 8, tab.faviconURL)
                    bindNullableText(stmt, 9, tab.themeHex)
                    sqlite3_bind_int(stmt, 10, tab.isAudioMuted ? 1 : 0)
                    sqlite3_bind_int64(stmt, 11, tab.lastActiveEpochMs)
                    sqlite3_bind_int(stmt, 12, Int32(tab.sortOrder))
                    _ = sqlite3_step(stmt)
                }
                resetStatementUnlocked(stmt)
            }
            for (tabId, json) in encodedPayloads {
                appendOpLogUnlocked(entityKind: "tab", entityId: tabId, opKind: "upsert", payloadJSON: json)
            }
        }
    }

    public func deleteTab(id: String) {
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            if let stmt = cachedStatementUnlocked("DELETE FROM tabs WHERE id = ?;") {
                sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                _ = sqlite3_step(stmt)
                resetStatementUnlocked(stmt)
            }
            appendOpLogUnlocked(entityKind: "tab", entityId: id, opKind: "delete", payloadJSON: "{}")
        }
    }

    public func deleteTabsTransaction(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            if let stmt = cachedStatementUnlocked("DELETE FROM tabs WHERE id = ?;") {
                for id in ids {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    _ = sqlite3_step(stmt)
                }
                resetStatementUnlocked(stmt)
            }
            for id in ids {
                appendOpLogUnlocked(entityKind: "tab", entityId: id, opKind: "delete", payloadJSON: "{}")
            }
        }
    }

    public func loadTabFolders() -> [ArkoTabFolderRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT id, space_id, title, color_hex, is_collapsed, sort_order, parent_id, zone, keep_empty FROM tab_folders ORDER BY sort_order ASC;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return [] }
        var out: [ArkoTabFolderRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let zoneRaw = colString(stmt, 7)
            out.append(
                ArkoTabFolderRecord(
                    id: colString(stmt, 0),
                    spaceId: colString(stmt, 1),
                    title: colString(stmt, 2),
                    colorHex: colString(stmt, 3),
                    isCollapsed: sqlite3_column_int(stmt, 4) != 0,
                    sortOrder: Int(sqlite3_column_int(stmt, 5)),
                    parentId: colNullableString(stmt, 6),
                    zone: zoneRaw.isEmpty ? "pinned" : zoneRaw,
                    keepEmpty: sqlite3_column_int(stmt, 8) != 0
                )
            )
        }
        return out
    }

    public func upsertTabFolder(_ folder: ArkoTabFolderRecord) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        INSERT INTO tab_folders(id, space_id, title, color_hex, is_collapsed, sort_order, parent_id, zone, keep_empty)
        VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            space_id = excluded.space_id,
            title = excluded.title,
            color_hex = excluded.color_hex,
            is_collapsed = excluded.is_collapsed,
            sort_order = excluded.sort_order,
            parent_id = excluded.parent_id,
            zone = excluded.zone,
            keep_empty = excluded.keep_empty;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, folder.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 2, folder.spaceId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 3, folder.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 4, folder.colorHex, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_int(stmt, 5, folder.isCollapsed ? 1 : 0)
        sqlite3_bind_int(stmt, 6, Int32(folder.sortOrder))
        bindNullableText(stmt, 7, folder.parentId)
        sqlite3_bind_text(stmt, 8, folder.zone, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_int(stmt, 9, folder.keepEmpty ? 1 : 0)
        _ = sqlite3_step(stmt)
    }

    public func upsertTabFoldersTransaction(_ folders: [ArkoTabFolderRecord]) {
        guard !folders.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        _ = sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil)
        let sql = """
        INSERT INTO tab_folders(id, space_id, title, color_hex, is_collapsed, sort_order, parent_id, zone, keep_empty)
        VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            space_id = excluded.space_id,
            title = excluded.title,
            color_hex = excluded.color_hex,
            is_collapsed = excluded.is_collapsed,
            sort_order = excluded.sort_order,
            parent_id = excluded.parent_id,
            zone = excluded.zone,
            keep_empty = excluded.keep_empty;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            for folder in folders {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_text(stmt, 1, folder.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 2, folder.spaceId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 3, folder.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 4, folder.colorHex, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_int(stmt, 5, folder.isCollapsed ? 1 : 0)
                sqlite3_bind_int(stmt, 6, Int32(folder.sortOrder))
                bindNullableText(stmt, 7, folder.parentId)
                sqlite3_bind_text(stmt, 8, folder.zone, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_int(stmt, 9, folder.keepEmpty ? 1 : 0)
                _ = sqlite3_step(stmt)
            }
        }
        sqlite3_finalize(stmt)
        _ = sqlite3_exec(db, "COMMIT;", nil, nil, nil)
    }

    public func deleteTabFolder(id: String) {
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            if let clearStmt = cachedStatementUnlocked("UPDATE tabs SET folder_id = NULL WHERE folder_id = ?;") {
                sqlite3_bind_text(clearStmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                _ = sqlite3_step(clearStmt)
                resetStatementUnlocked(clearStmt)
            }
            if let delStmt = cachedStatementUnlocked("DELETE FROM tab_folders WHERE id = ?;") {
                sqlite3_bind_text(delStmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                _ = sqlite3_step(delStmt)
                resetStatementUnlocked(delStmt)
            }
        }
    }

    // MARK: - Split Views

    public func loadSplitViews() -> [String: ArkoSplitViewRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [:] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT space_id, enabled, left_tab_id, right_tab_id, active_pane, ratio FROM split_views;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return [:] }
        var out: [String: ArkoSplitViewRecord] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let spId = colString(stmt, 0)
            out[spId] = ArkoSplitViewRecord(
                spaceId: spId,
                enabled: sqlite3_column_int(stmt, 1) != 0,
                leftTabId: colNullableString(stmt, 2),
                rightTabId: colNullableString(stmt, 3),
                activePane: colString(stmt, 4),
                ratio: sqlite3_column_double(stmt, 5)
            )
        }
        return out
    }

    public func upsertSplitView(_ record: ArkoSplitViewRecord) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        INSERT INTO split_views(space_id, enabled, left_tab_id, right_tab_id, active_pane, ratio)
        VALUES(?, ?, ?, ?, ?, ?)
        ON CONFLICT(space_id) DO UPDATE SET
            enabled = excluded.enabled,
            left_tab_id = excluded.left_tab_id,
            right_tab_id = excluded.right_tab_id,
            active_pane = excluded.active_pane,
            ratio = excluded.ratio;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, record.spaceId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_int(stmt, 2, record.enabled ? 1 : 0)
        bindNullableText(stmt, 3, record.leftTabId)
        bindNullableText(stmt, 4, record.rightTabId)
        sqlite3_bind_text(stmt, 5, record.activePane, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_double(stmt, 6, record.ratio)
        _ = sqlite3_step(stmt)
    }

    // MARK: - Bookmarks & Indexed History Search

    public func loadBookmarks() -> [ArkoBookmarkRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT id, url, title, favicon_url, created_at_ms FROM bookmarks ORDER BY created_at_ms DESC;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return [] }
        var out: [ArkoBookmarkRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(
                ArkoBookmarkRecord(
                    id: colString(stmt, 0),
                    url: colString(stmt, 1),
                    title: colString(stmt, 2),
                    faviconURL: colNullableString(stmt, 3),
                    createdAtMs: sqlite3_column_int64(stmt, 4)
                )
            )
        }
        return out
    }

    private static let upsertBookmarkSQL = """
    INSERT INTO bookmarks(id, url, title, favicon_url, created_at_ms)
    VALUES(?, ?, ?, ?, ?)
    ON CONFLICT(url) DO UPDATE SET
        title = excluded.title,
        favicon_url = COALESCE(excluded.favicon_url, bookmarks.favicon_url);
    """

    public func upsertBookmark(_ bm: ArkoBookmarkRecord) {
        lock.lock()
        defer { lock.unlock() }
        guard let stmt = cachedStatementUnlocked(Self.upsertBookmarkSQL) else { return }
        defer { resetStatementUnlocked(stmt) }
        sqlite3_bind_text(stmt, 1, bm.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 2, bm.url, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 3, bm.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        bindNullableText(stmt, 4, bm.faviconURL)
        sqlite3_bind_int64(stmt, 5, bm.createdAtMs)
        _ = sqlite3_step(stmt)
    }

    public func upsertBookmarksTransaction(_ bookmarks: [ArkoBookmarkRecord]) {
        guard !bookmarks.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            guard let stmt = cachedStatementUnlocked(Self.upsertBookmarkSQL) else { return }
            defer { resetStatementUnlocked(stmt) }
            for bm in bookmarks {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_text(stmt, 1, bm.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 2, bm.url, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 3, bm.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                bindNullableText(stmt, 4, bm.faviconURL)
                sqlite3_bind_int64(stmt, 5, bm.createdAtMs)
                _ = sqlite3_step(stmt)
            }
        }
    }

    public func removeBookmark(url: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "DELETE FROM bookmarks WHERE url = ?;", -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, url, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        _ = sqlite3_step(stmt)
    }

    public func removeBookmarkById(id: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "DELETE FROM bookmarks WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        _ = sqlite3_step(stmt)
    }

    public func clearHistory() {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        _ = sqlite3_exec(db, "DELETE FROM history; DELETE FROM history_fts;", nil, nil, nil)
    }

    private static let upsertHistoryExplicitSQL = """
    INSERT INTO history(url, title, visit_count, last_visit_ms)
    VALUES(?, ?, ?, ?)
    ON CONFLICT(url) DO UPDATE SET
        title = excluded.title,
        visit_count = MAX(history.visit_count, excluded.visit_count),
        last_visit_ms = MAX(history.last_visit_ms, excluded.last_visit_ms);
    """

    private static let upsertHistoryIncrementSQL = """
    INSERT INTO history(url, title, visit_count, last_visit_ms)
    VALUES(?, ?, 1, ?)
    ON CONFLICT(url) DO UPDATE SET
        title = excluded.title,
        visit_count = history.visit_count + 1,
        last_visit_ms = excluded.last_visit_ms;
    """

    private func recordHistoryVisitUnlocked(
        url: String,
        title: String,
        explicitVisitCount: Int?,
        timestampMs: Int64
    ) {
        let sql = (explicitVisitCount != nil) ? Self.upsertHistoryExplicitSQL : Self.upsertHistoryIncrementSQL
        guard let stmt = cachedStatementUnlocked(sql) else { return }
        let cleanTitle = title.isEmpty ? url : title
        sqlite3_bind_text(stmt, 1, url, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 2, cleanTitle, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        if let explicitVisitCount {
            sqlite3_bind_int(stmt, 3, Int32(max(1, explicitVisitCount)))
            sqlite3_bind_int64(stmt, 4, timestampMs)
        } else {
            sqlite3_bind_int64(stmt, 3, timestampMs)
        }
        _ = sqlite3_step(stmt)
        resetStatementUnlocked(stmt)

        // Lookup integer `rowid` via PK index so FTS5 delete/insert operates in O(log N) integer key time!
        var rowId: Int64 = 0
        if let ridStmt = cachedStatementUnlocked("SELECT rowid FROM history WHERE url = ? LIMIT 1;") {
            sqlite3_bind_text(ridStmt, 1, url, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            if sqlite3_step(ridStmt) == SQLITE_ROW {
                rowId = sqlite3_column_int64(ridStmt, 0)
            }
            resetStatementUnlocked(ridStmt)
        }
        guard rowId > 0 else { return }

        if let delFts = cachedStatementUnlocked("DELETE FROM history_fts WHERE rowid = ?;") {
            sqlite3_bind_int64(delFts, 1, rowId)
            _ = sqlite3_step(delFts)
            resetStatementUnlocked(delFts)
        }
        if let insFts = cachedStatementUnlocked("INSERT INTO history_fts(rowid, url, title) VALUES(?, ?, ?);") {
            sqlite3_bind_int64(insFts, 1, rowId)
            sqlite3_bind_text(insFts, 2, url, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(insFts, 3, cleanTitle, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            _ = sqlite3_step(insFts)
            resetStatementUnlocked(insFts)
        }
    }

    public func recordHistoryVisit(
        url: String,
        title: String,
        explicitVisitCount: Int? = nil,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else { return }
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            recordHistoryVisitUnlocked(
                url: url,
                title: title,
                explicitVisitCount: explicitVisitCount,
                timestampMs: timestampMs
            )
        }
    }

    public func recordHistoryVisitsTransaction(
        _ visits: [(url: String, title: String, visitCount: Int)],
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        guard !visits.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            for v in visits where v.url.hasPrefix("http://") || v.url.hasPrefix("https://") {
                recordHistoryVisitUnlocked(
                    url: v.url,
                    title: v.title,
                    explicitVisitCount: max(1, v.visitCount),
                    timestampMs: timestampMs
                )
            }
        }
    }

    private static func buildFTS5MatchExpression(_ rawQuery: String) -> String? {
        let tokens = rawQuery
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }
        return tokens.prefix(8).map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"*" }.joined(separator: " ")
    }

    private static let recentHistorySQL =
        "SELECT url, title, visit_count, last_visit_ms FROM history ORDER BY last_visit_ms DESC LIMIT ?;"

    private static let ftsHistorySearchSQL = """
    SELECT h.url, h.title, h.visit_count, h.last_visit_ms
    FROM history_fts
    JOIN history h ON h.rowid = history_fts.rowid
    WHERE history_fts MATCH ?
    ORDER BY bm25(history_fts, 1.5, 3.0) ASC, h.visit_count DESC, h.last_visit_ms DESC
    LIMIT ?;
    """

    private static let likeHistorySearchSQL =
        "SELECT url, title, visit_count, last_visit_ms FROM history WHERE url LIKE ? OR title LIKE ? ORDER BY visit_count DESC, last_visit_ms DESC LIMIT ?;"

    public func searchHistory(query: String = "", limit: Int = 20) -> [ArkoHistoryRecord] {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedLimit = Int32(max(1, limit))

        if trimmed.isEmpty {
            guard let stmt = cachedStatementUnlocked(Self.recentHistorySQL) else { return [] }
            defer { resetStatementUnlocked(stmt) }
            sqlite3_bind_int(stmt, 1, clampedLimit)
            var out: [ArkoHistoryRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(
                    ArkoHistoryRecord(
                        url: colString(stmt, 0),
                        title: colString(stmt, 1),
                        visitCount: Int(sqlite3_column_int(stmt, 2)),
                        lastVisitMs: sqlite3_column_int64(stmt, 3)
                    )
                )
            }
            return out
        }

        // 1. Primary: SQLite FTS5 BM25 full-text prefix ranking joined by integer `rowid` PK!
        if let ftsExpr = Self.buildFTS5MatchExpression(trimmed),
           let ftsStmt = cachedStatementUnlocked(Self.ftsHistorySearchSQL) {
            sqlite3_bind_text(ftsStmt, 1, ftsExpr, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int(ftsStmt, 2, clampedLimit)
            var ftsResults: [ArkoHistoryRecord] = []
            while sqlite3_step(ftsStmt) == SQLITE_ROW {
                ftsResults.append(
                    ArkoHistoryRecord(
                        url: colString(ftsStmt, 0),
                        title: colString(ftsStmt, 1),
                        visitCount: Int(sqlite3_column_int(ftsStmt, 2)),
                        lastVisitMs: sqlite3_column_int64(ftsStmt, 3)
                    )
                )
            }
            resetStatementUnlocked(ftsStmt)
            if !ftsResults.isEmpty {
                return ftsResults
            }
        }

        // 2. Fallback: substring LIKE for punctuation/URL path fragments (e.g. `:43915` or `/pr/12`)
        let pattern = "%\(trimmed)%"
        guard let likeStmt = cachedStatementUnlocked(Self.likeHistorySearchSQL) else { return [] }
        defer { resetStatementUnlocked(likeStmt) }
        sqlite3_bind_text(likeStmt, 1, pattern, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(likeStmt, 2, pattern, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_int(likeStmt, 3, clampedLimit)

        var out: [ArkoHistoryRecord] = []
        while sqlite3_step(likeStmt) == SQLITE_ROW {
            out.append(
                ArkoHistoryRecord(
                    url: colString(likeStmt, 0),
                    title: colString(likeStmt, 1),
                    visitCount: Int(sqlite3_column_int(likeStmt, 2)),
                    lastVisitMs: sqlite3_column_int64(likeStmt, 3)
                )
            )
        }
        return out
    }

    // MARK: - Personal Memories & Chat Threads

    public func loadMemories() -> [ArkoMemoryRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT id, content, category, enabled, created_at_ms FROM memories ORDER BY created_at_ms DESC;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return [] }
        var out: [ArkoMemoryRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(
                ArkoMemoryRecord(
                    id: colString(stmt, 0),
                    content: colString(stmt, 1),
                    category: colString(stmt, 2),
                    enabled: sqlite3_column_int(stmt, 3) != 0,
                    createdAtMs: sqlite3_column_int64(stmt, 4)
                )
            )
        }
        return out
    }

    public func upsertMemory(_ mem: ArkoMemoryRecord) {
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        INSERT INTO memories(id, content, category, enabled, created_at_ms)
        VALUES(?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            content = excluded.content,
            category = excluded.category,
            enabled = excluded.enabled;
        """
        withTransactionUnlocked {
            if let stmt = cachedStatementUnlocked(sql) {
                sqlite3_bind_text(stmt, 1, mem.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 2, mem.content, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(stmt, 3, mem.category, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_int(stmt, 4, mem.enabled ? 1 : 0)
                sqlite3_bind_int64(stmt, 5, mem.createdAtMs)
                _ = sqlite3_step(stmt)
                resetStatementUnlocked(stmt)
            }

            var rowId: Int64 = 0
            if let ridStmt = cachedStatementUnlocked("SELECT rowid FROM memories WHERE id = ? LIMIT 1;") {
                sqlite3_bind_text(ridStmt, 1, mem.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                if sqlite3_step(ridStmt) == SQLITE_ROW {
                    rowId = sqlite3_column_int64(ridStmt, 0)
                }
                resetStatementUnlocked(ridStmt)
            }
            guard rowId > 0 else { return }

            // Delete by integer `rowid` instead of `UNINDEXED` `id` column (fixes O(N) full-table scan!)
            if let delFts = cachedStatementUnlocked("DELETE FROM memories_fts WHERE rowid = ?;") {
                sqlite3_bind_int64(delFts, 1, rowId)
                _ = sqlite3_step(delFts)
                resetStatementUnlocked(delFts)
            }

            if mem.enabled,
               let insFts = cachedStatementUnlocked("INSERT INTO memories_fts(rowid, id, content, category) VALUES(?, ?, ?, ?);") {
                sqlite3_bind_int64(insFts, 1, rowId)
                sqlite3_bind_text(insFts, 2, mem.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(insFts, 3, mem.content, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(insFts, 4, mem.category, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                _ = sqlite3_step(insFts)
                resetStatementUnlocked(insFts)
            }
        }
    }

    public func deleteMemory(id: String) {
        lock.lock()
        defer { lock.unlock() }
        withTransactionUnlocked {
            var rowId: Int64 = 0
            if let ridStmt = cachedStatementUnlocked("SELECT rowid FROM memories WHERE id = ? LIMIT 1;") {
                sqlite3_bind_text(ridStmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                if sqlite3_step(ridStmt) == SQLITE_ROW {
                    rowId = sqlite3_column_int64(ridStmt, 0)
                }
                resetStatementUnlocked(ridStmt)
            }
            if rowId > 0, let delFts = cachedStatementUnlocked("DELETE FROM memories_fts WHERE rowid = ?;") {
                sqlite3_bind_int64(delFts, 1, rowId)
                _ = sqlite3_step(delFts)
                resetStatementUnlocked(delFts)
            }
            if let stmt = cachedStatementUnlocked("DELETE FROM memories WHERE id = ?;") {
                sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                _ = sqlite3_step(stmt)
                resetStatementUnlocked(stmt)
            }
        }
    }

    private static func buildFTS5AnyTokenMatchExpression(_ rawQuery: String) -> String? {
        let stopWords: Set<String> = ["the", "and", "for", "with", "this", "that", "from", "into", "please", "draft", "write"]
        let tokens = rawQuery
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 && !stopWords.contains($0.lowercased()) }
        guard !tokens.isEmpty else { return nil }
        return tokens.prefix(10).map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"*" }.joined(separator: " OR ")
    }
    public func searchRelevantMemories(query: String, limit: Int = 14) -> [ArkoMemoryRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        let clampedLimit = max(4, limit)
        var selected: [ArkoMemoryRecord] = []
        var seenIds = Set<String>()

        // 1. Always prioritize active `style` & `preference` voice rules (up to 6)
        var voiceStmt: OpaquePointer?
        if sqlite3_prepare_v2(
            db,
            "SELECT id, content, category, enabled, created_at_ms FROM memories WHERE enabled = 1 AND category IN ('style', 'preference') ORDER BY created_at_ms DESC LIMIT 6;",
            -1,
            &voiceStmt,
            nil
        ) == SQLITE_OK {
            while sqlite3_step(voiceStmt) == SQLITE_ROW {
                let rec = ArkoMemoryRecord(
                    id: colString(voiceStmt, 0),
                    content: colString(voiceStmt, 1),
                    category: colString(voiceStmt, 2),
                    enabled: sqlite3_column_int(voiceStmt, 3) != 0,
                    createdAtMs: sqlite3_column_int64(voiceStmt, 4)
                )
                if seenIds.insert(rec.id).inserted {
                    selected.append(rec)
                }
            }
        }
        sqlite3_finalize(voiceStmt)

        // 2. Query FTS5 BM25 index for facts matching ANY prompt / domain tokens (ranked by BM25 term overlap)
        if let ftsExpr = Self.buildFTS5AnyTokenMatchExpression(query) {
            var ftsStmt: OpaquePointer?
            let sql = """
            SELECT m.id, m.content, m.category, m.enabled, m.created_at_ms
            FROM memories_fts
            JOIN memories m ON m.rowid = memories_fts.rowid
            WHERE memories_fts MATCH ? AND m.enabled = 1
            ORDER BY bm25(memories_fts, 0.0, 3.0, 1.0) ASC, m.created_at_ms DESC
            LIMIT ?;
            """
            if sqlite3_prepare_v2(db, sql, -1, &ftsStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(ftsStmt, 1, ftsExpr, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_int(ftsStmt, 2, Int32(clampedLimit))
                while sqlite3_step(ftsStmt) == SQLITE_ROW && selected.count < clampedLimit {
                    let rec = ArkoMemoryRecord(
                        id: colString(ftsStmt, 0),
                        content: colString(ftsStmt, 1),
                        category: colString(ftsStmt, 2),
                        enabled: sqlite3_column_int(ftsStmt, 3) != 0,
                        createdAtMs: sqlite3_column_int64(ftsStmt, 4)
                    )
                    if seenIds.insert(rec.id).inserted {
                        selected.append(rec)
                    }
                }
            }
            sqlite3_finalize(ftsStmt)
        }

        // 3. Backfill remaining budget with most recent enabled memories
        if selected.count < clampedLimit {
            var recentStmt: OpaquePointer?
            if sqlite3_prepare_v2(
                db,
                "SELECT id, content, category, enabled, created_at_ms FROM memories WHERE enabled = 1 ORDER BY created_at_ms DESC LIMIT ?;",
                -1,
                &recentStmt,
                nil
            ) == SQLITE_OK {
                sqlite3_bind_int(recentStmt, 1, Int32(clampedLimit))
                while sqlite3_step(recentStmt) == SQLITE_ROW && selected.count < clampedLimit {
                    let rec = ArkoMemoryRecord(
                        id: colString(recentStmt, 0),
                        content: colString(recentStmt, 1),
                        category: colString(recentStmt, 2),
                        enabled: sqlite3_column_int(recentStmt, 3) != 0,
                        createdAtMs: sqlite3_column_int64(recentStmt, 4)
                    )
                    if seenIds.insert(rec.id).inserted {
                        selected.append(rec)
                    }
                }
            }
            sqlite3_finalize(recentStmt)
        }
        return selected
    }

    // MARK: - Archived Tabs, Air Traffic Control & Site Boosts

    public func loadArchivedTabs(limit: Int = 150) -> [ArkoArchivedTabRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT id, space_id, url, title, favicon_url, archived_at_ms, reason FROM archived_tabs ORDER BY archived_at_ms DESC LIMIT ?;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return [] }
        sqlite3_bind_int(stmt, 1, Int32(max(1, limit)))
        var out: [ArkoArchivedTabRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(
                ArkoArchivedTabRecord(
                    id: colString(stmt, 0),
                    spaceId: colString(stmt, 1),
                    url: colString(stmt, 2),
                    title: colString(stmt, 3),
                    faviconURL: colNullableString(stmt, 4),
                    archivedAtMs: sqlite3_column_int64(stmt, 5),
                    reason: colString(stmt, 6)
                )
            )
        }
        return out
    }

    public func upsertArchivedTab(_ item: ArkoArchivedTabRecord) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        let sql = """
        INSERT INTO archived_tabs(id, space_id, url, title, favicon_url, archived_at_ms, reason)
        VALUES(?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            archived_at_ms = excluded.archived_at_ms,
            reason = excluded.reason;
        """
        if let stmt = cachedStatementUnlocked(sql) {
            sqlite3_bind_text(stmt, 1, item.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, item.spaceId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 3, item.url, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 4, item.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            bindNullableText(stmt, 5, item.faviconURL)
            sqlite3_bind_int64(stmt, 6, item.archivedAtMs)
            sqlite3_bind_text(stmt, 7, item.reason, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            _ = sqlite3_step(stmt)
            resetStatementUnlocked(stmt)
        }

        // Cap archive table at 500 entries automatically (throttled every 32 inserts)
        archivedInsertCountSincePrune += 1
        if archivedInsertCountSincePrune >= 32 {
            archivedInsertCountSincePrune = 0
            _ = sqlite3_exec(
                db,
                "DELETE FROM archived_tabs WHERE id NOT IN (SELECT id FROM archived_tabs ORDER BY archived_at_ms DESC LIMIT 500);",
                nil,
                nil,
                nil
            )
        }
    }

    public func deleteArchivedTab(id: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM archived_tabs WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            _ = sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }

    public func clearArchivedTabs() {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        _ = sqlite3_exec(db, "DELETE FROM archived_tabs;", nil, nil, nil)
    }

    public func loadAirTrafficRules() -> [ArkoAirTrafficRuleRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT id, pattern, target_space_id, enabled, created_at_ms FROM air_traffic_rules ORDER BY created_at_ms ASC;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return [] }
        var out: [ArkoAirTrafficRuleRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(
                ArkoAirTrafficRuleRecord(
                    id: colString(stmt, 0),
                    pattern: colString(stmt, 1),
                    targetSpaceId: colString(stmt, 2),
                    enabled: sqlite3_column_int(stmt, 3) != 0,
                    createdAtMs: sqlite3_column_int64(stmt, 4)
                )
            )
        }
        return out
    }

    public func upsertAirTrafficRule(_ rule: ArkoAirTrafficRuleRecord) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        INSERT INTO air_traffic_rules(id, pattern, target_space_id, enabled, created_at_ms)
        VALUES(?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            pattern = excluded.pattern,
            target_space_id = excluded.target_space_id,
            enabled = excluded.enabled;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, rule.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 2, rule.pattern, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 3, rule.targetSpaceId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_int(stmt, 4, rule.enabled ? 1 : 0)
        sqlite3_bind_int64(stmt, 5, rule.createdAtMs)
        _ = sqlite3_step(stmt)
    }

    public func deleteAirTrafficRule(id: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM air_traffic_rules WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            _ = sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }

    public func loadSiteBoosts() -> [ArkoSiteBoostRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT id, domain, title, css_code, hide_selectors_csv, enabled, updated_at_ms FROM site_boosts ORDER BY updated_at_ms DESC;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return [] }
        var out: [ArkoSiteBoostRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(
                ArkoSiteBoostRecord(
                    id: colString(stmt, 0),
                    domain: colString(stmt, 1),
                    title: colString(stmt, 2),
                    cssCode: colString(stmt, 3),
                    hideSelectorsCSV: colString(stmt, 4),
                    enabled: sqlite3_column_int(stmt, 5) != 0,
                    updatedAtMs: sqlite3_column_int64(stmt, 6)
                )
            )
        }
        return out
    }

    public func upsertSiteBoost(_ boost: ArkoSiteBoostRecord) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        INSERT INTO site_boosts(id, domain, title, css_code, hide_selectors_csv, enabled, updated_at_ms)
        VALUES(?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(domain) DO UPDATE SET
            title = excluded.title,
            css_code = excluded.css_code,
            hide_selectors_csv = excluded.hide_selectors_csv,
            enabled = excluded.enabled,
            updated_at_ms = excluded.updated_at_ms;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, boost.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 2, boost.domain, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 3, boost.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 4, boost.cssCode, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_text(stmt, 5, boost.hideSelectorsCSV, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_int(stmt, 6, boost.enabled ? 1 : 0)
        sqlite3_bind_int64(stmt, 7, boost.updatedAtMs)
        _ = sqlite3_step(stmt)
    }

    public func deleteSiteBoost(id: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM site_boosts WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            _ = sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }

    public func loadChatThreads() -> [ArkoChatThreadRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let stmt = cachedStatementUnlocked(
            "SELECT id, space_id, anchor_tab_id, is_pinned, title, updated_at_ms, messages_json FROM chat_threads ORDER BY updated_at_ms DESC;"
        ) else { return [] }
        defer { resetStatementUnlocked(stmt) }
        var out: [ArkoChatThreadRecord] = []
        let decoder = JSONDecoder()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = colString(stmt, 0)
            let spaceId = colNullableString(stmt, 1)
            let anchorTabId = colNullableString(stmt, 2)
            let isPinned = sqlite3_column_int(stmt, 3) != 0
            let title = colString(stmt, 4)
            let updatedAt = sqlite3_column_int64(stmt, 5)
            var msgs: [ArkoThreadMessageRecord] = []
            if let ptr = sqlite3_column_blob(stmt, 6) {
                let len = Int(sqlite3_column_bytes(stmt, 6))
                if len > 0 {
                    let view = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: ptr), count: len, deallocator: .none)
                    msgs = (try? decoder.decode([ArkoThreadMessageRecord].self, from: view)) ?? []
                }
            }
            out.append(
                ArkoChatThreadRecord(
                    id: id,
                    spaceId: spaceId,
                    anchorTabId: anchorTabId,
                    isPinned: isPinned,
                    title: title,
                    updatedAtMs: updatedAt,
                    messages: msgs
                )
            )
        }
        return out
    }

    public func upsertChatThread(_ thread: ArkoChatThreadRecord) {
        guard let data = try? JSONEncoder().encode(thread.messages) else { return }
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        INSERT INTO chat_threads(id, space_id, anchor_tab_id, is_pinned, title, updated_at_ms, messages_json)
        VALUES(?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            space_id = excluded.space_id,
            anchor_tab_id = excluded.anchor_tab_id,
            is_pinned = excluded.is_pinned,
            title = excluded.title,
            updated_at_ms = excluded.updated_at_ms,
            messages_json = excluded.messages_json;
        """
        guard let stmt = cachedStatementUnlocked(sql) else { return }
        defer { resetStatementUnlocked(stmt) }
        sqlite3_bind_text(stmt, 1, thread.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        bindNullableText(stmt, 2, thread.spaceId)
        bindNullableText(stmt, 3, thread.anchorTabId)
        sqlite3_bind_int(stmt, 4, thread.isPinned ? 1 : 0)
        sqlite3_bind_text(stmt, 5, thread.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_int64(stmt, 6, thread.updatedAtMs)
        data.withUnsafeBytes { raw in
            let ptr = raw.baseAddress?.assumingMemoryBound(to: CChar.self)
            sqlite3_bind_text(stmt, 7, ptr, Int32(raw.count), nil)
            _ = sqlite3_step(stmt)
        }
    }

    public func deleteChatThread(id: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "DELETE FROM chat_threads WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        _ = sqlite3_step(stmt)
    }

    // MARK: - Event-Sourced CRDT Hybrid Logical Clock (`workspace_oplog`)

    private func nextHybridLogicalClockUnlocked() -> (hlc: String, physicalMs: Int64) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if nowMs > lastHlcPhysicalMs {
            lastHlcPhysicalMs = nowMs
            lastHlcLogicalCounter = 0
        } else {
            lastHlcLogicalCounter &+= 1
        }
        let hlc = String(format: "%013lld-%04x-%@", lastHlcPhysicalMs, lastHlcLogicalCounter, localActorId)
        return (hlc, lastHlcPhysicalMs)
    }

    private static let insertOpLogSQL =
        "INSERT INTO workspace_oplog(hlc_ts, actor_id, entity_kind, entity_id, op_kind, payload_json, created_ms) VALUES(?, ?, ?, ?, ?, ?, ?);"

    private func appendOpLogUnlocked(
        entityKind: String,
        entityId: String,
        opKind: String,
        payloadJSON: String
    ) {
        guard let db else { return }
        let clock = nextHybridLogicalClockUnlocked()
        if let stmt = cachedStatementUnlocked(Self.insertOpLogSQL) {
            sqlite3_bind_text(stmt, 1, clock.hlc, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, localActorId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 3, entityKind, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 4, entityId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 5, opKind, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 6, payloadJSON, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int64(stmt, 7, clock.physicalMs)
            _ = sqlite3_step(stmt)
            resetStatementUnlocked(stmt)
        }

        opLogInsertCountSinceCompact += 1
        if opLogInsertCountSinceCompact >= 512 {
            opLogInsertCountSinceCompact = 0
            _ = sqlite3_exec(
                db,
                "DELETE FROM workspace_oplog WHERE seq < (SELECT COALESCE(MAX(seq), 0) - 4096 FROM workspace_oplog);",
                nil,
                nil,
                nil
            )
        }
    }

    public func loadWorkspaceOpLog(sinceSeq: Int64 = 0, limit: Int = 100) -> [ArkoWorkspaceOpRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        let clampedLimit = min(500, max(1, limit))
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        SELECT seq, hlc_ts, actor_id, entity_kind, entity_id, op_kind, payload_json, created_ms
        FROM workspace_oplog
        WHERE seq > ?
        ORDER BY seq ASC
        LIMIT ?;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(stmt, 1, sinceSeq)
        sqlite3_bind_int(stmt, 2, Int32(clampedLimit))
        var out: [ArkoWorkspaceOpRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(
                ArkoWorkspaceOpRecord(
                    seq: sqlite3_column_int64(stmt, 0),
                    hlcTimestamp: colString(stmt, 1),
                    actorId: colString(stmt, 2),
                    entityKind: colString(stmt, 3),
                    entityId: colString(stmt, 4),
                    opKind: colString(stmt, 5),
                    payloadJSON: colString(stmt, 6),
                    createdAtMs: sqlite3_column_int64(stmt, 7)
                )
            )
        }
        return out
    }

    // MARK: - Helpers

    private func colString(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: cStr)
    }

    private func colNullableString(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, idx)
        else { return nil }
        return String(cString: cStr)
    }

    private func bindNullableText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, idx, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }
}
