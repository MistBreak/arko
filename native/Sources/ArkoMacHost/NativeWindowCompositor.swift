import AppKit
import CEFBridgeObjC
import QuartzCore
import SwiftUI
import ArkoBrowserCore

@MainActor
private final class FlippedLayerView: NSView {
    override var isFlipped: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        layerContentsRedrawPolicy = .never
    }
}

@MainActor
private final class NonHitTestingFlippedLayerView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        layerContentsRedrawPolicy = .never
    }
}

/// Transparent click-through root view for the Hardware HUD Overlay Child Window.
/// Returns `nil` when no visible subview claims the hit point so clicks pass directly to underlying web surfaces.
@MainActor
private final class OverlayRootPassthroughView: NSView {
    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

@MainActor
protocol ArkoFirstMouseDispatchingWindow: AnyObject {
    var isDispatchingNonKeyMouseDown: Bool { get }
}

/// Primary browser `NSWindow` that seamlessly reclaims `keyWindow` focus before dispatching mouse clicks
/// whenever an embedded `CEF_RUNTIME_STYLE_CHROME` child `NSWindow` (or HUD overlay child window) currently holds key focus,
/// and enables 1-click tab selection inside SwiftUI `ScrollView`s even when activating Arko from another app.
@MainActor
private final class ArkoMainWindow: NSWindow, ArkoFirstMouseDispatchingWindow {
    private(set) var isDispatchingNonKeyMouseDown: Bool = false

    private func isPointOnStandardWindowButtons(_ windowPoint: NSPoint) -> Bool {
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for kind in types {
            if let btn = standardWindowButton(kind), !btn.isHidden {
                let pt = btn.convert(windowPoint, from: nil)
                if btn.bounds.insetBy(dx: -2, dy: -2).contains(pt) {
                    return true
                }
            }
        }
        return false
    }

    override func sendEvent(_ event: NSEvent) {
        if (event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown),
           !isKeyWindow,
           attachedSheet == nil,
           !event.modifierFlags.contains(.command),
           !isPointOnStandardWindowButtons(event.locationInWindow) {
            if NSApp.isActive {
                makeKey()
            }
            if !isKeyWindow && event.type == .leftMouseDown {
                isDispatchingNonKeyMouseDown = true
                defer { isDispatchingNonKeyMouseDown = false }
                super.sendEvent(event)
                return
            }
        }
        super.sendEvent(event)
    }
}

/// Topmost transparent child `NSWindow` ordered above all `CEF_RUNTIME_STYLE_CHROME` child windows in WindowServer.
/// Eliminates the legacy `modalOverlayOccluded` blank-screen hack so `⌘T` Command Bar, Hover-Peek Sidebar,
/// `⌘J` Inline Write, Find Bar, and Peek Cards float live with backdrop blur above active Chromium & WebKit tabs!
@MainActor
private final class ArkoHardwareOverlayWindow: NSWindow, ArkoFirstMouseDispatchingWindow {
    var allowsKeyFocus: (() -> Bool)?
    private(set) var isDispatchingNonKeyMouseDown: Bool = false

    override var canBecomeKey: Bool {
        allowsKeyFocus?() ?? false
    }

    override var canBecomeMain: Bool {
        false
    }

    override func sendEvent(_ event: NSEvent) {
        if (event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown),
           !isKeyWindow,
           canBecomeKey,
           !event.modifierFlags.contains(.command) {
            if NSApp.isActive {
                makeKey()
            }
            if !isKeyWindow && event.type == .leftMouseDown {
                isDispatchingNonKeyMouseDown = true
                defer { isDispatchingNonKeyMouseDown = false }
                super.sendEvent(event)
                return
            }
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class ClickDismissBackdropView: NSView {
    override var isFlipped: Bool { true }
    var onClickedOutside: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClickedOutside?()
    }
}

/// Interactive 10pt AppKit sash view for 0ms synchronous drag resizing (Sidebar, Split View, Right AI Sidebar)
/// with hover grip pill indicator and double-click 50:50 reset.
@MainActor
private final class InteractiveSashView: NSView {
    override var isFlipped: Bool { true }
    var showsGripHandle: Bool = false {
        didSet { needsDisplay = true }
    }
    var isDarkTheme: Bool = true {
        didSet { needsDisplay = true }
    }
    var onDragWindowX: ((CGFloat, _ ended: Bool) -> Void)?
    var onDoubleClick: (() -> Void)?

    private var isHovering = false {
        didSet { needsDisplay = true }
    }
    private var isDragging = false {
        didSet { needsDisplay = true }
    }
    private var trackingRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingRef { removeTrackingArea(trackingRef) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard showsGripHandle else { return }
        let pillH: CGFloat = isDragging ? 72 : (isHovering ? 54 : 44)
        let pillW: CGFloat = 4
        let pillRect = NSRect(
            x: (bounds.width - pillW) * 0.5,
            y: (bounds.height - pillH) * 0.5,
            width: pillW,
            height: pillH
        )
        let alpha: CGFloat = isDragging ? 0.85 : (isHovering ? 0.45 : 0.16)
        let color = isDarkTheme
            ? NSColor.white.withAlphaComponent(alpha)
            : NSColor.black.withAlphaComponent(alpha)
        color.setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: 2, yRadius: 2).fill()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2, let onDoubleClick {
            onDoubleClick()
            return
        }
        guard let win = window else { return }
        isDragging = true
        defer { isDragging = false }
        while let next = win.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            var shouldBreak = false
            autoreleasepool {
                let loc = win.contentView?.convert(next.locationInWindow, from: nil) ?? next.locationInWindow
                if next.type == .leftMouseDragged {
                    onDragWindowX?(loc.x, false)
                } else {
                    onDragWindowX?(loc.x, true)
                    shouldBreak = true
                }
            }
            if shouldBreak { break }
        }
    }
}

@MainActor
private final class ChromelessFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        // SwiftUI's internal `HostingScrollView` / `PlatformGroupContainer` returns `false` from `acceptsFirstMouse(for:)`.
        // During a cross-app activating click (`!window.isKeyWindow`), returning `self` allows AppKit to query our
        // `acceptsFirstMouse -> true` and route the first click directly to SwiftUI's gesture recognizers!
        if !(hit is NSTextView),
           !(hit is NSTextField),
           (window as? ArkoFirstMouseDispatchingWindow)?.isDispatchingNonKeyMouseDown == true {
            return self
        }
        return hit
    }
}

@MainActor
func makeChromelessHostingView<Content: View>(rootView: Content) -> NSHostingView<Content> {
    let hv = ChromelessFirstMouseHostingView(rootView: rootView)
    if #available(macOS 13.0, *) {
        hv.safeAreaRegions = []
    }
    hv.sizingOptions = []
    return hv
}

/// Hosts SwiftUI top-layer floating overlays (Command Bar `⌘T`, Hover-Peek Sidebar, `⌘J` HUD, Toasts)
/// directly above WebSurfaces while passing mouse/trackpad events through transparent regions at 0ms cost.
@MainActor
private final class PassthroughOverlayHostingView<Content: View>: NSHostingView<Content> {
    var shouldCaptureAllEvents: (() -> Bool)?
    var activeRectProvider: (() -> NSRect?)?

    required init(rootView: Content) {
        super.init(rootView: rootView)
        if #available(macOS 13.0, *) {
            self.safeAreaRegions = []
        }
        self.sizingOptions = []
    }

    @available(*, unavailable)
    @MainActor @preconcurrency dynamic required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let resolvedHit: NSView?
        if shouldCaptureAllEvents?() == true {
            resolvedHit = super.hitTest(point)
        } else {
            let ptInSelf = convert(point, from: superview)
            if let rect = activeRectProvider?(), rect.contains(ptInSelf) {
                resolvedHit = super.hitTest(point)
            } else {
                resolvedHit = nil
            }
        }
        if let hit = resolvedHit,
           !(hit is NSTextView),
           !(hit is NSTextField),
           (window as? ArkoFirstMouseDispatchingWindow)?.isDispatchingNonKeyMouseDown == true {
            return self
        }
        return resolvedHit
    }
}

/// Left-edge 7pt hover strip triggering native Peek Sidebar when pinned sidebar is collapsed.
@MainActor
private final class LeftEdgeHoverSensorView: NSView {
    override var isFlipped: Bool { true }
    var onHoverEntered: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard NSApp.isActive, window?.attachedSheet == nil else { return }
        onHoverEntered?()
    }
}

private struct InternalPaneOverlayView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let isSecondaryPane: Bool

    var body: some View {
        let splitEnabled = vm.activeSplitView.enabled
        let paneSide = isSecondaryPane ? "right" : "left"
        let paneTab = isSecondaryPane ? vm.rightSplitTab : (splitEnabled ? vm.leftSplitTab : vm.activeTab)
        if let tab = paneTab {
            if tab.url == "arko://newtab" {
                ArkoNewTabSurfaceView(
                    vm: vm,
                    isSplitPane: splitEnabled,
                    splitPaneSide: paneSide,
                    otherSplitTabId: isSecondaryPane ? vm.leftSplitTab?.id : vm.rightSplitTab?.id
                )
            } else if ArkoBrowserViewModel.isChatURL(tab.url) {
                ArkoChatSurfaceView(vm: vm, threadId: ArkoBrowserViewModel.threadIdFromChatURL(tab.url))
            } else {
                Color.clear.allowsHitTesting(false)
            }
        } else {
            ArkoNewTabSurfaceView(
                vm: vm,
                isSplitPane: splitEnabled,
                splitPaneSide: paneSide,
                otherSplitTabId: nil
            )
        }
    }
}

/// Pure AppKit Layer-Backed Split Pane Header Bar (Zero `NSHostingView` / `AttributeGraph` Overhead at 120Hz!).
/// Displays focus indicator dot, live page title, active engine badge (`WK` / `CR`), Search, Swap, and Close buttons.
@MainActor
private final class NativeAppKitSplitHeaderBarView: NSView {
    override var isFlipped: Bool { true }

    var onSelectPane: (() -> Void)?
    var onNavigatePane: (() -> Void)?
    var onSwapPanes: (() -> Void)?
    var onClosePane: (() -> Void)?

    private let dotLayer = CALayer()
    private let titleLabel = NSTextField(labelWithString: "")
    private let engineBadge = NSTextField(labelWithString: "")
    private let searchBtn = NSButton()
    private let swapBtn = NSButton()
    private let closeBtn = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous

        dotLayer.bounds = CGRect(x: 0, y: 0, width: 6.5, height: 6.5)
        dotLayer.cornerRadius = 3.25
        layer?.addSublayer(dotLayer)

        titleLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.drawsBackground = false
        titleLabel.isBezeled = false
        titleLabel.isEditable = false
        addSubview(titleLabel)

        engineBadge.font = .monospacedSystemFont(ofSize: 9.0, weight: .bold)
        engineBadge.alignment = .center
        engineBadge.wantsLayer = true
        engineBadge.layer?.cornerRadius = 4
        engineBadge.drawsBackground = false
        engineBadge.isBezeled = false
        engineBadge.isEditable = false
        addSubview(engineBadge)

        configureIconButton(searchBtn, symbol: "magnifyingglass", action: #selector(didTapSearch))
        configureIconButton(swapBtn, symbol: "arrow.left.arrow.right", action: #selector(didTapSwap))
        configureIconButton(closeBtn, symbol: "xmark", action: #selector(didTapClose))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureIconButton(_ btn: NSButton, symbol: String, action: Selector) {
        btn.bezelStyle = .inline
        btn.isBordered = false
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10.5, weight: .semibold))
        btn.imagePosition = .imageOnly
        btn.target = self
        btn.action = action
        addSubview(btn)
    }

    @objc private func didTapSearch() { onNavigatePane?() }
    @objc private func didTapSwap() { onSwapPanes?() }
    @objc private func didTapClose() { onClosePane?() }

    override func mouseDown(with event: NSEvent) {
        onSelectPane?()
    }

    func update(
        title: String,
        engineCode: String,
        isFocused: Bool,
        isDark: Bool,
        accentHex: String
    ) {
        let accent = NSColor.fromCssHex(accentHex) ?? .controlAccentColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = (isFocused
            ? (isDark ? NSColor(white: 0.15, alpha: 0.92) : NSColor(white: 1.0, alpha: 0.94))
            : (isDark ? NSColor.white.withAlphaComponent(0.04) : NSColor.black.withAlphaComponent(0.035))).cgColor
        layer?.borderWidth = isFocused ? 1.0 : 0.75
        layer?.borderColor = (isFocused
            ? accent.withAlphaComponent(0.45)
            : (isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.08))).cgColor
        dotLayer.backgroundColor = (isFocused
            ? accent
            : NSColor.secondaryLabelColor.withAlphaComponent(0.35)).cgColor
        CATransaction.commit()

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 11.5, weight: isFocused ? .semibold : .medium)
        titleLabel.textColor = isFocused ? .labelColor : .secondaryLabelColor

        engineBadge.stringValue = engineCode
        engineBadge.isHidden = engineCode.isEmpty
        engineBadge.textColor = engineCode == "WK" ? .systemGreen : accent
        engineBadge.layer?.backgroundColor = (engineCode == "WK"
            ? NSColor.systemGreen.withAlphaComponent(0.14)
            : accent.withAlphaComponent(0.14)).cgColor

        let tint = NSColor.secondaryLabelColor
        searchBtn.contentTintColor = tint
        swapBtn.contentTintColor = tint
        closeBtn.contentTintColor = tint
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        dotLayer.position = CGPoint(x: 12.5, y: h * 0.5)

        let btnSize: CGFloat = 20
        let btnY = (h - btnSize) * 0.5
        closeBtn.frame = NSRect(x: w - 27, y: btnY, width: btnSize, height: btnSize)
        swapBtn.frame = NSRect(x: w - 49, y: btnY, width: btnSize, height: btnSize)
        searchBtn.frame = NSRect(x: w - 71, y: btnY, width: btnSize, height: btnSize)

        var rightLimit = max(48, w - 76)
        if !engineBadge.isHidden {
            let badgeW: CGFloat = 26
            let badgeH: CGFloat = 15
            engineBadge.frame = NSRect(x: rightLimit - badgeW, y: (h - badgeH) * 0.5, width: badgeW, height: badgeH)
            rightLimit -= (badgeW + 5)
        }
        let titleX: CGFloat = 22
        titleLabel.frame = NSRect(x: titleX, y: (h - 16) * 0.5, width: max(20, rightLimit - titleX), height: 16)
    }
}

/// Arc-Style Peek Modal Card Header Bar
private struct ArcPeekHeaderBarView: View {
    @Bindable var vm: ArkoBrowserViewModel

    var body: some View {
        let accent = Color(arkoHex: vm.activeSpace.themeHex)
        let peek = vm.peekState

        ZStack(alignment: .bottom) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Button { vm.peekGoBack() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(!(peek?.canGoBack ?? false))
                    .opacity((peek?.canGoBack ?? false) ? 0.9 : 0.3)

                    Button { vm.peekGoForward() } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(!(peek?.canGoForward ?? false))
                    .opacity((peek?.canGoForward ?? false) ? 0.9 : 0.3)

                    Button { vm.peekReload() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 6) {
                    Text("Peek")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(accent.opacity(0.14)))

                    if let p = peek {
                        Text(p.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: p.url) : p.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text("· \(ArkoBrowserViewModel.displayDomain(for: p.url))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Button {
                    vm.copyPeekURL()
                } label: {
                    Image(systemName: "link")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help(vm.isZh ? "复制预览页面链接" : "Copy preview URL")

                Button {
                    vm.promotePeekToFullTab()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .bold))
                        Text(vm.isZh ? "放大为新标签页" : "Expand to New Tab")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(accent))
                }
                .buttonStyle(.plain)
                .help(vm.isZh ? "无缝放大为新标签页，保留当前操作状态无需重新加载 (⌘O)" : "Expand preview into a new tab without reload (⌘O)")

                Button {
                    vm.closePeek()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(vm.isZh ? "关闭 Peek 预览 (Esc)" : "Close Peek (Esc)")
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(.regularMaterial)

            if peek?.isLoading == true {
                GeometryReader { geo in
                    Rectangle()
                        .fill(accent)
                        .frame(width: geo.size.width * max(0.1, min(1.0, peek?.progress ?? 0.25)), height: 2)
                }
                .frame(height: 2)
            } else {
                Divider()
            }
        }
    }
}

/// Extension Action Popup Header Bar (Mounted above live `chrome-extension://<id>/popup.html` surface)
private struct ExtensionActionPopupHeaderView: View {
    @Bindable var vm: ArkoBrowserViewModel

    var body: some View {
        let ext = vm.activeExtensionPopup?.extensionRecord
        HStack(spacing: 8) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color(arkoHex: vm.activeSpace.themeHex))
            Text(ext?.name ?? "Extension")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            if let ver = ext?.version {
                Text("v\(ver)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let popupURL = vm.activeExtensionPopup?.targetURL {
                Button {
                    vm.closeExtensionActionPopup()
                    _ = vm.createTab(url: popupURL, tier: .today, activate: true)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(vm.isZh ? "在新标签页打开扩展视图" : "Open Popup in Tab")
            }
            Button {
                vm.closeExtensionActionPopup()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(.regularMaterial)
    }
}

/// Pure Swift 6 + AppKit + CoreAnimation 120Hz Multi-Surface Window Compositor.
/// Supports multiple independent `⌘N` windows sharing `ArkoSharedWorkspace`, plus hardware Peek & Extension Popup cards.
@MainActor
final class NativeWindowCompositor: NSObject, NSWindowDelegate {
    let vm: ArkoBrowserViewModel
    private(set) var mainWindow: NSWindow!
    var onWindowWillClose: ((NativeWindowCompositor) -> Void)?

    private let rootView = FlippedLayerView()
    private let vibrancyView = NSVisualEffectView()
    private let atmosphereView = NonHitTestingFlippedLayerView()
    private let spaceTintLayer = CAGradientLayer()
    private let spaceAuraLayer = CAGradientLayer()
    private let previewTintLayer = CAGradientLayer()
    private let previewAuraLayer = CAGradientLayer()

    private let sidebarClipView = FlippedLayerView()
    private var sidebarHostingView: NSHostingView<ArcVerticalSidebarView>!
    private let sidebarResizeSash = InteractiveSashView()
    private let leftPeekSensor = LeftEdgeHoverSensorView()

    // Shadow-casting outer wrapper for the unified center browser card in Vertical single-pane mode
    private let primaryShadowView = FlippedLayerView()
    private let topBarClipView = SurfaceClipContainerView(cornerRadius: 10, isDark: true)
    private var topBarHostingView: NSHostingView<ArkoAdaptiveTopBarView>!
    // Lazy on-demand `NSHostingView` panels (zero SwiftUI `AttributeGraph` cost until actually opened!)
    private var horizontalChromeHostingView: NSHostingView<ArkoHorizontalChromeBarView>?
    private var findBarHostingView: NSHostingView<ArkoFindBarView>?

    private let leftSplitHeaderBar = NativeAppKitSplitHeaderBarView()
    private let rightSplitHeaderBar = NativeAppKitSplitHeaderBarView()
    private let primaryClipView = SurfaceClipContainerView(cornerRadius: 10, isDark: true)
    private let secondaryClipView = SurfaceClipContainerView(cornerRadius: 10, isDark: true)
    private var primaryInternalHost: NSHostingView<InternalPaneOverlayView>!
    private var secondaryInternalHost: NSHostingView<InternalPaneOverlayView>?
    private let splitSashView = InteractiveSashView()

    // Keeps warm non-active WebSurfaces attached to NSWindow hierarchy (`isHidden = true`) so GPU tiles never flush!
    private let warmParkingView = FlippedLayerView()

    private let aiSidebarShadowContainer = FlippedLayerView()
    private let aiSidebarClipView = FlippedLayerView()
    private var aiSidebarHostingView: NSHostingView<ArkoAISidebarView>?
    private let aiResizeSash = InteractiveSashView()
    private var isFloatingAISidebarAnimatingOut = false
    private var aiAnimationToken: UInt64 = 0

    // Arc-Style Peek Hardware Overlay Container
    private let peekBackdropView = ClickDismissBackdropView()
    private let peekCardShadowContainer = FlippedLayerView()
    private let peekCardClipView = SurfaceClipContainerView(cornerRadius: 14, isDark: true)
    private var peekHeaderHost: NSHostingView<ArcPeekHeaderBarView>?

    // Chrome MV3 Extension Popup Hardware Card Container
    private let extPopupBackdropView = ClickDismissBackdropView()
    private let extPopupShadowContainer = FlippedLayerView()
    private let extPopupClipView = SurfaceClipContainerView(cornerRadius: 12, isDark: true)
    private var extPopupHeaderHost: NSHostingView<ExtensionActionPopupHeaderView>?

    private var topOverlaysHost: PassthroughOverlayHostingView<NativeTopOverlaysContainerView>!
    private var hardwareOverlayWindow: ArkoHardwareOverlayWindow!
    private let overlayRootView = OverlayRootPassthroughView()
    private var chromeChildAttachObserver: NSObjectProtocol?

    private enum SidebarSwipePhase {
        case idle
        case undecided
        case vertical
        case horizontalSpaces
        case horizontalProfiles
        case absorbingMomentum
    }

    private var settingsSheetWindow: NSWindow?
    private var readerSheetWindow: NSWindow?
    private var librarySheetWindow: NSWindow?
    private var connectToolsSheetWindow: NSWindow?
    private var onboardingSheetWindow: NSWindow?

    private var swipePhase: SidebarSwipePhase = .idle
    private var swipeIntentX: Double = 0.0
    private var swipeIntentAbsY: Double = 0.0
    private var rawSpaceSwipeAccumPx: Double = 0.0
    private var swipeVelocityPxPerSec: Double = 0.0
    private var swipeLastTimestamp: TimeInterval = 0.0
    private var swipeLastMoveTimestamp: TimeInterval = 0.0
    private var swipeActivePreviewHex: String? = nil
    private var settleAtmosphereOverlayHex: String? = nil
    private var swipeThresholdHapticFired: Bool = false
    private var lastDiscreteWheelSwitchAt: TimeInterval = 0.0
    private var swipeIdleWorkItem: DispatchWorkItem?
    private var carouselDisplayLink: CADisplayLink?
    private var carouselSpringOmega: Double = 28.5
    private var carouselSpringVelocity: Double = 0.0
    private var carouselLastTickTime: CFTimeInterval = 0.0
    private var dragSessionCleanupTimer: Timer?
    private weak var pendingMouseUpSurfaceFocus: WebSurfaceHandle?
    private var pendingSurfaceFocusReleaseTimer: Timer?

    private var mouseSwipeTrackingActive: Bool = false
    private var mouseSwipeAxisLocked: Bool = false
    private var mouseSwipeStartPt: NSPoint = .zero
    private var mouseSwipeLastX: CGFloat = 0.0
    private var mouseSwipeLastTime: TimeInterval = 0.0

    private var scrollMonitorToken: Any?
    private var keyMonitorToken: Any?
    private var flagsMonitorToken: Any?
    private var mouseDownMonitorToken: Any?
    private var mouseMoveMonitorToken: Any?
    private var mouseDragMonitorToken: Any?
    private var mouseUpMonitorToken: Any?

    private var lastAppliedIsDark: Bool?
    private var lastBaseAtmosphereSignature: String = ""
    private var lastPreviewAtmosphereSignature: String = ""
    private var lastPrimaryShadowSize: NSSize = .zero
    private var lastPeekShadowSize: NSSize = .zero
    private var lastExtShadowSize: NSSize = .zero
    private var lastAIShadowSize: NSSize = .zero
    private var liveDraggingSidebarWidth: Double?
    private var liveDraggingAISidebarWidth: Double?

    private func syncShadowPathIfNeeded(
        on view: NSView,
        size: NSSize,
        cornerRadius: CGFloat,
        cached: inout NSSize,
        animatedDuration: CFTimeInterval = 0,
        timingFunction: CAMediaTimingFunction? = nil
    ) {
        guard size.width > 4, size.height > 4 else { return }
        if abs(size.width - cached.width) > 0.5 || abs(size.height - cached.height) > 0.5 {
            let prevPath = view.layer?.shadowPath
            cached = size
            let nextPath = CGPath(
                roundedRect: CGRect(origin: .zero, size: size),
                cornerWidth: cornerRadius,
                cornerHeight: cornerRadius,
                transform: nil
            )
            if animatedDuration > 0, let layer = view.layer, let prevPath {
                let anim = CABasicAnimation(keyPath: "shadowPath")
                anim.fromValue = prevPath
                anim.toValue = nextPath
                anim.duration = animatedDuration
                anim.timingFunction = timingFunction
                layer.add(anim, forKey: "arkoShadowPathResize")
            }
            view.layer?.shadowPath = nextPath
        }
    }

    init(viewModel: ArkoBrowserViewModel) {
        self.vm = viewModel
        super.init()
        setupWindowAndViewHierarchy()
        bindViewModelCallbacks()
        installTrackpadAndSheetMonitors()
        applyCompositorLayout(animated: false, lockPrimaryWidth: false)
        DispatchQueue.main.async { [weak self] in
            self?.syncPresentedSheetsIfNeeded()
        }
    }

    private func setupWindowAndViewHierarchy() {
        let initialRect = NSRect(x: 0, y: 0, width: 1440, height: 920)
        let win = ArkoMainWindow(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Arko"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = false
        win.minSize = NSSize(width: 920, height: 600)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.isReleasedWhenClosed = false
        win.delegate = self

        rootView.wantsLayer = true
        rootView.frame = initialRect
        rootView.autoresizingMask = [.width, .height]

        // Genuine macOS behind-window frosted glass vibrancy + dedicated GPU Space atmosphere layer host
        vibrancyView.frame = initialRect
        vibrancyView.material = .sidebar
        vibrancyView.blendingMode = .behindWindow
        vibrancyView.state = .active
        vibrancyView.autoresizingMask = [.width, .height]
        vibrancyView.wantsLayer = true
        rootView.addSubview(vibrancyView)

        atmosphereView.frame = initialRect
        atmosphereView.autoresizingMask = [.width, .height]
        atmosphereView.wantsLayer = true

        // Low-frequency ambient gradients need zero Retina 2x high-DPI detail: `contentsScale = 0.25` + bilinear
        // hardware upscale cuts VRAM per window from ~84 MB to ~1.3 MB and makes live-resize rasterization 64x faster!
        for gradLayer in [spaceTintLayer, spaceAuraLayer, previewTintLayer, previewAuraLayer] {
            gradLayer.contentsScale = 0.25
            gradLayer.minificationFilter = .linear
            gradLayer.magnificationFilter = .linear
        }

        spaceTintLayer.frame = initialRect
        spaceTintLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        spaceTintLayer.endPoint = CGPoint(x: 0.35, y: 1.0)
        spaceTintLayer.locations = [0.0, 0.54, 1.0]
        atmosphereView.layer?.addSublayer(spaceTintLayer)

        spaceAuraLayer.type = .radial
        spaceAuraLayer.startPoint = CGPoint(x: 0.10, y: 0.0)
        spaceAuraLayer.endPoint = CGPoint(x: 0.72, y: 0.62)
        spaceAuraLayer.frame = initialRect
        atmosphereView.layer?.addSublayer(spaceAuraLayer)

        // Pre-baked GPU crossfade overlay layers: swipe & spring settle mutate ONLY `.opacity` (zero per-frame gradient rasterization!)
        previewTintLayer.frame = initialRect
        previewTintLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        previewTintLayer.endPoint = CGPoint(x: 0.35, y: 1.0)
        previewTintLayer.locations = [0.0, 0.54, 1.0]
        previewTintLayer.opacity = 0.0
        previewTintLayer.isHidden = true
        atmosphereView.layer?.addSublayer(previewTintLayer)

        previewAuraLayer.type = .radial
        previewAuraLayer.startPoint = CGPoint(x: 0.10, y: 0.0)
        previewAuraLayer.endPoint = CGPoint(x: 0.72, y: 0.62)
        previewAuraLayer.frame = initialRect
        previewAuraLayer.opacity = 0.0
        previewAuraLayer.isHidden = true
        atmosphereView.layer?.addSublayer(previewAuraLayer)
        rootView.addSubview(atmosphereView)

        // Hidden parking container (1x1 offscreen) retaining warm textures
        warmParkingView.frame = NSRect(x: -2000, y: -2000, width: 10, height: 10)
        warmParkingView.isHidden = true
        rootView.addSubview(warmParkingView)

        // Left Arc Sidebar
        sidebarClipView.wantsLayer = true
        sidebarClipView.layer?.masksToBounds = true
        sidebarHostingView = makeChromelessHostingView(rootView: ArcVerticalSidebarView(vm: vm))
        sidebarClipView.addSubview(sidebarHostingView)
        rootView.addSubview(sidebarClipView)

        sidebarResizeSash.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.liveDraggingSidebarWidth = nil
            self.vm.preferences.sidebarWidth = 232.0
            let snap = self.vm.preferences
            Task { await self.vm.persistence.savePreferences(snap) }
            self.applyCompositorLayout(animated: true, lockPrimaryWidth: true)
        }
        sidebarResizeSash.onDragWindowX = { [weak self] winX, ended in
            guard let self else { return }
            let clamped = min(420.0, max(176.0, Double(winX)))
            if ended {
                self.liveDraggingSidebarWidth = nil
                self.vm.preferences.sidebarWidth = clamped
                let snap = self.vm.preferences
                Task { await self.vm.persistence.savePreferences(snap) }
            } else {
                self.liveDraggingSidebarWidth = clamped
            }
            self.applyCompositorLayout(animated: false, lockPrimaryWidth: false)
        }
        rootView.addSubview(sidebarResizeSash)

        leftPeekSensor.onHoverEntered = { [weak self] in
            guard let self, self.vm.preferences.sidebarCollapsed, !self.vm.commandBarOpen else { return }
            self.vm.sidebarHoverPeekOpen = true
            self.syncHardwareOverlayZOrder()
        }
        rootView.addSubview(leftPeekSensor)

        // Soft elevation shadow behind the primary center card (matching Dia framed sheet elevation)
        primaryShadowView.wantsLayer = true
        primaryShadowView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        primaryShadowView.layer?.cornerRadius = 10
        primaryShadowView.layer?.cornerCurve = .continuous
        primaryShadowView.layer?.shadowColor = NSColor.black.cgColor
        primaryShadowView.layer?.shadowOpacity = 0.26
        primaryShadowView.layer?.shadowRadius = 12
        primaryShadowView.layer?.shadowOffset = CGSize(width: 0, height: 3)
        rootView.addSubview(primaryShadowView)

        // Primary & Secondary Hardware-Clipped WebSurface Slots
        primaryInternalHost = makeChromelessHostingView(rootView: InternalPaneOverlayView(vm: vm, isSecondaryPane: false))
        primaryClipView.addSubview(primaryInternalHost)
        rootView.addSubview(primaryClipView)

        secondaryClipView.isHidden = true
        rootView.addSubview(secondaryClipView)

        // Top Dia Adaptive Bar (Vertical mode; Horizontal Chrome is mounted lazily on demand)
        topBarHostingView = makeChromelessHostingView(rootView: ArkoAdaptiveTopBarView(vm: vm))
        topBarClipView.addSubview(topBarHostingView)
        rootView.addSubview(topBarClipView)

        // Pure AppKit Split Pane Mini Header Bars (0ms synchronous layout, zero SwiftUI AttributeGraph!)
        leftSplitHeaderBar.isHidden = true
        leftSplitHeaderBar.onSelectPane = { [weak self] in self?.vm.setSplitActivePane("left") }
        leftSplitHeaderBar.onNavigatePane = { [weak self] in
            self?.vm.setSplitActivePane("left")
            self?.vm.openCommandBar(forNewTab: false)
        }
        leftSplitHeaderBar.onSwapPanes = { [weak self] in self?.vm.swapSplitPanes() }
        leftSplitHeaderBar.onClosePane = { [weak self] in self?.vm.closeSplitPane(sideToClose: "left") }
        rootView.addSubview(leftSplitHeaderBar)

        rightSplitHeaderBar.isHidden = true
        rightSplitHeaderBar.onSelectPane = { [weak self] in self?.vm.setSplitActivePane("right") }
        rightSplitHeaderBar.onNavigatePane = { [weak self] in
            self?.vm.setSplitActivePane("right")
            self?.vm.openCommandBar(forNewTab: false)
        }
        rightSplitHeaderBar.onSwapPanes = { [weak self] in self?.vm.swapSplitPanes() }
        rightSplitHeaderBar.onClosePane = { [weak self] in self?.vm.closeSplitPane(sideToClose: "right") }
        rootView.addSubview(rightSplitHeaderBar)

        splitSashView.showsGripHandle = true
        splitSashView.isHidden = true
        splitSashView.onDoubleClick = { [weak self] in
            self?.vm.resetSplitRatioToHalf()
        }
        splitSashView.onDragWindowX = { [weak self] winX, ended in
            guard let self else { return }
            let leftEdge = self.primaryClipView.frame.minX
            let rightEdge = self.secondaryClipView.frame.maxX
            let span = max(200.0, rightEdge - leftEdge)
            let ratio = Double((winX - leftEdge) / span)
            self.vm.updateSplitRatio(ratio, persist: ended)
        }
        rootView.addSubview(splitSashView)

        // Right Arko AI Copilot Sidebar Container (`aiSidebarHostingView` mounted lazily when opened;
        // floats inside `overlayRootView` above WebSurfaces when unpinned, or docks in `rootView` when pinned!)
        aiSidebarShadowContainer.wantsLayer = true
        aiSidebarShadowContainer.layer?.masksToBounds = false
        aiSidebarShadowContainer.layer?.shadowColor = NSColor.black.cgColor
        aiSidebarShadowContainer.layer?.shadowOpacity = 0.0
        aiSidebarShadowContainer.layer?.shadowRadius = 14
        aiSidebarShadowContainer.layer?.shadowOffset = CGSize(width: -1, height: 4)
        aiSidebarShadowContainer.isHidden = true

        aiSidebarClipView.wantsLayer = true
        aiSidebarClipView.layer?.masksToBounds = true
        aiSidebarClipView.layer?.cornerRadius = 13
        aiSidebarClipView.layer?.cornerCurve = .continuous
        aiSidebarClipView.layer?.backgroundColor = NSColor.clear.cgColor
        aiSidebarClipView.autoresizingMask = [.width, .height]
        aiSidebarShadowContainer.addSubview(aiSidebarClipView)
        rootView.addSubview(aiSidebarShadowContainer)

        aiResizeSash.onDragWindowX = { [weak self] winX, ended in
            guard let self else { return }
            let winW = self.rootView.bounds.width
            let rightMargin: Double = self.vm.preferences.aiSidebarPinned ? 6.0 : 12.0
            let nextW = min(560.0, max(300.0, Double(winW) - rightMargin - Double(winX)))
            if ended {
                self.liveDraggingAISidebarWidth = nil
                self.vm.preferences.aiSidebarWidth = nextW
                let snap = self.vm.preferences
                Task { await self.vm.persistence.savePreferences(snap) }
            } else {
                self.liveDraggingAISidebarWidth = nextW
            }
            self.applyCompositorLayout(animated: false, lockPrimaryWidth: false)
        }
        rootView.addSubview(aiResizeSash)

        overlayRootView.wantsLayer = true
        overlayRootView.layer?.backgroundColor = NSColor.clear.cgColor
        overlayRootView.frame = initialRect
        overlayRootView.autoresizingMask = [.width, .height]

        // Arc-Style Peek Modal Card Layer (Mounted in topmost Hardware HUD Child Window)
        peekBackdropView.wantsLayer = true
        peekBackdropView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.38).cgColor
        peekBackdropView.isHidden = true
        peekBackdropView.onClickedOutside = { [weak self] in
            self?.vm.closePeek()
        }
        overlayRootView.addSubview(peekBackdropView)

        peekCardShadowContainer.wantsLayer = true
        peekCardShadowContainer.layer?.shadowColor = NSColor.black.cgColor
        peekCardShadowContainer.layer?.shadowOpacity = 0.42
        peekCardShadowContainer.layer?.shadowRadius = 28
        peekCardShadowContainer.layer?.shadowOffset = CGSize(width: 0, height: 10)
        peekCardShadowContainer.isHidden = true
        peekCardShadowContainer.addSubview(peekCardClipView)
        overlayRootView.addSubview(peekCardShadowContainer)

        // Chrome MV3 Extension Popup Hardware Card Layer
        extPopupBackdropView.wantsLayer = true
        extPopupBackdropView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.12).cgColor
        extPopupBackdropView.isHidden = true
        extPopupBackdropView.onClickedOutside = { [weak self] in
            self?.vm.closeExtensionActionPopup()
            self?.applyCompositorLayout(animated: false, lockPrimaryWidth: false)
        }
        overlayRootView.addSubview(extPopupBackdropView)

        extPopupShadowContainer.wantsLayer = true
        extPopupShadowContainer.layer?.shadowColor = NSColor.black.cgColor
        extPopupShadowContainer.layer?.shadowOpacity = 0.35
        extPopupShadowContainer.layer?.shadowRadius = 20
        extPopupShadowContainer.layer?.shadowOffset = CGSize(width: 0, height: 8)
        extPopupShadowContainer.isHidden = true
        extPopupShadowContainer.addSubview(extPopupClipView)
        overlayRootView.addSubview(extPopupShadowContainer)

        // Top-Layer Pass-Through Native Overlays (`⌘T`, Peek Sidebar, `⌘J`, Quick Selection Card, Toasts)
        topOverlaysHost = PassthroughOverlayHostingView(rootView: NativeTopOverlaysContainerView(vm: vm))
        topOverlaysHost.frame = initialRect
        topOverlaysHost.autoresizingMask = [.width, .height]
        topOverlaysHost.shouldCaptureAllEvents = { [weak self] in
            guard let self else { return false }
            return self.vm.commandBarOpen ||
                self.vm.mruSwitcherOpen ||
                self.vm.siteBoostPopoverOpen ||
                (self.vm.extensionsPopoverOpen && self.vm.preferences.compactTopBar) ||
                self.vm.siteControlsMenuOpen ||
                self.vm.inlineWriteHUD != nil ||
                self.vm.quickSelectionHUD != nil
        }
        topOverlaysHost.activeRectProvider = { [weak self] in
            guard let self, self.vm.preferences.sidebarCollapsed, self.vm.sidebarHoverPeekOpen else {
                return nil
            }
            return NSRect(x: 0, y: 40, width: self.vm.preferences.sidebarWidth + 18, height: self.rootView.bounds.height - 40)
        }
        overlayRootView.addSubview(topOverlaysHost)

        win.contentView = rootView
        win.center()
        self.mainWindow = win

        let hudWin = ArkoHardwareOverlayWindow(
            contentRect: win.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        hudWin.isOpaque = false
        hudWin.backgroundColor = .clear
        hudWin.hasShadow = false
        hudWin.isMovable = false
        hudWin.isReleasedWhenClosed = false
        hudWin.ignoresMouseEvents = true
        hudWin.collectionBehavior = [.ignoresCycle, .transient, .fullScreenAuxiliary]
        hudWin.allowsKeyFocus = { [weak self] in
            guard let self else { return false }
            return self.vm.commandBarOpen ||
                self.vm.isAISidebarFloating ||
                self.vm.peekState != nil ||
                self.vm.activeExtensionPopup != nil ||
                self.vm.findBarOpen ||
                self.vm.mruSwitcherOpen ||
                self.vm.siteBoostPopoverOpen ||
                (self.vm.extensionsPopoverOpen && self.vm.preferences.compactTopBar) ||
                self.vm.siteControlsMenuOpen ||
                self.vm.inlineWriteHUD != nil ||
                self.vm.quickSelectionHUD != nil ||
                (self.vm.preferences.sidebarCollapsed && self.vm.sidebarHoverPeekOpen)
        }
        hudWin.contentView = overlayRootView
        self.hardwareOverlayWindow = hudWin

        chromeChildAttachObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("ArkoDidAttachChromeChildWindow"),
            object: win,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.elevateHardwareOverlayWindow()
            }
        }

        repositionTrafficLights()
        DispatchQueue.main.async { [weak self] in
            self?.repositionTrafficLights()
            self?.syncHardwareOverlayZOrder()
        }
    }

    /// Positions macOS window traffic lights at `(x: 16, y: 14)` from top-left (`1:1` optical center alignment with 42pt sidebar header),
    /// skipping custom offsets when in native macOS full-screen mode.
    private func repositionTrafficLights() {
        guard let win = mainWindow, !win.styleMask.contains(.fullScreen) else { return }
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let startX: CGFloat = 16.0
        let spacingX: CGFloat = 20.0
        let topInset: CGFloat = 15.0

        for (idx, kind) in kinds.enumerated() {
            guard let btn = win.standardWindowButton(kind),
                  let container = btn.superview
            else { continue }
            let btnSize = btn.frame.size
            let x = startX + CGFloat(idx) * spacingX
            let y = container.isFlipped
                ? topInset
                : max(2.0, container.bounds.height - topInset - btnSize.height)
            btn.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    private func bindViewModelCallbacks() {
        vm.onLayoutChangeRequested = { [weak self] animated, lockPrimaryWidth in
            guard let self else { return }
            self.syncPresentedSheetsIfNeeded()
            self.applyCompositorLayout(animated: animated, lockPrimaryWidth: lockPrimaryWidth)
        }
        vm.onOverlayStateChanged = { [weak self] in
            guard let self else { return }
            self.syncPresentedSheetsIfNeeded()
            self.syncHardwareOverlayZOrder()
        }
        vm.onSurfaceFocusRequested = { [weak self] handle in
            guard let self else { return }
            // Never rip `keyWindow` away from `mainWindow` / `hardwareOverlayWindow` to an embedded CEF child `NSWindow`
            // while the left mouse button is still pressed (e.g. 0ms `mouseDown` tab activation in `SidebarTabRowView`),
            // which otherwise cancels SwiftUI's active `DragGesture` mid-click or mid-drag!
            if (NSEvent.pressedMouseButtons & 1) != 0 {
                self.pendingMouseUpSurfaceFocus = handle
                self.armPendingSurfaceFocusReleaseWatchdog()
                return
            }
            self.pendingMouseUpSurfaceFocus = nil
            self.pendingSurfaceFocusReleaseTimer?.invalidate()
            self.pendingSurfaceFocusReleaseTimer = nil
            self.focusSurfaceImmediately(handle)
        }
        vm.onSpaceCarouselAnimateRequested = { [weak self] seedOffsetPx, previousSpace in
            guard let self else { return }
            self.stopCarouselSpringTimer()
            self.settleAtmosphereOverlayHex = previousSpace?.themeHex
            self.vm.sidebarCarousel.seedProgrammaticSwitch(
                seedOffset: CGFloat(seedOffsetPx),
                activeSpace: self.vm.activeSpace,
                previousSpace: previousSpace
            )
            let stride = max(160.0, self.vm.preferences.sidebarWidth) + 8.0
            let initProg = min(1.0, Swift.abs(seedOffsetPx) / stride)
            self.updateWindowAtmosphereTint(previewHex: self.settleAtmosphereOverlayHex, progress: initProg)
            self.startCarouselSpringSettle(initialVelocityPxPerSec: 0.0, omega: 28.5)
        }
    }

    // MARK: - 120Hz Trackpad & Mouse Space/Profile Carousel + Drag Cleanup Monitors

    private func belongsToThisWindow(_ win: NSWindow?) -> Bool {
        guard let win else { return false }
        if win === mainWindow || win === hardwareOverlayWindow {
            return true
        }
        var cur = win.parent
        while let p = cur {
            if p === mainWindow {
                return true
            }
            cur = p.parent
        }
        return false
    }

    private func convertEventLocationToRoot(_ event: NSEvent) -> NSPoint {
        guard let evWin = event.window else {
            let inMain = mainWindow.convertPoint(fromScreen: NSEvent.mouseLocation)
            return rootView.convert(inMain, from: nil)
        }
        if evWin === mainWindow {
            return rootView.convert(event.locationInWindow, from: nil)
        }
        let screenPt = evWin.convertPoint(toScreen: event.locationInWindow)
        let inMain = mainWindow.convertPoint(fromScreen: screenPt)
        return rootView.convert(inMain, from: nil)
    }

    private func hasMarkedIMEText(in eventWindow: NSWindow?) -> Bool {
        if let tv = eventWindow?.firstResponder as? NSTextView, tv.hasMarkedText() {
            return true
        }
        if let tv = hardwareOverlayWindow?.firstResponder as? NSTextView, tv.hasMarkedText() {
            return true
        }
        if let tv = mainWindow?.firstResponder as? NSTextView, tv.hasMarkedText() {
            return true
        }
        return false
    }

    private func installTrackpadAndSheetMonitors() {
        scrollMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handleScrollWheelEvent(event) ?? event
        }
        flagsMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self else { return event }
            if self.vm.mruSwitcherOpen && !event.modifierFlags.contains(.control) {
                self.vm.commitMRUTabSelection()
            }
            return event
        }
        keyMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.belongsToThisWindow(event.window) else { return event }
            if event.keyCode == 53 { // Escape
                if self.hasMarkedIMEText(in: event.window) {
                    return event
                }
                if self.vm.commandBarOpen {
                    self.vm.closeCommandBar()
                    return nil
                }
                if self.vm.mruSwitcherOpen {
                    self.vm.mruSwitcherOpen = false
                    return nil
                }
                if self.vm.inlineWriteHUD != nil {
                    self.vm.inlineWriteHUD = nil
                    return nil
                }
                if self.vm.quickSelectionHUD != nil {
                    self.vm.dismissQuickSelectionHUD()
                    return nil
                }
                if self.vm.siteBoostPopoverOpen {
                    self.vm.siteBoostPopoverOpen = false
                    return nil
                }
                if self.vm.extensionsPopoverOpen && self.vm.preferences.compactTopBar {
                    self.vm.extensionsPopoverOpen = false
                    return nil
                }
                if self.vm.siteControlsMenuOpen {
                    self.vm.siteControlsMenuOpen = false
                    return nil
                }
                if self.vm.activeExtensionPopup != nil {
                    self.vm.closeExtensionActionPopup()
                    self.applyCompositorLayout(animated: false, lockPrimaryWidth: false)
                    return nil
                }
                if self.vm.peekState != nil {
                    self.vm.closePeek()
                    return nil
                }
                if self.vm.findBarOpen {
                    self.vm.closeFindBar()
                    return nil
                }
                if self.vm.sidebarHoverPeekOpen {
                    self.vm.sidebarHoverPeekOpen = false
                    return nil
                }
                if self.vm.isAISidebarFloating {
                    let winClass = event.window.map { NSStringFromClass(type(of: $0)) } ?? ""
                    if !winClass.contains("Popover") {
                        self.vm.setAISidebarOpen(false)
                        return nil
                    }
                }
            }
            return event
        }
        mouseMoveMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            guard let self,
                  self.vm.sidebarHoverPeekOpen,
                  self.vm.preferences.sidebarCollapsed,
                  (event.window == nil || self.belongsToThisWindow(event.window))
            else { return event }
            let inMain = self.mainWindow.convertPoint(fromScreen: NSEvent.mouseLocation)
            let pt = self.rootView.convert(inMain, from: nil)
            let maxPeekX = CGFloat(self.vm.preferences.sidebarWidth) + 28.0
            if pt.x > maxPeekX || pt.x < -24.0 || pt.y < -12.0 || pt.y > self.rootView.bounds.height + 12.0 {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                    self.vm.sidebarHoverPeekOpen = false
                }
            }
            return event
        }
        mouseDownMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, self.belongsToThisWindow(event.window) else { return event }
            let pt = self.convertEventLocationToRoot(event)

            if self.vm.preferences.sidebarCollapsed && self.vm.sidebarHoverPeekOpen {
                let maxPeekX = CGFloat(self.vm.preferences.sidebarWidth) + 18.0
                if pt.x > maxPeekX {
                    withAnimation(.spring(response: 0.20, dampingFraction: 0.90)) {
                        self.vm.sidebarHoverPeekOpen = false
                    }
                }
            }

            if self.vm.activeSplitView.enabled && !self.vm.commandBarOpen && self.vm.peekState == nil {
                if self.primaryClipView.frame.contains(pt) && self.vm.activeSplitView.activePane != "left" {
                    self.vm.setSplitActivePane("left")
                } else if !self.secondaryClipView.isHidden && self.secondaryClipView.frame.contains(pt) && self.vm.activeSplitView.activePane != "right" {
                    self.vm.setSplitActivePane("right")
                }
            }

            // Optional horizontal mouse-drag gesture on vertical sidebar background (excluding top Pinned Favorites grid!)
            let sidebarW = CGFloat(self.vm.preferences.sidebarWidth)
            let inDockedSidebar = self.vm.preferences.layoutMode == .vertical && !self.vm.preferences.sidebarCollapsed && pt.x <= sidebarW - 8
            let inPeekSidebar = self.vm.preferences.layoutMode == .vertical && self.vm.preferences.sidebarCollapsed && self.vm.sidebarHoverPeekOpen && pt.x <= sidebarW + 10
            let favCount = self.vm.favoriteTabs.count
            let favRows = favCount > 0 ? CGFloat((favCount + 3) / 4) : 0
            let topChromeGuardY: CGFloat = 44.0 + (self.vm.preferences.compactTopBar ? 38.0 : 0.0) + (favRows > 0 ? (favRows * 46.0 + 10.0) : 0.0)
            if (inDockedSidebar || inPeekSidebar),
               !self.vm.commandBarOpen,
               self.vm.draggingTabId == nil,
               self.vm.draggingFolderId == nil,
               pt.y > topChromeGuardY && pt.y < self.rootView.bounds.height - 42,
               (self.vm.spaces.count > 1 || self.vm.profiles.count > 1) {
                self.mouseSwipeTrackingActive = true
                self.mouseSwipeAxisLocked = false
                self.mouseSwipeStartPt = pt
                self.mouseSwipeLastX = pt.x
                self.mouseSwipeLastTime = event.timestamp
            } else {
                self.mouseSwipeTrackingActive = false
                self.mouseSwipeAxisLocked = false
            }

            if self.vm.draggingTabId != nil || self.vm.draggingFolderId != nil {
                self.ensureDragCleanupWatchdogRunning()
            }
            return event
        }
        mouseDragMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDragged) { [weak self] event in
            guard let self, self.belongsToThisWindow(event.window) else { return event }
            if self.vm.draggingTabId != nil || self.vm.draggingFolderId != nil {
                self.mouseSwipeTrackingActive = false
                self.mouseSwipeAxisLocked = false
                self.ensureDragCleanupWatchdogRunning()
                return event
            }
            guard self.mouseSwipeTrackingActive else { return event }
            let pt = self.convertEventLocationToRoot(event)
            let dx = Double(pt.x - self.mouseSwipeStartPt.x)
            let dy = Double(pt.y - self.mouseSwipeStartPt.y)
            let dt = max(0.004, min(0.05, event.timestamp - self.mouseSwipeLastTime))
            let stepDx = Double(pt.x - self.mouseSwipeLastX)
            self.mouseSwipeLastX = pt.x
            self.mouseSwipeLastTime = event.timestamp

            if !self.mouseSwipeAxisLocked {
                if Swift.abs(dy) > 8.0 && Swift.abs(dy) >= Swift.abs(dx) * 0.8 {
                    self.mouseSwipeTrackingActive = false
                    return event
                }
                if Swift.abs(dx) > 34.0 && Swift.abs(dx) > Swift.abs(dy) * 2.4 {
                    self.mouseSwipeAxisLocked = true
                    self.stopCarouselSpringTimer()
                    let useProfiles = event.modifierFlags.contains(.option) || (self.vm.spaces.count <= 1 && self.vm.profiles.count > 1)
                    self.swipePhase = useProfiles ? .horizontalProfiles : .horizontalSpaces
                    self.vm.sidebarCarousel.isProfileScope = useProfiles
                    self.rawSpaceSwipeAccumPx = 0.0
                    self.swipeVelocityPxPerSec = 0.0
                    self.swipeThresholdHapticFired = false
                } else {
                    return event
                }
            }

            let pastDeadzone = (dx >= 0 ? 1.0 : -1.0) * max(0.0, Swift.abs(dx) - 34.0) * 0.94
            let instVx = (stepDx * 0.94) / dt
            self.swipeVelocityPxPerSec = self.swipeVelocityPxPerSec == 0 ? instVx : (self.swipeVelocityPxPerSec * 0.6 + instVx * 0.4)
            self.rawSpaceSwipeAccumPx = pastDeadzone
            self.applyHorizontalSwipeFrame()
            return nil
        }
        mouseUpMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            guard let self else { return event }
            if self.mouseSwipeTrackingActive {
                let wasLocked = self.mouseSwipeAxisLocked
                self.mouseSwipeTrackingActive = false
                self.mouseSwipeAxisLocked = false
                if wasLocked {
                    let stale = (event.timestamp - self.mouseSwipeLastTime) > 0.085
                    if stale { self.swipeVelocityPxPerSec = 0 }
                    self.finishHorizontalSwipe(cancelled: false)
                    self.swipePhase = .idle
                    return nil
                }
            }
            self.schedulePostDragCleanup()
            self.scheduleFlushPendingSurfaceFocusOnRelease()
            return event
        }
    }

    private func focusSurfaceImmediately(_ handle: WebSurfaceHandle) {
        guard !handle.nativeView.isHidden, handle.nativeView.window != nil else { return }
        let hostWindow = handle.nativeView.window ?? self.mainWindow
        if hostWindow === self.hardwareOverlayWindow,
           handle.activeBackendKind == .nativeWebKit120Hz,
           hostWindow?.isKeyWindow == false {
            hostWindow?.makeKey()
        }
        handle.focusResponder(in: hostWindow)
    }

    private func scheduleFlushPendingSurfaceFocusOnRelease() {
        guard pendingMouseUpSurfaceFocus != nil else { return }
        DispatchQueue.main.async { [weak self] in
            self?.flushPendingSurfaceFocusIfReady()
        }
    }

    private func armPendingSurfaceFocusReleaseWatchdog() {
        guard pendingSurfaceFocusReleaseTimer == nil else { return }
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.pendingMouseUpSurfaceFocus == nil {
                    self.pendingSurfaceFocusReleaseTimer?.invalidate()
                    self.pendingSurfaceFocusReleaseTimer = nil
                    return
                }
                if (NSEvent.pressedMouseButtons & 1) == 0 {
                    self.flushPendingSurfaceFocusIfReady()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pendingSurfaceFocusReleaseTimer = timer
    }

    private func flushPendingSurfaceFocusIfReady() {
        guard (NSEvent.pressedMouseButtons & 1) == 0 else { return }
        pendingSurfaceFocusReleaseTimer?.invalidate()
        pendingSurfaceFocusReleaseTimer = nil
        guard let handle = pendingMouseUpSurfaceFocus else { return }
        pendingMouseUpSurfaceFocus = nil
        guard vm.draggingTabId == nil,
              vm.draggingFolderId == nil,
              !vm.commandBarOpen,
              mainWindow.attachedSheet == nil
        else { return }
        focusSurfaceImmediately(handle)
    }

    private func ensureDragCleanupWatchdogRunning() {
        guard dragSessionCleanupTimer == nil else { return }
        let timer = Timer(timeInterval: 0.14, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.vm.draggingTabId == nil && self.vm.draggingFolderId == nil && !self.vm.hasPendingLiveTabOrderChanges {
                    self.dragSessionCleanupTimer?.invalidate()
                    self.dragSessionCleanupTimer = nil
                    return
                }
                // Once system modal drag loop finishes, left mouse button bit (`1`) returns to 0
                if (NSEvent.pressedMouseButtons & 1) == 0 {
                    self.schedulePostDragCleanup()
                    self.dragSessionCleanupTimer?.invalidate()
                    self.dragSessionCleanupTimer = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dragSessionCleanupTimer = timer
    }

    private func schedulePostDragCleanup() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, (NSEvent.pressedMouseButtons & 1) == 0 else { return }
            if self.vm.draggingTabId != nil || self.vm.draggingFolderId != nil {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                    self.vm.draggingTabId = nil
                    self.vm.draggingFolderId = nil
                }
            }
            self.vm.commitPendingTabOrderIfNeeded()
        }
    }

    private func isPointEligibleForSpaceSwipe(_ loc: NSPoint, modifiers: NSEvent.ModifierFlags) -> Bool {
        if vm.commandBarOpen || vm.settingsOpen || vm.libraryOpen || vm.connectToolsOpen || vm.onboardingMode != nil {
            return false
        }
        if vm.draggingTabId != nil || vm.draggingFolderId != nil {
            return false
        }
        if vm.preferences.layoutMode == .vertical {
            let sidebarW = CGFloat(vm.preferences.sidebarWidth)
            if !vm.preferences.sidebarCollapsed {
                return loc.x >= 0 && loc.x <= sidebarW
            }
            if vm.sidebarHoverPeekOpen {
                return loc.x >= 0 && loc.x <= sidebarW + 18 && loc.y >= 38
            }
            return false
        } else {
            // In Horizontal Chrome mode, allow swiping Spaces/Profiles on the top Space badge area (or anywhere in top strip with Option)
            let stripH: CGFloat = vm.preferences.compactTopBar ? 42.0 : 38.0
            if loc.y >= 0 && loc.y <= stripH {
                return loc.x <= 250 || modifiers.contains(.option)
            }
            return false
        }
    }

    private func handleScrollWheelEvent(_ event: NSEvent) -> NSEvent? {
        guard belongsToThisWindow(event.window) else { return event }

        // 1. Always handle ongoing or ending horizontal swipe regardless of cursor drift or zero-delta `.ended` frame!
        if swipePhase == .absorbingMomentum {
            if event.phase == .began {
                swipePhase = .idle
            } else {
                if event.momentumPhase == .ended || event.momentumPhase == .cancelled || (event.momentumPhase.isEmpty && event.phase == .ended) {
                    swipePhase = .idle
                }
                return nil
            }
        }

        if swipePhase == .horizontalSpaces || swipePhase == .horizontalProfiles {
            if !event.momentumPhase.isEmpty {
                swipeIdleWorkItem?.cancel()
                if (event.timestamp - swipeLastMoveTimestamp) > 0.085 {
                    swipeVelocityPxPerSec = 0.0
                }
                finishHorizontalSwipe(cancelled: false)
                swipePhase = .absorbingMomentum
                return nil
            }
            if event.phase == .ended || event.phase == .cancelled {
                swipeIdleWorkItem?.cancel()
                if (event.timestamp - swipeLastMoveTimestamp) > 0.085 {
                    swipeVelocityPxPerSec = 0.0
                }
                finishHorizontalSwipe(cancelled: event.phase == .cancelled)
                swipePhase = .absorbingMomentum
                return nil
            }

            let dx = Double(event.scrollingDeltaX)
            if Swift.abs(dx) >= 0.04 {
                let dt = max(0.004, min(0.05, event.timestamp - swipeLastTimestamp))
                swipeLastTimestamp = event.timestamp
                swipeLastMoveTimestamp = event.timestamp
                let instVx = dx / dt
                swipeVelocityPxPerSec = swipeVelocityPxPerSec == 0 ? instVx : (swipeVelocityPxPerSec * 0.50 + instVx * 0.50)
                rawSpaceSwipeAccumPx += dx
                applyHorizontalSwipeFrame()
            } else {
                swipeLastTimestamp = event.timestamp
            }
            armSwipeIdleFallback()
            return nil
        }

        if swipePhase == .vertical {
            if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended || event.momentumPhase == .cancelled {
                swipePhase = .idle
            }
            return event
        }

        let loc = convertEventLocationToRoot(event)
        guard isPointEligibleForSpaceSwipe(loc, modifiers: event.modifierFlags) else {
            if swipePhase == .undecided { swipePhase = .idle }
            return event
        }

        let dx = Double(event.scrollingDeltaX)
        let dy = Double(event.scrollingDeltaY)

        // 2. Non-precise mouse wheel (e.g. Shift+Wheel or horizontal thumb wheel)
        if !event.hasPreciseScrollingDeltas {
            if Swift.abs(dx) > Swift.abs(dy) * 1.4 && Swift.abs(dx) >= 0.75 {
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastDiscreteWheelSwitchAt >= 0.26 {
                    lastDiscreteWheelSwitchAt = now
                    let step = dx < 0 ? 1 : -1
                    let useProfiles = event.modifierFlags.contains(.option) || (vm.spaces.count <= 1 && vm.profiles.count > 1)
                    if useProfiles {
                        vm.cycleProfile(delta: step)
                    } else {
                        vm.cycleSpace(delta: step)
                    }
                }
                return nil
            }
            return event
        }

        // Ignore stray momentum from a prior vertical scroll
        if !event.momentumPhase.isEmpty {
            return event
        }

        if event.phase == .began || swipePhase == .idle {
            swipePhase = .undecided
            swipeIntentX = 0.0
            swipeIntentAbsY = 0.0
            rawSpaceSwipeAccumPx = Double(vm.sidebarCarousel.visualOffset)
            swipeVelocityPxPerSec = 0.0
            swipeLastTimestamp = event.timestamp
            swipeLastMoveTimestamp = event.timestamp
            swipeThresholdHapticFired = false
        }

        if event.phase == .ended || event.phase == .cancelled {
            swipePhase = .idle
            if vm.sidebarCarousel.visualOffset != 0 {
                startCarouselSpringSettle(initialVelocityPxPerSec: 0.0, omega: 28.5)
            }
            return event
        }

        swipeIntentX += dx
        swipeIntentAbsY += Swift.abs(dy)

        let catchingMidSpring = Swift.abs(vm.sidebarCarousel.visualOffset) > 2.0
        if !catchingMidSpring && swipeIntentAbsY > 7.5 && swipeIntentAbsY >= Swift.abs(swipeIntentX) * 0.85 {
            swipePhase = .vertical
            return event
        }

        let lockThresholdX = catchingMidSpring ? 0.5 : 4.5
        if Swift.abs(swipeIntentX) > lockThresholdX && Swift.abs(swipeIntentX) > swipeIntentAbsY * 1.18 {
            stopCarouselSpringTimer()
            // Swiping in top header Profile badge OR holding Option (`⌥`) OR single-Space multi-Profile switches Profile directly!
            let onHeaderProfileZone = vm.preferences.layoutMode == .vertical && loc.y <= 44 && vm.profiles.count > 1 && event.modifierFlags.contains(.shift)
            let useProfiles = event.modifierFlags.contains(.option) || onHeaderProfileZone || (vm.spaces.count <= 1 && vm.profiles.count > 1)
            swipePhase = useProfiles ? .horizontalProfiles : .horizontalSpaces
            vm.sidebarCarousel.isProfileScope = useProfiles
            // Subtract deadzone threshold so Frame 1 glides seamlessly from 0pt with 1:1 finger tracking!
            let netInitialX = catchingMidSpring
                ? swipeIntentX
                : (swipeIntentX >= 0 ? 1.0 : -1.0) * max(0.0, Swift.abs(swipeIntentX) - lockThresholdX)
            rawSpaceSwipeAccumPx += netInitialX
            swipeLastTimestamp = event.timestamp
            swipeLastMoveTimestamp = event.timestamp
            applyHorizontalSwipeFrame()
            armSwipeIdleFallback()
            return nil
        }

        return event
    }

    /// Long-timeout safety watchdog ONLY for rare lost `.ended` events (e.g. window focus stolen mid-gesture).
    /// Never interrupts stationary fingers resting on the trackpad during normal 0.2s–1.0s pauses!
    private func armSwipeIdleFallback() {
        swipeIdleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.swipePhase == .horizontalSpaces || self.swipePhase == .horizontalProfiles {
                self.swipeVelocityPxPerSec = 0.0
                self.finishHorizontalSwipe(cancelled: false)
                self.swipePhase = .idle
            }
        }
        swipeIdleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: item)
    }

    private func currentSwipeSequenceAndActiveIndex() -> (items: [ArcSpaceModel], activeIndex: Int, isProfileMode: Bool) {
        let isProfileMode = (swipePhase == .horizontalProfiles) || vm.sidebarCarousel.isProfileScope
        if isProfileMode && vm.profiles.count > 1 {
            var repSpaces: [ArcSpaceModel] = []
            for prof in vm.profiles {
                if let existing = vm.preferredSpace(forProfileId: prof.id) {
                    repSpaces.append(existing)
                } else {
                    repSpaces.append(
                        ArcSpaceModel(
                            id: "__virtual_prof__\(prof.id)",
                            name: prof.name,
                            iconEmoji: prof.iconEmoji,
                            themeHex: ArcSpaceThemeEngine.pickNextDistinctSpaceColor(existingColors: vm.spaces.map(\.themeHex)),
                            profileId: prof.id,
                            profileDirectory: prof.partitionKey,
                            incognito: prof.incognito
                        )
                    )
                }
            }
            let curProfId = vm.activeSpace.profileId
            let idx = vm.profiles.firstIndex(where: { $0.id == curProfId }) ?? 0
            return (repSpaces, idx, true)
        }
        let idx = vm.spaces.firstIndex(where: { $0.id == vm.activeSpace.id }) ?? 0
        return (vm.spaces, idx, false)
    }

    private func applyHorizontalSwipeFrame() {
        let sidebarW = max(176.0, vm.preferences.sidebarWidth)
        let seq = currentSwipeSequenceAndActiveIndex()
        let visual = ArkoNativeRuntime.evaluateRubberBandOffset(
            rawDragPx: rawSpaceSwipeAccumPx,
            activeIndex: seq.activeIndex,
            spaceCount: seq.items.count,
            sidebarWidth: sidebarW
        )

        let stride = sidebarW + 8.0
        let snapThreshold = min(sidebarW, 260.0) * 0.23
        var neighbor: ArcSpaceModel? = nil
        var previewHex: String? = nil
        var progress: Double = 0.0
        var atmosphereProgress: Double = 0.0

        if visual < -0.5 && seq.activeIndex + 1 < seq.items.count {
            let target = seq.items[seq.activeIndex + 1]
            neighbor = target
            previewHex = target.themeHex
            progress = min(1.0, Swift.abs(visual) / max(1.0, sidebarW * 0.65))
            atmosphereProgress = min(1.0, Swift.abs(visual) / stride)
        } else if visual > 0.5 && seq.activeIndex > 0 {
            let target = seq.items[seq.activeIndex - 1]
            neighbor = target
            previewHex = target.themeHex
            progress = min(1.0, Swift.abs(visual) / max(1.0, sidebarW * 0.65))
            atmosphereProgress = min(1.0, Swift.abs(visual) / stride)
        }
        swipeActivePreviewHex = previewHex
        settleAtmosphereOverlayHex = nil

        let includeFavoritesInSlides = !vm.shouldAnchorFavoritesAboveCarousel

        let nextHeaderPreviewId: String? = {
            guard progress >= 0.52, let nb = neighbor, !nb.id.hasPrefix("__virtual_prof__") else { return nil }
            return nb.id
        }()
        if vm.spaceSwipeHeaderPreviewSpaceId != nextHeaderPreviewId {
            vm.spaceSwipeHeaderPreviewSpaceId = nextHeaderPreviewId
        }

        // Pure CoreAnimation GPU slide update — zero per-frame SwiftUI body invalidation!
        let renderableNeighbor: ArcSpaceModel? = (neighbor?.id.hasPrefix("__virtual_prof__") == true) ? nil : neighbor
        vm.sidebarCarousel.updateGestureFrame(
            offset: CGFloat(visual),
            activeSpace: vm.activeSpace,
            neighbor: renderableNeighbor,
            includeFavoritesInSlides: includeFavoritesInSlides,
            previewHex: previewHex,
            progress: progress
        )

        let crossed = Swift.abs(visual) >= snapThreshold && (
            (visual < 0 && seq.activeIndex + 1 < seq.items.count) ||
            (visual > 0 && seq.activeIndex > 0)
        )
        if crossed && !swipeThresholdHapticFired {
            swipeThresholdHapticFired = true
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        } else if !crossed && swipeThresholdHapticFired && Swift.abs(visual) < snapThreshold * 0.82 {
            swipeThresholdHapticFired = false
        }

        updateWindowAtmosphereTint(previewHex: previewHex, progress: atmosphereProgress)
    }

    private func finishHorizontalSwipe(cancelled: Bool) {
        let sidebarW = max(176.0, vm.preferences.sidebarWidth)
        let stride = sidebarW + 8.0
        let gestureW = min(sidebarW, 260.0)
        let offset = Double(vm.sidebarCarousel.visualOffset)
        let vx = swipeVelocityPxPerSec
        let seq = currentSwipeSequenceAndActiveIndex()
        let lastPreviewHex = swipeActivePreviewHex

        defer {
            rawSpaceSwipeAccumPx = 0.0
            swipeVelocityPxPerSec = 0.0
            swipeActivePreviewHex = nil
            swipeThresholdHapticFired = false
        }

        guard !cancelled, seq.items.count > 1, Swift.abs(offset) > 1.0 else {
            clearSwipePreviewAndSettle(reboundPreviewHex: lastPreviewHex, velocity: vx, omega: 28.5)
            return
        }

        let step = offset < 0 ? 1 : -1
        let candidateIdx = seq.activeIndex + step
        guard candidateIdx >= 0 && candidateIdx < seq.items.count else {
            // Boundary rubber-band rebound
            clearSwipePreviewAndSettle(reboundPreviewHex: nil, velocity: vx, omega: 29.0)
            return
        }

        let projected = offset + vx * 0.165
        let sameDirectionFlick = (vx * offset > 0) &&
            Swift.abs(offset) >= gestureW * 0.065 &&
            Swift.abs(vx) >= 135.0 &&
            Swift.abs(projected) >= gestureW * 0.20
        let shouldCommit = Swift.abs(offset) >= gestureW * 0.23 || sameDirectionFlick

        if shouldCommit {
            let outgoingSpace = vm.activeSpace
            let dir = step > 0 ? "right" : "left"
            if vm.spaceSwipeHeaderPreviewSpaceId != nil {
                vm.spaceSwipeHeaderPreviewSpaceId = nil
            }
            // Preserve seamless opacity continuity: base layer switches to new Space while preview overlay holds outgoing Space
            // at `(1 - p) = abs(handoffOffset) / stride` and glides smoothly to 0.0 alongside the spring!
            settleAtmosphereOverlayHex = outgoingSpace.themeHex
            if seq.isProfileMode && vm.profiles.indices.contains(candidateIdx) {
                vm.switchProfile(to: vm.profiles[candidateIdx].id, direction: dir, fromSwipeGesture: true)
            } else {
                vm.switchSpace(to: seq.items[candidateIdx].id, direction: dir, fromSwipeGesture: true)
            }

            // O(1) GPU 3-host rotation: incoming slide was already pre-mounted and glides seamlessly to `0`!
            vm.sidebarCarousel.prepareCommitHandoff(
                newActiveSpace: vm.activeSpace,
                outgoingSpace: outgoingSpace,
                preCommitOffset: CGFloat(offset),
                step: step,
                sidebarWidth: CGFloat(sidebarW),
                includeFavoritesInSlides: !vm.shouldAnchorFavoritesAboveCarousel
            )
            let handoffProg = min(1.0, Double(Swift.abs(vm.sidebarCarousel.visualOffset)) / stride)
            updateWindowAtmosphereTint(previewHex: settleAtmosphereOverlayHex, progress: handoffProg)
            startCarouselSpringSettle(initialVelocityPxPerSec: vx, omega: 28.5)
        } else {
            clearSwipePreviewAndSettle(reboundPreviewHex: lastPreviewHex, velocity: vx, omega: 28.5)
        }
    }

    private func clearSwipePreviewAndSettle(reboundPreviewHex: String?, velocity: Double, omega: Double) {
        if vm.spaceSwipeHeaderPreviewSpaceId != nil {
            vm.spaceSwipeHeaderPreviewSpaceId = nil
        }
        settleAtmosphereOverlayHex = reboundPreviewHex
        let stride = max(188.0, vm.preferences.sidebarWidth) + 8.0
        let curProg = min(1.0, Double(Swift.abs(vm.sidebarCarousel.visualOffset)) / stride)
        updateWindowAtmosphereTint(previewHex: settleAtmosphereOverlayHex, progress: curProg)
        startCarouselSpringSettle(initialVelocityPxPerSec: velocity, omega: omega)
    }

    private func stopCarouselSpringTimer() {
        carouselDisplayLink?.invalidate()
        carouselDisplayLink = nil
    }

    private func completeCarouselAndAtmosphereSettle() {
        stopCarouselSpringTimer()
        settleAtmosphereOverlayHex = nil
        vm.sidebarCarousel.finishSettle(activeSpace: vm.activeSpace)
        if vm.spaceSwipeHeaderPreviewSpaceId != nil {
            vm.spaceSwipeHeaderPreviewSpaceId = nil
        }
        updateWindowAtmosphereTint()
        vm.finalizeSwipeSpaceSwitchIfNeeded()
    }

    private func startCarouselSpringSettle(initialVelocityPxPerSec: Double, omega: Double) {
        stopCarouselSpringTimer()
        let startOffset = Double(vm.sidebarCarousel.visualOffset)
        if Swift.abs(startOffset) < 0.35 && Swift.abs(initialVelocityPxPerSec) < 6.0 {
            completeCarouselAndAtmosphereSettle()
            return
        }

        // Clamp initial velocity so critically-damped oscillator (`zeta = 1.0`) never overshoots `0`
        let clampedV: Double
        if startOffset > 0 {
            clampedV = max(-omega * startOffset, min(0.0, initialVelocityPxPerSec))
        } else {
            clampedV = min(-omega * startOffset, max(0.0, initialVelocityPxPerSec))
        }
        carouselSpringOmega = omega
        carouselSpringVelocity = clampedV
        carouselLastTickTime = CACurrentMediaTime()

        let link = rootView.displayLink(target: self, selector: #selector(handleCarouselDisplayLink(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        carouselDisplayLink = link
    }

    @objc private func handleCarouselDisplayLink(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let linkDt = link.targetTimestamp - link.timestamp
        let rawDt = linkDt > 0.001 ? linkDt : (now - carouselLastTickTime)
        let dt = min(0.032, max(0.002, rawDt))
        carouselLastTickTime = now

        let curPos = Double(vm.sidebarCarousel.visualOffset)
        let res = ArkoNativeRuntime.stepCriticallyDampedSpring(
            position: curPos,
            velocity: carouselSpringVelocity,
            target: 0.0,
            omega: carouselSpringOmega,
            dtSeconds: dt
        )
        if res.settled {
            completeCarouselAndAtmosphereSettle()
        } else {
            carouselSpringVelocity = res.velocity
            vm.sidebarCarousel.updateSettleOffset(CGFloat(res.position))
            if let overlayHex = settleAtmosphereOverlayHex {
                let stride = max(188.0, vm.preferences.sidebarWidth) + 8.0
                let remProg = min(1.0, Swift.abs(res.position) / stride)
                updateWindowAtmosphereTint(previewHex: overlayHex, progress: remProg)
            }
        }
    }

    private static func applyThemeColors(
        _ theme: ArcSpaceThemeTokens,
        isDark: Bool,
        toTint tintLayer: CAGradientLayer,
        aura auraLayer: CAGradientLayer
    ) {
        _ = isDark
        tintLayer.colors = [
            NSColor(
                srgbRed: CGFloat(theme.sidebarTopMix.r),
                green: CGFloat(theme.sidebarTopMix.g),
                blue: CGFloat(theme.sidebarTopMix.b),
                alpha: CGFloat(theme.sidebarTopMix.a)
            ).cgColor,
            NSColor(
                srgbRed: CGFloat(theme.sidebarMidMix.r),
                green: CGFloat(theme.sidebarMidMix.g),
                blue: CGFloat(theme.sidebarMidMix.b),
                alpha: CGFloat(theme.sidebarMidMix.a)
            ).cgColor,
            NSColor(
                srgbRed: CGFloat(theme.sidebarBotMix.r),
                green: CGFloat(theme.sidebarBotMix.g),
                blue: CGFloat(theme.sidebarBotMix.b),
                alpha: CGFloat(theme.sidebarBotMix.a)
            ).cgColor
        ]
        let aura = theme.sidebarRadialAura
        auraLayer.colors = [
            NSColor(srgbRed: CGFloat(aura.r), green: CGFloat(aura.g), blue: CGFloat(aura.b), alpha: CGFloat(aura.a)).cgColor,
            NSColor(srgbRed: CGFloat(aura.r), green: CGFloat(aura.g), blue: CGFloat(aura.b), alpha: 0.0).cgColor
        ]
    }

    /// Zero-redraw 120Hz Window Atmosphere compositor:
    /// Bakes base & preview `CAGradientLayer.colors` AT MOST ONCE per Space identity change,
    /// then crossfades strictly via flat `CALayer.opacity` during swipe & spring settle!
    private func updateWindowAtmosphereTint(previewHex: String? = nil, progress: Double = 0.0) {
        let isDark = vm.effectiveIsDark
        let baseHex = vm.effectiveSpaceHex
        let baseSig = "\(isDark ? 1 : 0)|\(baseHex)"
        let bounds = rootView.bounds

        let resolvedPreviewHex: String?
        let resolvedProgress: Double
        if let previewHex {
            resolvedPreviewHex = ArcSpaceThemeEngine.normalizeSpaceHex(previewHex)
            resolvedProgress = progress
        } else if let settleHex = settleAtmosphereOverlayHex {
            resolvedPreviewHex = ArcSpaceThemeEngine.normalizeSpaceHex(settleHex)
            let stride = max(188.0, vm.preferences.sidebarWidth) + 8.0
            resolvedProgress = min(1.0, Double(Swift.abs(vm.sidebarCarousel.visualOffset)) / stride)
        } else {
            resolvedPreviewHex = nil
            resolvedProgress = 0.0
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if spaceTintLayer.frame != bounds {
            spaceTintLayer.frame = bounds
            spaceAuraLayer.frame = bounds
            previewTintLayer.frame = bounds
            previewAuraLayer.frame = bounds
        }
        if baseSig != lastBaseAtmosphereSignature {
            lastBaseAtmosphereSignature = baseSig
            Self.applyThemeColors(vm.currentSpaceTheme, isDark: isDark, toTint: spaceTintLayer, aura: spaceAuraLayer)
        }

        if let prevHex = resolvedPreviewHex, prevHex != baseHex, resolvedProgress > 0.002 {
            let prevSig = "\(isDark ? 1 : 0)|\(prevHex)"
            if prevSig != lastPreviewAtmosphereSignature {
                lastPreviewAtmosphereSignature = prevSig
                let prevTheme = vm.spaceTheme(forHex: prevHex, isDark: isDark)
                Self.applyThemeColors(prevTheme, isDark: isDark, toTint: previewTintLayer, aura: previewAuraLayer)
            }
            if previewTintLayer.isHidden {
                previewTintLayer.isHidden = false
                previewAuraLayer.isHidden = false
            }
            let alpha = Float(max(0.0, min(1.0, resolvedProgress)))
            previewTintLayer.opacity = alpha
            previewAuraLayer.opacity = alpha
        } else if !previewTintLayer.isHidden || previewTintLayer.opacity > 0.0 {
            previewTintLayer.opacity = 0.0
            previewAuraLayer.opacity = 0.0
            previewTintLayer.isHidden = true
            previewAuraLayer.isHidden = true
        }
        CATransaction.commit()
    }

    /// Converts a webpage viewport-relative rectangle (`NSRect` with top-left origin) into macOS screen coordinates.
    func convertViewportRectToScreen(_ viewportRect: NSRect, forTabId tabId: String) -> NSRect? {
        if let handle = vm.surfacesByTabId[tabId], !handle.nativeView.isHidden, handle.nativeView.window === mainWindow {
            let nv = handle.nativeView
            let rectInRoot = nv.convert(viewportRect, to: rootView)
            let winH = rootView.bounds.height
            let rectInWindow = NSRect(
                x: rectInRoot.minX,
                y: winH - rectInRoot.maxY,
                width: rectInRoot.width,
                height: rectInRoot.height
            )
            return mainWindow.convertToScreen(rectInWindow)
        }
        let hostClip: NSView
        if vm.activeSplitView.enabled {
            if vm.rightSplitTab?.id == tabId {
                hostClip = secondaryClipView
            } else {
                hostClip = primaryClipView
            }
        } else {
            hostClip = primaryClipView
        }
        guard !hostClip.isHidden else { return nil }
        // `rootView` and `hostClip` are flipped (`isFlipped == true`), whereas `NSWindow` coordinates are unflipped!
        let rectInRoot = hostClip.convert(viewportRect, to: rootView)
        let winH = rootView.bounds.height
        let rectInWindow = NSRect(
            x: rectInRoot.minX,
            y: winH - rectInRoot.maxY,
            width: rectInRoot.width,
            height: rectInRoot.height
        )
        return mainWindow.convertToScreen(rectInWindow)
    }

    func syncPresentedSheetsIfNeeded() {
        // 1. Two-Column Editorial Settings Sheet (`⌘,`)
        if vm.settingsOpen && settingsSheetWindow == nil {
            let sheetWin = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 580),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            sheetWin.titleVisibility = .hidden
            sheetWin.titlebarAppearsTransparent = true
            sheetWin.titlebarSeparatorStyle = .none
            sheetWin.appearance = NSAppearance(named: vm.effectiveIsDark ? .darkAqua : .aqua)
            sheetWin.contentView = makeChromelessHostingView(
                rootView: ArkoTwoColumnSettingsModalView(vm: vm) { [weak self] in
                    self?.vm.settingsOpen = false
                    self?.syncPresentedSheetsIfNeeded()
                }
            )
            settingsSheetWindow = sheetWin
            mainWindow.beginSheet(sheetWin) { [weak self] _ in
                Task { @MainActor in
                    self?.settingsSheetWindow = nil
                    self?.vm.settingsOpen = false
                }
            }
        } else if !vm.settingsOpen, let sheetWin = settingsSheetWindow {
            mainWindow.endSheet(sheetWin)
            settingsSheetWindow = nil
        }

        // 2. Rich Calm Reader View Sheet (`⇧⌘R`)
        if let payload = vm.readerPayload, readerSheetWindow == nil {
            let rWin = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 820, height: 660),
                styleMask: [.titled, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            rWin.titleVisibility = .hidden
            rWin.titlebarAppearsTransparent = true
            rWin.titlebarSeparatorStyle = .none
            rWin.appearance = NSAppearance(named: vm.effectiveIsDark ? .darkAqua : .aqua)
            rWin.contentView = makeChromelessHostingView(
                rootView: ArkoRichReaderModalView(vm: vm, payload: payload) { [weak self] in
                    self?.vm.readerPayload = nil
                    self?.syncPresentedSheetsIfNeeded()
                }
            )
            readerSheetWindow = rWin
            mainWindow.beginSheet(rWin) { [weak self] _ in
                Task { @MainActor in
                    self?.readerSheetWindow = nil
                    self?.vm.readerPayload = nil
                }
            }
        } else if vm.readerPayload == nil, let rWin = readerSheetWindow {
            mainWindow.endSheet(rWin)
            readerSheetWindow = nil
        }

        // 3. Bookmarks & History Library Sheet (`⌘Y`)
        if vm.libraryOpen && librarySheetWindow == nil {
            let libWin = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 700, height: 520),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            libWin.titleVisibility = .hidden
            libWin.titlebarAppearsTransparent = true
            libWin.titlebarSeparatorStyle = .none
            libWin.appearance = NSAppearance(named: vm.effectiveIsDark ? .darkAqua : .aqua)
            libWin.contentView = makeChromelessHostingView(
                rootView: ArkoLibraryModalView(vm: vm) { [weak self] in
                    self?.vm.libraryOpen = false
                    self?.syncPresentedSheetsIfNeeded()
                }
            )
            librarySheetWindow = libWin
            mainWindow.beginSheet(libWin) { [weak self] _ in
                Task { @MainActor in
                    self?.librarySheetWindow = nil
                    self?.vm.libraryOpen = false
                }
            }
        } else if !vm.libraryOpen, let libWin = librarySheetWindow {
            mainWindow.endSheet(libWin)
            librarySheetWindow = nil
        }

        // 4. Connected Workspace Tools Sheet (`⇧⌘K`)
        if vm.connectToolsOpen && connectToolsSheetWindow == nil {
            let ctWin = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 540),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            ctWin.titleVisibility = .hidden
            ctWin.titlebarAppearsTransparent = true
            ctWin.titlebarSeparatorStyle = .none
            ctWin.appearance = NSAppearance(named: vm.effectiveIsDark ? .darkAqua : .aqua)
            ctWin.contentView = makeChromelessHostingView(
                rootView: ArkoConnectToolsModalView(vm: vm) { [weak self] in
                    self?.vm.connectToolsOpen = false
                    self?.syncPresentedSheetsIfNeeded()
                }
            )
            connectToolsSheetWindow = ctWin
            mainWindow.beginSheet(ctWin) { [weak self] _ in
                Task { @MainActor in
                    self?.connectToolsSheetWindow = nil
                    self?.vm.connectToolsOpen = false
                }
            }
        } else if !vm.connectToolsOpen, let ctWin = connectToolsSheetWindow {
            mainWindow.endSheet(ctWin)
            connectToolsSheetWindow = nil
        }

        // 5. Multi-Step Onboarding & Browser Migration Wizard
        if let obMode = vm.onboardingMode, onboardingSheetWindow == nil {
            let sheetSize = obMode == "standalone"
                ? NSSize(width: 660, height: 552)
                : NSSize(width: 840, height: 568)
            let obWin = NSWindow(
                contentRect: NSRect(origin: .zero, size: sheetSize),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            obWin.titleVisibility = .hidden
            obWin.titlebarAppearsTransparent = true
            obWin.titlebarSeparatorStyle = .none
            obWin.appearance = NSAppearance(named: vm.effectiveIsDark ? .darkAqua : .aqua)
            obWin.contentView = makeChromelessHostingView(
                rootView: ArkoOnboardingWizardView(vm: vm, mode: obMode) { [weak self] in
                    self?.vm.onboardingMode = nil
                    self?.syncPresentedSheetsIfNeeded()
                }
            )
            onboardingSheetWindow = obWin
            mainWindow.beginSheet(obWin) { [weak self] _ in
                Task { @MainActor in
                    self?.onboardingSheetWindow = nil
                    self?.vm.onboardingMode = nil
                }
            }
        } else if vm.onboardingMode == nil, let obWin = onboardingSheetWindow {
            mainWindow.endSheet(obWin)
            onboardingSheetWindow = nil
        }
    }

    // MARK: - Synchronous Single-CATransaction Zero-Reflow Layout Engine

    func applyCompositorLayout(animated: Bool, lockPrimaryWidth: Bool) {
        let winSize = rootView.bounds.size
        guard winSize.width > 100 && winSize.height > 100 else { return }

        let isDark = vm.effectiveIsDark
        if splitSashView.isDarkTheme != isDark {
            splitSashView.isDarkTheme = isDark
        }
        if lastAppliedIsDark != isDark {
            lastAppliedIsDark = isDark
            let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            mainWindow.appearance = targetAppearance
            hardwareOverlayWindow?.appearance = targetAppearance
            settingsSheetWindow?.appearance = targetAppearance
            readerSheetWindow?.appearance = targetAppearance
            librarySheetWindow?.appearance = targetAppearance
            connectToolsSheetWindow?.appearance = targetAppearance
            onboardingSheetWindow?.appearance = targetAppearance
        }
        repositionTrafficLights()
        updateWindowAtmosphereTint()

        let isHorizontalMode = (vm.preferences.layoutMode == .horizontal)
        let sidebarW = liveDraggingSidebarWidth ?? vm.preferences.sidebarWidth
        let sidebarCollapsed = isHorizontalMode ? true : vm.preferences.sidebarCollapsed
        let aiW = liveDraggingAISidebarWidth ?? vm.preferences.aiSidebarWidth
        let aiOpen = vm.preferences.aiSidebarOpen
        let aiPinned = vm.preferences.aiSidebarPinned
        let aiDocked = aiOpen && aiPinned
        let split = vm.activeSplitView
        let baseChromeH: Double = isHorizontalMode
            ? (vm.preferences.compactTopBar ? 42.0 : 76.0)
            : (vm.preferences.compactTopBar ? 0.0 : 38.0)

        let targetPlan = ArkoNativeRuntime.computeViewportPlan(
            windowWidth: Double(winSize.width),
            windowHeight: Double(winSize.height),
            leftSidebarWidth: sidebarW,
            leftSidebarProgress: sidebarCollapsed ? 0.0 : 1.0,
            rightAIWidth: aiW,
            rightAIProgress: aiDocked ? 1.0 : 0.0,
            topBarHeight: baseChromeH,
            findBarHeight: 0.0,
            outerPadding: 6.0,
            splitEnabled: split.enabled,
            splitRatio: split.ratio,
            splitGap: 10.0,
            lockedPrimaryWidth: 0.0
        )

        let sidebarFrame = NSRect(
            x: 0,
            y: 0,
            width: sidebarCollapsed ? 0 : CGFloat(sidebarW),
            height: winSize.height
        )
        sidebarClipView.isHidden = isHorizontalMode
        sidebarHostingView.frame = NSRect(x: 0, y: 0, width: CGFloat(sidebarW), height: winSize.height)
        sidebarResizeSash.isHidden = sidebarCollapsed
        sidebarResizeSash.frame = NSRect(x: max(0, CGFloat(sidebarW) - 3), y: 0, width: 6, height: winSize.height)
        leftPeekSensor.isHidden = isHorizontalMode || !vm.preferences.sidebarCollapsed
        leftPeekSensor.frame = NSRect(x: 0, y: 46, width: 7, height: max(0, winSize.height - 54))

        let headerH = CGFloat(baseChromeH)
        let isUnifiedVerticalCard = !isHorizontalMode && !split.enabled

        let topBarFrame: NSRect
        let primaryClipRect: NSRect
        let primaryInnerRect: NSRect
        let secondaryClipRect: NSRect
        let secondaryInnerRect: NSRect

        if isUnifiedVerticalCard {
            // 1:1 Dia Framed Sheet: Top Bar + Webpage live inside ONE unified 10pt elevated card!
            let cardX: CGFloat = sidebarCollapsed ? 6.0 : CGFloat(sidebarW).rounded()
            let rightInset: CGFloat = aiDocked ? (CGFloat(aiW).rounded() + 12.0) : 6.0
            let cardW = max(160.0, (winSize.width - cardX - rightInset).rounded())
            let cardY: CGFloat = 5.0
            let cardH = max(120.0, (winSize.height - cardY - 6.0).rounded())

            primaryClipRect = NSRect(x: cardX, y: cardY, width: cardW, height: cardH)
            topBarFrame = NSRect(x: 0, y: 0, width: cardW, height: headerH)
            primaryInnerRect = NSRect(
                x: 0,
                y: headerH,
                width: cardW,
                height: max(80.0, cardH - headerH)
            )
            secondaryClipRect = .zero
            secondaryInnerRect = .zero

            if topBarClipView.superview !== primaryClipView {
                topBarClipView.removeFromSuperview()
                primaryClipView.addSubview(topBarClipView)
            }
            topBarClipView.layer?.backgroundColor = NSColor.clear.cgColor
            topBarClipView.layer?.cornerRadius = 0
            topBarClipView.layer?.borderWidth = 0
            primaryShadowView.isHidden = false
            primaryShadowView.layer?.shadowOpacity = isDark ? 0.30 : 0.08
        } else {
            if topBarClipView.superview !== rootView {
                topBarClipView.removeFromSuperview()
                rootView.addSubview(topBarClipView, positioned: .above, relativeTo: secondaryClipView)
            }
            topBarFrame = NSRect(
                x: isHorizontalMode ? 0 : CGFloat(targetPlan.topBarFrame.x),
                y: isHorizontalMode ? 0 : CGFloat(targetPlan.topBarFrame.y),
                width: isHorizontalMode ? (aiDocked ? max(200, winSize.width - CGFloat(aiW) - 6) : winSize.width) : CGFloat(targetPlan.topBarFrame.width),
                height: headerH
            )
            topBarClipView.layer?.backgroundColor = NSColor.clear.cgColor
            topBarClipView.layer?.cornerRadius = isHorizontalMode ? 0 : 10
            topBarClipView.layer?.borderWidth = isHorizontalMode ? 0 : 0.5
            topBarClipView.layer?.borderColor = (isDark
                ? NSColor.white.withAlphaComponent(0.10)
                : NSColor.black.withAlphaComponent(0.075)).cgColor

            let splitHeaderInset: CGFloat = split.enabled ? 32.0 : 0.0
            let rawPrimaryY: CGFloat = isHorizontalMode
                ? (headerH + 4.0)
                : (CGFloat(targetPlan.primaryClipFrame.y) + (headerH > 0.5 ? 5.0 : 0.0))
            let rawPrimaryH = max(80.0, winSize.height - rawPrimaryY - 6.0)

            primaryClipRect = NSRect(
                x: CGFloat(targetPlan.primaryClipFrame.x),
                y: rawPrimaryY + splitHeaderInset,
                width: CGFloat(targetPlan.primaryClipFrame.width),
                height: max(80.0, rawPrimaryH - splitHeaderInset)
            )
            primaryInnerRect = NSRect(
                x: 0,
                y: 0,
                width: CGFloat(targetPlan.primaryInnerBounds.width),
                height: primaryClipRect.height
            )
            secondaryClipRect = NSRect(
                x: CGFloat(targetPlan.secondaryClipFrame.x),
                y: rawPrimaryY + splitHeaderInset,
                width: CGFloat(targetPlan.secondaryClipFrame.width),
                height: max(80.0, rawPrimaryH - splitHeaderInset)
            )
            secondaryInnerRect = NSRect(
                x: 0,
                y: 0,
                width: CGFloat(targetPlan.secondaryInnerBounds.width),
                height: secondaryClipRect.height
            )

            primaryShadowView.isHidden = split.enabled
            primaryShadowView.layer?.shadowOpacity = isDark ? 0.30 : 0.07

            if split.enabled {
                leftSplitHeaderBar.isHidden = false
                rightSplitHeaderBar.isHidden = false
                leftSplitHeaderBar.frame = NSRect(x: primaryClipRect.minX, y: rawPrimaryY, width: primaryClipRect.width, height: 28)
                rightSplitHeaderBar.frame = NSRect(x: secondaryClipRect.minX, y: rawPrimaryY, width: secondaryClipRect.width, height: 28)

                let lTab = vm.leftSplitTab
                let rTab = vm.rightSplitTab
                let lTitle = lTab.map { $0.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: $0.url) : $0.title } ?? (vm.isZh ? "左侧分屏" : "Left Pane")
                let rTitle = rTab.map { $0.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: $0.url) : $0.title } ?? (vm.isZh ? "右侧分屏" : "Right Pane")
                let lBadge = lTab.flatMap { ArkoBrowserViewModel.isInternalURL($0.url) ? nil : (vm.tabSlot(for: $0.id).activeBackend == .nativeWebKit120Hz ? "WK" : "CR") } ?? ""
                let rBadge = rTab.flatMap { ArkoBrowserViewModel.isInternalURL($0.url) ? nil : (vm.tabSlot(for: $0.id).activeBackend == .nativeWebKit120Hz ? "WK" : "CR") } ?? ""

                leftSplitHeaderBar.update(
                    title: lTitle,
                    engineCode: lBadge,
                    isFocused: split.activePane != "right",
                    isDark: isDark,
                    accentHex: vm.effectiveSpaceHex
                )
                rightSplitHeaderBar.update(
                    title: rTitle,
                    engineCode: rBadge,
                    isFocused: split.activePane == "right",
                    isDark: isDark,
                    accentHex: vm.effectiveSpaceHex
                )
            }
        }

        if !split.enabled {
            leftSplitHeaderBar.isHidden = true
            rightSplitHeaderBar.isHidden = true
        }

        topBarClipView.isHidden = (headerH <= 0.5)
        topBarHostingView.isHidden = isHorizontalMode || baseChromeH <= 0.5
        topBarHostingView.frame = NSRect(x: 0, y: 0, width: topBarFrame.width, height: CGFloat(baseChromeH))

        if isHorizontalMode {
            if horizontalChromeHostingView == nil {
                let hc = makeChromelessHostingView(rootView: ArkoHorizontalChromeBarView(vm: vm))
                topBarClipView.addSubview(hc)
                horizontalChromeHostingView = hc
            }
            horizontalChromeHostingView?.isHidden = false
            horizontalChromeHostingView?.frame = NSRect(x: 0, y: 0, width: topBarFrame.width, height: CGFloat(baseChromeH))
        } else {
            horizontalChromeHostingView?.isHidden = true
        }

        // Position floating top-right Find-in-Page pill inside topmost Hardware Overlay Window
        if vm.findBarOpen {
            if findBarHostingView == nil {
                let fb = makeChromelessHostingView(rootView: ArkoFindBarView(vm: vm))
                overlayRootView.addSubview(fb, positioned: .below, relativeTo: peekBackdropView)
                findBarHostingView = fb
            }
            findBarHostingView?.isHidden = false
            let activeViewport = (split.enabled && split.activePane == "right")
                ? secondaryClipRect
                : NSRect(
                    x: primaryClipRect.minX,
                    y: primaryClipRect.minY + primaryInnerRect.minY,
                    width: primaryClipRect.width,
                    height: primaryInnerRect.height
                )
            let viewportMaxX = (aiOpen && !aiPinned)
                ? min(activeViewport.maxX, winSize.width - CGFloat(aiW) - 20.0)
                : activeViewport.maxX
            let pillW = min(332.0, max(220.0, viewportMaxX - activeViewport.minX - 24.0))
            findBarHostingView?.frame = NSRect(
                x: max(activeViewport.minX + 12.0, viewportMaxX - pillW - 14.0),
                y: activeViewport.minY + 10.0,
                width: pillW,
                height: 36.0
            )
        } else {
            findBarHostingView?.isHidden = true
        }

        let floatingTopY: CGFloat = headerH > 0.5 ? (isHorizontalMode ? headerH + 6.0 : 49.0) : 10.0
        let aiCornerRadius: CGFloat = aiPinned ? 10.0 : 13.0
        let aiY: CGFloat = aiPinned ? 5.0 : floatingTopY
        let aiHeight: CGFloat = aiPinned
            ? max(100.0, winSize.height - 11.0)
            : max(160.0, winSize.height - floatingTopY - 12.0)
        let aiOpenX: CGFloat = aiPinned
            ? (winSize.width - CGFloat(aiW) - 6.0)
            : (winSize.width - CGFloat(aiW) - 12.0)
        let aiClosedX: CGFloat = winSize.width + 22.0
        let aiFrame = NSRect(
            x: aiOpen ? aiOpenX : aiClosedX,
            y: aiY,
            width: CGFloat(aiW),
            height: aiHeight
        )

        aiAnimationToken &+= 1
        let currentAIToken = aiAnimationToken

        let targetAIParent: NSView = aiPinned ? rootView : overlayRootView
        let wasAIVisible = !aiSidebarShadowContainer.isHidden && (aiSidebarHostingView?.isHidden == false)
        let prevAIFrame = aiSidebarShadowContainer.frame

        if aiSidebarShadowContainer.superview !== targetAIParent {
            aiSidebarShadowContainer.removeFromSuperview()
            aiResizeSash.removeFromSuperview()
            if aiPinned {
                rootView.addSubview(aiSidebarShadowContainer)
                rootView.addSubview(aiResizeSash)
            } else {
                overlayRootView.addSubview(aiSidebarShadowContainer, positioned: .below, relativeTo: peekBackdropView)
                overlayRootView.addSubview(aiResizeSash, positioned: .above, relativeTo: aiSidebarShadowContainer)
            }
            if wasAIVisible && prevAIFrame.width > 10 {
                aiSidebarShadowContainer.frame = prevAIFrame
            }
        }

        aiSidebarClipView.layer?.cornerRadius = aiCornerRadius
        if aiPinned {
            aiSidebarShadowContainer.layer?.shadowOpacity = 0.0
        } else {
            aiSidebarShadowContainer.layer?.shadowOpacity = isDark ? 0.28 : 0.12
            syncShadowPathIfNeeded(
                on: aiSidebarShadowContainer,
                size: aiFrame.size,
                cornerRadius: aiCornerRadius,
                cached: &lastAIShadowSize
            )
        }

        if aiOpen {
            isFloatingAISidebarAnimatingOut = false
            if aiSidebarHostingView == nil {
                let aiHost = makeChromelessHostingView(rootView: ArkoAISidebarView(vm: vm))
                aiHost.wantsLayer = true
                aiHost.layer?.backgroundColor = NSColor.clear.cgColor
                aiHost.autoresizingMask = [.width, .height]
                aiSidebarClipView.addSubview(aiHost)
                aiSidebarHostingView = aiHost
            }
            if animated && !wasAIVisible {
                let seedRect = NSRect(x: aiClosedX, y: aiY, width: CGFloat(aiW), height: aiHeight)
                aiSidebarShadowContainer.frame = seedRect
                aiSidebarClipView.frame = NSRect(origin: .zero, size: seedRect.size)
                aiSidebarHostingView?.frame = NSRect(origin: .zero, size: seedRect.size)
            } else {
                aiSidebarClipView.frame = NSRect(origin: .zero, size: aiFrame.size)
                aiSidebarHostingView?.frame = NSRect(origin: .zero, size: aiFrame.size)
            }
            aiSidebarShadowContainer.isHidden = false
            aiSidebarHostingView?.isHidden = false
        } else if animated && wasAIVisible {
            isFloatingAISidebarAnimatingOut = !aiPinned
            aiSidebarShadowContainer.isHidden = false
            aiSidebarHostingView?.isHidden = false
        } else {
            isFloatingAISidebarAnimatingOut = false
            aiSidebarShadowContainer.isHidden = true
            aiSidebarHostingView?.isHidden = true
        }
        aiResizeSash.isHidden = !aiOpen
        aiResizeSash.frame = NSRect(x: aiFrame.minX - 5, y: aiFrame.minY, width: 6, height: aiFrame.height)

        syncHardwareOverlayZOrder()

        let topBarInWindow = isUnifiedVerticalCard
            ? NSRect(x: primaryClipRect.minX, y: primaryClipRect.minY, width: primaryClipRect.width, height: headerH)
            : topBarFrame

        mountActiveSurfaces(
            split: split,
            isDark: isDark,
            primaryInnerRect: primaryInnerRect,
            secondaryInnerRect: secondaryInnerRect
        )

        mountPeekAndExtensionPopupCards(winSize: winSize, primaryClipRect: primaryClipRect, topBarFrame: topBarInWindow, isDark: isDark)

        let springTiming = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        syncShadowPathIfNeeded(
            on: primaryShadowView,
            size: primaryClipRect.size,
            cornerRadius: 10,
            cached: &lastPrimaryShadowSize,
            animatedDuration: animated ? 0.22 : 0,
            timingFunction: animated ? springTiming : nil
        )

        if animated {
            let primaryGeometryChanged = !NSEqualRects(primaryClipView.frame, primaryClipRect)
                || (split.enabled && !NSEqualRects(secondaryClipView.frame, secondaryClipRect))

            if lockPrimaryWidth && primaryGeometryChanged {
                let wideWidth = max(primaryClipView.frame.width, primaryInnerRect.width)
                let holdRect = NSRect(x: 0, y: primaryInnerRect.minY, width: wideWidth, height: primaryInnerRect.height)
                primaryInternalHost.frame = holdRect
                if let pTab = split.enabled ? vm.leftSplitTab : vm.activeTab,
                   let pSurface = vm.surfacesByTabId[pTab.id] {
                    pSurface.nativeView.frame = holdRect
                }
            } else if !NSEqualRects(primaryInternalHost.frame, primaryInnerRect) {
                primaryInternalHost.frame = primaryInnerRect
            }
            if split.enabled, let sHost = secondaryInternalHost, !NSEqualRects(sHost.frame, secondaryInnerRect) {
                sHost.frame = secondaryInnerRect
            }

            let finalPrimaryInner = primaryInnerRect
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = springTiming
                ctx.allowsImplicitAnimation = true

                if !NSEqualRects(sidebarClipView.frame, sidebarFrame) {
                    sidebarClipView.animator().frame = sidebarFrame
                }
                if !NSEqualRects(topBarClipView.frame, topBarFrame) {
                    topBarClipView.animator().frame = topBarFrame
                }
                if !NSEqualRects(primaryShadowView.frame, primaryClipRect) {
                    primaryShadowView.animator().frame = primaryClipRect
                }
                if !NSEqualRects(primaryClipView.frame, primaryClipRect) {
                    primaryClipView.animator().frame = primaryClipRect
                }
                aiSidebarShadowContainer.animator().frame = aiFrame
                aiSidebarClipView.animator().frame = NSRect(origin: .zero, size: aiFrame.size)

                if split.enabled {
                    secondaryClipView.isHidden = false
                    splitSashView.isHidden = false
                    if !NSEqualRects(secondaryClipView.frame, secondaryClipRect) {
                        secondaryClipView.animator().frame = secondaryClipRect
                    }
                    splitSashView.animator().frame = NSRect(
                        x: CGFloat(targetPlan.splitDividerFrame.x),
                        y: secondaryClipRect.minY,
                        width: 10,
                        height: secondaryClipRect.height
                    )
                } else {
                    secondaryClipView.isHidden = true
                    splitSashView.isHidden = true
                }
            } completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if currentAIToken == self.aiAnimationToken {
                        self.aiSidebarClipView.frame = NSRect(origin: .zero, size: aiFrame.size)
                        self.aiSidebarHostingView?.frame = NSRect(origin: .zero, size: aiFrame.size)
                        if !self.vm.preferences.aiSidebarOpen {
                            self.isFloatingAISidebarAnimatingOut = false
                            self.aiSidebarShadowContainer.isHidden = true
                            self.aiSidebarHostingView?.isHidden = true
                            self.syncHardwareOverlayZOrder()
                        }
                    }
                    guard primaryGeometryChanged else { return }
                    self.primaryInternalHost.frame = finalPrimaryInner
                    let curSplit = self.vm.activeSplitView
                    if let pTab = curSplit.enabled ? self.vm.leftSplitTab : self.vm.activeTab,
                       let pSurface = self.vm.surfacesByTabId[pTab.id] {
                        pSurface.nativeView.frame = finalPrimaryInner
                        pSurface.nativeView.needsLayout = true
                        pSurface.nativeView.layoutSubtreeIfNeeded()
                        pSurface.syncGeometry()
                    }
                    if curSplit.enabled,
                       let sTab = self.vm.rightSplitTab,
                       let sSurface = self.vm.surfacesByTabId[sTab.id] {
                        sSurface.nativeView.needsLayout = true
                        sSurface.nativeView.layoutSubtreeIfNeeded()
                        sSurface.syncGeometry()
                    }
                }
            }
        } else {
            sidebarClipView.frame = sidebarFrame
            topBarClipView.frame = topBarFrame
            primaryShadowView.frame = primaryClipRect
            primaryClipView.frame = primaryClipRect
            primaryInternalHost.frame = primaryInnerRect
            aiSidebarShadowContainer.frame = aiFrame
            aiSidebarClipView.frame = NSRect(origin: .zero, size: aiFrame.size)
            aiSidebarHostingView?.frame = NSRect(origin: .zero, size: aiFrame.size)

            if split.enabled {
                secondaryClipView.isHidden = false
                splitSashView.isHidden = false
                secondaryClipView.frame = secondaryClipRect
                secondaryInternalHost?.frame = secondaryInnerRect
                splitSashView.frame = NSRect(
                    x: CGFloat(targetPlan.splitDividerFrame.x),
                    y: secondaryClipRect.minY,
                    width: 10,
                    height: secondaryClipRect.height
                )
            } else {
                secondaryClipView.isHidden = true
                splitSashView.isHidden = true
            }

            if let pTab = split.enabled ? vm.leftSplitTab : vm.activeTab,
               let pSurface = vm.surfacesByTabId[pTab.id] {
                pSurface.syncGeometry()
            }
            if split.enabled,
               let sTab = vm.rightSplitTab,
               let sSurface = vm.surfacesByTabId[sTab.id] {
                sSurface.syncGeometry()
            }
        }
    }

    private func mountActiveSurfaces(
        split: ArkoSplitViewRecord,
        isDark: Bool,
        primaryInnerRect: NSRect,
        secondaryInnerRect: NSRect
    ) {
        let primaryTab = split.enabled ? vm.leftSplitTab : vm.activeTab
        let secondaryTab = split.enabled ? vm.rightSplitTab : nil

        primaryClipView.updateBackdrop(isDark: isDark, customHex: primaryTab?.themeHex)
        secondaryClipView.updateBackdrop(isDark: isDark, customHex: secondaryTab?.themeHex)

        let subtleBorder = (isDark
            ? NSColor.white.withAlphaComponent(0.09)
            : NSColor.black.withAlphaComponent(0.075)).cgColor
        let accentColor = NSColor.fromCssHex(vm.activeSpace.themeHex)

        if vm.isAgentOperatingPage, let accentColor {
            let rightFocused = split.enabled && split.activePane == "right"
            primaryClipView.layer?.borderWidth = rightFocused ? 0.5 : 2.0
            primaryClipView.layer?.borderColor = rightFocused ? subtleBorder : accentColor.withAlphaComponent(0.78).cgColor
            secondaryClipView.layer?.borderWidth = rightFocused ? 2.0 : 0.5
            secondaryClipView.layer?.borderColor = rightFocused ? accentColor.withAlphaComponent(0.78).cgColor : subtleBorder
        } else if split.enabled, let accentColor {
            let rightFocused = (split.activePane == "right")
            primaryClipView.layer?.borderWidth = rightFocused ? 0.5 : 1.5
            primaryClipView.layer?.borderColor = rightFocused ? subtleBorder : accentColor.withAlphaComponent(0.62).cgColor
            secondaryClipView.layer?.borderWidth = rightFocused ? 1.5 : 0.5
            secondaryClipView.layer?.borderColor = rightFocused ? accentColor.withAlphaComponent(0.62).cgColor : subtleBorder
        } else {
            primaryClipView.layer?.borderWidth = 0.5
            primaryClipView.layer?.borderColor = subtleBorder
            secondaryClipView.layer?.borderWidth = 0.5
            secondaryClipView.layer?.borderColor = subtleBorder
        }

        let primaryIsInternal = primaryTab.map { ArkoBrowserViewModel.isInternalURL($0.url) } ?? true
        let secondaryIsInternal = secondaryTab.map { ArkoBrowserViewModel.isInternalURL($0.url) } ?? true

        primaryInternalHost.isHidden = !primaryIsInternal
        if split.enabled && secondaryIsInternal {
            if secondaryInternalHost == nil {
                let sHost = makeChromelessHostingView(rootView: InternalPaneOverlayView(vm: vm, isSecondaryPane: true))
                secondaryClipView.addSubview(sHost)
                secondaryInternalHost = sHost
            }
            secondaryInternalHost?.isHidden = false
        } else {
            secondaryInternalHost?.isHidden = true
        }

        let visiblePrimaryId = primaryIsInternal ? nil : primaryTab?.id
        let visibleSecondaryId = (split.enabled && !secondaryIsInternal) ? secondaryTab?.id : nil

        // Multi-Window Guard: NEVER detach or hide a WebSurface that is actively displayed in another open `⌘N` window!
        let ownedByOtherWindows = vm.workspace.visibleTabIdsInOtherWindows(excluding: vm.sessionId)

        for (tid, handle) in vm.surfacesByTabId {
            let nv = handle.nativeView
            if tid == visiblePrimaryId && !ownedByOtherWindows.contains(tid) {
                if nv.superview !== primaryClipView {
                    primaryClipView.addSubview(nv, positioned: .below, relativeTo: primaryInternalHost)
                }
                if !NSEqualRects(nv.frame, primaryInnerRect) {
                    nv.frame = primaryInnerRect
                }
                nv.isHidden = false
            } else if tid == visibleSecondaryId && !ownedByOtherWindows.contains(tid) {
                if nv.superview !== secondaryClipView {
                    if let sHost = secondaryInternalHost {
                        secondaryClipView.addSubview(nv, positioned: .below, relativeTo: sHost)
                    } else {
                        secondaryClipView.addSubview(nv)
                    }
                }
                if !NSEqualRects(nv.frame, secondaryInnerRect) {
                    nv.frame = secondaryInnerRect
                }
                nv.isHidden = false
            } else if !ownedByOtherWindows.contains(tid) {
                if nv.superview === primaryClipView || nv.superview === secondaryClipView || nv.superview == nil {
                    nv.isHidden = true
                    if nv.superview !== warmParkingView {
                        warmParkingView.addSubview(nv)
                    }
                }
            }
        }
    }

    private func mountPeekAndExtensionPopupCards(
        winSize: NSSize,
        primaryClipRect: NSRect,
        topBarFrame: NSRect,
        isDark: Bool
    ) {
        // 1. Arc-Style Peek Modal Preview Card
        if vm.peekState != nil, let peekSurface = vm.peekSurfaceHandle {
            peekBackdropView.frame = NSRect(x: 0, y: 0, width: winSize.width, height: winSize.height)
            peekBackdropView.isHidden = false

            let cardW = min(max(560, primaryClipRect.width * 0.86), 1040)
            let cardH = min(max(420, winSize.height * 0.82), 820)
            let cardX = primaryClipRect.minX + (primaryClipRect.width - cardW) * 0.5
            let cardY = max(24, (winSize.height - cardH) * 0.5)

            peekCardShadowContainer.frame = NSRect(x: cardX, y: cardY, width: cardW, height: cardH)
            syncShadowPathIfNeeded(
                on: peekCardShadowContainer,
                size: NSSize(width: cardW, height: cardH),
                cornerRadius: 14,
                cached: &lastPeekShadowSize
            )
            peekCardClipView.frame = NSRect(x: 0, y: 0, width: cardW, height: cardH)
            peekCardClipView.updateBackdrop(isDark: isDark, customHex: nil)
            peekCardClipView.layer?.borderWidth = 1.0
            peekCardClipView.layer?.borderColor = (isDark
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor.black.withAlphaComponent(0.12)).cgColor

            if peekHeaderHost == nil {
                let pHeader = makeChromelessHostingView(rootView: ArcPeekHeaderBarView(vm: vm))
                peekCardClipView.addSubview(pHeader)
                peekHeaderHost = pHeader
            }
            peekHeaderHost?.frame = NSRect(x: 0, y: 0, width: cardW, height: 40)
            let nv = peekSurface.nativeView
            if nv.superview !== peekCardClipView {
                peekCardClipView.addSubview(nv, positioned: .below, relativeTo: peekHeaderHost)
            }
            nv.frame = NSRect(x: 0, y: 40, width: cardW, height: max(100, cardH - 40))
            nv.isHidden = false
            peekCardShadowContainer.isHidden = false
        } else {
            peekBackdropView.isHidden = true
            peekCardShadowContainer.isHidden = true
        }

        // 2. Chrome MV3 Extension Action Popup Card
        if vm.activeExtensionPopup != nil, let extSurface = vm.extensionPopupSurfaceHandle {
            extPopupBackdropView.frame = NSRect(x: 0, y: 0, width: winSize.width, height: winSize.height)
            extPopupBackdropView.isHidden = false

            let popW: CGFloat = 380
            let popH: CGFloat = 490
            let defaultX = max(20, topBarFrame.maxX - popW - 76)
            let defaultY = max(44, topBarFrame.maxY + 6)
            let popX: CGFloat
            let popY: CGFloat
            if let anchor = vm.extensionPopoverAnchorRect, anchor.width > 1 {
                popX = min(max(16, anchor.midX - popW * 0.5), max(16, winSize.width - popW - 16))
                popY = min(max(44, anchor.maxY + 6), max(44, winSize.height - popH - 16))
            } else {
                popX = defaultX
                popY = defaultY
            }

            extPopupShadowContainer.frame = NSRect(x: popX, y: popY, width: popW, height: popH)
            syncShadowPathIfNeeded(
                on: extPopupShadowContainer,
                size: NSSize(width: popW, height: popH),
                cornerRadius: 12,
                cached: &lastExtShadowSize
            )
            extPopupClipView.frame = NSRect(x: 0, y: 0, width: popW, height: popH)
            extPopupClipView.updateBackdrop(isDark: isDark, customHex: nil)
            extPopupClipView.layer?.borderWidth = 1.0
            extPopupClipView.layer?.borderColor = (isDark
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor.black.withAlphaComponent(0.12)).cgColor

            if extPopupHeaderHost == nil {
                let eHeader = makeChromelessHostingView(rootView: ExtensionActionPopupHeaderView(vm: vm))
                extPopupClipView.addSubview(eHeader)
                extPopupHeaderHost = eHeader
            }
            extPopupHeaderHost?.frame = NSRect(x: 0, y: 0, width: popW, height: 34)
            let nv = extSurface.nativeView
            if nv.superview !== extPopupClipView {
                extPopupClipView.addSubview(nv, positioned: .below, relativeTo: extPopupHeaderHost)
            }
            nv.frame = NSRect(x: 0, y: 34, width: popW, height: popH - 34)
            nv.isHidden = false
            extPopupShadowContainer.isHidden = false
        } else {
            extPopupBackdropView.isHidden = true
            extPopupShadowContainer.isHidden = true
        }
    }

    private func elevateHardwareOverlayWindow() {
        guard let mainWin = mainWindow,
              let hudWin = hardwareOverlayWindow,
              mainWin.isVisible
        else { return }
        // Fast path: when no top-layer HUD / Command Bar / Peek / Toast is visible, keep `hudWin`
        // detached & ordered out so Chromium's CALayerHost child window gets unoccluded direct GPU scanout
        // and tab switches incur zero extra WindowServer detach/attach IPC!
        guard !overlayRootView.isHidden else { return }

        let targetFrame = mainWin.convertToScreen(rootView.frame)
        if !NSEqualRects(hudWin.frame, targetFrame) {
            hudWin.setFrame(targetFrame, display: false)
        }
        if hudWin.parent !== mainWin {
            mainWin.addChildWindow(hudWin, ordered: .above)
        }
        if !hudWin.isVisible {
            hudWin.order(.above, relativeTo: mainWin.windowNumber)
        }
        if let topChild = mainWin.childWindows?.last, topChild !== hudWin {
            hudWin.order(.above, relativeTo: topChild.windowNumber)
        }
        if let sheet = mainWin.attachedSheet {
            sheet.order(.above, relativeTo: hudWin.windowNumber)
        }
        for sibling in mainWin.childWindows ?? [] where sibling !== hudWin {
            if NSStringFromClass(type(of: sibling)).contains("Popover") {
                sibling.order(.above, relativeTo: hudWin.windowNumber)
            }
        }
    }

    private func syncHardwareOverlayZOrder() {
        guard let mainWin = mainWindow, let hudWin = hardwareOverlayWindow else { return }
        let hasModalSheet = (mainWin.attachedSheet != nil)
        let interactiveOverlayActive = !hasModalSheet && (
            vm.commandBarOpen ||
            vm.isAISidebarFloating ||
            vm.peekState != nil ||
            vm.activeExtensionPopup != nil ||
            vm.findBarOpen ||
            vm.mruSwitcherOpen ||
            vm.siteBoostPopoverOpen ||
            (vm.extensionsPopoverOpen && vm.preferences.compactTopBar) ||
            vm.siteControlsMenuOpen ||
            vm.inlineWriteHUD != nil ||
            vm.quickSelectionHUD != nil ||
            !vm.pendingAgentApprovals.isEmpty ||
            (vm.preferences.sidebarCollapsed && vm.sidebarHoverPeekOpen)
        )

        let anyOverlayVisible = !hasModalSheet && (
            interactiveOverlayActive ||
            isFloatingAISidebarAnimatingOut ||
            vm.spaceSwitchHUD != nil ||
            vm.toastMessage != nil
        )

        let needsMandatoryOverlayKeyFocus = !hasModalSheet && (
            vm.commandBarOpen ||
            vm.findBarOpen ||
            vm.siteBoostPopoverOpen ||
            (vm.extensionsPopoverOpen && vm.preferences.compactTopBar) ||
            vm.inlineWriteHUD != nil ||
            (vm.peekState != nil && vm.peekSurfaceHandle?.activeBackendKind == .nativeWebKit120Hz) ||
            (vm.activeExtensionPopup != nil && vm.extensionPopupSurfaceHandle?.activeBackendKind == .nativeWebKit120Hz)
        )
        let shouldAcquireFloatingAIFocus = !hasModalSheet && vm.isAISidebarFloating && vm.aiSidebarFocusPending
        if shouldAcquireFloatingAIFocus {
            vm.aiSidebarFocusPending = false
        }

        if overlayRootView.isHidden == anyOverlayVisible {
            overlayRootView.isHidden = !anyOverlayVisible
        }

        if hudWin.ignoresMouseEvents == interactiveOverlayActive {
            hudWin.ignoresMouseEvents = !interactiveOverlayActive
        }

        if mainWin.isVisible {
            if anyOverlayVisible {
                let targetFrame = mainWin.convertToScreen(rootView.frame)
                if !NSEqualRects(hudWin.frame, targetFrame) {
                    hudWin.setFrame(targetFrame, display: false)
                }
                if hudWin.parent !== mainWin {
                    mainWin.addChildWindow(hudWin, ordered: .above)
                } else if let topChild = mainWin.childWindows?.last, topChild !== hudWin {
                    hudWin.order(.above, relativeTo: topChild.windowNumber)
                }
                for sibling in mainWin.childWindows ?? [] where sibling !== hudWin {
                    if NSStringFromClass(type(of: sibling)).contains("Popover") {
                        sibling.order(.above, relativeTo: hudWin.windowNumber)
                    }
                }
            } else if hudWin.parent === mainWin || hudWin.isVisible {
                if hudWin.parent === mainWin {
                    mainWin.removeChildWindow(hudWin)
                }
                if hudWin.isVisible {
                    hudWin.orderOut(nil)
                }
            }
            if vm.peekState != nil {
                vm.peekSurfaceHandle?.syncGeometry()
            }
            if vm.activeExtensionPopup != nil {
                vm.extensionPopupSurfaceHandle?.syncGeometry()
            }
            if (needsMandatoryOverlayKeyFocus || shouldAcquireFloatingAIFocus) && !hudWin.isKeyWindow {
                hudWin.makeKey()
            } else if !needsMandatoryOverlayKeyFocus && !vm.isAISidebarFloating && hudWin.isKeyWindow {
                if let sheet = mainWin.attachedSheet {
                    sheet.makeKey()
                } else if vm.isAISidebarDocked {
                    mainWin.makeKey()
                } else if let surface = vm.activeInteractiveSurface, !surface.nativeView.isHidden {
                    surface.focusResponder(in: surface.nativeView.window ?? mainWin)
                } else {
                    mainWin.makeKey()
                }
            }
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        if swipePhase == .horizontalSpaces || swipePhase == .horizontalProfiles {
            swipeIdleWorkItem?.cancel()
            swipeVelocityPxPerSec = 0.0
            finishHorizontalSwipe(cancelled: false)
            swipePhase = .idle
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow,
              let mainWin = mainWindow,
              let hudWin = hardwareOverlayWindow
        else { return }
        let targetFrame = mainWin.convertToScreen(rootView.frame)
        if !NSEqualRects(hudWin.frame, targetFrame) {
            hudWin.setFrame(targetFrame, display: false)
        }
    }

    func windowDidResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        applyCompositorLayout(animated: false, lockPrimaryWidth: false)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        repositionTrafficLights()
        applyCompositorLayout(animated: false, lockPrimaryWidth: false)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        swipeIdleWorkItem?.cancel()
        stopCarouselSpringTimer()
        dragSessionCleanupTimer?.invalidate()
        dragSessionCleanupTimer = nil
        pendingSurfaceFocusReleaseTimer?.invalidate()
        pendingSurfaceFocusReleaseTimer = nil
        pendingMouseUpSurfaceFocus = nil
        if let scrollMonitorToken {
            NSEvent.removeMonitor(scrollMonitorToken)
            self.scrollMonitorToken = nil
        }
        if let keyMonitorToken {
            NSEvent.removeMonitor(keyMonitorToken)
            self.keyMonitorToken = nil
        }
        if let flagsMonitorToken {
            NSEvent.removeMonitor(flagsMonitorToken)
            self.flagsMonitorToken = nil
        }
        if let mouseDownMonitorToken {
            NSEvent.removeMonitor(mouseDownMonitorToken)
            self.mouseDownMonitorToken = nil
        }
        if let mouseMoveMonitorToken {
            NSEvent.removeMonitor(mouseMoveMonitorToken)
            self.mouseMoveMonitorToken = nil
        }
        if let mouseDragMonitorToken {
            NSEvent.removeMonitor(mouseDragMonitorToken)
            self.mouseDragMonitorToken = nil
        }
        if let mouseUpMonitorToken {
            NSEvent.removeMonitor(mouseUpMonitorToken)
            self.mouseUpMonitorToken = nil
        }
        if let obs = chromeChildAttachObserver {
            NotificationCenter.default.removeObserver(obs)
            chromeChildAttachObserver = nil
        }
        if let hudWin = hardwareOverlayWindow {
            if hudWin.parent != nil {
                mainWindow.removeChildWindow(hudWin)
            }
            hudWin.orderOut(nil)
        }
        // Detach any warm background surfaces parked in this closing window so surviving windows can adopt them cleanly!
        for sub in warmParkingView.subviews {
            sub.removeFromSuperview()
        }
        if let onWindowWillClose {
            onWindowWillClose(self)
        } else {
            vm.shutdown()
            NSApp.terminate(nil)
        }
    }
}
