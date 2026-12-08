import AppKit
import Foundation
import ArkoBrowserCore

/// A single external-agent action waiting for the user's decision in the browser UI.
struct ArkoPendingAgentApproval: Identifiable, Equatable {
    let id: String
    let descriptor: ArkoAgentActionDescriptor
    let reason: String
    let createdAt: Date
    let expiresAt: Date

    var remainingSeconds: Int {
        max(0, Int(expiresAt.timeIntervalSinceNow.rounded(.up)))
    }
}

enum ArkoAgentAuthorizationResult {
    case proceed
    case denied(String)
}

extension Array where Element == ArkoAgentAuditEntry {
    static let persistenceKey = "arko.agent.auditLog"

    static func loadPersisted(defaults: UserDefaults = .standard) -> [ArkoAgentAuditEntry] {
        guard let data = defaults.data(forKey: persistenceKey),
              let decoded = try? JSONDecoder().decode([ArkoAgentAuditEntry].self, from: data)
        else {
            return []
        }
        return decoded
    }

    func persist(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.persistenceKey)
    }
}

extension ArkoAgentPermissionPolicy {
    static let persistenceKey = "arko.agent.permissionPolicy"

    static func loadPersisted(defaults: UserDefaults = .standard) -> ArkoAgentPermissionPolicy {
        guard let data = defaults.data(forKey: persistenceKey),
              let decoded = try? JSONDecoder().decode(ArkoAgentPermissionPolicy.self, from: data)
        else {
            return .standard
        }
        return decoded
    }

    func persist(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.persistenceKey)
    }
}

@MainActor
extension ArkoBrowserViewModel {
    private static let agentAuditLimit = 200

    // MARK: - Authorization

    /// Decides whether an external agent tool call may execute. Mutating calls suspend here
    /// until the user answers the approval card, or the request times out and is auto-denied.
    func authorizeExternalAgentAction(_ descriptor: ArkoAgentActionDescriptor) async -> ArkoAgentAuthorizationResult {
        let verdict = ArkoAgentPermissionGate.evaluate(descriptor, policy: agentPermissionPolicy)
        switch verdict {
        case .allow:
            appendAgentAudit(descriptor, outcome: "allow")
            return .proceed
        case .deny(let reason):
            appendAgentAudit(descriptor, outcome: "blocked")
            return .denied(reason)
        case .requiresApproval(let reason):
            let approved = await requestAgentApproval(descriptor, reason: reason)
            return approved ? .proceed : .denied("Action denied by the user in Arko")
        }
    }

    private func requestAgentApproval(_ descriptor: ArkoAgentActionDescriptor, reason: String) async -> Bool {
        let id = UUID().uuidString
        let timeout = agentPermissionPolicy.approvalTimeoutSeconds
        let pending = ArkoPendingAgentApproval(
            id: id,
            descriptor: descriptor,
            reason: reason,
            createdAt: Date(),
            expiresAt: Date().addingTimeInterval(Double(timeout))
        )
        pendingAgentApprovals.append(pending)

        let approved: Bool = await withCheckedContinuation { continuation in
            agentApprovalWaiters[id] = continuation
            agentApprovalTimeoutTasks[id] = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout) * 1_000_000_000)
                guard let self, let waiter = self.agentApprovalWaiters.removeValue(forKey: id) else { return }
                self.agentApprovalTimeoutTasks[id] = nil
                self.pendingAgentApprovals.removeAll { $0.id == id }
                self.appendAgentAudit(descriptor, outcome: "timeout")
                self.showToast(self.isZh ? "⏱️ Agent 操作超时未确认，已拒绝" : "⏱️ Agent action timed out — denied")
                waiter.resume(returning: false)
            }
        }

        agentApprovalTimeoutTasks[id]?.cancel()
        agentApprovalTimeoutTasks[id] = nil
        pendingAgentApprovals.removeAll { $0.id == id }
        return approved
    }

    /// Called from the approval card. `alwaysAllow` stores a scoped grant for this tool/action/origin.
    func resolveAgentApproval(id: String, approved: Bool, alwaysAllow: Bool) {
        guard let pending = pendingAgentApprovals.first(where: { $0.id == id }) else { return }
        if approved, alwaysAllow, ArkoAgentPermissionGate.risk(of: pending.descriptor) == .mutating {
            agentPermissionPolicy.alwaysAllowedKeys.insert(
                ArkoAgentPermissionGate.allowKey(
                    tool: pending.descriptor.tool,
                    action: pending.descriptor.action,
                    origin: pending.descriptor.origin
                )
            )
            agentPermissionPolicy.persist()
        }
        appendAgentAudit(pending.descriptor, outcome: approved ? "approved" : "denied")
        guard let waiter = agentApprovalWaiters.removeValue(forKey: id) else { return }
        agentApprovalTimeoutTasks[id]?.cancel()
        agentApprovalTimeoutTasks[id] = nil
        pendingAgentApprovals.removeAll { $0.id == id }
        waiter.resume(returning: approved)
    }

    func setAgentPermissionMode(_ mode: ArkoAgentPermissionMode) {
        agentPermissionPolicy.mode = mode
        agentPermissionPolicy.persist()
    }

    // MARK: - Audit trail

    func appendAgentAudit(_ descriptor: ArkoAgentActionDescriptor, outcome: String) {
        agentAuditLog.append(
            ArkoAgentAuditEntry(
                tool: descriptor.tool,
                action: descriptor.action,
                origin: descriptor.origin,
                summary: ArkoAgentPermissionGate.describe(descriptor),
                outcome: outcome
            )
        )
        if agentAuditLog.count > Self.agentAuditLimit {
            agentAuditLog.removeFirst(agentAuditLog.count - Self.agentAuditLimit)
        }
        agentAuditLog.persist()
    }

    // MARK: - Descriptor construction

    /// Builds the descriptor the gate and the approval card reason about.
    func makeAgentDescriptor(tool: String, args: [String: Any]) -> ArkoAgentActionDescriptor {
        let action = ((args["action"] as? String) ?? "").lowercased()
        let tab = resolveTargetTab(from: args)
        let url = tab?.url ?? ""
        let origin = Self.displayDomain(for: url)
        return ArkoAgentActionDescriptor(
            tool: tool,
            action: action,
            origin: origin,
            targetURL: url,
            summary: Self.agentActionSummary(tool: tool, action: action, args: args, tab: tab),
            detail: Self.agentActionDetail(tool: tool, action: action, args: args)
        )
    }

    private static func agentActionSummary(
        tool: String,
        action: String,
        args: [String: Any],
        tab: ArkoTabRecord?
    ) -> String {
        let title = tab?.title.isEmpty == false ? tab!.title : (tab?.url ?? "")
        switch tool {
        case "interact_with_page", "agent.act":
            let ref = (args["ref"] as? String) ?? (args["refId"].map { String(describing: $0) } ?? "")
            let value = (args["value"] as? String) ?? ""
            let enter = (args["pressEnter"] as? Bool) == true
            var text = action.isEmpty ? "interact" : action
            if !ref.isEmpty { text += " [\(ref)]" }
            if !value.isEmpty { text += " value: \(value.prefix(60))" }
            if enter { text += " (submit)" }
            return text
        case "evaluate_page_script", "page.eval":
            let expr = (args["expression"] as? String) ?? ""
            return "run JavaScript: \(expr.prefix(80))"
        case "open_or_navigate_tab", "tabs.open":
            return "open \((args["urlOrQuery"] as? String) ?? "")"
        case "manage_tabs":
            return action.isEmpty ? "manage tabs" : "tabs: \(action)"
        case "manage_bookmarks":
            return "bookmarks: \(action.isEmpty ? "write" : action)"
        case "control_browser_view":
            return "view: \(action)"
        case "run_shadow_task", "shadow.run":
            let urls = (args["urls"] as? [String]) ?? []
            let single = (args["url"] as? String) ?? ""
            return "background fetch \(urls.isEmpty ? single : urls.joined(separator: ", "))"
        default:
            return title.isEmpty ? tool : "\(tool) on \(title.prefix(40))"
        }
    }

    private static func agentActionDetail(tool: String, action: String, args: [String: Any]) -> String {
        var parts: [String] = []
        if let ref = args["ref"] as? String { parts.append("ref=\(ref)") }
        if let refId = args["refId"] { parts.append("refId=\(refId)") }
        if let value = args["value"] as? String { parts.append("value=\(value.prefix(120))") }
        if (args["pressEnter"] as? Bool) == true { parts.append("pressEnter=true") }
        if let key = args["key"] as? String { parts.append("key=\(key)") }
        if let expr = args["expression"] as? String { parts.append("expression=\(expr.prefix(200))") }
        if tool.isEmpty || action.isEmpty { parts.append("tool=\(tool)") }
        return parts.joined(separator: " ")
    }

    // MARK: - JSON payloads for the new read-only MCP tools

    func agentPermissionPolicyJSON() -> String {
        let payload: [String: Any] = [
            "ok": true,
            "mode": agentPermissionPolicy.mode.rawValue,
            "approvalTimeoutSeconds": agentPermissionPolicy.approvalTimeoutSeconds,
            "alwaysAllowedCount": agentPermissionPolicy.alwaysAllowedKeys.count,
            "alwaysAllowedKeys": agentPermissionPolicy.alwaysAllowedKeys.sorted(),
            "pendingApprovals": pendingAgentApprovals.map { pending -> [String: Any] in
                [
                    "id": pending.id,
                    "tool": pending.descriptor.tool,
                    "action": pending.descriptor.action,
                    "origin": pending.descriptor.origin,
                    "summary": ArkoAgentPermissionGate.describe(pending.descriptor),
                    "remainingSeconds": pending.remainingSeconds
                ]
            },
            "note": "Approvals can only be granted by the user inside Arko; no agent tool can approve them."
        ]
        return Self.jsonString(payload)
    }

    func agentAuditLogJSON(limit: Int) -> String {
        let capped = max(1, min(200, limit))
        let entries = agentAuditLog.suffix(capped).map { entry -> [String: Any] in
            [
                "id": entry.id,
                "timestampMs": entry.timestampMs,
                "tool": entry.tool,
                "action": entry.action,
                "origin": entry.origin,
                "summary": entry.summary,
                "outcome": entry.outcome
            ]
        }
        let payload: [String: Any] = [
            "ok": true,
            "total": agentAuditLog.count,
            "entries": entries
        ]
        return Self.jsonString(payload)
    }

    private static func jsonString(_ payload: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
