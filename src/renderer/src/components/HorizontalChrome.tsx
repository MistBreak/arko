import React, { useEffect, useState } from 'react'
import {
  ArrowDownCircle,
  ArrowLeft,
  ArrowRight,
  Bookmark,
  BookOpen,
  Check,
  ChevronDown,
  ChevronRight,
  Clock,
  Columns2,
  Copy,
  Download,
  Folder,
  FolderKanban,
  Link2,
  Loader2,
  Lock,
  Maximize2,
  Minimize2,
  PanelLeft,
  PenLine,
  Pin,
  Plus,
  Puzzle,
  RotateCw,
  Search,
  Settings,
  ShieldAlert,
  Sparkles,
  UserRound,
  Volume2,
  VolumeX,
  X
} from 'lucide-react'
import { isChatTabUrl, isInternalArkoUrl, NEW_TAB_URL } from '@shared/constants'
import { tr } from '@shared/i18n'
import { getArcSpaceTheme } from '@shared/space-theme'
import type {
  AppLanguage,
  AppUpdateState,
  ArkoAccountState,
  BookmarkItem,
  BrowserProfile,
  DownloadItemState,
  InstalledExtensionItem,
  SplitViewState,
  TabGroup,
  TabPinMode,
  TabState
} from '@shared/types'
import { FaviconIcon } from './FaviconIcon'

interface Props {
  platform?: 'darwin' | 'win32' | 'linux'
  isDark: boolean
  lang?: AppLanguage
  compactTopBar: boolean
  activeProfile: BrowserProfile
  tabs: TabState[]
  tabGroups: TabGroup[]
  activeTab: TabState | undefined
  splitView: SplitViewState
  bookmarks: BookmarkItem[]
  downloads: DownloadItemState[]
  aiSidebarOpen: boolean
  omniboxOpen?: boolean
  newTabPromptOpen?: boolean
  organizingTabs?: boolean
  draggingTabId?: string | null
  externalDragLink?: { url: string; title?: string } | null
  updateState?: AppUpdateState
  accountState?: ArkoAccountState
  extensions?: InstalledExtensionItem[]
  onOpenExtensions?: (anchor: { x: number; y: number }) => void
  onSwitchLayout: () => void
  onToggleCompactBar: () => void
  onOpenProfileMenu: (anchor: { x: number; y: number }, mode?: 'menu' | 'edit') => void
  onCycleProfile?: (direction: 1 | -1) => void
  onSelectTab: (tabId: string) => void
  onCloseTab: (tabId: string) => void
  onPinTab: (tabId: string, pinned: boolean) => void
  onMoveTabToZone?: (tabId: string, targetZone: TabPinMode) => void
  onDropExternalUrl?: (
    url: string,
    zone: TabPinMode,
    insertBeforeTabId?: string | null
  ) => void
  onReorderTab?: (
    sourceTabId: string,
    targetTabId: string,
    position: 'before' | 'after',
    targetZone?: TabPinMode
  ) => void
  onTabDragStateChange?: (draggingTabId: string | null) => void
  onMuteTab: (tabId: string) => void
  onTabContextMenu: (tab: TabState, pos: { x: number; y: number }) => void
  onToggleGroupCollapsed: (groupId: string) => void
  onOrganizeTabs: () => void
  onNewTab: () => void
  onToggleSplitView: () => void
  onOpenTabInSplit: (tabId: string) => void
  onOpenInlineWrite: () => void
  onOpenReader: () => void
  onResetZoom: () => void
  onBack: () => void
  onForward: () => void
  onReload: () => void
  onOpenOmnibox: () => void
  onToggleBookmark: () => void
  onOpenLibrary: () => void
  onOpenDownloads: () => void
  onOpenSettings: () => void
  onOpenAccount?: () => void
  onOpenUpdatePanel?: () => void
  onToggleAISidebar: () => void
}

function formatCalmSmartBar(
  tab: TabState | undefined,
  lang?: AppLanguage
): {
  domain: string
  cleanTitle: string
  cleanUrl: string
} {
  const url = tab?.url
  if (!url || url === NEW_TAB_URL) {
    return {
      domain: '',
      cleanTitle: tr(
        lang,
        'Search the web, enter a URL, or ask Arko…',
        '搜索网页、输入网址，或直接向 Arko 提问…'
      ),
      cleanUrl: ''
    }
  }
  if (isChatTabUrl(url)) {
    return {
      domain: 'Arko Chat',
      cleanTitle: tab?.title || tr(lang, 'AI Chat Tab', '独立 AI 对话'),
      cleanUrl: url
    }
  }
  try {
    const parsed = new URL(url)
    const domain = parsed.hostname.replace(/^www\./, '') || parsed.protocol
    const pathPart =
      parsed.pathname && parsed.pathname !== '/' ? `${parsed.pathname}${parsed.search}` : ''
    return {
      domain,
      cleanTitle: tab?.title && tab.title !== url ? tab.title : domain,
      cleanUrl: `${domain}${pathPart}`.slice(0, 78)
    }
  } catch {
    return {
      domain: '',
      cleanTitle: tab?.title || url,
      cleanUrl: url
    }
  }
}

function areChromePropsEqual(prev: Props, next: Props): boolean {
  const keys = Object.keys(next) as Array<keyof Props>
  if (Object.keys(prev).length !== keys.length) return false
  for (const k of keys) {
    const pv = prev[k]
    const nv = next[k]
    if (typeof pv === 'function' && typeof nv === 'function') continue
    if (!Object.is(pv, nv)) return false
  }
  return true
}

const HorizontalChromeInner: React.FC<Props> = ({
  platform = 'darwin',
  isDark,
  lang,
  compactTopBar,
  activeProfile,
  tabs,
  tabGroups,
  activeTab,
  splitView,
  bookmarks,
  downloads,
  aiSidebarOpen,
  omniboxOpen,
  newTabPromptOpen,
  organizingTabs,
  draggingTabId,
  externalDragLink,
  updateState,
  accountState,
  extensions = [],
  onOpenExtensions,
  onSwitchLayout,
  onToggleCompactBar,
  onOpenProfileMenu,
  onCycleProfile,
  onSelectTab,
  onCloseTab,
  onPinTab,
  onMoveTabToZone,
  onDropExternalUrl,
  onReorderTab,
  onTabDragStateChange,
  onMuteTab,
  onTabContextMenu,
  onToggleGroupCollapsed,
  onOrganizeTabs,
  onNewTab,
  onToggleSplitView,
  onOpenTabInSplit,
  onOpenInlineWrite,
  onOpenReader,
  onResetZoom,
  onBack,
  onForward,
  onReload,
  onOpenOmnibox,
  onToggleBookmark,
  onOpenLibrary,
  onOpenDownloads,
  onOpenSettings,
  onOpenAccount,
  onOpenUpdatePanel,
  onToggleAISidebar
}) => {
  const [copiedUrl, setCopiedUrl] = useState(false)
  const [dragOverHint, setDragOverHint] = useState<{
    tabId: string
    pos: 'before' | 'after'
  } | null>(null)
  const [pinnedPreviewIndex, setPinnedPreviewIndex] = useState<number | null>(null)
  const [isExternalLinkHovering, setIsExternalLinkHovering] = useState(false)

  useEffect(() => {
    const clear = (): void => {
      setPinnedPreviewIndex(null)
      setIsExternalLinkHovering(false)
      setDragOverHint(null)
    }
    window.addEventListener('dragend', clear)
    window.addEventListener('drop', clear)
    return () => {
      window.removeEventListener('dragend', clear)
      window.removeEventListener('drop', clear)
    }
  }, [])

  const [lastWheelSwitchAt, setLastWheelSwitchAt] = useState(0)
  const spaceTheme = getArcSpaceTheme(activeProfile.accentColor, isDark)

  const pinnedTabs = tabs.filter((t) => t.isPinned || t.isFavorite)
  const normalTabs = tabs.filter(
    (t) => !t.isPinned && !t.isFavorite && t.url !== NEW_TAB_URL
  )
  const isNewTabActive =
    Boolean(newTabPromptOpen) ||
    Boolean(
      activeTab &&
        activeTab.url === NEW_TAB_URL &&
        !activeTab.isPinned &&
        !activeTab.isFavorite
    )
  const ungroupedWebCount = normalTabs.filter(
    (t) => !t.groupId && !isInternalArkoUrl(t.url)
  ).length

  const isBookmarked =
    Boolean(activeTab?.url) &&
    !isInternalArkoUrl(activeTab!.url) &&
    bookmarks.some((b) => b.url === activeTab!.url)

  const activeDownloads = downloads.filter((d) => d.state === 'progressing').length
  const zoomPct = Math.round((activeTab?.zoomFactor || 1) * 100)
  const { domain, cleanTitle, cleanUrl } = formatCalmSmartBar(activeTab, lang)

  const hasUpdateBadge =
    updateState?.status === 'available' ||
    updateState?.status === 'downloading' ||
    updateState?.status === 'downloaded'

  const groupById = new Map(tabGroups.map((g) => [g.id, g]))
  const getGroupPathLabel = (grp: TabGroup): string => {
    const parts: string[] = []
    let cur: TabGroup | undefined = grp
    const seen = new Set<string>()
    while (cur && !seen.has(cur.id)) {
      seen.add(cur.id)
      parts.unshift(cur.title)
      cur = cur.parentId ? groupById.get(cur.parentId) : undefined
    }
    return parts.join(' › ')
  }
  const getCollapsedControllerGroup = (grp: TabGroup): TabGroup | null => {
    let cur: TabGroup | undefined = grp
    let collapsedTop: TabGroup | null = null
    const seen = new Set<string>()
    while (cur && !seen.has(cur.id)) {
      seen.add(cur.id)
      if (cur.collapsed) collapsedTop = cur
      cur = cur.parentId ? groupById.get(cur.parentId) : undefined
    }
    return collapsedTop
  }

  const renderedGroupIds = new Set<string>()
  const tabStripNodes: React.ReactNode[] = []

  for (const tab of normalTabs) {
    const grp = tab.groupId ? groupById.get(tab.groupId) : undefined
    const collapsedController = grp ? getCollapsedControllerGroup(grp) : null
    const pillGrp = collapsedController || grp
    if (pillGrp && !renderedGroupIds.has(pillGrp.id)) {
      renderedGroupIds.add(pillGrp.id)
      const countInGroup = normalTabs.filter((t) => {
        if (!t.groupId) return false
        if (t.groupId === pillGrp.id) return true
        let cur = groupById.get(t.groupId)?.parentId
        const seen = new Set<string>()
        while (cur && !seen.has(cur)) {
          if (cur === pillGrp.id) return true
          seen.add(cur)
          cur = groupById.get(cur)?.parentId
        }
        return false
      }).length
      const fullPathLabel = getGroupPathLabel(pillGrp)
      tabStripNodes.push(
        <button
          key={`grp-pill-${pillGrp.id}`}
          type="button"
          onClick={() => onToggleGroupCollapsed(pillGrp.id)}
          title={tr(
            lang,
            `${fullPathLabel} (${countInGroup} tabs · Click to collapse/expand)`,
            `${fullPathLabel} (${countInGroup} 个标签 · 点击折叠/展开)`
          )}
          className={`app-no-drag h-[26px] px-2 rounded-lg border text-[11px] font-medium inline-flex items-center gap-1 shrink-0 transition ${
            isDark
              ? 'bg-white/[0.06] border-white/10 text-zinc-300'
              : 'bg-black/[0.04] border-black/[0.08] text-zinc-600'
          }`}
        >
          <Folder size={12} strokeWidth={1.75} className="opacity-60 shrink-0" />
          <span className="max-w-[120px] truncate">{fullPathLabel}</span>
          <span className="opacity-65 text-[10px]">{countInGroup}</span>
          {pillGrp.collapsed ? <ChevronRight size={11} /> : <ChevronDown size={11} />}
        </button>
      )
    }

    const isKeptInCollapsedGroup =
      tab.id === activeTab?.id ||
      (splitView.enabled &&
        (tab.id === splitView.leftTabId || tab.id === splitView.rightTabId))
    if (collapsedController && !isKeptInCollapsedGroup) {
      continue
    }

    const isActive = tab.id === activeTab?.id
    const splitRole = splitView.enabled
      ? tab.id === splitView.leftTabId
        ? tr(lang, 'L', '左')
        : tab.id === splitView.rightTabId
          ? tr(lang, 'R', '右')
          : null
      : null

    const dropSide = dragOverHint?.tabId === tab.id ? dragOverHint.pos : null

    tabStripNodes.push(
      <div
        key={tab.id}
        draggable
        onDragStart={(e) => {
          e.dataTransfer.setData('application/x-arko-tab-id', tab.id)
          e.dataTransfer.effectAllowed = 'move'
          const draggedId = tab.id
          window.setTimeout(() => onTabDragStateChange?.(draggedId), 0)
        }}
        onDragEnd={() => {
          setDragOverHint(null)
          onTabDragStateChange?.(null)
        }}
        onDragOver={(e) => {
          e.preventDefault()
          const rect = e.currentTarget.getBoundingClientRect()
          const pos = e.clientX < rect.left + rect.width / 2 ? 'before' : 'after'
          if (dragOverHint?.tabId !== tab.id || dragOverHint.pos !== pos) {
            setDragOverHint({ tabId: tab.id, pos })
          }
        }}
        onDragLeave={() => {
          if (dragOverHint?.tabId === tab.id) setDragOverHint(null)
        }}
        onDrop={(e) => {
          e.preventDefault()
          const srcId = e.dataTransfer.getData('application/x-arko-tab-id')
          const rect = e.currentTarget.getBoundingClientRect()
          const pos = e.clientX < rect.left + rect.width / 2 ? 'before' : 'after'
          setDragOverHint(null)
          onTabDragStateChange?.(null)
          if (srcId && srcId !== tab.id) {
            onReorderTab?.(srcId, tab.id, pos, 'unpinned')
          }
        }}
        onMouseEnter={() => {
          if (!tab.isLoaded && !isInternalArkoUrl(tab.url)) {
            window.arko.preconnectUrl?.(tab.url)
          }
        }}
        onClick={() => onSelectTab(tab.id)}
        onAuxClick={(e) => {
          if (e.button === 1) onCloseTab(tab.id)
        }}
        onContextMenu={(e) => {
          e.preventDefault()
          onTabContextMenu(tab, { x: e.clientX, y: e.clientY })
        }}
        style={
          isActive
            ? {
                backgroundColor: spaceTheme.activeTabBg,
                boxShadow: spaceTheme.activeTabShadow
              }
            : undefined
        }
        className={`app-no-drag group relative flex items-center gap-1.5 h-[30px] px-2.5 rounded-lg min-w-[108px] max-w-[215px] text-xs cursor-pointer transition-all ${
          dropSide === 'before'
            ? 'border-l-2 border-l-indigo-500'
            : dropSide === 'after'
              ? 'border-r-2 border-r-indigo-500'
              : ''
        } ${
          isActive
            ? isDark
              ? 'text-white font-medium'
              : 'text-zinc-900 font-medium'
            : splitRole
              ? isDark
                ? 'bg-indigo-500/12 text-indigo-200 ring-1 ring-indigo-500/30'
                : 'bg-indigo-50/80 text-indigo-900 ring-1 ring-indigo-300/60'
              : isDark
                ? 'text-zinc-300/85 hover:bg-white/8 hover:text-white'
                : 'text-zinc-600 hover:bg-white/55 hover:text-zinc-900'
        }`}
      >
        {grp ? (
          <span
            className={`absolute left-2 right-2 bottom-0 h-[2px] rounded-full ${
              isDark ? 'bg-white/28' : 'bg-zinc-400/80'
            }`}
          />
        ) : isActive ? (
          <span
            className="absolute left-2.5 right-2.5 bottom-0 h-[2px] rounded-full opacity-85"
            style={{ backgroundColor: spaceTheme.accentHex }}
          />
        ) : null}

        {tab.isLoading ? (
          <Loader2 size={13} className="animate-spin text-indigo-500 shrink-0" />
        ) : (
          <FaviconIcon url={tab.url} favicon={tab.favicon} size={14} />
        )}

        {splitRole && (
          <span className="px-1 rounded text-[9.5px] font-semibold bg-indigo-500/20 text-indigo-500 shrink-0">
            {splitRole}
          </span>
        )}

        <span className="arko-tab-title flex-1 min-w-0">
          {tab.title || tr(lang, 'New Tab', '新标签页')}
        </span>

        {tab.isAudioPlaying && (
          <button
            type="button"
            onClick={(e) => {
              e.stopPropagation()
              onMuteTab(tab.id)
            }}
            className="opacity-75 hover:opacity-100 p-0.5 rounded shrink-0"
            title={tab.isMuted ? tr(lang, 'Unmute', '取消静音') : tr(lang, 'Mute tab', '静音此标签页')}
          >
            {tab.isMuted ? <VolumeX size={12} /> : <Volume2 size={12} />}
          </button>
        )}

        {!splitRole && tab.id !== activeTab?.id && (
          <button
            type="button"
            onClick={(e) => {
              e.stopPropagation()
              onOpenTabInSplit(tab.id)
            }}
            title={tr(lang, 'Open in Right Split View', '在右侧分屏中并排打开')}
            className="hidden group-hover:inline-flex opacity-65 hover:!opacity-100 p-0.5 rounded transition shrink-0"
          >
            <Columns2 size={11} />
          </button>
        )}

        <button
          type="button"
          onClick={(e) => {
            e.stopPropagation()
            onCloseTab(tab.id)
          }}
          title={tr(lang, 'Close Tab (⌘W)', '关闭标签页 (⌘W)')}
          className={`${
            isActive
              ? 'inline-flex opacity-55 hover:opacity-100'
              : 'hidden group-hover:inline-flex opacity-75 hover:opacity-100'
          } p-0.5 rounded transition shrink-0`}
        >
          <X size={13} />
        </button>
      </div>
    )
  }

  return (
    <header
      style={{
        background: spaceTheme.horizontalHeaderBackground,
        borderBottomColor: spaceTheme.sidebarBorderColor,
        transition: 'background 320ms cubic-bezier(0.22, 1, 0.36, 1), border-color 320ms ease'
      }}
      className={`relative shrink-0 select-none border-b ${
        isDark ? 'text-zinc-100' : 'text-zinc-800'
      }`}
    >
      {/* Row 1 */}
      <div
        className={`app-drag h-[44px] flex items-center gap-1.5 ${
          platform === 'darwin' ? 'pl-[86px] pr-2.5' : 'pl-2.5 pr-[142px]'
        }`}
      >
        <button
          onClick={onSwitchLayout}
          title={tr(lang, 'Switch to Arc-style Vertical Sidebar (⌘\\)', '切换为垂直侧边栏标签 (⌘\\)')}
          className={`app-no-drag p-1.5 rounded-lg transition ${
            isDark ? 'hover:bg-white/10 text-zinc-400' : 'hover:bg-black/6 text-zinc-600'
          }`}
        >
          <PanelLeft size={15} />
        </button>

        {compactTopBar && (
          <div className="app-no-drag flex items-center gap-0.5">
            <button
              onClick={onBack}
              disabled={!activeTab?.canGoBack}
              className="p-1 rounded-lg disabled:opacity-25 hover:bg-black/6 dark:hover:bg-white/10"
            >
              <ArrowLeft size={14} />
            </button>
            <button
              onClick={onForward}
              disabled={!activeTab?.canGoForward}
              className="p-1 rounded-lg disabled:opacity-25 hover:bg-black/6 dark:hover:bg-white/10"
            >
              <ArrowRight size={14} />
            </button>
          </div>
        )}

        <button
          onClick={(e) => {
            const rect = e.currentTarget.getBoundingClientRect()
            onOpenProfileMenu({ x: Math.max(8, rect.left - 2), y: rect.bottom + 5 }, 'menu')
          }}
          onContextMenu={(e) => {
            e.preventDefault()
            const rect = e.currentTarget.getBoundingClientRect()
            onOpenProfileMenu({ x: Math.max(8, rect.left - 2), y: rect.bottom + 5 }, 'edit')
          }}
          onWheel={(e) => {
            if (!onCycleProfile) return
            if (Math.abs(e.deltaX) > Math.abs(e.deltaY) && Math.abs(e.deltaX) > 18) {
              const now = Date.now()
              if (now - lastWheelSwitchAt > 360) {
                setLastWheelSwitchAt(now)
                onCycleProfile(e.deltaX > 0 ? 1 : -1)
              }
            }
          }}
          title={tr(
            lang,
            `${activeProfile.name} — Click to switch Profile · Right-click for Profile Settings`,
            `${activeProfile.name} — 点击切换个人资料 · 右键打开资料设置`
          )}
          className={`app-no-drag arc-pressable flex items-center gap-1.5 h-[26px] px-2.5 rounded-[8.5px] text-[12.5px] font-medium tracking-[-0.01em] shrink-0 ${
            isDark
              ? 'bg-white/[0.065] text-zinc-100/90 hover:bg-white/[0.125] hover:text-white'
              : 'bg-black/[0.045] text-zinc-800 hover:bg-black/[0.085] hover:text-zinc-950'
          }`}
        >
          <span
            className="w-2 h-2 rounded-full shrink-0"
            style={{
              backgroundColor: spaceTheme.accentHex,
              boxShadow: isDark
                ? 'inset 0 0 0 1px rgba(255, 255, 255, 0.28)'
                : 'inset 0 0 0 1px rgba(0, 0, 0, 0.14)'
            }}
          />
          {!compactTopBar && <span className="max-w-[84px] truncate">{activeProfile.name}</span>}
        </button>

        {compactTopBar && (
          <button
            data-arko-urlbar-anchor="true"
            onClick={onOpenOmnibox}
            className={`app-no-drag w-56 sm:w-72 h-[28px] px-2.5 rounded-full flex items-center gap-1.5 text-xs border transition shrink-0 ${
              omniboxOpen ? 'opacity-0 pointer-events-none' : ''
            } ${
              isDark
                ? 'bg-[#22222A] border-white/10 hover:border-white/20 text-zinc-200'
                : 'bg-white/90 border-black/8 hover:bg-white text-zinc-800 shadow-2xs'
            }`}
          >
            <Search size={12} className="opacity-45 shrink-0" />
            <span className="truncate flex-1 text-left font-medium">
              {domain ? `${domain} · ${cleanTitle}` : cleanTitle}
            </span>
          </button>
        )}

        {(pinnedTabs.length > 0 || draggingTabId || externalDragLink || isExternalLinkHovering) && (
          <div
            onDragOver={(e) => {
              const types = Array.from(e.dataTransfer.types || [])
              const linkDrag =
                Boolean(externalDragLink) ||
                (!types.includes('application/x-arko-tab-id') &&
                  (types.includes('text/uri-list') || types.includes('text/plain')))
              if (!draggingTabId && !linkDrag) return

              e.preventDefault()
              if (linkDrag && !isExternalLinkHovering) setIsExternalLinkHovering(true)

              const basePins = draggingTabId
                ? pinnedTabs.filter((t) => t.id !== draggingTabId)
                : pinnedTabs
              const rect = e.currentTarget.getBoundingClientRect()
              const slotWidth = 36
              const relX = Math.max(0, e.clientX - rect.left)
              const nextIdx = Math.max(
                0,
                Math.min(basePins.length, Math.floor(relX / slotWidth))
              )
              if (pinnedPreviewIndex !== nextIdx) {
                setPinnedPreviewIndex(nextIdx)
              }
            }}
            onDragLeave={(e) => {
              if (!e.currentTarget.contains(e.relatedTarget as Node)) {
                setPinnedPreviewIndex(null)
              }
            }}
            onDrop={(e) => {
              e.preventDefault()
              const srcId = e.dataTransfer.getData('application/x-arko-tab-id') || draggingTabId
              const uriList = e.dataTransfer.getData('text/uri-list')
              const plain = e.dataTransfer.getData('text/plain')?.trim()
              const rawDropUrl =
                uriList
                  ?.split(/\r?\n/)
                  .map((l) => l.trim())
                  .find((l) => l && !l.startsWith('#')) ||
                (plain && !/\s/.test(plain) && /\./.test(plain) ? plain : '') ||
                externalDragLink?.url ||
                ''
              const droppedUrl = rawDropUrl
                ? /^https?:\/\//i.test(rawDropUrl)
                  ? rawDropUrl
                  : `https://${rawDropUrl}`
                : ''

              const basePins = srcId
                ? pinnedTabs.filter((t) => t.id !== srcId)
                : pinnedTabs
              const targetIdx = Math.max(
                0,
                Math.min(basePins.length, pinnedPreviewIndex ?? basePins.length)
              )

              setPinnedPreviewIndex(null)
              setIsExternalLinkHovering(false)
              setDragOverHint(null)
              onTabDragStateChange?.(null)

              if (srcId) {
                if (basePins.length === 0) {
                  onMoveTabToZone?.(srcId, 'favorite')
                } else if (targetIdx < basePins.length) {
                  onReorderTab?.(
                    srcId,
                    basePins[targetIdx].id,
                    'before',
                    basePins[targetIdx].isFavorite ? 'favorite' : 'pinned'
                  )
                } else {
                  const last = basePins[basePins.length - 1]
                  onReorderTab?.(
                    srcId,
                    last.id,
                    'after',
                    last.isFavorite ? 'favorite' : 'pinned'
                  )
                }
              } else if (droppedUrl) {
                const insertBeforeId =
                  targetIdx < basePins.length ? basePins[targetIdx].id : null
                onDropExternalUrl?.(droppedUrl, 'favorite', insertBeforeId)
              }
            }}
            className={`app-no-drag flex items-center gap-1 pl-0.5 shrink-0 rounded-lg transition-all ${
              pinnedPreviewIndex !== null
                ? isDark
                  ? 'bg-indigo-500/[0.08] ring-1 ring-indigo-400/35 px-1 py-0.5'
                  : 'bg-indigo-500/[0.06] ring-1 ring-indigo-500/30 px-1 py-0.5'
                : ''
            }`}
          >
            {(() => {
              const draggedTab = draggingTabId
                ? tabs.find((t) => t.id === draggingTabId)
                : undefined
              const basePins =
                pinnedPreviewIndex !== null && draggedTab
                  ? pinnedTabs.filter((t) => t.id !== draggedTab.id)
                  : pinnedTabs

              type PinSlot =
                | { kind: 'tab'; tab: TabState }
                | { kind: 'preview'; url?: string; favicon?: string }

              const slots: PinSlot[] = basePins.map((tab) => ({ kind: 'tab', tab }))
              if (pinnedPreviewIndex !== null) {
                const clamped = Math.max(0, Math.min(slots.length, pinnedPreviewIndex))
                slots.splice(clamped, 0, {
                  kind: 'preview',
                  url: draggedTab?.url ?? externalDragLink?.url,
                  favicon: draggedTab?.favicon
                })
              }

              if (slots.length === 0) {
                return (
                  <div
                    className={`h-7 px-2 rounded-lg border border-dashed flex items-center gap-1 text-[11px] ${
                      isDark
                        ? 'border-white/20 text-zinc-400'
                        : 'border-black/15 text-zinc-500'
                    }`}
                  >
                    <Pin size={11} />
                    <span>{tr(lang, 'Pin', '拖入固定')}</span>
                  </div>
                )
              }

              return slots.map((slot) => {
                if (slot.kind === 'preview') {
                  return (
                    <div
                      key="__hpin-preview__"
                      className={`h-7 w-8 rounded-lg border border-dashed flex items-center justify-center pointer-events-none transition-all ${
                        isDark
                          ? 'border-indigo-400/65 bg-indigo-500/15 text-indigo-200'
                          : 'border-indigo-500/55 bg-indigo-500/10 text-indigo-700'
                      }`}
                    >
                      {slot.url ? (
                        <FaviconIcon url={slot.url} favicon={slot.favicon} size={15} />
                      ) : (
                        <Link2 size={13.5} />
                      )}
                    </div>
                  )
                }

                const tab = slot.tab
                const isActive = tab.id === activeTab?.id
                const inSplit =
                  splitView.enabled &&
                  (tab.id === splitView.leftTabId || tab.id === splitView.rightTabId)
                return (
                  <div
                    key={tab.id}
                    draggable
                    onDragStart={(e) => {
                      e.dataTransfer.setData('application/x-arko-tab-id', tab.id)
                      e.dataTransfer.effectAllowed = 'move'
                      const draggedId = tab.id
                      window.setTimeout(() => onTabDragStateChange?.(draggedId), 0)
                    }}
                    onDragEnd={() => {
                      setPinnedPreviewIndex(null)
                      setDragOverHint(null)
                      onTabDragStateChange?.(null)
                    }}
                    onMouseEnter={() => {
                      if (!tab.isLoaded && !isInternalArkoUrl(tab.url)) {
                        window.arko.preconnectUrl?.(tab.url)
                      }
                    }}
                    onClick={() => onSelectTab(tab.id)}
                    onAuxClick={(e) => {
                      if (e.button === 1) onPinTab(tab.id, false)
                    }}
                    onContextMenu={(e) => {
                      e.preventDefault()
                      onTabContextMenu(tab, { x: e.clientX, y: e.clientY })
                    }}
                    title={tr(
                      lang,
                      `${tab.title} (Pinned · Drag to reorder or right-click)`,
                      `${tab.title} (固定标签 · 拖拽排序或右键管理)`
                    )}
                    className={`h-7 w-8 rounded-lg flex items-center justify-center cursor-pointer transition-all ${
                      isActive
                        ? isDark
                          ? 'bg-[#2A2A32] shadow-xs ring-1 ring-white/12'
                          : 'bg-white shadow-xs ring-1 ring-black/6'
                        : inSplit
                          ? 'ring-1 ring-indigo-500/40 bg-indigo-500/10'
                          : isDark
                            ? 'hover:bg-white/8 opacity-75 hover:opacity-100'
                            : 'hover:bg-black/5 opacity-75 hover:opacity-100'
                    }`}
                  >
                    {tab.isLoading ? (
                      <Loader2 size={14} className="animate-spin text-indigo-500" />
                    ) : (
                      <FaviconIcon url={tab.url} favicon={tab.favicon} size={15} />
                    )}
                  </div>
                )
              })
            })()}
            <div className={`h-4 w-[1px] mx-0.5 ${isDark ? 'bg-white/10' : 'bg-black/10'}`} />
          </div>
        )}

        <div className="flex-1 flex items-center gap-1 overflow-x-auto no-scrollbar min-w-0">
          {tabStripNodes}

          <button
            onClick={onNewTab}
            title={tr(lang, 'New Tab (⌘T)', '新建标签页 (⌘T)')}
            className={`app-no-drag h-[28px] px-2 rounded-lg shrink-0 inline-flex items-center gap-1 text-xs transition ${
              isNewTabActive
                ? isDark
                  ? 'bg-white/14 text-white font-medium ring-1 ring-white/15'
                  : 'bg-white text-zinc-900 font-medium shadow-2xs ring-1 ring-black/8'
                : isDark
                  ? 'hover:bg-white/10 text-zinc-400'
                  : 'hover:bg-black/6 text-zinc-600'
            }`}
          >
            <Plus size={14} />
            {isNewTabActive && <span>{tr(lang, 'New Tab', '新建标签页')}</span>}
          </button>

          {ungroupedWebCount >= 3 && (
            <button
              onClick={onOrganizeTabs}
              disabled={organizingTabs}
              title={tr(
                lang,
                'AI Organize Open Tabs into Groups (/organize)',
                'AI 自动按主题整理打开的标签页分组 (/organize)'
              )}
              className={`app-no-drag h-[26px] px-2 rounded-lg text-[11px] font-medium inline-flex items-center gap-1 shrink-0 transition ${
                isDark
                  ? 'bg-indigo-500/12 text-indigo-300 hover:bg-indigo-500/22'
                  : 'bg-indigo-50 text-indigo-600 hover:bg-indigo-100'
              }`}
            >
              {organizingTabs ? (
                <Loader2 size={11} className="animate-spin" />
              ) : (
                <FolderKanban size={11} />
              )}
              <span>{tr(lang, 'Group', '智能分组')}</span>
            </button>
          )}
        </div>

        {compactTopBar && (
          <div className="app-no-drag flex items-center gap-1 shrink-0">
            <button
              onClick={onToggleCompactBar}
              title={tr(lang, 'Expand Smart Bar (⇧⌘S)', '展开完整智能地址栏 (⇧⌘S)')}
              className="p-1.5 rounded-lg opacity-65 hover:opacity-100"
            >
              <Maximize2 size={13} />
            </button>
            <button
              onClick={onToggleSplitView}
              title={tr(lang, 'Split View (⌘⇧\\)', '左右分屏 (⌘⇧\\)')}
              className={`p-1.5 rounded-lg transition ${
                splitView.enabled
                  ? 'bg-indigo-500/20 text-indigo-500'
                  : 'opacity-70 hover:opacity-100'
              }`}
            >
              <Columns2 size={14} />
            </button>
            <button
              onClick={onToggleAISidebar}
              title="Chat (⌘E)"
              className={`h-[26px] px-2.5 rounded-lg text-xs font-medium flex items-center gap-1 transition ${
                aiSidebarOpen
                  ? isDark
                    ? 'bg-zinc-100 text-zinc-900'
                    : 'bg-zinc-900 text-white'
                  : isDark
                    ? 'bg-white/8 text-zinc-200'
                    : 'bg-white text-zinc-800 border border-black/8'
              }`}
            >
              <Sparkles size={12} />
              <span>Chat</span>
            </button>
          </div>
        )}
      </div>

      {/* Row 2: Dia-Style Adaptive Address Bar (Smooth 0fr <-> 1fr collapse) */}
      <div className="arc-collapse-grid" data-open={!compactTopBar}>
        <div className="arc-collapse-inner">
          {(() => {
            const isBarDark =
              !activeTab || isInternalArkoUrl(activeTab.url)
                ? isDark
                : (activeTab.pageTone ?? (isDark ? 'dark' : 'light')) === 'dark'
            const enabledExts = extensions.filter((x) => x.enabled)
            return (
              <div
                style={{
                  backgroundColor: isBarDark ? '#111113' : '#FFFFFF',
                  borderTopColor: isBarDark ? 'rgba(255, 255, 255, 0.07)' : 'rgba(0, 0, 0, 0.06)'
                }}
                className={`app-drag h-[40px] px-3 border-t flex items-center gap-2.5 transition-colors duration-200 ${
                  isBarDark ? 'text-[#F4F4F5]' : 'text-[#18181B]'
                }`}
              >
            <div className="flex items-center gap-1 shrink-0">
              <button
                onClick={onBack}
                disabled={!activeTab?.canGoBack}
                title={tr(lang, 'Back (⌘[)', '后退 (⌘[)')}
                className={`app-no-drag w-7 h-7 flex items-center justify-center rounded-[7px] transition disabled:opacity-25 disabled:pointer-events-none ${
                  isBarDark ? 'text-zinc-200 hover:bg-white/8' : 'text-zinc-700 hover:bg-black/5'
                }`}
              >
                <ArrowLeft size={15} />
              </button>
              <button
                onClick={onForward}
                disabled={!activeTab?.canGoForward}
                title={tr(lang, 'Forward (⌘])', '前进 (⌘])')}
                className={`app-no-drag w-7 h-7 flex items-center justify-center rounded-[7px] transition disabled:opacity-25 disabled:pointer-events-none ${
                  isBarDark ? 'text-zinc-200 hover:bg-white/8' : 'text-zinc-700 hover:bg-black/5'
                }`}
              >
                <ArrowRight size={15} />
              </button>
              <button
                onClick={onReload}
                disabled={!activeTab || isInternalArkoUrl(activeTab.url)}
                title={tr(lang, 'Reload (⌘R)', '重新加载 (⌘R)')}
                className={`app-no-drag w-7 h-7 flex items-center justify-center rounded-[7px] transition disabled:opacity-25 disabled:pointer-events-none ${
                  isBarDark ? 'text-zinc-300 hover:bg-white/8' : 'text-zinc-700 hover:bg-black/5'
                }`}
              >
                <RotateCw size={14} className={activeTab?.isLoading ? 'animate-spin' : ''} />
              </button>
            </div>

            <div
              data-arko-urlbar-anchor="true"
              data-arko-urlbar-align="left"
              onClick={onOpenOmnibox}
              className={`app-no-drag group relative flex-[0_1_460px] min-w-[160px] h-[28px] px-2.5 rounded-[7px] flex items-center gap-1.5 text-[13px] tracking-[-0.008em] cursor-text transition-colors overflow-hidden ${
                omniboxOpen ? 'opacity-0 pointer-events-none' : ''
              } ${isBarDark ? 'hover:bg-white/[0.065]' : 'hover:bg-black/[0.04]'}`}
            >
              {activeTab?.isSensitive ? (
                <span
                  title={tr(
                    lang,
                    'Sensitive Site Protection active: AI reading is blocked on this page',
                    '敏感站点隐私护栏已生效：AI 已自动停止读取此页面'
                  )}
                  className="flex items-center gap-1 text-amber-500 font-medium shrink-0"
                >
                  <ShieldAlert size={13} />
                </span>
              ) : !activeTab?.url || activeTab.url === NEW_TAB_URL ? (
                <Search
                  size={13}
                  className={`shrink-0 ${isBarDark ? 'text-zinc-500' : 'text-zinc-400'}`}
                />
              ) : null}

              <div className="flex-1 min-w-0 flex items-baseline gap-1 overflow-hidden">
                {splitView.enabled && (
                  <span className="px-1.5 py-0.2 rounded text-[10px] font-medium bg-indigo-500/15 text-indigo-500 shrink-0 self-center">
                    {splitView.activePane === 'left'
                      ? tr(lang, 'Left', '左屏')
                      : tr(lang, 'Right', '右屏')}
                  </span>
                )}

                {domain ? (
                  <>
                    <span
                      className={`font-medium shrink-0 max-w-[46%] truncate ${
                        isBarDark ? 'text-[#F4F4F5]' : 'text-[#18181B]'
                      }`}
                    >
                      {domain}
                    </span>
                    {cleanTitle && cleanTitle.toLowerCase() !== domain.toLowerCase() && (
                      <>
                        <span
                          className={`select-none shrink-0 ${
                            isBarDark ? 'text-[#636366]' : 'text-[#B0B0B8]'
                          }`}
                        >
                          /
                        </span>
                        <span
                          className={`truncate min-w-0 font-normal ${
                            isBarDark ? 'text-[#8E8E98]' : 'text-[#9CA3AF]'
                          }`}
                        >
                          {cleanTitle}
                        </span>
                      </>
                    )}
                  </>
                ) : (
                  <span
                    className={`truncate ${
                      !activeTab?.url || activeTab.url === NEW_TAB_URL
                        ? isBarDark
                          ? 'text-zinc-500'
                          : 'text-zinc-400'
                        : isBarDark
                          ? 'text-zinc-200 font-medium'
                          : 'text-zinc-800 font-medium'
                    }`}
                  >
                    {cleanTitle}
                  </span>
                )}
              </div>

              {zoomPct !== 100 && (
                <button
                  type="button"
                  onClick={(e) => {
                    e.stopPropagation()
                    onResetZoom()
                  }}
                  title={tr(lang, 'Reset zoom to 100% (⌘0)', '点击恢复 100% 网页缩放 (⌘0)')}
                  className="px-1.5 py-0.2 rounded text-[10px] font-mono bg-indigo-500/15 text-indigo-500 shrink-0"
                >
                  {zoomPct}%
                </button>
              )}

              <div
                className="hidden group-hover:flex items-center gap-0.5 shrink-0"
                onClick={(e) => e.stopPropagation()}
              >
                {activeTab?.url && !isInternalArkoUrl(activeTab.url) && (
                  <>
                    <button
                      onClick={onOpenReader}
                      title={tr(lang, 'Arko Calm Reader (⇧⌘R)', 'Arko 沉浸阅读视图 (⇧⌘R)')}
                      className={`p-1 rounded ${
                        isBarDark ? 'hover:bg-white/10 text-zinc-400' : 'hover:bg-black/8 text-zinc-500'
                      }`}
                    >
                      <BookOpen size={12} />
                    </button>
                    <button
                      onClick={onOpenInlineWrite}
                      title={tr(
                        lang,
                        'Inline Write & Form Fill Preview (⌘J)',
                        '网页输入框内联帮写与表单填充 (⌘J)'
                      )}
                      className={`p-1 rounded ${
                        isBarDark ? 'hover:bg-white/10 text-zinc-400' : 'hover:bg-black/8 text-zinc-500'
                      }`}
                    >
                      <PenLine size={12} />
                    </button>
                    <button
                      onClick={() => {
                        void navigator.clipboard.writeText(activeTab.url)
                        setCopiedUrl(true)
                        setTimeout(() => setCopiedUrl(false), 1300)
                      }}
                      title={tr(lang, 'Copy URL', '复制网址')}
                      className={`p-1 rounded ${
                        isBarDark ? 'hover:bg-white/10 text-zinc-400' : 'hover:bg-black/8 text-zinc-500'
                      }`}
                    >
                      {copiedUrl ? (
                        <Check size={12} className="text-emerald-500" />
                      ) : (
                        <Copy size={12} />
                      )}
                    </button>
                    <button
                      onClick={onToggleBookmark}
                      title={
                        isBookmarked
                          ? tr(lang, 'Remove Bookmark (⌘D)', '取消收藏 (⌘D)')
                          : tr(lang, 'Bookmark Page (⌘D)', '收藏此页面 (⌘D)')
                      }
                      className={`p-1 rounded ${
                        isBookmarked
                          ? 'text-amber-500'
                          : isBarDark
                            ? 'hover:bg-white/10 text-zinc-400'
                            : 'hover:bg-black/8 text-zinc-500'
                      }`}
                    >
                      <Bookmark size={12} fill={isBookmarked ? 'currentColor' : 'none'} />
                    </button>
                  </>
                )}
              </div>
            </div>

            <div className="flex-[1_0_64px] h-full" aria-hidden="true" />

            <div className="flex items-center gap-1.5 shrink-0">
              {hasUpdateBadge && onOpenUpdatePanel && (
                <button
                  onClick={onOpenUpdatePanel}
                  title={tr(
                    lang,
                    `New version v${updateState?.latestVersion} available · Click to update`,
                    `发现新版本 v${updateState?.latestVersion} · 点击一键更新`
                  )}
                  className="h-[25px] px-2 rounded-full text-[11px] font-medium bg-emerald-500/15 text-emerald-600 border border-emerald-500/30 inline-flex items-center gap-1 hover:bg-emerald-500 hover:text-white transition"
                >
                  <ArrowDownCircle size={12} />
                  <span>
                    {updateState?.status === 'downloaded'
                      ? tr(lang, 'Restart', '重启更新')
                      : `v${updateState?.latestVersion}`}
                  </span>
                </button>
              )}

              {downloads.length > 0 && (
                <button
                  onClick={onOpenDownloads}
                  title={tr(lang, 'Downloads', '下载管理')}
                  className={`relative w-[26px] h-[26px] rounded-[6px] flex items-center justify-center transition ${
                    activeDownloads > 0
                      ? 'text-indigo-500 bg-indigo-500/12'
                      : isBarDark
                        ? 'hover:bg-white/8 text-zinc-400 hover:text-zinc-100'
                        : 'hover:bg-black/5 text-zinc-500 hover:text-zinc-900'
                  }`}
                >
                  <Download size={14} className={activeDownloads > 0 ? 'animate-bounce' : ''} />
                </button>
              )}

              <button
                onClick={onOpenLibrary}
                title={tr(lang, 'Bookmarks & History', '收藏夹与浏览历史')}
                className={`w-[26px] h-[26px] rounded-[6px] flex items-center justify-center transition ${
                  isBarDark
                    ? 'hover:bg-white/8 text-zinc-400 hover:text-zinc-100'
                    : 'hover:bg-black/5 text-zinc-500 hover:text-zinc-900'
                }`}
              >
                <Clock size={14} />
              </button>

              {enabledExts.slice(0, 4).map((ext) => (
                <button
                  key={ext.id}
                  type="button"
                  onClick={(e) => {
                    const rect = e.currentTarget.getBoundingClientRect()
                    void window.arko
                      .openExtensionPopup(ext.id, {
                        x: Math.round(rect.right),
                        y: Math.round(rect.bottom + 4)
                      })
                      .then((res) => {
                        if (!res.ok) {
                          onOpenExtensions?.({ x: rect.right, y: rect.bottom })
                        }
                      })
                  }}
                  onContextMenu={(e) => {
                    e.preventDefault()
                    const rect = e.currentTarget.getBoundingClientRect()
                    onOpenExtensions?.({ x: rect.right, y: rect.bottom })
                  }}
                  title={ext.name}
                  className={`w-[26px] h-[26px] rounded-[6px] flex items-center justify-center transition ${
                    isBarDark ? 'hover:bg-white/8' : 'hover:bg-black/5'
                  }`}
                >
                  {ext.iconDataUrl ? (
                    <img
                      src={ext.iconDataUrl}
                      alt={ext.name}
                      className="w-[15.5px] h-[15.5px] object-contain rounded-[3px]"
                    />
                  ) : (
                    <Puzzle size={13.5} />
                  )}
                </button>
              ))}

              {onOpenExtensions && (
                <button
                  onClick={(e) => {
                    const rect = e.currentTarget.getBoundingClientRect()
                    onOpenExtensions({ x: rect.right, y: rect.bottom })
                  }}
                  title={tr(
                    lang,
                    `Extensions (${enabledExts.length} active)`,
                    `扩展插件中心（已启用 ${enabledExts.length} 个）`
                  )}
                  className={`relative w-[26px] h-[26px] rounded-[6px] flex items-center justify-center transition ${
                    isBarDark
                      ? 'hover:bg-white/8 text-zinc-400 hover:text-zinc-100'
                      : 'hover:bg-black/5 text-zinc-500 hover:text-zinc-900'
                  }`}
                >
                  <Puzzle size={13.5} />
                </button>
              )}

              <button
                onClick={onToggleSplitView}
                title={tr(lang, 'Split View (⌘⇧\\)', '左右并排分屏视图 (⌘⇧\\)')}
                className={`w-[26px] h-[26px] rounded-[6px] flex items-center justify-center transition ${
                  splitView.enabled
                    ? isBarDark
                      ? 'bg-white/14 text-white'
                      : 'bg-black/8 text-zinc-950'
                    : isBarDark
                      ? 'hover:bg-white/8 text-zinc-400 hover:text-zinc-100'
                      : 'hover:bg-black/5 text-zinc-500 hover:text-zinc-900'
                }`}
              >
                <Columns2 size={14} />
              </button>

              <button
                onClick={onToggleCompactBar}
                title={tr(lang, 'Compact Single-Row Bar (⇧⌘S)', '切换单栏极简融合顶栏 (⇧⌘S)')}
                className={`w-[26px] h-[26px] rounded-[6px] flex items-center justify-center transition ${
                  isBarDark
                    ? 'hover:bg-white/8 text-zinc-400 hover:text-zinc-100'
                    : 'hover:bg-black/5 text-zinc-500 hover:text-zinc-900'
                }`}
              >
                <Minimize2 size={13.5} />
              </button>

              <button
                onClick={onOpenSettings}
                title={tr(lang, 'Settings (⌘,)', '设置 (⌘,)')}
                className={`w-[26px] h-[26px] rounded-[6px] flex items-center justify-center transition ${
                  isBarDark
                    ? 'hover:bg-white/8 text-zinc-400 hover:text-zinc-100'
                    : 'hover:bg-black/5 text-zinc-500 hover:text-zinc-900'
                }`}
              >
                <Settings size={14} />
              </button>

              {onOpenAccount && (
                <button
                  onClick={onOpenAccount}
                  title={
                    accountState?.authenticated && accountState.user
                      ? `${accountState.user.email || accountState.user.username} · ${
                          accountState.user.effectiveUnlimited
                            ? '∞'
                            : `$${(accountState.user.remainingUsd ?? 0).toFixed(2)}`
                        }`
                      : tr(lang, 'Sign in to Arko Account', '登录 / 注册 Arko 账号')
                  }
                  className="relative w-[26px] h-[26px] rounded-full flex items-center justify-center shrink-0"
                >
                  {accountState?.authenticated && accountState.user ? (
                    <span
                      className="w-[20px] h-[20px] rounded-full flex items-center justify-center text-[10.5px] font-semibold text-white"
                      style={{ backgroundColor: spaceTheme.accentHex }}
                    >
                      {(
                        accountState.user.displayName ||
                        accountState.user.username ||
                        accountState.user.email ||
                        'U'
                      )
                        .trim()
                        .charAt(0)
                        .toUpperCase()}
                    </span>
                  ) : (
                    <span
                      className={`w-[20px] h-[20px] rounded-full flex items-center justify-center border ${
                        isBarDark
                          ? 'bg-zinc-800 border-white/15 text-zinc-200'
                          : 'bg-zinc-200/85 border-black/10 text-zinc-700'
                      }`}
                    >
                      <UserRound size={12.5} strokeWidth={2} className="translate-y-[1px]" />
                    </span>
                  )}
                </button>
              )}

              <button
                onClick={onToggleAISidebar}
                title={tr(lang, 'Toggle Chat Sidebar (⌘E)', '切换对话侧边栏 (⌘E)')}
                className={`ml-0.5 flex items-center gap-1.5 h-[27px] px-2.5 rounded-[8px] text-[12.5px] font-medium tracking-[-0.01em] transition-colors ${
                  aiSidebarOpen
                    ? isBarDark
                      ? 'bg-[#0A84FF]/22 text-[#64D2FF] ring-1 ring-[#0A84FF]/40'
                      : 'bg-[#0088FF]/12 text-[#0066CC] ring-1 ring-[#0088FF]/25'
                    : isBarDark
                      ? 'bg-white/[0.10] hover:bg-white/[0.16] text-[#F4F4F5]'
                      : 'bg-[#F1F3F5] hover:bg-[#E5E8EC] text-[#18181B]'
                }`}
              >
                <svg
                  width="13"
                  height="13"
                  viewBox="0 0 16 16"
                  fill="none"
                  className="shrink-0"
                  aria-hidden="true"
                >
                  <path
                    d="M8 1.75C4.272 1.75 1.25 4.39 1.25 7.65c0 1.66.786 3.16 2.055 4.23-.14.82-.53 1.66-1.12 2.24a.38.38 0 0 0 .29.65c1.38-.06 2.68-.54 3.59-1.15.61.15 1.26.23 1.935.23 3.728 0 6.75-2.64 6.75-5.9S11.728 1.75 8 1.75Z"
                    fill={isBarDark ? '#0A84FF' : '#0088FF'}
                  />
                </svg>
                <span>Chat</span>
              </button>
            </div>
              </div>
            )
          })()}
        </div>
      </div>

      {activeTab?.isLoading && <div className="arko-loading-bar" />}
    </header>
  )
}

export const HorizontalChrome = React.memo(HorizontalChromeInner, areChromePropsEqual)
