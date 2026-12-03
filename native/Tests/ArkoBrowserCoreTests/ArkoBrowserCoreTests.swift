import XCTest
@testable import ArkoBrowserCore

final class ArkoBrowserCoreTests: XCTestCase {
    func testSwiftCxxEngineBuildMetadataAndLegacySchemeMigration() {
        let runtime = ArkoNativeRuntime(chromiumVersion: "136.0.7103.93")
        XCTAssertEqual(runtime.chromiumBaselineVersion, "136.0.7103.93")
        XCTAssertEqual(runtime.internalScheme, "arko")
        XCTAssertTrue(runtime.isDiaMojoAIEnabled)
        XCTAssertTrue(runtime.isFullExtensionsEnabled)

        XCTAssertTrue(runtime.registerSpace(spaceId: "work", profileDirectory: "Profile-Work"))
        XCTAssertEqual(runtime.profileDirectory(forSpace: "work"), "Profile-Work")

        // Legacy dia:// URLs must transparently normalize to arko:// at the C++ engine layer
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

    func testDiaNativeAXTreeSemanticSnapshotAndPromptFormatting() {
        let runtime = ArkoNativeRuntime()
        runtime.registerSpace(spaceId: "research", profileDirectory: "Profile-Research")
        guard let tab = runtime.createTab(inSpace: "research", url: "https://arxiv.org/abs/2501.00001") else {
            XCTFail("Expected tab creation to succeed")
            return
        }
        runtime.navigate(tabId: tab.id, to: "https://arxiv.org/abs/2501.00001", title: "Native AI Browsers")

        let seeded = runtime.seedSemanticAXNodes(
            tabId: tab.id,
            selectedText: "Zero-copy Mojo IPC outperforms DOM scraping.",
            nodes: [
                (id: 101, role: "heading", label: "Abstract", value: "", interactive: false, editable: false),
                (id: 102, role: "link", label: "Download PDF", value: "", interactive: true, editable: false),
                (id: 103, role: "textbox", label: "Search papers", value: "", interactive: true, editable: true)
            ]
        )
        XCTAssertTrue(seeded)

        guard let ctx = runtime.captureDiaContext(tabId: tab.id) else {
            XCTFail("Expected Dia semantic context")
            return
        }
        // Non-interactive static nodes are filtered; interactive & editable nodes get deterministic [e1]..[eN] refs
        XCTAssertEqual(ctx.elements.count, 2)
        XCTAssertEqual(ctx.elements[0].refTag, "[e1]")
        XCTAssertEqual(ctx.elements[0].label, "Download PDF")
        XCTAssertFalse(ctx.elements[0].isEditable)

        XCTAssertEqual(ctx.elements[1].refTag, "[e2]")
        XCTAssertTrue(ctx.elements[1].isEditable)

        let promptBlock = ctx.renderAgentPromptBlock()
        XCTAssertTrue(promptBlock.contains("[@tab id=\(tab.id) space=research] Native AI Browsers"))
        XCTAssertTrue(promptBlock.contains("[e2] <textbox> [editable] \"Search papers\""))
    }
}
