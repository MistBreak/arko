import AppKit
import SwiftUI
import ArkoBrowserCore

// MARK: - 6. Top-Layer Native Overlays (Command Bar `⌘T`/`⌘L`, Hover-Peek, `⌘J` HUD, Toast, Space HUD)

struct NativeTopOverlaysContainerView: View {
    @Bindable var vm: ArkoBrowserViewModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Left-Edge Hover Peek Sidebar (Pure AppKit/SwiftUI Vibrancy — zero second WebView!)
            if vm.preferences.sidebarCollapsed && vm.sidebarHoverPeekOpen && !vm.commandBarOpen {
                ArcVerticalSidebarView(vm: vm, isFloatingPeek: true)
                    .frame(width: vm.preferences.sidebarWidth)
                    .frame(maxHeight: .infinity)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.28), radius: 22, x: 6, y: 0)
                    .padding(.leading, 6)
                    .padding(.top, 44)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .onHover { inside in
                        if !inside {
                            withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                                vm.sidebarHoverPeekOpen = false
                            }
                        }
                    }
            }

            // `⌘T` (Centered in Viewport) / `⌘L` (In-Place Fused with Dia Top Address Bar) Omnibox
            if vm.commandBarOpen {
                GeometryReader { geo in
                    let placement = computeOmniboxPlacement(in: geo.size)

                    ZStack(alignment: .topLeading) {
                        // Zero dark curtain when editing top URL bar so top bar (`< > ↻`, `Chat`) stays 100% crisp & fused!
                        Color.black.opacity(vm.commandBarCreatesNewTab ? 0.20 : 0.001)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.16, dampingFraction: 0.92)) {
                                    vm.closeCommandBar()
                                }
                            }

                        ArcCommandPaletteCard(
                            vm: vm,
                            cardWidth: placement.width,
                            isAnchoredTopBar: placement.isAnchoredBar
                        )
                        .padding(.leading, placement.x)
                        .padding(.top, placement.y)
                        .transition(
                            .scale(
                                scale: placement.isAnchoredBar ? 0.992 : 0.97,
                                anchor: placement.isAnchoredBar ? .topLeading : .top
                            )
                            .combined(with: .opacity)
                        )
                    }
                }
            }

            // Arc `Ctrl+Tab` MRU Visual Tab Switcher Overlay
            if vm.mruSwitcherOpen {
                ZStack {
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()
                        .onTapGesture { vm.commitMRUTabSelection() }

                    ArkoMRUTabSwitcherOverlay(vm: vm)
                }
            }

            // Arc Site Boost Live Style Customizer Popover
            if vm.siteBoostPopoverOpen {
                ZStack(alignment: .topTrailing) {
                    Color.black.opacity(0.08)
                        .ignoresSafeArea()
                        .onTapGesture { vm.siteBoostPopoverOpen = false }

                    ArkoSiteBoostEditorCard(vm: vm)
                        .padding(.top, 56)
                        .padding(.trailing, 18)
                }
            }

            // Compact-Mode Chrome MV3 Extensions Quick Popover Card (when top toolbar popover anchor is collapsed via `⇧⌘B`)
            if vm.extensionsPopoverOpen && vm.preferences.compactTopBar {
                ZStack(alignment: .topTrailing) {
                    Color.black.opacity(0.08)
                        .ignoresSafeArea()
                        .onTapGesture { vm.extensionsPopoverOpen = false }

                    ExtensionsQuickPopover(vm: vm)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.28), radius: 22, y: 6)
                        .padding(.top, vm.preferences.layoutMode == .horizontal ? 48 : 16)
                        .padding(.trailing, 18)
                }
            }

            // Dia URL Bar Site Controls Menu (`Share >`, `Copy Link`, `Block Ads & Trackers`, `Auto-PiP`, `AI History`, `Site Settings >`, `Connection is secure`)
            if vm.siteControlsMenuOpen {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(0.001)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.15, dampingFraction: 0.92)) {
                                    vm.siteControlsMenuOpen = false
                                }
                            }

                        let pos = computeSiteControlsMenuOrigin(windowSize: geo.size)
                        ArkoSiteControlsMenuOverlayView(
                            vm: vm,
                            menuOrigin: pos,
                            windowSize: geo.size
                        )
                        .transition(.scale(scale: 0.97, anchor: .top).combined(with: .opacity))
                    }
                }
            }

            // `⌘J` Cursor-Anchored Zero-Curtain Inline Write Floating Card (1:1 Port of `main:InlineWriteOverlay.tsx`)
            if let hud = vm.inlineWriteHUD {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        // Transparent click-outside catcher (zero dark curtain blocking webpage!)
                        Color.black.opacity(0.001)
                            .ignoresSafeArea()
                            .onTapGesture { vm.inlineWriteHUD = nil }

                        let pos = computeInlineWriteOrigin(hud: hud, windowSize: geo.size)
                        InlineWriteCardView(vm: vm)
                            .padding(.leading, pos.x)
                            .padding(.top, pos.y)
                            .transition(.scale(scale: 0.96, anchor: .topLeading).combined(with: .opacity))
                    }
                }
            }

            // In-Page Streaming Selection Insight Popover (Anchored directly near selection coordinates!)
            if let selHud = vm.quickSelectionHUD {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(0.001)
                            .ignoresSafeArea()
                            .onTapGesture { vm.dismissQuickSelectionHUD() }

                        let pos = computeSelectionInsightOrigin(hud: selHud, windowSize: geo.size)
                        QuickSelectionInsightCardView(vm: vm)
                            .padding(.leading, pos.x)
                            .padding(.top, pos.y)
                            .transition(.scale(scale: 0.96, anchor: .topLeading).combined(with: .opacity))
                    }
                }
            }

            // External Agent Approval Card (Claude Code / Codex / `arko` CLI / MCP mutations)
            if let pending = vm.pendingAgentApprovals.first {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()

                    ArkoAgentApprovalCardView(vm: vm, pending: pending)
                        .padding(.top, 64)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Space Switch Bottom HUD Pill (Minimalist Dot + Name)
            VStack {
                Spacer()
                if let hud = vm.spaceSwitchHUD {
                    HStack(spacing: 6.5) {
                        Circle()
                            .fill(Color(arkoHex: hud.space.themeHex))
                            .frame(width: 7.5, height: 7.5)

                        Text(hud.space.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .tracking(-0.1)

                        if let profName = hud.profileName,
                           (vm.profiles.count > 1 && profName.lowercased() != hud.space.name.lowercased()) || hud.space.incognito {
                            Text("· \(profName)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6.5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.20), radius: 12, y: 4)
                    .padding(.bottom, 26)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let toast = vm.toastMessage {
                    Text(toast)
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7.5)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                        .padding(.bottom, 22)
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .animation(.spring(response: 0.17, dampingFraction: 0.92), value: vm.commandBarOpen)
        .animation(.spring(response: 0.16, dampingFraction: 0.92), value: vm.siteControlsMenuOpen)
        .animation(.spring(response: 0.22, dampingFraction: 0.88), value: vm.sidebarHoverPeekOpen)
        .animation(.spring(response: 0.22, dampingFraction: 0.88), value: vm.spaceSwitchHUD)
        .animation(.spring(response: 0.20, dampingFraction: 0.90), value: vm.toastMessage)
    }

    private func computeOmniboxPlacement(in windowSize: CGSize) -> (x: CGFloat, y: CGFloat, width: CGFloat, isAnchoredBar: Bool) {
        let isVerticalDocked = vm.preferences.layoutMode == .vertical && !vm.preferences.sidebarCollapsed
        let leftSidebarOffset: CGFloat = isVerticalDocked ? CGFloat(vm.preferences.sidebarWidth) : 0
        let rightAIOffset: CGFloat = vm.isAISidebarDocked ? CGFloat(vm.preferences.aiSidebarWidth) : 0
        let canvasWidth = max(480, windowSize.width - leftSidebarOffset - rightAIOffset)

        if vm.commandBarCreatesNewTab {
            let cardW = min(620, max(460, canvasWidth - 36)).rounded()
            let centerX = leftSidebarOffset + canvasWidth * 0.5
            let x = min(max(12, centerX - cardW * 0.5), max(12, windowSize.width - cardW - 12)).rounded()
            let y = max(78, (windowSize.height * 0.16).rounded())
            return (x, y, cardW, false)
        }

        let hasVisibleURLAnchor = !vm.preferences.compactTopBar
            || vm.preferences.layoutMode == .horizontal
            || !vm.preferences.sidebarCollapsed

        if hasVisibleURLAnchor,
           let anchor = vm.omniboxAnchorRect,
           anchor.width > 24,
           anchor.minY < windowSize.height * 0.35 {
            let desiredX = max(8, anchor.minX - 4)
            let desiredY = max(2, anchor.minY - 3)

            if !vm.preferences.compactTopBar {
                let maxRight = vm.isAISidebarDocked
                    ? max(420, windowSize.width - rightAIOffset - 12)
                    : (windowSize.width - 8)
                let maxAvailW = max(360, maxRight - desiredX)
                let targetW: CGFloat
                if anchor.width >= 432 {
                    targetW = min(maxAvailW, anchor.width + 8)
                } else {
                    targetW = min(maxAvailW, max(min(480, maxAvailW), anchor.width + 8))
                }
                let clampedX = max(8, min(windowSize.width - targetW - 8, desiredX))
                return (clampedX.rounded(), desiredY.rounded(), targetW.rounded(), true)
            } else {
                let maxAvailW = max(380, windowSize.width - desiredX - 12)
                let targetW = min(560, maxAvailW)
                let clampedX = max(8, min(windowSize.width - targetW - 8, desiredX))
                return (clampedX.rounded(), desiredY.rounded(), targetW.rounded(), true)
            }
        }

        // Fallback when top bar & sidebar are both hidden (`⇧⌘B` + `⌘S`) and user presses `⌘L`
        let fallbackW = min(580, max(440, canvasWidth - 32)).rounded()
        let centerX = leftSidebarOffset + canvasWidth * 0.5
        let fallbackX = min(max(12, centerX - fallbackW * 0.5), max(12, windowSize.width - fallbackW - 12)).rounded()
        return (fallbackX, 10, fallbackW, true)
    }

    private func viewportOffsetInWindow(forTabId tabId: String, windowSize: CGSize) -> CGPoint {
        let isHorizontal = vm.preferences.layoutMode == .horizontal
        let leftInset: CGFloat = (!isHorizontal && !vm.preferences.sidebarCollapsed) ? CGFloat(vm.preferences.sidebarWidth) + 6 : 6
        let topHeader: CGFloat = isHorizontal
            ? (vm.preferences.compactTopBar ? 46 : 80)
            : (vm.preferences.compactTopBar ? 6 : 44)
        let splitHeader: CGFloat = vm.activeSplitView.enabled ? 32 : 0
        var x = leftInset
        if vm.activeSplitView.enabled, vm.rightSplitTab?.id == tabId {
            let aiInset: CGFloat = vm.isAISidebarDocked ? CGFloat(vm.preferences.aiSidebarWidth) + 12 : 6
            let availW = max(200, windowSize.width - leftInset - aiInset)
            x += availW * CGFloat(vm.activeSplitView.ratio) + 5
        }
        return CGPoint(x: x, y: topHeader + splitHeader)
    }

    private func computeInlineWriteOrigin(hud: InlineWriteHUDState, windowSize: CGSize) -> CGPoint {
        let cardW: CGFloat = 384
        let estH: CGFloat = hud.generatedPreview.isEmpty ? 88 : 236
        guard let rect = hud.viewportRect else {
            return CGPoint(
                x: max(16, (windowSize.width - cardW) * 0.5),
                y: max(68, (windowSize.height - estH) * 0.34)
            )
        }
        let origin = viewportOffsetInWindow(forTabId: hud.tabId, windowSize: windowSize)
        let rawX = origin.x + rect.minX
        let belowY = origin.y + rect.maxY + 8
        let aboveY = origin.y + rect.minY - estH - 8
        let clampedX = max(14, min(windowSize.width - cardW - 14, rawX))
        let chosenY = (belowY + estH < windowSize.height - 16) ? belowY : max(52, aboveY)
        return CGPoint(x: clampedX, y: chosenY)
    }

    private func computeSelectionInsightOrigin(hud: QuickSelectionInsightHUDState, windowSize: CGSize) -> CGPoint {
        let cardW: CGFloat = 440
        let estH: CGFloat = 260
        let origin = viewportOffsetInWindow(forTabId: hud.tabId, windowSize: windowSize)
        let rawX = origin.x + CGFloat(hud.anchorX) - cardW * 0.5
        let rawY = origin.y + CGFloat(hud.anchorY) + 8
        let clampedX = max(14, min(windowSize.width - cardW - 14, rawX))
        let clampedY = max(52, min(windowSize.height - estH - 16, rawY))
        return CGPoint(x: clampedX, y: clampedY)
    }

    private func computeSiteControlsMenuOrigin(windowSize: CGSize) -> CGPoint {
        let cardW: CGFloat = 288
        let rightAIOffset: CGFloat = vm.isAISidebarDocked ? CGFloat(vm.preferences.aiSidebarWidth) + 8 : 0
        let maxRightX = max(cardW + 12, windowSize.width - rightAIOffset - 8)

        if let anchor = vm.siteControlsAnchorRect, anchor.width > 10 {
            // Align left edge just under the Bookmark icon (`~98pt` left of sliders right edge), clamped neatly to window bounds
            let desiredX = anchor.maxX - 98
            let clampedX = max(10, min(maxRightX - cardW, desiredX)).rounded()
            let desiredY = max(36, (anchor.maxY + 6).rounded())
            return CGPoint(x: clampedX, y: desiredY)
        }
        if let omni = vm.omniboxAnchorRect, omni.width > 40 {
            let desiredX = omni.maxX - 102
            let clampedX = max(10, min(maxRightX - cardW, desiredX)).rounded()
            let desiredY = max(36, (omni.maxY + 5).rounded())
            return CGPoint(x: clampedX, y: desiredY)
        }
        return CGPoint(x: max(10, maxRightX - cardW - 12), y: 42)
    }
}

struct InlineWriteCardView: View {
    @Bindable var vm: ArkoBrowserViewModel
    @FocusState private var focused: Bool
    @State private var activePresetId: String? = nil
    @State private var hoveredPresetId: String? = nil
    @State private var copiedFeedback: Bool = false

    private var accent: Color {
        Color(arkoHex: vm.effectiveSpaceHex)
    }

    private var presets: [(id: String, label: String, prompt: String)] {
        [
            ("continue", vm.isZh ? "续写" : "Continue",
             vm.isZh ? "顺着当前草稿与页面上下文自然续写" : "Continue writing naturally from existing text and page context"),
            ("polish", vm.isZh ? "润色" : "Polish",
             vm.isZh ? "优化语感、清晰度与得体度，保持原意" : "Improve clarity, flow, and tone while preserving intent"),
            ("reply", vm.isZh ? "回复" : "Reply",
             vm.isZh ? "结合页面讨论语境与个人风格起草得体回复" : "Draft a contextual, natural reply grounded in this page"),
            ("translate", vm.isZh ? "翻译" : "Translate",
             vm.isZh ? "自动识别语种并翻译为地道中/英文" : "Auto-detect language and translate EN ↔ ZH naturally"),
            ("shorten", vm.isZh ? "精简" : "Shorten",
             vm.isZh ? "删繁就简，提炼核心表达" : "Make concise without losing key points")
        ]
    }

    var body: some View {
        let hud = vm.inlineWriteHUD
        let hasPreview = !(hud?.generatedPreview.isEmpty ?? true)
        let isStreaming = hud?.isStreaming ?? false
        let instructionText = (hud?.instruction ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let canSend = !instructionText.isEmpty && !isStreaming

        VStack(alignment: .leading, spacing: 0) {
            // Single-layer borderless prompt row
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isStreaming ? accent : .secondary.opacity(0.68))

                TextField(
                    vm.isZh ? "写点什么，或输入修改要求…" : "Write or edit anything…",
                    text: Binding(
                        get: { vm.inlineWriteHUD?.instruction ?? "" },
                        set: {
                            vm.inlineWriteHUD?.instruction = $0
                            if activePresetId != nil { activePresetId = nil }
                        }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit {
                    if hasPreview && !isStreaming {
                        vm.commitInlineWriteToWebPage(mode: "replace-or-insert")
                    } else if canSend {
                        vm.generateInlineWriteDraft()
                    }
                }

                Button {
                    vm.generateInlineWriteDraft()
                } label: {
                    if isStreaming {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 20, height: 20)
                    } else if hasPreview {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(canSend ? Color.white : .secondary.opacity(0.5))
                            .frame(width: 20, height: 20)
                            .background(
                                Circle().fill(canSend ? accent : Color.primary.opacity(0.07))
                            )
                    }
                }
                .buttonStyle(.plain)
                .disabled(!canSend && !hasPreview)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if let preview = hud?.generatedPreview, !preview.isEmpty {
                Divider().opacity(0.45)

                ScrollView(.vertical, showsIndicators: false) {
                    Text(preview)
                        .font(.system(size: 12.5))
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 148)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Divider().opacity(0.35)

                // Minimalist Action Footer
                HStack(spacing: 8) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(preview, forType: .string)
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedFeedback = false }
                    } label: {
                        Text(copiedFeedback ? (vm.isZh ? "已复制" : "Copied") : (vm.isZh ? "复制" : "Copy"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        vm.commitInlineWriteToWebPage(mode: "append")
                    } label: {
                        Text(vm.isZh ? "追加" : "Append")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                    }
                    .buttonStyle(.plain)

                    if !(hud?.currentText.isEmpty ?? true) {
                        Button {
                            vm.commitInlineWriteToWebPage(mode: "replace-all")
                        } label: {
                            Text(vm.isZh ? "替换" : "Replace")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3.5)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        vm.commitInlineWriteToWebPage(mode: "replace-or-insert")
                    } label: {
                        HStack(spacing: 3.5) {
                            Text(vm.isZh ? "插入" : "Insert")
                                .font(.system(size: 11, weight: .semibold))
                            Text("↵")
                                .font(.system(size: 10, weight: .bold))
                                .opacity(0.85)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9.5)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(accent))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7.5)
            } else {
                Divider().opacity(0.35)

                // Featherweight typographic quick actions (zero emojis, zero active border noise at rest)
                HStack(spacing: 3) {
                    ForEach(presets, id: \.id) { p in
                        let isActive = activePresetId == p.id && isStreaming
                        let isHovered = hoveredPresetId == p.id
                        Button {
                            activePresetId = p.id
                            vm.inlineWriteHUD?.instruction = p.prompt
                            vm.generateInlineWriteDraft()
                        } label: {
                            Text(p.label)
                                .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(isActive ? accent : (isHovered ? .primary : .secondary))
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 3.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isActive ? accent.opacity(0.12) : (isHovered ? Color.primary.opacity(0.06) : Color.clear))
                                )
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            hoveredPresetId = inside ? p.id : (hoveredPresetId == p.id ? nil : hoveredPresetId)
                        }
                    }

                    Spacer(minLength: 4)

                    Text("esc")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary.opacity(0.42))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5.5)
            }
        }
        .frame(width: 384)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.22), radius: 18, y: 6)
        .onAppear {
            focused = true
            activePresetId = nil
        }
        .onKeyPress(.escape) {
            vm.inlineWriteHUD = nil
            return .handled
        }
    }
}

struct QuickSelectionInsightCardView: View {
    @Bindable var vm: ArkoBrowserViewModel

    private var accent: Color {
        Color(arkoHex: vm.activeSpace.themeHex)
    }

    private func badgeLabel(for action: String) -> (icon: String, title: String) {
        switch action {
        case "translate":
            return ("globe", vm.isZh ? "原位双语精译" : "Quick Translate")
        case "summarize":
            return ("list.bullet.rectangle", vm.isZh ? "原位要点提炼" : "Quick Summary")
        default:
            return ("sparkles", vm.isZh ? "原位语境解读" : "Quick Explain")
        }
    }

    var body: some View {
        if let hud = vm.quickSelectionHUD {
            let badge = badgeLabel(for: hud.action)
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 7) {
                    HStack(spacing: 4.5) {
                        Image(systemName: badge.icon)
                            .font(.system(size: 11, weight: .semibold))
                        Text(badge.title)
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(accent.opacity(0.13)))

                    Text(ArkoBrowserViewModel.displayDomain(for: hud.tabURL))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer()

                    Button {
                        vm.dismissQuickSelectionHUD()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }

                // Selected passage snippet
                Text(hud.selectionText)
                    .font(.system(size: 11.5).italic())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(accent.opacity(0.5))
                            .frame(width: 2)
                    }

                Divider()

                ScrollView(.vertical, showsIndicators: false) {
                    if hud.resultMarkdown.isEmpty {
                        HStack(spacing: 7) {
                            ProgressView()
                                .controlSize(.small)
                            Text(vm.isZh ? "正在原位解析选中段落…" : "Reading passage in context…")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    } else {
                        ArkoEditorialMarkdownView(
                            markdown: hud.resultMarkdown,
                            isDark: vm.effectiveIsDark,
                            isZh: vm.isZh,
                            accent: accent
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxHeight: 240)

                HStack(spacing: 8) {
                    if !hud.resultMarkdown.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(hud.resultMarkdown, forType: .string)
                            vm.showToast(vm.isZh ? "✓ 已复制速读结果" : "✓ Copied insight")
                        } label: {
                            Label(vm.isZh ? "复制" : "Copy", systemImage: "doc.on.doc")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)

                        Button {
                            let text = hud.resultMarkdown
                            vm.dismissQuickSelectionHUD()
                            vm.insertAssistantTextIntoActivePage(text)
                        } label: {
                            Label(vm.isZh ? "填入网页" : "Insert", systemImage: "arrow.down.doc")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        vm.promoteQuickInsightToSidebar()
                    } label: {
                        HStack(spacing: 4) {
                            Text(vm.isZh ? "继续追问" : "Continue in Chat")
                                .font(.system(size: 11.5, weight: .semibold))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(Capsule().fill(accent))
                    }
                    .buttonStyle(.plain)
                    .disabled(hud.resultMarkdown.isEmpty && hud.isStreaming)
                }
            }
            .padding(16)
            .frame(width: 440)
            .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.85)
            )
            .shadow(color: .black.opacity(0.26), radius: 26, y: 10)
        }
    }
}

// MARK: - 7. Downloads Popover, Reader Sheet & Native Settings Sheet (`⌘,`)

struct DownloadsListPopover: View {
    @Bindable var vm: ArkoBrowserViewModel

    private func formatBytes(_ bytes: Int64) -> String {
        let b = Double(max(0, bytes))
        if b < 1024 { return "\(Int(b)) B" }
        if b < 1024 * 1024 { return String(format: "%.1f KB", b / 1024.0) }
        if b < 1024 * 1024 * 1024 { return String(format: "%.1f MB", b / (1024.0 * 1024.0)) }
        return String(format: "%.2f GB", b / (1024.0 * 1024.0 * 1024.0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(vm.isZh ? "下载管理" : "Downloads", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                if vm.downloads.contains(where: { $0.isFinished || $0.failed }) {
                    Button(vm.isZh ? "清理已完成" : "Clear Done") {
                        vm.clearCompletedDownloads()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }

            if vm.downloads.isEmpty {
                Text(vm.isZh ? "近期暂无下载记录" : "No recent downloads")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(vm.downloads.prefix(12)) { item in
                            let ratio: Double = item.totalBytes > 0
                                ? min(1.0, max(0.0, Double(item.receivedBytes) / Double(item.totalBytes)))
                                : (item.isFinished ? 1.0 : 0.35)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    Image(systemName: item.failed ? "exclamationmark.triangle.fill" : (item.isFinished ? "checkmark.circle.fill" : "arrow.down.circle"))
                                        .foregroundStyle(item.failed ? .red : (item.isFinished ? .green : Color(arkoHex: vm.effectiveSpaceHex)))
                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(item.fileName)
                                            .font(.system(size: 12, weight: .medium))
                                            .lineLimit(1)
                                        Text(
                                            item.failed
                                                ? (vm.isZh ? "下载失败" : "Download failed")
                                                : (item.isFinished
                                                    ? "\(formatBytes(max(item.receivedBytes, item.totalBytes))) · \(vm.isZh ? "已完成" : "Completed")"
                                                    : (item.totalBytes > 0
                                                        ? "\(formatBytes(item.receivedBytes)) / \(formatBytes(item.totalBytes)) (\(Int(ratio * 100))%)"
                                                        : formatBytes(item.receivedBytes)))
                                        )
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if item.isFinished && !item.destinationPath.isEmpty {
                                        Button {
                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.destinationPath)])
                                        } label: {
                                            Image(systemName: "folder")
                                                .font(.system(size: 11.5))
                                                .frame(width: 24, height: 24)
                                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
                                        }
                                        .buttonStyle(.plain)
                                        .help(vm.isZh ? "在访达中显示" : "Show in Finder")
                                    } else if !item.isFinished && !item.failed {
                                        Button {
                                            _ = vm.surfaceBackend.cancelDownload(id: item.id)
                                            if let idx = vm.workspace.downloads.firstIndex(where: { $0.id == item.id }) {
                                                vm.workspace.downloads[idx].isFinished = true
                                                vm.workspace.downloads[idx].failed = true
                                            }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 12))
                                                .foregroundStyle(.secondary)
                                                .frame(width: 24, height: 24)
                                        }
                                        .buttonStyle(.plain)
                                        .help(vm.isZh ? "取消下载" : "Cancel Download")
                                    }
                                }

                                if !item.isFinished && !item.failed {
                                    ProgressView(value: ratio)
                                        .progressViewStyle(.linear)
                                        .tint(Color(arkoHex: vm.effectiveSpaceHex))
                                }
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8.5).fill(Color.primary.opacity(0.04)))
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
        .padding(12)
        .frame(width: 336)
    }
}

struct ExtensionsQuickPopover: View {
    @Bindable var vm: ArkoBrowserViewModel
    @State private var showAddPanel: Bool = false
    @State private var showAllExtensions: Bool = false
    @State private var searchQuery: String = ""
    @State private var quickStoreURL: String = ""
    @State private var isInstalling: Bool = false
    @State private var isSyncingLocal: Bool = false
    @State private var hoveredRowId: String? = nil

    private let defaultPreviewLimit = 5

    private var accent: Color {
        Color(arkoHex: vm.effectiveSpaceHex)
    }

    private var isDark: Bool {
        vm.effectiveIsDark
    }

    private var sortedExtensions: [ArkoExtensionRecord] {
        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return vm.installedExtensions
            .filter { ext in
                guard !trimmedSearch.isEmpty else { return true }
                return ext.name.lowercased().contains(trimmedSearch) ||
                    ext.summary.lowercased().contains(trimmedSearch) ||
                    ext.id.lowercased().contains(trimmedSearch)
            }
            .sorted { lhs, rhs in
                let lScore = (lhs.enabled && lhs.pinnedInToolbar) ? 2 : (lhs.enabled ? 1 : 0)
                let rScore = (rhs.enabled && rhs.pinnedInToolbar) ? 2 : (rhs.enabled ? 1 : 0)
                if lScore != rScore { return lScore > rScore }
                return false
            }
    }

    private var displayedExtensions: [ArkoExtensionRecord] {
        let all = sortedExtensions
        if showAllExtensions || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return all
        }
        return Array(all.prefix(defaultPreviewLimit))
    }

    private var hiddenExtensionsCount: Int {
        max(0, sortedExtensions.count - defaultPreviewLimit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 1. Header: Title + Count Pill + `+ 添加` Button + `去 Chrome 添加 ↗` Button
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(vm.isZh ? "浏览器插件" : "Extensions")
                        .font(.system(size: 13, weight: .semibold))

                    if !vm.installedExtensions.isEmpty {
                        let enabledCount = vm.installedExtensions.filter(\.enabled).count
                        Text("\(enabledCount)/\(vm.installedExtensions.count)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(isDark ? 0.08 : 0.055))
                            )
                    }
                }

                Spacer(minLength: 4)

                // `+ 添加` Inline Add Toggle Button
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        showAddPanel.toggle()
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: showAddPanel ? "xmark" : "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text(vm.isZh ? "添加" : "Add")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(showAddPanel ? accent : .primary.opacity(0.88))
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                showAddPanel
                                    ? accent.opacity(isDark ? 0.20 : 0.12)
                                    : Color.primary.opacity(isDark ? 0.08 : 0.055)
                            )
                    )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                .help(vm.isZh ? "通过链接、本地文件夹或安装包添加扩展" : "Add extension via URL, unpacked folder, or CRX")

                // Prominent `去 Chrome 商店添加 ↗` Button
                Button {
                    vm.extensionsPopoverOpen = false
                    vm.openChromeWebStoreWindow()
                } label: {
                    HStack(spacing: 3.5) {
                        Text(vm.isZh ? "去 Chrome 添加" : "Chrome Store")
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9.5)
                    .frame(height: 24)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color(arkoHex: isDark ? "#0A84FF" : "#007AFF"))
                    )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                .help(vm.isZh ? "跳转到 Chrome 应用商店浏览并添加插件" : "Open Chrome Web Store to browse and add extensions")
            }

            // 2. Smart Current-Page Chrome Web Store Banner
            if let activeStoreId = vm.activeTabChromeWebStoreExtensionId {
                let isAdded = vm.isActiveTabWebStoreExtensionInstalled
                HStack(spacing: 8) {
                    Image(systemName: isAdded ? "checkmark.seal.fill" : "sparkles")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isAdded ? .green : Color(arkoHex: "#0A84FF"))

                    VStack(alignment: .leading, spacing: 1) {
                        Text(
                            isAdded
                                ? (vm.isZh ? "当前页面的 Chrome 商店插件已安装" : "Current Web Store extension is installed")
                                : (vm.isZh ? "检测到当前 Chrome 商店插件页" : "Chrome Web Store extension detected")
                        )
                        .font(.system(size: 11.5, weight: .semibold))
                        Text(activeStoreId)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if !isAdded {
                        Button(isInstalling ? (vm.isZh ? "安装中…" : "Adding…") : (vm.isZh ? "一键添加" : "Install")) {
                            isInstalling = true
                            vm.installExtensionFromWebStoreAsync(input: activeStoreId) { _ in
                                isInstalling = false
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isInstalling)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill((isAdded ? Color.green : Color(arkoHex: "#0A84FF")).opacity(isDark ? 0.13 : 0.08))
                )
            }

            // 3. Expandable Inline `+ 添加` Tray
            if showAddPanel {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        TextField(
                            vm.isZh ? "粘贴 Chrome 商店链接或 32 位扩展 ID…" : "Paste Chrome Web Store URL or 32-char ID…",
                            text: $quickStoreURL
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .onSubmit {
                            submitQuickInstall()
                        }

                        Button(isInstalling ? "…" : (vm.isZh ? "安装" : "Install")) {
                            submitQuickInstall()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isInstalling || quickStoreURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    HStack(spacing: 6) {
                        addMethodChip(
                            icon: "folder.badge.plus",
                            title: vm.isZh ? "加载本地目录…" : "Load Folder…"
                        ) {
                            vm.extensionsPopoverOpen = false
                            vm.installUnpackedExtensionViaPanel()
                        }

                        addMethodChip(
                            icon: "shippingbox",
                            title: vm.isZh ? "导入 .crx / .zip…" : "Import CRX/ZIP…"
                        ) {
                            vm.extensionsPopoverOpen = false
                            vm.installCRXFileViaPanel()
                        }

                        Spacer(minLength: 0)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(isDark ? 0.055 : 0.035))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(isDark ? 0.09 : 0.06), lineWidth: 0.8)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // 4. Installed Extensions List (Default shows 5 + click to show others) OR Rich Empty State
            if vm.installedExtensions.isEmpty {
                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(accent.opacity(isDark ? 0.16 : 0.10))
                            .frame(width: 40, height: 40)
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent)
                    }

                    VStack(spacing: 3) {
                        Text(vm.isZh ? "暂未添加浏览器插件" : "No Browser Extensions Yet")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(
                            vm.isZh
                                ? "可一键从本机 Chrome / Arc 同步已有插件，或直接前往 Chrome 应用商店添加。"
                                : "Sync existing extensions from Chrome or Arc in one click, or browse Chrome Web Store."
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 8) {
                        Button {
                            triggerLocalBrowserExtensionSync()
                        } label: {
                            HStack(spacing: 5) {
                                if isSyncingLocal {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .scaleEffect(0.75)
                                } else {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                Text(vm.isZh ? "一键迁入本机插件" : "Sync Local Extensions")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(isDark ? 0.09 : 0.06))
                            )
                        }
                        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                        .disabled(isSyncingLocal)

                        Button {
                            vm.extensionsPopoverOpen = false
                            vm.openChromeWebStoreWindow()
                        } label: {
                            HStack(spacing: 4) {
                                Text(vm.isZh ? "前往 Chrome 商店" : "Chrome Web Store")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color(arkoHex: isDark ? "#0A84FF" : "#007AFF"))
                            )
                        }
                        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .padding(.horizontal, 10)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.primary.opacity(isDark ? 0.04 : 0.025))
                )
            } else {
                if showAllExtensions && vm.installedExtensions.count >= 7 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField(vm.isZh ? "搜索已安装插件…" : "Filter extensions…", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.06 : 0.04))
                    )
                }

                ScrollView(.vertical, showsIndicators: showAllExtensions) {
                    VStack(spacing: 3) {
                        ForEach(displayedExtensions) { ext in
                            extensionRow(ext)
                        }
                    }
                }
                .frame(maxHeight: showAllExtensions ? 308 : 228)

                // Expand / Collapse Button when total extensions exceed default preview count
                if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    sortedExtensions.count > defaultPreviewLimit {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                            showAllExtensions.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(
                                showAllExtensions
                                    ? (vm.isZh ? "收起其他插件（仅展示常用 \(defaultPreviewLimit) 个）" : "Show Fewer Extensions")
                                    : (vm.isZh ? "显示其余 \(hiddenExtensionsCount) 个插件" : "Show \(hiddenExtensionsCount) More Extensions")
                            )
                            .font(.system(size: 11.5, weight: .medium))
                            Image(systemName: showAllExtensions ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 27)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(isDark ? 0.055 : 0.035))
                        )
                    }
                    .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.98))
                }
            }

            Divider()
                .opacity(0.65)

            // 5. Footer: 1-Click Browser Plugin Sync · Full Migration Wizard · Manage All
            HStack(spacing: 8) {
                Button {
                    triggerLocalBrowserExtensionSync()
                } label: {
                    HStack(spacing: 4) {
                        if isSyncingLocal {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        Text(vm.isZh ? "同步本机插件" : "Sync Local")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(isSyncingLocal)
                .help(vm.isZh ? "从 Chrome / Arc / Edge / Brave 一键同步已安装插件" : "One-click sync extensions from Chrome / Arc / Edge / Brave")

                Text("·")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)

                Button {
                    vm.extensionsPopoverOpen = false
                    vm.onboardingMode = "standalone"
                    vm.onLayoutChangeRequested?(false, false)
                } label: {
                    Text(vm.isZh ? "浏览器迁移…" : "Import Wizard…")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    vm.extensionsPopoverOpen = false
                    vm.settingsSelectedTab = "extensions"
                    vm.settingsOpen = true
                    vm.onLayoutChangeRequested?(false, false)
                } label: {
                    HStack(spacing: 3) {
                        Text(vm.isZh ? "管理全部" : "Manage All")
                            .font(.system(size: 11, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(13)
        .frame(width: 372)
    }

    @ViewBuilder
    private func extensionRow(_ ext: ArkoExtensionRecord) -> some View {
        let isHovered = (hoveredRowId == ext.id)
        let isInlineOnToolbar = vm.visibleToolbarExtensions.contains(where: { $0.id == ext.id })
        let canOpenUI = ext.enabled && (ext.popupRelativePath != nil || ext.optionsRelativePath != nil)

        HStack(spacing: 9) {
            // Icon + Title clickable area
            Button {
                if ext.enabled {
                    vm.openExtensionActionPopup(ext)
                    vm.onLayoutChangeRequested?(false, false)
                } else {
                    vm.toggleExtensionEnabled(ext.id)
                }
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.07 : 0.045))
                            .frame(width: 28, height: 28)

                        if let nsImg = ArkoExtensionIconCache.shared.icon(for: ext) {
                            Image(nsImage: nsImg)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 18, height: 18)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .opacity(ext.enabled ? 1.0 : 0.45)
                        } else {
                            Image(systemName: "puzzlepiece.extension.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(ext.enabled ? accent : .secondary.opacity(0.55))
                        }
                    }

                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(ext.name)
                            .font(.system(size: 12.2, weight: .medium))
                            .foregroundStyle(ext.enabled ? .primary : .secondary)
                            .lineLimit(1)

                        HStack(spacing: 4) {
                            Circle()
                                .fill(ext.enabled ? (isInlineOnToolbar ? accent : Color.green) : Color.secondary.opacity(0.45))
                                .frame(width: 5, height: 5)
                            Text(
                                !ext.enabled
                                    ? (vm.isZh ? "已停用 · v\(ext.version)" : "Disabled · v\(ext.version)")
                                    : (isInlineOnToolbar
                                        ? (vm.isZh ? "顶栏展示中 · v\(ext.version)" : "In Toolbar · v\(ext.version)")
                                        : (ext.pinnedInToolbar
                                            ? (vm.isZh ? "已固定 · v\(ext.version)" : "Pinned · v\(ext.version)")
                                            : (vm.isZh ? "已启用 · v\(ext.version)" : "Active · v\(ext.version)")))
                            )
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Action Buttons Cluster
            HStack(spacing: 4) {
                if canOpenUI && (isHovered || ext.popupRelativePath != nil) {
                    Button {
                        vm.openExtensionActionPopup(ext)
                        vm.onLayoutChangeRequested?(false, false)
                    } label: {
                        Text(vm.isZh ? "打开" : "Open")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.85))
                            .padding(.horizontal, 7.5)
                            .frame(height: 21)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(isDark ? 0.09 : 0.06))
                            )
                    }
                    .buttonStyle(.plain)
                }

                // Pin / Unpin in Toolbar
                Button {
                    vm.toggleExtensionPinned(ext.id)
                } label: {
                    Image(systemName: ext.pinnedInToolbar ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ext.pinnedInToolbar ? accent : .secondary.opacity(isHovered ? 0.9 : 0.55))
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(ext.pinnedInToolbar ? accent.opacity(isDark ? 0.16 : 0.10) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help(
                    ext.pinnedInToolbar
                        ? (vm.isZh ? "从顶栏取消固定" : "Unpin from Toolbar")
                        : (vm.isZh ? "固定到顶栏展示" : "Pin to Toolbar")
                )

                // Quick More Menu (Enable/Disable, Options, Remove)
                Menu {
                    Button {
                        vm.toggleExtensionEnabled(ext.id)
                    } label: {
                        Label(
                            ext.enabled
                                ? (vm.isZh ? "停用此插件" : "Disable Extension")
                                : (vm.isZh ? "启用此插件" : "Enable Extension"),
                            systemImage: ext.enabled ? "pause.circle" : "play.circle"
                        )
                    }

                    Button {
                        vm.toggleExtensionPinned(ext.id)
                    } label: {
                        Label(
                            ext.pinnedInToolbar
                                ? (vm.isZh ? "从顶栏取消固定" : "Unpin from Toolbar")
                                : (vm.isZh ? "固定到顶栏" : "Pin to Toolbar"),
                            systemImage: ext.pinnedInToolbar ? "pin.slash" : "pin"
                        )
                    }

                    if ext.optionsRelativePath != nil {
                        Button {
                            vm.openExtensionOptionsPage(ext)
                        } label: {
                            Label(vm.isZh ? "插件选项设置…" : "Extension Options…", systemImage: "slider.horizontal.3")
                        }
                    }

                    Divider()

                    Button(role: .destructive) {
                        vm.removeExtension(ext.id)
                    } label: {
                        Label(vm.isZh ? "移除插件" : "Remove Extension", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary.opacity(isHovered ? 0.92 : 0.55))
                        .frame(width: 22, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 22)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(isDark ? 0.075 : 0.045) : Color.clear)
        )
        .onHover { inside in
            hoveredRowId = inside ? ext.id : (hoveredRowId == ext.id ? nil : hoveredRowId)
        }
    }

    @ViewBuilder
    private func addMethodChip(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.primary.opacity(0.84))
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(isDark ? 0.08 : 0.055))
            )
        }
        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
    }

    private func submitQuickInstall() {
        let target = quickStoreURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, !isInstalling else { return }
        isInstalling = true
        vm.installExtensionFromWebStoreAsync(input: target) { res in
            isInstalling = false
            if case .success = res {
                quickStoreURL = ""
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    showAddPanel = false
                }
            }
        }
    }

    private func triggerLocalBrowserExtensionSync() {
        guard !isSyncingLocal else { return }
        isSyncingLocal = true
        vm.syncExtensionsFromLocalBrowserAsync { _, _ in
            isSyncingLocal = false
        }
    }
}

// MARK: - 7. Arc `Ctrl+Tab` Visual MRU Tab Switcher & Site Boost Customizer

struct ArkoMRUTabSwitcherOverlay: View {
    @Bindable var vm: ArkoBrowserViewModel

    var body: some View {
        let candidates = vm.mruCandidateTabs
        let accent = Color(arkoHex: vm.effectiveSpaceHex)

        HStack(spacing: 12) {
            ForEach(Array(candidates.enumerated()), id: \.element.id) { idx, tab in
                let selected = idx == vm.mruSelectedIndex
                Button {
                    vm.mruSelectedIndex = idx
                    vm.commitMRUTabSelection()
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            TabLeadingGlyph(tab: tab, size: 15)
                            Text(ArkoBrowserViewModel.displayDomain(for: tab.url))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        Text(tab.title.isEmpty ? tab.url : tab.title)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(width: 148, height: 96)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(selected ? accent.opacity(0.20) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? accent : Color.primary.opacity(0.10), lineWidth: selected ? 1.8 : 0.8)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.32), radius: 26, y: 8)
    }
}

struct ArkoSiteBoostEditorCard: View {
    @Bindable var vm: ArkoBrowserViewModel
    @State private var domain: String = ""
    @State private var title: String = ""
    @State private var hideSelectors: String = ""
    @State private var cssCode: String = ""

    var body: some View {
        let accent = Color(arkoHex: vm.effectiveSpaceHex)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(vm.isZh ? "Arko 网页外观增强 (Site Boost)" : "Arko Site Boost", systemImage: "paintbrush.pointed.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(accent)
                Spacer()
                Button {
                    vm.siteBoostPopoverOpen = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }

            TextField(vm.isZh ? "目标域名（如 x.com / news.ycombinator.com）" : "Domain (e.g. x.com)", text: $domain)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))

            TextField(vm.isZh ? "一键屏蔽选择器 (Zap，逗号分隔，如 .ad-banner, aside)" : "Zap CSS selectors (e.g. .ad-banner, aside)", text: $hideSelectors)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))

            VStack(alignment: .leading, spacing: 4) {
                Text(vm.isZh ? "自定义 CSS 样式覆盖" : "Custom CSS Stylesheet")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextEditor(text: $cssCode)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(height: 92)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }

            HStack {
                Button(vm.isZh ? "阅读护眼预设" : "Calm Preset") {
                    cssCode = "body { line-height: 1.68 !important; letter-spacing: 0.01em !important; }"
                }
                .controlSize(.small)

                Spacer()

                Button(vm.isZh ? "保存并实时生效" : "Apply Boost") {
                    vm.saveSiteBoost(domain: domain, title: title, cssCode: cssCode, hideSelectorsCSV: hideSelectors)
                    vm.siteBoostPopoverOpen = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 356)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 22, y: 6)
        .onAppear {
            let curHost = (vm.activeTab.flatMap { URL(string: $0.url)?.host } ?? "")
                .lowercased()
                .replacingOccurrences(of: "www.", with: "")
            domain = curHost
            if let existing = vm.siteBoosts.first(where: { $0.domain == curHost }) {
                title = existing.title
                hideSelectors = existing.hideSelectorsCSV
                cssCode = existing.cssCode
            }
        }
    }
}

// MARK: - 10. Dia URL Bar Site Controls Menu (`1:1` Dia Page Controls & Privacy Dropdown)

private struct ArkoSiteControlsMenuOverlayView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let menuOrigin: CGPoint
    let windowSize: CGSize

    private enum ActiveSubmenu {
        case share
        case siteSettings
    }

    @State private var activeSubmenu: ActiveSubmenu? = nil

    private let mainCardWidth: CGFloat = 288
    private let submenuWidth: CGFloat = 236

    private var isDark: Bool {
        vm.effectiveIsDark
    }

    private var primaryFg: Color {
        isDark ? Color(white: 0.95) : Color(red: 0.11, green: 0.11, blue: 0.13)
    }

    private var mutedFg: Color {
        isDark ? Color(white: 0.54) : Color(red: 0.58, green: 0.59, blue: 0.62)
    }

    private var dividerColor: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.075)
    }

    private var activeZoomPercent: Int {
        guard let surf = vm.activeInteractiveSurface else { return 100 }
        return Int((surf.pageZoom * 100.0).rounded())
    }

    private var submenuPlacedOnLeft: Bool {
        menuOrigin.x + mainCardWidth + 6 + submenuWidth > windowSize.width - 10
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            mainMenuCard
                .offset(x: menuOrigin.x, y: menuOrigin.y)

            if let activeSubmenu {
                let subX = submenuPlacedOnLeft
                    ? max(8, menuOrigin.x - submenuWidth - 5)
                    : (menuOrigin.x + mainCardWidth + 5)
                let subY: CGFloat = {
                    switch activeSubmenu {
                    case .share:
                        return menuOrigin.y
                    case .siteSettings:
                        return min(max(36, windowSize.height - 310), menuOrigin.y + 158)
                    }
                }()

                Group {
                    switch activeSubmenu {
                    case .share:
                        shareSubmenuCard
                    case .siteSettings:
                        siteSettingsSubmenuCard
                    }
                }
                .offset(x: subX, y: subY)
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: submenuPlacedOnLeft ? .topTrailing : .topLeading)))
            }
        }
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    private var mainMenuCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 1. Share > & Copy Link
            ArkoSiteMenuRow(
                title: vm.isZh ? "分享" : "Share",
                checked: nil,
                showsSubmenuChevron: true,
                isHighlighted: activeSubmenu == .share,
                isDark: isDark,
                primaryFg: primaryFg,
                onHoverChange: { inside in
                    if inside {
                        withAnimation(.easeOut(duration: 0.12)) { activeSubmenu = .share }
                    }
                }
            ) {
                vm.siteControlsMenuOpen = false
                DispatchQueue.main.async {
                    vm.presentNativeSystemShareSheet()
                }
            }

            ArkoSiteMenuRow(
                title: vm.isZh ? "复制链接" : "Copy Link",
                checked: nil,
                isDark: isDark,
                primaryFg: primaryFg,
                onHoverChange: { inside in
                    if inside && activeSubmenu != nil { activeSubmenu = nil }
                }
            ) {
                if let url = vm.activeTab?.url {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url, forType: .string)
                    vm.showToast(vm.isZh ? "🔗 已复制链接" : "🔗 Copied Link")
                }
                vm.siteControlsMenuOpen = false
            }

            menuDivider

            // 2. Block Ads & Trackers / Automatic Picture-In-Picture
            ArkoSiteMenuRow(
                title: vm.isZh ? "拦截广告与追踪器" : "Block Ads & Trackers",
                checked: vm.isAdBlockEnabledForCurrentSite,
                isDark: isDark,
                primaryFg: primaryFg,
                onHoverChange: { inside in
                    if inside && activeSubmenu != nil { activeSubmenu = nil }
                }
            ) {
                vm.toggleAdBlockForCurrentSite()
            }

            ArkoSiteMenuRow(
                title: vm.isZh ? "自动画中画 (Picture-In-Picture)" : "Automatic Picture-In-Picture",
                checked: vm.isAutoPiPEnabledForCurrentSite,
                isDark: isDark,
                primaryFg: primaryFg,
                onHoverChange: { inside in
                    if inside && activeSubmenu != nil { activeSubmenu = nil }
                }
            ) {
                vm.toggleAutoPiPForCurrentSite()
            }

            menuDivider

            // 3. AI History Search Privacy Section
            if vm.isCurrentSiteSensitiveForAIHistory {
                Text(
                    vm.isZh
                        ? "敏感网站默认已从 AI 历史搜索中排除。"
                        : "Sensitive sites are excluded from AI history search."
                )
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(mutedFg)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 26)
                .padding(.trailing, 12)
                .padding(.top, 5)
                .padding(.bottom, 2)

                ArkoSiteMenuRow(
                    title: vm.isZh ? "仍然纳入 AI 历史搜索" : "Include in AI history search anyway",
                    checked: vm.isCurrentSiteIncludedInAIHistory ? true : nil,
                    isDark: isDark,
                    primaryFg: primaryFg,
                    onHoverChange: { inside in
                        if inside && activeSubmenu != nil { activeSubmenu = nil }
                    }
                ) {
                    vm.toggleIncludeCurrentSiteInAIHistory()
                }
            } else {
                if !vm.isCurrentSiteIncludedInAIHistory {
                    Text(
                        vm.isZh
                            ? "此网站已从 AI 历史搜索中排除。"
                            : "This site is excluded from AI history search."
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(mutedFg)
                    .padding(.leading, 26)
                    .padding(.trailing, 12)
                    .padding(.top, 5)
                    .padding(.bottom, 2)
                }

                ArkoSiteMenuRow(
                    title: vm.isZh ? "允许纳入 AI 历史搜索" : "Include in AI history search",
                    checked: vm.isCurrentSiteIncludedInAIHistory,
                    isDark: isDark,
                    primaryFg: primaryFg,
                    onHoverChange: { inside in
                        if inside && activeSubmenu != nil { activeSubmenu = nil }
                    }
                ) {
                    vm.toggleIncludeCurrentSiteInAIHistory()
                }
            }

            menuDivider

            // 4. Site Settings >
            ArkoSiteMenuRow(
                title: vm.isZh ? "网站设置" : "Site Settings",
                checked: nil,
                showsSubmenuChevron: true,
                isHighlighted: activeSubmenu == .siteSettings,
                isDark: isDark,
                primaryFg: primaryFg,
                onHoverChange: { inside in
                    if inside {
                        withAnimation(.easeOut(duration: 0.12)) { activeSubmenu = .siteSettings }
                    }
                }
            ) {
                withAnimation(.easeOut(duration: 0.12)) {
                    activeSubmenu = (activeSubmenu == .siteSettings) ? nil : .siteSettings
                }
            }

            menuDivider

            // 5. Connection Security Footer
            HStack(spacing: 5) {
                if !vm.isCurrentSiteSecureHTTPS && !vm.isCurrentSiteLocalhost {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                }
                Text(connectionStatusLabel)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(
                        (!vm.isCurrentSiteSecureHTTPS && !vm.isCurrentSiteLocalhost)
                            ? Color.orange
                            : mutedFg
                    )
            }
            .padding(.leading, 26)
            .padding(.trailing, 12)
            .padding(.top, 4)
            .padding(.bottom, 5)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
        .frame(width: mainCardWidth)
        .background(menuSurfaceBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.09), lineWidth: 0.85)
        )
        .shadow(color: .black.opacity(isDark ? 0.42 : 0.14), radius: 22, x: 0, y: 10)
        .shadow(color: .black.opacity(isDark ? 0.20 : 0.05), radius: 3.5, x: 0, y: 1.5)
    }

    private var shareSubmenuCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            ArkoSiteMenuRow(
                title: vm.isZh ? "系统分享菜单…" : "System Share…",
                leadingSymbol: "square.and.arrow.up",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                vm.siteControlsMenuOpen = false
                DispatchQueue.main.async {
                    vm.presentNativeSystemShareSheet()
                }
            }

            ArkoSiteMenuRow(
                title: vm.isZh ? "复制 Markdown 链接" : "Copy Markdown Link",
                leadingSymbol: "curlybraces",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                if let tab = vm.activeTab {
                    let cleanTitle = tab.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: tab.url) : tab.title
                    let md = "[\(cleanTitle)](\(tab.url))"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(md, forType: .string)
                    vm.showToast(vm.isZh ? "📋 已复制 Markdown 链接" : "📋 Copied Markdown Link")
                }
                vm.siteControlsMenuOpen = false
            }

            ArkoSiteMenuRow(
                title: vm.isZh ? "在 Little Arko 快查窗打开" : "Open in Little Arko",
                leadingSymbol: "pip.exit",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                if let url = vm.activeTab?.url {
                    _ = vm.dispatch(.openLittleArc(url: url))
                }
                vm.siteControlsMenuOpen = false
            }

            menuDivider

            ArkoSiteMenuRow(
                title: vm.isZh ? "打印 / 导出 PDF…" : "Print / Save as PDF…",
                leadingSymbol: "printer",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                vm.siteControlsMenuOpen = false
                vm.printActivePage()
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
        .frame(width: submenuWidth)
        .background(menuSurfaceBackground)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.09), lineWidth: 0.85)
        )
        .shadow(color: .black.opacity(isDark ? 0.38 : 0.13), radius: 18, x: 0, y: 8)
    }

    private var siteSettingsSubmenuCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Inline Zoom Control Row
            HStack(spacing: 6) {
                Text(vm.isZh ? "页面缩放" : "Page Zoom")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(primaryFg)
                Spacer()
                Button {
                    vm.adjustZoom(delta: -0.1)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 22, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(primaryFg.opacity(0.08)))
                }
                .buttonStyle(.plain)

                Button {
                    vm.resetZoom()
                } label: {
                    Text("\(activeZoomPercent)%")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(primaryFg.opacity(0.86))
                        .frame(minWidth: 42)
                }
                .buttonStyle(.plain)

                Button {
                    vm.adjustZoom(delta: 0.1)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 22, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(primaryFg.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 26)
            .padding(.trailing, 8)
            .frame(height: 28)

            menuDivider

            ArkoSiteMenuRow(
                title: vm.isZh ? "沉浸阅读模式" : "Reader View",
                leadingSymbol: "book",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                vm.siteControlsMenuOpen = false
                vm.toggleReaderView()
            }

            ArkoSiteMenuRow(
                title: vm.isZh ? "光标内联帮写" : "Inline Write",
                leadingSymbol: "pencil.line",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                vm.siteControlsMenuOpen = false
                vm.triggerInlineWriteHUD()
            }

            ArkoSiteMenuRow(
                title: vm.isZh ? "定制网站外观 (Site Boost)…" : "Customize Site Appearance…",
                leadingSymbol: "paintbrush.pointed",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                vm.siteControlsMenuOpen = false
                vm.siteBoostPopoverOpen = true
            }

            ArkoSiteMenuRow(
                title: vm.isZh ? "管理扩展插件…" : "Manage Extensions…",
                leadingSymbol: "puzzlepiece.extension",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                vm.siteControlsMenuOpen = false
                vm.extensionsPopoverOpen = true
            }

            ArkoSiteMenuRow(
                title: vm.isZh ? "开发者检查器 (Inspect)" : "Inspect Element",
                leadingSymbol: "chevron.left.forwardslash.chevron.right",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                vm.siteControlsMenuOpen = false
                vm.activeInteractiveSurface?.openDevTools()
            }

            menuDivider

            ArkoSiteMenuRow(
                title: vm.isZh ? "清除此站点 Cookie 与缓存" : "Clear Cookies & Site Data",
                leadingSymbol: "trash",
                isDestructive: true,
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                vm.siteControlsMenuOpen = false
                vm.clearSiteDataForCurrentDomain()
            }

            ArkoSiteMenuRow(
                title: vm.isZh ? "更多浏览器与隐私设置…" : "All Browser & Privacy Settings…",
                leadingSymbol: "gearshape",
                isDark: isDark,
                primaryFg: primaryFg
            ) {
                vm.siteControlsMenuOpen = false
                vm.settingsSelectedTab = "general"
                vm.settingsOpen = true
                vm.onLayoutChangeRequested?(false, false)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
        .frame(width: submenuWidth)
        .background(menuSurfaceBackground)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.09), lineWidth: 0.85)
        )
        .shadow(color: .black.opacity(isDark ? 0.38 : 0.13), radius: 18, x: 0, y: 8)
    }

    private var connectionStatusLabel: String {
        if vm.isCurrentSiteSecureHTTPS {
            return vm.isZh ? "连接是安全的" : "Connection is secure"
        }
        if vm.isCurrentSiteLocalhost {
            return vm.isZh ? "本地回环安全连接" : "Local connection"
        }
        return vm.isZh ? "连接不安全 (HTTP)" : "Connection is not secure"
    }

    private var menuDivider: some View {
        Rectangle()
            .fill(dividerColor)
            .frame(height: 0.8)
            .padding(.leading, 22)
            .padding(.trailing, 8)
            .padding(.vertical, 4)
    }

    @ViewBuilder
    private var menuSurfaceBackground: some View {
        ZStack {
            Rectangle().fill(.regularMaterial)
            if isDark {
                Color(red: 0.13, green: 0.13, blue: 0.145).opacity(0.84)
            } else {
                Color(red: 0.969, green: 0.973, blue: 0.980).opacity(0.86)
            }
        }
    }
}

private struct ArkoSiteMenuRow: View {
    let title: String
    var checked: Bool? = nil
    var leadingSymbol: String? = nil
    var showsSubmenuChevron: Bool = false
    var isHighlighted: Bool = false
    var isDestructive: Bool = false
    let isDark: Bool
    let primaryFg: Color
    var onHoverChange: ((Bool) -> Void)? = nil
    let action: () -> Void

    @State private var hovered: Bool = false

    var body: some View {
        let activeHighlight = hovered || isHighlighted
        Button(action: action) {
            HStack(spacing: 0) {
                // Fixed 21pt Left Gutter so all labels align on the exact X=26pt column (`1:1` Dia Menu Geometry)
                ZStack {
                    if checked == true {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(primaryFg)
                    } else if let leadingSymbol {
                        Image(systemName: leadingSymbol)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isDestructive ? Color.red.opacity(0.88) : primaryFg.opacity(0.68))
                    }
                }
                .frame(width: 21, alignment: .center)

                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .tracking(-0.06)
                    .foregroundStyle(isDestructive ? Color.red : primaryFg)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if showsSubmenuChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(primaryFg.opacity(0.65))
                        .padding(.trailing, 4)
                }
            }
            .padding(.leading, 5)
            .padding(.trailing, 7)
            .frame(height: 27)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(
                        activeHighlight
                            ? (isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.065))
                            : Color.clear
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovered = inside
            onHoverChange?(inside)
        }
    }
}

