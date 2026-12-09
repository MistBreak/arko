import AppKit
import Foundation
import ArkoBrowserCore

// MARK: - Arc Workspace, Profile, Space, Tab, Folder, Split View & Boost Controller

@MainActor
extension ArkoBrowserViewModel {
    func switchSpace(to spaceId: String, direction: String? = nil, fromSwipeGesture: Bool = false) {
        guard spaceId != windowActiveSpaceId,
              let nextIdx = spaces.firstIndex(where: { $0.id == spaceId })
        else { return }
        let prevSpace = activeSpace
        let prevIdx = spaces.firstIndex(where: { $0.id == windowActiveSpaceId }) ?? 0
        let resolvedDir = direction ?? (nextIdx >= prevIdx ? "right" : "left")
        let targetSpace = spaces[nextIdx]

        closePeek(notifyLayout: false)
        windowActiveSpaceId = spaceId
        lastActiveSpaceByProfile[targetSpace.profileId] = spaceId
        syncSidebarThreadAffinityOnNavigation(targetTab: activeTab)

        deferredSpaceSurfaceTask?.cancel()
        if fromSwipeGesture {
            // Defer `preferences.activeSpaceId` mutation (which would invalidate every view reading `vm.preferences` / `vm.isZh`),
            // cold WebKit/CEF surface creation, and SQLite persistence until the 120Hz CADisplayLink spring comes completely to rest!
            pendingSwipeSettleSpaceId = spaceId
            ensureActiveSurfacesLoaded(immediateWarmOnly: true)
            onLayoutChangeRequested?(false, false)
        } else {
            pendingSwipeSettleSpaceId = nil
            if preferences.activeSpaceId != spaceId {
                preferences.activeSpaceId = spaceId
            }
            let snapshotPrefs = preferences
            Task { await persistence.savePreferences(snapshotPrefs) }
            ensureActiveSurfacesLoaded()
            onLayoutChangeRequested?(false, false)
            if preferences.layoutMode == .vertical && !preferences.sidebarCollapsed {
                let slideSeed = (resolvedDir == "right" ? 1.0 : -1.0) * min(240.0, preferences.sidebarWidth * 0.46)
                onSpaceCarouselAnimateRequested?(slideSeed, prevSpace)
            }
        }

        let isDockedVerticalSidebarSwipe = fromSwipeGesture &&
            preferences.layoutMode == .vertical &&
            !preferences.sidebarCollapsed &&
            prevSpace.profileId == targetSpace.profileId

        // Skip redundant bottom frosted-glass HUD when directly swiping the open vertical sidebar within the same Profile
        // (avoids `.ultraThinMaterial` child-window animation competing with Frame 0 of the carousel spring!).
        if !isDockedVerticalSidebarSwipe {
            let targetProf = profile(for: targetSpace)
            let showProfileSub = (prevSpace.profileId != targetSpace.profileId) || profiles.count > 1 || targetSpace.incognito
            let token = UUID()
            spaceSwitchHUD = SpaceSwitchHUDState(
                space: targetSpace,
                profileName: showProfileSub ? targetProf.name : nil,
                profileEmoji: showProfileSub ? targetProf.iconEmoji : nil,
                direction: resolvedDir,
                token: token
            )
            hudDismissTask?.cancel()
            hudDismissTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_150_000_000)
                if self?.spaceSwitchHUD?.token == token {
                    self?.spaceSwitchHUD = nil
                }
            }
        }
    }

    /// Invoked by `NativeWindowCompositor` once the 120Hz `CADisplayLink` carousel spring reaches `0.0pt`.
    /// Loads cold WebSurfaces, prewarms background tabs, and persists active Space preference with zero mid-flight frame drops!
    func finalizeSwipeSpaceSwitchIfNeeded() {
        guard let settledSpaceId = pendingSwipeSettleSpaceId else { return }
        pendingSwipeSettleSpaceId = nil
        guard windowActiveSpaceId == settledSpaceId else { return }

        if preferences.activeSpaceId != settledSpaceId {
            preferences.activeSpaceId = settledSpaceId
        }
        let snapshotPrefs = preferences
        ensureActiveSurfacesLoaded(immediateWarmOnly: false)
        onLayoutChangeRequested?(false, false)
        Task { await persistence.savePreferences(snapshotPrefs) }
    }

    func cycleSpace(delta: Int) {
        guard spaces.count > 1,
              let curIdx = spaces.firstIndex(where: { $0.id == activeSpace.id })
        else { return }
        let nextIdx = (curIdx + delta + spaces.count) % spaces.count
        switchSpace(to: spaces[nextIdx].id, direction: delta >= 0 ? "right" : "left")
    }

    /// Resolves the representative Space for a given `profileId` (preferring last-active Space in this window).
    func preferredSpace(forProfileId profileId: String) -> ArcSpaceModel? {
        if let rememberedId = lastActiveSpaceByProfile[profileId],
           let hit = spaces.first(where: { $0.id == rememberedId && $0.profileId == profileId }) {
            return hit
        }
        return spaces.first(where: { $0.profileId == profileId })
    }

    /// Switches directly to a Browser Profile (`Personal`, `Work`, `Incognito`, etc.), activating its Space
    /// or creating a dedicated Space automatically if that Profile has no Space yet.
    func switchProfile(to profileId: String, direction: String? = nil, fromSwipeGesture: Bool = false) {
        guard let targetProf = profiles.first(where: { $0.id == profileId }) else { return }
        let curProfId = activeSpace.profileId
        guard targetProf.id != curProfId else { return }

        let curProfIdx = profiles.firstIndex(where: { $0.id == curProfId }) ?? 0
        let nextProfIdx = profiles.firstIndex(where: { $0.id == targetProf.id }) ?? 0
        let resolvedDir = direction ?? (nextProfIdx >= curProfIdx ? "right" : "left")

        if let existingSpace = preferredSpace(forProfileId: targetProf.id) {
            switchSpace(to: existingSpace.id, direction: resolvedDir, fromSwipeGesture: fromSwipeGesture)
        } else {
            let colorHex = ArcSpaceThemeEngine.pickNextDistinctSpaceColor(existingColors: spaces.map(\.themeHex))
            createSpace(
                name: targetProf.name,
                emoji: targetProf.iconEmoji,
                themeHex: colorHex,
                profileId: targetProf.id,
                incognito: targetProf.incognito
            )
        }
    }

    func cycleProfile(delta: Int) {
        guard profiles.count > 1 else {
            cycleSpace(delta: delta)
            return
        }
        let curProfId = activeSpace.profileId
        let curIdx = profiles.firstIndex(where: { $0.id == curProfId }) ?? 0
        let nextIdx = (curIdx + delta + profiles.count) % profiles.count
        switchProfile(to: profiles[nextIdx].id, direction: delta >= 0 ? "right" : "left")
    }

    func moveTabToSpace(_ tabId: String, targetSpaceId: String) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabId }),
              let targetSpace = spaces.first(where: { $0.id == targetSpaceId }),
              tabs[idx].spaceId != targetSpaceId
        else { return }

        let oldSpaceId = tabs[idx].spaceId
        let nextOrder = (tabs.filter { $0.spaceId == targetSpaceId }.map(\.sortOrder).max() ?? -1) + 1
        tabs[idx].spaceId = targetSpaceId
        tabs[idx].folderId = nil
        tabs[idx].sortOrder = nextOrder
        let movedTab = tabs[idx]
        Task { await persistence.upsertTab(movedTab) }

        if let oldSurface = workspace.surfacesByTabId.removeValue(forKey: tabId) {
            let oldSpace = spaces.first(where: { $0.id == oldSpaceId })
            if oldSpace?.profileDirectory != targetSpace.profileDirectory {
                oldSurface.teardown()
            } else {
                workspace.surfacesByTabId[tabId] = oldSurface
            }
        }

        if windowActiveTabBySpace[oldSpaceId] == tabId {
            let remaining = tabs.filter { $0.spaceId == oldSpaceId }.sorted { $0.sortOrder < $1.sortOrder }
            if let fallback = remaining.first {
                windowActiveTabBySpace[oldSpaceId] = fallback.id
                preferences.activeTabBySpace[oldSpaceId] = fallback.id
            } else {
                let starter = insertAndActivateTab(
                    url: "arko://newtab",
                    title: isZh ? "新标签页" : "New Tab",
                    tier: .today,
                    spaceId: oldSpaceId,
                    activate: oldSpaceId == windowActiveSpaceId
                )
                windowActiveTabBySpace[oldSpaceId] = starter.id
                preferences.activeTabBySpace[oldSpaceId] = starter.id
            }
        }
        windowActiveTabBySpace[targetSpaceId] = tabId
        preferences.activeTabBySpace[targetSpaceId] = tabId
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
        ensureActiveSurfacesLoaded()
        workspace.notifyAllWindowsLayoutChanged()
        showToast(isZh ? "已移至「\(targetSpace.iconEmoji) \(targetSpace.name)」" : "Moved tab to \(targetSpace.iconEmoji) \(targetSpace.name)")
    }

    @discardableResult
    func createProfile(name: String, emoji: String = "👤", incognito: Bool = false) -> ArcProfileModel {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = "profile-\(UUID().uuidString.prefix(8).lowercased())"
        let partition = incognito ? "ephemeral:\(slug)" : "persist:\(slug)"
        let prof = ArcProfileModel(
            id: slug,
            name: trimmed.isEmpty ? "Profile" : trimmed,
            iconEmoji: emoji.isEmpty ? "👤" : emoji,
            partitionKey: partition,
            incognito: incognito
        )
        profiles.append(prof)
        let order = profiles.count - 1
        Task { await persistence.upsertProfile(prof, sortOrder: order) }
        return prof
    }

    func createSpace(
        name: String,
        emoji: String,
        themeHex: String,
        profileId: String? = nil,
        incognito: Bool = false,
        preferredEngine: SpaceEnginePreference = .auto
    ) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let slug = "space-\(UUID().uuidString.prefix(8).lowercased())"
        let resolvedProfile: ArcProfileModel
        if incognito {
            resolvedProfile = ArcProfileModel(
                id: "profile-incog-\(slug)",
                name: "\(trimmed) (Incognito)",
                iconEmoji: "🕶️",
                partitionKey: "ephemeral:\(slug)",
                incognito: true
            )
            profiles.append(resolvedProfile)
            let pOrder = profiles.count - 1
            Task { await persistence.upsertProfile(resolvedProfile, sortOrder: pOrder) }
        } else if let explicitProfId = profileId,
                  let hit = profiles.first(where: { $0.id == explicitProfId }) {
            resolvedProfile = hit
        } else {
            resolvedProfile = createProfile(name: trimmed, emoji: emoji, incognito: false)
        }
        let sp = ArcSpaceModel(
            id: slug,
            name: trimmed,
            iconEmoji: emoji.isEmpty ? "✨" : emoji,
            themeHex: themeHex,
            profileId: resolvedProfile.id,
            profileDirectory: resolvedProfile.partitionKey,
            incognito: resolvedProfile.incognito,
            preferredEngine: preferredEngine
        )
        spaces.append(sp)
        let spOrder = spaces.count - 1

        let starter = ArkoTabRecord(spaceId: sp.id, tier: .today, url: "arko://newtab", title: "New Tab")
        tabs.append(starter)
        Task {
            await persistence.upsertSpace(sp, sortOrder: spOrder)
            await persistence.upsertTab(starter)
        }
        windowActiveTabBySpace[sp.id] = starter.id
        preferences.activeTabBySpace[sp.id] = starter.id
        switchSpace(to: sp.id, direction: "right")
    }

    func setSpacePreferredEngine(spaceId: String, engine: SpaceEnginePreference) {
        guard let idx = spaces.firstIndex(where: { $0.id == spaceId }),
              spaces[idx].preferredEngine != engine
        else { return }
        spaces[idx].preferredEngine = engine
        let updatedSpace = spaces[idx]
        let partitionToSync = updatedSpace.profileDirectory
        Task {
            await persistence.upsertSpace(updatedSpace, sortOrder: idx)
            await workspace.surfaceBackend.syncCookiesBetweenEngines(for: partitionToSync)
        }

        for tab in tabs where tab.spaceId == spaceId {
            if let oldHandle = workspace.surfacesByTabId.removeValue(forKey: tab.id) {
                oldHandle.teardown()
            }
        }
        ensureActiveSurfacesLoaded()
        workspace.notifyAllWindowsLayoutChanged(animated: false, lockPrimaryWidth: false)
        showToast(
            isZh
                ? "⚡ 「\(spaces[idx].name)」空间已切换为 \(engine.displayTitle(isZh: true))"
                : "⚡ Switched \"\(spaces[idx].name)\" to \(engine.displayTitle(isZh: false))"
        )
    }

    @discardableResult
    func createTab(
        url rawInput: String = "arko://newtab",
        tier: ArcTabTier = .today,
        inSpace explicitSpaceId: String? = nil,
        activate: Bool = true
    ) -> ArkoTabRecord {
        let decision = ArkoNativeRuntime.classifyOmnibox(rawInput, searchEngine: preferences.searchEngine)
        if !decision.isSafe {
            showToast(isZh ? "已拦截不安全的 URL 协议" : "Blocked unsafe URL scheme")
            return activeTab ?? ArkoTabRecord(spaceId: activeSpace.id)
        }
        let routedSpaceId = explicitSpaceId ?? workspace.resolveAirTrafficSpaceId(for: decision.normalizedTarget) ?? activeSpace.id
        if explicitSpaceId == nil, routedSpaceId != activeSpace.id, activate {
            switchSpace(to: routedSpaceId)
        }
        let spId = routedSpaceId

        if decision.intent == .diaAiPrompt {
            let resolved = resolveSkillInvocation(decision.displayQuery)
            let thread = createNewChatThread(isPinned: true)
            let chatUrl = "arko://chat/\(thread.id)"
            let created = insertAndActivateTab(url: chatUrl, title: String(decision.displayQuery.prefix(36)), tier: tier, spaceId: spId, activate: activate)
            var autoMentions: [ArkoMentionChip] = []
            if resolved.contextScope == "all-tabs" {
                autoMentions.append(ArkoMentionChip(kind: .allTabs, title: isZh ? "全部打开标签页" : "All Open Tabs"))
            }
            sendChatPrompt(resolved.expandedPrompt, threadId: thread.id, includeActiveTab: resolved.contextScope != "none", mentions: autoMentions)
            return created
        }

        let targetURL = decision.normalizedTarget
        let initialTitle = targetURL == "arko://newtab" ? (isZh ? "新标签页" : "New Tab") : Self.displayDomain(for: targetURL)
        return insertAndActivateTab(url: targetURL, title: initialTitle, tier: tier, spaceId: spId, activate: activate)
    }

    func insertAndActivateTab(
        url: String,
        title: String,
        tier: ArcTabTier,
        spaceId: String,
        activate: Bool
    ) -> ArkoTabRecord {
        let nextOrder = (tabs.filter { $0.spaceId == spaceId }.map(\.sortOrder).max() ?? -1) + 1
        let rec = ArkoTabRecord(
            spaceId: spaceId,
            tier: tier,
            url: url,
            pinnedUrl: tier != .today ? url : nil,
            title: title,
            sortOrder: nextOrder
        )
        tabs.append(rec)
        Task { await persistence.upsertTab(rec) }

        if !Self.isInternalURL(url) {
            _ = ensureSurface(for: rec)
        }
        if activate {
            selectTab(rec.id)
        }
        return rec
    }

    func selectTab(_ tabId: String) {
        guard let idx = workspace.tabIndex(for: tabId) else { return }
        let previousActiveTab = activeTab
        closePeek(notifyLayout: false)
        siteControlsMenuOpen = false
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        // Store live MRU/hibernation timestamp in `@ObservationIgnored` lookup table and persist via lightweight
        // `touchTabLastActive` (skipping 12-column rewrite, JSONEncoder, and `workspace_oplog` churn on tab clicks!).
        workspace.liveLastActiveMsByTabId[tabId] = now
        Task { await persistence.touchTabLastActive(id: tabId, epochMs: now) }

        for otherSession in workspace.activeWindowSessions where otherSession.sessionId != sessionId {
            if otherSession.visibleTabIdsInThisWindow.contains(tabId) {
                otherSession.relinquishDisplayedTab(tabId)
            }
        }

        let targetSpaceId = (tabs[idx].tier == .favorites && profile(for: activeSpace).id == (spaces.first(where: { $0.id == tabs[idx].spaceId }).map { profile(for: $0).id } ?? ""))
            ? windowActiveSpaceId
            : tabs[idx].spaceId
        var prefsDirty = false
        if targetSpaceId != windowActiveSpaceId {
            windowActiveSpaceId = targetSpaceId
            if preferences.activeSpaceId != targetSpaceId {
                preferences.activeSpaceId = targetSpaceId
                prefsDirty = true
            }
        }

        if var sp = splitBySpace[targetSpaceId], sp.enabled {
            if sp.leftTabId != tabId && sp.rightTabId != tabId {
                if sp.activePane == "right" {
                    sp.rightTabId = tabId
                } else {
                    sp.leftTabId = tabId
                }
                splitBySpace[targetSpaceId] = sp
                let savedSplit = sp
                Task { await persistence.saveSplitView(savedSplit) }
            }
        }

        if windowActiveTabBySpace[targetSpaceId] != tabId {
            windowActiveTabBySpace[targetSpaceId] = tabId
        }
        workspace.liveActiveTabBySpace[targetSpaceId] = tabId
        if prefsDirty {
            var savedPrefs = preferences
            for (spId, tid) in workspace.liveActiveTabBySpace {
                savedPrefs.activeTabBySpace[spId] = tid
            }
            preferences.activeTabBySpace[targetSpaceId] = tabId
            Task { await persistence.savePreferences(savedPrefs) }
        } else {
            // Bypass `@Observable` `workspace.preferences` mutation on same-Space tab clicks so 0 unrelated views re-diff!
            Task { await persistence.recordActiveTabSelection(spaceId: targetSpaceId, tabId: tabId) }
        }

        if Self.isChatURL(tabs[idx].url), let tid = Self.threadIdFromChatURL(tabs[idx].url) {
            activeThreadId = tid
            forceBlankDraft = false
        } else {
            syncSidebarThreadAffinityOnNavigation(targetTab: tabs[idx])
        }

        sidebarHoverPeekOpen = false
        if let prev = previousActiveTab,
           prev.id != tabId,
           !Self.isInternalURL(prev.url),
           isAutoPiPEnabled(forURL: prev.url) {
            surfacesByTabId[prev.id]?.requestAutoPiPTransition(enteringBackground: true)
        }
        let handle = ensureSurface(for: tabs[idx])
        handle?.requestAutoPiPTransition(enteringBackground: false)
        workspace.notifyAllWindowsLayoutChanged(animated: false, lockPrimaryWidth: false)
        if let handle {
            onSurfaceFocusRequested?(handle)
        }
    }

    func relinquishDisplayedTab(_ stolenTabId: String) {
        let spId = activeSpace.id
        if var sp = splitBySpace[spId], sp.enabled, (sp.leftTabId == stolenTabId || sp.rightTabId == stolenTabId) {
            let survivor = (sp.leftTabId == stolenTabId) ? sp.rightTabId : sp.leftTabId
            sp.enabled = false
            sp.leftTabId = nil
            sp.rightTabId = nil
            splitBySpace[spId] = sp
            if let survivor {
                windowActiveTabBySpace[spId] = survivor
                return
            }
        }
        let otherVisible = workspace.visibleTabIdsInOtherWindows(excluding: sessionId).union([stolenTabId])
        if let alt = activeSpaceTabs.first(where: { !otherVisible.contains($0.id) }) {
            windowActiveTabBySpace[spId] = alt.id
            _ = ensureSurface(for: alt)
        } else {
            let fresh = ArkoTabRecord(spaceId: spId, tier: .today, url: "arko://newtab", title: isZh ? "新标签页" : "New Tab")
            tabs.append(fresh)
            Task { await persistence.upsertTab(fresh) }
            windowActiveTabBySpace[spId] = fresh.id
        }
    }

    func navigateActiveOrTargetTab(input rawInput: String, targetTabId: String? = nil) {
        let decision = ArkoNativeRuntime.classifyOmnibox(rawInput, searchEngine: preferences.searchEngine)
        guard decision.isSafe else {
            showToast(isZh ? "已拦截不安全的 URL 协议" : "Blocked unsafe URL scheme")
            return
        }

        if decision.intent == .diaAiPrompt {
            setAISidebarOpen(true)
            sendChatPrompt(decision.displayQuery, includeActiveTab: true)
            return
        }

        let resolvedId = targetTabId ?? activeTab?.id
        guard let tabId = resolvedId,
              let idx = tabs.firstIndex(where: { $0.id == tabId })
        else {
            _ = createTab(url: decision.normalizedTarget)
            return
        }

        let nextURL = decision.normalizedTarget
        let wasInternal = Self.isInternalURL(tabs[idx].url)
        tabs[idx].url = nextURL
        tabs[idx].themeHex = nil
        if nextURL == "arko://newtab" {
            tabs[idx].title = isZh ? "新标签页" : "New Tab"
        } else {
            tabs[idx].title = Self.displayDomain(for: nextURL)
        }
        let updatedTab = tabs[idx]
        Task { await persistence.upsertTab(updatedTab) }

        if Self.isInternalURL(nextURL) {
            if let oldSurface = workspace.surfacesByTabId.removeValue(forKey: tabId) {
                oldSurface.teardown()
            }
            workspace.notifyAllWindowsLayoutChanged(animated: false, lockPrimaryWidth: false)
        } else {
            let (handle, createdNew) = ensureSurfaceWithStatus(for: tabs[idx])
            if !createdNew {
                handle?.load(url: nextURL)
            }
            workspace.notifyAllWindowsLayoutChanged(animated: false, lockPrimaryWidth: false)
            if let handle {
                onSurfaceFocusRequested?(handle)
            }
        }
    }

    func closeTab(_ tabId: String, recordInArchive: Bool = true) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabId }) else { return }
        let removed = tabs.remove(at: idx)
        if !Self.isInternalURL(removed.url) {
            workspace.pushClosedTabToUndoStack(removed)
            if recordInArchive && !activeSpace.incognito {
                let arch = ArkoArchivedTabRecord(
                    spaceId: removed.spaceId,
                    url: removed.url,
                    title: removed.title,
                    faviconURL: removed.faviconURL,
                    reason: "closed"
                )
                archivedTabs.insert(arch, at: 0)
                Task { await persistence.upsertArchivedTab(arch) }
            }
        }
        Task { await persistence.deleteTab(id: tabId) }
        if let surface = workspace.surfacesByTabId.removeValue(forKey: tabId) {
            surface.teardown()
        }
        workspace.hibernatedInteractionStateByTabId.removeValue(forKey: tabId)
        workspace.pinnedHomeTitleByTabId.removeValue(forKey: tabId)
        workspace.removeTabSlot(for: tabId)

        if var sp = splitBySpace[removed.spaceId], sp.enabled {
            if sp.leftTabId == tabId || sp.rightTabId == tabId {
                let survivor = sp.leftTabId == tabId ? sp.rightTabId : sp.leftTabId
                sp.enabled = false
                sp.leftTabId = nil
                sp.rightTabId = nil
                splitBySpace[removed.spaceId] = sp
                let savedSplit = sp
                Task { await persistence.saveSplitView(savedSplit) }
                if let survivor {
                    windowActiveTabBySpace[removed.spaceId] = survivor
                    preferences.activeTabBySpace[removed.spaceId] = survivor
                }
            }
        }

        let remaining = tabs.filter { $0.spaceId == removed.spaceId }
        if remaining.isEmpty {
            let fallback = insertAndActivateTab(
                url: "arko://newtab",
                title: isZh ? "新标签页" : "New Tab",
                tier: .today,
                spaceId: removed.spaceId,
                activate: true
            )
            windowActiveTabBySpace[removed.spaceId] = fallback.id
            preferences.activeTabBySpace[removed.spaceId] = fallback.id
        } else if windowActiveTabBySpace[removed.spaceId] == tabId || preferences.activeTabBySpace[removed.spaceId] == tabId {
            let nextTab = remaining[min(idx, remaining.count - 1)]
            selectTab(nextTab.id)
            return
        }
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
        workspace.notifyAllWindowsLayoutChanged(animated: false, lockPrimaryWidth: false)
    }

    func reopenLastClosedTab() {
        if let last = workspace.closedTabStack.popLast() {
            if let archIdx = archivedTabs.firstIndex(where: { $0.url == last.url }) {
                let archId = archivedTabs.remove(at: archIdx).id
                Task { await persistence.deleteArchivedTab(id: archId) }
            }
            let targetSpace = spaces.contains(where: { $0.id == last.spaceId }) ? last.spaceId : activeSpace.id
            if last.tier != .today {
                let validFolderId = last.folderId.flatMap { fid in
                    folders.contains(where: { $0.id == fid && $0.spaceId == targetSpace }) ? fid : nil
                }
                let restoredURL = last.pinnedUrl ?? last.url
                let restored = ArkoTabRecord(
                    id: last.id,
                    spaceId: targetSpace,
                    tier: last.tier,
                    folderId: validFolderId,
                    url: restoredURL,
                    pinnedUrl: restoredURL,
                    title: last.title,
                    faviconURL: last.faviconURL,
                    themeHex: last.themeHex,
                    isAudioMuted: last.isAudioMuted,
                    sortOrder: last.sortOrder
                )
                tabs.append(restored)
                if !restored.title.isEmpty {
                    workspace.pinnedHomeTitleByTabId[restored.id] = restored.title
                }
                Task { await persistence.upsertTab(restored) }
                workspace.notifyAllWindowsLayoutChanged(animated: false, lockPrimaryWidth: false)
                showToast(isZh ? "↩️ 已恢复固定的标签页" : "↩️ Restored pinned tab")
                return
            }
            _ = insertAndActivateTab(
                url: last.url,
                title: last.title,
                tier: .today,
                spaceId: targetSpace,
                activate: true
            )
            showToast(isZh ? "↩️ 已恢复刚关闭的标签页" : "↩️ Reopened closed tab")
            return
        }
        if let arch = archivedTabs.first {
            restoreArchivedTab(arch)
        }
    }

    func restoreArchivedTab(_ item: ArkoArchivedTabRecord) {
        archivedTabs.removeAll { $0.id == item.id }
        Task { await persistence.deleteArchivedTab(id: item.id) }
        let targetSpace = spaces.contains(where: { $0.id == item.spaceId }) ? item.spaceId : activeSpace.id
        _ = insertAndActivateTab(
            url: item.url,
            title: item.title,
            tier: .today,
            spaceId: targetSpace,
            activate: true
        )
        showToast(isZh ? "↩️ 已从归档恢复标签页" : "↩️ Restored archived tab")
    }

    func setTabTier(_ tabId: String, tier: ArcTabTier) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabId }) else { return }
        tabs[idx].tier = tier
        if tier != .today {
            if tabs[idx].pinnedUrl == nil {
                tabs[idx].pinnedUrl = tabs[idx].url
            }
            if !tabs[idx].title.isEmpty {
                workspace.pinnedHomeTitleByTabId[tabId] = tabs[idx].title
            }
        } else {
            workspace.pinnedHomeTitleByTabId.removeValue(forKey: tabId)
        }
        let updatedTab = tabs[idx]
        Task { await persistence.upsertTab(updatedTab) }
        let isPinnedCtx = (tier == .pinned || tier == .favorites) && preferences.enablePeekOnPinnedExternalLinks
        workspace.surfacesByTabId[tabId]?.setPinnedNavigationContext(isPinnedCtx)
    }

    func closePinnedTabSession(_ tabId: String) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabId }) else { return }
        guard tabs[idx].tier != .today else {
            closeTab(tabId)
            return
        }

        let spId = tabs[idx].spaceId
        let tier = tabs[idx].tier

        // 1. Reset diverged URL & title back to the pinned bookmark home state
        if let pinnedURL = tabs[idx].pinnedUrl, !pinnedURL.isEmpty, pinnedURL != "about:blank" {
            var didMutateRecord = false
            if tabs[idx].url != pinnedURL {
                tabs[idx].url = pinnedURL
                tabs[idx].themeHex = nil
                didMutateRecord = true
            }
            if let homeTitle = workspace.pinnedHomeTitleByTabId[tabId],
               !homeTitle.isEmpty,
               tabs[idx].title != homeTitle {
                tabs[idx].title = homeTitle
                didMutateRecord = true
            }
            if didMutateRecord {
                let updatedTab = tabs[idx]
                Task { await persistence.upsertTab(updatedTab) }
            }
        }

        // 2. Unload live WebSurface & clear hibernated state while keeping the pinned entry in place
        workspace.hibernatedInteractionStateByTabId.removeValue(forKey: tabId)
        if let surface = workspace.surfacesByTabId.removeValue(forKey: tabId) {
            surface.teardown()
        }
        if let slot = workspace.peekTabSlot(for: tabId) {
            if slot.hasLiveSurface { slot.hasLiveSurface = false }
            if slot.isLoading { slot.isLoading = false }
            if slot.progress != 0.0 { slot.progress = 0.0 }
            if slot.isAudioPlaying { slot.isAudioPlaying = false }
            if slot.canGoBack { slot.canGoBack = false }
            if slot.canGoForward { slot.canGoForward = false }
        }

        // 3. Collapse any Split View displaying this pinned tab
        var prefsDirty = false
        for (splitSpaceId, var sp) in splitBySpace where sp.enabled && (sp.leftTabId == tabId || sp.rightTabId == tabId) {
            let survivor = sp.leftTabId == tabId ? sp.rightTabId : sp.leftTabId
            sp.enabled = false
            sp.leftTabId = nil
            sp.rightTabId = nil
            splitBySpace[splitSpaceId] = sp
            let savedSplit = sp
            Task { await persistence.saveSplitView(savedSplit) }
            if let survivor, workspace.tabById(survivor) != nil {
                for session in workspace.activeWindowSessions {
                    if session.windowActiveTabBySpace[splitSpaceId] == tabId || session.windowActiveTabBySpace[splitSpaceId] == nil {
                        session.windowActiveTabBySpace[splitSpaceId] = survivor
                    }
                }
                if preferences.activeTabBySpace[splitSpaceId] != survivor {
                    preferences.activeTabBySpace[splitSpaceId] = survivor
                    prefsDirty = true
                }
            }
        }

        // 4. Switch active focus away if this pinned tab was currently selected,
        //    preferring another already-open tab in the Space without waking closed pinned tabs.
        let candidateSpaces: [ArcSpaceModel] = {
            if tier == .favorites {
                let profId = workspace.spaceById(spId)?.profileId ?? activeSpace.profileId
                return spaces.filter { $0.profileId == profId }
            }
            if let sp = workspace.spaceById(spId) {
                return [sp]
            }
            return [activeSpace]
        }()

        var sessionSelections: [(ArkoBrowserViewModel, String)] = []
        for sp in candidateSpaces {
            let openFallback = workspace.sortedTabs(forSpaceId: sp.id)
                .filter { candidate in
                    guard candidate.id != tabId else { return false }
                    if workspace.surfacesByTabId[candidate.id] != nil { return true }
                    if candidate.tier == .today && Self.isInternalURL(candidate.url) { return true }
                    return false
                }
                .max { workspace.effectiveLastActiveMs(for: $0) < workspace.effectiveLastActiveMs(for: $1) }

            for session in workspace.activeWindowSessions {
                if session.resolvedActiveTabId(forSpace: sp) == tabId {
                    if let nextOpen = openFallback {
                        sessionSelections.append((session, nextOpen.id))
                    } else {
                        session.windowActiveTabBySpace[sp.id] = ""
                        if preferences.activeTabBySpace[sp.id] != "" {
                            preferences.activeTabBySpace[sp.id] = ""
                            prefsDirty = true
                        }
                    }
                }
            }
            if preferences.activeTabBySpace[sp.id] == tabId {
                preferences.activeTabBySpace[sp.id] = openFallback?.id ?? ""
                prefsDirty = true
            }
        }

        for (session, nextTabId) in sessionSelections {
            session.selectTab(nextTabId)
        }

        if prefsDirty {
            let savedPrefs = preferences
            Task { await persistence.savePreferences(savedPrefs) }
        }
        workspace.notifyAllWindowsLayoutChanged(animated: false, lockPrimaryWidth: false)
    }

    func resetPinnedTab(_ tabId: String) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabId }),
              let pinnedURL = tabs[idx].pinnedUrl
        else { return }
        navigateActiveOrTargetTab(input: pinnedURL, targetTabId: tabId)
        showToast(isZh ? "↩ 已还原至固定初始网址" : "↩ Reset to pinned URL")
    }

    private func closeTabsInSpaceBatch(_ victims: [ArkoTabRecord], preferredSurvivorId: String? = nil) {
        guard !victims.isEmpty else { return }
        let spId = victims[0].spaceId
        let victimIds = Set(victims.map(\.id))
        let recordArchive = !activeSpace.incognito
        var newArchives: [ArkoArchivedTabRecord] = []

        for removed in victims {
            if !Self.isInternalURL(removed.url) {
                workspace.pushClosedTabToUndoStack(removed)
                if recordArchive {
                    newArchives.append(
                        ArkoArchivedTabRecord(
                            spaceId: removed.spaceId,
                            url: removed.url,
                            title: removed.title,
                            faviconURL: removed.faviconURL,
                            reason: "closed"
                        )
                    )
                }
            }
            if let surface = workspace.surfacesByTabId.removeValue(forKey: removed.id) {
                surface.teardown()
            }
            workspace.removeTabSlot(for: removed.id)
        }

        if !newArchives.isEmpty {
            archivedTabs.insert(contentsOf: newArchives.reversed(), at: 0)
        }
        tabs.removeAll { victimIds.contains($0.id) }

        var splitToSave: ArkoSplitViewRecord?
        if var sp = splitBySpace[spId], sp.enabled {
            let leftRemoved = sp.leftTabId.map { victimIds.contains($0) } ?? false
            let rightRemoved = sp.rightTabId.map { victimIds.contains($0) } ?? false
            if leftRemoved || rightRemoved {
                let survivor = !leftRemoved ? sp.leftTabId : (!rightRemoved ? sp.rightTabId : nil)
                sp.enabled = false
                sp.leftTabId = nil
                sp.rightTabId = nil
                splitBySpace[spId] = sp
                splitToSave = sp
                if let survivor {
                    windowActiveTabBySpace[spId] = survivor
                    preferences.activeTabBySpace[spId] = survivor
                }
            }
        }

        let idsToDelete = Array(victimIds)
        Task {
            await persistence.deleteTabsBatch(ids: idsToDelete)
            for arch in newArchives {
                await persistence.upsertArchivedTab(arch)
            }
            if let splitToSave {
                await persistence.saveSplitView(splitToSave)
            }
        }

        let remaining = tabs.filter { $0.spaceId == spId }
        if remaining.isEmpty {
            let fallback = insertAndActivateTab(
                url: "arko://newtab",
                title: isZh ? "新标签页" : "New Tab",
                tier: .today,
                spaceId: spId,
                activate: true
            )
            windowActiveTabBySpace[spId] = fallback.id
            preferences.activeTabBySpace[spId] = fallback.id
        } else if let preferredSurvivorId, remaining.contains(where: { $0.id == preferredSurvivorId }) {
            selectTab(preferredSurvivorId)
            return
        } else if let curActive = windowActiveTabBySpace[spId], victimIds.contains(curActive) {
            selectTab(remaining[remaining.count - 1].id)
            return
        }

        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
        workspace.notifyAllWindowsLayoutChanged(animated: false, lockPrimaryWidth: false)
    }

    func clearTodayTabs() {
        let removable = todayTabs
        guard !removable.isEmpty else { return }
        closeTabsInSpaceBatch(removable)
        showToast(isZh ? "已清理 \(removable.count) 个今日临时标签" : "Cleared \(removable.count) Today tab(s)")
    }

    func createFolder(title: String) {
        _ = createColoredFolder(title: title, color: .indigo, parentId: nil, zone: "pinned")
    }

    @discardableResult
    func createColoredFolder(
        title: String,
        color: ArkoTabGroupColor = .indigo,
        parentId: String? = nil,
        zone: String = "pinned"
    ) -> ArkoTabFolderRecord? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let folder = ArkoTabFolderRecord(
            spaceId: activeSpace.id,
            title: clean,
            colorHex: color.hex,
            sortOrder: activeSpaceFolders.count,
            parentId: parentId,
            zone: zone
        )
        folders.append(folder)
        Task { await persistence.upsertTabFolder(folder) }
        workspace.notifyAllWindowsLayoutChanged()
        return folder
    }

    @discardableResult
    func createFolderAndBeginRename(
        parentId: String? = nil,
        zone: String = "pinned"
    ) -> ArkoTabFolderRecord? {
        if let pid = parentId,
           let pIdx = folders.firstIndex(where: { $0.id == pid }),
           folders[pIdx].isCollapsed {
            folders[pIdx].isCollapsed = false
            let expandedParent = folders[pIdx]
            Task { await persistence.upsertTabFolder(expandedParent) }
        }
        let defaultTitle = isZh ? "新建文件夹" : "New Folder"
        guard let created = createColoredFolder(
            title: defaultTitle,
            color: .indigo,
            parentId: parentId,
            zone: zone
        ) else {
            return nil
        }
        sidebarRenamingFolderId = created.id
        return created
    }

    func updateFolder(id: String, title: String, color: ArkoTabGroupColor, parentId: String? = nil) {
        guard let idx = folders.firstIndex(where: { $0.id == id }) else { return }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            folders[idx].title = clean
        }
        folders[idx].colorHex = color.hex
        folders[idx].parentId = parentId
        let updated = folders[idx]
        Task { await persistence.upsertTabFolder(updated) }
        workspace.notifyAllWindowsLayoutChanged()
    }

    func deleteFolder(_ folderId: String) {
        var localTabs = tabs
        var changedTabs: [ArkoTabRecord] = []
        for idx in localTabs.indices where localTabs[idx].folderId == folderId {
            localTabs[idx].folderId = nil
            changedTabs.append(localTabs[idx])
        }
        if !changedTabs.isEmpty {
            tabs = localTabs
        }

        var localFolders = folders
        var changedFolders: [ArkoTabFolderRecord] = []
        for idx in localFolders.indices where localFolders[idx].parentId == folderId {
            localFolders[idx].parentId = nil
            changedFolders.append(localFolders[idx])
        }
        localFolders.removeAll { $0.id == folderId }
        folders = localFolders

        Task {
            if !changedTabs.isEmpty {
                await persistence.upsertTabsBatch(changedTabs)
            }
            if !changedFolders.isEmpty {
                await persistence.upsertTabFoldersBatch(changedFolders)
            }
            await persistence.deleteTabFolder(id: folderId)
        }
        workspace.notifyAllWindowsLayoutChanged()
    }

    func updateSpace(id: String, name: String, emoji: String, themeHex: String, profileId: String? = nil) {
        guard let idx = spaces.firstIndex(where: { $0.id == id }) else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty {
            spaces[idx].name = cleanName
        }
        let cleanEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanEmoji.isEmpty {
            spaces[idx].iconEmoji = cleanEmoji
        }
        spaces[idx].themeHex = ArcSpaceThemeEngine.normalizeSpaceHex(themeHex, fallback: spaces[idx].themeHex)
        if let profileId, let prof = profiles.first(where: { $0.id == profileId }), spaces[idx].profileId != prof.id {
            spaces[idx].profileId = prof.id
            spaces[idx].profileDirectory = prof.partitionKey
            spaces[idx].incognito = prof.incognito
            for tab in tabs where tab.spaceId == id {
                if let surf = workspace.surfacesByTabId.removeValue(forKey: tab.id) {
                    surf.teardown()
                }
            }
            ensureActiveSurfacesLoaded()
        }
        let updatedSpace = spaces[idx]
        Task { await persistence.upsertSpace(updatedSpace, sortOrder: idx) }
        workspace.notifyAllWindowsLayoutChanged()
    }

    func deleteSpaceAndSwitch(id: String) {
        guard spaces.count > 1, let idx = spaces.firstIndex(where: { $0.id == id }) else { return }
        let fallbackIdx = idx > 0 ? idx - 1 : 1
        let fallbackId = spaces[fallbackIdx].id
        for session in workspace.activeWindowSessions where session.windowActiveSpaceId == id {
            session.switchSpace(to: fallbackId)
        }
        let staleTabIds = tabs.filter { $0.spaceId == id }.map(\.id)
        for tid in staleTabIds {
            if let s = workspace.surfacesByTabId.removeValue(forKey: tid) {
                s.teardown()
            }
            workspace.removeTabSlot(for: tid)
        }
        tabs.removeAll { $0.spaceId == id }
        folders.removeAll { $0.spaceId == id }
        splitBySpace.removeValue(forKey: id)
        spaces.removeAll { $0.id == id }
        Task { await persistence.deleteSpace(id: id) }
        workspace.notifyAllWindowsLayoutChanged()
        showToast(isZh ? "已删除空间" : "Deleted Space")
    }

    func reorderTab(
        sourceTabId: String,
        targetTabId: String?,
        insertAfter: Bool? = nil,
        targetTier: ArcTabTier? = nil,
        targetFolderId: String?? = nil,
        persistImmediately: Bool = true
    ) {
        guard let srcGlobalIdx = tabs.firstIndex(where: { $0.id == sourceTabId }) else { return }
        if sourceTabId == targetTabId,
           (targetTier == nil || tabs[srcGlobalIdx].tier == targetTier),
           (targetFolderId == nil || tabs[srcGlobalIdx].folderId == targetFolderId!) {
            return
        }

        let spId = tabs[srcGlobalIdx].spaceId
        let effectiveTier = targetTier ?? tabs[srcGlobalIdx].tier
        var localTabs = tabs

        if let targetTier, localTabs[srcGlobalIdx].tier != targetTier {
            localTabs[srcGlobalIdx].tier = targetTier
            if targetTier != .today {
                if localTabs[srcGlobalIdx].pinnedUrl == nil {
                    localTabs[srcGlobalIdx].pinnedUrl = localTabs[srcGlobalIdx].url
                }
                if !localTabs[srcGlobalIdx].title.isEmpty {
                    workspace.pinnedHomeTitleByTabId[sourceTabId] = localTabs[srcGlobalIdx].title
                }
            } else {
                workspace.pinnedHomeTitleByTabId.removeValue(forKey: sourceTabId)
            }
            if targetTier == .favorites {
                localTabs[srcGlobalIdx].folderId = nil
            }
            let isPinnedCtx = (targetTier == .pinned || targetTier == .favorites) && preferences.enablePeekOnPinnedExternalLinks
            workspace.surfacesByTabId[sourceTabId]?.setPinnedNavigationContext(isPinnedCtx)
        }
        if let explicitFolderOpt = targetFolderId {
            localTabs[srcGlobalIdx].folderId = (effectiveTier == .favorites) ? nil : explicitFolderOpt
        }

        var updatedById: [String: ArkoTabRecord] = [:]

        if effectiveTier == .favorites {
            // Shared-Profile Favorites Grid: normalize sortOrder across all favorites sharing the active Profile
            let curProfId = spaces.first(where: { $0.id == spId })?.profileId ?? activeSpace.profileId
            let sameProfSpaceIds = Set(spaces.filter { $0.profileId == curProfId }.map(\.id))
            let currentAllFavs = localTabs
                .filter { $0.tier == .favorites && ($0.spaceId == spId || sameProfSpaceIds.contains($0.spaceId)) }
                .sorted {
                    if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                    return $0.id < $1.id
                }

            let oldFavPos = currentAllFavs.firstIndex(where: { $0.id == sourceTabId })
            let targetFavPos = targetTabId.flatMap { tid in currentAllFavs.firstIndex(where: { $0.id == tid }) }
            let resolvedAfter: Bool = {
                if let explicit = insertAfter { return explicit }
                if let o = oldFavPos, let t = targetFavPos { return o < t }
                return false
            }()

            var orderedFavs = currentAllFavs.filter { $0.id != sourceTabId }
            let movedRecord = localTabs[srcGlobalIdx]
            if let targetTabId, let tIdx = orderedFavs.firstIndex(where: { $0.id == targetTabId }) {
                let insertionIndex = min(orderedFavs.count, resolvedAfter ? tIdx + 1 : tIdx)
                orderedFavs.insert(movedRecord, at: insertionIndex)
            } else {
                orderedFavs.append(movedRecord)
            }

            // Skip redundant observation broadcast if order, tier, and folder did not actually change
            if oldFavPos != nil,
               tabs[srcGlobalIdx].tier == localTabs[srcGlobalIdx].tier,
               tabs[srcGlobalIdx].folderId == localTabs[srcGlobalIdx].folderId,
               orderedFavs.map(\.id) == currentAllFavs.map(\.id) {
                if persistImmediately { commitPendingTabOrderIfNeeded() }
                return
            }

            for (order, var item) in orderedFavs.enumerated() {
                item.sortOrder = order
                updatedById[item.id] = item
            }
            for i in localTabs.indices {
                if let nextVal = updatedById[localTabs[i].id] {
                    localTabs[i] = nextVal
                }
            }
        } else {
            let fullOrderedBefore = localTabs
                .filter { $0.spaceId == spId }
                .sorted {
                    if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                    return $0.id < $1.id
                }
            let oldPos = fullOrderedBefore.firstIndex(where: { $0.id == sourceTabId })
            let targetPos = targetTabId.flatMap { tid in fullOrderedBefore.firstIndex(where: { $0.id == tid }) }
            let resolvedAfter: Bool = {
                if let explicit = insertAfter { return explicit }
                if let o = oldPos, let t = targetPos { return o < t }
                return false
            }()

            var orderedSpaceTabs = fullOrderedBefore.filter { $0.id != sourceTabId }
            let movedRecord = localTabs[srcGlobalIdx]
            if let targetTabId, let tIdx = orderedSpaceTabs.firstIndex(where: { $0.id == targetTabId }) {
                let insertionIndex = min(orderedSpaceTabs.count, resolvedAfter ? tIdx + 1 : tIdx)
                orderedSpaceTabs.insert(movedRecord, at: insertionIndex)
            } else {
                orderedSpaceTabs.append(movedRecord)
            }

            if oldPos != nil,
               tabs[srcGlobalIdx].tier == localTabs[srcGlobalIdx].tier,
               tabs[srcGlobalIdx].folderId == localTabs[srcGlobalIdx].folderId,
               orderedSpaceTabs.map(\.id) == fullOrderedBefore.map(\.id) {
                if persistImmediately { commitPendingTabOrderIfNeeded() }
                return
            }

            for (order, var item) in orderedSpaceTabs.enumerated() {
                item.sortOrder = order
                updatedById[item.id] = item
            }
            for i in localTabs.indices where localTabs[i].spaceId == spId {
                if let nextVal = updatedById[localTabs[i].id] {
                    localTabs[i] = nextVal
                }
            }
        }

        // Single atomic @Observable assignment (1 notification instead of 2N element mutations!)
        tabs = localTabs

        if persistImmediately {
            hasPendingLiveTabOrderChanges = false
            let batch = Array(updatedById.values)
            Task {
                await persistence.upsertTabsBatch(batch)
            }
            workspace.notifyAllWindowsLayoutChanged()
        } else {
            hasPendingLiveTabOrderChanges = true
        }
    }

    func commitPendingTabOrderIfNeeded() {
        guard hasPendingLiveTabOrderChanges else { return }
        hasPendingLiveTabOrderChanges = false
        let snapshot = tabs
        Task {
            await persistence.upsertTabsBatch(snapshot)
        }
        workspace.notifyAllWindowsLayoutChanged()
    }

    func reorderFolder(sourceFolderId: String, targetFolderId: String) {
        guard sourceFolderId != targetFolderId,
              let src = folders.first(where: { $0.id == sourceFolderId }),
              let dst = folders.first(where: { $0.id == targetFolderId }),
              src.spaceId == dst.spaceId
        else { return }

        let spId = src.spaceId
        let fullOrdered = folders
            .filter { $0.spaceId == spId }
            .sorted { $0.sortOrder < $1.sortOrder }
        guard let oldIdx = fullOrdered.firstIndex(where: { $0.id == sourceFolderId }),
              let dstIdx = fullOrdered.firstIndex(where: { $0.id == targetFolderId })
        else { return }
        let insertAfter = oldIdx < dstIdx

        var reordered = fullOrdered.filter { $0.id != sourceFolderId }
        if let tIdx = reordered.firstIndex(where: { $0.id == targetFolderId }) {
            var moved = src
            moved.zone = dst.zone
            moved.parentId = dst.parentId
            reordered.insert(moved, at: min(reordered.count, insertAfter ? tIdx + 1 : tIdx))
        }
        var updatedById: [String: ArkoTabFolderRecord] = [:]
        var batch: [ArkoTabFolderRecord] = []
        batch.reserveCapacity(reordered.count)
        for (idx, var item) in reordered.enumerated() {
            item.sortOrder = idx
            updatedById[item.id] = item
            batch.append(item)
        }
        var localFolders = folders
        for i in localFolders.indices where localFolders[i].spaceId == spId {
            if let next = updatedById[localFolders[i].id] {
                localFolders[i] = next
            }
        }
        folders = localFolders
        Task { await persistence.upsertTabFoldersBatch(batch) }
    }

    func dropExternalURL(
        _ rawURL: String,
        tier: ArcTabTier,
        insertBeforeTabId: String? = nil,
        folderId: String? = nil
    ) {
        let created = createTab(url: rawURL, tier: tier, activate: true)
        if folderId != nil || insertBeforeTabId != nil {
            reorderTab(
                sourceTabId: created.id,
                targetTabId: insertBeforeTabId,
                insertAfter: false,
                targetTier: tier,
                targetFolderId: .some(folderId)
            )
        }
    }

    func duplicateTab(_ tabId: String) {
        guard let src = tabs.first(where: { $0.id == tabId }) else { return }
        let copy = insertAndActivateTab(
            url: src.url,
            title: src.title,
            tier: src.tier == .favorites ? .today : src.tier,
            spaceId: src.spaceId,
            activate: true
        )
        reorderTab(
            sourceTabId: copy.id,
            targetTabId: src.id,
            insertAfter: true,
            targetTier: copy.tier,
            targetFolderId: .some(src.folderId)
        )
        showToast(isZh ? "已复制标签页" : "Duplicated tab")
    }

    func closeOtherTabs(keeping tabId: String) {
        let victims = todayTabs.filter { $0.id != tabId }
        if !victims.isEmpty {
            closeTabsInSpaceBatch(victims, preferredSurvivorId: tabId)
        } else {
            selectTab(tabId)
        }
    }

    func closeTabsToRight(of tabId: String) {
        let ordered = activeSpaceTabs
        guard let pivot = ordered.firstIndex(where: { $0.id == tabId }) else { return }
        let victims = Array(ordered.suffix(from: pivot + 1).filter { $0.tier == .today })
        guard !victims.isEmpty else { return }
        closeTabsInSpaceBatch(victims)
    }

    func toggleFolderCollapsed(_ folderId: String) {
        guard let idx = folders.firstIndex(where: { $0.id == folderId }) else { return }
        folders[idx].isCollapsed.toggle()
        let updated = folders[idx]
        Task { await persistence.upsertTabFolder(updated) }
    }

    func assignTab(_ tabId: String, toFolder folderId: String?) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabId }) else { return }
        var item = tabs[idx]
        item.folderId = folderId
        if folderId != nil && item.tier == .favorites {
            item.tier = .pinned
        }
        tabs[idx] = item
        Task { await persistence.upsertTab(item) }
    }

    // MARK: - Split View & Chrome Controls

    func toggleSplitView(with rightCandidateId: String? = nil) {
        let spId = activeSpace.id
        var sp = activeSplitView
        if sp.enabled && rightCandidateId == nil {
            sp.enabled = false
            sp.leftTabId = nil
            sp.rightTabId = nil
            splitBySpace[spId] = sp
            let savedSplit = sp
            Task { await persistence.saveSplitView(savedSplit) }
            onLayoutChangeRequested?(true, false)
            showToast(isZh ? "已退出分屏视图" : "Exited Split View")
            return
        }

        let leftId = activeTab?.id ?? createTab(url: "arko://newtab").id
        let rightId: String
        if let explicitRight = rightCandidateId, explicitRight != leftId {
            rightId = explicitRight
        } else if let other = activeSpaceTabs.first(where: { $0.id != leftId }) {
            rightId = other.id
        } else {
            rightId = createTab(url: "arko://newtab", activate: false).id
        }

        sp.enabled = true
        sp.leftTabId = leftId
        sp.rightTabId = rightId
        sp.activePane = "right"
        splitBySpace[spId] = sp
        let savedSplit = sp
        Task { await persistence.saveSplitView(savedSplit) }
        ensureActiveSurfacesLoaded()
        onLayoutChangeRequested?(true, false)
        showToast(isZh ? "◫ 已开启并排分屏视图" : "◫ Split View enabled")
    }

    func updateSplitRatio(_ ratio: Double, persist: Bool) {
        let spId = activeSpace.id
        var sp = activeSplitView
        sp.ratio = min(0.78, max(0.22, ratio))
        splitBySpace[spId] = sp
        if persist {
            let savedSplit = sp
            Task { await persistence.saveSplitView(savedSplit) }
        }
        onLayoutChangeRequested?(false, false)
    }

    func resetSplitRatioToHalf() {
        let spId = activeSpace.id
        var sp = activeSplitView
        guard sp.enabled else { return }
        sp.ratio = 0.5
        splitBySpace[spId] = sp
        let savedSplit = sp
        Task { await persistence.saveSplitView(savedSplit) }
        onLayoutChangeRequested?(true, false)
    }

    func setSplitActivePane(_ side: String) {
        let spId = activeSpace.id
        var sp = activeSplitView
        guard sp.enabled else { return }
        sp.activePane = (side == "right") ? "right" : "left"
        splitBySpace[spId] = sp
        let savedSplit = sp
        Task { await persistence.saveSplitView(savedSplit) }
        if let targetId = (sp.activePane == "right" ? sp.rightTabId : sp.leftTabId) {
            windowActiveTabBySpace[spId] = targetId
            preferences.activeTabBySpace[spId] = targetId
            let savedPrefs = preferences
            Task { await persistence.savePreferences(savedPrefs) }
            if let handle = surfacesByTabId[targetId] {
                onSurfaceFocusRequested?(handle)
            }
        }
        onLayoutChangeRequested?(false, false)
    }

    func swapSplitPanes() {
        let spId = activeSpace.id
        var sp = activeSplitView
        guard sp.enabled else { return }
        let tmp = sp.leftTabId
        sp.leftTabId = sp.rightTabId
        sp.rightTabId = tmp
        sp.ratio = 1.0 - sp.ratio
        splitBySpace[spId] = sp
        let savedSplit = sp
        Task { await persistence.saveSplitView(savedSplit) }
        onLayoutChangeRequested?(true, false)
    }

    func closeSplitPane(sideToClose: String) {
        let spId = activeSpace.id
        var sp = activeSplitView
        guard sp.enabled else { return }
        let keepId = (sideToClose == "left") ? sp.rightTabId : sp.leftTabId
        sp.enabled = false
        sp.leftTabId = nil
        sp.rightTabId = nil
        splitBySpace[spId] = sp
        let savedSplit = sp
        Task { await persistence.saveSplitView(savedSplit) }
        if let keepId {
            selectTab(keepId)
        } else {
            onLayoutChangeRequested?(true, false)
        }
    }

    func pickExistingTabForSplitPane(_ targetTabId: String, paneSide: String) {
        let spId = activeSpace.id
        guard var sp = splitBySpace[spId], sp.enabled else { return }
        let oldTabId = (paneSide == "right") ? sp.rightTabId : sp.leftTabId
        if paneSide == "right" {
            sp.rightTabId = targetTabId
        } else {
            sp.leftTabId = targetTabId
        }
        sp.activePane = paneSide
        splitBySpace[spId] = sp
        let savedSplit = sp
        Task { await persistence.saveSplitView(savedSplit) }

        if let oldTabId,
           oldTabId != targetTabId,
           let oldTab = tabs.first(where: { $0.id == oldTabId }),
           oldTab.url == "arko://newtab",
           oldTab.tier == .today {
            tabs.removeAll { $0.id == oldTabId }
            Task { await persistence.deleteTab(id: oldTabId) }
        }
        ensureActiveSurfacesLoaded()
        selectTab(targetTabId)
    }

    func toggleLayoutMode() {
        setLayoutMode(preferences.layoutMode == .vertical ? .horizontal : .vertical)
    }

    func setLayoutMode(_ mode: ArkoLayoutMode) {
        guard preferences.layoutMode != mode else { return }
        preferences.layoutMode = mode
        sidebarHoverPeekOpen = false
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
        workspace.notifyAllWindowsLayoutChanged(animated: true, lockPrimaryWidth: true)
        showToast(mode == .horizontal
            ? (isZh ? "已切换至 Chrome 经典水平双栏布局" : "Switched to Chrome Classic Horizontal Tabs")
            : (isZh ? "已切换至 Arko 垂直空间侧边栏布局" : "Switched to Arko Vertical Sidebar")
        )
    }

    func toggleCompactTopBar() {
        preferences.compactTopBar.toggle()
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
        workspace.notifyAllWindowsLayoutChanged(animated: true, lockPrimaryWidth: false)
    }

    func toggleSidebarCollapsed() {
        preferences.sidebarCollapsed.toggle()
        sidebarHoverPeekOpen = false
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
        onLayoutChangeRequested?(true, true)
    }

    func setAISidebarOpen(_ open: Bool, animated: Bool = true) {
        let wasOpen = preferences.aiSidebarOpen
        if open {
            aiSidebarFocusPending = true
            aiComposerFocusTick &+= 1
        }
        guard wasOpen != open else {
            if open {
                onOverlayStateChanged?()
            }
            return
        }
        preferences.aiSidebarOpen = open
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
        onLayoutChangeRequested?(animated, preferences.aiSidebarPinned)
    }

    func toggleAISidebar() {
        setAISidebarOpen(!preferences.aiSidebarOpen, animated: true)
    }

    func toggleAISidebarPinned() {
        preferences.aiSidebarPinned.toggle()
        if !preferences.aiSidebarOpen {
            preferences.aiSidebarOpen = true
        }
        if !preferences.aiSidebarPinned {
            aiSidebarFocusPending = true
        }
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
        onLayoutChangeRequested?(true, true)
    }

    func toggleLanguage() {
        preferences.language = isZh ? "en" : "zh-CN"
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
        for surface in surfacesByTabId.values {
            surface.applyTheme(
                isDark: effectiveIsDark,
                language: preferences.language,
                selectionToolbarEnabled: preferences.selectionToolbarEnabled
            )
        }
        showToast(isZh ? "🌐 已切换为简体中文" : "🌐 Switched to English")
    }

    func goBack() {
        if peekState != nil {
            peekGoBack()
            return
        }
        guard let tab = activeTab else { return }
        surfacesByTabId[tab.id]?.goBack()
    }

    func goForward() {
        if peekState != nil {
            peekGoForward()
            return
        }
        guard let tab = activeTab else { return }
        surfacesByTabId[tab.id]?.goForward()
    }

    func reload() {
        if peekState != nil {
            peekReload()
            return
        }
        guard let tab = activeTab else { return }
        surfacesByTabId[tab.id]?.reload()
    }

    func stopLoadingActiveTab() {
        if peekState != nil {
            peekSurfaceHandle?.stopLoading()
            peekState?.isLoading = false
            return
        }
        guard let tab = activeTab else { return }
        surfacesByTabId[tab.id]?.stopLoading()
        workspace.surface(tab.id, didUpdateLoading: false, progress: 1.0)
    }

    func copyCurrentPageURL() {
        let url: String?
        if let peek = peekState {
            url = peek.url
        } else {
            url = activeTab?.url
        }
        guard let url, !url.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
        showToast(isZh ? "🔗 已复制当前网址 (⇧⌘C)" : "🔗 Copied current URL (⇧⌘C)")
    }

    func adjustZoom(delta: CGFloat) {
        guard let surface = activeInteractiveSurface else { return }
        let next = max(0.5, min(2.5, (surface.pageZoom * 100).rounded() / 100 + delta))
        surface.pageZoom = next
        showToast("🔍 \(Int((next * 100).rounded()))%")
    }

    func resetZoom() {
        guard let surface = activeInteractiveSurface else { return }
        surface.pageZoom = 1.0
        showToast("🔍 100%")
    }

    func printActivePage() {
        activeInteractiveSurface?.printPage()
    }

    func togglePinCurrentTab() {
        guard let tab = activeTab else { return }
        let nextTier: ArcTabTier = (tab.tier == .today) ? .pinned : .today
        setTabTier(tab.id, tier: nextTier)
        showToast(nextTier == .pinned
            ? (isZh ? "📌 已固定到当前空间" : "📌 Pinned tab")
            : (isZh ? "已移回今日临时标签" : "Moved to Today tabs")
        )
    }

    func selectAdjacentTab(delta: Int) {
        let ordered = favoriteTabs + pinnedTabs + todayTabs
        guard ordered.count > 1 else { return }
        let curIdx = ordered.firstIndex(where: { $0.id == activeTab?.id }) ?? 0
        let nextIdx = (curIdx + delta + ordered.count) % ordered.count
        selectTab(ordered[nextIdx].id)
    }

    func selectTabAtShortcutIndex(_ numberOneBased: Int) {
        let ordered = favoriteTabs + pinnedTabs + todayTabs
        guard !ordered.isEmpty else { return }
        if numberOneBased == 9 {
            selectTab(ordered[ordered.count - 1].id)
            return
        }
        let idx = numberOneBased - 1
        guard ordered.indices.contains(idx) else { return }
        selectTab(ordered[idx].id)
    }

    func switchToSpaceAtIndex(_ numberOneBased: Int) {
        let idx = numberOneBased - 1
        guard spaces.indices.contains(idx) else { return }
        switchSpace(to: spaces[idx].id)
    }

    var mruCandidateTabs: [ArkoTabRecord] {
        Array(
            activeSpaceTabs
                .sorted { workspace.effectiveLastActiveMs(for: $0) > workspace.effectiveLastActiveMs(for: $1) }
                .prefix(5)
        )
    }

    func cycleMRUTab(forward: Bool) {
        let candidates = mruCandidateTabs
        guard candidates.count > 1 else { return }
        if !mruSwitcherOpen {
            mruSwitcherOpen = true
            mruSelectedIndex = forward ? 1 : (candidates.count - 1)
        } else {
            let delta = forward ? 1 : -1
            mruSelectedIndex = (mruSelectedIndex + delta + candidates.count) % candidates.count
        }
        mruAutoCommitTask?.cancel()
        // If Control is currently held down, wait for Control key release (`.flagsChanged` monitor)
        // with a lightweight poll backup so holding Control never prematurely closes the switcher after 950ms,
        // while releasing Control commits immediately!
        mruAutoCommitTask = Task { @MainActor [weak self] in
            if !NSEvent.modifierFlags.contains(.control) {
                // Triggered via menu click without holding Control
                try? await Task.sleep(nanoseconds: 220_000_000)
                if !NSEvent.modifierFlags.contains(.control) {
                    self?.commitMRUTabSelection()
                }
                return
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 35_000_000)
                guard let self, self.mruSwitcherOpen else { return }
                if !NSEvent.modifierFlags.contains(.control) {
                    self.commitMRUTabSelection()
                    return
                }
            }
        }
    }

    func commitMRUTabSelection() {
        mruAutoCommitTask?.cancel()
        guard mruSwitcherOpen else { return }
        let candidates = mruCandidateTabs
        let idx = mruSelectedIndex
        mruSwitcherOpen = false
        if candidates.indices.contains(idx) {
            selectTab(candidates[idx].id)
        }
    }

    // MARK: - Arc Air Traffic Control & Site Boosts

    func addAirTrafficRule(pattern: String, targetSpaceId: String) {
        let clean = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, spaces.contains(where: { $0.id == targetSpaceId }) else { return }
        let rule = ArkoAirTrafficRuleRecord(pattern: clean, targetSpaceId: targetSpaceId)
        airTrafficRules.append(rule)
        Task { await persistence.upsertAirTrafficRule(rule) }
        showToast(isZh ? "✈️ 已添加自动空间路由规则" : "✈️ Added Air Traffic rule")
    }

    func toggleAirTrafficRule(_ id: String) {
        guard let idx = airTrafficRules.firstIndex(where: { $0.id == id }) else { return }
        airTrafficRules[idx].enabled.toggle()
        let updated = airTrafficRules[idx]
        Task { await persistence.upsertAirTrafficRule(updated) }
    }

    func deleteAirTrafficRule(_ id: String) {
        airTrafficRules.removeAll { $0.id == id }
        Task { await persistence.deleteAirTrafficRule(id: id) }
    }

    func saveSiteBoost(domain: String, title: String, cssCode: String, hideSelectorsCSV: String) {
        let cleanDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "www.", with: "")
            .split(separator: "/").first.map(String.init) ?? ""
        guard !cleanDomain.isEmpty else { return }

        var record: ArkoSiteBoostRecord
        if let idx = siteBoosts.firstIndex(where: { $0.domain == cleanDomain }) {
            siteBoosts[idx].title = title.isEmpty ? cleanDomain : title
            siteBoosts[idx].cssCode = cssCode
            siteBoosts[idx].hideSelectorsCSV = hideSelectorsCSV
            siteBoosts[idx].enabled = true
            siteBoosts[idx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
            record = siteBoosts[idx]
        } else {
            record = ArkoSiteBoostRecord(
                domain: cleanDomain,
                title: title.isEmpty ? cleanDomain : title,
                cssCode: cssCode,
                hideSelectorsCSV: hideSelectorsCSV
            )
            siteBoosts.insert(record, at: 0)
        }
        Task { await persistence.upsertSiteBoost(record) }
        refreshBoostsOnLiveTabs(matchingDomain: cleanDomain)
        showToast(isZh ? "🎨 已应用「\(cleanDomain)」网页样式增强 (Boost)" : "🎨 Applied Boost to \(cleanDomain)")
    }

    func toggleSiteBoost(_ id: String) {
        guard let idx = siteBoosts.firstIndex(where: { $0.id == id }) else { return }
        siteBoosts[idx].enabled.toggle()
        let updated = siteBoosts[idx]
        Task { await persistence.upsertSiteBoost(updated) }
        refreshBoostsOnLiveTabs(matchingDomain: updated.domain)
    }

    func deleteSiteBoost(_ id: String) {
        guard let target = siteBoosts.first(where: { $0.id == id }) else { return }
        siteBoosts.removeAll { $0.id == id }
        Task { await persistence.deleteSiteBoost(id: id) }
        refreshBoostsOnLiveTabs(matchingDomain: target.domain)
    }

    func refreshBoostsOnLiveTabs(matchingDomain domain: String) {
        for tab in tabs where tab.url.lowercased().contains(domain) {
            if let handle = surfacesByTabId[tab.id] {
                let sheet = workspace.matchingBoostStylesheet(for: tab.url)
                workspace.applyBoostStylesheet(sheet, to: handle)
            }
        }
    }

    func toggleMuteTab(_ tabId: String) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabId }) else { return }
        tabs[idx].isAudioMuted.toggle()
        let updated = tabs[idx]
        Task { await persistence.upsertTab(updated) }
        surfacesByTabId[tabId]?.setAudioMuted(updated.isAudioMuted)
    }

    func toggleBookmarkCurrentPage() {
        guard let tab = activeTab, !Self.isInternalURL(tab.url) else { return }
        let targetURL = tab.url
        if bookmarks.contains(where: { $0.url == targetURL }) {
            bookmarks.removeAll { $0.url == targetURL }
            Task { await persistence.deleteBookmark(url: targetURL) }
            showToast(isZh ? "已取消网页收藏" : "Removed bookmark")
        } else {
            let bm = ArkoBookmarkRecord(url: targetURL, title: tab.title, faviconURL: tab.faviconURL)
            bookmarks.insert(bm, at: 0)
            Task { await persistence.upsertBookmark(bm) }
            showToast(isZh ? "★ 已加入收藏夹" : "★ Bookmarked page")
        }
    }

    // MARK: - Dia URL Bar Site Controls (Ad & Tracker Blocker · Auto-PiP · AI History Exclusion · Share · Site Data)

    var activeSiteDomain: String {
        guard let url = activeTab?.url, !Self.isInternalURL(url) else { return "" }
        return ArkoAIService.canonicalSiteDomain(url)
    }

    var isCurrentSiteSecureHTTPS: Bool {
        guard let url = activeTab?.url.lowercased() else { return true }
        return url.hasPrefix("https://") || Self.isInternalURL(url)
    }

    var isCurrentSiteLocalhost: Bool {
        let dom = activeSiteDomain
        return dom == "localhost" || dom == "127.0.0.1" || dom == "0.0.0.0" || dom.hasSuffix(".local")
    }

    func isAdBlockEnabled(forURL rawURL: String) -> Bool {
        guard preferences.blockAdsAndTrackersByDefault else { return false }
        let dom = ArkoAIService.canonicalSiteDomain(rawURL)
        guard !dom.isEmpty else { return preferences.blockAdsAndTrackersByDefault }
        return !ArkoAIService.domainMatchesList(dom, list: preferences.adBlockDisabledDomains)
    }

    var isAdBlockEnabledForCurrentSite: Bool {
        guard let url = activeTab?.url else { return preferences.blockAdsAndTrackersByDefault }
        return isAdBlockEnabled(forURL: url)
    }

    func toggleAdBlockForCurrentSite() {
        let dom = activeSiteDomain
        guard !dom.isEmpty else { return }
        if !preferences.blockAdsAndTrackersByDefault {
            preferences.blockAdsAndTrackersByDefault = true
            preferences.adBlockDisabledDomains.removeAll { ArkoAIService.domainMatchesList(dom, list: [$0]) }
        } else if ArkoAIService.domainMatchesList(dom, list: preferences.adBlockDisabledDomains) {
            preferences.adBlockDisabledDomains.removeAll { ArkoAIService.domainMatchesList(dom, list: [$0]) }
        } else {
            preferences.adBlockDisabledDomains.append(dom)
        }
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }

        CEFWebSurfaceBackend.sharedActiveInstance?.updateGlobalAdBlockRules(
            enabled: preferences.blockAdsAndTrackersByDefault,
            disabledDomains: preferences.adBlockDisabledDomains
        )
        for handle in surfacesByTabId.values {
            handle.applyAdTrackerBlocking(
                enabled: preferences.blockAdsAndTrackersByDefault,
                disabledDomains: preferences.adBlockDisabledDomains
            )
        }
        if let cur = activeTab {
            surfacesByTabId[cur.id]?.reload()
        }
        let nowEnabled = isAdBlockEnabledForCurrentSite
        showToast(
            nowEnabled
                ? (isZh ? "🛡️ 已为 \(dom) 开启广告与追踪器拦截" : "🛡️ Enabled ad & tracker blocking for \(dom)")
                : (isZh ? "已为 \(dom) 暂停广告与追踪器拦截" : "Paused ad & tracker blocking for \(dom)")
        )
    }

    func isAutoPiPEnabled(forURL rawURL: String) -> Bool {
        guard preferences.automaticPiPByDefault else { return false }
        let dom = ArkoAIService.canonicalSiteDomain(rawURL)
        guard !dom.isEmpty else { return preferences.automaticPiPByDefault }
        return !ArkoAIService.domainMatchesList(dom, list: preferences.automaticPiPDisabledDomains)
    }

    var isAutoPiPEnabledForCurrentSite: Bool {
        guard let url = activeTab?.url else { return preferences.automaticPiPByDefault }
        return isAutoPiPEnabled(forURL: url)
    }

    func toggleAutoPiPForCurrentSite() {
        let dom = activeSiteDomain
        guard !dom.isEmpty else { return }
        if !preferences.automaticPiPByDefault {
            preferences.automaticPiPByDefault = true
            preferences.automaticPiPDisabledDomains.removeAll { ArkoAIService.domainMatchesList(dom, list: [$0]) }
        } else if ArkoAIService.domainMatchesList(dom, list: preferences.automaticPiPDisabledDomains) {
            preferences.automaticPiPDisabledDomains.removeAll { ArkoAIService.domainMatchesList(dom, list: [$0]) }
        } else {
            preferences.automaticPiPDisabledDomains.append(dom)
        }
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
    }

    var isCurrentSiteSensitiveForAIHistory: Bool {
        guard let url = activeTab?.url, !Self.isInternalURL(url) else { return false }
        return ArkoAIService.isSensitiveForAIHistory(url)
    }

    var isCurrentSiteIncludedInAIHistory: Bool {
        guard let url = activeTab?.url, !Self.isInternalURL(url) else { return false }
        return ArkoAIService.shouldIncludeInAIHistory(
            url,
            forceIncludedDomains: preferences.aiHistoryForceIncludedDomains,
            excludedDomains: preferences.aiHistoryExcludedDomains
        )
    }

    func toggleIncludeCurrentSiteInAIHistory() {
        let dom = activeSiteDomain
        guard !dom.isEmpty else { return }
        if isCurrentSiteSensitiveForAIHistory {
            if ArkoAIService.domainMatchesList(dom, list: preferences.aiHistoryForceIncludedDomains) {
                preferences.aiHistoryForceIncludedDomains.removeAll { ArkoAIService.domainMatchesList(dom, list: [$0]) }
                showToast(isZh ? "🔒 已恢复从 AI 历史搜索中排除 \(dom)" : "🔒 Excluded \(dom) from AI history search")
            } else {
                preferences.aiHistoryExcludedDomains.removeAll { ArkoAIService.domainMatchesList(dom, list: [$0]) }
                preferences.aiHistoryForceIncludedDomains.append(dom)
                showToast(isZh ? "已将 \(dom) 纳入 AI 历史搜索" : "Included \(dom) in AI history search")
            }
        } else {
            if ArkoAIService.domainMatchesList(dom, list: preferences.aiHistoryExcludedDomains) {
                preferences.aiHistoryExcludedDomains.removeAll { ArkoAIService.domainMatchesList(dom, list: [$0]) }
                showToast(isZh ? "已允许 AI 检索 \(dom) 浏览历史" : "Included \(dom) in AI history search")
            } else {
                preferences.aiHistoryForceIncludedDomains.removeAll { ArkoAIService.domainMatchesList(dom, list: [$0]) }
                preferences.aiHistoryExcludedDomains.append(dom)
                showToast(isZh ? "🔒 已从 AI 历史搜索中排除 \(dom)" : "🔒 Excluded \(dom) from AI history search")
            }
        }
        let savedPrefs = preferences
        Task { await persistence.savePreferences(savedPrefs) }
    }

    func clearSiteDataForCurrentDomain() {
        let dom = activeSiteDomain
        guard !dom.isEmpty else { return }
        let partition = activeSpace.profileDirectory
        Task { @MainActor [weak self] in
            await SpaceDataStoreRegistry.clearSiteData(forDomain: dom, partition: partition)
            guard let self else { return }
            if let cur = self.activeTab {
                self.surfacesByTabId[cur.id]?.reload()
            }
            self.showToast(self.isZh ? "🧹 已清除 \(dom) 的 Cookie 与站点缓存" : "🧹 Cleared cookies & site data for \(dom)")
        }
    }

    func presentNativeSystemShareSheet() {
        guard let tab = activeTab, !Self.isInternalURL(tab.url) else { return }
        let items: [Any] = URL(string: tab.url).map { [$0] } ?? [tab.url]
        let ownerWin = workspace.windowCoordinator?.mainCompositors.first(where: { $0.vm === self })?.mainWindow
        var fallbackWin = NSApp.keyWindow ?? NSApp.mainWindow
        while let p = fallbackWin?.parent {
            fallbackWin = p
        }
        guard let win = ownerWin ?? fallbackWin,
              let contentView = win.contentView
        else { return }
        let anchor = siteControlsAnchorRect ?? NSRect(x: contentView.bounds.width - 120, y: 36, width: 24, height: 24)
        let pickerRect: NSRect
        if contentView.isFlipped {
            pickerRect = anchor
        } else {
            pickerRect = NSRect(
                x: anchor.minX,
                y: max(4, contentView.bounds.height - anchor.maxY),
                width: max(20, anchor.width),
                height: max(20, anchor.height)
            )
        }
        let picker = NSSharingServicePicker(items: items)
        picker.show(relativeTo: pickerRect, of: contentView, preferredEdge: .minY)
    }

    // MARK: - Arc Peek Modal Preview Lifecycle & Live Surface Adoption

    func openPeek(url rawURL: String, sourceTabId: String? = nil, reason: String = "manual") {
        let decision = ArkoNativeRuntime.classifyOmnibox(rawURL, searchEngine: preferences.searchEngine)
        guard decision.isSafe,
              !decision.normalizedTarget.isEmpty,
              !Self.isInternalURL(decision.normalizedTarget)
        else { return }

        closePeek(notifyLayout: false)

        let peekId = "peek-\(UUID().uuidString.lowercased())"
        let cleanURL = decision.normalizedTarget
        let state = ArkoPeekPreviewState(
            id: peekId,
            sourceTabId: sourceTabId ?? activeTab?.id,
            url: cleanURL,
            title: Self.displayDomain(for: cleanURL),
            isLoading: true,
            progress: 0.2,
            canGoBack: false,
            canGoForward: false,
            reason: reason
        )
        self.peekState = state

        let handle = surfaceBackend.acquireSurface(
            tabId: peekId,
            partition: activeSpace.profileDirectory,
            initialURL: cleanURL,
            enginePreference: activeSpace.preferredEngine,
            isDark: effectiveIsDark,
            language: preferences.language,
            selectionToolbarEnabled: preferences.selectionToolbarEnabled
        )
        self.peekSurfaceHandle = handle

        workspace.ephemeralEventHandlers[peekId] = ArkoSharedWorkspace.EphemeralSurfaceCallbacks(
            onTitleChange: { [weak self] t in
                guard self?.peekState?.id == peekId else { return }
                self?.peekState?.title = t
            },
            onURLChange: { [weak self] u, back, fwd in
                guard self?.peekState?.id == peekId else { return }
                if u != "about:blank" {
                    self?.peekState?.url = u
                }
                self?.peekState?.canGoBack = back
                self?.peekState?.canGoForward = fwd
            },
            onLoadingChange: { [weak self] loading, prog in
                guard self?.peekState?.id == peekId else { return }
                self?.peekState?.isLoading = loading
                self?.peekState?.progress = prog
            },
            onOpenNewTab: { [weak self] nextURL in
                self?.peekSurfaceHandle?.load(url: nextURL)
            },
            onOpenNewTabWithDisposition: { [weak self] nextURL, inBackground in
                guard let self else { return }
                if inBackground {
                    _ = self.createTab(url: nextURL, tier: .today, activate: false)
                    self.showToast(self.isZh ? "已在后台打开新标签页" : "Opened in background tab")
                } else {
                    self.peekSurfaceHandle?.load(url: nextURL)
                }
            }
        )

        handle.load(url: cleanURL)
        onLayoutChangeRequested?(true, false)
        onSurfaceFocusRequested?(handle)
    }

    func promotePeekToFullTab() {
        guard let curPeek = peekState else { return }
        workspace.ephemeralEventHandlers.removeValue(forKey: curPeek.id)
        let liveHandle = peekSurfaceHandle
        let sourceTabId = curPeek.sourceTabId
        self.peekState = nil
        self.peekSurfaceHandle = nil

        if let liveHandle {
            let liveURL = (!liveHandle.currentURL.isEmpty && liveHandle.currentURL != "about:blank")
                ? liveHandle.currentURL
                : curPeek.url
            let liveTitle = !liveHandle.currentTitle.isEmpty ? liveHandle.currentTitle : curPeek.title
            _ = adoptLiveSurfaceAsTab(
                liveHandle,
                url: liveURL,
                title: liveTitle,
                inSpace: activeSpace.id,
                afterTabId: sourceTabId,
                activate: true
            )
            showToast(isZh ? "↗ 已将预览无缝放大为新标签页" : "↗ Expanded preview into new tab")
        } else {
            _ = createTab(url: curPeek.url, tier: .today, activate: true)
        }
    }

    func closePeek(notifyLayout: Bool = true) {
        if let curPeek = peekState {
            workspace.ephemeralEventHandlers.removeValue(forKey: curPeek.id)
        }
        peekState = nil
        if let handle = peekSurfaceHandle {
            peekSurfaceHandle = nil
            handle.teardown()
        }
        if notifyLayout {
            onLayoutChangeRequested?(true, false)
            if let curTab = activeTab, let mainHandle = surfacesByTabId[curTab.id] {
                onSurfaceFocusRequested?(mainHandle)
            }
        }
    }

    func peekGoBack() { peekSurfaceHandle?.goBack() }
    func peekGoForward() { peekSurfaceHandle?.goForward() }
    func peekReload() { peekSurfaceHandle?.reload() }

    func copyPeekURL() {
        guard let curPeek = peekState else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(curPeek.url, forType: .string)
        showToast(isZh ? "已复制预览页面链接" : "Copied preview link")
    }

    @discardableResult
    func adoptLiveSurfaceAsTab(
        _ handle: WebSurfaceHandle,
        url: String,
        title: String,
        inSpace targetSpaceId: String,
        afterTabId: String? = nil,
        activate: Bool = true
    ) -> ArkoTabRecord {
        let nextOrder = (tabs.filter { $0.spaceId == targetSpaceId }.map(\.sortOrder).max() ?? -1) + 1
        let rec = ArkoTabRecord(
            spaceId: targetSpaceId,
            tier: .today,
            url: url,
            title: title.isEmpty ? Self.displayDomain(for: url) : title,
            sortOrder: nextOrder
        )
        tabs.append(rec)
        Task { await persistence.upsertTab(rec) }

        handle.rebind(tabId: rec.id)
        handle.setPinnedNavigationContext(false)
        workspace.surfacesByTabId[rec.id] = handle
        let slot = workspace.tabSlot(for: rec.id)
        slot.activeBackend = handle.activeBackendKind
        slot.isLoading = handle.isLoading
        slot.progress = handle.estimatedProgress
        slot.canGoBack = handle.canGoBack
        slot.canGoForward = handle.canGoForward

        if let afterId = afterTabId,
           let srcTab = tabs.first(where: { $0.id == afterId && $0.spaceId == targetSpaceId && $0.tier == .today }) {
            reorderTab(
                sourceTabId: rec.id,
                targetTabId: srcTab.id,
                insertAfter: true,
                targetTier: .today,
                targetFolderId: srcTab.folderId
            )
        }

        if activate {
            selectTab(rec.id)
        } else {
            evictColdSurfacesIfNeeded(protecting: rec.id)
            workspace.notifyAllWindowsLayoutChanged()
        }
        return rec
    }
}
