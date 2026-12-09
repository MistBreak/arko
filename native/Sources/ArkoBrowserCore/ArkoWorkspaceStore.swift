import Foundation

public struct ArcProfileModel: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var iconEmoji: String
    public var partitionKey: String
    public var incognito: Bool

    public init(
        id: String,
        name: String,
        iconEmoji: String = "👤",
        partitionKey: String,
        incognito: Bool = false
    ) {
        self.id = id
        self.name = name
        self.iconEmoji = iconEmoji
        self.partitionKey = partitionKey
        self.incognito = incognito
    }

    public static func defaultProfiles() -> [ArcProfileModel] {
        [
            ArcProfileModel(
                id: "profile-personal",
                name: "Personal",
                iconEmoji: "🌿",
                partitionKey: "Profile-Personal"
            ),
            ArcProfileModel(
                id: "profile-work",
                name: "Work",
                iconEmoji: "💼",
                partitionKey: "Profile-Work"
            )
        ]
    }
}

public enum SpaceEnginePreference: String, Codable, Sendable, Equatable, CaseIterable {
    case auto = "auto"
    case webkitLowPower = "webkit_low_power"
    case chromiumFull = "chromium_full"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "auto"
        self = Self.fromRaw(raw)
    }

    public static func fromRaw(_ raw: String) -> SpaceEnginePreference {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "webkit", "webkit_low_power", "webkit-low-power", "low_power":
            return .webkitLowPower
        case "chromium", "chromium_full", "chromium-full", "cef":
            return .chromiumFull
        default:
            return .auto
        }
    }

    public func displayTitle(isZh: Bool) -> String {
        switch self {
        case .auto:
            return isZh ? "智能双擎 (Auto)" : "Hybrid Auto"
        case .webkitLowPower:
            return isZh ? "WebKit 省电内核 (120Hz)" : "WebKit Low-Power (120Hz)"
        case .chromiumFull:
            return isZh ? "Chromium 满血内核" : "Chromium Full"
        }
    }

    public var shortBadgeLabel: String {
        switch self {
        case .auto: return "AUTO"
        case .webkitLowPower: return "WK"
        case .chromiumFull: return "CR"
        }
    }
}

public struct ArcSpaceModel: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var iconEmoji: String
    public var themeHex: String
    public var profileId: String
    public var profileDirectory: String
    public var profileUUID: UUID
    public var incognito: Bool
    public var preferredEngine: SpaceEnginePreference

    public init(
        id: String,
        name: String,
        iconEmoji: String,
        themeHex: String,
        profileId: String? = nil,
        profileDirectory: String,
        profileUUID: UUID = UUID(),
        incognito: Bool = false,
        preferredEngine: SpaceEnginePreference = .auto
    ) {
        self.id = id
        self.name = name
        self.iconEmoji = iconEmoji
        self.themeHex = themeHex
        self.profileDirectory = profileDirectory
        self.profileId = profileId ?? Self.deriveProfileId(from: profileDirectory, incognito: incognito)
        self.profileUUID = profileUUID
        self.incognito = incognito
        self.preferredEngine = preferredEngine
    }

    public static func deriveProfileId(from directory: String, incognito: Bool) -> String {
        if incognito || directory.lowercased().contains("incognito") || directory.lowercased().contains("ephemeral") {
            return "profile-incognito-\(directory.lowercased().replacingOccurrences(of: ":", with: "-"))"
        }
        let lower = directory.lowercased()
        if lower.contains("work") { return "profile-work" }
        if lower.contains("personal") || lower == "persist:default" { return "profile-personal" }
        let slug = lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        return slug.isEmpty ? "profile-personal" : "profile-\(slug)"
    }

    enum CodingKeys: String, CodingKey {
        case id, name, iconEmoji, themeHex, profileId, profileDirectory, profileUUID, incognito, preferredEngine
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        iconEmoji = try c.decode(String.self, forKey: .iconEmoji)
        themeHex = try c.decode(String.self, forKey: .themeHex)
        let dir = try c.decode(String.self, forKey: .profileDirectory)
        let incog = try c.decodeIfPresent(Bool.self, forKey: .incognito) ?? false
        profileDirectory = dir
        incognito = incog
        profileId = try c.decodeIfPresent(String.self, forKey: .profileId) ?? Self.deriveProfileId(from: dir, incognito: incog)
        profileUUID = try c.decodeIfPresent(UUID.self, forKey: .profileUUID) ?? UUID()
        preferredEngine = try c.decodeIfPresent(SpaceEnginePreference.self, forKey: .preferredEngine) ?? .auto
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

public enum ArkoAIProviderKind: String, Codable, Sendable, CaseIterable {
    case claudeLocal = "claude_local"
    case codexLocal = "codex_local"
    case grokLocal = "grok_local"
    case geminiLocal = "gemini_local"
    case cursorLocal = "cursor_local"
    case openaiCompatible = "openai"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case ollama = "ollama"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch raw {
        case "claude_local", "claude-local", "claude-code", "claude_code":
            self = .claudeLocal
        case "codex_local", "codex-local", "codex", "chatgpt_local":
            self = .codexLocal
        case "grok_local", "grok-local", "grok":
            self = .grokLocal
        case "gemini_local", "gemini-local", "gemini-cli", "gemini_cli":
            self = .geminiLocal
        case "cursor_local", "cursor-local", "cursor", "cursor-agent", "cursor_agent":
            self = .cursorLocal
        case "openai", "openai_compatible", "openai-compatible":
            self = .openaiCompatible
        case "anthropic", "claude":
            self = .anthropic
        case "gemini", "google":
            self = .gemini
        case "ollama", "local":
            self = .ollama
        case "arko-cloud", "arko_cloud", "711token", "711-token":
            // Legacy 711token / Arko Cloud binding removed; migrate seamlessly to local Claude subscription
            self = .claudeLocal
        default:
            self = .claudeLocal
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var isLocalSubscriptionApp: Bool {
        switch self {
        case .claudeLocal, .codexLocal, .grokLocal, .geminiLocal, .cursorLocal:
            return true
        case .openaiCompatible, .anthropic, .gemini, .ollama:
            return false
        }
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .claudeLocal, .codexLocal, .grokLocal, .geminiLocal, .cursorLocal, .ollama:
            return false
        case .openaiCompatible, .anthropic, .gemini:
            return true
        }
    }

    public var cliExecutableName: String? {
        switch self {
        case .claudeLocal: return "claude"
        case .codexLocal: return "codex"
        case .grokLocal: return "grok"
        case .geminiLocal: return "gemini"
        case .cursorLocal: return "cursor-agent"
        case .openaiCompatible, .anthropic, .gemini, .ollama: return nil
        }
    }

    public var defaultModelId: String {
        switch self {
        case .claudeLocal: return "claude-default"
        case .codexLocal: return "codex-default"
        case .grokLocal: return "grok-default"
        case .geminiLocal: return "gemini-default"
        case .cursorLocal: return "cursor-default"
        case .openaiCompatible: return "gpt-4.1"
        case .anthropic: return "claude-sonnet-4-5"
        case .gemini: return "gemini-2.5-pro"
        case .ollama: return "qwen3:latest"
        }
    }

    public func displayTitle(isZh: Bool) -> String {
        switch self {
        case .claudeLocal:
            return isZh ? "Claude（本地订阅）" : "Claude (Local Subscription)"
        case .codexLocal:
            return isZh ? "Codex · ChatGPT（本地订阅）" : "Codex · ChatGPT (Local)"
        case .grokLocal:
            return isZh ? "Grok（本地订阅）" : "Grok (Local Subscription)"
        case .geminiLocal:
            return isZh ? "Gemini（本地订阅）" : "Gemini (Local Subscription)"
        case .cursorLocal:
            return isZh ? "Cursor（本地订阅）" : "Cursor (Local Subscription)"
        case .openaiCompatible:
            return isZh ? "OpenAI / 兼容 API" : "OpenAI / Compatible API"
        case .anthropic:
            return "Anthropic API (BYOK)"
        case .gemini:
            return "Google Gemini API (BYOK)"
        case .ollama:
            return isZh ? "本地 Ollama（免密钥）" : "Local Ollama (Keyless)"
        }
    }
}

public struct ArkoAISettings: Codable, Sendable, Equatable {
    public var provider: ArkoAIProviderKind
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var customCLIPath: String
    public var searchEngine: String
    public var language: String

    public init(
        provider: ArkoAIProviderKind = .claudeLocal,
        baseURL: String = "",
        apiKey: String = "",
        model: String = "claude-default",
        customCLIPath: String = "",
        searchEngine: String = "google",
        language: String = "zh-CN"
    ) {
        self.provider = provider
        self.baseURL = Self.sanitizeLegacyCloudURL(baseURL)
        self.apiKey = apiKey
        self.model = model
        self.customCLIPath = customCLIPath
        self.searchEngine = searchEngine
        self.language = language
    }

    public static func sanitizeLegacyCloudURL(_ rawURL: String) -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().contains("711token.") {
            return ""
        }
        return trimmed
    }

    enum CodingKeys: String, CodingKey {
        case provider, baseURL, apiKey, model, customCLIPath, searchEngine, language
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedProvider = try c.decodeIfPresent(ArkoAIProviderKind.self, forKey: .provider) ?? .claudeLocal
        provider = decodedProvider
        baseURL = Self.sanitizeLegacyCloudURL(try c.decodeIfPresent(String.self, forKey: .baseURL) ?? "")
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? decodedProvider.defaultModelId
        customCLIPath = try c.decodeIfPresent(String.self, forKey: .customCLIPath) ?? ""
        searchEngine = try c.decodeIfPresent(String.self, forKey: .searchEngine) ?? "google"
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "zh-CN"
    }
}

public struct ArkoChatMessage: Identifiable, Codable, Sendable, Equatable {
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
    public var settings: ArkoAISettings
    public var chatHistory: [ArkoChatMessage]

    public init(
        schemaVersion: Int = 1,
        activeSpaceId: String,
        spaces: [ArcSpaceModel],
        tabs: [PersistedTabRecord],
        settings: ArkoAISettings = ArkoAISettings(),
        chatHistory: [ArkoChatMessage] = []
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
                profileId: "profile-personal",
                profileDirectory: "Profile-Personal",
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
