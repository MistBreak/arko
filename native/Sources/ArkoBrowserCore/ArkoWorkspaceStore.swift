import Foundation

public struct ArcSpaceModel: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var iconEmoji: String
    public var themeHex: String
    public var profileDirectory: String
    public var profileUUID: UUID
    public var incognito: Bool

    public init(
        id: String,
        name: String,
        iconEmoji: String,
        themeHex: String,
        profileDirectory: String,
        profileUUID: UUID = UUID(),
        incognito: Bool = false
    ) {
        self.id = id
        self.name = name
        self.iconEmoji = iconEmoji
        self.themeHex = themeHex
        self.profileDirectory = profileDirectory
        self.profileUUID = profileUUID
        self.incognito = incognito
    }
}

public struct PersistedTabRecord: Codable, Sendable, Equatable {
    public var spaceId: String
    public var tier: ArcTabTier
    public var url: String
    public var title: String
    public var lastActiveEpochMs: Int64

    public init(
        spaceId: String,
        tier: ArcTabTier,
        url: String,
        title: String,
        lastActiveEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.spaceId = spaceId
        self.tier = tier
        self.url = url
        self.title = title
        self.lastActiveEpochMs = lastActiveEpochMs
    }
}

public enum DiaAIProviderKind: String, Codable, Sendable, CaseIterable {
    case openaiCompatible = "openai"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case ollama = "ollama"
}

public struct DiaAISettings: Codable, Sendable, Equatable {
    public var provider: DiaAIProviderKind
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var searchEngine: String
    public var language: String

    public init(
        provider: DiaAIProviderKind = .openaiCompatible,
        baseURL: String = "https://api.openai.com/v1",
        apiKey: String = "",
        model: String = "gpt-4.1",
        searchEngine: String = "google",
        language: String = "zh-CN"
    ) {
        self.provider = provider
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.searchEngine = searchEngine
        self.language = language
    }
}

public struct DiaChatMessage: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var role: String // "user" | "assistant"
    public var content: String
    public var timestampMs: Int64

    public init(
        id: String = UUID().uuidString,
        role: String,
        content: String,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestampMs = timestampMs
    }
}

public struct ArkoWorkspaceSnapshot: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var activeSpaceId: String
    public var spaces: [ArcSpaceModel]
    public var tabs: [PersistedTabRecord]
    public var settings: DiaAISettings
    public var chatHistory: [DiaChatMessage]

    public init(
        schemaVersion: Int = 1,
        activeSpaceId: String,
        spaces: [ArcSpaceModel],
        tabs: [PersistedTabRecord],
        settings: DiaAISettings = DiaAISettings(),
        chatHistory: [DiaChatMessage] = []
    ) {
        self.schemaVersion = schemaVersion
        self.activeSpaceId = activeSpaceId
        self.spaces = spaces
        self.tabs = tabs
        self.settings = settings
        self.chatHistory = chatHistory
    }

    public static func defaultWorkspace() -> ArkoWorkspaceSnapshot {
        let spaces = [
            ArcSpaceModel(
                id: "space-personal",
                name: "Personal",
                iconEmoji: "🌿",
                themeHex: "#6366F1",
                profileDirectory: "Profile-Personal",
                profileUUID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
            ),
            ArcSpaceModel(
                id: "space-work",
                name: "Work",
                iconEmoji: "⚡️",
                themeHex: "#10B981",
                profileDirectory: "Profile-Work",
                profileUUID: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
            ),
            ArcSpaceModel(
                id: "space-research",
                name: "Research",
                iconEmoji: "🔬",
                themeHex: "#8B5CF6",
                profileDirectory: "Profile-Research",
                profileUUID: UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
            )
        ]

        let tabs = [
            PersistedTabRecord(
                spaceId: "space-personal",
                tier: .favorites,
                url: "https://github.com/MistBreak/arko",
                title: "MistBreak/arko"
            ),
            PersistedTabRecord(
                spaceId: "space-personal",
                tier: .pinned,
                url: "arko://newtab",
                title: "Arko Start"
            ),
            PersistedTabRecord(
                spaceId: "space-work",
                tier: .pinned,
                url: "https://chromiumdash.appspot.com/releases?platform=Mac",
                title: "Chromium Releases"
            ),
            PersistedTabRecord(
                spaceId: "space-research",
                tier: .today,
                url: "https://news.ycombinator.com",
                title: "Hacker News"
            )
        ]

        return ArkoWorkspaceSnapshot(
            activeSpaceId: "space-personal",
            spaces: spaces,
            tabs: tabs
        )
    }
}

/// Crash-safe atomic disk store for Arko Native workspaces, spaces, and AI configuration.
public final class ArkoWorkspaceStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let explicit = fileURL {
            self.fileURL = explicit
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.fileURL = appSupport
                .appendingPathComponent("ArkoNative", isDirectory: true)
                .appendingPathComponent("workspace-state.json")
        }
    }

    public func loadOrDefault() -> ArkoWorkspaceSnapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(ArkoWorkspaceSnapshot.self, from: data),
              !decoded.spaces.isEmpty
        else {
            return ArkoWorkspaceSnapshot.defaultWorkspace()
        }
        return decoded
    }

    public func save(_ snapshot: ArkoWorkspaceSnapshot) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: [.atomic])
    }
}
