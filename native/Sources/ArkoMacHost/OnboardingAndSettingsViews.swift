import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ArkoBrowserCore

// MARK: - 1. Flagship Split-Rail Onboarding & Browser Migration Wizard

struct ArkoOnboardingWizardView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let mode: String // "onboarding" | "standalone"
    let onClose: () -> Void

    private enum AIModeTab: String {
        case localCLI
        case byokOrOllama
    }

    @State private var step: Int = 0 // 0: Workspace & Style, 1: Browser Import, 2: AI Copilot, 3: Default & Launch
    @State private var navForward: Bool = true
    @State private var detectedBrowsers: [DetectedBrowserCandidate] = []
    @State private var browserAppIcons: [ImportSourceBrowserKind: NSImage] = [:]
    @State private var selectedBrowserId: String? = nil
    @State private var includeCookies: Bool = true
    @State private var includePasswords: Bool = true
    @State private var replaceStarterSpaces: Bool = true
    @State private var importingId: String? = nil
    @State private var importAndAdvanceInFlight: Bool = false
    @State private var importProgress: BrowserImportPreloadProgress? = nil
    @State private var preloadPulseActive: Bool = false
    @State private var importedSummaries: [String: NativeBrowserImportSummary] = [:]
    @State private var hoveredLayout: ArkoLayoutMode? = nil
    @State private var hoveredBrowserId: String? = nil
    @State private var hoveredStepIdx: Int? = nil
    @State private var closeHovered: Bool = false

    // Step 2: AI Copilot State
    @State private var aiTab: AIModeTab = .localCLI
    @State private var localApps: [ArkoLocalAppStatus] = []
    @State private var isInspectingAI: Bool = true
    @State private var apiKeyDraft: String = ""

    // Step 3: Default Browser Telemetry
    @State private var isDefaultBrowser: Bool = false
    @State private var defaultBrowserRequested: Bool = false
    @State private var defaultBrowserFeedback: String? = nil

    private var isStandalone: Bool { mode == "standalone" }
    private var accent: Color { Color(arkoHex: vm.effectiveSpaceHex) }
    private var isDark: Bool { vm.effectiveIsDark }

    private var stageBg: Color {
        isDark ? Color(red: 0.092, green: 0.095, blue: 0.110) : Color(red: 0.986, green: 0.987, blue: 0.992)
    }

    private var railBg: Color {
        isDark ? Color(red: 0.068, green: 0.070, blue: 0.083) : Color(red: 0.950, green: 0.953, blue: 0.966)
    }

    private var elevatedCardBg: Color {
        isDark ? Color.white.opacity(0.044) : Color.white
    }

    private var subtleBorder: Color {
        isDark ? Color.white.opacity(0.085) : Color.black.opacity(0.068)
    }

    private let onboardingCuratedAccents: [ArkoSpaceAccentPreset] = Array(
        ArcSpaceThemeEngine.accentPresets.filter { $0.hex != "#64748B" }.prefix(8)
    )

    var body: some View {
        Group {
            if isStandalone {
                standaloneMigrationBody
                    .frame(width: 660, height: 552)
            } else {
                splitOnboardingBody
                    .frame(width: 840, height: 568)
            }
        }
        .preferredColorScheme(isDark ? .dark : .light)
        .onAppear {
            bootstrapWizardState()
        }
        .onChange(of: vm.preferences) { _, next in
            vm.store.savePreferences(next)
            vm.onLayoutChangeRequested?(true, false)
        }
    }

    // MARK: - Full Split-Rail Onboarding Layout (840 x 568)

    @ViewBuilder
    private var splitOnboardingBody: some View {
        HStack(spacing: 0) {
            onboardingLeftRail
                .frame(width: 248)

            Rectangle()
                .fill(Color.primary.opacity(isDark ? 0.075 : 0.06))
                .frame(width: 1)

            ZStack(alignment: .top) {
                stageBg.ignoresSafeArea()

                RadialGradient(
                    colors: [
                        accent.opacity(isDark ? 0.15 : 0.09),
                        accent.opacity(0.0)
                    ],
                    center: .top,
                    startRadius: 10,
                    endRadius: 340
                )
                .frame(height: 240)
                .allowsHitTesting(false)

                VStack(spacing: 0) {
                    // Right Stage Top Bar
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(accent)
                                .frame(width: 6, height: 6)
                            Text(stepEyebrowLabel(for: step))
                                .font(.system(size: 11, weight: .semibold))
                                .tracking(0.4)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(isDark ? 0.055 : 0.04))
                        )

                        Spacer()

                        Button {
                            let pendingSummary = importedSummaries.values.first(where: \.hasPendingStartupMigrations)
                            finishOnboarding()
                            if let pendingSummary {
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 120_000_000)
                                    vm.promptRelaunchToActivateMigratedSessions(summary: pendingSummary)
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(vm.isZh ? "跳过引导" : "Skip Setup")
                                    .font(.system(size: 11.5, weight: .medium))
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .foregroundStyle(closeHovered ? .primary : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(closeHovered ? 0.10 : 0.045))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(importingId != nil)
                        .opacity(importingId != nil ? 0.38 : 1.0)
                        .onHover { closeHovered = $0 }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 16)
                    .padding(.bottom, 6)

                    // Animated Step Stage
                    ZStack {
                        Group {
                            switch step {
                            case 0:
                                workspaceAndStyleStepContent
                            case 1:
                                browserImportStepContent(compactForSplit: true)
                            case 2:
                                aiCopilotStepContent
                            default:
                                readyAndDefaultBrowserStepContent
                            }
                        }
                        .id(step)
                        .transition(stepTransition)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

                    // Ergonomic Sticky Footer
                    onboardingRightFooter
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var stepTransition: AnyTransition {
        .asymmetric(
            insertion: .move(edge: navForward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: navForward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    private func navigateToStep(_ target: Int) {
        let clamped = max(0, min(3, target))
        guard clamped != step else { return }
        navForward = clamped > step
        if clamped == 3 {
            isDefaultBrowser = vm.isCurrentDefaultBrowser()
        }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
            step = clamped
        }
    }

    // MARK: - Left Brand & Interactive Progress Rail

    @ViewBuilder
    private var onboardingLeftRail: some View {
        ZStack(alignment: .topLeading) {
            railBg.ignoresSafeArea()

            RadialGradient(
                colors: [
                    accent.opacity(isDark ? 0.20 : 0.11),
                    accent.opacity(0.0)
                ],
                center: .topLeading,
                startRadius: 4,
                endRadius: 240
            )
            .frame(height: 240)
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 0) {
                // Brand Identity Header
                HStack(spacing: 11) {
                    ArkoCalmBrandEmblemView(size: 36, isDark: isDark, monochrome: false)
                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 6) {
                            Text("Arko")
                                .font(.system(size: 16, weight: .bold))
                                .tracking(-0.3)
                            Text("v\(vm.updateState.currentVersion)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(accent.opacity(isDark ? 0.20 : 0.12))
                                )
                        }
                        Text(vm.isZh ? "空间与原生 AI 浏览器" : "Spatial & AI-Native Browser")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 26)

                // 4-Step Vertical Interactive Stepper
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<4, id: \.self) { idx in
                        railStepRow(index: idx)
                    }
                }
                .padding(.horizontal, 12)

                Spacer(minLength: 0)

                // Privacy Assurance + Instant Global Language Switcher
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 7) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(accent.opacity(0.9))
                        Text(vm.isZh ? "数据 100% 本地加密存储" : "100% Local & Private Storage")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)

                    HStack {
                        HStack(spacing: 5) {
                            Image(systemName: "globe")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(vm.isZh ? "界面语言" : "Language")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        tactilePillGroup(
                            options: [
                                ("zh-CN", nil, "中文"),
                                ("en", nil, "EN")
                            ],
                            selection: $vm.preferences.language,
                            compact: true
                        )
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.045 : 0.035))
                    )
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 18)
            }
        }
    }

    @ViewBuilder
    private func railStepRow(index idx: Int) -> some View {
        let isCurrent = (step == idx)
        let isCompleted = (idx < step)
        let isHovered = (hoveredStepIdx == idx)

        Button {
            navigateToStep(idx)
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    if isCompleted {
                        Circle()
                            .fill(accent)
                            .frame(width: 24, height: 24)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    } else if isCurrent {
                        Circle()
                            .fill(accent.opacity(isDark ? 0.24 : 0.14))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .strokeBorder(accent, lineWidth: 1.6)
                            )
                        Text("\(idx + 1)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(isDark ? .white : accent)
                    } else {
                        Circle()
                            .fill(Color.primary.opacity(isDark ? 0.06 : 0.045))
                            .frame(width: 24, height: 24)
                        Text("\(idx + 1)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(railStepTitle(for: idx))
                        .font(.system(size: 12.5, weight: isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? Color.primary : (isCompleted ? Color.primary.opacity(0.85) : Color.secondary))
                        .lineLimit(1)

                    Text(railStepLiveSummary(for: idx))
                        .font(.system(size: 10.5))
                        .foregroundStyle(isCurrent ? accent : Color.secondary.opacity(0.85))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        isCurrent
                            ? (isDark ? Color.white.opacity(0.075) : Color.white)
                            : (isHovered ? Color.primary.opacity(0.04) : Color.clear)
                    )
                    .shadow(
                        color: isCurrent ? .black.opacity(isDark ? 0.22 : 0.04) : .clear,
                        radius: 6,
                        y: 2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isCurrent ? (isDark ? accent.opacity(0.38) : accent.opacity(0.24)) : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(importingId != nil)
        .onHover { inside in
            hoveredStepIdx = inside ? idx : (hoveredStepIdx == idx ? nil : hoveredStepIdx)
        }
    }

    // MARK: - Right Stage Sticky Footer

    @ViewBuilder
    private var onboardingRightFooter: some View {
        HStack(spacing: 10) {
            if step > 0 {
                Button {
                    navigateToStep(step - 1)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(vm.isZh ? "上一步" : "Back")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.065 : 0.045))
                    )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                .disabled(importingId != nil)
            }

            Spacer()

            if step == 1 && importedSummaries.isEmpty && !detectedBrowsers.isEmpty, let activeCand = selectedCandidate {
                let isBusy = (importingId != nil)
                Button {
                    navigateToStep(2)
                } label: {
                    Text(vm.isZh ? "暂不导入" : "Skip for Now")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(isDark ? 0.06 : 0.045))
                        )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                .disabled(isBusy)

                Button {
                    triggerImport(for: activeCand, advanceOnComplete: true)
                } label: {
                    HStack(spacing: 6) {
                        if isBusy {
                            ArkoMinimalSpinner(size: 12.5, lineWidth: 1.7, color: .white)
                        } else {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        Text(
                            isBusy
                                ? (vm.isZh ? "正在迁入 \(shortBrowserName(activeCand.kind))…" : "Importing \(shortBrowserName(activeCand.kind))…")
                                : (vm.isZh ? "导入 \(shortBrowserName(activeCand.kind)) 并继续" : "Import \(shortBrowserName(activeCand.kind)) & Continue")
                        )
                        .font(.system(size: 13, weight: .semibold))
                        if !isBusy {
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(accent)
                            .shadow(color: accent.opacity(0.28), radius: 9, y: 3)
                    )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                .disabled(isBusy)
                .keyboardShortcut(.defaultAction)
            } else if step < 3 {
                Button {
                    navigateToStep(step + 1)
                } label: {
                    HStack(spacing: 6) {
                        Text(vm.isZh ? "继续" : "Continue")
                            .font(.system(size: 13, weight: .semibold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 8.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(accent)
                            .shadow(color: accent.opacity(0.28), radius: 9, y: 3)
                    )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                .disabled(importingId != nil)
                .keyboardShortcut(.defaultAction)
            } else {
                let needsRelaunch = importedSummaries.values.contains(where: \.hasPendingStartupMigrations)
                Button {
                    if needsRelaunch {
                        vm.relaunchApplicationToFinalizeMigration()
                    } else {
                        finishOnboarding()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(
                            needsRelaunch
                                ? (vm.isZh ? "重启并开启 Arko 之旅" : "Relaunch & Start Browsing")
                                : (vm.isZh ? "开启 Arko 之旅" : "Start Browsing")
                        )
                        .font(.system(size: 13, weight: .semibold))
                        Image(systemName: needsRelaunch ? "arrow.clockwise" : "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 9)
                    .background(
                        Capsule(style: .continuous)
                            .fill(accent)
                            .shadow(color: accent.opacity(0.34), radius: 10, y: 3)
                    )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 28)
        .frame(height: 62)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(isDark ? 0.065 : 0.05))
                .frame(height: 1)
        }
    }

    // MARK: - Standalone Browser Migration Modal (660 x 516)

    @ViewBuilder
    private var standaloneMigrationBody: some View {
        ZStack(alignment: .top) {
            stageBg.ignoresSafeArea()

            RadialGradient(
                colors: [
                    accent.opacity(isDark ? 0.15 : 0.09),
                    accent.opacity(0.0)
                ],
                center: .top,
                startRadius: 8,
                endRadius: 300
            )
            .frame(height: 210)
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    ArkoCalmBrandMarkView(size: 26, isDark: isDark)
                    Text(vm.isZh ? "浏览器数据迁移向导" : "Browser Data Migration")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.9))
                    Spacer()
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(closeHovered ? .primary : .secondary)
                            .frame(width: 26, height: 26)
                            .background(
                                Circle()
                                    .fill(Color.primary.opacity(closeHovered ? 0.11 : 0.06))
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(importingId != nil)
                    .opacity(importingId != nil ? 0.35 : 1.0)
                    .onHover { closeHovered = $0 }
                }
                .padding(.horizontal, 24)
                .frame(height: 52)

                browserImportStepContent(compactForSplit: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Text(vm.isZh ? "全程本地离线解析，不改动原浏览器任何数据" : "Parsed locally offline — leaves your original browser untouched")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    let needsStandaloneRelaunch = importedSummaries.values.contains(where: \.hasPendingStartupMigrations)
                    if needsStandaloneRelaunch {
                        Button {
                            onClose()
                        } label: {
                            Text(vm.isZh ? "稍后重启" : "Later")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        .disabled(importingId != nil)
                    }
                    Button {
                        if needsStandaloneRelaunch {
                            vm.relaunchApplicationToFinalizeMigration()
                        } else {
                            onClose()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if needsStandaloneRelaunch {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            Text(
                                needsStandaloneRelaunch
                                    ? (vm.isZh ? "重启并完成迁移" : "Relaunch & Finish")
                                    : (vm.isZh ? "完成" : "Done")
                            )
                            .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(Capsule(style: .continuous).fill(accent))
                    }
                    .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                    .disabled(importingId != nil)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 24)
                .frame(height: 58)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.primary.opacity(isDark ? 0.065 : 0.05))
                        .frame(height: 1)
                }
            }
        }
    }

    // MARK: - Step 0: Workspace Layout, Theme, Space Accent & Search

    @ViewBuilder
    private var workspaceAndStyleStepContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(vm.isZh ? "定制顺手的浏览工作区" : "Design Your Workspace")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.35)
                Text(vm.isZh
                    ? "融合 Arc 垂直空间侧栏与 Chrome 经典水平双栏，日常浏览随时可按 ⇧⌘L 一键切换。"
                    : "Choose Arc Spatial Sidebar or Chrome Classic Tabs — flip anytime with ⇧⌘L.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                layoutPreviewCard(
                    mode: .vertical,
                    title: vm.isZh ? "Arc 垂直空间" : "Arc Spatial Sidebar",
                    badge: vm.isZh ? "推荐" : "Popular",
                    subtitle: vm.isZh ? "常驻瓷砖、目录分组与多空间流转" : "Favorites tiles, folders & Spaces"
                )
                layoutPreviewCard(
                    mode: .horizontal,
                    title: vm.isZh ? "Chrome 经典水平" : "Chrome Classic Tabs",
                    badge: nil,
                    subtitle: vm.isZh ? "经典顶部水平标签栏 + 标准地址工具栏" : "Classic top horizontal tabs + address toolbar"
                )
            }

            // Inset Grouped Preferences Card (Appearance + Live Space Color + Search Engine)
            VStack(spacing: 0) {
                // Row 1: Appearance Theme
                HStack(spacing: 10) {
                    preferenceRowLabel(
                        icon: "circle.lefthalf.filled",
                        title: vm.isZh ? "外观模式" : "Appearance"
                    )
                    Spacer()
                    tactilePillGroup(
                        options: [
                            (ArkoThemePreference.system, "sparkles", vm.isZh ? "跟随系统" : "Auto"),
                            (ArkoThemePreference.light, "sun.max.fill", vm.isZh ? "浅色" : "Light"),
                            (ArkoThemePreference.dark, "moon.stars.fill", vm.isZh ? "深色" : "Dark")
                        ],
                        selection: $vm.preferences.theme
                    )
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9.5)

                insetDivider

                // Row 2: Live Space Theme Color Swatches
                HStack(spacing: 10) {
                    preferenceRowLabel(
                        icon: "paintpalette",
                        title: vm.isZh ? "空间主题色" : "Space Accent"
                    )
                    Spacer()
                    Text(currentAccentPresetName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 2)

                    HStack(spacing: 7) {
                        ForEach(onboardingCuratedAccents) { preset in
                            let isSelected = ArcSpaceThemeEngine.normalizeSpaceHex(vm.effectiveSpaceHex) == preset.hex
                            Button {
                                let sp = vm.activeSpace
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                    vm.updateSpace(
                                        id: sp.id,
                                        name: sp.name,
                                        emoji: sp.iconEmoji,
                                        themeHex: preset.hex
                                    )
                                }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(arkoHex: preset.hex))
                                        .frame(width: 18, height: 18)
                                    if isSelected {
                                        Circle()
                                            .strokeBorder(Color.white.opacity(0.95), lineWidth: 1.8)
                                            .frame(width: 18, height: 18)
                                        Circle()
                                            .strokeBorder(Color(arkoHex: preset.hex), lineWidth: 1.3)
                                            .frame(width: 23, height: 23)
                                    }
                                }
                                .frame(width: 24, height: 24)
                                .contentShape(Circle())
                            }
                            .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.90))
                            .help(vm.isZh ? preset.nameZh : preset.nameEn)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8.5)

                insetDivider

                // Row 3: Default Search Engine
                HStack(spacing: 10) {
                    preferenceRowLabel(
                        icon: "magnifyingglass",
                        title: vm.isZh ? "默认搜索" : "Search Engine"
                    )
                    Spacer()
                    tactilePillGroup(
                        options: [
                            ("google", nil, "Google"),
                            ("bing", nil, "Bing"),
                            ("duckduckgo", nil, "DuckDuckGo"),
                            ("perplexity", "sparkles", "Perplexity")
                        ],
                        selection: $vm.preferences.searchEngine
                    )
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9.5)
            }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(elevatedCardBg)
                    .shadow(color: .black.opacity(isDark ? 0.18 : 0.03), radius: 8, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(subtleBorder, lineWidth: 1)
            )

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private func preferenceRowLabel(icon: String, title: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(accent.opacity(0.9))
                .frame(width: 15)
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.88))
        }
    }

    private var insetDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(isDark ? 0.06 : 0.05))
            .frame(height: 1)
            .padding(.horizontal, 14)
    }

    @ViewBuilder
    private func tactilePillGroup<Value: Hashable>(
        options: [(value: Value, icon: String?, label: String)],
        selection: Binding<Value>,
        compact: Bool = false
    ) -> some View {
        HStack(spacing: 2.5) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                let isSelected = selection.wrappedValue == opt.value
                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                        selection.wrappedValue = opt.value
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        if let icon = opt.icon {
                            Image(systemName: icon)
                                .font(.system(size: compact ? 9.5 : 10, weight: isSelected ? .semibold : .regular))
                        }
                        Text(opt.label)
                            .font(.system(size: compact ? 11 : 11.5, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? (isDark ? Color.white : accent) : .secondary)
                    .padding(.horizontal, compact ? 7.5 : 9)
                    .padding(.vertical, compact ? 3.5 : 4.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                isSelected
                                    ? (isDark ? accent.opacity(0.32) : accent.opacity(0.13))
                                    : Color.clear
                            )
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isSelected ? accent.opacity(isDark ? 0.55 : 0.30) : Color.clear,
                                lineWidth: 0.8
                            )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(isDark ? 0.06 : 0.042))
        )
    }

    @ViewBuilder
    private func layoutPreviewCard(
        mode: ArkoLayoutMode,
        title: String,
        badge: String?,
        subtitle: String
    ) -> some View {
        let selected = vm.preferences.layoutMode == mode
        let hovered = hoveredLayout == mode

        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                if mode == .horizontal && vm.preferences.compactTopBar {
                    vm.preferences.compactTopBar = false
                }
                vm.setLayoutMode(mode)
            }
        } label: {
            VStack(alignment: .leading, spacing: 11) {
                miniatureBrowserIllustration(mode: mode, selected: selected)
                    .frame(height: 100)

                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.primary)
                            if let badge {
                                Text(badge)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(accent.opacity(isDark ? 0.20 : 0.12))
                                    )
                            }
                        }
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    ZStack {
                        Circle()
                            .strokeBorder(selected ? accent : Color.primary.opacity(0.18), lineWidth: 1.5)
                            .frame(width: 18, height: 18)
                        if selected {
                            Circle()
                                .fill(accent)
                                .frame(width: 18, height: 18)
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(selected ? (isDark ? accent.opacity(0.12) : Color.white) : elevatedCardBg)
                    .shadow(
                        color: selected ? accent.opacity(isDark ? 0.18 : 0.12) : .black.opacity(isDark ? 0.18 : 0.03),
                        radius: selected ? 11 : 5,
                        y: selected ? 4 : 2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        selected ? accent : (hovered ? Color.primary.opacity(0.18) : subtleBorder),
                        lineWidth: selected ? 1.6 : 1.0
                    )
            )
        }
        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.98))
        .onHover { inside in
            hoveredLayout = inside ? mode : (hoveredLayout == mode ? nil : hoveredLayout)
        }
    }

    @ViewBuilder
    private func miniatureBrowserIllustration(mode: ArkoLayoutMode, selected: Bool) -> some View {
        let shellBg = isDark ? Color(red: 0.13, green: 0.135, blue: 0.155) : Color(red: 0.945, green: 0.948, blue: 0.962)
        let pageBg = isDark ? Color(red: 0.088, green: 0.090, blue: 0.104) : Color.white
        let tintColor = selected ? accent : Color.primary.opacity(0.32)

        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: selected
                            ? [accent.opacity(isDark ? 0.25 : 0.15), shellBg]
                            : [shellBg, shellBg],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if mode == .vertical {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4.5) {
                        HStack(spacing: 3.5) {
                            ForEach(0..<3, id: \.self) { _ in
                                Circle()
                                    .fill(Color.primary.opacity(0.22))
                                    .frame(width: 4.2, height: 4.2)
                            }
                        }
                        .padding(.bottom, 1)

                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.10 : 0.07))
                            .frame(height: 8)

                        HStack(spacing: 3) {
                            ForEach(0..<3, id: \.self) { i in
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(i == 0 && selected ? accent.opacity(0.36) : Color.primary.opacity(isDark ? 0.09 : 0.065))
                                    .frame(height: 11)
                            }
                        }

                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(tintColor.opacity(selected ? 0.34 : 0.16))
                            .frame(height: 8.5)
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                            .frame(width: 46, height: 6.5)

                        Spacer(minLength: 0)

                        HStack(spacing: 4) {
                            Circle().fill(tintColor).frame(width: 4.2, height: 4.2)
                            Circle().fill(Color.primary.opacity(0.18)).frame(width: 4.2, height: 4.2)
                            Circle().fill(Color.primary.opacity(0.18)).frame(width: 4.2, height: 4.2)
                        }
                    }
                    .frame(width: 62)
                    .padding(.leading, 4)
                    .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 5.5) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                            .frame(width: 64, height: 6.5)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(tintColor.opacity(selected ? 0.13 : 0.06))
                            .frame(height: 24)
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Color.primary.opacity(0.055))
                            .frame(height: 5.5)
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                            .frame(width: 82, height: 5.5)
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(pageBg)
                            .shadow(color: .black.opacity(isDark ? 0.25 : 0.05), radius: 3, y: 1)
                    )
                }
                .padding(6)
            } else {
                let toolbarSurface = isDark ? Color(red: 0.175, green: 0.180, blue: 0.205) : Color.white
                let stripSurface = isDark ? Color(red: 0.105, green: 0.108, blue: 0.125) : Color(red: 0.878, green: 0.890, blue: 0.914)
                let omniboxFill = isDark ? Color(red: 0.115, green: 0.118, blue: 0.136) : Color(red: 0.941, green: 0.949, blue: 0.961)

                VStack(spacing: 0) {
                    // Row 1: Chrome Recessed Tab Strip + Bottom-Connected Active Tab
                    HStack(alignment: .bottom, spacing: 4) {
                        HStack(spacing: 3.2) {
                            ForEach(0..<3, id: \.self) { _ in
                                Circle()
                                    .fill(Color.primary.opacity(0.24))
                                    .frame(width: 4.2, height: 4.2)
                            }
                        }
                        .padding(.leading, 8)
                        .padding(.trailing, 3)
                        .padding(.bottom, 5.5)

                        // Active Connected Chrome Tab (merges seamlessly into Row 2 toolbar)
                        HStack(spacing: 3.5) {
                            Circle()
                                .fill(tintColor)
                                .frame(width: 4.2, height: 4.2)
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(Color.primary.opacity(0.45))
                                .frame(width: 28, height: 3)
                            Spacer(minLength: 2)
                            Circle()
                                .fill(Color.primary.opacity(0.20))
                                .frame(width: 3, height: 3)
                        }
                        .padding(.horizontal, 5.5)
                        .frame(width: 60, height: 13.5)
                        .background(
                            UnevenRoundedRectangle(
                                topLeadingRadius: 5,
                                bottomLeadingRadius: 0,
                                bottomTrailingRadius: 0,
                                topTrailingRadius: 5,
                                style: .continuous
                            )
                            .fill(toolbarSurface)
                        )

                        // Inactive Tab
                        HStack(spacing: 3) {
                            Circle()
                                .fill(Color.primary.opacity(0.22))
                                .frame(width: 3.8, height: 3.8)
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(Color.primary.opacity(0.20))
                                .frame(width: 22, height: 2.8)
                        }
                        .padding(.horizontal, 4)
                        .frame(height: 12)
                        .padding(.bottom, 1)

                        Rectangle()
                            .fill(Color.primary.opacity(0.15))
                            .frame(width: 0.8, height: 7.5)
                            .padding(.bottom, 3)

                        // Chrome Circular `+` Button
                        Circle()
                            .fill(Color.primary.opacity(0.10))
                            .frame(width: 8.5, height: 8.5)
                            .overlay {
                                Image(systemName: "plus")
                                    .font(.system(size: 5, weight: .bold))
                                    .foregroundStyle(Color.primary.opacity(0.48))
                            }
                            .padding(.bottom, 2.5)

                        Spacer(minLength: 0)
                    }
                    .padding(.top, 4.5)
                    .background(stripSurface.opacity(selected ? 0.82 : 0.95))

                    // Row 2: Classic Chrome Toolbar (Nav Arrows + Capsule Omnibox + Extensions & Avatar)
                    HStack(spacing: 4.5) {
                        HStack(spacing: 2.5) {
                            ForEach(0..<3, id: \.self) { _ in
                                Circle()
                                    .fill(Color.primary.opacity(0.20))
                                    .frame(width: 3.6, height: 3.6)
                            }
                        }

                        // Full-Width Stadium / Capsule Omnibox
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.primary.opacity(0.16))
                                .frame(width: 5, height: 5)
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(Color.primary.opacity(0.22))
                                .frame(width: 44, height: 2.8)
                            Spacer(minLength: 2)
                            Image(systemName: "star.fill")
                                .font(.system(size: 4.8))
                                .foregroundStyle(tintColor.opacity(selected ? 0.85 : 0.40))
                        }
                        .padding(.horizontal, 5)
                        .frame(height: 10.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(omniboxFill)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(tintColor.opacity(selected ? 0.30 : 0.08), lineWidth: 0.6)
                                )
                        )

                        Circle()
                            .fill(Color.primary.opacity(0.15))
                            .frame(width: 5, height: 5)
                        Circle()
                            .fill(tintColor.opacity(selected ? 0.38 : 0.18))
                            .frame(width: 6.5, height: 6.5)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 16)
                    .background(toolbarSurface)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color.primary.opacity(isDark ? 0.10 : 0.08))
                            .frame(height: 0.7)
                    }

                    // Flush Full-Bleed Web Viewport Below Toolbar
                    VStack(spacing: 5) {
                        Spacer(minLength: 2)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(tintColor.opacity(selected ? 0.16 : 0.08))
                            .frame(width: 18, height: 18)
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(0.065))
                            .frame(width: 108, height: 8.5)
                        Spacer(minLength: 2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(pageBg)
                }
                .clipShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(isDark ? 0.09 : 0.06), lineWidth: 0.8)
        )
    }

    // MARK: - Step 1: Browser Selection & Structured Inspector Card

    private var selectedCandidate: DetectedBrowserCandidate? {
        if let id = selectedBrowserId, let hit = detectedBrowsers.first(where: { $0.id == id }) {
            return hit
        }
        return detectedBrowsers.first
    }

    @ViewBuilder
    private func browserImportStepContent(compactForSplit: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(vm.isZh ? "一键迁入常用浏览器数据" : "Bring Your Browser Along")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.35)
                Text(vm.isZh
                    ? "本地直读书签、历史记录与空间目录结构，支持一键导入多款浏览器。"
                    : "Import Spaces, bookmarks, and history offline — mix & match multiple browsers.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            if detectedBrowsers.isEmpty {
                Spacer(minLength: 0)
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(accent.opacity(isDark ? 0.14 : 0.08))
                            .frame(width: 56, height: 56)
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 23, weight: .medium))
                            .foregroundStyle(accent)
                    }
                    Text(vm.isZh ? "未在本机检测到其他浏览器档案" : "No Other Browser Profiles Found")
                        .font(.system(size: 14, weight: .semibold))
                    Text(vm.isZh ? "已为你初始化全新纯净工作区，可直接继续下一步。" : "A clean workspace is ready — click Continue to proceed.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(elevatedCardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(subtleBorder, lineWidth: 1)
                )
                Spacer(minLength: 0)
            } else {
                // Browser Source Selector Row
                HStack(spacing: 10) {
                    ForEach(detectedBrowsers) { cand in
                        browserIconTile(for: cand)
                    }
                }

                // Structured Inspector OR Live Multi-Stage Preloading Animation Card
                if let activeCand = selectedCandidate {
                    if importingId == activeCand.id, let prog = importProgress {
                        importPreloadingStageCard(for: activeCand, progress: prog)
                            .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    } else {
                        browserInspectorCard(for: activeCand, isStandaloneModal: !compactForSplit)
                            .transition(.opacity.combined(with: .scale(scale: 0.99)))
                    }
                }

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, compactForSplit ? 28 : 24)
        .padding(.top, compactForSplit ? 8 : 12)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private func browserIconTile(for cand: DetectedBrowserCandidate) -> some View {
        let isSelected = (selectedCandidate?.id == cand.id)
        let isHovered = (hoveredBrowserId == cand.id)
        let isImported = (importedSummaries[cand.id] != nil)
        let isImporting = (importingId == cand.id)

        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                selectedBrowserId = cand.id
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 7) {
                    Group {
                        if let nsIcon = browserAppIcons[cand.kind] {
                            Image(nsImage: nsIcon)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 42, height: 42)
                                .shadow(color: .black.opacity(isDark ? 0.34 : 0.12), radius: 5, y: 2)
                        } else {
                            fallbackBrowserEmblem(for: cand.kind)
                                .frame(width: 40, height: 40)
                        }
                    }
                    .scaleEffect(isSelected ? 1.05 : (isHovered ? 1.02 : 1.0))

                    VStack(spacing: 1.5) {
                        Text(shortBrowserName(cand.kind))
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(1)

                        Text(
                            isImported
                                ? (vm.isZh ? "已导入" : "Imported")
                                : (isSelected ? (vm.isZh ? "当前选中" : "Selected") : (vm.isZh ? "可迁入" : "Detected"))
                        )
                        .font(.system(size: 10, weight: isImported ? .semibold : .regular))
                        .foregroundStyle(isImported ? Color.green : (isSelected ? accent : Color.secondary.opacity(0.75)))
                    }
                }
                .frame(maxWidth: 118)
                .frame(height: 94)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(
                            isSelected
                                ? (isDark ? accent.opacity(0.13) : Color.white)
                                : (isHovered ? Color.primary.opacity(isDark ? 0.065 : 0.04) : elevatedCardBg)
                        )
                        .shadow(
                            color: isSelected ? accent.opacity(isDark ? 0.20 : 0.12) : .black.opacity(isDark ? 0.14 : 0.025),
                            radius: isSelected ? 10 : 4,
                            y: isSelected ? 3 : 1
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(
                            isSelected ? accent : (isImported ? Color.green.opacity(0.42) : subtleBorder),
                            lineWidth: isSelected ? 1.7 : 1.0
                        )
                )

                // Badge ONLY when actively importing or genuinely imported (never on mere selection!)
                if isImporting {
                    ArkoMinimalSpinner(size: 12, lineWidth: 1.6, color: accent)
                        .padding(7)
                } else if isImported {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.green)
                        .padding(6)
                }
            }
        }
        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
        .disabled(importingId != nil)
        .onHover { inside in
            hoveredBrowserId = inside ? cand.id : (hoveredBrowserId == cand.id ? nil : hoveredBrowserId)
        }
    }

    @ViewBuilder
    private func browserInspectorCard(for activeCand: DetectedBrowserCandidate, isStandaloneModal: Bool) -> some View {
        let isImporting = (importingId == activeCand.id)
        let completedSummary = importedSummaries[activeCand.id]
        let supportsSessions = (activeCand.kind != .safari)
        let supportsPasswords = ((vm.surfaceBackend.isCefAvailable || vm.surfaceBackend.kind == .embeddedCEF) && activeCand.kind != .safari)

        VStack(alignment: .leading, spacing: 0) {
            // 1. Data Scope Header
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(activeCand.kind.displayName)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(vm.isZh ? "包含以下可导入数据范围：" : "Available data scope for migration:")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(importCapabilityBadges(for: activeCand.kind), id: \.label) { item in
                        HStack(spacing: 4) {
                            Image(systemName: item.icon)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(accent)
                            Text(item.label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.82))
                        }
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(accent.opacity(isDark ? 0.14 : 0.08))
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            // 2. Interactive Switch Options (Visually distinct from static scope chips)
            if activeCand.kind == .arc || supportsSessions || supportsPasswords {
                insetDivider

                VStack(spacing: 8) {
                    if activeCand.kind == .arc {
                        HStack(spacing: 10) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(accent)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(vm.isZh ? "清理默认示例空间，与 Arc 空间结构 1:1 对齐" : "Replace starter Spaces to match Arc 1:1")
                                    .font(.system(size: 12, weight: .medium))
                                Text(vm.isZh ? "自动移除未使用的初始空白空间与冗余档案" : "Removes untouched default Spaces & duplicate Profiles")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $replaceStarterSpaces)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                    }

                    if supportsSessions {
                        HStack(spacing: 10) {
                            Image(systemName: "person.badge.key.fill")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(accent)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(vm.isZh ? "同步网站登录态（Cookies 与本地站点存储）" : "Sync Website Login Sessions (Cookies & Site Storage)")
                                    .font(.system(size: 12, weight: .medium))
                                Text(vm.isZh ? "保留多档案登录状态与 Local Storage / IndexedDB（单次钥匙串授权）" : "Preserves multi-Profile sessions & Local Storage via macOS Keychain")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $includeCookies)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                    }

                    if supportsPasswords {
                        HStack(spacing: 10) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(accent)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(vm.isZh ? "迁入已保存的账号密码（原生自动填充）" : "Import Saved Passwords (Native Autofill)")
                                    .font(.system(size: 12, weight: .medium))
                                Text(vm.isZh ? "按档案隔离写入密码库，网页登录框可直接自动填充" : "Migrates Login Data per Profile for native form autofill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $includePasswords)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            insetDivider

            // 3. Action Bar or Quantified Import Summary Breakdown
            if let res = completedSummary, !isImporting {
                let keychainDeniedWithCredentials = res.keychainStatus == .deniedOrUnavailable
                    && (includeCookies || includePasswords)
                    && (res.sourceEncryptedCookieCount > 0 || res.sourceSavedPasswordCount > 0)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: keychainDeniedWithCredentials ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(keychainDeniedWithCredentials ? .orange : .green)

                        let metrics = importMetricBadges(res)
                        if metrics.isEmpty {
                            Text(vm.isZh ? "已完成扫描（暂无可新增条目）" : "Scan complete (already up to date)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(metrics, id: \.self) { m in
                                        Text(m)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(Color.green)
                                            .padding(.horizontal, 8.5)
                                            .padding(.vertical, 3.5)
                                            .background(
                                                Capsule(style: .continuous)
                                                    .fill(Color.green.opacity(isDark ? 0.16 : 0.10))
                                            )
                                    }
                                }
                            }
                        }

                        Spacer(minLength: 6)

                        Button {
                            triggerImport(for: activeCand, advanceOnComplete: false)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(vm.isZh ? "重新导入" : "Re-import")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(isDark ? 0.07 : 0.045))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(importingId != nil)
                    }

                    if keychainDeniedWithCredentials {
                        HStack(spacing: 8) {
                            Image(systemName: "key.slash.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text(
                                vm.isZh
                                    ? "未获得钥匙串授权：\(res.sourceEncryptedCookieCount) 项加密登录态与 \(res.sourceSavedPasswordCount) 项保存密码待授权后迁入。"
                                    : "Keychain access declined: \(res.sourceEncryptedCookieCount) login cookies & \(res.sourceSavedPasswordCount) saved passwords were skipped."
                            )
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .lineLimit(2)

                            Spacer(minLength: 4)

                            Button {
                                triggerImport(for: activeCand, advanceOnComplete: false, onlySessionsAndPasswords: true)
                            } label: {
                                Text(vm.isZh ? "重新授权同步登录态与密码" : "Authorize & Sync Credentials")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Capsule(style: .continuous).fill(Color.orange))
                            }
                            .buttonStyle(.plain)
                            .disabled(importingId != nil)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.orange.opacity(isDark ? 0.14 : 0.09))
                        )
                    }

                    if res.hasPendingStartupMigrations {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(accent)
                            Text(
                                vm.isZh
                                    ? "运行中档案的密码库、分区登录态与本地站点存储已就绪，点击重启后立即完整生效。"
                                    : "Passwords, partitioned cookies & site storage for active profiles activate on relaunch."
                            )
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            Spacer(minLength: 4)
                            Button {
                                vm.relaunchApplicationToFinalizeMigration()
                            } label: {
                                Text(vm.isZh ? "立即重启生效" : "Relaunch Now")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background((keychainDeniedWithCredentials ? Color.orange : Color.green).opacity(isDark ? 0.055 : 0.032))
            } else {
                HStack(spacing: 10) {
                    Text(
                        isStandaloneModal
                            ? (vm.isZh ? "点击右侧按钮立即迁入当前选中浏览器" : "Import data from the selected browser now")
                            : (vm.isZh ? "可在此单项导入多款浏览器，或直接点击右下角导入并继续" : "Import multiple browsers here, or use Import & Continue below")
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                    Spacer()

                    Button {
                        triggerImport(for: activeCand, advanceOnComplete: false)
                    } label: {
                        HStack(spacing: 6) {
                            if isImporting && !importAndAdvanceInFlight {
                                ArkoMinimalSpinner(
                                    size: 11.5,
                                    lineWidth: 1.6,
                                    color: isStandaloneModal ? .white : accent
                                )
                            } else {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            Text(
                                isImporting
                                    ? (vm.isZh ? "正在导入…" : "Importing…")
                                    : (vm.isZh ? "导入 \(shortBrowserName(activeCand.kind))" : "Import \(shortBrowserName(activeCand.kind))")
                            )
                            .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(isStandaloneModal ? .white : (isDark ? .white : accent))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 6.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isStandaloneModal ? accent : accent.opacity(isDark ? 0.26 : 0.13))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    isStandaloneModal ? Color.clear : accent.opacity(0.38),
                                    lineWidth: 0.9
                                )
                        )
                    }
                    .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                    .disabled(importingId != nil)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(elevatedCardBg)
                .shadow(color: .black.opacity(isDark ? 0.18 : 0.03), radius: 8, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(subtleBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func fallbackBrowserEmblem(for kind: ImportSourceBrowserKind) -> some View {
        let brand = browserBrandColor(for: kind)
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [brand, brand.opacity(0.75)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: brand.opacity(0.32), radius: 5, y: 2)

            Image(systemName: browserSymbol(for: kind))
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    @ViewBuilder
    private func importPreloadingStageCard(
        for cand: DetectedBrowserCandidate,
        progress: BrowserImportPreloadProgress
    ) -> some View {
        let brand = browserBrandColor(for: cand.kind)
        let pct = max(6, min(100, Int((progress.fraction * 100.0).rounded())))

        VStack(alignment: .leading, spacing: 14) {
            // 1. Animated Source Browser -> Arko Conduit Header + Live Percentage
            HStack(spacing: 13) {
                ZStack {
                    Circle()
                        .fill(brand.opacity(isDark ? 0.22 : 0.13))
                        .frame(width: 48, height: 48)
                        .scaleEffect(preloadPulseActive ? 1.12 : 0.94)
                        .opacity(preloadPulseActive ? 0.55 : 0.95)

                    if let nsIcon = browserAppIcons[cand.kind] {
                        Image(nsImage: nsIcon)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 36, height: 36)
                    } else {
                        fallbackBrowserEmblem(for: cand.kind)
                            .frame(width: 34, height: 34)
                    }
                }

                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { dotIdx in
                        Circle()
                            .fill(accent.opacity(preloadPulseActive ? (dotIdx == 2 ? 0.95 : 0.42) : (dotIdx == 0 ? 0.95 : 0.35)))
                            .frame(width: 4.5, height: 4.5)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(accent)
                }

                ArkoCalmBrandEmblemView(size: 36, isDark: isDark, monochrome: false)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(
                        progress.phase == .ready
                            ? (vm.isZh ? "\(shortBrowserName(cand.kind)) 导入与空间预热已完成" : "\(shortBrowserName(cand.kind)) Import & Preload Complete")
                            : (vm.isZh ? "正在导入 \(shortBrowserName(cand.kind)) 并预加载工作区…" : "Importing \(shortBrowserName(cand.kind)) & Preloading…")
                    )
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                    Text(vm.isZh ? progress.detailZh : progress.detailEn)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Text("\(pct)%")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(progress.phase == .ready ? Color.green : accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill((progress.phase == .ready ? Color.green : accent).opacity(isDark ? 0.18 : 0.11))
                    )
            }

            // 2. Smooth Continuous Gradient Progress Bar
            GeometryReader { geo in
                let barW = max(18, geo.size.width * CGFloat(max(0.06, min(1.0, progress.fraction))))
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(isDark ? 0.09 : 0.065))
                        .frame(height: 7)

                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [brand, accent],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: barW, height: 7)
                        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: progress.fraction)
                }
            }
            .frame(height: 7)

            // 3. Three-Stage Preload Checklist (Guarantees Zero Post-Entry Jank)
            VStack(alignment: .leading, spacing: 8) {
                preloadChecklistRow(
                    targetPhase: .structureAndSessions,
                    current: progress,
                    titleZh: "迁入空间结构、多级目录、书签与登录态",
                    titleEn: "Migrate Spaces, nested folders, bookmarks & login cookies",
                    badge: nil
                )
                preloadChecklistRow(
                    targetPhase: .preloadingFavicons,
                    current: progress,
                    titleZh: "提取离线图标库并预加载全空间站点图标与品牌色",
                    titleEn: "Extract offline icons & preload all site favicons and brand tints",
                    badge: progress.iconsTotal > 0 ? "\(progress.iconsCompleted) / \(progress.iconsTotal)" : nil
                )
                preloadChecklistRow(
                    targetPhase: .warmingWorkspace,
                    current: progress,
                    titleZh: "预热空间侧边栏画布与渲染引擎，确保进入后零卡顿",
                    titleEn: "Pre-mount Spatial Sidebar slides & warm browser engine pool",
                    badge: nil
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(isDark ? 0.042 : 0.028))
            )
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(elevatedCardBg)
                .shadow(color: accent.opacity(isDark ? 0.14 : 0.08), radius: 10, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(accent.opacity(isDark ? 0.36 : 0.24), lineWidth: 1.1)
        )
        .onAppear {
            preloadPulseActive = false
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                preloadPulseActive = true
            }
        }
        .onDisappear {
            preloadPulseActive = false
        }
    }

    @ViewBuilder
    private func preloadChecklistRow(
        targetPhase: BrowserImportPreloadProgress.Phase,
        current: BrowserImportPreloadProgress,
        titleZh: String,
        titleEn: String,
        badge: String?
    ) -> some View {
        let isDone = current.phase > targetPhase || current.phase == .ready
        let isActive = current.phase == targetPhase && current.phase != .ready

        HStack(spacing: 9) {
            ZStack {
                if isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.green)
                } else if isActive {
                    ArkoMinimalSpinner(size: 12.5, lineWidth: 1.7, color: accent)
                } else {
                    Circle()
                        .strokeBorder(Color.secondary.opacity(0.32), lineWidth: 1.3)
                        .frame(width: 12.5, height: 12.5)
                }
            }
            .frame(width: 15, height: 15)

            Text(vm.isZh ? titleZh : titleEn)
                .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isDone ? Color.primary.opacity(0.86) : (isActive ? Color.primary : Color.secondary.opacity(0.75)))
                .lineLimit(1)

            Spacer(minLength: 4)

            if let badge, (isActive || isDone) {
                Text(badge)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isDone ? Color.green : accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill((isDone ? Color.green : accent).opacity(isDark ? 0.16 : 0.10))
                    )
            }
        }
    }

    private func triggerImport(
        for cand: DetectedBrowserCandidate,
        advanceOnComplete: Bool,
        onlySessionsAndPasswords: Bool = false
    ) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            importingId = cand.id
            importAndAdvanceInFlight = advanceOnComplete
            importProgress = BrowserImportPreloadProgress(
                phase: .structureAndSessions,
                fraction: 0.08,
                detailZh: onlySessionsAndPasswords
                    ? "正在请求钥匙串授权并同步登录态与密码…"
                    : "正在准备导入并锁定预热管线…",
                detailEn: onlySessionsAndPasswords
                    ? "Authorizing Keychain & syncing sessions and passwords…"
                    : "Preparing import & workspace preload pipeline…"
            )
        }
        vm.importBrowserDataAsync(
            cand,
            includeCookies: includeCookies || onlySessionsAndPasswords,
            includePasswords: includePasswords || onlySessionsAndPasswords,
            replaceStarterSpaces: replaceStarterSpaces,
            onlySessionsAndPasswords: onlySessionsAndPasswords,
            onProgress: { prog in
                withAnimation(.easeOut(duration: 0.18)) {
                    self.importProgress = prog
                }
            }
        ) { res in
            var mergedSummary = res
            if onlySessionsAndPasswords, let prev = importedSummaries[cand.id] {
                mergedSummary.importedProfiles = prev.importedProfiles
                mergedSummary.importedSpaces = prev.importedSpaces
                mergedSummary.importedFolders = prev.importedFolders
                mergedSummary.importedPinnedTabs = prev.importedPinnedTabs
                mergedSummary.importedBookmarks = prev.importedBookmarks
                mergedSummary.importedHistoryItems = prev.importedHistoryItems
                mergedSummary.importedExtensions = prev.importedExtensions
                mergedSummary.hasPendingStartupMigrations = prev.hasPendingStartupMigrations || res.hasPendingStartupMigrations
            }

            let keychainBlockedCredentials = mergedSummary.keychainStatus == .deniedOrUnavailable
                && (includeCookies || includePasswords || onlySessionsAndPasswords)
                && (mergedSummary.sourceEncryptedCookieCount > 0 || mergedSummary.sourceSavedPasswordCount > 0)

            withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                importingId = nil
                importAndAdvanceInFlight = false
                importProgress = nil
                importedSummaries[cand.id] = mergedSummary
            }

            if keychainBlockedCredentials {
                // Keep user on Step 1 so they clearly see the Keychain warning and one-click retry CTA!
                return
            }

            if advanceOnComplete {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    if self.step == 1 {
                        self.navigateToStep(2)
                    }
                }
            } else if isStandalone && mergedSummary.hasPendingStartupMigrations {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    self.vm.promptRelaunchToActivateMigratedSessions(summary: mergedSummary)
                }
            }
        }
    }

    // MARK: - Step 2: Native AI Copilot Setup (Zero-Key CLI + BYOK / Ollama Fallback)

    @ViewBuilder
    private var aiCopilotStepContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(vm.isZh ? "连接你的原生 AI 浏览副驾" : "Connect Your AI Copilot")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.35)
                Text(vm.isZh
                    ? "优先直连本机已登录的 CLI 订阅（免填 Key），亦支持本地 Ollama 与自有 API Key。"
                    : "Reuse signed-in Claude, Codex, or Grok CLIs with zero keys — or configure Ollama / BYOK.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            // Segmented Mode Bar + Refresh CLI Action
            HStack(spacing: 10) {
                tactilePillGroup(
                    options: [
                        (AIModeTab.localCLI, "terminal", vm.isZh ? "本机订阅直连 (免 Key)" : "Local CLI Subscriptions"),
                        (AIModeTab.byokOrOllama, "key", vm.isZh ? "本地 Ollama / 自有 API Key" : "Ollama / Custom API Key")
                    ],
                    selection: $aiTab
                )

                Spacer()

                if aiTab == .localCLI {
                    Button {
                        refreshLocalAICLIs()
                    } label: {
                        HStack(spacing: 4.5) {
                            if isInspectingAI {
                                ArkoMinimalSpinner(size: 10.5, lineWidth: 1.5, color: .secondary)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text(vm.isZh ? "重新检测" : "Refresh")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(isDark ? 0.06 : 0.042))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isInspectingAI)
                }
            }

            if aiTab == .localCLI {
                localCLISubscriptionsList
            } else {
                byokAndOllamaConfigurationCard
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var localCLISubscriptionsList: some View {
        if localApps.isEmpty && isInspectingAI {
            HStack(spacing: 10) {
                ArkoMinimalSpinner(size: 15, lineWidth: 1.8, color: accent)
                Text(vm.isZh ? "正在扫描本机已安装的 AI 命令行工具…" : "Scanning local AI subscription CLIs…")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 42)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(elevatedCardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(subtleBorder, lineWidth: 1)
            )
        } else {
            VStack(spacing: 8) {
                ForEach(localApps, id: \.id) { app in
                    localCLIProviderRow(app)
                }
            }

            let anyAuthenticated = localApps.contains(where: { $0.isInstalled && $0.isAuthenticated })
            if !anyAuthenticated {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                        aiTab = .byokOrOllama
                        if vm.preferences.aiProvider.isLocalSubscriptionApp {
                            selectAIProvider(.ollama)
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "lightbulb.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(accent)
                        Text(vm.isZh
                            ? "暂未安装上述 CLI？点击此处切换至本地 Ollama 或填写自有 API Key"
                            : "No local CLI installed yet? Switch to local Ollama or enter an API key")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(accent.opacity(isDark ? 0.09 : 0.055))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func localCLIProviderRow(_ app: ArkoLocalAppStatus) -> some View {
        let isActive = (vm.preferences.aiProvider == app.provider)
        let statusColor: Color = app.isInstalled
            ? (app.isAuthenticated ? .green : .orange)
            : .secondary.opacity(0.45)
        let statusLabel: String = app.isInstalled
            ? (app.isAuthenticated
                ? (vm.isZh ? "已就绪" : "Ready")
                : (vm.isZh ? "待登录" : "Sign-In Needed"))
            : (vm.isZh ? "未安装" : "Not Installed")

        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isActive ? accent.opacity(isDark ? 0.22 : 0.12) : Color.primary.opacity(isDark ? 0.06 : 0.04))
                    .frame(width: 36, height: 36)
                Image(systemName: providerSymbol(for: app.provider))
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(isActive ? accent : (app.isInstalled ? .primary : .secondary))
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 7) {
                    Text(shortProviderName(app.provider))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(app.isInstalled ? .primary : .secondary)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 5.5, height: 5.5)
                        Text(statusLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(app.isInstalled ? statusColor : .secondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(statusColor.opacity(app.isInstalled ? 0.13 : 0.08))
                    )
                }

                Text(app.accountDetail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if app.isInstalled && !app.isAuthenticated {
                Button {
                    vm.launchTerminalLogin(for: app.provider)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "terminal")
                            .font(.system(size: 10, weight: .semibold))
                        Text(vm.isZh ? "终端登录" : "Sign In")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.orange.opacity(isDark ? 0.16 : 0.10))
                    )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
            }

            if isActive {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(vm.isZh ? "当前启用" : "Active")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(isDark ? .white : accent)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(accent.opacity(isDark ? 0.28 : 0.14))
                )
            } else if app.isInstalled {
                Button {
                    selectAIProvider(app.provider)
                } label: {
                    Text(vm.isZh ? "设为默认" : "Use")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(isDark ? 0.09 : 0.06))
                        )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10.5)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(isActive ? (isDark ? accent.opacity(0.09) : Color.white) : elevatedCardBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(isActive ? accent.opacity(0.55) : subtleBorder, lineWidth: isActive ? 1.4 : 1.0)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if app.isInstalled && !isActive {
                selectAIProvider(app.provider)
            }
        }
    }

    @ViewBuilder
    private var byokAndOllamaConfigurationCard: some View {
        let providers: [ArkoAIProviderKind] = [.ollama, .openaiCompatible, .anthropic, .gemini]
        let activeByok = providers.contains(vm.preferences.aiProvider) ? vm.preferences.aiProvider : .ollama

        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                ForEach(providers, id: \.self) { prov in
                    let selected = (vm.preferences.aiProvider == prov)
                    Button {
                        selectAIProvider(prov)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: providerSymbol(for: prov))
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(shortProviderName(prov))
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        }
                        .foregroundStyle(selected ? (isDark ? .white : accent) : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7.5)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(selected ? accent.opacity(isDark ? 0.26 : 0.12) : elevatedCardBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(selected ? accent.opacity(0.55) : subtleBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.97))
                }
            }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(vm.isZh ? "模型 ID" : "Model ID")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 78, alignment: .leading)
                    TextField(activeByok.defaultModelId, text: $vm.preferences.aiModel)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if activeByok == .ollama || activeByok == .openaiCompatible {
                    insetDivider
                    HStack(spacing: 12) {
                        Text("Base URL")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 78, alignment: .leading)
                        TextField(
                            activeByok == .ollama ? "http://127.0.0.1:11434" : "https://api.openai.com/v1",
                            text: $vm.preferences.aiBaseURL
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                if activeByok.requiresAPIKey {
                    insetDivider
                    HStack(spacing: 12) {
                        Text("API Key")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 78, alignment: .leading)
                        SecureField(
                            vm.isZh ? "粘贴密钥（安全存入 macOS 钥匙串）" : "Paste key (encrypted in macOS Keychain)",
                            text: $apiKeyDraft
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .onChange(of: apiKeyDraft) { _, next in
                            vm.store.setAPIKey(next, for: activeByok)
                        }
                        if !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(elevatedCardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(subtleBorder, lineWidth: 1)
            )

            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(
                    activeByok == .ollama
                        ? (vm.isZh ? "本地直连 Ollama 推理服务，无需任何云端账号或密钥。" : "Connects directly to your local Ollama daemon — zero cloud keys required.")
                        : (vm.isZh ? "密钥仅保存在本机 macOS 系统钥匙串中，随时可在「设置 → AI 模型」中修改。" : "Keys are stored exclusively in macOS Keychain and editable anytime in Settings.")
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
        .onAppear {
            if !providers.contains(vm.preferences.aiProvider) {
                selectAIProvider(.ollama)
            } else {
                apiKeyDraft = vm.store.apiKey(for: vm.preferences.aiProvider)
            }
        }
    }

    private func selectAIProvider(_ provider: ArkoAIProviderKind) {
        withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
            vm.preferences.aiProvider = provider
            vm.preferences.aiModel = provider.defaultModelId
            if provider == .ollama && vm.preferences.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                vm.preferences.aiBaseURL = "http://127.0.0.1:11434"
            }
            apiKeyDraft = vm.store.apiKey(for: provider)
            vm.store.savePreferences(vm.preferences)
        }
    }

    // MARK: - Step 3: Default Browser, Little Arc & Signature Shortcuts Payoff

    @ViewBuilder
    private var readyAndDefaultBrowserStepContent: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 4) {
                Text(vm.isZh ? "一切就绪，开启轻盈浏览之旅" : "All Set for Effortless Browsing")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.35)
                Text(vm.isZh
                    ? "设为默认浏览器并掌握三个核心快捷操作，让信息检索与 AI 协作行云流水。"
                    : "Set Arko as your default browser and explore three signature shortcuts.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            // 1. Default Browser + Little Arc Hero Card
            VStack(spacing: 0) {
                HStack(spacing: 13) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(
                                (isDefaultBrowser || defaultBrowserRequested)
                                    ? Color.green.opacity(isDark ? 0.18 : 0.11)
                                    : accent.opacity(isDark ? 0.20 : 0.11)
                            )
                            .frame(width: 40, height: 40)
                        Image(systemName: (isDefaultBrowser || defaultBrowserRequested) ? "checkmark.seal.fill" : "compass.drawing")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle((isDefaultBrowser || defaultBrowserRequested) ? .green : accent)
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(vm.isZh ? "将 Arko 设为系统默认浏览器" : "Make Arko Your Default Browser")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(
                            defaultBrowserFeedback
                                ?? (isDefaultBrowser
                                    ? (vm.isZh ? "Arko 当前已是你的 macOS 默认浏览器" : "Arko is currently your default macOS browser")
                                    : (vm.isZh ? "从飞书、Slack、文档中点击链接时自动在 Arko 中丝滑打开" : "Open links from Slack, Mail, and docs seamlessly in Arko"))
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle((isDefaultBrowser || defaultBrowserRequested) ? Color.green : .secondary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if isDefaultBrowser {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                            Text(vm.isZh ? "已设为默认" : "Default Active")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.green)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.green.opacity(isDark ? 0.16 : 0.10))
                        )
                    } else {
                        Button {
                            vm.promptSetDefaultBrowser { ok, msg in
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                                    defaultBrowserRequested = ok
                                    defaultBrowserFeedback = msg
                                    isDefaultBrowser = vm.isCurrentDefaultBrowser()
                                }
                            }
                        } label: {
                            Text(defaultBrowserRequested
                                ? (vm.isZh ? "已请求系统确认" : "Prompt Sent")
                                : (vm.isZh ? "设为默认浏览器" : "Set as Default"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(defaultBrowserRequested ? accent : .white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(defaultBrowserRequested ? accent.opacity(0.15) : accent)
                                )
                        }
                        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 12)

                insetDivider

                HStack(spacing: 10) {
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(accent)
                        .frame(width: 16)
                    Text(vm.isZh ? "外部应用点击链接时优先唤起轻量 Little Arko 快查悬浮窗" : "Open external app links in lightweight Little Arko quick windows")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.86))
                    Spacer()
                    Toggle("", isOn: $vm.preferences.openExternalLinksInLittleArc)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 9.5)
            }
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(elevatedCardBg)
                    .shadow(color: .black.opacity(isDark ? 0.18 : 0.03), radius: 8, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(subtleBorder, lineWidth: 1)
            )

            // 2. Three Signature Superpowers Bento Grid
            HStack(spacing: 10) {
                shortcutFeatureCard(
                    keys: ["⌘", "T"],
                    icon: "command",
                    title: vm.isZh ? "悬浮智能命令栏" : "Smart Command Bar",
                    detail: vm.isZh ? "极速搜网页、秒切标签页，或直接输入问题召唤 AI" : "Navigate, switch tabs, or ask AI from one bar"
                )
                shortcutFeatureCard(
                    keys: ["⌘", "E"],
                    icon: "sparkles",
                    title: vm.isZh ? "Arko AI 伴读副驾" : "Arko AI Copilot",
                    detail: vm.isZh ? "跨多标签对比总结、/skills 快捷技能与划词润色" : "Multi-tab synthesis, /skills & inline writing"
                )
                shortcutFeatureCard(
                    keys: ["⇧", "⌘", "L"],
                    icon: "sidebar.left",
                    title: vm.isZh ? "双形态无缝切换" : "Dual Chrome Switch",
                    detail: vm.isZh ? "在 Arc 垂直空间侧栏与 Chrome 经典水平顶栏间一键流转" : "Flip between Spatial Sidebar & Chrome Classic Tabs"
                )
            }

            // 3. Personalized Setup Summary Strip
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                Text(setupCompletionSummaryLine)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(vm.isZh ? "随时按 ⌘, 可调整全部偏好" : "Customize anytime via ⌘,")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(isDark ? 0.045 : 0.032))
            )

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private func shortcutFeatureCard(keys: [String], icon: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(accent.opacity(isDark ? 0.18 : 0.10))
                    )
                Spacer()
                HStack(spacing: 3) {
                    ForEach(keys, id: \.self) { k in
                        Text(k)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary.opacity(0.85))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2.5)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.primary.opacity(isDark ? 0.10 : 0.06))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7)
                            )
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(elevatedCardBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(subtleBorder, lineWidth: 1)
        )
    }

    // MARK: - Bootstrap, Summaries & Metadata Helpers

    private func bootstrapWizardState() {
        includeCookies = true
        includePasswords = true
        let found = ArkoNativeImporter.detectInstalledBrowsers()
        detectedBrowsers = found
        if selectedBrowserId == nil {
            selectedBrowserId = found.first?.id
        }
        var icons: [ImportSourceBrowserKind: NSImage] = [:]
        for cand in found {
            if let icon = Self.resolveNativeBrowserAppIcon(for: cand.kind) {
                icons[cand.kind] = icon
            }
        }
        browserAppIcons = icons
        isDefaultBrowser = vm.isCurrentDefaultBrowser()
        apiKeyDraft = vm.store.apiKey(for: vm.preferences.aiProvider)
        if !vm.preferences.aiProvider.isLocalSubscriptionApp {
            aiTab = .byokOrOllama
        }
        if isStandalone {
            step = 1
        }
        refreshLocalAICLIs(autoSelectFirstAuthenticated: true)
    }

    private func refreshLocalAICLIs(autoSelectFirstAuthenticated: Bool = false) {
        isInspectingAI = true
        let custom = vm.preferences.localCLIPaths
        let zh = vm.isZh
        Task { @MainActor in
            let detected = await ArkoAIService.inspectAllLocalApps(customPaths: custom, isZh: zh)
            localApps = detected
            isInspectingAI = false
            if autoSelectFirstAuthenticated, vm.preferences.aiProvider.isLocalSubscriptionApp {
                let currentStatus = detected.first(where: { $0.provider == vm.preferences.aiProvider })
                if currentStatus?.isInstalled != true,
                   let firstReady = detected.first(where: { $0.isInstalled && $0.isAuthenticated }) ?? detected.first(where: { $0.isInstalled }) {
                    vm.preferences.aiProvider = firstReady.provider
                    vm.preferences.aiModel = firstReady.provider.defaultModelId
                    vm.store.savePreferences(vm.preferences)
                }
            }
        }
    }

    private func stepEyebrowLabel(for idx: Int) -> String {
        switch idx {
        case 0:
            return vm.isZh ? "第 1 / 4 步 · 工作区与美学" : "STEP 01 / 04 · WORKSPACE & STYLE"
        case 1:
            return vm.isZh ? "第 2 / 4 步 · 数据无损迁移" : "STEP 02 / 04 · SEAMLESS MIGRATION"
        case 2:
            return vm.isZh ? "第 3 / 4 步 · 原生 AI 引擎" : "STEP 03 / 04 · NATIVE AI COPILOT"
        default:
            return vm.isZh ? "第 4 / 4 步 · 准备启程" : "STEP 04 / 04 · READY TO LAUNCH"
        }
    }

    private func railStepTitle(for idx: Int) -> String {
        switch idx {
        case 0: return vm.isZh ? "定制工作区" : "Workspace & Style"
        case 1: return vm.isZh ? "迁入浏览器数据" : "Import Browser Data"
        case 2: return vm.isZh ? "连接 AI 副驾" : "AI Copilot Setup"
        default: return vm.isZh ? "默认与快捷启程" : "Default & Shortcuts"
        }
    }

    private func railStepLiveSummary(for idx: Int) -> String {
        switch idx {
        case 0:
            let layoutLabel = vm.preferences.layoutMode == .vertical
                ? (vm.isZh ? "Arc 垂直空间" : "Spatial Sidebar")
                : (vm.isZh ? "Chrome 经典水平" : "Chrome Classic")
            return "\(layoutLabel) · \(currentAccentPresetName)"
        case 1:
            if !importedSummaries.isEmpty {
                let totalItems = importedSummaries.values.reduce(0) { acc, s in
                    acc + s.importedSpaces + s.importedPinnedTabs + s.importedBookmarks + s.importedHistoryItems + s.importedExtensions
                }
                if totalItems > 0 {
                    return vm.isZh ? "已导入 \(totalItems) 项数据" : "Imported \(totalItems) items"
                }
                return vm.isZh ? "已完成浏览器扫描" : "Migration completed"
            }
            if detectedBrowsers.isEmpty {
                return vm.isZh ? "全新纯净工作区" : "Clean workspace"
            }
            return vm.isZh ? "检测到 \(detectedBrowsers.count) 款浏览器" : "\(detectedBrowsers.count) browsers detected"
        case 2:
            return shortProviderName(vm.preferences.aiProvider)
        default:
            if isDefaultBrowser {
                return vm.isZh ? "已设为默认浏览器" : "Default browser active"
            }
            return vm.isZh ? "默认设置与核心指令" : "Default app & shortcuts"
        }
    }

    private var currentAccentPresetName: String {
        let norm = ArcSpaceThemeEngine.normalizeSpaceHex(vm.effectiveSpaceHex)
        if let hit = ArcSpaceThemeEngine.accentPresets.first(where: { $0.hex == norm }) {
            return vm.isZh ? hit.nameZh : hit.nameEn
        }
        return norm
    }

    private var setupCompletionSummaryLine: String {
        let layoutLabel = vm.preferences.layoutMode == .vertical
            ? (vm.isZh ? "Arc 垂直空间" : "Arc Spatial")
            : (vm.isZh ? "Chrome 经典水平" : "Chrome Classic")
        let aiLabel = shortProviderName(vm.preferences.aiProvider)
        let searchLabel = vm.preferences.searchEngine.capitalized
        return vm.isZh
            ? "当前配置：\(layoutLabel) · \(currentAccentPresetName)主题 · \(aiLabel) · \(searchLabel)"
            : "Configured: \(layoutLabel) · \(currentAccentPresetName) · \(aiLabel) · \(searchLabel)"
    }

    private func shortProviderName(_ provider: ArkoAIProviderKind) -> String {
        switch provider {
        case .claudeLocal: return "Claude Code"
        case .codexLocal: return "Codex CLI"
        case .grokLocal: return "Grok CLI"
        case .geminiLocal: return "Gemini CLI"
        case .cursorLocal: return "Cursor Agent"
        case .ollama: return "Ollama"
        case .openaiCompatible: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .gemini: return "Gemini"
        }
    }

    private func providerSymbol(for provider: ArkoAIProviderKind) -> String {
        switch provider {
        case .claudeLocal: return "sparkles"
        case .codexLocal: return "chevron.left.forwardslash.chevron.right"
        case .grokLocal: return "bolt.fill"
        case .geminiLocal: return "aqi.medium"
        case .cursorLocal: return "cursorarrow.rays"
        case .ollama: return "desktopcomputer"
        case .openaiCompatible: return "cpu"
        case .anthropic: return "wand.and.rays"
        case .gemini: return "aqi.medium"
        }
    }

    private static func resolveNativeBrowserAppIcon(for kind: ImportSourceBrowserKind) -> NSImage? {
        let homeApps = (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        let spec: (bundleId: String, paths: [String]) = {
            switch kind {
            case .arc:
                return ("company.thebrowser.Browser", [
                    "/Applications/Arc.app",
                    (homeApps as NSString).appendingPathComponent("Arc.app")
                ])
            case .chrome:
                return ("com.google.Chrome", [
                    "/Applications/Google Chrome.app",
                    (homeApps as NSString).appendingPathComponent("Google Chrome.app")
                ])
            case .safari:
                return ("com.apple.Safari", [
                    "/Applications/Safari.app",
                    "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app",
                    "/System/Applications/Safari.app"
                ])
            case .brave:
                return ("com.brave.Browser", [
                    "/Applications/Brave Browser.app",
                    (homeApps as NSString).appendingPathComponent("Brave Browser.app")
                ])
            case .edge:
                return ("com.microsoft.edgemac", [
                    "/Applications/Microsoft Edge.app",
                    (homeApps as NSString).appendingPathComponent("Microsoft Edge.app")
                ])
            }
        }()

        let fm = FileManager.default
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: spec.bundleId),
           fm.fileExists(atPath: appURL.path) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 128, height: 128)
            return icon
        }
        for path in spec.paths where fm.fileExists(atPath: path) {
            let icon = NSWorkspace.shared.icon(forFile: path)
            icon.size = NSSize(width: 128, height: 128)
            return icon
        }
        return nil
    }

    private func shortBrowserName(_ kind: ImportSourceBrowserKind) -> String {
        switch kind {
        case .arc: return "Arc"
        case .chrome: return "Chrome"
        case .safari: return "Safari"
        case .brave: return "Brave"
        case .edge: return "Edge"
        }
    }

    private func browserBrandColor(for kind: ImportSourceBrowserKind) -> Color {
        switch kind {
        case .arc: return Color(arkoHex: "#FF5E7E")
        case .chrome: return Color(arkoHex: "#4285F4")
        case .safari: return Color(arkoHex: "#007AFF")
        case .brave: return Color(arkoHex: "#FB542B")
        case .edge: return Color(arkoHex: "#0EA5E9")
        }
    }

    private func browserSymbol(for kind: ImportSourceBrowserKind) -> String {
        switch kind {
        case .arc: return "sparkles.rectangle.stack"
        case .chrome: return "globe"
        case .safari: return "safari"
        case .brave: return "shield.lefthalf.filled"
        case .edge: return "network"
        }
    }

    private func importCapabilityBadges(for kind: ImportSourceBrowserKind) -> [(icon: String, label: String)] {
        switch kind {
        case .arc:
            return [
                ("square.grid.2x2", vm.isZh ? "空间与目录" : "Spaces & Folders"),
                ("pin.fill", vm.isZh ? "固定标签" : "Pinned Tabs"),
                ("person.badge.key.fill", vm.isZh ? "登录态与密码" : "Logins & Passwords"),
                ("bookmark.fill", vm.isZh ? "书签与历史" : "Bookmarks & History")
            ]
        case .chrome, .brave, .edge:
            return [
                ("person.badge.key.fill", vm.isZh ? "登录态与密码" : "Logins & Passwords"),
                ("bookmark.fill", vm.isZh ? "书签与历史" : "Bookmarks & History"),
                ("externaldrive.fill", vm.isZh ? "站点存储" : "Site Storage")
            ]
        case .safari:
            return [
                ("bookmark.fill", vm.isZh ? "Safari 书签" : "Safari Bookmarks")
            ]
        }
    }

    private func importMetricBadges(_ res: NativeBrowserImportSummary) -> [String] {
        var parts: [String] = []
        if res.importedProfiles > 0 {
            parts.append(vm.isZh ? "\(res.importedProfiles) 档案" : "\(res.importedProfiles) Profiles")
        }
        if res.importedSpaces > 0 {
            parts.append(vm.isZh ? "\(res.importedSpaces) 空间" : "\(res.importedSpaces) Spaces")
        }
        if res.importedFolders > 0 {
            parts.append(vm.isZh ? "\(res.importedFolders) 目录" : "\(res.importedFolders) Folders")
        }
        if res.importedPinnedTabs > 0 {
            parts.append(vm.isZh ? "\(res.importedPinnedTabs) 固定页" : "\(res.importedPinnedTabs) Pinned")
        }
        if res.importedExtensions > 0 {
            parts.append(vm.isZh ? "\(res.importedExtensions) 插件" : "\(res.importedExtensions) Extensions")
        }
        if res.importedBookmarks > 0 {
            parts.append(vm.isZh ? "\(res.importedBookmarks) 书签" : "\(res.importedBookmarks) Bookmarks")
        }
        if res.importedHistoryItems > 0 {
            parts.append(vm.isZh ? "\(res.importedHistoryItems) 历史" : "\(res.importedHistoryItems) History")
        }
        if res.importedCookies > 0 {
            parts.append(vm.isZh ? "\(res.importedCookies) 登录态" : "\(res.importedCookies) Cookies")
        }
        if res.importedStorageProfiles > 0 {
            parts.append(vm.isZh ? "\(res.importedStorageProfiles) 站点存储" : "\(res.importedStorageProfiles) Site Storage")
        }
        if res.importedPasswords > 0 {
            parts.append(vm.isZh ? "\(res.importedPasswords) 密码" : "\(res.importedPasswords) Passwords")
        }
        return parts
    }

    private func finishOnboarding() {
        if !vm.preferences.onboardingCompleted {
            vm.preferences.onboardingCompleted = true
            vm.store.savePreferences(vm.preferences)
        }
        onClose()
    }
}

// MARK: - 2. Two-Column Editorial Settings Center (`⌘,` — 1:1 Port of `main:SettingsModal.tsx`)

struct ArkoTwoColumnSettingsModalView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let onClose: () -> Void

    @State private var apiKeyInput: String = ""
    @State private var localAppStatuses: [ArkoLocalAppStatus] = []
    @State private var isRefreshingLocalApps: Bool = false

    // Custom Slash Skill Editor State
    @State private var skillCommandInput: String = ""
    @State private var skillIconInput: String = "✨"
    @State private var skillLabelInput: String = ""
    @State private var skillScopeInput: String = "active"
    @State private var skillTemplateInput: String = ""

    // Memory Input State
    @State private var newMemoryText: String = ""
    @State private var newMemoryCategory: String = "fact"

    // Extensions Install State
    @State private var webStoreInput: String = ""
    @State private var isInstallingExt: Bool = false
    @State private var extStatusNote: String = ""

    // Passwords & Session Sync State
    @State private var credentialStatsByPartition: [String: CefProfileCredentialStats] = [:]
    @State private var detectedCredentialBrowsers: [DetectedBrowserCandidate] = []
    @State private var syncingCredentialsBrowserId: String? = nil
    @State private var lastCredentialSyncSummary: NativeBrowserImportSummary? = nil
    @State private var lastCredentialSyncBrowserName: String = ""

    private var accent: Color { Color(arkoHex: vm.effectiveSpaceHex) }
    private var isDark: Bool { vm.effectiveIsDark }

    private var navItems: [(id: String, icon: String, titleZh: String, titleEn: String)] {
        [
            ("general", "slider.horizontal.3", "通用与默认", "General"),
            ("appearance", "paintbrush", "外观与双布局", "Appearance & Spaces"),
            ("passwords", "key.fill", "密码与登录态", "Passwords & Sessions"),
            ("ai", "sparkles", "AI 模型与订阅", "AI Models"),
            ("skills", "command", "快捷技能 (/Skills)", "Slash Skills"),
            ("tools", "link.badge.plus", "工作流连接器", "Connected Tools"),
            ("extensions", "puzzlepiece.extension", "Chrome 扩展", "Extensions"),
            ("memory", "brain", "个人长期记忆", "Personal Memory"),
            ("shortcuts", "keyboard", "快捷键速查", "Shortcuts"),
            ("updates", "arrow.triangle.2.circlepath.circle", "关于与更新", "About & Updates")
        ]
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left Navigation Rail
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    ArkoCalmBrandMarkView(size: 26, isDark: isDark)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Arko")
                            .font(.system(size: 13.5, weight: .bold))
                        Text(vm.isZh ? "偏好设置" : "Settings")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 16)
                .padding(.bottom, 12)

                ForEach(navItems, id: \.id) { item in
                    let selected = vm.settingsSelectedTab == item.id
                    Button {
                        vm.settingsSelectedTab = item.id
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.icon)
                                .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? accent : .secondary)
                                .frame(width: 18)
                            Text(vm.isZh ? item.titleZh : item.titleEn)
                                .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(Color.primary.opacity(selected ? 1.0 : 0.78))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .fill(selected ? accent.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    onClose()
                    vm.onboardingMode = "standalone"
                    vm.onLayoutChangeRequested?(false, false)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 11.5))
                        Text(vm.isZh ? "从其他浏览器导入…" : "Import Browser Data…")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
            .frame(width: 208)
            .background(isDark ? Color(red: 0.085, green: 0.085, blue: 0.098) : Color(white: 0.955))

            Divider()

            // Right Detail Content Pane
            VStack(spacing: 0) {
                HStack {
                    let curNav = navItems.first(where: { $0.id == vm.settingsSelectedTab }) ?? navItems[0]
                    Text(vm.isZh ? curNav.titleZh : curNav.titleEn)
                        .font(.system(size: 16, weight: .bold))
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 24)
                .frame(height: 52)

                Divider()

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 18) {
                        switch vm.settingsSelectedTab {
                        case "appearance": appearanceSettingsSection
                        case "passwords": passwordsAndSessionsSettingsSection
                        case "ai": aiModelsSettingsSection
                        case "skills": customSkillsSettingsSection
                        case "tools": connectedToolsSettingsSection
                        case "extensions": extensionsSettingsSection
                        case "memory": personalMemorySettingsSection
                        case "shortcuts": shortcutsReferenceSection
                        case "updates": aboutAndUpdatesSection
                        default: generalSettingsSection
                        }
                    }
                    .padding(24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isDark ? Color(red: 0.105, green: 0.105, blue: 0.12) : .white)
        }
        .frame(width: 860, height: 580)
        .onAppear {
            apiKeyInput = vm.store.apiKey(for: vm.preferences.aiProvider)
            refreshLocalApps()
            refreshCredentialSettingsState()
        }
        .onChange(of: vm.settingsSelectedTab) { _, tab in
            if tab == "passwords" {
                refreshCredentialSettingsState()
            }
        }
        .onChange(of: vm.preferences) { _, next in
            Task { await vm.persistence.savePreferences(next) }
            vm.workspace.syncLocalControlBridgeState()
            vm.onLayoutChangeRequested?(false, false)
        }
    }

    // MARK: Tab 1 — General

    @ViewBuilder
    private var generalSettingsSection: some View {
        settingsCard(title: vm.isZh ? "语言与搜索引擎" : "Language & Search Engine") {
            HStack {
                Text(vm.isZh ? "界面语言" : "Interface Language")
                Spacer()
                Picker("", selection: $vm.preferences.language) {
                    Text("简体中文").tag("zh-CN")
                    Text("English").tag("en")
                }
                .frame(width: 180)
            }
            Divider()
            HStack {
                Text(vm.isZh ? "默认搜索引擎" : "Default Search Engine")
                Spacer()
                Picker("", selection: $vm.preferences.searchEngine) {
                    Text("Google").tag("google")
                    Text("Bing").tag("bing")
                    Text("DuckDuckGo").tag("duckduckgo")
                    Text("Perplexity AI").tag("perplexity")
                }
                .frame(width: 180)
            }
        }

        settingsCard(title: vm.isZh ? "窗口与智能交互行为" : "Window & Interaction Behavior") {
            Toggle(vm.isZh ? "启用网页划词悬浮 AI 胶囊工具条" : "Show floating AI pill on text selection", isOn: $vm.preferences.selectionToolbarEnabled)
            Divider()
            Toggle(vm.isZh ? "外部应用点击链接时唤起轻量 Little Arko 快查窗" : "Open external links in Little Arko quick window", isOn: $vm.preferences.openExternalLinksInLittleArc)
            Divider()
            Toggle(vm.isZh ? "启用本地 127.0.0.1 CLI / MCP 安全操控桥" : "Enable local 127.0.0.1 CLI / MCP control bridge", isOn: $vm.preferences.externalControlEnabled)
            Divider()
            HStack {
                Text(vm.isZh ? "外部 Agent（Claude Code / Codex / MCP）操作权限" : "External Agent (Claude Code / Codex / MCP) Permissions")
                Spacer()
                Picker("", selection: Binding(
                    get: { vm.agentPermissionPolicy.mode },
                    set: { vm.setAgentPermissionMode($0) }
                )) {
                    Text(vm.isZh ? "每次询问（推荐）" : "Ask every time").tag(ArkoAgentPermissionMode.ask)
                    Text(vm.isZh ? "仅只读" : "Read-only").tag(ArkoAgentPermissionMode.readOnly)
                    Text(vm.isZh ? "全部放行（高危仍需确认）" : "Allow all (high-risk still asks)").tag(ArkoAgentPermissionMode.allowAll)
                }
                .frame(width: 220)
            }
            Divider()
            HStack {
                Text(vm.isZh ? "Arko 今日临时标签自动归档阈值" : "Arko Today Tabs Auto-Archive")
                Spacer()
                Picker("", selection: $vm.preferences.autoArchiveHours) {
                    Text(vm.isZh ? "12 小时（推荐）" : "12 Hours").tag(12)
                    Text(vm.isZh ? "24 小时" : "24 Hours").tag(24)
                    Text(vm.isZh ? "7 天" : "7 Days").tag(168)
                    Text(vm.isZh ? "从不自动归档" : "Never").tag(0)
                }
                .frame(width: 180)
            }
            Divider()
            HStack {
                Text(vm.isZh ? "后台闲置标签自动休眠省电（保护音频播放中标签）" : "Auto-Hibernate Idle Background Tabs")
                Spacer()
                Picker("", selection: $vm.preferences.tabSleepMinutes) {
                    Text(vm.isZh ? "15 分钟" : "15 Minutes").tag(15)
                    Text(vm.isZh ? "30 分钟（推荐）" : "30 Minutes").tag(30)
                    Text(vm.isZh ? "1 小时" : "1 Hour").tag(60)
                    Text(vm.isZh ? "关闭自动休眠" : "Never").tag(0)
                }
                .frame(width: 180)
            }
        }

        ArcAirTrafficAndBoostsSettingsCard(vm: vm)

        settingsCard(title: vm.isZh ? "系统默认浏览器与初始化向导" : "Default Browser & Onboarding") {
            HStack {
                Text(vm.isZh ? "将 Arko 设为 macOS 默认网页浏览器" : "Make Arko your default macOS browser")
                Spacer()
                Button(vm.isZh ? "设为默认浏览器" : "Set as Default") {
                    vm.promptSetDefaultBrowser()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            Divider()
            HStack {
                Text(vm.isZh ? "重新打开新手布局与数据导入引导向导" : "Re-run layout & browser migration onboarding")
                Spacer()
                Button(vm.isZh ? "打开向导…" : "Launch Wizard…") {
                    onClose()
                    vm.onboardingMode = "onboarding"
                    vm.onLayoutChangeRequested?(false, false)
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: Tab 2 — Appearance, Dual Layout & Spaces

    @ViewBuilder
    private var appearanceSettingsSection: some View {
        settingsCard(title: vm.isZh ? "浏览器框架布局 (⇧⌘L)" : "Browser Chrome Layout (⇧⌘L)") {
            HStack(spacing: 12) {
                Button {
                    vm.setLayoutMode(.vertical)
                } label: {
                    HStack {
                        Image(systemName: "sidebar.left")
                        Text(vm.isZh ? "Arc 垂直空间侧边栏" : "Arc Vertical Sidebar")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 9).fill(vm.preferences.layoutMode == .vertical ? accent.opacity(0.16) : Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(vm.preferences.layoutMode == .vertical ? accent : Color.clear, lineWidth: 1.2))
                }
                .buttonStyle(.plain)

                Button {
                    vm.setLayoutMode(.horizontal)
                } label: {
                    HStack {
                        Image(systemName: "menubar.rectangle")
                        Text(vm.isZh ? "Chrome 经典水平双栏" : "Chrome Classic Horizontal")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 9).fill(vm.preferences.layoutMode == .horizontal ? accent.opacity(0.16) : Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(vm.preferences.layoutMode == .horizontal ? accent : Color.clear, lineWidth: 1.2))
                }
                .buttonStyle(.plain)
            }
            Divider()
            Toggle(vm.isZh ? "紧凑顶栏模式 (⇧⌘B)" : "Compact Single-Row Top Bar (⇧⌘B)", isOn: $vm.preferences.compactTopBar)
            Divider()
            HStack {
                Text(vm.isZh ? "色彩主题" : "Appearance Theme")
                Spacer()
                Picker("", selection: $vm.preferences.theme) {
                    Text(vm.isZh ? "跟随系统" : "System").tag(ArkoThemePreference.system)
                    Text(vm.isZh ? "浅色" : "Light").tag(ArkoThemePreference.light)
                    Text(vm.isZh ? "深色" : "Dark").tag(ArkoThemePreference.dark)
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
        }

        settingsCard(title: vm.isZh ? "工作空间与档案管理 (\(vm.spaces.count) 空间 · \(vm.profiles.count) 档案)" : "Spaces & Profiles (\(vm.spaces.count) Spaces · \(vm.profiles.count) Profiles)") {
            ForEach(vm.spaces) { sp in
                let boundProf = vm.profile(for: sp)
                HStack(spacing: 10) {
                    Circle()
                        .fill(Color(arkoHex: sp.themeHex))
                        .frame(width: 12, height: 12)
                    Text(sp.iconEmoji)
                    Text(sp.name)
                        .font(.system(size: 13, weight: sp.id == vm.activeSpace.id ? .semibold : .regular))
                    Text("\(boundProf.iconEmoji) \(boundProf.name)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                    Spacer()
                    if sp.id == vm.activeSpace.id {
                        Text(vm.isZh ? "当前活动" : "Active")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(accent)
                    } else {
                        Button(vm.isZh ? "切换" : "Switch") {
                            vm.switchSpace(to: sp.id)
                        }
                        .controlSize(.mini)
                    }
                    if vm.spaces.count > 1 {
                        Button(role: .destructive) {
                            vm.deleteSpaceAndSwitch(id: sp.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help(vm.isZh ? "删除此空间" : "Delete Space")
                    }
                }
            }
        }
    }

    // MARK: Tab 3 — AI Models & Local Subscriptions

    @ViewBuilder
    private var aiModelsSettingsSection: some View {
        settingsCard(title: vm.isZh ? "本机订阅应用直连（免 API Key）" : "Local Subscription Apps (Zero API Keys)") {
            ForEach(localAppStatuses, id: \.id) { st in
                HStack(spacing: 10) {
                    Circle()
                        .fill(st.isInstalled ? (st.isAuthenticated ? Color.green : Color.orange) : Color.secondary.opacity(0.4))
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(st.provider.displayTitle(isZh: vm.isZh))
                            .font(.system(size: 13, weight: .semibold))
                        Text(st.accountDetail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if st.isInstalled {
                        Button(st.isAuthenticated ? (vm.isZh ? "重新授权" : "Re-auth") : (vm.isZh ? "终端登录" : "Sign In")) {
                            vm.launchTerminalLogin(for: st.provider)
                        }
                        .controlSize(.small)
                    }
                    if vm.preferences.aiProvider != st.provider {
                        Button(vm.isZh ? "使用" : "Use") {
                            vm.preferences.aiProvider = st.provider
                            vm.preferences.aiModel = st.provider.defaultModelId
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Text(vm.isZh ? "当前引擎" : "Active")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
            }
            HStack {
                Spacer()
                Button(isRefreshingLocalApps ? "…" : (vm.isZh ? "重新检测本机 CLI" : "Refresh Detection")) {
                    refreshLocalApps()
                }
                .controlSize(.small)
            }
        }

        settingsCard(title: vm.isZh ? "模型参数与可选自有 API Key / Ollama" : "Active Model & Optional BYOK / Ollama") {
            Picker(vm.isZh ? "AI 提供方" : "AI Provider", selection: $vm.preferences.aiProvider) {
                ForEach(ArkoAIProviderKind.allCases, id: \.self) { p in
                    Text(p.displayTitle(isZh: vm.isZh)).tag(p)
                }
            }
            .onChange(of: vm.preferences.aiProvider) { _, next in
                apiKeyInput = vm.store.apiKey(for: next)
                vm.preferences.aiModel = next.defaultModelId
            }

            TextField(vm.isZh ? "模型 ID（如 sonnet / opus / gpt-5-codex / qwen3:latest）" : "Model ID", text: $vm.preferences.aiModel)
                .textFieldStyle(.roundedBorder)

            if !vm.preferences.aiProvider.isLocalSubscriptionApp {
                TextField("API Base URL", text: $vm.preferences.aiBaseURL)
                    .textFieldStyle(.roundedBorder)
                if vm.preferences.aiProvider.requiresAPIKey {
                    SecureField("API Key (macOS Keychain)", text: $apiKeyInput)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: apiKeyInput) { _, next in
                            vm.store.setAPIKey(next, for: vm.preferences.aiProvider)
                        }
                }
            }
        }
    }

    // MARK: Tab 4 — Custom Slash Skills (`/Skills` Workshop — 1:1 with `main:SettingsModal.tsx`)

    @ViewBuilder
    private var customSkillsSettingsSection: some View {
        settingsCard(title: vm.isZh ? "一键添加精选技能模板" : "One-Click Starter Skill Templates") {
            let starters: [(cmd: String, icon: String, label: String, scope: String, tpl: String)] = [
                ("/eli5", "💡", vm.isZh ? "通俗拆解复杂概念" : "Explain Like I'm 5", "active",
                 vm.isZh ? "请用通俗易懂的语言和类比拆解当前页面中的核心复杂概念。\n\n关注重点：{{input}}" : "Explain the complex concepts on this page using plain analogies.\n\nFocus: {{input}}"),
                ("/email-reply", "📧", vm.isZh ? "起草得体邮件回复" : "Draft Crisp Reply", "active",
                 vm.isZh ? "请结合当前页面的邮件或讨论背景，起草一封得体、清晰的回复。\n\n意向：{{input}}" : "Draft a clear, polite reply grounded in this thread.\n\nIntent: {{input}}"),
                ("/weekly-note", "📊", vm.isZh ? "跨页整理调研简报" : "Multi-Tab Research Brief", "all-tabs",
                 vm.isZh ? "请综合我打开的所有标签页，整理一份结构化调研简报（背景、核心发现、对比与建议）。\n\n主题：{{input}}" : "Synthesize all open tabs into a structured research memo.\n\nTopic: {{input}}"),
                ("/code-review", "🛠️", vm.isZh ? "PR / 代码变更审阅" : "PR / Code Review", "active",
                 vm.isZh ? "请审阅当前页面的代码变更或技术方案，指出潜在 Bug、安全性能隐患与架构改进建议。\n\n补充：{{input}}" : "Review the code or design on this page for bugs, security risks, and architecture improvements.\n\nFocus: {{input}}")
            ]

            HStack(spacing: 8) {
                ForEach(starters, id: \.cmd) { st in
                    let exists = vm.preferences.customSlashSkills.contains(where: { $0.command == st.cmd })
                    Button {
                        guard !exists else { return }
                        let skill = ArkoCustomSlashSkill(
                            command: st.cmd,
                            icon: st.icon,
                            label: st.label,
                            promptTemplate: st.tpl,
                            contextScope: st.scope
                        )
                        vm.preferences.customSlashSkills.append(skill)
                        vm.store.savePreferences(vm.preferences)
                    } label: {
                        Text("\(st.icon) \(st.cmd)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(exists ? Color.primary.opacity(0.04) : accent.opacity(0.13)))
                    }
                    .buttonStyle(.plain)
                    .disabled(exists)
                }
            }
        }

        settingsCard(title: vm.isZh ? "新建自定义 / 技能" : "Create Custom /Skill") {
            HStack(spacing: 8) {
                TextField("✨", text: $skillIconInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 44)
                TextField(vm.isZh ? "/命令名（如 /prd）" : "/command (e.g. /prd)", text: $skillCommandInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                TextField(vm.isZh ? "技能显示标题" : "Display Label", text: $skillLabelInput)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $skillScopeInput) {
                    Text(vm.isZh ? "当前页" : "Active Tab").tag("active")
                    Text(vm.isZh ? "全部标签" : "All Tabs").tag("all-tabs")
                    Text(vm.isZh ? "无页面" : "None").tag("none")
                }
                .frame(width: 110)
            }

            TextField(
                vm.isZh ? "Prompt 模板（可使用 {{input}} 接收附加参数）…" : "Prompt template (use {{input}} for extra user text)…",
                text: $skillTemplateInput,
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .lineLimit(3...5)

            HStack {
                Spacer()
                Button(vm.isZh ? "保存自定义技能" : "Add Skill") {
                    let cmd = ArkoCustomSlashSkill.normalizeCommand(skillCommandInput)
                    guard !cmd.isEmpty, !skillTemplateInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    let created = ArkoCustomSlashSkill(
                        command: cmd,
                        icon: skillIconInput,
                        label: skillLabelInput.isEmpty ? cmd : skillLabelInput,
                        promptTemplate: skillTemplateInput,
                        contextScope: skillScopeInput
                    )
                    vm.preferences.customSlashSkills.removeAll { $0.command.lowercased() == cmd.lowercased() }
                    vm.preferences.customSlashSkills.insert(created, at: 0)
                    vm.store.savePreferences(vm.preferences)
                    skillCommandInput = ""
                    skillLabelInput = ""
                    skillTemplateInput = ""
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(skillCommandInput.trimmingCharacters(in: .whitespaces).isEmpty || skillTemplateInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }

        if !vm.preferences.customSlashSkills.isEmpty {
            settingsCard(title: vm.isZh ? "已创建的自定义技能 (\(vm.preferences.customSlashSkills.count))" : "Your Custom Skills") {
                ForEach(vm.preferences.customSlashSkills) { sk in
                    HStack(spacing: 10) {
                        Text(sk.icon)
                        Text(sk.command)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                        Text(sk.label)
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Button(vm.isZh ? "试用" : "Try") {
                            onClose()
                            vm.setAISidebarOpen(true)
                            let expanded = vm.expandCustomOrBuiltinSkillPrompt(sk.command)
                            vm.sendChatPrompt(expanded, includeActiveTab: sk.contextScope != "none", includeAllTabs: sk.contextScope == "all-tabs")
                        }
                        .controlSize(.mini)

                        Button(role: .destructive) {
                            vm.preferences.customSlashSkills.removeAll { $0.id == sk.id }
                            vm.store.savePreferences(vm.preferences)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: Tab 5 — Connected Tools

    @ViewBuilder
    private var connectedToolsSettingsSection: some View {
        settingsCard(title: vm.isZh ? "工作流连接器 (Connected Tools)" : "Connected Workspace Tools") {
            Toggle(vm.isZh ? "自动识别并连接浏览器中已登录的工作应用" : "Auto-connect signed-in workspace apps", isOn: $vm.preferences.autoConnectTools)
            Divider()
            ForEach(vm.evaluatedConnectedTools) { item in
                HStack(spacing: 10) {
                    Image(systemName: item.spec.symbolName)
                        .foregroundStyle(Color(arkoHex: item.spec.brandHex))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.spec.name).font(.system(size: 12.5, weight: .semibold))
                        Text(item.spec.description(isZh: vm.isZh)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if item.isConnected {
                        Text(vm.isZh ? "已连接" : "Connected")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.green)
                        Button(vm.isZh ? "断开" : "Disconnect") {
                            vm.disconnectTool(item.id)
                        }
                        .controlSize(.mini)
                    } else {
                        Button(vm.isZh ? "连接" : "Connect") {
                            onClose()
                            vm.connectTool(item.spec)
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: Tab 6 — Extensions

    @ViewBuilder
    private var extensionsSettingsSection: some View {
        settingsCard(title: vm.isZh ? "添加与迁移浏览器插件" : "Add & Import Browser Extensions") {
            HStack(spacing: 8) {
                Button {
                    onClose()
                    vm.openChromeWebStoreWindow()
                } label: {
                    Label(vm.isZh ? "去 Chrome 商店添加" : "Chrome Web Store", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    vm.syncExtensionsFromLocalBrowserAsync()
                } label: {
                    Label(vm.isZh ? "从本机浏览器导入插件" : "Import from Local Browser", systemImage: "arrow.down.circle")
                }
                .controlSize(.small)

                Button(vm.isZh ? "加载已解压目录…" : "Load Unpacked…") {
                    vm.installUnpackedExtensionViaPanel()
                }
                .controlSize(.small)

                Button(vm.isZh ? "导入 .crx / .zip…" : "Import .crx / .zip…") {
                    vm.installCRXFileViaPanel()
                }
                .controlSize(.small)

                if vm.surfaceBackend.kind == .embeddedCEF {
                    Button("chrome://extensions") {
                        vm.openChromeExtensionsNativeManager()
                    }
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                TextField(vm.isZh ? "粘贴 Chrome 应用商店链接或 32 位扩展 ID…" : "Paste Chrome Web Store URL or 32-char ID…", text: $webStoreInput)
                    .textFieldStyle(.roundedBorder)
                Button(isInstallingExt ? "…" : (vm.isZh ? "一键安装" : "Install")) {
                    let target = webStoreInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !target.isEmpty else { return }
                    isInstallingExt = true
                    vm.installExtensionFromWebStoreAsync(input: target) { res in
                        isInstallingExt = false
                        switch res {
                        case .success(let ext):
                            webStoreInput = ""
                            extStatusNote = "✓ \(ext.name)"
                        case .failure(let err):
                            extStatusNote = "⚠️ \(err.localizedDescription)"
                        }
                    }
                }
                .disabled(isInstallingExt || webStoreInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !extStatusNote.isEmpty {
                Text(extStatusNote).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }

        settingsCard(title: vm.isZh ? "已安装扩展 (\(vm.installedExtensions.count))" : "Installed Extensions (\(vm.installedExtensions.count))") {
            if vm.installedExtensions.isEmpty {
                Text(vm.isZh ? "尚未安装任何扩展" : "No extensions installed").foregroundStyle(.secondary)
            } else {
                ForEach(vm.installedExtensions) { ext in
                    HStack(spacing: 10) {
                        Text(ext.name).font(.system(size: 13, weight: .semibold))
                        Text("v\(ext.version)").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { ext.enabled },
                            set: { _ in vm.toggleExtensionEnabled(ext.id) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)

                        Button(role: .destructive) {
                            vm.removeExtension(ext.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: Tab 7 — Personal Memory (with Category & Per-Item Toggle 1:1 with `main`)

    @ViewBuilder
    private var personalMemorySettingsSection: some View {
        settingsCard(title: vm.isZh ? "添加长期个人记忆" : "Add Personal Memory") {
            HStack(spacing: 8) {
                Picker("", selection: $newMemoryCategory) {
                    Text(vm.isZh ? "事实背景" : "Fact").tag("fact")
                    Text(vm.isZh ? "偏好习惯" : "Preference").tag("preference")
                    Text(vm.isZh ? "写作风格" : "Writing Style").tag("style")
                }
                .frame(width: 110)

                TextField(vm.isZh ? "如：我是 iOS 与 Rust 工程师，回复请尽量精简…" : "e.g. I am a macOS engineer; keep answers concise…", text: $newMemoryText)
                    .textFieldStyle(.roundedBorder)

                Button(vm.isZh ? "添加" : "Add") {
                    let clean = newMemoryText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    let rec = ArkoMemoryRecord(content: clean, category: newMemoryCategory, enabled: true)
                    vm.memories.insert(rec, at: 0)
                    vm.store.upsertMemory(rec)
                    newMemoryText = ""
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(newMemoryText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }

        settingsCard(title: vm.isZh ? "记忆库条目 (\(vm.memories.count))" : "Saved Memories (\(vm.memories.count))") {
            if vm.memories.isEmpty {
                Text(vm.isZh ? "暂无长期记忆（可在对话中点击「记住」或输入 /remember 添加）" : "No memories yet (use /remember in chat or add above)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(vm.memories.enumerated()), id: \.element.id) { idx, mem in
                    HStack(spacing: 10) {
                        Text(mem.category.uppercased())
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent.opacity(0.13)))

                        Text(mem.content)
                            .font(.system(size: 12.5))
                            .strikethrough(!mem.enabled)
                            .foregroundStyle(mem.enabled ? .primary : .secondary)

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { mem.enabled },
                            set: { next in
                                vm.memories[idx].enabled = next
                                vm.store.upsertMemory(vm.memories[idx])
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                        Button(role: .destructive) {
                            vm.memories.removeAll { $0.id == mem.id }
                            vm.store.deleteMemory(id: mem.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: Tab 8 — Keyboard Shortcuts Reference

    @ViewBuilder
    private var shortcutsReferenceSection: some View {
        let rows: [(chord: String, zh: String, en: String)] = [
            ("⌘T", "打开悬浮命令面板 / 新建标签页", "New Tab / Floating Command Bar"),
            ("⌘L", "聚焦智能地址栏 (支持 URL / 搜索 / AI)", "Focus Smart Bar (URL / Search / AI)"),
            ("⇧⌘L", "一键切换 Arko 垂直侧边栏 ↔ Chrome 经典水平顶栏", "Switch Vertical Sidebar ↔ Chrome Horizontal Tabs"),
            ("⇧⌘B", "展开 / 收起紧凑单层顶栏", "Toggle Compact Top Bar"),
            ("⌘S", "收起 / 展开左侧空间侧边栏", "Collapse / Expand Sidebar"),
            ("⌘E", "打开 / 收起右侧 Arko AI 伴读侧栏", "Toggle Arko AI Copilot Sidebar"),
            ("⌘J", "在网页输入框光标旁唤起无遮罩内联帮写", "Inline Write at Webpage Cursor"),
            ("⌃⇧\\", "开启 / 退出左右并排分屏视图", "Toggle Side-by-Side Split View"),
            ("⇧⌘R", "进入沉浸式纯净阅读视图", "Toggle Calm Reader View"),
            ("⌘O", "将 Peek 预览卡或 Little Arko 无缝展开为标签页", "Promote Peek / Little Arko to Full Tab"),
            ("⌥⌘N", "新建轻量 Little Arko 快查悬浮窗", "New Little Arko Lookup Window"),
            ("⌥⌘[ / ]", "切换到上 / 下一个独立空间 (Space)", "Previous / Next Space"),
            ("⌘Y", "打开书签与历史 FTS5 资料库", "Open Bookmarks & History Library"),
            ("⇧⌘K", "管理已连接的工作流工具", "Manage Connected Tools")
        ]

        settingsCard(title: vm.isZh ? "全局键盘快捷键一览" : "Keyboard Shortcuts") {
            ForEach(rows, id: \.chord) { r in
                HStack {
                    Text(vm.isZh ? r.zh : r.en)
                        .font(.system(size: 12.5))
                    Spacer()
                    Text(r.chord)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
                }
            }
        }
    }

    // MARK: Tab 9 — About, Native Architecture Telemetry & GitHub Releases Updater

    @ViewBuilder
    private var aboutAndUpdatesSection: some View {
        settingsCard(title: "Arko Browser · Native Arc & Dia Architecture") {
            LabeledContent(vm.isZh ? "当前版本" : "Version", value: "v\(vm.updateState.currentVersion)")
            LabeledContent(vm.isZh ? "渲染内核" : "Web Engine", value: vm.activeEngineDisplaySummary)
            LabeledContent(vm.isZh ? "浏览器壳层" : "UI Shell", value: "Swift 6 + AppKit / CoreAnimation 120Hz")
            LabeledContent(vm.isZh ? "检索与存储" : "Storage", value: "SQLite3 WAL + FTS5 BM25 (Async Actor)")

            Divider()

            HStack {
                switch vm.updateState.status {
                case .checking:
                    ProgressView().controlSize(.small)
                    Text(vm.isZh ? "正在检查 GitHub Releases 更新…" : "Checking GitHub Releases…")
                case .upToDate:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(vm.isZh ? "当前已是最新版本" : "Arko is up to date")
                case .available:
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(accent)
                    Text(vm.isZh ? "发现新版本 v\(vm.updateState.latestVersion ?? "")" : "Update available: v\(vm.updateState.latestVersion ?? "")")
                case .downloading:
                    ProgressView().controlSize(.small)
                    Text(vm.isZh ? "正在下载更新包…" : "Downloading update package…")
                case .downloaded:
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    Text(vm.isZh ? "安装包已下载就绪" : "Installer downloaded to Downloads")
                case .error:
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(vm.updateState.errorMessage ?? "Check failed").font(.system(size: 11.5))
                case .idle:
                    Text(vm.isZh ? "通过 GitHub Releases (MistBreak/arko) 检查更新" : "Check MistBreak/arko GitHub Releases")
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if vm.updateState.status == .available, vm.updateState.downloadURL != nil {
                    Button(vm.isZh ? "下载更新安装包" : "Download Update") {
                        vm.downloadAvailableUpdate()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else if vm.updateState.status == .downloaded, let path = vm.updateState.downloadedFilePath {
                    Button(vm.isZh ? "打开安装包" : "Open Installer") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Button(vm.isZh ? "检查更新" : "Check for Updates") {
                        vm.checkForAppUpdates()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: Tab — Passwords & Login Sessions

    @ViewBuilder
    private var passwordsAndSessionsSettingsSection: some View {
        let nonIncognitoProfiles = vm.profiles.filter { !$0.incognito }
        let anyPendingStaged = credentialStatsByPartition.values.contains(where: \.hasPendingStagedData)
            || (lastCredentialSyncSummary?.hasPendingStartupMigrations == true)

        settingsCard(title: vm.isZh ? "各档案已保存密码与登录态隔离库" : "Per-Profile Saved Passwords & Session Vaults") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.isZh ? "原生 Chromium 密码自动填充与档案级隔离" : "Native Chromium Autofill & Profile Isolation")
                        .font(.system(size: 13, weight: .semibold))
                    Text(
                        vm.isZh
                            ? "每个档案拥有独立的 Cookie 登录态、Local Storage 与密码库，网页登录框自动提示填充。"
                            : "Each Profile isolates its own Cookies, Local Storage, and Login Data for native form autofill."
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if anyPendingStaged {
                    Button {
                        vm.relaunchApplicationToFinalizeMigration()
                    } label: {
                        Label(vm.isZh ? "立即重启激活" : "Relaunch to Activate", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                }

                Button {
                    let part = vm.activeSpace.profileDirectory
                    let label = vm.activeSpace.name
                    onClose()
                    vm.openChromePasswordManager(forPartition: part, profileLabel: label)
                } label: {
                    Label(vm.isZh ? "打开当前档案密码库" : "Open Password Manager", systemImage: "key.viewfinder")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if !nonIncognitoProfiles.isEmpty {
                Divider()
                VStack(spacing: 8) {
                    ForEach(nonIncognitoProfiles) { prof in
                        let stats = credentialStatsByPartition[prof.partitionKey]
                        let linkedSpaces = vm.spaces
                            .filter { $0.profileDirectory == prof.partitionKey || $0.profileId == prof.id }
                            .map(\.name)
                        let spaceSubtitle = linkedSpaces.isEmpty ? prof.partitionKey : linkedSpaces.joined(separator: " · ")

                        HStack(spacing: 10) {
                            Text(prof.iconEmoji)
                                .font(.system(size: 16))
                                .frame(width: 28, height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                        .fill(Color.primary.opacity(isDark ? 0.07 : 0.045))
                                )

                            VStack(alignment: .leading, spacing: 1.5) {
                                HStack(spacing: 6) {
                                    Text(prof.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    if prof.partitionKey == vm.activeSpace.profileDirectory {
                                        Text(vm.isZh ? "当前空间" : "Active")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(accent.opacity(0.14)))
                                    }
                                }
                                Text(spaceSubtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if let stats {
                                HStack(spacing: 6) {
                                    Text(
                                        vm.isZh
                                            ? "\(stats.livePasswords) 项密码 · \(stats.liveCookies) Cookie"
                                            : "\(stats.livePasswords) Passwords · \(stats.liveCookies) Cookies"
                                    )
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)

                                    if stats.hasPendingStagedData {
                                        Text(
                                            vm.isZh
                                                ? "待重启激活"
                                                : "Pending Relaunch"
                                        )
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                                    }
                                }
                            }

                            Button(vm.isZh ? "管理密码" : "Passwords…") {
                                onClose()
                                vm.openChromePasswordManager(forPartition: prof.partitionKey, profileLabel: prof.name)
                            }
                            .controlSize(.small)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }

        settingsCard(title: vm.isZh ? "一键补同步本机浏览器登录态与密码" : "Sync Login Sessions & Passwords from Local Browser") {
            Text(
                vm.isZh
                    ? "仅增量迁入所选浏览器的多档案登录态（Cookies / Local Storage / IndexedDB）与保存密码，不会覆盖或重置当前已有的空间结构与打开标签页。"
                    : "Incrementally syncs multi-Profile Cookies, Local Storage, IndexedDB, and Saved Passwords without modifying your current Spaces or open tabs."
            )
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)

            if detectedCredentialBrowsers.isEmpty {
                Text(vm.isZh ? "未在本机检测到可导入登录态的 Chromium 浏览器（Arc / Chrome / Brave / Edge）" : "No local Chromium browsers (Arc / Chrome / Brave / Edge) detected")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    ForEach(detectedCredentialBrowsers) { cand in
                        let isBusy = syncingCredentialsBrowserId == cand.id
                        Button {
                            syncCredentialsOnly(from: cand)
                        } label: {
                            HStack(spacing: 5) {
                                if isBusy {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: cand.kind == .arc ? "sparkles.rectangle.stack" : "arrow.triangle.2.circlepath")
                                }
                                Text(
                                    vm.isZh
                                        ? (isBusy ? "正在同步…" : "同步 \(cand.kind.displayName)")
                                        : (isBusy ? "Syncing…" : "Sync \(cand.kind.displayName)")
                                )
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(cand.kind == .arc ? accent : .secondary)
                        .controlSize(.small)
                        .disabled(syncingCredentialsBrowserId != nil)
                    }
                }
            }

            if let res = lastCredentialSyncSummary {
                Divider()
                if res.keychainStatus == .deniedOrUnavailable && (res.sourceEncryptedCookieCount > 0 || res.sourceSavedPasswordCount > 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(
                            vm.isZh
                                ? "未获得 \(lastCredentialSyncBrowserName) 钥匙串访问授权（共 \(res.sourceEncryptedCookieCount) 项加密登录态与 \(res.sourceSavedPasswordCount) 项密码被跳过）。请重新点击上方按钮并在系统弹窗中允许访问。"
                                : "Keychain access for \(lastCredentialSyncBrowserName) was declined (\(res.sourceEncryptedCookieCount) cookies & \(res.sourceSavedPasswordCount) passwords skipped). Click Sync again and allow Keychain access."
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                    }
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Text(
                            vm.isZh
                                ? "已从 \(lastCredentialSyncBrowserName) 同步 \(res.importedCookies) 项登录态、\(res.importedPasswords) 项保存密码、\(res.importedStorageProfiles) 个档案本地站点存储。"
                                : "Synced \(res.importedCookies) cookies, \(res.importedPasswords) passwords, and \(res.importedStorageProfiles) profile storage vaults from \(lastCredentialSyncBrowserName)."
                        )
                        .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        if res.hasPendingStartupMigrations {
                            Button(vm.isZh ? "立即平滑重启生效" : "Relaunch Now") {
                                vm.relaunchApplicationToFinalizeMigration()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private func refreshCredentialSettingsState() {
        detectedCredentialBrowsers = ArkoNativeImporter.detectInstalledBrowsers()
            .filter { $0.kind != .safari }
        let partitions = Array(Set(vm.profiles.map(\.partitionKey) + vm.spaces.map(\.profileDirectory) + ["persist:default"]))
        Task { @MainActor in
            credentialStatsByPartition = await vm.persistence.inspectCefProfileCredentials(partitions: partitions)
        }
    }

    private func syncCredentialsOnly(from cand: DetectedBrowserCandidate) {
        syncingCredentialsBrowserId = cand.id
        lastCredentialSyncBrowserName = cand.kind.displayName
        vm.importBrowserDataAsync(
            cand,
            includeCookies: true,
            includePasswords: true,
            replaceStarterSpaces: false,
            onlySessionsAndPasswords: true
        ) { res in
            syncingCredentialsBrowserId = nil
            lastCredentialSyncSummary = res
            refreshCredentialSettingsState()
            if res.hasPendingStartupMigrations && res.keychainStatus != .deniedOrUnavailable {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    vm.promptRelaunchToActivateMigratedSessions(summary: res)
                }
            }
        }
    }

    @ViewBuilder
    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.025))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.85)
            )
        }
    }

    private func refreshLocalApps() {
        isRefreshingLocalApps = true
        let custom = vm.preferences.localCLIPaths
        let zh = vm.isZh
        Task { @MainActor in
            localAppStatuses = await ArkoAIService.inspectAllLocalApps(customPaths: custom, isZh: zh)
            isRefreshingLocalApps = false
        }
    }
}

struct ArcAirTrafficAndBoostsSettingsCard: View {
    @Bindable var vm: ArkoBrowserViewModel
    @State private var newPattern: String = ""
    @State private var targetSpaceId: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(vm.isZh ? "Arko 航班管制路由 (Air Traffic Control · 自动将指定网址分发到目标空间)" : "Arko Air Traffic Control (Auto-Route URLs to Spaces)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField(vm.isZh ? "域名或通配符（如 github.com/my-org/* 或 linear.app）" : "Domain or glob (e.g. github.com/org/*)", text: $newPattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))

                    Picker("", selection: $targetSpaceId) {
                        ForEach(vm.spaces) { sp in
                            Text("\(sp.iconEmoji) \(sp.name)").tag(sp.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)

                    Button(vm.isZh ? "添加规则" : "Add Rule") {
                        let dest = targetSpaceId.isEmpty ? vm.activeSpace.id : targetSpaceId
                        vm.addAirTrafficRule(pattern: newPattern, targetSpaceId: dest)
                        newPattern = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !vm.airTrafficRules.isEmpty {
                    Divider()
                    ForEach(vm.airTrafficRules) { rule in
                        let sp = vm.spaces.first(where: { $0.id == rule.targetSpaceId })
                        HStack(spacing: 8) {
                            Toggle("", isOn: Binding(
                                get: { rule.enabled },
                                set: { _ in vm.toggleAirTrafficRule(rule.id) }
                            ))
                            .labelsHidden()
                            .controlSize(.mini)

                            Text(rule.pattern)
                                .font(.system(size: 12, design: .monospaced))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Text("\(sp?.iconEmoji ?? "🌐") \(sp?.name ?? rule.targetSpaceId)")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Button(role: .destructive) {
                                vm.deleteAirTrafficRule(rule.id)
                            } label: {
                                Image(systemName: "trash").font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !vm.siteBoosts.isEmpty {
                    Divider()
                    Text(vm.isZh ? "已启用的 Site Boosts (\(vm.siteBoosts.count))" : "Active Site Boosts (\(vm.siteBoosts.count))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(vm.siteBoosts) { boost in
                        HStack {
                            Toggle("", isOn: Binding(
                                get: { boost.enabled },
                                set: { _ in vm.toggleSiteBoost(boost.id) }
                            ))
                            .labelsHidden()
                            .controlSize(.mini)
                            Text(boost.domain)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                            Spacer()
                            Button(role: .destructive) {
                                vm.deleteSiteBoost(boost.id)
                            } label: {
                                Image(systemName: "trash").font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.85))
        }
        .onAppear {
            if targetSpaceId.isEmpty {
                targetSpaceId = vm.activeSpace.id
            }
        }
    }
}
