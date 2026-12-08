import CommonCrypto
import CryptoKit
import Foundation
import Security
import SQLite3

private let SQLITE_IMPORTER_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum ImportSourceBrowserKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case arc
    case chrome
    case safari
    case brave
    case edge

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .arc: return "Arc Browser"
        case .chrome: return "Google Chrome"
        case .safari: return "Apple Safari"
        case .brave: return "Brave Browser"
        case .edge: return "Microsoft Edge"
        }
    }
}

public struct DetectedBrowserCandidate: Identifiable, Sendable, Equatable {
    public let kind: ImportSourceBrowserKind
    public let rootPath: String

    public var id: String { kind.rawValue }

    public init(kind: ImportSourceBrowserKind, rootPath: String) {
        self.kind = kind
        self.rootPath = rootPath
    }
}

public struct DecryptedChromiumCookie: Sendable, Equatable {
    public let partitionId: String
    public let url: String
    public let name: String
    public let value: String
    /// Domain attribute for `SetCookie`: empty `""` for host-only & `__Host-*` cookies; leading-dot `".example.com"` for domain cookies.
    public let domain: String
    /// Clean hostname without leading dot (e.g. `"github.com"`), used for WebKit `HTTPCookie` construction.
    public let host: String
    public let path: String
    public let isSecure: Bool
    public let isHttpOnly: Bool
    /// Matches `cef_cookie_same_site_t`: `0`=unspecified, `1`=no_restriction (`None`), `2`=lax, `3`=strict.
    public let sameSite: Int32
    public let expiresEpochMs: Int64

    public init(
        partitionId: String,
        url: String,
        name: String,
        value: String,
        domain: String,
        host: String = "",
        path: String,
        isSecure: Bool,
        isHttpOnly: Bool,
        sameSite: Int32 = 0,
        expiresEpochMs: Int64
    ) {
        self.partitionId = partitionId
        self.url = url
        self.name = name
        self.value = value
        self.domain = domain
        self.host = host.isEmpty ? domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")) : host
        self.path = path
        self.isSecure = isSecure
        self.isHttpOnly = isHttpOnly
        self.sameSite = sameSite
        self.expiresEpochMs = expiresEpochMs
    }
}

public enum SafeStorageKeychainStatus: String, Codable, Sendable, Equatable {
    case notRequested
    case authorized
    case deniedOrUnavailable
}

public struct CefProfileCredentialStats: Sendable, Equatable {
    public let partitionId: String
    public let livePasswords: Int
    public let stagedPasswords: Int
    public let liveCookies: Int
    public let stagedCookies: Int

    public var totalPasswords: Int { livePasswords + stagedPasswords }
    public var hasPendingStagedData: Bool { stagedPasswords > 0 || stagedCookies > 0 }

    public init(
        partitionId: String,
        livePasswords: Int = 0,
        stagedPasswords: Int = 0,
        liveCookies: Int = 0,
        stagedCookies: Int = 0
    ) {
        self.partitionId = partitionId
        self.livePasswords = livePasswords
        self.stagedPasswords = stagedPasswords
        self.liveCookies = liveCookies
        self.stagedCookies = stagedCookies
    }
}

public struct NativeBrowserImportSummary: Sendable, Equatable {
    public var importedProfiles: Int
    public var importedSpaces: Int
    public var importedFolders: Int
    public var importedPinnedTabs: Int
    public var importedBookmarks: Int
    public var importedHistoryItems: Int
    public var importedExtensions: Int
    public var importedCookies: Int
    public var importedPasswords: Int
    public var importedStorageProfiles: Int
    public var hasPendingStartupMigrations: Bool
    public var removedStarterSpaces: Int
    public var keychainStatus: SafeStorageKeychainStatus
    public var sourceEncryptedCookieCount: Int
    public var sourceSavedPasswordCount: Int
    public var decryptedCookies: [DecryptedChromiumCookie]

    public init(
        importedProfiles: Int = 0,
        importedSpaces: Int = 0,
        importedFolders: Int = 0,
        importedPinnedTabs: Int = 0,
        importedBookmarks: Int = 0,
        importedHistoryItems: Int = 0,
        importedExtensions: Int = 0,
        importedCookies: Int = 0,
        importedPasswords: Int = 0,
        importedStorageProfiles: Int = 0,
        hasPendingStartupMigrations: Bool = false,
        removedStarterSpaces: Int = 0,
        keychainStatus: SafeStorageKeychainStatus = .notRequested,
        sourceEncryptedCookieCount: Int = 0,
        sourceSavedPasswordCount: Int = 0,
        decryptedCookies: [DecryptedChromiumCookie] = []
    ) {
        self.importedProfiles = importedProfiles
        self.importedSpaces = importedSpaces
        self.importedFolders = importedFolders
        self.importedPinnedTabs = importedPinnedTabs
        self.importedBookmarks = importedBookmarks
        self.importedHistoryItems = importedHistoryItems
        self.importedExtensions = importedExtensions
        self.importedCookies = importedCookies
        self.importedPasswords = importedPasswords
        self.importedStorageProfiles = importedStorageProfiles
        self.hasPendingStartupMigrations = hasPendingStartupMigrations
        self.removedStarterSpaces = removedStarterSpaces
        self.keychainStatus = keychainStatus
        self.sourceEncryptedCookieCount = sourceEncryptedCookieCount
        self.sourceSavedPasswordCount = sourceSavedPasswordCount
        self.decryptedCookies = decryptedCookies
    }
}

/// Pure Swift + SQLite3 browser data migrator (Arc Profiles/Spaces/Nested Folders/Pinned, Chromium Bookmarks/History, Safari Bookmarks).
public enum ArkoNativeImporter {
    private static let arcBuiltinIgnoredItemIds: Set<String> = [
        "thebrowser.company.arcBasicsFolderID",
        "thebrowser.company.arcGettingStarted",
        "thebrowser.company.arcBasics.splitViewID",
        "arcResources",
        "importLoginsAndBookmarks",
        "arcMaxTutorial",
        "browserCompanyYouTube",
        "browserCompanySubstack",
        "arcTwitter"
    ]

    private static let arcIconNameEmojiMap: [String: String] = [
        "planet": "🪐",
        "globe": "🌐",
        "network": "🌐",
        "briefcase": "💼",
        "suitcase": "💼",
        "case": "💼",
        "laptop": "💻",
        "laptopcomputer": "💻",
        "desktopcomputer": "🖥️",
        "display": "🖥️",
        "terminal": "⌨️",
        "code": "💻",
        "chevron": "💻",
        "book": "📚",
        "bookmark": "🔖",
        "graduationcap": "🎓",
        "heart": "❤️",
        "star": "⭐️",
        "sparkles": "✨",
        "wand": "🪄",
        "flame": "🔥",
        "fire": "🔥",
        "bolt": "⚡️",
        "lightning": "⚡️",
        "leaf": "🌿",
        "tree": "🌲",
        "paintbrush": "🎨",
        "palette": "🎨",
        "swatchpalette": "🎨",
        "camera": "📷",
        "photo": "🖼️",
        "music": "🎵",
        "headphones": "🎧",
        "gamecontroller": "🎮",
        "cart": "🛒",
        "bag": "🛍️",
        "creditcard": "💳",
        "chart": "📈",
        "house": "🏠",
        "home": "🏠",
        "person": "👤",
        "folder": "📁",
        "hammer": "🔨",
        "wrench": "🔧",
        "flask": "🔬",
        "atom": "⚛️",
        "airplane": "✈️",
        "moon": "🌙",
        "sun": "☀️",
        "cloud": "☁️"
    ]

    private static let spaceFallbackEmojis = ["🌿", "💼", "🚀", "🎨", "🔬", "⚡️", "📚", "🪐"]

    private static let genericChromiumProfileLabels: Set<String> = [
        "您的 chromium",
        "你的 chromium",
        "your chromium",
        "your chrome",
        "您的 chrome",
        "chromium",
        "chrome",
        "default",
        "default profile",
        "first user",
        "person 1",
        "用户 1",
        "个人资料 1"
    ]

    public static func detectInstalledBrowsers(homeDirectory: String = NSHomeDirectory()) -> [DetectedBrowserCandidate] {
        let fm = FileManager.default
        let appSupport = (homeDirectory as NSString).appendingPathComponent("Library/Application Support")
        let candidates: [(ImportSourceBrowserKind, String)] = [
            (.arc, (appSupport as NSString).appendingPathComponent("Arc")),
            (.chrome, (appSupport as NSString).appendingPathComponent("Google/Chrome")),
            (.brave, (appSupport as NSString).appendingPathComponent("BraveSoftware/Brave-Browser")),
            (.edge, (appSupport as NSString).appendingPathComponent("Microsoft Edge")),
            (.safari, (homeDirectory as NSString).appendingPathComponent("Library/Safari"))
        ]
        return candidates.compactMap { kind, path in
            fm.fileExists(atPath: path) ? DetectedBrowserCandidate(kind: kind, rootPath: path) : nil
        }
    }

    public static let cefMockKeychainPassword = "mock_password"
    private static let pendingMigrationDirName = ".arko_pending_migration"
    private static let maxSingleStorageFileBytes = 96 * 1024 * 1024
    private static let maxSingleIndexedDBOriginBytes = 80 * 1024 * 1024
    private static let maxProfileStorageTotalBytes = 320 * 1024 * 1024

    public static func defaultCefUserDataRoot() -> URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Arko", isDirectory: true)
            .appendingPathComponent("CEFUserData", isDirectory: true)
    }

    /// Mirrors `arko_cef_partition_uses_global_context` + `SanitizePartitionFolder` in `arko_cef_lifecycle.mm` 1:1.
    public static func resolveCefProfileDirectoryName(for partitionId: String) -> String {
        let compactLower = String(
            partitionId.utf8.compactMap { byte -> Character? in
                let ch = Character(UnicodeScalar(byte))
                if ch.isWhitespace { return nil }
                return Character(String(ch).lowercased())
            }
        )
        if compactLower.isEmpty ||
            compactLower == "default" ||
            compactLower == "persist:default" ||
            compactLower == "profile-personal" ||
            compactLower == "persist:profile-personal" {
            return "Default"
        }

        let rawKey = partitionId.isEmpty ? "persist:default" : partitionId
        var sanitized = ""
        sanitized.reserveCapacity(rawKey.utf8.count + 10)
        var fnv: UInt32 = 2_166_136_261
        for byte in rawKey.utf8 {
            fnv ^= UInt32(byte)
            fnv = fnv &* 16_777_619
            let isUpper = byte >= 0x41 && byte <= 0x5A
            let isLower = byte >= 0x61 && byte <= 0x7A
            let isDigit = byte >= 0x30 && byte <= 0x39
            if isUpper {
                sanitized.append(Character(UnicodeScalar(byte + 32)))
            } else if isLower || isDigit || byte == 0x2D || byte == 0x5F { // '-' or '_'
                sanitized.append(Character(UnicodeScalar(byte)))
            } else if byte == 0x3A || byte == 0x20 { // ':' or ' '
                sanitized.append("_")
            }
        }
        if sanitized.isEmpty {
            sanitized = "default_profile"
        }
        return "Profile_\(sanitized)\(String(format: "_%08x", fnv))"
    }

    public static func importFromBrowser(
        _ candidate: DetectedBrowserCandidate,
        into store: ArkoSQLiteStore,
        includeSafeStorageCookies: Bool = false,
        includeSavedPasswords: Bool = false,
        includeSiteStorage: Bool? = nil,
        includeExtensions: Bool = false,
        replaceStarterSpaces: Bool = true,
        onlySessionsAndPasswords: Bool = false,
        explicitSafeStoragePassword: String? = nil,
        cefUserDataRoot: URL? = nil,
        extensionManager: ArkoExtensionManager? = nil,
        isCefPartitionLoaded: (@Sendable (String) -> Bool)? = nil
    ) -> NativeBrowserImportSummary {
        let shouldMigrateStorage = includeSiteStorage ?? includeSafeStorageCookies
        let effectiveCefRoot = resolveEffectiveCefUserDataRoot(explicit: cefUserDataRoot, store: store)
        let resolvedExtMgr: ArkoExtensionManager? = (includeExtensions && !onlySessionsAndPasswords)
            ? resolveExtensionManager(explicit: extensionManager, cefUserDataRoot: cefUserDataRoot, store: store)
            : nil
        switch candidate.kind {
        case .arc:
            return importArcSidebarAndChromiumProfile(
                rootPath: candidate.rootPath,
                into: store,
                includeCookies: includeSafeStorageCookies,
                includePasswords: includeSavedPasswords,
                includeSiteStorage: shouldMigrateStorage,
                replaceStarterSpaces: replaceStarterSpaces,
                onlySessionsAndPasswords: onlySessionsAndPasswords,
                explicitSafeStoragePassword: explicitSafeStoragePassword,
                cefUserDataRoot: effectiveCefRoot,
                extensionManager: resolvedExtMgr,
                isCefPartitionLoaded: isCefPartitionLoaded
            )
        case .chrome, .brave, .edge:
            return importChromiumBrowserProfiles(
                browserKind: candidate.kind,
                userDataDir: candidate.rootPath,
                into: store,
                includeCookies: includeSafeStorageCookies,
                includePasswords: includeSavedPasswords,
                includeSiteStorage: shouldMigrateStorage,
                onlySessionsAndPasswords: onlySessionsAndPasswords,
                explicitSafeStoragePassword: explicitSafeStoragePassword,
                cefUserDataRoot: effectiveCefRoot,
                extensionManager: resolvedExtMgr,
                isCefPartitionLoaded: isCefPartitionLoaded
            )
        case .safari:
            return onlySessionsAndPasswords
                ? NativeBrowserImportSummary()
                : importSafariBookmarks(rootPath: candidate.rootPath, into: store)
        }
    }

    private static func resolveEffectiveCefUserDataRoot(
        explicit: URL?,
        store: ArkoSQLiteStore
    ) -> URL {
        if let explicit {
            return explicit
        }
        let tempBase = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let storePath = store.databaseURL.resolvingSymlinksInPath().standardizedFileURL.path
        if storePath.hasPrefix(tempBase) {
            return store.databaseURL
                .deletingLastPathComponent()
                .appendingPathComponent("CEFUserData", isDirectory: true)
        }
        return defaultCefUserDataRoot()
    }

    private static func resolveExtensionManager(
        explicit: ArkoExtensionManager?,
        cefUserDataRoot: URL?,
        store: ArkoSQLiteStore
    ) -> ArkoExtensionManager {
        if let explicit {
            return explicit
        }
        if let cefUserDataRoot {
            return ArkoExtensionManager(
                extensionsDirectoryURL: cefUserDataRoot.appendingPathComponent("ArkoExtensions", isDirectory: true)
            )
        }
        let tempBase = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let storePath = store.databaseURL.resolvingSymlinksInPath().standardizedFileURL.path
        if storePath.hasPrefix(tempBase) {
            return ArkoExtensionManager(
                extensionsDirectoryURL: store.databaseURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("ArkoExtensions", isDirectory: true)
            )
        }
        return ArkoExtensionManager()
    }

    // MARK: - String, URL & Metadata Sanitizers

    private static func isImportableWebURL(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("https://") || trimmed.lowercased().hasPrefix("http://"),
              let parsed = URL(string: trimmed),
              let host = parsed.host,
              !host.isEmpty
        else {
            return false
        }
        return true
    }

    private static func sanitizeDisplayText(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(raw.utf8.count)
        var inWhitespace = true // trims leading whitespace in one pass without ICU regex compilation!
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0x200B...0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF:
                continue
            default:
                break
            }
            if scalar.properties.isWhitespace {
                if !inWhitespace {
                    out.append(" ")
                    inWhitespace = true
                }
            } else {
                out.append(scalar)
                inWhitespace = false
            }
        }
        var result = String(out)
        if result.hasSuffix(" ") {
            result.removeLast()
        }
        return result
    }

    private static func slugify(_ raw: String) -> String {
        let slug = raw.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return slug.isEmpty ? "default" : slug
    }

    private static func parseSwiftOrderedEntries(_ raw: Any?) -> [(String, [String: Any])] {
        guard let raw else { return [] }
        if let arr = raw as? [Any] {
            if arr.count >= 2, arr[0] is String, arr[1] is [String: Any] {
                var out: [(String, [String: Any])] = []
                var idx = 0
                while idx + 1 < arr.count {
                    if let key = arr[idx] as? String, let val = arr[idx + 1] as? [String: Any] {
                        let body = (val["value"] as? [String: Any]) ?? val
                        out.append((key, body))
                    }
                    idx += 2
                }
                if !out.isEmpty { return out }
            }
            return arr.compactMap { elem in
                guard let dict = elem as? [String: Any] else { return nil }
                if let id = dict["id"] as? String {
                    let body = (dict["value"] as? [String: Any]) ?? dict
                    return (id, body)
                }
                if let val = dict["value"] as? [String: Any], let id = val["id"] as? String {
                    return (id, val)
                }
                return nil
            }
        }
        if let dict = raw as? [String: [String: Any]] {
            return dict.map { ($0.key, $0.value) }
        }
        return []
    }

    private static func extractStringIdSequence(_ raw: Any?) -> [String] {
        guard let raw else { return [] }
        if let wrapper = raw as? [String: Any], let inner = wrapper["value"] {
            return extractStringIdSequence(inner)
        }
        guard let arr = raw as? [Any], !arr.isEmpty else { return [] }

        // Reject alternating `[stringId, dictObj, ...]` Swift Dictionary maps (e.g. `spaceModels`)
        // whose hash-bucket iteration order is NOT visual sidebar Space order.
        if arr.count >= 2, arr[0] is String, arr[1] is [String: Any] {
            return []
        }

        var ids: [String] = []
        for elem in arr {
            if let s = (elem as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                ids.append(s)
            } else if let d = elem as? [String: Any] {
                let candidate = (d["id"] as? String)
                    ?? (d["spaceID"] as? String)
                    ?? ((d["value"] as? [String: Any])?["id"] as? String)
                if let clean = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty {
                    ids.append(clean)
                }
            }
        }
        return ids
    }

    private static func extractAuthoritativeArcSpaceOrder(
        rootJson: [String: Any],
        primaryContainer: [String: Any],
        rootPath: String
    ) -> [String] {
        let sidebar = rootJson["sidebar"] as? [String: Any]
        let firebaseSyncData = (rootJson["firebaseSyncState"] as? [String: Any])?["syncData"] as? [String: Any]
        let sidebarSyncState = rootJson["sidebarSyncState"] as? [String: Any]

        let sidebarSyncContainerVal = ((sidebarSyncState?["container"] as? [String: Any])?["value"] as? [String: Any])

        // Never read `spaceModels` dictionaries, whose Swift hash-bucket order scrambles Arc's sidebar order.
        let candidates: [Any?] = [
            primaryContainer["orderedSpaceIDs"],
            primaryContainer["spacesOrder"],
            primaryContainer["spaceIDs"],
            sidebar?["orderedSpaceIDs"],
            sidebar?["spacesOrder"],
            sidebarSyncContainerVal?["orderedSpaceIDs"],
            firebaseSyncData?["orderedSpaceIDs"],
            sidebarSyncState?["orderedSpaceIDs"]
        ]

        for cand in candidates {
            let seq = extractStringIdSequence(cand)
            if !seq.isEmpty {
                return seq
            }
        }

        let windowsPath = (rootPath as NSString).appendingPathComponent("StorableWindows.json")
        if let data = try? Data(contentsOf: URL(fileURLWithPath: windowsPath)),
           let winObj = try? JSONSerialization.jsonObject(with: data) {
            var foundLists: [[String]] = []
            func walkWin(_ node: Any, depth: Int) {
                guard depth <= 6 else { return }
                if let arr = node as? [Any] {
                    for sub in arr { walkWin(sub, depth: depth + 1) }
                    return
                }
                guard let dict = node as? [String: Any] else { return }
                for key in ["orderedSpaceIDs", "spacesOrder", "spaceIDs"] {
                    let seq = extractStringIdSequence(dict[key])
                    if !seq.isEmpty { foundLists.append(seq) }
                }
                for (_, val) in dict {
                    walkWin(val, depth: depth + 1)
                }
            }
            walkWin(winObj, depth: 0)
            if let richest = foundLists.max(by: { $0.count < $1.count }) {
                return richest
            }
        }

        return []
    }

    private static func resolveArcProfileDir(_ raw: Any?) -> String {
        guard let dict = raw as? [String: Any] else { return "Default" }
        if dict["default"] != nil { return "Default" }
        if let custom = dict["custom"] as? [String: Any] {
            if let sub = custom["_0"] as? [String: Any],
               let dir = (sub["directoryBasename"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !dir.isEmpty {
                return dir
            }
            if let dir = (custom["directoryBasename"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !dir.isEmpty {
                return dir
            }
        }
        if let dir = (dict["directoryBasename"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !dir.isEmpty {
            return dir
        }
        return "Default"
    }

    private static func readChromiumProfileDisplayNames(userDataDir: String) -> [String: String] {
        let localStatePath = (userDataDir as NSString).appendingPathComponent("Local State")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: localStatePath)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profileRoot = json["profile"] as? [String: Any],
              let infoCache = profileRoot["info_cache"] as? [String: Any]
        else {
            return [:]
        }

        var out: [String: String] = [:]
        for (dirName, rawInfo) in infoCache {
            guard let info = rawInfo as? [String: Any] else { continue }
            let rawName = sanitizeDisplayText((info["shortcut_name"] as? String) ?? (info["name"] as? String))
            guard !rawName.isEmpty,
                  !genericChromiumProfileLabels.contains(rawName.lowercased())
            else {
                continue
            }
            out[dirName] = rawName
        }
        return out
    }

    private static func extractArcSpaceThemeHex(_ spDict: [String: Any], fallbackIndex: Int) -> String {
        let presets = ArcSpaceThemeEngine.accentPresets.filter { $0.hex != "#64748B" }
        let fallbackHex = presets.isEmpty ? "#6366F1" : presets[fallbackIndex % presets.count].hex

        let customInfo = spDict["customInfo"] as? [String: Any]
        let windowTheme = customInfo?["windowTheme"] as? [String: Any]
        let primaryPalette = windowTheme?["primaryColorPalette"] as? [String: Any]
        let singleBg = (((((windowTheme?["background"] as? [String: Any])?["single"] as? [String: Any])?["_0"] as? [String: Any])?["style"] as? [String: Any])?["color"] as? [String: Any])?["_0"] as? [String: Any]
        let blendedColor = ((singleBg?["blendedSingleColor"] as? [String: Any])?["_0"] as? [String: Any])?["color"] as? [String: Any]

        let colorDict = (primaryPalette?["midTone"] as? [String: Any])
            ?? (primaryPalette?["shadedLight"] as? [String: Any])
            ?? blendedColor

        if let colorDict,
           let r = colorDict["red"] as? Double,
           let g = colorDict["green"] as? Double,
           let b = colorDict["blue"] as? Double {
            func clampByte(_ v: Double) -> Int {
                let scaled = v <= 1.05 ? v * 255.0 : v
                return max(28, min(225, Int(scaled.rounded())))
            }
            return String(format: "#%02X%02X%02X", clampByte(r), clampByte(g), clampByte(b))
        }
        return fallbackHex
    }

    private static func extractArcSpaceEmoji(_ spDict: [String: Any], title: String, fallbackIndex: Int) -> String {
        if let customInfo = spDict["customInfo"] as? [String: Any],
           let iconType = customInfo["iconType"] as? [String: Any] {
            if let emoji = sanitizeDisplayText((iconType["emoji_v2"] as? String) ?? (iconType["emoji"] as? String)).nilIfEmpty {
                return String(emoji.prefix(4))
            }
            if let iconName = (iconType["icon"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !iconName.isEmpty {
                if let exact = arcIconNameEmojiMap[iconName] {
                    return exact
                }
                if let partial = arcIconNameEmojiMap.first(where: { iconName.contains($0.key) })?.value {
                    return partial
                }
            }
        }

        let lowerTitle = title.lowercased()
        if lowerTitle.contains("personal") || lowerTitle.contains("个人") || lowerTitle.contains("生活") {
            return "🌿"
        }
        if lowerTitle.contains("work") || lowerTitle.contains("工作") || lowerTitle.contains("办公") {
            return "💼"
        }
        if lowerTitle.contains("dev") || lowerTitle.contains("code") || lowerTitle.contains("研发") {
            return "💻"
        }
        if lowerTitle.contains("research") || lowerTitle.contains("调研") || lowerTitle.contains("学习") {
            return "🔬"
        }
        return spaceFallbackEmojis[fallbackIndex % spaceFallbackEmojis.count]
    }

    // MARK: - Arc Sidebar, Profiles, Spaces & Nested Folders Importer

    private struct ExtractedSidebarSubtree {
        var folders: [ArkoTabFolderRecord] = []
        var tabs: [(url: String, title: String, folderId: String?)] = []
    }

    private static func selectPrimaryArcContainer(_ rawContainers: [Any]) -> [String: Any]? {
        var afterGlobalCandidates: [[String: Any]] = []
        for idx in 0..<rawContainers.count {
            guard let cDict = rawContainers[idx] as? [String: Any],
                  cDict["global"] == nil,
                  cDict["littleBrowser"] == nil
            else { continue }
            if idx > 0 {
                let prevIsGlobal = (rawContainers[idx - 1] as? String) == "global"
                    || ((rawContainers[idx - 1] as? [String: Any])?["global"] != nil)
                if prevIsGlobal {
                    afterGlobalCandidates.append(cDict)
                }
            }
        }

        let pool: [[String: Any]]
        if !afterGlobalCandidates.isEmpty {
            pool = afterGlobalCandidates
        } else {
            pool = rawContainers.compactMap { elem in
                guard let d = elem as? [String: Any],
                      d["global"] == nil,
                      d["littleBrowser"] == nil,
                      (d["spaces"] != nil || d["items"] != nil)
                else { return nil }
                return d
            }
        }

        return pool.max { a, b in
            let scoreA = parseSwiftOrderedEntries(a["spaces"]).count * 1000 + parseSwiftOrderedEntries(a["items"]).count
            let scoreB = parseSwiftOrderedEntries(b["spaces"]).count * 1000 + parseSwiftOrderedEntries(b["items"]).count
            return scoreA < scoreB
        }
    }

    private static func importArcSidebarAndChromiumProfile(
        rootPath: String,
        into store: ArkoSQLiteStore,
        includeCookies: Bool = false,
        includePasswords: Bool = false,
        includeSiteStorage: Bool = false,
        replaceStarterSpaces: Bool = true,
        onlySessionsAndPasswords: Bool = false,
        explicitSafeStoragePassword: String? = nil,
        cefUserDataRoot: URL? = nil,
        extensionManager: ArkoExtensionManager? = nil,
        isCefPartitionLoaded: (@Sendable (String) -> Bool)? = nil
    ) -> NativeBrowserImportSummary {
        var summary = NativeBrowserImportSummary()
        let userDataRoot = (rootPath as NSString).appendingPathComponent("User Data")
        let localStateProfileNames = readChromiumProfileDisplayNames(userDataDir: userDataRoot)

        let sidebarPath = (rootPath as NSString).appendingPathComponent("StorableSidebar.json")
        var importedSpaceIds: [String] = []
        var usedProfileDirsOrdered: [String] = []
        var partitionByProfileDir: [String: String] = [:]

        if let data = try? Data(contentsOf: URL(fileURLWithPath: sidebarPath)),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rawContainers = ((root["sidebar"] as? [String: Any])?["containers"] as? [Any]) ?? (root["containers"] as? [Any]),
           let container = selectPrimaryArcContainer(rawContainers) {
            let itemEntries = parseSwiftOrderedEntries(container["items"])
            let rawSpaceEntries = parseSwiftOrderedEntries(container["spaces"])

            var itemsMap: [String: [String: Any]] = [:]
            var childrenByParent: [String: [String]] = [:]
            for (id, item) in itemEntries {
                itemsMap[id] = item
                if let pid = (item["parentID"] as? String) ?? (item["parentId"] as? String), !pid.isEmpty {
                    childrenByParent[pid, default: []].append(id)
                }
            }

            // Trust explicit `childrenIds` whenever the node defines it (even if `[]`), so closed/archived items
            // with stale `parentID` pointers in `StorableSidebar.json` are never resurrected as dirty tabs!
            func orderedChildIds(of nodeId: String, nodeObj: [String: Any]? = nil) -> [String] {
                let obj = nodeObj ?? itemsMap[nodeId]
                if let explicitArr = (obj?["childrenIds"] as? [Any]) ?? (obj?["childrenIDs"] as? [Any]) {
                    return explicitArr
                        .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                }
                return childrenByParent[nodeId] ?? []
            }

            func extractTabInfo(from item: [String: Any]) -> (url: String, title: String)? {
                guard let dataField = item["data"] as? [String: Any],
                      dataField["welcomeToArc"] == nil
                else { return nil }

                if let tabDict = dataField["tab"] as? [String: Any] {
                    let rawURL = (tabDict["savedURL"] as? String)
                        ?? (tabDict["url"] as? String)
                        ?? (tabDict["activeURL"] as? String)
                    if isImportableWebURL(rawURL), let validURL = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines) {
                        let title = sanitizeDisplayText(
                            (item["title"] as? String)
                                ?? (tabDict["savedTitle"] as? String)
                                ?? (tabDict["title"] as? String)
                        )
                        return (validURL, title.isEmpty ? validURL : title)
                    }
                    return nil
                }

                if let easelDict = dataField["easel"] as? [String: Any] {
                    let easelURL = (easelDict["shareURL"] as? String) ?? (easelDict["url"] as? String)
                    if isImportableWebURL(easelURL), let validURL = easelURL?.trimmingCharacters(in: .whitespacesAndNewlines) {
                        let title = sanitizeDisplayText(item["title"] as? String)
                        return (validURL, title.isEmpty ? "Arc Easel" : title)
                    }
                }

                return nil
            }

            let groupPalette = ArkoTabGroupColor.allCases.map(\.hex)

            func collectSubtree(
                nodeId: String,
                parentFolderId: String?,
                inheritedColorHex: String?,
                spaceId: String,
                zone: String,
                allowFolders: Bool,
                visited: inout Set<String>,
                isRoot: Bool,
                rootColorCursor: inout Int,
                folderSortCounter: inout Int
            ) -> ExtractedSidebarSubtree {
                guard !nodeId.isEmpty,
                      !visited.contains(nodeId),
                      !arcBuiltinIgnoredItemIds.contains(nodeId)
                else {
                    return ExtractedSidebarSubtree()
                }
                visited.insert(nodeId)

                let item = itemsMap[nodeId]
                if let item, !isRoot {
                    if (item["data"] as? [String: Any])?["welcomeToArc"] != nil {
                        return ExtractedSidebarSubtree()
                    }
                    if let tabInfo = extractTabInfo(from: item) {
                        return ExtractedSidebarSubtree(
                            folders: [],
                            tabs: [(tabInfo.url, tabInfo.title, parentFolderId)]
                        )
                    }
                }

                var currentFolder: ArkoTabFolderRecord?
                var nextParentFolderId = parentFolderId
                var nextColorHex = inheritedColorHex

                if let item, !isRoot, allowFolders {
                    let dataField = item["data"] as? [String: Any]
                    let isSystemContainer = dataField?["splitView"] != nil
                        || dataField?["itemContainer"] != nil
                        || dataField?["tab"] != nil
                        || dataField?["welcomeToArc"] != nil
                    let childIdsPreview = orderedChildIds(of: nodeId, nodeObj: item)
                    let isUserFolder = !isSystemContainer && (
                        dataField?["list"] != nil
                            || dataField?["liveFolder"] != nil
                            || (sanitizeDisplayText(item["title"] as? String).nilIfEmpty != nil && !childIdsPreview.isEmpty)
                    )
                    if isUserFolder {
                        let fTitle = sanitizeDisplayText(
                            (item["title"] as? String)
                                ?? ((dataField?["list"] as? [String: Any])?["title"] as? String)
                                ?? ((dataField?["liveFolder"] as? [String: Any])?["title"] as? String)
                        )
                        if !fTitle.isEmpty {
                            let resolvedColor: String
                            if let inheritedColorHex {
                                resolvedColor = inheritedColorHex
                            } else {
                                resolvedColor = groupPalette[rootColorCursor % groupPalette.count]
                                rootColorCursor += 1
                            }
                            let detFolderId = "folder-\(spaceId)-\(slugify(nodeId))"
                            let rec = ArkoTabFolderRecord(
                                id: detFolderId,
                                spaceId: spaceId,
                                title: fTitle,
                                colorHex: resolvedColor,
                                isCollapsed: true,
                                sortOrder: folderSortCounter,
                                parentId: parentFolderId,
                                zone: zone,
                                keepEmpty: false
                            )
                            folderSortCounter += 1
                            currentFolder = rec
                            nextParentFolderId = detFolderId
                            nextColorHex = resolvedColor
                        }
                    }
                }

                var childFolders: [ArkoTabFolderRecord] = []
                var childTabs: [(url: String, title: String, folderId: String?)] = []
                for cid in orderedChildIds(of: nodeId, nodeObj: item) {
                    let sub = collectSubtree(
                        nodeId: cid,
                        parentFolderId: nextParentFolderId,
                        inheritedColorHex: nextColorHex,
                        spaceId: spaceId,
                        zone: zone,
                        allowFolders: allowFolders,
                        visited: &visited,
                        isRoot: false,
                        rootColorCursor: &rootColorCursor,
                        folderSortCounter: &folderSortCounter
                    )
                    childFolders.append(contentsOf: sub.folders)
                    childTabs.append(contentsOf: sub.tabs)
                }

                // Drop empty ghost folders that contain zero importable web tabs in their entire subtree
                if let currentFolder {
                    guard !childTabs.isEmpty else {
                        return ExtractedSidebarSubtree()
                    }
                    return ExtractedSidebarSubtree(
                        folders: [currentFolder] + childFolders,
                        tabs: childTabs
                    )
                }

                return ExtractedSidebarSubtree(folders: childFolders, tabs: childTabs)
            }

            // Extract per-Profile Favorites (`topAppsContainerIDs`), deduplicated by URL
            var favoritesByProfile: [String: [(url: String, title: String)]] = [:]
            if let rawTopApps = container["topAppsContainerIDs"] as? [Any] {
                var pendingProfile = "Default"
                for elem in rawTopApps {
                    if elem is [String: Any] {
                        pendingProfile = resolveArcProfileDir(elem)
                    } else if let cid = (elem as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !cid.isEmpty {
                        var visited = Set<String>()
                        var rc = 0
                        var fc = 0
                        let sub = collectSubtree(
                            nodeId: cid,
                            parentFolderId: nil,
                            inheritedColorHex: nil,
                            spaceId: "",
                            zone: "pinned",
                            allowFolders: false,
                            visited: &visited,
                            isRoot: true,
                            rootColorCursor: &rc,
                            folderSortCounter: &fc
                        )
                        if !sub.tabs.isEmpty {
                            var existing = favoritesByProfile[pendingProfile] ?? []
                            var existingCounts: [String: Int] = [:]
                            for item in existing {
                                existingCounts[item.url, default: 0] += 1
                            }
                            var incomingCounts: [String: Int] = [:]
                            for t in sub.tabs {
                                let nextOcc = (incomingCounts[t.url] ?? 0) + 1
                                incomingCounts[t.url] = nextOcc
                                if (existingCounts[t.url] ?? 0) < nextOcc {
                                    existing.append((t.url, t.title))
                                }
                            }
                            favoritesByProfile[pendingProfile] = existing
                        }
                        pendingProfile = "Default"
                    }
                }
            }

            // Filter & order active Spaces strictly by authoritative `orderedSpaceIDs` when available,
            // preventing deleted/zombie/incognito spaces in `StorableSidebar.json` from leaking into Arko!
            let explicitSpaceOrder = extractAuthoritativeArcSpaceOrder(
                rootJson: root,
                primaryContainer: container,
                rootPath: rootPath
            )
            let spaceDictById = Dictionary(rawSpaceEntries, uniquingKeysWith: { first, _ in first })
            let orderedActiveSpaces: [(String, [String: Any])]
            let matchedExplicit = explicitSpaceOrder.compactMap { sid -> (String, [String: Any])? in
                guard let dict = spaceDictById[sid] else { return nil }
                return (sid, dict)
            }
            if !matchedExplicit.isEmpty {
                orderedActiveSpaces = matchedExplicit
            } else {
                var seen = Set<String>()
                orderedActiveSpaces = rawSpaceEntries.filter { seen.insert($0.0).inserted }
            }

            struct PendingArcSpaceImport {
                let rawSpaceId: String
                let cleanSpaceId: String
                let title: String
                let emoji: String
                let themeHex: String
                let profileDir: String
                let profileId: String
                let partitionKey: String
                let favorites: [(url: String, title: String)]
                let pinnedSubtree: ExtractedSidebarSubtree
                let unpinnedSubtree: ExtractedSidebarSubtree
            }

            var pendingSpaces: [PendingArcSpaceImport] = []
            var profilePrimaryMeta: [String: (id: String, name: String, emoji: String, partitionKey: String)] = [:]

            for (rawSpaceId, spDict) in orderedActiveSpaces {
                let rawTitle = sanitizeDisplayText(spDict["title"] as? String)
                let profileDir = resolveArcProfileDir(spDict["profile"])

                var pinnedCid: String?
                var unpinnedCid: String?
                if let cids = spDict["containerIDs"] as? [Any] {
                    var i = 0
                    while i < cids.count {
                        let marker = cids[i]
                        let isPinned = (marker as? String) == "pinned" || ((marker as? [String: Any])?["pinned"] != nil)
                        let isUnpinned = (marker as? String) == "unpinned" || ((marker as? [String: Any])?["unpinned"] != nil)
                        if isPinned, i + 1 < cids.count, let nextStr = cids[i + 1] as? String {
                            pinnedCid = nextStr
                            i += 2
                            continue
                        }
                        if isUnpinned, i + 1 < cids.count, let nextStr = cids[i + 1] as? String {
                            unpinnedCid = nextStr
                            i += 2
                            continue
                        }
                        i += 1
                    }
                } else if let cidDict = spDict["containerIDs"] as? [String: Any] {
                    pinnedCid = cidDict["pinned"] as? String
                    unpinnedCid = cidDict["unpinned"] as? String
                }

                let cleanSpaceId = "arc-\(slugify(rawSpaceId))"
                var rootColorCursor = 0
                var folderSortCounter = 0

                let pinnedSubtree: ExtractedSidebarSubtree = {
                    guard let pinnedCid else { return ExtractedSidebarSubtree() }
                    var visited = Set<String>()
                    return collectSubtree(
                        nodeId: pinnedCid,
                        parentFolderId: nil,
                        inheritedColorHex: nil,
                        spaceId: cleanSpaceId,
                        zone: "pinned",
                        allowFolders: true,
                        visited: &visited,
                        isRoot: true,
                        rootColorCursor: &rootColorCursor,
                        folderSortCounter: &folderSortCounter
                    )
                }()

                let unpinnedSubtree: ExtractedSidebarSubtree = {
                    guard let unpinnedCid else { return ExtractedSidebarSubtree() }
                    var visited = Set<String>()
                    return collectSubtree(
                        nodeId: unpinnedCid,
                        parentFolderId: nil,
                        inheritedColorHex: nil,
                        spaceId: cleanSpaceId,
                        zone: "unpinned",
                        allowFolders: true,
                        visited: &visited,
                        isRoot: true,
                        rootColorCursor: &rootColorCursor,
                        folderSortCounter: &folderSortCounter
                    )
                }()

                // Skip unnamed transient popup / restore spaces that hold no real content
                if rawTitle.isEmpty && pinnedSubtree.tabs.isEmpty && unpinnedSubtree.tabs.isEmpty {
                    continue
                }

                let idx = pendingSpaces.count
                let cleanTitle = rawTitle.isEmpty ? "Space \(idx + 1)" : rawTitle
                let emoji = extractArcSpaceEmoji(spDict, title: cleanTitle, fallbackIndex: idx)
                let themeHex = extractArcSpaceThemeHex(spDict, fallbackIndex: idx)

                let dirSlug = slugify(profileDir)
                let isDefaultProfile = profileDir.caseInsensitiveCompare("Default") == .orderedSame
                let resolvedProfileId = isDefaultProfile ? "profile-personal" : "profile-arc-\(dirSlug)"
                let partitionKey = isDefaultProfile ? "persist:default" : "persist:\(dirSlug)"

                if profilePrimaryMeta[profileDir] == nil {
                    let resolvedProfileName = localStateProfileNames[profileDir] ?? cleanTitle
                    usedProfileDirsOrdered.append(profileDir)
                    partitionByProfileDir[profileDir] = partitionKey
                    profilePrimaryMeta[profileDir] = (
                        id: resolvedProfileId,
                        name: resolvedProfileName,
                        emoji: emoji,
                        partitionKey: partitionKey
                    )
                }

                pendingSpaces.append(
                    PendingArcSpaceImport(
                        rawSpaceId: rawSpaceId,
                        cleanSpaceId: cleanSpaceId,
                        title: cleanTitle,
                        emoji: emoji,
                        themeHex: themeHex,
                        profileDir: profileDir,
                        profileId: resolvedProfileId,
                        partitionKey: partitionKey,
                        favorites: Array((favoritesByProfile[profileDir] ?? []).prefix(24)),
                        pinnedSubtree: pinnedSubtree,
                        unpinnedSubtree: unpinnedSubtree
                    )
                )
            }

            if !pendingSpaces.isEmpty && !onlySessionsAndPasswords {
                // 1. Upsert 1:1 Arc Profiles in exact visual order
                for (pIdx, profDir) in usedProfileDirsOrdered.enumerated() {
                    guard let meta = profilePrimaryMeta[profDir] else { continue }
                    let prof = ArcProfileModel(
                        id: meta.id,
                        name: meta.name,
                        iconEmoji: meta.emoji,
                        partitionKey: meta.partitionKey,
                        incognito: false
                    )
                    store.upsertProfile(prof, sortOrder: pIdx)
                    summary.importedProfiles += 1
                }

                // 2. Remove stale `arc-*` spaces from earlier imports that no longer exist in Arc
                let incomingSpaceIdSet = Set(pendingSpaces.map(\.cleanSpaceId))
                for oldSp in store.loadSpaces() where oldSp.id.hasPrefix("arc-") && !incomingSpaceIdSet.contains(oldSp.id) {
                    store.deleteSpace(id: oldSp.id)
                }

                // 3. Upsert each Arc Space + replace its folders & tabs idempotently
                let baseSortOffset = replaceStarterSpaces ? 0 : store.loadSpaces().filter { !incomingSpaceIdSet.contains($0.id) }.count
                var prefs = store.loadPreferences()

                for (sIdx, spItem) in pendingSpaces.enumerated() {
                    store.clearSpaceTabsAndFolders(spaceId: spItem.cleanSpaceId)

                    let spaceModel = ArcSpaceModel(
                        id: spItem.cleanSpaceId,
                        name: spItem.title,
                        iconEmoji: spItem.emoji,
                        themeHex: spItem.themeHex,
                        profileId: spItem.profileId,
                        profileDirectory: spItem.partitionKey,
                        incognito: false
                    )
                    store.upsertSpace(spaceModel, sortOrder: baseSortOffset + sIdx)
                    importedSpaceIds.append(spItem.cleanSpaceId)
                    summary.importedSpaces += 1

                    let allSpaceFolders = spItem.pinnedSubtree.folders + spItem.unpinnedSubtree.folders
                    for folder in allSpaceFolders {
                        store.upsertTabFolder(folder)
                        summary.importedFolders += 1
                    }

                    var batchTabs: [ArkoTabRecord] = []
                    var sortCounter = 0

                    for (favIdx, fav) in spItem.favorites.enumerated() {
                        batchTabs.append(
                            ArkoTabRecord(
                                id: "tab-\(spItem.cleanSpaceId)-fav-\(favIdx)",
                                spaceId: spItem.cleanSpaceId,
                                tier: .favorites,
                                url: fav.url,
                                pinnedUrl: fav.url,
                                title: fav.title,
                                sortOrder: sortCounter
                            )
                        )
                        sortCounter += 1
                        summary.importedPinnedTabs += 1
                    }

                    var seenPinnedKeys = Set<String>()
                    for (pinIdx, pin) in spItem.pinnedSubtree.tabs.enumerated() {
                        let dedupKey = "\(pin.folderId ?? "__root__")::\(pin.url)"
                        guard seenPinnedKeys.insert(dedupKey).inserted else { continue }
                        batchTabs.append(
                            ArkoTabRecord(
                                id: "tab-\(spItem.cleanSpaceId)-pin-\(pinIdx)",
                                spaceId: spItem.cleanSpaceId,
                                tier: .pinned,
                                folderId: pin.folderId,
                                url: pin.url,
                                pinnedUrl: pin.url,
                                title: pin.title,
                                sortOrder: sortCounter
                            )
                        )
                        sortCounter += 1
                        summary.importedPinnedTabs += 1
                    }

                    let landingId = "tab-\(spItem.cleanSpaceId)-newtab"
                    batchTabs.append(
                        ArkoTabRecord(
                            id: landingId,
                            spaceId: spItem.cleanSpaceId,
                            tier: .today,
                            url: "arko://newtab",
                            title: "New Tab",
                            sortOrder: sortCounter
                        )
                    )
                    sortCounter += 1

                    var seenOpenURLs = Set<String>()
                    for (openIdx, openTab) in spItem.unpinnedSubtree.tabs.prefix(50).enumerated() {
                        guard seenOpenURLs.insert(openTab.url).inserted else { continue }
                        let tid = "tab-\(spItem.cleanSpaceId)-open-\(openIdx)"
                        batchTabs.append(
                            ArkoTabRecord(
                                id: tid,
                                spaceId: spItem.cleanSpaceId,
                                tier: .today,
                                folderId: openTab.folderId,
                                url: openTab.url,
                                pinnedUrl: nil,
                                title: openTab.title,
                                sortOrder: sortCounter
                            )
                        )
                        sortCounter += 1
                    }

                    store.upsertTabsTransaction(batchTabs)
                    prefs.activeTabBySpace[spItem.cleanSpaceId] = landingId
                }

                if replaceStarterSpaces, let firstImported = importedSpaceIds.first {
                    prefs.activeSpaceId = firstImported
                }
                store.savePreferences(prefs)

                if replaceStarterSpaces {
                    summary.removedStarterSpaces = store.pruneUntouchedStarterSpacesAndOrphanProfiles(
                        prioritizeSpaceIds: importedSpaceIds
                    )
                } else {
                    store.pruneOrphanProfiles()
                }
            }
        }

        // 4. Import Bookmarks, History, Safe Storage Cookies, Saved Passwords & Origin Storage across all active Arc profiles
        var profileDirsToScan = usedProfileDirsOrdered
        if profileDirsToScan.isEmpty {
            let discovered = discoverChromiumProfileDirectories(userDataDir: userDataRoot)
            profileDirsToScan = discovered.isEmpty ? ["Default"] : discovered
        }

        let needsSafeStorageKey = includeCookies || includePasswords
        let resolvedPassword: String?
        if needsSafeStorageKey {
            resolvedPassword = explicitSafeStoragePassword ?? readSafeStoragePasswordFromKeychain(for: .arc)
            summary.keychainStatus = (resolvedPassword?.isEmpty == false) ? .authorized : .deniedOrUnavailable
        } else {
            resolvedPassword = nil
            summary.keychainStatus = .notRequested
        }
        let cachedAesKey: Data? = resolvedPassword.flatMap { deriveChromiumSafeStorageKey(password: $0) }
        let targetCefRoot = cefUserDataRoot ?? defaultCefUserDataRoot()
        let partitionLoadedCheck = isCefPartitionLoaded ?? { _ in false }
        var totalSqliteMigratedCookies = 0

        for profDir in profileDirsToScan {
            let fullProfileDir = (userDataRoot as NSString).appendingPathComponent(profDir)
            if !onlySessionsAndPasswords {
                let subSummary = importChromiumSingleProfile(profileDir: fullProfileDir, into: store)
                summary.importedBookmarks += subSummary.importedBookmarks
                summary.importedHistoryItems += subSummary.importedHistoryItems
            }

            let sourceCounts = countEncryptedCredentialsInProfile(profileDir: fullProfileDir)
            summary.sourceEncryptedCookieCount += sourceCounts.encryptedCookies
            summary.sourceSavedPasswordCount += sourceCounts.savedPasswords

            let partition = partitionByProfileDir[profDir]
                ?? (profDir.caseInsensitiveCompare("Default") == .orderedSame ? "persist:default" : "persist:\(slugify(profDir))")
            let isLoadedInCef = partitionLoadedCheck(partition)

            if includeCookies {
                let cookies = extractChromiumCookiesWithKey(
                    aesKey: cachedAesKey,
                    profileDir: fullProfileDir,
                    targetPartitionId: partition
                )
                summary.decryptedCookies.append(contentsOf: cookies)

                if let cachedAesKey {
                    let ckDbOutcome = migrateChromiumCookiesDatabaseForProfile(
                        sourceAesKey: cachedAesKey,
                        sourceProfileDir: fullProfileDir,
                        targetPartitionId: partition,
                        cefUserDataRoot: targetCefRoot,
                        isPartitionLoadedInCef: isLoadedInCef
                    )
                    totalSqliteMigratedCookies += ckDbOutcome.migratedCount
                    if ckDbOutcome.stagedForStartup {
                        summary.hasPendingStartupMigrations = true
                    }
                }
            }

            if includePasswords, let cachedAesKey {
                let pwOutcome = migrateChromiumPasswordsForProfile(
                    sourceAesKey: cachedAesKey,
                    sourceProfileDir: fullProfileDir,
                    targetPartitionId: partition,
                    cefUserDataRoot: targetCefRoot,
                    isPartitionLoadedInCef: isLoadedInCef
                )
                summary.importedPasswords += pwOutcome.migratedCount
                if pwOutcome.stagedForStartup {
                    summary.hasPendingStartupMigrations = true
                }
            }

            if includeSiteStorage {
                let storageOutcome = migrateChromiumSiteStorageForProfile(
                    sourceProfileDir: fullProfileDir,
                    targetPartitionId: partition,
                    cefUserDataRoot: targetCefRoot,
                    isPartitionLoadedInCef: isLoadedInCef
                )
                if storageOutcome.filesCopied > 0 {
                    summary.importedStorageProfiles += 1
                }
                if storageOutcome.stagedForStartup {
                    summary.hasPendingStartupMigrations = true
                }
            }
        }

        if let extensionManager, !onlySessionsAndPasswords {
            var orderedProfileFullPaths: [String] = []
            for profDir in profileDirsToScan {
                let full = (userDataRoot as NSString).appendingPathComponent(profDir)
                if !orderedProfileFullPaths.contains(full) {
                    orderedProfileFullPaths.append(full)
                }
            }
            for profDir in discoverChromiumProfileDirectories(userDataDir: userDataRoot) {
                let full = (userDataRoot as NSString).appendingPathComponent(profDir)
                if !orderedProfileFullPaths.contains(full) {
                    orderedProfileFullPaths.append(full)
                }
            }
            summary.importedExtensions = migrateChromiumExtensions(
                fromProfileDirectories: orderedProfileFullPaths,
                into: extensionManager
            )
        }

        summary.importedCookies = max(summary.decryptedCookies.count, totalSqliteMigratedCookies)
        return summary
    }

    // MARK: - Chromium (Chrome / Brave / Edge) Multi-Profile Bookmarks, History & Cookies Importer

    private static func discoverChromiumProfileDirectories(userDataDir: String) -> [String] {
        let fm = FileManager.default
        let localStatePath = (userDataDir as NSString).appendingPathComponent("Local State")
        if let data = try? Data(contentsOf: URL(fileURLWithPath: localStatePath)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let profileRoot = json["profile"] as? [String: Any],
           let infoCache = profileRoot["info_cache"] as? [String: Any] {
            let dirs = infoCache.keys
                .filter { key in
                    let lower = key.lowercased()
                    guard lower != "system profile", lower != "guest profile" else { return false }
                    let full = (userDataDir as NSString).appendingPathComponent(key)
                    return fm.fileExists(atPath: full)
                }
                .sorted { a, b in
                    if a == "Default" { return true }
                    if b == "Default" { return false }
                    return a.localizedStandardCompare(b) == .orderedAscending
                }
            if !dirs.isEmpty { return dirs }
        }

        let defaultDir = (userDataDir as NSString).appendingPathComponent("Default")
        return fm.fileExists(atPath: defaultDir) ? ["Default"] : []
    }

    private static func importChromiumBrowserProfiles(
        browserKind: ImportSourceBrowserKind,
        userDataDir: String,
        into store: ArkoSQLiteStore,
        includeCookies: Bool,
        includePasswords: Bool = false,
        includeSiteStorage: Bool = false,
        onlySessionsAndPasswords: Bool = false,
        explicitSafeStoragePassword: String? = nil,
        cefUserDataRoot: URL? = nil,
        extensionManager: ArkoExtensionManager? = nil,
        isCefPartitionLoaded: (@Sendable (String) -> Bool)? = nil
    ) -> NativeBrowserImportSummary {
        var summary = NativeBrowserImportSummary()
        let profileDirs = discoverChromiumProfileDirectories(userDataDir: userDataDir)
        let allSpaces = store.loadSpaces()
        let activeSpacePartition = allSpaces.first(where: { $0.id == store.loadPreferences().activeSpaceId })?.profileDirectory
            ?? allSpaces.first?.profileDirectory
            ?? "persist:default"
        let knownPartitions = Set(allSpaces.map(\.profileDirectory))

        let needsSafeStorageKey = includeCookies || includePasswords
        let resolvedPassword: String?
        if needsSafeStorageKey {
            resolvedPassword = explicitSafeStoragePassword ?? readSafeStoragePasswordFromKeychain(for: browserKind)
            summary.keychainStatus = (resolvedPassword?.isEmpty == false) ? .authorized : .deniedOrUnavailable
        } else {
            resolvedPassword = nil
            summary.keychainStatus = .notRequested
        }
        let cachedAesKey: Data? = resolvedPassword.flatMap { deriveChromiumSafeStorageKey(password: $0) }
        let targetCefRoot = cefUserDataRoot ?? defaultCefUserDataRoot()
        let partitionLoadedCheck = isCefPartitionLoaded ?? { _ in false }
        var totalSqliteMigratedCookies = 0

        for profDir in profileDirs {
            let fullPath = (userDataDir as NSString).appendingPathComponent(profDir)
            if !onlySessionsAndPasswords {
                let sub = importChromiumSingleProfile(profileDir: fullPath, into: store)
                summary.importedBookmarks += sub.importedBookmarks
                summary.importedHistoryItems += sub.importedHistoryItems
            }

            let targetPartition = profDir == profileDirs.first
                ? activeSpacePartition
                : (profDir.caseInsensitiveCompare("Default") == .orderedSame ? "persist:default" : "persist:\(slugify(profDir))")
            let shouldMigrateCredentialsForProfile = (profDir == profileDirs.first) || knownPartitions.contains(targetPartition)
            guard shouldMigrateCredentialsForProfile else { continue }

            let sourceCounts = countEncryptedCredentialsInProfile(profileDir: fullPath)
            summary.sourceEncryptedCookieCount += sourceCounts.encryptedCookies
            summary.sourceSavedPasswordCount += sourceCounts.savedPasswords
            let isLoadedInCef = partitionLoadedCheck(targetPartition)

            if includeCookies {
                let cookies = extractChromiumCookiesWithKey(
                    aesKey: cachedAesKey,
                    profileDir: fullPath,
                    targetPartitionId: targetPartition
                )
                summary.decryptedCookies.append(contentsOf: cookies)

                if let cachedAesKey {
                    let ckDbOutcome = migrateChromiumCookiesDatabaseForProfile(
                        sourceAesKey: cachedAesKey,
                        sourceProfileDir: fullPath,
                        targetPartitionId: targetPartition,
                        cefUserDataRoot: targetCefRoot,
                        isPartitionLoadedInCef: isLoadedInCef
                    )
                    totalSqliteMigratedCookies += ckDbOutcome.migratedCount
                    if ckDbOutcome.stagedForStartup {
                        summary.hasPendingStartupMigrations = true
                    }
                }
            }

            if includePasswords, let cachedAesKey {
                let pwOutcome = migrateChromiumPasswordsForProfile(
                    sourceAesKey: cachedAesKey,
                    sourceProfileDir: fullPath,
                    targetPartitionId: targetPartition,
                    cefUserDataRoot: targetCefRoot,
                    isPartitionLoadedInCef: isLoadedInCef
                )
                summary.importedPasswords += pwOutcome.migratedCount
                if pwOutcome.stagedForStartup {
                    summary.hasPendingStartupMigrations = true
                }
            }

            if includeSiteStorage {
                let storageOutcome = migrateChromiumSiteStorageForProfile(
                    sourceProfileDir: fullPath,
                    targetPartitionId: targetPartition,
                    cefUserDataRoot: targetCefRoot,
                    isPartitionLoadedInCef: isLoadedInCef
                )
                if storageOutcome.filesCopied > 0 {
                    summary.importedStorageProfiles += 1
                }
                if storageOutcome.stagedForStartup {
                    summary.hasPendingStartupMigrations = true
                }
            }
        }

        if let extensionManager, !onlySessionsAndPasswords {
            let fullProfilePaths = profileDirs.map { (userDataDir as NSString).appendingPathComponent($0) }
            summary.importedExtensions = migrateChromiumExtensions(
                fromProfileDirectories: fullProfilePaths,
                into: extensionManager
            )
        }

        summary.importedCookies = max(summary.decryptedCookies.count, totalSqliteMigratedCookies)
        return summary
    }

    private static func copySQLiteWithWALSidecars(at sourcePath: String) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourcePath) else { return nil }
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("arko-sqlite-imp-\(UUID().uuidString)", isDirectory: true)
        guard (try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)) != nil else { return nil }
        let baseName = (sourcePath as NSString).lastPathComponent
        let destURL = tmpDir.appendingPathComponent(baseName)
        guard (try? fm.copyItem(atPath: sourcePath, toPath: destURL.path)) != nil else {
            try? fm.removeItem(at: tmpDir)
            return nil
        }
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecarSrc = sourcePath + suffix
            if fm.fileExists(atPath: sidecarSrc) {
                try? fm.copyItem(atPath: sidecarSrc, toPath: destURL.path + suffix)
            }
        }
        return destURL
    }

    private static func importChromiumSingleProfile(
        profileDir: String,
        into store: ArkoSQLiteStore
    ) -> NativeBrowserImportSummary {
        var summary = NativeBrowserImportSummary()
        let fm = FileManager.default
        let bookmarksPath = (profileDir as NSString).appendingPathComponent("Bookmarks")
        if fm.fileExists(atPath: bookmarksPath),
           let data = try? Data(contentsOf: URL(fileURLWithPath: bookmarksPath)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let roots = json["roots"] as? [String: Any] {
            var seenBookmarkURLs = Set<String>()
            var batchBookmarks: [ArkoBookmarkRecord] = []
            func walkNode(_ node: Any) {
                guard let dict = node as? [String: Any] else { return }
                if let type = dict["type"] as? String, type == "url",
                   let rawURL = dict["url"] as? String,
                   isImportableWebURL(rawURL) {
                    let cleanURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    if seenBookmarkURLs.insert(cleanURL).inserted {
                        let name = sanitizeDisplayText(dict["name"] as? String).nilIfEmpty ?? cleanURL
                        batchBookmarks.append(ArkoBookmarkRecord(url: cleanURL, title: name))
                        summary.importedBookmarks += 1
                    }
                }
                if let children = dict["children"] as? [Any] {
                    for ch in children { walkNode(ch) }
                }
            }
            for (_, rootVal) in roots {
                walkNode(rootVal)
            }
            if !batchBookmarks.isEmpty {
                store.upsertBookmarksTransaction(batchBookmarks)
            }
        }

        let historyPath = (profileDir as NSString).appendingPathComponent("History")
        if let tmpCopy = copySQLiteWithWALSidecars(at: historyPath) {
            defer { try? fm.removeItem(at: tmpCopy.deletingLastPathComponent()) }
            var db: OpaquePointer?
            if sqlite3_open_v2(tmpCopy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                var stmt: OpaquePointer?
                let sql = """
                SELECT url, title, visit_count
                FROM urls
                WHERE hidden = 0 AND (url LIKE 'https://%' OR url LIKE 'http://%')
                ORDER BY last_visit_time DESC
                LIMIT 500;
                """
                var batchVisits: [(url: String, title: String, visitCount: Int)] = []
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let url = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                        let rawTitle = sqlite3_column_text(stmt, 1).map { String(cString: $0) }
                        let visits = Int(sqlite3_column_int(stmt, 2))
                        if isImportableWebURL(url) {
                            let cleanTitle = sanitizeDisplayText(rawTitle).nilIfEmpty ?? url
                            batchVisits.append((url: url, title: cleanTitle, visitCount: max(1, visits)))
                            summary.importedHistoryItems += 1
                        }
                    }
                }
                sqlite3_finalize(stmt)
                if !batchVisits.isEmpty {
                    store.recordHistoryVisitsTransaction(batchVisits)
                }
            }
            if let db { sqlite3_close(db) }
        }

        return summary
    }

    private static func importSafariBookmarks(
        rootPath: String,
        into store: ArkoSQLiteStore
    ) -> NativeBrowserImportSummary {
        var summary = NativeBrowserImportSummary()
        let plistPath = (rootPath as NSString).appendingPathComponent("Bookmarks.plist")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else {
            return summary
        }

        var seenURLs = Set<String>()
        var batchBookmarks: [ArkoBookmarkRecord] = []
        func walkSafari(_ dict: [String: Any]) {
            // Skip Safari's internal Reading List / History proxy folders if empty or non-http
            if let rawURL = dict["URLString"] as? String, isImportableWebURL(rawURL) {
                let cleanURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
                if seenURLs.insert(cleanURL).inserted {
                    let uriDict = dict["URIDictionary"] as? [String: Any]
                    let title = sanitizeDisplayText((uriDict?["title"] as? String) ?? (dict["Title"] as? String)).nilIfEmpty ?? cleanURL
                    batchBookmarks.append(ArkoBookmarkRecord(url: cleanURL, title: title))
                    summary.importedBookmarks += 1
                }
            }
            if let children = dict["Children"] as? [[String: Any]] {
                for ch in children { walkSafari(ch) }
            }
        }
        walkSafari(plist)
        if !batchBookmarks.isEmpty {
            store.upsertBookmarksTransaction(batchBookmarks)
        }
        return summary
    }

    // MARK: - Chromium v10 AES-128-CBC Cookie, Saved Password & Origin Storage Migrator

    private static func keychainServiceName(for kind: ImportSourceBrowserKind) -> (service: String, account: String)? {
        switch kind {
        case .arc: return ("Arc Safe Storage", "Arc")
        case .chrome: return ("Chrome Safe Storage", "Chrome")
        case .brave: return ("Brave Safe Storage", "Brave")
        case .edge: return ("Microsoft Edge Safe Storage", "Microsoft Edge")
        case .safari: return nil
        }
    }

    /// Derives the 16-byte AES-128-CBC key from a Chromium Safe Storage password using PBKDF2-HMAC-SHA1 (salt="saltysalt", iterations=1003).
    public static func deriveChromiumSafeStorageKey(password: String) -> Data? {
        guard let pwData = password.data(using: .utf8) else { return nil }
        let salt = Array("saltysalt".utf8)
        var derived = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let status = pwData.withUnsafeBytes { pwRaw -> Int32 in
            guard let pwBase = pwRaw.bindMemory(to: Int8.self).baseAddress else { return Int32(kCCParamError) }
            return CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                pwBase,
                pwData.count,
                salt,
                salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                1003,
                &derived,
                kCCKeySizeAES128
            )
        }
        return status == kCCSuccess ? Data(derived) : nil
    }

    /// Encrypts a UTF-8 string into Chromium macOS `v10` AES-128-CBC format (with optional 32-byte `SHA256(hostKey)` prefix for Cookies DB v24+).
    public static func encryptChromiumV10Value(
        _ plaintext: String,
        aesKey16: Data,
        hostKeyForDigestPrefix: String? = nil
    ) -> Data? {
        guard aesKey16.count == kCCKeySizeAES128 else { return nil }
        var plainPayload = Data()
        if let hostKey = hostKeyForDigestPrefix {
            let digest = SHA256.hash(data: Data(hostKey.utf8))
            plainPayload.append(contentsOf: digest)
        }
        plainPayload.append(Data(plaintext.utf8))

        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128) // 16 ASCII spaces
        var outBuf = [UInt8](repeating: 0, count: plainPayload.count + kCCBlockSizeAES128 * 2)
        var outMoved: size_t = 0

        let cryptStatus = aesKey16.withUnsafeBytes { keyBytes -> CCCryptorStatus in
            plainPayload.withUnsafeBytes { dataBytes -> CCCryptorStatus in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES128),
                    CCOptions(kCCOptionPKCS7Padding),
                    keyBytes.baseAddress,
                    kCCKeySizeAES128,
                    iv,
                    dataBytes.baseAddress,
                    plainPayload.count,
                    &outBuf,
                    outBuf.count,
                    &outMoved
                )
            }
        }
        guard cryptStatus == kCCSuccess, outMoved > 0 else { return nil }
        var encoded = Data("v10".utf8)
        encoded.append(contentsOf: outBuf.prefix(outMoved))
        return encoded
    }

    /// Decrypts a Chromium macOS `v10`/`v11` encrypted value (verifies and strips optional 32-byte `SHA256(host_key)` prefix in Chromium 130+ Cookies).
    public static func decryptChromiumV10Value(
        _ encrypted: Data,
        aesKey16: Data,
        stripHostDigestPrefix: Bool = false,
        expectedHostKey: String? = nil
    ) -> String? {
        guard encrypted.count > 3,
              aesKey16.count == kCCKeySizeAES128
        else { return nil }
        let prefix = encrypted.prefix(3)
        guard prefix == Data("v10".utf8) || prefix == Data("v11".utf8) else { return nil }

        let cipherPayload = encrypted.dropFirst(3)
        guard !cipherPayload.isEmpty, cipherPayload.count % kCCBlockSizeAES128 == 0 else { return nil }

        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128) // 16 ASCII spaces
        var outBuf = [UInt8](repeating: 0, count: cipherPayload.count + kCCBlockSizeAES128)
        var outMoved: size_t = 0

        let cryptStatus = aesKey16.withUnsafeBytes { keyBytes -> CCCryptorStatus in
            cipherPayload.withUnsafeBytes { dataBytes -> CCCryptorStatus in
                CCCrypt(
                    CCOperation(kCCDecrypt),
                    CCAlgorithm(kCCAlgorithmAES128),
                    CCOptions(kCCOptionPKCS7Padding),
                    keyBytes.baseAddress,
                    kCCKeySizeAES128,
                    iv,
                    dataBytes.baseAddress,
                    cipherPayload.count,
                    &outBuf,
                    outBuf.count,
                    &outMoved
                )
            }
        }
        guard cryptStatus == kCCSuccess, outMoved >= 0 else { return nil }

        var payload = Data(outBuf.prefix(outMoved))
        if let expectedHostKey, payload.count >= 32 {
            let expectedDigest = Data(SHA256.hash(data: Data(expectedHostKey.utf8)))
            if payload.prefix(32) == expectedDigest || stripHostDigestPrefix {
                payload = Data(payload.dropFirst(32))
            }
        } else if stripHostDigestPrefix && payload.count >= 32 {
            payload = Data(payload.dropFirst(32))
        }

        if let decoded = String(data: payload, encoding: .utf8) {
            return decoded
        }
        if !stripHostDigestPrefix, expectedHostKey == nil, payload.count >= 32,
           let stripped = String(data: payload.dropFirst(32), encoding: .utf8) {
            return stripped
        }
        return nil
    }

    private static func containsForbiddenCookieControlBytes(_ value: String) -> Bool {
        for byte in value.utf8 {
            if byte <= 0x08 || byte == 0x0A || byte == 0x0B || byte == 0x0C || byte == 0x0D || (byte >= 0x0E && byte <= 0x1F) || byte == 0x7F || byte == 0x3B {
                return true
            }
        }
        return false
    }

    private static func readSafeStoragePasswordFromKeychain(for kind: ImportSourceBrowserKind) -> String? {
        guard let spec = keychainServiceName(for: kind) else { return nil }
        let serviceCandidates: [String]
        switch kind {
        case .chrome:
            serviceCandidates = ["Chrome Safe Storage", "Google Chrome Safe Storage", "Chromium Safe Storage"]
        case .brave:
            serviceCandidates = ["Brave Safe Storage", "Chromium Safe Storage"]
        case .edge:
            serviceCandidates = ["Microsoft Edge Safe Storage", "Chromium Safe Storage"]
        case .arc:
            serviceCandidates = [spec.service]
        case .safari:
            return nil
        }

        // Tier 1: Zero-prompt silent check (`kSecUseAuthenticationUISkip`) in case this binary is already in the item's ACL.
        for service in serviceCandidates {
            let silentQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
                kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip
            ]
            var item: CFTypeRef?
            let status = SecItemCopyMatching(silentQuery as CFDictionary, &item)
            if status == errSecSuccess,
               let data = item as? Data,
               let pw = String(data: data, encoding: .utf8),
               !pw.isEmpty {
                return pw
            }
        }

        // Tier 2: Apple-signed `/usr/bin/security` CLI — immune to ad-hoc `.app` CDHash churn across builds
        // and reliably surfaces a single standard macOS Keychain authorization prompt even from background actor threads.
        let securityBinary = "/usr/bin/security"
        if FileManager.default.isExecutableFile(atPath: securityBinary) {
            for service in serviceCandidates {
                let attempts: [[String]] = [
                    ["find-generic-password", "-w", "-s", service, "-a", spec.account],
                    ["find-generic-password", "-w", "-s", service]
                ]
                var serviceNotFound = false
                for (attemptIdx, args) in attempts.enumerated() {
                    if attemptIdx > 0 && !serviceNotFound {
                        break
                    }
                    let result = runSecurityFindGenericPassword(binaryPath: securityBinary, arguments: args)
                    if let secret = result.secret, !secret.isEmpty {
                        return secret
                    }
                    if result.userCanceledOrDenied {
                        return nil
                    }
                    // Exit code 44 = `errSecItemNotFound` (account mismatch -> retry without `-a`, or try next service)
                    serviceNotFound = (result.exitCode == 44)
                }
            }
        }

        // Tier 3: Interactive `SecItemCopyMatching` fallback (single attempt per existing service, stopping immediately on user cancel).
        for service in serviceCandidates {
            let interactiveQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var item: CFTypeRef?
            let status = SecItemCopyMatching(interactiveQuery as CFDictionary, &item)
            if status == errSecSuccess,
               let data = item as? Data,
               let pw = String(data: data, encoding: .utf8),
               !pw.isEmpty {
                return pw
            }
            if status == errSecUserCanceled || status == errSecAuthFailed {
                return nil
            }
        }
        return nil
    }

    private static func runSecurityFindGenericPassword(
        binaryPath: String,
        arguments: [String]
    ) -> (secret: String?, exitCode: Int32, userCanceledOrDenied: Bool) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return (nil, -1, false)
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        let code = proc.terminationStatus
        if code == 0 {
            let secret = String(data: outData, encoding: .utf8)?
                .trimmingCharacters(in: CharacterSet.newlines)
            return (secret, 0, false)
        }
        let errLower = (String(data: errData, encoding: .utf8) ?? "").lowercased()
        let denied = code == 128
            || code == 36
            || errLower.contains("user canceled")
            || errLower.contains("errsecusercanceled")
            || errLower.contains("authfailed")
            || errLower.contains("not allowed")
        return (nil, code, denied)
    }

    private static func countEncryptedCredentialsInProfile(
        profileDir: String
    ) -> (encryptedCookies: Int, savedPasswords: Int) {
        let fm = FileManager.default
        let winToUnixMicros: Int64 = 11_644_473_600_000_000
        let nowChromiumMicros = (Int64(Date().timeIntervalSince1970 * 1000.0) * 1000) + winToUnixMicros

        var cookieCount = 0
        if let cookiesPath = resolveChromiumCookiesDatabasePath(in: profileDir),
           let tmpCopy = copySQLiteWithWALSidecars(at: cookiesPath) {
            defer { try? fm.removeItem(at: tmpCopy.deletingLastPathComponent()) }
            var db: OpaquePointer?
            if sqlite3_open_v2(tmpCopy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                let cols = sqliteTableColumns(db: db, table: "cookies")
                let hasExpExpr = cols.contains("has_expires") ? "has_expires" : "(CASE WHEN expires_utc > 0 THEN 1 ELSE 0 END)"
                let sql = "SELECT COUNT(*) FROM cookies WHERE length(encrypted_value) > 3 AND (\(hasExpExpr) = 0 OR expires_utc = 0 OR expires_utc > \(nowChromiumMicros));"
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW {
                    cookieCount = Int(sqlite3_column_int(stmt, 0))
                }
                sqlite3_finalize(stmt)
            }
            if let db { sqlite3_close(db) }
        }

        var passwordCount = 0
        for fileName in ["Login Data", "Login Data For Account"] {
            let loginPath = (profileDir as NSString).appendingPathComponent(fileName)
            guard fm.fileExists(atPath: loginPath),
                  let tmpCopy = copySQLiteWithWALSidecars(at: loginPath)
            else { continue }
            defer { try? fm.removeItem(at: tmpCopy.deletingLastPathComponent()) }
            var db: OpaquePointer?
            if sqlite3_open_v2(tmpCopy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                let cols = sqliteTableColumns(db: db, table: "logins")
                if cols.contains("password_value") {
                    let blExpr = cols.contains("blacklisted_by_user") ? "COALESCE(blacklisted_by_user, 0) = 0" : "1 = 1"
                    let sql = "SELECT COUNT(*) FROM logins WHERE length(password_value) > 0 AND \(blExpr);"
                    var stmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW {
                        passwordCount += Int(sqlite3_column_int(stmt, 0))
                    }
                    sqlite3_finalize(stmt)
                }
            }
            if let db { sqlite3_close(db) }
        }
        return (cookieCount, passwordCount)
    }

    /// Fast read-only inspection of live & staged Saved Passwords and Cookies per Arko Profile partition.
    public static func inspectCefProfileCredentialStats(
        for partitions: [String],
        cefUserDataRoot: URL? = nil
    ) -> [String: CefProfileCredentialStats] {
        let fm = FileManager.default
        let rootURL = cefUserDataRoot ?? defaultCefUserDataRoot()
        let pendingRoot = rootURL.appendingPathComponent(pendingMigrationDirName, isDirectory: true)

        func countRows(at dbPath: String, table: String, whereClause: String) -> Int {
            guard fm.fileExists(atPath: dbPath),
                  let tmp = copySQLiteWithWALSidecars(at: dbPath)
            else { return 0 }
            defer { try? fm.removeItem(at: tmp.deletingLastPathComponent()) }
            var db: OpaquePointer?
            guard sqlite3_open_v2(tmp.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                if let db { sqlite3_close(db) }
                return 0
            }
            defer { if let db { sqlite3_close(db) } }
            var count = 0
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(table) WHERE \(whereClause);", -1, &stmt, nil) == SQLITE_OK,
               sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int(stmt, 0))
            }
            sqlite3_finalize(stmt)
            return count
        }

        var result: [String: CefProfileCredentialStats] = [:]
        for part in Set(partitions) {
            let dirName = resolveCefProfileDirectoryName(for: part)
            let liveDir = rootURL.appendingPathComponent(dirName, isDirectory: true)
            let stagedDir = pendingRoot.appendingPathComponent(dirName, isDirectory: true)

            let livePw = countRows(
                at: liveDir.appendingPathComponent("Login Data").path,
                table: "logins",
                whereClause: "COALESCE(blacklisted_by_user, 0) = 0 AND length(password_value) > 0"
            )
            let stagedPw = countRows(
                at: stagedDir.appendingPathComponent("Login Data.staged").path,
                table: "logins",
                whereClause: "COALESCE(blacklisted_by_user, 0) = 0 AND length(password_value) > 0"
            )
            let liveCookiesPath = resolveChromiumCookiesDatabasePath(in: liveDir.path)
                ?? liveDir.appendingPathComponent("Cookies").path
            let liveCk = countRows(at: liveCookiesPath, table: "cookies", whereClause: "1 = 1")
            let stagedCk = countRows(
                at: stagedDir.appendingPathComponent("Cookies.staged").path,
                table: "cookies",
                whereClause: "1 = 1"
            )

            result[part] = CefProfileCredentialStats(
                partitionId: part,
                livePasswords: livePw,
                stagedPasswords: stagedPw,
                liveCookies: liveCk,
                stagedCookies: stagedCk
            )
        }
        return result
    }

    private static func resolveChromiumCookiesDatabasePath(in profileDir: String) -> String? {
        let fm = FileManager.default
        let netCookies = (profileDir as NSString).appendingPathComponent("Network/Cookies")
        let rootCookies = (profileDir as NSString).appendingPathComponent("Cookies")
        let hasNet = fm.fileExists(atPath: netCookies)
        let hasRoot = fm.fileExists(atPath: rootCookies)
        if hasNet && hasRoot {
            let netDate = (try? fm.attributesOfItem(atPath: netCookies)[.modificationDate] as? Date) ?? .distantPast
            let rootDate = (try? fm.attributesOfItem(atPath: rootCookies)[.modificationDate] as? Date) ?? .distantPast
            return netDate >= rootDate ? netCookies : rootCookies
        }
        if hasNet { return netCookies }
        if hasRoot { return rootCookies }
        return nil
    }

    private static func mapChromiumSameSite(_ rawSameSite: Int32, isSecure: Bool) -> (cefSameSite: Int32, effectiveSecure: Bool) {
        switch rawSameSite {
        case 0: // NO_RESTRICTION (`SameSite=None` requires `Secure`)
            return (1, true)
        case 1: // LAX_MODE
            return (2, isSecure)
        case 2: // STRICT_MODE
            return (3, isSecure)
        default: // UNSPECIFIED (-1)
            return (0, isSecure)
        }
    }

    private static func extractChromiumCookiesWithKey(
        aesKey: Data?,
        profileDir: String,
        targetPartitionId: String
    ) -> [DecryptedChromiumCookie] {
        let fm = FileManager.default
        guard let cookiesDbPath = resolveChromiumCookiesDatabasePath(in: profileDir),
              let tmpCopy = copySQLiteWithWALSidecars(at: cookiesDbPath)
        else {
            return []
        }
        defer { try? fm.removeItem(at: tmpCopy.deletingLastPathComponent()) }

        var db: OpaquePointer?
        guard sqlite3_open_v2(tmpCopy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        defer { if let db { sqlite3_close(db) } }

        var metaVersion = 0
        var metaStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key = 'version' LIMIT 1;", -1, &metaStmt, nil) == SQLITE_OK {
            if sqlite3_step(metaStmt) == SQLITE_ROW, let cTxt = sqlite3_column_text(metaStmt, 0) {
                metaVersion = Int(String(cString: cTxt)) ?? 0
            }
        }
        sqlite3_finalize(metaStmt)
        let hasHostDigestPrefix = metaVersion >= 24

        let winToUnixMicros: Int64 = 11_644_473_600_000_000
        let nowEpochMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let nowChromiumMicros = (nowEpochMs * 1000) + winToUnixMicros
        let maxPersistentExpiresMs = nowEpochMs + (400 * 86_400_000) // Chromium RFC 6265bis 400-day cap

        // Check optional columns (`has_expires`, `is_persistent`, `samesite`) for schema resilience across Chromium versions
        var availableCols = Set<String>()
        var colStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(cookies);", -1, &colStmt, nil) == SQLITE_OK {
            while sqlite3_step(colStmt) == SQLITE_ROW {
                if let cName = sqlite3_column_text(colStmt, 1) {
                    availableCols.insert(String(cString: cName).lowercased())
                }
            }
        }
        sqlite3_finalize(colStmt)

        let hasExpiresExpr = availableCols.contains("has_expires") ? "has_expires" : "(CASE WHEN expires_utc > 0 THEN 1 ELSE 0 END)"
        let isPersistentExpr = availableCols.contains("is_persistent") ? "is_persistent" : hasExpiresExpr
        let sameSiteExpr = availableCols.contains("samesite") ? "samesite" : "-1"
        let sourceSchemeExpr = availableCols.contains("source_scheme") ? "source_scheme" : "0"

        let sql = """
        SELECT host_key, name, value, encrypted_value, path, is_secure, is_httponly, expires_utc,
               \(hasExpiresExpr), \(isPersistentExpr), \(sameSiteExpr), \(sourceSchemeExpr)
        FROM cookies
        WHERE (\(hasExpiresExpr) = 0 OR expires_utc = 0 OR expires_utc > \(nowChromiumMicros))
        ORDER BY last_access_utc DESC
        LIMIT 12000;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        var out: [DecryptedChromiumCookie] = []
        out.reserveCapacity(512)

        while sqlite3_step(stmt) == SQLITE_ROW {
            let hostKey = (sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let plainVal = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            let rawPath = (sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? "/")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawSecure = sqlite3_column_int(stmt, 5) != 0
            let httpOnly = sqlite3_column_int(stmt, 6) != 0
            let expiresUtc = sqlite3_column_int64(stmt, 7)
            let hasExpires = sqlite3_column_int(stmt, 8) != 0
            let isPersistent = sqlite3_column_int(stmt, 9) != 0
            let rawSameSite = sqlite3_column_int(stmt, 10)
            let rawSourceScheme = sqlite3_column_int(stmt, 11)

            guard !hostKey.isEmpty, !name.isEmpty else { continue }
            let cleanHost = hostKey.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !cleanHost.isEmpty else { continue }

            var resolvedValue: String? = plainVal.isEmpty ? nil : plainVal
            let blobLen = Int(sqlite3_column_bytes(stmt, 3))
            if resolvedValue == nil {
                if blobLen > 3, let aesKey, let blobBytes = sqlite3_column_blob(stmt, 3) {
                    let encData = Data(bytes: blobBytes, count: blobLen)
                    resolvedValue = decryptChromiumV10Value(
                        encData,
                        aesKey16: aesKey,
                        stripHostDigestPrefix: hasHostDigestPrefix,
                        expectedHostKey: hostKey
                    )
                } else if blobLen == 0 {
                    resolvedValue = ""
                }
            }
            guard let finalValue = resolvedValue,
                  !containsForbiddenCookieControlBytes(finalValue)
            else { continue }

            let isHostPrefixed = name.hasPrefix("__Host-")
            let isSecurePrefixed = name.hasPrefix("__Secure-")
            let baseSecure = rawSecure || isHostPrefixed || isSecurePrefixed
            let (cefSameSite, effectiveSecure) = mapChromiumSameSite(rawSameSite, isSecure: baseSecure)

            var expiresMs: Int64 = 0
            if hasExpires && isPersistent && expiresUtc > winToUnixMicros {
                let rawMs = (expiresUtc - winToUnixMicros) / 1000
                if rawMs <= nowEpochMs + 5_000 {
                    continue
                }
                expiresMs = min(rawMs, maxPersistentExpiresMs)
            }

            let normalizedPath: String
            if isHostPrefixed {
                normalizedPath = "/"
            } else if rawPath.isEmpty {
                normalizedPath = "/"
            } else {
                normalizedPath = rawPath.hasPrefix("/") ? rawPath : "/" + rawPath
            }

            // RFC 6265bis & CEF `CefCookieManager::SetCookie`:
            // Host-only cookies (no leading dot) and `__Host-*` cookies MUST pass an empty `domain` attribute!
            let domainAttribute = (!isHostPrefixed && hostKey.hasPrefix(".")) ? hostKey : ""
            // Preserve `source_scheme == 2` (`https`) even on non-Secure cookies so Chromium M156 HSTS / StrictSecureCookies accepts them.
            let scheme = (effectiveSecure || rawSourceScheme == 2) ? "https" : "http"
            let url = "\(scheme)://\(cleanHost)\(normalizedPath)"

            out.append(
                DecryptedChromiumCookie(
                    partitionId: targetPartitionId,
                    url: url,
                    name: name,
                    value: finalValue,
                    domain: domainAttribute,
                    host: cleanHost,
                    path: normalizedPath,
                    isSecure: effectiveSecure,
                    isHttpOnly: httpOnly,
                    sameSite: cefSameSite,
                    expiresEpochMs: expiresMs
                )
            )
        }
        return out
    }

    // MARK: - Chromium `Login Data` / `Login Data For Account` Password Store Migrator

    private struct ExtractedChromiumLoginRow {
        let originUrl: String
        let actionUrl: String
        let usernameElement: String
        let usernameValue: String
        let passwordElement: String
        let reencryptedPasswordBlob: Data
        let submitElement: String
        let signonRealm: String
        let dateCreated: Int64
        let blacklistedByUser: Int32
        let scheme: Int32
        let passwordType: Int32
        let timesUsed: Int32
        let formData: Data
        let displayName: String
        let iconUrl: String
        let federationUrl: String
        let skipZeroClick: Int32
        let dateLastUsed: Int64
        let datePasswordModified: Int64

        var uniqueKey: String {
            "\(originUrl)\u{1F}\(usernameElement)\u{1F}\(usernameValue)\u{1F}\(passwordElement)\u{1F}\(signonRealm)"
        }
    }

    private static func sqliteTableColumns(db: OpaquePointer?, table: String) -> Set<String> {
        var cols = Set<String>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cTxt = sqlite3_column_text(stmt, 1) {
                    cols.insert(String(cString: cTxt).lowercased())
                }
            }
        }
        sqlite3_finalize(stmt)
        return cols
    }

    private static func readLoginRowsFromDatabase(
        at sourceDbPath: String,
        sourceAesKey: Data?,
        targetCefAesKey: Data,
        alreadyEncryptedForTarget: Bool = false
    ) -> (rows: [ExtractedChromiumLoginRow], templateTempDbURL: URL?) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceDbPath),
              let tmpCopy = copySQLiteWithWALSidecars(at: sourceDbPath)
        else {
            return ([], nil)
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(tmpCopy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            try? fm.removeItem(at: tmpCopy.deletingLastPathComponent())
            return ([], nil)
        }
        defer { if let db { sqlite3_close(db) } }

        let cols = sqliteTableColumns(db: db, table: "logins")
        guard cols.contains("origin_url"), cols.contains("password_value"), cols.contains("signon_realm") else {
            try? fm.removeItem(at: tmpCopy.deletingLastPathComponent())
            return ([], nil)
        }

        func colOr(_ name: String, fallback: String) -> String {
            cols.contains(name) ? name : fallback
        }

        let sql = """
        SELECT
            origin_url,
            \(colOr("action_url", fallback: "''")),
            \(colOr("username_element", fallback: "''")),
            \(colOr("username_value", fallback: "''")),
            \(colOr("password_element", fallback: "''")),
            password_value,
            \(colOr("submit_element", fallback: "''")),
            signon_realm,
            \(colOr("date_created", fallback: "0")),
            \(colOr("blacklisted_by_user", fallback: "0")),
            \(colOr("scheme", fallback: "0")),
            \(colOr("password_type", fallback: "0")),
            \(colOr("times_used", fallback: "1")),
            \(colOr("form_data", fallback: "X''")),
            \(colOr("display_name", fallback: "''")),
            \(colOr("icon_url", fallback: "''")),
            \(colOr("federation_url", fallback: "''")),
            \(colOr("skip_zero_click", fallback: "0")),
            \(colOr("date_last_used", fallback: "0")),
            \(colOr("date_password_modified", fallback: "0"))
        FROM logins
        WHERE COALESCE(\(colOr("blacklisted_by_user", fallback: "0")), 0) = 0;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            try? fm.removeItem(at: tmpCopy.deletingLastPathComponent())
            return ([], nil)
        }
        defer { sqlite3_finalize(stmt) }

        var rows: [ExtractedChromiumLoginRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let originUrl = (sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let signonRealm = (sqlite3_column_text(stmt, 7).map { String(cString: $0) } ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !originUrl.isEmpty, !signonRealm.isEmpty else { continue }

            let pwLen = Int(sqlite3_column_bytes(stmt, 5))
            guard pwLen > 0, let pwPtr = sqlite3_column_blob(stmt, 5) else { continue }
            let rawPwBlob = Data(bytes: pwPtr, count: pwLen)

            let targetPwBlob: Data
            if alreadyEncryptedForTarget {
                targetPwBlob = rawPwBlob
            } else {
                let decryptedPassword: String?
                if rawPwBlob.count > 3 && (rawPwBlob.prefix(3) == Data("v10".utf8) || rawPwBlob.prefix(3) == Data("v11".utf8)) {
                    guard let sourceAesKey else { continue }
                    decryptedPassword = decryptChromiumV10Value(rawPwBlob, aesKey16: sourceAesKey, stripHostDigestPrefix: false)
                } else {
                    decryptedPassword = String(data: rawPwBlob, encoding: .utf8)
                }
                guard let plainPw = decryptedPassword, !plainPw.isEmpty,
                      let reenc = encryptChromiumV10Value(plainPw, aesKey16: targetCefAesKey)
                else { continue }
                targetPwBlob = reenc
            }

            let formLen = Int(sqlite3_column_bytes(stmt, 13))
            let formData: Data
            if formLen > 0, let formPtr = sqlite3_column_blob(stmt, 13) {
                formData = Data(bytes: formPtr, count: formLen)
            } else {
                formData = Data()
            }

            rows.append(
                ExtractedChromiumLoginRow(
                    originUrl: originUrl,
                    actionUrl: sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "",
                    usernameElement: sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "",
                    usernameValue: sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? "",
                    passwordElement: sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? "",
                    reencryptedPasswordBlob: targetPwBlob,
                    submitElement: sqlite3_column_text(stmt, 6).map { String(cString: $0) } ?? "",
                    signonRealm: signonRealm,
                    dateCreated: sqlite3_column_int64(stmt, 8),
                    blacklistedByUser: sqlite3_column_int(stmt, 9),
                    scheme: sqlite3_column_int(stmt, 10),
                    passwordType: sqlite3_column_int(stmt, 11),
                    timesUsed: max(1, sqlite3_column_int(stmt, 12)),
                    formData: formData,
                    displayName: sqlite3_column_text(stmt, 14).map { String(cString: $0) } ?? "",
                    iconUrl: sqlite3_column_text(stmt, 15).map { String(cString: $0) } ?? "",
                    federationUrl: sqlite3_column_text(stmt, 16).map { String(cString: $0) } ?? "",
                    skipZeroClick: sqlite3_column_int(stmt, 17),
                    dateLastUsed: sqlite3_column_int64(stmt, 18),
                    datePasswordModified: sqlite3_column_int64(stmt, 19)
                )
            )
        }

        return (rows, tmpCopy)
    }

    private static func upsertLoginRowsIntoSQLiteDatabase(
        at targetDbURL: URL,
        rows: [ExtractedChromiumLoginRow],
        wipeExistingFirst: Bool = false
    ) -> Bool {
        guard !rows.isEmpty else { return true }
        var db: OpaquePointer?
        guard sqlite3_open_v2(targetDbURL.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return false
        }
        defer { if let db { sqlite3_close(db) } }

        sqlite3_busy_timeout(db, 150)
        if wipeExistingFirst {
            _ = sqlite3_exec(db, "PRAGMA locking_mode = NORMAL; PRAGMA journal_mode = DELETE;", nil, nil, nil)
        }

        guard sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil) == SQLITE_OK else {
            return false
        }

        if wipeExistingFirst {
            for auxTable in ["logins", "insecure_credentials", "password_notes", "sync_entities_metadata", "sync_model_metadata"] {
                _ = sqlite3_exec(db, "DELETE FROM \(auxTable);", nil, nil, nil)
            }
        }

        let targetCols = sqliteTableColumns(db: db, table: "logins")
        let hasDateLastUsed = targetCols.contains("date_last_used")
        let hasDatePwModified = targetCols.contains("date_password_modified")
        let hasKeychainId = targetCols.contains("keychain_identifier")

        var colNames = [
            "origin_url", "action_url", "username_element", "username_value",
            "password_element", "password_value", "submit_element", "signon_realm",
            "date_created", "blacklisted_by_user", "scheme", "password_type",
            "times_used", "form_data", "display_name", "icon_url",
            "federation_url", "skip_zero_click"
        ]
        var updateClauses = [
            "action_url = excluded.action_url",
            "password_value = excluded.password_value",
            "submit_element = excluded.submit_element",
            "date_created = excluded.date_created",
            "blacklisted_by_user = excluded.blacklisted_by_user",
            "scheme = excluded.scheme",
            "password_type = excluded.password_type",
            "times_used = MAX(COALESCE(logins.times_used, 0), COALESCE(excluded.times_used, 0))",
            "form_data = excluded.form_data",
            "display_name = excluded.display_name",
            "icon_url = excluded.icon_url",
            "federation_url = excluded.federation_url",
            "skip_zero_click = excluded.skip_zero_click"
        ]
        if hasDateLastUsed {
            colNames.append("date_last_used")
            updateClauses.append("date_last_used = MAX(logins.date_last_used, excluded.date_last_used)")
        }
        if hasDatePwModified {
            colNames.append("date_password_modified")
            updateClauses.append("date_password_modified = MAX(logins.date_password_modified, excluded.date_password_modified)")
        }
        if hasKeychainId {
            colNames.append("keychain_identifier")
            updateClauses.append("keychain_identifier = X''")
        }

        let placeholders = (1...colNames.count).map { "?\($0)" }.joined(separator: ", ")
        let upsertSQL = """
        INSERT INTO logins (\(colNames.joined(separator: ", ")))
        VALUES (\(placeholders))
        ON CONFLICT(origin_url, username_element, username_value, password_element, signon_realm)
        DO UPDATE SET \(updateClauses.joined(separator: ", "));
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, upsertSQL, -1, &stmt, nil) == SQLITE_OK else {
            _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return false
        }
        defer { sqlite3_finalize(stmt) }

        for row in rows {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            sqlite3_bind_text(stmt, 1, row.originUrl, -1, SQLITE_IMPORTER_TRANSIENT)
            sqlite3_bind_text(stmt, 2, row.actionUrl, -1, SQLITE_IMPORTER_TRANSIENT)
            sqlite3_bind_text(stmt, 3, row.usernameElement, -1, SQLITE_IMPORTER_TRANSIENT)
            sqlite3_bind_text(stmt, 4, row.usernameValue, -1, SQLITE_IMPORTER_TRANSIENT)
            sqlite3_bind_text(stmt, 5, row.passwordElement, -1, SQLITE_IMPORTER_TRANSIENT)
            row.reencryptedPasswordBlob.withUnsafeBytes { raw in
                _ = sqlite3_bind_blob(stmt, 6, raw.baseAddress, Int32(row.reencryptedPasswordBlob.count), SQLITE_IMPORTER_TRANSIENT)
            }
            sqlite3_bind_text(stmt, 7, row.submitElement, -1, SQLITE_IMPORTER_TRANSIENT)
            sqlite3_bind_text(stmt, 8, row.signonRealm, -1, SQLITE_IMPORTER_TRANSIENT)
            sqlite3_bind_int64(stmt, 9, row.dateCreated)
            sqlite3_bind_int(stmt, 10, row.blacklistedByUser)
            sqlite3_bind_int(stmt, 11, row.scheme)
            sqlite3_bind_int(stmt, 12, row.passwordType)
            sqlite3_bind_int(stmt, 13, row.timesUsed)
            if row.formData.isEmpty {
                sqlite3_bind_zeroblob(stmt, 14, 0)
            } else {
                row.formData.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 14, raw.baseAddress, Int32(row.formData.count), SQLITE_IMPORTER_TRANSIENT)
                }
            }
            sqlite3_bind_text(stmt, 15, row.displayName, -1, SQLITE_IMPORTER_TRANSIENT)
            sqlite3_bind_text(stmt, 16, row.iconUrl, -1, SQLITE_IMPORTER_TRANSIENT)
            sqlite3_bind_text(stmt, 17, row.federationUrl, -1, SQLITE_IMPORTER_TRANSIENT)
            sqlite3_bind_int(stmt, 18, row.skipZeroClick)

            var bindCursor: Int32 = 19
            if hasDateLastUsed {
                sqlite3_bind_int64(stmt, bindCursor, row.dateLastUsed)
                bindCursor += 1
            }
            if hasDatePwModified {
                sqlite3_bind_int64(stmt, bindCursor, row.datePasswordModified)
                bindCursor += 1
            }
            if hasKeychainId {
                sqlite3_bind_zeroblob(stmt, bindCursor, 0)
                bindCursor += 1
            }

            if sqlite3_step(stmt) != SQLITE_DONE {
                _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
                return false
            }
        }

        return sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK
    }

    private static func buildStandaloneReencryptedLoginDatabase(
        fromTemplate templateDbURL: URL,
        rows: [ExtractedChromiumLoginRow],
        to destinationURL: URL
    ) -> Bool {
        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        try? fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let workingDir = fm.temporaryDirectory.appendingPathComponent("arko-login-stage-\(UUID().uuidString)", isDirectory: true)
        guard (try? fm.createDirectory(at: workingDir, withIntermediateDirectories: true)) != nil else { return false }
        defer { try? fm.removeItem(at: workingDir) }

        let workingDb = workingDir.appendingPathComponent("Login Data")
        guard (try? fm.copyItem(at: templateDbURL, to: workingDb)) != nil else { return false }
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecar = URL(fileURLWithPath: templateDbURL.path + suffix)
            if fm.fileExists(atPath: sidecar.path) {
                try? fm.copyItem(at: sidecar, to: URL(fileURLWithPath: workingDb.path + suffix))
            }
        }

        guard upsertLoginRowsIntoSQLiteDatabase(at: workingDb, rows: rows, wipeExistingFirst: true) else {
            return false
        }
        for suffix in ["-wal", "-shm", "-journal"] {
            try? fm.removeItem(atPath: workingDb.path + suffix)
        }
        try? fm.removeItem(at: destinationURL)
        for suffix in ["-wal", "-shm", "-journal"] {
            try? fm.removeItem(atPath: destinationURL.path + suffix)
        }
        return (try? fm.moveItem(at: workingDb, to: destinationURL)) != nil
    }

    private static func migrateChromiumPasswordsForProfile(
        sourceAesKey: Data,
        sourceProfileDir: String,
        targetPartitionId: String,
        cefUserDataRoot: URL,
        isPartitionLoadedInCef: Bool
    ) -> (migratedCount: Int, stagedForStartup: Bool) {
        let fm = FileManager.default
        guard let cefMockKey = deriveChromiumSafeStorageKey(password: cefMockKeychainPassword) else {
            return (0, false)
        }

        let dbCandidates = [
            (sourceProfileDir as NSString).appendingPathComponent("Login Data"),
            (sourceProfileDir as NSString).appendingPathComponent("Login Data For Account")
        ]

        var mergedByKey: [String: ExtractedChromiumLoginRow] = [:]
        var orderedKeys: [String] = []
        var primaryTemplateCopy: URL?
        var tempDirsToCleanup: [URL] = []
        defer {
            for dir in tempDirsToCleanup {
                try? fm.removeItem(at: dir)
            }
        }

        for dbPath in dbCandidates where fm.fileExists(atPath: dbPath) {
            let extracted = readLoginRowsFromDatabase(
                at: dbPath,
                sourceAesKey: sourceAesKey,
                targetCefAesKey: cefMockKey,
                alreadyEncryptedForTarget: false
            )
            if let tmp = extracted.templateTempDbURL {
                tempDirsToCleanup.append(tmp.deletingLastPathComponent())
                if primaryTemplateCopy == nil {
                    primaryTemplateCopy = tmp
                }
            }
            for row in extracted.rows {
                let k = row.uniqueKey
                if let existing = mergedByKey[k] {
                    if row.datePasswordModified >= existing.datePasswordModified && row.dateLastUsed >= existing.dateLastUsed {
                        mergedByKey[k] = row
                    }
                } else {
                    orderedKeys.append(k)
                    mergedByKey[k] = row
                }
            }
        }

        let finalRows = orderedKeys.compactMap { mergedByKey[$0] }
        guard !finalRows.isEmpty, let templateDb = primaryTemplateCopy else {
            return (0, false)
        }

        let cefProfileDirName = resolveCefProfileDirectoryName(for: targetPartitionId)
        let targetProfileDir = cefUserDataRoot.appendingPathComponent(cefProfileDirName, isDirectory: true)
        let targetLoginDb = targetProfileDir.appendingPathComponent("Login Data")

        if !isPartitionLoadedInCef {
            try? fm.createDirectory(at: targetProfileDir, withIntermediateDirectories: true)
            ensureCefPasswordManagerPreferencesEnabled(in: targetProfileDir)
            if !fm.fileExists(atPath: targetLoginDb.path) {
                if buildStandaloneReencryptedLoginDatabase(fromTemplate: templateDb, rows: finalRows, to: targetLoginDb) {
                    return (finalRows.count, false)
                }
            } else if upsertLoginRowsIntoSQLiteDatabase(at: targetLoginDb, rows: finalRows, wipeExistingFirst: false) {
                return (finalRows.count, false)
            }
        }

        // Partition is currently active/locked by running CEF -> stage encrypted `Login Data.staged` for pre-CEF startup merge
        let stagedDb = cefUserDataRoot
            .appendingPathComponent(pendingMigrationDirName, isDirectory: true)
            .appendingPathComponent(cefProfileDirName, isDirectory: true)
            .appendingPathComponent("Login Data.staged")
        if buildStandaloneReencryptedLoginDatabase(fromTemplate: templateDb, rows: finalRows, to: stagedDb) {
            return (finalRows.count, true)
        }
        return (0, false)
    }

    private static func ensureCefPasswordManagerPreferencesEnabled(in profileDir: URL) {
        let prefURL = profileDir.appendingPathComponent("Preferences")
        guard FileManager.default.fileExists(atPath: prefURL.path),
              let data = try? Data(contentsOf: prefURL),
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return }

        var changed = false
        if (json["credentials_enable_service"] as? Bool) == false {
            json["credentials_enable_service"] = true
            changed = true
        }
        if var profDict = json["profile"] as? [String: Any],
           (profDict["password_manager_enabled"] as? Bool) == false {
            profDict["password_manager_enabled"] = true
            json["profile"] = profDict
            changed = true
        }
        if changed, let updated = try? JSONSerialization.data(withJSONObject: json, options: []) {
            try? updated.write(to: prefURL, options: .atomic)
        }
    }

    // MARK: - Lossless Chromium `Cookies` SQLite Re-Encryption (Preserves CHIPS `top_frame_site_key` & Session Cookies)

    private static func readCookiesMetaVersion(db: OpaquePointer?) -> Int {
        var metaVersion = 0
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key = 'version' LIMIT 1;", -1, &stmt, nil) == SQLITE_OK,
           sqlite3_step(stmt) == SQLITE_ROW,
           let cTxt = sqlite3_column_text(stmt, 0) {
            metaVersion = Int(String(cString: cTxt)) ?? 0
        }
        sqlite3_finalize(stmt)
        return metaVersion
    }

    private static func migrateChromiumCookiesDatabaseForProfile(
        sourceAesKey: Data,
        sourceProfileDir: String,
        targetPartitionId: String,
        cefUserDataRoot: URL,
        isPartitionLoadedInCef: Bool
    ) -> (migratedCount: Int, stagedForStartup: Bool) {
        let fm = FileManager.default
        guard let cefMockKey = deriveChromiumSafeStorageKey(password: cefMockKeychainPassword),
              let sourceCookiesPath = resolveChromiumCookiesDatabasePath(in: sourceProfileDir),
              let tmpCopy = copySQLiteWithWALSidecars(at: sourceCookiesPath)
        else {
            return (0, false)
        }
        let tmpParent = tmpCopy.deletingLastPathComponent()
        defer { try? fm.removeItem(at: tmpParent) }

        guard let validCount = reencryptCookiesSQLiteInPlace(
            at: tmpCopy,
            sourceAesKey: sourceAesKey,
            targetAesKey: cefMockKey
        ), validCount > 0 else {
            return (0, false)
        }

        for suffix in ["-wal", "-shm", "-journal"] {
            try? fm.removeItem(atPath: tmpCopy.path + suffix)
        }

        let cefProfileDirName = resolveCefProfileDirectoryName(for: targetPartitionId)
        let targetProfileDir = cefUserDataRoot.appendingPathComponent(cefProfileDirName, isDirectory: true)
        let liveCookiesURL: URL = {
            if let existing = resolveChromiumCookiesDatabasePath(in: targetProfileDir.path) {
                return URL(fileURLWithPath: existing)
            }
            return targetProfileDir.appendingPathComponent("Cookies")
        }()

        if !isPartitionLoadedInCef {
            try? fm.createDirectory(at: liveCookiesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: liveCookiesURL.path) {
                for suffix in ["-wal", "-shm", "-journal"] {
                    try? fm.removeItem(atPath: liveCookiesURL.path + suffix)
                }
                if (try? fm.moveItem(at: tmpCopy, to: liveCookiesURL)) != nil {
                    return (validCount, false)
                }
            } else if mergeCookiesSQLiteDatabase(from: tmpCopy, into: liveCookiesURL, cefMockKey: cefMockKey) {
                return (validCount, false)
            }
        }

        let stagedCookiesURL = cefUserDataRoot
            .appendingPathComponent(pendingMigrationDirName, isDirectory: true)
            .appendingPathComponent(cefProfileDirName, isDirectory: true)
            .appendingPathComponent("Cookies.staged")
        try? fm.createDirectory(at: stagedCookiesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: stagedCookiesURL)
        if (try? fm.moveItem(at: tmpCopy, to: stagedCookiesURL)) != nil {
            return (validCount, true)
        }
        return (0, false)
    }

    private static func reencryptCookiesSQLiteInPlace(
        at dbURL: URL,
        sourceAesKey: Data,
        targetAesKey: Data,
        overrideTargetHostDigestPrefix: Bool? = nil
    ) -> Int? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { if let db { sqlite3_close(db) } }

        sqlite3_busy_timeout(db, 150)
        _ = sqlite3_exec(db, "PRAGMA locking_mode = NORMAL; PRAGMA journal_mode = DELETE;", nil, nil, nil)

        let metaVersion = readCookiesMetaVersion(db: db)
        let sourceHasHostDigest = metaVersion >= 24
        let targetHasHostDigest = overrideTargetHostDigestPrefix ?? sourceHasHostDigest

        let cols = sqliteTableColumns(db: db, table: "cookies")
        guard cols.contains("host_key"), cols.contains("name"), cols.contains("encrypted_value") else {
            return nil
        }

        let winToUnixMicros: Int64 = 11_644_473_600_000_000
        let nowChromiumMicros = (Int64(Date().timeIntervalSince1970 * 1000.0) * 1000) + winToUnixMicros

        guard sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil) == SQLITE_OK else {
            return nil
        }

        if cols.contains("has_expires") && cols.contains("expires_utc") {
            let persistCond = cols.contains("is_persistent") ? "AND is_persistent != 0" : ""
            _ = sqlite3_exec(
                db,
                "DELETE FROM cookies WHERE has_expires != 0 \(persistCond) AND expires_utc > 0 AND expires_utc <= \(nowChromiumMicros);",
                nil,
                nil,
                nil
            )
        }

        var selectStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT rowid, host_key, value, encrypted_value FROM cookies;", -1, &selectStmt, nil) == SQLITE_OK else {
            _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return nil
        }
        defer { sqlite3_finalize(selectStmt) }

        var updates: [(rowid: Int64, blob: Data)] = []
        var deleteRowIds: [Int64] = []

        while sqlite3_step(selectStmt) == SQLITE_ROW {
            let rowid = sqlite3_column_int64(selectStmt, 0)
            let hostKey = (sqlite3_column_text(selectStmt, 1).map { String(cString: $0) } ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let plainVal = sqlite3_column_text(selectStmt, 2).map { String(cString: $0) } ?? ""
            let blobLen = Int(sqlite3_column_bytes(selectStmt, 3))

            guard !hostKey.isEmpty else {
                deleteRowIds.append(rowid)
                continue
            }

            var resolvedPlain: String? = plainVal.isEmpty ? nil : plainVal
            if resolvedPlain == nil {
                if blobLen > 3, let ptr = sqlite3_column_blob(selectStmt, 3) {
                    let rawData = Data(bytes: ptr, count: blobLen)
                    resolvedPlain = decryptChromiumV10Value(
                        rawData,
                        aesKey16: sourceAesKey,
                        stripHostDigestPrefix: sourceHasHostDigest,
                        expectedHostKey: hostKey
                    )
                } else if blobLen == 0 {
                    resolvedPlain = ""
                }
            }

            guard let plain = resolvedPlain,
                  let reenc = encryptChromiumV10Value(
                      plain,
                      aesKey16: targetAesKey,
                      hostKeyForDigestPrefix: targetHasHostDigest ? hostKey : nil
                  )
            else {
                deleteRowIds.append(rowid)
                continue
            }
            updates.append((rowid, reenc))
        }

        if !deleteRowIds.isEmpty {
            var delStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM cookies WHERE rowid = ?1;", -1, &delStmt, nil) == SQLITE_OK {
                for rid in deleteRowIds {
                    sqlite3_reset(delStmt)
                    sqlite3_bind_int64(delStmt, 1, rid)
                    _ = sqlite3_step(delStmt)
                }
            }
            sqlite3_finalize(delStmt)
        }

        var updStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE cookies SET value = '', encrypted_value = ?1 WHERE rowid = ?2;", -1, &updStmt, nil) == SQLITE_OK else {
            _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return nil
        }
        defer { sqlite3_finalize(updStmt) }

        for item in updates {
            sqlite3_reset(updStmt)
            sqlite3_clear_bindings(updStmt)
            item.blob.withUnsafeBytes { raw in
                _ = sqlite3_bind_blob(updStmt, 1, raw.baseAddress, Int32(item.blob.count), SQLITE_IMPORTER_TRANSIENT)
            }
            sqlite3_bind_int64(updStmt, 2, item.rowid)
            if sqlite3_step(updStmt) != SQLITE_DONE {
                _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
                return nil
            }
        }

        guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
            return nil
        }
        return updates.count
    }

    private static func mergeCookiesSQLiteDatabase(
        from stagedDbURL: URL,
        into targetDbURL: URL,
        cefMockKey: Data
    ) -> Bool {
        var targetMetaVersion = 24
        do {
            var probe: OpaquePointer?
            if sqlite3_open_v2(targetDbURL.path, &probe, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                targetMetaVersion = readCookiesMetaVersion(db: probe)
            }
            if let probe { sqlite3_close(probe) }
        }
        var stagedMetaVersion = 24
        do {
            var probe: OpaquePointer?
            if sqlite3_open_v2(stagedDbURL.path, &probe, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                stagedMetaVersion = readCookiesMetaVersion(db: probe)
            }
            if let probe { sqlite3_close(probe) }
        }

        if (stagedMetaVersion >= 24) != (targetMetaVersion >= 24) {
            _ = reencryptCookiesSQLiteInPlace(
                at: stagedDbURL,
                sourceAesKey: cefMockKey,
                targetAesKey: cefMockKey,
                overrideTargetHostDigestPrefix: targetMetaVersion >= 24
            )
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(targetDbURL.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return false
        }
        defer { if let db { sqlite3_close(db) } }

        sqlite3_busy_timeout(db, 200)

        var attachStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "ATTACH DATABASE ?1 AS staged;", -1, &attachStmt, nil) == SQLITE_OK else {
            return false
        }
        sqlite3_bind_text(attachStmt, 1, stagedDbURL.path, -1, SQLITE_IMPORTER_TRANSIENT)
        let attachRc = sqlite3_step(attachStmt)
        sqlite3_finalize(attachStmt)
        guard attachRc == SQLITE_DONE else { return false }
        defer { _ = sqlite3_exec(db, "DETACH DATABASE staged;", nil, nil, nil) }

        var stagedCols = Set<String>()
        var sColStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA staged.table_info(cookies);", -1, &sColStmt, nil) == SQLITE_OK {
            while sqlite3_step(sColStmt) == SQLITE_ROW {
                if let cTxt = sqlite3_column_text(sColStmt, 1) {
                    stagedCols.insert(String(cString: cTxt).lowercased())
                }
            }
        }
        sqlite3_finalize(sColStmt)
        guard !stagedCols.isEmpty else { return false }

        var insertCols: [String] = []
        var selectExprs: [String] = []
        var targetColSet = Set<String>()
        var tColStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA main.table_info(cookies);", -1, &tColStmt, nil) == SQLITE_OK {
            while sqlite3_step(tColStmt) == SQLITE_ROW {
                guard let namePtr = sqlite3_column_text(tColStmt, 1) else { continue }
                let rawName = String(cString: namePtr)
                let lowerName = rawName.lowercased()
                let colType = (sqlite3_column_text(tColStmt, 2).map { String(cString: $0) } ?? "").uppercased()
                let hasDefault = sqlite3_column_type(tColStmt, 4) != SQLITE_NULL
                targetColSet.insert(lowerName)

                if stagedCols.contains(lowerName) {
                    insertCols.append(rawName)
                    selectExprs.append("s.\(rawName)")
                } else if !hasDefault {
                    insertCols.append(rawName)
                    if colType.contains("CHAR") || colType.contains("TEXT") {
                        selectExprs.append("''")
                    } else if colType.contains("BLOB") {
                        selectExprs.append("X''")
                    } else {
                        selectExprs.append("0")
                    }
                }
            }
        }
        sqlite3_finalize(tColStmt)
        guard !insertCols.isEmpty else { return false }

        guard sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil) == SQLITE_OK else {
            return false
        }

        var matchPredicates = [
            "s.host_key = main.cookies.host_key",
            "s.name = main.cookies.name",
            "s.path = main.cookies.path"
        ]
        if targetColSet.contains("top_frame_site_key") && stagedCols.contains("top_frame_site_key") {
            matchPredicates.append("s.top_frame_site_key = main.cookies.top_frame_site_key")
        }
        let delSQL = "DELETE FROM main.cookies WHERE EXISTS (SELECT 1 FROM staged.cookies s WHERE \(matchPredicates.joined(separator: " AND ")));"
        _ = sqlite3_exec(db, delSQL, nil, nil, nil)

        let insSQL = "INSERT OR REPLACE INTO main.cookies (\(insertCols.joined(separator: ", "))) SELECT \(selectExprs.joined(separator: ", ")) FROM staged.cookies s;"
        guard sqlite3_exec(db, insSQL, nil, nil, nil) == SQLITE_OK else {
            _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return false
        }

        return sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK
    }

    // MARK: - Chromium `Local Storage` (`leveldb`), `Session Storage`, Extension Settings & Per-Origin Atomic `IndexedDB` Migrator

    private static func isExcludedLiveStorageFileName(_ name: String) -> Bool {
        name == "LOCK" || name.hasSuffix(".tmp") || name.hasPrefix(".org.chromium")
    }

    /// Computes total byte size of a storage directory; returns `nil` if any single regular file exceeds `maxFileBytes`
    /// so we NEVER copy a truncated/partial LevelDB directory missing `.ldb` tables or `CURRENT`!
    private static func measureDirectoryAtomically(
        at dirURL: URL,
        maxFileBytes: Int
    ) -> (totalBytes: Int, latestMtime: Date)? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: []
        ) else {
            return nil
        }

        var total = 0
        var latest = (try? dirURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast

        for entry in entries {
            let name = entry.lastPathComponent
            if isExcludedLiveStorageFileName(name) { continue }
            guard let vals = try? entry.resourceValues(
                forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
            ) else { continue }

            if let mod = vals.contentModificationDate, mod > latest {
                latest = mod
            }
            if vals.isDirectory == true {
                guard let sub = measureDirectoryAtomically(at: entry, maxFileBytes: maxFileBytes) else {
                    return nil
                }
                total += sub.totalBytes
                if sub.latestMtime > latest {
                    latest = sub.latestMtime
                }
            } else if vals.isRegularFile == true {
                let sz = vals.fileSize ?? 0
                if sz > maxFileBytes {
                    return nil
                }
                total += sz
            }
        }
        return (total, latest)
    }

    private static func copyCompleteDirectoryExcludingLocks(
        from srcDir: URL,
        to dstDir: URL
    ) -> Int {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: srcDir,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: []
        ) else { return 0 }

        try? fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
        var copiedFiles = 0

        // Sort so `CURRENT` is always copied last after `MANIFEST-*`, `.ldb`, and `.log` files exist on disk!
        let orderedEntries = entries.sorted { lhs, rhs in
            let lCurrent = lhs.lastPathComponent == "CURRENT"
            let rCurrent = rhs.lastPathComponent == "CURRENT"
            if lCurrent != rCurrent { return !lCurrent }
            return lhs.lastPathComponent < rhs.lastPathComponent
        }

        for entry in orderedEntries {
            let name = entry.lastPathComponent
            if isExcludedLiveStorageFileName(name) { continue }
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            let destChild = dstDir.appendingPathComponent(name)
            if values?.isDirectory == true {
                copiedFiles += copyCompleteDirectoryExcludingLocks(from: entry, to: destChild)
            } else if values?.isRegularFile == true {
                try? fm.removeItem(at: destChild)
                if (try? fm.copyItem(at: entry, to: destChild)) != nil {
                    copiedFiles += 1
                }
            }
        }
        return copiedFiles
    }

    private static func migrateChromiumSiteStorageForProfile(
        sourceProfileDir: String,
        targetPartitionId: String,
        cefUserDataRoot: URL,
        isPartitionLoadedInCef: Bool
    ) -> (filesCopied: Int, stagedForStartup: Bool) {
        let fm = FileManager.default
        let cefProfileDirName = resolveCefProfileDirectoryName(for: targetPartitionId)
        let destBaseDir: URL
        if isPartitionLoadedInCef {
            destBaseDir = cefUserDataRoot
                .appendingPathComponent(pendingMigrationDirName, isDirectory: true)
                .appendingPathComponent(cefProfileDirName, isDirectory: true)
        } else {
            destBaseDir = cefUserDataRoot.appendingPathComponent(cefProfileDirName, isDirectory: true)
        }

        var budget = maxProfileStorageTotalBytes
        var totalCopied = 0

        // 1. Atomic Single-LevelDB Roots: Local Storage & Session Storage FIRST (never starved by giant IndexedDB caches!)
        for rel in ["Local Storage/leveldb", "Session Storage"] {
            let srcPath = (sourceProfileDir as NSString).appendingPathComponent(rel)
            guard fm.fileExists(atPath: srcPath) else { continue }
            let srcURL = URL(fileURLWithPath: srcPath, isDirectory: true)
            guard let measured = measureDirectoryAtomically(at: srcURL, maxFileBytes: maxSingleStorageFileBytes),
                  measured.totalBytes <= budget
            else { continue }

            let dstURL = destBaseDir.appendingPathComponent(rel, isDirectory: true)
            let tempDstURL = dstURL.deletingLastPathComponent().appendingPathComponent(dstURL.lastPathComponent + ".arko_staging", isDirectory: true)
            try? fm.removeItem(at: tempDstURL)
            let count = copyCompleteDirectoryExcludingLocks(from: srcURL, to: tempDstURL)
            if count > 0 {
                try? fm.removeItem(at: dstURL)
                try? fm.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? fm.moveItem(at: tempDstURL, to: dstURL)) != nil {
                    budget -= measured.totalBytes
                    totalCopied += count
                } else {
                    try? fm.removeItem(at: tempDstURL)
                }
            } else {
                try? fm.removeItem(at: tempDstURL)
            }
        }

        // 2. Per-Extension Atomic LevelDB Directories (`Local Extension Settings/<extId>`, `Sync Extension Settings/<extId>`)
        for rel in ["Local Extension Settings", "Sync Extension Settings"] {
            let srcPath = (sourceProfileDir as NSString).appendingPathComponent(rel)
            guard fm.fileExists(atPath: srcPath),
                  let childDirs = try? fm.contentsOfDirectory(
                      at: URL(fileURLWithPath: srcPath, isDirectory: true),
                      includingPropertiesForKeys: [.isDirectoryKey],
                      options: [.skipsHiddenFiles]
                  )
            else { continue }

            let dstParent = destBaseDir.appendingPathComponent(rel, isDirectory: true)
            let tempParent = dstParent.deletingLastPathComponent().appendingPathComponent(dstParent.lastPathComponent + ".arko_staging", isDirectory: true)
            try? fm.removeItem(at: tempParent)
            var relCopied = 0

            for child in childDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                      let measured = measureDirectoryAtomically(at: child, maxFileBytes: maxSingleStorageFileBytes),
                      measured.totalBytes <= budget
                else { continue }

                let count = copyCompleteDirectoryExcludingLocks(
                    from: child,
                    to: tempParent.appendingPathComponent(child.lastPathComponent, isDirectory: true)
                )
                if count > 0 {
                    budget -= measured.totalBytes
                    relCopied += count
                }
            }

            if relCopied > 0 {
                try? fm.removeItem(at: dstParent)
                try? fm.createDirectory(at: dstParent.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? fm.moveItem(at: tempParent, to: dstParent)) != nil {
                    totalCopied += relCopied
                } else {
                    try? fm.removeItem(at: tempParent)
                }
            } else {
                try? fm.removeItem(at: tempParent)
            }
        }

        // 3. Per-Origin Atomic `IndexedDB` Groups (`<origin>.indexeddb.leveldb` + `<origin>.indexeddb.blob`),
        //    sorted by most recently active origin first, cleanly skipping oversized (>80MB) offline cache origins!
        let idbPath = (sourceProfileDir as NSString).appendingPathComponent("IndexedDB")
        if budget > 0,
           fm.fileExists(atPath: idbPath),
           let idbEntries = try? fm.contentsOfDirectory(
               at: URL(fileURLWithPath: idbPath, isDirectory: true),
               includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
               options: [.skipsHiddenFiles]
           ) {
            struct IndexedDBOriginGroup {
                let key: String
                var dirs: [URL]
                var totalBytes: Int
                var latestMtime: Date
            }

            var rawGroups: [String: [URL]] = [:]
            for entry in idbEntries {
                guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let name = entry.lastPathComponent
                let stem: String
                if let range = name.range(of: ".indexeddb.") {
                    stem = String(name[..<range.lowerBound])
                } else {
                    stem = name
                }
                rawGroups[stem, default: []].append(entry)
            }

            var validGroups: [IndexedDBOriginGroup] = []
            for (stem, dirs) in rawGroups {
                var groupBytes = 0
                var groupLatest = Date.distantPast
                var allFit = true
                for d in dirs {
                    guard let m = measureDirectoryAtomically(at: d, maxFileBytes: maxSingleIndexedDBOriginBytes) else {
                        allFit = false
                        break
                    }
                    groupBytes += m.totalBytes
                    if m.latestMtime > groupLatest {
                        groupLatest = m.latestMtime
                    }
                }
                if allFit && groupBytes <= maxSingleIndexedDBOriginBytes {
                    validGroups.append(IndexedDBOriginGroup(key: stem, dirs: dirs, totalBytes: groupBytes, latestMtime: groupLatest))
                }
            }

            validGroups.sort { lhs, rhs in
                if lhs.latestMtime != rhs.latestMtime { return lhs.latestMtime > rhs.latestMtime }
                return lhs.key < rhs.key
            }

            if !validGroups.isEmpty {
                let dstIdb = destBaseDir.appendingPathComponent("IndexedDB", isDirectory: true)
                let tempIdb = dstIdb.deletingLastPathComponent().appendingPathComponent("IndexedDB.arko_staging", isDirectory: true)
                try? fm.removeItem(at: tempIdb)
                var idbCopied = 0

                for grp in validGroups {
                    guard grp.totalBytes <= budget else { continue }
                    var grpCount = 0
                    for d in grp.dirs {
                        grpCount += copyCompleteDirectoryExcludingLocks(
                            from: d,
                            to: tempIdb.appendingPathComponent(d.lastPathComponent, isDirectory: true)
                        )
                    }
                    if grpCount > 0 {
                        budget -= grp.totalBytes
                        idbCopied += grpCount
                    }
                }

                if idbCopied > 0 {
                    try? fm.removeItem(at: dstIdb)
                    try? fm.createDirectory(at: dstIdb.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if (try? fm.moveItem(at: tempIdb, to: dstIdb)) != nil {
                        totalCopied += idbCopied
                    } else {
                        try? fm.removeItem(at: tempIdb)
                    }
                } else {
                    try? fm.removeItem(at: tempIdb)
                }
            }
        }

        return (totalCopied, isPartitionLoadedInCef && totalCopied > 0)
    }

    /// Applies any staged `Cookies.staged`, `Login Data.staged`, `Local Storage/leveldb`, `Session Storage`, and `IndexedDB` migrations
    /// right BEFORE `arko_cef_initialize` opens Chromium profile locks!
    @discardableResult
    public static func applyPendingCefProfileMigrations(cefUserDataRoot: URL? = nil) -> Int {
        let fm = FileManager.default
        let rootURL = cefUserDataRoot ?? defaultCefUserDataRoot()
        let pendingRoot = rootURL.appendingPathComponent(pendingMigrationDirName, isDirectory: true)
        guard fm.fileExists(atPath: pendingRoot.path),
              let profileDirs = try? fm.contentsOfDirectory(
                  at: pendingRoot,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              )
        else {
            return 0
        }

        let cefMockKey = deriveChromiumSafeStorageKey(password: cefMockKeychainPassword)
        var appliedProfiles = 0

        for stagedProfileDir in profileDirs {
            guard (try? stagedProfileDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                continue
            }
            let profileName = stagedProfileDir.lastPathComponent
            let liveProfileDir = rootURL.appendingPathComponent(profileName, isDirectory: true)
            try? fm.createDirectory(at: liveProfileDir, withIntermediateDirectories: true)
            var didApplyForProfile = false

            // 1. Merge or move `Cookies.staged` (preserving CHIPS `top_frame_site_key` & all 20 Chromium cookie columns)
            let stagedCookiesDb = stagedProfileDir.appendingPathComponent("Cookies.staged")
            if fm.fileExists(atPath: stagedCookiesDb.path) {
                let liveCookiesURL: URL = {
                    if let existing = resolveChromiumCookiesDatabasePath(in: liveProfileDir.path) {
                        return URL(fileURLWithPath: existing)
                    }
                    return liveProfileDir.appendingPathComponent("Cookies")
                }()
                try? fm.createDirectory(at: liveCookiesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !fm.fileExists(atPath: liveCookiesURL.path) {
                    if (try? fm.moveItem(at: stagedCookiesDb, to: liveCookiesURL)) != nil {
                        didApplyForProfile = true
                    }
                } else if let cefMockKey,
                          mergeCookiesSQLiteDatabase(from: stagedCookiesDb, into: liveCookiesURL, cefMockKey: cefMockKey) {
                    try? fm.removeItem(at: stagedCookiesDb)
                    didApplyForProfile = true
                }
            }

            // 2. Merge or move `Login Data.staged` & ensure Password Manager autofill preferences are enabled
            let stagedLoginDb = stagedProfileDir.appendingPathComponent("Login Data.staged")
            if fm.fileExists(atPath: stagedLoginDb.path) {
                ensureCefPasswordManagerPreferencesEnabled(in: liveProfileDir)
                let liveLoginDb = liveProfileDir.appendingPathComponent("Login Data")
                if !fm.fileExists(atPath: liveLoginDb.path) {
                    if (try? fm.moveItem(at: stagedLoginDb, to: liveLoginDb)) != nil {
                        didApplyForProfile = true
                    }
                } else if let cefMockKey {
                    let extracted = readLoginRowsFromDatabase(
                        at: stagedLoginDb.path,
                        sourceAesKey: nil,
                        targetCefAesKey: cefMockKey,
                        alreadyEncryptedForTarget: true
                    )
                    if let tmp = extracted.templateTempDbURL {
                        try? fm.removeItem(at: tmp.deletingLastPathComponent())
                    }
                    if upsertLoginRowsIntoSQLiteDatabase(at: liveLoginDb, rows: extracted.rows, wipeExistingFirst: false) {
                        try? fm.removeItem(at: stagedLoginDb)
                        didApplyForProfile = true
                    }
                }
            }

            // 3. Replace `Local Storage/leveldb`, `Session Storage`, `IndexedDB`, and extension storage cleanly while CEF holds zero file locks
            for rel in ["Local Storage/leveldb", "Session Storage", "IndexedDB", "Local Extension Settings", "Sync Extension Settings"] {
                let stagedStorage = stagedProfileDir.appendingPathComponent(rel, isDirectory: true)
                guard fm.fileExists(atPath: stagedStorage.path) else { continue }
                let liveStorage = liveProfileDir.appendingPathComponent(rel, isDirectory: true)
                try? fm.removeItem(at: liveStorage)
                try? fm.createDirectory(at: liveStorage.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? fm.moveItem(at: stagedStorage, to: liveStorage)) != nil {
                    didApplyForProfile = true
                }
            }

            if didApplyForProfile {
                appliedProfiles += 1
            }
            try? fm.removeItem(at: stagedProfileDir)
        }

        if let remaining = try? fm.contentsOfDirectory(atPath: pendingRoot.path), remaining.isEmpty {
            try? fm.removeItem(at: pendingRoot)
        }
        return appliedProfiles
    }

    // MARK: - Offline Chromium / Arc `Favicons` SQLite Bitmap Extractor

    public static func registrableHostKey(for rawURL: String) -> String? {
        guard let u = URL(string: rawURL),
              let scheme = u.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let rawHost = u.host?.lowercased(),
              !rawHost.isEmpty
        else { return nil }
        let clean = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        if clean == "localhost" || !clean.contains(".") || clean.hasSuffix(".local") || clean.hasSuffix(".internal") {
            return nil
        }
        let octets = clean.split(separator: ".")
        if octets.count == 4 && octets.allSatisfy({ Int($0) != nil }) {
            return nil
        }
        return clean
    }

    public static func faviconCacheKey(explicitFaviconURL: String? = nil, pageURL: String) -> String {
        if let explicitFaviconURL, !explicitFaviconURL.isEmpty {
            return "fav:\(explicitFaviconURL)"
        }
        if let host = registrableHostKey(for: pageURL) {
            return "host:\(host)"
        }
        return "url:\(pageURL)"
    }

    /// Reads high-DPI site favicon bitmaps directly from Arc / Chrome / Brave / Edge local `Favicons` SQLite databases
    /// using indexed `icon_mapping(page_url)` range queries so imported tabs & intranet tools render icons offline in milliseconds.
    public static func extractOfflineFaviconPNGs(
        from candidate: DetectedBrowserCandidate,
        forTargetURLs targetURLs: [String]
    ) -> [String: Data] {
        guard candidate.kind != .safari, !targetURLs.isEmpty else { return [:] }
        let fm = FileManager.default
        let userDataRoot: String = candidate.kind == .arc
            ? (candidate.rootPath as NSString).appendingPathComponent("User Data")
            : candidate.rootPath
        guard fm.fileExists(atPath: userDataRoot) else { return [:] }

        struct TargetLookupSpec {
            let cacheKey: String
            let sampleURL: String
            let primaryPrefixLo: String
            let primaryPrefixHi: String
            let altPrefixLo: String
            let altPrefixHi: String
        }

        var specsByKey: [String: TargetLookupSpec] = [:]
        for raw in targetURLs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isImportableWebURL(trimmed),
                  let parsed = URL(string: trimmed),
                  let rawHost = parsed.host?.lowercased(),
                  !rawHost.isEmpty
            else { continue }
            let key = faviconCacheKey(pageURL: trimmed)
            guard specsByKey[key] == nil else { continue }

            let scheme = (parsed.scheme?.lowercased() == "http") ? "http" : "https"
            let portSuffix = parsed.port.map { ":\($0)" } ?? ""
            let cleanHost = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
            let primaryOrigin = "\(scheme)://\(rawHost)\(portSuffix)"
            let altHost = rawHost.hasPrefix("www.") ? cleanHost : "www.\(cleanHost)"
            let altOrigin = "\(scheme)://\(altHost)\(portSuffix)"

            // `/` is ASCII 0x2F and `0` is ASCII 0x30 -> `[origin + "/", origin + "0")` performs a pure B-tree index range scan!
            specsByKey[key] = TargetLookupSpec(
                cacheKey: key,
                sampleURL: trimmed,
                primaryPrefixLo: primaryOrigin + "/",
                primaryPrefixHi: primaryOrigin + "0",
                altPrefixLo: altOrigin + "/",
                altPrefixHi: altOrigin + "0"
            )
        }
        guard !specsByKey.isEmpty else { return [:] }

        var profileDirs = discoverChromiumProfileDirectories(userDataDir: userDataRoot)
        if let dirEntries = try? fm.contentsOfDirectory(atPath: userDataRoot) {
            for entry in dirEntries.sorted() where entry == "Default" || entry.hasPrefix("Profile ") {
                if !profileDirs.contains(entry) {
                    profileDirs.append(entry)
                }
            }
        }
        guard !profileDirs.isEmpty else { return [:] }

        let sql = """
        SELECT fb.image_data, COALESCE(fb.width, 0)
        FROM icon_mapping im
        JOIN favicon_bitmaps fb ON fb.icon_id = im.icon_id
        WHERE (im.page_url = ?1
            OR (im.page_url >= ?2 AND im.page_url < ?3)
            OR (im.page_url >= ?4 AND im.page_url < ?5))
          AND fb.image_data IS NOT NULL
          AND length(fb.image_data) > 32
          AND length(fb.image_data) <= 524288
        ORDER BY fb.width DESC, fb.last_updated DESC
        LIMIT 1;
        """

        var bestByKey: [String: (data: Data, width: Int)] = [:]
        let allSpecs = Array(specsByKey.values)

        for profDir in profileDirs {
            let faviconsDbPath = ((userDataRoot as NSString).appendingPathComponent(profDir) as NSString)
                .appendingPathComponent("Favicons")
            guard let tmpCopy = copySQLiteWithWALSidecars(at: faviconsDbPath) else { continue }
            defer { try? fm.removeItem(at: tmpCopy.deletingLastPathComponent()) }

            var db: OpaquePointer?
            guard sqlite3_open_v2(tmpCopy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                if let db { sqlite3_close(db) }
                continue
            }
            defer { if let db { sqlite3_close(db) } }

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { continue }
            defer { sqlite3_finalize(stmt) }

            for spec in allSpecs {
                if let existing = bestByKey[spec.cacheKey], existing.width >= 64 {
                    continue
                }
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_text(stmt, 1, spec.sampleURL, -1, SQLITE_IMPORTER_TRANSIENT)
                sqlite3_bind_text(stmt, 2, spec.primaryPrefixLo, -1, SQLITE_IMPORTER_TRANSIENT)
                sqlite3_bind_text(stmt, 3, spec.primaryPrefixHi, -1, SQLITE_IMPORTER_TRANSIENT)
                sqlite3_bind_text(stmt, 4, spec.altPrefixLo, -1, SQLITE_IMPORTER_TRANSIENT)
                sqlite3_bind_text(stmt, 5, spec.altPrefixHi, -1, SQLITE_IMPORTER_TRANSIENT)

                if sqlite3_step(stmt) == SQLITE_ROW {
                    let byteLen = Int(sqlite3_column_bytes(stmt, 0))
                    let width = Int(sqlite3_column_int(stmt, 1))
                    if byteLen > 32, let ptr = sqlite3_column_blob(stmt, 0) {
                        let blob = Data(bytes: ptr, count: byteLen)
                        if let prev = bestByKey[spec.cacheKey] {
                            if width > prev.width || (width == prev.width && blob.count > prev.data.count) {
                                bestByKey[spec.cacheKey] = (blob, width)
                            }
                        } else {
                            bestByKey[spec.cacheKey] = (blob, width)
                        }
                    }
                }
            }
        }

        return bestByKey.mapValues(\.data)
    }

    // MARK: - Chromium & Arc Multi-Profile Browser Extensions (`Extensions/` + Unpacked) Migrator

    private static let builtinIgnoredChromiumExtensionIds: Set<String> = [
        "nmmhkkegccagdldgiimedpiccmgmieda", // Chrome Web Store Payments
        "pkedcjkdefgpdelpbcmbmeomcjbeemfm", // Chrome Media Router
        "mhjfbmdgcfjbbpaeojofohoefgiehjai", // Chromium PDF Viewer
        "neajdppkdcdipfabeoofebfddakdcjhd", // Google Network Speech
        "aapocclcgogkmnckokdopfmhonfmgoek", // Default Slides Hosted App
        "aohghmighlieiainnegkcijnfilokake", // Default Docs Hosted App
        "felcaaldnbdncclmgdcncolpebgiejap", // Default Sheets Hosted App
        "apdfllckaahabafndbhieahigkjlhalf", // Default Drive Hosted App
        "blpcfgokakmgnkcojhhkbfbldkacnbeo", // Default YouTube Hosted App
        "pjkljhegncpnkpknbcohdijeoejaedia", // Default Gmail Hosted App
        "ennkphjdgehloodpbhlhldgbnhmacadg", // Edge internal component
        "mnojpmjdmbbfmejpflffifhffcmidifd", // Brave Shields component
        "lgjmpdmojkpocjcopdikifhejkkjglho"  // Brave Rewards component
    ]

    @discardableResult
    public static func importExtensionsFromBrowser(
        _ candidate: DetectedBrowserCandidate,
        into extensionManager: ArkoExtensionManager
    ) -> Int {
        guard candidate.kind != .safari else { return 0 }
        let fm = FileManager.default
        let userDataRoot: String = candidate.kind == .arc
            ? (candidate.rootPath as NSString).appendingPathComponent("User Data")
            : candidate.rootPath
        guard fm.fileExists(atPath: userDataRoot) else { return 0 }

        var relProfiles = discoverChromiumProfileDirectories(userDataDir: userDataRoot)
        if let entries = try? fm.contentsOfDirectory(atPath: userDataRoot) {
            for entry in entries.sorted() where entry == "Default" || entry.hasPrefix("Profile ") {
                if !relProfiles.contains(entry) {
                    relProfiles.append(entry)
                }
            }
        }
        let fullProfiles = relProfiles.map { (userDataRoot as NSString).appendingPathComponent($0) }
        return migrateChromiumExtensions(fromProfileDirectories: fullProfiles, into: extensionManager)
    }

    @discardableResult
    public static func backfillExtensionsFromDetectedBrowsers(
        into extensionManager: ArkoExtensionManager,
        preferArc: Bool = true,
        homeDirectory: String = NSHomeDirectory()
    ) -> (count: Int, sourceBrowser: ImportSourceBrowserKind?) {
        let detected = detectInstalledBrowsers(homeDirectory: homeDirectory)
            .filter { $0.kind != .safari }
        guard !detected.isEmpty else { return (0, nil) }

        let ordered: [DetectedBrowserCandidate]
        if preferArc {
            ordered = detected
        } else {
            let chromeFirst = detected.filter { $0.kind == .chrome }
            let rest = detected.filter { $0.kind != .chrome }
            ordered = chromeFirst + rest
        }

        for cand in ordered {
            let count = importExtensionsFromBrowser(cand, into: extensionManager)
            if count > 0 {
                return (count, cand.kind)
            }
        }
        return (0, nil)
    }

    private struct DiscoveredChromiumExtensionCandidate {
        let extId: String
        let sourceDirectoryURL: URL
        let isDeveloperUnpacked: Bool
        var isEnabled: Bool
        var hasActionUI: Bool
    }

    private static func migrateChromiumExtensions(
        fromProfileDirectories profileDirectories: [String],
        into extensionManager: ArkoExtensionManager
    ) -> Int {
        let fm = FileManager.default
        guard !profileDirectories.isEmpty else { return 0 }

        var explicitPinnedOrder: [String] = []
        var explicitPinnedSet = Set<String>()
        var candidatesById: [String: DiscoveredChromiumExtensionCandidate] = [:]
        var discoveryOrder: [String] = []

        for profileDir in profileDirectories where fm.fileExists(atPath: profileDir) {
            var mergedSettings: [String: [String: Any]] = [:]

            for prefFileName in ["Preferences", "Secure Preferences"] {
                let prefPath = (profileDir as NSString).appendingPathComponent(prefFileName)
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: prefPath)),
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let extRoot = json["extensions"] as? [String: Any]
                else { continue }

                for pinnedKey in ["pinned_extensions", "toolbar"] {
                    if let arr = extRoot[pinnedKey] as? [Any] {
                        for rawId in arr {
                            if let str = (rawId as? String)?.lowercased(),
                               ArkoExtensionManager.parseWebStoreExtensionId(from: str) == str,
                               explicitPinnedSet.insert(str).inserted {
                                explicitPinnedOrder.append(str)
                            }
                        }
                    }
                }

                if let settings = extRoot["settings"] as? [String: Any] {
                    for (rawKey, rawVal) in settings {
                        let extId = rawKey.lowercased()
                        guard let dict = rawVal as? [String: Any] else { continue }
                        if var existing = mergedSettings[extId] {
                            for (k, v) in dict {
                                existing[k] = v
                            }
                            mergedSettings[extId] = existing
                        } else {
                            mergedSettings[extId] = dict
                        }
                    }
                }
            }

            func inspectManifestEligibility(at dirURL: URL) -> (eligible: Bool, hasActionUI: Bool) {
                let manifestURL = dirURL.appendingPathComponent("manifest.json")
                guard let data = try? Data(contentsOf: manifestURL),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                else { return (false, false) }

                let mv = (obj["manifest_version"] as? Int) ?? 3
                guard mv == 2 || mv == 3 else { return (false, false) }
                // Skip pure browser themes and legacy hosted apps
                if obj["theme"] != nil || obj["app"] != nil {
                    return (false, false)
                }
                let hasAction = obj["action"] != nil || obj["browser_action"] != nil || obj["page_action"] != nil
                return (true, hasAction)
            }

            func evaluatePreferenceEntry(_ info: [String: Any]?, extId: String) -> (skip: Bool, enabled: Bool) {
                guard let info else { return (false, true) }
                if let location = info["location"] as? Int, (location == 5 || location == 10) {
                    return (true, false) // Internal Chromium component extension
                }
                if let state = info["state"] as? Int, state == 2 {
                    return (true, false) // Uninstalled external extension
                }
                let byDefault = (info["was_installed_by_default"] as? Bool) == true
                let byOEM = (info["was_installed_by_oem"] as? Bool) == true
                if (byDefault || byOEM) && !explicitPinnedSet.contains(extId) {
                    return (true, false) // Pre-installed default bloat not pinned by user
                }

                var enabled = true
                if let state = info["state"] as? Int, state == 0 {
                    enabled = false
                } else if let reasonsInt = info["disable_reasons"] as? Int, reasonsInt != 0 {
                    enabled = false
                } else if let reasonsArr = info["disable_reasons"] as? [Any], !reasonsArr.isEmpty {
                    enabled = false
                }
                return (false, enabled)
            }

            // 1. Scan `<profileDir>/Extensions/<32-char-id>/<latest-version>/manifest.json`
            let extensionsRootURL = URL(fileURLWithPath: (profileDir as NSString).appendingPathComponent("Extensions"), isDirectory: true)
            if let extDirs = try? fm.contentsOfDirectory(
                at: extensionsRootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for extDirURL in extDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    let extId = extDirURL.lastPathComponent.lowercased()
                    guard ArkoExtensionManager.parseWebStoreExtensionId(from: extId) == extId,
                          !builtinIgnoredChromiumExtensionIds.contains(extId)
                    else { continue }

                    let prefEval = evaluatePreferenceEntry(mergedSettings[extId], extId: extId)
                    guard !prefEval.skip else { continue }

                    guard let versionDirs = try? fm.contentsOfDirectory(
                        at: extDirURL,
                        includingPropertiesForKeys: [.isDirectoryKey],
                        options: [.skipsHiddenFiles]
                    ) else { continue }

                    let validVersionDirs = versionDirs.filter { vURL in
                        fm.fileExists(atPath: vURL.appendingPathComponent("manifest.json").path)
                    }
                    guard let bestVersionURL = validVersionDirs.max(by: { lhs, rhs in
                        compareChromiumVersionFolderNames(lhs.lastPathComponent, isLessThan: rhs.lastPathComponent)
                    }) else { continue }

                    let manifestCheck = inspectManifestEligibility(at: bestVersionURL)
                    guard manifestCheck.eligible else { continue }

                    if var existing = candidatesById[extId] {
                        existing.isEnabled = existing.isEnabled || prefEval.enabled
                        candidatesById[extId] = existing
                    } else {
                        candidatesById[extId] = DiscoveredChromiumExtensionCandidate(
                            extId: extId,
                            sourceDirectoryURL: bestVersionURL,
                            isDeveloperUnpacked: false,
                            isEnabled: prefEval.enabled,
                            hasActionUI: manifestCheck.hasActionUI
                        )
                        discoveryOrder.append(extId)
                    }
                }
            }

            // 2. Scan Developer Mode unpacked extensions (`location == 4`) from `extensions.settings`
            for (extId, info) in mergedSettings.sorted(by: { $0.key < $1.key }) {
                guard ArkoExtensionManager.parseWebStoreExtensionId(from: extId) == extId,
                      !builtinIgnoredChromiumExtensionIds.contains(extId),
                      (info["location"] as? Int) == 4,
                      let rawPath = (info["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawPath.isEmpty
                else { continue }

                let prefEval = evaluatePreferenceEntry(info, extId: extId)
                guard !prefEval.skip else { continue }

                let resolvedPath = rawPath.hasPrefix("/")
                    ? rawPath
                    : (profileDir as NSString).appendingPathComponent(rawPath)
                let devDirURL = URL(fileURLWithPath: resolvedPath, isDirectory: true)
                let manifestCheck = inspectManifestEligibility(at: devDirURL)
                guard manifestCheck.eligible else { continue }

                if var existing = candidatesById[extId] {
                    existing.isEnabled = existing.isEnabled || prefEval.enabled
                    candidatesById[extId] = existing
                } else {
                    candidatesById[extId] = DiscoveredChromiumExtensionCandidate(
                        extId: extId,
                        sourceDirectoryURL: devDirURL,
                        isDeveloperUnpacked: true,
                        isEnabled: prefEval.enabled,
                        hasActionUI: manifestCheck.hasActionUI
                    )
                    discoveryOrder.append(extId)
                }
            }
        }

        guard !candidatesById.isEmpty else { return 0 }

        // Order: explicitly pinned first (in user's toolbar order), then enabled with action UI, then remaining
        var orderedIds: [String] = []
        for pid in explicitPinnedOrder where candidatesById[pid] != nil && !orderedIds.contains(pid) {
            orderedIds.append(pid)
        }
        let remainingIds = discoveryOrder.filter { !orderedIds.contains($0) }.sorted { lhs, rhs in
            let a = candidatesById[lhs]!
            let b = candidatesById[rhs]!
            if a.isEnabled != b.isEnabled { return a.isEnabled && !b.isEnabled }
            if a.hasActionUI != b.hasActionUI { return a.hasActionUI && !b.hasActionUI }
            return false
        }
        orderedIds.append(contentsOf: remainingIds)

        let hasExplicitPinConfig = !explicitPinnedSet.isEmpty
        var autoPinRemainingBudget = 4
        var importedCount = 0

        let unpackedRoot = extensionManager.extensionsDirectoryURL
            .appendingPathComponent("unpacked", isDirectory: true)
        try? fm.createDirectory(at: unpackedRoot, withIntermediateDirectories: true)

        for extId in orderedIds {
            guard let cand = candidatesById[extId] else { continue }
            let shouldPin: Bool
            if hasExplicitPinConfig {
                shouldPin = cand.isEnabled && explicitPinnedSet.contains(extId)
            } else if cand.isEnabled && autoPinRemainingBudget > 0 {
                shouldPin = true
                autoPinRemainingBudget -= 1
            } else {
                shouldPin = false
            }

            if cand.isDeveloperUnpacked {
                if (try? extensionManager.installUnpackedExtension(
                    from: cand.sourceDirectoryURL,
                    sourceKind: "unpacked",
                    webStoreId: nil,
                    preferredExtensionId: extId,
                    enabled: cand.isEnabled,
                    pinnedInToolbar: shouldPin,
                    appendToEnd: true
                )) != nil {
                    importedCount += 1
                }
            } else {
                let targetDir = unpackedRoot.appendingPathComponent(extId, isDirectory: true)
                let stagingDir = unpackedRoot.appendingPathComponent(".staging-\(extId)-\(UUID().uuidString.lowercased())", isDirectory: true)
                defer { try? fm.removeItem(at: stagingDir) }

                guard (try? fm.copyItem(at: cand.sourceDirectoryURL, to: stagingDir)) != nil else {
                    continue
                }
                // Strip Chromium internal `_metadata` signature folder so `--load-extension` emits zero reserved-prefix warnings
                let metadataDir = stagingDir.appendingPathComponent("_metadata", isDirectory: true)
                if fm.fileExists(atPath: metadataDir.path) {
                    try? fm.removeItem(at: metadataDir)
                }

                try? fm.removeItem(at: targetDir)
                guard (try? fm.moveItem(at: stagingDir, to: targetDir)) != nil else {
                    continue
                }

                if (try? extensionManager.installUnpackedExtension(
                    from: targetDir,
                    sourceKind: "webstore",
                    webStoreId: extId,
                    preferredExtensionId: extId,
                    enabled: cand.isEnabled,
                    pinnedInToolbar: shouldPin,
                    appendToEnd: true
                )) != nil {
                    importedCount += 1
                }
            }
        }

        return importedCount
    }

    private static func compareChromiumVersionFolderNames(_ lhs: String, isLessThan rhs: String) -> Bool {
        let parseParts: (String) -> [Int] = { raw in
            raw.split(whereSeparator: { $0 == "." || $0 == "_" || $0 == "-" })
                .map { Int($0) ?? 0 }
        }
        let a = parseParts(lhs)
        let b = parseParts(rhs)
        let maxLen = max(a.count, b.count)
        for idx in 0..<maxLen {
            let av = idx < a.count ? a[idx] : 0
            let bv = idx < b.count ? b[idx] : 0
            if av != bv {
                return av < bv
            }
        }
        return lhs.localizedStandardCompare(rhs) == .orderedAscending
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
