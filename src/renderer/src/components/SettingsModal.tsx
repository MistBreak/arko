import React, { useCallback, useEffect, useRef, useState } from 'react'
import {
  ArrowDownCircle,
  Brain,
  Check,
  Coins,
  Copy,
  Download,
  Edit3,
  ExternalLink,
  Eye,
  EyeOff,
  Globe,
  Loader2,
  Play,
  Plug,
  Plus,
  Puzzle,
  RefreshCw,
  Sliders,
  Terminal,
  Trash2,
  Upload,
  UserCheck,
  UserRound,
  Wand2,
  X,
  Zap
} from 'lucide-react'
import {
  getBuiltinSlashSkills,
  getPresetSkillStarters,
  GITHUB_RELEASES_URL,
  GITHUB_REPO_URL,
  normalizeSkillCommand
} from '@shared/constants'
import { getMemoryCategoryLabel, tr } from '@shared/i18n'
import type {
  AIProviderConfig,
  AppLanguage,
  AppSettings,
  AppUpdateState,
  ArkoAccountState,
  ConnectedToolId,
  ConnectedToolItem,
  ConnectionTestResult,
  DefaultBrowserStatus,
  ExternalControlState,
  InstalledExtensionItem,
  LocalCliStatus,
  MemoryItem,
  ProviderProtocol,
  SkillContextScope,
  SlashSkill,
  TokenQuotaResult
} from '@shared/types'
import { AppIcon } from './AppIcon'
import { ChatMarkdown } from './ChatMarkdown'
import { ConnectToolsListPanel } from './ConnectToolsModal'
import { AccountSettingsPanel } from './AccountSettingsPanel'
import { ExtensionsManagerPanel } from './ExtensionsPopover'

export type SettingsTabId =
  | 'account'
  | 'ai'
  | 'tools'
  | 'extensions'
  | 'memory'
  | 'skills'
  | 'general'
  | 'updates'

interface Props {
  isDark: boolean
  initialTab?: SettingsTabId
  settings: AppSettings
  memories: MemoryItem[]
  connectedTools?: ConnectedToolItem[]
  extensions?: InstalledExtensionItem[]
  activeTabUrl?: string
  activeTabTitle?: string
  accountState?: ArkoAccountState
  updateState?: AppUpdateState
  onUpdateSettings: (partial: Partial<AppSettings>) => Promise<AppSettings>
  onConnectTool?: (toolId: ConnectedToolId) => Promise<void>
  onDisconnectTool?: (toolId: ConnectedToolId) => Promise<void>
  onToggleAutoConnectTools?: (enabled: boolean) => Promise<void>
  onRefreshConnectedTools?: () => Promise<void>
  onOpenExtensionPopup?: (extId: string) => Promise<void>
  onOpenExtensionOptions?: (extId: string) => Promise<void>
  onToggleExtension?: (extId: string, enabled: boolean) => Promise<void>
  onRemoveExtension?: (extId: string) => Promise<void>
  onInstallUnpackedExtension?: () => Promise<void>
  onInstallWebStoreExtension?: (urlOrId: string) => Promise<boolean>
  onAddMemory: (content: string, category: MemoryItem['category']) => Promise<void>
  onToggleMemory: (id: string, enabled: boolean) => Promise<void>
  onDeleteMemory: (id: string) => Promise<void>
  onNavigateInBrowser: (url: string) => void
  onTrySkill?: (command: string) => void
  onOpenBrowserImport?: () => void
  onResetOnboarding?: () => Promise<void>
  onCheckUpdates?: () => Promise<void>
  onDownloadUpdate?: () => Promise<void>
  onInstallUpdate?: () => Promise<void>
  isClosing?: boolean
  onClose: () => void
}

const SKILL_EMOJI_OPTIONS = ['✨', '📝', '💡', '📊', '🛠️', '🎯', '🔍', '🚀']

function formatBytes(bytes?: number): string {
  if (!bytes || bytes <= 0) return '0 MB'
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
}

const ToggleSwitch: React.FC<{
  checked: boolean
  disabled?: boolean
  onChange: (next: boolean) => void
  isDark: boolean
}> = ({ checked, disabled, onChange, isDark }) => (
  <button
    type="button"
    role="switch"
    aria-checked={checked}
    disabled={disabled}
    onClick={() => onChange(!checked)}
    className={`relative inline-flex h-[20px] w-[34px] shrink-0 items-center rounded-full transition-colors cursor-pointer disabled:opacity-40 ${
      checked
        ? 'bg-indigo-600'
        : isDark
          ? 'bg-white/[0.14]'
          : 'bg-black/[0.14]'
    }`}
  >
    <span
      className={`inline-block h-[16px] w-[16px] rounded-full bg-white shadow-xs transition-transform ${
        checked ? 'translate-x-[16px]' : 'translate-x-[2px]'
      }`}
    />
  </button>
)

export const SettingsModal: React.FC<Props> = ({
  isDark,
  initialTab = 'general',
  settings,
  memories,
  connectedTools = [],
  extensions = [],
  activeTabUrl,
  activeTabTitle,
  accountState,
  updateState,
  onUpdateSettings,
  onConnectTool,
  onDisconnectTool,
  onToggleAutoConnectTools,
  onRefreshConnectedTools,
  onOpenExtensionPopup,
  onOpenExtensionOptions,
  onToggleExtension,
  onRemoveExtension,
  onInstallUnpackedExtension,
  onInstallWebStoreExtension,
  onAddMemory,
  onToggleMemory,
  onDeleteMemory,
  onNavigateInBrowser,
  onTrySkill,
  onOpenBrowserImport,
  onResetOnboarding,
  onCheckUpdates,
  onDownloadUpdate,
  onInstallUpdate,
  isClosing = false,
  onClose
}) => {
  const lang: AppLanguage = settings.language === 'zh-CN' ? 'zh-CN' : 'en'
  const [tab, setTab] = useState<SettingsTabId>(initialTab)

  useEffect(() => {
    setTab(initialTab)
  }, [initialTab])

  const [selectedProviderId, setSelectedProviderId] = useState(settings.activeProviderId)
  const [showKey, setShowKey] = useState(false)
  const [editingKeyDraft, setEditingKeyDraft] = useState<string | null>(null)
  const hadSavedKeyOnFocusRef = useRef(false)
  const [showCustomModelRow, setShowCustomModelRow] = useState(false)
  const [customModelInput, setCustomModelInput] = useState('')

  useEffect(() => {
    setEditingKeyDraft(null)
    hadSavedKeyOnFocusRef.current = false
  }, [selectedProviderId])

  const [testing, setTesting] = useState(false)
  const [testResult, setTestResult] = useState<ConnectionTestResult | null>(null)

  const [fetchingModels, setFetchingModels] = useState(false)
  const [fetchMsg, setFetchMsg] = useState<string | null>(null)

  const [queryingQuota, setQueryingQuota] = useState(false)
  const [quotaResult, setQuotaResult] = useState<TokenQuotaResult | null>(null)

  // Local subscription CLI status (Claude / Codex / Grok / Gemini / Cursor)
  const [localCliStatuses, setLocalCliStatuses] = useState<LocalCliStatus[]>([])
  const [localCliLoading, setLocalCliLoading] = useState(false)

  const refreshLocalCliStatuses = useCallback(async () => {
    setLocalCliLoading(true)
    try {
      setLocalCliStatuses(await window.arko.getLocalCliStatuses())
    } catch {
      setLocalCliStatuses([])
    } finally {
      setLocalCliLoading(false)
    }
  }, [])

  useEffect(() => {
    void refreshLocalCliStatuses()
  }, [refreshLocalCliStatuses])

  // Memory state
  const [newMemContent, setNewMemContent] = useState('')
  const [newMemCategory, setNewMemCategory] = useState<MemoryItem['category']>('preference')

  // Skill creator state (collapsed by default for cleanliness)
  const [skillFormOpen, setSkillFormOpen] = useState(false)
  const [editingSkillId, setEditingSkillId] = useState<string | null>(null)
  const [skillIcon, setSkillIcon] = useState('✨')
  const [skillCmd, setSkillCmd] = useState('')
  const [skillLabel, setSkillLabel] = useState('')
  const [skillDesc, setSkillDesc] = useState('')
  const [skillScope, setSkillScope] = useState<SkillContextScope>('active')
  const [skillTemplate, setSkillTemplate] = useState('')
  const [skillFeedback, setSkillFeedback] = useState<string | null>(null)
  const [importJsonOpen, setImportJsonOpen] = useState(false)
  const [importJsonText, setImportJsonText] = useState('')

  // External AI Control state
  const [extControl, setExtControl] = useState<ExternalControlState | null>(null)
  const [extControlMsg, setExtControlMsg] = useState<string | null>(null)
  const [extControlBusy, setExtControlBusy] = useState(false)

  // Default Browser OS registration state
  const [defaultBrowserStatus, setDefaultBrowserStatus] = useState<DefaultBrowserStatus | null>(
    null
  )
  const [settingDefaultBrowser, setSettingDefaultBrowser] = useState(false)
  const [defaultBrowserHint, setDefaultBrowserHint] = useState<string | null>(null)
  const pollTimersRef = useRef<number[]>([])

  const clearDefaultBrowserPolls = useCallback(() => {
    for (const id of pollTimersRef.current) {
      window.clearTimeout(id)
    }
    pollTimersRef.current = []
  }, [])

  const refreshDefaultBrowserStatus = useCallback(async () => {
    try {
      const st = await window.arko.getDefaultBrowserStatus()
      setDefaultBrowserStatus(st)
      if (st.isDefault) {
        setDefaultBrowserHint(null)
        clearDefaultBrowserPolls()
      }
    } catch {
      // ignore
    }
  }, [clearDefaultBrowserPolls])

  useEffect(() => {
    void refreshDefaultBrowserStatus()
    const onFocus = (): void => {
      void refreshDefaultBrowserStatus()
    }
    const onVisibility = (): void => {
      if (document.visibilityState === 'visible') {
        void refreshDefaultBrowserStatus()
      }
    }
    window.addEventListener('focus', onFocus)
    document.addEventListener('visibilitychange', onVisibility)
    return () => {
      window.removeEventListener('focus', onFocus)
      document.removeEventListener('visibilitychange', onVisibility)
      clearDefaultBrowserPolls()
    }
  }, [refreshDefaultBrowserStatus, clearDefaultBrowserPolls])

  useEffect(() => {
    if (tab === 'general') {
      void refreshDefaultBrowserStatus()
    }
  }, [tab, refreshDefaultBrowserStatus])

  const scheduleDefaultBrowserFollowUpChecks = useCallback(() => {
    clearDefaultBrowserPolls()
    for (const delay of [800, 2000, 4000, 7000]) {
      const tid = window.setTimeout(() => {
        void refreshDefaultBrowserStatus()
      }, delay)
      pollTimersRef.current.push(tid)
    }
  }, [clearDefaultBrowserPolls, refreshDefaultBrowserStatus])

  const handleSetDefaultBrowser = async (): Promise<void> => {
    setSettingDefaultBrowser(true)
    setDefaultBrowserHint(null)
    try {
      const res = await window.arko.setAsDefaultBrowser()
      setDefaultBrowserStatus(res.status)
      if (res.status.isDefault) {
        setDefaultBrowserHint(null)
        return
      }
      if (res.requiresPackagedApp) {
        setDefaultBrowserHint(
          tr(
            lang,
            'Dev mode uses Electron.app — System Settings opened. Install packaged Arko.app to register directly.',
            '当前为开发调试模式，已打开系统设置；打包安装 Arko.app 后可直接注册为默认浏览器。'
          )
        )
      } else if (res.promptedSystemDialog) {
        setDefaultBrowserHint(
          tr(
            lang,
            'Confirm “Use Arko” in the macOS system dialog, or select Arko in System Settings.',
            '请在系统弹窗中点击「使用 “Arko”」确认，或在系统设置中选择 Arko。'
          )
        )
      } else if (res.openedSystemSettings) {
        setDefaultBrowserHint(
          tr(
            lang,
            'Select Arko as your default web browser in System Settings.',
            '请在已打开的系统默认应用设置中选择 Arko。'
          )
        )
      }
      scheduleDefaultBrowserFollowUpChecks()
    } finally {
      setSettingDefaultBrowser(false)
    }
  }

  const handleOpenDefaultBrowserSettings = async (): Promise<void> => {
    await window.arko.openDefaultBrowserSystemSettings()
    scheduleDefaultBrowserFollowUpChecks()
  }

  const refreshExternalControlState = useCallback(async () => {
    try {
      const st = await window.arko.getExternalControlState()
      setExtControl(st)
    } catch {
      // ignore
    }
  }, [])

  useEffect(() => {
    if (tab === 'tools') {
      void refreshExternalControlState()
    }
  }, [tab, refreshExternalControlState])

  const handleToggleExternalControl = async (enabled: boolean): Promise<void> => {
    setExtControlBusy(true)
    setExtControlMsg(null)
    try {
      const st = await window.arko.setExternalControlEnabled(enabled)
      setExtControl(st)
      await onUpdateSettings({ externalControlEnabled: enabled })
    } finally {
      setExtControlBusy(false)
    }
  }

  const handleInstallCliAndSkill = async (): Promise<void> => {
    setExtControlBusy(true)
    setExtControlMsg(null)
    try {
      const res = await window.arko.installExternalCliAndSkill()
      setExtControl(res.state)
      setExtControlMsg(
        res.ok
          ? tr(lang, '✓ Installed arko CLI & Skill', '✓ 已安装 CLI 与 Skill')
          : res.error || tr(lang, 'Install failed', '安装失败')
      )
    } finally {
      setExtControlBusy(false)
    }
  }

  const handleCopyMcpConfig = (): void => {
    const snippet = {
      mcpServers: {
        'arko-browser': {
          command: extControl?.mcpStdioCommand || 'arko',
          args: extControl?.mcpStdioArgs || ['mcp']
        }
      }
    }
    void navigator.clipboard.writeText(JSON.stringify(snippet, null, 2))
    setExtControlMsg(tr(lang, '✓ Copied MCP JSON', '✓ 已复制 MCP 配置'))
  }

  const handleRotateControlToken = async (): Promise<void> => {
    setExtControlBusy(true)
    try {
      const st = await window.arko.rotateExternalControlToken()
      setExtControl(st)
      setExtControlMsg(tr(lang, '✓ Token rotated', '✓ 已刷新令牌'))
    } finally {
      setExtControlBusy(false)
    }
  }

  useEffect(() => {
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault()
        onClose()
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [onClose])

  const selectedProvider =
    settings.providers.find((p) => p.id === selectedProviderId) || settings.providers[0]

  const customSkills = settings.customSkills || []
  const builtinSkills = getBuiltinSlashSkills(lang)
  const skillStarters = getPresetSkillStarters(lang)

  const hasUpdateHighlight =
    updateState?.status === 'available' ||
    updateState?.status === 'downloading' ||
    updateState?.status === 'downloaded'

  const patchProvider = async (patch: Partial<AIProviderConfig>): Promise<AIProviderConfig> => {
    const updatedProvider: AIProviderConfig = { ...selectedProvider, ...patch }
    const nextProviders = settings.providers.map((p) =>
      p.id === selectedProvider.id ? updatedProvider : p
    )
    await onUpdateSettings({ providers: nextProviders })
    return updatedProvider
  }

  const handleActivateProvider = async (provider: AIProviderConfig): Promise<void> => {
    setSelectedProviderId(provider.id)
    setEditingKeyDraft(null)
    setTestResult(null)
    setQuotaResult(null)
    setFetchMsg(null)
    await onUpdateSettings({
      activeProviderId: provider.id,
      activeModelId: provider.defaultModelId || provider.models[0]?.id || ''
    })
  }

  const handleAddCustomProvider = async (): Promise<void> => {
    const id = `custom-${Date.now().toString(36)}`
    const newProvider: AIProviderConfig = {
      id,
      name: tr(lang, 'Custom API', '自定义接口'),
      protocol: 'openai-chat',
      baseUrl: 'https://api.openai.com/v1',
      apiKey: '',
      defaultModelId: 'gpt-6.2-sol',
      models: [{ id: 'gpt-6.2-sol', label: 'GPT-6.2 Sol' }]
    }
    await onUpdateSettings({
      providers: [...settings.providers, newProvider],
      activeProviderId: id,
      activeModelId: newProvider.defaultModelId
    })
    setSelectedProviderId(id)
  }

  const handleAddCustomModel = async (): Promise<void> => {
    const mid = customModelInput.trim()
    if (!mid) return
    const exists = selectedProvider.models.some((m) => m.id === mid)
    const nextModels = exists
      ? selectedProvider.models
      : [{ id: mid, label: mid }, ...selectedProvider.models]
    await patchProvider({ models: nextModels, defaultModelId: mid })
    if (settings.activeProviderId === selectedProvider.id) {
      await onUpdateSettings({ activeModelId: mid })
    }
    setCustomModelInput('')
    setShowCustomModelRow(false)
  }

  const getEffectiveSelectedProvider = (): AIProviderConfig => {
    if (
      editingKeyDraft !== null &&
      editingKeyDraft.trim() &&
      !editingKeyDraft.includes('••••••••')
    ) {
      return { ...selectedProvider, apiKey: editingKeyDraft.trim() }
    }
    return selectedProvider
  }

  const handleTest = async (): Promise<void> => {
    setTesting(true)
    setTestResult(null)
    const effective = getEffectiveSelectedProvider()
    const res = await window.arko.testProviderConnection(
      effective,
      effective.id === settings.activeProviderId
        ? settings.activeModelId
        : effective.defaultModelId
    )
    setTestResult(res)
    setTesting(false)
  }

  const handleFetchModels = async (): Promise<void> => {
    setFetchingModels(true)
    setFetchMsg(null)
    const res = await window.arko.fetchProviderModels(getEffectiveSelectedProvider())
    if (res.ok && res.models && res.models.length > 0) {
      await patchProvider({ models: res.models })
      setFetchMsg(
        tr(lang, `Synced ${res.models.length} models`, `已同步 ${res.models.length} 个模型`)
      )
    } else {
      setFetchMsg(res.error || tr(lang, 'Sync failed', '同步失败'))
    }
    setFetchingModels(false)
  }

  const handleQueryQuota = async (): Promise<void> => {
    setQueryingQuota(true)
    setQuotaResult(null)
    const res = await window.arko.queryProviderQuota(getEffectiveSelectedProvider())
    setQuotaResult(res)
    setQueryingQuota(false)
  }

  const resetSkillForm = (): void => {
    setEditingSkillId(null)
    setSkillIcon('✨')
    setSkillCmd('')
    setSkillLabel('')
    setSkillDesc('')
    setSkillScope('active')
    setSkillTemplate('')
    setSkillFormOpen(false)
  }

  const loadSkillIntoForm = (skill: SlashSkill): void => {
    setEditingSkillId(skill.id)
    setSkillIcon(skill.icon || '✨')
    setSkillCmd(skill.command)
    setSkillLabel(skill.label)
    setSkillDesc(skill.description)
    setSkillScope(skill.contextScope || (skill.includeAllTabs ? 'all-tabs' : 'active'))
    setSkillTemplate(skill.promptTemplate)
    setSkillFeedback(null)
    setSkillFormOpen(true)
  }

  const handleSaveSkill = async (e: React.FormEvent): Promise<void> => {
    e.preventDefault()
    const normalizedCmd = normalizeSkillCommand(skillCmd)
    if (!normalizedCmd || normalizedCmd === '/') {
      setSkillFeedback(tr(lang, 'Enter a valid /command', '请输入有效的 /command'))
      return
    }
    if (
      normalizedCmd === '/markdown' ||
      normalizedCmd === '/screenshot' ||
      normalizedCmd === '/organize'
    ) {
      setSkillFeedback(tr(lang, `${normalizedCmd} is reserved`, `${normalizedCmd} 为内置指令`))
      return
    }
    if (!skillLabel.trim() || !skillTemplate.trim()) {
      setSkillFeedback(tr(lang, 'Name and prompt required', '请填写名称与指令内容'))
      return
    }

    const newSkill: SlashSkill = {
      id: editingSkillId || `skill-${Date.now().toString(36)}`,
      command: normalizedCmd,
      icon: skillIcon.trim() || '✨',
      label: skillLabel.trim(),
      description: skillDesc.trim() || skillLabel.trim(),
      promptTemplate: skillTemplate.trim(),
      contextScope: skillScope,
      includeAllTabs: skillScope === 'all-tabs',
      executionKind: 'ai',
      isBuiltin: false
    }

    const filtered = customSkills.filter(
      (s) => s.id !== newSkill.id && s.command.toLowerCase() !== normalizedCmd.toLowerCase()
    )
    await onUpdateSettings({ customSkills: [newSkill, ...filtered] })
    setSkillFeedback(null)
    resetSkillForm()
  }

  const handleDeleteCustomSkill = async (id: string): Promise<void> => {
    await onUpdateSettings({ customSkills: customSkills.filter((s) => s.id !== id) })
    if (editingSkillId === id) resetSkillForm()
  }

  const handleExportCustomSkills = (): void => {
    void navigator.clipboard.writeText(JSON.stringify(customSkills, null, 2))
    setSkillFeedback(tr(lang, '✓ Copied JSON', '✓ 已复制 JSON'))
  }

  const handleImportSkillsJson = async (): Promise<void> => {
    try {
      const parsed = JSON.parse(importJsonText)
      const arr = Array.isArray(parsed) ? parsed : [parsed]
      const valid: SlashSkill[] = []
      for (const raw of arr) {
        const cmd = normalizeSkillCommand(String(raw?.command || ''))
        if (!cmd || !raw?.label || !raw?.promptTemplate) continue
        valid.push({
          id: `skill-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 5)}`,
          command: cmd,
          icon: String(raw.icon || '✨'),
          label: String(raw.label),
          description: String(raw.description || raw.label),
          promptTemplate: String(raw.promptTemplate),
          contextScope:
            raw.contextScope === 'all-tabs' || raw.contextScope === 'none'
              ? raw.contextScope
              : 'active',
          includeAllTabs: raw.contextScope === 'all-tabs' || Boolean(raw.includeAllTabs),
          executionKind: 'ai',
          isBuiltin: false
        })
      }
      if (valid.length === 0) {
        setSkillFeedback(tr(lang, 'No valid skills found', '未识别到有效技能'))
        return
      }
      const merged = [
        ...valid,
        ...customSkills.filter(
          (old) => !valid.some((v) => v.command.toLowerCase() === old.command.toLowerCase())
        )
      ]
      await onUpdateSettings({ customSkills: merged })
      setImportJsonText('')
      setImportJsonOpen(false)
      setSkillFeedback(tr(lang, `✓ Imported ${valid.length}`, `✓ 已导入 ${valid.length} 个`))
    } catch {
      setSkillFeedback(tr(lang, 'Invalid JSON', 'JSON 格式有误'))
    }
  }

  const tabTitles: Record<SettingsTabId, string> = {
    general: tr(lang, 'General', '通用'),
    account: tr(lang, 'Account', '账号'),
    ai: tr(lang, 'Models', '模型'),
    tools: tr(lang, 'Tools', '工具'),
    extensions: tr(lang, 'Extensions', '扩展'),
    memory: tr(lang, 'Memory', '记忆'),
    skills: tr(lang, 'Skills', '技能'),
    updates: tr(lang, 'About', '关于')
  }

  const navItems: Array<{
    id: SettingsTabId
    icon: React.ReactNode
    badge?: React.ReactNode
  }> = [
    {
      id: 'general',
      icon: <Sliders size={15} strokeWidth={1.8} />
    },
    {
      id: 'account',
      icon: accountState?.authenticated ? (
        <UserCheck size={15} strokeWidth={1.8} className="text-emerald-500" />
      ) : (
        <UserRound size={15} strokeWidth={1.8} />
      ),
      badge: accountState?.authenticated ? (
        <span className="w-1.5 h-1.5 rounded-full bg-emerald-500 shrink-0" />
      ) : null
    },
    {
      id: 'ai',
      icon: <Zap size={15} strokeWidth={1.8} />
    },
    {
      id: 'tools',
      icon: <Plug size={15} strokeWidth={1.8} />,
      badge: connectedTools.some((t) => t.status !== 'disconnected') ? (
        <span className="text-[11px] opacity-45 font-mono">
          {connectedTools.filter((t) => t.status !== 'disconnected').length}
        </span>
      ) : null
    },
    {
      id: 'extensions',
      icon: <Puzzle size={15} strokeWidth={1.8} />,
      badge: extensions.length > 0 ? (
        <span className="text-[11px] opacity-45 font-mono">
          {extensions.filter((e) => e.enabled).length}
        </span>
      ) : null
    },
    {
      id: 'memory',
      icon: <Brain size={15} strokeWidth={1.8} />,
      badge: memories.length > 0 ? (
        <span className="text-[11px] opacity-45 font-mono">
          {memories.filter((m) => m.enabled).length}
        </span>
      ) : null
    },
    {
      id: 'skills',
      icon: <Wand2 size={15} strokeWidth={1.8} />,
      badge: customSkills.length > 0 ? (
        <span className="text-[11px] opacity-45 font-mono">{customSkills.length}</span>
      ) : null
    },
    {
      id: 'updates',
      icon: <ArrowDownCircle size={15} strokeWidth={1.8} />,
      badge: hasUpdateHighlight ? (
        <span className="w-2 h-2 rounded-full bg-indigo-500 shrink-0" />
      ) : null
    }
  ]

  const groupCardCls = `rounded-2xl border divide-y overflow-hidden ${
    isDark
      ? 'bg-white/[0.025] border-white/[0.07] divide-white/[0.06]'
      : 'bg-white border-black/[0.07] divide-black/[0.06]'
  }`

  const selectCls = `h-8 px-2.5 rounded-lg border text-[12.5px] outline-none transition ${
    isDark
      ? 'bg-[#17171C] border-white/10 text-zinc-100 focus:border-white/25'
      : 'bg-zinc-50 border-black/10 text-zinc-800 focus:border-black/25'
  }`

  const inputCls = `h-8 px-2.5 rounded-lg border text-[12.5px] outline-none transition ${
    isDark
      ? 'bg-[#17171C] border-white/10 text-zinc-100 focus:border-indigo-400'
      : 'bg-zinc-50 border-black/10 text-zinc-800 focus:border-indigo-500'
  }`

  const segWrapCls = `inline-flex p-0.5 rounded-lg border ${
    isDark ? 'bg-[#15151A] border-white/8' : 'bg-zinc-100 border-black/6'
  }`

  const segBtnCls = (active: boolean): string =>
    `h-6.5 px-2.5 rounded-md text-[12px] font-medium transition cursor-pointer ${
      active
        ? isDark
          ? 'bg-white/[0.12] text-white shadow-2xs'
          : 'bg-white text-zinc-900 shadow-2xs'
        : 'opacity-55 hover:opacity-90'
    }`

  return (
    <div
      onClick={onClose}
      className={`fixed inset-0 z-50 flex items-center justify-center bg-black/38 backdrop-blur-sm p-3 sm:p-5 select-none ${
        isClosing ? 'arc-backdrop-exit' : 'arc-backdrop-enter'
      }`}
    >
      <div
        onClick={(e) => e.stopPropagation()}
        className={`w-full max-w-[780px] h-[min(600px,calc(100vh-24px))] rounded-[22px] border shadow-2xl flex flex-col md:flex-row overflow-hidden ${
          isClosing ? 'arc-modal-exit' : 'arc-modal-enter'
        } ${
          isDark
            ? 'bg-[#1B1B20] border-white/[0.10] text-zinc-100'
            : 'bg-[#F8F8FA] border-black/[0.08] text-zinc-900'
        }`}
      >
        {/* Minimal Left Sidebar */}
        <div
          className={`w-full md:w-[184px] shrink-0 px-2.5 py-2.5 md:py-3.5 border-b md:border-b-0 md:border-r flex flex-col gap-1.5 ${
            isDark ? 'bg-[#151519] border-white/[0.06]' : 'bg-[#F1F1F4] border-black/[0.06]'
          }`}
        >
          <div className="px-2 pb-1 md:pb-2.5 flex items-center justify-between gap-2">
            <span className="font-semibold text-[13px] opacity-85 truncate">
              {tr(lang, 'Settings', '设置')}
            </span>
            <button
              type="button"
              onClick={() =>
                void onUpdateSettings({ language: lang === 'zh-CN' ? 'en' : 'zh-CN' })
              }
              title={tr(lang, 'Switch Language', '切换语言')}
              className={`h-6 px-2 rounded-full text-[11px] font-medium inline-flex items-center gap-1 border transition cursor-pointer ${
                isDark
                  ? 'border-white/10 bg-white/[0.04] hover:bg-white/[0.10] text-zinc-300'
                  : 'border-black/8 bg-white hover:bg-zinc-50 text-zinc-600'
              }`}
            >
              <Globe size={11} className="opacity-70" />
              <span>{lang === 'zh-CN' ? 'EN' : '中文'}</span>
            </button>
          </div>

          <div className="flex flex-row md:flex-col gap-0.5 overflow-x-auto md:overflow-visible no-scrollbar">
            {navItems.map((item) => {
              const active = tab === item.id
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => setTab(item.id)}
                  className={`shrink-0 md:w-full flex items-center justify-between gap-2 px-2.5 py-1.5 rounded-[10px] text-[13px] font-medium transition cursor-pointer ${
                    active
                      ? isDark
                        ? 'bg-white/[0.10] text-white'
                        : 'bg-white text-zinc-900 shadow-2xs'
                      : isDark
                        ? 'text-zinc-400 hover:text-zinc-200 hover:bg-white/[0.04]'
                        : 'text-zinc-600 hover:text-zinc-900 hover:bg-black/[0.04]'
                  }`}
                >
                  <span className="flex items-center gap-2.5 min-w-0">
                    <span className={active ? 'opacity-100' : 'opacity-70'}>{item.icon}</span>
                    <span className="truncate whitespace-nowrap">{tabTitles[item.id]}</span>
                  </span>
                  {item.badge}
                </button>
              )
            })}
          </div>
        </div>

        {/* Right Content Area */}
        <div className="flex-1 flex flex-col min-w-0 min-h-0">
          {/* Clean Header */}
          <div
            className={`h-12 px-6 border-b flex items-center justify-between shrink-0 ${
              isDark ? 'border-white/[0.06]' : 'border-black/[0.06]'
            }`}
          >
            <h2 className="font-semibold text-[14.5px] tracking-tight truncate">
              {tabTitles[tab]}
            </h2>
            <button
              type="button"
              onClick={onClose}
              title="Esc"
              className="w-7 h-7 rounded-full flex items-center justify-center opacity-50 hover:opacity-100 hover:bg-black/[0.05] dark:hover:bg-white/[0.08] transition cursor-pointer"
            >
              <X size={15} />
            </button>
          </div>

          {/* ==================== GENERAL ==================== */}
          {tab === 'general' ? (
            <div className="flex-1 overflow-y-auto px-6 py-5 space-y-5 text-[13px]">
              <div className="space-y-1.5">
                <div className="px-1 text-[11.5px] font-medium opacity-45">
                  {tr(lang, 'Appearance & Browsing', '界面与浏览')}
                </div>
                <div className={groupCardCls}>
                  <div className="px-4 py-3 flex items-center justify-between gap-4">
                    <div className="min-w-0">
                      <div className="flex items-center gap-2">
                        <span>{tr(lang, 'Default Browser', '默认浏览器')}</span>
                        {defaultBrowserStatus?.isDefault && (
                          <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-medium bg-emerald-500/14 text-emerald-500">
                            <Check size={11} strokeWidth={2.6} />
                            <span>{tr(lang, 'Default', '已设为默认')}</span>
                          </span>
                        )}
                      </div>
                      {defaultBrowserHint ? (
                        <div className="text-[11.5px] text-indigo-500 mt-0.5 leading-snug">
                          {defaultBrowserHint}
                        </div>
                      ) : (
                        <div className="text-[11.5px] opacity-45 truncate">
                          {defaultBrowserStatus?.isDefault
                            ? tr(
                                lang,
                                'Web links from other apps open in Arko by default',
                                '其他应用中的网页链接默认使用 Arko 打开'
                              )
                            : tr(
                                lang,
                                'Open web links from other apps directly in Arko',
                                '将 Arko 设为系统默认浏览器，直接打开外部网页链接'
                              )}
                        </div>
                      )}
                    </div>

                    <div className="flex items-center gap-1.5 shrink-0">
                      {(defaultBrowserStatus?.platform === 'darwin' ||
                        defaultBrowserStatus?.platform === 'win32') && (
                        <button
                          type="button"
                          onClick={() => void handleOpenDefaultBrowserSettings()}
                          className={`h-7 px-2.5 rounded-lg border text-xs transition cursor-pointer ${
                            isDark
                              ? 'border-white/10 hover:bg-white/8 text-zinc-300'
                              : 'border-black/10 hover:bg-zinc-100 text-zinc-600'
                          }`}
                        >
                          {tr(lang, 'System Settings…', '系统设置…')}
                        </button>
                      )}
                      {!defaultBrowserStatus?.isDefault && (
                        <button
                          type="button"
                          disabled={settingDefaultBrowser}
                          onClick={() => void handleSetDefaultBrowser()}
                          className="h-7 px-3 rounded-lg bg-indigo-600 hover:bg-indigo-500 disabled:opacity-50 text-white text-xs font-medium inline-flex items-center gap-1.5 transition cursor-pointer"
                        >
                          {settingDefaultBrowser && (
                            <Loader2 size={11.5} className="animate-spin" />
                          )}
                          <span>{tr(lang, 'Set as Default', '设为默认浏览器')}</span>
                        </button>
                      )}
                    </div>
                  </div>

                  <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                    <span>{tr(lang, 'Theme', '外观')}</span>
                    <div className={segWrapCls}>
                      {(['light', 'dark', 'system'] as const).map((th) => (
                        <button
                          key={th}
                          type="button"
                          onClick={() => void onUpdateSettings({ theme: th })}
                          className={segBtnCls(settings.theme === th)}
                        >
                          {th === 'light'
                            ? tr(lang, 'Light', '浅色')
                            : th === 'dark'
                              ? tr(lang, 'Dark', '深色')
                              : tr(lang, 'Auto', '自动')}
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                    <span>{tr(lang, 'Tab Bar', '标签栏')}</span>
                    <div className={segWrapCls}>
                      <button
                        type="button"
                        onClick={() => void onUpdateSettings({ layoutMode: 'vertical' })}
                        className={segBtnCls(settings.layoutMode === 'vertical')}
                      >
                        {tr(lang, 'Sidebar', '左侧栏')}
                      </button>
                      <button
                        type="button"
                        onClick={() => void onUpdateSettings({ layoutMode: 'horizontal' })}
                        className={segBtnCls(settings.layoutMode === 'horizontal')}
                      >
                        {tr(lang, 'Top Bar', '顶部栏')}
                      </button>
                    </div>
                  </div>

                  <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                    <span>{tr(lang, 'Language', '语言')}</span>
                    <select
                      value={lang}
                      onChange={(e) =>
                        void onUpdateSettings({ language: e.target.value as AppLanguage })
                      }
                      className={selectCls}
                    >
                      <option value="en">English</option>
                      <option value="zh-CN">简体中文</option>
                    </select>
                  </div>

                  <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                    <span>{tr(lang, 'Search Engine', '搜索引擎')}</span>
                    <select
                      value={settings.searchEngine}
                      onChange={(e) =>
                        void onUpdateSettings({
                          searchEngine: e.target.value as 'google' | 'bing' | 'duckduckgo'
                        })
                      }
                      className={selectCls}
                    >
                      <option value="google">Google</option>
                      <option value="bing">Bing</option>
                      <option value="duckduckgo">DuckDuckGo</option>
                    </select>
                  </div>
                </div>
              </div>

              <div className="space-y-1.5">
                <div className="px-1 text-[11.5px] font-medium opacity-45">
                  {tr(lang, 'AI Assist & Data', '辅助、隐私与数据')}
                </div>
                <div className={groupCardCls}>
                  <div className="px-4 py-3 flex items-center justify-between gap-4">
                    <div className="min-w-0">
                      <div>{tr(lang, 'Selection Bar & ⌘J Write', '网页划词工具条与 ⌘J 帮写')}</div>
                      <div className="text-[11.5px] opacity-45 truncate">
                        {tr(lang, 'Quick actions when selecting text or focusing inputs', '选中文本或聚焦输入框时显示快捷浮标')}
                      </div>
                    </div>
                    <ToggleSwitch
                      isDark={isDark}
                      checked={settings.selectionToolbarEnabled !== false}
                      onChange={(next) => void onUpdateSettings({ selectionToolbarEnabled: next })}
                    />
                  </div>

                  <div className="px-4 py-3 flex items-center justify-between gap-4">
                    <div className="min-w-0">
                      <div>{tr(lang, 'Sensitive Site Guard', '敏感网站隐私保护')}</div>
                      <div className="text-[11.5px] opacity-45 truncate">
                        {tr(lang, 'Disable AI page access on banking & password sites', '访问网银、支付及密码页时禁止读取内容')}
                      </div>
                    </div>
                    <ToggleSwitch
                      isDark={isDark}
                      checked={settings.sensitiveSiteGuard}
                      onChange={(next) => void onUpdateSettings({ sensitiveSiteGuard: next })}
                    />
                  </div>

                  {(onOpenBrowserImport || onResetOnboarding) && (
                    <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                      <span>{tr(lang, 'Browser Data', '浏览器数据')}</span>
                      <div className="flex items-center gap-2 shrink-0">
                        {onResetOnboarding && (
                          <button
                            type="button"
                            onClick={() => {
                              const ok = window.confirm(
                                tr(
                                  lang,
                                  'Reset spaces, tabs, bookmarks, and history to defaults? (AI keys are kept.)',
                                  '确认重置空间、标签页、书签与历史？（AI 密钥配置会保留）'
                                )
                              )
                              if (ok) void onResetOnboarding()
                            }}
                            className={`h-7 px-2.5 rounded-lg border text-xs transition cursor-pointer ${
                              isDark
                                ? 'border-white/10 hover:bg-white/8 text-zinc-300'
                                : 'border-black/10 hover:bg-zinc-100 text-zinc-600'
                            }`}
                          >
                            {tr(lang, 'Reset', '重置引导')}
                          </button>
                        )}
                        {onOpenBrowserImport && (
                          <button
                            type="button"
                            onClick={onOpenBrowserImport}
                            className="h-7 px-3 rounded-lg bg-indigo-600 hover:bg-indigo-500 text-white text-xs font-medium inline-flex items-center gap-1.5 transition cursor-pointer"
                          >
                            <Download size={12} />
                            <span>{tr(lang, 'Import…', '导入数据…')}</span>
                          </button>
                        )}
                      </div>
                    </div>
                  )}
                </div>
              </div>

              <div className="space-y-1.5">
                <div className="px-1 text-[11.5px] font-medium opacity-45">
                  {tr(lang, 'Custom Instructions', '全局回复偏好')}
                </div>
                <textarea
                  rows={2}
                  value={settings.personalizationPrompt}
                  onChange={(e) =>
                    void onUpdateSettings({ personalizationPrompt: e.target.value })
                  }
                  placeholder={tr(
                    lang,
                    'Optional: role, preferred tone, or reply style…',
                    '可选：偏好的语气风格、身份背景或回复格式…'
                  )}
                  className={`w-full p-3 rounded-2xl border text-[12.5px] outline-none leading-relaxed ${
                    isDark
                      ? 'bg-white/[0.025] border-white/[0.07] focus:border-white/20'
                      : 'bg-white border-black/[0.07] focus:border-black/20'
                  }`}
                />
              </div>
            </div>
          ) : tab === 'account' ? (
            <AccountSettingsPanel
              isDark={isDark}
              lang={lang}
              settings={settings}
              accountState={accountState}
              onUpdateSettings={onUpdateSettings}
              onJumpToModels={() => setTab('ai')}
            />
          ) : tab === 'ai' ? (
            /* ==================== MODELS ==================== */
            <div className="flex-1 overflow-y-auto px-6 py-5 space-y-5 text-[13px]">
              <div className="space-y-2">
                <div className="px-1 flex items-center justify-between">
                  <span className="text-[11.5px] font-medium opacity-45">
                    {tr(lang, 'Provider', '服务渠道')}
                  </span>
                  <button
                    type="button"
                    onClick={() => void handleAddCustomProvider()}
                    className="text-xs text-indigo-500 hover:underline inline-flex items-center gap-1 cursor-pointer"
                  >
                    <Plus size={12} />
                    <span>{tr(lang, 'Custom', '新增渠道')}</span>
                  </button>
                </div>

                <div className="flex flex-wrap gap-1.5">
                  {settings.providers.map((p) => {
                    const isCurrent = p.id === settings.activeProviderId
                    const isEditing = p.id === selectedProvider.id
                    return (
                      <button
                        key={p.id}
                        type="button"
                        onClick={() => void handleActivateProvider(p)}
                        className={`h-8 px-3 rounded-xl border text-[12.5px] font-medium inline-flex items-center gap-1.5 transition cursor-pointer ${
                          isEditing
                            ? isDark
                              ? 'bg-indigo-500/18 border-indigo-400/55 text-white'
                              : 'bg-indigo-50 border-indigo-400 text-indigo-950'
                            : isDark
                              ? 'bg-white/[0.03] border-white/8 hover:bg-white/[0.06] text-zinc-300'
                              : 'bg-white border-black/8 hover:bg-zinc-50 text-zinc-700'
                        }`}
                      >
                        {isCurrent && (
                          <span className="w-1.5 h-1.5 rounded-full bg-emerald-500 shrink-0" />
                        )}
                        <span className="truncate max-w-[150px]">{p.name}</span>
                      </button>
                    )
                  })}
                </div>
              </div>

              <div className={groupCardCls}>
                {selectedProvider.protocol === 'local-cli' ? (
                  <div className="px-4 py-3 space-y-3">
                    <div className="flex items-center justify-between gap-3">
                      <div className="min-w-0">
                        <div className="font-medium">{selectedProvider.name}</div>
                        <div className="text-[11.5px] opacity-55 truncate">
                          {tr(
                            lang,
                            'Streams through your signed-in local CLI — no API key needed',
                            '直接复用本地已登录的订阅 CLI，无需 API Key'
                          )}
                        </div>
                      </div>
                      <button
                        type="button"
                        onClick={() => void refreshLocalCliStatuses()}
                        className="h-7.5 px-3 rounded-lg border text-xs inline-flex items-center gap-1.5 shrink-0 transition cursor-pointer border-black/10 dark:border-white/10"
                      >
                        <RefreshCw size={12} className={localCliLoading ? 'animate-spin' : ''} />
                        <span>{tr(lang, 'Refresh', '刷新')}</span>
                      </button>
                    </div>

                    <div className="space-y-1.5">
                      {localCliStatuses.map((status) => {
                        const isSelected = selectedProvider.localCliId === status.id
                        return (
                          <div
                            key={status.id}
                            className={`px-3 py-2 rounded-xl border text-xs flex items-center justify-between gap-3 ${
                              isSelected
                                ? 'border-indigo-400/55 bg-indigo-500/10'
                                : 'border-black/8 dark:border-white/8'
                            }`}
                          >
                            <div className="min-w-0">
                              <div className="font-medium flex items-center gap-1.5">
                                <span
                                  className={`w-1.5 h-1.5 rounded-full shrink-0 ${
                                    status.installed
                                      ? status.authenticated
                                        ? 'bg-emerald-500'
                                        : 'bg-amber-500'
                                      : 'bg-zinc-400'
                                  }`}
                                />
                                <span className="truncate">{status.name}</span>
                              </div>
                              <div className="opacity-60 truncate">{status.detail}</div>
                              {status.version && (
                                <div className="opacity-45 truncate">{status.version}</div>
                              )}
                            </div>
                            {status.installed && !status.authenticated && (
                              <button
                                type="button"
                                onClick={() => {
                                  void navigator.clipboard?.writeText(status.loginCommand)
                                }}
                                title={status.loginCommand}
                                className="h-7 px-2.5 rounded-lg border text-[11px] shrink-0 cursor-pointer border-black/10 dark:border-white/10"
                              >
                                {tr(lang, 'Copy login', '复制登录命令')}
                              </button>
                            )}
                          </div>
                        )
                      })}
                    </div>

                    <div className="flex items-center justify-between gap-4">
                      <span className="opacity-70 shrink-0">{tr(lang, 'CLI Path', 'CLI 路径')}</span>
                      <input
                        value={selectedProvider.customCliPath || ''}
                        placeholder={tr(lang, 'Auto-detect', '自动检测')}
                        onChange={(e) => void patchProvider({ customCliPath: e.target.value })}
                        className={`${inputCls} w-56 text-right`}
                      />
                    </div>
                  </div>
                ) : selectedProvider.isArkoCloud ? (
                  <div className="px-4 py-3 flex items-center justify-between gap-3">
                    <div className="min-w-0">
                      <div className="font-medium">{tr(lang, 'Arko Cloud', 'Arko 官方云端')}</div>
                      <div className="text-[11.5px] opacity-55 truncate">
                        {accountState?.authenticated && accountState.user
                          ? `${accountState.user.email || accountState.user.username} · $${(accountState.user.remainingUsd ?? 0).toFixed(2)}`
                          : tr(lang, 'Sign in with email — no API key needed', '邮箱登录即可免密钥使用')}
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => setTab('account')}
                      className="h-7.5 px-3 rounded-lg bg-indigo-600 hover:bg-indigo-500 text-white text-xs font-medium shrink-0 transition cursor-pointer"
                    >
                      {accountState?.authenticated
                        ? tr(lang, 'Account', '管理账号')
                        : tr(lang, 'Sign In', '去登录')}
                    </button>
                  </div>
                ) : (
                  <>
                    <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                      <span className="opacity-70 shrink-0">{tr(lang, 'Name', '名称')}</span>
                      <div className="flex items-center gap-2 flex-1 justify-end">
                        <input
                          value={selectedProvider.name}
                          onChange={(e) => void patchProvider({ name: e.target.value })}
                          className={`${inputCls} w-48 text-right`}
                        />
                        {selectedProvider.apiKeyUrl && (
                          <button
                            type="button"
                            onClick={() => {
                              onClose()
                              onNavigateInBrowser(selectedProvider.apiKeyUrl!)
                            }}
                            title={tr(lang, 'Get API Key', '获取密钥')}
                            className="h-8 px-2.5 rounded-lg border text-xs inline-flex items-center gap-1 opacity-75 hover:opacity-100 shrink-0 cursor-pointer border-black/10 dark:border-white/10"
                          >
                            <span>Key</span>
                            <ExternalLink size={11} />
                          </button>
                        )}
                      </div>
                    </div>

                    <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                      <span className="opacity-70 shrink-0">Base URL</span>
                      <input
                        value={selectedProvider.baseUrl}
                        onChange={(e) => void patchProvider({ baseUrl: e.target.value })}
                        placeholder="https://api.openai.com/v1"
                        className={`${inputCls} flex-1 max-w-[340px] font-mono text-xs`}
                      />
                    </div>

                    <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                      <span className="opacity-70 shrink-0">{tr(lang, 'Protocol', '协议')}</span>
                      <select
                        value={selectedProvider.protocol}
                        onChange={(e) =>
                          void patchProvider({ protocol: e.target.value as ProviderProtocol })
                        }
                        className={selectCls}
                      >
                        <option value="openai-chat">OpenAI (/v1/chat/completions)</option>
                        <option value="anthropic-messages">Anthropic (/v1/messages)</option>
                      </select>
                    </div>

                    <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                      <span className="opacity-70 shrink-0">API Key</span>
                      <div className="flex items-center gap-1.5 flex-1 max-w-[340px]">
                        <div className="relative flex-1 flex items-center">
                          <input
                            type={showKey ? 'text' : 'password'}
                            value={
                              editingKeyDraft !== null
                                ? editingKeyDraft
                                : selectedProvider.apiKey
                            }
                            onFocus={() => {
                              if (editingKeyDraft === null) {
                                const hasSavedMasked = selectedProvider.apiKey.includes('••••••••')
                                hadSavedKeyOnFocusRef.current = hasSavedMasked
                                setEditingKeyDraft(hasSavedMasked ? '' : selectedProvider.apiKey)
                              }
                            }}
                            onBlur={() => {
                              if (editingKeyDraft !== null) {
                                const trimmed = editingKeyDraft.trim()
                                const hadSaved = hadSavedKeyOnFocusRef.current
                                setEditingKeyDraft(null)
                                hadSavedKeyOnFocusRef.current = false
                                if (!trimmed.includes('••••••••')) {
                                  if (trimmed || !hadSaved) {
                                    void patchProvider({ apiKey: trimmed })
                                  }
                                }
                              }
                            }}
                            onChange={(e) => {
                              const val = e.target.value
                              setEditingKeyDraft(val)
                              const trimmed = val.trim()
                              if (!val.includes('••••••••')) {
                                if (trimmed || !hadSavedKeyOnFocusRef.current) {
                                  void patchProvider({ apiKey: trimmed })
                                }
                              }
                            }}
                            placeholder={
                              selectedProvider.apiKey.includes('••••••••')
                                ? selectedProvider.apiKey
                                : 'sk-...'
                            }
                            className={`${inputCls} w-full pr-8 font-mono text-xs`}
                          />
                          <button
                            type="button"
                            onClick={() => setShowKey(!showKey)}
                            className="absolute right-2 opacity-50 hover:opacity-100 cursor-pointer"
                          >
                            {showKey ? <EyeOff size={13} /> : <Eye size={13} />}
                          </button>
                        </div>

                        {Boolean(selectedProvider.apiKey) && selectedProvider.apiKey !== 'ollama' && (
                          <button
                            type="button"
                            onClick={() => {
                              setEditingKeyDraft(null)
                              void patchProvider({ apiKey: '' })
                            }}
                            title={tr(lang, 'Clear key', '清除密钥')}
                            className="p-1.5 rounded-lg text-rose-500 opacity-65 hover:opacity-100 cursor-pointer"
                          >
                            <Trash2 size={13} />
                          </button>
                        )}
                      </div>
                    </div>
                  </>
                )}

                <div className="px-4 py-2.5 flex items-center justify-between gap-4">
                  <span className="opacity-70 shrink-0">{tr(lang, 'Model', '默认模型')}</span>
                  <div className="flex items-center gap-1.5 min-w-0">
                    <select
                      value={
                        selectedProvider.id === settings.activeProviderId
                          ? settings.activeModelId
                          : selectedProvider.defaultModelId
                      }
                      onChange={(e) => {
                        const mid = e.target.value
                        void patchProvider({ defaultModelId: mid })
                        if (selectedProvider.id === settings.activeProviderId) {
                          void onUpdateSettings({ activeModelId: mid })
                        }
                      }}
                      className={`${selectCls} max-w-[240px] truncate`}
                    >
                      {selectedProvider.models.map((m) => (
                        <option key={m.id} value={m.id}>
                          {m.label}
                        </option>
                      ))}
                    </select>
                    <button
                      type="button"
                      onClick={() => setShowCustomModelRow((v) => !v)}
                      title={tr(lang, 'Add custom model ID', '手动添加模型 ID')}
                      className={`h-8 w-8 rounded-lg border flex items-center justify-center transition cursor-pointer ${
                        isDark
                          ? 'border-white/10 hover:bg-white/8'
                          : 'border-black/10 hover:bg-zinc-100'
                      }`}
                    >
                      <Plus size={13} />
                    </button>
                  </div>
                </div>

                {showCustomModelRow && (
                  <div className="px-4 py-2.5 flex items-center justify-end gap-2">
                    <input
                      autoFocus
                      value={customModelInput}
                      onChange={(e) => setCustomModelInput(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === 'Enter') void handleAddCustomModel()
                      }}
                      placeholder={tr(lang, 'Model ID (e.g. gpt-4o)', '输入模型 ID 后回车')}
                      className={`${inputCls} w-52 font-mono text-xs`}
                    />
                    <button
                      type="button"
                      onClick={() => void handleAddCustomModel()}
                      className="h-8 px-3 rounded-lg bg-indigo-600 text-white text-xs font-medium cursor-pointer"
                    >
                      {tr(lang, 'Add', '添加')}
                    </button>
                  </div>
                )}

                <div className="px-4 py-2.5 flex flex-wrap items-center gap-2">
                  <button
                    type="button"
                    disabled={testing}
                    onClick={() => void handleTest()}
                    className={`h-7.5 px-3 rounded-lg text-xs font-medium inline-flex items-center gap-1.5 transition cursor-pointer disabled:opacity-50 ${
                      isDark
                        ? 'bg-zinc-100 text-zinc-900 hover:bg-white'
                        : 'bg-zinc-900 text-white hover:bg-zinc-800'
                    }`}
                  >
                    {testing ? <Loader2 size={12} className="animate-spin" /> : <Zap size={12} />}
                    <span>{tr(lang, 'Test', '测试连接')}</span>
                  </button>

                  <button
                    type="button"
                    disabled={fetchingModels}
                    onClick={() => void handleFetchModels()}
                    className={`h-7.5 px-3 rounded-lg border text-xs font-medium inline-flex items-center gap-1.5 transition cursor-pointer ${
                      isDark
                        ? 'border-white/10 hover:bg-white/8'
                        : 'border-black/10 hover:bg-zinc-100'
                    }`}
                  >
                    <RefreshCw size={11.5} className={fetchingModels ? 'animate-spin' : ''} />
                    <span>{tr(lang, 'Sync Models', '同步模型列表')}</span>
                  </button>

                  {selectedProvider.isArkoCloud && (
                    <button
                      type="button"
                      disabled={queryingQuota}
                      onClick={() => void handleQueryQuota()}
                      className={`h-7.5 px-3 rounded-lg border text-xs font-medium inline-flex items-center gap-1.5 transition cursor-pointer ${
                        isDark
                          ? 'border-white/10 hover:bg-white/8'
                          : 'border-black/10 hover:bg-zinc-100'
                      }`}
                    >
                      {queryingQuota ? (
                        <Loader2 size={11.5} className="animate-spin" />
                      ) : (
                        <Coins size={12} />
                      )}
                      <span>{tr(lang, 'Balance', '查询余额')}</span>
                    </button>
                  )}
                </div>
              </div>

              {testResult && (
                <div
                  className={`px-3.5 py-2 rounded-xl border text-xs ${
                    testResult.ok
                      ? 'bg-emerald-500/10 border-emerald-500/25 text-emerald-600 dark:text-emerald-300'
                      : 'bg-rose-500/10 border-rose-500/25 text-rose-600 dark:text-rose-300'
                  }`}
                >
                  {testResult.ok
                    ? tr(lang, `✓ Connected (${testResult.latencyMs} ms)`, `✓ 连接正常 (${testResult.latencyMs} ms)`)
                    : `✕ ${testResult.error}`}
                </div>
              )}

              {fetchMsg && (
                <div className="px-3.5 py-2 rounded-xl border text-xs bg-indigo-500/10 border-indigo-500/25 text-indigo-600 dark:text-indigo-300">
                  {fetchMsg}
                </div>
              )}

              {quotaResult && (
                <div
                  className={`px-3.5 py-2 rounded-xl border text-xs ${
                    quotaResult.ok
                      ? 'bg-amber-500/10 border-amber-500/25 text-amber-700 dark:text-amber-300'
                      : 'bg-rose-500/10 border-rose-500/25 text-rose-600 dark:text-rose-300'
                  }`}
                >
                  {quotaResult.ok
                    ? `${quotaResult.planName} · $${(quotaResult.remainingUsd ?? 0).toFixed(2)} USD`
                    : quotaResult.error}
                </div>
              )}
            </div>
          ) : tab === 'tools' ? (
            /* ==================== TOOLS ==================== */
            <div className="flex-1 overflow-y-auto px-6 py-5 space-y-5 text-[13px]">
              <div className={groupCardCls}>
                <div className="px-4 py-3 flex items-center justify-between gap-3">
                  <div className="flex items-center gap-2.5 min-w-0">
                    <Terminal size={15} className="text-indigo-500 shrink-0" />
                    <div className="min-w-0">
                      <div className="flex items-center gap-2">
                        <span className="font-medium">
                          {tr(lang, 'Local CLI & MCP Bridge', '本地 CLI 与 MCP 桥接')}
                        </span>
                        {extControl?.running && (
                          <span className="px-1.5 py-0.5 rounded-md text-[10.5px] font-mono bg-emerald-500/15 text-emerald-500">
                            {extControl.host}:{extControl.port}
                          </span>
                        )}
                      </div>
                      <div className="text-[11.5px] opacity-45 truncate">
                        {tr(
                          lang,
                          'Allow local AI agents (Claude Code, Cursor, MCP) to control tabs',
                          '允许本机外部编码 Agent 安全操控标签页与页面'
                        )}
                      </div>
                    </div>
                  </div>

                  <ToggleSwitch
                    isDark={isDark}
                    disabled={extControlBusy}
                    checked={settings.externalControlEnabled !== false}
                    onChange={(next) => void handleToggleExternalControl(next)}
                  />
                </div>

                {settings.externalControlEnabled !== false && (
                  <div className="px-4 py-2.5 flex flex-wrap items-center justify-between gap-2">
                    <div className="flex flex-wrap items-center gap-1.5">
                      <button
                        type="button"
                        disabled={extControlBusy}
                        onClick={() => void handleInstallCliAndSkill()}
                        className="h-7.5 px-3 rounded-lg bg-indigo-600 hover:bg-indigo-500 text-white text-xs font-medium inline-flex items-center gap-1.5 transition cursor-pointer"
                      >
                        <Terminal size={11.5} />
                        <span>
                          {extControl?.cliInstalled
                            ? tr(lang, 'Update CLI', '更新 CLI')
                            : tr(lang, 'Install CLI & Skill', '安装 CLI 与 Skill')}
                        </span>
                      </button>

                      <button
                        type="button"
                        onClick={handleCopyMcpConfig}
                        className={`h-7.5 px-2.5 rounded-lg border text-xs inline-flex items-center gap-1 transition cursor-pointer ${
                          isDark
                            ? 'border-white/10 hover:bg-white/8'
                            : 'border-black/10 hover:bg-zinc-100'
                        }`}
                      >
                        <Copy size={11.5} />
                        <span>{tr(lang, 'Copy MCP JSON', '复制 MCP 配置')}</span>
                      </button>

                      <button
                        type="button"
                        disabled={extControlBusy}
                        onClick={() => void handleRotateControlToken()}
                        className={`h-7.5 px-2.5 rounded-lg border text-xs inline-flex items-center gap-1 opacity-75 hover:opacity-100 transition cursor-pointer ${
                          isDark
                            ? 'border-white/10 hover:bg-white/8'
                            : 'border-black/10 hover:bg-zinc-100'
                        }`}
                      >
                        <RefreshCw size={11} />
                        <span>{tr(lang, 'Rotate Token', '重置令牌')}</span>
                      </button>
                    </div>

                    {extControlMsg && (
                      <span className="text-[11.5px] text-indigo-500 font-medium">
                        {extControlMsg}
                      </span>
                    )}
                  </div>
                )}
              </div>

              <div className="space-y-1.5">
                <div className="px-1 text-[11.5px] font-medium opacity-45">
                  {tr(lang, 'Web Apps', '网页应用上下文')}
                </div>
                <ConnectToolsListPanel
                  isDark={isDark}
                  lang={lang}
                  tools={connectedTools}
                  autoConnectEnabled={settings.autoConnectLoggedInApps !== false}
                  compact
                  onConnectTool={async (tid) => {
                    await onConnectTool?.(tid)
                  }}
                  onDisconnectTool={async (tid) => {
                    await onDisconnectTool?.(tid)
                  }}
                  onToggleAutoConnect={async (en) => {
                    await onToggleAutoConnectTools?.(en)
                  }}
                  onRefresh={onRefreshConnectedTools}
                />
              </div>
            </div>
          ) : tab === 'extensions' ? (
            /* ==================== EXTENSIONS ==================== */
            <div className="flex-1 overflow-y-auto px-6 py-5 text-[13px]">
              <ExtensionsManagerPanel
                isDark={isDark}
                lang={lang}
                extensions={extensions}
                activeTabUrl={activeTabUrl}
                activeTabTitle={activeTabTitle}
                onOpenPopup={async (extId) => {
                  onClose()
                  await onOpenExtensionPopup?.(extId)
                }}
                onOpenOptions={async (extId) => {
                  onClose()
                  await onOpenExtensionOptions?.(extId)
                }}
                onToggleExtension={async (extId, en) => {
                  await onToggleExtension?.(extId, en)
                }}
                onRemoveExtension={async (extId) => {
                  await onRemoveExtension?.(extId)
                }}
                onInstallUnpacked={async () => {
                  await onInstallUnpackedExtension?.()
                }}
                onInstallWebStore={async (urlOrId) => {
                  return (await onInstallWebStoreExtension?.(urlOrId)) ?? false
                }}
                onOpenWebStoreHome={() => {
                  onClose()
                  onNavigateInBrowser('https://chromewebstore.google.com')
                }}
                onOpenBrowserImport={onOpenBrowserImport}
              />
            </div>
          ) : tab === 'memory' ? (
            /* ==================== MEMORY ==================== */
            <div className="flex-1 overflow-y-auto px-6 py-5 space-y-4 text-[13px]">
              <div className={groupCardCls}>
                <div className="px-4 py-3 flex items-center justify-between gap-4">
                  <div>
                    <div className="font-medium">{tr(lang, 'Personal Memory', '启用个人记忆')}</div>
                    <div className="text-[11.5px] opacity-45">
                      {tr(lang, 'Reference saved facts in chats and ⌘J writing', '在对话与帮写中自动带入你的偏好背景')}
                    </div>
                  </div>
                  <ToggleSwitch
                    isDark={isDark}
                    checked={settings.memoryEnabled}
                    onChange={(next) => void onUpdateSettings({ memoryEnabled: next })}
                  />
                </div>
              </div>

              <form
                onSubmit={(e) => {
                  e.preventDefault()
                  if (!newMemContent.trim()) return
                  void onAddMemory(newMemContent.trim(), newMemCategory)
                  setNewMemContent('')
                }}
                className="flex items-center gap-2"
              >
                <select
                  value={newMemCategory}
                  onChange={(e) => setNewMemCategory(e.target.value as MemoryItem['category'])}
                  className={`${selectCls} shrink-0`}
                >
                  <option value="preference">{getMemoryCategoryLabel('preference', lang)}</option>
                  <option value="project">{getMemoryCategoryLabel('project', lang)}</option>
                  <option value="tone">{getMemoryCategoryLabel('tone', lang)}</option>
                  <option value="fact">{getMemoryCategoryLabel('fact', lang)}</option>
                </select>

                <input
                  value={newMemContent}
                  onChange={(e) => setNewMemContent(e.target.value)}
                  placeholder={tr(lang, 'Add a preference, stack, or note…', '输入一条偏好、技术栈或个人背景…')}
                  className={`${inputCls} flex-1`}
                />

                <button
                  type="submit"
                  disabled={!newMemContent.trim()}
                  className="h-8 px-3.5 rounded-lg bg-indigo-600 text-white text-xs font-medium hover:bg-indigo-500 disabled:opacity-40 shrink-0 cursor-pointer"
                >
                  {tr(lang, 'Add', '添加')}
                </button>
              </form>

              {memories.length === 0 ? (
                <div className="py-10 text-center text-xs opacity-40">
                  {tr(lang, 'No memories saved yet', '暂无已保存的记忆')}
                </div>
              ) : (
                <div className={groupCardCls}>
                  {memories.map((m) => (
                    <div
                      key={m.id}
                      className="px-3.5 py-2.5 flex items-center justify-between gap-3"
                    >
                      <button
                        type="button"
                        onClick={() => void onToggleMemory(m.id, !m.enabled)}
                        className="flex items-center gap-2.5 min-w-0 flex-1 text-left cursor-pointer"
                      >
                        <span
                          className={`w-4 h-4 rounded-md flex items-center justify-center shrink-0 ${
                            m.enabled
                              ? 'bg-indigo-600 text-white'
                              : isDark
                                ? 'border border-white/20'
                                : 'border border-black/20'
                          }`}
                        >
                          {m.enabled && <Check size={11} strokeWidth={3} />}
                        </span>
                        <span className="px-1.5 py-0.5 rounded text-[10.5px] bg-indigo-500/12 text-indigo-500 shrink-0">
                          {getMemoryCategoryLabel(m.category, lang)}
                        </span>
                        <span className={`truncate ${m.enabled ? '' : 'line-through opacity-40'}`}>
                          {m.content}
                        </span>
                      </button>

                      <button
                        type="button"
                        onClick={() => void onDeleteMemory(m.id)}
                        className="p-1 rounded-lg text-rose-500 opacity-50 hover:opacity-100 shrink-0 cursor-pointer"
                      >
                        <Trash2 size={13} />
                      </button>
                    </div>
                  ))}
                </div>
              )}
            </div>
          ) : tab === 'skills' ? (
            /* ==================== SKILLS ==================== */
            <div className="flex-1 overflow-y-auto px-6 py-5 space-y-4 text-[13px]">
              <div className="flex items-center justify-between gap-2">
                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    onClick={() => {
                      if (skillFormOpen) {
                        resetSkillForm()
                      } else {
                        setSkillFormOpen(true)
                      }
                    }}
                    className="h-7.5 px-3 rounded-lg bg-indigo-600 hover:bg-indigo-500 text-white text-xs font-medium inline-flex items-center gap-1 transition cursor-pointer"
                  >
                    <Plus size={12.5} />
                    <span>{tr(lang, 'New /Skill', '新建技能')}</span>
                  </button>

                  {skillFeedback && (
                    <span className="text-xs text-indigo-500">{skillFeedback}</span>
                  )}
                </div>

                <div className="flex items-center gap-2.5 text-xs">
                  <button
                    type="button"
                    onClick={() => setImportJsonOpen(!importJsonOpen)}
                    className="opacity-55 hover:opacity-100 inline-flex items-center gap-1 cursor-pointer"
                  >
                    <Upload size={11.5} />
                    <span>{tr(lang, 'Import', '导入')}</span>
                  </button>
                  {customSkills.length > 0 && (
                    <button
                      type="button"
                      onClick={handleExportCustomSkills}
                      className="opacity-55 hover:opacity-100 inline-flex items-center gap-1 cursor-pointer"
                    >
                      <Copy size={11.5} />
                      <span>{tr(lang, 'Export', '导出')}</span>
                    </button>
                  )}
                </div>
              </div>

              {importJsonOpen && (
                <div className={`${groupCardCls} p-3 space-y-2`}>
                  <textarea
                    rows={2}
                    value={importJsonText}
                    onChange={(e) => setImportJsonText(e.target.value)}
                    placeholder='[{"command":"/weekly","label":"Weekly","promptTemplate":"..."}]'
                    className="w-full p-2 rounded-lg border outline-none font-mono text-[11px] bg-transparent border-black/10 dark:border-white/10"
                  />
                  <div className="flex justify-end gap-2 text-xs">
                    <button
                      type="button"
                      onClick={() => setImportJsonOpen(false)}
                      className="px-2.5 py-1 opacity-60 hover:opacity-100 cursor-pointer"
                    >
                      {tr(lang, 'Cancel', '取消')}
                    </button>
                    <button
                      type="button"
                      onClick={() => void handleImportSkillsJson()}
                      className="px-3 py-1 rounded-lg bg-indigo-600 text-white font-medium cursor-pointer"
                    >
                      {tr(lang, 'Import', '导入')}
                    </button>
                  </div>
                </div>
              )}

              {skillFormOpen && (
                <form
                  onSubmit={(e) => void handleSaveSkill(e)}
                  className={`p-3.5 rounded-2xl border space-y-2.5 text-xs ${
                    isDark ? 'bg-white/[0.03] border-white/10' : 'bg-white border-black/8'
                  }`}
                >
                  <div className="flex items-center justify-between gap-2 pb-1">
                    <div className="flex flex-wrap items-center gap-1">
                      <span className="opacity-45 mr-1">{tr(lang, 'Templates:', '模板：')}</span>
                      {skillStarters.map((tpl) => (
                        <button
                          key={tpl.command}
                          type="button"
                          onClick={() => {
                            setSkillIcon(tpl.icon)
                            setSkillCmd(tpl.command)
                            setSkillLabel(tpl.label)
                            setSkillDesc(tpl.description)
                            setSkillScope(tpl.contextScope || 'active')
                            setSkillTemplate(tpl.promptTemplate)
                          }}
                          className={`px-2 py-0.5 rounded-md border text-[11px] transition cursor-pointer ${
                            isDark
                              ? 'border-white/10 hover:bg-white/8'
                              : 'border-black/8 bg-zinc-50 hover:bg-zinc-100'
                          }`}
                        >
                          {tpl.icon} {tpl.label}
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="grid grid-cols-12 gap-2">
                    <select
                      value={skillIcon}
                      onChange={(e) => setSkillIcon(e.target.value)}
                      className={`${selectCls} col-span-2 text-center px-1`}
                    >
                      {SKILL_EMOJI_OPTIONS.map((em) => (
                        <option key={em} value={em}>
                          {em}
                        </option>
                      ))}
                    </select>
                    <input
                      value={skillCmd}
                      onChange={(e) => setSkillCmd(e.target.value)}
                      placeholder="/command"
                      className={`${inputCls} col-span-4 font-mono`}
                    />
                    <input
                      value={skillLabel}
                      onChange={(e) => setSkillLabel(e.target.value)}
                      placeholder={tr(lang, 'Display name', '技能名称')}
                      className={`${inputCls} col-span-6`}
                    />
                  </div>

                  <div className="grid grid-cols-2 gap-2">
                    <input
                      value={skillDesc}
                      onChange={(e) => setSkillDesc(e.target.value)}
                      placeholder={tr(lang, 'Short description (optional)', '一句话说明（可选）')}
                      className={inputCls}
                    />
                    <select
                      value={skillScope}
                      onChange={(e) => setSkillScope(e.target.value as SkillContextScope)}
                      className={selectCls}
                    >
                      <option value="active">{tr(lang, 'Context: Active Tab', '读取当前标签页')}</option>
                      <option value="all-tabs">{tr(lang, 'Context: All Tabs', '读取全部标签页')}</option>
                      <option value="none">{tr(lang, 'Context: None', '不附带页面')}</option>
                    </select>
                  </div>

                  <textarea
                    rows={3}
                    value={skillTemplate}
                    onChange={(e) => setSkillTemplate(e.target.value)}
                    placeholder={tr(
                      lang,
                      'Prompt template (use {{input}} for extra text)…',
                      '输入提示词模板（可用 {{input}} 引用后续输入）…'
                    )}
                    className={`w-full p-2.5 rounded-xl border outline-none leading-relaxed ${
                      isDark ? 'bg-[#17171C] border-white/10' : 'bg-zinc-50 border-black/10'
                    }`}
                  />

                  <div className="flex items-center justify-end gap-2">
                    <button
                      type="button"
                      onClick={resetSkillForm}
                      className="h-7.5 px-3 rounded-lg opacity-60 hover:opacity-100 cursor-pointer"
                    >
                      {tr(lang, 'Cancel', '取消')}
                    </button>
                    <button
                      type="submit"
                      className="h-7.5 px-3.5 rounded-lg bg-indigo-600 text-white font-medium hover:bg-indigo-500 cursor-pointer"
                    >
                      {tr(lang, 'Save', '保存')}
                    </button>
                  </div>
                </form>
              )}

              {customSkills.length > 0 && (
                <div className="space-y-1.5">
                  <div className="px-1 text-[11.5px] font-medium opacity-45">
                    {tr(lang, 'Custom', '自定义')}
                  </div>
                  <div className={groupCardCls}>
                    {customSkills.map((sk) => (
                      <div
                        key={sk.id}
                        className="px-3.5 py-2.5 flex items-center justify-between gap-3"
                      >
                        <div className="flex items-center gap-2 min-w-0">
                          <span>{sk.icon || '✨'}</span>
                          <span className="font-mono font-medium text-indigo-500 text-xs">
                            {sk.command}
                          </span>
                          <span className="truncate opacity-85">{sk.label}</span>
                        </div>
                        <div className="flex items-center gap-1 shrink-0">
                          {onTrySkill && (
                            <button
                              type="button"
                              onClick={() => {
                                onClose()
                                onTrySkill(sk.command)
                              }}
                              className="p-1.5 rounded-lg text-indigo-500 hover:bg-indigo-500/12 cursor-pointer"
                            >
                              <Play size={12.5} />
                            </button>
                          )}
                          <button
                            type="button"
                            onClick={() => loadSkillIntoForm(sk)}
                            className="p-1.5 rounded-lg opacity-55 hover:opacity-100 cursor-pointer"
                          >
                            <Edit3 size={12.5} />
                          </button>
                          <button
                            type="button"
                            onClick={() => void handleDeleteCustomSkill(sk.id)}
                            className="p-1.5 rounded-lg text-rose-500 opacity-55 hover:opacity-100 cursor-pointer"
                          >
                            <Trash2 size={12.5} />
                          </button>
                        </div>
                      </div>
                    ))}
                  </div>
                </div>
              )}

              <div className="space-y-1.5">
                <div className="px-1 text-[11.5px] font-medium opacity-45">
                  {tr(lang, 'Built-in', '内置快捷指令')}
                </div>
                <div className={groupCardCls}>
                  {builtinSkills.map((sk) => (
                    <div
                      key={sk.id}
                      className="px-3.5 py-2 flex items-center justify-between gap-3"
                    >
                      <div className="flex items-center gap-2 min-w-0">
                        <span>{sk.icon}</span>
                        <span className="font-mono font-medium text-indigo-500 text-xs shrink-0">
                          {sk.command}
                        </span>
                        <span className="truncate opacity-65 text-xs">{sk.label}</span>
                      </div>
                      {onTrySkill && (
                        <button
                          type="button"
                          onClick={() => {
                            onClose()
                            onTrySkill(sk.command)
                          }}
                          className="px-2 py-1 rounded-md text-[11px] opacity-60 hover:opacity-100 hover:bg-black/5 dark:hover:bg-white/8 transition shrink-0 cursor-pointer"
                        >
                          {tr(lang, 'Run', '运行')}
                        </button>
                      )}
                    </div>
                  ))}
                </div>
              </div>
            </div>
          ) : (
            /* ==================== ABOUT & UPDATES ==================== */
            <div className="flex-1 overflow-y-auto px-6 py-5 space-y-4 text-[13px]">
              <div className={groupCardCls}>
                <div className="p-4 flex items-center justify-between gap-4">
                  <div className="flex items-center gap-3 min-w-0">
                    <AppIcon size={44} className="shrink-0" />
                    <div className="min-w-0">
                      <div className="flex items-center gap-2">
                        <span className="font-semibold text-[14.5px]">Arko</span>
                        <span className="px-2 py-0.5 rounded-full text-[11px] font-mono bg-indigo-500/14 text-indigo-500 font-medium">
                          v{updateState?.currentVersion || '0.3.1'}
                        </span>
                      </div>
                      <div className="text-xs opacity-55 truncate mt-0.5">
                        {updateState?.status === 'checking'
                          ? tr(lang, 'Checking for updates…', '正在检查更新…')
                          : updateState?.status === 'available'
                            ? tr(lang, `v${updateState.latestVersion} available`, `发现新版本 v${updateState.latestVersion}`)
                            : updateState?.status === 'downloading'
                              ? `${formatBytes(updateState.transferredBytes)} / ${formatBytes(updateState.totalBytes)}`
                              : updateState?.status === 'downloaded'
                                ? tr(lang, `v${updateState.latestVersion} ready to install`, `v${updateState.latestVersion} 已就绪`)
                                : updateState?.status === 'up-to-date'
                                  ? tr(lang, 'Up to date', '已是最新版本')
                                  : updateState?.status === 'error'
                                    ? updateState.error
                                    : tr(lang, 'AI-native Chromium browser', 'AI 原生桌面浏览器')}
                      </div>
                    </div>
                  </div>

                  <div className="flex items-center gap-2 shrink-0">
                    {updateState?.status === 'downloaded' ? (
                      <button
                        type="button"
                        onClick={() => void onInstallUpdate?.()}
                        className="h-8 px-3.5 rounded-lg bg-emerald-600 text-white text-xs font-medium hover:bg-emerald-500 transition cursor-pointer"
                      >
                        {tr(lang, 'Restart to Update', '重启并更新')}
                      </button>
                    ) : updateState?.status === 'available' ? (
                      <button
                        type="button"
                        onClick={() => void onDownloadUpdate?.()}
                        className="h-8 px-3.5 rounded-lg bg-indigo-600 text-white text-xs font-medium hover:bg-indigo-500 transition cursor-pointer"
                      >
                        {tr(lang, `Update v${updateState.latestVersion}`, `更新 v${updateState.latestVersion}`)}
                      </button>
                    ) : (
                      <button
                        type="button"
                        disabled={
                          updateState?.status === 'checking' ||
                          updateState?.status === 'downloading'
                        }
                        onClick={() => void onCheckUpdates?.()}
                        className={`h-8 px-3 rounded-lg border text-xs font-medium inline-flex items-center gap-1.5 transition cursor-pointer disabled:opacity-50 ${
                          isDark
                            ? 'border-white/12 hover:bg-white/8'
                            : 'border-black/10 bg-zinc-50 hover:bg-zinc-100'
                        }`}
                      >
                        <RefreshCw
                          size={12}
                          className={updateState?.status === 'checking' ? 'animate-spin' : ''}
                        />
                        <span>{tr(lang, 'Check Updates', '检查更新')}</span>
                      </button>
                    )}
                  </div>
                </div>

                {updateState?.status === 'downloading' && (
                  <div className="px-4 py-2.5">
                    <div className="w-full h-1.5 rounded-full bg-black/8 dark:bg-white/10 overflow-hidden">
                      <div
                        className="h-full bg-indigo-500 transition-all duration-150"
                        style={{ width: `${updateState.progressPercent || 2}%` }}
                      />
                    </div>
                  </div>
                )}

                <div className="px-4 py-3 flex items-center justify-between gap-4">
                  <span>{tr(lang, 'Check for updates automatically', '自动检查更新')}</span>
                  <ToggleSwitch
                    isDark={isDark}
                    checked={settings.autoCheckUpdates !== false}
                    onChange={(next) => void onUpdateSettings({ autoCheckUpdates: next })}
                  />
                </div>

                <div className="px-4 py-3 flex items-center justify-between gap-4">
                  <div>
                    <div>{tr(lang, 'Open Source & License', '开源仓库与许可')}</div>
                    <div className="text-[11.5px] opacity-45">
                      Apache-2.0 + Commons Clause · {tr(lang, 'Free for non-commercial use', '个人与内部使用免费')}
                    </div>
                  </div>
                  <div className="flex items-center gap-2 shrink-0 text-xs">
                    <button
                      type="button"
                      onClick={() => {
                        onClose()
                        onNavigateInBrowser(GITHUB_REPO_URL)
                      }}
                      className="inline-flex items-center gap-1 opacity-65 hover:opacity-100 cursor-pointer"
                    >
                      <span>GitHub</span>
                      <ExternalLink size={11.5} />
                    </button>
                    <button
                      type="button"
                      onClick={() =>
                        void window.arko.openExternalUrl(
                          updateState?.releaseHtmlUrl || GITHUB_RELEASES_URL
                        )
                      }
                      className="inline-flex items-center gap-1 opacity-65 hover:opacity-100 cursor-pointer"
                    >
                      <span>Releases</span>
                      <ExternalLink size={11.5} />
                    </button>
                  </div>
                </div>
              </div>

              {updateState?.releaseNotes && (
                <div
                  className={`p-3.5 rounded-2xl border max-h-44 overflow-y-auto text-xs ${
                    isDark ? 'bg-white/[0.02] border-white/8' : 'bg-white border-black/7'
                  }`}
                >
                  <div className="text-[11px] font-medium opacity-50 mb-1.5">
                    {updateState.releaseName || tr(lang, 'Release Notes', '更新说明')}
                  </div>
                  <ChatMarkdown
                    content={updateState.releaseNotes}
                    lang={lang}
                    onOpenLink={(u) => void window.arko.openExternalUrl(u)}
                  />
                </div>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  )
}
