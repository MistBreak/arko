import Foundation

/// Permission model for **external** agents (Claude Code, Codex, `arko` CLI, MCP clients)
/// that drive Arko through the local control bridge.
///
/// The built-in Arko Copilot already has a human-in-the-loop approval card; external agents
/// previously executed every mutation immediately. This gate classifies each incoming tool
/// call and decides whether it may run, must be confirmed by the user in the browser UI,
/// or is refused outright.
///
/// Resolution is intentionally **user-side only**: no CLI or MCP tool can approve a pending
/// request, otherwise an agent could approve its own writes and the gate would be theatre.

public enum ArkoAgentPermissionMode: String, Codable, Sendable, CaseIterable {
    /// Default. Reads and reversible browser-state changes run immediately; page mutations
    /// and high-risk actions wait for explicit user approval.
    case ask
    /// Only pure reads are permitted. Every state change is refused.
    case readOnly
    /// Reads and mutations run immediately. High-risk actions still require approval.
    case allowAll
}

public struct ArkoAgentPermissionPolicy: Codable, Sendable, Equatable {
    public var mode: ArkoAgentPermissionMode
    /// Scoped "always allow" grants created by the user from the approval card.
    /// Key shape: `tool|action|origin`, or `tool|*|origin` for every action of that tool.
    public var alwaysAllowedKeys: Set<String>
    /// How long a pending approval waits before it is auto-denied.
    public var approvalTimeoutSeconds: Int

    public init(
        mode: ArkoAgentPermissionMode = .ask,
        alwaysAllowedKeys: Set<String> = [],
        approvalTimeoutSeconds: Int = 60
    ) {
        self.mode = mode
        self.alwaysAllowedKeys = alwaysAllowedKeys
        self.approvalTimeoutSeconds = max(5, min(300, approvalTimeoutSeconds))
    }

    public static let standard = ArkoAgentPermissionPolicy()
}

public enum ArkoAgentActionRisk: String, Sendable, Equatable {
    /// Pure observation: listing tabs, reading page content, screenshots.
    case readOnly
    /// Reversible browser-state change that never writes into a webpage
    /// (tab switch, zoom, scroll, hover, wait, find-in-page).
    case benign
    /// Writes into a page or destroys browser state: click, fill, submit, navigate,
    /// arbitrary JS evaluation, closing tabs, editing bookmarks.
    case mutating
    /// A mutation that submits data or targets a credential/payment element.
    /// Never covered by an "always allow" grant.
    case highRisk
    /// Refused unconditionally (mutation on a banking/credential domain).
    case blocked
}

public struct ArkoAgentActionDescriptor: Sendable, Equatable {
    public let tool: String
    public let action: String
    public let origin: String
    public let targetURL: String
    public let summary: String
    public let detail: String

    public init(
        tool: String,
        action: String,
        origin: String,
        targetURL: String = "",
        summary: String,
        detail: String = ""
    ) {
        self.tool = tool
        self.action = action
        self.origin = origin
        self.targetURL = targetURL
        self.summary = summary
        self.detail = detail
    }
}

public enum ArkoAgentPermissionVerdict: Sendable, Equatable {
    case allow
    case requiresApproval(reason: String)
    case deny(reason: String)
}

/// One entry of the external-agent audit trail.
public struct ArkoAgentAuditEntry: Codable, Sendable, Equatable {
    public let id: String
    public let timestampMs: Int
    public let tool: String
    public let action: String
    public let origin: String
    public let summary: String
    /// `allow` | `approved` | `denied` | `timeout` | `blocked`
    public let outcome: String

    public init(
        id: String = UUID().uuidString,
        timestampMs: Int = Int(Date().timeIntervalSince1970 * 1000),
        tool: String,
        action: String,
        origin: String,
        summary: String,
        outcome: String
    ) {
        self.id = id
        self.timestampMs = timestampMs
        self.tool = tool
        self.action = action
        self.origin = origin
        self.summary = summary
        self.outcome = outcome
    }
}

public enum ArkoAgentPermissionGate {
    // MARK: - Classification

    private static let readOnlyTools: Set<String> = [
        "browser.status", "list_open_tabs", "tabs.list",
        "inspect_page_elements", "page.snapshot",
        "read_tab_content", "extract_page_data",
        "capture_page_screenshot", "read_browser_console",
        "capture_network_apis", "page.apis",
        "read_workspace_oplog", "workspace.oplog",
        "search_browsing_history", "read_connected_tool",
        "get_agent_permission_policy", "read_agent_audit_log"
    ]

    private static let benignActions: Set<String> = [
        "switch", "duplicate", "pin", "unpin", "favorite", "mute", "hibernate", "sleep",
        "reopen_closed", "go_back", "go_forward", "reload",
        "zoom_in", "zoom_out", "zoom_reset", "find_in_page", "clear_find",
        "open_split", "close_split", "swap_split",
        "scroll", "hover", "wait", "list"
    ]

    private static let readOnlyActions: Set<String> = ["list", "status", "read", "get"]

    private static let sensitiveElementTokens: [String] = [
        "password", "passcode", "credit card", "card number", "cvv", "cvc",
        "checkout", "pay now", "place order", "wire transfer", "delete account", "remove repo",
        "密码", "支付", "付款", "立即购买", "转账", "删除账号"
    ]

    private static let submitActions: Set<String> = ["press_key", "submit"]

    /// Classifies an incoming external-agent tool call.
    public static func risk(of d: ArkoAgentActionDescriptor) -> ArkoAgentActionRisk {
        let tool = d.tool.lowercased()
        let action = d.action.lowercased()

        if readOnlyTools.contains(tool) { return .readOnly }
        if tool == "manage_spaces" || tool == "manage_bookmarks" {
            return readOnlyActions.contains(action) ? .readOnly : .mutating
        }
        if tool == "manage_tabs" {
            return benignActions.contains(action) ? .benign : .mutating
        }
        if tool == "control_browser_view" {
            return benignActions.contains(action) ? .benign : .mutating
        }
        if tool == "interact_with_page" || tool == "agent.act" {
            if benignActions.contains(action) { return .benign }
            if action.isEmpty { return .mutating }
            return .mutating
        }
        if tool == "open_or_navigate_tab" || tool == "tabs.open" { return .mutating }
        if tool == "evaluate_page_script" || tool == "page.eval" { return .mutating }
        if tool == "run_shadow_task" || tool == "shadow.run" { return .mutating }

        // Unknown tool names fail closed.
        return .mutating
    }

    /// Applies the user policy on top of the classified risk.
    public static func evaluate(
        _ d: ArkoAgentActionDescriptor,
        policy: ArkoAgentPermissionPolicy
    ) -> ArkoAgentPermissionVerdict {
        let base = risk(of: d)
        let action = d.action.lowercased()

        // Hard floor: never mutate a banking / credential domain, in any mode.
        if !d.targetURL.isEmpty,
           ArkoAIService.isHighRiskDomain(d.targetURL),
           base == .mutating || base == .highRisk {
            return .deny(reason: "Blocked: mutation on a sensitive financial/credential page")
        }

        var effective = base
        if effective == .mutating, isHighRiskMutation(d, action: action) {
            effective = .highRisk
        }

        switch policy.mode {
        case .readOnly:
            return effective == .readOnly
                ? .allow
                : .deny(reason: "Read-only agent policy: this action changes browser or page state")

        case .allowAll:
            return effective == .highRisk
                ? .requiresApproval(reason: "High-risk action cannot be auto-approved")
                : .allow

        case .ask:
            switch effective {
            case .readOnly, .benign:
                return .allow
            case .mutating:
                return isAlwaysAllowed(d, policy: policy)
                    ? .allow
                    : .requiresApproval(reason: "Page mutation requires user approval")
            case .highRisk:
                return .requiresApproval(reason: "High-risk action requires explicit user approval")
            case .blocked:
                return .deny(reason: "Blocked by Arko security gate")
            }
        }
    }

    /// Builds the scoped grant key stored in `alwaysAllowedKeys`.
    public static func allowKey(tool: String, action: String, origin: String) -> String {
        let t = tool.lowercased()
        let a = action.isEmpty ? "*" : action.lowercased()
        let o = origin.isEmpty ? "*" : origin.lowercased()
        return "\(t)|\(a)|\(o)"
    }

    public static func isAlwaysAllowed(
        _ d: ArkoAgentActionDescriptor,
        policy: ArkoAgentPermissionPolicy
    ) -> Bool {
        let exact = allowKey(tool: d.tool, action: d.action, origin: d.origin)
        let wildcardAction = allowKey(tool: d.tool, action: "*", origin: d.origin)
        return policy.alwaysAllowedKeys.contains(exact)
            || policy.alwaysAllowedKeys.contains(wildcardAction)
    }

    private static func isHighRiskMutation(_ d: ArkoAgentActionDescriptor, action: String) -> Bool {
        if submitActions.contains(action) { return true }
        if d.detail.lowercased().contains("pressenter") || d.detail.lowercased().contains("submit") {
            return true
        }
        let haystack = "\(d.summary) \(d.detail)".lowercased()
        return sensitiveElementTokens.contains { haystack.contains($0) }
    }

    /// Human-readable one-line description used by the approval card and audit log.
    public static func describe(_ d: ArkoAgentActionDescriptor) -> String {
        let action = d.action.isEmpty ? d.tool : "\(d.tool) · \(d.action)"
        let where_ = d.origin.isEmpty ? "" : " on \(d.origin)"
        return d.summary.isEmpty ? "\(action)\(where_)" : "\(d.summary)\(where_)"
    }
}
