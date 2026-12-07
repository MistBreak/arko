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

public struct NativeBrowserImportSummary: Sendable, Equatable {
    public var importedProfiles: Int
    public var importedSpaces: Int
    public var importedFolders: Int
    public var importedPinnedTabs: Int
    public var importedBookmarks: Int
    public var importedHistoryItems: Int
    public var importedCookies: Int
    public var importedPasswords: Int
    public var importedStorageProfiles: Int
    public var hasPendingStartupMigrations: Bool
    public var removedStarterSpaces: Int
    public var decryptedCookies: [DecryptedChromiumCookie]

    public init(
        importedProfiles: Int = 0,
        importedSpaces: Int = 0,
        importedFolders: Int = 0,
        importedPinnedTabs: Int = 0,
        importedBookmarks: Int = 0,
        importedHistoryItems: Int = 0,
        importedCookies: Int = 0,
        importedPasswords: Int = 0,
        importedStorageProfiles: Int = 0,
        hasPendingStartupMigrations: Bool = false,
        removedStarterSpaces: Int = 0,
        decryptedCookies: [DecryptedChromiumCookie] = []
    ) {
        self.importedProfiles = importedProfiles
        self.importedSpaces = importedSpaces
        self.importedFolders = importedFolders
        self.importedPinnedTabs = importedPinnedTabs
        self.importedBookmarks = importedBookmarks
        self.importedHistoryItems = importedHistoryItems
        self.importedCookies = importedCookies
        self.importedPasswords = importedPasswords
        self.importedStorageProfiles = importedStorageProfiles
        self.hasPendingStartupMigrations = hasPendingStartupMigrations
        self.removedStarterSpaces = removedStarterSpaces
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
    private static let maxSingleStorageFileBytes = 48 * 1024 * 1024
    private static let maxProfileStorageTotalBytes = 160 * 1024 * 1024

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
        replaceStarterSpaces: Bool = true,
        explicitSafeStoragePassword: String? = nil,
        cefUserDataRoot: URL? = nil,
        isCefPartitionLoaded: (@Sendable (String) -> Bool)? = nil
    ) -> NativeBrowserImportSummary {
        let shouldMigrateStorage = includeSiteStorage ?? includeSafeStorageCookies
        switch candidate.kind {
        case .arc:
            return importArcSidebarAndChromiumProfile(
                rootPath: candidate.rootPath,
                into: store,
                includeCookies: includeSafeStorageCookies,
                includePasswords: includeSavedPasswords,
                includeSiteStorage: shouldMigrateStorage,
                replaceStarterSpaces: replaceStarterSpaces,
                explicitSafeStoragePassword: explicitSafeStoragePassword,
                cefUserDataRoot: cefUserDataRoot,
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
                explicitSafeStoragePassword: explicitSafeStoragePassword,
                cefUserDataRoot: cefUserDataRoot,
                isCefPartitionLoaded: isCefPartitionLoaded
            )
        case .safari:
            return importSafariBookmarks(rootPath: candidate.rootPath, into: store)
        }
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
        guard let raw else { return "" }
        let stripped = raw.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x200B...0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF:
                return false
            default:
                return true
            }
        }
        return String(String.UnicodeScalarView(stripped))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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

        if arr.count >= 2, arr[0] is String, arr[1] is [String: Any] {
            var ids: [String] = []
            var i = 0
            while i + 1 < arr.count {
                if let id = (arr[i] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
                    ids.append(id)
                }
                i += 2
            }
            if !ids.isEmpty { return ids }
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

        let candidates: [Any?] = [
            primaryContainer["orderedSpaceIDs"],
            primaryContainer["spacesOrder"],
            primaryContainer["spaceIDs"],
            primaryContainer["spaceModels"],
            sidebar?["orderedSpaceIDs"],
            sidebar?["spacesOrder"],
            sidebar?["spaceModels"],
            firebaseSyncData?["orderedSpaceIDs"],
            firebaseSyncData?["spaceModels"],
            sidebarSyncState?["orderedSpaceIDs"],
            sidebarSyncState?["spaceModels"]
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
                for key in ["orderedSpaceIDs", "spacesOrder", "spaceIDs", "spaceModels"] {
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
        explicitSafeStoragePassword: String? = nil,
        cefUserDataRoot: URL? = nil,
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
                            var seenURLs = Set(existing.map(\.url))
                            for t in sub.tabs where !seenURLs.contains(t.url) {
                                seenURLs.insert(t.url)
                                existing.append((t.url, t.title))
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

            if !pendingSpaces.isEmpty {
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

                    var seenOpenURLs = Set<String>()
                    var firstTodayTabId: String?
                    for (openIdx, openTab) in spItem.unpinnedSubtree.tabs.prefix(50).enumerated() {
                        guard seenOpenURLs.insert(openTab.url).inserted else { continue }
                        let tid = "tab-\(spItem.cleanSpaceId)-open-\(openIdx)"
                        if firstTodayTabId == nil { firstTodayTabId = tid }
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

                    if firstTodayTabId == nil {
                        let landingId = "tab-\(spItem.cleanSpaceId)-newtab"
                        firstTodayTabId = landingId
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
                    }

                    store.upsertTabsTransaction(batchTabs)
                    if let firstTodayTabId {
                        prefs.activeTabBySpace[spItem.cleanSpaceId] = firstTodayTabId
                    }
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
        let profileDirsToScan = usedProfileDirsOrdered.isEmpty ? ["Default"] : usedProfileDirsOrdered
        let needsSafeStorageKey = includeCookies || includePasswords
        let cachedAesKey: Data? = needsSafeStorageKey
            ? (explicitSafeStoragePassword ?? readSafeStoragePasswordFromKeychain(for: .arc))
                .flatMap { deriveChromiumSafeStorageKey(password: $0) }
            : nil
        let targetCefRoot = cefUserDataRoot ?? defaultCefUserDataRoot()
        let partitionLoadedCheck = isCefPartitionLoaded ?? { _ in false }

        for profDir in profileDirsToScan {
            let fullProfileDir = (userDataRoot as NSString).appendingPathComponent(profDir)
            let subSummary = importChromiumSingleProfile(profileDir: fullProfileDir, into: store)
            summary.importedBookmarks += subSummary.importedBookmarks
            summary.importedHistoryItems += subSummary.importedHistoryItems

            let partition = partitionByProfileDir[profDir]
                ?? (profDir.caseInsensitiveCompare("Default") == .orderedSame ? "persist:default" : "persist:\(slugify(profDir))")

            if includeCookies {
                let cookies = extractChromiumCookiesWithKey(
                    aesKey: cachedAesKey,
                    profileDir: fullProfileDir,
                    targetPartitionId: partition
                )
                summary.decryptedCookies.append(contentsOf: cookies)
            }

            if includePasswords, let cachedAesKey {
                let pwOutcome = migrateChromiumPasswordsForProfile(
                    sourceAesKey: cachedAesKey,
                    sourceProfileDir: fullProfileDir,
                    targetPartitionId: partition,
                    cefUserDataRoot: targetCefRoot,
                    isPartitionLoadedInCef: partitionLoadedCheck(partition)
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
                    isPartitionLoadedInCef: partitionLoadedCheck(partition)
                )
                if storageOutcome.filesCopied > 0 {
                    summary.importedStorageProfiles += 1
                }
                if storageOutcome.stagedForStartup {
                    summary.hasPendingStartupMigrations = true
                }
            }
        }
        summary.importedCookies = summary.decryptedCookies.count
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
        explicitSafeStoragePassword: String? = nil,
        cefUserDataRoot: URL? = nil,
        isCefPartitionLoaded: (@Sendable (String) -> Bool)? = nil
    ) -> NativeBrowserImportSummary {
        var summary = NativeBrowserImportSummary()
        let profileDirs = discoverChromiumProfileDirectories(userDataDir: userDataDir)
        let activeSpacePartition = store.loadSpaces().first(where: { $0.id == store.loadPreferences().activeSpaceId })?.profileDirectory
            ?? store.loadSpaces().first?.profileDirectory
            ?? "persist:default"

        let needsSafeStorageKey = includeCookies || includePasswords
        let cachedAesKey: Data? = needsSafeStorageKey
            ? (explicitSafeStoragePassword ?? readSafeStoragePasswordFromKeychain(for: browserKind))
                .flatMap { deriveChromiumSafeStorageKey(password: $0) }
            : nil
        let targetCefRoot = cefUserDataRoot ?? defaultCefUserDataRoot()
        let partitionLoadedCheck = isCefPartitionLoaded ?? { _ in false }

        for profDir in profileDirs {
            let fullPath = (userDataDir as NSString).appendingPathComponent(profDir)
            let sub = importChromiumSingleProfile(profileDir: fullPath, into: store)
            summary.importedBookmarks += sub.importedBookmarks
            summary.importedHistoryItems += sub.importedHistoryItems

            let targetPartition = profDir == profileDirs.first
                ? activeSpacePartition
                : (profDir.caseInsensitiveCompare("Default") == .orderedSame ? "persist:default" : "persist:\(slugify(profDir))")

            if includeCookies, profDir == profileDirs.first {
                let cookies = extractChromiumCookiesWithKey(
                    aesKey: cachedAesKey,
                    profileDir: fullPath,
                    targetPartitionId: targetPartition
                )
                summary.decryptedCookies.append(contentsOf: cookies)
            }

            if includePasswords, let cachedAesKey, profDir == profileDirs.first {
                let pwOutcome = migrateChromiumPasswordsForProfile(
                    sourceAesKey: cachedAesKey,
                    sourceProfileDir: fullPath,
                    targetPartitionId: targetPartition,
                    cefUserDataRoot: targetCefRoot,
                    isPartitionLoadedInCef: partitionLoadedCheck(targetPartition)
                )
                summary.importedPasswords += pwOutcome.migratedCount
                if pwOutcome.stagedForStartup {
                    summary.hasPendingStartupMigrations = true
                }
            }

            if includeSiteStorage, profDir == profileDirs.first {
                let storageOutcome = migrateChromiumSiteStorageForProfile(
                    sourceProfileDir: fullPath,
                    targetPartitionId: targetPartition,
                    cefUserDataRoot: targetCefRoot,
                    isPartitionLoadedInCef: partitionLoadedCheck(targetPartition)
                )
                if storageOutcome.filesCopied > 0 {
                    summary.importedStorageProfiles += 1
                }
                if storageOutcome.stagedForStartup {
                    summary.hasPendingStartupMigrations = true
                }
            }
        }
        summary.importedCookies = summary.decryptedCookies.count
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
            func walkNode(_ node: Any) {
                guard let dict = node as? [String: Any] else { return }
                if let type = dict["type"] as? String, type == "url",
                   let rawURL = dict["url"] as? String,
                   isImportableWebURL(rawURL) {
                    let cleanURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    if seenBookmarkURLs.insert(cleanURL).inserted {
                        let name = sanitizeDisplayText(dict["name"] as? String).nilIfEmpty ?? cleanURL
                        store.upsertBookmark(ArkoBookmarkRecord(url: cleanURL, title: name))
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
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let url = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                        let rawTitle = sqlite3_column_text(stmt, 1).map { String(cString: $0) }
                        let visits = Int(sqlite3_column_int(stmt, 2))
                        if isImportableWebURL(url) {
                            let cleanTitle = sanitizeDisplayText(rawTitle).nilIfEmpty ?? url
                            store.recordHistoryVisit(url: url, title: cleanTitle, explicitVisitCount: max(1, visits))
                            summary.importedHistoryItems += 1
                        }
                    }
                }
                sqlite3_finalize(stmt)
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
        func walkSafari(_ dict: [String: Any]) {
            // Skip Safari's internal Reading List / History proxy folders if empty or non-http
            if let rawURL = dict["URLString"] as? String, isImportableWebURL(rawURL) {
                let cleanURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
                if seenURLs.insert(cleanURL).inserted {
                    let uriDict = dict["URIDictionary"] as? [String: Any]
                    let title = sanitizeDisplayText((uriDict?["title"] as? String) ?? (dict["Title"] as? String)).nilIfEmpty ?? cleanURL
                    store.upsertBookmark(ArkoBookmarkRecord(url: cleanURL, title: title))
                    summary.importedBookmarks += 1
                }
            }
            if let children = dict["Children"] as? [[String: Any]] {
                for ch in children { walkSafari(ch) }
            }
        }
        walkSafari(plist)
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
        let serviceCandidates = kind == .chrome
            ? ["Chrome Safe Storage", "Google Chrome Safe Storage", "Chromium Safe Storage"]
            : [spec.service]

        for service in serviceCandidates {
            let queries: [[String: Any]] = [
                [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: spec.account,
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne
                ],
                [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne
                ]
            ]
            for query in queries {
                var item: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &item)
                if status == errSecSuccess,
                   let data = item as? Data,
                   let pw = String(data: data, encoding: .utf8),
                   !pw.isEmpty {
                    return pw
                }
            }
        }
        return nil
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

        let sql = """
        SELECT host_key, name, value, encrypted_value, path, is_secure, is_httponly, expires_utc,
               \(hasExpiresExpr), \(isPersistentExpr), \(sameSiteExpr)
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
            let scheme = effectiveSecure ? "https" : "http"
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

    // MARK: - Chromium `Local Storage` (`leveldb`) & `IndexedDB` Origin Storage Migrator

    private static func copyOriginStorageDirectoryExcludingLocks(
        from srcDir: URL,
        to dstDir: URL,
        remainingByteBudget: inout Int
    ) -> Int {
        let fm = FileManager.default
        guard remainingByteBudget > 0,
              let entries = try? fm.contentsOfDirectory(
                  at: srcDir,
                  includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
                  options: []
              )
        else { return 0 }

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
            guard remainingByteBudget > 0 else { break }
            let name = entry.lastPathComponent
            if name == "LOCK" || name.hasSuffix(".tmp") || name.hasPrefix(".org.chromium") {
                continue
            }
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            let destChild = dstDir.appendingPathComponent(name)
            if values?.isDirectory == true {
                copiedFiles += copyOriginStorageDirectoryExcludingLocks(
                    from: entry,
                    to: destChild,
                    remainingByteBudget: &remainingByteBudget
                )
            } else if values?.isRegularFile == true {
                let fileSize = values?.fileSize ?? 0
                if fileSize > maxSingleStorageFileBytes || fileSize > remainingByteBudget {
                    continue
                }
                try? fm.removeItem(at: destChild)
                if (try? fm.copyItem(at: entry, to: destChild)) != nil {
                    remainingByteBudget -= fileSize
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
        let relTargets = ["Local Storage/leveldb", "IndexedDB"]
        let existingRelTargets = relTargets.filter { rel in
            fm.fileExists(atPath: (sourceProfileDir as NSString).appendingPathComponent(rel))
        }
        guard !existingRelTargets.isEmpty else { return (0, false) }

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

        for rel in existingRelTargets {
            let srcURL = URL(fileURLWithPath: (sourceProfileDir as NSString).appendingPathComponent(rel), isDirectory: true)
            let dstURL = destBaseDir.appendingPathComponent(rel, isDirectory: true)

            // Build into a sibling `.staging` directory first so LevelDB files are never half-mixed with previous state
            let tempDstURL = dstURL.deletingLastPathComponent().appendingPathComponent(dstURL.lastPathComponent + ".arko_staging", isDirectory: true)
            try? fm.removeItem(at: tempDstURL)
            let count = copyOriginStorageDirectoryExcludingLocks(
                from: srcURL,
                to: tempDstURL,
                remainingByteBudget: &budget
            )
            if count > 0 {
                try? fm.removeItem(at: dstURL)
                try? fm.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? fm.moveItem(at: tempDstURL, to: dstURL)) != nil {
                    totalCopied += count
                } else {
                    try? fm.removeItem(at: tempDstURL)
                }
            } else {
                try? fm.removeItem(at: tempDstURL)
            }
        }

        return (totalCopied, isPartitionLoadedInCef && totalCopied > 0)
    }

    /// Applies any staged `Login Data.staged`, `Local Storage/leveldb`, and `IndexedDB` migrations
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

            // 1. Merge or move `Login Data.staged`
            let stagedLoginDb = stagedProfileDir.appendingPathComponent("Login Data.staged")
            if fm.fileExists(atPath: stagedLoginDb.path) {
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

            // 2. Replace `Local Storage/leveldb` and `IndexedDB` cleanly while CEF holds zero file locks
            for rel in ["Local Storage/leveldb", "IndexedDB"] {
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
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
