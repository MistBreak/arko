import AppKit
import Foundation
import ArkoBrowserCore

// MARK: - Unified Command Bar (`⌘T` / `⌘L`), Slash Skills, Reader View & Find-in-Page Controller

@MainActor
extension ArkoBrowserViewModel {
    static func stripDisplayProtocol(_ rawURL: String) -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isInternalURL(trimmed) else { return "" }
        let lower = trimmed.lowercased()
        var working = trimmed
        if lower.hasPrefix("https://") {
            working = String(trimmed.dropFirst("https://".count))
        } else if lower.hasPrefix("http://localhost")
            || lower.hasPrefix("http://127.0.0.1")
            || lower.hasPrefix("http://0.0.0.0") {
            working = String(trimmed.dropFirst("http://".count))
        }
        if working.hasSuffix("/") {
            let withoutTrailing = String(working.dropLast())
            if !withoutTrailing.contains("/") && !withoutTrailing.contains("?") && !withoutTrailing.contains("#") {
                working = withoutTrailing
            }
        }
        return working
    }

    var isCommandBarUnchangedInitialURL: Bool {
        !commandBarCreatesNewTab
            && !commandBarHasEdited
            && !commandBarDisplayInitialURL.isEmpty
            && commandBarQuery == commandBarDisplayInitialURL
    }

    func openCommandBar(forNewTab: Bool, anchorRect: NSRect? = nil) {
        commandBarCreatesNewTab = forNewTab
        if let anchorRect, anchorRect.width > 10 {
            omniboxAnchorRect = anchorRect
        }
        commandBarHasEdited = false
        commandBarForceSuggestions = false
        if forNewTab {
            commandBarInitialURL = ""
            commandBarDisplayInitialURL = ""
            commandBarQuery = ""
        } else if let cur = activeTab, !Self.isInternalURL(cur.url) {
            commandBarInitialURL = cur.url
            let display = Self.stripDisplayProtocol(cur.url)
            commandBarDisplayInitialURL = display
            commandBarQuery = display
        } else {
            commandBarInitialURL = ""
            commandBarDisplayInitialURL = ""
            commandBarQuery = ""
        }
        commandBarSelectedIndex = 0
        commandBarFocusTrigger &+= 1
        commandBarOpen = true
        // Eagerly prewarm a standby WebSurface on the next turn while the user types in `⌘T` / `⌘L`!
        DispatchQueue.main.async { [weak self] in
            self?.prewarmActiveSpaceSurfaceIfNeeded()
        }
    }

    func closeCommandBar(restoreWebFocus: Bool = true) {
        speculativePrerenderTask?.cancel()
        speculativePrerenderTask = nil
        if restoreWebFocus {
            // User explicitly dismissed `⌘T` / `⌘L` (e.g. Esc or click outside) without committing navigation
            surfaceBackend.cancelSpeculativePrerender()
        }
        guard commandBarOpen else { return }
        commandBarOpen = false
        commandBarForceSuggestions = false
        if restoreWebFocus, let surface = activeInteractiveSurface {
            onSurfaceFocusRequested?(surface)
        }
    }

    var commandBarSuggestions: [OmniboxSuggestionItem] {
        // Touch tracked `@Observable` dependencies first so SwiftUI stays subscribed cleanly
        let unchanged = isCommandBarUnchangedInitialURL
        let forced = commandBarForceSuggestions
        if unchanged && !forced {
            return []
        }
        let rawQuery = commandBarQuery
        _ = cachedOmniboxHistory
        _ = tabs
        _ = bookmarks
        let curTabId = activeTab?.id ?? ""
        let lang = isZh ? "zh" : "en"
        let eng = preferences.searchEngine
        let memoKey = "\(rawQuery)|\(unchanged ? 1 : 0)|\(forced ? 1 : 0)|\(curTabId)|\(lang)|\(eng)|\(omniboxHistoryGeneration)|\(workspace.tabsGeneration)|\(workspace.bookmarksGeneration)"
        if memoizedOmniboxKey == memoKey {
            return memoizedOmniboxSuggestions
        }
        let computed = computeCommandBarSuggestionsUncached(rawQuery: rawQuery, unchangedInitial: unchanged)
        memoizedOmniboxKey = memoKey
        memoizedOmniboxSuggestions = computed
        return computed
    }

    private func computeCommandBarSuggestionsUncached(
        rawQuery: String,
        unchangedInitial: Bool
    ) -> [OmniboxSuggestionItem] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [OmniboxSuggestionItem] = []
        var seenURLs = Set<String>()

        if q.isEmpty {
            if let cur = activeTab, !Self.isInternalURL(cur.url) {
                seenURLs.insert(cur.url)
            }
            let curActiveId = activeTab?.id
            let candidateTabs = tabs
                .filter { !Self.isInternalURL($0.url) && $0.id != curActiveId }
                .sorted { a, b in
                    let aTs = workspace.liveLastActiveMsByTabId[a.id] ?? a.lastActiveEpochMs
                    let bTs = workspace.liveLastActiveMsByTabId[b.id] ?? b.lastActiveEpochMs
                    if aTs != bTs { return aTs > bTs }
                    return a.sortOrder < b.sortOrder
                }

            for tab in candidateTabs.prefix(3) {
                let domain = Self.displayDomain(for: tab.url)
                items.append(
                    OmniboxSuggestionItem(
                        id: "switch-empty-\(tab.id)",
                        kind: .switchToTab(tabId: tab.id),
                        title: tab.title.isEmpty ? domain : tab.title,
                        subtitle: domain,
                        targetValue: tab.url,
                        iconSystemName: "arrow.right.circle.fill"
                    )
                )
                seenURLs.insert(tab.url)
            }

            var addedHistoryCount = 0
            for h in cachedOmniboxHistory where !seenURLs.contains(h.url) && !Self.isInternalURL(h.url) {
                let domain = Self.displayDomain(for: h.url)
                let cleanSub = domain.isEmpty ? Self.stripDisplayProtocol(h.url) : domain
                items.append(
                    OmniboxSuggestionItem(
                        id: "hist-\(h.url)",
                        kind: .history,
                        title: h.title.isEmpty ? cleanSub : h.title,
                        subtitle: cleanSub,
                        targetValue: h.url,
                        iconSystemName: "clock"
                    )
                )
                seenURLs.insert(h.url)
                addedHistoryCount += 1
                if addedHistoryCount >= 3 || items.count >= 6 { break }
            }

            if addedHistoryCount == 0 && items.count < 4 {
                for bm in bookmarks where !seenURLs.contains(bm.url) {
                    let domain = Self.displayDomain(for: bm.url)
                    let cleanSub = domain.isEmpty ? Self.stripDisplayProtocol(bm.url) : domain
                    items.append(
                        OmniboxSuggestionItem(
                            id: "bm-\(bm.id)",
                            kind: .bookmark,
                            title: bm.title.isEmpty ? cleanSub : bm.title,
                            subtitle: cleanSub,
                            targetValue: bm.url,
                            iconSystemName: "star"
                        )
                    )
                    seenURLs.insert(bm.url)
                    if items.count >= 5 { break }
                }
            }

            return Array(items.prefix(6))
        }

        let effectiveRawTarget = unchangedInitial ? commandBarInitialURL : q
        let decision = classifyOmniboxMemoized(effectiveRawTarget)
        switch decision.intent {
        case .directUrl, .internalRoute:
            items.append(
                OmniboxSuggestionItem(
                    id: "direct-\(q)",
                    kind: .directNavigate,
                    title: Self.stripDisplayProtocol(decision.normalizedTarget).isEmpty ? decision.normalizedTarget : q,
                    subtitle: isZh ? "打开网址 ↵" : "Open URL ↵",
                    targetValue: decision.normalizedTarget,
                    iconSystemName: "globe"
                )
            )
            seenURLs.insert(decision.normalizedTarget)
        case .diaAiPrompt:
            items.append(
                OmniboxSuggestionItem(
                    id: "ai-\(q)",
                    kind: .askArkoAI,
                    title: q,
                    subtitle: isZh ? "交给 Arko AI（挂载当前标签上下文）" : "Ask Arko AI with active tab context",
                    targetValue: q,
                    iconSystemName: "sparkles"
                )
            )
        case .webSearch:
            items.append(
                OmniboxSuggestionItem(
                    id: "search-\(q)",
                    kind: .webSearch,
                    title: q,
                    subtitle: isZh ? "使用 \(preferences.searchEngine.capitalized) 搜索网页 ↵" : "Search web with \(preferences.searchEngine.capitalized) ↵",
                    targetValue: decision.normalizedTarget,
                    iconSystemName: "magnifyingglass"
                )
            )
            seenURLs.insert(decision.normalizedTarget)
            items.append(
                OmniboxSuggestionItem(
                    id: "ask-alt-\(q)",
                    kind: .askArkoAI,
                    title: isZh ? "向 AI 提问：「\(q)」" : "Ask Arko AI: \"\(q)\"",
                    subtitle: isZh ? "基于打开标签页即时流式回答" : "Stream answer grounded in open tabs",
                    targetValue: "? \(q)",
                    iconSystemName: "sparkles"
                )
            )
        case .blockedUnsafeScheme:
            break
        }

        let lowerQ = q.lowercased()
        if q.hasPrefix("/") {
            let allSkills = ResolvedSlashSkillItem.allSkills(custom: preferences.customSlashSkills, isZh: isZh)
            for skill in allSkills where skill.command.lowercased().hasPrefix(lowerQ) || skill.label.lowercased().contains(lowerQ.dropFirst()) {
                items.append(
                    OmniboxSuggestionItem(
                        id: "slash-\(skill.id)",
                        kind: .slashSkill(command: skill.command),
                        title: "\(skill.command) — \(skill.label)",
                        subtitle: skill.subtitle,
                        targetValue: skill.command,
                        iconSystemName: "wand.and.stars"
                    )
                )
            }
        }

        let cmdCatalog: [(id: String, titleZh: String, titleEn: String, keywords: [String], icon: String)] = [
            ("toggle-split", "切换并排分屏视图 (Split View)", "Toggle Split View", ["split", "分屏", "并排"], "rectangle.split.2x1"),
            ("clear-today", "清理当前空间今日临时标签", "Clear Today Tabs", ["clear", "today", "清理", "归档"], "sparkles"),
            ("reader", "进入沉浸阅读器模式 (Reader View)", "Toggle Reader View", ["reader", "阅读"], "doc.text.magnifyingglass"),
            ("copy-url", "复制当前网页链接 (⇧⌘C)", "Copy Current URL", ["copy url", "复制链接"], "link"),
            ("open-boost", "定制当前网站外观 (Site Boost)", "Customize Site Boost", ["boost", "css", "zap", "样式"], "paintbrush.pointed"),
            ("hibernate-bg", "休眠后台闲置标签释放内存", "Hibernate Background Tabs", ["sleep", "hibernate", "memory", "休眠", "内存"], "moon.zzz"),
            ("open-archive", "打开自动归档与历史资料库", "Open Archive & Library", ["archive", "library", "归档", "历史"], "archivebox"),
            ("open-settings", "打开浏览器设置中心", "Open Arko Settings", ["settings", "preferences", "设置"], "gearshape")
        ]
        for c in cmdCatalog where c.keywords.contains(where: { lowerQ.contains($0) }) {
            items.append(
                OmniboxSuggestionItem(
                    id: "wscmd-\(c.id)",
                    kind: .workspaceCommand(actionId: c.id),
                    title: isZh ? c.titleZh : c.titleEn,
                    subtitle: isZh ? "Arko 空间与浏览器快捷指令" : "Arko Workspace Action",
                    targetValue: c.id,
                    iconSystemName: c.icon
                )
            )
        }
        for sp in spaces where sp.name.lowercased().contains(lowerQ) && sp.id != activeSpace.id {
            items.append(
                OmniboxSuggestionItem(
                    id: "wsspace-\(sp.id)",
                    kind: .workspaceCommand(actionId: "switch-space:\(sp.id)"),
                    title: isZh ? "切换到空间：\(sp.iconEmoji) \(sp.name)" : "Switch to Space: \(sp.iconEmoji) \(sp.name)",
                    subtitle: "Arko Space",
                    targetValue: sp.id,
                    iconSystemName: "arrow.triangle.swap"
                )
            )
        }

        let skipTabId = activeTab?.id
        for tab in tabs where !Self.isInternalURL(tab.url) && tab.id != skipTabId {
            if items.count >= 6 { break }
            // Zero-allocation case-insensitive search (eliminates thousands of `.lowercased()` heap String copies per keystroke!)
            if tab.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil ||
                tab.url.range(of: q, options: [.caseInsensitive]) != nil {
                let domain = Self.displayDomain(for: tab.url)
                items.append(
                    OmniboxSuggestionItem(
                        id: "switch-\(tab.id)",
                        kind: .switchToTab(tabId: tab.id),
                        title: tab.title.isEmpty ? domain : tab.title,
                        subtitle: domain,
                        targetValue: tab.url,
                        iconSystemName: "arrow.right.circle.fill"
                    )
                )
            }
        }

        if items.count < 6 {
            for bm in bookmarks where !seenURLs.contains(bm.url) {
                if items.count >= 6 { break }
                if bm.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil ||
                    bm.url.range(of: q, options: [.caseInsensitive]) != nil {
                    let domain = Self.displayDomain(for: bm.url)
                    let cleanSub = domain.isEmpty ? Self.stripDisplayProtocol(bm.url) : domain
                    items.append(
                        OmniboxSuggestionItem(
                            id: "bm-q-\(bm.id)",
                            kind: .bookmark,
                            title: bm.title.isEmpty ? cleanSub : bm.title,
                            subtitle: cleanSub,
                            targetValue: bm.url,
                            iconSystemName: "star"
                        )
                    )
                    seenURLs.insert(bm.url)
                }
            }
        }

        if items.count < 6 {
            for h in cachedOmniboxHistory where !seenURLs.contains(h.url) {
                if items.count >= 6 { break }
                if h.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil ||
                    h.url.range(of: q, options: [.caseInsensitive]) != nil {
                    let domain = Self.displayDomain(for: h.url)
                    let cleanSub = domain.isEmpty ? Self.stripDisplayProtocol(h.url) : domain
                    items.append(
                        OmniboxSuggestionItem(
                            id: "h-\(h.url)",
                            kind: .history,
                            title: h.title.isEmpty ? cleanSub : h.title,
                            subtitle: cleanSub,
                            targetValue: h.url,
                            iconSystemName: "clock"
                        )
                    )
                    seenURLs.insert(h.url)
                }
            }
        }
        return Array(items.prefix(6))
    }

    func executeCommandBarSelection(_ explicitItem: OmniboxSuggestionItem? = nil, openInSplit: Bool = false) {
        let wasUnchangedInitial = isCommandBarUnchangedInitialURL
        let preservedInitialURL = commandBarInitialURL
        let list = commandBarSuggestions
        let chosen = explicitItem ?? (list.indices.contains(commandBarSelectedIndex) ? list[commandBarSelectedIndex] : nil)
        let raw = (wasUnchangedInitial && explicitItem == nil && !preservedInitialURL.isEmpty)
            ? preservedInitialURL
            : commandBarQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        closeCommandBar(restoreWebFocus: false)
        // Guarantee any unconsumed speculative prerender surface (if user selected a non-matching row or AI skill)
        // is cleaned up at the end of command execution!
        defer { surfaceBackend.cancelSpeculativePrerender() }

        if explicitItem == nil && runSlashSkillIfLocal(raw) {
            return
        }

        if let chosen {
            switch chosen.kind {
            case .switchToTab(let tabId):
                if openInSplit {
                    toggleSplitView(with: tabId)
                } else {
                    selectTab(tabId)
                }
                return
            case .askArkoAI, .slashSkill:
                let cleanedTarget = chosen.targetValue.hasPrefix("?")
                    ? String(chosen.targetValue.dropFirst()).trimmingCharacters(in: .whitespaces)
                    : chosen.targetValue
                if runSlashSkillIfLocal(cleanedTarget) {
                    return
                }
                let resolved = resolveSkillInvocation(cleanedTarget)
                var autoMentions: [ArkoMentionChip] = []
                if resolved.contextScope == "all-tabs" {
                    autoMentions.append(ArkoMentionChip(kind: .allTabs, title: isZh ? "全部打开标签页" : "All Open Tabs"))
                }
                let includeActive = (resolved.contextScope != "none")
                if commandBarCreatesNewTab {
                    let thread = createNewChatThread(isPinned: true)
                    let chatTab = createTab(url: "arko://chat/\(thread.id)", tier: .today, activate: !openInSplit)
                    if openInSplit {
                        toggleSplitView(with: chatTab.id)
                    }
                    sendChatPrompt(resolved.expandedPrompt, threadId: thread.id, includeActiveTab: includeActive, mentions: autoMentions)
                } else {
                    setAISidebarOpen(true)
                    sendChatPrompt(resolved.expandedPrompt, includeActiveTab: includeActive, mentions: autoMentions)
                }
                return
            case .workspaceCommand(let actionId):
                executeOmniboxWorkspaceCommand(actionId)
                return
            case .directNavigate, .webSearch, .bookmark, .history:
                if openInSplit {
                    let created = createTab(url: chosen.targetValue, tier: .today, activate: false)
                    toggleSplitView(with: created.id)
                } else if commandBarCreatesNewTab,
                          let cur = activeTab,
                          cur.url != "arko://newtab" {
                    _ = createTab(url: chosen.targetValue)
                } else {
                    navigateActiveOrTargetTab(input: chosen.targetValue)
                }
                return
            }
        }

        guard !raw.isEmpty else { return }
        if openInSplit {
            let created = createTab(url: raw, tier: .today, activate: false)
            toggleSplitView(with: created.id)
        } else if commandBarCreatesNewTab, let cur = activeTab, cur.url != "arko://newtab" {
            _ = createTab(url: raw)
        } else {
            navigateActiveOrTargetTab(input: raw)
        }
    }

    func executeOmniboxWorkspaceCommand(_ actionId: String) {
        switch actionId {
        case "toggle-split": toggleSplitView()
        case "clear-today": clearTodayTabs()
        case "reader": toggleReaderView()
        case "copy-url": copyCurrentPageURL()
        case "hibernate-bg": workspace.hibernateIdleBackgroundTabs(underMemoryPressure: true)
        case "open-boost": siteBoostPopoverOpen = true
        case "open-settings":
            settingsOpen = true
            onLayoutChangeRequested?(false, false)
        case "open-archive":
            libraryOpen = true
            onLayoutChangeRequested?(false, false)
        default:
            if actionId.hasPrefix("switch-space:") {
                let spId = String(actionId.dropFirst("switch-space:".count))
                switchSpace(to: spId)
            }
        }
    }

    /// Runs zero-token local skills (`/organize`, `/markdown`, `/screenshot`) immediately when invoked.
    func runSlashSkillIfLocal(_ rawInput: String) -> Bool {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return false }
        let cmdToken = String(trimmed.split(separator: " ").first ?? "").lowercased()
        let all = ResolvedSlashSkillItem.allSkills(custom: preferences.customSlashSkills, isZh: isZh)
        guard let matched = all.first(where: { $0.command.lowercased() == cmdToken }) else { return false }

        switch matched.executionKind {
        case "organize-tabs":
            organizeOpenTabsIntoTopicFolders()
            return true
        case "local-markdown":
            extractActivePageMarkdownToClipboard()
            return true
        case "local-screenshot":
            captureActivePageScreenshot()
            return true
        default:
            return false
        }
    }

    func expandCustomOrBuiltinSkillPrompt(_ rawInput: String) -> String {
        resolveSkillInvocation(rawInput).expandedPrompt
    }

    func resolveSkillInvocation(_ rawInput: String) -> (expandedPrompt: String, contextScope: String?) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return (trimmed, nil) }
        let parts = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parts.first else { return (trimmed, nil) }
        let cmd = String(first).lowercased()
        let extraArg = parts.count > 1 ? String(parts[1]) : ""
        let all = ResolvedSlashSkillItem.allSkills(custom: preferences.customSlashSkills, isZh: isZh)
        guard let matched = all.first(where: { $0.command.lowercased() == cmd }),
              !matched.promptTemplate.isEmpty
        else {
            return (trimmed, nil)
        }
        let expanded: String
        if matched.promptTemplate.contains("{{input}}") {
            expanded = matched.promptTemplate.replacingOccurrences(of: "{{input}}", with: extraArg.isEmpty ? (isZh ? "全篇核心内容" : "Full page") : extraArg)
        } else {
            expanded = extraArg.isEmpty ? matched.promptTemplate : "\(matched.promptTemplate)\n\n\(extraArg)"
        }
        return (expanded, matched.contextScope)
    }

    func parseInlineMentions(from prompt: String) -> [ArkoMentionChip] {
        guard prompt.contains("@") else { return [] }
        var out: [ArkoMentionChip] = []
        let tokens = prompt.components(separatedBy: .whitespacesAndNewlines).filter { $0.hasPrefix("@") && $0.count > 1 }
        for rawTok in tokens {
            let kw = String(rawTok.dropFirst()).trimmingCharacters(in: .punctuationCharacters).lowercased()
            guard !kw.isEmpty else { continue }
            if kw == "all" || kw == "tabs" || kw == "open-tabs" {
                out.append(ArkoMentionChip(kind: .allTabs, title: isZh ? "全部标签" : "All Tabs"))
            } else if kw == "history" {
                out.append(ArkoMentionChip(kind: .history, title: isZh ? "浏览历史" : "History"))
            } else if kw == "bookmarks" {
                out.append(ArkoMentionChip(kind: .bookmarks, title: isZh ? "收藏书签" : "Bookmarks"))
            } else if let sp = spaces.first(where: { $0.name.lowercased() == kw }) {
                out.append(ArkoMentionChip(kind: .space, spaceId: sp.id, title: "\(sp.iconEmoji) \(sp.name)"))
            } else if let tab = tabs.first(where: {
                !Self.isInternalURL($0.url) &&
                ($0.title.lowercased().contains(kw) || Self.displayDomain(for: $0.url).lowercased().contains(kw))
            }) {
                out.append(ArkoMentionChip(kind: .tab, tabId: tab.id, title: tab.title, url: tab.url))
            }
        }
        return out
    }

    func captureActivePageScreenshot() {
        let targetTab = activeSplitView.enabled
            ? (activeSplitView.activePane == "right" ? rightSplitTab : leftSplitTab) ?? activeTab
            : activeTab
        guard let tab = targetTab,
              !Self.isInternalURL(tab.url),
              let surface = surfacesByTabId[tab.id]
        else {
            showToast(isZh ? "请先打开一个网页标签页再截图" : "Open a web tab first to capture screenshot")
            return
        }
        Task { @MainActor in
            guard let pngData = await surface.captureViewportPNG(),
                  let img = NSImage(data: pngData)
            else {
                self.showToast(self.isZh ? "未能捕获当前页面视图" : "Could not capture viewport image")
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([img])

            let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let stamp = Int(Date().timeIntervalSince1970)
            let outURL = downloadsDir.appendingPathComponent("Arko-Screenshot-\(stamp).png")
            try? pngData.write(to: outURL)
            self.showToast(self.isZh ? "📸 已截图复制到剪贴板并保存至下载目录" : "📸 Captured screenshot to clipboard & Downloads")
        }
    }

    func toggleReaderView() {
        if readerPayload != nil {
            readerPayload = nil
            return
        }
        guard let tab = activeTab, let surface = surfacesByTabId[tab.id] else {
            showToast(isZh ? "当前页面不支持沉浸阅读模式" : "Reader View unavailable on this page")
            return
        }
        Task { @MainActor in
            if let extracted = await surface.extractReaderArticle() {
                self.readerPayload = extracted
                self.onLayoutChangeRequested?(false, false)
            } else {
                self.showToast(self.isZh ? "未检测到足够正文内容进入阅读视图" : "Could not extract article content")
            }
        }
    }

    func openFindBar() {
        findBarOpen = true
        findFocusGeneration &+= 1
        onLayoutChangeRequested?(false, false)
    }

    func runFindInPage(forward: Bool = true) {
        guard let surface = activeInteractiveSurface else { return }
        let q = findQuery
        Task { @MainActor in
            let res = await surface.findInPageDetailed(q, forward: forward)
            self.findMatched = q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : res.found
            self.findMatchCount = res.matchCount
            self.findActiveOrdinal = res.activeOrdinal
        }
    }

    func closeFindBar() {
        findBarOpen = false
        findMatched = nil
        findMatchCount = 0
        findActiveOrdinal = 0
        peekSurfaceHandle?.clearFindSelection()
        activeInteractiveSurface?.clearFindSelection()
        if let tab = activeTab {
            surfacesByTabId[tab.id]?.clearFindSelection()
        }
        onLayoutChangeRequested?(false, false)
    }

    func extractActivePageMarkdownToClipboard() {
        guard let tab = activeTab, !Self.isInternalURL(tab.url), let surface = surfacesByTabId[tab.id] else {
            showToast(isZh ? "请先打开一个网页标签页" : "Open a web page first")
            return
        }
        Task { @MainActor in
            if let reader = await surface.extractReaderArticle() {
                let md = "# \(reader.title)\n\n> Source: \(reader.url)\n\n\(reader.content)"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(md, forType: .string)
                self.showToast(self.isZh ? "📄 已提取网页干净 Markdown 到剪贴板" : "📄 Copied clean page Markdown")
            } else {
                let sem = await surface.captureSemanticData()
                let md = "# \(tab.title)\n\n> Source: \(tab.url)\n\n\(sem.excerpt)"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(md, forType: .string)
                self.showToast(self.isZh ? "📄 已复制网页正文摘要到剪贴板" : "📄 Copied page content to clipboard")
            }
        }
    }

    func organizeOpenTabsIntoTopicFolders() {
        let ungrouped = activeSpaceTabs.filter { !Self.isInternalURL($0.url) && $0.folderId == nil && $0.tier != .favorites }
        guard ungrouped.count >= 2 else {
            showToast(isZh ? "至少需要 2 个未分组网页标签才可整理" : "Need at least 2 ungrouped web tabs")
            return
        }
        var byHost: [String: [ArkoTabRecord]] = [:]
        for tab in ungrouped {
            let domain = Self.displayDomain(for: tab.url)
            let parts = domain.split(separator: ".")
            let key = parts.count >= 2 ? String(parts[parts.count - 2]).capitalized : domain.capitalized
            byHost[key, default: []].append(tab)
        }
        let palette = preferences.layoutMode == .vertical
            ? ["#6366F1"]
            : ["#6366F1", "#10B981", "#F59E0B", "#EC4899", "#0EA5E9"]
        let spId = activeSpace.id
        var localFolders = folders
        var createdFolders: [ArkoTabFolderRecord] = []
        var nextOrder = (localFolders.filter { $0.spaceId == spId }.map(\.sortOrder).max() ?? -1) + 1
        var targetFolderByTabId: [String: String] = [:]

        for (idx, entry) in byHost.sorted(by: { $0.value.count > $1.value.count }).enumerated() {
            let folderTitle = entry.value.count > 1 ? entry.key : (isZh ? "阅读与参考" : "Reading")
            let existingFolder = localFolders.first(where: { $0.spaceId == spId && $0.title == folderTitle })
            let folderId: String
            if let existingFolder {
                folderId = existingFolder.id
            } else {
                let folder = ArkoTabFolderRecord(
                    spaceId: spId,
                    title: folderTitle,
                    colorHex: palette[idx % palette.count],
                    sortOrder: nextOrder
                )
                nextOrder += 1
                localFolders.append(folder)
                createdFolders.append(folder)
                folderId = folder.id
            }
            for t in entry.value {
                targetFolderByTabId[t.id] = folderId
            }
        }

        if !createdFolders.isEmpty {
            folders = localFolders
        }
        var localTabs = tabs
        var changedTabs: [ArkoTabRecord] = []
        changedTabs.reserveCapacity(targetFolderByTabId.count)
        for i in localTabs.indices {
            if let fid = targetFolderByTabId[localTabs[i].id] {
                localTabs[i].folderId = fid
                if localTabs[i].tier == .favorites {
                    localTabs[i].tier = .pinned
                }
                changedTabs.append(localTabs[i])
            }
        }
        if !changedTabs.isEmpty {
            tabs = localTabs
        }

        let createdCount = createdFolders.count
        Task {
            if !createdFolders.isEmpty {
                await persistence.upsertTabFoldersBatch(createdFolders)
            }
            if !changedTabs.isEmpty {
                await persistence.upsertTabsBatch(changedTabs)
            }
        }
        showToast(isZh ? "🗂️ 已按主题归档整理标签页" : "🗂️ Organized tabs into \(max(1, createdCount)) topic folder(s)")
    }
}
