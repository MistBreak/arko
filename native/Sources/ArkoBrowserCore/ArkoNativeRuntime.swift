import Foundation
import ChromiumBridgeCpp

/// Arc-aligned 3-tier vertical tab hierarchy.
public enum ArcTabTier: String, Codable, Sendable, Equatable, CaseIterable {
    case favorites
    case pinned
    case today

    fileprivate var cxxTier: arko.chromium.TabTierCpp {
        switch self {
        case .favorites: return .favorites
        case .pinned: return .pinned
        case .today: return .today
        }
    }
}

/// Arc-aligned window presentation modes (Main Window, Little Arc quick lookup, Peek overlay).
public enum ArcWindowMode: Codable, Sendable, Equatable {
    case mainBrowser
    case littleArc
    case peek(parentTabId: UInt64)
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
}

public struct FrameworkRuntimeStatus: Sendable, Equatable {
    public let isCustomChromiumLinked: Bool
    public let backendMode: String
    public let resolvedPath: String
    public let detail: String
}

public struct AgentSecurityDecision: Sendable, Equatable {
    public let allowed: Bool
    public let requiresUserConfirmation: Bool
    public let reason: String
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

public struct ArcTabItem: Identifiable, Sendable, Equatable {
    public let id: UInt64
    public let spaceId: String
    public var tier: ArcTabTier
    public var url: String
    public var title: String
    public var canGoBack: Bool
    public var canGoForward: Bool
    public var lastActiveEpochMs: Int64
    public var windowMode: ArcWindowMode

    public init(
        id: UInt64,
        spaceId: String,
        tier: ArcTabTier,
        url: String,
        title: String,
        canGoBack: Bool = false,
        canGoForward: Bool = false,
        lastActiveEpochMs: Int64 = 0,
        windowMode: ArcWindowMode = .mainBrowser
    ) {
        self.id = id
        self.spaceId = spaceId
        self.tier = tier
        self.url = url
        self.title = title
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.lastActiveEpochMs = lastActiveEpochMs
        self.windowMode = windowMode
    }
}

public struct DiaInteractiveElement: Sendable, Equatable {
    public let refTag: String
    public let axNodeId: Int32
    public let role: String
    public let label: String
    public let value: String
    public let isEditable: Bool
}

public struct DiaTabContextPayload: Sendable, Equatable {
    public let tabId: UInt64
    public let spaceId: String
    public let url: String
    public let title: String
    public let selectedText: String
    public let elements: [DiaInteractiveElement]

    public func renderAgentPromptBlock() -> String {
        var lines: [String] = [
            "[@tab id=\(tabId) space=\(spaceId)] \(title) (\(url))"
        ]
        if !selectedText.isEmpty {
            lines.append("Selected: \"\(selectedText)\"")
        }
        for el in elements {
            let editBadge = el.isEditable ? " [editable]" : ""
            lines.append("  \(el.refTag) <\(el.role)>\(editBadge) \"\(el.label)\"")
        }
        return lines.joined(separator: "\n")
    }
}

/// Native Swift 6 coordinator driving the C++20 `arko::chromium::ChromiumHostEngine`.
public final class ArkoNativeRuntime {
    private var engine: arko.chromium.ChromiumHostEngine
    private var tabsById: [UInt64: ArcTabItem] = [:]

    public init() {
        self.engine = arko.chromium.ChromiumHostEngine()
    }

    public init(chromiumVersion: String) {
        self.engine = arko.chromium.ChromiumHostEngine(std.string(chromiumVersion))
    }

    public var chromiumBaselineVersion: String {
        String(engine.GetBuildInfo().chromium_version)
    }

    public var chromiumMilestone: Int {
        Int(engine.GetBuildInfo().chromium_milestone)
    }

    public var chromiumCommitHash: String {
        String(engine.GetBuildInfo().chromium_commit)
    }

    public var internalScheme: String {
        String(engine.GetBuildInfo().internal_scheme)
    }

    public var isDiaMojoAIEnabled: Bool {
        engine.GetBuildInfo().dia_mojo_ai_enabled
    }

    public var isFullExtensionsEnabled: Bool {
        engine.GetBuildInfo().extensions_enabled
    }

    public func probeFrameworkLinkage(explicitPath: String = "") -> FrameworkRuntimeStatus {
        let raw = engine.ProbeFrameworkLinkage(std.string(explicitPath))
        return FrameworkRuntimeStatus(
            isCustomChromiumLinked: raw.linked_custom_chromium,
            backendMode: String(raw.backend_mode),
            resolvedPath: String(raw.resolved_framework_path),
            detail: String(raw.detail)
        )
    }

    public static func classifyOmnibox(
        _ input: String,
        searchEngine: String = "google"
    ) -> OmniboxDecision {
        let raw = arko.chromium.ChromiumHostEngine.ClassifyOmniboxInput(
            std.string(input),
            std.string(searchEngine)
        )
        let mapped: OmniboxIntent
        switch raw.intent {
        case .internalRoute: mapped = .internalRoute
        case .directUrl: mapped = .directUrl
        case .webSearch: mapped = .webSearch
        case .diaAiPrompt: mapped = .diaAiPrompt
        case .blockedUnsafeScheme: mapped = .blockedUnsafeScheme
        default: mapped = .webSearch
        }
        return OmniboxDecision(
            intent: mapped,
            normalizedTarget: String(raw.normalized_target),
            displayQuery: String(raw.display_query),
            isSafe: raw.safe
        )
    }

    @discardableResult
    public func registerSpace(spaceId: String, profileDirectory: String, incognito: Bool = false) -> Bool {
        var config = arko.chromium.SpaceProfileConfig()
        config.space_id = std.string(spaceId)
        config.profile_dir = std.string(profileDirectory)
        config.incognito = incognito
        return engine.RegisterSpaceProfile(config)
    }

    public func profileDirectory(forSpace spaceId: String) -> String? {
        let raw = String(engine.ProfileDirectoryForSpace(std.string(spaceId)))
        return raw.isEmpty ? nil : raw
    }

    public func createTab(
        inSpace spaceId: String,
        url: String = "arko://newtab",
        tier: ArcTabTier = .today,
        mode: ArcWindowMode = .mainBrowser,
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> ArcTabItem? {
        let tabId = engine.CreateTabSurface(
            std.string(spaceId),
            std.string(url),
            tier.cxxTier,
            nowEpochMs
        )
        guard tabId != 0 else { return nil }
        let snap = engine.CaptureDiaSemanticSnapshot(tabId)
        let item = ArcTabItem(
            id: tabId,
            spaceId: spaceId,
            tier: tier,
            url: String(snap.url),
            title: String(snap.title),
            canGoBack: snap.can_go_back,
            canGoForward: snap.can_go_forward,
            lastActiveEpochMs: snap.last_active_epoch_ms,
            windowMode: mode
        )
        tabsById[tabId] = item
        return item
    }

    @discardableResult
    public func setTabTier(tabId: UInt64, tier: ArcTabTier) -> Bool {
        guard engine.SetTabTier(tabId, tier.cxxTier) else { return false }
        tabsById[tabId]?.tier = tier
        return true
    }

    @discardableResult
    public func navigate(
        tabId: UInt64,
        to url: String,
        title: String = "",
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        guard engine.NavigateTab(tabId, std.string(url), std.string(title), nowEpochMs) else {
            return false
        }
        syncTabSnapshot(tabId: tabId)
        return true
    }

    @discardableResult
    public func goBack(tabId: UInt64) -> Bool {
        guard engine.GoBack(tabId) else { return false }
        syncTabSnapshot(tabId: tabId)
        return true
    }

    @discardableResult
    public func goForward(tabId: UInt64) -> Bool {
        guard engine.GoForward(tabId) else { return false }
        syncTabSnapshot(tabId: tabId)
        return true
    }

    public func tab(forId tabId: UInt64) -> ArcTabItem? {
        tabsById[tabId]
    }

    public func tabs(inSpace spaceId: String) -> [ArcTabItem] {
        tabsById.values
            .filter { $0.spaceId == spaceId }
            .sorted { $0.id < $1.id }
    }

    public func allTabs() -> [ArcTabItem] {
        tabsById.values.sorted { $0.id < $1.id }
    }

    @discardableResult
    public func archiveStaleTodayTabs(
        nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        maxIdleMs: Int64 = 12 * 3600 * 1000
    ) -> [UInt64] {
        let vec = engine.ArchiveStaleTodayTabs(nowEpochMs, maxIdleMs)
        var removed: [UInt64] = []
        for idx in 0..<vec.size() {
            let id = vec[idx]
            tabsById.removeValue(forKey: id)
            removed.append(id)
        }
        return removed
    }

    @discardableResult
    public func closeTab(tabId: UInt64) -> Bool {
        tabsById.removeValue(forKey: tabId)
        return engine.CloseTabSurface(tabId)
    }

    public var activeTabCount: Int {
        Int(engine.ActiveTabCount())
    }

    private func syncTabSnapshot(tabId: UInt64) {
        let snap = engine.CaptureDiaSemanticSnapshot(tabId)
        guard snap.tab_id != 0, var existing = tabsById[tabId] else { return }
        existing.url = String(snap.url)
        existing.title = String(snap.title)
        existing.canGoBack = snap.can_go_back
        existing.canGoForward = snap.can_go_forward
        existing.lastActiveEpochMs = snap.last_active_epoch_ms
        tabsById[tabId] = existing
    }

    /// Computes exact Metal/NSView sub-frames for Arc Split View panes.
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

    /// Seeds native AXTree records into C++ engine.
    @discardableResult
    public func seedSemanticAXNodes(
        tabId: UInt64,
        selectedText: String,
        nodes: [(id: Int32, role: String, label: String, value: String, interactive: Bool, editable: Bool)]
    ) -> Bool {
        var vec = arko.chromium.AXNodeVector()
        for entry in nodes {
            var rec = arko.chromium.AXNodeRecord()
            rec.node_id = entry.id
            rec.role = std.string(entry.role)
            rec.label = std.string(entry.label)
            rec.value = std.string(entry.value)
            rec.interactive = entry.interactive
            rec.editable = entry.editable
            vec.push_back(rec)
        }
        return engine.SeedAXTree(tabId, std.string(selectedText), vec)
    }

    /// Evaluates C++20 security gate before allowing an AI agent to click/fill an AXNode.
    public func evaluateAgentActionGate(
        tabId: UInt64,
        targetNodeId: Int32,
        userConfirmedSensitive: Bool = false
    ) -> AgentSecurityDecision {
        let verdict = engine.EvaluateAgentActionGate(tabId, targetNodeId, userConfirmedSensitive)
        return AgentSecurityDecision(
            allowed: verdict.allowed,
            requiresUserConfirmation: verdict.requires_user_confirmation,
            reason: String(verdict.reason)
        )
    }

    /// Captures Dia-style semantic tab context directly from Chromium C++ AXTree snapshot.
    public func captureDiaContext(tabId: UInt64) -> DiaTabContextPayload? {
        let snap = engine.CaptureDiaSemanticSnapshot(tabId)
        guard snap.tab_id != 0 else { return nil }

        var interactiveElements: [DiaInteractiveElement] = []
        var refIndex = 1
        for idx in 0..<snap.ax_nodes.size() {
            let node = snap.ax_nodes[idx]
            guard node.interactive || node.editable else { continue }
            interactiveElements.append(
                DiaInteractiveElement(
                    refTag: "[e\(refIndex)]",
                    axNodeId: node.node_id,
                    role: String(node.role),
                    label: String(node.label),
                    value: String(node.value),
                    isEditable: node.editable
                )
            )
            refIndex += 1
        }

        return DiaTabContextPayload(
            tabId: snap.tab_id,
            spaceId: String(snap.space_id),
            url: String(snap.url),
            title: String(snap.title),
            selectedText: String(snap.selected_text),
            elements: interactiveElements
        )
    }
}
