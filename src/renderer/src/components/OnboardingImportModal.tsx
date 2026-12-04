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

  // Only show detected browsers (or top 3 defaults if none detected yet) unless expanded
  const visibleBrowserIds = useMemo(() => {
    if (showAllBrowsers) return IMPORT_BROWSER_IDS
    const base = detectedIds.length > 0 ? detectedIds : (['arc', 'chrome', 'safari'] as ImportBrowserId[])
    if (base.includes(selectedBrowserId)) return base
    return [...base, selectedBrowserId]
  }, [showAllBrowsers, detectedIds, selectedBrowserId])

  const hiddenBrowserCount = IMPORT_BROWSER_IDS.length - visibleBrowserIds.length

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
          '所选路径未识别到浏览器配置或书签文件。'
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
        tr(lang, 'You can import data anytime in Settings.', '随时可在设置中导入浏览器数据')
      )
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

  const previewAccentColors = useMemo(() => {
    const cols = selectedProfilesOrdered
      .map((p) => p.accentColor)
      .filter((c): c is string => Boolean(c))
    return cols.length > 0 ? cols : ['#6366F1', '#EC4899', '#0EA5E9']
  }, [selectedProfilesOrdered])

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
      icon: React.ReactNode
      hidden?: boolean
    }> = [
      {
        key: 'spacesAndPinned',
        label: tr(lang, 'Spaces & Pinned', '空间与常驻'),
        count: selectedPinnedCount || undefined,
        icon: <Layers size={14} className="text-indigo-500" />
      },
      {
        key: 'openTabs',
        label: tr(lang, 'Open Tabs', '打开的标签'),
        count: selectedOpenTabsCount || selectedSource?.openTabsEstimate || undefined,
        icon: <PanelLeft size={14} className="text-sky-500" />
      },
      {
        key: 'sessions',
        label: tr(lang, 'Logins & Cookies', '登录状态'),
        icon: <KeyRound size={14} className="text-rose-500" />,
        hidden: !supportsAccountData
      },
      {
        key: 'extensions',
        label: tr(lang, 'Extensions', '扩展插件'),
        count: selectedSource?.extensionsEstimate || undefined,
        icon: <Puzzle size={14} className="text-violet-500" />,
        hidden: !supportsAccountData
      },
      {
        key: 'bookmarks',
        label: tr(lang, 'Bookmarks', '书签收藏'),
        count: selectedSource?.bookmarksEstimate || undefined,
        icon: <Bookmark size={14} className="text-amber-500" />
      },
      {
        key: 'history',
        label: tr(lang, 'History', '浏览历史'),
        icon: <Clock size={14} className="text-emerald-500" />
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

  const completedSummaryTags = useMemo(() => {
    if (!completedResult) return []
    const tags: string[] = []
    const spCount = completedResult.importedSpaces?.length || completedResult.spacesCreated
    if (spCount > 0) tags.push(tr(lang, `${spCount} Spaces`, `${spCount} 个空间`))
    const pinCount = completedResult.favoritesImported + completedResult.pinnedTabsImported
    if (pinCount > 0) tags.push(tr(lang, `${pinCount} Pinned`, `${pinCount} 个常驻`))
    if ((completedResult.openTabsImported ?? 0) > 0) {
      tags.push(tr(lang, `${completedResult.openTabsImported} Tabs`, `${completedResult.openTabsImported} 个标签`))
    }
    if ((completedResult.extensionsImported ?? 0) > 0) {
      tags.push(tr(lang, `${completedResult.extensionsImported} Extensions`, `${completedResult.extensionsImported} 个扩展`))
    }
    if (completedResult.bookmarksImported > 0) {
      tags.push(tr(lang, `${completedResult.bookmarksImported} Bookmarks`, `${completedResult.bookmarksImported} 条书签`))
    }
    if ((completedResult.cookiesImported ?? 0) > 0) {
      tags.push(tr(lang, 'Logins synced', '已同步登录态'))
    }
    return tags
  }, [completedResult, lang])

  return (
    <div
      onClick={() => {
        if (!isOnboarding && phase !== 'animating') onClose()
      }}
      className={`fixed inset-0 z-50 flex items-center justify-center bg-black/40 backdrop-blur-md p-4 select-none ${
        isClosing ? 'arc-backdrop-exit' : 'arc-backdrop-enter'
      }`}
    >
      <div
        onClick={(e) => e.stopPropagation()}
        className={`relative w-full max-w-[520px] max-h-[88vh] rounded-[24px] border shadow-2xl flex flex-col overflow-hidden transition-all ${
          isClosing ? 'arc-modal-exit' : 'arc-modal-enter'
        } ${
          isDark
            ? 'bg-[#1A1A20] border-white/[0.10] text-zinc-100'
            : 'bg-[#FCFCFD] border-black/[0.08] text-zinc-900'
        }`}
      >
        {/* Minimal Top Bar */}
        <div className="px-6 pt-5 pb-3 flex items-center justify-between gap-3 shrink-0">
          <div className="flex items-center gap-3 min-w-0">
            <AppIcon size={34} className="shrink-0" />
            <div className="min-w-0">
              <h1 className="text-[15.5px] font-semibold tracking-tight truncate">
                {phase === 'completed'
                  ? tr(lang, 'Import Complete', '导入完成')
                  : phase === 'animating'
                    ? tr(lang, `Importing from ${browserDisplayLabel}…`, `正在从 ${browserDisplayLabel} 导入…`)
                    : tr(lang, 'Import Browser Data', '导入浏览器数据')}
              </h1>
              {phase === 'configure' && (
                <p className="text-[11.5px] opacity-50 truncate">
                  {tr(lang, 'Read-only local copy · Original browser untouched', '本地只读迁移，不影响原浏览器')}
                </p>
              )}
            </div>
          </div>

          <div className="flex items-center gap-1.5 shrink-0">
            <button
              type="button"
              disabled={phase === 'animating'}
              onClick={() =>
                void onUpdateSettings({ language: lang === 'zh-CN' ? 'en' : 'zh-CN' })
              }
              title={tr(lang, 'Switch Language', '切换语言')}
              className={`h-7 px-2.5 rounded-full text-[11px] font-medium inline-flex items-center gap-1 border transition ${
                isDark
                  ? 'bg-white/[0.04] border-white/10 hover:bg-white/10 text-zinc-300 disabled:opacity-40'
                  : 'bg-white border-black/8 hover:bg-zinc-100 text-zinc-600 disabled:opacity-40'
              }`}
            >
              <Globe size={11} className="opacity-65" />
              <span>{lang === 'zh-CN' ? 'EN' : '中文'}</span>
            </button>

            {!isOnboarding && phase !== 'animating' && (
              <button
                type="button"
                onClick={onClose}
                className="p-1.5 rounded-full opacity-50 hover:opacity-100 hover:bg-black/5 dark:hover:bg-white/10 transition"
              >
                <X size={15} />
              </button>
            )}
          </div>
        </div>

        {/* ==================== PHASE 2: CLEAN STREAMING PROGRESS ==================== */}
        {phase === 'animating' && (
          <div className="relative px-8 py-12 flex flex-col items-center justify-center overflow-hidden">
            <div className="pointer-events-none absolute inset-0 overflow-hidden">
              <div
                style={{ backgroundColor: previewAccentColors[0] || '#6366F1' }}
                className="arko-aurora-blob absolute -top-20 left-10 w-56 h-56 rounded-full blur-[90px] opacity-20"
              />
              <div
                style={{
                  backgroundColor: previewAccentColors[1] || '#EC4899',
                  animationDelay: '-2.4s'
                }}
                className="arko-aurora-blob absolute -bottom-20 right-10 w-60 h-60 rounded-full blur-[95px] opacity-20"
              />
            </div>

            <div className="relative z-10 w-full max-w-[380px] flex items-center justify-between gap-3">
              <div
                className={`w-14 h-14 rounded-2xl border flex items-center justify-center shadow-sm shrink-0 ${
                  isDark ? 'bg-white/[0.05] border-white/12' : 'bg-white border-black/8'
                }`}
              >
                <BrowserBrandLogo id={selectedBrowserId} size={34} />
              </div>

              <div className="flex-1 h-14 relative flex items-center justify-center">
                <svg viewBox="0 0 200 48" className="w-full h-full overflow-visible" fill="none" aria-hidden>
                  <defs>
                    <linearGradient id="arko-beam-grad" x1="0" y1="24" x2="200" y2="24" gradientUnits="userSpaceOnUse">
                      <stop offset="0%" stopColor="#818CF8" stopOpacity="0.85" />
                      <stop offset="100%" stopColor="#34D399" stopOpacity="0.95" />
                    </linearGradient>
                  </defs>
                  <path
                    d="M 4 24 L 196 24"
                    stroke={isDark ? 'rgba(255,255,255,0.09)' : 'rgba(0,0,0,0.08)'}
                    strokeWidth="2"
                    strokeDasharray="4 5"
                  />
                  <path
                    d="M 4 24 L 196 24"
                    stroke="url(#arko-beam-grad)"
                    strokeWidth="2.5"
                    strokeLinecap="round"
                    className="arko-stream-beam"
                  />
                </svg>

                <div
                  className={`absolute px-2.5 py-0.5 rounded-full border backdrop-blur-xl text-xs font-mono font-semibold tabular-nums ${
                    celebrating
                      ? 'bg-emerald-500 text-white border-emerald-400'
                      : isDark
                        ? 'bg-[#22222C]/90 border-white/12 text-zinc-100'
                        : 'bg-white/95 border-black/10 text-zinc-800 shadow-2xs'
                  }`}
                >
                  {Math.round(displayPercent)}%
                </div>
              </div>

              <div className="relative w-14 h-14 flex items-center justify-center shrink-0">
                <span
                  className={`arko-pulse-ring absolute inset-0 rounded-2xl border ${
                    celebrating ? 'border-emerald-400' : 'border-indigo-500/40'
                  }`}
                />
                <AppIcon size={42} className="relative z-10" />
              </div>
            </div>

            <div className="relative z-10 w-full max-w-[380px] mt-7 space-y-2">
              <div
                className={`h-1.5 w-full rounded-full overflow-hidden ${
                  isDark ? 'bg-white/[0.07]' : 'bg-black/[0.06]'
                }`}
              >
                <div
                  style={{ width: `${Math.max(4, displayPercent)}%` }}
                  className={`h-full rounded-full transition-[width] duration-100 ease-out ${
                    celebrating ? 'bg-emerald-500' : 'bg-indigo-500'
                  }`}
                />
              </div>

              <div className="text-center text-xs opacity-55 truncate">
                {celebrating
                  ? tr(lang, 'Done', '已完成')
                  : liveProgressHint
                    ? lang === 'zh-CN'
                      ? liveProgressHint.zh
                      : liveProgressHint.en
                    : tr(lang, 'Syncing browser workspace…', '正在同步空间与数据…')}
              </div>
            </div>
          </div>
        )}

        {/* ==================== PHASE 3: MINIMAL COMPLETION ==================== */}
        {phase === 'completed' && completedResult && (
          <div className="px-6 pt-4 pb-6 space-y-5 overflow-y-auto text-xs">
            <div className="py-4 flex flex-col items-center text-center space-y-3">
              <div className="arko-celebrate-pop w-12 h-12 rounded-2xl bg-emerald-500/15 text-emerald-500 flex items-center justify-center">
                <Check size={24} strokeWidth={2.6} />
              </div>
              <div className="space-y-1">
                <div className="text-base font-semibold">
                  {tr(lang, `Imported from ${browserDisplayLabel}`, `已从 ${browserDisplayLabel} 导入完成`)}
                </div>
                <p className="text-xs opacity-55">
                  {tr(lang, 'Your spaces, tabs, and logins are ready.', '空间、标签页与登录态已就绪。')}
                </p>
              </div>

              {completedSummaryTags.length > 0 && (
                <div className="flex flex-wrap items-center justify-center gap-1.5 pt-1">
                  {completedSummaryTags.map((tag, i) => (
                    <span
                      key={i}
                      className={`px-2.5 py-1 rounded-full text-[11px] font-medium border ${
                        isDark
                          ? 'bg-white/[0.04] border-white/10 text-zinc-200'
                          : 'bg-zinc-100/80 border-black/6 text-zinc-700'
                      }`}
                    >
                      {tag}
                    </span>
                  ))}
                </div>
              )}

              {completedResult.importedSpaces && completedResult.importedSpaces.length > 0 && (
                <div className="flex items-center justify-center gap-1.5 flex-wrap pt-1">
                  {completedResult.importedSpaces.map((sp) => (
                    <span
                      key={sp.id}
                      className={`inline-flex items-center gap-1.5 h-6 px-2.5 rounded-full border text-[11px] ${
                        isDark
                          ? 'bg-black/25 border-white/10 text-zinc-200'
                          : 'bg-white border-black/8 text-zinc-700'
                      }`}
                    >
                      <span
                        style={{ backgroundColor: sp.accentColor }}
                        className="w-2 h-2 rounded-full shrink-0"
                      />
                      <span className="max-w-[110px] truncate">{sp.name}</span>
                    </span>
                  ))}
                </div>
              )}
            </div>

            {completedResult.warnings && completedResult.warnings.length > 0 && (
              <div
                className={`px-3.5 py-2.5 rounded-xl border flex items-start gap-2 text-[11.5px] ${
                  isDark
                    ? 'bg-amber-500/10 border-amber-500/25 text-amber-200'
                    : 'bg-amber-50 border-amber-200 text-amber-900'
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

            <div
              className={`px-3.5 py-2.5 rounded-xl border flex items-center justify-between gap-3 ${
                isDark ? 'bg-white/[0.03] border-white/8' : 'bg-zinc-50 border-black/6'
              }`}
            >
              <div className="flex items-center gap-2.5 min-w-0">
                <Globe
                  size={15}
                  className={
                    defaultBrowserStatus?.isDefault ? 'text-emerald-500 shrink-0' : 'text-indigo-500 shrink-0'
                  }
                />
                <span className="truncate font-medium">
                  {defaultBrowserStatus?.isDefault
                    ? tr(lang, 'Arko is your default browser', 'Arko 已设为默认浏览器')
                    : tr(lang, 'Set Arko as your default browser', '将 Arko 设为系统默认浏览器')}
                </span>
              </div>
              {defaultBrowserStatus?.isDefault ? (
                <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-medium bg-emerald-500/14 text-emerald-500 shrink-0">
                  <Check size={11} strokeWidth={2.6} />
                  <span>{tr(lang, 'Default', '已默认')}</span>
                </span>
              ) : (
                <button
                  type="button"
                  disabled={settingDefaultBrowser}
                  onClick={() => void handleMakeDefaultBrowser()}
                  className={`h-7 px-3 rounded-lg border text-[11.5px] font-medium shrink-0 transition cursor-pointer disabled:opacity-50 ${
                    isDark
                      ? 'bg-white/8 border-white/12 hover:bg-white/14 text-zinc-100'
                      : 'bg-white border-black/10 hover:bg-zinc-100 text-zinc-800 shadow-2xs'
                  }`}
                >
                  {tr(lang, 'Set as Default', '设为默认')}
                </button>
              )}
            </div>

            <div className="flex items-center justify-between pt-1">
              <button
                type="button"
                onClick={() => {
                  setCompletedResult(null)
                  setPhase('configure')
                }}
                className="text-xs opacity-55 hover:opacity-100 transition cursor-pointer px-2 py-1"
              >
                {tr(lang, 'Import another…', '继续导入其他')}
              </button>

              <button
                type="button"
                onClick={onClose}
                className="h-9 px-5 rounded-xl bg-indigo-600 hover:bg-indigo-500 text-white text-xs font-semibold inline-flex items-center gap-1.5 transition cursor-pointer shadow-xs"
              >
                <span>{tr(lang, 'Start Browsing', '开始浏览')}</span>
                <ArrowRight size={13.5} />
              </button>
            </div>
          </div>
        )}

        {/* ==================== PHASE 1: COMPACT & CALM CONFIGURE ==================== */}
        {phase === 'configure' && (
          <div className="flex-1 overflow-y-auto px-6 py-3 space-y-4 text-xs">
            {/* Source Browser Strip (Detected only by default) */}
            <div className="space-y-2">
              <div className="flex items-center justify-between">
                <span className="text-[11.5px] font-medium opacity-55">
                  {tr(lang, 'From Browser', '来源浏览器')}
                </span>
                <div className="flex items-center gap-3">
                  {hiddenBrowserCount > 0 && (
                    <button
                      type="button"
                      onClick={() => setShowAllBrowsers(true)}
                      className="text-[11px] opacity-55 hover:opacity-100 inline-flex items-center gap-0.5 transition cursor-pointer"
                    >
                      <span>{tr(lang, `More (${hiddenBrowserCount})`, `更多浏览器 (${hiddenBrowserCount})`)}</span>
                      <ChevronDown size={11} />
                    </button>
                  )}
                  <button
                    type="button"
                    disabled={scanning}
                    onClick={() => void runScan(true)}
                    title={tr(lang, 'Re-scan', '重新扫描')}
                    className="text-[11px] opacity-50 hover:opacity-100 inline-flex items-center gap-1 transition cursor-pointer"
                  >
                    <RefreshCw size={11} className={scanning ? 'animate-spin' : ''} />
                  </button>
                </div>
              </div>

              <div className="grid grid-cols-3 gap-2">
                {visibleBrowserIds.map((bid) => {
                  const src = sources.find((s) => s.id === bid)
                  const isSelected = selectedBrowserId === bid
                  const detected = Boolean(src?.detected)
                  const title = importBrowserTitle(bid, lang, src?.dataRootPath)

                  return (
                    <button
                      key={bid}
                      type="button"
                      onClick={() => {
                        setSelectedBrowserId(bid)
                        setErrorMsg(null)
                      }}
                      className={`px-3 py-2.5 rounded-2xl border flex items-center gap-2.5 text-left transition cursor-pointer ${
                        isSelected
                          ? isDark
                            ? 'bg-indigo-500/[0.14] border-indigo-500 text-white'
                            : 'bg-indigo-50/60 border-indigo-500 text-zinc-900 shadow-2xs'
                          : isDark
                            ? 'bg-white/[0.025] border-white/8 hover:bg-white/[0.05]'
                            : 'bg-white border-black/7 hover:border-black/15'
                      }`}
                    >
                      <BrowserBrandLogo id={bid} size={26} />
                      <div className="min-w-0 flex-1">
                        <div className="font-medium text-[12.5px] truncate flex items-center gap-1.5">
                          <span className="truncate">{title}</span>
                          {detected && (
                            <span className="w-1.5 h-1.5 rounded-full bg-emerald-500 shrink-0" />
                          )}
                        </div>
                        <div className="text-[10.5px] opacity-45 truncate">
                          {scanning
                            ? tr(lang, 'Scanning…', '扫描中…')
                            : detected
                              ? bid === 'arc' && src?.spacesCount
                                ? tr(lang, `${src.spacesCount} Spaces`, `${src.spacesCount} 个空间`)
                                : src && src.profiles.length > 1
                                  ? tr(lang, `${src.profiles.length} Profiles`, `${src.profiles.length} 个配置`)
                                  : tr(lang, 'Ready', '已就绪')
                              : tr(lang, 'Not found', '未检测到')}
                        </div>
                      </div>
                    </button>
                  )
                })}
              </div>
            </div>

            {selectedSource && (
              selectedSource.detected ? (
                <div className="space-y-4">
                  {/* Spaces / Profiles Pills (only shown when > 1 or Arc) */}
                  {selectedSource.profiles.length > 1 && (
                    <div className="space-y-1.5">
                      <div className="flex items-center justify-between">
                        <span className="text-[11.5px] font-medium opacity-55">
                          {selectedBrowserId === 'arc'
                            ? tr(lang, 'Spaces', '选择空间')
                            : tr(lang, 'Profiles', '选择配置')}
                        </span>
                        <button
                          type="button"
                          onClick={() => void handlePickCustomPath()}
                          className="text-[11px] opacity-50 hover:opacity-100 inline-flex items-center gap-1 cursor-pointer"
                        >
                          <FolderOpen size={11} />
                          <span>{tr(lang, 'Custom path', '手动选目录')}</span>
                        </button>
                      </div>

                      <div className="flex flex-wrap gap-1.5">
                        {selectedSource.profiles.map((prof) => {
                          const checked = activeProfileIds.includes(prof.id)
                          return (
                            <button
                              key={prof.id}
                              type="button"
                              onClick={() => toggleProfileSelection(prof.id)}
                              className={`h-7 px-2.5 rounded-full border text-xs inline-flex items-center gap-1.5 transition cursor-pointer ${
                                checked
                                  ? isDark
                                    ? 'bg-indigo-500/20 border-indigo-500/60 text-zinc-100 font-medium'
                                    : 'bg-indigo-50 border-indigo-400 text-indigo-950 font-medium'
                                  : isDark
                                    ? 'bg-white/[0.02] border-white/10 opacity-45 hover:opacity-90'
                                    : 'bg-zinc-50 border-black/8 opacity-55 hover:opacity-100'
                              }`}
                            >
                              {prof.accentColor ? (
                                <span
                                  style={{ backgroundColor: prof.accentColor }}
                                  className="w-2 h-2 rounded-full shrink-0"
                                />
                              ) : (
                                <span className="text-[11px]">{prof.emoji || '🌐'}</span>
                              )}
                              <span className="truncate max-w-[120px]">{prof.name}</span>
                              {checked && <Check size={11} strokeWidth={2.6} className="text-indigo-500" />}
                            </button>
                          )
                        })}
                      </div>
                    </div>
                  )}

                  {/* Clean 2-Column Content Check Grid (No marketing paragraphs!) */}
                  <div className="space-y-1.5">
                    <div className="flex items-center justify-between">
                      <span className="text-[11.5px] font-medium opacity-55">
                        {tr(lang, 'Content', '导入内容')}
                      </span>
                      {selectedSource.profiles.length <= 1 && (
                        <button
                          type="button"
                          onClick={() => void handlePickCustomPath()}
                          className="text-[11px] opacity-50 hover:opacity-100 inline-flex items-center gap-1 cursor-pointer"
                        >
                          <FolderOpen size={11} />
                          <span>{tr(lang, 'Custom path', '手动选目录')}</span>
                        </button>
                      )}
                    </div>

                    <div className="grid grid-cols-2 gap-2">
                      {scopeItems.map((item) => {
                        const checked = Boolean(scopes[item.key])
                        return (
                          <button
                            key={item.key}
                            type="button"
                            onClick={() =>
                              setScopes((s) => ({ ...s, [item.key]: !s[item.key] }))
                            }
                            className={`h-10 px-3 rounded-xl border flex items-center justify-between gap-2 transition cursor-pointer ${
                              checked
                                ? isDark
                                  ? 'bg-white/[0.04] border-indigo-500/45 text-zinc-100'
                                  : 'bg-white border-indigo-400/75 text-zinc-900 shadow-2xs'
                                : isDark
                                  ? 'bg-transparent border-white/8 opacity-45 hover:opacity-75'
                                  : 'bg-zinc-50/70 border-black/6 opacity-50 hover:opacity-80'
                            }`}
                          >
                            <span className="flex items-center gap-2 min-w-0">
                              {item.icon}
                              <span className="font-medium truncate">{item.label}</span>
                              {typeof item.count === 'number' && item.count > 0 && (
                                <span className="text-[10.5px] opacity-45 font-mono">
                                  {item.count}
                                </span>
                              )}
                            </span>

                            <span
                              className={`w-4 h-4 rounded-md flex items-center justify-center shrink-0 transition ${
                                checked
                                  ? 'bg-indigo-600 text-white'
                                  : isDark
                                    ? 'border border-white/20'
                                    : 'border border-black/20'
                              }`}
                            >
                              {checked && <Check size={11} strokeWidth={3} />}
                            </span>
                          </button>
                        )
                      })}
                    </div>
                  </div>

                  {/* Subtle Collapsible Advanced Layout Option */}
                  <div>
                    <button
                      type="button"
                      onClick={() => setShowAdvancedLayout((v) => !v)}
                      className="text-[11px] opacity-45 hover:opacity-85 inline-flex items-center gap-1 transition cursor-pointer"
                    >
                      <span>{tr(lang, 'Import options', '导入选项')}</span>
                      <ChevronDown
                        size={11}
                        className={`transition-transform ${showAdvancedLayout ? 'rotate-180' : ''}`}
                      />
                    </button>

                    {showAdvancedLayout && (
                      <div
                        className={`mt-2 p-3 rounded-xl border space-y-2 text-[11.5px] ${
                          isDark ? 'bg-white/[0.02] border-white/8' : 'bg-zinc-50 border-black/6'
                        }`}
                      >
                        <label className="flex items-center justify-between gap-2 cursor-pointer">
                          <span className="opacity-80">
                            {tr(lang, 'Create separate Spaces per source', '按源浏览器创建独立空间')}
                          </span>
                          <input
                            type="checkbox"
                            checked={createSpacesFromProfiles}
                            onChange={(e) => setCreateSpacesFromProfiles(e.target.checked)}
                            className="w-3.5 h-3.5 accent-indigo-600 cursor-pointer"
                          />
                        </label>
                        {createSpacesFromProfiles && (
                          <label className="flex items-center justify-between gap-2 cursor-pointer">
                            <span className="opacity-80">
                              {tr(lang, 'Replace empty starter Space', '移除空白初始空间')}
                            </span>
                            <input
                              type="checkbox"
                              checked={replaceStarterSpaces}
                              onChange={(e) => setReplaceStarterSpaces(e.target.checked)}
                              className="w-3.5 h-3.5 accent-indigo-600 cursor-pointer"
                            />
                          </label>
                        )}
                      </div>
                    )}
                  </div>
                </div>
              ) : (
                <div
                  className={`py-7 px-4 rounded-2xl border flex flex-col items-center text-center gap-2.5 ${
                    isDark ? 'bg-white/[0.02] border-white/8' : 'bg-white border-black/7'
                  }`}
                >
                  <div className="text-[13px] font-medium">
                    {tr(
                      lang,
                      `${browserDisplayLabel} data not found in default folder`,
                      `未检测到 ${browserDisplayLabel} 默认数据目录`
                    )}
                  </div>
                  <button
                    type="button"
                    onClick={() => void handlePickCustomPath()}
                    className={`mt-0.5 h-8 px-3.5 rounded-xl border font-medium inline-flex items-center gap-1.5 transition cursor-pointer ${
                      isDark
                        ? 'bg-white/8 border-white/12 hover:bg-white/14 text-zinc-100'
                        : 'bg-zinc-100 border-black/8 hover:bg-zinc-200/75 text-zinc-800'
                    }`}
                  >
                    <FolderOpen size={13} className="text-indigo-500" />
                    <span>{tr(lang, 'Choose Folder or Bookmarks HTML…', '选择目录或书签文件…')}</span>
                  </button>
                </div>
              )
            )}

            {errorMsg && (
              <div className="px-3 py-2 rounded-xl bg-rose-500/12 border border-rose-500/25 text-rose-500 text-xs">
                {errorMsg}
              </div>
            )}
          </div>
        )}

        {/* Clean Footer */}
        {phase === 'configure' && (
          <div
            className={`px-6 py-3.5 border-t flex items-center justify-between gap-3 shrink-0 ${
              isDark ? 'border-white/[0.07] bg-[#16161C]' : 'border-black/[0.06] bg-zinc-50/80'
            }`}
          >
            <span className="text-[11px] opacity-45 truncate">
              {effectiveScopes.sessions && selectedSource?.detected
                ? tr(lang, 'Keychain may ask once to unlock logins', '迁移登录态时可能需允许一次钥匙串访问')
                : ''}
            </span>

            <div className="flex items-center gap-2 shrink-0">
              <button
                type="button"
                onClick={() => void handleSkipOrDismiss()}
                className={`h-8.5 px-3.5 rounded-xl text-xs font-medium transition cursor-pointer ${
                  isDark
                    ? 'text-zinc-400 hover:text-zinc-100 hover:bg-white/8'
                    : 'text-zinc-500 hover:text-zinc-900 hover:bg-black/5'
                }`}
              >
                {isOnboarding ? tr(lang, 'Skip', '跳过') : tr(lang, 'Cancel', '取消')}
              </button>

              <button
                type="button"
                disabled={
                  !selectedSource?.detected ||
                  !anyScopeEnabled ||
                  (selectedSource.profiles.length > 0 && selectedProfilesOrdered.length === 0)
                }
                onClick={handleExecuteImport}
                className="h-8.5 px-4.5 rounded-xl bg-indigo-600 hover:bg-indigo-500 disabled:opacity-40 disabled:pointer-events-none text-white text-xs font-semibold shadow-xs inline-flex items-center gap-1.5 transition cursor-pointer"
              >
                <span>{tr(lang, 'Import', '一键导入')}</span>
                <ArrowRight size={13} />
              </button>
            </div>
          </div>
        )}
      </div>
    </div>
  )
}
