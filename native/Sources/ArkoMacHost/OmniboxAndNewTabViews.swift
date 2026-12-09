import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ArkoBrowserCore

struct AttachedPromptFile: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let content: String
}

// MARK: - Calm Tonal Monochrome Brand Mark (`1:1` with `AppIcon monochrome` in `main:NewTabView.tsx`)

struct ArkoCalmBrandMarkView: View {
    let size: CGFloat
    let isDark: Bool

    var body: some View {
        ArkoCalmBrandEmblemView(size: size, isDark: isDark, monochrome: true)
    }
}

// MARK: - Unified Slash Skill Descriptor (Merging `customSlashSkills` + Builtin Skills 1:1 with `main`)

struct ResolvedSlashSkillItem: Identifiable, Equatable {
    let id: String
    let command: String
    let icon: String
    let label: String
    let subtitle: String
    let promptTemplate: String
    let contextScope: String // "active" | "all-tabs" | "none"
    let executionKind: String // "ai" | "local-markdown" | "local-screenshot" | "organize-tabs"
    let isBuiltin: Bool

    static func allSkills(custom: [ArkoCustomSlashSkill], isZh: Bool) -> [ResolvedSlashSkillItem] {
        var result: [ResolvedSlashSkillItem] = custom.map {
            ResolvedSlashSkillItem(
                id: $0.id,
                command: $0.command,
                icon: $0.icon,
                label: $0.label,
                subtitle: $0.description.isEmpty ? $0.promptTemplate : $0.description,
                promptTemplate: $0.promptTemplate,
                contextScope: $0.contextScope,
                executionKind: $0.executionKind,
                isBuiltin: false
            )
        }
        let overridden = Set(result.map { $0.command.lowercased() })

        let builtins: [ResolvedSlashSkillItem] = [
            .init(
                id: "builtin-summarize",
                command: "/summarize",
                icon: "📝",
                label: isZh ? "总结核心要点" : "Summarize Key Points",
                subtitle: isZh ? "提炼当前页（分屏自动读双页）核心观点与结论" : "Distill core insights & takeaways from active page(s)",
                promptTemplate: isZh ? "请用清晰的结构化要点总结所提供页面的核心内容、关键论据与结论。" : "Summarize the key points, core arguments, and takeaways of the provided page(s).",
                contextScope: "active",
                executionKind: "ai",
                isBuiltin: true
            ),
            .init(
                id: "builtin-compare",
                command: "/compare",
                icon: "⚖️",
                label: isZh ? "跨标签页对比" : "Compare Open Tabs",
                subtitle: isZh ? "对比分屏双页或所有打开标签页异同，输出结构化表格" : "Compare split panes or all open tabs in a structured table",
                promptTemplate: isZh ? "请对比分析这些页面的核心特性、优缺点、定位差异，并用 Markdown 表格清晰呈现。" : "Compare the features, pros/cons, and trade-offs across these tabs in a Markdown table.",
                contextScope: "all-tabs",
                executionKind: "ai",
                isBuiltin: true
            ),
            .init(
                id: "builtin-translate",
                command: "/translate",
                icon: "🌐",
                label: isZh ? "精准双语精读翻译" : "Bilingual Deep Translation",
                subtitle: isZh ? "将页面核心内容翻译并解读为地道双语" : "Translate and annotate key terminology naturally",
                promptTemplate: isZh ? "请将页面核心内容准确翻译并整理成通顺易懂的中文（若原文为中文则译为地道英文），保留关键专业术语说明。" : "Translate the core content naturally and note key domain terminology.",
                contextScope: "active",
                executionKind: "ai",
                isBuiltin: true
            ),
            .init(
                id: "builtin-extract",
                command: "/extract",
                icon: "🎯",
                label: isZh ? "提取关键事实与行动项" : "Extract Facts & Action Items",
                subtitle: isZh ? "提取数字指标、关键事实与待办清单" : "Extract metrics, key facts, and concrete action items",
                promptTemplate: isZh ? "请从页面中提取：1) 关键事实与数据；2) 核心结论；3) 可执行的下一步行动清单。" : "Extract: 1) Key facts & metrics; 2) Core conclusions; 3) Actionable next steps.",
                contextScope: "active",
                executionKind: "ai",
                isBuiltin: true
            ),
            .init(
                id: "builtin-explain",
                command: "/explain",
                icon: "💡",
                label: isZh ? "通俗第一性原理解读" : "Explain Simply",
                subtitle: isZh ? "用通俗清晰的第一性原理解释当前页面的核心技术或概念" : "Explain technical concepts on the active page clearly",
                promptTemplate: isZh ? "请用通俗清晰的第一性原理解释当前页面的核心技术或概念，并给出直观类比。" : "Explain the core concepts on this page clearly from first principles with intuitive examples.",
                contextScope: "active",
                executionKind: "ai",
                isBuiltin: true
            ),
            .init(
                id: "builtin-fact-check",
                command: "/fact-check",
                icon: "🔍",
                label: isZh ? "审视论点与潜在盲区" : "Critique & Fact-Check",
                subtitle: isZh ? "分析论证逻辑、潜在偏见或需核实的说法" : "Evaluate claims, assumptions, and potential blind spots",
                promptTemplate: isZh ? "请客观审视该页面的核心主张：哪些有充分依据？哪些属于主观推断或需要进一步核实？" : "Critically evaluate the claims on this page: what is well-supported vs. unverified?",
                contextScope: "active",
                executionKind: "ai",
                isBuiltin: true
            ),
            .init(
                id: "builtin-organize",
                command: "/organize",
                icon: "🗂️",
                label: isZh ? "AI 智能整理标签文件夹" : "AI Organize Tab Folders",
                subtitle: isZh ? "自动分析打开的标签页，按主题归类整理为文件夹" : "Cluster open tabs into topic folders automatically",
                promptTemplate: "",
                contextScope: "none",
                executionKind: "organize-tabs",
                isBuiltin: true
            ),
            .init(
                id: "builtin-markdown",
                command: "/markdown",
                icon: "📄",
                label: isZh ? "导出干净 Markdown" : "Export Clean Markdown",
                subtitle: isZh ? "本地零 Token 提取网页结构化 Markdown" : "Zero-token local extraction to clean Markdown",
                promptTemplate: "",
                contextScope: "active",
                executionKind: "local-markdown",
                isBuiltin: true
            ),
            .init(
                id: "builtin-screenshot",
                command: "/screenshot",
                icon: "📸",
                label: isZh ? "网页高清截图" : "Capture HD Screenshot",
                subtitle: isZh ? "截取当前网页可视区高清 PNG 并复制到剪贴板" : "Capture webpage viewport PNG to clipboard & Downloads",
                promptTemplate: "",
                contextScope: "active",
                executionKind: "local-screenshot",
                isBuiltin: true
            )
        ]

        for b in builtins where !overridden.contains(b.command.lowercased()) {
            result.append(b)
        }
        return result
    }

    @MainActor
    static func promptForTextAttachment(via window: NSWindow? = nil) -> [AttachedPromptFile] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.plainText, .sourceCode, .json, .yaml, .xml, .html, .commaSeparatedText]
        guard panel.runModal() == .OK else { return [] }
        var out: [AttachedPromptFile] = []
        for url in panel.urls.prefix(3) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                out.append(AttachedPromptFile(name: url.lastPathComponent, content: String(text.prefix(24_000))))
            }
        }
        return out
    }
}

// MARK: - 1. Dia Calm New Tab Surface + Split View Tab Picker (1:1 Port of `main:NewTabView.tsx`)

struct ArkoNewTabSurfaceView: View {
    @Bindable var vm: ArkoBrowserViewModel
    var isSplitPane: Bool = false
    var splitPaneSide: String = "right"
    var otherSplitTabId: String? = nil

    @State private var input: String = ""
    @State private var forcedIntent: String? = nil // "ai" | "web" | nil
    @State private var mentions: [ArkoMentionChip] = []
    @State private var attachedFiles: [AttachedPromptFile] = []
    @State private var contextPickerOpen: Bool = false
    @State private var showSkillMenu: Bool = false
    @FocusState private var composerFocused: Bool

    private var isDark: Bool { vm.effectiveIsDark }
    private var accent: Color { Color(arkoHex: vm.effectiveSpaceHex) }

    private var splitCandidateTabs: [ArkoTabRecord] {
        vm.activeSpaceTabs.filter { tab in
            !ArkoBrowserViewModel.isInternalURL(tab.url) && tab.id != otherSplitTabId
        }
    }

    private var allSkills: [ResolvedSlashSkillItem] {
        ResolvedSlashSkillItem.allSkills(custom: vm.preferences.customSlashSkills, isZh: vm.isZh)
    }

    private var filteredSkills: [ResolvedSlashSkillItem] {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/") && !trimmed.contains(" ") else { return [] }
        let q = trimmed.lowercased()
        return allSkills.filter {
            $0.command.lowercased().hasPrefix(q) || $0.label.lowercased().contains(q.dropFirst())
        }
    }

    private var effectiveIsAI: Bool {
        if !mentions.isEmpty || !attachedFiles.isEmpty { return true }
        if let forcedIntent { return forcedIntent == "ai" }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        if trimmed.hasPrefix("/") || trimmed.contains("@") { return true }
        let decision = ArkoNativeRuntime.classifyOmnibox(trimmed, searchEngine: vm.preferences.searchEngine)
        return decision.intent == .diaAiPrompt
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                (isDark ? Color(red: 0.098, green: 0.098, blue: 0.106) : Color(red: 0.980, green: 0.980, blue: 0.984))
                    .ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 24) {
                        // Calm Tonal Monochrome Arko Architectural Emblem (`60pt`)
                        ArkoCalmBrandMarkView(size: 60, isDark: isDark)

                        // Split View Quick Tab Picker (Only when inside Split View)
                        if isSplitPane && !splitCandidateTabs.isEmpty {
                            splitViewCandidatePickerCard
                        }

                        // Calm Single-Card Composer (`1:1` with `NewTabView.tsx`)
                        composerCardSection
                    }
                    .frame(maxWidth: 576)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 32)
                    .offset(y: isSplitPane ? 0 : -22)
                    .frame(minHeight: max(320, geo.size.height))
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
            if contextPickerOpen { contextPickerOpen = false }
            if showSkillMenu { showSkillMenu = false }
        }
        .onAppear {
            composerFocused = true
            DispatchQueue.main.async {
                vm.prewarmActiveSpaceSurfaceIfNeeded()
            }
        }
    }

    @ViewBuilder
    private var splitViewCandidatePickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 12, weight: .semibold))
                Text(vm.isZh ? "选择要并排对比的已打开标签页" : "Choose an open tab for Split View")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)

            let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(splitCandidateTabs.prefix(6)) { cand in
                    Button {
                        vm.pickExistingTabForSplitPane(cand.id, paneSide: splitPaneSide)
                    } label: {
                        HStack(spacing: 8) {
                            TabLeadingGlyph(tab: cand, size: 14)
                            Text(cand.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: cand.url) : cand.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isDark ? Color(red: 0.13, green: 0.13, blue: 0.145) : .white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.9)
        )
    }

    @ViewBuilder
    private var composerCardSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Slash Skills Autocomplete Popover Banner
            if showSkillMenu && !filteredSkills.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(filteredSkills.prefix(6)) { sk in
                        Button {
                            showSkillMenu = false
                            if sk.executionKind != "ai" {
                                executeSkillOrSubmit(overrideInput: sk.command)
                            } else {
                                input = "\(sk.command) "
                                forcedIntent = "ai"
                                composerFocused = true
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(sk.icon)
                                    .font(.system(size: 13))
                                Text(sk.command)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(accent)
                                Text(sk.label)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(sk.subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .overlay(alignment: .bottom) { Divider() }
            }

            // Context Picker List (`+ Add tabs or files` or `@`)
            if contextPickerOpen {
                contextPickerDropdown
                    .overlay(alignment: .bottom) { Divider() }
            }

            // Attached Mentions & File Chips
            if !mentions.isEmpty || !attachedFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(mentions) { m in
                            HStack(spacing: 4) {
                                Image(systemName: m.kind == .allTabs ? "square.stack.3d.up" : (m.kind == .connectedTool ? "link" : "globe"))
                                    .font(.system(size: 10))
                                    .foregroundStyle(accent)
                                Text("@\(m.title)")
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Button {
                                    mentions.removeAll { $0.id == m.id }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(accent.opacity(0.13)))
                        }

                        ForEach(attachedFiles) { f in
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 10))
                                Text(f.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Button {
                                    attachedFiles.removeAll { $0.id == f.id }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                }
            }

            // Main Input Row (`1:1` with `NewTabView.tsx`)
            HStack(alignment: .center, spacing: 10) {
                let trimmedNow = input.trimmingCharacters(in: .whitespacesAndNewlines)
                let classified = trimmedNow.isEmpty ? nil : ArkoNativeRuntime.classifyOmnibox(trimmedNow, searchEngine: vm.preferences.searchEngine)
                let isAIResolved: Bool = {
                    if !mentions.isEmpty || !attachedFiles.isEmpty { return true }
                    if let forcedIntent { return forcedIntent == "ai" }
                    if trimmedNow.isEmpty { return false }
                    if trimmedNow.hasPrefix("/") || trimmedNow.contains("@") { return true }
                    return classified?.intent == .diaAiPrompt
                }()
                let looksDirectURL = !trimmedNow.isEmpty && !isAIResolved && classified?.intent == .directUrl
                Image(systemName: looksDirectURL ? "safari" : (isAIResolved && !trimmedNow.isEmpty ? "sparkles" : "magnifyingglass"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(looksDirectURL || (isAIResolved && !trimmedNow.isEmpty) ? accent : .secondary.opacity(0.65))

                TextField(
                    vm.isZh
                        ? "输入网址、搜索或提问…"
                        : "Search, enter URL, or ask…",
                    text: $input
                )
                .textFieldStyle(.plain)
                .font(.system(size: 14.5, weight: .regular))
                .focused($composerFocused)
                .onChange(of: input) { _, next in
                    let trimmed = next.trimmingCharacters(in: .whitespaces)
                    showSkillMenu = trimmed.hasPrefix("/") && !trimmed.contains(" ")
                    if next.hasSuffix("@") {
                        contextPickerOpen = true
                    }
                    if !trimmed.isEmpty {
                        vm.scheduleSpeculativePreconnect(forRawInput: trimmed)
                    }
                }
                .onSubmit {
                    executeSkillOrSubmit()
                }
                .onKeyPress(.tab) {
                    if !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        forcedIntent = effectiveIsAI ? "web" : "ai"
                        return .handled
                    }
                    return .ignored
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 15)
            .padding(.bottom, 12)

            // Bottom Toolbar Row (`[+ 上下文] [🔌 工具]` on left · Intent Toggle + Circular `↑` on right)
            HStack(spacing: 8) {
                Button {
                    contextPickerOpen.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(vm.isZh ? "上下文" : "Context")
                            .font(.system(size: 12, weight: .regular))
                    }
                    .foregroundStyle(.primary.opacity(0.76))
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(
                        Capsule()
                            .fill(contextPickerOpen ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(isDark ? 0.10 : 0.09), lineWidth: 0.85)
                    )
                }
                .buttonStyle(ArcPressableButtonStyle())

                Button {
                    vm.connectToolsOpen = true
                    vm.onLayoutChangeRequested?(false, false)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "personalhotspot")
                            .font(.system(size: 11, weight: .medium))
                        Text(vm.isZh ? "工具" : "Tools")
                            .font(.system(size: 12, weight: .regular))
                    }
                    .foregroundStyle(.primary.opacity(0.76))
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.clear))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(isDark ? 0.10 : 0.09), lineWidth: 0.85)
                    )
                }
                .buttonStyle(ArcPressableButtonStyle())
                .help(vm.isZh ? "连接外部工作流工具 (⇧⌘K)" : "Connected Tools (⇧⌘K)")

                Spacer()

                if !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        forcedIntent = effectiveIsAI ? "web" : "ai"
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: effectiveIsAI ? "sparkles" : "magnifyingglass")
                                .font(.system(size: 11))
                            Text(effectiveIsAI
                                ? (vm.isZh ? "对话" : "Chat")
                                : (vm.isZh ? "网页搜索" : "Web Search"))
                                .font(.system(size: 11.5, weight: .regular))
                        }
                        .foregroundStyle(.secondary.opacity(0.8))
                        .padding(.horizontal, 6)
                        .frame(height: 24)
                    }
                    .buttonStyle(.plain)
                    .help(vm.isZh ? "点击或按 Tab 切换对话与网页搜索" : "Click or press Tab to toggle Chat vs Web Search")
                }

                let canSubmit = !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachedFiles.isEmpty
                Button {
                    executeSkillOrSubmit()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(
                            canSubmit
                                ? (isDark ? Color(red: 0.09, green: 0.09, blue: 0.10) : .white)
                                : .secondary.opacity(0.6)
                        )
                        .frame(width: 28, height: 28)
                        .background(
                            Circle().fill(
                                canSubmit
                                    ? (isDark ? Color(white: 0.94) : Color(red: 0.09, green: 0.09, blue: 0.10))
                                    : Color.primary.opacity(0.06)
                            )
                        )
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.92))
                .disabled(!canSubmit)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isDark ? Color(red: 0.129, green: 0.129, blue: 0.141) : .white) // `#212124` / `#FFFFFF`
                .shadow(color: .black.opacity(isDark ? 0.28 : 0.05), radius: 16, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    composerFocused
                        ? Color.primary.opacity(isDark ? 0.15 : 0.16)
                        : Color.primary.opacity(isDark ? 0.075 : 0.08),
                    lineWidth: 1
                )
        )
    }

    @ViewBuilder
    private var contextPickerDropdown: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(vm.isZh ? "添加标签页、历史记忆或本地文件" : "Add tabs, memory, tools, or local files")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)

            Button {
                appendMention(ArkoMentionChip(kind: .allTabs, title: vm.isZh ? "全部打开标签页" : "All Open Tabs"))
            } label: {
                contextRowLabel(icon: "square.stack.3d.up", title: vm.isZh ? "全部打开标签页" : "All Open Tabs", badge: "\(vm.activeSpaceTabs.count)")
            }
            .buttonStyle(.plain)

            Button {
                appendMention(ArkoMentionChip(kind: .history, title: vm.isZh ? "浏览历史检索" : "Browsing History"))
            } label: {
                contextRowLabel(icon: "clock.arrow.circlepath", title: vm.isZh ? "检索浏览历史 (@History)" : "Search Browsing History (@History)", badge: "FTS5")
            }
            .buttonStyle(.plain)

            ForEach(vm.activeSpaceTabs.filter { !ArkoBrowserViewModel.isInternalURL($0.url) }.prefix(5)) { tab in
                Button {
                    appendMention(ArkoMentionChip(
                        kind: .tab,
                        tabId: tab.id,
                        title: tab.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: tab.url) : tab.title,
                        url: tab.url
                    ))
                } label: {
                    HStack(spacing: 8) {
                        TabLeadingGlyph(tab: tab, size: 13)
                        Text(tab.title.isEmpty ? tab.url : tab.title)
                            .font(.system(size: 12))
                            .lineLimit(1)
                        Spacer()
                        Text(ArkoBrowserViewModel.displayDomain(for: tab.url))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.03)))
                }
                .buttonStyle(.plain)
            }

            Divider().padding(.vertical, 3)

            Button {
                contextPickerOpen = false
                let picked = ResolvedSlashSkillItem.promptForTextAttachment()
                for f in picked where !attachedFiles.contains(where: { $0.name == f.name }) {
                    attachedFiles.append(f)
                }
                if !picked.isEmpty { forcedIntent = "ai" }
            } label: {
                contextRowLabel(icon: "paperclip", title: vm.isZh ? "附加本地文本或代码文件…" : "Attach local text or code file…", badge: nil)
            }
            .buttonStyle(.plain)
        }
        .padding(8)
    }

    @ViewBuilder
    private func contextRowLabel(icon: String, title: String, badge: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(accent)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 12, weight: .medium))
            Spacer()
            if let badge {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private func appendMention(_ chip: ArkoMentionChip) {
        if input.hasSuffix("@") {
            input.removeLast()
        }
        if !mentions.contains(where: { $0.kind == chip.kind && $0.tabId == chip.tabId && $0.toolId == chip.toolId }) {
            mentions.append(chip)
        }
        forcedIntent = "ai"
        contextPickerOpen = false
        composerFocused = true
    }

    @ViewBuilder
    private var bottomShortcutsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Slash Skill Quick Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(allSkills.prefix(6)) { sk in
                        Button {
                            if sk.executionKind != "ai" {
                                executeSkillOrSubmit(overrideInput: sk.command)
                            } else {
                                input = "\(sk.command) "
                                forcedIntent = "ai"
                                composerFocused = true
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(sk.icon)
                                    .font(.system(size: 11.5))
                                Text(sk.label)
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background(
                                Capsule()
                                    .fill(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Bookmarks / Quick Sites Grid
            let quickLinks: [(String, String)] = vm.bookmarks.isEmpty
                ? [
                    ("GitHub", "https://github.com/MistBreak/arko"),
                    ("Hacker News", "https://news.ycombinator.com"),
                    ("Linear", "https://linear.app"),
                    ("Notion", "https://www.notion.so")
                ]
                : vm.bookmarks.prefix(6).map { ($0.title, $0.url) }

            let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: min(4, max(2, quickLinks.count)))
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(Array(quickLinks.enumerated()), id: \.offset) { _, pair in
                    Button {
                        vm.navigateActiveOrTargetTab(input: pair.1)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "globe")
                                .font(.system(size: 11.5))
                                .foregroundStyle(accent)
                            Text(pair.0)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.04) : .white)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Recent Conversations Quick Reopen
            if !vm.activeSpaceChatThreads.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(vm.isZh ? "最近 AI 对话" : "Recent Conversations")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    ForEach(vm.activeSpaceChatThreads.prefix(3)) { th in
                        Button {
                            vm.navigateActiveOrTargetTab(input: "arko://chat/\(th.id)")
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bubble.left.and.sparkles")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(accent)
                                Text(th.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isDark ? Color.white.opacity(0.035) : .white.opacity(0.8))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func executeSkillOrSubmit(overrideInput: String? = nil) {
        let raw = (overrideInput ?? input).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty || !attachedFiles.isEmpty else { return }

        if vm.runSlashSkillIfLocal(raw) {
            input = ""
            return
        }

        let useAI = overrideInput != nil || effectiveIsAI
        if useAI {
            let resolved = vm.resolveSkillInvocation(raw)
            var finalPrompt = resolved.expandedPrompt
            if finalPrompt.isEmpty {
                finalPrompt = vm.isZh ? "请分析所附文件内容：" : "Analyze the attached file(s):"
            }
            if !attachedFiles.isEmpty {
                let blocks = attachedFiles.map { "<file name=\"\($0.name)\">\n\($0.content)\n</file>" }.joined(separator: "\n\n")
                finalPrompt += "\n\n\(blocks)"
            }
            var finalMentions = mentions
            if (resolved.contextScope == "all-tabs" || raw.lowercased().hasPrefix("/compare"))
                && !finalMentions.contains(where: { $0.kind == .allTabs }) {
                finalMentions.append(ArkoMentionChip(kind: .allTabs, title: vm.isZh ? "全部打开标签页" : "All Open Tabs"))
            }
            let includeActive = (resolved.contextScope != "none")
            input = ""
            mentions = []
            attachedFiles = []
            forcedIntent = nil

            let thread = vm.createNewChatThread(isPinned: true)
            vm.navigateActiveOrTargetTab(input: "arko://chat/\(thread.id)")
            vm.sendChatPrompt(finalPrompt, threadId: thread.id, includeActiveTab: includeActive, mentions: finalMentions)
        } else {
            input = ""
            forcedIntent = nil
            vm.navigateActiveOrTargetTab(input: raw)
        }
    }
}

// MARK: - 2. Dia & Arc Command Omnibox Card (`⌘T` Centered / `⌘L` In-Place Top-Bar Fused Smart Bar)

struct ArcCommandPaletteCard: View {
    @Bindable var vm: ArkoBrowserViewModel
    var cardWidth: CGFloat = 620
    var isAnchoredTopBar: Bool = false

    @State private var forcedMode: String? = nil // "ai" | "web"
    @State private var mentions: [ArkoMentionChip] = []
    @State private var attachedFiles: [AttachedPromptFile] = []
    @State private var contextPickerOpen: Bool = false
    @State private var copiedURLFeedback: Bool = false

    private var cardIsDark: Bool {
        if isAnchoredTopBar && !vm.preferences.compactTopBar {
            return vm.isTopBarDark
        }
        return vm.effectiveIsDark
    }

    private var accent: Color {
        Color(arkoHex: vm.effectiveSpaceHex)
    }

    private var fg: Color {
        cardIsDark ? Color(red: 0.957, green: 0.957, blue: 0.965) : Color(red: 0.094, green: 0.094, blue: 0.106)
    }

    private var hasAttachments: Bool {
        !mentions.isEmpty || !attachedFiles.isEmpty
    }

    private var trimmedQuery: String {
        vm.commandBarQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var effectiveIsAI: Bool {
        if hasAttachments { return true }
        if vm.isCommandBarUnchangedInitialURL { return false }
        if let forcedMode { return forcedMode == "ai" }
        if trimmedQuery.isEmpty { return false }
        if trimmedQuery.hasPrefix("/") || trimmedQuery.contains("@") { return true }
        let dec = vm.classifyOmniboxMemoized(trimmedQuery)
        return dec.intent == .diaAiPrompt
    }

    private var cardBackgroundView: some View {
        let radius: CGFloat = isAnchoredTopBar ? 11.5 : 16.0
        let sampledThemeHex: String? = {
            guard isAnchoredTopBar,
                  !vm.preferences.compactTopBar,
                  let tab = vm.activeTab,
                  !ArkoBrowserViewModel.isInternalURL(tab.url),
                  let hex = tab.themeHex,
                  hex.hasPrefix("#")
            else { return nil }
            return hex
        }()

        let baseColor: Color = {
            if isAnchoredTopBar {
                return cardIsDark
                    ? Color(red: 0.098, green: 0.098, blue: 0.112) // Harmonized with `#111113` top bar
                    : Color.white
            }
            return cardIsDark
                ? Color(red: 0.133, green: 0.133, blue: 0.149)
                : Color.white
        }()

        return ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(baseColor)
            if let sampledThemeHex {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(arkoHex: sampledThemeHex).opacity(cardIsDark ? 0.16 : 0.10))
            }
        }
    }

    var body: some View {
        let suggestions = contextPickerOpen ? [] : vm.commandBarSuggestions
        let radius: CGFloat = isAnchoredTopBar ? 11.5 : 16.0
        let showSuggestionsBlock = !contextPickerOpen && !suggestions.isEmpty
        let canSubmit = !trimmedQuery.isEmpty || hasAttachments
        let showActionStrip = hasAttachments || contextPickerOpen || (!trimmedQuery.isEmpty && !vm.isCommandBarUnchangedInitialURL)

        VStack(alignment: .leading, spacing: 0) {
            // Row 1: In-Place Aligned URL / Search / AI Input Row (`0.0pt` text shift from resting top bar!)
            HStack(spacing: isAnchoredTopBar ? 6 : 9) {
                leadingInputGlyph
                    .frame(width: isAnchoredTopBar ? 15 : 18, alignment: .center)

                OmniboxNativeTextField(
                    text: $vm.commandBarQuery,
                    placeholder: inputPlaceholder,
                    fontSize: isAnchoredTopBar ? 13.5 : 15.0,
                    fontWeight: .regular,
                    isDark: cardIsDark,
                    focusTrigger: vm.commandBarFocusTrigger,
                    selectAllOnFocus: !vm.commandBarCreatesNewTab,
                    unchangedFullURL: vm.isCommandBarUnchangedInitialURL ? vm.commandBarInitialURL : nil,
                    onUserEdited: { next in
                        vm.commandBarHasEdited = true
                        vm.commandBarForceSuggestions = false
                        vm.commandBarSelectedIndex = 0
                        forcedMode = nil
                        if next.hasSuffix("@") {
                            contextPickerOpen = true
                        }
                    },
                    onSubmit: { openInSplit in
                        submitOmnibox(openInSplit: openInSplit)
                    },
                    onMoveSelection: { delta in
                        handleArrowNavigation(delta: delta, currentSuggestions: suggestions)
                    },
                    onTabToggle: {
                        guard !trimmedQuery.isEmpty || hasAttachments else { return }
                        if vm.isCommandBarUnchangedInitialURL {
                            vm.commandBarHasEdited = true
                        }
                        forcedMode = effectiveIsAI ? "web" : "ai"
                    },
                    onCancel: {
                        if contextPickerOpen {
                            contextPickerOpen = false
                        } else {
                            vm.closeCommandBar()
                        }
                    }
                )
                .frame(maxWidth: .infinity)

                // Trailing Inline Quick Controls (Copy Full URL when unchanged · Clear query · New Tab badge in `⌘T` mode)
                HStack(spacing: 4) {
                    if vm.isCommandBarUnchangedInitialURL && !vm.commandBarInitialURL.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(vm.commandBarInitialURL, forType: .string)
                            copiedURLFeedback = true
                            vm.showToast(vm.isZh ? "🔗 已复制完整网址" : "🔗 Copied URL")
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                copiedURLFeedback = false
                            }
                        } label: {
                            Image(systemName: copiedURLFeedback ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(copiedURLFeedback ? Color.green : fg.opacity(0.52))
                                .frame(width: 22, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                        .fill(fg.opacity(0.05))
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.92))
                        .help(vm.isZh ? "复制完整链接" : "Copy full URL")
                    }

                    if !vm.commandBarQuery.isEmpty {
                        Button {
                            vm.commandBarHasEdited = true
                            vm.commandBarForceSuggestions = false
                            vm.commandBarQuery = ""
                            vm.commandBarSelectedIndex = 0
                            vm.commandBarFocusTrigger &+= 1
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12.5))
                                .foregroundStyle(fg.opacity(0.36))
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(vm.isZh ? "清空输入" : "Clear")
                    }

                    if !showActionStrip {
                        Button {
                            withAnimation(.spring(response: 0.18, dampingFraction: 0.90)) {
                                contextPickerOpen.toggle()
                            }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(fg.opacity(0.45))
                                .frame(width: 24, height: 24)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(fg.opacity(0.05))
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(vm.isZh ? "添加标签页或文件 (@)" : "Add tabs or files (@)")
                    }
                }
            }
            .padding(.horizontal, isAnchoredTopBar ? 12 : 15)
            .frame(height: isAnchoredTopBar ? 34 : 44)

            // Attached Mentions & File Chips
            if hasAttachments {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(mentions) { m in
                            HStack(spacing: 4) {
                                Text("@\(m.title)")
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Button {
                                    mentions.removeAll { $0.id == m.id }
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                                }
                                .buttonStyle(.plain)
                            }
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(accent.opacity(0.14)))
                        }

                        ForEach(attachedFiles) { f in
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text").font(.system(size: 10))
                                Text(f.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                Button {
                                    attachedFiles.removeAll { $0.id == f.id }
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                                }
                                .buttonStyle(.plain)
                            }
                            .foregroundStyle(fg.opacity(0.85))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(fg.opacity(0.08)))
                        }
                    }
                    .padding(.horizontal, isAnchoredTopBar ? 12 : 15)
                    .padding(.bottom, 5)
                }
            }

            // Row 2: Contextual Action Strip (Only shown when typing, attaching context, or picking context)
            if showActionStrip {
                HStack(spacing: 7) {
                    Button {
                        withAnimation(.spring(response: 0.18, dampingFraction: 0.90)) {
                            contextPickerOpen.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(vm.isZh ? "添加上下文" : "Add context")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(fg.opacity(contextPickerOpen ? 0.95 : 0.68))
                        .padding(.horizontal, 9)
                        .frame(height: isAnchoredTopBar ? 24 : 25)
                        .background(Capsule().fill(contextPickerOpen ? fg.opacity(0.10) : Color.clear))
                        .overlay(Capsule().strokeBorder(fg.opacity(contextPickerOpen ? 0.20 : 0.11), lineWidth: 0.8))
                    }
                    .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))

                    if !trimmedQuery.isEmpty && !vm.isCommandBarUnchangedInitialURL && !hasAttachments {
                        Button {
                            forcedMode = effectiveIsAI ? "web" : "ai"
                        } label: {
                            Text(effectiveIsAI ? (vm.isZh ? "Tab · 网页" : "Tab · Web") : (vm.isZh ? "Tab · 问 AI" : "Tab · Ask AI"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(fg.opacity(0.52))
                                .padding(.horizontal, 8)
                                .frame(height: 23)
                                .background(Capsule().fill(fg.opacity(0.05)))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 6)

                    if !effectiveIsAI && !trimmedQuery.isEmpty && !vm.isCommandBarUnchangedInitialURL {
                        Button {
                            submitOmnibox(openInSplit: true)
                        } label: {
                            HStack(spacing: 3.5) {
                                Image(systemName: "rectangle.split.2x1")
                                    .font(.system(size: 10))
                                Text(vm.isZh ? "分屏 ⌥↵" : "Split ⌥↵")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(fg.opacity(0.58))
                            .padding(.horizontal, 8)
                            .frame(height: isAnchoredTopBar ? 24 : 25)
                            .background(Capsule().fill(fg.opacity(0.06)))
                        }
                        .buttonStyle(.plain)
                    }

                    if canSubmit {
                        Button {
                            submitOmnibox(openInSplit: false)
                        } label: {
                            HStack(spacing: 4) {
                                Text(effectiveIsAI ? (vm.isZh ? "提问" : "Ask") : (vm.isZh ? "前往" : "Go"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                Image(systemName: "return")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .opacity(0.8)
                            }
                            .foregroundStyle(cardIsDark ? Color(red: 0.09, green: 0.09, blue: 0.11) : .white)
                            .padding(.horizontal, 11)
                            .frame(height: isAnchoredTopBar ? 24 : 26)
                            .background(
                                Capsule().fill(cardIsDark ? Color(white: 0.92) : Color(red: 0.09, green: 0.09, blue: 0.11))
                            )
                        }
                        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.95))
                    }
                }
                .padding(.horizontal, isAnchoredTopBar ? 10 : 13)
                .padding(.top, 1)
                .padding(.bottom, isAnchoredTopBar ? 7 : 9)
            }

            if contextPickerOpen {
                Rectangle()
                    .fill(fg.opacity(cardIsDark ? 0.08 : 0.07))
                    .frame(height: 0.75)
                ScrollView(.vertical, showsIndicators: false) {
                    omniboxContextPicker
                }
                .frame(maxHeight: 260)
            } else if showSuggestionsBlock {
                Rectangle()
                    .fill(fg.opacity(cardIsDark ? 0.08 : 0.07))
                    .frame(height: 0.75)
                omniboxSuggestionsSection(suggestions)
            }
        }
        .frame(width: cardWidth)
        .background(cardBackgroundView)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    cardIsDark ? Color.white.opacity(0.12) : Color.black.opacity(0.095),
                    lineWidth: 0.9
                )
        )
        .shadow(
            color: .black.opacity(cardIsDark ? (isAnchoredTopBar ? 0.42 : 0.48) : (isAnchoredTopBar ? 0.13 : 0.18)),
            radius: isAnchoredTopBar ? 22 : 30,
            x: 0,
            y: isAnchoredTopBar ? 11 : 14
        )
        .shadow(
            color: .black.opacity(cardIsDark ? 0.18 : 0.04),
            radius: 3,
            x: 0,
            y: 1.5
        )
        .environment(\.colorScheme, cardIsDark ? .dark : .light)
        .onChange(of: vm.commandBarFocusTrigger) { _, _ in
            forcedMode = nil
            mentions = []
            attachedFiles = []
            contextPickerOpen = false
            copiedURLFeedback = false
        }
    }

    @ViewBuilder
    private var leadingInputGlyph: some View {
        if effectiveIsAI && !vm.isCommandBarUnchangedInitialURL {
            Image(systemName: "sparkles")
                .font(.system(size: isAnchoredTopBar ? 12.5 : 14, weight: .semibold))
                .foregroundStyle(accent)
        } else if vm.isCommandBarUnchangedInitialURL && vm.commandBarInitialURL.hasPrefix("https://") {
            Image(systemName: "lock.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(fg.opacity(0.45))
        } else if !trimmedQuery.isEmpty && !effectiveIsAI &&
                    vm.classifyOmniboxMemoized(trimmedQuery).intent == .directUrl {
            Image(systemName: "globe")
                .font(.system(size: isAnchoredTopBar ? 11.5 : 13.5, weight: .medium))
                .foregroundStyle(vm.isCommandBarUnchangedInitialURL ? fg.opacity(0.45) : accent)
        } else {
            Image(systemName: !isAnchoredTopBar && vm.commandBarCreatesNewTab ? "magnifyingglass" : "magnifyingglass")
                .font(.system(size: isAnchoredTopBar ? 12 : 14, weight: .medium))
                .foregroundStyle(fg.opacity(0.46))
        }
    }

    private var inputPlaceholder: String {
        if hasAttachments {
            return vm.isZh ? "针对已添加的内容提问…" : "Ask about added context…"
        }
        return vm.isZh ? "搜索、输入网址或提问…" : "Search, enter URL, or ask…"
    }

    private func handleArrowNavigation(delta: Int, currentSuggestions: [OmniboxSuggestionItem]) {
        if currentSuggestions.isEmpty {
            if delta > 0 && vm.isCommandBarUnchangedInitialURL && !vm.commandBarForceSuggestions {
                vm.commandBarForceSuggestions = true
                vm.commandBarSelectedIndex = 0
            }
            return
        }
        let count = currentSuggestions.count
        vm.commandBarSelectedIndex = (vm.commandBarSelectedIndex + delta + count) % count
    }

    private func isSubtleHistoryItem(_ item: OmniboxSuggestionItem) -> Bool {
        if case .history = item.kind { return true }
        return false
    }

    @ViewBuilder
    private func omniboxSuggestionsSection(_ suggestions: [OmniboxSuggestionItem]) -> some View {
        VStack(spacing: 1) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { idx, item in
                if idx > 0 && isSubtleHistoryItem(item) && !isSubtleHistoryItem(suggestions[idx - 1]) {
                    Rectangle()
                        .fill(fg.opacity(cardIsDark ? 0.055 : 0.05))
                        .frame(height: 0.6)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 2.5)
                }
                omniboxSuggestionRow(idx: idx, item: item)
            }
        }
        .padding(5)
    }

    @ViewBuilder
    private func omniboxSuggestionRow(idx: Int, item: OmniboxSuggestionItem) -> some View {
        let selected = idx == vm.commandBarSelectedIndex
        let isHistory = isSubtleHistoryItem(item)
        let selectedTextCol: Color = cardIsDark ? .white : Color(white: 0.08)
        let rowBg: Color = selected
            ? (cardIsDark ? Color.white.opacity(isHistory ? 0.07 : 0.095) : Color.black.opacity(isHistory ? 0.045 : 0.06))
            : Color.clear
        let titleColor: Color = {
            if isHistory {
                return selected ? fg.opacity(0.82) : fg.opacity(0.46)
            }
            return selected ? selectedTextCol : fg.opacity(0.86)
        }()

        // Sibling buttons inside HStack (never nested Button-in-Button!) so macOS SwiftUI click handling is 100% reliable.
        HStack(spacing: 6) {
            Button {
                vm.executeCommandBarSelection(item, openInSplit: NSEvent.modifierFlags.contains(.option))
            } label: {
                HStack(spacing: 8.5) {
                    omniboxSuggestionIcon(for: item, selected: selected)
                        .frame(width: 16, height: 16)

                    Text(item.title)
                        .font(.system(size: isHistory ? 12.0 : 12.5, weight: isHistory ? .regular : .medium))
                        .foregroundStyle(titleColor)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    omniboxSuggestionInlineTrailing(for: item, selected: selected, isHistory: isHistory)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if case .switchToTab(let tid) = item.kind, selected {
                Button {
                    vm.closeCommandBar(restoreWebFocus: false)
                    vm.toggleSplitView(with: tid)
                } label: {
                    Text(vm.isZh ? "分屏" : "Split")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(fg.opacity(0.58))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(fg.opacity(0.07)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    vm.executeCommandBarSelection(item, openInSplit: false)
                } label: {
                    HStack(spacing: 3.5) {
                        Text(vm.isZh ? "切换" : "Switch")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(fg.opacity(0.82))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(cardIsDark ? Color(white: 0.1) : .white)
                            .frame(width: 17, height: 17)
                            .background(
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .fill(cardIsDark ? Color.white.opacity(0.92) : Color(white: 0.12))
                            )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: isHistory ? 29 : 33)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowBg)
        )
        .onHover { inside in
            if inside && vm.commandBarSelectedIndex != idx {
                vm.commandBarSelectedIndex = idx
            }
        }
    }

    @ViewBuilder
    private func omniboxSuggestionIcon(for item: OmniboxSuggestionItem, selected: Bool) -> some View {
        switch item.kind {
        case .switchToTab(let tid):
            if let tab = vm.tabs.first(where: { $0.id == tid }) {
                TabLeadingGlyph(tab: tab, size: 14)
            } else {
                Image(systemName: item.iconSystemName)
                    .font(.system(size: 12.5))
                    .foregroundStyle(fg.opacity(0.55))
            }
        case .history:
            // Understated monochrome history glyph so history stays low-key relative to open tabs
            Image(systemName: "clock")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(fg.opacity(selected ? 0.54 : 0.28))
        case .bookmark:
            Image(systemName: "star")
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(fg.opacity(selected ? 0.62 : 0.36))
        case .askArkoAI, .slashSkill:
            Image(systemName: item.iconSystemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(accent)
        default:
            Image(systemName: item.iconSystemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(fg.opacity(0.55))
        }
    }

    @ViewBuilder
    private func omniboxSuggestionInlineTrailing(for item: OmniboxSuggestionItem, selected: Bool, isHistory: Bool) -> some View {
        if case .switchToTab = item.kind {
            if !selected && !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(fg.opacity(0.36))
                    .lineLimit(1)
                    .frame(maxWidth: 180, alignment: .trailing)
            }
        } else if !item.subtitle.isEmpty {
            Text(item.subtitle)
                .font(.system(size: 11))
                .foregroundStyle(fg.opacity(isHistory ? (selected ? 0.44 : 0.26) : (selected ? 0.56 : 0.38)))
                .lineLimit(1)
                .frame(maxWidth: 200, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var omniboxContextPicker: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                addOmniboxMention(ArkoMentionChip(kind: .allTabs, title: vm.isZh ? "全部打开标签页" : "All Open Tabs"))
            } label: {
                HStack {
                    Image(systemName: "square.stack.3d.up").foregroundStyle(accent)
                    Text(vm.isZh ? "@全部打开标签页" : "@All Open Tabs").font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .buttonStyle(.plain)

            Button {
                addOmniboxMention(ArkoMentionChip(kind: .bookmarks, title: vm.isZh ? "收藏书签" : "Bookmarks"))
            } label: {
                HStack {
                    Image(systemName: "star.fill").foregroundStyle(.yellow)
                    Text(vm.isZh ? "@收藏书签 (\(vm.bookmarks.count))" : "@Bookmarks (\(vm.bookmarks.count))").font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .buttonStyle(.plain)

            Button {
                addOmniboxMention(ArkoMentionChip(kind: .history, title: vm.isZh ? "浏览历史" : "History"))
            } label: {
                HStack {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(accent)
                    Text(vm.isZh ? "@浏览历史 (FTS5)" : "@Browsing History").font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .buttonStyle(.plain)

            ForEach(vm.spaces) { sp in
                Button {
                    addOmniboxMention(ArkoMentionChip(
                        kind: .space,
                        spaceId: sp.id,
                        title: "\(sp.iconEmoji) \(sp.name)"
                    ))
                } label: {
                    HStack(spacing: 7) {
                        Text(sp.iconEmoji).font(.system(size: 12))
                        Text("@\(sp.name)").font(.system(size: 12, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }

            ForEach(vm.tabs.filter { !ArkoBrowserViewModel.isInternalURL($0.url) }.prefix(8)) { t in
                Button {
                    addOmniboxMention(ArkoMentionChip(
                        kind: .tab,
                        tabId: t.id,
                        title: t.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: t.url) : t.title,
                        url: t.url
                    ))
                } label: {
                    HStack(spacing: 7) {
                        TabLeadingGlyph(tab: t, size: 12)
                        Text(t.title.isEmpty ? t.url : t.title).font(.system(size: 12)).lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4.5)
                }
                .buttonStyle(.plain)
            }

            Button {
                contextPickerOpen = false
                if vm.isCommandBarUnchangedInitialURL {
                    vm.commandBarHasEdited = true
                    vm.commandBarQuery = ""
                }
                let files = ResolvedSlashSkillItem.promptForTextAttachment()
                for f in files where !attachedFiles.contains(where: { $0.name == f.name }) {
                    attachedFiles.append(f)
                }
                if !files.isEmpty { forcedMode = "ai" }
                vm.commandBarFocusTrigger &+= 1
            } label: {
                HStack {
                    Image(systemName: "paperclip").foregroundStyle(accent)
                    Text(vm.isZh ? "附加本地文本/代码文件…" : "Attach local text/code file…").font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(fg.opacity(0.88))
        .padding(6)
    }

    private func addOmniboxMention(_ chip: ArkoMentionChip) {
        if vm.isCommandBarUnchangedInitialURL {
            vm.commandBarHasEdited = true
            vm.commandBarQuery = ""
        } else if vm.commandBarQuery.hasSuffix("@") {
            vm.commandBarQuery.removeLast()
        }
        if !mentions.contains(where: { $0.kind == chip.kind && $0.tabId == chip.tabId && $0.spaceId == chip.spaceId }) {
            mentions.append(chip)
        }
        forcedMode = "ai"
        contextPickerOpen = false
        vm.commandBarFocusTrigger &+= 1
    }

    private func submitOmnibox(openInSplit: Bool) {
        let wasUnchanged = vm.isCommandBarUnchangedInitialURL
        let raw = wasUnchanged ? vm.commandBarInitialURL : trimmedQuery
        if vm.runSlashSkillIfLocal(raw) {
            vm.closeCommandBar()
            return
        }
        if effectiveIsAI {
            let promptInput = wasUnchanged ? "" : trimmedQuery
            vm.closeCommandBar(restoreWebFocus: false)
            let cleanedRaw = promptInput.hasPrefix("?") ? String(promptInput.dropFirst()).trimmingCharacters(in: .whitespaces) : promptInput
            let resolved = vm.resolveSkillInvocation(cleanedRaw)
            var prompt = resolved.expandedPrompt
            if prompt.isEmpty {
                prompt = vm.isZh ? "请结合已挂载的上下文进行分析：" : "Analyze the attached context:"
            }
            if !attachedFiles.isEmpty {
                let blocks = attachedFiles.map { "<file name=\"\($0.name)\">\n\($0.content)\n</file>" }.joined(separator: "\n\n")
                prompt += "\n\n\(blocks)"
            }
            var finalMentions = mentions
            if resolved.contextScope == "all-tabs" && !finalMentions.contains(where: { $0.kind == .allTabs }) {
                finalMentions.append(ArkoMentionChip(kind: .allTabs, title: vm.isZh ? "全部打开标签页" : "All Open Tabs"))
            }
            let includeActive = (resolved.contextScope != "none") && finalMentions.filter({ $0.kind == .tab }).isEmpty

            if vm.commandBarCreatesNewTab {
                let thread = vm.createNewChatThread(isPinned: true)
                let chatTab = vm.createTab(url: "arko://chat/\(thread.id)", tier: .today, activate: !openInSplit)
                if openInSplit {
                    vm.toggleSplitView(with: chatTab.id)
                }
                vm.sendChatPrompt(prompt, threadId: thread.id, includeActiveTab: includeActive, mentions: finalMentions)
            } else {
                vm.setAISidebarOpen(true)
                vm.sendChatPrompt(prompt, includeActiveTab: includeActive, mentions: finalMentions)
            }
            mentions = []
            attachedFiles = []
            forcedMode = nil
            return
        }
        vm.executeCommandBarSelection(nil, openInSplit: openInSplit)
    }
}
