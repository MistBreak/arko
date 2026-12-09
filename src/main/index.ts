import { app, BrowserWindow, ipcMain, Menu, nativeImage, shell, WebContentsView } from 'electron'
import { existsSync } from 'fs'
import { join } from 'path'
import { PersistenceStore } from './store'
import { AIService } from './ai-service'
import { inspectAllLocalClis } from './local-cli'
import { AccountService } from './account-service'
import { BrowserManager } from './browser-manager'
import { ExternalControlServer } from './control-server'
import {
  extractExternalUrlsFromArgv,
  getDefaultBrowserStatus,
  openDefaultBrowserSystemSettings,
  parseExternalNavigationTarget,
  setAsDefaultBrowser
} from './default-browser'
import { UpdateManager } from './updater'
import { NEW_TAB_URL } from '@shared/constants'
import { tr } from '@shared/i18n'
import type {
  AIProviderConfig,
  AppLanguage,
  AppSettings,
  BrowserImportRequest,
  BrowserProfile,
  ChatMention,
  ConnectedToolId,
  DualViewportBounds,
  ImportBrowserId,
  InlineWriteActionPreset,
  MemoryItem,
  OverlayLayerConfig,
  SplitPaneSide,
  TabGroupColor,
  TabPinMode,
  ViewportBounds,
  WebFormFieldInfo
} from '@shared/types'

let mainWindow: BrowserWindow | null = null
let browserManager: BrowserManager | null = null
let updateManager: UpdateManager | null = null
let controlServer: ExternalControlServer | null = null
let lastMenuDefaultState: boolean | null = null
let recreateMainWindowIfClosed: (() => BrowserWindow) | null = null
const pendingExternalTargets: string[] = []

function flushPendingExternalTargets(): void {
  if (!browserManager || !mainWindow || mainWindow.isDestroyed()) return
  if (pendingExternalTargets.length === 0) return
  const targets = pendingExternalTargets.splice(0, pendingExternalTargets.length)
  if (mainWindow.isMinimized()) mainWindow.restore()
  mainWindow.show()
  mainWindow.focus()
  for (const url of targets) {
    void browserManager.createTab(url, { background: false })
  }
}

function handleExternalOpenInput(rawInput: string): void {
  const target = parseExternalNavigationTarget(rawInput)
  if (!target) return

  if (!mainWindow && recreateMainWindowIfClosed) {
    mainWindow = recreateMainWindowIfClosed()
  }

  if (browserManager && mainWindow && !mainWindow.isDestroyed()) {
    if (mainWindow.isMinimized()) mainWindow.restore()
    mainWindow.show()
    mainWindow.focus()
    void browserManager.createTab(target, { background: false })
    return
  }

  if (pendingExternalTargets[pendingExternalTargets.length - 1] !== target) {
    pendingExternalTargets.push(target)
  }
}

function resolveAppIconPath(): string | null {
  const candidates = [
    join(process.cwd(), 'resources/icon.png'),
    join(app.getAppPath(), 'resources/icon.png'),
    join(__dirname, '../../resources/icon.png')
  ]
  return candidates.find((candidate) => existsSync(candidate)) ?? null
}

function loadAppIcon(): Electron.NativeImage | undefined {
  const iconPath = resolveAppIconPath()
  if (!iconPath) return undefined
  const image = nativeImage.createFromPath(iconPath)
  return image.isEmpty() ? undefined : image
}

function createMainWindow(
  store: PersistenceStore,
  aiService: AIService,
  updater: UpdateManager,
  accountService: AccountService
): BrowserWindow {
  const isMac = process.platform === 'darwin'
  const isInitDark = store.settings.theme !== 'light'

  const win = new BrowserWindow({
    width: 1440,
    height: 920,
    minWidth: 920,
    minHeight: 600,
    show: false,
    title: 'Arko',
    icon: loadAppIcon(),
    ...(isMac
      ? {
          titleBarStyle: 'hiddenInset' as const,
          trafficLightPosition: { x: 16, y: 15 },
          vibrancy: 'under-window' as const,
          visualEffectState: 'active' as const
        }
      : {
          titleBarStyle: 'hidden' as const,
          titleBarOverlay: {
            color: isInitDark ? '#19191B' : '#F4F4F5',
            symbolColor: isInitDark ? '#E4E4E7' : '#27272A',
            height: 42
          }
        }),
    backgroundColor: isMac ? '#00000000' : isInitDark ? '#19191B' : '#F4F4F5',
    webPreferences: {
      preload: join(__dirname, '../preload/index.js'),
      sandbox: true,
      contextIsolation: true,
      nodeIntegration: false
    }
  })

  // Enforce strict Content-Security-Policy on packaged shell renderer responses
  if (!process.env['ELECTRON_RENDERER_URL']) {
    win.webContents.session.webRequest.onHeadersReceived(
      { urls: ['file://*/*'] },
      (details, callback) => {
        callback({
          responseHeaders: {
            ...details.responseHeaders,
            'Content-Security-Policy': [
              "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https: http:; font-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'self'; frame-ancestors 'none'; form-action 'none'"
            ]
          }
        })
      }
    )
  }

  browserManager = new BrowserManager(
    win,
    store,
    aiService,
    () => updater.getState(),
    () => accountService.getState()
  )
  browserManager.syncWindowTitleBarOverlay()

  // Allow dedicated zero-copy top-layer Overlay Portal WebContentsView while blocking external shell navigation
  win.webContents.setWindowOpenHandler(({ url, frameName }) => {
    if (frameName === 'arko-overlay-layer') {
      return {
        action: 'allow',
        overrideBrowserWindowOptions: {
          transparent: true,
          backgroundColor: '#00000000'
        },
        createWindow: (options) => {
          const guestWc = (options as { webContents?: Electron.WebContents }).webContents
          const overlayView = new WebContentsView(
            guestWc
              ? { webContents: guestWc, webPreferences: options.webPreferences }
              : { webPreferences: { ...options.webPreferences, transparent: true } }
          )
          overlayView.setBackgroundColor('#00000000')
          browserManager?.attachOverlayPortalView(overlayView)
          return overlayView.webContents
        }
      }
    }
    if (url && /^https?:\/\//i.test(url)) {
      void browserManager?.createTab(url)
    }
    return { action: 'deny' }
  })

  win.webContents.on('will-navigate', (event, url) => {
    const devUrl = process.env['ELECTRON_RENDERER_URL']
    if ((devUrl && url.startsWith(devUrl)) || url.startsWith('file://')) {
      return
    }
    event.preventDefault()
    if (url && /^https?:\/\//i.test(url)) {
      void browserManager?.createTab(url)
    }
  })

  win.on('ready-to-show', () => {
    win.show()
    browserManager?.syncViewsLayout()
    if (accountService.getState().authenticated) {
      setTimeout(() => {
        void accountService.refreshProfile().then((res) => {
          if (res.models && res.models.length > 0) {
            browserManager?.applyCloudModels(res.models, false)
          }
        })
      }, 1500)
    }
    if (store.settings.autoCheckUpdates !== false) {
      setTimeout(() => {
        void updater.checkForUpdates(true)
      }, 4500)
    }
    flushPendingExternalTargets()
  })

  win.on('focus', () => {
    const currentDefault = getDefaultBrowserStatus().isDefault
    if (lastMenuDefaultState !== null && currentDefault !== lastMenuDefaultState) {
      buildAppMenu(store.settings.language)
    }
  })

  if (process.env['ELECTRON_RENDERER_URL']) {
    void win.loadURL(process.env['ELECTRON_RENDERER_URL'])
  } else {
    void win.loadFile(join(__dirname, '../renderer/index.html'))
  }

  win.on('closed', () => {
    if (mainWindow === win) {
      mainWindow = null
      browserManager = null
    }
  })

  return win
}

function buildAppMenu(lang?: AppLanguage): void {
  const isMac = process.platform === 'darwin'
  const defaultStatus = getDefaultBrowserStatus()
  lastMenuDefaultState = defaultStatus.isDefault

  const defaultBrowserMenuItem: Electron.MenuItemConstructorOptions = {
    label: defaultStatus.isDefault
      ? tr(lang, '✓ Default Web Browser', '✓ 已是默认浏览器')
      : tr(lang, 'Set as Default Browser…', '设为默认浏览器…'),
    click: () => {
      if (defaultStatus.isDefault) {
        browserManager?.emitShortcut('open-general-settings')
        return
      }
      void setAsDefaultBrowser().then(() => {
        buildAppMenu(browserManager?.store.settings.language)
        browserManager?.emitShortcut('open-general-settings')
      })
    }
  }

  const template: Electron.MenuItemConstructorOptions[] = [
    ...(isMac
      ? [
          {
            label: app.name,
            submenu: [
              { role: 'about' as const, label: tr(lang, 'About Arko', '关于 Arko Browser') },
              {
                label: tr(lang, 'Check for Updates…', '检查更新…'),
                click: () => {
                  browserManager?.emitShortcut('check-for-updates')
                  void updateManager?.checkForUpdates(false)
                }
              },
              defaultBrowserMenuItem,
              { type: 'separator' as const },
              {
                label: tr(lang, 'Arko Account…', 'Arko 账号中心…'),
                click: () => browserManager?.emitShortcut('open-account-settings')
              },
              {
                label: tr(lang, 'Settings & Models…', '偏好设置与模型…'),
                accelerator: 'CmdOrCtrl+,',
                click: () => browserManager?.emitShortcut('open-settings')
              },
              {
                label: tr(lang, 'Connect your Tools…', '连接你的常用工具 (Connect Tools)…'),
                click: () => browserManager?.emitShortcut('open-connect-tools')
              },
              {
                label: tr(lang, 'Manage Extensions…', '管理浏览器扩展插件…'),
                click: () => browserManager?.emitShortcut('open-extensions')
              },
              {
                label: tr(
                  lang,
                  'Import Browser Data (Arc / Dia / Chrome)…',
                  '从其他浏览器导入数据 (Arc / Dia / Chrome)…'
                ),
                click: () => browserManager?.emitShortcut('open-import-data')
              },
              {
                label: tr(lang, 'Manage Personal Memory…', '管理 Arko 个人记忆库…'),
                click: () => browserManager?.emitShortcut('open-memory-settings')
              },
              {
                label: tr(lang, 'Manage Custom /Skills…', '管理自定义 /Skills 技能…'),
                click: () => browserManager?.emitShortcut('open-skills-editor')
              },
              { type: 'separator' as const },
              { role: 'hide' as const },
              { role: 'hideOthers' as const },
              { role: 'unhide' as const },
              { type: 'separator' as const },
              { role: 'quit' as const, label: tr(lang, 'Quit Arko', '退出 Arko') }
            ]
          }
        ]
      : []),
    {
      label: tr(lang, 'File', '文件'),
      submenu: [
        {
          label: tr(lang, 'New Tab', '新建标签页'),
          accelerator: 'CmdOrCtrl+T',
          click: () => {
            browserManager?.emitShortcut('new-tab')
          }
        },
        {
          label: tr(lang, 'New AI Chat Tab', '新建独立 AI 对话标签页'),
          click: () => {
            void browserManager?.openChatAsTab()
          }
        },
        {
          label: tr(lang, 'Reopen Closed Tab', '重新打开刚关闭的标签页'),
          accelerator: 'Shift+CmdOrCtrl+T',
          click: () => {
            void browserManager?.reopenClosedTab()
            browserManager?.emitShortcut('reopen-closed-tab')
          }
        },
        {
          label: tr(lang, 'Focus Smart Command Bar', '聚焦统一智能栏'),
          accelerator: 'CmdOrCtrl+L',
          click: () => browserManager?.emitShortcut('focus-omnibox')
        },
        {
          label: tr(lang, 'Inline Write / Form Preview Fill', '网页输入框内联帮写 / 表单填充'),
          accelerator: 'CmdOrCtrl+J',
          click: () => {
            void browserManager?.triggerInlineWriteRequest()
            browserManager?.emitShortcut('open-inline-write')
          }
        },
        { type: 'separator' },
        {
          label: tr(lang, 'Save Page As…', '网页另存为…'),
          accelerator: 'Alt+CmdOrCtrl+S',
          click: () => {
            void browserManager?.saveActivePage()
          }
        },
        {
          label: tr(lang, 'Export Page as Markdown (/markdown)', '导出当前网页为 Markdown (/markdown)'),
          click: () => {
            void browserManager?.executeLocalSkill('/markdown')
          }
        },
        {
          label: tr(lang, 'Capture HD Screenshot (/screenshot)', '网页高清截图保存 (/screenshot)'),
          click: () => {
            void browserManager?.executeLocalSkill('/screenshot')
          }
        },
        ...(!isMac
          ? [
              { type: 'separator' as const },
              {
                label: tr(
                  lang,
                  'Import Browser Data (Arc / Dia / Chrome)…',
                  '从其他浏览器导入数据 (Arc / Dia / Chrome)…'
                ),
                click: () => browserManager?.emitShortcut('open-import-data')
              },
              {
                label: tr(lang, 'Check for Updates…', '检查更新…'),
                click: () => {
                  browserManager?.emitShortcut('check-for-updates')
                  void updateManager?.checkForUpdates(false)
                }
              },
              defaultBrowserMenuItem,
              {
                label: tr(lang, 'Settings…', '偏好设置…'),
                accelerator: 'CmdOrCtrl+,',
                click: () => browserManager?.emitShortcut('open-settings')
              }
            ]
          : []),
        { type: 'separator' },
        {
          label: tr(lang, 'Close Tab', '关闭当前标签页'),
          accelerator: 'CmdOrCtrl+W',
          click: () => {
            browserManager?.closeActiveTabShortcut()
          }
        }
      ]
    },
    {
      label: tr(lang, 'Edit', '编辑'),
      submenu: [
        { role: 'undo' },
        { role: 'redo' },
        { type: 'separator' },
        { role: 'cut' },
        { role: 'copy' },
        { role: 'paste' },
        { role: 'selectAll' }
      ]
    },
    {
      label: tr(lang, 'View & AI', '视图与 AI'),
      submenu: [
        {
          label: tr(lang, 'Toggle Arko AI Sidebar', '开关 Arko AI 侧边栏'),
          accelerator: 'CmdOrCtrl+E',
          click: () => {
            if (!browserManager) return
            browserManager.emitShortcut('toggle-ai-sidebar')
            const snap = browserManager.getSnapshot()
            browserManager.setAISidebarOpen(!snap.aiSidebarOpen)
          }
        },
        {
          label: tr(lang, 'AI Organize Tab Groups (/organize)', 'AI 智能整理打开的标签页分组 (/organize)'),
          click: () => {
            void browserManager?.organizeTabsByAI()
          }
        },
        {
          label: tr(lang, 'Calm Reader View', '沉浸阅读视图 (Calm Reader)'),
          accelerator: 'Shift+CmdOrCtrl+R',
          click: () => browserManager?.emitShortcut('toggle-reader-view')
        },
        {
          label: tr(lang, 'Side-by-Side Split View', '左右并排分屏视图 (Split View)'),
          accelerator: 'Shift+CmdOrCtrl+\\',
          click: () => {
            browserManager?.toggleSplitView()
            browserManager?.emitShortcut('toggle-split-view')
          }
        },
        {
          label: tr(lang, 'Switch Horizontal / Vertical Sidebar', '切换水平 / 垂直标签栏'),
          accelerator: 'CmdOrCtrl+\\',
          click: () => {
            if (!browserManager) return
            const cur = browserManager.store.settings.layoutMode
            browserManager.updateSettings({
              layoutMode: cur === 'horizontal' ? 'vertical' : 'horizontal',
              sidebarCollapsed: false
            })
          }
        },
        {
          label: tr(lang, 'Toggle Sidebar / Focus Mode', '收起 / 展开左侧标签栏 (Focus Mode)'),
          accelerator: 'Shift+CmdOrCtrl+S',
          click: () => {
            browserManager?.toggleFocusChrome()
          }
        },
        { type: 'separator' },
        {
          label: tr(lang, 'Previous Space (Profile)', '切换至上一个空间 (Space)'),
          accelerator: 'Ctrl+Alt+Left',
          click: () => {
            browserManager?.cycleProfile(-1)
            browserManager?.emitShortcut('switch-profile-prev')
          }
        },
        {
          label: tr(lang, 'Next Space (Profile)', '切换至下一个空间 (Space)'),
          accelerator: 'Ctrl+Alt+Right',
          click: () => {
            browserManager?.cycleProfile(1)
            browserManager?.emitShortcut('switch-profile-next')
          }
        },
        { type: 'separator' },
        {
          label: tr(lang, 'Reload Page', '重新加载页面'),
          accelerator: 'CmdOrCtrl+R',
          click: () => browserManager?.reload()
        },
        {
          label: tr(lang, 'Zoom In', '放大网页'),
          accelerator: 'CmdOrCtrl+Plus',
          click: () => browserManager?.setPageZoom('in')
        },
        {
          label: tr(lang, 'Zoom Out', '缩小网页'),
          accelerator: 'CmdOrCtrl+-',
          click: () => browserManager?.setPageZoom('out')
        },
        {
          label: tr(lang, 'Actual Size (100%)', '实际大小 (100%)'),
          accelerator: 'CmdOrCtrl+0',
          click: () => browserManager?.setPageZoom('reset')
        },
        { type: 'separator' },
        {
          label: tr(lang, 'Find in Page…', '页内查找…'),
          accelerator: 'CmdOrCtrl+F',
          click: () => browserManager?.emitShortcut('find-in-page')
        },
        {
          label: tr(lang, 'Bookmark Current Page', '收藏当前页面'),
          accelerator: 'CmdOrCtrl+D',
          click: () => browserManager?.emitShortcut('bookmark-page')
        },
        { type: 'separator' },
        {
          label: tr(lang, 'Developer Tools', '开发者工具'),
          accelerator: 'Alt+CmdOrCtrl+I',
          click: () => browserManager?.openDevTools()
        }
      ]
    },
    {
      label: tr(lang, 'Window', '窗口'),
      submenu: [{ role: 'minimize' }, { role: 'zoom' }, { role: 'front' }]
    }
  ]

  Menu.setApplicationMenu(Menu.buildFromTemplate(template))
}

function registerIpcHandlers(
  aiService: AIService,
  updater: UpdateManager,
  accountService: AccountService
): void {
  ipcMain.handle('arko:get-initial-state', () => {
    return browserManager!.getSnapshot(true)
  })

  ipcMain.on('arko:preconnect-url', (_e, urlOrInput: string) => {
    browserManager?.preconnectUrl(urlOrInput)
  })

  // Default Browser OS Registration IPC
  ipcMain.handle('arko:get-default-browser-status', () => {
    return getDefaultBrowserStatus()
  })

  ipcMain.handle(
    'arko:set-default-browser',
    async (_e, options?: { openSystemSettings?: boolean }) => {
      const res = await setAsDefaultBrowser(options)
      buildAppMenu(browserManager?.store.settings.language)
      return res
    }
  )

  ipcMain.handle('arko:open-default-browser-system-settings', async () => {
    return await openDefaultBrowserSystemSettings()
  })

  // One-Click Update IPC
  ipcMain.handle('arko:get-update-state', () => {
    return updater.getState()
  })

  ipcMain.handle('arko:check-for-updates', async (_e, silent?: boolean) => {
    return await updater.checkForUpdates(Boolean(silent))
  })

  ipcMain.handle('arko:download-update', async () => {
    return await updater.downloadUpdate()
  })

  ipcMain.handle('arko:install-update', async () => {
    return await updater.installUpdateAndRestart()
  })

  // First-Launch Onboarding & Browser Data Import IPC
  ipcMain.handle('arko:detect-import-browsers', () => {
    return browserManager?.detectImportBrowsers() ?? []
  })

  ipcMain.handle(
    'arko:pick-custom-browser-import-path',
    async (_e, browserId: ImportBrowserId) => {
      return (await browserManager?.pickCustomBrowserImportPath(browserId)) ?? null
    }
  )

  ipcMain.handle('arko:execute-browser-import', async (_e, request: BrowserImportRequest) => {
    return (
      (await browserManager?.executeBrowserImport(request)) ?? {
        ok: false,
        browserId: request.browserId,
        spacesCreated: 0,
        favoritesImported: 0,
        pinnedTabsImported: 0,
        tabGroupsCreated: 0,
        bookmarksImported: 0,
        historyImported: 0,
        error: 'BrowserManager not ready'
      }
    )
  })

  ipcMain.handle('arko:complete-onboarding', () => {
    return browserManager!.completeOnboarding()
  })

  ipcMain.handle('arko:reset-onboarding-state', () => {
    return browserManager!.resetOnboardingState()
  })

  // Browser Extensions Ecosystem IPC
  ipcMain.handle('arko:get-extensions', () => {
    return browserManager?.getExtensions() ?? []
  })

  ipcMain.handle('arko:install-unpacked-extension', async () => {
    return (
      (await browserManager?.installUnpackedExtension()) ?? {
        ok: false,
        error: 'BrowserManager not ready'
      }
    )
  })

  ipcMain.handle('arko:install-webstore-extension', async (_e, urlOrId: string) => {
    return (
      (await browserManager?.installWebStoreExtension(urlOrId)) ?? {
        ok: false,
        error: 'BrowserManager not ready'
      }
    )
  })

  ipcMain.handle('arko:toggle-extension', async (_e, extensionId: string, enabled: boolean) => {
    return (await browserManager?.toggleExtension(extensionId, enabled)) ?? []
  })

  ipcMain.handle('arko:remove-extension', async (_e, extensionId: string) => {
    return (await browserManager?.removeExtension(extensionId)) ?? []
  })

  ipcMain.handle(
    'arko:open-extension-popup',
    async (_e, extensionId: string, anchor?: { x: number; y: number }) => {
      return (
        (await browserManager?.openExtensionPopup(extensionId, anchor)) ?? {
          ok: false,
          error: 'BrowserManager not ready'
        }
      )
    }
  )

  ipcMain.handle('arko:open-extension-options', async (_e, extensionId: string) => {
    return (await browserManager?.openExtensionOptions(extensionId)) ?? false
  })

  // Connected Tools IPC
  ipcMain.handle('arko:get-connected-tools', async () => {
    return (await browserManager?.getConnectedTools()) ?? []
  })

  ipcMain.handle('arko:connect-tool', async (_e, toolId: ConnectedToolId) => {
    return (
      (await browserManager?.connectTool(toolId)) ?? {
        ok: false,
        tools: []
      }
    )
  })

  ipcMain.handle('arko:disconnect-tool', async (_e, toolId: ConnectedToolId) => {
    return (await browserManager?.disconnectTool(toolId)) ?? []
  })

  ipcMain.handle('arko:set-auto-connect-tools', async (_e, enabled: boolean) => {
    return (await browserManager?.setAutoConnectTools(enabled)) ?? []
  })

  ipcMain.handle('arko:open-external-url', async (_e, url: string) => {
    if (url && /^https?:\/\//i.test(url)) {
      await shell.openExternal(url)
    }
  })

  ipcMain.on(
    'arko:update-viewport-bounds',
    (_e, bounds: ViewportBounds | DualViewportBounds) => {
      browserManager?.updateViewportBounds(bounds)
    }
  )

  ipcMain.handle(
    'arko:update-viewport-bounds',
    (_e, bounds: ViewportBounds | DualViewportBounds) => {
      browserManager?.updateViewportBounds(bounds)
    }
  )

  ipcMain.handle('arko:capture-overlay-snapshots', async () => {
    return (
      (await browserManager?.captureOverlaySnapshots()) ?? { primary: null, secondary: null }
    )
  })

  ipcMain.on('arko:set-overlay-visibility', (_e, hidden: boolean, focusShell?: boolean) => {
    browserManager?.setOverlayVisibility(Boolean(hidden), Boolean(focusShell))
  })

  ipcMain.handle('arko:set-overlay-active', async (_e, active: boolean) => {
    return (await browserManager?.setOverlayActive(active)) ?? { primary: null, secondary: null }
  })

  ipcMain.on('arko:set-overlay-layer', (_e, config: OverlayLayerConfig) => {
    browserManager?.setOverlayLayer(config)
  })

  // Split View IPC
  ipcMain.handle('arko:open-split-view', async (_e, rightTabId?: string) => {
    await browserManager?.openSplitView(rightTabId)
  })

  ipcMain.handle('arko:close-split-view', (_e, keepSide?: SplitPaneSide) => {
    browserManager?.closeSplitView(keepSide)
  })

  ipcMain.handle('arko:swap-split-panes', () => {
    browserManager?.swapSplitPanes()
  })

  ipcMain.handle('arko:set-split-active-pane', (_e, side: SplitPaneSide) => {
    browserManager?.setSplitActivePane(side)
  })

  ipcMain.handle('arko:set-split-ratio', (_e, ratio: number) => {
    browserManager?.setSplitRatio(ratio)
  })

  // Tab IPC
  ipcMain.handle(
    'arko:create-tab',
    async (
      _e,
      url?: string,
      options?: {
        background?: boolean
        pinned?: boolean
        favorite?: boolean
        groupId?: string | null
        profileId?: string
        insertBeforeTabId?: string | null
      }
    ) => {
      return await browserManager!.createTab(url, options)
    }
  )

  ipcMain.handle('arko:switch-tab', (_e, tabId: string) => {
    browserManager?.switchTab(tabId)
  })

  ipcMain.handle('arko:close-tab', (_e, tabId: string) => {
    browserManager?.closeTab(tabId)
  })

  ipcMain.handle('arko:reopen-closed-tab', async () => {
    return (await browserManager?.reopenClosedTab()) ?? false
  })

  ipcMain.handle('arko:duplicate-tab', async (_e, tabId: string) => {
    return (await browserManager?.duplicateTab(tabId)) ?? null
  })

  ipcMain.handle(
    'arko:reorder-tab',
    (
      _e,
      sourceTabId: string,
      targetTabId: string,
      position?: 'before' | 'after',
      targetZone?: TabPinMode
    ) => {
      browserManager?.reorderTab(sourceTabId, targetTabId, position, targetZone)
    }
  )

  ipcMain.handle('arko:move-tab-to-zone', (_e, tabId: string, targetZone: TabPinMode) => {
    browserManager?.moveTabToZone(tabId, targetZone)
  })

  ipcMain.handle('arko:close-other-tabs', (_e, tabId: string) => {
    browserManager?.closeOtherTabs(tabId)
  })

  ipcMain.handle('arko:clear-unpinned-tabs', (_e, profileId?: string) => {
    return browserManager?.clearUnpinnedTabs(profileId) ?? 0
  })

  ipcMain.handle('arko:pin-tab', (_e, tabId: string, pinned: boolean) => {
    browserManager?.pinTab(tabId, pinned)
  })

  ipcMain.handle('arko:set-tab-pin-state', (_e, tabId: string, mode: TabPinMode) => {
    browserManager?.setTabPinState(tabId, mode)
  })

  ipcMain.handle('arko:reset-pinned-tab', (_e, tabId: string) => {
    browserManager?.resetPinnedTab(tabId)
  })

  ipcMain.handle('arko:close-pinned-tab', (_e, tabId: string) => {
    browserManager?.closePinnedTabSession(tabId)
  })

  ipcMain.handle('arko:navigate', (_e, input: string, tabId?: string) => {
    browserManager?.navigate(input, tabId)
  })

  ipcMain.handle('arko:go-back', () => {
    browserManager?.goBack()
  })

  ipcMain.handle('arko:go-forward', () => {
    browserManager?.goForward()
  })

  ipcMain.handle('arko:reload', () => {
    browserManager?.reload()
  })

  ipcMain.handle(
    'arko:set-page-zoom',
    (_e, action: 'in' | 'out' | 'reset', tabId?: string) => {
      return browserManager?.setPageZoom(action, tabId) ?? 1
    }
  )

  ipcMain.handle('arko:toggle-mute-tab', (_e, tabId: string) => {
    browserManager?.toggleMuteTab(tabId)
  })

  ipcMain.handle('arko:open-devtools', () => {
    browserManager?.openDevTools()
  })

  ipcMain.handle('arko:find-in-page', (_e, text: string, forward?: boolean) => {
    browserManager?.findInPage(text, forward)
  })

  ipcMain.handle('arko:stop-find-in-page', () => {
    browserManager?.stopFindInPage()
  })

  // Tab Groups & AI Organizer IPC
  ipcMain.handle(
    'arko:create-tab-group',
    (
      _e,
      title: string,
      color: TabGroupColor,
      tabIds?: string[],
      options?: {
        parentId?: string | null
        profileId?: string
        zone?: 'pinned' | 'unpinned'
        keepEmpty?: boolean
      }
    ) => {
      return browserManager!.createTabGroup(title, color, tabIds, options)
    }
  )

  ipcMain.handle(
    'arko:update-tab-group',
    (
      _e,
      groupId: string,
      partial: Partial<{
        title: string
        color: TabGroupColor
        collapsed: boolean
        parentId: string | null
      }>
    ) => {
      return browserManager?.updateTabGroup(groupId, partial) ?? null
    }
  )

  ipcMain.handle('arko:assign-tab-to-group', (_e, tabId: string, groupId: string | null) => {
    browserManager?.assignTabToGroup(tabId, groupId)
  })

  ipcMain.handle('arko:toggle-tab-group-collapsed', (_e, groupId: string) => {
    browserManager?.toggleTabGroupCollapsed(groupId)
  })

  ipcMain.handle('arko:delete-tab-group', (_e, groupId: string) => {
    browserManager?.deleteTabGroup(groupId)
  })

  ipcMain.handle('arko:organize-tabs-by-ai', async () => {
    return (
      (await browserManager?.organizeTabsByAI()) ?? {
        ok: false,
        groupCount: 0,
        error: 'BrowserManager not ready'
      }
    )
  })

  // Profiles, Bookmarks, History, Downloads, Reader & Memory
  ipcMain.handle('arko:switch-profile', (_e, profileId: string) => {
    browserManager?.switchProfile(profileId)
  })

  ipcMain.handle('arko:cycle-profile', (_e, direction: 1 | -1) => {
    browserManager?.cycleProfile(direction)
  })

  ipcMain.handle(
    'arko:create-profile',
    (_e, name: string, emoji: string, accentColor: string) => {
      return browserManager!.createProfile(name, emoji, accentColor)
    }
  )

  ipcMain.handle(
    'arko:update-profile',
    (
      _e,
      profileId: string,
      partial: Partial<Pick<BrowserProfile, 'name' | 'emoji' | 'accentColor'>>
    ) => {
      return browserManager?.updateProfile(profileId, partial) ?? null
    }
  )

  ipcMain.handle('arko:delete-profile', (_e, profileId: string) => {
    return browserManager?.deleteProfile(profileId) ?? false
  })

  ipcMain.handle(
    'arko:toggle-bookmark',
    (_e, url: string, title: string, favicon?: string) => {
      return browserManager!.toggleBookmark(url, title, favicon)
    }
  )

  ipcMain.handle('arko:remove-bookmark', (_e, bookmarkId: string) => {
    browserManager?.removeBookmark(bookmarkId)
  })

  ipcMain.handle('arko:clear-history', () => {
    if (!browserManager) return
    browserManager.store.clearHistory(browserManager.store.activeProfileId)
    browserManager.broadcastState()
  })

  ipcMain.handle('arko:clear-completed-downloads', () => {
    browserManager?.clearCompletedDownloads()
  })

  ipcMain.handle('arko:extract-reader-article', async (_e, tabId?: string) => {
    return await browserManager!.extractReaderArticle(tabId)
  })

  ipcMain.handle(
    'arko:add-memory',
    (_e, content: string, category?: MemoryItem['category'], source?: string) => {
      return browserManager!.addMemory(content, category, source)
    }
  )

  ipcMain.handle('arko:toggle-memory', (_e, memoryId: string, enabled: boolean) => {
    browserManager?.toggleMemory(memoryId, enabled)
  })

  ipcMain.handle('arko:delete-memory', (_e, memoryId: string) => {
    browserManager?.deleteMemory(memoryId)
  })

  ipcMain.handle('arko:update-settings', async (_e, partial: Partial<AppSettings>) => {
    const prevLang = browserManager?.store.settings.language
    const updated = browserManager!.updateSettings(partial)
    if (partial.language && partial.language !== prevLang) {
      buildAppMenu(updated.language)
    }
    if (partial.externalControlEnabled !== undefined) {
      await controlServer?.setEnabled(Boolean(partial.externalControlEnabled))
    }
    return updated
  })

  ipcMain.handle('arko:get-external-control-state', () => {
    return (
      controlServer?.getState() ?? {
        enabled: false,
        running: false,
        host: '127.0.0.1',
        port: null,
        url: null,
        mcpHttpUrl: null,
        endpointFile: '',
        cliInstalled: false,
        cliLauncherPath: '',
        cliScriptPath: '',
        skillInstalled: false,
        skillPath: '',
        mcpStdioCommand: 'arko',
        mcpStdioArgs: ['mcp']
      }
    )
  })

  ipcMain.handle('arko:set-external-control-enabled', async (_e, enabled: boolean) => {
    browserManager?.updateSettings({ externalControlEnabled: Boolean(enabled) })
    return await controlServer!.setEnabled(Boolean(enabled))
  })

  ipcMain.handle('arko:install-external-cli-skill', () => {
    return (
      controlServer?.installCliAndSkill() ?? {
        ok: false,
        state: controlServer!.getState(),
        error: 'Control server not initialized'
      }
    )
  })

  ipcMain.handle('arko:rotate-external-control-token', async () => {
    return await controlServer!.rotateToken()
  })

  ipcMain.handle('arko:select-coding-workspace', async () => {
    return (await browserManager?.selectCodingWorkspace()) ?? null
  })

  ipcMain.handle('arko:clear-coding-workspace', () => {
    browserManager?.clearCodingWorkspace()
  })

  ipcMain.handle('arko:set-ai-sidebar-open', (_e, open: boolean) => {
    browserManager?.setAISidebarOpen(open)
  })

  ipcMain.handle('arko:get-account-state', () => {
    return accountService.getState()
  })

  ipcMain.handle('arko:get-auth-capabilities', async () => {
    return await accountService.getCapabilities()
  })

  ipcMain.handle('arko:get-register-captcha', async () => {
    return await accountService.getRegisterCaptcha()
  })

  ipcMain.handle(
    'arko:send-email-verification-code',
    async (
      _e,
      params: string | { email: string; captchaId?: string; captchaCode?: string }
    ) => {
      return await accountService.sendEmailVerificationCode(params)
    }
  )

  ipcMain.handle(
    'arko:register-account',
    async (
      _e,
      params: {
        email: string
        username?: string
        password: string
        verificationCode?: string
        captchaId?: string
        captchaCode?: string
      }
    ) => {
      const res = await accountService.registerAccount(params)
      if (res.ok) {
        browserManager?.applyCloudModels(res.models, true)
      }
      return res
    }
  )

  ipcMain.handle(
    'arko:login-account',
    async (_e, params: { identifier: string; password: string }) => {
      const res = await accountService.loginAccount(params)
      if (res.ok) {
        browserManager?.applyCloudModels(res.models, true)
      }
      return res
    }
  )

  ipcMain.handle(
    'arko:verify-2fa-login',
    async (_e, params: { flowToken: string; code: string }) => {
      const res = await accountService.verifyTwoFactorLogin(params)
      if (res.ok) {
        browserManager?.applyCloudModels(res.models, true)
      }
      return res
    }
  )

  ipcMain.handle('arko:send-password-reset-email', async (_e, email: string) => {
    return await accountService.sendPasswordResetEmail(email)
  })

  ipcMain.handle('arko:logout-account', async () => {
    return await accountService.logout()
  })

  ipcMain.handle('arko:refresh-account-profile', async () => {
    const res = await accountService.refreshProfile()
    if (res.models && res.models.length > 0) {
      browserManager?.applyCloudModels(res.models, false)
    }
    return res
  })

  ipcMain.handle('arko:redeem-account-code', async (_e, code: string) => {
    return await accountService.redeemCode(code)
  })

  // 计算在线充值金额对应的实付金额与预计到账额度
  ipcMain.handle('arko:quote-topup-amount', async (_e, amount: number) => {
    return await accountService.quoteTopUpAmount(amount)
  })

  // 创建独立品牌中性标题的支付宝/微信原生扫码充值订单
  ipcMain.handle(
    'arko:create-topup-qr-order',
    async (
      _e,
      params: { amount: number; paymentMethod: string; confirmedPayAmount: string }
    ) => {
      return await accountService.createTopUpQrOrder(params)
    }
  )

  // 轮询扫码充值订单状态并在支付成功后自动刷新账户余额
  ipcMain.handle('arko:check-topup-order-status', async (_e, tradeNo: string) => {
    return await accountService.checkTopUpOrderStatus(tradeNo)
  })

  // 使用已充值的钱包余额在应用内直接购买并激活订阅套餐
  ipcMain.handle('arko:purchase-subscription-balance', async (_e, planId: number) => {
    return await accountService.purchaseSubscriptionWithBalance(planId)
  })

  ipcMain.handle(
    'arko:test-provider-connection',
    async (_e, provider: AIProviderConfig, modelId?: string) => {
      return await aiService.testConnection(provider, modelId)
    }
  )

  ipcMain.handle('arko:fetch-provider-models', async (_e, provider: AIProviderConfig) => {
    return await aiService.fetchModels(provider)
  })

  ipcMain.handle('arko:query-provider-quota', async (_e, provider: AIProviderConfig) => {
    return await aiService.queryProviderQuota(provider)
  })

  // Local subscription CLIs (Claude / Codex / Grok / Gemini / Cursor): install + sign-in status
  ipcMain.handle('arko:get-local-cli-statuses', async () => {
    return await inspectAllLocalClis()
  })

  ipcMain.handle('arko:extract-page-context', async (_e, tabId?: string) => {
    return (await browserManager?.extractPageContext(tabId)) ?? null
  })

  ipcMain.handle('arko:capture-active-tab-screenshot', async (_e, tabId?: string) => {
    return (
      (await browserManager?.captureActiveTabScreenshot(tabId)) ?? {
        ok: false,
        error: 'BrowserManager not ready'
      }
    )
  })

  ipcMain.handle('arko:execute-local-skill', async (_e, commandInput: string, tabId?: string) => {
    return await browserManager!.executeLocalSkill(commandInput, tabId)
  })

  ipcMain.handle('arko:reveal-in-finder', (_e, filePath: string) => {
    browserManager?.revealInFinder(filePath)
  })

  ipcMain.handle('arko:create-thread', async () => {
    return await browserManager!.createThread()
  })

  ipcMain.handle('arko:delete-thread', (_e, threadId: string) => {
    browserManager?.deleteThread(threadId)
  })

  ipcMain.handle('arko:open-chat-as-tab', async (_e, threadId?: string) => {
    return await browserManager!.openChatAsTab(threadId)
  })

  ipcMain.handle('arko:dock-chat-tab-to-sidebar', (_e, tabId: string, threadId: string) => {
    browserManager?.dockChatTabToSidebar(tabId, threadId)
  })

  ipcMain.handle(
    'arko:send-chat-message',
    async (
      _e,
      params: {
        threadId: string
        prompt: string
        quotedText?: string
        imageDataUrl?: string
        enableAgentTools?: boolean
        mentions: ChatMention[]
        includeActiveTab: boolean
        providerId?: string
        modelId?: string
      }
    ) => {
      await browserManager?.sendChatMessage(params)
    }
  )

  ipcMain.handle(
    'arko:edit-and-resend-user-message',
    async (
      _e,
      params: {
        threadId: string
        messageId: string
        newPrompt: string
      }
    ) => {
      await browserManager?.editAndResendUserMessage(params)
    }
  )

  ipcMain.handle('arko:regenerate-last-reply', async (_e, threadId: string) => {
    await browserManager?.regenerateLastReply(threadId)
  })

  ipcMain.handle('arko:abort-chat-stream', (_e, threadId: string) => {
    aiService.abort(threadId)
  })

  // Inline Write & Webpage Form Preview Fill IPC
  ipcMain.handle(
    'arko:inspect-inline-write-target',
    async (_e, tabId?: string, preferredMode?: 'inline' | 'form') => {
      return (await browserManager?.inspectInlineWriteTarget(tabId, preferredMode)) ?? null
    }
  )

  ipcMain.handle(
    'arko:start-inline-write-stream',
    async (
      _e,
      params: {
        requestId: string
        tabId: string
        preset: InlineWriteActionPreset
        instruction: string
        selectedText: string
        surroundingValue: string
        fieldLabel: string
      }
    ) => {
      await browserManager?.startInlineWriteStream(params)
    }
  )

  ipcMain.handle('arko:abort-inline-write-stream', (_e, requestId: string) => {
    aiService.abortInline(requestId)
  })

  ipcMain.handle(
    'arko:apply-inline-write-result',
    async (
      _e,
      params: {
        tabId: string
        text: string
        mode: 'replace-or-insert' | 'append' | 'replace-all'
      }
    ) => {
      return (await browserManager?.applyInlineWriteResult(params)) ?? false
    }
  )

  ipcMain.handle(
    'arko:generate-form-fill-preview',
    async (
      _e,
      params: {
        tabId: string
        instruction: string
        fields: WebFormFieldInfo[]
      }
    ) => {
      return (
        (await browserManager?.generateFormFillPreview(params)) ?? {
          ok: false,
          proposals: [],
          error: 'BrowserManager not ready'
        }
      )
    }
  )

  ipcMain.handle(
    'arko:apply-form-fill-values',
    async (
      _e,
      params: {
        tabId: string
        fills: Array<{ fieldId: string; value: string }>
      }
    ) => {
      return (
        (await browserManager?.applyFormFillValues(params)) ?? {
          ok: false,
          appliedCount: 0
        }
      )
    }
  )
}

app.setName('Arko')

// Capture macOS LaunchServices external URL & HTML/PDF document events (including before ready)
app.on('open-url', (event, rawUrl) => {
  event.preventDefault()
  handleExternalOpenInput(rawUrl)
})

app.on('open-file', (event, filePath) => {
  event.preventDefault()
  handleExternalOpenInput(filePath)
})

for (const initialTarget of extractExternalUrlsFromArgv(process.argv, {
  isDefaultApp: Boolean(process.defaultApp)
})) {
  pendingExternalTargets.push(initialTarget)
}

const gotSingleInstanceLock = app.requestSingleInstanceLock()
if (!gotSingleInstanceLock) {
  app.quit()
} else {
  app.on('second-instance', (_event, commandLine) => {
    if (!mainWindow && recreateMainWindowIfClosed) {
      mainWindow = recreateMainWindowIfClosed()
    }
    if (mainWindow && !mainWindow.isDestroyed()) {
      if (mainWindow.isMinimized()) mainWindow.restore()
      mainWindow.show()
      mainWindow.focus()
    }
    const urls = extractExternalUrlsFromArgv(commandLine, {
      isDefaultApp: Boolean(process.defaultApp)
    })
    for (const url of urls) {
      handleExternalOpenInput(url)
    }
  })
}

// Enable Chromium engine speedups before app ready:
// - BackForwardCache: instant 0ms Back/Forward navigation like Arc & Dia
// - SpareRendererForSitePerProcess: pre-warmed spare renderer for cross-origin navigations
// - ParallelDownloading & CanvasOopRasterization: faster network streams & GPU raster
// - QUIC (HTTP/3), GPU rasterization & zero-copy tile compositing
;(() => {
  const perfFeatures = [
    'BackForwardCache',
    'SpareRendererForSitePerProcess',
    'CanvasOopRasterization',
    'ParallelDownloading'
  ]
  const existingFeatures = app.commandLine
    .getSwitchValue('enable-features')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean)
  const mergedFeatures = Array.from(new Set([...existingFeatures, ...perfFeatures]))
  app.commandLine.appendSwitch('enable-features', mergedFeatures.join(','))
  app.commandLine.appendSwitch('enable-quic')
  app.commandLine.appendSwitch('enable-gpu-rasterization')
  app.commandLine.appendSwitch('enable-zero-copy')
})()

if (gotSingleInstanceLock) {
  app.whenReady().then(() => {
    const store = new PersistenceStore()
    const accountService = new AccountService(store.legacyCloudApiKey)
    const aiService = new AIService(accountService, (p) => store.resolveProviderSecrets(p))
    updateManager = new UpdateManager()

    recreateMainWindowIfClosed = () =>
      createMainWindow(store, aiService, updateManager!, accountService)

    accountService.setOnStateChange(() => {
      browserManager?.broadcastState()
    })

    updateManager.onStateChanged((st) => {
      if (mainWindow && !mainWindow.isDestroyed()) {
        mainWindow.webContents.send('arko:update-state', st)
      }
      browserManager?.broadcastState()
    })

    const appIcon = loadAppIcon()
    if (appIcon && process.platform === 'darwin') {
      app.dock?.setIcon(appIcon)
    }

    registerIpcHandlers(aiService, updateManager, accountService)
    buildAppMenu(store.settings.language)
    mainWindow = createMainWindow(store, aiService, updateManager, accountService)

    controlServer = new ExternalControlServer({
      enabled: store.settings.externalControlEnabled !== false,
      getBrowserManager: () => browserManager
    })
    void controlServer.start()

    app.on('activate', () => {
      if (BrowserWindow.getAllWindows().length === 0) {
        mainWindow = createMainWindow(store, aiService, updateManager!, accountService)
      }
    })

    app.on('before-quit', () => {
      void controlServer?.stop()
      store.flushSync()
    })
  })
}

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') {
    app.quit()
  }
})
