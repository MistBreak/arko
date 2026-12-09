import { contextBridge, ipcRenderer } from 'electron'
import {
  UNCHANGED_FAVICON_TOKEN,
  type AgentToolStep,
  type AppUpdateState,
  type ArkoAPI,
  type BrowserImportProgressPayload,
  type BrowserProfile,
  type BrowserSnapshotState,
  type BrowserStateDeltaPayload,
  type ChatThread,
  type DownloadItemState,
  type FindInPageResultPayload,
  type InlineEditableTargetInfo,
  type InlineWriteStreamPayload,
  type OverlayLayerConfig,
  type QuotedSelectionPayload,
  type ShortcutCommand,
  type SplitViewState,
  type StreamChunkPayload,
  type TabGroup,
  type TabState
} from '@shared/types'

let cachedSnapshot: BrowserSnapshotState | null = null
let cachedSettingsJson = ''
let threadsStateSeq = 0
let pendingInitialFetch: Promise<BrowserSnapshotState> | null = null
const prevTabById = new Map<string, TabState>()
const prevGroupById = new Map<string, TabGroup>()

function applyStreamChunkToThreads(threads: ChatThread[], chunk: StreamChunkPayload): ChatThread[] {
  let changed = false
  const next = threads.map((th) => {
    if (th.id !== chunk.threadId) return th
    const nextMessages = th.messages.map((m) => {
      if (m.id !== chunk.messageId) return m
      changed = true
      let mergedSteps: AgentToolStep[] | undefined = m.toolSteps
      if (chunk.toolStep) {
        const existing = m.toolSteps ? [...m.toolSteps] : []
        const hitIdx = existing.findIndex((s) => s.id === chunk.toolStep!.id)
        if (hitIdx >= 0) existing[hitIdx] = chunk.toolStep
        else existing.push(chunk.toolStep)
        mergedSteps = existing
      }
      return {
        ...m,
        content: m.content + (chunk.deltaContent || ''),
        reasoning: (m.reasoning || '') + (chunk.deltaReasoning || ''),
        toolSteps: mergedSteps,
        referencedUrls: chunk.referencedUrls || m.referencedUrls,
        followUps: chunk.followUps || m.followUps,
        error: chunk.error || m.error,
        isStreaming: chunk.done ? false : true
      }
    })
    return { ...th, messages: nextMessages }
  })
  return changed ? next : threads
}

function isSameTabShallow(a: TabState, b: TabState): boolean {
  return (
    a.id === b.id &&
    a.profileId === b.profileId &&
    a.url === b.url &&
    a.title === b.title &&
    a.favicon === b.favicon &&
    a.isLoading === b.isLoading &&
    a.canGoBack === b.canGoBack &&
    a.canGoForward === b.canGoForward &&
    a.isPinned === b.isPinned &&
    a.isFavorite === b.isFavorite &&
    a.pinnedUrl === b.pinnedUrl &&
    a.isAudioPlaying === b.isAudioPlaying &&
    a.isMuted === b.isMuted &&
    a.isSensitive === b.isSensitive &&
    a.lastAccessedAt === b.lastAccessedAt &&
    a.groupId === b.groupId &&
    a.zoomFactor === b.zoomFactor &&
    a.isLoaded === b.isLoaded &&
    a.pageTone === b.pageTone &&
    a.pageTopColor === b.pageTopColor
  )
}

function isSameGroupShallow(a: TabGroup, b: TabGroup): boolean {
  return (
    a.id === b.id &&
    a.profileId === b.profileId &&
    a.title === b.title &&
    a.color === b.color &&
    a.collapsed === b.collapsed &&
    a.parentId === b.parentId &&
    a.zone === b.zone &&
    a.keepEmpty === b.keepEmpty
  )
}

function isSameProfileShallow(a: BrowserProfile, b: BrowserProfile): boolean {
  return (
    a.id === b.id &&
    a.name === b.name &&
    a.emoji === b.emoji &&
    a.accentColor === b.accentColor &&
    a.partition === b.partition &&
    a.profileLabel === b.profileLabel &&
    a.sourceProfileKey === b.sourceProfileKey
  )
}

function isSameSplitShallow(a: SplitViewState, b: SplitViewState): boolean {
  return (
    a.enabled === b.enabled &&
    a.leftTabId === b.leftTabId &&
    a.rightTabId === b.rightTabId &&
    a.activePane === b.activePane &&
    a.ratio === b.ratio
  )
}

function isSameDownloadShallow(a: DownloadItemState, b: DownloadItemState): boolean {
  return (
    a.id === b.id &&
    a.fileName === b.fileName &&
    a.url === b.url &&
    a.savePath === b.savePath &&
    a.receivedBytes === b.receivedBytes &&
    a.totalBytes === b.totalBytes &&
    a.state === b.state &&
    a.startedAt === b.startedAt
  )
}

function hydrateSnapshotPayload(
  incoming: BrowserSnapshotState | BrowserStateDeltaPayload
): BrowserSnapshotState | null {
  if (!('isDelta' in incoming) || !incoming.isDelta) {
    const full = incoming as BrowserSnapshotState
    prevTabById.clear()
    for (const t of full.allTabs) {
      prevTabById.set(t.id, t)
    }
    prevGroupById.clear()
    for (const g of full.allTabGroups) {
      prevGroupById.set(g.id, g)
    }
    cachedSettingsJson = JSON.stringify(full.settings)
    threadsStateSeq += 1
    const hydratedFull: BrowserSnapshotState = { ...full, threadsSeq: threadsStateSeq }
    cachedSnapshot = hydratedFull
    return hydratedFull
  }

  if (!cachedSnapshot) {
    return null
  }

  const nextAllTabs: TabState[] = new Array(incoming.allTabs.length)
  const seenIds = new Set<string>()
  for (let i = 0; i < incoming.allTabs.length; i++) {
    const raw = incoming.allTabs[i]
    const prev = prevTabById.get(raw.id)
    const resolvedFavicon =
      raw.favicon === UNCHANGED_FAVICON_TOKEN ? prev?.favicon : raw.favicon
    const resolvedTab: TabState =
      raw.favicon === UNCHANGED_FAVICON_TOKEN ? { ...raw, favicon: resolvedFavicon } : raw
    const finalTab = prev && isSameTabShallow(prev, resolvedTab) ? prev : resolvedTab
    nextAllTabs[i] = finalTab
    prevTabById.set(finalTab.id, finalTab)
    seenIds.add(finalTab.id)
  }
  if (prevTabById.size !== seenIds.size) {
    for (const id of prevTabById.keys()) {
      if (!seenIds.has(id)) prevTabById.delete(id)
    }
  }
  const sameAllTabs =
    cachedSnapshot.allTabs.length === nextAllTabs.length &&
    nextAllTabs.every((t, idx) => t === cachedSnapshot!.allTabs[idx])

  const rawProfileTabs = nextAllTabs.filter((t) => t.profileId === incoming.activeProfileId)
  const prevProfileTabs = cachedSnapshot.tabs
  const sameProfileTabs =
    prevProfileTabs.length === rawProfileTabs.length &&
    rawProfileTabs.every((t, idx) => t === prevProfileTabs[idx])

  const nextAllGroups: TabGroup[] = new Array(incoming.allTabGroups.length)
  const seenGroupIds = new Set<string>()
  for (let i = 0; i < incoming.allTabGroups.length; i++) {
    const rawG = incoming.allTabGroups[i]
    const prevG = prevGroupById.get(rawG.id)
    const finalG = prevG && isSameGroupShallow(prevG, rawG) ? prevG : rawG
    nextAllGroups[i] = finalG
    prevGroupById.set(finalG.id, finalG)
    seenGroupIds.add(finalG.id)
  }
  if (prevGroupById.size !== seenGroupIds.size) {
    for (const id of prevGroupById.keys()) {
      if (!seenGroupIds.has(id)) prevGroupById.delete(id)
    }
  }
  const sameAllGroups =
    cachedSnapshot.allTabGroups.length === nextAllGroups.length &&
    nextAllGroups.every((g, idx) => g === cachedSnapshot!.allTabGroups[idx])

  const rawTabGroups = nextAllGroups.filter((g) => g.profileId === incoming.activeProfileId)
  const sameTabGroups =
    cachedSnapshot.tabGroups.length === rawTabGroups.length &&
    rawTabGroups.every((g, idx) => g === cachedSnapshot!.tabGroups[idx])

  const sameProfiles =
    cachedSnapshot.profiles.length === incoming.profiles.length &&
    incoming.profiles.every((p, idx) => isSameProfileShallow(cachedSnapshot!.profiles[idx], p))

  const sameDownloads =
    cachedSnapshot.downloads.length === incoming.downloads.length &&
    incoming.downloads.every((d, idx) => isSameDownloadShallow(cachedSnapshot!.downloads[idx], d))

  const sameSplit = isSameSplitShallow(cachedSnapshot.splitView, incoming.splitView)

  const nextSettingsJson = JSON.stringify(incoming.settings)
  const sameSettings = nextSettingsJson === cachedSettingsJson
  if (!sameSettings) {
    cachedSettingsJson = nextSettingsJson
  }

  if (incoming.threads !== undefined) {
    threadsStateSeq += 1
  }

  const nextState: BrowserSnapshotState = {
    platform: incoming.platform,
    profiles: sameProfiles ? cachedSnapshot.profiles : incoming.profiles,
    activeProfileId: incoming.activeProfileId,
    tabs: sameProfileTabs ? prevProfileTabs : rawProfileTabs,
    tabGroups: sameTabGroups ? cachedSnapshot.tabGroups : rawTabGroups,
    allTabs: sameAllTabs ? cachedSnapshot.allTabs : nextAllTabs,
    allTabGroups: sameAllGroups ? cachedSnapshot.allTabGroups : nextAllGroups,
    activeTabByProfile: incoming.activeTabByProfile,
    splitByProfile: incoming.splitByProfile,
    activeTabId: incoming.activeTabId,
    splitView: sameSplit ? cachedSnapshot.splitView : incoming.splitView,
    bookmarks: incoming.bookmarks ?? cachedSnapshot.bookmarks,
    history: incoming.history ?? cachedSnapshot.history,
    memories: incoming.memories ?? cachedSnapshot.memories,
    downloads: sameDownloads ? cachedSnapshot.downloads : incoming.downloads,
    recentlyClosedCount: incoming.recentlyClosedCount,
    settings: sameSettings ? cachedSnapshot.settings : incoming.settings,
    threads: incoming.threads ?? cachedSnapshot.threads,
    threadsSeq: threadsStateSeq,
    aiSidebarOpen: incoming.aiSidebarOpen,
    updateState: incoming.updateState,
    connectedTools: incoming.connectedTools ?? cachedSnapshot.connectedTools,
    extensions: incoming.extensions ?? cachedSnapshot.extensions,
    accountState: incoming.accountState
  }

  cachedSnapshot = nextState
  return nextState
}

const fetchFullInitialState = (): Promise<BrowserSnapshotState> => {
  if (!pendingInitialFetch) {
    pendingInitialFetch = (
      ipcRenderer.invoke('arko:get-initial-state') as Promise<BrowserSnapshotState>
    )
      .then((initial) => hydrateSnapshotPayload(initial)!)
      .finally(() => {
        pendingInitialFetch = null
      })
  }
  return pendingInitialFetch
}

const arkoApi: ArkoAPI = {
  getInitialState: () => fetchFullInitialState(),

  onStateChanged: (cb) => {
    const handler = (
      _e: unknown,
      payload: BrowserSnapshotState | BrowserStateDeltaPayload
    ): void => {
      const hydrated = hydrateSnapshotPayload(payload)
      if (hydrated) {
        cb(hydrated)
      } else {
        void fetchFullInitialState().then((full) => cb(full))
      }
    }
    ipcRenderer.on('arko:state-changed', handler)
    return () => ipcRenderer.removeListener('arko:state-changed', handler)
  },

  onShortcut: (cb) => {
    const handler = (_e: unknown, cmd: ShortcutCommand): void => cb(cmd)
    ipcRenderer.on('arko:shortcut', handler)
    return () => ipcRenderer.removeListener('arko:shortcut', handler)
  },

  // Default Browser OS Registration
  getDefaultBrowserStatus: () => ipcRenderer.invoke('arko:get-default-browser-status'),
  setAsDefaultBrowser: (options) => ipcRenderer.invoke('arko:set-default-browser', options),
  openDefaultBrowserSystemSettings: () =>
    ipcRenderer.invoke('arko:open-default-browser-system-settings'),

  // One-Click App Updates
  getUpdateState: () => ipcRenderer.invoke('arko:get-update-state'),
  checkForUpdates: (silent) => ipcRenderer.invoke('arko:check-for-updates', silent),
  downloadUpdate: () => ipcRenderer.invoke('arko:download-update'),
  installUpdateAndRestart: () => ipcRenderer.invoke('arko:install-update'),
  onUpdateStateChanged: (cb) => {
    const handler = (_e: unknown, state: AppUpdateState): void => cb(state)
    ipcRenderer.on('arko:update-state', handler)
    return () => ipcRenderer.removeListener('arko:update-state', handler)
  },

  // First-Launch Onboarding & Browser Data Import
  detectImportBrowsers: () => ipcRenderer.invoke('arko:detect-import-browsers'),
  pickCustomBrowserImportPath: (browserId) =>
    ipcRenderer.invoke('arko:pick-custom-browser-import-path', browserId),
  executeBrowserImport: (request) => ipcRenderer.invoke('arko:execute-browser-import', request),
  onImportProgress: (cb) => {
    const handler = (_e: unknown, payload: BrowserImportProgressPayload): void => cb(payload)
    ipcRenderer.on('arko:import-progress', handler)
    return () => ipcRenderer.removeListener('arko:import-progress', handler)
  },
  completeOnboarding: () => ipcRenderer.invoke('arko:complete-onboarding'),
  resetOnboardingState: async () => {
    const state = (await ipcRenderer.invoke('arko:reset-onboarding-state')) as BrowserSnapshotState
    return hydrateSnapshotPayload(state)!
  },

  // Browser Extensions Ecosystem
  getExtensions: () => ipcRenderer.invoke('arko:get-extensions'),
  installUnpackedExtension: () => ipcRenderer.invoke('arko:install-unpacked-extension'),
  installWebStoreExtension: (urlOrId) =>
    ipcRenderer.invoke('arko:install-webstore-extension', urlOrId),
  toggleExtension: (extensionId, enabled) =>
    ipcRenderer.invoke('arko:toggle-extension', extensionId, enabled),
  removeExtension: (extensionId) => ipcRenderer.invoke('arko:remove-extension', extensionId),
  openExtensionPopup: (extensionId, anchor) =>
    ipcRenderer.invoke('arko:open-extension-popup', extensionId, anchor),
  openExtensionOptions: (extensionId) =>
    ipcRenderer.invoke('arko:open-extension-options', extensionId),

  // Connected Tools (Zero-OAuth Browser Session Context)
  getConnectedTools: () => ipcRenderer.invoke('arko:get-connected-tools'),
  connectTool: (toolId) => ipcRenderer.invoke('arko:connect-tool', toolId),
  disconnectTool: (toolId) => ipcRenderer.invoke('arko:disconnect-tool', toolId),
  setAutoConnectTools: (enabled) => ipcRenderer.invoke('arko:set-auto-connect-tools', enabled),

  // External AI Control (CLI & MCP)
  getExternalControlState: () => ipcRenderer.invoke('arko:get-external-control-state'),
  setExternalControlEnabled: (enabled) =>
    ipcRenderer.invoke('arko:set-external-control-enabled', enabled),
  installExternalCliAndSkill: () => ipcRenderer.invoke('arko:install-external-cli-skill'),
  rotateExternalControlToken: () => ipcRenderer.invoke('arko:rotate-external-control-token'),

  updateViewportBounds: (bounds) => {
    ipcRenderer.send('arko:update-viewport-bounds', bounds)
  },
  captureOverlaySnapshots: () => ipcRenderer.invoke('arko:capture-overlay-snapshots'),
  setOverlayVisibility: (hidden, focusShell) => {
    ipcRenderer.send('arko:set-overlay-visibility', hidden, Boolean(focusShell))
  },
  setOverlayActive: (active) => ipcRenderer.invoke('arko:set-overlay-active', active),
  setOverlayLayer: (config: OverlayLayerConfig) => {
    ipcRenderer.send('arko:set-overlay-layer', config)
  },

  // Split View
  openSplitView: (rightTabId) => ipcRenderer.invoke('arko:open-split-view', rightTabId),
  closeSplitView: (keepSide) => ipcRenderer.invoke('arko:close-split-view', keepSide),
  swapSplitPanes: () => ipcRenderer.invoke('arko:swap-split-panes'),
  setSplitActivePane: (side) => ipcRenderer.invoke('arko:set-split-active-pane', side),
  setSplitRatio: (ratio) => ipcRenderer.invoke('arko:set-split-ratio', ratio),

  // Tabs
  createTab: (url, options) => ipcRenderer.invoke('arko:create-tab', url, options),
  switchTab: (tabId) => ipcRenderer.invoke('arko:switch-tab', tabId),
  closeTab: (tabId) => ipcRenderer.invoke('arko:close-tab', tabId),
  reopenClosedTab: () => ipcRenderer.invoke('arko:reopen-closed-tab'),
  duplicateTab: (tabId) => ipcRenderer.invoke('arko:duplicate-tab', tabId),
  reorderTab: (sourceTabId, targetTabId, position, targetZone) =>
    ipcRenderer.invoke('arko:reorder-tab', sourceTabId, targetTabId, position, targetZone),
  moveTabToZone: (tabId, targetZone) =>
    ipcRenderer.invoke('arko:move-tab-to-zone', tabId, targetZone),
  closeOtherTabs: (tabId) => ipcRenderer.invoke('arko:close-other-tabs', tabId),
  clearUnpinnedTabs: (profileId) => ipcRenderer.invoke('arko:clear-unpinned-tabs', profileId),
  pinTab: (tabId, pinned) => ipcRenderer.invoke('arko:pin-tab', tabId, pinned),
  setTabPinState: (tabId, mode) => ipcRenderer.invoke('arko:set-tab-pin-state', tabId, mode),
  resetPinnedTab: (tabId) => ipcRenderer.invoke('arko:reset-pinned-tab', tabId),
  closePinnedTab: (tabId) => ipcRenderer.invoke('arko:close-pinned-tab', tabId),
  preconnectUrl: (urlOrInput) => ipcRenderer.send('arko:preconnect-url', urlOrInput),
  navigate: (input, tabId) => ipcRenderer.invoke('arko:navigate', input, tabId),
  goBack: () => ipcRenderer.invoke('arko:go-back'),
  goForward: () => ipcRenderer.invoke('arko:go-forward'),
  reload: () => ipcRenderer.invoke('arko:reload'),
  setPageZoom: (action, tabId) => ipcRenderer.invoke('arko:set-page-zoom', action, tabId),
  toggleMuteTab: (tabId) => ipcRenderer.invoke('arko:toggle-mute-tab', tabId),
  openDevTools: () => ipcRenderer.invoke('arko:open-devtools'),
  findInPage: (text, forward) => ipcRenderer.invoke('arko:find-in-page', text, forward),
  stopFindInPage: () => ipcRenderer.invoke('arko:stop-find-in-page'),
  onFindInPageResult: (cb) => {
    const handler = (_e: unknown, payload: FindInPageResultPayload): void => cb(payload)
    ipcRenderer.on('arko:find-in-page-result', handler)
    return () => ipcRenderer.removeListener('arko:find-in-page-result', handler)
  },

  // Tab Groups & AI Organizer
  createTabGroup: (title, color, tabIds, options) =>
    ipcRenderer.invoke('arko:create-tab-group', title, color, tabIds, options),
  updateTabGroup: (groupId, partial) =>
    ipcRenderer.invoke('arko:update-tab-group', groupId, partial),
  assignTabToGroup: (tabId, groupId) =>
    ipcRenderer.invoke('arko:assign-tab-to-group', tabId, groupId),
  toggleTabGroupCollapsed: (groupId) =>
    ipcRenderer.invoke('arko:toggle-tab-group-collapsed', groupId),
  deleteTabGroup: (groupId) => ipcRenderer.invoke('arko:delete-tab-group', groupId),
  organizeTabsByAI: () => ipcRenderer.invoke('arko:organize-tabs-by-ai'),

  // Profiles
  switchProfile: (profileId) => ipcRenderer.invoke('arko:switch-profile', profileId),
  cycleProfile: (direction) => ipcRenderer.invoke('arko:cycle-profile', direction),
  createProfile: (name, emoji, accentColor) =>
    ipcRenderer.invoke('arko:create-profile', name, emoji, accentColor),
  updateProfile: (profileId, partial) =>
    ipcRenderer.invoke('arko:update-profile', profileId, partial),
  deleteProfile: (profileId) => ipcRenderer.invoke('arko:delete-profile', profileId),

  // Bookmarks, History, Downloads & Reader
  toggleBookmark: (url, title, favicon) =>
    ipcRenderer.invoke('arko:toggle-bookmark', url, title, favicon),
  removeBookmark: (bookmarkId) => ipcRenderer.invoke('arko:remove-bookmark', bookmarkId),
  clearHistory: () => ipcRenderer.invoke('arko:clear-history'),
  clearCompletedDownloads: () => ipcRenderer.invoke('arko:clear-completed-downloads'),
  extractReaderArticle: (tabId) => ipcRenderer.invoke('arko:extract-reader-article', tabId),

  // Arko Memory
  addMemory: (content, category, source) =>
    ipcRenderer.invoke('arko:add-memory', content, category, source),
  toggleMemory: (memoryId, enabled) =>
    ipcRenderer.invoke('arko:toggle-memory', memoryId, enabled),
  deleteMemory: (memoryId) => ipcRenderer.invoke('arko:delete-memory', memoryId),

  // Settings, Arko Account & Model Providers
  getAccountState: () => ipcRenderer.invoke('arko:get-account-state'),
  getAuthCapabilities: () => ipcRenderer.invoke('arko:get-auth-capabilities'),
  getRegisterCaptcha: () => ipcRenderer.invoke('arko:get-register-captcha'),
  sendEmailVerificationCode: (params) =>
    ipcRenderer.invoke('arko:send-email-verification-code', params),
  registerAccount: (params) => ipcRenderer.invoke('arko:register-account', params),
  loginAccount: (params) => ipcRenderer.invoke('arko:login-account', params),
  verifyTwoFactorLogin: (params) => ipcRenderer.invoke('arko:verify-2fa-login', params),
  sendPasswordResetEmail: (email) => ipcRenderer.invoke('arko:send-password-reset-email', email),
  logoutAccount: () => ipcRenderer.invoke('arko:logout-account'),
  refreshAccountProfile: () => ipcRenderer.invoke('arko:refresh-account-profile'),
  redeemAccountCode: (code) => ipcRenderer.invoke('arko:redeem-account-code', code),
  quoteTopUpAmount: (amount) => ipcRenderer.invoke('arko:quote-topup-amount', amount),
  createTopUpQrOrder: (params) => ipcRenderer.invoke('arko:create-topup-qr-order', params),
  checkTopUpOrderStatus: (tradeNo) => ipcRenderer.invoke('arko:check-topup-order-status', tradeNo),
  purchaseSubscriptionWithBalance: (planId) =>
    ipcRenderer.invoke('arko:purchase-subscription-balance', planId),
  updateSettings: (partial) => ipcRenderer.invoke('arko:update-settings', partial),
  selectCodingWorkspace: () => ipcRenderer.invoke('arko:select-coding-workspace'),
  clearCodingWorkspace: () => ipcRenderer.invoke('arko:clear-coding-workspace'),
  setAISidebarOpen: (open) => ipcRenderer.invoke('arko:set-ai-sidebar-open', open),
  testProviderConnection: (provider, modelId) =>
    ipcRenderer.invoke('arko:test-provider-connection', provider, modelId),
  fetchProviderModels: (provider) => ipcRenderer.invoke('arko:fetch-provider-models', provider),
  queryProviderQuota: (provider) => ipcRenderer.invoke('arko:query-provider-quota', provider),
  getLocalCliStatuses: () => ipcRenderer.invoke('arko:get-local-cli-statuses'),

  // Context, Skills & Chat
  extractPageContext: (tabId) => ipcRenderer.invoke('arko:extract-page-context', tabId),
  captureActiveTabScreenshot: (tabId) =>
    ipcRenderer.invoke('arko:capture-active-tab-screenshot', tabId),
  executeLocalSkill: (commandInput, tabId) =>
    ipcRenderer.invoke('arko:execute-local-skill', commandInput, tabId),
  revealInFinder: (filePath) => ipcRenderer.invoke('arko:reveal-in-finder', filePath),
  openExternalUrl: (url) => ipcRenderer.invoke('arko:open-external-url', url),
  createThread: () => ipcRenderer.invoke('arko:create-thread'),
  deleteThread: (threadId) => ipcRenderer.invoke('arko:delete-thread', threadId),
  openChatAsTab: (threadId) => ipcRenderer.invoke('arko:open-chat-as-tab', threadId),
  dockChatTabToSidebar: (tabId, threadId) =>
    ipcRenderer.invoke('arko:dock-chat-tab-to-sidebar', tabId, threadId),
  sendChatMessage: (params) => ipcRenderer.invoke('arko:send-chat-message', params),
  editAndResendUserMessage: (params) =>
    ipcRenderer.invoke('arko:edit-and-resend-user-message', params),
  regenerateLastReply: (threadId) => ipcRenderer.invoke('arko:regenerate-last-reply', threadId),
  abortChatStream: (threadId) => ipcRenderer.invoke('arko:abort-chat-stream', threadId),

  onChatStreamChunk: (cb) => {
    const handler = (_e: unknown, payload: StreamChunkPayload): void => {
      if (cachedSnapshot) {
        const updatedThreads = applyStreamChunkToThreads(cachedSnapshot.threads, payload)
        if (updatedThreads !== cachedSnapshot.threads) {
          cachedSnapshot = { ...cachedSnapshot, threads: updatedThreads }
        }
      }
      cb(payload)
    }
    ipcRenderer.on('arko:chat-stream-chunk', handler)
    return () => ipcRenderer.removeListener('arko:chat-stream-chunk', handler)
  },

  onSelectionQuoted: (cb) => {
    const handler = (_e: unknown, payload: QuotedSelectionPayload): void => cb(payload)
    ipcRenderer.on('arko:selection-quoted', handler)
    return () => ipcRenderer.removeListener('arko:selection-quoted', handler)
  },

  onExternalLinkDrag: (cb) => {
    const handler = (_e: unknown, payload: { url: string; title?: string } | null): void =>
      cb(payload)
    ipcRenderer.on('arko:external-link-drag', handler)
    return () => ipcRenderer.removeListener('arko:external-link-drag', handler)
  },

  // Inline Write & Webpage Form Preview Fill
  inspectInlineWriteTarget: (tabId, preferredMode) =>
    ipcRenderer.invoke('arko:inspect-inline-write-target', tabId, preferredMode),

  onInlineWriteRequested: (cb) => {
    const handler = (_e: unknown, target: InlineEditableTargetInfo): void => cb(target)
    ipcRenderer.on('arko:inline-write-requested', handler)
    return () => ipcRenderer.removeListener('arko:inline-write-requested', handler)
  },

  startInlineWriteStream: (params) =>
    ipcRenderer.invoke('arko:start-inline-write-stream', params),

  abortInlineWriteStream: (requestId) =>
    ipcRenderer.invoke('arko:abort-inline-write-stream', requestId),

  onInlineWriteChunk: (cb) => {
    const handler = (_e: unknown, payload: InlineWriteStreamPayload): void => cb(payload)
    ipcRenderer.on('arko:inline-write-chunk', handler)
    return () => ipcRenderer.removeListener('arko:inline-write-chunk', handler)
  },

  applyInlineWriteResult: (params) =>
    ipcRenderer.invoke('arko:apply-inline-write-result', params),

  generateFormFillPreview: (params) =>
    ipcRenderer.invoke('arko:generate-form-fill-preview', params),

  applyFormFillValues: (params) => ipcRenderer.invoke('arko:apply-form-fill-values', params)
}

contextBridge.exposeInMainWorld('arko', arkoApi)
