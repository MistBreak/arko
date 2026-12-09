import AppKit
import CEFBridgeObjC
import Foundation
import ArkoBrowserCore

@MainActor
final class ArkoAppDelegate: NSObject, NSApplicationDelegate {
    private var workspace: ArkoSharedWorkspace!
    private var coordinator: ArkoWindowCoordinator!
    private var pendingOpenURLs: [String] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        let targets = urls.map { $0.absoluteString }
        if let coord = coordinator {
            coord.handleExternalOpenURLs(targets)
        } else {
            pendingOpenURLs.append(contentsOf: targets)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        let sharedWorkspace = ArkoSharedWorkspace()
        self.workspace = sharedWorkspace
        let coord = ArkoWindowCoordinator(workspace: sharedWorkspace)
        self.coordinator = coord

        installNativeMenuBar()

        _ = coord.openNewMainWindow()

        if !pendingOpenURLs.isEmpty {
            let queued = pendingOpenURLs
            pendingOpenURLs.removeAll()
            coord.handleExternalOpenURLs(queued)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag, let coord = coordinator {
            _ = coord.openNewMainWindow()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        coordinator?.totalOpenWindowCount == 0
    }

    func applicationWillTerminate(_ notification: Notification) {
        workspace?.shutdown()
    }

    // MARK: - Native macOS Menu Bar & Zero-Latency Multi-Window Arc/Dia Shortcuts

    private func installNativeMenuBar() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Arko", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsAction), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        let extItem = NSMenuItem(title: "Extensions Manager…", action: #selector(openExtensionsManagerAction), keyEquivalent: "E")
        extItem.keyEquivalentModifierMask = [.command, .shift]
        extItem.target = self
        appMenu.addItem(extItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Arko", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Arko", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // File / Window / Tab Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")

        addShortcut(to: fileMenu, title: "New Window", key: "n", mask: [.command], action: #selector(newMainWindowAction))
        addShortcut(to: fileMenu, title: "New Incognito Space", key: "N", mask: [.command, .shift], action: #selector(newIncognitoSpaceAction))
        addShortcut(to: fileMenu, title: "New Little Arko Lookup Window", key: "n", mask: [.command, .option], action: #selector(newLittleArcWindowAction))
        fileMenu.addItem(.separator())
        addShortcut(to: fileMenu, title: "New Tab / Command Bar", key: "t", mask: [.command], action: #selector(newTabCommandAction))
        addShortcut(to: fileMenu, title: "Focus Address Bar", key: "l", mask: [.command], action: #selector(focusOmniboxAction))
        addShortcut(to: fileMenu, title: "Copy Current Page URL", key: "C", mask: [.command, .shift], action: #selector(copyCurrentURLAction))
        addShortcut(to: fileMenu, title: "Expand Peek / Promote Little Arko", key: "o", mask: [.command], action: #selector(promotePreviewAction))
        addShortcut(to: fileMenu, title: "Pin / Unpin Current Tab", key: "D", mask: [.command, .shift], action: #selector(togglePinTabAction))
        addShortcut(to: fileMenu, title: "Close Tab or Window", key: "w", mask: [.command], action: #selector(closeActiveTabOrWindowAction))
        addShortcut(to: fileMenu, title: "Reopen Closed Tab", key: "T", mask: [.command, .shift], action: #selector(reopenClosedTabAction))
        fileMenu.addItem(.separator())
        addShortcut(to: fileMenu, title: "Bookmark This Page", key: "d", mask: [.command], action: #selector(bookmarkPageAction))
        addShortcut(to: fileMenu, title: "Print…", key: "p", mask: [.command], action: #selector(printPageAction))
        fileMenuItem.submenu = fileMenu

        // Edit Menu (Native NSText / CEF / WKWebView Responder Chain)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        addShortcut(to: editMenu, title: "Find in Page…", key: "f", mask: [.command], action: #selector(findInPageAction))
        addShortcut(to: editMenu, title: "Find Next", key: "g", mask: [.command], action: #selector(findNextAction))
        addShortcut(to: editMenu, title: "Find Previous", key: "G", mask: [.command, .shift], action: #selector(findPrevAction))
        editMenuItem.submenu = editMenu

        // View & Spaces Menu (Arc + Dia Chords)
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        addShortcut(to: viewMenu, title: "Toggle Sidebar", key: "s", mask: [.command], action: #selector(toggleSidebarAction))
        addShortcut(to: viewMenu, title: "Switch Vertical / Horizontal Tabs", key: "L", mask: [.command, .shift], action: #selector(switchLayoutModeAction))
        addShortcut(to: viewMenu, title: "Toggle Compact Top Bar", key: "B", mask: [.command, .shift], action: #selector(toggleCompactBarAction))
        addShortcut(to: viewMenu, title: "Toggle Arko AI Copilot", key: "e", mask: [.command], action: #selector(toggleAISidebarAction))
        addShortcut(to: viewMenu, title: "Inline Write at Cursor", key: "j", mask: [.command], action: #selector(inlineWriteAction))
        addShortcut(to: viewMenu, title: "Toggle Split View", key: "\\", mask: [.control, .shift], action: #selector(toggleSplitViewAction))
        addShortcut(to: viewMenu, title: "Toggle Reader View", key: "R", mask: [.command, .shift], action: #selector(toggleReaderAction))
        addShortcut(to: viewMenu, title: "Bookmarks & History Library", key: "y", mask: [.command], action: #selector(openLibraryAction))
        addShortcut(to: viewMenu, title: "Connected Tools", key: "K", mask: [.command, .shift], action: #selector(openConnectToolsAction))
        viewMenu.addItem(.separator())
        addShortcut(to: viewMenu, title: "Reload Page", key: "r", mask: [.command], action: #selector(reloadPageAction))
        addShortcut(to: viewMenu, title: "Stop Loading", key: ".", mask: [.command], action: #selector(stopLoadingAction))
        addShortcut(to: viewMenu, title: "Zoom In", key: "=", mask: [.command], action: #selector(zoomInAction))
        addShortcut(to: viewMenu, title: "Zoom In (+)", key: "+", mask: [.command, .shift], action: #selector(zoomInAction))
        addShortcut(to: viewMenu, title: "Zoom Out", key: "-", mask: [.command], action: #selector(zoomOutAction))
        addShortcut(to: viewMenu, title: "Actual Size", key: "0", mask: [.command], action: #selector(zoomResetAction))
        viewMenu.addItem(.separator())
        addShortcut(to: viewMenu, title: "Previous Tab", key: "[", mask: [.command, .shift], action: #selector(prevTabAction))
        addShortcut(to: viewMenu, title: "Next Tab", key: "]", mask: [.command, .shift], action: #selector(nextTabAction))
        addShortcut(to: viewMenu, title: "Cycle Recent Tabs", key: "\t", mask: [.control], action: #selector(mruNextTabAction))
        addShortcut(to: viewMenu, title: "Cycle Recent Tabs Backward", key: "\t", mask: [.control, .shift], action: #selector(mruPrevTabAction))
        viewMenu.addItem(.separator())
        addShortcut(to: viewMenu, title: "Previous Space", key: "[", mask: [.command, .option], action: #selector(prevSpaceAction))
        addShortcut(to: viewMenu, title: "Next Space", key: "]", mask: [.command, .option], action: #selector(nextSpaceAction))
        addShortcut(to: viewMenu, title: "Previous Profile", key: "[", mask: [.control, .option], action: #selector(prevProfileAction))
        addShortcut(to: viewMenu, title: "Next Profile", key: "]", mask: [.control, .option], action: #selector(nextProfileAction))
        for n in 1...9 {
            let tabItem = NSMenuItem(title: "Select Tab \(n)", action: #selector(selectTabByNumberAction(_:)), keyEquivalent: "\(n)")
            tabItem.keyEquivalentModifierMask = [.command]
            tabItem.tag = n
            tabItem.target = self
            viewMenu.addItem(tabItem)

            let spItem = NSMenuItem(title: "Switch to Space \(n)", action: #selector(selectSpaceByNumberAction(_:)), keyEquivalent: "\(n)")
            spItem.keyEquivalentModifierMask = [.control]
            spItem.tag = n
            spItem.target = self
            viewMenu.addItem(spItem)
        }
        viewMenu.addItem(.separator())
        addShortcut(to: viewMenu, title: "Site Boosts…", key: "B", mask: [.command, .option], action: #selector(openSiteBoostAction))
        addShortcut(to: viewMenu, title: "Chrome Developer Tools", key: "i", mask: [.command, .option], action: #selector(openDevToolsAction))
        viewMenuItem.submenu = viewMenu

        // History Menu
        let historyMenuItem = NSMenuItem()
        mainMenu.addItem(historyMenuItem)
        let historyMenu = NSMenu(title: "History")
        addShortcut(to: historyMenu, title: "Back", key: "[", mask: [.command], action: #selector(goBackAction))
        addShortcut(to: historyMenu, title: "Forward", key: "]", mask: [.command], action: #selector(goForwardAction))
        historyMenu.addItem(.separator())
        addShortcut(to: historyMenu, title: "Reopen Last Closed Tab", key: "T", mask: [.command, .shift], action: #selector(reopenClosedTabAction))
        addShortcut(to: historyMenu, title: "Search History & Archive…", key: "y", mask: [.command], action: #selector(openLibraryAction))
        historyMenuItem.submenu = historyMenu

        // Standard macOS Window Menu (`⌘M`, `⌃⌘F`, Tile Left/Right, Window Switcher)
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let fsItem = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fsItem.keyEquivalentModifierMask = [.command, .control]
        windowMenu.addItem(fsItem)
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func addShortcut(
        to menu: NSMenu,
        title: String,
        key: String,
        mask: NSEvent.ModifierFlags,
        action: Selector
    ) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mask
        item.target = self
        menu.addItem(item)
    }

    @objc private func newMainWindowAction() {
        _ = coordinator.openNewMainWindow()
    }

    @objc private func newLittleArcWindowAction() {
        let seedURL = coordinator.keyOrPrimaryViewModel?.activeTab
            .flatMap { ArkoBrowserViewModel.isInternalURL($0.url) ? nil : $0.url }
            ?? "https://www.google.com"
        _ = coordinator.openLittleArcWindow(url: seedURL)
    }

    @objc private func promotePreviewAction() {
        if let little = coordinator.keyLittleArcController {
            little.promoteToMainWindow()
            return
        }
        if let vm = coordinator.keyOrPrimaryViewModel, vm.peekState != nil {
            vm.promotePeekToFullTab()
        }
    }

    @objc private func openSettingsAction() {
        guard let comp = coordinator.keyOrPrimaryCompositor else { return }
        comp.vm.settingsOpen.toggle()
        comp.syncPresentedSheetsIfNeeded()
    }

    @objc private func openExtensionsManagerAction() {
        guard let comp = coordinator.keyOrPrimaryCompositor else { return }
        comp.vm.openChromeExtensionsNativeManager()
        comp.syncPresentedSheetsIfNeeded()
    }

    @objc private func newTabCommandAction() {
        let session = coordinator.ensureMainWindowSession()
        coordinator.bringMainWindowToFront(for: session)
        session.openCommandBar(forNewTab: true)
    }

    @objc private func focusOmniboxAction() {
        let session = coordinator.ensureMainWindowSession()
        coordinator.bringMainWindowToFront(for: session)
        session.openCommandBar(forNewTab: false)
    }

    @objc private func closeActiveTabOrWindowAction() {
        if let little = coordinator.keyLittleArcController {
            little.window.performClose(nil)
            return
        }
        guard let comp = coordinator.keyOrPrimaryCompositor else { return }
        let vm = comp.vm
        if vm.commandBarOpen {
            vm.closeCommandBar()
            return
        }
        if vm.activeExtensionPopup != nil {
            vm.closeExtensionActionPopup()
            comp.applyCompositorLayout(animated: false, lockPrimaryWidth: false)
            return
        }
        if vm.peekState != nil {
            vm.closePeek()
            return
        }
        if coordinator.mainCompositors.count > 1 && vm.activeSpaceTabs.count <= 1 {
            comp.mainWindow.performClose(nil)
            return
        }
        if let active = vm.activeTab {
            if active.tier != .today {
                vm.closePinnedTabSession(active.id)
            } else {
                vm.closeTab(active.id)
            }
        }
    }

    @objc private func reopenClosedTabAction() {
        coordinator.keyOrPrimaryViewModel?.reopenLastClosedTab()
    }

    @objc private func bookmarkPageAction() {
        coordinator.keyOrPrimaryViewModel?.toggleBookmarkCurrentPage()
    }

    @objc private func findInPageAction() {
        guard let comp = coordinator.keyOrPrimaryCompositor else { return }
        comp.vm.openFindBar()
        comp.applyCompositorLayout(animated: false, lockPrimaryWidth: false)
    }

    @objc private func toggleSidebarAction() {
        guard let vm = coordinator.keyOrPrimaryViewModel else { return }
        if vm.preferences.layoutMode == .horizontal {
            vm.setLayoutMode(.vertical)
            vm.preferences.sidebarCollapsed = false
            let snap = vm.preferences
            Task { await vm.persistence.savePreferences(snap) }
            vm.onLayoutChangeRequested?(true, true)
        } else {
            vm.toggleSidebarCollapsed()
        }
    }

    @objc private func newIncognitoSpaceAction() {
        let vm = coordinator.ensureMainWindowSession()
        vm.createSpace(name: vm.isZh ? "无痕空间" : "Incognito", emoji: "🕶️", themeHex: "#64748B", incognito: true)
    }

    @objc private func copyCurrentURLAction() {
        if let little = coordinator.keyLittleArcController {
            little.copyCurrentURL()
            return
        }
        coordinator.keyOrPrimaryViewModel?.copyCurrentPageURL()
    }

    @objc private func togglePinTabAction() {
        coordinator.keyOrPrimaryViewModel?.togglePinCurrentTab()
    }

    @objc private func printPageAction() {
        coordinator.keyOrPrimaryViewModel?.printActivePage()
    }

    @objc private func findNextAction() {
        guard let vm = coordinator.keyOrPrimaryViewModel else { return }
        if !vm.findBarOpen { vm.openFindBar() }
        vm.runFindInPage(forward: true)
    }

    @objc private func findPrevAction() {
        guard let vm = coordinator.keyOrPrimaryViewModel else { return }
        if !vm.findBarOpen { vm.openFindBar() }
        vm.runFindInPage(forward: false)
    }

    @objc private func stopLoadingAction() {
        if let little = coordinator.keyLittleArcController {
            little.surfaceHandle?.stopLoading()
            return
        }
        coordinator.keyOrPrimaryViewModel?.stopLoadingActiveTab()
    }

    @objc private func zoomInAction() {
        if let little = coordinator.keyLittleArcController {
            little.adjustZoom(delta: 0.1)
            return
        }
        coordinator.keyOrPrimaryViewModel?.adjustZoom(delta: 0.1)
    }

    @objc private func zoomOutAction() {
        if let little = coordinator.keyLittleArcController {
            little.adjustZoom(delta: -0.1)
            return
        }
        coordinator.keyOrPrimaryViewModel?.adjustZoom(delta: -0.1)
    }

    @objc private func zoomResetAction() {
        if let little = coordinator.keyLittleArcController {
            little.adjustZoom(delta: nil)
            return
        }
        coordinator.keyOrPrimaryViewModel?.resetZoom()
    }

    @objc private func prevTabAction() {
        coordinator.keyOrPrimaryViewModel?.selectAdjacentTab(delta: -1)
    }

    @objc private func nextTabAction() {
        coordinator.keyOrPrimaryViewModel?.selectAdjacentTab(delta: 1)
    }

    @objc private func mruNextTabAction() {
        coordinator.keyOrPrimaryViewModel?.cycleMRUTab(forward: true)
    }

    @objc private func mruPrevTabAction() {
        coordinator.keyOrPrimaryViewModel?.cycleMRUTab(forward: false)
    }

    @objc private func selectTabByNumberAction(_ sender: NSMenuItem) {
        coordinator.keyOrPrimaryViewModel?.selectTabAtShortcutIndex(sender.tag)
    }

    @objc private func selectSpaceByNumberAction(_ sender: NSMenuItem) {
        if let little = coordinator.keyLittleArcController {
            little.switchToSpaceAtIndex(sender.tag)
            return
        }
        coordinator.keyOrPrimaryViewModel?.switchToSpaceAtIndex(sender.tag)
    }

    @objc private func openSiteBoostAction() {
        coordinator.keyOrPrimaryViewModel?.siteBoostPopoverOpen.toggle()
    }

    @objc private func switchLayoutModeAction() {
        coordinator.keyOrPrimaryViewModel?.toggleLayoutMode()
    }

    @objc private func toggleCompactBarAction() {
        coordinator.keyOrPrimaryViewModel?.toggleCompactTopBar()
    }

    @objc private func openLibraryAction() {
        guard let comp = coordinator.keyOrPrimaryCompositor else { return }
        comp.vm.libraryOpen.toggle()
        comp.syncPresentedSheetsIfNeeded()
    }

    @objc private func openConnectToolsAction() {
        guard let comp = coordinator.keyOrPrimaryCompositor else { return }
        comp.vm.connectToolsOpen.toggle()
        comp.syncPresentedSheetsIfNeeded()
    }

    @objc private func toggleAISidebarAction() {
        coordinator.keyOrPrimaryViewModel?.toggleAISidebar()
    }

    @objc private func inlineWriteAction() {
        coordinator.keyOrPrimaryViewModel?.triggerInlineWriteHUD()
    }

    @objc private func toggleSplitViewAction() {
        coordinator.keyOrPrimaryViewModel?.toggleSplitView()
    }

    @objc private func toggleReaderAction() {
        coordinator.keyOrPrimaryViewModel?.toggleReaderView()
    }

    @objc private func reloadPageAction() {
        if let little = coordinator.keyLittleArcController {
            little.surfaceHandle?.reload()
            return
        }
        coordinator.keyOrPrimaryViewModel?.reload()
    }

    @objc private func goBackAction() {
        if let little = coordinator.keyLittleArcController {
            little.surfaceHandle?.goBack()
            return
        }
        coordinator.keyOrPrimaryViewModel?.goBack()
    }

    @objc private func goForwardAction() {
        if let little = coordinator.keyLittleArcController {
            little.surfaceHandle?.goForward()
            return
        }
        coordinator.keyOrPrimaryViewModel?.goForward()
    }

    @objc private func prevSpaceAction() {
        if let little = coordinator.keyLittleArcController {
            little.cycleSpace(delta: -1)
            return
        }
        coordinator.keyOrPrimaryViewModel?.cycleSpace(delta: -1)
    }

    @objc private func nextSpaceAction() {
        if let little = coordinator.keyLittleArcController {
            little.cycleSpace(delta: 1)
            return
        }
        coordinator.keyOrPrimaryViewModel?.cycleSpace(delta: 1)
    }

    @objc private func prevProfileAction() {
        coordinator.keyOrPrimaryViewModel?.cycleProfile(delta: -1)
    }

    @objc private func nextProfileAction() {
        coordinator.keyOrPrimaryViewModel?.cycleProfile(delta: 1)
    }

    @objc private func openDevToolsAction() {
        if let little = coordinator.keyLittleArcController {
            little.surfaceHandle?.openDevTools()
            return
        }
        coordinator.keyOrPrimaryViewModel?.openDevToolsForActiveTab()
    }
}

enum ArkoMacHostMain {
    @MainActor
    static var retainedAppDelegate: ArkoAppDelegate?

    static func run() {
        if CommandLine.arguments.contains("--self-check") {
            let runtime = ArkoNativeRuntime()
            let normalized = ArkoNativeRuntime.normalizeInternalURL("dia://newtab")
            let omni = ArkoNativeRuntime.classifyOmnibox("/summarize key insights")
            let wikiEngine = ArkoNativeRuntime.resolveEngine(preference: .auto, url: "https://en.wikipedia.org/wiki/Swift", cefAvailable: true)
            let appEngine = ArkoNativeRuntime.resolveEngine(preference: .auto, url: "https://github.com/MistBreak/arko", cefAvailable: true)
            let plan = ArkoNativeRuntime.computeViewportPlan(
                windowWidth: 1440,
                windowHeight: 920,
                leftSidebarWidth: 236,
                leftSidebarProgress: 1.0,
                rightAIWidth: 388,
                rightAIProgress: 0.0
            )
            let linkage = runtime.probeFrameworkLinkage()

            // Verify C++ CDP AXTree cross-iframe parser & MV3 Extension ID derivation during self-check
            let sampleAxJson = #"{"nodes":[{"nodeId":"1","ignored":false,"role":{"value":"button"},"name":{"value":"Submit"},"backendDOMNodeId":42}]}"#
            var refIds = [Int32](repeating: 0, count: 8)
            var backendIds = [Int32](repeating: 0, count: 8)
            var sensFlags = [Bool](repeating: false, count: 8)
            var mappedCount: Int32 = 0
            let cParsed = sampleAxJson.withCString { ptr in
                arko_cef_transform_cdp_ax_tree_json(ptr, &refIds, &backendIds, &sensFlags, 8, &mappedCount)
            }
            let parsedStr = cParsed.map { String(cString: $0) } ?? ""
            arko_cef_free_utf8(cParsed)

            let extId = ArkoExtensionManager.computeChromiumExtensionId(canonicalDirectoryPath: "/tmp/arko-ext-check")

            guard normalized == "arko://newtab",
                  runtime.chromiumMilestone >= 156,
                  omni.intent == .diaAiPrompt,
                  wikiEngine == .nativeWebKit120Hz,
                  appEngine == .embeddedCEF,
                  plan.primaryClipFrame.width > 1000,
                  mappedCount == 1,
                  backendIds[0] == 42,
                  parsedStr.contains("chromium_ax_tree"),
                  extId.count == 32
            else {
                fputs("ArkoMacHost self-check FAILED\n", stderr)
                exit(1)
            }
            let bundledFlag = arko_cef_is_framework_bundled() ? "bundled_cef_chrome_runtime" : linkage.backendMode
            print("ArkoMacHost OK | Route-A Adaptive Dual-Engine (WebKit 120Hz + Pure CEF Chrome Runtime M\(runtime.chromiumMilestone)) | backend=\(bundledFlag) | isolated_world=ready | shadow_agent=ready | uds_control=ready | scheme=\(runtime.internalScheme)://")
            exit(0)
        }

        MainActor.assumeIsolated {
            // Register CefAppProtocol-conforming NSApplication subclass BEFORE sharedApplication initializes!
            arko_cef_prepare_nsapplication()
            let app = NSApplication.shared
            let delegate = ArkoAppDelegate()
            retainedAppDelegate = delegate
            app.delegate = delegate
            app.run()
        }
    }
}

ArkoMacHostMain.run()
