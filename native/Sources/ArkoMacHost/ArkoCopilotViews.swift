import AppKit
import SwiftUI
import ArkoBrowserCore

// MARK: - 5. Right Arko Native AI Sidebar & Unified Editorial Conversation Surface

struct ArkoAISidebarView: View {
    @Bindable var vm: ArkoBrowserViewModel

    var body: some View {
        let isFloating = !vm.preferences.aiSidebarPinned
        let radius: CGFloat = isFloating ? 13 : 10

        ArkoConversationPanel(vm: vm, explicitThreadId: nil, isFullTab: false)
            .ignoresSafeArea()
            .background {
                if isFloating {
                    ZStack {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(.ultraThinMaterial)
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(
                                vm.effectiveIsDark
                                    ? Color(red: 0.082, green: 0.086, blue: 0.102).opacity(0.84)
                                    : Color.white.opacity(0.86)
                            )
                    }
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(
                            vm.effectiveIsDark
                                ? Color(red: 0.082, green: 0.082, blue: 0.094).opacity(0.92)
                                : Color.white.opacity(0.94)
                        )
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        vm.effectiveIsDark
                            ? Color.white.opacity(isFloating ? 0.15 : 0.09)
                            : Color.black.opacity(isFloating ? 0.11 : 0.075),
                        lineWidth: isFloating ? 1.0 : 0.75
                    )
            )
    }
}

struct ArkoConversationPanel: View {
    @Bindable var vm: ArkoBrowserViewModel
    let explicitThreadId: String?
    let isFullTab: Bool

    @State private var draftPrompt: String = ""
    @State private var includeActivePage: Bool = true
    @State private var mentions: [ArkoMentionChip] = []
    @State private var showThreadPopover: Bool = false
    @State private var showMentionPopover: Bool = false
    @State private var showModelPopover: Bool = false
    @State private var threadSearchQuery: String = ""
    @State private var copiedMsgId: String?
    @State private var rememberedMsgId: String?
    @FocusState private var composerFocused: Bool

    private var currentThread: ArkoChatThreadRecord? {
        if let explicitThreadId {
            return vm.chatThreads.first(where: { $0.id == explicitThreadId })
        }
        return vm.currentSidebarThread
    }

    private var accent: Color {
        Color(arkoHex: vm.activeSpace.themeHex)
    }

    private var webTabsInSpace: [ArkoTabRecord] {
        vm.activeSpaceTabs.filter { !ArkoBrowserViewModel.isInternalURL($0.url) }
    }

    private var hasDualSplitWebPages: Bool {
        guard vm.activeSplitView.enabled,
              let l = vm.leftSplitTab,
              let r = vm.rightSplitTab
        else { return false }
        return !ArkoBrowserViewModel.isInternalURL(l.url) || !ArkoBrowserViewModel.isInternalURL(r.url)
    }

    private var matchingSlashSkills: [ResolvedSlashSkillItem] {
        let trimmed = draftPrompt.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/") && !draftPrompt.contains(" ") else { return [] }
        let q = trimmed.lowercased()
        let all = ResolvedSlashSkillItem.allSkills(custom: vm.preferences.customSlashSkills, isZh: vm.isZh)
        return all.filter {
            $0.command.lowercased().hasPrefix(q)
                || $0.label.lowercased().contains(q.dropFirst())
        }
    }

    private var headerTitle: String {
        if let th = currentThread {
            return th.title
        }
        if hasDualSplitWebPages {
            return vm.isZh ? "双屏伴读" : "Split Companion"
        }
        return vm.isZh ? "随页伴读" : "Page Companion"
    }

    private var isCompanionBoundToCurrentTab: Bool {
        guard let th = currentThread, !th.isPinned, let cur = vm.activeTab else {
            return currentThread == nil && vm.activeTab.map({ !ArkoBrowserViewModel.isInternalURL($0.url) }) == true
        }
        return th.anchorTabId == cur.id
    }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            streamSection
            composerSection
        }
        .onAppear {
            includeActivePage = vm.preferences.includeActiveTabByDefault
            if vm.preferences.aiSidebarOpen && !isFullTab {
                DispatchQueue.main.async {
                    composerFocused = true
                }
            }
        }
        .onChange(of: vm.aiComposerFocusTick) { _, _ in
            if vm.preferences.aiSidebarOpen && !isFullTab {
                composerFocused = true
            }
        }
        .onChange(of: vm.quotedSelectionText) { _, next in
            if !next.isEmpty {
                composerFocused = true
            }
        }
    }

    @ViewBuilder
    private var headerSection: some View {
        HStack(spacing: 6) {
            Button {
                showThreadPopover.toggle()
            } label: {
                HStack(spacing: 5) {
                    if let th = currentThread, th.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent)
                    } else {
                        Circle()
                            .fill(isCompanionBoundToCurrentTab ? accent : Color.secondary.opacity(0.45))
                            .frame(width: 6.5, height: 6.5)
                    }
                    Text(headerTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.9))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(showThreadPopover ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showThreadPopover, arrowEdge: .bottom) {
                ArkoThreadHistoryPopover(
                    vm: vm,
                    currentThreadId: currentThread?.id,
                    searchQuery: $threadSearchQuery,
                    onDismiss: { showThreadPopover = false }
                )
            }

            Spacer(minLength: 4)

            Button {
                if isFullTab {
                    let created = vm.createNewChatThread(isPinned: true)
                    vm.navigateActiveOrTargetTab(input: "arko://chat/\(created.id)")
                } else {
                    vm.startFreshSidebarDraft()
                    composerFocused = true
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(vm.isZh ? "新建干净随页草稿" : "New page draft")

            headerOverflowMenu

            if !isFullTab {
                let isSidebarPinned = vm.preferences.aiSidebarPinned
                Button {
                    vm.toggleAISidebarPinned()
                } label: {
                    Image(systemName: isSidebarPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11.5, weight: isSidebarPinned ? .semibold : .medium))
                        .rotationEffect(.degrees(isSidebarPinned ? 0 : 35))
                        .foregroundStyle(isSidebarPinned ? accent : .secondary)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(isSidebarPinned ? accent.opacity(vm.effectiveIsDark ? 0.18 : 0.12) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(
                    isSidebarPinned
                        ? (vm.isZh ? "取消固定（悬浮在网页上方，不压缩空间）" : "Unpin sidebar (float over page)")
                        : (vm.isZh ? "固定到右侧（压缩网页显示区域）" : "Pin sidebar (dock beside page)")
                )

                Button {
                    vm.toggleAISidebar()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(
                    isSidebarPinned
                        ? (vm.isZh ? "收起对话栏 (⌘E)" : "Close Sidebar (⌘E)")
                        : (vm.isZh ? "缩回对话浮层 (⌘E / Esc)" : "Collapse Floating Chat (⌘E / Esc)")
                )
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
    }

    @ViewBuilder
    private var headerOverflowMenu: some View {
        Menu {
            if !isFullTab {
                Button {
                    vm.toggleAISidebarPinned()
                } label: {
                    Label(
                        vm.preferences.aiSidebarPinned
                            ? (vm.isZh ? "取消固定侧栏（悬浮显示）" : "Unpin Sidebar (Float over page)")
                            : (vm.isZh ? "固定侧栏（并排压缩网页）" : "Pin Sidebar (Dock beside page)"),
                        systemImage: vm.preferences.aiSidebarPinned ? "sidebar.right" : "pin"
                    )
                }
                Divider()
            }

            if let th = currentThread {
                Button {
                    vm.togglePinThread(th.id)
                } label: {
                    Label(
                        th.isPinned
                            ? (vm.isZh ? "取消跨标签页固定" : "Unpin from cross-tab")
                            : (vm.isZh ? "固定为跨标签页课题" : "Pin across tabs"),
                        systemImage: th.isPinned ? "pin.slash" : "pin"
                    )
                }

                if !th.messages.isEmpty {
                    Button {
                        vm.exportThreadMarkdown(th)
                    } label: {
                        Label(
                            vm.isZh ? "复制完整对话 Markdown" : "Copy as Markdown",
                            systemImage: "doc.on.clipboard"
                        )
                    }
                }

                if isFullTab {
                    Button {
                        vm.dockChatTabToSidebar(threadId: th.id)
                    } label: {
                        Label(
                            vm.isZh ? "收回右侧伴读侧栏" : "Dock to Right Sidebar",
                            systemImage: "sidebar.right"
                        )
                    }
                } else {
                    Button {
                        vm.popOutThreadToTab(th.id)
                    } label: {
                        Label(
                            vm.isZh ? "在独立标签页展开" : "Open as Full Tab",
                            systemImage: "arrow.up.left.and.arrow.down.right"
                        )
                    }
                }

                Divider()

                Button(role: .destructive) {
                    vm.deleteChatThread(th.id)
                } label: {
                    Label(
                        vm.isZh ? "删除当前对话" : "Delete Conversation",
                        systemImage: "trash"
                    )
                }
            } else {
                Button {
                    vm.popOutThreadToTab(nil)
                } label: {
                    Label(
                        vm.isZh ? "在独立标签页展开" : "Open as Full Tab",
                        systemImage: "arrow.up.left.and.arrow.down.right"
                    )
                }
                Divider()
                Button {
                    vm.settingsOpen = true
                    vm.onLayoutChangeRequested?(false, false)
                } label: {
                    Label(
                        vm.isZh ? "AI 引擎与个人记忆设置…" : "AI & Memory Settings…",
                        systemImage: "slider.horizontal.3"
                    )
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private var streamSection: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    let messages = currentThread?.messages ?? []
                    if messages.isEmpty {
                        ArkoCompanionEmptyStateView(
                            vm: vm,
                            accent: accent,
                            hasDualSplit: hasDualSplitWebPages,
                            onRunSkill: { cmd in
                                submitChat(overrideText: cmd)
                            }
                        )
                        .padding(.top, isFullTab ? 48 : 28)
                    } else {
                        ForEach(Array(messages.enumerated()), id: \.element.id) { idx, msg in
                            let isLastAssistant = msg.role == "assistant" && idx == messages.count - 1
                            ArkoConversationTurnView(
                                vm: vm,
                                threadId: currentThread?.id ?? "",
                                msg: msg,
                                accent: accent,
                                isLastAssistant: isLastAssistant,
                                isCopied: copiedMsgId == msg.id,
                                isRemembered: rememberedMsgId == msg.id,
                                onCopy: {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(msg.content, forType: .string)
                                    copiedMsgId = msg.id
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                        if copiedMsgId == msg.id { copiedMsgId = nil }
                                    }
                                },
                                onInsertToPage: {
                                    vm.insertAssistantTextIntoActivePage(msg.content)
                                },
                                onRemember: {
                                    vm.saveMemoryQuick(msg.content)
                                    rememberedMsgId = msg.id
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                        if rememberedMsgId == msg.id { rememberedMsgId = nil }
                                    }
                                },
                                onRetry: {
                                    if let tid = currentThread?.id {
                                        vm.regenerateLastReply(threadId: tid)
                                    }
                                },
                                onSelectFollowUp: { follow in
                                    submitChat(overrideText: follow)
                                }
                            )
                            .id(msg.id)
                        }
                    }
                }
                .padding(.horizontal, isFullTab ? 28 : 14)
                .padding(.vertical, 12)
                .frame(maxWidth: isFullTab ? 740 : .infinity, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: currentThread?.messages.last?.content) { _, _ in
                if let lastId = currentThread?.messages.last?.id {
                    proxy.scrollTo(lastId, anchor: .bottom)
                }
            }
            .onChange(of: currentThread?.messages.count) { _, _ in
                if let lastId = currentThread?.messages.last?.id {
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var composerSection: some View {
        let cardFill = vm.effectiveIsDark ? Color(red: 0.13, green: 0.13, blue: 0.15) : Color.white
        let borderCol = vm.sidebarIntentMode == .agent
            ? accent.opacity(0.45)
            : (vm.effectiveIsDark ? Color.white.opacity(0.10) : Color.black.opacity(0.085))
        let shadowBase = vm.sidebarIntentMode == .agent ? accent : Color.black

        VStack(spacing: 6) {
            if !matchingSlashSkills.isEmpty {
                ArkoSlashSkillPopupView(
                    vm: vm,
                    skills: matchingSlashSkills,
                    accent: accent,
                    onSelect: { skill in
                        if skill.executionKind != "ai" {
                            draftPrompt = ""
                            _ = vm.runSlashSkillIfLocal(skill.command)
                        } else {
                            draftPrompt = "\(skill.command) "
                            composerFocused = true
                        }
                    },
                    onManageSkills: {
                        draftPrompt = ""
                        vm.settingsSelectedTab = "skills"
                        vm.settingsOpen = true
                        vm.onLayoutChangeRequested?(false, false)
                    }
                )
            }

            VStack(alignment: .leading, spacing: 8) {
                composerQuotedBanner
                composerContextChips
                composerTextInput
                composerFooterBar
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(cardFill)
                    .shadow(
                        color: shadowBase.opacity(vm.effectiveIsDark ? 0.34 : 0.07),
                        radius: 14,
                        y: 4
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(borderCol, lineWidth: vm.sidebarIntentMode == .agent ? 1.2 : 0.85)
            )
        }
        .padding(.horizontal, isFullTab ? 28 : 10)
        .padding(.bottom, isFullTab ? 18 : 10)
        .padding(.top, 4)
        .frame(maxWidth: isFullTab ? 740 : .infinity)
    }

    @ViewBuilder
    private var composerQuotedBanner: some View {
        if !vm.quotedSelectionText.isEmpty {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "quote.opening")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(accent)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    if !vm.quotedTabTitle.isEmpty {
                        Text(vm.quotedTabTitle)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                    Text(vm.quotedSelectionText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary.opacity(0.82))
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Button {
                    vm.quotedSelectionText = ""
                    vm.quotedTabTitle = ""
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accent.opacity(vm.effectiveIsDark ? 0.16 : 0.08))
            )
        }
    }

    @ViewBuilder
    private var composerContextChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                activePageContextPill

                ForEach(mentions) { m in
                    HStack(spacing: 4) {
                        Text("@\(m.title)")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: 120)
                        Button {
                            mentions.removeAll { $0.id == m.id }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(accent.opacity(vm.effectiveIsDark ? 0.20 : 0.11)))
                }

                Button {
                    showMentionPopover.toggle()
                } label: {
                    HStack(spacing: 2.5) {
                        Image(systemName: "at")
                            .font(.system(size: 10, weight: .semibold))
                        if mentions.isEmpty {
                            Text(vm.isZh ? "引用" : "Cite")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.primary.opacity(0.045)))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showMentionPopover, arrowEdge: .top) {
                    ArkoMentionPickerPopover(
                        vm: vm,
                        webTabs: webTabsInSpace,
                        selectedMentions: $mentions,
                        onDismiss: { showMentionPopover = false }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var activePageContextPill: some View {
        if hasDualSplitWebPages {
            let leftName = String((vm.leftSplitTab?.title ?? (vm.isZh ? "左屏" : "Left")).prefix(9))
            let rightName = String((vm.rightSplitTab?.title ?? (vm.isZh ? "右屏" : "Right")).prefix(9))
            Button {
                includeActivePage.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: includeActivePage ? "rectangle.split.2x1" : "eye.slash")
                        .font(.system(size: 10, weight: .medium))
                    Text(vm.isZh ? "双屏：\(leftName) + \(rightName)" : "Split: \(leftName) + \(rightName)")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(includeActivePage ? accent : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule().fill(
                        includeActivePage
                            ? accent.opacity(vm.effectiveIsDark ? 0.18 : 0.10)
                            : Color.primary.opacity(0.05)
                    )
                )
            }
            .buttonStyle(.plain)
        } else if let cur = vm.activeTab, !ArkoBrowserViewModel.isInternalURL(cur.url) {
            let pageName = cur.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: cur.url) : cur.title
            Button {
                includeActivePage.toggle()
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: includeActivePage ? "eye" : "eye.slash")
                        .font(.system(size: 10, weight: .medium))
                    Text(pageName)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: 155, alignment: .leading)
                }
                .foregroundStyle(includeActivePage ? Color.primary.opacity(0.86) : Color.secondary.opacity(0.65))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule().fill(
                        includeActivePage
                            ? Color.primary.opacity(vm.effectiveIsDark ? 0.10 : 0.06)
                            : Color.clear
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        Color.primary.opacity(includeActivePage ? 0.09 : 0.06),
                        lineWidth: 0.75
                    )
                )
            }
            .buttonStyle(.plain)
            .help(vm.isZh ? "点击切换是否自动附带当前网页内容" : "Toggle active page context")
        }
    }

    @ViewBuilder
    private var composerTextInput: some View {
        TextField(
            composerPlaceholder,
            text: $draftPrompt,
            axis: .vertical
        )
        .textFieldStyle(.plain)
        .font(.system(size: 13))
        .lineLimit(1...6)
        .focused($composerFocused)
        .onChange(of: draftPrompt) { _, next in
            if next.hasSuffix("@") {
                draftPrompt.removeLast()
                showMentionPopover = true
            }
        }
        .onKeyPress(.return, phases: .down) { press in
            if press.modifiers.contains(.shift) {
                return .ignored
            }
            if let firstSkill = matchingSlashSkills.first,
               draftPrompt.trimmingCharacters(in: .whitespaces).lowercased() != firstSkill.command.lowercased() {
                draftPrompt = "\(firstSkill.command) "
                return .handled
            }
            submitChat()
            return .handled
        }
    }

    @ViewBuilder
    private var composerFooterBar: some View {
        HStack(spacing: 6) {
            composerPlusMenu

            Button {
                showModelPopover.toggle()
            } label: {
                HStack(spacing: 3.5) {
                    Text(shortModelDisplayName(vm.preferences.aiModel))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary.opacity(0.75))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(showModelPopover ? Color.primary.opacity(0.08) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showModelPopover, arrowEdge: .top) {
                ArkoModelPickerPopover(vm: vm, onDismiss: { showModelPopover = false })
            }

            Spacer(minLength: 4)

            HStack(spacing: 1) {
                intentSegmentButton(
                    mode: .ask,
                    title: vm.isZh ? "伴读" : "Ask",
                    icon: "sparkles"
                )
                intentSegmentButton(
                    mode: .agent,
                    title: "Agent",
                    icon: "cursorarrow.click.2"
                )
            }
            .padding(2)
            .background(
                Capsule().fill(Color.primary.opacity(vm.effectiveIsDark ? 0.09 : 0.055))
            )

            composerSubmitButton
        }
    }

    @ViewBuilder
    private var composerPlusMenu: some View {
        Menu {
            Section(vm.isZh ? "快捷技能 (/Skills)" : "Slash Skills") {
                ForEach(ResolvedSlashSkillItem.allSkills(custom: vm.preferences.customSlashSkills, isZh: vm.isZh)) { skill in
                    Button {
                        submitChat(overrideText: skill.command)
                    } label: {
                        Text("\(skill.icon) \(skill.command) · \(skill.label)")
                    }
                }
                Divider()
                Button {
                    vm.settingsSelectedTab = "skills"
                    vm.settingsOpen = true
                    vm.onLayoutChangeRequested?(false, false)
                } label: {
                    Label(vm.isZh ? "管理与自定义 / 技能…" : "Manage Custom /Skills…", systemImage: "slider.horizontal.3")
                }
            }
            Divider()
            Button {
                showMentionPopover = true
            } label: {
                Label(
                    vm.isZh ? "引用打开标签或历史 (@)" : "Cite Tabs or History (@)",
                    systemImage: "at"
                )
            }
            Button {
                vm.extractActivePageMarkdownToClipboard()
            } label: {
                Label(
                    vm.isZh ? "提取当前页为 Markdown" : "Copy Page as Markdown",
                    systemImage: "doc.richtext"
                )
            }
            Button {
                vm.organizeOpenTabsIntoTopicFolders()
            } label: {
                Label(
                    vm.isZh ? "智能归档当前空间标签" : "Organize Tabs by Topic",
                    systemImage: "folder.badge.gearshape"
                )
            }
            Button {
                vm.triggerInlineWriteHUD()
            } label: {
                Label(
                    vm.isZh ? "网页光标帮写 (⌘J)" : "Inline Webpage Write (⌘J)",
                    systemImage: "pencil.and.outline"
                )
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(0.06)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(vm.isZh ? "技能与页面工具" : "Skills & Page Tools")
    }

    @ViewBuilder
    private var composerSubmitButton: some View {
        if vm.isStreamingChat {
            Button {
                vm.stopStreamingChat()
            } label: {
                ZStack {
                    Circle()
                        .fill(vm.effectiveIsDark ? Color.white : Color(red: 0.11, green: 0.11, blue: 0.13))
                        .frame(width: 26, height: 26)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(vm.effectiveIsDark ? Color.black : Color.white)
                        .frame(width: 8.5, height: 8.5)
                }
            }
            .buttonStyle(.plain)
            .help(vm.isZh ? "停止生成" : "Stop generating")
        } else {
            let canSend = !draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !vm.quotedSelectionText.isEmpty
            let btnBg: Color = canSend
                ? (vm.sidebarIntentMode == .agent
                    ? accent
                    : (vm.effectiveIsDark ? Color.white : Color(red: 0.11, green: 0.11, blue: 0.13)))
                : Color.primary.opacity(0.07)
            let btnFg: Color = canSend
                ? (vm.sidebarIntentMode == .agent
                    ? Color.white
                    : (vm.effectiveIsDark ? Color.black : Color.white))
                : Color.secondary.opacity(0.55)

            Button {
                submitChat()
            } label: {
                ZStack {
                    Circle()
                        .fill(btnBg)
                        .frame(width: 26, height: 26)
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(btnFg)
                }
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
        }
    }

    private var composerPlaceholder: String {
        if !vm.quotedSelectionText.isEmpty {
            return vm.isZh ? "针对引用段落继续追问（按 Enter 直接解读）…" : "Ask about the quoted passage (Enter to explain)…"
        }
        if vm.sidebarIntentMode == .agent {
            return vm.isZh ? "告诉 Agent 要在页面上点击、填写或跳转什么…" : "Tell Agent what to click, fill, or navigate…"
        }
        if hasDualSplitWebPages {
            return vm.isZh ? "结合左右双屏页面提问，输入 @ 引用或 / 技能…" : "Ask across both Split View pages (@ cite, / skills)…"
        }
        return vm.isZh ? "围绕当前页面提问（@ 引用标签，/ 调用技能）…" : "Ask about this page (@ cite tabs, / skills)…"
    }

    @ViewBuilder
    private func intentSegmentButton(mode: ArkoAssistantIntentMode, title: String, icon: String) -> some View {
        let selected = vm.sidebarIntentMode == mode
        Button {
            withAnimation(.spring(response: 0.20, dampingFraction: 0.88)) {
                vm.sidebarIntentMode = mode
                vm.preferences.defaultIntentMode = mode
                vm.store.savePreferences(vm.preferences)
                vm.onLayoutChangeRequested?(false, false)
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(
                selected
                    ? (mode == .agent ? accent : Color.primary)
                    : Color.secondary
            )
            .padding(.horizontal, 7.5)
            .padding(.vertical, 3.5)
            .background(
                Capsule().fill(
                    selected
                        ? (vm.effectiveIsDark ? Color.white.opacity(0.14) : Color.white)
                        : Color.clear
                )
            )
        }
        .buttonStyle(.plain)
        .help(
            mode == .ask
                ? (vm.isZh ? "伴读模式：零工具开销、极速阅读与写作" : "Ask mode: fast reading & writing companion")
                : (vm.isZh ? "Agent 模式：允许感知元素并操控网页（关键动作前确认）" : "Agent mode: inspect & act on webpages with approval")
        )
    }

    private func shortModelDisplayName(_ raw: String) -> String {
        let formatted = vm.humanModelLabel()
        if formatted.count <= 22 { return formatted }
        return String(formatted.prefix(21)) + "…"
    }

    private func submitChat(overrideText: String? = nil) {
        let q = (overrideText ?? draftPrompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty || !vm.quotedSelectionText.isEmpty else { return }
        if vm.runSlashSkillIfLocal(q) {
            if overrideText == nil { draftPrompt = "" }
            return
        }
        let resolved = vm.resolveSkillInvocation(q)
        var chosenMentions = mentions
        if (resolved.contextScope == "all-tabs" || q.lowercased().hasPrefix("/compare"))
            && !chosenMentions.contains(where: { $0.kind == .allTabs }) {
            chosenMentions.append(ArkoMentionChip(kind: .allTabs, title: vm.isZh ? "全部打开标签页" : "All Open Tabs"))
        }
        let expanded = resolved.expandedPrompt
        let shouldIncludeActive: Bool
        if let scope = resolved.contextScope {
            shouldIncludeActive = (scope != "none")
        } else if chosenMentions.contains(where: { $0.kind == .tab || $0.kind == .space }) {
            shouldIncludeActive = false
        } else {
            shouldIncludeActive = includeActivePage
        }
        if overrideText == nil {
            draftPrompt = ""
            mentions = []
        }
        vm.sendChatPrompt(
            expanded,
            threadId: explicitThreadId ?? currentThread?.id,
            includeActiveTab: shouldIncludeActive,
            mentions: chosenMentions,
            mode: vm.sidebarIntentMode
        )
    }
}

// MARK: - Calm Empty State, Turn View, Unified Trace Timeline & Native Markdown Renderer

private struct ArkoCompanionEmptyStateView: View {
    let vm: ArkoBrowserViewModel
    let accent: Color
    let hasDualSplit: Bool
    let onRunSkill: (String) -> Void

    var body: some View {
        VStack(spacing: 14) {
            if let cur = vm.activeTab, !ArkoBrowserViewModel.isInternalURL(cur.url) {
                HStack(spacing: 5) {
                    Image(systemName: hasDualSplit ? "rectangle.split.2x1" : "globe")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(
                        hasDualSplit
                            ? (vm.isZh ? "双屏上下文已就绪" : "Split View Context Ready")
                            : ArkoBrowserViewModel.displayDomain(for: cur.url)
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.05)))
            }

            VStack(spacing: 5) {
                Text(
                    vm.sidebarIntentMode == .agent
                        ? (vm.isZh ? "让 Arko 帮你操作当前页面" : "Let Arko work this page")
                        : (vm.isZh ? "围绕当前页面随时提问" : "Ask anything about this page")
                )
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.88))

                Text(
                    hasDualSplit
                        ? (vm.isZh ? "已自动关联左右双屏内容，切换标签页时会自动隔离不同网页的伴读语境。" : "Reads both panes together. Conversations stay cleanly scoped to each page.")
                        : (vm.isZh ? "默认随当前网页独立伴读不串台；输入 @ 可跨标签页或历史联合提问。" : "Scoped cleanly to this tab by default. Type @ to cite other tabs or history.")
                )
                .font(.system(size: 12))
                .foregroundStyle(.secondary.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineSpacing(2.5)
                .frame(maxWidth: 280)
            }

            // Crisp Wrapping Quick Skills
            VStack(spacing: 6) {
                let skills = Array(ArkoAIService.builtinSkills.prefix(4))
                HStack(spacing: 6) {
                    ForEach(skills.prefix(2)) { s in
                        quickPill(s)
                    }
                }
                HStack(spacing: 6) {
                    ForEach(skills.dropFirst(2)) { s in
                        quickPill(s)
                    }
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
    }

    private func quickPill(_ skill: ArkoSlashSkill) -> some View {
        Button {
            onRunSkill(skill.command)
        } label: {
            Text(vm.isZh ? skill.titleZh : skill.titleEn)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.82))
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(
                    Capsule().fill(
                        vm.effectiveIsDark ? Color.white.opacity(0.06) : Color.white.opacity(0.82)
                    )
                )
                .overlay(
                    Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
    }
}

private struct ArkoConversationTurnView: View {
    let vm: ArkoBrowserViewModel
    let threadId: String
    let msg: ArkoThreadMessageRecord
    let accent: Color
    let isLastAssistant: Bool
    let isCopied: Bool
    let isRemembered: Bool
    let onCopy: () -> Void
    let onInsertToPage: () -> Void
    let onRemember: () -> Void
    let onRetry: () -> Void
    let onSelectFollowUp: (String) -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        if msg.role == "user" {
            // Compact User Pill (Right-Aligned)
            VStack(alignment: .trailing, spacing: 5) {
                if !msg.mentions.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(msg.mentions) { m in
                            Text("@\(m.title)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(accent.opacity(0.13)))
                        }
                    }
                }

                if let q = msg.quotedText, !q.isEmpty {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "quote.opening")
                            .font(.system(size: 9.5))
                            .foregroundStyle(accent)
                            .padding(.top, 2)
                        Text(q)
                            .font(.system(size: 11.5).italic())
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .frame(maxWidth: 300, alignment: .trailing)
                }

                HStack {
                    Spacer(minLength: 36)
                    Text(msg.content)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .foregroundStyle(vm.effectiveIsDark ? Color.white : Color.white)
                        .textSelection(.enabled)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8.5)
                        .background(
                            UnevenRoundedRectangle(
                                topLeadingRadius: 15,
                                bottomLeadingRadius: 15,
                                bottomTrailingRadius: 4,
                                topTrailingRadius: 15,
                                style: .continuous
                            )
                            .fill(
                                vm.effectiveIsDark
                                    ? Color(red: 0.20, green: 0.20, blue: 0.23)
                                    : Color(red: 0.11, green: 0.11, blue: 0.13)
                            )
                        )
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            // De-Bubbled Editorial Assistant Response (Full Horizontal Breathing Room!)
            VStack(alignment: .leading, spacing: 8) {
                // Referenced Tab Source Pills
                if !msg.referencedTabs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(msg.referencedTabs) { ref in
                                Button {
                                    let optPressed = NSEvent.modifierFlags.contains(.option)
                                    vm.switchOrOpenReferencedTab(
                                        tabId: ref.tabId,
                                        url: ref.url,
                                        openInSplit: optPressed
                                    )
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "globe")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(accent)
                                        Text(ref.title)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .frame(maxWidth: 135)
                                    }
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color.primary.opacity(0.05))
                                    )
                                }
                                .buttonStyle(.plain)
                                .help(vm.isZh ? "点击切换到该标签（按住 Option 并排分屏打开）" : "Click to switch tab (Option-click for Split View)")
                            }
                        }
                    }
                }

                // Unified Collapsible Trace Timeline Pill
                if !msg.traceSteps.isEmpty {
                    ArkoUnifiedTraceTimelineView(steps: msg.traceSteps, isZh: vm.isZh, accent: accent)
                }

                // Editorial Markdown Content
                if msg.content.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(vm.isZh ? "正在思考并组织回答…" : "Thinking…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } else {
                    ArkoEditorialMarkdownView(
                        markdown: msg.content,
                        isDark: vm.effectiveIsDark,
                        isZh: vm.isZh,
                        accent: accent,
                        onTapCitation: { title in
                            vm.jumpToCitedTabTitle(title)
                        },
                        onOpenURL: { url in
                            let opt = NSEvent.modifierFlags.contains(.option)
                            vm.switchOrOpenReferencedTab(tabId: nil, url: url, openInSplit: opt)
                        }
                    )
                }

                // Human-in-the-Loop Agent Approval Card
                if let act = msg.pendingAction {
                    ArkoCopilotAgentApprovalCardView(
                        action: act,
                        isZh: vm.isZh,
                        accent: accent,
                        onApprove: {
                            vm.approveAgentAction(threadId: threadId, messageId: msg.id)
                        },
                        onSkip: {
                            vm.skipAgentAction(threadId: threadId, messageId: msg.id)
                        }
                    )
                }

                // Quiet Editorial Footer Actions (`Copy` · `Insert` · `Remember` · `Retry`)
                if !msg.content.isEmpty && !(isLastAssistant && vm.isStreamingChat) {
                    HStack(spacing: 10) {
                        Text(msg.modelLabel ?? vm.preferences.aiModel)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary.opacity(0.6))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        HStack(spacing: 8) {
                            Button(action: onCopy) {
                                HStack(spacing: 3) {
                                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(isCopied ? Color.green : Color.secondary)
                                    Text(isCopied ? (vm.isZh ? "已复制" : "Copied") : (vm.isZh ? "复制" : "Copy"))
                                        .font(.system(size: 10.5))
                                }
                            }
                            .buttonStyle(.plain)

                            Button(action: onInsertToPage) {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.down.doc")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(vm.isZh ? "填入网页" : "Insert")
                                        .font(.system(size: 10.5))
                                }
                            }
                            .buttonStyle(.plain)
                            .help(vm.isZh ? "直接填入左侧网页当前聚焦输入框" : "Insert directly into focused webpage input")

                            Button(action: onRemember) {
                                HStack(spacing: 3) {
                                    Image(systemName: isRemembered ? "checkmark" : "bookmark")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(isRemembered ? accent : Color.secondary)
                                    Text(isRemembered ? (vm.isZh ? "已记住" : "Saved") : (vm.isZh ? "记住" : "Remember"))
                                        .font(.system(size: 10.5))
                                }
                            }
                            .buttonStyle(.plain)

                            if isLastAssistant {
                                Button(action: onRetry) {
                                    HStack(spacing: 3) {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 9.5, weight: .semibold))
                                        Text(vm.isZh ? "重试" : "Retry")
                                            .font(.system(size: 10.5))
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .foregroundStyle(Color.secondary.opacity(isHovered ? 0.95 : 0.72))
                    }
                    .padding(.top, 2)
                }

                // Follow-Up Suggestion Pills
                if isLastAssistant && !vm.isStreamingChat && !msg.followUps.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(msg.followUps, id: \.self) { follow in
                            Button {
                                onSelectFollowUp(follow)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(follow)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.primary.opacity(0.84))
                                        .lineLimit(1)
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(accent)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(
                                        vm.effectiveIsDark ? Color.white.opacity(0.055) : Color.white.opacity(0.82)
                                    )
                                )
                                .overlay(
                                    Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onHover { isHovered = $0 }
        }
    }
}

private struct ArkoUnifiedTraceTimelineView: View {
    let steps: [ArkoTraceStep]
    let isZh: Bool
    let accent: Color
    @State private var expanded: Bool = false

    private var hasRunning: Bool {
        steps.contains(where: { $0.status == .running })
    }

    private var summaryText: String {
        if let running = steps.first(where: { $0.status == .running }) {
            return running.label
        }
        if steps.count == 1, let only = steps.first {
            if let det = only.detail, !det.isEmpty {
                return "\(only.label) · \(det)"
            }
            return only.label
        }
        return isZh ? "已完成 \(steps.count) 步上下文感知与操作" : "Completed \(steps.count) context & agent steps"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    if hasRunning {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    Text(summaryText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary.opacity(0.7))
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(steps) { step in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(statusColor(step.status))
                                .frame(width: 5.5, height: 5.5)
                            Text(step.label)
                                .font(.system(size: 11))
                                .foregroundStyle(.primary.opacity(0.8))
                                .lineLimit(1)
                            if let det = step.detail, !det.isEmpty {
                                Text(det)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(.leading, 10)
                .padding(.vertical, 4)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 1.5)
                        .padding(.leading, 3)
                }
            }
        }
    }

    private func statusColor(_ status: ArkoTraceStep.Status) -> Color {
        switch status {
        case .running: return accent
        case .done: return .green
        case .awaitingApproval: return .orange
        case .skipped: return .secondary
        case .error: return .red
        }
    }
}

private struct ArkoCopilotAgentApprovalCardView: View {
    let action: ArkoProposedAgentAction
    let isZh: Bool
    let accent: Color
    let onApprove: () -> Void
    let onSkip: () -> Void

    var body: some View {
        if action.resolution == "pending" {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(isZh ? "确认执行网页操作" : "Approve Webpage Action")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    if let ref = action.refId {
                        Text("[e\(ref)]")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(action.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.88))

                HStack(spacing: 8) {
                    Button(action: onApprove) {
                        Text(isZh ? "允许执行" : "Allow & Run")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent))
                    }
                    .buttonStyle(.plain)

                    Button(action: onSkip) {
                        Text(isZh ? "跳过" : "Skip")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(accent.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(accent.opacity(0.32), lineWidth: 1)
            )
        } else {
            HStack(spacing: 5) {
                Image(systemName: action.resolution == "executed" ? "checkmark.circle.fill" : "minus.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(action.resolution == "executed" ? Color.green : Color.secondary)
                Text(
                    action.resolution == "executed"
                        ? (isZh ? "已执行：\(action.summary)" : "Executed: \(action.summary)")
                        : (isZh ? "已跳过动作：\(action.summary)" : "Skipped: \(action.summary)")
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.vertical, 2)
        }
    }
}

@MainActor
private enum ArkoMarkdownBlockCache {
    static var entries: [String: [ArkoEditorialMarkdownView.Block]] = [:]
    static var order: [String] = []

    static func blocks(for raw: String, builder: (String) -> [ArkoEditorialMarkdownView.Block]) -> [ArkoEditorialMarkdownView.Block] {
        if let hit = entries[raw] {
            return hit
        }
        let parsed = builder(raw)
        if raw.count <= 32_000 {
            order.append(raw)
            if order.count > 96 {
                let evicted = order.removeFirst()
                entries.removeValue(forKey: evicted)
            }
            entries[raw] = parsed
        }
        return parsed
    }
}

/// Editorial structured Markdown renderer with headings, bullet/numbered lists, blockquotes,
/// syntax-fenced code blocks with one-click Copy, and interactive `[@Page Title]` citations.
struct ArkoEditorialMarkdownView: View {
    let markdown: String
    let isDark: Bool
    let isZh: Bool
    let accent: Color
    var onTapCitation: ((String) -> Void)?
    var onOpenURL: ((String) -> Void)?

    @State private var copiedBlockIdx: Int?

    private static let citationRegex = try? NSRegularExpression(pattern: #"\[@([^\]]{1,60})\]"#)
    private static let numberedBulletRegex = try? NSRegularExpression(pattern: #"^\d+\.\s+"#)

    fileprivate enum Block: Identifiable {
        case heading(id: Int, level: Int, attr: AttributedString)
        case codeBlock(id: Int, language: String, code: String)
        case bullet(id: Int, marker: String, attr: AttributedString)
        case quote(id: Int, attr: AttributedString)
        case paragraph(id: Int, attr: AttributedString, citations: [String])

        var id: Int {
            switch self {
            case let .heading(i, _, _),
                 let .codeBlock(i, _, _),
                 let .bullet(i, _, _),
                 let .quote(i, _),
                 let .paragraph(i, _, _):
                return i
            }
        }
    }

    private var blocks: [Block] {
        ArkoMarkdownBlockCache.blocks(for: markdown, builder: Self.parseBlocks)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block {
                case let .heading(_, level, attr):
                    Text(attr)
                        .font(.system(size: level == 1 ? 16 : (level == 2 ? 14.5 : 13.5), weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.94))
                        .padding(.top, level <= 2 ? 4 : 2)
                        .textSelection(.enabled)

                case let .codeBlock(idx, lang, code):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(lang.isEmpty ? "code" : lang)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.65))
                            Spacer()
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(code, forType: .string)
                                copiedBlockIdx = idx
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                    if copiedBlockIdx == idx { copiedBlockIdx = nil }
                                }
                            } label: {
                                Text(copiedBlockIdx == idx ? (isZh ? "✓ 已复制" : "✓ Copied") : (isZh ? "复制代码" : "Copy"))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(copiedBlockIdx == idx ? Color.green : Color.white.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .background(Color(red: 0.14, green: 0.14, blue: 0.16))

                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(code)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Color(red: 0.93, green: 0.93, blue: 0.95))
                                .textSelection(.enabled)
                                .padding(10)
                        }
                        .background(Color(red: 0.09, green: 0.09, blue: 0.11))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                    )

                case let .bullet(_, marker, attr):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(marker)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(attr)
                            .font(.system(size: 13))
                            .lineSpacing(3.5)
                            .foregroundStyle(.primary.opacity(0.9))
                            .textSelection(.enabled)
                            .environment(\.openURL, OpenURLAction { url in
                                onOpenURL?(url.absoluteString)
                                return .handled
                            })
                    }

                case let .quote(_, attr):
                    Text(attr)
                        .font(.system(size: 12.5))
                        .lineSpacing(3)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 10)
                        .padding(.vertical, 2)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(accent.opacity(0.65))
                                .frame(width: 2.5)
                        }
                        .textSelection(.enabled)

                case let .paragraph(_, attr, citations):
                    VStack(alignment: .leading, spacing: 4) {
                        Text(attr)
                            .font(.system(size: 13))
                            .lineSpacing(4)
                            .foregroundStyle(.primary.opacity(0.9))
                            .textSelection(.enabled)
                            .environment(\.openURL, OpenURLAction { url in
                                onOpenURL?(url.absoluteString)
                                return .handled
                            })

                        if !citations.isEmpty, let onTapCitation {
                            HStack(spacing: 4) {
                                ForEach(citations, id: \.self) { cite in
                                    Button {
                                        onTapCitation(cite)
                                    } label: {
                                        Text("@\(String(cite.prefix(24)))")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(accent)
                                            .padding(.horizontal, 6.5)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(accent.opacity(0.12)))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private static func inlineAttributed(_ raw: String) -> AttributedString {
        let cleaned: String
        if raw.contains("[@"), let regex = citationRegex {
            let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
            cleaned = regex.stringByReplacingMatches(in: raw, options: [], range: range, withTemplate: "`@$1`")
        } else {
            cleaned = raw
        }
        if let attr = try? AttributedString(
            markdown: cleaned,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return attr
        }
        return AttributedString(raw)
    }

    private static func extractInlineCitations(_ line: String) -> [String] {
        guard line.contains("[@"), let regex = citationRegex else { return [] }
        let ns = line as NSString
        let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
        var out: [String] = []
        for m in matches where m.numberOfRanges >= 2 {
            let hit = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if !hit.isEmpty && !out.contains(hit) {
                out.append(hit)
            }
        }
        return out
    }

    private static func parseBlocks(_ raw: String) -> [Block] {
        let lines = raw.components(separatedBy: .newlines)
        var out: [Block] = []
        var idx = 0
        var inCode = false
        var codeLang = ""
        var codeLines: [String] = []
        var paraBuffer: [String] = []

        let flushParagraph = {
            guard !paraBuffer.isEmpty else { return }
            let joined = paraBuffer.joined(separator: "\n")
            out.append(.paragraph(id: idx, attr: inlineAttributed(joined), citations: extractInlineCitations(joined)))
            idx += 1
            paraBuffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    out.append(.codeBlock(id: idx, language: codeLang, code: codeLines.joined(separator: "\n")))
                    idx += 1
                    codeLines.removeAll()
                    codeLang = ""
                    inCode = false
                } else {
                    flushParagraph()
                    inCode = true
                    codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
                continue
            }

            if inCode {
                codeLines.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if trimmed.hasPrefix("### ") {
                flushParagraph()
                out.append(.heading(id: idx, level: 3, attr: inlineAttributed(String(trimmed.dropFirst(4)))))
                idx += 1
            } else if trimmed.hasPrefix("## ") {
                flushParagraph()
                out.append(.heading(id: idx, level: 2, attr: inlineAttributed(String(trimmed.dropFirst(3)))))
                idx += 1
            } else if trimmed.hasPrefix("# ") {
                flushParagraph()
                out.append(.heading(id: idx, level: 1, attr: inlineAttributed(String(trimmed.dropFirst(2)))))
                idx += 1
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushParagraph()
                out.append(.bullet(id: idx, marker: "•", attr: inlineAttributed(String(trimmed.dropFirst(2)))))
                idx += 1
            } else if let firstScalar = trimmed.unicodeScalars.first,
                      firstScalar.value >= 48 && firstScalar.value <= 57,
                      let regex = numberedBulletRegex,
                      let match = regex.firstMatch(in: trimmed, options: [], range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
                      let dotRange = Range(match.range, in: trimmed) {
                flushParagraph()
                let numMarker = String(trimmed[..<dotRange.upperBound]).trimmingCharacters(in: .whitespaces)
                let rest = String(trimmed[dotRange.upperBound...])
                out.append(.bullet(id: idx, marker: numMarker, attr: inlineAttributed(rest)))
                idx += 1
            } else if trimmed.hasPrefix("> ") {
                flushParagraph()
                out.append(.quote(id: idx, attr: inlineAttributed(String(trimmed.dropFirst(2)))))
                idx += 1
            } else {
                paraBuffer.append(line)
            }
        }

        if inCode && !codeLines.isEmpty {
            out.append(.codeBlock(id: idx, language: codeLang, code: codeLines.joined(separator: "\n")))
        } else {
            flushParagraph()
        }
        return out
    }
}

// MARK: - Popovers: Thread History, @Mention Picker, Slash Skills & Model Picker

private struct ArkoThreadHistoryPopover: View {
    @Bindable var vm: ArkoBrowserViewModel
    let currentThreadId: String?
    @Binding var searchQuery: String
    let onDismiss: () -> Void

    private var accent: Color {
        Color(arkoHex: vm.activeSpace.themeHex)
    }

    private var filteredThreads: [ArkoChatThreadRecord] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = vm.activeSpaceChatThreads
        guard !q.isEmpty else { return base }
        return base.filter { th in
            th.title.lowercased().contains(q)
                || th.messages.contains(where: { $0.content.lowercased().contains(q) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField(vm.isZh ? "搜索历史会话…" : "Search conversations…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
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
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))

            Button {
                vm.startFreshSidebarDraft()
                onDismiss()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(vm.isZh ? "回到当前页新草稿" : "New Draft for Current Page")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent.opacity(0.10)))
            }
            .buttonStyle(.plain)

            if filteredThreads.isEmpty {
                Text(vm.isZh ? "暂无历史会话" : "No saved conversations yet")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredThreads.prefix(24)) { th in
                            let selected = th.id == currentThreadId
                            let isCurrentTabCompanion = (th.anchorTabId != nil && th.anchorTabId == vm.activeTab?.id)
                            HStack(spacing: 6) {
                                Button {
                                    vm.selectSidebarThread(th.id)
                                    onDismiss()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: th.isPinned ? "pin.fill" : (isCurrentTabCompanion ? "doc.text" : "bubble.left"))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(selected || th.isPinned ? accent : Color.secondary)
                                            .frame(width: 14)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(th.title)
                                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                                .lineLimit(1)
                                            if isCurrentTabCompanion {
                                                Text(vm.isZh ? "当前页关联" : "Bound to this tab")
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(accent)
                                            }
                                        }
                                        Spacer(minLength: 4)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    vm.togglePinThread(th.id)
                                } label: {
                                    Image(systemName: th.isPinned ? "pin.slash" : "pin")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(vm.isZh ? "固定/取消跨页固定" : "Pin/unpin across tabs")

                                Button {
                                    vm.deleteChatThread(th.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? Color.primary.opacity(0.08) : Color.clear)
                            )
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
        }
        .padding(10)
        .frame(width: 280)
    }
}

private struct ArkoMentionPickerPopover: View {
    let vm: ArkoBrowserViewModel
    let webTabs: [ArkoTabRecord]
    @Binding var selectedMentions: [ArkoMentionChip]
    let onDismiss: () -> Void

    @State private var filterText: String = ""

    private func toggleOrAdd(_ chip: ArkoMentionChip) {
        if let idx = selectedMentions.firstIndex(where: {
            $0.kind == chip.kind && $0.tabId == chip.tabId && $0.spaceId == chip.spaceId && $0.toolId == chip.toolId
        }) {
            selectedMentions.remove(at: idx)
        } else if selectedMentions.count < 6 {
            selectedMentions.append(chip)
        }
        onDismiss()
    }

    var body: some View {
        let connected = vm.evaluatedConnectedTools.filter(\.isConnected)
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allWebTabs = vm.tabs.filter { !ArkoBrowserViewModel.isInternalURL($0.url) }
        let filteredTabs = q.isEmpty
            ? allWebTabs
            : allWebTabs.filter { $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q) }

        VStack(alignment: .leading, spacing: 4) {
            TextField(vm.isZh ? "筛选标签页 / 空间 / 工具…" : "Filter @tabs, spaces, tools…", text: $filterText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
                .padding(.bottom, 2)

            if q.isEmpty {
                mentionRow(
                    icon: "square.stack.3d.up",
                    title: vm.isZh ? "全部打开标签页 (\(webTabs.count))" : "All Open Tabs (\(webTabs.count))",
                    chip: ArkoMentionChip(kind: .allTabs, title: vm.isZh ? "全部标签" : "All Tabs")
                )
                mentionRow(
                    icon: "star.fill",
                    title: vm.isZh ? "收藏书签 (\(vm.bookmarks.count))" : "Bookmarks (\(vm.bookmarks.count))",
                    chip: ArkoMentionChip(kind: .bookmarks, title: vm.isZh ? "收藏书签" : "Bookmarks")
                )
                mentionRow(
                    icon: "clock.arrow.circlepath",
                    title: vm.isZh ? "浏览历史语义检索" : "Browsing History",
                    chip: ArkoMentionChip(kind: .history, title: vm.isZh ? "浏览历史" : "History")
                )

                ForEach(vm.spaces) { sp in
                    mentionRow(
                        icon: "rectangle.3.group",
                        title: "\(sp.iconEmoji) @\(sp.name) (\(vm.isZh ? "空间" : "Space"))",
                        chip: ArkoMentionChip(kind: .space, spaceId: sp.id, title: "\(sp.iconEmoji) \(sp.name)")
                    )
                }

                if !connected.isEmpty {
                    Divider().padding(.vertical, 2)
                    ForEach(connected.prefix(5)) { tool in
                        mentionRow(
                            icon: tool.spec.symbolName,
                            title: "\(tool.spec.name) (\(vm.isZh ? "已连接" : "Connected"))",
                            chip: ArkoMentionChip(
                                kind: .connectedTool,
                                toolId: tool.id,
                                title: tool.spec.name,
                                url: tool.spec.homeURL
                            )
                        )
                    }
                }
            }

            if !filteredTabs.isEmpty {
                Divider().padding(.vertical, 3)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredTabs.prefix(16)) { tab in
                            mentionRow(
                                icon: "globe",
                                title: tab.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: tab.url) : tab.title,
                                chip: ArkoMentionChip(
                                    kind: .tab,
                                    tabId: tab.id,
                                    title: String((tab.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: tab.url) : tab.title).prefix(20)),
                                    url: tab.url
                                )
                            )
                        }
                    }
                }
                .frame(maxHeight: 170)
            }
        }
        .padding(8)
        .frame(width: 268)
    }

    private func mentionRow(icon: String, title: String, chip: ArkoMentionChip) -> some View {
        let active = selectedMentions.contains(where: {
            $0.kind == chip.kind && $0.tabId == chip.tabId && $0.spaceId == chip.spaceId && $0.toolId == chip.toolId
        })
        return Button {
            toggleOrAdd(chip)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                Spacer()
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(active ? Color.primary.opacity(0.08) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ArkoSlashSkillPopupView: View {
    let vm: ArkoBrowserViewModel
    let skills: [ResolvedSlashSkillItem]
    let accent: Color
    let onSelect: (ResolvedSlashSkillItem) -> Void
    let onManageSkills: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(vm.isZh ? "Arko 快捷技能 (/Skills)" : "Arko Slash Skills")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(vm.isZh ? "Enter 执行" : "Enter Run")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary.opacity(0.7))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)

            ForEach(skills) { skill in
                Button {
                    onSelect(skill)
                } label: {
                    HStack(spacing: 7) {
                        Text(skill.icon)
                            .font(.system(size: 12))
                        Text(skill.command)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                        Text(skill.label)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary.opacity(0.88))
                            .lineLimit(1)
                        Spacer()
                        if !skill.isBuiltin {
                            Text(vm.isZh ? "自定义" : "Custom")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Divider().padding(.vertical, 2)

            Button(action: onManageSkills) {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(accent)
                    Text(vm.isZh ? "新建或管理自定义 / 技能…" : "Create or manage custom /skills…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(vm.effectiveIsDark ? Color(red: 0.14, green: 0.14, blue: 0.17) : Color.white)
                .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
        )
    }
}

private struct ArkoModelPickerPopover: View {
    @Bindable var vm: ArkoBrowserViewModel
    let onDismiss: () -> Void
    @State private var showBYOKSection: Bool = false

    private var localPresets: [(provider: ArkoAIProviderKind, models: [(id: String, labelZh: String, labelEn: String, badge: String)])] {
        [
            (.claudeLocal, [
                ("claude-default", "Claude 默认订阅", "Claude Subscription Default", "⚡️ Auto"),
                ("sonnet", "Claude Sonnet", "Claude Sonnet", "✨ Balanced"),
                ("opus", "Claude Opus", "Claude Opus", "🧠 Deep")
            ]),
            (.codexLocal, [
                ("codex-default", "Codex 默认订阅", "Codex Subscription Default", "⚡️ Auto"),
                ("gpt-5-codex", "GPT-5 Codex", "GPT-5 Codex", "💻 Code"),
                ("o4-mini", "Codex o4-mini", "Codex o4-mini", "💨 Fast")
            ]),
            (.grokLocal, [
                ("grok-default", "Grok 默认订阅", "Grok Subscription Default", "⚡️ Auto"),
                ("grok-build", "Grok Build", "Grok Build", "🚀 Build"),
                ("grok-4", "Grok 4", "Grok 4", "🧠 Deep")
            ]),
            (.geminiLocal, [
                ("gemini-default", "Gemini 默认订阅", "Gemini Subscription Default", "⚡️ Auto"),
                ("gemini-2.5-pro", "Gemini 2.5 Pro", "Gemini 2.5 Pro", "🧠 Deep"),
                ("gemini-2.5-flash", "Gemini 2.5 Flash", "Gemini 2.5 Flash", "💨 Fast")
            ]),
            (.cursorLocal, [
                ("cursor-default", "Cursor 默认订阅", "Cursor Subscription Default", "⚡️ Auto"),
                ("gpt-5", "GPT-5", "GPT-5", "💻 Code"),
                ("sonnet-4-thinking", "Sonnet 4 Thinking", "Sonnet 4 Thinking", "🧠 Deep")
            ])
        ]
    }

    private var byokPresets: [(provider: ArkoAIProviderKind, base: String, models: [(id: String, badge: String)])] {
        [
            (.ollama, "http://127.0.0.1:11434/v1", [
                ("qwen3:latest", "🏠 Local"),
                ("gemma3:12b", "🏠 Local")
            ]),
            (.openaiCompatible, "https://api.openai.com/v1", [
                ("gpt-4.1", "⚡ Fast"),
                ("gpt-4.1-mini", "💨 Light")
            ]),
            (.anthropic, "https://api.anthropic.com/v1", [
                ("claude-sonnet-4-5", "✨ API"),
                ("claude-opus-4-5", "🧠 API")
            ]),
            (.gemini, "https://generativelanguage.googleapis.com/v1beta", [
                ("gemini-2.5-pro", "🧠 API"),
                ("gemini-2.5-flash", "⚡ API")
            ])
        ]
    }

    private func isCLIInstalled(_ provider: ArkoAIProviderKind) -> Bool {
        let custom = vm.preferences.localCLIPaths[provider.rawValue] ?? ""
        return ArkoAIService.resolveLocalCLIExecutable(for: provider, customPath: custom) != nil
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 5) {
                Text(vm.isZh ? "本地订阅应用（免 API Key）" : "LOCAL SUBSCRIPTION APPS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.top, 2)

                ForEach(localPresets, id: \.provider) { group in
                    let installed = isCLIInstalled(group.provider)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(installed ? Color.green : Color.orange.opacity(0.75))
                            .frame(width: 5.5, height: 5.5)
                        Text(providerTitle(group.provider))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !installed {
                            Text(vm.isZh ? "未安装 CLI" : "Not found")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary.opacity(0.7))
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 3)

                    ForEach(group.models, id: \.id) { m in
                        let active = vm.preferences.aiProvider == group.provider && vm.preferences.aiModel == m.id
                        Button {
                            vm.preferences.aiProvider = group.provider
                            vm.preferences.aiModel = m.id
                            let snap = vm.preferences
                            Task { await vm.persistence.savePreferences(snap) }
                            onDismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Text(vm.isZh ? m.labelZh : m.labelEn)
                                    .font(.system(size: 12, weight: active ? .semibold : .regular))
                                Spacer()
                                Text(m.badge)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                if active {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(active ? Color.primary.opacity(0.08) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().padding(.vertical, 3)

                DisclosureGroup(
                    isExpanded: $showBYOKSection,
                    content: {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(byokPresets, id: \.provider) { group in
                                Text(providerTitle(group.provider))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.top, 3)

                                ForEach(group.models, id: \.id) { m in
                                    let active = vm.preferences.aiProvider == group.provider && vm.preferences.aiModel == m.id
                                    Button {
                                        vm.preferences.aiProvider = group.provider
                                        if group.provider == .ollama || vm.preferences.aiBaseURL.isEmpty {
                                            vm.preferences.aiBaseURL = group.base
                                        }
                                        vm.preferences.aiModel = m.id
                                        let snap = vm.preferences
                                        Task { await vm.persistence.savePreferences(snap) }
                                        onDismiss()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Text(m.id)
                                                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                            Spacer()
                                            Text(m.badge)
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                            if active {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 10, weight: .bold))
                                            }
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 4)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(active ? Color.primary.opacity(0.08) : Color.clear)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.top, 4)
                    },
                    label: {
                        Text(vm.isZh ? "自定义 API Key / Ollama 兜底" : "BYOK API Keys & Ollama")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                )
                .padding(.horizontal, 6)

                Divider().padding(.vertical, 2)
                Button {
                    onDismiss()
                    vm.settingsOpen = true
                    vm.onLayoutChangeRequested?(false, false)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11))
                        Text(vm.isZh ? "管理本地订阅授权与 AI 引擎…" : "Manage Local Subscriptions & AI…")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
            .padding(8)
        }
        .frame(width: 268)
        .frame(maxHeight: 430)
        .onAppear {
            showBYOKSection = !vm.preferences.aiProvider.isLocalSubscriptionApp
        }
    }

    private func providerTitle(_ p: ArkoAIProviderKind) -> String {
        switch p {
        case .claudeLocal: return "CLAUDE CODE"
        case .codexLocal: return "CODEX · CHATGPT"
        case .grokLocal: return "GROK"
        case .geminiLocal: return "GEMINI CLI"
        case .cursorLocal: return "CURSOR AGENT"
        case .openaiCompatible: return "OPENAI / COMPATIBLE"
        case .anthropic: return "ANTHROPIC API"
        case .gemini: return "GOOGLE GEMINI API"
        case .ollama: return "LOCAL OLLAMA"
        }
    }
}

