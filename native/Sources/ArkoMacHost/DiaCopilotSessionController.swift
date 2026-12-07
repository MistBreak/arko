import AppKit
import Foundation
import QuartzCore
import ArkoBrowserCore

// MARK: - Dia Native AI Streaming, Closed-Loop ReAct Agent, Selection Insight & `⌘J` Inline Write Controller

@MainActor
extension ArkoBrowserViewModel {
    func syncSidebarThreadAffinityOnNavigation(targetTab: ArkoTabRecord?) {
        quickSelectionHUD = nil
        forceBlankDraft = false
        if let curId = activeThreadId,
           let cur = chatThreads.first(where: { $0.id == curId }),
           cur.isPinned,
           (cur.spaceId == nil || cur.spaceId == activeSpace.id) {
            return
        }
        activeThreadId = nil
    }

    func startFreshSidebarDraft() {
        stopStreamingChat()
        activeThreadId = nil
        forceBlankDraft = true
    }

    func selectSidebarThread(_ threadId: String) {
        forceBlankDraft = false
        activeThreadId = threadId
    }

    func togglePinThread(_ threadId: String) {
        guard let idx = chatThreads.firstIndex(where: { $0.id == threadId }) else { return }
        chatThreads[idx].isPinned.toggle()
        if chatThreads[idx].isPinned {
            activeThreadId = threadId
            showToast(isZh ? "📌 已固定为跨标签页课题会话" : "📌 Pinned conversation across tabs")
        } else {
            showToast(isZh ? "已恢复为随页伴生会话" : "Restored to page-companion mode")
        }
        let updated = chatThreads[idx]
        Task { await persistence.upsertChatThread(updated) }
    }

    func deleteChatThread(_ threadId: String) {
        if activeThreadId == threadId {
            stopStreamingChat()
            activeThreadId = nil
        }
        chatThreads.removeAll { $0.id == threadId }
        Task { await persistence.deleteChatThread(id: threadId) }

        let chatURL = "arko://chat/\(threadId)"
        let matchingTabIds = tabs.filter { $0.url == chatURL }.map(\.id)
        for tid in matchingTabIds {
            closeTab(tid)
        }
        forceBlankDraft = true
        showToast(isZh ? "已删除对话" : "Deleted conversation")
    }

    func popOutThreadToTab(_ threadId: String? = nil) {
        let resolved: DiaChatThreadRecord
        if let tid = threadId ?? currentSidebarThread?.id,
           let hit = chatThreads.first(where: { $0.id == tid }) {
            resolved = hit
        } else {
            resolved = createNewChatThread()
        }
        let chatURL = "arko://chat/\(resolved.id)"
        if let existing = activeSpaceTabs.first(where: { $0.url == chatURL }) {
            selectTab(existing.id)
        } else if let cur = activeTab, cur.url == "arko://newtab", cur.tier == .today {
            navigateActiveOrTargetTab(input: chatURL, targetTabId: cur.id)
        } else {
            _ = insertAndActivateTab(url: chatURL, title: resolved.title, tier: .today, spaceId: activeSpace.id, activate: true)
        }
        if preferences.aiSidebarOpen {
            preferences.aiSidebarOpen = false
            let snap = preferences
            Task { await persistence.savePreferences(snap) }
            onLayoutChangeRequested?(true, true)
        }
    }

    func dockChatTabToSidebar(threadId: String) {
        forceBlankDraft = false
        activeThreadId = threadId
        let chatURL = "arko://chat/\(threadId)"
        if let hitTab = activeSpaceTabs.first(where: { $0.url == chatURL }) {
            if activeSpaceTabs.count > 1 {
                closeTab(hitTab.id)
            } else {
                navigateActiveOrTargetTab(input: "arko://newtab", targetTabId: hitTab.id)
            }
        }
        if !preferences.aiSidebarOpen {
            preferences.aiSidebarOpen = true
            let snap = preferences
            Task { await persistence.savePreferences(snap) }
            onLayoutChangeRequested?(true, true)
        }
    }

    func exportThreadMarkdown(_ thread: DiaChatThreadRecord) {
        guard !thread.messages.isEmpty else { return }
        var lines: [String] = [
            "# \(thread.title)",
            ""
        ]
        for msg in thread.messages {
            if msg.role == "user" {
                lines.append("## \(isZh ? "提问" : "Prompt")")
                if let q = msg.quotedText, !q.isEmpty {
                    lines.append("> \(q.replacingOccurrences(of: "\n", with: "\n> "))\n")
                }
                lines.append(msg.content)
                lines.append("")
            } else {
                lines.append("## Arko (\(msg.modelLabel ?? preferences.aiModel))")
                lines.append(msg.content)
                lines.append("")
            }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        showToast(isZh ? "📋 已导出完整对话 Markdown 到剪贴板" : "📋 Exported Markdown to clipboard")
    }

    func switchOrOpenReferencedTab(tabId: String?, url: String, openInSplit: Bool = false) {
        if let tabId, tabs.contains(where: { $0.id == tabId }) {
            if openInSplit {
                toggleSplitView(with: tabId)
            } else {
                selectTab(tabId)
            }
            return
        }
        if let hit = activeSpaceTabs.first(where: { $0.url == url }) {
            if openInSplit {
                toggleSplitView(with: hit.id)
            } else {
                selectTab(hit.id)
            }
            return
        }
        let created = createTab(url: url, tier: .today, activate: !openInSplit)
        if openInSplit {
            toggleSplitView(with: created.id)
        }
    }

    func jumpToCitedTabTitle(_ query: String) {
        let q = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let hit = activeSpaceTabs.first(where: {
            $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q)
        }) {
            selectTab(hit.id)
        }
    }

    func insertAssistantTextIntoActivePage(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let targetTab = activeSplitView.enabled
            ? (activeSplitView.activePane == "right" ? rightSplitTab : leftSplitTab) ?? activeTab
            : activeTab
        guard let tab = targetTab, let surface = surfacesByTabId[tab.id] else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cleaned, forType: .string)
            showToast(isZh ? "已复制到剪贴板，按 ⌘V 粘贴" : "Copied — press ⌘V to paste")
            return
        }
        Task { @MainActor in
            let ok = await surface.applyInlineText(cleaned, mode: "replace-or-insert")
            if ok {
                self.showToast(self.isZh ? "✓ 已填入网页当前输入框" : "✓ Inserted into webpage field")
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cleaned, forType: .string)
                self.showToast(self.isZh ? "未检测到聚焦输入框，已复制供 ⌘V 粘贴" : "No focused input — copied for ⌘V")
            }
        }
    }

    @discardableResult
    func createNewChatThread(
        initialPrompt: String? = nil,
        anchorTabId: String? = nil,
        isPinned: Bool = false
    ) -> DiaChatThreadRecord {
        let title = initialPrompt.map { String($0.prefix(34)) } ?? (isZh ? "新对话" : "New Chat")
        let resolvedAnchor: String?
        if let anchorTabId {
            resolvedAnchor = anchorTabId
        } else if !isPinned, let cur = activeTab, !Self.isInternalURL(cur.url) {
            resolvedAnchor = cur.id
        } else {
            resolvedAnchor = nil
        }
        let thread = DiaChatThreadRecord(
            spaceId: activeSpace.id,
            anchorTabId: resolvedAnchor,
            isPinned: isPinned,
            title: title
        )
        chatThreads.insert(thread, at: 0)
        forceBlankDraft = false
        activeThreadId = thread.id
        Task { await persistence.upsertChatThread(thread) }
        if let initialPrompt, !initialPrompt.isEmpty {
            sendChatPrompt(initialPrompt, threadId: thread.id, includeActiveTab: true)
        }
        return thread
    }

    func regenerateLastReply(threadId: String) {
        guard let tIdx = chatThreads.firstIndex(where: { $0.id == threadId }),
              !chatThreads[tIdx].messages.isEmpty
        else { return }
        stopStreamingChat()
        while let last = chatThreads[tIdx].messages.last, last.role == "assistant" {
            chatThreads[tIdx].messages.removeLast()
        }
        guard let lastUser = chatThreads[tIdx].messages.popLast(), lastUser.role == "user" else {
            let snap = chatThreads[tIdx]
            Task { await persistence.upsertChatThread(snap) }
            return
        }
        let snap = chatThreads[tIdx]
        Task { await persistence.upsertChatThread(snap) }
        if let q = lastUser.quotedText, !q.isEmpty {
            quotedSelectionText = q
        }
        sendChatPrompt(
            lastUser.content,
            threadId: threadId,
            includeActiveTab: preferences.includeActiveTabByDefault,
            mentions: lastUser.mentions,
            mode: lastUser.mode
        )
    }

    func sendChatPrompt(
        _ rawPrompt: String,
        threadId explicitThreadId: String? = nil,
        includeActiveTab: Bool = true,
        includeAllTabs: Bool = false,
        mentions: [DiaMentionChip] = [],
        mode explicitMode: DiaAssistantIntentMode? = nil
    ) {
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let capturedQuote = quotedSelectionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !capturedQuote.isEmpty else { return }

        let effectivePrompt = trimmed.isEmpty
            ? (isZh ? "请结合当前页面语境解读这段选中内容：" : "Explain this selected passage in context:")
            : trimmed
        let resolvedMode = explicitMode ?? sidebarIntentMode

        streamingTask?.cancel()
        isStreamingChat = true
        isAgentOperatingPage = (resolvedMode == .agent)

        var resolvedMentions = mentions
        for inlineChip in parseInlineMentions(from: effectivePrompt) {
            if !resolvedMentions.contains(where: {
                $0.kind == inlineChip.kind && $0.tabId == inlineChip.tabId && $0.spaceId == inlineChip.spaceId
            }) {
                resolvedMentions.append(inlineChip)
            }
        }
        if includeAllTabs && !resolvedMentions.contains(where: { $0.kind == .allTabs }) {
            resolvedMentions.append(DiaMentionChip(kind: .allTabs, title: isZh ? "全部打开标签" : "All Open Tabs"))
        }

        if effectivePrompt.lowercased().hasPrefix("/remember ") || effectivePrompt.hasPrefix("记住：") || effectivePrompt.hasPrefix("记住:") {
            let memBody = effectivePrompt
                .replacingOccurrences(of: "^(/remember\\s+|记住[：:]\\s*)", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !memBody.isEmpty {
                saveMemoryQuick(memBody)
                isStreamingChat = false
                isAgentOperatingPage = false
                return
            }
        }

        let hasCrossTabMentions = resolvedMentions.contains(where: { $0.kind == .allTabs || $0.kind == .history })
            || resolvedMentions.filter({ $0.kind == .tab }).count > 1

        let targetThreadId: String
        if let explicitThreadId, chatThreads.contains(where: { $0.id == explicitThreadId }) {
            targetThreadId = explicitThreadId
        } else if let existing = currentSidebarThread {
            targetThreadId = existing.id
        } else {
            let anchorId = (!hasCrossTabMentions && activeTab.map({ !Self.isInternalURL($0.url) }) == true) ? activeTab?.id : nil
            let created = DiaChatThreadRecord(
                spaceId: activeSpace.id,
                anchorTabId: anchorId,
                isPinned: hasCrossTabMentions,
                title: String(effectivePrompt.prefix(36))
            )
            chatThreads.insert(created, at: 0)
            targetThreadId = created.id
        }

        forceBlankDraft = false
        activeThreadId = targetThreadId
        guard let tIdx = chatThreads.firstIndex(where: { $0.id == targetThreadId }) else {
            isStreamingChat = false
            isAgentOperatingPage = false
            return
        }

        if hasCrossTabMentions {
            chatThreads[tIdx].isPinned = true
        }

        let priorTurns = chatThreads[tIdx].messages
        quotedSelectionText = ""
        quotedTabTitle = ""

        let userMsg = DiaThreadMessageRecord(
            role: "user",
            content: effectivePrompt,
            quotedText: capturedQuote.isEmpty ? nil : capturedQuote,
            mentions: resolvedMentions,
            mode: resolvedMode
        )
        let assistantMsgId = "msg-\(UUID().uuidString.lowercased())"
        let initialTrace = DiaTraceStep(
            label: isZh ? "正在读取内核级 AXTree 语义快照…" : "Reading kernel AXTree semantic context…",
            status: .running
        )
        let assistantPlaceholder = DiaThreadMessageRecord(
            id: assistantMsgId,
            role: "assistant",
            content: "",
            traceSteps: [initialTrace],
            modelLabel: humanModelLabel(),
            mode: resolvedMode
        )

        if chatThreads[tIdx].messages.isEmpty {
            chatThreads[tIdx].title = String(effectivePrompt.prefix(36))
            syncOpenChatTabTitle(for: chatThreads[tIdx])
        }
        chatThreads[tIdx].messages.append(userMsg)
        chatThreads[tIdx].messages.append(assistantPlaceholder)
        chatThreads[tIdx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        let savedThread = chatThreads[tIdx]
        Task { await persistence.upsertChatThread(savedThread) }

        let aiSettings = makeCurrentAISettings()
        let includeHist = resolvedMentions.contains(where: { $0.kind == .history })
        let includeBms = resolvedMentions.contains(where: { $0.kind == .bookmarks })
        let explicitTabIds = resolvedMentions.compactMap { $0.kind == .tab ? $0.tabId : nil }
        let mentionedSpaceIds = Set(resolvedMentions.compactMap { $0.kind == .space ? $0.spaceId : nil })
        let spaceMatchedTabIds = tabs
            .filter { mentionedSpaceIds.contains($0.spaceId) && !Self.isInternalURL($0.url) }
            .map(\.id)
        var tablessToolFallbackURLs: [(title: String, url: String)] = []
        let toolMatchedTabIds: [String] = resolvedMentions.compactMap { m -> [String]? in
            guard m.kind == .connectedTool,
                  let tid = m.toolId,
                  let spec = ArkoConnectedToolsService.allSpecs.first(where: { $0.id == tid })
            else { return nil }
            let matched = tabs
                .filter { tab in spec.hostKeywords.contains(where: { tab.url.lowercased().contains($0) }) }
                .map(\.id)
            if matched.isEmpty {
                tablessToolFallbackURLs.append((spec.name, spec.buildQueryURL(effectivePrompt)))
            }
            return matched
        }.flatMap { $0 }
        let combinedExplicitIds = explicitTabIds + spaceMatchedTabIds + toolMatchedTabIds
        let wantAllTabs = resolvedMentions.contains(where: { $0.kind == .allTabs }) || effectivePrompt.hasPrefix("/compare")
        let effectiveIncludeActive = combinedExplicitIds.isEmpty ? includeActiveTab : false

        streamingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runClosedLoopChatOrAgentSession(
                effectivePrompt: effectivePrompt,
                targetThreadId: targetThreadId,
                assistantMsgId: assistantMsgId,
                aiSettings: aiSettings,
                resolvedMode: resolvedMode,
                includeActive: effectiveIncludeActive,
                wantAllTabs: wantAllTabs,
                explicitTabIds: combinedExplicitIds,
                tablessToolURLs: tablessToolFallbackURLs,
                capturedQuote: capturedQuote,
                includeHist: includeHist,
                includeBookmarks: includeBms,
                initialPriorTurns: priorTurns,
                startingStepIndex: 1,
                existingTraceSteps: []
            )
            self.isStreamingChat = false
            self.isAgentOperatingPage = false
        }
    }

    func runClosedLoopChatOrAgentSession(
        effectivePrompt: String,
        targetThreadId: String,
        assistantMsgId: String,
        aiSettings: DiaAISettings,
        resolvedMode: DiaAssistantIntentMode,
        includeActive: Bool,
        wantAllTabs: Bool,
        explicitTabIds: [String],
        tablessToolURLs: [(title: String, url: String)],
        capturedQuote: String,
        includeHist: Bool,
        includeBookmarks: Bool,
        initialPriorTurns: [DiaThreadMessageRecord],
        startingStepIndex: Int,
        existingTraceSteps: [DiaTraceStep]
    ) async {
        let maxAgentSteps = 6
        var currentStep = max(1, startingStepIndex)
        var steps = existingTraceSteps
        var workingTurns = initialPriorTurns
        var seenActionSignatures = Set<String>()
        var accumulatedMarkdown = ""

        let relevantMemories = await persistence.searchRelevantMemories(query: effectivePrompt, limit: 14)
        let rawHistoryItems = includeHist ? await persistence.searchHistory(query: effectivePrompt, limit: 28) : []
        let forceInc = preferences.aiHistoryForceIncludedDomains
        let excDom = preferences.aiHistoryExcludedDomains
        let historyItems = Array(
            rawHistoryItems.filter {
                DiaAIService.shouldIncludeInAIHistory(
                    $0.url,
                    forceIncludedDomains: forceInc,
                    excludedDomains: excDom
                )
            }.prefix(16)
        )
        let bookmarkItems = includeBookmarks ? Array(bookmarks.prefix(20)) : []

        if startingStepIndex == 1, let tIdx = chatThreads.firstIndex(where: { $0.id == targetThreadId }),
           let mIdx = chatThreads[tIdx].messages.firstIndex(where: { $0.id == assistantMsgId }) {
            accumulatedMarkdown = chatThreads[tIdx].messages[mIdx].content
        }

        while currentStep <= maxAgentSteps && !Task.isCancelled {
            let collected = await collectDiaContextsWithRefs(
                includeActive: (currentStep == 1) ? includeActive : true,
                includeAll: (currentStep == 1) ? wantAllTabs : false,
                explicitTabIds: (currentStep == 1) ? explicitTabIds : [],
                tablessToolURLs: (currentStep == 1) ? tablessToolURLs : [],
                overrideQuote: (currentStep == 1) ? capturedQuote : ""
            )
            let contexts = collected.payloads
            let refTabs = collected.referencedTabs
            let refUrls = refTabs.map(\.url)
            let primaryTargetTabId = refTabs.first?.tabId ?? activeTab?.id

            if currentStep == 1 && steps.isEmpty {
                if !refTabs.isEmpty {
                    let pageSummary = refTabs.map(\.title).prefix(2).joined(separator: " · ")
                    steps.append(DiaTraceStep(
                        label: isZh
                            ? "已感知 \(refTabs.count) 个标签页上下文"
                            : "Read \(refTabs.count) tab snapshot\(refTabs.count == 1 ? "" : "s")",
                        detail: pageSummary,
                        status: .done
                    ))
                }
                if !historyItems.isEmpty {
                    steps.append(DiaTraceStep(
                        label: isZh ? "已检索 \(historyItems.count) 条浏览历史" : "Searched \(historyItems.count) history items",
                        status: .done
                    ))
                }
            }

            updateAssistantMessage(
                threadId: targetThreadId,
                messageId: assistantMsgId,
                content: accumulatedMarkdown,
                followUps: [],
                referencedUrls: refUrls,
                referencedTabs: refTabs,
                traceSteps: steps
            )

            let stepPrompt = (currentStep == 1)
                ? effectivePrompt
                : (isZh
                    ? "已完成第 \(currentStep - 1) 步操作并重新提取最新页面 AXTree。请检查目标是否已达成：若已完成请直接输出最终总结，若仍需下一步网页动作请继续输出一个动作标签。原始任务：\(effectivePrompt)"
                    : "Step \(currentStep - 1) completed and AXTree re-captured. Verify whether the goal is complete: if done, provide the final answer; otherwise emit the next single browser action. Original goal: \(effectivePrompt)")

            var stepRawReply = ""
            var proposedForThisStep: DiaProposedAgentAction?
            var stepFollowUps: [String] = []

            do {
                let stream = aiService.streamReply(
                    userPrompt: stepPrompt,
                    contexts: contexts,
                    settings: aiSettings,
                    memories: relevantMemories,
                    historyItems: historyItems,
                    bookmarkItems: bookmarkItems,
                    mode: resolvedMode,
                    priorTurns: workingTurns
                )
                var lastFlushedAt: CFTimeInterval = 0
                for try await event in stream {
                    if !event.deltaText.isEmpty {
                        stepRawReply += event.deltaText
                        let now = CACurrentMediaTime()
                        if event.isDone || lastFlushedAt == 0 || (now - lastFlushedAt) >= 0.028 {
                            lastFlushedAt = now
                            let rich = DiaAIService.extractRichOutput(from: stepRawReply)
                            let combinedText = accumulatedMarkdown.isEmpty
                                ? rich.cleanMarkdown
                                : (rich.cleanMarkdown.isEmpty ? accumulatedMarkdown : "\(accumulatedMarkdown)\n\n\(rich.cleanMarkdown)")
                            updateAssistantMessage(
                                threadId: targetThreadId,
                                messageId: assistantMsgId,
                                content: combinedText,
                                followUps: [],
                                referencedUrls: refUrls,
                                referencedTabs: refTabs,
                                traceSteps: steps
                            )
                        }
                    }
                    if event.isDone {
                        let rich = DiaAIService.extractRichOutput(from: stepRawReply)
                        accumulatedMarkdown = accumulatedMarkdown.isEmpty
                            ? rich.cleanMarkdown
                            : (rich.cleanMarkdown.isEmpty ? accumulatedMarkdown : "\(accumulatedMarkdown)\n\n\(rich.cleanMarkdown)")
                        stepFollowUps = event.followUps.isEmpty ? rich.followUps : event.followUps
                        proposedForThisStep = event.proposedAction ?? rich.proposedAction
                    }
                }
            } catch {
                updateAssistantMessage(
                    threadId: targetThreadId,
                    messageId: assistantMsgId,
                    content: accumulatedMarkdown.isEmpty ? "⚠️ \(error.localizedDescription)" : "\(accumulatedMarkdown)\n\n⚠️ \(error.localizedDescription)",
                    followUps: [],
                    referencedUrls: refUrls,
                    referencedTabs: refTabs,
                    traceSteps: steps,
                    persist: true
                )
                return
            }

            guard resolvedMode == .agent, var act = proposedForThisStep, act.action != "done" else {
                updateAssistantMessage(
                    threadId: targetThreadId,
                    messageId: assistantMsgId,
                    content: accumulatedMarkdown,
                    followUps: stepFollowUps,
                    referencedUrls: refUrls,
                    referencedTabs: refTabs,
                    traceSteps: steps,
                    persist: true
                )
                return
            }

            act.targetTabId = act.targetTabId ?? primaryTargetTabId
            act.stepIndex = currentStep
            act.originalGoal = effectivePrompt

            let sig = "\(act.action)|\(act.refId ?? -1)|\(act.value ?? "")|\(act.targetTabId ?? "")"
            if !seenActionSignatures.insert(sig).inserted {
                steps.append(DiaTraceStep(
                    label: isZh ? "检测到重复动作循环，已安全终止自动执行" : "Stopped repeated action cycle safely",
                    status: .done
                ))
                updateAssistantMessage(
                    threadId: targetThreadId,
                    messageId: assistantMsgId,
                    content: accumulatedMarkdown,
                    followUps: stepFollowUps,
                    referencedUrls: refUrls,
                    referencedTabs: refTabs,
                    traceSteps: steps,
                    persist: true
                )
                return
            }

            if act.requiresApproval {
                steps.append(DiaTraceStep(
                    label: isZh ? "第 \(currentStep) 步等待确认：\(act.summary)" : "Step \(currentStep) awaiting approval: \(act.summary)",
                    detail: act.refId.map { "[e\($0)]" },
                    status: .awaitingApproval
                ))
                updateAssistantMessage(
                    threadId: targetThreadId,
                    messageId: assistantMsgId,
                    content: accumulatedMarkdown,
                    followUps: stepFollowUps,
                    referencedUrls: refUrls,
                    referencedTabs: refTabs,
                    traceSteps: steps,
                    pendingAction: act,
                    persist: true
                )
                return
            }

            let ok = await performBrowserAgentAction(act)
            act.resolution = ok ? "executed" : "failed"
            steps.append(DiaTraceStep(
                label: "[\(currentStep)/\(maxAgentSteps)] \(act.summary)",
                detail: act.action.uppercased(),
                status: ok ? .done : .error
            ))
            workingTurns.append(DiaThreadMessageRecord(
                role: "assistant",
                content: DiaAIService.extractRichOutput(from: stepRawReply).cleanMarkdown,
                pendingAction: act,
                mode: .agent
            ))
            updateAssistantMessage(
                threadId: targetThreadId,
                messageId: assistantMsgId,
                content: accumulatedMarkdown,
                followUps: stepFollowUps,
                referencedUrls: refUrls,
                referencedTabs: refTabs,
                traceSteps: steps,
                pendingAction: act,
                persist: true
            )

            try? await Task.sleep(nanoseconds: 450_000_000)
            currentStep += 1
        }
    }

    func approveAgentAction(threadId: String, messageId: String) {
        guard let tIdx = chatThreads.firstIndex(where: { $0.id == threadId }),
              let mIdx = chatThreads[tIdx].messages.firstIndex(where: { $0.id == messageId }),
              var act = chatThreads[tIdx].messages[mIdx].pendingAction,
              act.resolution == "pending"
        else { return }

        streamingTask?.cancel()
        isStreamingChat = true
        isAgentOperatingPage = true
        streamingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.performBrowserAgentAction(act)
            guard let tIdx2 = self.chatThreads.firstIndex(where: { $0.id == threadId }),
                  let mIdx2 = self.chatThreads[tIdx2].messages.firstIndex(where: { $0.id == messageId })
            else {
                self.isStreamingChat = false
                self.isAgentOperatingPage = false
                return
            }
            act.resolution = ok ? "executed" : "failed"
            self.chatThreads[tIdx2].messages[mIdx2].pendingAction = nil
            if let sIdx = self.chatThreads[tIdx2].messages[mIdx2].traceSteps.firstIndex(where: { $0.status == .awaitingApproval }) {
                self.chatThreads[tIdx2].messages[mIdx2].traceSteps[sIdx].status = ok ? .done : .error
                self.chatThreads[tIdx2].messages[mIdx2].traceSteps[sIdx].label = act.summary
            }
            let updatedSteps = self.chatThreads[tIdx2].messages[mIdx2].traceSteps
            var priorWithOutcome = Array(self.chatThreads[tIdx2].messages.prefix(mIdx2 + 1))
            if !priorWithOutcome.isEmpty {
                priorWithOutcome[priorWithOutcome.count - 1].pendingAction = act
            }
            let savedThread = self.chatThreads[tIdx2]
            Task { await self.persistence.upsertChatThread(savedThread) }
            self.showToast(ok
                ? (self.isZh ? "✓ 已执行网页操作：\(act.summary)" : "✓ Executed: \(act.summary)")
                : (self.isZh ? "⚠️ 未能定位目标网页元素" : "⚠️ Target element unavailable")
            )

            if ok, let goal = act.originalGoal, !goal.isEmpty, act.stepIndex < 6 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                await self.runClosedLoopChatOrAgentSession(
                    effectivePrompt: goal,
                    targetThreadId: threadId,
                    assistantMsgId: messageId,
                    aiSettings: self.makeCurrentAISettings(),
                    resolvedMode: .agent,
                    includeActive: true,
                    wantAllTabs: false,
                    explicitTabIds: act.targetTabId.map { [$0] } ?? [],
                    tablessToolURLs: [],
                    capturedQuote: "",
                    includeHist: false,
                    includeBookmarks: false,
                    initialPriorTurns: priorWithOutcome,
                    startingStepIndex: act.stepIndex + 1,
                    existingTraceSteps: updatedSteps
                )
            }
            self.isStreamingChat = false
            self.isAgentOperatingPage = false
        }
    }

    func skipAgentAction(threadId: String, messageId: String) {
        guard let tIdx = chatThreads.firstIndex(where: { $0.id == threadId }),
              let mIdx = chatThreads[tIdx].messages.firstIndex(where: { $0.id == messageId }),
              var act = chatThreads[tIdx].messages[mIdx].pendingAction
        else { return }
        act.resolution = "skipped"
        chatThreads[tIdx].messages[mIdx].pendingAction = act
        if let sIdx = chatThreads[tIdx].messages[mIdx].traceSteps.firstIndex(where: { $0.status == .awaitingApproval }) {
            chatThreads[tIdx].messages[mIdx].traceSteps[sIdx].status = .skipped
        }
        let savedThread = chatThreads[tIdx]
        Task { await persistence.upsertChatThread(savedThread) }
    }

    func performBrowserAgentAction(_ act: DiaProposedAgentAction) async -> Bool {
        switch act.action {
        case "open_tab":
            guard let q = act.value, !q.isEmpty else { return false }
            _ = createTab(url: q, tier: .today, activate: true)
            return true
        case "navigate":
            guard let q = act.value, !q.isEmpty else { return false }
            navigateActiveOrTargetTab(input: q, targetTabId: act.targetTabId)
            return true
        case "go_back":
            if let tid = act.targetTabId, let s = surfacesByTabId[tid] {
                s.goBack()
                return true
            }
            goBack()
            return true
        case "wait":
            let ms = min(5000, max(250, Int(act.value ?? "800") ?? 800))
            try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
            return true
        case "split_view":
            if let q = act.value, !q.isEmpty {
                let newRight = createTab(url: q, tier: .today, activate: false)
                toggleSplitView(with: newRight.id)
            } else {
                toggleSplitView()
            }
            return true
        default:
            let resolvedTab: ArkoTabRecord?
            if let pinnedId = act.targetTabId, let hit = tabs.first(where: { $0.id == pinnedId }) {
                resolvedTab = hit
            } else {
                resolvedTab = activeSplitView.enabled
                    ? (activeSplitView.activePane == "right" ? rightSplitTab : leftSplitTab) ?? activeTab
                    : activeTab
            }
            guard let tab = resolvedTab else { return false }
            let surface = surfacesByTabId[tab.id] ?? ensureSurface(for: tab)
            guard let surface else { return false }
            return await surface.executeAgentAction(
                action: act.action,
                refId: act.refId,
                value: act.value,
                pressEnter: act.pressEnter
            )
        }
    }

    func syncOpenChatTabTitle(for thread: DiaChatThreadRecord) {
        let chatURL = "arko://chat/\(thread.id)"
        for i in tabs.indices where tabs[i].url == chatURL && tabs[i].title != thread.title {
            tabs[i].title = thread.title
            let updatedTab = tabs[i]
            Task { await persistence.upsertTab(updatedTab) }
        }
    }

    func stopStreamingChat() {
        streamingTask?.cancel()
        streamingTask = nil
        isStreamingChat = false
        isAgentOperatingPage = false
    }

    func updateAssistantMessage(
        threadId: String,
        messageId: String,
        content: String,
        followUps: [String],
        referencedUrls: [String],
        referencedTabs: [DiaReferencedTab] = [],
        traceSteps: [DiaTraceStep]? = nil,
        pendingAction: DiaProposedAgentAction? = nil,
        persist: Bool = false
    ) {
        guard let tIdx = chatThreads.firstIndex(where: { $0.id == threadId }),
              let mIdx = chatThreads[tIdx].messages.firstIndex(where: { $0.id == messageId })
        else { return }
        chatThreads[tIdx].messages[mIdx].content = content
        chatThreads[tIdx].messages[mIdx].followUps = followUps
        chatThreads[tIdx].messages[mIdx].referencedUrls = referencedUrls
        if !referencedTabs.isEmpty {
            chatThreads[tIdx].messages[mIdx].referencedTabs = referencedTabs
        }
        if let traceSteps {
            chatThreads[tIdx].messages[mIdx].traceSteps = traceSteps
        }
        if let pendingAction {
            chatThreads[tIdx].messages[mIdx].pendingAction = pendingAction
        }
        chatThreads[tIdx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        if persist {
            let savedThread = chatThreads[tIdx]
            Task { await persistence.upsertChatThread(savedThread) }
        }
    }

    func collectDiaContextsWithRefs(
        includeActive: Bool,
        includeAll: Bool,
        explicitTabIds: [String] = [],
        tablessToolURLs: [(title: String, url: String)] = [],
        overrideQuote: String
    ) async -> (payloads: [DiaTabContextPayload], referencedTabs: [DiaReferencedTab]) {
        var targetTabs: [ArkoTabRecord] = []
        var seen = Set<String>()
        let appendUnique: (ArkoTabRecord) -> Void = { tab in
            guard !Self.isInternalURL(tab.url), !seen.contains(tab.id) else { return }
            seen.insert(tab.id)
            targetTabs.append(tab)
        }

        for id in explicitTabIds {
            if let hit = tabs.first(where: { $0.id == id }) {
                appendUnique(hit)
            }
        }

        if includeAll {
            activeSpaceTabs.forEach(appendUnique)
        } else if includeActive && explicitTabIds.isEmpty {
            if activeSplitView.enabled {
                if let l = leftSplitTab { appendUnique(l) }
                if let r = rightSplitTab { appendUnique(r) }
            } else if let cur = activeTab {
                appendUnique(cur)
            }
        }

        var payloads: [DiaTabContextPayload] = []
        var refs: [DiaReferencedTab] = []
        for tab in targetTabs.prefix(8) {
            var excerpt = ""
            var selected = overrideQuote
            var nodes: [(id: Int32, role: String, label: String, value: String, interactive: Bool, editable: Bool)] = []
            var netAPIs: [CapturedNetworkAPIPayload] = []
            if let surface = surfacesByTabId[tab.id] {
                let semantic = await surface.captureSemanticData()
                excerpt = semantic.excerpt
                if selected.isEmpty { selected = semantic.selectedText }
                nodes = semantic.nodes
                netAPIs = await surface.captureStructuredNetworkPayloads()
            } else {
                excerpt = await Self.fetchLightweightPageExcerpt(url: tab.url)
            }
            let ctx = DiaTabContextPayload.build(
                tabKey: tab.id,
                spaceId: tab.spaceId,
                url: tab.url,
                title: tab.title,
                selectedText: selected,
                pageExcerpt: excerpt,
                nodes: nodes,
                networkAPIs: netAPIs
            )
            payloads.append(ctx)
            refs.append(DiaReferencedTab(
                tabId: tab.id,
                title: tab.title.isEmpty ? Self.displayDomain(for: tab.url) : tab.title,
                url: tab.url
            ))
        }

        for toolItem in tablessToolURLs.prefix(2) {
            let fetched = await Self.fetchLightweightPageExcerpt(url: toolItem.url)
            payloads.append(
                DiaTabContextPayload(
                    tabKey: "tool-ref",
                    spaceId: activeSpace.id,
                    url: toolItem.url,
                    title: toolItem.title,
                    selectedText: "",
                    pageExcerpt: fetched.isEmpty ? "Connected tool endpoint: \(toolItem.url)" : fetched,
                    elements: []
                )
            )
            refs.append(DiaReferencedTab(tabId: nil, title: toolItem.title, url: toolItem.url))
        }
        return (payloads, refs)
    }

    static func fetchLightweightPageExcerpt(url rawURL: String) async -> String {
        guard let parsed = URL(string: rawURL),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "http" || scheme == "https")
        else { return "" }
        var req = URLRequest(url: parsed)
        req.timeoutInterval = 3.5
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/156.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<400).contains(http.statusCode),
              let html = String(data: data.prefix(160_000), encoding: .utf8) ?? String(data: data.prefix(160_000), encoding: .isoLatin1)
        else { return "" }
        let stripped = html
            .replacingOccurrences(of: "(?is)<(script|style|noscript|svg)[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "(?s)<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(stripped.prefix(6000))
    }

    func collectDiaContexts(
        includeActive: Bool,
        includeAll: Bool,
        overrideQuote: String
    ) async -> [DiaTabContextPayload] {
        await collectDiaContextsWithRefs(
            includeActive: includeActive,
            includeAll: includeAll,
            overrideQuote: overrideQuote
        ).payloads
    }

    // MARK: - Selection Actions & `⌘J` Inline Write Handlers

    func triggerInlineWriteHUD() {
        let targetTab = activeSplitView.enabled
            ? (activeSplitView.activePane == "right" ? rightSplitTab : leftSplitTab) ?? activeTab
            : activeTab
        guard let tab = targetTab, !Self.isInternalURL(tab.url) else {
            showToast(isZh ? "请在网页输入框内按 ⌘J 唤起内联帮写" : "Focus a webpage input field to use ⌘J Inline Write")
            return
        }
        if let surface = surfacesByTabId[tab.id] {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let snap = await surface.queryEditableTarget()
                self.inlineWriteHUD = InlineWriteHUDState(
                    tabId: tab.id,
                    currentText: snap?.currentText ?? "",
                    selectedText: snap?.selectedText ?? "",
                    placeholder: snap?.placeholder ?? "",
                    viewportRect: snap?.viewportRect
                )
            }
        } else {
            inlineWriteHUD = InlineWriteHUDState(tabId: tab.id, currentText: "", placeholder: "")
        }
    }

    func handleInlineWriteRequest(
        tabId: String,
        currentText: String,
        placeholder: String,
        viewportRect: NSRect? = nil
    ) {
        inlineWriteHUD = InlineWriteHUDState(
            tabId: tabId,
            currentText: currentText,
            placeholder: placeholder,
            viewportRect: viewportRect
        )
    }

    func generateInlineWriteDraft() {
        guard var hud = inlineWriteHUD, !hud.instruction.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        hud.isStreaming = true
        hud.generatedPreview = ""
        inlineWriteHUD = hud

        let aiSettings = makeCurrentAISettings()
        let selectedClause = hud.selectedText.isEmpty ? "" : "\nHighlighted selection inside field: \"\(hud.selectedText)\""
        let placeholderClause = hud.placeholder.isEmpty ? "" : "\nField placeholder/purpose: \"\(hud.placeholder)\""
        let prompt = """
        Draft clean text ready to insert directly into a webpage input field in the user's authentic personal voice (no surrounding commentary or markdown code fences).\(placeholderClause)
        Existing field text: "\(hud.currentText)"\(selectedClause)
        Instruction: \(hud.instruction)
        """

        Task { @MainActor [weak self] in
            guard let self else { return }
            let collected = await self.collectDiaContextsWithRefs(
                includeActive: false,
                includeAll: false,
                explicitTabIds: [hud.tabId],
                overrideQuote: hud.selectedText
            )
            let voiceMemories = await self.persistence.searchRelevantMemories(
                query: "\(hud.instruction) \(hud.placeholder)",
                limit: 12
            )
            var draft = ""
            var lastFlushedAt: CFTimeInterval = 0
            do {
                for try await ev in self.aiService.streamReply(
                    userPrompt: prompt,
                    contexts: collected.payloads,
                    settings: aiSettings,
                    memories: voiceMemories
                ) {
                    draft += ev.deltaText
                    let now = CACurrentMediaTime()
                    if ev.isDone || lastFlushedAt == 0 || (now - lastFlushedAt) >= 0.028 {
                        lastFlushedAt = now
                        self.inlineWriteHUD?.generatedPreview = DiaAIService.extractFollowUps(from: draft).cleanMarkdown
                    }
                }
            } catch {
                self.inlineWriteHUD?.generatedPreview = error.localizedDescription
            }
            self.inlineWriteHUD?.isStreaming = false
        }
    }

    func commitInlineWriteToWebPage(mode: String = "replace-or-insert") {
        guard let hud = inlineWriteHUD,
              !hud.generatedPreview.isEmpty,
              let surface = surfacesByTabId[hud.tabId]
        else { return }
        let text = hud.generatedPreview
        inlineWriteHUD = nil
        Task { @MainActor in
            let ok = await surface.applyInlineText(text, mode: mode)
            if ok {
                self.showToast(self.isZh ? "✓ 已写入网页输入框光标处" : "✓ Inserted at webpage cursor")
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self.showToast(self.isZh ? "已复制到剪贴板，按 ⌘V 粘贴" : "Copied to clipboard — press ⌘V")
            }
        }
    }

    func handleSelectionAction(
        tabId: String,
        action: String,
        selection: String,
        anchorX: Double,
        anchorY: Double
    ) {
        let trimmed = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let hitTab = tabs.first(where: { $0.id == tabId })

        if action == "quote" {
            quickSelectionHUD = nil
            quotedSelectionText = trimmed
            quotedTabTitle = hitTab?.title ?? ""
            if !preferences.aiSidebarOpen {
                preferences.aiSidebarOpen = true
                let snap = preferences
                Task { await persistence.savePreferences(snap) }
                onLayoutChangeRequested?(true, true)
            }
            return
        }

        quickSelectionTask?.cancel()
        quickSelectionHUD = QuickSelectionInsightHUDState(
            tabId: tabId,
            tabTitle: hitTab?.title ?? Self.displayDomain(for: hitTab?.url ?? ""),
            tabURL: hitTab?.url ?? "",
            action: action,
            selectionText: trimmed,
            anchorX: anchorX,
            anchorY: anchorY,
            resultMarkdown: "",
            isStreaming: true
        )

        let promptByAction: String
        switch action {
        case "translate":
            promptByAction = isZh
                ? "请结合当前页面语境精准、地道地翻译这段选中内容（外文译为中文，中文译为英文），并在必要时用一句话补充专业术语："
                : "Translate this selected passage naturally in context (into English if non-English, or into Chinese if English), briefly noting key terms if helpful:"
        case "summarize":
            promptByAction = isZh
                ? "请用 2~3 条极简要点提炼这段选中内容的核心结论："
                : "Distill the core takeaway of this selected passage in 2–3 crisp bullet points:"
        default:
            promptByAction = isZh
                ? "请结合当前页面语境，简明透彻地解读这段选中内容的含义与要点："
                : "Concisely explain this selected passage in the context of the current page:"
        }

        let aiSettings = makeCurrentAISettings()
        let currentMemories = memories

        quickSelectionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let collected = await self.collectDiaContextsWithRefs(
                includeActive: false,
                includeAll: false,
                explicitTabIds: [tabId],
                overrideQuote: trimmed
            )
            var raw = ""
            do {
                let stream = self.aiService.streamReply(
                    userPrompt: promptByAction,
                    contexts: collected.payloads,
                    settings: aiSettings,
                    memories: currentMemories,
                    mode: .ask
                )
                var lastFlushedAt: CFTimeInterval = 0
                for try await ev in stream {
                    if !ev.deltaText.isEmpty {
                        raw += ev.deltaText
                        let now = CACurrentMediaTime()
                        if ev.isDone || lastFlushedAt == 0 || (now - lastFlushedAt) >= 0.028 {
                            lastFlushedAt = now
                            self.quickSelectionHUD?.resultMarkdown = DiaAIService.extractRichOutput(from: raw).cleanMarkdown
                        }
                    }
                    if ev.isDone {
                        self.quickSelectionHUD?.resultMarkdown = DiaAIService.extractRichOutput(from: raw).cleanMarkdown
                        self.quickSelectionHUD?.isStreaming = false
                    }
                }
            } catch {
                self.quickSelectionHUD?.resultMarkdown = "⚠️ \(error.localizedDescription)"
                self.quickSelectionHUD?.isStreaming = false
            }
            self.quickSelectionHUD?.isStreaming = false
        }
    }

    func dismissQuickSelectionHUD() {
        quickSelectionTask?.cancel()
        quickSelectionTask = nil
        quickSelectionHUD = nil
    }

    func promoteQuickInsightToSidebar() {
        guard let hud = quickSelectionHUD else { return }
        quickSelectionTask?.cancel()
        quickSelectionTask = nil
        quickSelectionHUD = nil

        let actionTitle: String
        switch hud.action {
        case "translate": actionTitle = isZh ? "翻译选中段落" : "Translate selection"
        case "summarize": actionTitle = isZh ? "提炼选中段落" : "Summarize selection"
        default: actionTitle = isZh ? "解读选中段落" : "Explain selection"
        }

        let targetThreadId: String
        if let existing = activeSpaceChatThreads.first(where: { $0.anchorTabId == hud.tabId }) {
            targetThreadId = existing.id
        } else {
            let created = DiaChatThreadRecord(
                spaceId: activeSpace.id,
                anchorTabId: hud.tabId,
                isPinned: false,
                title: "\(actionTitle) · \(String(hud.tabTitle.prefix(20)))"
            )
            chatThreads.insert(created, at: 0)
            targetThreadId = created.id
        }

        if let tIdx = chatThreads.firstIndex(where: { $0.id == targetThreadId }) {
            let uMsg = DiaThreadMessageRecord(
                role: "user",
                content: actionTitle,
                quotedText: hud.selectionText,
                mode: .ask
            )
            let aMsg = DiaThreadMessageRecord(
                role: "assistant",
                content: hud.resultMarkdown,
                referencedUrls: hud.tabURL.isEmpty ? [] : [hud.tabURL],
                referencedTabs: hud.tabURL.isEmpty ? [] : [DiaReferencedTab(tabId: hud.tabId, title: hud.tabTitle, url: hud.tabURL)],
                modelLabel: preferences.aiModel,
                mode: .ask
            )
            chatThreads[tIdx].messages.append(contentsOf: [uMsg, aMsg])
            chatThreads[tIdx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
            let savedThread = chatThreads[tIdx]
            Task { await persistence.upsertChatThread(savedThread) }
        }

        forceBlankDraft = false
        activeThreadId = targetThreadId
        if !preferences.aiSidebarOpen {
            preferences.aiSidebarOpen = true
            let snap = preferences
            Task { await persistence.savePreferences(snap) }
            onLayoutChangeRequested?(true, true)
        }
    }

    func saveMemoryQuick(_ content: String) {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let rec = DiaMemoryRecord(content: String(trimmed.prefix(400)), category: "fact")
        memories.insert(rec, at: 0)
        Task { await persistence.upsertMemory(rec) }
        showToast(isZh ? "📌 已存入个人记忆库" : "📌 Saved to Personal Memory")
    }

    // MARK: - Local Subscription AI Helpers

    func makeCurrentAISettings() -> DiaAISettings {
        DiaAISettings(
            provider: preferences.aiProvider,
            baseURL: preferences.aiBaseURL,
            apiKey: store.apiKey(for: preferences.aiProvider),
            model: preferences.aiModel,
            customCLIPath: preferences.localCLIPaths[preferences.aiProvider.rawValue] ?? "",
            searchEngine: preferences.searchEngine,
            language: preferences.language
        )
    }

    func humanModelLabel() -> String {
        let p = preferences.aiProvider
        let rawModel = preferences.aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        switch p {
        case .claudeLocal:
            if let explicit = DiaAIService.normalizedLocalModelArg(rawModel, for: .claudeLocal) {
                return "Claude · \(explicit)"
            }
            return isZh ? "Claude · 本地订阅" : "Claude · Local"
        case .codexLocal:
            if let explicit = DiaAIService.normalizedLocalModelArg(rawModel, for: .codexLocal) {
                return "Codex · \(explicit)"
            }
            return isZh ? "Codex · 本地订阅" : "Codex · Local"
        case .grokLocal:
            if let explicit = DiaAIService.normalizedLocalModelArg(rawModel, for: .grokLocal) {
                return "Grok · \(explicit)"
            }
            return isZh ? "Grok · 本地订阅" : "Grok · Local"
        case .openaiCompatible, .anthropic, .gemini, .ollama:
            return rawModel.isEmpty ? p.defaultModelId : rawModel
        }
    }

    func launchTerminalLogin(for provider: DiaAIProviderKind) {
        let customPath = preferences.localCLIPaths[provider.rawValue] ?? ""
        let loginCmd = DiaAIService.loginShellCommand(for: provider, customPath: customPath)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(loginCmd, forType: .string)

        let pathHeader = DiaAIService.localCLISearchDirectories().joined(separator: ":")
        let script = """
        #!/bin/zsh
        export PATH="\(pathHeader):$PATH"
        clear
        echo "=================================================="
        echo "  Arko Browser — \(provider.displayTitle(isZh: isZh))"
        echo "  Running: \(loginCmd)"
        echo "=================================================="
        echo ""
        \(loginCmd)
        echo ""
        echo "✓ 登录完成后可返回 Arko 浏览器刷新状态。"
        """
        let launcherURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("arko-auth-\(provider.rawValue).command")
        do {
            try Data(script.utf8).write(to: launcherURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcherURL.path)
            NSWorkspace.shared.open(launcherURL)
            showToast(isZh ? "已唤起终端执行 \(loginCmd)（命令已同步复制）" : "Opened Terminal for \(loginCmd)")
        } catch {
            showToast(isZh ? "已复制登录命令：\(loginCmd)，请在终端粘贴运行" : "Copied \(loginCmd) to clipboard")
        }
    }

    func openLocalDesktopApp(_ provider: DiaAIProviderKind) {
        guard let appPath = DiaAIService.resolveDesktopAppPath(for: provider) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: appPath))
    }
}
