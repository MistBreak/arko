import XCTest
@testable import ArkoBrowserCore

final class ArkoAgentPermissionGateTests: XCTestCase {
    private func descriptor(
        tool: String,
        action: String = "",
        origin: String = "example.com",
        targetURL: String = "https://example.com/page",
        summary: String = "",
        detail: String = ""
    ) -> ArkoAgentActionDescriptor {
        ArkoAgentActionDescriptor(
            tool: tool,
            action: action,
            origin: origin,
            targetURL: targetURL,
            summary: summary,
            detail: detail
        )
    }

    func testReadOnlyToolsAreClassifiedAndAllowed() {
        for tool in ["list_open_tabs", "read_tab_content", "capture_page_screenshot", "read_agent_audit_log"] {
            let d = descriptor(tool: tool)
            XCTAssertEqual(ArkoAgentPermissionGate.risk(of: d), .readOnly, tool)
            XCTAssertEqual(
                ArkoAgentPermissionGate.evaluate(d, policy: .standard),
                .allow,
                tool
            )
        }
    }

    func testBenignBrowserStateChangesDoNotPrompt() {
        XCTAssertEqual(ArkoAgentPermissionGate.risk(of: descriptor(tool: "manage_tabs", action: "switch")), .benign)
        XCTAssertEqual(ArkoAgentPermissionGate.risk(of: descriptor(tool: "interact_with_page", action: "scroll")), .benign)
        XCTAssertEqual(ArkoAgentPermissionGate.risk(of: descriptor(tool: "control_browser_view", action: "zoom_in")), .benign)
        XCTAssertEqual(
            ArkoAgentPermissionGate.evaluate(descriptor(tool: "manage_tabs", action: "switch"), policy: .standard),
            .allow
        )
    }

    func testPageMutationsRequireApprovalInAskMode() {
        let click = descriptor(tool: "interact_with_page", action: "click", summary: "Click [e12] Sign in button")
        XCTAssertEqual(ArkoAgentPermissionGate.risk(of: click), .mutating)
        guard case .requiresApproval = ArkoAgentPermissionGate.evaluate(click, policy: .standard) else {
            return XCTFail("click must require approval")
        }

        let eval = descriptor(tool: "evaluate_page_script", action: "", summary: "document.cookie")
        guard case .requiresApproval = ArkoAgentPermissionGate.evaluate(eval, policy: .standard) else {
            return XCTFail("eval must require approval")
        }

        let nav = descriptor(tool: "open_or_navigate_tab", action: "", summary: "https://example.com")
        guard case .requiresApproval = ArkoAgentPermissionGate.evaluate(nav, policy: .standard) else {
            return XCTFail("navigation must require approval")
        }
    }

    func testAlwaysAllowGrantIsScopedToToolActionAndOrigin() {
        var policy = ArkoAgentPermissionPolicy()
        let click = descriptor(tool: "interact_with_page", action: "click", origin: "example.com")
        policy.alwaysAllowedKeys.insert(
            ArkoAgentPermissionGate.allowKey(tool: "interact_with_page", action: "click", origin: "example.com")
        )
        XCTAssertEqual(ArkoAgentPermissionGate.evaluate(click, policy: policy), .allow)

        let otherOrigin = descriptor(tool: "interact_with_page", action: "click", origin: "other.com")
        guard case .requiresApproval = ArkoAgentPermissionGate.evaluate(otherOrigin, policy: policy) else {
            return XCTFail("grant must not leak across origins")
        }

        let otherAction = descriptor(tool: "interact_with_page", action: "fill", origin: "example.com")
        guard case .requiresApproval = ArkoAgentPermissionGate.evaluate(otherAction, policy: policy) else {
            return XCTFail("grant must not leak across actions")
        }
    }

    func testWildcardActionGrantCoversWholeToolOnOneOrigin() {
        var policy = ArkoAgentPermissionPolicy()
        policy.alwaysAllowedKeys.insert(
            ArkoAgentPermissionGate.allowKey(tool: "interact_with_page", action: "*", origin: "example.com")
        )
        XCTAssertEqual(
            ArkoAgentPermissionGate.evaluate(descriptor(tool: "interact_with_page", action: "fill", origin: "example.com"), policy: policy),
            .allow
        )
        guard case .requiresApproval = ArkoAgentPermissionGate.evaluate(
            descriptor(tool: "interact_with_page", action: "fill", origin: "evil.com"),
            policy: policy
        ) else {
            return XCTFail("wildcard grant must stay origin-scoped")
        }
    }

    func testHighRiskMutationsAreNeverCoveredByAlwaysAllow() {
        var policy = ArkoAgentPermissionPolicy(mode: .allowAll)
        policy.alwaysAllowedKeys.insert(
            ArkoAgentPermissionGate.allowKey(tool: "interact_with_page", action: "*", origin: "example.com")
        )
        let submit = descriptor(
            tool: "interact_with_page",
            action: "press_key",
            summary: "Press Enter to submit the payment form"
        )
        XCTAssertEqual(ArkoAgentPermissionGate.risk(of: submit), .mutating)
        guard case .requiresApproval = ArkoAgentPermissionGate.evaluate(submit, policy: policy) else {
            return XCTFail("submitting must still require approval even in allowAll mode")
        }

        let passwordField = descriptor(
            tool: "interact_with_page",
            action: "fill",
            summary: "Fill [e4] Password field",
            detail: "role=password"
        )
        guard case .requiresApproval = ArkoAgentPermissionGate.evaluate(passwordField, policy: policy) else {
            return XCTFail("credential targets must still require approval")
        }
    }

    func testSensitiveDomainsAreBlockedInEveryMode() {
        let d = descriptor(
            tool: "interact_with_page",
            action: "click",
            origin: "mybank.com",
            targetURL: "https://mybank.com/transfer",
            summary: "Click [e9] Transfer button"
        )
        for mode in ArkoAgentPermissionMode.allCases {
            let policy = ArkoAgentPermissionPolicy(mode: mode)
            guard case .deny = ArkoAgentPermissionGate.evaluate(d, policy: policy) else {
                return XCTFail("sensitive domain mutation must be denied in \(mode.rawValue)")
            }
        }
    }

    func testReadOnlyPolicyRefusesEveryStateChange() {
        let policy = ArkoAgentPermissionPolicy(mode: .readOnly)
        XCTAssertEqual(ArkoAgentPermissionGate.evaluate(descriptor(tool: "read_tab_content"), policy: policy), .allow)
        guard case .deny = ArkoAgentPermissionGate.evaluate(descriptor(tool: "manage_tabs", action: "switch"), policy: policy) else {
            return XCTFail("read-only policy must refuse tab switching")
        }
        guard case .deny = ArkoAgentPermissionGate.evaluate(descriptor(tool: "interact_with_page", action: "click"), policy: policy) else {
            return XCTFail("read-only policy must refuse clicks")
        }
    }

    func testUnknownToolsFailClosed() {
        let d = descriptor(tool: "some_future_tool", action: "do_thing")
        XCTAssertEqual(ArkoAgentPermissionGate.risk(of: d), .mutating)
        guard case .requiresApproval = ArkoAgentPermissionGate.evaluate(d, policy: .standard) else {
            return XCTFail("unknown tools must not be auto-allowed")
        }
    }

    func testTimeoutIsClampedToSafeRange() {
        XCTAssertEqual(ArkoAgentPermissionPolicy(approvalTimeoutSeconds: 1).approvalTimeoutSeconds, 5)
        XCTAssertEqual(ArkoAgentPermissionPolicy(approvalTimeoutSeconds: 9999).approvalTimeoutSeconds, 300)
        XCTAssertEqual(ArkoAgentPermissionPolicy(approvalTimeoutSeconds: 45).approvalTimeoutSeconds, 45)
    }
}
