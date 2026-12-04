import XCTest
@testable import ArkoBrowserCore

final class ArkoBrowserCoreTests: XCTestCase {
    func testLatestChromiumM159MetadataAndLegacySchemeMigration() {
        let runtime = ArkoNativeRuntime()
        XCTAssertEqual(runtime.chromiumBaselineVersion, "159.0.8154.59")
        XCTAssertEqual(runtime.chromiumMilestone, 159)
        XCTAssertTrue(runtime.chromiumCommitHash.hasPrefix("feb46ee808ab"))
        XCTAssertEqual(runtime.internalScheme, "arko")
        XCTAssertTrue(runtime.isDiaMojoAIEnabled)
        XCTAssertTrue(runtime.isFullExtensionsEnabled)

        let linkage = runtime.probeFrameworkLinkage()
        XCTAssertFalse(linkage.backendMode.isEmpty)

        XCTAssertTrue(runtime.registerSpace(spaceId: "work", profileDirectory: "Profile-Work"))
        XCTAssertEqual(runtime.profileDirectory(forSpace: "work"), "Profile-Work")

        let tab = runtime.createTab(inSpace: "work", url: "dia://chat/thread-42", tier: .pinned)
        XCTAssertNotNil(tab)
        XCTAssertEqual(tab?.url, "arko://chat/thread-42")
        XCTAssertEqual(runtime.activeTabCount, 1)
    }

    func testArcSpaceIsolationRejectsUnregisteredSpace() {
        let runtime = ArkoNativeRuntime()
        XCTAssertNil(runtime.createTab(inSpace: "unknown-space", url: "https://github.com"))
        XCTAssertEqual(runtime.activeTabCount, 0)
    }

    func testCxx20OmniboxClassifierRoutesUrlsSearchesPromptsAndBlocksXssSchemes() {
        let localDev = ArkoNativeRuntime.classifyOmnibox("localhost:5173/dashboard")
        XCTAssertEqual(localDev.intent, .directUrl)
        XCTAssertEqual(localDev.normalizedTarget, "http://localhost:5173/dashboard")

        let domain = ArkoNativeRuntime.classifyOmnibox("github.com/MistBreak/arko")
        XCTAssertEqual(domain.intent, .directUrl)
        XCTAssertEqual(domain.normalizedTarget, "https://github.com/MistBreak/arko")

        let search = ArkoNativeRuntime.classifyOmnibox("swift 6 c++ interop", searchEngine: "duckduckgo")
        XCTAssertEqual(search.intent, .webSearch)
        XCTAssertEqual(search.normalizedTarget, "https://duckduckgo.com/?q=swift+6+c%2B%2B+interop")

        let slashPrompt = ArkoNativeRuntime.classifyOmnibox("/summarize core architecture")
        XCTAssertEqual(slashPrompt.intent, .diaAiPrompt)

        let zhPrompt = ArkoNativeRuntime.classifyOmnibox("帮我对比这两个方案的优缺点")
        XCTAssertEqual(zhPrompt.intent, .diaAiPrompt)

        let dangerous = ArkoNativeRuntime.classifyOmnibox("javascript:alert(document.cookie)")
        XCTAssertEqual(dangerous.intent, .blockedUnsafeScheme)
        XCTAssertFalse(dangerous.isSafe)
    }

    func testCxx20BackForwardHistoryAndArc12HourTodayAutoArchive() {
        let runtime = ArkoNativeRuntime()
        runtime.registerSpace(spaceId: "personal", profileDirectory: "Profile-Personal")

        let t0: Int64 = 1_700_000_000_000
        let twelveHoursMs: Int64 = 12 * 3600 * 1000

        guard let pinned = runtime.createTab(inSpace: "personal", url: "https://pinned.example.com", tier: .pinned, nowEpochMs: t0),
              let staleToday = runtime.createTab(inSpace: "personal", url: "https://old.example.com", tier: .today, nowEpochMs: t0),
              let freshToday = runtime.createTab(inSpace: "personal", url: "https://first.example.com", tier: .today, nowEpochMs: t0 + twelveHoursMs)
        else {
            XCTFail("Failed to create tabs")
            return
        }

        // Verify Back / Forward navigation stack
        XCTAssertFalse(runtime.tab(forId: freshToday.id)?.canGoBack ?? true)
        XCTAssertTrue(runtime.navigate(tabId: freshToday.id, to: "https://second.example.com", title: "Second", nowEpochMs: t0 + twelveHoursMs + 1000))
        XCTAssertTrue(runtime.tab(forId: freshToday.id)?.canGoBack ?? false)

        XCTAssertTrue(runtime.goBack(tabId: freshToday.id))
        XCTAssertEqual(runtime.tab(forId: freshToday.id)?.url, "https://first.example.com")
        XCTAssertTrue(runtime.tab(forId: freshToday.id)?.canGoForward ?? false)

        XCTAssertTrue(runtime.goForward(tabId: freshToday.id))
        XCTAssertEqual(runtime.tab(forId: freshToday.id)?.url, "https://second.example.com")

        // Verify Arc Today auto-archive removes only stale .today tab, preserving .pinned and fresh .today
        let archived = runtime.archiveStaleTodayTabs(nowEpochMs: t0 + twelveHoursMs + 5000, maxIdleMs: twelveHoursMs)
        XCTAssertEqual(archived, [staleToday.id])
        XCTAssertNotNil(runtime.tab(forId: pinned.id))
        XCTAssertNotNil(runtime.tab(forId: freshToday.id))
        XCTAssertNil(runtime.tab(forId: staleToday.id))
    }

    func testArcSplitViewViewportCompositorGeometry() {
        let windowBounds = ViewportRect(x: 260, y: 0, width: 1206, height: 900)
        let panes = ArkoNativeRuntime.computeSplitViewFrames(
            container: windowBounds,
            paneCount: 2,
            orientation: .horizontal,
            dividerThickness: 6.0
        )
        XCTAssertEqual(panes.count, 2)
        XCTAssertEqual(panes[0], ViewportRect(x: 260, y: 0, width: 600, height: 900))
        XCTAssertEqual(panes[1], ViewportRect(x: 866, y: 0, width: 600, height: 900))
    }

    func testDiaNativeAXTreeSnapshotPromptExpansionAndSensitiveSecurityGate() {
        let runtime = ArkoNativeRuntime()
        runtime.registerSpace(spaceId: "research", profileDirectory: "Profile-Research")
        guard let tab = runtime.createTab(inSpace: "research", url: "https://bank.example.com/pay") else {
            XCTFail("Expected tab creation")
            return
        }
        runtime.navigate(tabId: tab.id, to: "https://bank.example.com/pay", title: "Checkout")

        runtime.seedSemanticAXNodes(
            tabId: tab.id,
            selectedText: "Order Total: $99.00",
            nodes: [
                (id: 101, role: "button", label: "View Details", value: "", interactive: true, editable: false),
                (id: 102, role: "password", label: "Account Password", value: "", interactive: true, editable: true),
                (id: 103, role: "button", label: "立即支付 Pay Now", value: "", interactive: true, editable: false)
            ]
        )

        // Safe non-sensitive button is allowed immediately
        let safeDecision = runtime.evaluateAgentActionGate(tabId: tab.id, targetNodeId: 101)
        XCTAssertTrue(safeDecision.allowed)
        XCTAssertFalse(safeDecision.requiresUserConfirmation)

        // Password & payment nodes are hard-blocked until user explicitly confirms
        let blockedPwd = runtime.evaluateAgentActionGate(tabId: tab.id, targetNodeId: 102, userConfirmedSensitive: false)
        XCTAssertFalse(blockedPwd.allowed)
        XCTAssertTrue(blockedPwd.requiresUserConfirmation)

        let blockedPay = runtime.evaluateAgentActionGate(tabId: tab.id, targetNodeId: 103, userConfirmedSensitive: false)
        XCTAssertFalse(blockedPay.allowed)
        XCTAssertTrue(blockedPay.requiresUserConfirmation)

        let confirmedPay = runtime.evaluateAgentActionGate(tabId: tab.id, targetNodeId: 103, userConfirmedSensitive: true)
        XCTAssertTrue(confirmedPay.allowed)

        // Verify DiaAIService slash skill + multi-context compilation
        guard let ctx = runtime.captureDiaContext(tabId: tab.id) else {
            XCTFail("Missing context")
            return
        }
        let expanded = DiaAIService.expandPrompt(userPrompt: "/summarize 重点风险", contexts: [ctx])
        XCTAssertTrue(expanded.compiledUserMessage.contains("<browser_context>"))
        XCTAssertTrue(expanded.compiledUserMessage.contains("Order Total: $99.00"))
        XCTAssertTrue(expanded.compiledUserMessage.contains("附加要求：重点风险"))
    }

    func testWorkspaceStoreAtomicPersistenceAndControlSecurityGate() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-store-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeFile = tempDir.appendingPathComponent("workspace-state.json")
        let store = ArkoWorkspaceStore(fileURL: storeFile)

        var snap = ArkoWorkspaceSnapshot.defaultWorkspace()
        snap.activeSpaceId = "space-work"
        snap.settings.model = "claude-sonnet-4-5"
        try store.save(snap)

        let reloaded = store.loadOrDefault()
        XCTAssertEqual(reloaded.activeSpaceId, "space-work")
        XCTAssertEqual(reloaded.settings.model, "claude-sonnet-4-5")
        XCTAssertEqual(reloaded.spaces.count, 3)

        // Control bridge security gate: block Origin header CSRF & invalid tokens
        let gate = ArkoControlSecurityGate(bearerToken: "secret-token-123456")
        let csrfAttempt = ControlHTTPRequest(
            method: "GET",
            path: "/v1/health",
            headers: ["Origin": "https://evil.example.com", "Authorization": "Bearer secret-token-123456"]
        )
        XCTAssertEqual(
            gate.handleHealthRequest(csrfAttempt, chromiumVersion: "159.0.8154.59", milestone: 159, activeTabCount: 2).statusCode,
            403
        )

        let badToken = ControlHTTPRequest(
            method: "GET",
            path: "/v1/health",
            headers: ["Authorization": "Bearer wrong-token"]
        )
        XCTAssertEqual(
            gate.handleHealthRequest(badToken, chromiumVersion: "159.0.8154.59", milestone: 159, activeTabCount: 2).statusCode,
            401
        )

        let validCliReq = ControlHTTPRequest(
            method: "GET",
            path: "/v1/health",
            headers: ["Authorization": "Bearer secret-token-123456"]
        )
        let okResp = gate.handleHealthRequest(validCliReq, chromiumVersion: "159.0.8154.59", milestone: 159, activeTabCount: 2)
        XCTAssertEqual(okResp.statusCode, 200)
        XCTAssertTrue(okResp.jsonBody.contains("\"milestone\":159"))
    }
}
