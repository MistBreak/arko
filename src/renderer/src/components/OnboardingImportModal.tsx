import React, { useEffect, useMemo, useRef, useState } from 'react'
import {
  AlertTriangle,
  ArrowRight,
  Bookmark,
  Check,
  ChevronDown,
  Clock,
  FolderOpen,
  Globe,
  KeyRound,
  Layers,
  Lock,
  PanelLeft,
  Puzzle,
  RefreshCw,
  X
} from 'lucide-react'
import { tr } from '@shared/i18n'
import {
  IMPORT_BROWSER_IDS,
  emptyImportProfileSelection,
  importBrowserSupportsAccountData,
  importBrowserTitle
} from '@shared/import-browsers'
import type {
  AppLanguage,
  AppSettings,
  BrowserImportProgressPayload,
  BrowserImportResult,
  DefaultBrowserStatus,
  DetectedBrowserSource,
  ImportBrowserId,
  ImportDataScopes
} from '@shared/types'
import { AppIcon } from './AppIcon'
import { BrowserBrandLogo } from './BrowserBrandLogo'

interface Props {
  isDark: boolean
  isClosing?: boolean
  mode: 'onboarding' | 'standalone'
  settings: AppSettings
  onUpdateSettings: (partial: Partial<AppSettings>) => Promise<AppSettings>
  onShowToast?: (msg: string) => void
  onOpenExtensions?: () => void
  onClose: () => void
}

type WizardPhase = 'configure' | 'animating' | 'completed'

const CalmSwitch: React.FC<{
  checked: boolean
  isDark: boolean
  onChange: (next: boolean) => void
}> = ({ checked, isDark, onChange }) => (
  <button
    type="button"
    role="switch"
    aria-checked={checked}
    onClick={() => onChange(!checked)}
    className={`relative inline-flex h-[19px] w-[33px] shrink-0 items-center rounded-full transition-colors duration-200 cursor-pointer ${
      checked
        ? isDark
          ? 'bg-zinc-100'
          : 'bg-zinc-900'
        : isDark
          ? 'bg-white/[0.12]'
          : 'bg-black/[0.12]'
    }`}
  >
    <span
      className={`inline-block h-[15px] w-[15px] rounded-full shadow-xs transition-transform duration-200 ease-[cubic-bezier(0.22,1,0.36,1)] ${
        checked
          ? isDark
            ? 'translate-x-[16px] bg-zinc-950'
            : 'translate-x-[16px] bg-white'
          : 'translate-x-[2px] bg-white'
      }`}
    />
  </button>
)

export const OnboardingImportModal: React.FC<Props> = ({
  isDark,
  isClosing = false,
  mode,
  settings,
  onUpdateSettings,
  onShowToast,
  onClose
}) => {
  const lang: AppLanguage = settings.language === 'zh-CN' ? 'zh-CN' : 'en'
  const isOnboarding = mode === 'onboarding'

  const [scanning, setScanning] = useState(true)
  const [sources, setSources] = useState<DetectedBrowserSource[]>([])
  const [selectedBrowserId, setSelectedBrowserId] = useState<ImportBrowserId>('arc')
  const [showAllBrowsers, setShowAllBrowsers] = useState(false)
  const [showAdvancedLayout, setShowAdvancedLayout] = useState(false)
  const [selectedProfileIdsByBrowser, setSelectedProfileIdsByBrowser] = useState<
    Record<ImportBrowserId, string[]>
  >(emptyImportProfileSelection)

  const [scopes, setScopes] = useState<ImportDataScopes>({
    spacesAndPinned: true,
    openTabs: true,
    sessions: true,
    extensions: true,
    bookmarks: true,
    history: true
  })
  const [createSpacesFromProfiles, setCreateSpacesFromProfiles] = useState(true)
  const [replaceStarterSpaces, setReplaceStarterSpaces] = useState(true)

  const [phase, setPhase] = useState<WizardPhase>('configure')
  const [errorMsg, setErrorMsg] = useState<string | null>(null)
  const [completedResult, setCompletedResult] = useState<BrowserImportResult | null>(null)

  const [displayPercent, setDisplayPercent] = useState(0)
  const [liveProgressHint, setLiveProgressHint] = useState<{ en: string; zh: string } | null>(null)
  const [celebrating, setCelebrating] = useState(false)

  const backendTargetPctRef = useRef(12)
  const backendResultRef = useRef<BrowserImportResult | null>(null)
  const backendErrorRef = useRef<string | null>(null)
  const animRafRef = useRef<number | null>(null)

  const [defaultBrowserStatus, setDefaultBrowserStatus] = useState<DefaultBrowserStatus | null>(
    null
  )
  const [settingDefaultBrowser, setSettingDefaultBrowser] = useState(false)

  useEffect(() => {
    const refreshDefault = (): void => {
      void window.arko
        .getDefaultBrowserStatus()
        .then(setDefaultBrowserStatus)
        .catch(() => {})
    }
    refreshDefault()
    window.addEventListener('focus', refreshDefault)
    return () => window.removeEventListener('focus', refreshDefault)
  }, [phase])

  useEffect(() => {
    if (isOnboarding || phase === 'animating') return
    const onKeyDown = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault()
        onClose()
      }
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [isOnboarding, phase, onClose])

  const handleMakeDefaultBrowser = async (): Promise<void> => {
    setSettingDefaultBrowser(true)
    try {
      const res = await window.arko.setAsDefaultBrowser()
      setDefaultBrowserStatus(res.status)
      if (res.requiresPackagedApp) {
        onShowToast?.(
          tr(
            lang,
            'System Settings opened — install packaged Arko.app to register directly',
            '已打开系统设置；打包安装 Arko.app 后可直接注册为默认浏览器'
          )
        )
      } else if (res.promptedSystemDialog) {
        onShowToast?.(
          tr(
            lang,
            'Confirm “Use Arko” in the system prompt',
            '请在系统弹窗中点击「使用 “Arko”」完成设置'
          )
        )
      } else if (res.openedSystemSettings) {
        onShowToast?.(
          tr(lang, 'Select Arko in System Settings', '请在打开的系统设置中选择 Arko')
        )
      }
    } finally {
      setSettingDefaultBrowser(false)
    }
  }

  const runScan = async (preserveCustom = true): Promise<void> => {
    setScanning(true)
    setErrorMsg(null)
    try {
      const detected = await window.arko.detectImportBrowsers()
      setSources((prev) =>
        detected.map((d) => {
          if (preserveCustom) {
            const existingCustom = prev.find((p) => p.id === d.id && p.isCustomPath && p.detected)
            if (existingCustom) return existingCustom
          }
          return d
        })
      )

      const initSelection = emptyImportProfileSelection()
      for (const src of detected) {
        initSelection[src.id] = src.profiles.map((p) => p.id)
      }
      setSelectedProfileIdsByBrowser((prev) => {
        const next = emptyImportProfileSelection()
        for (const id of IMPORT_BROWSER_IDS) {
          next[id] = prev[id]?.length ? prev[id] : initSelection[id]
        }
        return next
      })

      const firstDetected = detected.find((d) => d.detected)
      if (firstDetected) {
        setSelectedBrowserId((prev) =>
          detected.some((d) => d.id === prev && d.detected) ? prev : firstDetected.id
        )
      }
    } catch (err: any) {
      setErrorMsg(err?.message || 'Failed to scan local browsers')
    } finally {
      setScanning(false)
    }
  }

  useEffect(() => {
    void runScan(false)
  }, [])

  useEffect(() => {
    const unsub = window.arko.onImportProgress((payload: BrowserImportProgressPayload) => {
      backendTargetPctRef.current = Math.max(backendTargetPctRef.current, payload.percent)
      if (payload.detail || payload.detailZh) {
        setLiveProgressHint({
          en: payload.detail || '',
          zh: payload.detailZh || payload.detail || ''
        })
      }
    })
    return () => {
      unsub()
      if (animRafRef.current !== null) {
        window.cancelAnimationFrame(animRafRef.current)
      }
    }
  }, [])

  const detectedIds = useMemo(
    () => IMPORT_BROWSER_IDS.filter((id) => sources.find((s) => s.id === id)?.detected),
    [sources]
  )

  const primaryBrowserIds = useMemo(() => {
    const base =
      detectedIds.length > 0
        ? detectedIds
        : (['arc', 'chrome', 'safari'] as ImportBrowserId[])
    if (base.includes(selectedBrowserId)) return base
    return [...base, selectedBrowserId]
  }, [detectedIds, selectedBrowserId])

  const extraBrowserIds = useMemo(
    () => IMPORT_BROWSER_IDS.filter((id) => !primaryBrowserIds.includes(id)),
    [primaryBrowserIds]
  )

  const selectedSource = useMemo(
    () => sources.find((s) => s.id === selectedBrowserId),
    [sources, selectedBrowserId]
  )

  const activeProfileIds = selectedProfileIdsByBrowser[selectedBrowserId] || []

  const selectedProfilesOrdered = useMemo(() => {
    if (!selectedSource) return []
    const set = new Set(activeProfileIds)
    return selectedSource.profiles.filter((p) => set.has(p.id))
  }, [selectedSource, activeProfileIds])

  const toggleProfileSelection = (profileId: string): void => {
    if (!selectedSource) return
    setSelectedProfileIdsByBrowser((prev) => {
      const curSet = new Set(prev[selectedBrowserId] || [])
      if (curSet.has(profileId)) {
        curSet.delete(profileId)
      } else {
        curSet.add(profileId)
      }
      const orderedNext = selectedSource.profiles
        .map((p) => p.id)
        .filter((id) => curSet.has(id))
      return { ...prev, [selectedBrowserId]: orderedNext }
    })
  }

  const handlePickCustomPath = async (): Promise<void> => {
    setErrorMsg(null)
    const inspected = await window.arko.pickCustomBrowserImportPath(selectedBrowserId)
    if (!inspected) return
    if (!inspected.detected) {
      setErrorMsg(
        tr(
          lang,
          'No valid browser profile or bookmarks file found in selected path.',
          '所选路径未识别到有效的浏览器配置或书签文件。'
        )
      )
      return
    }
    setSources((prev) => prev.map((s) => (s.id === selectedBrowserId ? inspected : s)))
    setSelectedProfileIdsByBrowser((prev) => ({
      ...prev,
      [selectedBrowserId]: inspected.profiles.map((p) => p.id)
    }))
  }

  const handleSkipOrDismiss = async (): Promise<void> => {
    if (isOnboarding) {
      await window.arko.completeOnboarding()
      onShowToast?.(
        tr(lang, 'You can import browser data anytime in Settings.', '随时可在「设置」中导入浏览器数据')
      )
    }
    onClose()
  }

  const handleFinishCompleted = (): void => {
    if (isOnboarding) {
      void window.arko.completeOnboarding().catch(() => {})
    }
    onClose()
  }

  const supportsAccountData = importBrowserSupportsAccountData(selectedBrowserId)
  const effectiveScopes: ImportDataScopes = supportsAccountData
    ? scopes
    : { ...scopes, sessions: false, extensions: false }

  const anyScopeEnabled = Boolean(
    effectiveScopes.spacesAndPinned ||
      effectiveScopes.openTabs ||
      effectiveScopes.sessions ||
      effectiveScopes.extensions ||
      effectiveScopes.bookmarks ||
      effectiveScopes.history
  )

  const handleExecuteImport = (): void => {
    if (!selectedSource || !selectedSource.detected || !anyScopeEnabled) return
    setErrorMsg(null)
    setCelebrating(false)
    setDisplayPercent(0)
    setLiveProgressHint(null)
    backendTargetPctRef.current = 15
    backendResultRef.current = null
    backendErrorRef.current = null
    setPhase('animating')

    const startTime = performance.now()
    const MIN_CINEMATIC_DURATION_MS = 2200
    let currentVisual = 0

    void window.arko
      .executeBrowserImport({
        browserId: selectedBrowserId,
        customPath: selectedSource.isCustomPath ? selectedSource.dataRootPath : null,
        selectedProfileIds:
          selectedProfilesOrdered.length > 0
            ? selectedProfilesOrdered.map((p) => p.id)
            : undefined,
        scopes: effectiveScopes,
        createSpacesFromProfiles,
        replaceStarterSpaces
      })
      .then((res) => {
        if (!res.ok) {
          backendErrorRef.current =
            res.error || tr(lang, 'Import failed.', '导入失败，请检查数据目录权限。')
        } else {
          backendTargetPctRef.current = 100
          backendResultRef.current = res
        }
      })
      .catch((err: any) => {
        backendErrorRef.current = err?.message || 'Unexpected error during import'
      })

    const tick = (now: number): void => {
      if (backendErrorRef.current) {
        setErrorMsg(backendErrorRef.current)
        setPhase('configure')
        return
      }

      const elapsed = now - startTime
      const timeLinearCap = Math.min(100, (elapsed / MIN_CINEMATIC_DURATION_MS) * 100)
      const isDoneOnBackend = backendResultRef.current !== null

      const allowedCeiling = isDoneOnBackend
        ? timeLinearCap
        : Math.min(86, Math.max(backendTargetPctRef.current, timeLinearCap * 0.82))

      const delta = allowedCeiling - currentVisual
      if (delta > 0) {
        currentVisual += Math.max(0.32, delta * (isDoneOnBackend ? 0.18 : 0.09))
      }
      if (isDoneOnBackend && elapsed >= MIN_CINEMATIC_DURATION_MS && currentVisual >= 99.1) {
        currentVisual = 100
      }

      setDisplayPercent(Math.min(100, currentVisual))

      if (currentVisual >= 100 && backendResultRef.current) {
        setCelebrating(true)
        const finalResult = backendResultRef.current
        window.setTimeout(() => {
          setCompletedResult(finalResult)
          setCelebrating(false)
          setPhase('completed')
        }, 420)
        return
      }

      animRafRef.current = window.requestAnimationFrame(tick)
    }

    animRafRef.current = window.requestAnimationFrame(tick)
  }

  const selectedPinnedCount = useMemo(
    () =>
      selectedProfilesOrdered.reduce(
        (sum, p) => sum + (p.favoriteCount || 0) + (p.pinnedCount || 0),
        0
      ),
    [selectedProfilesOrdered]
  )

  const selectedOpenTabsCount = useMemo(
    () => selectedProfilesOrdered.reduce((sum, p) => sum + (p.openTabCount || 0), 0),
    [selectedProfilesOrdered]
  )

  const browserDisplayLabel = importBrowserTitle(
    selectedBrowserId,
    lang,
    selectedSource?.dataRootPath
  )

  const scopeItems = useMemo(() => {
    const items: Array<{
      key: keyof ImportDataScopes
      label: string
      count?: number
      Icon: React.FC<{ size?: number; strokeWidth?: number; className?: string }>
      hidden?: boolean
    }> = [
      {
        key: 'spacesAndPinned',
        label: tr(lang, 'Spaces & Pinned', '空间与常驻'),
        count: selectedPinnedCount || undefined,
        Icon: Layers
      },
      {
        key: 'openTabs',
        label: tr(lang, 'Open Tabs', '打开的标签'),
        count: selectedOpenTabsCount || selectedSource?.openTabsEstimate || undefined,
        Icon: PanelLeft
      },
      {
        key: 'sessions',
        label: tr(lang, 'Logins & Cookies', '登录状态'),
        Icon: KeyRound,
        hidden: !supportsAccountData
      },
      {
        key: 'extensions',
        label: tr(lang, 'Extensions', '扩展插件'),
        count: selectedSource?.extensionsEstimate || undefined,
        Icon: Puzzle,
        hidden: !supportsAccountData
      },
      {
        key: 'bookmarks',
        label: tr(lang, 'Bookmarks', '书签收藏'),
        count: selectedSource?.bookmarksEstimate || undefined,
        Icon: Bookmark
      },
      {
        key: 'history',
        label: tr(lang, 'History', '浏览历史'),
        Icon: Clock
      }
    ]
    return items.filter((i) => !i.hidden)
  }, [
    lang,
    selectedPinnedCount,
    selectedOpenTabsCount,
    selectedSource,
    supportsAccountData
  ])

  const enabledScopesCount = useMemo(
    () => scopeItems.filter((item) => Boolean(scopes[item.key])).length,
    [scopeItems, scopes]
  )

  const completedSummaryTags = useMemo(() => {
    if (!completedResult) return []
    const tags: string[] = []
    const spCount = completedResult.importedSpaces?.length || completedResult.spacesCreated
    if (spCount > 0) tags.push(tr(lang, `${spCount} Spaces`, `${spCount} 个空间`))
    const pinCount = completedResult.favoritesImported + completedResult.pinnedTabsImported
    if (pinCount > 0) tags.push(tr(lang, `${pinCount} Pinned`, `${pinCount} 个常驻`))
    if ((completedResult.openTabsImported ?? 0) > 0) {
      tags.push(
        tr(
          lang,
          `${completedResult.openTabsImported} Tabs`,
          `${completedResult.openTabsImported} 个标签`
        )
      )
    }
    if ((completedResult.extensionsImported ?? 0) > 0) {
      tags.push(
        tr(
          lang,
          `${completedResult.extensionsImported} Extensions`,
          `${completedResult.extensionsImported} 个扩展`
        )
      )
    }
    if (completedResult.bookmarksImported > 0) {
      tags.push(
        tr(
          lang,
          `${completedResult.bookmarksImported} Bookmarks`,
          `${completedResult.bookmarksImported} 条书签`
        )
      )
    }
    if ((completedResult.cookiesImported ?? 0) > 0) {
      tags.push(tr(lang, 'Logins synced', '已同步登录态'))
    }
    return tags
  }, [completedResult, lang])

  const renderBrowserTile = (bid: ImportBrowserId): React.ReactNode => {
    const src = sources.find((s) => s.id === bid)
    const isSelected = selectedBrowserId === bid
    const detected = Boolean(src?.detected)
    const title = importBrowserTitle(bid, lang, src?.dataRootPath)

    const subtitle = scanning
      ? tr(lang, 'Scanning…', '检测中…')
      : detected
        ? bid === 'arc' && src?.spacesCount
          ? tr(lang, `${src.spacesCount} Spaces`, `${src.spacesCount} 个空间`)
          : src && src.profiles.length > 1
            ? tr(lang, `${src.profiles.length} Profiles`, `${src.profiles.length} 个配置`)
            : tr(lang, 'Detected', '已安装')
        : tr(lang, 'Not found', '未安装')

    return (
      <button
        key={bid}
        type="button"
        onClick={() => {
          setSelectedBrowserId(bid)
          setErrorMsg(null)
        }}
        className={`group arc-pressable relative px-3 py-2.5 rounded-2xl border flex items-center gap-2.5 text-left cursor-pointer ${
          isSelected
            ? isDark
              ? 'bg-white/[0.08] border-white/22 text-zinc-100 shadow-[0_4px_16px_-4px_rgba(0,0,0,0.5)]'
              : 'bg-white border-zinc-900/18 text-zinc-900 shadow-[0_3px_12px_-3px_rgba(0,0,0,0.08)]'
            : isDark
              ? 'bg-white/[0.025] border-white/[0.05] text-zinc-300 hover:bg-white/[0.05] hover:border-white/[0.10]'
              : 'bg-black/[0.02] border-black/[0.04] text-zinc-700 hover:bg-black/[0.04] hover:border-black/[0.08]'
        }`}
      >
        <span
          className={`transition-transform duration-300 ease-[cubic-bezier(0.22,1,0.36,1)] group-hover:scale-[1.05] ${
            !detected && !isSelected ? 'opacity-55 grayscale-[25%]' : ''
          }`}
        >
          <BrowserBrandLogo id={bid} size={27} />
        </span>

        <div className="min-w-0 flex-1">
          <div className="font-medium text-[12.5px] leading-tight truncate">{title}</div>
          <div
            className={`text-[10.5px] leading-tight mt-0.5 truncate tabular-nums ${
              isSelected
                ? isDark
                  ? 'text-zinc-400'
                  : 'text-zinc-500'
                : isDark
                  ? 'text-zinc-500'
                  : 'text-zinc-400'
            }`}
          >
            {subtitle}
          </div>
        </div>
      </button>
    )
  }

  const languageSwitchButton = (
    <button
      type="button"
      disabled={phase === 'animating'}
      onClick={() => void onUpdateSettings({ language: lang === 'zh-CN' ? 'en' : 'zh-CN' })}
      title={tr(lang, 'Switch Language', '切换语言')}
      className={`app-no-drag h-7 px-2.5 rounded-full text-[11px] font-medium inline-flex items-center gap-1.5 border transition cursor-pointer disabled:opacity-35 ${
        isDark
          ? 'bg-white/[0.04] border-white/[0.08] hover:bg-white/[0.09] text-zinc-300'
          : 'bg-black/[0.025] border-black/[0.07] hover:bg-black/[0.06] text-zinc-600'
      }`}
    >
      <Globe size={11} strokeWidth={1.8} className="opacity-65" />
      <span>{lang === 'zh-CN' ? 'EN' : '中文'}</span>
    </button>
  )

  return (
    <div
      onClick={() => {
        if (!isOnboarding && phase !== 'animating') onClose()
      }}
      className={`fixed inset-0 z-50 flex flex-col items-center justify-center p-4 sm:p-6 select-none overflow-hidden ${
        isClosing ? 'arc-backdrop-exit' : 'arc-backdrop-enter'
      } ${
        isOnboarding
          ? isDark
            ? 'bg-[#111113]/[0.96] backdrop-blur-2xl text-zinc-100'
            : 'bg-[#F7F7F8]/[0.96] backdrop-blur-2xl text-zinc-900'
          : isDark
            ? 'bg-black/55 backdrop-blur-md text-zinc-100'
            : 'bg-black/30 backdrop-blur-md text-zinc-900'
      }`}
    >
      {/* Subtle Architectural Ambient Light Field in Onboarding Mode */}
      {isOnboarding && (
        <>
          <div
            aria-hidden
            className="pointer-events-none absolute inset-0"
            style={{
              background: isDark
                ? 'radial-gradient(ellipse 68% 46% at 50% -4%, rgba(255,255,255,0.055), transparent 72%)'
                : 'radial-gradient(ellipse 68% 46% at 50% -4%, rgba(255,255,255,0.95), transparent 72%)'
            }}
          />
          <div className="app-drag fixed top-0 inset-x-0 h-12 pl-20 pr-5 flex items-center justify-end z-20">
            {languageSwitchButton}
          </div>
        </>
      )}

      {/* Main Sculptural Surface */}
      <div
        onClick={(e) => e.stopPropagation()}
        style={{
          boxShadow: isDark
            ? '0 32px 84px -18px rgba(0, 0, 0, 0.72), inset 0 1px 0 rgba(255, 255, 255, 0.07)'
            : '0 28px 72px -18px rgba(15, 15, 20, 0.12), 0 2px 6px rgba(15, 15, 20, 0.03), inset 0 1px 0 rgba(255, 255, 255, 0.9)'
        }}
        className={`relative z-10 w-full max-w-[536px] max-h-[88vh] rounded-[28px] border flex flex-col overflow-hidden ${
          isClosing ? 'arc-modal-exit' : 'arc-modal-enter'
        } ${
          isDark
            ? 'bg-[#18181B]/95 border-white/[0.08] text-zinc-100'
            : 'bg-[#FCFCFD]/95 border-black/[0.07] text-zinc-900'
        }`}
      >
        {/* Standalone Top-Right Controls */}
        {!isOnboarding && (
          <div className="absolute top-4 right-4 z-20 flex items-center gap-1.5">
            {languageSwitchButton}
            {phase !== 'animating' && (
              <button
                type="button"
                onClick={onClose}
                aria-label={tr(lang, 'Close', '关闭')}
                className={`w-7 h-7 rounded-full inline-flex items-center justify-center transition cursor-pointer ${
                  isDark
                    ? 'text-zinc-400 hover:text-zinc-100 hover:bg-white/[0.08]'
                    : 'text-zinc-400 hover:text-zinc-800 hover:bg-black/[0.05]'
                }`}
              >
                <X size={14.5} />
              </button>
            )}
          </div>
        )}

        {/* ==================== PHASE 1: CALM EDITORIAL CONFIGURE ==================== */}
        {phase === 'configure' && (
          <>
            <div className="flex-1 overflow-y-auto px-7 pt-7 pb-4 space-y-5">
              {/* Stage 1: Editorial Centered Hero */}
              <div className="arko-stage-1 flex flex-col items-center text-center">
                <div className="mb-3.5">
                  <AppIcon
                    size={46}
                    isDark={isDark}
                    monochrome
                    className="drop-shadow-[0_4px_12px_rgba(0,0,0,0.08)]"
                  />
                </div>
                <h1 className="text-[20px] font-semibold tracking-[-0.022em] leading-snug">
                  {isOnboarding
                    ? tr(lang, 'Welcome to Arko', '欢迎使用 Arko')
                    : tr(lang, 'Import Browser Data', '导入浏览器数据')}
                </h1>
                <p
                  className={`mt-1.5 text-[13px] leading-[1.55] max-w-[390px] ${
                    isDark ? 'text-zinc-400' : 'text-zinc-500'
                  }`}
                >
                  {isOnboarding
                    ? tr(
                        lang,
                        'Bring your spaces, tabs, bookmarks, and logins over in seconds.',
                        '几秒内将熟悉的空间、标签页、书签与登录态带入新工作区。'
                      )
                    : tr(
                        lang,
                        'Copy spaces, bookmarks, and logins locally without touching your original browser.',
                        '本地只读复制空间、书签与登录状态，原浏览器不受任何影响。'
                      )}
                </p>
              </div>

              {/* Stage 2: Browser Selector Dock */}
              <div className="arko-stage-2 space-y-2">
                <div className="flex items-center justify-between px-0.5">
                  <span
                    className={`text-[11.5px] font-medium tracking-[0.01em] ${
                      isDark ? 'text-zinc-500' : 'text-zinc-400'
                    }`}
                  >
                    {tr(lang, 'Source browser', '选择来源浏览器')}
                  </span>

                  <div className="flex items-center gap-3">
                    {extraBrowserIds.length > 0 && (
                      <button
                        type="button"
                        onClick={() => setShowAllBrowsers((v) => !v)}
                        className={`text-[11.5px] inline-flex items-center gap-1 transition cursor-pointer ${
                          isDark
                            ? 'text-zinc-500 hover:text-zinc-200'
                            : 'text-zinc-400 hover:text-zinc-800'
                        }`}
                      >
                        <span>
                          {showAllBrowsers
                            ? tr(lang, 'Fewer', '收起更多')
                            : tr(
                                lang,
                                `More (${extraBrowserIds.length})`,
                                `更多 (${extraBrowserIds.length})`
                              )}
                        </span>
                        <ChevronDown
                          size={11.5}
                          className={`transition-transform duration-200 ${
                            showAllBrowsers ? 'rotate-180' : ''
                          }`}
                        />
                      </button>
                    )}
                    <button
                      type="button"
                      disabled={scanning}
                      onClick={() => void runScan(true)}
                      title={tr(lang, 'Re-scan local browsers', '重新检测本地浏览器')}
                      className={`p-1 -m-1 rounded-md inline-flex items-center justify-center transition cursor-pointer disabled:opacity-40 ${
                        isDark
                          ? 'text-zinc-500 hover:text-zinc-200'
                          : 'text-zinc-400 hover:text-zinc-800'
                      }`}
                    >
                      <RefreshCw size={11.5} className={scanning ? 'animate-spin' : ''} />
                    </button>
                  </div>
                </div>

                <div className="grid grid-cols-3 gap-2">
                  {primaryBrowserIds.map(renderBrowserTile)}
                </div>

                {extraBrowserIds.length > 0 && (
                  <div className="arc-collapse-grid" data-open={showAllBrowsers}>
                    <div className="arc-collapse-inner">
                      <div className="grid grid-cols-3 gap-2 pt-2">
                        {extraBrowserIds.map(renderBrowserTile)}
                      </div>
                    </div>
                  </div>
                )}
              </div>

              {/* Stage 3: Unified Grouped Inspector Card */}
              {selectedSource && (
                <div className="arko-stage-3">
                  <div
                    key={selectedBrowserId}
                    className={`arko-panel-switch rounded-2xl border overflow-hidden ${
                      isDark
                        ? 'bg-white/[0.02] border-white/[0.07]'
                        : 'bg-white border-black/[0.06] shadow-[0_1px_3px_rgba(0,0,0,0.02)]'
                    }`}
                  >
                    {selectedSource.detected ? (
                      <>
                        {/* Inspector Header Bar */}
                        <div
                          className={`px-3.5 py-2.5 border-b flex items-center justify-between gap-2 ${
                            isDark ? 'border-white/[0.055]' : 'border-black/[0.05]'
                          }`}
                        >
                          <div className="flex items-center gap-2 min-w-0">
                            <span
                              className={`text-[12px] font-medium ${
                                isDark ? 'text-zinc-300' : 'text-zinc-700'
                              }`}
                            >
                              {tr(lang, 'Items to transfer', '迁移内容')}
                            </span>
                            <span
                              className={`text-[11px] tabular-nums ${
                                isDark ? 'text-zinc-500' : 'text-zinc-400'
                              }`}
                            >
                              {enabledScopesCount}/{scopeItems.length}
                            </span>
                          </div>

                          <button
                            type="button"
                            onClick={() => void handlePickCustomPath()}
                            className={`text-[11.5px] inline-flex items-center gap-1.5 transition cursor-pointer ${
                              isDark
                                ? 'text-zinc-500 hover:text-zinc-200'
                                : 'text-zinc-400 hover:text-zinc-800'
                            }`}
                          >
                            <FolderOpen size={11.5} strokeWidth={1.8} />
                            <span>
                              {selectedSource.isCustomPath
                                ? tr(lang, 'Change folder…', '更换目录…')
                                : tr(lang, 'Custom folder…', '手动指定目录…')}
                            </span>
                          </button>
                        </div>

                        {/* Spaces / Profiles Selector Row (when multiple exist) */}
                        {selectedSource.profiles.length > 1 && (
                          <div
                            className={`px-3.5 py-2.5 border-b space-y-2 ${
                              isDark ? 'border-white/[0.055]' : 'border-black/[0.05]'
                            }`}
                          >
                            <div className="flex items-center justify-between">
                              <span
                                className={`text-[11px] font-medium ${
                                  isDark ? 'text-zinc-500' : 'text-zinc-400'
                                }`}
                              >
                                {selectedBrowserId === 'arc'
                                  ? tr(lang, 'Spaces', '包含空间')
                                  : tr(lang, 'Profiles', '包含配置')}
                              </span>
                              <span
                                className={`text-[11px] tabular-nums ${
                                  isDark ? 'text-zinc-500' : 'text-zinc-400'
                                }`}
                              >
                                {selectedProfilesOrdered.length}/{selectedSource.profiles.length}
                              </span>
                            </div>

                            <div className="flex flex-wrap gap-1.5">
                              {selectedSource.profiles.map((prof) => {
                                const checked = activeProfileIds.includes(prof.id)
                                return (
                                  <button
                                    key={prof.id}
                                    type="button"
                                    onClick={() => toggleProfileSelection(prof.id)}
                                    className={`arc-pressable h-7 px-2.5 rounded-full border text-[12px] inline-flex items-center gap-1.5 cursor-pointer ${
                                      checked
                                        ? isDark
                                          ? 'bg-white/[0.09] border-white/20 text-zinc-100 font-medium'
                                          : 'bg-zinc-900/[0.055] border-zinc-900/20 text-zinc-900 font-medium'
                                        : isDark
                                          ? 'bg-transparent border-white/[0.07] text-zinc-500 hover:text-zinc-300'
                                          : 'bg-transparent border-black/[0.07] text-zinc-400 hover:text-zinc-700'
                                    }`}
                                  >
                                    {prof.accentColor ? (
                                      <span
                                        style={{ backgroundColor: prof.accentColor }}
                                        className={`w-2 h-2 rounded-full shrink-0 transition-opacity ${
                                          checked ? 'opacity-100' : 'opacity-45'
                                        }`}
                                      />
                                    ) : (
                                      <span className="text-[11px] leading-none">
                                        {prof.emoji || '•'}
                                      </span>
                                    )}
                                    <span className="truncate max-w-[124px]">{prof.name}</span>
                                    {checked && (
                                      <Check
                                        size={11}
                                        strokeWidth={2.5}
                                        className={isDark ? 'text-zinc-200' : 'text-zinc-800'}
                                      />
                                    )}
                                  </button>
                                )
                              })}
                            </div>
                          </div>
                        )}

                        {/* Hairline 2-Column Data Scopes Matrix */}
                        <div className="grid grid-cols-2">
                          {scopeItems.map((item, idx) => {
                            const checked = Boolean(scopes[item.key])
                            const isRightCol = idx % 2 === 1
                            const rowIdx = Math.floor(idx / 2)
                            const totalRows = Math.ceil(scopeItems.length / 2)
                            const hasBottomBorder = rowIdx < totalRows - 1
                            const IconComp = item.Icon

                            return (
                              <button
                                key={item.key}
                                type="button"
                                onClick={() =>
                                  setScopes((s) => ({ ...s, [item.key]: !s[item.key] }))
                                }
                                className={`px-3.5 py-2.5 flex items-center justify-between gap-2.5 text-left transition-colors cursor-pointer ${
                                  !isRightCol
                                    ? isDark
                                      ? 'border-r border-white/[0.05]'
                                      : 'border-r border-black/[0.045]'
                                    : ''
                                } ${
                                  hasBottomBorder
                                    ? isDark
                                      ? 'border-b border-white/[0.05]'
                                      : 'border-b border-black/[0.045]'
                                    : ''
                                } ${
                                  isDark
                                    ? 'hover:bg-white/[0.03]'
                                    : 'hover:bg-black/[0.018]'
                                }`}
                              >
                                <span className="flex items-center gap-2.5 min-w-0">
                                  <span
                                    className={`w-6 h-6 rounded-lg flex items-center justify-center shrink-0 transition-colors ${
                                      checked
                                        ? isDark
                                          ? 'bg-white/[0.07] text-zinc-200'
                                          : 'bg-black/[0.045] text-zinc-800'
                                        : isDark
                                          ? 'bg-white/[0.025] text-zinc-600'
                                          : 'bg-black/[0.02] text-zinc-400'
                                    }`}
                                  >
                                    <IconComp size={13.5} strokeWidth={1.8} />
                                  </span>
                                  <span
                                    className={`text-[12.5px] font-medium truncate transition-colors ${
                                      checked
                                        ? isDark
                                          ? 'text-zinc-100'
                                          : 'text-zinc-900'
                                        : isDark
                                          ? 'text-zinc-500'
                                          : 'text-zinc-400'
                                    }`}
                                  >
                                    {item.label}
                                  </span>
                                  {typeof item.count === 'number' && item.count > 0 && (
                                    <span
                                      className={`text-[11px] tabular-nums shrink-0 ${
                                        isDark ? 'text-zinc-500' : 'text-zinc-400'
                                      }`}
                                    >
                                      {item.count}
                                    </span>
                                  )}
                                </span>

                                <span
                                  key={checked ? 'on' : 'off'}
                                  className={`w-[17px] h-[17px] rounded-full flex items-center justify-center shrink-0 transition-colors ${
                                    checked
                                      ? isDark
                                        ? 'arko-check-pop bg-zinc-100 text-zinc-950'
                                        : 'arko-check-pop bg-zinc-900 text-white'
                                      : isDark
                                        ? 'border border-white/16'
                                        : 'border border-black/15'
                                  }`}
                                >
                                  {checked && <Check size={10.5} strokeWidth={2.8} />}
                                </span>
                              </button>
                            )
                          })}
                        </div>

                        {/* Smooth Spring Accordion for Workspace Layout Options */}
                        <div
                          className={`border-t ${
                            isDark ? 'border-white/[0.055]' : 'border-black/[0.05]'
                          }`}
                        >
                          <button
                            type="button"
                            onClick={() => setShowAdvancedLayout((v) => !v)}
                            className={`w-full px-3.5 py-2 flex items-center justify-between text-[11.5px] transition cursor-pointer ${
                              isDark
                                ? 'text-zinc-500 hover:text-zinc-300 hover:bg-white/[0.02]'
                                : 'text-zinc-400 hover:text-zinc-700 hover:bg-black/[0.015]'
                            }`}
                          >
                            <span>{tr(lang, 'Workspace options', '空间组织选项')}</span>
                            <ChevronDown
                              size={12}
                              className={`transition-transform duration-200 ${
                                showAdvancedLayout ? 'rotate-180' : ''
                              }`}
                            />
                          </button>

                          <div className="arc-collapse-grid" data-open={showAdvancedLayout}>
                            <div className="arc-collapse-inner">
                              <div
                                className={`px-3.5 pb-3 pt-1 space-y-2.5 text-[12px] ${
                                  isDark ? 'text-zinc-300' : 'text-zinc-700'
                                }`}
                              >
                                <div className="flex items-center justify-between gap-3">
                                  <span>
                                    {tr(
                                      lang,
                                      'Create separate Spaces per profile',
                                      '按源配置创建独立空间'
                                    )}
                                  </span>
                                  <CalmSwitch
                                    checked={createSpacesFromProfiles}
                                    isDark={isDark}
                                    onChange={setCreateSpacesFromProfiles}
                                  />
                                </div>

                                <div
                                  className="arc-collapse-grid"
                                  data-open={createSpacesFromProfiles}
                                >
                                  <div className="arc-collapse-inner">
                                    <div className="flex items-center justify-between gap-3 pt-0.5">
                                      <span>
                                        {tr(
                                          lang,
                                          'Replace empty starter Space',
                                          '替换默认空白初始空间'
                                        )}
                                      </span>
                                      <CalmSwitch
                                        checked={replaceStarterSpaces}
                                        isDark={isDark}
                                        onChange={setReplaceStarterSpaces}
                                      />
                                    </div>
                                  </div>
                                </div>
                              </div>
                            </div>
                          </div>
                        </div>
                      </>
                    ) : (
                      /* Calm Empty State when Browser Data Root Not Found */
                      <div className="py-8 px-6 flex flex-col items-center text-center">
                        <div
                          className={`w-10 h-10 rounded-2xl border flex items-center justify-center mb-3 ${
                            isDark
                              ? 'bg-white/[0.03] border-white/[0.08] text-zinc-400'
                              : 'bg-black/[0.025] border-black/[0.06] text-zinc-500'
                          }`}
                        >
                          <FolderOpen size={18} strokeWidth={1.7} />
                        </div>
                        <div className="text-[13px] font-medium">
                          {tr(
                            lang,
                            `No ${browserDisplayLabel} profile detected`,
                            `未在默认路径找到 ${browserDisplayLabel} 数据`
                          )}
                        </div>
                        <p
                          className={`mt-1 text-[12px] max-w-[300px] ${
                            isDark ? 'text-zinc-500' : 'text-zinc-400'
                          }`}
                        >
                          {tr(
                            lang,
                            'Select a custom profile directory or an exported Bookmarks HTML file.',
                            '你可以手动指定浏览器数据目录，或导入导出的书签 HTML 文件。'
                          )}
                        </p>
                        <button
                          type="button"
                          onClick={() => void handlePickCustomPath()}
                          className={`arc-pressable mt-4 h-8.5 px-4 rounded-full border text-[12px] font-medium inline-flex items-center gap-1.5 cursor-pointer ${
                            isDark
                              ? 'bg-white/[0.07] border-white/[0.12] hover:bg-white/[0.12] text-zinc-100'
                              : 'bg-zinc-900/[0.04] border-black/[0.09] hover:bg-zinc-900/[0.08] text-zinc-800'
                          }`}
                        >
                          <FolderOpen size={13} strokeWidth={1.8} />
                          <span>
                            {tr(lang, 'Choose Folder or Bookmarks…', '选择目录或书签文件…')}
                          </span>
                        </button>
                      </div>
                    )}
                  </div>
                </div>
              )}

              {errorMsg && (
                <div
                  className={`px-3.5 py-2.5 rounded-xl border text-[12px] flex items-center gap-2 ${
                    isDark
                      ? 'bg-rose-500/10 border-rose-500/20 text-rose-300'
                      : 'bg-rose-50 border-rose-200/80 text-rose-700'
                  }`}
                >
                  <AlertTriangle size={14} className="shrink-0" />
                  <span>{errorMsg}</span>
                </div>
              )}
            </div>

            {/* Stage 4: Poised Action Footer */}
            <div
              className={`arko-stage-4 px-7 pt-3 pb-6 border-t space-y-3 shrink-0 ${
                isDark ? 'border-white/[0.06]' : 'border-black/[0.05]'
              }`}
            >
              <div
                className={`flex items-center justify-center gap-1.5 text-[11px] ${
                  isDark ? 'text-zinc-500' : 'text-zinc-400'
                }`}
              >
                <Lock size={10.5} strokeWidth={2} className="shrink-0 opacity-75" />
                <span className="truncate">
                  {effectiveScopes.sessions && selectedSource?.detected
                    ? tr(
                        lang,
                        'Local read-only copy · macOS Keychain may prompt once to unlock logins',
                        '本地只读迁移，不影响原浏览器 · 同步登录态可能需授权一次钥匙串'
                      )
                    : tr(
                        lang,
                        '100% local read-only copy · Your original browser stays untouched',
                        '100% 本地只读迁移 · 原浏览器数据毫发无损'
                      )}
                </span>
              </div>

              <div className="flex items-center justify-between gap-3">
                <button
                  type="button"
                  onClick={() => void handleSkipOrDismiss()}
                  className={`arc-pressable h-9.5 px-4 rounded-full text-[12.5px] font-medium cursor-pointer ${
                    isDark
                      ? 'text-zinc-400 hover:text-zinc-100 hover:bg-white/[0.06]'
                      : 'text-zinc-500 hover:text-zinc-900 hover:bg-black/[0.04]'
                  }`}
                >
                  {isOnboarding
                    ? tr(lang, 'Start Fresh', '直接开始使用')
                    : tr(lang, 'Cancel', '取消')}
                </button>

                <button
                  type="button"
                  disabled={
                    !selectedSource?.detected ||
                    !anyScopeEnabled ||
                    (selectedSource.profiles.length > 0 && selectedProfilesOrdered.length === 0)
                  }
                  onClick={handleExecuteImport}
                  className={`group arc-pressable h-9.5 px-5 rounded-full text-[12.5px] font-semibold inline-flex items-center gap-1.5 cursor-pointer disabled:opacity-30 disabled:pointer-events-none ${
                    isDark
                      ? 'bg-zinc-100 text-zinc-950 hover:bg-white shadow-[0_2px_12px_rgba(255,255,255,0.12)]'
                      : 'bg-zinc-900 text-white hover:bg-zinc-800 shadow-[0_4px_14px_rgba(0,0,0,0.16)]'
                  }`}
                >
                  <span>
                    {selectedSource?.detected
                      ? tr(
                          lang,
                          `Import from ${browserDisplayLabel}`,
                          `从 ${browserDisplayLabel} 导入`
                        )
                      : tr(lang, 'Continue', '继续')}
                  </span>
                  <ArrowRight
                    size={13.5}
                    strokeWidth={2.2}
                    className="transition-transform duration-200 group-hover:translate-x-0.5"
                  />
                </button>
              </div>
            </div>
          </>
        )}

        {/* ==================== PHASE 2: SCULPTURAL OPTICAL TRANSFER ==================== */}
        {phase === 'animating' && (
          <div className="relative px-8 py-14 flex flex-col items-center justify-center overflow-hidden">
            {/* Calm Monochrome Radial Aura */}
            <div
              aria-hidden
              className="arko-ambient-breathe pointer-events-none absolute -top-12 w-80 h-56 rounded-full blur-3xl"
              style={{
                background: isDark
                  ? 'radial-gradient(circle, rgba(255,255,255,0.08), transparent 70%)'
                  : 'radial-gradient(circle, rgba(24,24,27,0.06), transparent 70%)'
              }}
            />

            {/* Optical Bridge */}
            <div className="arko-stage-1 relative z-10 w-full max-w-[360px] flex items-center justify-between gap-4">
              {/* Source Browser Pedestal */}
              <div
                className={`w-16 h-16 rounded-[20px] border flex items-center justify-center shrink-0 ${
                  isDark
                    ? 'bg-white/[0.04] border-white/[0.10] shadow-[inset_0_1px_0_rgba(255,255,255,0.08)]'
                    : 'bg-white border-black/[0.07] shadow-[0_6px_20px_-6px_rgba(0,0,0,0.08)]'
                }`}
              >
                <BrowserBrandLogo id={selectedBrowserId} size={35} />
              </div>

              {/* Flowing Luminous Track */}
              <div className="flex-1 h-12 relative flex items-center justify-center">
                <svg
                  viewBox="0 0 180 32"
                  className="w-full h-8 overflow-visible"
                  fill="none"
                  aria-hidden
                >
                  <defs>
                    <linearGradient
                      id="arko-optical-grad"
                      x1="0"
                      y1="16"
                      x2="180"
                      y2="16"
                      gradientUnits="userSpaceOnUse"
                    >
                      <stop
                        offset="0%"
                        stopColor={isDark ? '#FFFFFF' : '#18181B'}
                        stopOpacity="0"
                      />
                      <stop
                        offset="55%"
                        stopColor={isDark ? '#FFFFFF' : '#18181B'}
                        stopOpacity="0.85"
                      />
                      <stop
                        offset="100%"
                        stopColor={isDark ? '#FFFFFF' : '#18181B'}
                        stopOpacity="0"
                      />
                    </linearGradient>
                  </defs>
                  <line
                    x1="4"
                    y1="16"
                    x2="176"
                    y2="16"
                    stroke={isDark ? 'rgba(255,255,255,0.09)' : 'rgba(24,24,27,0.09)'}
                    strokeWidth="1.5"
                    strokeLinecap="round"
                  />
                  <line
                    x1="4"
                    y1="16"
                    x2="176"
                    y2="16"
                    stroke="url(#arko-optical-grad)"
                    strokeWidth="2"
                    strokeLinecap="round"
                    className="arko-optical-comet"
                  />
                  <line
                    x1="4"
                    y1="16"
                    x2="176"
                    y2="16"
                    stroke="url(#arko-optical-grad)"
                    strokeWidth="1.5"
                    strokeLinecap="round"
                    className="arko-optical-comet-delayed"
                  />
                </svg>
              </div>

              {/* Arko Destination Pedestal with Concentric Halo */}
              <div className="relative w-16 h-16 flex items-center justify-center shrink-0">
                <span
                  className={`arko-halo-ripple absolute inset-0 rounded-[20px] border ${
                    isDark ? 'border-white/20' : 'border-zinc-900/15'
                  }`}
                />
                <div
                  className={`relative z-10 w-16 h-16 rounded-[20px] border flex items-center justify-center ${
                    isDark
                      ? 'bg-white/[0.05] border-white/[0.12] shadow-[inset_0_1px_0_rgba(255,255,255,0.1)]'
                      : 'bg-white border-black/[0.08] shadow-[0_6px_20px_-6px_rgba(0,0,0,0.08)]'
                  }`}
                >
                  <AppIcon size={38} isDark={isDark} monochrome />
                </div>
              </div>
            </div>

            {/* Editorial Tabular Percentage & Hairline Progress */}
            <div className="arko-stage-2 relative z-10 w-full max-w-[360px] mt-8 flex flex-col items-center text-center">
              <div className="text-[32px] font-light tracking-[-0.03em] tabular-nums leading-none">
                {Math.round(displayPercent)}
                <span className="text-[18px] opacity-45 ml-0.5">%</span>
              </div>

              <div
                className={`mt-4 h-[3px] w-full rounded-full overflow-hidden ${
                  isDark ? 'bg-white/[0.08]' : 'bg-black/[0.07]'
                }`}
              >
                <div
                  style={{ width: `${Math.max(3, displayPercent)}%` }}
                  className={`h-full rounded-full transition-[width] duration-100 ease-out ${
                    isDark ? 'bg-zinc-100' : 'bg-zinc-900'
                  }`}
                />
              </div>

              <div
                className={`mt-3 text-[12.5px] truncate max-w-full ${
                  isDark ? 'text-zinc-400' : 'text-zinc-500'
                }`}
              >
                {celebrating
                  ? tr(lang, 'Finalizing workspace…', '正在完成最后整理…')
                  : liveProgressHint
                    ? lang === 'zh-CN'
                      ? liveProgressHint.zh
                      : liveProgressHint.en
                    : tr(
                        lang,
                        `Transferring from ${browserDisplayLabel}…`,
                        `正在从 ${browserDisplayLabel} 迁移数据…`
                      )}
              </div>
            </div>
          </div>
        )}

        {/* ==================== PHASE 3: SERENE COMPLETION ==================== */}
        {phase === 'completed' && completedResult && (
          <div className="px-7 pt-8 pb-6 space-y-6 overflow-y-auto">
            <div className="flex flex-col items-center text-center">
              {/* Stroke-Drawn Check Emblem */}
              <div
                className={`arko-celebrate-pop w-13 h-13 rounded-[18px] border flex items-center justify-center mb-3.5 ${
                  isDark
                    ? 'bg-white/[0.06] border-white/[0.12] text-zinc-100'
                    : 'bg-zinc-900 text-white border-zinc-900 shadow-[0_8px_20px_-6px_rgba(0,0,0,0.22)]'
                }`}
              >
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" aria-hidden>
                  <path
                    d="M5 12.5L9.5 17L19 7.5"
                    stroke="currentColor"
                    strokeWidth="2.4"
                    strokeLinecap="round"
                    strokeLinejoin="round"
                    className="arko-check-stroke"
                  />
                </svg>
              </div>

              <h2 className="arko-stage-1 text-[19px] font-semibold tracking-[-0.02em]">
                {isOnboarding
                  ? tr(lang, 'You’re all set', '一切准备就绪')
                  : tr(lang, 'Import Complete', '导入完成')}
              </h2>
              <p
                className={`arko-stage-1 mt-1 text-[13px] ${
                  isDark ? 'text-zinc-400' : 'text-zinc-500'
                }`}
              >
                {tr(
                  lang,
                  `Transferred from ${browserDisplayLabel} · Your workspace is ready.`,
                  `已从 ${browserDisplayLabel} 迁移完成，工作区已就绪。`
                )}
              </p>

              {/* Calm Monochrome Summary Metric Chips */}
              {completedSummaryTags.length > 0 && (
                <div className="arko-stage-2 flex flex-wrap items-center justify-center gap-1.5 mt-4">
                  {completedSummaryTags.map((tag, i) => (
                    <span
                      key={i}
                      className={`px-2.5 py-1 rounded-full text-[11.5px] font-medium tabular-nums border ${
                        isDark
                          ? 'bg-white/[0.04] border-white/[0.08] text-zinc-200'
                          : 'bg-black/[0.03] border-black/[0.06] text-zinc-700'
                      }`}
                    >
                      {tag}
                    </span>
                  ))}
                </div>
              )}

              {/* Imported Spaces Strip */}
              {completedResult.importedSpaces && completedResult.importedSpaces.length > 0 && (
                <div className="arko-stage-2 flex items-center justify-center gap-1.5 flex-wrap mt-2.5">
                  {completedResult.importedSpaces.map((sp) => (
                    <span
                      key={sp.id}
                      className={`inline-flex items-center gap-1.5 h-6.5 px-2.5 rounded-full border text-[11.5px] ${
                        isDark
                          ? 'bg-white/[0.02] border-white/[0.08] text-zinc-300'
                          : 'bg-white border-black/[0.07] text-zinc-700 shadow-2xs'
                      }`}
                    >
                      <span
                        style={{ backgroundColor: sp.accentColor }}
                        className="w-2 h-2 rounded-full shrink-0"
                      />
                      <span className="max-w-[120px] truncate">{sp.name}</span>
                    </span>
                  ))}
                </div>
              )}
            </div>

            {completedResult.warnings && completedResult.warnings.length > 0 && (
              <div
                className={`px-3.5 py-2.5 rounded-xl border flex items-start gap-2 text-[12px] ${
                  isDark
                    ? 'bg-amber-500/10 border-amber-500/20 text-amber-200'
                    : 'bg-amber-50/80 border-amber-200/80 text-amber-900'
                }`}
              >
                <AlertTriangle size={14} className="text-amber-500 shrink-0 mt-0.5" />
                <div className="space-y-0.5">
                  {completedResult.warnings.map((w, i) => (
                    <div key={i}>{w}</div>
                  ))}
                </div>
              </div>
            )}

            {/* Calm Default Browser Setting Card */}
            <div
              className={`arko-stage-3 px-4 py-3 rounded-2xl border flex items-center justify-between gap-3 ${
                isDark
                  ? 'bg-white/[0.025] border-white/[0.07]'
                  : 'bg-black/[0.02] border-black/[0.06]'
              }`}
            >
              <div className="flex items-center gap-2.5 min-w-0">
                <Globe
                  size={15}
                  strokeWidth={1.8}
                  className={isDark ? 'text-zinc-400 shrink-0' : 'text-zinc-500 shrink-0'}
                />
                <span className="text-[12.5px] font-medium truncate">
                  {defaultBrowserStatus?.isDefault
                    ? tr(lang, 'Arko is your default browser', 'Arko 已设为默认浏览器')
                    : tr(lang, 'Set Arko as your default browser', '将 Arko 设为默认浏览器')}
                </span>
              </div>

              {defaultBrowserStatus?.isDefault ? (
                <span
                  className={`inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-medium shrink-0 ${
                    isDark
                      ? 'bg-white/[0.08] text-zinc-200'
                      : 'bg-zinc-900/[0.07] text-zinc-800'
                  }`}
                >
                  <Check size={11} strokeWidth={2.5} />
                  <span>{tr(lang, 'Default', '已默认')}</span>
                </span>
              ) : (
                <button
                  type="button"
                  disabled={settingDefaultBrowser}
                  onClick={() => void handleMakeDefaultBrowser()}
                  className={`arc-pressable h-7.5 px-3 rounded-full border text-[11.5px] font-medium shrink-0 cursor-pointer disabled:opacity-45 ${
                    isDark
                      ? 'bg-white/[0.07] border-white/[0.12] hover:bg-white/[0.13] text-zinc-100'
                      : 'bg-white border-black/[0.09] hover:bg-zinc-50 text-zinc-800 shadow-2xs'
                  }`}
                >
                  {tr(lang, 'Make Default', '设为默认')}
                </button>
              )}
            </div>

            {/* Completion Actions */}
            <div className="arko-stage-4 flex items-center justify-between pt-1">
              <button
                type="button"
                onClick={() => {
                  setCompletedResult(null)
                  setPhase('configure')
                }}
                className={`arc-pressable h-9 px-3.5 rounded-full text-[12px] font-medium cursor-pointer ${
                  isDark
                    ? 'text-zinc-400 hover:text-zinc-100 hover:bg-white/[0.06]'
                    : 'text-zinc-500 hover:text-zinc-900 hover:bg-black/[0.04]'
                }`}
              >
                {tr(lang, 'Import another…', '继续导入其他')}
              </button>

              <button
                type="button"
                onClick={handleFinishCompleted}
                className={`group arc-pressable h-9.5 px-5.5 rounded-full text-[12.5px] font-semibold inline-flex items-center gap-1.5 cursor-pointer ${
                  isDark
                    ? 'bg-zinc-100 text-zinc-950 hover:bg-white shadow-[0_2px_12px_rgba(255,255,255,0.12)]'
                    : 'bg-zinc-900 text-white hover:bg-zinc-800 shadow-[0_4px_14px_rgba(0,0,0,0.16)]'
                }`}
              >
                <span>{tr(lang, 'Start Browsing', '开始浏览')}</span>
                <ArrowRight
                  size={13.5}
                  strokeWidth={2.2}
                  className="transition-transform duration-200 group-hover:translate-x-0.5"
                />
              </button>
            </div>
          </div>
        )}
      </div>
    </div>
  )
}
