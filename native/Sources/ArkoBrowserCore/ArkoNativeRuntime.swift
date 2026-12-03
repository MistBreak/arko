import Foundation
import ChromiumBridgeCpp

/// Arc-aligned 3-tier vertical tab hierarchy.
public enum ArcTabTier: String, Sendable, Equatable {
    case favorites
    case pinned
    case today
}

/// Arc-aligned window presentation modes (Main Window, Little Arc quick lookup, Peek overlay).
public enum ArcWindowMode: Sendable, Equatable {
    case mainBrowser
    case littleArc
    case peek(parentTabId: UInt64)
}

/// Split View layout orientation and computed viewport frame for NSView / CAMetalLayer compositing.
public enum SplitOrientation: String, Sendable, Equatable {
    case horizontal
    case vertical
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

public struct ArcTabItem: Sendable, Equatable {
    public let id: UInt64
    public let spaceId: String
    public var tier: ArcTabTier
    public var url: String
    public var title: String
    public var windowMode: ArcWindowMode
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

    public init(chromiumVersion: String = "136.0.7103.93") {
        self.engine = arko.chromium.ChromiumHostEngine(std.string(chromiumVersion))
    }

    public var chromiumBaselineVersion: String {
        String(engine.GetBuildInfo().chromium_version)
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
        mode: ArcWindowMode = .mainBrowser
    ) -> ArcTabItem? {
        let tabId = engine.CreateTabSurface(std.string(spaceId), std.string(url))
        guard tabId != 0 else { return nil }
        let snap = engine.CaptureDiaSemanticSnapshot(tabId)
        let item = ArcTabItem(
            id: tabId,
            spaceId: spaceId,
            tier: tier,
            url: String(snap.url),
            title: String(snap.title),
            windowMode: mode
        )
        tabsById[tabId] = item
        return item
    }

    @discardableResult
    public func navigate(tabId: UInt64, to url: String, title: String = "") -> Bool {
        guard engine.NavigateTab(tabId, std.string(url), std.string(title)) else {
            return false
        }
        let snap = engine.CaptureDiaSemanticSnapshot(tabId)
        tabsById[tabId]?.url = String(snap.url)
        tabsById[tabId]?.title = String(snap.title)
        return true
    }

    @discardableResult
    public func closeTab(tabId: UInt64) -> Bool {
        tabsById.removeValue(forKey: tabId)
        return engine.CloseTabSurface(tabId)
    }

    public var activeTabCount: Int {
        Int(engine.ActiveTabCount())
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

    /// Seeds native AXTree records (used by C++ Mojo bridge tests before linking full libchromium).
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
