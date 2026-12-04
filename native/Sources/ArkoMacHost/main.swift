import AppKit
import SwiftUI
import ArkoBrowserCore

@MainActor
final class ArkoAppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    let viewModel = BrowserViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMenuBar()

        let contentView = ArkoMainBrowserView(vm: viewModel)
            .frame(minWidth: 1080, minHeight: 700)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1380, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Arko Native"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = false
        win.center()
        win.contentView = NSHostingView(rootView: contentView)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func setupMenuBar() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Arko Native", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // File / Tab Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Command Bar / New Tab…", action: #selector(openCommandBar), keyEquivalent: "t")
        fileMenu.addItem(withTitle: "Focus Address Bar…", action: #selector(openCommandBar), keyEquivalent: "l")
        fileMenu.addItem(withTitle: "Close Tab", action: #selector(closeCurrentTab), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu

        // View / Workspace Menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Toggle Arc Sidebar", action: #selector(toggleSidebar), keyEquivalent: "s")
        viewMenu.addItem(withTitle: "Toggle Split View", action: #selector(toggleSplitView), keyEquivalent: "d")
        viewMenu.addItem(withTitle: "Toggle Dia Assistant", action: #selector(toggleDiaSidebar), keyEquivalent: "e")
        viewMenu.addItem(withTitle: "Reload Tab", action: #selector(reloadTab), keyEquivalent: "r")
        viewMenuItem.submenu = viewMenu

        // Edit Menu (enables standard ⌘C / ⌘V / ⌘A inside text fields & WebViews)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openCommandBar() {
        viewModel.commandInput = ""
        viewModel.isCommandBarPresented = true
    }

    @objc private func closeCurrentTab() {
        if let id = viewModel.activeTabId {
            viewModel.closeTab(id)
        }
    }

    @objc private func toggleSidebar() {
        withAnimation(.snappy) { viewModel.isSidebarVisible.toggle() }
    }

    @objc private func toggleSplitView() {
        viewModel.toggleSplitView()
    }

    @objc private func toggleDiaSidebar() {
        withAnimation(.snappy) { viewModel.isDiaSidebarVisible.toggle() }
    }

    @objc private func reloadTab() {
        viewModel.reloadActive()
    }

    @objc private func openSettings() {
        viewModel.isAISettingsPresented = true
    }
}

enum ArkoMacHostMain {
    static func run() {
        if CommandLine.arguments.contains("--self-check") {
            let runtime = ArkoNativeRuntime()
            let okSpace = runtime.registerSpace(spaceId: "space-default", profileDirectory: "Profile-Default")
            let tab = runtime.createTab(inSpace: "space-default", url: "dia://newtab", tier: .pinned)
            let omni = ArkoNativeRuntime.classifyOmnibox("/summarize key insights")

            guard okSpace,
                  let created = tab,
                  created.url == "arko://newtab",
                  runtime.chromiumMilestone >= 159,
                  omni.intent == .diaAiPrompt,
                  runtime.isDiaMojoAIEnabled,
                  runtime.isFullExtensionsEnabled
            else {
                fputs("ArkoMacHost self-check FAILED\n", stderr)
                exit(1)
            }
            print("ArkoMacHost OK | Chromium M\(runtime.chromiumMilestone) (\(runtime.chromiumBaselineVersion)) | scheme=\(runtime.internalScheme)://")
            exit(0)
        }

        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = ArkoAppDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}

ArkoMacHostMain.run()
