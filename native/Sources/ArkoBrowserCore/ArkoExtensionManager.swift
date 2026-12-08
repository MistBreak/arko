import CryptoKit
import Foundation

public struct ArkoExtensionContentScriptRule: Codable, Sendable, Equatable {
    public var matches: [String]
    public var jsFiles: [String]
    public var cssFiles: [String]
    public var runAt: String

    public init(
        matches: [String] = [],
        jsFiles: [String] = [],
        cssFiles: [String] = [],
        runAt: String = "document_idle"
    ) {
        self.matches = matches
        self.jsFiles = jsFiles
        self.cssFiles = cssFiles
        self.runAt = runAt
    }
}

public struct ArkoExtensionRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var version: String
    public var manifestVersion: Int
    public var summary: String
    public var directoryPath: String
    public var sourceKind: String // "unpacked" | "webstore"
    public var webStoreId: String?
    public var iconRelativePath: String?
    public var popupRelativePath: String?
    public var optionsRelativePath: String?
    public var serviceWorkerPath: String?
    public var permissions: [String]
    public var hostPermissions: [String]
    public var contentScripts: [ArkoExtensionContentScriptRule]
    public var enabled: Bool
    public var pinnedInToolbar: Bool
    public var installedAtMs: Int64

    public init(
        id: String,
        name: String,
        version: String,
        manifestVersion: Int = 3,
        summary: String = "",
        directoryPath: String,
        sourceKind: String = "unpacked",
        webStoreId: String? = nil,
        iconRelativePath: String? = nil,
        popupRelativePath: String? = nil,
        optionsRelativePath: String? = nil,
        serviceWorkerPath: String? = nil,
        permissions: [String] = [],
        hostPermissions: [String] = [],
        contentScripts: [ArkoExtensionContentScriptRule] = [],
        enabled: Bool = true,
        pinnedInToolbar: Bool = true,
        installedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.manifestVersion = manifestVersion
        self.summary = summary
        self.directoryPath = directoryPath
        self.sourceKind = sourceKind
        self.webStoreId = webStoreId
        self.iconRelativePath = iconRelativePath
        self.popupRelativePath = popupRelativePath
        self.optionsRelativePath = optionsRelativePath
        self.serviceWorkerPath = serviceWorkerPath
        self.permissions = permissions
        self.hostPermissions = hostPermissions
        self.contentScripts = contentScripts
        self.enabled = enabled
        self.pinnedInToolbar = pinnedInToolbar
        self.installedAtMs = installedAtMs
    }

    public var chromeExtensionPopupURL: String? {
        guard let popup = popupRelativePath?.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")),
              !popup.isEmpty
        else { return nil }
        return "chrome-extension://\(id)/\(popup)"
    }

    public var localPopupFileURL: URL? {
        guard let popup = popupRelativePath?.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")),
              !popup.isEmpty
        else { return nil }
        let fileURL = URL(fileURLWithPath: directoryPath).appendingPathComponent(popup)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    public var chromeExtensionOptionsURL: String? {
        guard let opts = optionsRelativePath?.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")),
              !opts.isEmpty
        else { return nil }
        return "chrome-extension://\(id)/\(opts)"
    }

    public var localOptionsFileURL: URL? {
        guard let opts = optionsRelativePath?.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")),
              !opts.isEmpty
        else { return nil }
        let fileURL = URL(fileURLWithPath: directoryPath).appendingPathComponent(opts)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    public var iconFileURL: URL? {
        guard let rel = iconRelativePath?.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")),
              !rel.isEmpty
        else { return nil }
        let fileURL = URL(fileURLWithPath: directoryPath).appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }
}

public enum ArkoExtensionError: LocalizedError, Sendable, Equatable {
    case manifestMissing(String)
    case invalidManifest(String)
    case invalidWebStoreIdentifier(String)
    case invalidCRXContainer(String)
    case unpackFailed(String)
    case networkDownloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .manifestMissing(let p):
            return "manifest.json not found in extension folder: \(p)"
        case .invalidManifest(let detail):
            return "Invalid Chrome extension manifest.json: \(detail)"
        case .invalidWebStoreIdentifier(let raw):
            return "Invalid Chrome Web Store URL or 32-char extension ID: \(raw)"
        case .invalidCRXContainer(let detail):
            return "Invalid CRX extension package: \(detail)"
        case .unpackFailed(let detail):
            return "Failed to unpack extension archive: \(detail)"
        case .networkDownloadFailed(let detail):
            return "Chrome Web Store download failed: \(detail)"
        }
    }
}

/// Manages Chrome MV3 / MV2 extensions for Arko's Embedded Chromium (CEF M156) runtime:
/// - Loads local unpacked MV3 extension folders (`manifest.json`),
/// - Downloads & unpacks signed `.crx3` packages directly from Chrome Web Store URLs / IDs,
/// - Computes Chromium's exact `a`–`p` 32-char `chrome-extension://<id>` identifiers,
/// - Synchronizes `autoload_paths.txt` for `--load-extension` in `CEFBridgeObjC`,
/// - Evaluates URL `match_patterns` for zero-restart live content script injection.
public final class ArkoExtensionManager: @unchecked Sendable {
    public let extensionsDirectoryURL: URL
    private let registryFileURL: URL
    private let autoloadPathsFileURL: URL
    private let lock = NSLock()

    private struct CompiledContentScriptRule {
        let matches: [String]
        let combinedSnippet: String
    }

    private var cachedRegistry: [ArkoExtensionRecord]?
    private var cachedCompiledContentScripts: [CompiledContentScriptRule]?
    private static let patternRegexLock = NSLock()
    nonisolated(unsafe) private static var patternRegexCache: [String: NSRegularExpression] = [:]

    public init(extensionsDirectoryURL: URL? = nil) {
        let fm = FileManager.default
        if let custom = extensionsDirectoryURL {
            self.extensionsDirectoryURL = custom
        } else {
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.extensionsDirectoryURL = appSupport
                .appendingPathComponent("Arko", isDirectory: true)
                .appendingPathComponent("CEFUserData", isDirectory: true)
                .appendingPathComponent("ArkoExtensions", isDirectory: true)
        }
        try? fm.createDirectory(at: self.extensionsDirectoryURL, withIntermediateDirectories: true)
        self.registryFileURL = self.extensionsDirectoryURL.appendingPathComponent("extensions-registry.json")
        self.autoloadPathsFileURL = self.extensionsDirectoryURL.appendingPathComponent("autoload_paths.txt")
    }

    // MARK: - Chromium Deterministic 32-char `a`–`p` ID Computation (`crx_file::id_util`)

    public static func mpdecimalEncodeFirst16Bytes(_ digestBytes: [UInt8]) -> String {
        var chars: [Character] = []
        chars.reserveCapacity(32)
        for byte in digestBytes.prefix(16) {
            let hi = (byte >> 4) & 0x0F
            let lo = byte & 0x0F
            chars.append(Character(UnicodeScalar(UInt8(97) + hi)))
            chars.append(Character(UnicodeScalar(UInt8(97) + lo)))
        }
        return String(chars)
    }

    public static func computeChromiumExtensionId(
        manifestKeyBase64: String? = nil,
        canonicalDirectoryPath: String
    ) -> String {
        if let keyB64 = manifestKeyBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
           !keyB64.isEmpty {
            let stripped = keyB64
                .replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
                .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
                .components(separatedBy: .whitespacesAndNewlines)
                .joined()
            if let keyData = Data(base64Encoded: stripped), !keyData.isEmpty {
                let digest = SHA256.hash(data: keyData)
                return mpdecimalEncodeFirst16Bytes(Array(digest))
            }
        }
        let resolvedPath = URL(fileURLWithPath: canonicalDirectoryPath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        let digest = SHA256.hash(data: Data(resolvedPath.utf8))
        return mpdecimalEncodeFirst16Bytes(Array(digest))
    }

    // MARK: - Chrome Web Store URL / 32-char Extension ID Parser

    public static func parseWebStoreExtensionId(from rawInput: String) -> String? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isValidExtId: (String) -> Bool = { candidate in
            guard candidate.count == 32 else { return false }
            return candidate.unicodeScalars.allSatisfy { $0.value >= 97 && $0.value <= 112 } // 'a'...'p'
        }

        let lower = trimmed.lowercased()
        if isValidExtId(lower) {
            return lower
        }

        if let url = URL(string: trimmed) {
            let components = url.pathComponents.map { $0.lowercased() }
            for part in components.reversed() where isValidExtId(part) {
                return part
            }
        }

        if let regex = Self.webStoreIdRegex {
            let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if let match = regex.firstMatch(in: trimmed, options: [], range: nsRange),
               let r = Range(match.range(at: 1), in: trimmed) {
                let found = String(trimmed[r]).lowercased()
                if isValidExtId(found) {
                    return found
                }
            }
        }
        return nil
    }

    private static let webStoreIdRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "(?<![a-z0-9])([a-p]{32})(?![a-z0-9])",
        options: [.caseInsensitive]
    )

    private static func deterministicFNV1aHex(_ text: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for b in text.utf8 {
            hash ^= UInt64(b)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    public static func chromeWebStoreCRXDownloadURL(extensionId: String, chromiumVersion: String = "156.0.8078.129") -> URL? {
        guard let cleanId = parseWebStoreExtensionId(from: extensionId) else { return nil }
        let encodedX = "id%3D\(cleanId)%26installsource%3Dondemand%26uc"
        let urlStr = "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=\(chromiumVersion)&acceptformat=crx2,crx3&x=\(encodedX)"
        return URL(string: urlStr)
    }

    /// Extracts the 32-char `a`–`p` extension ID only when `rawURL` is an actual Chrome Web Store extension detail page.
    public static func parseChromeWebStoreDetailExtensionId(from rawURL: String) -> String? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmed),
              let host = parsed.host?.lowercased()
        else { return nil }
        let pathLower = parsed.path.lowercased()
        let isStoreDetail =
            (host == "chromewebstore.google.com" && pathLower.contains("/detail/")) ||
            (host == "chrome.google.com" && pathLower.contains("/webstore/detail/"))
        guard isStoreDetail else { return nil }
        return parseWebStoreExtensionId(from: parsed.path)
    }

    // MARK: - CRX3 / CRX2 Container Binary Parser (Extracts Embedded ZIP + Signer Public Key)

    public static func extractZipPayloadAndPublicKeyFromCRX(
        _ data: Data
    ) throws -> (zipData: Data, publicKeyDER: Data?) {
        // Accept plain ZIP directly (`PK\x03\x04`)
        if data.count >= 4,
           data[data.startIndex] == 0x50,
           data[data.startIndex + 1] == 0x4B,
           data[data.startIndex + 2] == 0x03,
           data[data.startIndex + 3] == 0x04 {
            return (data, nil)
        }

        guard data.count >= 16 else {
            throw ArkoExtensionError.invalidCRXContainer("Buffer smaller than 16-byte CRX header")
        }

        let bytes = [UInt8](data.prefix(16))
        // Magic "Cr24"
        guard bytes[0] == 0x43, bytes[1] == 0x72, bytes[2] == 0x32, bytes[3] == 0x34 else {
            throw ArkoExtensionError.invalidCRXContainer("Missing Cr24 magic header")
        }

        let readU32LE: (Int) -> UInt32 = { offset in
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }

        let version = readU32LE(4)
        if version == 3 {
            let headerLen = Int(readU32LE(8))
            let zipOffset = 12 + headerLen
            guard headerLen >= 0, zipOffset < data.count else {
                throw ArkoExtensionError.invalidCRXContainer("CRX3 header length exceeds package size")
            }
            let protoSlice = data.subdata(in: 12..<zipOffset)
            let pubKey = extractFirstPublicKeyFromCRX3Proto(protoSlice)
            let zipSlice = data.subdata(in: zipOffset..<data.count)
            return (zipSlice, pubKey)
        } else if version == 2 {
            let pubKeyLen = Int(readU32LE(8))
            let sigLen = Int(readU32LE(12))
            let zipOffset = 16 + pubKeyLen + sigLen
            guard pubKeyLen >= 0, sigLen >= 0, zipOffset < data.count else {
                throw ArkoExtensionError.invalidCRXContainer("CRX2 header lengths exceed package size")
            }
            let pubKey = pubKeyLen > 0 ? data.subdata(in: 16..<(16 + pubKeyLen)) : nil
            let zipSlice = data.subdata(in: zipOffset..<data.count)
            return (zipSlice, pubKey)
        } else {
            throw ArkoExtensionError.invalidCRXContainer("Unsupported CRX format version: \(version)")
        }
    }

    /// Minimal Protobuf wire-format reader for `crx_file::CrxFileHeader`:
    /// Field 2 (`sha256_with_rsa`) or Field 3 (`sha256_with_ecdsa`) -> nested Field 1 (`public_key` bytes).
    private static func extractFirstPublicKeyFromCRX3Proto(_ proto: Data) -> Data? {
        let buf = [UInt8](proto)
        var idx = 0

        func readVarint(_ pos: inout Int, limit: Int) -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while pos < limit && shift < 64 {
                let b = buf[pos]
                pos += 1
                result |= UInt64(b & 0x7F) << shift
                if (b & 0x80) == 0 {
                    return result
                }
                shift += 7
            }
            return nil
        }

        while idx < buf.count {
            guard let tag = readVarint(&idx, limit: buf.count) else { break }
            let fieldNum = tag >> 3
            let wireType = tag & 0x07
            switch wireType {
            case 0:
                _ = readVarint(&idx, limit: buf.count)
            case 1:
                idx += 8
            case 5:
                idx += 4
            case 2:
                guard let lenU64 = readVarint(&idx, limit: buf.count) else { return nil }
                let len = Int(lenU64)
                guard len >= 0, idx + len <= buf.count else { return nil }
                if fieldNum == 2 || fieldNum == 3 {
                    // Parse nested `AsymmetricKeyProof` for Field 1 (`public_key`)
                    var subPos = idx
                    let subEnd = idx + len
                    while subPos < subEnd {
                        guard let subTag = readVarint(&subPos, limit: subEnd) else { break }
                        let subField = subTag >> 3
                        let subWire = subTag & 0x07
                        if subWire == 2 {
                            guard let subLenU64 = readVarint(&subPos, limit: subEnd) else { break }
                            let subLen = Int(subLenU64)
                            guard subLen >= 0, subPos + subLen <= subEnd else { break }
                            if subField == 1 && subLen > 0 {
                                return Data(buf[subPos..<(subPos + subLen)])
                            }
                            subPos += subLen
                        } else if subWire == 0 {
                            _ = readVarint(&subPos, limit: subEnd)
                        } else {
                            break
                        }
                    }
                }
                idx += len
            default:
                return nil
            }
        }
        return nil
    }

    // MARK: - Registry Persistence & `--load-extension` Autoload Sync

    public func loadInstalledExtensions() -> [ArkoExtensionRecord] {
        lock.lock()
        defer { lock.unlock() }
        return loadRegistryUnlocked()
    }

    @discardableResult
    public func reloadInstalledExtensions() -> [ArkoExtensionRecord] {
        lock.lock()
        defer { lock.unlock() }
        cachedRegistry = nil
        cachedCompiledContentScripts = nil
        return loadRegistryUnlocked()
    }

    public func autoloadExtensionPathsCSV() -> String {
        let enabledDirs = loadInstalledExtensions()
            .filter { $0.enabled && FileManager.default.fileExists(atPath: URL(fileURLWithPath: $0.directoryPath).appendingPathComponent("manifest.json").path) }
            .map(\.directoryPath)
        return enabledDirs.joined(separator: ",")
    }

    @discardableResult
    public func installUnpackedExtension(
        from directoryURL: URL,
        sourceKind: String = "unpacked",
        webStoreId: String? = nil,
        preferredExtensionId: String? = nil,
        enabled: Bool? = nil,
        pinnedInToolbar: Bool? = nil,
        appendToEnd: Bool = false
    ) throws -> ArkoExtensionRecord {
        let canonicalURL = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        var parsed = try Self.parseExtensionDirectory(
            canonicalURL,
            sourceKind: sourceKind,
            webStoreId: webStoreId,
            preferredExtensionId: preferredExtensionId
        )
        if let enabled {
            parsed.enabled = enabled
        }
        if let pinnedInToolbar {
            parsed.pinnedInToolbar = pinnedInToolbar
        }

        lock.lock()
        defer { lock.unlock() }
        var list = loadRegistryUnlocked()
        if let existingIdx = list.firstIndex(where: {
            $0.id == parsed.id ||
            $0.directoryPath == parsed.directoryPath ||
            (parsed.webStoreId != nil && $0.webStoreId == parsed.webStoreId)
        }) {
            var merged = parsed
            merged.enabled = enabled ?? list[existingIdx].enabled
            merged.pinnedInToolbar = pinnedInToolbar ?? list[existingIdx].pinnedInToolbar
            list[existingIdx] = merged
            parsed = merged
        } else if appendToEnd {
            list.append(parsed)
        } else {
            list.insert(parsed, at: 0)
        }
        saveRegistryAndAutoloadUnlocked(list)
        return parsed
    }

    @discardableResult
    public func unpackAndInstallCRXData(
        _ crxData: Data,
        preferredWebStoreId: String? = nil
    ) throws -> ArkoExtensionRecord {
        let (zipData, pubKeyDER) = try Self.extractZipPayloadAndPublicKeyFromCRX(crxData)
        let pubKeyB64 = pubKeyDER?.base64EncodedString()
        let computedId: String
        if let pubKeyB64 {
            computedId = Self.computeChromiumExtensionId(manifestKeyBase64: pubKeyB64, canonicalDirectoryPath: "")
        } else if let wsId = preferredWebStoreId, let valid = Self.parseWebStoreExtensionId(from: wsId) {
            computedId = valid
        } else {
            let digest = SHA256.hash(data: zipData)
            computedId = Self.mpdecimalEncodeFirst16Bytes(Array(digest))
        }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("arko-crx-\(UUID().uuidString.lowercased())", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        let zipFile = stagingDir.appendingPathComponent("package.zip")
        try zipData.write(to: zipFile, options: .atomic)

        let unpackTarget = extensionsDirectoryURL
            .appendingPathComponent("unpacked", isDirectory: true)
            .appendingPathComponent(computedId, isDirectory: true)
        if fm.fileExists(atPath: unpackTarget.path) {
            try? fm.removeItem(at: unpackTarget)
        }
        try fm.createDirectory(at: unpackTarget, withIntermediateDirectories: true)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-x", "-k", zipFile.path, unpackTarget.path]
        try proc.run()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0 else {
            throw ArkoExtensionError.unpackFailed("ditto exited with status \(proc.terminationStatus)")
        }

        // Inject `"key"` into manifest.json if extracted from CRX header so Chromium preserves exact Web Store Extension ID
        let manifestURL = unpackTarget.appendingPathComponent("manifest.json")
        if let pubKeyB64,
           let rawManifest = try? Data(contentsOf: manifestURL),
           var jsonObj = (try? JSONSerialization.jsonObject(with: rawManifest)) as? [String: Any],
           jsonObj["key"] == nil {
            jsonObj["key"] = pubKeyB64
            if let updated = try? JSONSerialization.data(withJSONObject: jsonObj, options: [.prettyPrinted, .sortedKeys]) {
                try? updated.write(to: manifestURL, options: .atomic)
            }
        }

        return try installUnpackedExtension(
            from: unpackTarget,
            sourceKind: preferredWebStoreId != nil ? "webstore" : "unpacked",
            webStoreId: preferredWebStoreId ?? computedId
        )
    }

    public func installFromChromeWebStore(
        input: String,
        chromiumVersion: String = "156.0.8078.129"
    ) async throws -> ArkoExtensionRecord {
        guard let extId = Self.parseWebStoreExtensionId(from: input),
              let downloadURL = Self.chromeWebStoreCRXDownloadURL(extensionId: extId, chromiumVersion: chromiumVersion)
        else {
            throw ArkoExtensionError.invalidWebStoreIdentifier(input)
        }

        var req = URLRequest(url: downloadURL)
        req.timeoutInterval = 30
        req.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(chromiumVersion) Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw ArkoExtensionError.networkDownloadFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ArkoExtensionError.networkDownloadFailed("HTTP \(http.statusCode)")
        }
        guard data.count > 32 else {
            throw ArkoExtensionError.networkDownloadFailed("Empty CRX response (extension may require Chrome Web Store sign-in or paid license)")
        }
        return try unpackAndInstallCRXData(data, preferredWebStoreId: extId)
    }

    public func setExtensionEnabled(_ id: String, enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        var list = loadRegistryUnlocked()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].enabled = enabled
        saveRegistryAndAutoloadUnlocked(list)
    }

    public func setExtensionPinned(_ id: String, pinned: Bool) {
        lock.lock()
        defer { lock.unlock() }
        var list = loadRegistryUnlocked()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].pinnedInToolbar = pinned
        saveRegistryAndAutoloadUnlocked(list)
    }

    public func removeExtension(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        var list = loadRegistryUnlocked()
        if let hit = list.first(where: { $0.id == id }),
           hit.directoryPath.hasPrefix(extensionsDirectoryURL.path) {
            try? FileManager.default.removeItem(atPath: hit.directoryPath)
        }
        list.removeAll { $0.id == id }
        saveRegistryAndAutoloadUnlocked(list)
    }

    // MARK: - Live Zero-Restart Content Script Injection Builder

    public static func matchesChromePattern(url rawURL: String, pattern: String) -> Bool {
        let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if p == "<all_urls>" || p == "*://*/*" {
            return rawURL.hasPrefix("http://") || rawURL.hasPrefix("https://")
        }
        guard let parsed = URL(string: rawURL),
              let scheme = parsed.scheme?.lowercased(),
              let host = parsed.host?.lowercased()
        else { return false }

        guard let schemeSep = p.range(of: "://") else { return false }
        let patScheme = String(p[..<schemeSep.lowerBound]).lowercased()
        if patScheme == "*" {
            guard scheme == "http" || scheme == "https" else { return false }
        } else if patScheme != scheme {
            return false
        }

        let rest = String(p[schemeSep.upperBound...])
        let slashIdx = rest.firstIndex(of: "/") ?? rest.endIndex
        let patHost = String(rest[..<slashIdx]).lowercased()
        let patPath = slashIdx < rest.endIndex ? String(rest[slashIdx...]) : "/*"

        if patHost != "*" {
            if patHost.hasPrefix("*.") {
                let domainSuffix = String(patHost.dropFirst(2))
                if host != domainSuffix && !host.hasSuffix("." + domainSuffix) {
                    return false
                }
            } else if host != patHost {
                return false
            }
        }

        let actualPath = (parsed.path.isEmpty ? "/" : parsed.path) + (parsed.query.map { "?\($0)" } ?? "")
        let regex: NSRegularExpression? = {
            patternRegexLock.lock()
            defer { patternRegexLock.unlock() }
            if let hit = patternRegexCache[patPath] {
                return hit
            }
            let escapedRegex = NSRegularExpression.escapedPattern(for: patPath)
                .replacingOccurrences(of: "\\*", with: ".*")
            guard let compiled = try? NSRegularExpression(pattern: "^\(escapedRegex)$") else {
                return nil
            }
            if patternRegexCache.count > 256 {
                patternRegexCache.removeAll(keepingCapacity: true)
            }
            patternRegexCache[patPath] = compiled
            return compiled
        }()
        if let regex {
            let range = NSRange(actualPath.startIndex..<actualPath.endIndex, in: actualPath)
            return regex.firstMatch(in: actualPath, options: [], range: range) != nil
        }
        return false
    }

    public func buildMatchingContentScriptPayload(for rawURL: String) -> String? {
        let compiledRules: [CompiledContentScriptRule] = {
            lock.lock()
            defer { lock.unlock() }
            if let hit = cachedCompiledContentScripts {
                return hit
            }
            let built = compileEnabledContentScriptsUnlocked(from: loadRegistryUnlocked())
            cachedCompiledContentScripts = built
            return built
        }()
        guard !compiledRules.isEmpty else { return nil }

        var matchedSnippets: [String] = []
        for rule in compiledRules {
            if rule.matches.contains(where: { Self.matchesChromePattern(url: rawURL, pattern: $0) }) {
                matchedSnippets.append(rule.combinedSnippet)
            }
        }
        return matchedSnippets.isEmpty ? nil : matchedSnippets.joined(separator: "\n")
    }

    private func compileEnabledContentScriptsUnlocked(from allExtensions: [ArkoExtensionRecord]) -> [CompiledContentScriptRule] {
        let extensions = allExtensions.filter(\.enabled)
        guard !extensions.isEmpty else { return [] }

        var compiled: [CompiledContentScriptRule] = []
        for ext in extensions {
            let baseDir = URL(fileURLWithPath: ext.directoryPath)
            for rule in ext.contentScripts {
                var ruleSnippets: [String] = []
                for cssRel in rule.cssFiles {
                    let cssURL = baseDir.appendingPathComponent(cssRel)
                    if let cssText = try? String(contentsOf: cssURL, encoding: .utf8),
                       !cssText.isEmpty,
                       let jsonStrData = try? JSONSerialization.data(withJSONObject: [cssText]),
                       let jsonArr = String(data: jsonStrData, encoding: .utf8) {
                        let cssHash = Self.deterministicFNV1aHex(cssRel)
                        ruleSnippets.append("""
                        (() => {
                          const marker = "arko-ext-css-\(ext.id)-\(cssHash)";
                          if (document.getElementById(marker)) return;
                          const s = document.createElement("style");
                          s.id = marker;
                          s.textContent = (\(jsonArr))[0];
                          (document.head || document.documentElement)?.appendChild(s);
                        })();
                        """)
                    }
                }
                for jsRel in rule.jsFiles {
                    let jsURL = baseDir.appendingPathComponent(jsRel)
                    if let jsText = try? String(contentsOf: jsURL, encoding: .utf8), !jsText.isEmpty {
                        let jsHash = Self.deterministicFNV1aHex(jsRel)
                        ruleSnippets.append("""
                        (() => {
                          const guardKey = "$arkoExtRan_\(ext.id)_\(jsHash)";
                          if (globalThis[guardKey]) return;
                          globalThis[guardKey] = true;
                          try {
                            \(jsText)
                          } catch (_) {}
                        })();
                        """)
                    }
                }
                if !ruleSnippets.isEmpty {
                    compiled.append(
                        CompiledContentScriptRule(
                            matches: rule.matches,
                            combinedSnippet: ruleSnippets.joined(separator: "\n")
                        )
                    )
                }
            }
        }
        return compiled
    }

    // MARK: - Manifest.json + `_locales` I18n Parser

    public static func parseExtensionDirectory(
        _ dirURL: URL,
        sourceKind: String = "unpacked",
        webStoreId: String? = nil,
        preferredExtensionId: String? = nil
    ) throws -> ArkoExtensionRecord {
        let manifestURL = dirURL.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw ArkoExtensionError.manifestMissing(dirURL.path)
        }

        let data = try Data(contentsOf: manifestURL)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ArkoExtensionError.invalidManifest("Root must be a JSON object")
        }

        let mv = (obj["manifest_version"] as? Int) ?? 3
        guard mv == 2 || mv == 3 else {
            throw ArkoExtensionError.invalidManifest("Unsupported manifest_version \(mv)")
        }

        let defaultLocale = (obj["default_locale"] as? String) ?? "en"
        let localeMessages = loadLocaleMessages(in: dirURL, defaultLocale: defaultLocale)

        let rawName = (obj["name"] as? String) ?? dirURL.lastPathComponent
        let resolvedName = resolveLocalizedMessage(rawName, messages: localeMessages)
        let version = (obj["version"] as? String) ?? "1.0.0"
        let rawDesc = (obj["description"] as? String) ?? ""
        let resolvedDesc = resolveLocalizedMessage(rawDesc, messages: localeMessages)

        let keyB64 = obj["key"] as? String
        let canonicalPath = dirURL.resolvingSymlinksInPath().standardizedFileURL.path
        let extId: String
        if let keyB64, !keyB64.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            extId = computeChromiumExtensionId(
                manifestKeyBase64: keyB64,
                canonicalDirectoryPath: canonicalPath
            )
        } else if let pref = preferredExtensionId, let validPref = parseWebStoreExtensionId(from: pref) {
            extId = validPref
        } else {
            extId = computeChromiumExtensionId(
                manifestKeyBase64: nil,
                canonicalDirectoryPath: canonicalPath
            )
        }

        // Icon resolution (`128` -> `48` -> `32` -> `16` -> `action.default_icon`)
        var iconRel: String?
        if let icons = obj["icons"] as? [String: Any] {
            for sizeKey in ["128", "64", "48", "32", "16"] {
                if let p = icons[sizeKey] as? String, !p.isEmpty {
                    iconRel = p
                    break
                }
            }
        }

        let actionDict = (obj["action"] as? [String: Any])
            ?? (obj["browser_action"] as? [String: Any])
            ?? (obj["page_action"] as? [String: Any])

        if iconRel == nil, let actionDict {
            if let iconStr = actionDict["default_icon"] as? String, !iconStr.isEmpty {
                iconRel = iconStr
            } else if let iconMap = actionDict["default_icon"] as? [String: Any] {
                for sizeKey in ["128", "48", "32", "19", "16"] {
                    if let p = iconMap[sizeKey] as? String, !p.isEmpty {
                        iconRel = p
                        break
                    }
                }
            }
        }

        let popupRel = actionDict?["default_popup"] as? String
        let optionsRel = (obj["options_page"] as? String)
            ?? ((obj["options_ui"] as? [String: Any])?["page"] as? String)
        let swRel = ((obj["background"] as? [String: Any])?["service_worker"] as? String)

        let perms = ((obj["permissions"] as? [Any]) ?? []).compactMap { $0 as? String }
        let hostPerms = ((obj["host_permissions"] as? [Any]) ?? []).compactMap { $0 as? String }

        var rules: [ArkoExtensionContentScriptRule] = []
        if let rawCS = obj["content_scripts"] as? [[String: Any]] {
            for entry in rawCS {
                let matches = (entry["matches"] as? [String]) ?? []
                let js = (entry["js"] as? [String]) ?? []
                let css = (entry["css"] as? [String]) ?? []
                let runAt = (entry["run_at"] as? String) ?? "document_idle"
                if !matches.isEmpty && (!js.isEmpty || !css.isEmpty) {
                    rules.append(ArkoExtensionContentScriptRule(
                        matches: matches,
                        jsFiles: js,
                        cssFiles: css,
                        runAt: runAt
                    ))
                }
            }
        }

        return ArkoExtensionRecord(
            id: extId,
            name: resolvedName,
            version: version,
            manifestVersion: mv,
            summary: resolvedDesc,
            directoryPath: canonicalPath,
            sourceKind: sourceKind,
            webStoreId: webStoreId,
            iconRelativePath: iconRel,
            popupRelativePath: popupRel,
            optionsRelativePath: optionsRel,
            serviceWorkerPath: swRel,
            permissions: perms,
            hostPermissions: hostPerms,
            contentScripts: rules,
            enabled: true,
            pinnedInToolbar: true
        )
    }

    private static func loadLocaleMessages(in dirURL: URL, defaultLocale: String) -> [String: String] {
        let localesDir = dirURL.appendingPathComponent("_locales", isDirectory: true)
        let candidates = [defaultLocale, "zh_CN", "en", "en_US"]
        for loc in candidates {
            let msgFile = localesDir.appendingPathComponent(loc).appendingPathComponent("messages.json")
            if let data = try? Data(contentsOf: msgFile),
               let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                var map: [String: String] = [:]
                for (k, v) in dict {
                    if let sub = v as? [String: Any], let m = sub["message"] as? String {
                        map[k.lowercased()] = m
                    }
                }
                if !map.isEmpty {
                    return map
                }
            }
        }
        return [:]
    }

    private static func resolveLocalizedMessage(_ raw: String, messages: [String: String]) -> String {
        guard raw.hasPrefix("__MSG_") && raw.hasSuffix("__") && raw.count > 8 else {
            return raw
        }
        let start = raw.index(raw.startIndex, offsetBy: 6)
        let end = raw.index(raw.endIndex, offsetBy: -2)
        let key = String(raw[start..<end]).lowercased()
        return messages[key] ?? raw
    }

    // MARK: - Private Storage Helpers

    private func loadRegistryUnlocked() -> [ArkoExtensionRecord] {
        if let cachedRegistry {
            return cachedRegistry
        }
        guard let data = try? Data(contentsOf: registryFileURL),
              let decoded = try? JSONDecoder().decode([ArkoExtensionRecord].self, from: data)
        else {
            cachedRegistry = []
            return []
        }
        cachedRegistry = decoded
        return decoded
    }

    private func saveRegistryAndAutoloadUnlocked(_ list: [ArkoExtensionRecord]) {
        cachedRegistry = list
        cachedCompiledContentScripts = nil
        if let encoded = try? JSONEncoder().encode(list) {
            try? encoded.write(to: registryFileURL, options: .atomic)
        }
        let activeDirs = list
            .filter { $0.enabled && FileManager.default.fileExists(atPath: URL(fileURLWithPath: $0.directoryPath).appendingPathComponent("manifest.json").path) }
            .map(\.directoryPath)
            .joined(separator: "\n")
        try? Data(activeDirs.utf8).write(to: autoloadPathsFileURL, options: .atomic)
    }
}
