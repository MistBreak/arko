import SwiftUI
import ArkoBrowserCore

struct ArkoMainBrowserView: View {
    @ObservedObject var vm: BrowserViewModel

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                if vm.isSidebarVisible {
                    ArcVerticalSidebarView(vm: vm)
                        .frame(width: 256)
                        .transition(.move(edge: .leading))
                }

                // Center Arc Frame-Styled Viewport (Single or Split View)
                HStack(spacing: 6) {
                    if let primary = vm.activeTab {
                        BrowserPaneContainer(vm: vm, tab: primary, isPrimary: true)
                    } else {
                        EmptyViewportPlaceholder(vm: vm)
                    }

                    if let secondary = vm.splitSecondaryTab {
                        BrowserPaneContainer(vm: vm, tab: secondary, isPrimary: false)
                    }
                }
                .padding(8)
                .background(Color(nsColor: .windowBackgroundColor))

                if vm.isDiaSidebarVisible {
                    Divider()
                    DiaAssistantSidebarView(vm: vm)
                        .frame(width: 340)
                        .transition(.move(edge: .trailing))
                }
            }

            if vm.isCommandBarPresented {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture { vm.isCommandBarPresented = false }

                ArcCommandOmniboxModal(vm: vm)
                    .frame(width: 620)
                    .offset(y: -90)
            }
        }
        .sheet(isPresented: $vm.isAISettingsPresented) {
            DiaAISettingsSheet(vm: vm)
        }
    }
}

private struct ArcVerticalSidebarView: View {
    @ObservedObject var vm: BrowserViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top Navigation & Window Controls Gutter
            HStack(spacing: 8) {
                Spacer().frame(width: 58) // Traffic lights clearance
                Button(action: vm.goBackActive) {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .disabled(!(vm.activeTab?.canGoBack ?? false))

                Button(action: vm.goForwardActive) {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.borderless)
                .disabled(!(vm.activeTab?.canGoForward ?? false))

                Button(action: vm.reloadActive) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)

                Spacer()

                Button(action: vm.toggleSplitView) {
                    Image(systemName: vm.splitSecondaryTabId == nil ? "rectangle.split.2x1" : "rectangle.fill")
                }
                .buttonStyle(.borderless)
                .help("Toggle Arc Split View (⌘D)")

                Button(action: { withAnimation(.snappy) { vm.isDiaSidebarVisible.toggle() } }) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(vm.isDiaSidebarVisible ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help("Toggle Dia AI Assistant (⌘E)")
            }
            .padding(.top, 8)
            .padding(.horizontal, 12)

            // Arc URL / Command Bar Trigger Pill
            Button(action: {
                vm.commandInput = vm.activeTab?.url == "arko://newtab" ? "" : (vm.activeTab?.url ?? "")
                vm.isCommandBarPresented = true
            }) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    Text(displayUrlLabel(vm.activeTab?.url ?? "Search or Ask Dia…"))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("⌘T")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)

            // Favorites Grid
            if !vm.favoriteTabs.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(vm.favoriteTabs) { fav in
                        Button(action: { vm.activeTabId = fav.id }) {
                            HStack(spacing: 6) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.yellow)
                                Text(fav.title)
                                    .lineLimit(1)
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .padding(.horizontal, 6)
                            .background(
                                vm.activeTabId == fav.id ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Pinned Tier
                    if !vm.pinnedTabs.isEmpty {
                        Text("PINNED · \(vm.activeSpace.name.uppercased())")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)

                        ForEach(vm.pinnedTabs) { tab in
                            SidebarTabRow(vm: vm, tab: tab)
                        }
                    }

                    Divider().padding(.horizontal, 6)

                    // Today Tier Header + New Tab + Clear
                    HStack {
                        Text("TODAY")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if vm.todayTabs.count > 1 {
                            Button("Clear") { vm.archiveIdleTodayTabs() }
                                .font(.system(size: 10.5))
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                        }
                        Button(action: { vm.createNewTab() }) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 6)

                    ForEach(vm.todayTabs) { tab in
                        SidebarTabRow(vm: vm, tab: tab)
                    }
                }
                .padding(.horizontal, 8)
            }

            Spacer(minLength: 0)

            // Space Switcher Footer + Chromium M159 Badge
            Divider()
            HStack(spacing: 6) {
                ForEach(vm.spaces) { space in
                    Button(action: { vm.switchSpace(space.id) }) {
                        HStack(spacing: 4) {
                            Text(space.iconEmoji)
                            if vm.activeSpaceId == space.id {
                                Text(space.name)
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            vm.activeSpaceId == space.id ? Color.accentColor.opacity(0.2) : Color.clear,
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button(action: { vm.isAISettingsPresented = true }) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .help("Dia AI & Engine Settings")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .background(.ultraThinMaterial)
    }

    private func displayUrlLabel(_ raw: String) -> String {
        if raw == "arko://newtab" { return "New Tab — Search or Ask Dia" }
        return raw
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
    }
}

private struct SidebarTabRow: View {
    @ObservedObject var vm: BrowserViewModel
    let tab: ArcTabItem

    var isSelected: Bool {
        vm.activeTabId == tab.id || vm.splitSecondaryTabId == tab.id
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: tab.url.hasPrefix("arko://") ? "sparkles.rectangle.stack" : "globe")
                .font(.system(size: 11.5))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

            Text(tab.title.isEmpty ? tab.url : tab.title)
                .lineLimit(1)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))

            Spacer()

            Button(action: { vm.closeTab(tab.id) }) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            isSelected ? Color.accentColor.opacity(0.16) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            vm.activeTabId = tab.id
        }
        .contextMenu {
            Button(tab.tier == .today ? "Pin to Space" : "Move to Today") {
                vm.toggleTabPin(tab)
            }
            Button("Open in Split View") {
                vm.splitSecondaryTabId = tab.id
            }
            Divider()
            Button("Close Tab", role: .destructive) {
                vm.closeTab(tab.id)
            }
        }
    }
}

private struct BrowserPaneContainer: View {
    @ObservedObject var vm: BrowserViewModel
    let tab: ArcTabItem
    let isPrimary: Bool

    var body: some View {
        Group {
            if tab.url == "arko://newtab" {
                ArkoStartPageView(vm: vm)
            } else {
                WebSurfaceHostView(
                    tab: tab,
                    spaceProfileUUID: vm.activeSpace.profileUUID,
                    reloadNonce: vm.reloadNonce
                ) { url, title, sel, nodes in
                    vm.didWebSurfaceUpdate(
                        tabId: tab.id,
                        url: url,
                        title: title,
                        selectedText: sel,
                        domNodes: nodes
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isPrimary && vm.splitSecondaryTab != nil
                        ? Color.accentColor.opacity(0.55)
                        : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
    }
}

private struct ArkoStartPageView: View {
    @ObservedObject var vm: BrowserViewModel
    @State private var quickInput: String = ""

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            VStack(spacing: 8) {
                Text("Arko Native")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Text("Arc Spatial Workspace + Dia Native AI · Chromium M\(vm.runtime.chromiumMilestone) (\(vm.runtime.chromiumBaselineVersion))")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                TextField("输入网址、搜索关键词，或直接向 Dia 提问（如 /summarize、?对比方案）…", text: $quickInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .onSubmit {
                        guard !quickInput.isEmpty else { return }
                        let submitted = quickInput
                        quickInput = ""
                        vm.submitOmnibox(submitted)
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )

            HStack(spacing: 10) {
                QuickSiteButton(title: "GitHub Arko", url: "https://github.com/MistBreak/arko", vm: vm)
                QuickSiteButton(title: "Chromium M159 Dash", url: "https://chromiumdash.appspot.com/releases?platform=Mac", vm: vm)
                QuickSiteButton(title: "Hacker News", url: "https://news.ycombinator.com", vm: vm)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

private struct QuickSiteButton: View {
    let title: String
    let url: String
    @ObservedObject var vm: BrowserViewModel

    var body: some View {
        Button(action: { vm.submitOmnibox(url) }) {
            Label(title, systemImage: "arrow.up.right.square")
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.quaternary.opacity(0.5), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct EmptyViewportPlaceholder: View {
    @ObservedObject var vm: BrowserViewModel
    var body: some View {
        VStack {
            Button("New Tab (⌘T)") { vm.createNewTab() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct DiaAssistantSidebarView: View {
    @ObservedObject var vm: BrowserViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Dia Assistant", systemImage: "sparkles")
                    .font(.system(size: 13.5, weight: .bold))
                Spacer()
                if !vm.chatMessages.isEmpty {
                    Button("清空") {
                        vm.chatMessages.removeAll()
                        vm.persist()
                    }
                    .font(.system(size: 11))
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            // Active @tab Context Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let primary = vm.activeTab {
                        Text("@tab \(primary.title)")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                    }
                    if let secondary = vm.splitSecondaryTab {
                        Text("@split \(secondary.title)")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.purple.opacity(0.15), in: Capsule())
                    }
                }
                .padding(.horizontal, 12)
            }

            // Slash Skill Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(DiaAIService.builtinSkills) { skill in
                        Button(skill.command) {
                            vm.sendDiaMessage(skill.command)
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 12)
            }

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if vm.chatMessages.isEmpty {
                        Text("Dia 原生语义引擎已就绪。点击上方 `/summarize` 或直接提问即可结合当前页面的 `AXTree` 节点回答。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(10)
                    }
                    ForEach(vm.chatMessages) { msg in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(msg.role == "user" ? "You" : "Dia")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                            Text(msg.content)
                                .font(.system(size: 12.5))
                                .textSelection(.enabled)
                                .padding(9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    msg.role == "user"
                                        ? Color.accentColor.opacity(0.14)
                                        : Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                        }
                    }
                    if vm.isAIGenerating {
                        ProgressView("Dia 正在思考…")
                            .controlSize(.small)
                            .padding(8)
                    }
                }
                .padding(.horizontal, 12)
            }

            HStack(spacing: 8) {
                TextField("向 Dia 提问当前标签页（支持 /summarize 等技能）…", text: $vm.aiInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { vm.sendDiaMessage(vm.aiInput) }

                Button(action: { vm.sendDiaMessage(vm.aiInput) }) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                }
                .buttonStyle(.borderless)
                .disabled(vm.aiInput.trimmingCharacters(in: .whitespaces).isEmpty || vm.isAIGenerating)
            }
            .padding(12)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

private struct ArcCommandOmniboxModal: View {
    @ObservedObject var vm: BrowserViewModel

    var previewDecision: OmniboxDecision {
        ArkoNativeRuntime.classifyOmnibox(vm.commandInput, searchEngine: vm.aiSettings.searchEngine)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: previewDecision.intent == .diaAiPrompt ? "sparkles" : "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                TextField("Type a URL, search query, or ask Dia (? / /summarize)…", text: $vm.commandInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .onSubmit {
                        vm.submitOmnibox(vm.commandInput, openInNewTab: true)
                    }
            }
            .padding(14)

            Divider()

            HStack {
                Text("Intent: \(previewDecision.intent.rawValue)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("⏎ Open New Tab  ·  Esc Cancel")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(radius: 24)
    }
}

private struct DiaAISettingsSheet: View {
    @ObservedObject var vm: BrowserViewModel
    @Environment(\.dismiss) private var dismiss

    var linkage: FrameworkRuntimeStatus {
        vm.runtime.probeFrameworkLinkage()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Arko Native — Chromium M\(vm.runtime.chromiumMilestone) & Dia AI Settings")
                .font(.headline)

            GroupBox("Engine Telemetry") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Upstream Baseline: Chromium \(vm.runtime.chromiumBaselineVersion) (M\(vm.runtime.chromiumMilestone))")
                    Text("Commit: \(vm.runtime.chromiumCommitHash.prefix(16))…")
                    Text("Runtime Backend: \(linkage.backendMode)")
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 12, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Form {
                Picker("AI Provider", selection: $vm.aiSettings.provider) {
                    ForEach(DiaAIProviderKind.allCases, id: \.self) { kind in
                        Text(kind.rawValue.uppercased()).tag(kind)
                    }
                }
                TextField("Base URL", text: $vm.aiSettings.baseURL)
                TextField("Model ID", text: $vm.aiSettings.model)
                SecureField("API Key (BYOK)", text: $vm.aiSettings.apiKey)
                Picker("Default Search", selection: $vm.aiSettings.searchEngine) {
                    Text("Google").tag("google")
                    Text("DuckDuckGo").tag("duckduckgo")
                    Text("Perplexity").tag("perplexity")
                    Text("Bing").tag("bing")
                }
            }

            HStack {
                Spacer()
                Button("Save & Close") {
                    vm.persist()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}
