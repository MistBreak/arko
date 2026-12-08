import Foundation
import ArkoBrowserCore

// MARK: - Parallel Offscreen Background Shadow Agent Pool (Zero Focus Hijacking)

struct ShadowInteractiveNodePreview: Sendable {
    let ref: String
    let role: String
    let label: String
    let editable: Bool
}

struct ShadowTaskResultItem: Sendable {
    let url: String
    let finalURL: String
    let title: String
    let excerpt: String
    let interactiveCount: Int
    let interactiveNodesPreview: [ShadowInteractiveNodePreview]
    let networkAPIs: [CapturedNetworkAPIPayload]
    let webMCPToolsJSON: String
    let promotedTabId: String?
}

/// Executes parallel multi-tab research, structured API extraction, and WebMCP discovery
/// inside invisible offscreen `Shadow Surfaces` sharing the active Space's `CefRequestContext` / `WKWebsiteDataStore`.
/// Surpasses Dia by never hijacking the user's cursor, focus, or foreground tab!
@MainActor
final class ArkoShadowAgentPool {
    private unowned let workspace: ArkoSharedWorkspace
    private let maxConcurrentShadowSurfaces = 4
    private(set) var activeShadowTaskCount: Int = 0

    init(workspace: ArkoSharedWorkspace) {
        self.workspace = workspace
    }

    func runParallelShadowHarvest(
        urls: [String],
        inSpace space: ArcSpaceModel,
        extractMode: String = "full",
        promoteFirstToTabIn vm: ArkoBrowserViewModel? = nil,
        timeoutSeconds: Double = 8.0
    ) async -> [ShadowTaskResultItem] {
        let sanitizedURLs = urls
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(maxConcurrentShadowSurfaces)
            .compactMap { raw -> String? in
                let decision = ArkoNativeRuntime.classifyOmnibox(raw, searchEngine: workspace.preferences.searchEngine)
                guard decision.isSafe,
                      decision.normalizedTarget.lowercased().hasPrefix("http://") ||
                      decision.normalizedTarget.lowercased().hasPrefix("https://")
                else { return nil }
                return decision.normalizedTarget
            }

        guard !sanitizedURLs.isEmpty else { return [] }

        activeShadowTaskCount += sanitizedURLs.count
        defer { activeShadowTaskCount = max(0, activeShadowTaskCount - sanitizedURLs.count) }

        let tasks: [Task<(Int, ShadowTaskResultItem), Never>] = sanitizedURLs.enumerated().map { idx, targetURL in
            let promoteTarget = (idx == 0) ? vm : nil
            let partition = space.profileDirectory
            let spaceId = space.id
            return Task { @MainActor in
                let item = await self.harvestSingleShadowURL(
                    targetURL,
                    partition: partition,
                    extractMode: extractMode,
                    promoteIn: promoteTarget,
                    spaceId: spaceId,
                    timeoutSeconds: timeoutSeconds
                )
                return (idx, item)
            }
        }

        var resultsByIndex: [Int: ShadowTaskResultItem] = [:]
        for t in tasks {
            let (idx, item) = await t.value
            resultsByIndex[idx] = item
        }

        return (0..<sanitizedURLs.count).compactMap { resultsByIndex[$0] }
    }

    private func harvestSingleShadowURL(
        _ targetURL: String,
        partition: String,
        extractMode: String,
        promoteIn vm: ArkoBrowserViewModel?,
        spaceId: String,
        timeoutSeconds: Double
    ) async -> ShadowTaskResultItem {
        let shadowId = "shadow-\(UUID().uuidString.prefix(10).lowercased())"
        var latestTitle = ""
        var latestURL = targetURL
        var didFinishLoad = false
        var loadWaiter: CheckedContinuation<Void, Never>?

        workspace.ephemeralEventHandlers[shadowId] = ArkoSharedWorkspace.EphemeralSurfaceCallbacks(
            onTitleChange: { t in
                if !t.isEmpty { latestTitle = t }
            },
            onURLChange: { u, _, _ in
                if !u.isEmpty && u != "about:blank" { latestURL = u }
            },
            onLoadingChange: { loading, prog in
                if !loading && prog >= 0.95 && !didFinishLoad {
                    didFinishLoad = true
                    let cont = loadWaiter
                    loadWaiter = nil
                    cont?.resume()
                }
            },
            onOpenNewTab: nil
        )

        // If promoting to a visible tab, acquire a regular surface so its NSView is immediately ready to mount
        let surface: WebSurfaceHandle
        if vm != nil {
            surface = workspace.surfaceBackend.acquireSurface(
                tabId: shadowId,
                partition: partition,
                initialURL: targetURL,
                isDark: workspace.effectiveIsDark,
                language: workspace.preferences.language,
                selectionToolbarEnabled: workspace.preferences.selectionToolbarEnabled
            )
        } else {
            surface = workspace.surfaceBackend.acquireShadowSurface(
                tabId: shadowId,
                partition: partition,
                initialURL: targetURL,
                isDark: workspace.effectiveIsDark,
                language: workspace.preferences.language
            )
        }

        let clampedTimeoutNs = UInt64(max(1.5, min(20.0, timeoutSeconds)) * 1_000_000_000)
        if !didFinishLoad {
            let timeoutTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: clampedTimeoutNs)
                if let cont = loadWaiter {
                    loadWaiter = nil
                    cont.resume()
                }
            }
            await withTaskCancellationHandler {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    if didFinishLoad || Task.isCancelled {
                        cont.resume()
                    } else {
                        loadWaiter = cont
                    }
                }
            } onCancel: {
                Task { @MainActor in
                    if let cont = loadWaiter {
                        loadWaiter = nil
                        cont.resume()
                    }
                }
            }
            timeoutTask.cancel()
        }

        if Task.isCancelled {
            workspace.ephemeralEventHandlers.removeValue(forKey: shadowId)
            surface.teardown()
            return ShadowTaskResultItem(
                url: targetURL,
                finalURL: latestURL,
                title: latestTitle,
                excerpt: "",
                interactiveCount: 0,
                interactiveNodesPreview: [],
                networkAPIs: [],
                webMCPToolsJSON: "[]",
                promotedTabId: nil
            )
        }

        // Brief settle window for SPA XHR/GraphQL responses & hydration
        try? await Task.sleep(nanoseconds: 140_000_000)

        workspace.ephemeralEventHandlers.removeValue(forKey: shadowId)

        let mode = extractMode.lowercased()
        let semantic = await surface.captureSemanticData()
        let netAPIs = await surface.captureStructuredNetworkPayloads()
        var webMCPJSON = "[]"
        if mode == "full" || mode == "webmcp" {
            webMCPJSON = (try? await surface.evaluateIsolatedJavaScript(
                "globalThis.$arko ? JSON.stringify(globalThis.$arko.discoverWebMCPTools()) : '[]'"
            )) ?? "[]"
        }

        var excerpt = ArkoNativeRuntime.redactSensitivePII(semantic.excerpt)
        if (mode == "reader" || excerpt.isEmpty), let reader = await surface.extractReaderArticle() {
            excerpt = ArkoNativeRuntime.redactSensitivePII(reader.content)
        } else if mode == "links" || mode == "tables" {
            let structured = (try? await surface.evaluateIsolatedJavaScript(
                "globalThis.$arko ? globalThis.$arko.extractStructuredData('\(mode)', '', '') : '{}'"
            )) ?? "{}"
            excerpt = ArkoNativeRuntime.redactSensitivePII(structured)
        }

        let nodesPreview: [ShadowInteractiveNodePreview] = semantic.nodes.prefix(24).enumerated().map { idx, n in
            ShadowInteractiveNodePreview(
                ref: "[e\(idx + 1)]",
                role: n.role,
                label: n.label,
                editable: n.editable
            )
        }

        var promotedTabId: String? = nil
        if let vm {
            let resolvedTitle = !latestTitle.isEmpty ? latestTitle : surface.currentTitle
            let adopted = vm.adoptLiveSurfaceAsTab(
                surface,
                url: !latestURL.isEmpty ? latestURL : targetURL,
                title: resolvedTitle,
                inSpace: spaceId,
                activate: false
            )
            promotedTabId = adopted.id
        } else {
            surface.teardown()
        }

        return ShadowTaskResultItem(
            url: targetURL,
            finalURL: !latestURL.isEmpty ? latestURL : targetURL,
            title: !latestTitle.isEmpty ? latestTitle : surface.currentTitle,
            excerpt: String(excerpt.prefix(6000)),
            interactiveCount: semantic.nodes.count,
            interactiveNodesPreview: nodesPreview,
            networkAPIs: netAPIs,
            webMCPToolsJSON: webMCPJSON,
            promotedTabId: promotedTabId
        )
    }
}
