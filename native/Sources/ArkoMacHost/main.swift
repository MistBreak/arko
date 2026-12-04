import AppKit
import Foundation
import ArkoBrowserCore

@MainActor
final class ArkoAppDelegate: NSObject, NSApplicationDelegate {
    private var compositor: NativeBrowserCompositor?
    private var pendingExternalOpenTargets: [String] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        let mapped = urls.map { $0.isFileURL ? $0.path : $0.absoluteString }
        if let comp = compositor {
            comp.daemon.sendFrame(["type": "app-open-targets", "targets": mapped])
        } else {
            pendingExternalOpenTargets.append(contentsOf: mapped)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupStandardEditAndAppMenu()

        let resolved = Self.resolveAppAssets()
        guard let shellJS = try? String(contentsOfFile: resolved.shellPreloadPath, encoding: .utf8),
              let webJS = try? String(contentsOfFile: resolved.webPreloadPath, encoding: .utf8)
        else {
            let alert = NSAlert()
            alert.messageText = "Arko Native Assets Missing"
            alert.informativeText = "Could not load compiled shell/web preload bundles at \(resolved.appRootPath). Run `pnpm run pack`."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        let comp = NativeBrowserCompositor(shellPreloadJS: shellJS, webPreloadJS: webJS)
        self.compositor = comp
        let protoDefaults = NativeBrowserCompositor.checkCurrentDefaultProtocols()

        do {
            try comp.daemon.launch(
                nodeBinaryPath: resolved.nodeBinaryPath,
                daemonScriptPath: resolved.daemonScriptPath,
                appRootPath: resolved.appRootPath,
                appVersion: resolved.appVersion,
                isPackaged: resolved.isPackaged,
                isDefaultHttp: protoDefaults.http,
                isDefaultHttps: protoDefaults.https
            )
            if !pendingExternalOpenTargets.isEmpty {
                let queued = pendingExternalOpenTargets
                pendingExternalOpenTargets.removeAll()
                comp.daemon.sendFrame(["type": "app-open-targets", "targets": queued])
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Arko Engine Startup Error"
            alert.informativeText = "Failed to launch Node runtime (\(resolved.nodeBinaryPath)): \(error.localizedDescription)"
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        compositor?.daemon.terminate()
    }

    private func setupStandardEditAndAppMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Arko", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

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
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private struct ResolvedAssets {
        let nodeBinaryPath: String
        let appRootPath: String
        let daemonScriptPath: String
        let shellPreloadPath: String
        let webPreloadPath: String
        let appVersion: String
        let isPackaged: Bool
    }

    private static func resolveAppAssets() -> ResolvedAssets {
        let fm = FileManager.default
        let info = Bundle.main.infoDictionary ?? [:]
        let appVersion = (info["CFBundleShortVersionString"] as? String) ?? "0.4.0-chromium.3"

        // Check bundled `Contents/Resources/app` first (packaged Arko Native.app), otherwise workspace root
        let bundledAppRoot = Bundle.main.resourceURL?.appendingPathComponent("app").path
        let appRoot: String
        let isPackaged: Bool
        if let bundledAppRoot, fm.fileExists(atPath: bundledAppRoot + "/out/native/arko-engine-daemon.cjs") {
            appRoot = bundledAppRoot
            isPackaged = true
        } else {
            appRoot = ProcessInfo.processInfo.environment["ARKO_DEV_REPO_ROOT"] ?? fm.currentDirectoryPath
            isPackaged = false
        }

        var nodeCandidates: [String] = []
        if let bundledNode = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("arko-node").path {
            nodeCandidates.append(bundledNode)
        }
        if let envNode = ProcessInfo.processInfo.environment["ARKO_NODE_BINARY"], !envNode.isEmpty {
            nodeCandidates.append(envNode)
        }
        if let plistNode = info["ArkoNodeBinaryPath"] as? String, !plistNode.isEmpty {
            nodeCandidates.append(plistNode)
        }
        nodeCandidates.append(contentsOf: [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            NSHomeDirectory() + "/.volta/bin/node",
            NSHomeDirectory() + "/Library/pnpm/nodejs/current/bin/node"
        ])
        let nodeBin = nodeCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) ?? "/usr/bin/env"

        return ResolvedAssets(
            nodeBinaryPath: nodeBin,
            appRootPath: appRoot,
            daemonScriptPath: appRoot + "/out/native/arko-engine-daemon.cjs",
            shellPreloadPath: appRoot + "/out/native/shell-preload.iife.js",
            webPreloadPath: appRoot + "/out/native/web-preload.iife.js",
            appVersion: appVersion,
            isPackaged: isPackaged
        )
    }
}

enum ArkoMacHostMain {
    @MainActor
    static var retainedAppDelegate: ArkoAppDelegate?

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
            retainedAppDelegate = delegate
            app.delegate = delegate
            app.run()
        }
    }
}

ArkoMacHostMain.run()
