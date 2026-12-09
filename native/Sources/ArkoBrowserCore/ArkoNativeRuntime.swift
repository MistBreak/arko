import Foundation
import NaturalLanguage

/// Arc-aligned 3-tier vertical tab hierarchy.
public enum ArcTabTier: String, Codable, Sendable, Equatable, CaseIterable {
    case favorites
    case pinned
    case today
}

/// Hardware web-surface rendering backend kind for Route A Adaptive Dual-Engine.
public enum WebSurfaceBackendKind: String, Codable, Sendable, Equatable {
    case nativeWebKit120Hz = "native_webkit_120hz"
    case embeddedCEF = "cef_chrome_runtime"
}

/// Arc-aligned window presentation modes (Main Window, Little Arc quick lookup, Peek overlay, Offscreen Shadow Agent).
public enum ArcWindowMode: Codable, Sendable, Equatable {
    case mainBrowser
    case littleArc
    case peek(parentTabId: UInt64)
    case shadowAgent
}

/// Split View layout orientation and computed viewport frame for NSView / CAMetalLayer compositing.
public enum SplitOrientation: String, Codable, Sendable, Equatable {
    case horizontal
    case vertical
}

public enum OmniboxIntent: String, Sendable, Equatable {
    case internalRoute
    case directUrl
    case webSearch
    case diaAiPrompt
    case blockedUnsafeScheme
}

public struct OmniboxDecision: Sendable, Equatable {
    public let intent: OmniboxIntent
    public let normalizedTarget: String
    public let displayQuery: String
    public let isSafe: Bool

    public init(
        intent: OmniboxIntent,
        normalizedTarget: String,
        displayQuery: String,
        isSafe: Bool
    ) {
        self.intent = intent
        self.normalizedTarget = normalizedTarget
        self.displayQuery = displayQuery
        self.isSafe = isSafe
    }
}

public struct FrameworkRuntimeStatus: Sendable, Equatable {
    public let isCefFrameworkAvailable: Bool
    public let backendKind: WebSurfaceBackendKind
    public let backendMode: String
    public let resolvedPath: String
    public let detail: String

    public init(
        isCefFrameworkAvailable: Bool,
        backendKind: WebSurfaceBackendKind,
        backendMode: String,
        resolvedPath: String,
        detail: String
    ) {
        self.isCefFrameworkAvailable = isCefFrameworkAvailable
        self.backendKind = backendKind
        self.backendMode = backendMode
        self.resolvedPath = resolvedPath
        self.detail = detail
    }
}

public struct AgentSecurityDecision: Sendable, Equatable {
    public let allowed: Bool
    public let requiresUserConfirmation: Bool
    public let reason: String

    public init(allowed: Bool, requiresUserConfirmation: Bool, reason: String) {
        self.allowed = allowed
        self.requiresUserConfirmation = requiresUserConfirmation
        self.reason = reason
    }
}

public struct ViewportRect: Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct CompositorViewportPlan: Sendable, Equatable {
    public let canvasFrame: ViewportRect
    public let topBarFrame: ViewportRect
    public let primaryClipFrame: ViewportRect
    public let primaryInnerBounds: ViewportRect
    public let secondaryClipFrame: ViewportRect
    public let secondaryInnerBounds: ViewportRect
    public let splitDividerFrame: ViewportRect
    public let cornerRadius: Double
}

public struct SpringStepResult: Sendable, Equatable {
    public let position: Double
    public let velocity: Double
    public let settled: Bool
}

public struct ArkoInteractiveElement: Sendable, Equatable {
    public let refTag: String
    public let axNodeId: Int32
    public let role: String
    public let label: String
    public let value: String
    public let isEditable: Bool

    public init(
        refTag: String,
        axNodeId: Int32,
        role: String,
        label: String,
        value: String,
        isEditable: Bool
    ) {
        self.refTag = refTag
        self.axNodeId = axNodeId
        self.role = role
        self.label = label
        self.value = value
        self.isEditable = isEditable
    }
}

public struct CapturedNetworkAPIPayload: Sendable, Equatable, Codable {
    public let url: String
    public let method: String
    public let status: Int
    public let mimeType: String
    public let bodyPreview: String

    public init(url: String, method: String, status: Int, mimeType: String, bodyPreview: String) {
        self.url = url
        self.method = method
        self.status = status
        self.mimeType = mimeType
        self.bodyPreview = bodyPreview
    }
}

public struct ArkoTabContextPayload: Sendable, Equatable {
    public let tabKey: String
    public let spaceId: String
    public let url: String
    public let title: String
    public let selectedText: String
    public let pageExcerpt: String
    public let elements: [ArkoInteractiveElement]
    public let networkAPIs: [CapturedNetworkAPIPayload]

    public init(
        tabKey: String,
        spaceId: String,
        url: String,
        title: String,
        selectedText: String,
        pageExcerpt: String = "",
        elements: [ArkoInteractiveElement] = [],
        networkAPIs: [CapturedNetworkAPIPayload] = []
    ) {
        self.tabKey = tabKey
        self.spaceId = spaceId
        self.url = url
        self.title = title
        self.selectedText = selectedText
        self.pageExcerpt = pageExcerpt
        self.elements = elements
        self.networkAPIs = networkAPIs
    }

    public static func build(
        tabKey: String,
        spaceId: String,
        url: String,
        title: String,
        selectedText: String,
        pageExcerpt: String,
        nodes: [(id: Int32, role: String, label: String, value: String, interactive: Bool, editable: Bool)],
        networkAPIs: [CapturedNetworkAPIPayload] = []
    ) -> ArkoTabContextPayload {
        var interactiveElements: [ArkoInteractiveElement] = []
        var refIndex = 1
        for node in nodes where node.interactive || node.editable {
            interactiveElements.append(
                ArkoInteractiveElement(
                    refTag: "[e\(refIndex)]",
                    axNodeId: node.id,
                    role: node.role,
                    label: node.label,
                    value: node.value,
                    isEditable: node.editable
                )
            )
            refIndex += 1
        }
        return ArkoTabContextPayload(
            tabKey: tabKey,
            spaceId: spaceId,
            url: url,
            title: title,
            selectedText: ArkoNativeRuntime.redactSensitivePII(selectedText),
            pageExcerpt: ArkoNativeRuntime.redactSensitivePII(pageExcerpt),
            elements: interactiveElements,
            networkAPIs: networkAPIs
        )
    }

    public func renderAgentPromptBlock() -> String {
        var lines: [String] = [
            "[@tab id=\(tabKey) space=\(spaceId)] \(title) (\(url))"
        ]
        if !selectedText.isEmpty {
            lines.append("Selected: \"\(selectedText)\"")
        }
        if !pageExcerpt.isEmpty {
            lines.append("Content:\n\(pageExcerpt.prefix(6000))")
        }
        if !networkAPIs.isEmpty {
            lines.append("Structured Network API Responses:")
            for api in networkAPIs.prefix(6) {
                lines.append("  [\(api.method) \(api.status)] \(api.url) -> \(api.bodyPreview.prefix(800))")
            }
        }
        for el in elements {
            let editBadge = el.isEditable ? " [editable]" : ""
            lines.append("  \(el.refTag) <\(el.role)>\(editBadge) \"\(el.label)\"")
        }
        return lines.joined(separator: "\n")
    }
}

/// Pure Swift 6 Route A Adaptive Dual-Engine Coordinator, Semantic Omnibox & PII Classifier,
/// O(1) Hysteresis Telemetry Registry, and 120Hz Zero-Reflow Compositor Physics Core.
public final class ArkoNativeRuntime: @unchecked Sendable {
    public static let embeddedCefChromiumVersion = "156.0.8078.129"
    public static let embeddedCefChromiumMilestone = 156

    public struct TabTelemetrySnapshot: Sendable, Equatable {
        public let isLoading: Bool
        public let quantizedProgress: Double
        public let canGoBack: Bool
        public let canGoForward: Bool
        public let isAudioPlaying: Bool
        public let activeBackend: WebSurfaceBackendKind
        public let generation: UInt64

        public init(
            isLoading: Bool = false,
            quantizedProgress: Double = 0.0,
            canGoBack: Bool = false,
            canGoForward: Bool = false,
            isAudioPlaying: Bool = false,
            activeBackend: WebSurfaceBackendKind = .nativeWebKit120Hz,
            generation: UInt64 = 0
        ) {
            self.isLoading = isLoading
            self.quantizedProgress = quantizedProgress
            self.canGoBack = canGoBack
            self.canGoForward = canGoForward
            self.isAudioPlaying = isAudioPlaying
            self.activeBackend = activeBackend
            self.generation = generation
        }
    }

    private let lock = NSLock()
    public let chromiumBaselineVersion: String
    private var telemetrySlots: [String: TabTelemetrySnapshot] = [:]
    private var telemetryGenerationCounter: UInt64 = 0

    public init(chromiumVersion: String = ArkoNativeRuntime.embeddedCefChromiumVersion) {
        self.chromiumBaselineVersion = chromiumVersion
    }

    public var chromiumMilestone: Int {
        if let first = chromiumBaselineVersion.split(separator: ".").first,
           let m = Int(first) {
            return m
        }
        return Self.embeddedCefChromiumMilestone
    }

    public var internalScheme: String { "arko" }

    // MARK: - 1. Framework & Dual-Engine Linkage Discovery

    public func probeFrameworkLinkage(explicitPath: String = "") -> FrameworkRuntimeStatus {
        var candidates: [String] = []
        if !explicitPath.isEmpty {
            candidates.append(explicitPath)
        }
        if let envPath = ProcessInfo.processInfo.environment["ARKO_CHROMIUM_FRAMEWORK_PATH"],
           !envPath.isEmpty {
            candidates.append(envPath)
        }
        let execURL = URL(fileURLWithPath: CommandLine.arguments.first ?? "")
        let bundledCef = execURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Frameworks/Chromium Embedded Framework.framework/Chromium Embedded Framework")
            .path
        candidates.append(bundledCef)
        candidates.append(".cache/cef/extracted/Release/Chromium Embedded Framework.framework/Chromium Embedded Framework")
        candidates.append("../.cache/cef/extracted/Release/Chromium Embedded Framework.framework/Chromium Embedded Framework")

        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return FrameworkRuntimeStatus(
                isCefFrameworkAvailable: true,
                backendKind: .embeddedCEF,
                backendMode: "cef_chrome_runtime_dual_engine",
                resolvedPath: path,
                detail: "Adaptive Dual-Engine active (WebKit 120Hz ProMotion + Pure CEF_RUNTIME_STYLE_CHROME at \(path))"
            )
        }

        return FrameworkRuntimeStatus(
            isCefFrameworkAvailable: false,
            backendKind: .nativeWebKit120Hz,
            backendMode: "native_webkit_120hz_surface",
            resolvedPath: "",
            detail: "Running Swift 6 Low-Power 120Hz WebKit surface (CEF Chrome Runtime hot-activates inside Arko.app)"
        )
    }

    /// Route A True Adaptive Dual-Engine Resolution:
    /// - Always routes `chrome://`, `chrome-extension://`, and Chrome Web Store URLs to `CEF_RUNTIME_STYLE_CHROME` when available.
    /// - Always routes internal `arko://` surfaces and low-power reading/documentation/article domains in `.auto` mode to 120Hz WebKit,
    ///   while routing complex web apps, DevTools, WebRTC, and local dev servers in `.auto` mode to full Chrome Runtime!
    public static func resolveEngine(
        preference: SpaceEnginePreference,
        url: String,
        cefAvailable: Bool,
        existingBackend: WebSurfaceBackendKind? = nil
    ) -> WebSurfaceBackendKind {
        guard cefAvailable else { return .nativeWebKit120Hz }

        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if lower.hasPrefix("arko://") || lower.hasPrefix("dia://") {
            return .nativeWebKit120Hz
        }

        if isMandatoryCefRuntimeURL(lower) {
            return .embeddedCEF
        }

        switch preference {
        case .webkitLowPower:
            return .nativeWebKit120Hz
        case .chromiumFull:
            return .embeddedCEF
        case .auto:
            // In-Tab Engine Affinity: when navigating inside an already-live tab in `.auto` mode,
            // avoid tearing down the live renderer (which breaks Back/Forward BFCache & adds ~200ms
            // cross-engine swap latency) unless the target URL specifically requires full Chromium!
            if let existingBackend {
                if existingBackend == .embeddedCEF {
                    return .embeddedCEF
                }
                if existingBackend == .nativeWebKit120Hz && !requiresFullChromiumInAutoMode(lower) {
                    return .nativeWebKit120Hz
                }
            }
            if isWebKitLowPowerPreferredURL(lower) {
                return .nativeWebKit120Hz
            }
            return .embeddedCEF
        }
    }

    public static func isMandatoryCefRuntimeURL(_ lowerURL: String) -> Bool {
        lowerURL.hasPrefix("chrome://") ||
            lowerURL.hasPrefix("chrome-extension://") ||
            lowerURL.contains("chromewebstore.google.com") ||
            lowerURL.contains("chrome.google.com/webstore") ||
            lowerURL.contains("accounts.google.com")
    }

    private static let chromiumHeavyAppHostSuffixes: [String] = [
        "figma.com",
        "meet.google.com",
        "docs.google.com",
        "drive.google.com",
        "mail.google.com",
        "discord.com",
        "slack.com",
        "notion.so",
        "feishu.cn",
        "larksuite.com",
        "linear.app",
        "youtube.com",
        "bilibili.com",
        "twitch.tv",
        "spotify.com",
        "netflix.com",
        "vercel.com",
        "codesandbox.io",
        "stackblitz.com"
    ]

    public static func requiresFullChromiumInAutoMode(_ lowerURL: String) -> Bool {
        if isMandatoryCefRuntimeURL(lowerURL) {
            return true
        }
        guard let components = URLComponents(string: lowerURL),
              let host = components.host?.lowercased(),
              !host.isEmpty
        else {
            return false
        }
        if host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0" || host.hasSuffix(".local") {
            return true
        }
        for suffix in chromiumHeavyAppHostSuffixes {
            if host == suffix || host.hasSuffix("." + suffix) {
                return true
            }
        }
        return false
    }

    /// Evaluates whether an Omnibox candidate is safe and high-confidence enough for hidden background
    /// Speculative Prerendering (`GET` idempotent document load, non-incognito, zero auth/logout/checkout side-effects).
    public static func shouldSpeculativelyPrerender(
        rawQuery: String,
        targetURL: String,
        isFromHistoryOrBookmark: Bool,
        isIncognito: Bool
    ) -> Bool {
        guard !isIncognito else { return false }
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 3,
              !q.hasPrefix("/"),
              !q.hasPrefix("?"),
              !q.hasPrefix("@"),
              !q.contains(" ")
        else { return false }

        let cleanTarget = targetURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerTarget = cleanTarget.lowercased()
        guard let comps = URLComponents(string: cleanTarget),
              let scheme = comps.scheme?.lowercased(),
              let host = comps.host?.lowercased(),
              !host.isEmpty
        else { return false }

        let isLocal = (host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0")
        guard scheme == "https" || (scheme == "http" && isLocal) else {
            return false
        }

        // Never speculatively prerender URLs whose GET navigation could mutate state or trigger auth/payment flows!
        let pathAndQuery = (comps.path + "?" + (comps.query ?? "")).lowercased()
        let unsafeTokens = [
            "logout", "log-out", "signout", "sign-out", "unsubscribe",
            "delete", "remove", "cancel", "revoke", "reset",
            "oauth", "authorize", "callback", "sso", "saml",
            "checkout", "payment", "pay", "confirm", "verify", "token="
        ]
        for tok in unsafeTokens where pathAndQuery.contains(tok) {
            return false
        }

        if isFromHistoryOrBookmark {
            let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            let strippedQuery = q
                .replacingOccurrences(of: "https://", with: "")
                .replacingOccurrences(of: "http://", with: "")
                .replacingOccurrences(of: "www.", with: "")
            return cleanHost.hasPrefix(strippedQuery) ||
                lowerTarget.contains("://\(strippedQuery)") ||
                lowerTarget.contains("://www.\(strippedQuery)")
        }

        // Direct typed domain: require >= 4 chars and a valid explicit TLD or localhost port
        guard q.count >= 4 else { return false }
        if isLocal {
            return comps.port != nil || q.hasPrefix("localhost")
        }
        guard let lastDot = host.lastIndex(of: ".") else { return false }
        let tld = String(host[host.index(after: lastDot)...])
        let highConfidenceTLDs: Set<String> = [
            "com", "cn", "org", "net", "io", "dev", "ai", "app",
            "edu", "gov", "co", "me", "tv", "gg", "sh", "uk", "jp", "de", "hk", "tw"
        ]
        return highConfidenceTLDs.contains(tld)
    }

    public static func urlsMatchForSpeculativeAdoption(_ prerenderedURL: String, _ requestedURL: String) -> Bool {
        func normalize(_ raw: String) -> String {
            var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while s.count > 8 && s.hasSuffix("/") {
                s.removeLast()
            }
            if let comps = URLComponents(string: s),
               let scheme = comps.scheme?.lowercased(),
               let host = comps.host?.lowercased() {
                let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                let portPart = comps.port.map { ":\($0)" } ?? ""
                var pathPart = comps.percentEncodedPath
                while pathPart.hasSuffix("/") { pathPart.removeLast() }
                let queryPart = comps.percentEncodedQuery.map { "?\($0)" } ?? ""
                return "\(scheme)://\(cleanHost)\(portPart)\(pathPart)\(queryPart)"
            }
            return s.lowercased()
        }
        let a = normalize(prerenderedURL)
        let b = normalize(requestedURL)
        return !a.isEmpty && a == b
    }

    private static let webkitLowPowerHostSuffixes: [String] = [
        "wikipedia.org",
        "wikimedia.org",
        "developer.apple.com",
        "swift.org",
        "news.ycombinator.com",
        "arxiv.org",
        "medium.com",
        "substack.com",
        "nytimes.com",
        "theverge.com",
        "arstechnica.com",
        "bbc.com",
        "reuters.com",
        "mdn.io",
        "mozilla.org"
    ]

    public static func isWebKitLowPowerPreferredURL(_ lowerURL: String) -> Bool {
        if lowerURL.hasSuffix(".pdf") || lowerURL.hasSuffix(".md") || lowerURL.hasSuffix(".txt") {
            return true
        }
        guard let components = URLComponents(string: lowerURL),
              let host = components.host?.lowercased(),
              !host.isEmpty
        else {
            return false
        }
        for suffix in webkitLowPowerHostSuffixes {
            if host == suffix || host.hasSuffix("." + suffix) {
                return true
            }
        }
        return false
    }

    // MARK: - 2. On-Device Semantic Omnibox Classifier & Local PII Redactor

    public static func normalizeInternalURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "dia://newtab" {
            return "arko://newtab"
        }
        if trimmed.lowercased().hasPrefix("dia://") {
            let suffix = trimmed.dropFirst(6)
            return "arko://\(suffix)"
        }
        return trimmed
    }

    public static func classifyOmnibox(
        _ rawInput: String,
        searchEngine: String = "google"
    ) -> OmniboxDecision {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return OmniboxDecision(
                intent: .internalRoute,
                normalizedTarget: "arko://newtab",
                displayQuery: "",
                isSafe: true
            )
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("javascript:") || lower.hasPrefix("vbscript:") || lower.hasPrefix("data:text/html") {
            return OmniboxDecision(
                intent: .blockedUnsafeScheme,
                normalizedTarget: "about:blank",
                displayQuery: trimmed,
                isSafe: false
            )
        }

        if lower.hasPrefix("arko://") || lower.hasPrefix("dia://") {
            return OmniboxDecision(
                intent: .internalRoute,
                normalizedTarget: normalizeInternalURL(trimmed),
                displayQuery: trimmed,
                isSafe: true
            )
        }

        if lower.hasPrefix("https://") || lower.hasPrefix("http://") ||
            lower.hasPrefix("chrome://") || lower.hasPrefix("chrome-extension://") ||
            lower.hasPrefix("file://") || lower.hasPrefix("about:") {
            return OmniboxDecision(
                intent: .directUrl,
                normalizedTarget: trimmed,
                displayQuery: trimmed,
                isSafe: true
            )
        }

        if looksLikeHostOrDomain(trimmed) {
            let isLocal = lower.hasPrefix("localhost") || lower.hasPrefix("127.0.0.1") || lower.hasPrefix("0.0.0.0")
            return OmniboxDecision(
                intent: .directUrl,
                normalizedTarget: (isLocal ? "http://" : "https://") + trimmed,
                displayQuery: trimmed,
                isSafe: true
            )
        }

        if isSemanticAiIntent(trimmed) {
            var display = trimmed
            if display.hasPrefix("?") {
                display = String(display.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return OmniboxDecision(
                intent: .diaAiPrompt,
                normalizedTarget: "arko://chat/prompt",
                displayQuery: display,
                isSafe: true
            )
        }

        return OmniboxDecision(
            intent: .webSearch,
            normalizedTarget: buildSearchURL(query: trimmed, engine: searchEngine),
            displayQuery: trimmed,
            isSafe: true
        )
    }

    private static let lexicalTaggerLock = NSLock()
    nonisolated(unsafe) private static let sharedLexicalTagger = NLTagger(tagSchemes: [.lexicalClass])

    /// Uses explicit Arko mentions/slash commands plus Apple `NaturalLanguage` lexical tagging
    /// and multi-lingual imperative/interrogative structure to separate AI instructions from search keywords.
    public static func isSemanticAiIntent(_ trimmed: String) -> Bool {
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("?") || trimmed.hasPrefix("/") {
            return true
        }
        let lower = trimmed.lowercased()
        let mentionPrefixes = ["@tab", "@page", "@selection", "@space", "@bookmarks", "@history", "@all", "@shadow"]
        if mentionPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return true
        }
        if trimmed.hasSuffix("?") || trimmed.contains("？") {
            return true
        }

        let actionLeads = [
            "summarize ", "explain ", "translate ", "compare ", "write ",
            "draft ", "extract ", "analyze ", "analyse ", "rewrite ",
            "review ", "list ", "help me ", "can you ", "could you ", "please ",
            "帮我", "总结", "翻译", "对比", "解释", "提取", "起草", "分析", "整理", "撰写", "请帮", "把这"
        ]
        if actionLeads.contains(where: { lower.hasPrefix($0) }) {
            return true
        }

        // Apple NaturalLanguage lexical structure check for natural multi-clause instructions (6+ tokens starting with a Verb)
        let words = trimmed.split(whereSeparator: \.isWhitespace)
        if words.count >= 6 {
            lexicalTaggerLock.lock()
            defer { lexicalTaggerLock.unlock() }
            sharedLexicalTagger.string = trimmed
            let firstRange = trimmed.startIndex..<trimmed.index(trimmed.startIndex, offsetBy: words[0].count)
            let (tag, _) = sharedLexicalTagger.tag(at: firstRange.lowerBound, unit: .word, scheme: .lexicalClass)
            sharedLexicalTagger.string = nil
            if tag == .verb {
                return true
            }
        }
        return false
    }

    private static let compiledPIIRedactionRules: [(NSRegularExpression, String)] = {
        let patterns: [(String, String)] = [
            // Bearer / API keys (`sk-...`, `ghp_...`, `AKIA...`)
            (#"\b(sk-[A-Za-z0-9_-]{20,}|ghp_[A-Za-z0-9]{24,}|AKIA[0-9A-Z]{16})\b"#, "[REDACTED_API_KEY]"),
            // Standard 13-19 digit payment card sequences with optional spaces/dashes
            (#"\b(?:\d[ -]*?){15,16}\b"#, "[REDACTED_CARD]"),
            // US SSN pattern
            (#"\b\d{3}-\d{2}-\d{4}\b"#, "[REDACTED_SSN]")
        ]
        return patterns.compactMap { pattern, replacement in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, replacement)
        }
    }()

    /// Local on-device PII & secret redactor applied before transmitting untrusted webpage text to remote LLM providers.
    public static func redactSensitivePII(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var output = text
        for (regex, replacement) in compiledPIIRedactionRules {
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = regex.stringByReplacingMatches(in: output, options: [], range: range, withTemplate: replacement)
        }
        return output
    }

    /// Evaluates whether an interactive AX/DOM target or HTTP action requires explicit user approval.
    public static func evaluateSensitiveTargetGate(
        role: String,
        label: String,
        userConfirmed: Bool = false
    ) -> AgentSecurityDecision {
        let haystack = "\(role) \(label)".lowercased()
        let sensitiveTokens = [
            "password", "passcode", "credit card", "card number", "cvv", "cvc",
            "checkout", "pay now", "place order", "wire transfer", "delete account", "remove repo",
            "密码", "支付", "付款", "立即购买", "转账", "删除账号"
        ]
        let isSensitive = role.lowercased() == "password" ||
            sensitiveTokens.contains(where: { haystack.contains($0) })
        if isSensitive && !userConfirmed {
            return AgentSecurityDecision(
                allowed: false,
                requiresUserConfirmation: true,
                reason: "Sensitive target (\(label)) requires explicit user confirmation before agent execution"
            )
        }
        return AgentSecurityDecision(allowed: true, requiresUserConfirmation: false, reason: "Allowed")
    }

    private static func looksLikeHostOrDomain(_ token: String) -> Bool {
        guard !token.isEmpty, !token.contains(" ") else { return false }
        let hostPort = token.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? token
        let host = hostPort.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? hostPort
        let lowerHost = host.lowercased()
        if lowerHost == "localhost" || lowerHost == "127.0.0.1" || lowerHost == "0.0.0.0" {
            return true
        }
        guard let dotIdx = lowerHost.lastIndex(of: "."),
              dotIdx > lowerHost.startIndex
        else { return false }
        let tld = lowerHost[lowerHost.index(after: dotIdx)...]
        guard tld.count >= 2 else { return false }
        return tld.allSatisfy { $0.isASCII && $0.isLetter }
    }

    private static func buildSearchURL(query: String, engine: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        let encoded = query
            .components(separatedBy: " ")
            .map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }
            .joined(separator: "+")
        switch engine.lowercased() {
        case "duckduckgo":
            return "https://duckduckgo.com/?q=\(encoded)"
        case "bing":
            return "https://www.bing.com/search?q=\(encoded)"
        case "perplexity":
            return "https://www.perplexity.ai/search?q=\(encoded)"
        default:
            return "https://www.google.com/search?q=\(encoded)"
        }
    }

    // MARK: - 3. O(1) Per-Tab Telemetry Registry & String-ID Cold Surface Hibernation

    @discardableResult
    public func upsertTabTelemetry(
        tabKey: String,
        isLoading: Bool,
        rawProgress: Double,
        canGoBack: Bool,
        canGoForward: Bool,
        isAudioPlaying: Bool,
        activeBackend: WebSurfaceBackendKind = .nativeWebKit120Hz
    ) -> Bool {
        guard !tabKey.isEmpty else { return false }
        let clamped = min(1.0, max(0.0, rawProgress))
        let quantized = !isLoading ? 1.0 : (clamped * 25.0).rounded() / 25.0

        lock.lock()
        defer { lock.unlock() }

        if let cur = telemetrySlots[tabKey] {
            if cur.isLoading == isLoading &&
                abs(cur.quantizedProgress - quantized) < 0.001 &&
                cur.canGoBack == canGoBack &&
                cur.canGoForward == canGoForward &&
                cur.isAudioPlaying == isAudioPlaying &&
                cur.activeBackend == activeBackend {
                return false
            }
            telemetryGenerationCounter += 1
            telemetrySlots[tabKey] = TabTelemetrySnapshot(
                isLoading: isLoading,
                quantizedProgress: quantized,
                canGoBack: canGoBack,
                canGoForward: canGoForward,
                isAudioPlaying: isAudioPlaying,
                activeBackend: activeBackend,
                generation: cur.generation + 1
            )
            return true
        }

        telemetryGenerationCounter += 1
        telemetrySlots[tabKey] = TabTelemetrySnapshot(
            isLoading: isLoading,
            quantizedProgress: quantized,
            canGoBack: canGoBack,
            canGoForward: canGoForward,
            isAudioPlaying: isAudioPlaying,
            activeBackend: activeBackend,
            generation: 1
        )
        return true
    }

    public func tabTelemetry(for tabKey: String) -> TabTelemetrySnapshot {
        lock.lock()
        defer { lock.unlock() }
        return telemetrySlots[tabKey] ?? TabTelemetrySnapshot()
    }

    public func removeTabTelemetry(for tabKey: String) {
        lock.lock()
        defer { lock.unlock() }
        if telemetrySlots.removeValue(forKey: tabKey) != nil {
            telemetryGenerationCounter += 1
        }
    }

    public var totalTelemetryGeneration: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return telemetryGenerationCounter
    }

    /// Selects cold live surface IDs for hibernation directly by `tabId` and `lastActiveEpochMs`
    /// without duplicating tab state into C++.
    public static func selectColdTabIdsForHibernation(
        liveTabs: [(id: String, lastActiveEpochMs: Int64)],
        protectedTabIds: Set<String>,
        maxLiveSurfaces: Int = 16
    ) -> [String] {
        let cap = max(1, maxLiveSurfaces)
        guard liveTabs.count > cap else { return [] }
        let candidates = liveTabs
            .filter { !protectedTabIds.contains($0.id) }
            .sorted { lhs, rhs in
                if lhs.lastActiveEpochMs != rhs.lastActiveEpochMs {
                    return lhs.lastActiveEpochMs < rhs.lastActiveEpochMs
                }
                return lhs.id < rhs.id
            }
        let excess = liveTabs.count - cap
        return Array(candidates.prefix(excess).map(\.id))
    }

    // MARK: - 4. Zero-Reflow 120Hz Compositor Geometry & Critically-Damped Spring Physics

    public static func computeViewportPlan(
        windowWidth: Double,
        windowHeight: Double,
        leftSidebarWidth: Double,
        leftSidebarProgress: Double,
        rightAIWidth: Double,
        rightAIProgress: Double,
        topBarHeight: Double = 38.0,
        findBarHeight: Double = 0.0,
        outerPadding: Double = 6.0,
        splitEnabled: Bool = false,
        splitRatio: Double = 0.5,
        splitGap: Double = 6.0,
        lockedPrimaryWidth: Double = 0.0
    ) -> CompositorViewportPlan {
        let pad = max(0.0, outerPadding)
        let leftProg = min(1.0, max(0.0, leftSidebarProgress))
        let rightProg = min(1.0, max(0.0, rightAIProgress))

        let leftIn = leftProg * leftSidebarWidth + (1.0 - leftProg) * pad
        let rightIn = rightProg * rightAIWidth + (1.0 - rightProg) * pad

        let canvasX = leftIn.rounded()
        let canvasY = pad.rounded()
        let canvasW = max(120.0, (windowWidth - leftIn - rightIn).rounded())
        let canvasH = max(120.0, (windowHeight - pad * 2.0).rounded())

        let canvasFrame = ViewportRect(x: canvasX, y: canvasY, width: canvasW, height: canvasH)
        let topBarFrame = ViewportRect(x: canvasX, y: canvasY, width: canvasW, height: max(0.0, topBarHeight))

        let findH = max(0.0, findBarHeight)
        let contentY = canvasY + topBarHeight + findH
        let contentH = max(60.0, canvasH - topBarHeight - findH)
        let radius = 10.0
        let zero = ViewportRect(x: 0, y: 0, width: 0, height: 0)

        if !splitEnabled {
            let primaryClip = ViewportRect(x: canvasX, y: contentY, width: canvasW, height: contentH)
            let innerW = lockedPrimaryWidth > 40.0 ? lockedPrimaryWidth.rounded() : canvasW
            let primaryInner = ViewportRect(x: 0, y: 0, width: innerW, height: contentH)
            return CompositorViewportPlan(
                canvasFrame: canvasFrame,
                topBarFrame: topBarFrame,
                primaryClipFrame: primaryClip,
                primaryInnerBounds: primaryInner,
                secondaryClipFrame: zero,
                secondaryInnerBounds: zero,
                splitDividerFrame: zero,
                cornerRadius: radius
            )
        }

        let ratio = min(0.78, max(0.22, splitRatio))
        let gap = max(4.0, splitGap)
        let usableW = max(120.0, canvasW - gap)
        let leftW = (usableW * ratio).rounded()
        let rightW = max(60.0, usableW - leftW)

        return CompositorViewportPlan(
            canvasFrame: canvasFrame,
            topBarFrame: topBarFrame,
            primaryClipFrame: ViewportRect(x: canvasX, y: contentY, width: leftW, height: contentH),
            primaryInnerBounds: ViewportRect(x: 0, y: 0, width: leftW, height: contentH),
            secondaryClipFrame: ViewportRect(x: canvasX + leftW + gap, y: contentY, width: rightW, height: contentH),
            secondaryInnerBounds: ViewportRect(x: 0, y: 0, width: rightW, height: contentH),
            splitDividerFrame: ViewportRect(x: canvasX + leftW, y: contentY, width: gap, height: contentH),
            cornerRadius: radius
        )
    }

    public static func stepCriticallyDampedSpring(
        position: Double,
        velocity: Double,
        target: Double,
        omega: Double = 24.0,
        dtSeconds: Double = 1.0 / 120.0
    ) -> SpringStepResult {
        let dt = min(0.05, max(0.001, dtSeconds))
        let w = max(1.0, omega)
        let x0 = position - target

        if abs(x0) < 0.25 && abs(velocity) < 6.0 {
            return SpringStepResult(position: target, velocity: 0.0, settled: true)
        }

        let expTerm = Foundation.exp(-w * dt)
        let c2 = velocity + w * x0
        let nextX = (x0 + c2 * dt) * expTerm
        let nextV = (velocity - c2 * w * dt) * expTerm

        if abs(nextX) < 0.25 && abs(nextV) < 6.0 {
            return SpringStepResult(position: target, velocity: 0.0, settled: true)
        }
        return SpringStepResult(position: target + nextX, velocity: nextV, settled: false)
    }

    public static func evaluateRubberBandOffset(
        rawDragPx: Double,
        activeIndex: Int,
        spaceCount: Int,
        sidebarWidth: Double
    ) -> Double {
        guard rawDragPx != 0.0, spaceCount > 0 else { return 0.0 }
        let w = max(1.0, sidebarWidth)
        if rawDragPx > 0.0 {
            if activeIndex <= 0 { return computeBoundaryRubber(rawDragPx) }
            if rawDragPx <= w { return rawDragPx }
            return w + computeBoundaryRubber(rawDragPx - w)
        }
        if activeIndex >= spaceCount - 1 {
            return computeBoundaryRubber(rawDragPx)
        }
        if rawDragPx >= -w { return rawDragPx }
        return -w + computeBoundaryRubber(rawDragPx + w)
    }

    private static func computeBoundaryRubber(_ rawOverscrollPx: Double) -> Double {
        let maxPx = 15.0
        let coeff = 0.45
        let absVal = abs(rawOverscrollPx)
        guard absVal > 0.0 else { return 0.0 }
        let damped = (maxPx * coeff * absVal) / (maxPx + coeff * absVal)
        return rawOverscrollPx < 0.0 ? -damped : damped
    }

    public static func isDarkCssColor(_ cssColor: String, fallbackDark: Bool = true) -> Bool {
        let s = cssColor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return fallbackDark }

        var r = -1, g = -1, b = -1
        if s.hasPrefix("#") {
            let hex = Array(s.dropFirst())
            if hex.count == 3,
               let hr = Int(String(hex[0]), radix: 16),
               let hg = Int(String(hex[1]), radix: 16),
               let hb = Int(String(hex[2]), radix: 16) {
                r = hr * 17
                g = hg * 17
                b = hb * 17
            } else if hex.count >= 6,
                      let hr = Int(String(hex[0...1]), radix: 16),
                      let hg = Int(String(hex[2...3]), radix: 16),
                      let hb = Int(String(hex[4...5]), radix: 16) {
                r = hr
                g = hg
                b = hb
            }
        } else if s.lowercased().hasPrefix("rgb"),
                  let lp = s.firstIndex(of: "("),
                  let rp = s.firstIndex(of: ")"),
                  rp > lp {
            let inner = s[s.index(after: lp)..<rp]
                .replacingOccurrences(of: ",", with: " ")
                .replacingOccurrences(of: "/", with: " ")
            let nums = inner.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
            if nums.count >= 3 {
                r = nums[0]
                g = nums[1]
                b = nums[2]
            }
        }

        guard r >= 0, g >= 0, b >= 0 else { return fallbackDark }
        let cr = Double(min(255, max(0, r)))
        let cg = Double(min(255, max(0, g)))
        let cb = Double(min(255, max(0, b)))
        let lum = (0.2126 * cr + 0.7152 * cg + 0.0722 * cb) / 255.0
        return lum < 0.54
    }

    public static func computeSplitViewFrames(
        container: ViewportRect,
        paneCount: Int,
        orientation: SplitOrientation,
        dividerThickness: Double = 6.0
    ) -> [ViewportRect] {
        guard paneCount > 0 else { return [] }
        if paneCount == 1 { return [container] }

        let totalDivider = dividerThickness * Double(paneCount - 1)
        switch orientation {
        case .horizontal:
            let paneWidth = max(0.0, (container.width - totalDivider) / Double(paneCount))
            return (0..<paneCount).map { idx in
                let offset = container.x + Double(idx) * (paneWidth + dividerThickness)
                return ViewportRect(x: offset, y: container.y, width: paneWidth, height: container.height)
            }
        case .vertical:
            let paneHeight = max(0.0, (container.height - totalDivider) / Double(paneCount))
            return (0..<paneCount).map { idx in
                let offset = container.y + Double(idx) * (paneHeight + dividerThickness)
                return ViewportRect(x: container.x, y: offset, width: container.width, height: paneHeight)
            }
        }
    }
}
