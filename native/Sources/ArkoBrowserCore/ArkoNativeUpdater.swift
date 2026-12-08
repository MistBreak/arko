import CryptoKit
import Foundation

public struct ArkoUpdateState: Sendable, Equatable {
    public enum Status: String, Sendable, Equatable {
        case idle
        case checking
        case available
        case upToDate
        case downloading
        case downloaded
        case error
    }

    public var status: Status
    public var currentVersion: String
    public var latestVersion: String?
    public var releaseName: String?
    public var releaseNotes: String?
    public var releaseHTMLURL: String?
    public var downloadURL: String?
    public var assetName: String?
    public var expectedSHA512Base64: String?
    public var downloadedFilePath: String?
    public var errorMessage: String?

    public init(
        status: Status = .idle,
        currentVersion: String = "0.6.1"
    ) {
        self.status = status
        self.currentVersion = currentVersion
    }
}

public enum ArkoNativeUpdater {
    public static let githubLatestReleaseAPI = "https://api.github.com/repos/MistBreak/arko/releases/latest"
    public static let githubReleasesPage = "https://github.com/MistBreak/arko/releases"

    public static func isNewerVersion(_ remote: String, than current: String) -> Bool {
        let clean: (String) -> [Int] = { raw in
            let stripped = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
                .split(separator: "-").first.map(String.init) ?? raw
            return stripped.split(separator: ".").map { Int($0) ?? 0 }
        }
        let r = clean(remote)
        let c = clean(current)
        let count = max(r.count, c.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let cv = i < c.count ? c[i] : 0
            if rv != cv { return rv > cv }
        }
        return false
    }

    public static func checkLatestRelease(currentVersion: String) async -> ArkoUpdateState {
        var state = ArkoUpdateState(status: .checking, currentVersion: currentVersion)
        guard let url = URL(string: githubLatestReleaseAPI) else {
            state.status = .error
            state.errorMessage = "Invalid release API URL"
            return state
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("ArkoBrowser/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode == 404 {
                state.status = .upToDate
                state.latestVersion = currentVersion
                return state
            }
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                state.status = .upToDate
                return state
            }
            let tag = ((obj["tag_name"] as? String) ?? currentVersion)
                .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            state.latestVersion = tag
            state.releaseName = (obj["name"] as? String) ?? "v\(tag)"
            state.releaseNotes = obj["body"] as? String
            state.releaseHTMLURL = (obj["html_url"] as? String) ?? githubReleasesPage

            if let assets = obj["assets"] as? [[String: Any]] {
                let preferred = assets.first {
                    let name = (($0["name"] as? String) ?? "").lowercased()
                    return name.hasSuffix(".dmg") && (name.contains("arm64") || name.contains("mac") || name.contains("universal") || !name.contains("win"))
                } ?? assets.first {
                    (($0["name"] as? String) ?? "").lowercased().hasSuffix(".dmg")
                } ?? assets.first {
                    let name = (($0["name"] as? String) ?? "").lowercased()
                    return name.hasSuffix(".zip") && name.contains("mac")
                }
                if let preferred {
                    state.assetName = preferred["name"] as? String
                    state.downloadURL = preferred["browser_download_url"] as? String
                }
                if let manifestAsset = assets.first(where: { (($0["name"] as? String) ?? "") == "latest-mac.yml" }),
                   let ymlURLStr = manifestAsset["browser_download_url"] as? String,
                   let ymlURL = URL(string: ymlURLStr),
                   let (ymlData, _) = try? await URLSession.shared.data(from: ymlURL),
                   let ymlText = String(data: ymlData, encoding: .utf8),
                   let targetAssetName = state.assetName {
                    state.expectedSHA512Base64 = parseExpectedSHA512(fromLatestMacYml: ymlText, forAsset: targetAssetName)
                }
            }

            state.status = isNewerVersion(tag, than: currentVersion) ? .available : .upToDate
            return state
        } catch {
            state.status = .error
            state.errorMessage = error.localizedDescription
            return state
        }
    }

    public static func parseExpectedSHA512(fromLatestMacYml yaml: String, forAsset assetName: String) -> String? {
        let lines = yaml.components(separatedBy: .newlines)
        var currentURLMatched = false
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- url:") || trimmed.hasPrefix("path:") {
                let val = trimmed.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) ?? ""
                currentURLMatched = (val == assetName)
            } else if currentURLMatched && trimmed.hasPrefix("sha512:") {
                let hash = trimmed.dropFirst("sha512:".count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !hash.isEmpty { return hash }
            }
        }
        return nil
    }

    public static func computeFileSHA512Base64(at fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        let digest = SHA512.hash(data: data)
        return Data(digest).base64EncodedString()
    }

    public static func downloadAsset(
        from rawURL: String,
        fileName: String,
        expectedSHA512Base64: String? = nil
    ) async throws -> URL {
        guard let url = URL(string: rawURL) else {
            throw NSError(domain: "ArkoNativeUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid asset URL"])
        }
        let (tempURL, _) = try await URLSession.shared.download(from: url)
        if let expected = expectedSHA512Base64?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty {
            let actual = try computeFileSHA512Base64(at: tempURL)
            if actual != expected {
                try? FileManager.default.removeItem(at: tempURL)
                throw NSError(
                    domain: "ArkoNativeUpdater",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "SHA-512 integrity check failed for downloaded update package"]
                )
            }
        }
        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dest = downloadsDir.appendingPathComponent(fileName.isEmpty ? "Arko-Update.dmg" : fileName)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tempURL, to: dest)
        return dest
    }
}
