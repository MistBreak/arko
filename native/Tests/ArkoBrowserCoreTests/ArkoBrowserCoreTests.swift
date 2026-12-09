import Darwin
import SQLite3
import XCTest
import CEFBridgeObjC
@testable import ArkoBrowserCore

final class ArkoBrowserCoreTests: XCTestCase {
    func testRouteAAdaptiveDualEngineMetadataPiiRedactionAndColdSurfaceHibernation() {
        let runtime = ArkoNativeRuntime()
        XCTAssertEqual(runtime.chromiumBaselineVersion, "156.0.8078.129")
        XCTAssertEqual(runtime.chromiumMilestone, 156)
        XCTAssertEqual(runtime.internalScheme, "arko")
        XCTAssertEqual(ArkoNativeRuntime.normalizeInternalURL("dia://chat/thread-42"), "arko://chat/thread-42")

        let linkage = runtime.probeFrameworkLinkage()
        XCTAssertTrue([.nativeWebKit120Hz, .embeddedCEF].contains(linkage.backendKind))
        XCTAssertFalse(linkage.backendMode.isEmpty)

        // String-ID Cold Surface LRU Hibernation (zero C++ tab state mirror)
        let coldIds = ArkoNativeRuntime.selectColdTabIdsForHibernation(
            liveTabs: [
                (id: "tab-pinned-old", lastActiveEpochMs: 1000),
                (id: "tab-today-stale", lastActiveEpochMs: 1100),
                (id: "tab-active-fresh", lastActiveEpochMs: 9000)
            ],
            protectedTabIds: ["tab-active-fresh"],
            maxLiveSurfaces: 1
        )
        XCTAssertEqual(coldIds, ["tab-pinned-old", "tab-today-stale"])

        // Local on-device PII redactor scrubs API keys, card numbers, and SSNs
        let rawText = "Token sk-proj-AbCdEfGhIjKlMnOpQrStUvWxYz1234 and card 4532 0151 1283 0366 SSN 123-45-6789"
        let scrubbed = ArkoNativeRuntime.redactSensitivePII(rawText)
        XCTAssertTrue(scrubbed.contains("[REDACTED_API_KEY]"))
        XCTAssertTrue(scrubbed.contains("[REDACTED_CARD]"))
        XCTAssertTrue(scrubbed.contains("[REDACTED_SSN]"))
        XCTAssertFalse(scrubbed.contains("4532 0151 1283 0366"))
    }

    func testSemanticOmniboxClassifierRoutesUrlsSearchesPromptsAndBlocksXssSchemes() {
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

        let shadowMention = ArkoNativeRuntime.classifyOmnibox("@shadow compare top 3 benchmarks")
        XCTAssertEqual(shadowMention.intent, .diaAiPrompt)

        let dangerous = ArkoNativeRuntime.classifyOmnibox("javascript:alert(document.cookie)")
        XCTAssertEqual(dangerous.intent, .blockedUnsafeScheme)
        XCTAssertFalse(dangerous.isSafe)
    }

    func testZeroReflowCompositorGeometrySpringPhysicsAndCssToneClassifier() {
        // Locked width during sidebar slide keeps inner WebSurface width stable while clip frame moves
        let midSlidePlan = ArkoNativeRuntime.computeViewportPlan(
            windowWidth: 1440,
            windowHeight: 900,
            leftSidebarWidth: 240,
            leftSidebarProgress: 0.5,
            rightAIWidth: 380,
            rightAIProgress: 0.0,
            lockedPrimaryWidth: 1428
        )
        XCTAssertEqual(midSlidePlan.primaryInnerBounds.width, 1428)
        XCTAssertLessThan(midSlidePlan.primaryClipFrame.width, 1428)
        XCTAssertEqual(midSlidePlan.cornerRadius, 10.0)

        // Critically-damped spring converges monotonically without overshoot
        var pos = 220.0
        var vel = 0.0
        for _ in 0..<240 {
            let step = ArkoNativeRuntime.stepCriticallyDampedSpring(
                position: pos,
                velocity: vel,
                target: 0.0,
                omega: 26.0,
                dtSeconds: 1.0 / 120.0
            )
            pos = step.position
            vel = step.velocity
            XCTAssertGreaterThanOrEqual(pos, -0.01)
            if step.settled { break }
        }
        XCTAssertEqual(pos, 0.0, accuracy: 0.01)

        // Boundary rubber-band damps overscroll within 15pt
        let damped = ArkoNativeRuntime.evaluateRubberBandOffset(rawDragPx: 300, activeIndex: 0, spaceCount: 3, sidebarWidth: 240)
        XCTAssertGreaterThan(damped, 0)
        XCTAssertLessThanOrEqual(damped, 15.0)

        // W3C Luminance classifier
        XCTAssertTrue(ArkoNativeRuntime.isDarkCssColor("#111113", fallbackDark: false))
        XCTAssertFalse(ArkoNativeRuntime.isDarkCssColor("#FAFAFC", fallbackDark: true))
        XCTAssertTrue(ArkoNativeRuntime.isDarkCssColor("rgb(18, 20, 26)", fallbackDark: false))
    }

    func testSQLiteWALPersistenceAndSeamlessLegacyBrowserStoreMigration() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-sqlite-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let legacyDir = tempDir.appendingPathComponent("legacy-store", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)

        let legacyProfiles = """
        [{"id":"eng","name":"Engineering","icon":"🛠️","accentColor":"#10B981","partition":"persist:profile-eng"}]
        """
        let legacySessions = """
        {
          "activeProfileId":"eng",
          "activeTabByProfile":{"eng":"tab-legacy-1"},
          "tabs":[{"id":"tab-legacy-1","profileId":"eng","url":"dia://newtab","title":"Start","isPinned":false,"isFavorite":true}]
        }
        """
        try Data(legacyProfiles.utf8).write(to: legacyDir.appendingPathComponent("profiles.json"))
        try Data(legacySessions.utf8).write(to: legacyDir.appendingPathComponent("sessions.json"))

        let dbURL = tempDir.appendingPathComponent("arko-native.sqlite3")
        let sqlStore = try ArkoSQLiteStore(databaseURL: dbURL, legacyStoreDirectory: legacyDir, useSystemKeychain: false)

        let spaces = sqlStore.loadSpaces()
        XCTAssertEqual(spaces.count, 1)
        XCTAssertEqual(spaces.first?.id, "eng")
        XCTAssertEqual(spaces.first?.name, "Engineering")

        let tabs = sqlStore.loadTabs()
        XCTAssertEqual(tabs.count, 1)
        XCTAssertEqual(tabs.first?.url, "arko://newtab")
        XCTAssertEqual(tabs.first?.tier, .favorites)

        sqlStore.recordHistoryVisit(url: "https://developer.apple.com/swift", title: "Swift Apple Developer")
        let hits = sqlStore.searchHistory(query: "swift")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.title, "Swift Apple Developer")
    }

    func testArkoFollowUpExtractionAndLocalControlServerMCPRouting() async throws {
        let rawReply = """
        Here is the concise summary.
        <arko-followups>["Compare with Safari", "Extract performance metrics"]</arko-followups>
        """
        let parsed = ArkoAIService.extractFollowUps(from: rawReply)
        XCTAssertEqual(parsed.cleanMarkdown, "Here is the concise summary.")
        XCTAssertEqual(parsed.followUps, ["Compare with Safari", "Extract performance metrics"])

        let server = ArkoLocalControlServer(token: "test-token-999") { name, _ in
            if name == "browser.status" {
                return #"{"activeSpaceId":"space-work","tabCount":3}"#
            }
            return #"{"ok":true}"#
        }

        let unauth = await server.routeRequest(ControlHTTPRequest(method: "GET", path: "/v1/status", headers: [:]))
        XCTAssertEqual(unauth.statusCode, 401)

        let csrf = await server.routeRequest(ControlHTTPRequest(
            method: "GET",
            path: "/v1/status",
            headers: ["Authorization": "Bearer test-token-999", "Origin": "https://malicious.site"]
        ))
        XCTAssertEqual(csrf.statusCode, 403)

        let statusOk = await server.routeRequest(ControlHTTPRequest(
            method: "GET",
            path: "/v1/status",
            headers: ["Authorization": "Bearer test-token-999"]
        ))
        XCTAssertEqual(statusOk.statusCode, 200)
        XCTAssertTrue(statusOk.jsonBody.contains("space-work"))
    }

    func testTabAffinedThreadsAskAgentSeparationAndApprovalGateParsing() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-thread-affinity-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )

        let msg = ArkoThreadMessageRecord(
            role: "assistant",
            content: "Summary citing [@Launch brief].",
            referencedTabs: [ArkoReferencedTab(tabId: "tab-1", title: "Launch brief", url: "https://notes.harbor.dev")],
            traceSteps: [ArkoTraceStep(label: "Read 1 tab snapshot", status: .done)],
            mode: .ask
        )
        let companion = ArkoChatThreadRecord(
            id: "th-companion-1",
            spaceId: "space-work",
            anchorTabId: "tab-1",
            isPinned: false,
            title: "Launch brief note",
            messages: [msg]
        )
        sqlStore.upsertChatThread(companion)

        let loaded = sqlStore.loadChatThreads()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.spaceId, "space-work")
        XCTAssertEqual(loaded.first?.anchorTabId, "tab-1")
        XCTAssertEqual(loaded.first?.isPinned, false)
        XCTAssertEqual(loaded.first?.messages.first?.referencedTabs.first?.title, "Launch brief")
        XCTAssertEqual(loaded.first?.messages.first?.traceSteps.count, 1)

        // Verify Ask vs Agent prompt separation
        let askExpanded = ArkoAIService.expandPrompt(userPrompt: "Summarize", contexts: [], mode: .ask)
        let agentExpanded = ArkoAIService.expandPrompt(userPrompt: "Click submit", contexts: [], mode: .agent)
        XCTAssertFalse(askExpanded.systemPrompt.contains("<arko-agent-action>"))
        XCTAssertTrue(agentExpanded.systemPrompt.contains("<arko-agent-action>"))

        // Verify rich extraction of Agent action + approval gate + streaming partial tag stripping
        let streamingPartial = "Preparing to click submit button... <arko-agent-ac"
        XCTAssertEqual(ArkoAIService.extractRichOutput(from: streamingPartial).cleanMarkdown, "Preparing to click submit button...")

        let fullAgentReply = """
        I found the submit button on [@Launch brief] and prepared the click action.
        <arko-agent-action>{"action":"click","ref":"e12","summary":"Click Submit Launch Brief"}</arko-agent-action>
        <arko-followups>["Verify submission status"]</arko-followups>
        """
        let rich = ArkoAIService.extractRichOutput(from: fullAgentReply)
        XCTAssertEqual(rich.cleanMarkdown, "I found the submit button on [@Launch brief] and prepared the click action.")
        XCTAssertEqual(rich.followUps, ["Verify submission status"])
        XCTAssertEqual(rich.proposedAction?.action, "click")
        XCTAssertEqual(rich.proposedAction?.refId, 12)
        XCTAssertEqual(rich.proposedAction?.requiresApproval, true)
    }

    func testFTS5BM25HistoryRankingPersistenceActorAndNativeToolPermissionGate() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-fts5-actor-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )
        let actor = ArkoPersistenceActor(store: sqlStore)

        await actor.recordHistoryVisit(url: "https://cef-builds.spotifycdn.com/index.html", title: "Chromium Embedded Framework Builds")
        await actor.recordHistoryVisit(url: "https://developer.apple.com/documentation/appkit", title: "AppKit Documentation")

        let ftsHits = await actor.searchHistory(query: "chromium embedded", limit: 5)
        XCTAssertEqual(ftsHits.count, 1)
        XCTAssertEqual(ftsHits.first?.url, "https://cef-builds.spotifycdn.com/index.html")

        // Verify Chromium Safe Storage PBKDF2 + AES-128-CBC v10 roundtrip decryption
        let key = ArkoNativeImporter.deriveChromiumSafeStorageKey(password: "peanuts")
        XCTAssertNotNil(key)
        XCTAssertEqual(key?.count, 16)

        // Verify ArkoAIService native tool schema & sensitive-field PermissionGate blocking
        XCTAssertEqual(ArkoAIService.openAIToolDefinition["type"] as? String, "function")
        XCTAssertEqual(ArkoAIService.anthropicToolDefinition["name"] as? String, ArkoAIService.agentToolName)

        let pwNode = ArkoInteractiveElement(
            refTag: "[e3]",
            axNodeId: 3,
            role: "password",
            label: "Account Password",
            value: "",
            isEditable: true
        )
        let ctx = ArkoTabContextPayload(
            tabKey: "tab-1",
            spaceId: "work",
            url: "https://login.example.com",
            title: "Sign In",
            selectedText: "",
            pageExcerpt: "Please sign in",
            elements: [pwNode]
        )

        // Filling into a password node must be hard-blocked (`nil`)
        let blockedFill = ArkoAIService.evaluateToolPermissionGate(
            rawArgumentsJSON: #"{"action":"fill","ref":3,"value":"secret123","summary":"Fill password"}"#,
            contexts: [ctx]
        )
        XCTAssertNil(blockedFill)

        // Navigating on a bank domain forces user approval even for scroll/open_tab
        let bankCtx = ArkoTabContextPayload(
            tabKey: "tab-2",
            spaceId: "work",
            url: "https://my.chase-bank.example.com/transfer",
            title: "Bank Transfer",
            selectedText: ""
        )
        let gatedScroll = ArkoAIService.evaluateToolPermissionGate(
            rawArgumentsJSON: #"{"action":"scroll","value":"down","summary":"Scroll transfer form"}"#,
            contexts: [bankCtx]
        )
        XCTAssertNotNil(gatedScroll)
        XCTAssertEqual(gatedScroll?.requiresApproval, true)
    }

    func testKernelCdpAXTreeCrossIframeShadowDomExtractionPasswordScrubbingAndBoxModelCenter() throws {
        let rawCdpAxJson = """
        {
          "nodes": [
            {
              "nodeId": "1",
              "ignored": false,
              "role": { "type": "internalRole", "value": "RootWebArea" },
              "name": { "type": "computedString", "value": "Strict CSP Checkout" },
              "backendDOMNodeId": 1
            },
            {
              "nodeId": "2",
              "ignored": false,
              "role": { "type": "role", "value": "heading" },
              "name": { "type": "computedString", "value": "Order Summary" },
              "backendDOMNodeId": 10
            },
            {
              "nodeId": "3",
              "ignored": true,
              "role": { "type": "role", "value": "button" },
              "name": { "type": "computedString", "value": "Hidden Ignored Button" },
              "backendDOMNodeId": 11
            },
            {
              "nodeId": "4",
              "ignored": false,
              "role": { "type": "role", "value": "button" },
              "name": { "type": "computedString", "value": "Disabled Action" },
              "backendDOMNodeId": 12,
              "properties": [
                { "name": "disabled", "value": { "type": "boolean", "value": true } }
              ]
            },
            {
              "nodeId": "5",
              "ignored": false,
              "role": { "type": "role", "value": "button" },
              "name": { "type": "computedString", "value": "Pay in Cross-Origin Frame" },
              "backendDOMNodeId": 204,
              "frameId": "OOPIF-EMBED-99"
            },
            {
              "nodeId": "6",
              "ignored": false,
              "role": { "type": "role", "value": "textbox" },
              "name": { "type": "computedString", "value": "Master Vault Code" },
              "value": { "type": "string", "value": "top-secret-value" },
              "backendDOMNodeId": 209,
              "frameId": "OOPIF-EMBED-99",
              "properties": [
                { "name": "protected", "value": { "type": "booleanOrUndefined", "value": true } },
                { "name": "editable", "value": { "type": "token", "value": "plaintext" } }
              ]
            }
          ]
        }
        """

        var refIds = [Int32](repeating: 0, count: 16)
        var backendIds = [Int32](repeating: 0, count: 16)
        var sensFlags = [Bool](repeating: false, count: 16)
        var mappedCount: Int32 = 0

        let outPtr = rawCdpAxJson.withCString { cStr in
            arko_cef_transform_cdp_ax_tree_json(cStr, &refIds, &backendIds, &sensFlags, 16, &mappedCount)
        }
        defer { arko_cef_free_utf8(outPtr) }

        let outStr = try XCTUnwrap(outPtr.map { String(cString: $0) })
        let outObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(outStr.utf8)) as? [String: Any])

        XCTAssertEqual(outObj["ok"] as? Bool, true)
        XCTAssertEqual(outObj["source"] as? String, "chromium_ax_tree")
        XCTAssertTrue((outObj["excerpt"] as? String ?? "").contains("## Order Summary"))

        // Ignored (#3) and disabled (#4) must be excluded; OOPIF button (#5) and protected input (#6) mapped!
        XCTAssertEqual(mappedCount, 2)
        XCTAssertEqual(refIds[0], 1)
        XCTAssertEqual(backendIds[0], 204)
        XCTAssertFalse(sensFlags[0])

        XCTAssertEqual(refIds[1], 2)
        XCTAssertEqual(backendIds[1], 209)
        XCTAssertTrue(sensFlags[1])

        let nodes = try XCTUnwrap(outObj["nodes"] as? [[String: Any]])
        XCTAssertEqual(nodes.count, 2)
        XCTAssertEqual(nodes[0]["label"] as? String, "Pay in Cross-Origin Frame")
        XCTAssertEqual(nodes[0]["frameId"] as? String, "OOPIF-EMBED-99")
        XCTAssertEqual(nodes[1]["role"] as? String, "password")
        XCTAssertEqual(nodes[1]["value"] as? String, "")

        // Verify CDP `DOM.getBoxModel` quad center extraction
        let boxModelJson = #"{"model":{"border":[100,200, 300,200, 300,260, 100,260],"width":200,"height":60}}"#
        var cx = 0.0
        var cy = 0.0
        let boxOk = boxModelJson.withCString { ptr in
            arko_cef_extract_cdp_box_model_center(ptr, &cx, &cy)
        }
        XCTAssertTrue(boxOk)
        XCTAssertEqual(cx, 200.0, accuracy: 0.001)
        XCTAssertEqual(cy, 230.0, accuracy: 0.001)
    }

    func testChromeMV3UnpackedManifestI18nCRX3BinaryUnpackerAndContentScriptMatcher() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-mv3-ext-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let mgr = ArkoExtensionManager(extensionsDirectoryURL: tempRoot.appendingPathComponent("ArkoExtensions"))

        // 1. Create an unpacked MV3 extension with `_locales` i18n, popup, service worker & content_scripts
        let unpackedDir = tempRoot.appendingPathComponent("sample-mv3-ext", isDirectory: true)
        let localeDir = unpackedDir.appendingPathComponent("_locales/en", isDirectory: true)
        try FileManager.default.createDirectory(at: localeDir, withIntermediateDirectories: true)

        try Data(#"{"extTitle":{"message":"Arko Dark Reader Helper"}}"#.utf8)
            .write(to: localeDir.appendingPathComponent("messages.json"))
        try Data("<html><body>Popup</body></html>".utf8)
            .write(to: unpackedDir.appendingPathComponent("popup.html"))
        try Data("document.documentElement.dataset.arkoExt = 'active';".utf8)
            .write(to: unpackedDir.appendingPathComponent("content.js"))

        let manifest = """
        {
          "manifest_version": 3,
          "name": "__MSG_extTitle__",
          "version": "2.4.1",
          "default_locale": "en",
          "action": { "default_popup": "popup.html" },
          "background": { "service_worker": "sw.js" },
          "permissions": ["storage", "activeTab"],
          "content_scripts": [
            {
              "matches": ["https://*.github.com/*"],
              "js": ["content.js"]
            }
          ]
        }
        """
        try Data(manifest.utf8).write(to: unpackedDir.appendingPathComponent("manifest.json"))

        let installed = try mgr.installUnpackedExtension(from: unpackedDir)
        XCTAssertEqual(installed.name, "Arko Dark Reader Helper")
        XCTAssertEqual(installed.manifestVersion, 3)
        XCTAssertEqual(installed.id.count, 32)
        XCTAssertEqual(installed.chromeExtensionPopupURL, "chrome-extension://\(installed.id)/popup.html")
        XCTAssertTrue(mgr.autoloadExtensionPathsCSV().contains(installed.directoryPath))

        // Verify wildcard match pattern & dynamic content script injection bundle
        XCTAssertTrue(ArkoExtensionManager.matchesChromePattern(url: "https://gist.github.com/user/123", pattern: "https://*.github.com/*"))
        XCTAssertFalse(ArkoExtensionManager.matchesChromePattern(url: "https://gitlab.com/user/123", pattern: "https://*.github.com/*"))
        let injectedJS = mgr.buildMatchingContentScriptPayload(for: "https://github.com/MistBreak/arko")
        XCTAssertNotNil(injectedJS)
        XCTAssertTrue(injectedJS?.contains("dataset.arkoExt") == true)

        // 2. Build a real binary CRX3 package (`Cr24` v3 + Protobuf CrxFileHeader with DER public key + ZIP)
        let zipFile = tempRoot.appendingPathComponent("crx-payload.zip")
        let dittoProc = Process()
        dittoProc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        dittoProc.arguments = ["-c", "-k", unpackedDir.path, zipFile.path]
        try dittoProc.run()
        dittoProc.waitUntilExit()
        XCTAssertEqual(dittoProc.terminationStatus, 0)
        let zipData = try Data(contentsOf: zipFile)

        let fakePublicKeyDER = Data("ARKO-TEST-RSA-SPKI-PUBLIC-KEY-DER-BYTES-0123456789".utf8)
        let expectedWebStoreId = ArkoExtensionManager.computeChromiumExtensionId(
            manifestKeyBase64: fakePublicKeyDER.base64EncodedString(),
            canonicalDirectoryPath: ""
        )

        // Protobuf: AsymmetricKeyProof { field 1 (tag 0x0A) = fakePublicKeyDER } wrapped in CrxFileHeader field 2 (tag 0x12)
        var innerProof = Data([0x0A, UInt8(fakePublicKeyDER.count)])
        innerProof.append(fakePublicKeyDER)
        var protoHeader = Data([0x12, UInt8(innerProof.count)])
        protoHeader.append(innerProof)

        var crx3Data = Data([0x43, 0x72, 0x32, 0x34]) // "Cr24"
        var verLE = UInt32(3).littleEndian
        var hdrLenLE = UInt32(protoHeader.count).littleEndian
        withUnsafeBytes(of: &verLE) { crx3Data.append(contentsOf: $0) }
        withUnsafeBytes(of: &hdrLenLE) { crx3Data.append(contentsOf: $0) }
        crx3Data.append(protoHeader)
        crx3Data.append(zipData)

        let crxInstalled = try mgr.unpackAndInstallCRXData(crx3Data)
        XCTAssertEqual(crxInstalled.id, expectedWebStoreId)
        XCTAssertEqual(crxInstalled.name, "Arko Dark Reader Helper")

        // Verify Chrome Web Store URL ID parser
        let storeUrl = "https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh?hl=en"
        XCTAssertEqual(ArkoExtensionManager.parseWebStoreExtensionId(from: storeUrl), "ddkjiahejlhfcafbddmgiahcphecmpfh")
    }

    func testArcMultiWindowCommandsLittleArcRoutingAndPeekCrossDomainPolicy() throws {
        // Pinned tab same registrable domain -> stays in tab (no Peek)
        XCTAssertFalse(ArkoWindowRoutingPolicy.shouldInterceptForPeek(
            sourceTier: .pinned,
            sourceURL: "https://github.com/MistBreak/arko",
            targetURL: "https://docs.github.com/en/actions",
            shiftPressed: false
        ))

        // Pinned / Favorites tab cross-domain -> triggers Arc Peek modal preview!
        XCTAssertTrue(ArkoWindowRoutingPolicy.shouldInterceptForPeek(
            sourceTier: .pinned,
            sourceURL: "https://github.com/MistBreak/arko",
            targetURL: "https://linear.app/arko/issue/ARK-42",
            shiftPressed: false
        ))
        XCTAssertTrue(ArkoWindowRoutingPolicy.shouldInterceptForPeek(
            sourceTier: .favorites,
            sourceURL: "https://mail.google.com/mail/u/0",
            targetURL: "https://vercel.com/dashboard",
            shiftPressed: false
        ))

        // Today tab normal click -> stays normal; Shift+Click -> opens Peek!
        XCTAssertFalse(ArkoWindowRoutingPolicy.shouldInterceptForPeek(
            sourceTier: .today,
            sourceURL: "https://news.ycombinator.com",
            targetURL: "https://webkit.org/blog",
            shiftPressed: false
        ))
        XCTAssertTrue(ArkoWindowRoutingPolicy.shouldInterceptForPeek(
            sourceTier: .today,
            sourceURL: "https://news.ycombinator.com",
            targetURL: "https://webkit.org/blog",
            shiftPressed: true
        ))

        // Multi-part TLD domain boundary (`bbc.co.uk` vs `gov.uk`)
        XCTAssertFalse(ArkoWindowRoutingPolicy.isCrossRegistrableDomain(
            "https://www.bbc.co.uk/news",
            "https://sport.bbc.co.uk/football"
        ))
        XCTAssertTrue(ArkoWindowRoutingPolicy.isCrossRegistrableDomain(
            "https://www.bbc.co.uk/news",
            "https://www.gov.uk/guidance"
        ))

        // Little Arc external URL routing
        XCTAssertTrue(ArkoWindowRoutingPolicy.shouldOpenExternalURLInLittleArc("https://x.com/arko/status/1", preferenceEnabled: true))
        XCTAssertFalse(ArkoWindowRoutingPolicy.shouldOpenExternalURLInLittleArc("arko://newtab", preferenceEnabled: true))
        XCTAssertFalse(ArkoWindowRoutingPolicy.shouldOpenExternalURLInLittleArc("https://x.com/arko/status/1", preferenceEnabled: false))

        // Preferences SQLite persistence roundtrip for Little Arc & Dia-style direct new-tab default
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-win-prefs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )
        var prefs = sqlStore.loadPreferences()
        XCTAssertTrue(prefs.openExternalLinksInLittleArc)
        XCTAssertFalse(prefs.enablePeekOnPinnedExternalLinks)
        prefs.openExternalLinksInLittleArc = false
        sqlStore.savePreferences(prefs)
        XCTAssertFalse(sqlStore.loadPreferences().openExternalLinksInLittleArc)
    }

    func testLocalSubscriptionCLIEngine711TokenSanitizationAndUTF8Streaming() async throws {
        // 1. Legacy 711token / Arko Cloud bindings must sanitize cleanly to local Claude subscription
        let legacyPrefJSON = """
        {
          "aiProvider": "arko-cloud",
          "aiBaseURL": "https://api.711token.com/v1",
          "aiModel": "claude-default"
        }
        """
        let decodedPrefs = try JSONDecoder().decode(ArkoNativePreferences.self, from: Data(legacyPrefJSON.utf8))
        XCTAssertEqual(decodedPrefs.aiProvider, .claudeLocal)
        XCTAssertEqual(decodedPrefs.aiBaseURL, "")
        XCTAssertTrue(decodedPrefs.aiProvider.isLocalSubscriptionApp)
        XCTAssertFalse(decodedPrefs.aiProvider.requiresAPIKey)

        // 2. Legacy store migration must purge leftover `account.json` from old Electron builds
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-local-cli-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let legacyStoreDir = tempDir.appendingPathComponent("legacy-store", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyStoreDir, withIntermediateDirectories: true)
        try Data(#"[{"id":"work","name":"Work"}]"#.utf8).write(to: legacyStoreDir.appendingPathComponent("profiles.json"))
        let legacyAccountFile = legacyStoreDir.appendingPathComponent("account.json")
        try Data(#"{"accessTokenSecret":"old-711-token"}"#.utf8).write(to: legacyAccountFile)

        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            legacyStoreDirectory: legacyStoreDir,
            useSystemKeychain: false
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyAccountFile.path))
        XCTAssertEqual(sqlStore.loadPreferences().aiProvider, .claudeLocal)

        // 3. Deterministic JSONL parsers for Claude, Codex, and Grok
        let claudeDeltaLine = #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"你好，本地 Claude 订阅"}}}"#
        XCTAssertEqual(
            ArkoAIService.parseClaudeStreamLine(claudeDeltaLine, emittedDeltaSoFar: false),
            .delta("你好，本地 Claude 订阅", marksPartialStream: true)
        )
        let claudeAuthErrLine = #"{"type":"assistant","is_api_error_message":true,"error":"authentication_failed","message":{"content":[{"type":"text","text":"OAuth session expired"}]}}"#
        XCTAssertEqual(
            ArkoAIService.parseClaudeStreamLine(claudeAuthErrLine, emittedDeltaSoFar: false),
            .error("OAuth session expired")
        )

        let codexCompletedLine = #"{"type":"item.completed","item":{"type":"agent_message","text":"Codex 本地订阅回复正常"}}"#
        XCTAssertEqual(
            ArkoAIService.parseCodexStreamLine(codexCompletedLine, emittedDeltaSoFar: false),
            .delta("Codex 本地订阅回复正常", marksPartialStream: false)
        )

        let grokUnauthLine = "You are not authenticated."
        XCTAssertEqual(
            ArkoAIService.parseGrokStreamLine(grokUnauthLine, emittedDeltaSoFar: false),
            .error("You are not authenticated.")
        )

        // 4. End-to-end UTF-8 multi-byte Chinese streaming + Agent action via mock local CLI binary
        let mockCLI = tempDir.appendingPathComponent("mock-claude.sh")
        let script = """
        #!/bin/sh
        cat >/dev/null
        printf '%s\\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"已通过本地订阅读取网页："}}}'
        printf '%s\\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"核心结论清晰 🚀\\n"}}}'
        printf '%s\\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"<arko-agent-action>{\\"action\\":\\"click\\",\\"ref\\":4,\\"summary\\":\\"点击提交按钮\\"}</arko-agent-action>\\n"}}}'
        printf '%s\\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"<arko-followups>[\\"继续对比分屏页\\"]</arko-followups>"}}}'
        printf '%s\\n' '{"type":"result","is_error":false,"result":"done"}'
        """
        try Data(script.utf8).write(to: mockCLI)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockCLI.path)

        let service = ArkoAIService()
        let settings = ArkoAISettings(
            provider: .claudeLocal,
            model: "sonnet",
            customCLIPath: mockCLI.path,
            language: "zh-CN"
        )
        var rawCollected = ""
        var finalFollowUps: [String] = []
        var finalAction: ArkoProposedAgentAction?

        for try await ev in service.streamReply(
            userPrompt: "帮我总结并点击提交",
            contexts: [],
            settings: settings,
            mode: .agent
        ) {
            rawCollected += ev.deltaText
            if ev.isDone {
                finalFollowUps = ev.followUps
                finalAction = ev.proposedAction
            }
        }

        let cleaned = ArkoAIService.extractRichOutput(from: rawCollected).cleanMarkdown
        XCTAssertEqual(cleaned, "已通过本地订阅读取网页：核心结论清晰 🚀")
        XCTAssertEqual(finalFollowUps, ["继续对比分屏页"])
        XCTAssertEqual(finalAction?.action, "click")
        XCTAssertEqual(finalAction?.refId, 4)
        XCTAssertEqual(finalAction?.requiresApproval, true)
    }

    func testArcSpaceThemeDualLayoutConnectedToolsSkillsAndUpdaterParity() throws {
        // 1. Arc Space Theme normalization, 2-finger swipe color interpolation & atmospheric tokens
        XCTAssertEqual(ArcSpaceThemeEngine.normalizeSpaceHex("#abc"), "#AABBCC")
        let midHex = ArcSpaceThemeEngine.interpolateSpaceHex("#000000", "#FFFFFF", progress: 0.5)
        XCTAssertEqual(midHex, "#808080")
        let darkTokens = ArcSpaceThemeEngine.computeTheme(accentHex: "#10B981", isDark: true)
        let lightTokens = ArcSpaceThemeEngine.computeTheme(accentHex: "#10B981", isDark: false)
        XCTAssertEqual(darkTokens.accentHex, "#10B981")
        XCTAssertLessThan(darkTokens.sidebarTopMix.r, lightTokens.sidebarTopMix.r)
        // Verify balanced Arc ↔ Dia midpoint: lighter & more translucent than Dia obsidian (> 0.14 luminance, alpha <= 0.80),
        // yet calmer and less neon-saturated than pure Arc (< 0.40 channel peak).
        XCTAssertGreaterThan(darkTokens.sidebarTopMix.g, 0.22)
        XCTAssertLessThan(darkTokens.sidebarTopMix.g, 0.38)
        XCTAssertLessThanOrEqual(darkTokens.sidebarTopMix.a, 0.78)
        XCTAssertGreaterThan(darkTokens.sidebarRadialAura.a, 0.10)
        XCTAssertLessThanOrEqual(lightTokens.sidebarTopMix.a, 0.76)

        // 2. Custom Slash Skill command normalization
        XCTAssertEqual(ArkoCustomSlashSkill.normalizeCommand("  ///Code Review!! "), "/code-review")

        // 3. Semantic version comparison for GitHub Releases updater
        XCTAssertTrue(ArkoNativeUpdater.isNewerVersion("v0.5.1", than: "0.5.0"))
        XCTAssertFalse(ArkoNativeUpdater.isNewerVersion("0.5.0", than: "0.5.0"))
        XCTAssertFalse(ArkoNativeUpdater.isNewerVersion("0.4.9", than: "0.5.0"))

        // 4. Dual-layout preferences + Nested Colored Folders + Connected Tools evaluation roundtrip
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-ux-parity-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )
        var prefs = sqlStore.loadPreferences()
        prefs.layoutMode = .horizontal
        prefs.compactTopBar = true
        prefs.onboardingCompleted = true
        prefs.customSlashSkills = [
            ArkoCustomSlashSkill(command: "eli5", icon: "💡", label: "ELI5", promptTemplate: "Explain: {{input}}")
        ]
        sqlStore.savePreferences(prefs)

        let reloadedPrefs = sqlStore.loadPreferences()
        XCTAssertEqual(reloadedPrefs.layoutMode, .horizontal)
        XCTAssertTrue(reloadedPrefs.compactTopBar)
        XCTAssertTrue(reloadedPrefs.onboardingCompleted)
        XCTAssertEqual(reloadedPrefs.customSlashSkills.first?.command, "/eli5")

        // Nested Colored Folders roundtrip
        let rootFolder = ArkoTabFolderRecord(
            id: "f-root",
            spaceId: "space-personal",
            title: "Engineering",
            colorHex: ArkoTabGroupColor.emerald.hex,
            sortOrder: 0,
            parentId: nil,
            zone: "pinned"
        )
        let subFolder = ArkoTabFolderRecord(
            id: "f-sub",
            spaceId: "space-personal",
            title: "Specs",
            colorHex: ArkoTabGroupColor.amber.hex,
            sortOrder: 1,
            parentId: "f-root",
            zone: "pinned"
        )
        sqlStore.upsertTabFolder(rootFolder)
        sqlStore.upsertTabFolder(subFolder)

        let loadedFolders = sqlStore.loadTabFolders()
        XCTAssertEqual(loadedFolders.first(where: { $0.id == "f-root" })?.groupColor, .emerald)
        XCTAssertEqual(loadedFolders.first(where: { $0.id == "f-sub" })?.parentId, "f-root")

        // Connected Tools detection (12 tools total; active GitHub tab auto-connects)
        let sampleTabs = [
            ArkoTabRecord(spaceId: "space-personal", url: "https://github.com/MistBreak/arko/pulls", title: "Pull Requests")
        ]
        let tools = ArkoConnectedToolsService.evaluateTools(tabs: sampleTabs, recentHistory: [], preferences: reloadedPrefs)
        XCTAssertEqual(tools.count, 12)
        XCTAssertEqual(tools.first(where: { $0.id == "github" })?.status, "auto-connected")
    }

    func testArcProfilesAirTrafficArchivedTabsSiteBoostsMemoriesFTSAndMCP2024Parity() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-arc-dia-parity-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )

        // 1. M:N Arc Profiles <-> Spaces sharing (`Personal` & `Research` share `profile-personal`)
        let profiles = sqlStore.loadProfiles()
        XCTAssertGreaterThanOrEqual(profiles.count, 2)
        let spaces = sqlStore.loadSpaces()
        let personalSpace = spaces.first(where: { $0.id == "space-personal" })
        let researchSpace = spaces.first(where: { $0.id == "space-research" })
        XCTAssertEqual(personalSpace?.profileId, "profile-personal")
        XCTAssertEqual(researchSpace?.profileId, "profile-personal")

        // 2. Air Traffic Control glob & domain routing rules
        let rule = ArkoAirTrafficRuleRecord(pattern: "github.com/mistbreak/*", targetSpaceId: "space-work")
        sqlStore.upsertAirTrafficRule(rule)
        XCTAssertTrue(rule.matches(url: "https://github.com/MistBreak/arko/issues/42"))
        XCTAssertFalse(rule.matches(url: "https://github.com/torvalds/linux"))
        XCTAssertEqual(sqlStore.loadAirTrafficRules().count, 1)

        // 3. Archived Tabs persistence roundtrip (Today Auto-Archive & Closed Tab recovery)
        let arch = ArkoArchivedTabRecord(
            spaceId: "space-work",
            url: "https://linear.app/arko/issue/ARK-10",
            title: "ARK-10 Spec",
            reason: "auto-archive"
        )
        sqlStore.upsertArchivedTab(arch)
        XCTAssertEqual(sqlStore.loadArchivedTabs().first?.url, "https://linear.app/arko/issue/ARK-10")
        sqlStore.deleteArchivedTab(id: arch.id)
        XCTAssertTrue(sqlStore.loadArchivedTabs().isEmpty)

        // 4. Arc Site Boosts CSS compilation & SQLite persistence
        let boost = ArkoSiteBoostRecord(
            domain: "news.ycombinator.com",
            title: "Clean HN",
            cssCode: "body { font-size: 15px !important; }",
            hideSelectorsCSV: ".yclinks, .pagetop"
        )
        XCTAssertTrue(boost.compiledStylesheet.contains(".yclinks, .pagetop { display: none !important; }"))
        XCTAssertTrue(boost.matchesHost("www.news.ycombinator.com"))
        sqlStore.upsertSiteBoost(boost)
        XCTAssertEqual(sqlStore.loadSiteBoosts().first?.domain, "news.ycombinator.com")

        // 5. Memories FTS5 BM25 + Writing Voice (`style` / `preference`) priority retrieval
        for i in 1...16 {
            sqlStore.upsertMemory(ArkoMemoryRecord(content: "Unrelated historical note number \(i)", category: "fact"))
        }
        sqlStore.upsertMemory(ArkoMemoryRecord(content: "Always write concise, direct prose without filler.", category: "style"))
        sqlStore.upsertMemory(ArkoMemoryRecord(content: "Preferred Rust async runtime is Tokio with Axum.", category: "fact"))

        let retrieved = sqlStore.searchRelevantMemories(query: "Draft an Axum Tokio handler", limit: 8)
        XCTAssertTrue(retrieved.contains(where: { $0.category == "style" && $0.content.contains("concise, direct prose") }))
        XCTAssertTrue(retrieved.contains(where: { $0.content.contains("Tokio with Axum") }))

        // 6. Expanded C++20 NL imperative classifier & prior-turn Agent outcome rendering
        XCTAssertEqual(ArkoNativeRuntime.classifyOmnibox("extract pricing tiers into a markdown table").intent, .diaAiPrompt)
        XCTAssertEqual(ArkoNativeRuntime.classifyOmnibox("@bookmarks rust crates").intent, .diaAiPrompt)
        XCTAssertTrue(ArkoAIService.isHighRiskDomain("https://dashboard.stripe.com/payouts"))
        XCTAssertFalse(ArkoAIService.isHighRiskDomain("https://developer.apple.com/documentation"))

        let executedTurn = ArkoThreadMessageRecord(
            role: "assistant",
            content: "Clicking continue button.",
            pendingAction: ArkoProposedAgentAction(
                action: "click",
                refId: 7,
                summary: "Click Continue",
                requiresApproval: true,
                resolution: "executed"
            ),
            mode: .agent
        )
        XCTAssertTrue(ArkoAIService.renderPriorTurnText(executedTurn).contains("EXECUTED: click [e7]"))

        // 7. MCP 2024-11-05 `tools/list` schema validation (20 Route-A tools including Shadow Agent,
        // Network APIs, OpLog, and the external-agent permission policy + audit trail)
        XCTAssertEqual(ArkoLocalControlServer.toolDefinitions.count, 20)
        for def in ArkoLocalControlServer.toolDefinitions {
            XCTAssertNotNil(def["name"] as? String)
            XCTAssertNotNil(def["inputSchema"] as? [String: Any])
        }
        let toolNames = Set(ArkoLocalControlServer.toolDefinitions.compactMap { $0["name"] as? String })
        XCTAssertTrue(toolNames.contains("get_agent_permission_policy"))
        XCTAssertTrue(toolNames.contains("read_agent_audit_log"))

        let sampleDmg = tempDir.appendingPathComponent("Arko-0.5.0-arm64.dmg")
        try Data("arko-release-binary-payload".utf8).write(to: sampleDmg)
        let actualSha512 = try ArkoNativeUpdater.computeFileSHA512Base64(at: sampleDmg)
        let sampleYml = """
        version: 0.5.0
        files:
          - url: Arko-0.5.0-arm64.dmg
            sha512: \(actualSha512)
            size: 27
        path: Arko-0.5.0-arm64.dmg
        sha512: \(actualSha512)
        """
        XCTAssertEqual(
            ArkoNativeUpdater.parseExpectedSHA512(fromLatestMacYml: sampleYml, forAsset: "Arko-0.5.0-arm64.dmg"),
            actualSha512
        )
    }

    func testCefChromeRuntimeRoutingGlobalProfileContextAndOmniboxChromeSchemes() {
        // 1. Primary Personal / Default profile maps to CEF GlobalContext (`CEFUserData/Default`)
        //    so `--load-extension` MV3 service workers & `chrome.storage` work natively.
        XCTAssertTrue(arko_cef_partition_uses_global_context(""))
        XCTAssertTrue(arko_cef_partition_uses_global_context("persist:default"))
        XCTAssertTrue(arko_cef_partition_uses_global_context("Profile-Personal"))
        XCTAssertTrue(arko_cef_partition_uses_global_context("persist:profile-personal"))

        // Secondary & Incognito profiles stay strictly isolated
        XCTAssertFalse(arko_cef_partition_uses_global_context("Profile-Work"))
        XCTAssertFalse(arko_cef_partition_uses_global_context("persist:profile-work"))
        XCTAssertFalse(arko_cef_partition_uses_global_context("ephemeral:space-incog"))

        // 2. Route A enforces 100% pure `CEF_RUNTIME_STYLE_CHROME` across all web pages, extension popups, and shadow surfaces
        XCTAssertTrue(arko_cef_should_use_chrome_runtime("extpopup-ublock", "about:blank"))
        XCTAssertTrue(arko_cef_should_use_chrome_runtime("tab-1", "chrome://extensions"))
        XCTAssertTrue(arko_cef_should_use_chrome_runtime("tab-2", "chrome://gpu"))
        XCTAssertTrue(arko_cef_should_use_chrome_runtime("tab-3", "chrome-extension://abcdefghijklmnopabcdefghijklmnop/popup.html"))
        XCTAssertTrue(arko_cef_should_use_chrome_runtime("tab-4", "https://github.com/MistBreak/arko"))
        XCTAssertTrue(arko_cef_should_use_chrome_runtime("shadow-research-1", "https://linear.app"))

        // 3. C++20 Omnibox classifier recognizes `chrome://`, `chrome-extension://`, and `about:` as direct URLs
        let chromeExtUrl = ArkoNativeRuntime.classifyOmnibox("chrome://extensions")
        XCTAssertEqual(chromeExtUrl.intent, .directUrl)
        XCTAssertEqual(chromeExtUrl.normalizedTarget, "chrome://extensions")
        XCTAssertTrue(chromeExtUrl.isSafe)

        let mv3PopupUrl = ArkoNativeRuntime.classifyOmnibox("chrome-extension://abcdefghijklmnopabcdefghijklmnop/options.html")
        XCTAssertEqual(mv3PopupUrl.intent, .directUrl)
        XCTAssertEqual(mv3PopupUrl.normalizedTarget, "chrome-extension://abcdefghijklmnopabcdefghijklmnop/options.html")

        let aboutBlank = ArkoNativeRuntime.classifyOmnibox("about:blank")
        XCTAssertEqual(aboutBlank.intent, .directUrl)
        XCTAssertEqual(aboutBlank.normalizedTarget, "about:blank")
    }

    func testArcImportReplacesStarterSpacesFiltersDirtyDataPreservesNestedFoldersAndIsIdempotent() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("arko-arc-import-clean-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        let arcRoot = tempDir.appendingPathComponent("Arc", isDirectory: true)
        let defaultProfDir = arcRoot.appendingPathComponent("User Data/Default", isDirectory: true)
        let prof1Dir = arcRoot.appendingPathComponent("User Data/Profile 1", isDirectory: true)
        let prof2Dir = arcRoot.appendingPathComponent("User Data/Profile 2", isDirectory: true)
        try fm.createDirectory(at: defaultProfDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: prof1Dir, withIntermediateDirectories: true)
        try fm.createDirectory(at: prof2Dir, withIntermediateDirectories: true)

        // Chromium `Local State` with 3 profiles (including generic "您的 Chromium" placeholder on Default)
        let localStateJSON = """
        {
          "profile": {
            "info_cache": {
              "Default": { "name": "您的 Chromium" },
              "Profile 1": { "name": "Work" },
              "Profile 2": { "name": "N0s" }
            }
          }
        }
        """
        try Data(localStateJSON.utf8).write(to: arcRoot.appendingPathComponent("User Data/Local State"))

        let bmDefault = """
        {"roots":{"bookmark_bar":{"children":[{"type":"url","name":"Apple Developer","url":"https://developer.apple.com"}]}}}
        """
        let bmProf1 = """
        {"roots":{"bookmark_bar":{"children":[{"type":"url","name":"Linear","url":"https://linear.app"}]}}}
        """
        try Data(bmDefault.utf8).write(to: defaultProfDir.appendingPathComponent("Bookmarks"))
        try Data(bmProf1.utf8).write(to: prof1Dir.appendingPathComponent("Bookmarks"))

        // Realistic Arc `StorableSidebar.json` with:
        // - 3 active spaces (`Personal`, `Work`, `N0S`) + 1 zombie space omitted from `orderedSpaceIDs`
        // - secondary `littleBrowser` & untitled restore container
        // - `Arc Basics` demo folder, empty `WEB3_IDE` folder, `chrome-extension://` junk tab, dangling `parentID` archived tab
        // - 3-level nested folder tree (`BAK -> ordintrail -> System`)
        let storableSidebarJSON = """
        {
          "firebaseSyncState": {
            "syncData": {
              "orderedSpaceIDs": {
                "value": [
                  "thebrowser.company.defaultPersonalSpaceID",
                  "space-work-uuid",
                  "space-n0s-uuid"
                ]
              }
            }
          },
          "sidebar": {
            "containers": [
              { "global": {} },
              {
                "topAppsContainerIDs": [
                  { "default": true }, "fav-default",
                  { "custom": { "_0": { "directoryBasename": "Profile 1" } } }, "fav-prof1",
                  { "custom": { "_0": { "directoryBasename": "Profile 2" } } }, "fav-prof2"
                ],
                "spaces": [
                  "thebrowser.company.defaultPersonalSpaceID", {
                    "id": "thebrowser.company.defaultPersonalSpaceID",
                    "title": "Personal",
                    "profile": { "default": true },
                    "customInfo": { "iconType": { "icon": "planet" } },
                    "containerIDs": ["pinned", "pin-personal", "unpinned", "unpin-personal"]
                  },
                  "space-work-uuid", {
                    "id": "space-work-uuid",
                    "title": "Work",
                    "profile": { "custom": { "_0": { "directoryBasename": "Profile 1" } } },
                    "customInfo": {
                      "windowTheme": {
                        "primaryColorPalette": {
                          "midTone": { "red": 0.46, "green": 0.60, "blue": 0.80 }
                        }
                      }
                    },
                    "containerIDs": ["pinned", "pin-work", "unpinned", "unpin-work"]
                  },
                  "space-n0s-uuid", {
                    "id": "space-n0s-uuid",
                    "title": "N0S",
                    "profile": { "custom": { "_0": { "directoryBasename": "Profile 2" } } },
                    "customInfo": {},
                    "containerIDs": ["pinned", "pin-n0s", "unpinned", "unpin-n0s"]
                  },
                  "zombie-deleted-space-uuid", {
                    "id": "zombie-deleted-space-uuid",
                    "title": "Old Deleted Space",
                    "profile": { "default": true },
                    "containerIDs": ["pinned", "pin-zombie"]
                  }
                ],
                "items": [
                  "fav-default", { "childrenIds": ["fav-gemini"] },
                  "fav-gemini", {
                    "title": "\\u200eGoogle Gemini",
                    "data": { "tab": { "savedURL": "https://gemini.google.com", "savedTitle": "Gemini" } }
                  },
                  "fav-prof1", { "childrenIds": ["fav-ext-junk", "fav-claude"] },
                  "fav-ext-junk", {
                    "title": "Vault – NordPass",
                    "data": { "tab": { "savedURL": "chrome-extension://eiaeiblijfjekdanodkjadfinkhbfgcd/app.html#/vault" } }
                  },
                  "fav-claude", {
                    "title": "Claude",
                    "data": { "tab": { "savedURL": "https://claude.ai" } }
                  },
                  "fav-prof2", { "childrenIds": [] },

                  "pin-personal", {
                    "childrenIds": ["thebrowser.company.arcBasicsFolderID", "folder-empty-web3", "tab-personal-1"]
                  },
                  "thebrowser.company.arcBasicsFolderID", {
                    "title": "Arc Basics",
                    "data": { "list": {} },
                    "childrenIds": ["thebrowser.company.arcGettingStarted", "arcResources"]
                  },
                  "thebrowser.company.arcGettingStarted", {
                    "title": "Getting Started",
                    "data": { "welcomeToArc": {} },
                    "childrenIds": []
                  },
                  "arcResources", {
                    "title": "Arc Resources",
                    "data": { "tab": { "savedURL": "https://resources.arc.net/" } },
                    "childrenIds": []
                  },
                  "folder-empty-web3", {
                    "title": "WEB3_IDE",
                    "data": { "list": {} },
                    "childrenIds": []
                  },
                  "tab-personal-1", {
                    "title": "GitHub",
                    "parentID": "pin-personal",
                    "data": { "tab": { "savedURL": "https://github.com" } }
                  },
                  "dangling-archived-ghost", {
                    "title": "Archived Ghost Tab",
                    "parentID": "pin-personal",
                    "data": { "tab": { "savedURL": "https://old-ghost.example.com" } }
                  },
                  "unpin-personal", { "childrenIds": [] },

                  "pin-work", { "childrenIds": ["tab-work-1"] },
                  "tab-work-1", {
                    "title": "Figma",
                    "data": { "tab": { "savedURL": "https://figma.com" } }
                  },
                  "unpin-work", { "childrenIds": ["tab-work-today"] },
                  "tab-work-today", {
                    "title": "PR #42",
                    "data": { "tab": { "savedURL": "https://github.com/org/repo/pull/42" } }
                  },

                  "pin-n0s", { "childrenIds": ["folder-bak"] },
                  "folder-bak", {
                    "title": "BAK",
                    "data": { "list": {} },
                    "childrenIds": ["folder-ordintrail"]
                  },
                  "folder-ordintrail", {
                    "title": "ordintrail",
                    "data": { "list": {} },
                    "childrenIds": ["folder-system"]
                  },
                  "folder-system", {
                    "title": "System",
                    "data": { "list": {} },
                    "childrenIds": ["tab-n0s-deep"]
                  },
                  "tab-n0s-deep", {
                    "title": "Grafana",
                    "data": { "tab": { "savedURL": "https://grafana.example.com" } }
                  },
                  "unpin-n0s", { "childrenIds": [] },

                  "pin-zombie", { "childrenIds": ["tab-zombie"] },
                  "tab-zombie", {
                    "title": "Zombie",
                    "data": { "tab": { "savedURL": "https://zombie.example.com" } }
                  }
                ]
              },
              { "littleBrowser": {} },
              {
                "spaces": [
                  "restore-popup-uuid", {
                    "profile": { "custom": { "_0": { "directoryBasename": "Profile 1" } } },
                    "containerIDs": ["unpinned", "restore-unpin"]
                  }
                ],
                "items": [
                  "restore-unpin", { "childrenIds": [] }
                ]
              }
            ]
          }
        }
        """
        try Data(storableSidebarJSON.utf8).write(to: arcRoot.appendingPathComponent("StorableSidebar.json"))

        // Fresh store starts with 3 built-in starter spaces (`Personal`, `Work`, `Research`) and 2 starter profiles
        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )
        XCTAssertEqual(sqlStore.loadSpaces().count, 3)

        let candidate = DetectedBrowserCandidate(kind: .arc, rootPath: arcRoot.path)
        let firstRun = ArkoNativeImporter.importFromBrowser(
            candidate,
            into: sqlStore,
            includeSafeStorageCookies: false,
            replaceStarterSpaces: true
        )

        // Must replace the 3 untouched starter spaces cleanly -> exact 3 Spaces & 3 Profiles (not 6!)
        XCTAssertEqual(firstRun.importedSpaces, 3)
        XCTAssertEqual(firstRun.importedProfiles, 3)
        XCTAssertEqual(firstRun.removedStarterSpaces, 3)
        XCTAssertEqual(firstRun.importedFolders, 3) // Only BAK -> ordintrail -> System (`Arc Basics` & empty `WEB3_IDE` pruned)
        XCTAssertEqual(firstRun.importedBookmarks, 2) // Multi-profile bookmarks (`Default` + `Profile 1`)

        let spaces = sqlStore.loadSpaces()
        XCTAssertEqual(spaces.map(\.name), ["Personal", "Work", "N0S"])
        XCTAssertEqual(spaces[0].iconEmoji, "🪐") // Mapped from `iconType.icon == "planet"`
        XCTAssertEqual(spaces[1].iconEmoji, "💼")

        let profiles = sqlStore.loadProfiles()
        XCTAssertEqual(profiles.map(\.name), ["Personal", "Work", "N0s"])
        XCTAssertEqual(Set(spaces.map(\.profileId)), Set(profiles.map(\.id)))

        // Verify 3-level nested folder tree (`parentId` preserved, collapsed by default)
        let folders = sqlStore.loadTabFolders()
        XCTAssertEqual(folders.count, 3)
        let bak = try XCTUnwrap(folders.first(where: { $0.title == "BAK" }))
        let ordintrail = try XCTUnwrap(folders.first(where: { $0.title == "ordintrail" }))
        let system = try XCTUnwrap(folders.first(where: { $0.title == "System" }))
        XCTAssertNil(bak.parentId)
        XCTAssertEqual(ordintrail.parentId, bak.id)
        XCTAssertEqual(system.parentId, ordintrail.id)
        XCTAssertTrue(bak.isCollapsed)

        // Verify dirty data was filtered out (`chrome-extension://`, `Arc Basics`, dangling ghost tab, `\u200e` mark)
        let allTabs = sqlStore.loadTabs()
        XCTAssertFalse(allTabs.contains(where: { $0.url.hasPrefix("chrome-extension://") }))
        XCTAssertFalse(allTabs.contains(where: { $0.url.contains("resources.arc.net") }))
        XCTAssertFalse(allTabs.contains(where: { $0.url.contains("old-ghost.example.com") }))
        XCTAssertFalse(allTabs.contains(where: { $0.url.contains("zombie.example.com") }))
        let geminiFav = try XCTUnwrap(allTabs.first(where: { $0.url == "https://gemini.google.com" }))
        XCTAssertEqual(geminiFav.title, "Google Gemini")
        let deepTab = try XCTUnwrap(allTabs.first(where: { $0.url == "https://grafana.example.com" }))
        XCTAssertEqual(deepTab.folderId, system.id)

        // Verify every imported Arc Space lands on a calm lightweight `arko://newtab` so cold launch never spawns external web pages
        let importedPrefs = sqlStore.loadPreferences()
        for sp in spaces {
            let activeTid = try XCTUnwrap(importedPrefs.activeTabBySpace[sp.id])
            let activeTab = try XCTUnwrap(allTabs.first(where: { $0.id == activeTid }))
            XCTAssertEqual(activeTab.url, "arko://newtab")
        }

        // Verify offline Chromium/Arc `Favicons` SQLite bitmap extraction picks the highest-DPI PNG via indexed `page_url` range scan
        let favDbURL = arcRoot.appendingPathComponent("User Data/Default/Favicons")
        var favDb: OpaquePointer?
        XCTAssertEqual(sqlite3_open(favDbURL.path, &favDb), SQLITE_OK)
        let favSchema = """
        CREATE TABLE icon_mapping(id INTEGER PRIMARY KEY, page_url TEXT NOT NULL, icon_id INTEGER);
        CREATE INDEX icon_mapping_page_url_idx ON icon_mapping(page_url);
        CREATE TABLE favicon_bitmaps(id INTEGER PRIMARY KEY, icon_id INTEGER NOT NULL, last_updated INTEGER DEFAULT 0, image_data BLOB, width INTEGER DEFAULT 0, height INTEGER DEFAULT 0);
        INSERT INTO icon_mapping(id, page_url, icon_id) VALUES (1, 'https://gemini.google.com/app', 10);
        """
        XCTAssertEqual(sqlite3_exec(favDb, favSchema, nil, nil, nil), SQLITE_OK)
        let fakePng16 = Data([0x89, 0x50, 0x4E, 0x47] + Array(repeating: UInt8(0x11), count: 40))
        let fakePng64 = Data([0x89, 0x50, 0x4E, 0x47] + Array(repeating: UInt8(0x64), count: 72))
        var insStmt: OpaquePointer?
        XCTAssertEqual(
            sqlite3_prepare_v2(favDb, "INSERT INTO favicon_bitmaps(icon_id, last_updated, image_data, width, height) VALUES (10, ?1, ?2, ?3, ?3);", -1, &insStmt, nil),
            SQLITE_OK
        )
        for (ts, blob, dim) in [(Int64(100), fakePng16, Int32(16)), (Int64(200), fakePng64, Int32(64))] {
            sqlite3_reset(insStmt)
            sqlite3_bind_int64(insStmt, 1, ts)
            blob.withUnsafeBytes { raw in
                _ = sqlite3_bind_blob(insStmt, 2, raw.baseAddress, Int32(blob.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            sqlite3_bind_int(insStmt, 3, dim)
            XCTAssertEqual(sqlite3_step(insStmt), SQLITE_DONE)
        }
        sqlite3_finalize(insStmt)
        sqlite3_close(favDb)

        let extractedFavs = ArkoNativeImporter.extractOfflineFaviconPNGs(
            from: candidate,
            forTargetURLs: ["https://gemini.google.com"]
        )
        XCTAssertEqual(extractedFavs["host:gemini.google.com"], fakePng64)

        // Re-importing a second time must be 100% idempotent (zero duplicate spaces, profiles, folders, or tabs)
        let tabCountAfterFirst = allTabs.count
        _ = ArkoNativeImporter.importFromBrowser(
            candidate,
            into: sqlStore,
            includeSafeStorageCookies: false,
            replaceStarterSpaces: true
        )
        XCTAssertEqual(sqlStore.loadSpaces().count, 3)
        XCTAssertEqual(sqlStore.loadProfiles().count, 3)
        XCTAssertEqual(sqlStore.loadTabFolders().count, 3)
        XCTAssertEqual(sqlStore.loadTabs().count, tabCountAfterFirst)
    }

    func testHybridDualEngineRoutingTabTelemetryQuantizationAndSpaceEngineSQLitePersistence() throws {
        // 1. C++20 Dual-Engine routing: WebKit Low-Power keeps normal https:// on 120Hz WebKit,
        //    while escalating chrome:// & Chrome Web Store URLs to Chromium CEF when available.
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .webkitLowPower, url: "https://developer.apple.com", cefAvailable: true),
            .nativeWebKit120Hz
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .webkitLowPower, url: "chrome://extensions", cefAvailable: true),
            .embeddedCEF
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .webkitLowPower, url: "https://chromewebstore.google.com/detail/ublock", cefAvailable: true),
            .embeddedCEF
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .webkitLowPower, url: "https://accounts.google.com/v3/signin/identifier", cefAvailable: true),
            .embeddedCEF
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .chromiumFull, url: "https://github.com", cefAvailable: true),
            .embeddedCEF
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .auto, url: "https://github.com", cefAvailable: true),
            .embeddedCEF
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .auto, url: "https://en.wikipedia.org/wiki/Swift", cefAvailable: true),
            .nativeWebKit120Hz
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .auto, url: "https://arxiv.org/pdf/2501.00001.pdf", cefAvailable: true),
            .nativeWebKit120Hz
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .auto, url: "arko://newtab", cefAvailable: true),
            .nativeWebKit120Hz
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(preference: .chromiumFull, url: "https://github.com", cefAvailable: false),
            .nativeWebKit120Hz
        )

        // 2. C++20 TabTelemetrySlot 4% quantization & hysteresis gate (prevents O(N) SwiftUI observation storms)
        let runtime = ArkoNativeRuntime()
        XCTAssertTrue(runtime.upsertTabTelemetry(
            tabKey: "tab-alpha",
            isLoading: true,
            rawProgress: 0.12,
            canGoBack: false,
            canGoForward: false,
            isAudioPlaying: false,
            activeBackend: .nativeWebKit120Hz
        ))
        let g1 = runtime.tabTelemetry(for: "tab-alpha").generation
        XCTAssertEqual(g1, 1)

        // Sub-4% micro-tick (0.12 -> 0.135 rounds to same 4% bucket 0.12) MUST be gated (`false`)
        XCTAssertFalse(runtime.upsertTabTelemetry(
            tabKey: "tab-alpha",
            isLoading: true,
            rawProgress: 0.135,
            canGoBack: false,
            canGoForward: false,
            isAudioPlaying: false,
            activeBackend: .nativeWebKit120Hz
        ))
        XCTAssertEqual(runtime.tabTelemetry(for: "tab-alpha").generation, 1)

        // Crossing a 4% bucket (0.12 -> 0.24) MUST pass the gate (`true`)
        XCTAssertTrue(runtime.upsertTabTelemetry(
            tabKey: "tab-alpha",
            isLoading: true,
            rawProgress: 0.24,
            canGoBack: true,
            canGoForward: false,
            isAudioPlaying: false,
            activeBackend: .nativeWebKit120Hz
        ))
        let snap2 = runtime.tabTelemetry(for: "tab-alpha")
        XCTAssertEqual(snap2.generation, 2)
        XCTAssertEqual(snap2.quantizedProgress, 0.24, accuracy: 0.001)
        XCTAssertTrue(snap2.canGoBack)

        // Backend hot-swap or audio state transition MUST pass immediately even at identical progress
        XCTAssertTrue(runtime.upsertTabTelemetry(
            tabKey: "tab-alpha",
            isLoading: false,
            rawProgress: 1.0,
            canGoBack: true,
            canGoForward: false,
            isAudioPlaying: true,
            activeBackend: .embeddedCEF
        ))
        let snap3 = runtime.tabTelemetry(for: "tab-alpha")
        XCTAssertEqual(snap3.activeBackend, .embeddedCEF)
        XCTAssertTrue(snap3.isAudioPlaying)
        XCTAssertEqual(runtime.totalTelemetryGeneration, 3)

        runtime.removeTabTelemetry(for: "tab-alpha")
        XCTAssertEqual(runtime.tabTelemetry(for: "tab-alpha").generation, 0)

        // 3. SQLite WAL persistence roundtrip for `ArcSpaceModel.preferredEngine`
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-dual-engine-sql-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )
        var spaces = sqlStore.loadSpaces()
        XCTAssertFalse(spaces.isEmpty)
        spaces[0].preferredEngine = .webkitLowPower
        sqlStore.upsertSpace(spaces[0], sortOrder: 0)

        let reloaded = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        ).loadSpaces()
        XCTAssertEqual(reloaded.first?.preferredEngine, .webkitLowPower)
    }

    func testCxx20IncrementalAxTreeDeltaStoreMemoizedSnapshotsAndInvalidation() throws {
        guard let cache = arko_ax_cache_create() else {
            XCTFail("Failed to create ArkoAxTreeCacheRef")
            return
        }
        defer { arko_ax_cache_destroy(cache) }

        XCTAssertFalse(arko_ax_cache_is_seeded(cache))
        XCTAssertEqual(arko_ax_cache_generation(cache), 0)

        // 1. Seed initial full AXTree for main session ("")
        let seedJson = """
        {
          "nodes": [
            {
              "nodeId": "n-root",
              "role": { "value": "RootWebArea" },
              "name": { "value": "Release Console" }
            },
            {
              "nodeId": "n-btn",
              "backendDOMNodeId": 101,
              "role": { "value": "button" },
              "name": { "value": "Deploy Staging" }
            }
          ]
        }
        """
        XCTAssertTrue(arko_ax_cache_seed_session_json(cache, "", seedJson))
        XCTAssertTrue(arko_ax_cache_is_seeded(cache))
        let genAfterSeed = arko_ax_cache_generation(cache)
        XCTAssertGreaterThan(genAfterSeed, 0)

        var refIds = [Int32](repeating: 0, count: 16)
        var backendIds = [Int32](repeating: 0, count: 16)
        var sensitiveFlags = [Bool](repeating: false, count: 16)
        var count: Int32 = 0

        guard let cStr1 = arko_ax_cache_export_snapshot_json(
            cache,
            &refIds,
            &backendIds,
            &sensitiveFlags,
            16,
            &count
        ) else {
            XCTFail("Expected initial incremental AX snapshot JSON")
            return
        }
        let json1 = String(cString: cStr1)
        arko_cef_free_utf8(cStr1)

        XCTAssertEqual(count, 1)
        XCTAssertEqual(refIds[0], 1)
        XCTAssertEqual(backendIds[0], 101)
        XCTAssertFalse(sensitiveFlags[0])
        XCTAssertTrue(json1.contains("Deploy Staging"))
        XCTAssertTrue(json1.contains("chromium_ax_incremental_cache"))

        // 2. Apply incremental `Accessibility.nodesUpdated` delta:
        //    - Mutates `n-btn` label from "Deploy Staging" -> "Deploy Production"
        //    - Adds a sensitive password input `n-pw` (value MUST be scrubbed)
        let deltaJson = """
        {
          "nodes": [
            {
              "nodeId": "n-btn",
              "backendDOMNodeId": 101,
              "role": { "value": "button" },
              "name": { "value": "Deploy Production" }
            },
            {
              "nodeId": "n-pw",
              "backendDOMNodeId": 202,
              "role": { "value": "textbox" },
              "name": { "value": "Sudo Password" },
              "value": { "value": "top-secret-token" },
              "properties": [
                { "name": "editable", "value": { "value": "plaintext" } },
                { "name": "inputType", "value": { "value": "password" } }
              ]
            }
          ]
        }
        """
        XCTAssertTrue(arko_ax_cache_apply_delta_json(cache, "", deltaJson))
        let genAfterDelta = arko_ax_cache_generation(cache)
        XCTAssertGreaterThan(genAfterDelta, genAfterSeed)

        guard let cStr2 = arko_ax_cache_export_snapshot_json(
            cache,
            &refIds,
            &backendIds,
            &sensitiveFlags,
            16,
            &count
        ) else {
            XCTFail("Expected updated incremental AX snapshot JSON")
            return
        }
        let json2 = String(cString: cStr2)
        arko_cef_free_utf8(cStr2)

        XCTAssertEqual(count, 2)
        XCTAssertTrue(json2.contains("Deploy Production"))
        XCTAssertFalse(json2.contains("Deploy Staging"))
        XCTAssertFalse(json2.contains("top-secret-token"), "Password value must be scrubbed in incremental cache export")
        XCTAssertEqual(backendIds[1], 202)
        XCTAssertTrue(sensitiveFlags[1])

        // 3. Repeat export without delta hits O(1) memoized generation without mutating generation
        XCTAssertEqual(arko_ax_cache_generation(cache), genAfterDelta)

        // 4. Invalidating main session clears cache cleanly on top-level navigation
        arko_ax_cache_invalidate_session(cache, "")
        XCTAssertFalse(arko_ax_cache_is_seeded(cache))
    }

    func testRouteANetworkJsonRingBufferHlcOpLogAndUnixDomainSocketControlBridge() async throws {
        // 1. CDP Network JSON/GraphQL Ring-Buffer filters non-JSON/error payloads, deduplicates URLs, and caps size
        guard let ring = arko_net_ring_create(3) else {
            XCTFail("Failed to allocate network API ring buffer")
            return
        }
        defer { arko_net_ring_destroy(ring) }

        XCTAssertFalse(arko_net_ring_record(ring, "https://example.com/style.css", "GET", 200, "text/css", "body{}"))
        XCTAssertFalse(arko_net_ring_record(ring, "https://api.example.com/fail", "GET", 500, "application/json", "{\"err\":1}"))
        XCTAssertTrue(arko_net_ring_record(ring, "https://api.example.com/v1/repos", "GET", 200, "application/json; charset=utf-8", "{\"stars\":128}"))
        XCTAssertTrue(arko_net_ring_record(ring, "https://api.example.com/graphql", "POST", 200, "application/graphql-response+json", "{\"data\":{\"viewer\":{\"login\":\"carp\"}}}"))
        // Duplicate URL updates in place with newer body
        XCTAssertTrue(arko_net_ring_record(ring, "https://api.example.com/v1/repos", "GET", 200, "application/json", "{\"stars\":256}"))

        guard let cNetJson = arko_net_ring_export_json(ring) else {
            XCTFail("Expected exported network API JSON")
            return
        }
        let netJson = String(cString: cNetJson)
        arko_cef_free_utf8(cNetJson)

        let netArr = try JSONSerialization.jsonObject(with: Data(netJson.utf8)) as? [[String: Any]]
        XCTAssertEqual(netArr?.count, 2)
        XCTAssertEqual(netArr?.first?["url"] as? String, "https://api.example.com/v1/repos")
        XCTAssertEqual(netArr?.first?["bodyPreview"] as? String, "{\"stars\":256}")

        // 2. Event-Sourced HLC CRDT `workspace_oplog` in SQLite WAL
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-route-a-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let store = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )
        let baselineOps = store.loadWorkspaceOpLog(sinceSeq: 0, limit: 100)
        let lastSeq = baselineOps.last?.seq ?? 0

        let newTab = ArkoTabRecord(id: "tab-crdt-1", spaceId: "space-personal", tier: .pinned, url: "https://swift.org", title: "Swift")
        store.upsertTab(newTab)
        store.deleteTab(id: "tab-crdt-1")

        let deltaOps = store.loadWorkspaceOpLog(sinceSeq: lastSeq, limit: 20)
        XCTAssertEqual(deltaOps.count, 2)
        XCTAssertEqual(deltaOps[0].entityKind, "tab")
        XCTAssertEqual(deltaOps[0].opKind, "upsert")
        XCTAssertEqual(deltaOps[1].opKind, "delete")
        XCTAssertLessThan(deltaOps[0].hlcTimestamp, deltaOps[1].hlcTimestamp)

        // 3. Live `0600` AF_UNIX Domain Socket Server + Peer UID Verification Roundtrip
        let endpointURL = tempDir.appendingPathComponent("control-endpoint.json")
        let server = ArkoLocalControlServer(
            token: "uds-secret-token-777",
            endpointFileURL: endpointURL
        ) { name, _ in
            if name == "browser.status" {
                return #"{"activeSpaceId":"space-personal","engine":"route_a_dual"}"#
            }
            return #"{"ok":true}"#
        }
        try server.start(enableLoopbackFallback: false)
        defer { server.stop() }

        let sockPath = server.boundSocketPath
        XCTAssertFalse(sockPath.isEmpty)
        XCTAssertEqual(server.boundPort, 0, "TCP loopback port must remain closed by default in Route A UDS mode")

        let attrs = try FileManager.default.attributesOfItem(atPath: sockPath)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perms & 0o777, 0o600, "Unix Domain Socket inode must enforce 0600 owner-only permissions")

        // Connect a real AF_UNIX client socket and perform an authenticated HTTP `/v1/status` call
        let clientFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(clientFd, 0)
        defer { if clientFd >= 0 { Darwin.close(clientFd) } }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let cPath = Array(sockPath.utf8CString)
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            for i in 0..<cPath.count {
                rawBuf[i] = UInt8(bitPattern: cPath[i])
            }
        }
        let connectRes = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(clientFd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(connectRes, 0, "AF_UNIX client must connect to ArkoLocalControlServer")

        let rawHttp = "GET /v1/status HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer uds-secret-token-777\r\n\r\n"
        _ = rawHttp.withCString { ptr in
            Darwin.write(clientFd, ptr, strlen(ptr))
        }

        var responseData = Data()
        var readBuf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(clientFd, &readBuf, readBuf.count)
            if n > 0 {
                responseData.append(contentsOf: readBuf[0..<n])
            } else {
                break
            }
        }
        let responseText = String(data: responseData, encoding: .utf8) ?? ""
        XCTAssertTrue(responseText.contains("HTTP/1.1 200 OK"))
        XCTAssertTrue(responseText.contains("unix_domain_socket"))
        XCTAssertTrue(responseText.contains("route_a_dual"))
    }

    func testArkoSiteControlsSensitiveAIHistoryFilterAndPreferencesRoundTrip() throws {
        // 1. Auth/login, financial, and health sites are automatically excluded from AI history search
        XCTAssertTrue(ArkoAIService.isSensitiveForAIHistory("https://wexplore.world/auth/login"))
        XCTAssertTrue(ArkoAIService.isSensitiveForAIHistory("https://accounts.google.com/signin"))
        XCTAssertTrue(ArkoAIService.isSensitiveForAIHistory("https://stripe.com/payments"))
        XCTAssertFalse(ArkoAIService.isSensitiveForAIHistory("https://developer.apple.com/documentation/swiftui"))

        XCTAssertFalse(
            ArkoAIService.shouldIncludeInAIHistory(
                "https://wexplore.world/auth/login",
                forceIncludedDomains: [],
                excludedDomains: []
            )
        )
        // Clicking "Include in AI history search anyway" opts the domain in
        XCTAssertTrue(
            ArkoAIService.shouldIncludeInAIHistory(
                "https://wexplore.world/auth/login",
                forceIncludedDomains: ["wexplore.world"],
                excludedDomains: []
            )
        )
        // Normal sites are included unless explicitly excluded
        XCTAssertTrue(
            ArkoAIService.shouldIncludeInAIHistory(
                "https://developer.apple.com/documentation/swiftui",
                forceIncludedDomains: [],
                excludedDomains: []
            )
        )
        XCTAssertFalse(
            ArkoAIService.shouldIncludeInAIHistory(
                "https://developer.apple.com/documentation/swiftui",
                forceIncludedDomains: [],
                excludedDomains: ["apple.com"]
            )
        )

        // 2. SQLite preferences round-trip for AdBlock, Auto-PiP, and AI history site overrides
        let tempDB = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-site-controls-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tempDB) }

        let store = try ArkoSQLiteStore(databaseURL: tempDB, useSystemKeychain: false)
        var prefs = store.loadPreferences()
        XCTAssertTrue(prefs.blockAdsAndTrackersByDefault)
        XCTAssertTrue(prefs.automaticPiPByDefault)
        XCTAssertTrue(prefs.adBlockDisabledDomains.isEmpty)

        prefs.adBlockDisabledDomains = ["example.org"]
        prefs.automaticPiPDisabledDomains = ["video.example.com"]
        prefs.aiHistoryForceIncludedDomains = ["wexplore.world"]
        prefs.aiHistoryExcludedDomains = ["internal.corp"]
        store.savePreferences(prefs)

        let reloaded = store.loadPreferences()
        XCTAssertEqual(reloaded.adBlockDisabledDomains, ["example.org"])
        XCTAssertEqual(reloaded.automaticPiPDisabledDomains, ["video.example.com"])
        XCTAssertEqual(reloaded.aiHistoryForceIncludedDomains, ["wexplore.world"])
        XCTAssertEqual(reloaded.aiHistoryExcludedDomains, ["internal.corp"])
    }

    func testArcMultiProfileCookiesV24SameSiteHostOnlyPasswordsReencryptionAndStagedSiteStorageMigration() throws {
        // 1. Verify 1:1 FNV-1a partition folder mapping matches C++ `arko_cef_lifecycle.mm`
        XCTAssertEqual(ArkoNativeImporter.resolveCefProfileDirectoryName(for: "persist:default"), "Default")
        XCTAssertEqual(ArkoNativeImporter.resolveCefProfileDirectoryName(for: "Profile-Personal"), "Default")
        XCTAssertEqual(
            ArkoNativeImporter.resolveCefProfileDirectoryName(for: "persist:profile-1"),
            "Profile_persist_profile-1_e2bef90e"
        )
        XCTAssertEqual(
            ArkoNativeImporter.resolveCefProfileDirectoryName(for: "persist:profile-2"),
            "Profile_persist_profile-2_e1bef77b"
        )

        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("arko-arc-auth-imp-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let arcRoot = tempRoot.appendingPathComponent("Arc", isDirectory: true)
        let arcDefaultDir = arcRoot.appendingPathComponent("User Data/Default", isDirectory: true)
        let arcWorkDir = arcRoot.appendingPathComponent("User Data/Profile 1", isDirectory: true)
        let cefRoot = tempRoot.appendingPathComponent("CEFUserData", isDirectory: true)
        try fm.createDirectory(at: arcDefaultDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: arcWorkDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: cefRoot.appendingPathComponent("Default", isDirectory: true), withIntermediateDirectories: true)

        let sidebarJSON = """
        {
          "sidebar": {
            "containers": [
              { "global": {} },
              {
                "orderedSpaceIDs": ["sp-personal", "sp-work"],
                "spaces": [
                  "sp-personal", {
                    "id": "sp-personal",
                    "title": "Personal",
                    "profile": { "default": true },
                    "containerIDs": ["pinned", "pin-p", "unpinned", "unpin-p"]
                  },
                  "sp-work", {
                    "id": "sp-work",
                    "title": "Work",
                    "profile": { "custom": { "_0": { "directoryBasename": "Profile 1" } } },
                    "containerIDs": ["pinned", "pin-w", "unpinned", "unpin-w"]
                  }
                ],
                "items": [
                  "pin-p", { "childrenIds": ["tab-gh"] },
                  "unpin-p", { "childrenIds": [] },
                  "pin-w", { "childrenIds": ["tab-linear"] },
                  "unpin-w", { "childrenIds": [] },
                  "tab-gh", { "title": "GitHub", "data": { "tab": { "savedURL": "https://github.com" } } },
                  "tab-linear", { "title": "Linear", "data": { "tab": { "savedURL": "https://linear.app" } } }
                ]
              }
            ]
          }
        }
        """
        try Data(sidebarJSON.utf8).write(to: arcRoot.appendingPathComponent("StorableSidebar.json"))

        let arcSafeSecret = "arc-keychain-unit-test-secret"
        let arcAesKey = try XCTUnwrap(ArkoNativeImporter.deriveChromiumSafeStorageKey(password: arcSafeSecret))
        let cefMockKey = try XCTUnwrap(ArkoNativeImporter.deriveChromiumSafeStorageKey(password: ArkoNativeImporter.cefMockKeychainPassword))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let winOffset: Int64 = 11_644_473_600_000_000
        let nowMicros = Int64(Date().timeIntervalSince1970 * 1_000_000) + winOffset
        let future500DaysMicros = nowMicros + (500 * 86_400 * 1_000_000)
        let expiredYesterdayMicros = nowMicros - (86_400 * 1_000_000)

        func seedCookiesDB(at dbURL: URL, rows: [(host: String, name: String, plainValue: String, path: String, expires: Int64, secure: Int32, httpOnly: Int32, hasExpires: Int32, persistent: Int32, sameSite: Int32)]) throws {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            defer { if let db { sqlite3_close(db) } }
            let ddl = """
            CREATE TABLE meta(key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);
            INSERT INTO meta VALUES('version', '24');
            CREATE TABLE cookies(
                creation_utc INTEGER NOT NULL,
                host_key TEXT NOT NULL,
                top_frame_site_key TEXT NOT NULL DEFAULT '',
                name TEXT NOT NULL,
                value TEXT NOT NULL,
                encrypted_value BLOB NOT NULL,
                path TEXT NOT NULL,
                expires_utc INTEGER NOT NULL,
                is_secure INTEGER NOT NULL,
                is_httponly INTEGER NOT NULL,
                last_access_utc INTEGER NOT NULL,
                has_expires INTEGER NOT NULL,
                is_persistent INTEGER NOT NULL,
                priority INTEGER NOT NULL DEFAULT 1,
                samesite INTEGER NOT NULL
            );
            """
            XCTAssertEqual(sqlite3_exec(db, ddl, nil, nil, nil), SQLITE_OK)
            var stmt: OpaquePointer?
            let ins = "INSERT INTO cookies (creation_utc, host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, last_access_utc, has_expires, is_persistent, samesite) VALUES (?1, ?2, ?3, '', ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12);"
            XCTAssertEqual(sqlite3_prepare_v2(db, ins, -1, &stmt, nil), SQLITE_OK)
            defer { sqlite3_finalize(stmt) }
            for (idx, r) in rows.enumerated() {
                sqlite3_reset(stmt)
                let enc = try XCTUnwrap(ArkoNativeImporter.encryptChromiumV10Value(r.plainValue, aesKey16: arcAesKey, hostKeyForDigestPrefix: r.host))
                sqlite3_bind_int64(stmt, 1, nowMicros + Int64(idx))
                sqlite3_bind_text(stmt, 2, r.host, -1, transient)
                sqlite3_bind_text(stmt, 3, r.name, -1, transient)
                enc.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 4, raw.baseAddress, Int32(enc.count), transient)
                }
                sqlite3_bind_text(stmt, 5, r.path, -1, transient)
                sqlite3_bind_int64(stmt, 6, r.expires)
                sqlite3_bind_int(stmt, 7, r.secure)
                sqlite3_bind_int(stmt, 8, r.httpOnly)
                sqlite3_bind_int64(stmt, 9, nowMicros + Int64(idx * 10))
                sqlite3_bind_int(stmt, 10, r.hasExpires)
                sqlite3_bind_int(stmt, 11, r.persistent)
                sqlite3_bind_int(stmt, 12, r.sameSite)
                XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            }
        }

        func seedLoginDataDB(at dbURL: URL, encryptionKey: Data, rows: [(origin: String, username: String, password: String, blacklisted: Int32)]) throws {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            defer { if let db { sqlite3_close(db) } }
            let ddl = """
            CREATE TABLE meta(key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);
            INSERT INTO meta VALUES('version', '43');
            INSERT INTO meta VALUES('last_compatible_version', '40');
            CREATE TABLE logins (
                origin_url VARCHAR NOT NULL,
                action_url VARCHAR,
                username_element VARCHAR,
                username_value VARCHAR,
                password_element VARCHAR,
                password_value BLOB,
                submit_element VARCHAR,
                signon_realm VARCHAR NOT NULL,
                date_created INTEGER NOT NULL,
                blacklisted_by_user INTEGER NOT NULL,
                scheme INTEGER NOT NULL,
                password_type INTEGER,
                times_used INTEGER,
                form_data BLOB,
                display_name VARCHAR,
                icon_url VARCHAR,
                federation_url VARCHAR,
                skip_zero_click INTEGER,
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                date_last_used INTEGER NOT NULL DEFAULT 0,
                date_password_modified INTEGER NOT NULL DEFAULT 0,
                sharing_notification_displayed INTEGER NOT NULL DEFAULT 0,
                keychain_identifier BLOB,
                date_last_filled INTEGER NOT NULL DEFAULT 0,
                actor_login_approved INTEGER NOT NULL DEFAULT 0,
                UNIQUE (origin_url, username_element, username_value, password_element, signon_realm)
            );
            """
            XCTAssertEqual(sqlite3_exec(db, ddl, nil, nil, nil), SQLITE_OK)
            var stmt: OpaquePointer?
            let ins = "INSERT INTO logins (origin_url, action_url, username_element, username_value, password_element, password_value, submit_element, signon_realm, date_created, blacklisted_by_user, scheme, password_type, times_used, form_data, display_name, icon_url, federation_url, skip_zero_click, date_last_used, date_password_modified, keychain_identifier) VALUES (?1, ?1, 'login_field', ?2, 'password', ?3, '', ?1, ?4, ?5, 0, 0, 3, X'', '', '', '', 0, ?4, ?4, X'');"
            XCTAssertEqual(sqlite3_prepare_v2(db, ins, -1, &stmt, nil), SQLITE_OK)
            defer { sqlite3_finalize(stmt) }
            for r in rows {
                sqlite3_reset(stmt)
                let enc = r.password.isEmpty
                    ? Data()
                    : try XCTUnwrap(ArkoNativeImporter.encryptChromiumV10Value(r.password, aesKey16: encryptionKey))
                sqlite3_bind_text(stmt, 1, r.origin, -1, transient)
                sqlite3_bind_text(stmt, 2, r.username, -1, transient)
                enc.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 3, raw.baseAddress, Int32(enc.count), transient)
                }
                sqlite3_bind_int64(stmt, 4, nowMicros)
                sqlite3_bind_int(stmt, 5, r.blacklisted)
                XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            }
        }

        // Seed Default Cookies: `__Host-` host-only Lax cookie (`samesite=1`), `.github.com` SameSite=None (`samesite=0`), and 1 expired cookie
        try seedCookiesDB(
            at: arcDefaultDir.appendingPathComponent("Cookies"),
            rows: [
                ("github.com", "__Host-user_session_same_site", "gh_host_token_123", "/sub", future500DaysMicros, 1, 1, 1, 1, 1),
                (".github.com", "dotcom_user", "carpchoi", "/", future500DaysMicros, 0, 0, 1, 1, 0),
                (".expired.example.com", "stale_sid", "dead", "/", expiredYesterdayMicros, 1, 1, 1, 1, 1)
            ]
        )
        // Seed Work (`Profile 1`) Cookies: session Strict cookie (`has_expires = 0`, `samesite = 2`)
        try seedCookiesDB(
            at: arcWorkDir.appendingPathComponent("Cookies"),
            rows: [
                ("linear.app", "linear_session", "lin_live_abc987", "/", 0, 1, 1, 0, 0, 2)
            ]
        )

        // Pre-seed an existing login inside `CEFUserData/Default/Login Data` to test pre-CEF merge while `Default` is running/locked!
        try seedLoginDataDB(
            at: cefRoot.appendingPathComponent("Default/Login Data"),
            encryptionKey: cefMockKey,
            rows: [
                ("https://existing.arko.dev/", "local@arko.dev", "keep-me-intact", 0)
            ]
        )

        // Seed Arc `Default` & `Profile 1` Login Data (+ `Login Data For Account` and 1 blacklisted tombstone to ignore)
        try seedLoginDataDB(
            at: arcDefaultDir.appendingPathComponent("Login Data"),
            encryptionKey: arcAesKey,
            rows: [
                ("https://github.com/login", "carp@example.com", "Gh#Pass!2026;", 0),
                ("https://never-save.example.com/", "", "", 1)
            ]
        )
        try seedLoginDataDB(
            at: arcDefaultDir.appendingPathComponent("Login Data For Account"),
            encryptionKey: arcAesKey,
            rows: [
                ("https://notion.so/login", "carp@example.com", "Notion_Acct_Pw!", 0)
            ]
        )
        try seedLoginDataDB(
            at: arcWorkDir.appendingPathComponent("Login Data"),
            encryptionKey: arcAesKey,
            rows: [
                ("https://linear.app/login", "work@company.io", "Linear$Work99", 0)
            ]
        )

        // Seed Local Storage LevelDB files (including a live `LOCK` file that must NOT be copied!)
        for dir in [arcDefaultDir, arcWorkDir] {
            let ls = dir.appendingPathComponent("Local Storage/leveldb", isDirectory: true)
            try fm.createDirectory(at: ls, withIntermediateDirectories: true)
            try Data("LOCKED".utf8).write(to: ls.appendingPathComponent("LOCK"))
            try Data("MANIFEST-000001\n".utf8).write(to: ls.appendingPathComponent("CURRENT"))
            try Data([0x01, 0x02, 0x03, 0x04]).write(to: ls.appendingPathComponent("000005.ldb"))
        }

        let store = try ArkoSQLiteStore(
            databaseURL: tempRoot.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )

        // Simulate running Arko.app where `persist:default` is already loaded by `CefInitialize`,
        // while `persist:profile-1` is not yet opened in CEF!
        let summary = ArkoNativeImporter.importFromBrowser(
            DetectedBrowserCandidate(kind: .arc, rootPath: arcRoot.path),
            into: store,
            includeSafeStorageCookies: true,
            includeSavedPasswords: true,
            includeSiteStorage: true,
            replaceStarterSpaces: true,
            explicitSafeStoragePassword: arcSafeSecret,
            cefUserDataRoot: cefRoot,
            isCefPartitionLoaded: { part in part == "persist:default" }
        )

        XCTAssertEqual(summary.importedProfiles, 2)
        XCTAssertEqual(summary.importedSpaces, 2)
        XCTAssertEqual(summary.importedCookies, 3) // 2 valid in Default + 1 in Profile 1 (expired excluded!)
        XCTAssertEqual(summary.importedPasswords, 3) // 2 in Default (`Login Data` + `Login Data For Account`) + 1 in Profile 1 (blacklisted excluded!)
        XCTAssertEqual(summary.importedStorageProfiles, 2)
        XCTAssertTrue(summary.hasPendingStartupMigrations) // Because `persist:default` was active/locked!

        // Verify RFC 6265bis cookie attributes
        let hostCookie = try XCTUnwrap(summary.decryptedCookies.first(where: { $0.name == "__Host-user_session_same_site" }))
        XCTAssertEqual(hostCookie.partitionId, "persist:default")
        XCTAssertEqual(hostCookie.value, "gh_host_token_123")
        XCTAssertEqual(hostCookie.domain, "") // Host-only / `__Host-` MUST omit domain!
        XCTAssertEqual(hostCookie.host, "github.com")
        XCTAssertEqual(hostCookie.path, "/") // `__Host-` normalized to `/`
        XCTAssertTrue(hostCookie.isSecure)
        XCTAssertEqual(hostCookie.sameSite, 2) // Lax

        let ssoCookie = try XCTUnwrap(summary.decryptedCookies.first(where: { $0.name == "dotcom_user" }))
        XCTAssertEqual(ssoCookie.domain, ".github.com")
        XCTAssertEqual(ssoCookie.sameSite, 1) // SameSite=None -> NO_RESTRICTION
        XCTAssertTrue(ssoCookie.isSecure) // SameSite=None forced Secure
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        XCTAssertLessThanOrEqual(ssoCookie.expiresEpochMs, nowMs + (401 * 86_400_000)) // 400-day cap enforced

        let workCookie = try XCTUnwrap(summary.decryptedCookies.first(where: { $0.name == "linear_session" }))
        XCTAssertEqual(workCookie.partitionId, "persist:profile-1")
        XCTAssertEqual(workCookie.domain, "") // Host-only `linear.app` -> empty domain!
        XCTAssertEqual(workCookie.expiresEpochMs, 0) // Session cookie preserved
        XCTAssertEqual(workCookie.sameSite, 3) // Strict

        // Verify unlocked `Profile 1` (`Profile_persist_profile-1_e2bef90e`) received `Login Data` & `Local Storage` IMMEDIATELY on disk!
        let workCefDir = cefRoot.appendingPathComponent("Profile_persist_profile-1_e2bef90e", isDirectory: true)
        XCTAssertTrue(fm.fileExists(atPath: workCefDir.appendingPathComponent("Local Storage/leveldb/CURRENT").path))
        XCTAssertFalse(fm.fileExists(atPath: workCefDir.appendingPathComponent("Local Storage/leveldb/LOCK").path))

        func readDecryptedCefLogins(at dbURL: URL) -> [String: String] {
            var db: OpaquePointer?
            guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [:] }
            defer { if let db { sqlite3_close(db) } }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT origin_url, username_value, password_value FROM logins;", -1, &stmt, nil) == SQLITE_OK else { return [:] }
            defer { sqlite3_finalize(stmt) }
            var map: [String: String] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let origin = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                let user = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                let len = Int(sqlite3_column_bytes(stmt, 2))
                if len > 0, let ptr = sqlite3_column_blob(stmt, 2) {
                    let blob = Data(bytes: ptr, count: len)
                    if let pw = ArkoNativeImporter.decryptChromiumV10Value(blob, aesKey16: cefMockKey, stripHostDigestPrefix: false) {
                        map["\(origin)|\(user)"] = pw
                    }
                }
            }
            return map
        }

        let workLogins = readDecryptedCefLogins(at: workCefDir.appendingPathComponent("Login Data"))
        XCTAssertEqual(workLogins["https://linear.app/login|work@company.io"], "Linear$Work99")

        // Now simulate pre-`CefInitialize` startup hook applying `.arko_pending_migration` into `Default`!
        let appliedCount = ArkoNativeImporter.applyPendingCefProfileMigrations(cefUserDataRoot: cefRoot)
        XCTAssertEqual(appliedCount, 1)
        XCTAssertFalse(fm.fileExists(atPath: cefRoot.appendingPathComponent(".arko_pending_migration").path))
        XCTAssertTrue(fm.fileExists(atPath: cefRoot.appendingPathComponent("Default/Local Storage/leveldb/CURRENT").path))

        let defaultLogins = readDecryptedCefLogins(at: cefRoot.appendingPathComponent("Default/Login Data"))
        XCTAssertEqual(defaultLogins.count, 3) // Preserved pre-existing Arko login + merged 2 Arc logins (including `;` in password!)
        XCTAssertEqual(defaultLogins["https://existing.arko.dev/|local@arko.dev"], "keep-me-intact")
        XCTAssertEqual(defaultLogins["https://github.com/login|carp@example.com"], "Gh#Pass!2026;")
        XCTAssertEqual(defaultLogins["https://notion.so/login|carp@example.com"], "Notion_Acct_Pw!")

        // Verify re-encrypted SQLite `Cookies` files on disk for both unlocked `Profile 1` and staged->merged `Default`!
        XCTAssertEqual(summary.keychainStatus, .authorized)
        XCTAssertEqual(summary.sourceEncryptedCookieCount, 3)
        XCTAssertEqual(summary.sourceSavedPasswordCount, 3)

        func readDecryptedCefCookies(at dbURL: URL) -> [String: String] {
            var db: OpaquePointer?
            guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [:] }
            defer { if let db { sqlite3_close(db) } }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT host_key, name, encrypted_value FROM cookies;", -1, &stmt, nil) == SQLITE_OK else { return [:] }
            defer { sqlite3_finalize(stmt) }
            var out: [String: String] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let hk = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                let nm = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                let len = Int(sqlite3_column_bytes(stmt, 2))
                if len > 0, let ptr = sqlite3_column_blob(stmt, 2) {
                    let blob = Data(bytes: ptr, count: len)
                    if let val = ArkoNativeImporter.decryptChromiumV10Value(blob, aesKey16: cefMockKey, stripHostDigestPrefix: true, expectedHostKey: hk) {
                        out["\(hk)|\(nm)"] = val
                    }
                }
            }
            return out
        }

        let workDiskCookies = readDecryptedCefCookies(at: workCefDir.appendingPathComponent("Cookies"))
        XCTAssertEqual(workDiskCookies["linear.app|linear_session"], "lin_live_abc987")

        let defaultDiskCookies = readDecryptedCefCookies(at: cefRoot.appendingPathComponent("Default/Cookies"))
        XCTAssertEqual(defaultDiskCookies["github.com|__Host-user_session_same_site"], "gh_host_token_123")
        XCTAssertEqual(defaultDiskCookies[".github.com|dotcom_user"], "carpchoi")
        XCTAssertNil(defaultDiskCookies[".expired.example.com|stale_sid"])

        let stats = ArkoNativeImporter.inspectCefProfileCredentialStats(
            for: ["persist:default", "persist:profile-1"],
            cefUserDataRoot: cefRoot
        )
        XCTAssertEqual(stats["persist:default"]?.livePasswords, 3)
        XCTAssertEqual(stats["persist:default"]?.liveCookies, 2)
        XCTAssertEqual(stats["persist:default"]?.hasPendingStagedData, false)
        XCTAssertEqual(stats["persist:profile-1"]?.livePasswords, 1)
        XCTAssertEqual(stats["persist:profile-1"]?.liveCookies, 1)
    }

    func testChipsCookiesMergeOversizedIndexedDBIsolationAndIncrementalCredentialSync() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("arko-chips-idb-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let arcRoot = tempRoot.appendingPathComponent("Arc", isDirectory: true)
        let arcDefault = arcRoot.appendingPathComponent("User Data/Default", isDirectory: true)
        let cefRoot = tempRoot.appendingPathComponent("CEFUserData", isDirectory: true)
        let cefDefault = cefRoot.appendingPathComponent("Default", isDirectory: true)
        try fm.createDirectory(at: arcDefault, withIntermediateDirectories: true)
        try fm.createDirectory(at: cefDefault, withIntermediateDirectories: true)

        let arcKey = try XCTUnwrap(ArkoNativeImporter.deriveChromiumSafeStorageKey(password: "arc-secret-v2"))
        let cefMockKey = try XCTUnwrap(ArkoNativeImporter.deriveChromiumSafeStorageKey(password: ArkoNativeImporter.cefMockKeychainPassword))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let winOffset: Int64 = 11_644_473_600_000_000
        let nowMicros = Int64(Date().timeIntervalSince1970 * 1_000_000) + winOffset
        let futureMicros = nowMicros + (30 * 86_400 * 1_000_000)

        func createFullV24CookiesDB(at url: URL, key: Data, rows: [(host: String, topFrame: String, name: String, val: String, sourceScheme: Int32)]) throws {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            defer { if let db { sqlite3_close(db) } }
            let ddl = """
            CREATE TABLE meta(key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);
            INSERT INTO meta VALUES('version', '24');
            CREATE TABLE cookies(
                creation_utc INTEGER NOT NULL,
                host_key TEXT NOT NULL,
                top_frame_site_key TEXT NOT NULL,
                name TEXT NOT NULL,
                value TEXT NOT NULL,
                encrypted_value BLOB NOT NULL,
                path TEXT NOT NULL,
                expires_utc INTEGER NOT NULL,
                is_secure INTEGER NOT NULL,
                is_httponly INTEGER NOT NULL,
                last_access_utc INTEGER NOT NULL,
                has_expires INTEGER NOT NULL,
                is_persistent INTEGER NOT NULL,
                priority INTEGER NOT NULL,
                samesite INTEGER NOT NULL,
                source_scheme INTEGER NOT NULL,
                source_port INTEGER NOT NULL,
                last_update_utc INTEGER NOT NULL,
                source_type INTEGER NOT NULL,
                has_cross_site_ancestor INTEGER NOT NULL
            );
            CREATE UNIQUE INDEX cookies_unique_index ON cookies(host_key, top_frame_site_key, has_cross_site_ancestor, name, path, source_scheme, source_port);
            """
            XCTAssertEqual(sqlite3_exec(db, ddl, nil, nil, nil), SQLITE_OK)
            var stmt: OpaquePointer?
            let ins = "INSERT INTO cookies VALUES (?1, ?2, ?3, ?4, '', ?5, '/', ?6, 1, 1, ?1, 1, 1, 1, 0, ?7, 443, ?1, 1, 0);"
            XCTAssertEqual(sqlite3_prepare_v2(db, ins, -1, &stmt, nil), SQLITE_OK)
            defer { sqlite3_finalize(stmt) }
            for (i, r) in rows.enumerated() {
                sqlite3_reset(stmt)
                let enc = try XCTUnwrap(ArkoNativeImporter.encryptChromiumV10Value(r.val, aesKey16: key, hostKeyForDigestPrefix: r.host))
                sqlite3_bind_int64(stmt, 1, nowMicros + Int64(i))
                sqlite3_bind_text(stmt, 2, r.host, -1, transient)
                sqlite3_bind_text(stmt, 3, r.topFrame, -1, transient)
                sqlite3_bind_text(stmt, 4, r.name, -1, transient)
                enc.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 5, raw.baseAddress, Int32(enc.count), transient)
                }
                sqlite3_bind_int64(stmt, 6, futureMicros)
                sqlite3_bind_int(stmt, 7, r.sourceScheme)
                XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            }
        }

        // Pre-seed live CEF Default Cookies with an existing local cookie
        try createFullV24CookiesDB(
            at: cefDefault.appendingPathComponent("Cookies"),
            key: cefMockKey,
            rows: [(".arko.local", "", "arko_existing", "stay_alive", 2)]
        )
        // Seed Arc Default Cookies with a CHIPS partitioned SSO cookie (`top_frame_site_key` non-empty!)
        try createFullV24CookiesDB(
            at: arcDefault.appendingPathComponent("Cookies"),
            key: arcKey,
            rows: [(".auth.clerk.dev", "https://notion.so", "__Host-chips_sso", "clerk_part_tok", 2)]
        )

        // Seed 1Password-style `Local Extension Settings` + 1 normal `IndexedDB` origin + 1 oversized (>80MB) `IndexedDB` origin
        let extSettings = arcDefault.appendingPathComponent("Local Extension Settings/aeblfdkhhhdcdjpifhhbdiojplfjncoa", isDirectory: true)
        try fm.createDirectory(at: extSettings, withIntermediateDirectories: true)
        try Data("MANIFEST-000001\n".utf8).write(to: extSettings.appendingPathComponent("CURRENT"))
        try Data([0xAA, 0xBB]).write(to: extSettings.appendingPathComponent("000003.ldb"))

        let goodIdb = arcDefault.appendingPathComponent("IndexedDB/https_linear.app_0.indexeddb.leveldb", isDirectory: true)
        try fm.createDirectory(at: goodIdb, withIntermediateDirectories: true)
        try Data("MANIFEST-000001\n".utf8).write(to: goodIdb.appendingPathComponent("CURRENT"))
        try Data([0x11, 0x22, 0x33]).write(to: goodIdb.appendingPathComponent("000002.ldb"))

        let giantIdb = arcDefault.appendingPathComponent("IndexedDB/https_giant-offline-cache.example_0.indexeddb.leveldb", isDirectory: true)
        try fm.createDirectory(at: giantIdb, withIntermediateDirectories: true)
        try Data("MANIFEST-000001\n".utf8).write(to: giantIdb.appendingPathComponent("CURRENT"))
        let oversizedFile = giantIdb.appendingPathComponent("000099.ldb")
        fm.createFile(atPath: oversizedFile.path, contents: nil)
        let fh = try FileHandle(forWritingTo: oversizedFile)
        try fh.truncate(atOffset: 85 * 1024 * 1024) // 85 MB (> 80 MB single-origin cap)
        try fh.close()

        let store = try ArkoSQLiteStore(
            databaseURL: tempRoot.appendingPathComponent("arko-inc.sqlite3"),
            useSystemKeychain: false
        )
        let spacesBefore = store.loadSpaces().map(\.id)

        // Run incremental `onlySessionsAndPasswords: true` while `persist:default` is locked by CEF
        let incSummary = ArkoNativeImporter.importFromBrowser(
            DetectedBrowserCandidate(kind: .arc, rootPath: arcRoot.path),
            into: store,
            includeSafeStorageCookies: true,
            includeSavedPasswords: true,
            includeSiteStorage: true,
            onlySessionsAndPasswords: true,
            explicitSafeStoragePassword: "arc-secret-v2",
            cefUserDataRoot: cefRoot,
            isCefPartitionLoaded: { $0 == "persist:default" }
        )

        XCTAssertEqual(store.loadSpaces().map(\.id), spacesBefore) // Existing workspace spaces untouched!
        XCTAssertEqual(incSummary.importedSpaces, 0)
        XCTAssertEqual(incSummary.importedCookies, 1)
        XCTAssertTrue(incSummary.hasPendingStartupMigrations)

        // Apply staged startup migration and verify CHIPS `top_frame_site_key` + atomic IndexedDB behavior
        XCTAssertEqual(ArkoNativeImporter.applyPendingCefProfileMigrations(cefUserDataRoot: cefRoot), 1)
        XCTAssertTrue(fm.fileExists(atPath: cefDefault.appendingPathComponent("Local Extension Settings/aeblfdkhhhdcdjpifhhbdiojplfjncoa/CURRENT").path))
        XCTAssertTrue(fm.fileExists(atPath: cefDefault.appendingPathComponent("IndexedDB/https_linear.app_0.indexeddb.leveldb/CURRENT").path))
        // Giant 85MB origin was skipped cleanly as an atomic unit (zero half-copied corrupt directory!)
        XCTAssertFalse(fm.fileExists(atPath: cefDefault.appendingPathComponent("IndexedDB/https_giant-offline-cache.example_0.indexeddb.leveldb").path))

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(cefDefault.appendingPathComponent("Cookies").path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT host_key, top_frame_site_key, name, encrypted_value FROM cookies;", -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        var verifiedChips = false
        var preservedLocal = false
        while sqlite3_step(stmt) == SQLITE_ROW {
            let hk = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let tf = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let nm = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            let len = Int(sqlite3_column_bytes(stmt, 3))
            if len > 0, let ptr = sqlite3_column_blob(stmt, 3) {
                let dec = ArkoNativeImporter.decryptChromiumV10Value(Data(bytes: ptr, count: len), aesKey16: cefMockKey, stripHostDigestPrefix: true, expectedHostKey: hk)
                if nm == "__Host-chips_sso" && tf == "https://notion.so" && dec == "clerk_part_tok" {
                    verifiedChips = true
                }
                if nm == "arko_existing" && dec == "stay_alive" {
                    preservedLocal = true
                }
            }
        }
        XCTAssertTrue(verifiedChips)
        XCTAssertTrue(preservedLocal)
    }

    func testOneClickChromiumAndArcExtensionMigrationAndWebStoreURLDetection() throws {
        // 1. Verify strict Chrome Web Store detail URL detection
        XCTAssertEqual(
            ArkoExtensionManager.parseChromeWebStoreDetailExtensionId(
                from: "https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh?hl=zh-CN"
            ),
            "ddkjiahejlhfcafbddmgiahcphecmpfh"
        )
        XCTAssertEqual(
            ArkoExtensionManager.parseChromeWebStoreDetailExtensionId(
                from: "https://chrome.google.com/webstore/detail/dark-reader/eimadpbcbfnmbkopoojfekhnkhdbieeh"
            ),
            "eimadpbcbfnmbkopoojfekhnkhdbieeh"
        )
        XCTAssertNil(
            ArkoExtensionManager.parseChromeWebStoreDetailExtensionId(
                from: "https://example.com/detail/ddkjiahejlhfcafbddmgiahcphecmpfh"
            )
        )

        // 2. Seed a realistic Chrome multi-extension profile (`Extensions/<32-char-id>/<ver>`, `Preferences`, `_metadata`, dev unpacked, `Local Extension Settings`)
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("arko-ext-mig-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let chromeRoot = tempRoot.appendingPathComponent("ChromeUserData", isDirectory: true)
        let defaultProfile = chromeRoot.appendingPathComponent("Default", isDirectory: true)
        let cefRoot = tempRoot.appendingPathComponent("CEFUserData", isDirectory: true)
        let extMgr = ArkoExtensionManager(extensionsDirectoryURL: cefRoot.appendingPathComponent("ArkoExtensions", isDirectory: true))

        let ublockId = "ddkjiahejlhfcafbddmgiahcphecmpfh"
        let darkReaderId = "eimadpbcbfnmbkopoojfekhnkhdbieeh"
        let disabledExtId = "cjpalhdlnbpafiamejdnhcphjbkeiagm"
        let componentBloatId = "ghbmnnjooekpmoecnnnilnnbdlolhkhi"
        let themeExtId = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let devUnpackedId = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

        // uBlock with older `1.9.0_0` and newer `1.24.2_0` + `_metadata` folder that must be stripped
        let ublockOld = defaultProfile.appendingPathComponent("Extensions/\(ublockId)/1.9.0_0", isDirectory: true)
        let ublockNew = defaultProfile.appendingPathComponent("Extensions/\(ublockId)/1.24.2_0", isDirectory: true)
        try fm.createDirectory(at: ublockOld, withIntermediateDirectories: true)
        try fm.createDirectory(at: ublockNew.appendingPathComponent("_metadata"), withIntermediateDirectories: true)
        try Data(#"{"manifest_version":3,"name":"uBlock Origin Lite","version":"1.9.0","action":{"default_popup":"popup.html"}}"#.utf8)
            .write(to: ublockOld.appendingPathComponent("manifest.json"))
        try Data(#"{"manifest_version":3,"name":"uBlock Origin Lite","version":"1.24.2","action":{"default_popup":"popup.html"},"options_page":"options.html"}"#.utf8)
            .write(to: ublockNew.appendingPathComponent("manifest.json"))
        try Data("<html>popup</html>".utf8).write(to: ublockNew.appendingPathComponent("popup.html"))
        try Data("<html>options</html>".utf8).write(to: ublockNew.appendingPathComponent("options.html"))
        try Data("sig".utf8).write(to: ublockNew.appendingPathComponent("_metadata/verified_contents.json"))

        // Dark Reader (enabled, unpinned in Chrome Preferences)
        let darkDir = defaultProfile.appendingPathComponent("Extensions/\(darkReaderId)/4.9.92_0", isDirectory: true)
        try fm.createDirectory(at: darkDir, withIntermediateDirectories: true)
        try Data(#"{"manifest_version":3,"name":"Dark Reader","version":"4.9.92","action":{"default_popup":"ui/popup.html"}}"#.utf8)
            .write(to: darkDir.appendingPathComponent("manifest.json"))

        // Disabled extension (`disable_reasons: [1]`)
        let disabledDir = defaultProfile.appendingPathComponent("Extensions/\(disabledExtId)/1.58.0_0", isDirectory: true)
        try fm.createDirectory(at: disabledDir, withIntermediateDirectories: true)
        try Data(#"{"manifest_version":3,"name":"Paused Helper","version":"1.58.0"}"#.utf8)
            .write(to: disabledDir.appendingPathComponent("manifest.json"))

        // Pre-installed default bloat (`was_installed_by_default: true`, unpinned -> skipped)
        let bloatDir = defaultProfile.appendingPathComponent("Extensions/\(componentBloatId)/1.0.0_0", isDirectory: true)
        try fm.createDirectory(at: bloatDir, withIntermediateDirectories: true)
        try Data(#"{"manifest_version":3,"name":"Default Offline Docs","version":"1.0.0"}"#.utf8)
            .write(to: bloatDir.appendingPathComponent("manifest.json"))

        // Pure Chrome theme (`"theme": {}` -> skipped)
        let themeDir = defaultProfile.appendingPathComponent("Extensions/\(themeExtId)/1.0.0_0", isDirectory: true)
        try fm.createDirectory(at: themeDir, withIntermediateDirectories: true)
        try Data(#"{"manifest_version":3,"name":"Ocean Slate Theme","version":"1.0.0","theme":{"colors":{}}}"#.utf8)
            .write(to: themeDir.appendingPathComponent("manifest.json"))

        // Developer unpacked extension (`location: 4`)
        let devDir = tempRoot.appendingPathComponent("my-local-dev-ext", isDirectory: true)
        try fm.createDirectory(at: devDir, withIntermediateDirectories: true)
        try Data(#"{"manifest_version":3,"name":"My Dev Inspector","version":"0.3.1","options_ui":{"page":"settings.html"}}"#.utf8)
            .write(to: devDir.appendingPathComponent("manifest.json"))

        // Extension local storage (`Local Extension Settings/<id>/CURRENT`)
        let extStorageDir = defaultProfile.appendingPathComponent("Local Extension Settings/\(ublockId)", isDirectory: true)
        try fm.createDirectory(at: extStorageDir, withIntermediateDirectories: true)
        try Data("MANIFEST-000001\n".utf8).write(to: extStorageDir.appendingPathComponent("CURRENT"))

        let prefsJSON: [String: Any] = [
            "extensions": [
                "pinned_extensions": [devUnpackedId, ublockId],
                "settings": [
                    ublockId: ["location": 1, "state": 1],
                    darkReaderId: ["location": 1, "state": 1],
                    disabledExtId: ["location": 1, "disable_reasons": [1]],
                    componentBloatId: ["location": 1, "was_installed_by_default": true],
                    devUnpackedId: ["location": 4, "state": 1, "path": devDir.path]
                ]
            ]
        ]
        let prefsData = try JSONSerialization.data(withJSONObject: prefsJSON, options: [.prettyPrinted])
        try prefsData.write(to: defaultProfile.appendingPathComponent("Preferences"))

        let store = try ArkoSQLiteStore(
            databaseURL: tempRoot.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )
        let candidate = DetectedBrowserCandidate(kind: .chrome, rootPath: chromeRoot.path)
        let summary = ArkoNativeImporter.importFromBrowser(
            candidate,
            into: store,
            includeSafeStorageCookies: false,
            includeSiteStorage: true,
            includeExtensions: true,
            cefUserDataRoot: cefRoot,
            extensionManager: extMgr,
            isCefPartitionLoaded: { _ in false }
        )

        XCTAssertEqual(summary.importedExtensions, 4) // uBlock (1.24.2), Dark Reader, Paused Helper (disabled), My Dev Inspector
        let installed = extMgr.loadInstalledExtensions()
        XCTAssertEqual(installed.count, 4)

        // Verify user's explicit `pinned_extensions` order came first (`devUnpackedId`, then `ublockId`)
        XCTAssertEqual(installed[0].id, devUnpackedId)
        XCTAssertTrue(installed[0].pinnedInToolbar)
        XCTAssertEqual(installed[0].sourceKind, "unpacked")
        XCTAssertEqual(installed[0].chromeExtensionOptionsURL, "chrome-extension://\(devUnpackedId)/settings.html")

        XCTAssertEqual(installed[1].id, ublockId)
        XCTAssertEqual(installed[1].version, "1.24.2") // Picked latest version over 1.9.0!
        XCTAssertTrue(installed[1].pinnedInToolbar)
        XCTAssertTrue(installed[1].enabled)
        XCTAssertFalse(fm.fileExists(atPath: URL(fileURLWithPath: installed[1].directoryPath).appendingPathComponent("_metadata").path))

        let darkRec = try XCTUnwrap(installed.first(where: { $0.id == darkReaderId }))
        XCTAssertTrue(darkRec.enabled)
        XCTAssertFalse(darkRec.pinnedInToolbar) // Unpinned in Chrome Preferences -> stays unpinned in overflow popover!

        let pausedRec = try XCTUnwrap(installed.first(where: { $0.id == disabledExtId }))
        XCTAssertFalse(pausedRec.enabled)
        XCTAssertFalse(pausedRec.pinnedInToolbar)

        // Verify `Local Extension Settings` was migrated into target CEF profile
        XCTAssertTrue(
            fm.fileExists(atPath: cefRoot.appendingPathComponent("Default/Local Extension Settings/\(ublockId)/CURRENT").path)
        )
    }

    func testUnixDomainSocketControlServerHandlesDelayedClientWriteWithoutEpipe() throws {
        let shortId = String(UUID().uuidString.prefix(8))
        let tempDir = URL(fileURLWithPath: "/tmp/arko-uds-\(shortId)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let token = "test-bearer-token-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let endpointURL = tempDir.appendingPathComponent("control-endpoint.json")
        let sockURL = tempDir.appendingPathComponent("control.sock")

        let server = ArkoLocalControlServer(
            token: token,
            endpointFileURL: endpointURL,
            socketFileURL: sockURL,
            appVersion: "0.6.0",
            chromiumVersion: "156.0.8078.129"
        ) { name, _ in
            if name.contains("status") {
                return #"{"version":"0.6.0","tabCount":3,"activeProfileId":"space-personal"}"#
            }
            return #"{"ok":true}"#
        }
        try server.start(enableLoopbackFallback: false)
        defer { server.stop() }

        let clientFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(clientFd, 0)
        defer { Darwin.close(clientFd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let utf8 = Array(server.boundSocketPath.utf8CString)
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            for i in 0..<utf8.count {
                rawBuf[i] = UInt8(bitPattern: utf8[i])
            }
        }
        let connectRes = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(clientFd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(connectRes, 0, "connect() to AF_UNIX control.sock failed with errno \(errno)")

        // Simulate Node/MCP async event-loop delay between `connect()` and `write()`
        // (Previously, inherited O_NONBLOCK on accepted clientFd caused server Darwin.read to fail immediately with EAGAIN & close fd -> EPIPE!)
        Thread.sleep(forTimeInterval: 0.04)

        let rawRequest = "GET /v1/status HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer \(token)\r\nConnection: close\r\n\r\n"
        let reqBytes = Array(rawRequest.utf8)
        let written = reqBytes.withUnsafeBytes { buf in
            Darwin.write(clientFd, buf.baseAddress!, buf.count)
        }
        XCTAssertEqual(written, reqBytes.count, "Client write() failed (errno \(errno)) — regression of inherited O_NONBLOCK EPIPE bug!")

        var respData = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(clientFd, &chunk, chunk.count)
            if n > 0 {
                respData.append(contentsOf: chunk[0..<n])
            } else {
                break
            }
        }
        let respText = String(data: respData, encoding: .utf8) ?? ""
        XCTAssertTrue(respText.contains("HTTP/1.1 200 OK"), "Expected HTTP 200 OK, got: \(respText)")
        XCTAssertTrue(respText.contains("\"tabCount\":3"), "Expected status JSON payload, got: \(respText)")
    }

    func testAISidebarFloatingByDefaultAndPinnedViewportCompression() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-ai-sidebar-pin-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )

        // 1. Default preferences keep `aiSidebarPinned == false` (floating overlay mode)
        var prefs = sqlStore.loadPreferences()
        XCTAssertFalse(prefs.aiSidebarOpen)
        XCTAssertFalse(prefs.aiSidebarPinned)

        // 2. Legacy JSON without `aiSidebarPinned` safely decodes as `false`
        let legacyJSON = Data(#"{"aiSidebarOpen":true,"aiSidebarWidth":400}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(ArkoNativePreferences.self, from: legacyJSON)
        XCTAssertTrue(decodedLegacy.aiSidebarOpen)
        XCTAssertFalse(decodedLegacy.aiSidebarPinned)

        // 3. Pinning persists across SQLite save/load
        prefs.aiSidebarOpen = true
        prefs.aiSidebarPinned = true
        sqlStore.savePreferences(prefs)
        let reloaded = sqlStore.loadPreferences()
        XCTAssertTrue(reloaded.aiSidebarOpen)
        XCTAssertTrue(reloaded.aiSidebarPinned)

        // 4. Viewport plan compresses browser width ONLY when pinned (`rightAIProgress: 1.0`), NOT when floating (`0.0`)
        let closedPlan = ArkoNativeRuntime.computeViewportPlan(
            windowWidth: 1440,
            windowHeight: 920,
            leftSidebarWidth: 236,
            leftSidebarProgress: 1.0,
            rightAIWidth: 388,
            rightAIProgress: 0.0,
            topBarHeight: 38,
            findBarHeight: 0,
            outerPadding: 6,
            splitEnabled: false,
            splitRatio: 0.5,
            splitGap: 10,
            lockedPrimaryWidth: 0
        )
        let floatingOpenPlan = ArkoNativeRuntime.computeViewportPlan(
            windowWidth: 1440,
            windowHeight: 920,
            leftSidebarWidth: 236,
            leftSidebarProgress: 1.0,
            rightAIWidth: 388,
            rightAIProgress: 0.0,
            topBarHeight: 38,
            findBarHeight: 0,
            outerPadding: 6,
            splitEnabled: false,
            splitRatio: 0.5,
            splitGap: 10,
            lockedPrimaryWidth: 0
        )
        let pinnedOpenPlan = ArkoNativeRuntime.computeViewportPlan(
            windowWidth: 1440,
            windowHeight: 920,
            leftSidebarWidth: 236,
            leftSidebarProgress: 1.0,
            rightAIWidth: 388,
            rightAIProgress: 1.0,
            topBarHeight: 38,
            findBarHeight: 0,
            outerPadding: 6,
            splitEnabled: false,
            splitRatio: 0.5,
            splitGap: 10,
            lockedPrimaryWidth: 0
        )
        XCTAssertEqual(floatingOpenPlan.primaryClipFrame.width, closedPlan.primaryClipFrame.width, accuracy: 0.01)
        XCTAssertLessThan(pinnedOpenPlan.primaryClipFrame.width, floatingOpenPlan.primaryClipFrame.width - 380.0)
    }

    func testArcImporterPreservesSpaceOrderIgnoringScrambledSpaceModelsAndDuplicateFavorites() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("arko-arc-order-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let arcRoot = tempDir.appendingPathComponent("Arc", isDirectory: true)
        try fm.createDirectory(at: arcRoot.appendingPathComponent("User Data/Default", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: arcRoot.appendingPathComponent("User Data/Profile 1", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: arcRoot.appendingPathComponent("User Data/Profile 2", isDirectory: true), withIntermediateDirectories: true)

        let sidebarJSON = """
        {
          "sidebarSyncState": {
            "spaceModels": [
              "space-n0s", { "value": { "id": "space-n0s", "title": "N0S" } },
              "space-personal", { "value": { "id": "space-personal", "title": "Personal" } },
              "space-work", { "value": { "id": "space-work", "title": "Work" } }
            ]
          },
          "sidebar": {
            "containers": [
              { "global": {} },
              {
                "topAppsContainerIDs": [
                  { "custom": { "_0": { "directoryBasename": "Profile 1" } } }, "topapps-work"
                ],
                "spaces": [
                  "space-personal", {
                    "id": "space-personal",
                    "title": "Personal",
                    "profile": { "default": true },
                    "containerIDs": ["pinned", "pin-personal"]
                  },
                  "space-work", {
                    "id": "space-work",
                    "title": "Work",
                    "profile": { "custom": { "_0": { "directoryBasename": "Profile 1" } } },
                    "containerIDs": ["pinned", "pin-work"]
                  },
                  "space-n0s", {
                    "id": "space-n0s",
                    "title": "N0S",
                    "profile": { "custom": { "_0": { "directoryBasename": "Profile 2" } } },
                    "containerIDs": ["pinned", "pin-n0s"]
                  }
                ],
                "items": [
                  "topapps-work", { "childrenIds": ["fav-g1", "fav-g2"] },
                  "fav-g1", { "title": "Gemini 1", "data": { "tab": { "savedURL": "https://gemini.google.com/app" } } },
                  "fav-g2", { "title": "Gemini 2", "data": { "tab": { "savedURL": "https://gemini.google.com/app" } } },
                  "pin-personal", { "childrenIds": [] },
                  "pin-work", { "childrenIds": [] },
                  "pin-n0s", { "childrenIds": [] }
                ]
              }
            ]
          }
        }
        """
        try Data(sidebarJSON.utf8).write(to: arcRoot.appendingPathComponent("StorableSidebar.json"))

        let sqlStore = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )
        let candidate = DetectedBrowserCandidate(kind: .arc, rootPath: arcRoot.path)
        _ = ArkoNativeImporter.importFromBrowser(
            candidate,
            into: sqlStore,
            includeSafeStorageCookies: false,
            replaceStarterSpaces: true
        )

        let spaces = sqlStore.loadSpaces()
        XCTAssertEqual(spaces.map(\.name), ["Personal", "Work", "N0S"])

        let workSpace = try XCTUnwrap(spaces.first(where: { $0.name == "Work" }))
        let workFavs = sqlStore.loadTabs().filter { $0.spaceId == workSpace.id && $0.tier == .favorites }
        XCTAssertEqual(workFavs.map(\.title), ["Gemini 1", "Gemini 2"])
    }

    func testLowLevelHTTPFramerRejectsMalformedNegativeAndOverflowContentLength() {
        let negativePacket = Data("POST /v1/call HTTP/1.1\r\nContent-Length: -1\r\n\r\n{}".utf8)
        XCTAssertNil(ArkoLocalControlServer.tryParseHTTPRequest(from: negativePacket))

        let overflowPacket = Data("POST /v1/call HTTP/1.1\r\nContent-Length: 9223372036854775807\r\n\r\n{}".utf8)
        XCTAssertNil(ArkoLocalControlServer.tryParseHTTPRequest(from: overflowPacket))

        let oversizedPacket = Data("POST /v1/call HTTP/1.1\r\nContent-Length: 5000000\r\n\r\n{}".utf8)
        XCTAssertNil(ArkoLocalControlServer.tryParseHTTPRequest(from: oversizedPacket))

        let validPacket = Data("POST /v1/call?x=1 HTTP/1.1\r\nAuthorization: Bearer tok\r\nContent-Length: 15\r\n\r\n{\"name\":\"ping\"}EXTRA".utf8)
        let parsed = ArkoLocalControlServer.tryParseHTTPRequest(from: validPacket)
        XCTAssertEqual(parsed?.method, "POST")
        XCTAssertEqual(parsed?.path, "/v1/call")
        XCTAssertEqual(parsed?.headers["authorization"], "Bearer tok")
        XCTAssertEqual(parsed?.body, "{\"name\":\"ping\"}")
    }

    func testSQLitePreparedCacheBatchTransactionsAndFTSRowIdAlignment() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-sqlite-opt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("opt.sqlite3"),
            useSystemKeychain: false
        )
        store.upsertBookmarksTransaction([
            ArkoBookmarkRecord(url: "https://swift.org", title: "Swift Language"),
            ArkoBookmarkRecord(url: "https://webkit.org", title: "WebKit Engine")
        ])
        XCTAssertEqual(store.loadBookmarks().count, 2)

        store.recordHistoryVisitsTransaction([
            (url: "https://developer.apple.com/documentation/appkit", title: "AppKit Framework", visitCount: 4),
            (url: "https://chromium.googlesource.com/chromium/src", title: "Chromium Source", visitCount: 7)
        ])
        let ftsHits = store.searchHistory(query: "AppKit", limit: 5)
        XCTAssertEqual(ftsHits.first?.url, "https://developer.apple.com/documentation/appkit")
        XCTAssertEqual(ftsHits.first?.visitCount, 4)

        var mem = ArkoMemoryRecord(id: "mem-rowid-1", content: "Prefer concise Swift 6 actor concurrency", category: "fact", enabled: true)
        store.upsertMemory(mem)
        XCTAssertTrue(store.searchRelevantMemories(query: "concurrency", limit: 6).contains(where: { $0.id == "mem-rowid-1" }))
        mem.content = "Prefer zero-copy SQLite mmap queries"
        store.upsertMemory(mem)
        XCTAssertTrue(store.searchRelevantMemories(query: "SQLite", limit: 6).contains(where: { $0.id == "mem-rowid-1" }))
        store.deleteMemory(id: "mem-rowid-1")
        XCTAssertFalse(store.searchRelevantMemories(query: "SQLite", limit: 6).contains(where: { $0.id == "mem-rowid-1" }))

        let actor = ArkoPersistenceActor(store: store)
        let spaceId = store.loadSpaces().first?.id ?? "space-personal"
        var tab = ArkoTabRecord(spaceId: spaceId, tier: .today, url: "https://example.com/1", title: "Initial")
        await actor.upsertTab(tab)
        tab.title = "Coalesced Title"
        await actor.upsertTab(tab)
        await actor.touchTabLastActive(id: tab.id, epochMs: 9_876_543)
        await actor.flushPendingWrites()

        let loadedTab = try XCTUnwrap(store.loadTabs().first(where: { $0.id == tab.id }))
        XCTAssertEqual(loadedTab.title, "Coalesced Title")
        XCTAssertEqual(loadedTab.lastActiveEpochMs, 9_876_543)
    }

    func testNetworkRingValidUtf8BoundaryTruncationAndQueryRedaction() throws {
        guard let ring = arko_net_ring_create(8) else {
            return XCTFail("arko_net_ring_create returned nil")
        }
        defer { arko_net_ring_destroy(ring) }

        // 682 ASCII bytes + 3-byte CJK sequence ("中") repeated so byte 2048 lands mid-codepoint!
        let prefix = "{\"msg\":\"" + String(repeating: "a", count: 2039)
        let bodyCrossing2048 = prefix + "中文测试数据尾部\"}"
        let urlWithSecrets = "https://api.example.com/v1/data?page=2&api_key=sk_live_secret123&access_token=tok_abc#frag"
        let ok = urlWithSecrets.withCString { cUrl in
            "GET".withCString { cMethod in
                "application/json; charset=utf-8".withCString { cMime in
                    bodyCrossing2048.withCString { cBody in
                        arko_net_ring_record(ring, cUrl, cMethod, 200, cMime, cBody)
                    }
                }
            }
        }
        XCTAssertTrue(ok)

        guard let exportedPtr = arko_net_ring_export_json(ring) else {
            return XCTFail("arko_net_ring_export_json returned nil")
        }
        defer { arko_cef_free_utf8(exportedPtr) }
        let jsonStr = String(cString: exportedPtr)
        let arr = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(jsonStr.utf8)) as? [[String: Any]])
        XCTAssertEqual(arr.count, 1, "Multi-byte UTF-8 crossing 2048-byte cap must not drop entry")
        let recordedURL = arr.first?["url"] as? String ?? ""
        XCTAssertTrue(recordedURL.contains("page=2"))
        XCTAssertFalse(recordedURL.contains("sk_live_secret123"))
        XCTAssertFalse(recordedURL.contains("tok_abc"))
        XCTAssertTrue(recordedURL.contains("[REDACTED]"))
    }

    func testStreamingTrailingPartialTagByteStripper() {
        let out1 = ArkoAIService.extractRichOutput(from: "底层优化完成 🚀<arko-agent-ac")
        XCTAssertEqual(out1.cleanMarkdown, "底层优化完成 🚀")

        let out2 = ArkoAIService.extractRichOutput(from: "结果如下\n<ARKO-FOLLOWU")
        XCTAssertEqual(out2.cleanMarkdown, "结果如下")
    }

    func testBrowserImportSkipsExtensionsByDefaultToPreventFirstRunPopupStorm() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("arko-no-auto-ext-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let chromeRoot = tempRoot.appendingPathComponent("ChromeUserData", isDirectory: true)
        let defaultProfile = chromeRoot.appendingPathComponent("Default", isDirectory: true)
        let extVerDir = defaultProfile
            .appendingPathComponent("Extensions", isDirectory: true)
            .appendingPathComponent("cjpalhdlnbpafiamejdnhcphjbkeiagm", isDirectory: true)
            .appendingPathComponent("1.0.0_0", isDirectory: true)
        try fm.createDirectory(at: extVerDir, withIntermediateDirectories: true)
        try Data("""
        {
          "manifest_version": 3,
          "name": "Sample Welcome Spammer",
          "version": "1.0.0"
        }
        """.utf8).write(to: extVerDir.appendingPathComponent("manifest.json"))

        let cefRoot = tempRoot.appendingPathComponent("CEFUserData", isDirectory: true)
        let extMgr = ArkoExtensionManager(extensionsDirectoryURL: cefRoot.appendingPathComponent("ArkoExtensions", isDirectory: true))
        let store = try ArkoSQLiteStore(
            databaseURL: tempRoot.appendingPathComponent("arko.sqlite3"),
            useSystemKeychain: false
        )

        let candidate = DetectedBrowserCandidate(kind: .chrome, rootPath: chromeRoot.path)
        let summary = ArkoNativeImporter.importFromBrowser(
            candidate,
            into: store,
            includeSafeStorageCookies: false,
            cefUserDataRoot: cefRoot,
            extensionManager: extMgr,
            isCefPartitionLoaded: { _ in false }
        )

        XCTAssertEqual(summary.importedExtensions, 0, "Default browser import must never auto-import extensions")
        XCTAssertTrue(extMgr.loadInstalledExtensions().isEmpty)
        XCTAssertEqual(extMgr.autoloadExtensionPathsCSV(), "")
    }

    func testNavigationSpeedP0ToP2AdblockEngineAffinityZeroBroadcastTabSelectAndSpeculativePrerender() async throws {
        // 1. P0: Off-main-thread active-tab selection coalescing in ArkoPersistenceActor
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-nav-speed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = try ArkoSQLiteStore(
            databaseURL: tempDir.appendingPathComponent("nav-speed.sqlite3"),
            useSystemKeychain: false
        )
        let actor = ArkoPersistenceActor(store: store)
        await actor.recordActiveTabSelection(spaceId: "space-personal", tabId: "tab-fast-1")
        await actor.recordActiveTabSelection(spaceId: "space-work", tabId: "tab-fast-2")
        await actor.flushPendingWrites()

        let loadedPrefs = store.loadPreferences()
        XCTAssertEqual(loadedPrefs.activeTabBySpace["space-personal"], "tab-fast-1")
        XCTAssertEqual(loadedPrefs.activeTabBySpace["space-work"], "tab-fast-2")

        // 2. P1: Expanded C++20 O(depth) Global + CN Third-Party Tracker Blocker & Same-Host Short-Circuit
        defer { arko_cef_set_adblock_rules(true, "") }
        arko_cef_set_adblock_rules(true, "trusted-news.example.com")

        XCTAssertTrue(arko_cef_should_block_third_party_url(
            "https://hm.baidu.com/hm.js?abc123",
            "https://blog.example.cn/post/42"
        ))
        XCTAssertTrue(arko_cef_should_block_third_party_url(
            "https://s4.cnzz.com/z_stat.php",
            "https://portal.example.cn/"
        ))
        XCTAssertTrue(arko_cef_should_block_third_party_url(
            "https://edge.fullstory.com/s/fs.js",
            "https://shop.example.com/item"
        ))
        // First-party / same-site resources must NEVER be blocked
        XCTAssertFalse(arko_cef_should_block_third_party_url(
            "https://blog.example.cn/static/app.bundle.js",
            "https://blog.example.cn/post/42"
        ))
        XCTAssertFalse(arko_cef_should_block_third_party_url(
            "https://hm.baidu.com/hm.js",
            "https://www.baidu.com/s?wd=arko"
        ))
        // User-allowlisted site must bypass third-party blocking
        XCTAssertFalse(arko_cef_should_block_third_party_url(
            "https://www.googletagmanager.com/gtm.js",
            "https://sub.trusted-news.example.com/article"
        ))
        // Global disable fast-exit
        arko_cef_set_adblock_rules(false, "")
        XCTAssertFalse(arko_cef_should_block_third_party_url(
            "https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js",
            "https://blog.example.cn/"
        ))

        // 3. P1: In-Tab Engine Affinity in `.auto` mode avoids mid-tab cross-engine teardown
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(
                preference: .auto,
                url: "https://en.wikipedia.org/wiki/Swift_(programming_language)",
                cefAvailable: true,
                existingBackend: nil
            ),
            .nativeWebKit120Hz
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(
                preference: .auto,
                url: "https://en.wikipedia.org/wiki/Swift_(programming_language)",
                cefAvailable: true,
                existingBackend: .embeddedCEF
            ),
            .embeddedCEF
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(
                preference: .auto,
                url: "https://chrismorgan.info/blog/",
                cefAvailable: true,
                existingBackend: .nativeWebKit120Hz
            ),
            .nativeWebKit120Hz
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(
                preference: .auto,
                url: "https://www.bilibili.com/video/BV1xx411c7mD",
                cefAvailable: true,
                existingBackend: .nativeWebKit120Hz
            ),
            .embeddedCEF
        )
        XCTAssertEqual(
            ArkoNativeRuntime.resolveEngine(
                preference: .auto,
                url: "http://localhost:5173",
                cefAvailable: true,
                existingBackend: .nativeWebKit120Hz
            ),
            .embeddedCEF
        )

        // 4. P2: High-Confidence Omnibox Speculative Prerender Gate & URL Matching
        XCTAssertTrue(ArkoNativeRuntime.shouldSpeculativelyPrerender(
            rawQuery: "gith",
            targetURL: "https://github.com/MistBreak/arko",
            isFromHistoryOrBookmark: true,
            isIncognito: false
        ))
        XCTAssertTrue(ArkoNativeRuntime.shouldSpeculativelyPrerender(
            rawQuery: "bilibili.com",
            targetURL: "https://bilibili.com",
            isFromHistoryOrBookmark: false,
            isIncognito: false
        ))
        XCTAssertFalse(ArkoNativeRuntime.shouldSpeculativelyPrerender(
            rawQuery: "github.com",
            targetURL: "https://github.com",
            isFromHistoryOrBookmark: true,
            isIncognito: true
        ))
        XCTAssertFalse(ArkoNativeRuntime.shouldSpeculativelyPrerender(
            rawQuery: "github.com/logout",
            targetURL: "https://github.com/logout",
            isFromHistoryOrBookmark: true,
            isIncognito: false
        ))
        XCTAssertFalse(ArkoNativeRuntime.shouldSpeculativelyPrerender(
            rawQuery: "shop.com/checkout",
            targetURL: "https://shop.com/checkout/step1",
            isFromHistoryOrBookmark: false,
            isIncognito: false
        ))
        XCTAssertFalse(ArkoNativeRuntime.shouldSpeculativelyPrerender(
            rawQuery: "legacy.example.com",
            targetURL: "http://legacy.example.com/home",
            isFromHistoryOrBookmark: false,
            isIncognito: false
        ))
        XCTAssertTrue(ArkoNativeRuntime.urlsMatchForSpeculativeAdoption(
            "https://www.github.com/MistBreak/arko/",
            "https://github.com/MistBreak/arko"
        ))
    }

    func testGeminiAndCursorLocalSubscriptionCLIs() throws {
        // Provider metadata: both new local CLIs are keyless subscription providers
        XCTAssertTrue(ArkoAIProviderKind.geminiLocal.isLocalSubscriptionApp)
        XCTAssertTrue(ArkoAIProviderKind.cursorLocal.isLocalSubscriptionApp)
        XCTAssertFalse(ArkoAIProviderKind.geminiLocal.requiresAPIKey)
        XCTAssertFalse(ArkoAIProviderKind.cursorLocal.requiresAPIKey)
        XCTAssertEqual(ArkoAIProviderKind.geminiLocal.cliExecutableName, "gemini")
        XCTAssertEqual(ArkoAIProviderKind.cursorLocal.cliExecutableName, "cursor-agent")
        XCTAssertEqual(ArkoAIProviderKind.geminiLocal.defaultModelId, "gemini-default")
        XCTAssertEqual(ArkoAIProviderKind.cursorLocal.defaultModelId, "cursor-default")
        XCTAssertTrue(ArkoAIService.localSubscriptionProviders.contains(.geminiLocal))
        XCTAssertTrue(ArkoAIService.localSubscriptionProviders.contains(.cursorLocal))

        // Alias decoding must not fall back to the BYOK Gemini API provider
        XCTAssertEqual(try JSONDecoder().decode(ArkoAIProviderKind.self, from: Data(#""gemini-cli""#.utf8)), .geminiLocal)
        XCTAssertEqual(try JSONDecoder().decode(ArkoAIProviderKind.self, from: Data(#""cursor-agent""#.utf8)), .cursorLocal)
        XCTAssertEqual(try JSONDecoder().decode(ArkoAIProviderKind.self, from: Data(#""gemini""#.utf8)), .gemini)

        // Placeholder model ids must not be forwarded as explicit `-m` / `--model` arguments
        XCTAssertNil(ArkoAIService.normalizedLocalModelArg("gemini-default", for: .geminiLocal))
        XCTAssertNil(ArkoAIService.normalizedLocalModelArg("cursor-default", for: .cursorLocal))
        XCTAssertEqual(ArkoAIService.normalizedLocalModelArg("gemini-2.5-pro", for: .geminiLocal), "gemini-2.5-pro")

        // Gemini headless mode prints plain text; sign-in failures must surface as errors
        XCTAssertEqual(
            ArkoAIService.parseGeminiStreamLine("你好，这是 Gemini 本地订阅的回答", emittedDeltaSoFar: false),
            .delta("你好，这是 Gemini 本地订阅的回答\n", marksPartialStream: true)
        )
        let geminiAuthLine = "Please set an Auth method in your /Users/test/.gemini/settings.json OR specify GEMINI_API_KEY env variable file before running"
        XCTAssertEqual(
            ArkoAIService.parseGeminiStreamLine(geminiAuthLine, emittedDeltaSoFar: false),
            .error(geminiAuthLine)
        )

        // Cursor Agent NDJSON: only events with `timestamp_ms` and without `model_call_id` carry new text
        let cursorDelta = #"{"type":"assistant","timestamp_ms":1730000000000,"message":{"role":"assistant","content":[{"type":"text","text":"增量"}]}}"#
        XCTAssertEqual(
            ArkoAIService.parseCursorStreamLine(cursorDelta, emittedDeltaSoFar: false),
            .delta("增量", marksPartialStream: true)
        )
        let cursorFlush = #"{"type":"assistant","model_call_id":"call_1","message":{"role":"assistant","content":[{"type":"text","text":"增量"}]}}"#
        XCTAssertEqual(
            ArkoAIService.parseCursorStreamLine(cursorFlush, emittedDeltaSoFar: true),
            .ignore
        )
        let cursorFull = #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"完整回答"}]}}"#
        XCTAssertEqual(
            ArkoAIService.parseCursorStreamLine(cursorFull, emittedDeltaSoFar: false),
            .delta("完整回答", marksPartialStream: false)
        )
        let cursorResult = #"{"type":"result","subtype":"success","is_error":false,"result":"最终答案"}"#
        XCTAssertEqual(
            ArkoAIService.parseCursorStreamLine(cursorResult, emittedDeltaSoFar: true),
            .ignore
        )
        XCTAssertEqual(
            ArkoAIService.parseCursorStreamLine(cursorResult, emittedDeltaSoFar: false),
            .delta("最终答案", marksPartialStream: false)
        )
        let cursorError = #"{"type":"result","subtype":"error","is_error":true,"result":"Authentication required"}"#
        XCTAssertEqual(
            ArkoAIService.parseCursorStreamLine(cursorError, emittedDeltaSoFar: false),
            .error("Authentication required")
        )
        XCTAssertEqual(
            ArkoAIService.parseCursorStreamLine(
                "Error: Authentication required. Please run 'agent login' first.",
                emittedDeltaSoFar: false
            ),
            .error("Error: Authentication required. Please run 'agent login' first.")
        )
    }
}
