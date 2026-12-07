import Foundation

/// Arc-aligned unified command envelope for all browser workspace mutations.
/// Every UI gesture, keyboard shortcut, AI Agent action, and localhost CLI/MCP request dispatches
/// through `BrowserCommand`, enabling deterministic audit logging and multi-step Undo (`⌘Z`).
public enum BrowserCommand: Sendable, Equatable {
    case switchSpace(spaceId: String, direction: String?)
    case createSpace(name: String, emoji: String, themeHex: String, incognito: Bool)
    case deleteSpace(spaceId: String)
    case createTab(url: String, tier: ArcTabTier, activate: Bool, inSpaceId: String?)
    case selectTab(tabId: String)
    case closeTab(tabId: String)
    case reopenLastClosedTab
    case setTabTier(tabId: String, tier: ArcTabTier)
    case clearTodayTabs
    case toggleSplitView
    case openInSplitRight(tabId: String)
    case toggleBookmarkCurrentPage
    case toggleSidebarCollapsed
    case toggleAISidebar
    case openNewWindow
    case openLittleArc(url: String)
    case openPeek(url: String, sourceTabId: String?)
    case promotePeekToTab
    case closePeek
}

public struct BrowserCommandAuditEntry: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let command: BrowserCommand
    public let timestampMs: Int64

    public init(
        id: UUID = UUID(),
        command: BrowserCommand,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.command = command
        self.timestampMs = timestampMs
    }
}

/// Canonical Arc-style routing rules for Little Arc external-link lookup & Peek modal previews.
public enum ArkoWindowRoutingPolicy {
    public static func registrableDomain(for rawURL: String) -> String {
        guard let u = URL(string: rawURL), let rawHost = u.host?.lowercased() else { return "" }
        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        let parts = host.split(separator: ".").map(String.init)
        guard parts.count > 2 else { return host }
        let twoPartSuffixes: Set<String> = [
            "co.uk", "org.uk", "com.cn", "net.cn", "org.cn", "co.jp", "com.au", "com.hk", "com.tw"
        ]
        let tail2 = parts.suffix(2).joined(separator: ".")
        if twoPartSuffixes.contains(tail2), parts.count >= 3 {
            return parts.suffix(3).joined(separator: ".")
        }
        return tail2
    }

    public static func isCrossRegistrableDomain(_ sourceURL: String, _ targetURL: String) -> Bool {
        let a = registrableDomain(for: sourceURL)
        let b = registrableDomain(for: targetURL)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a != b
    }

    public static func shouldInterceptForPeek(
        sourceTier: ArcTabTier,
        sourceURL: String,
        targetURL: String,
        shiftPressed: Bool,
        enablePinnedPeek: Bool = true
    ) -> Bool {
        let lower = targetURL.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else {
            return false
        }
        if shiftPressed {
            return true
        }
        guard enablePinnedPeek, (sourceTier == .pinned || sourceTier == .favorites) else {
            return false
        }
        return isCrossRegistrableDomain(sourceURL, targetURL)
    }

    public static func shouldOpenExternalURLInLittleArc(
        _ rawURL: String,
        preferenceEnabled: Bool
    ) -> Bool {
        guard preferenceEnabled else { return false }
        let lower = rawURL.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }
}
