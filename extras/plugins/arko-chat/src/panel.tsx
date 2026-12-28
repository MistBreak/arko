import type { ViewContext } from "arko/ui";
import { command as chromeCommand, notify, registerDock, unregister } from "arko/chrome";
import { fired as shortcutFired } from "arko/shortcuts";
import { writeText as writeClipboard } from "arko/clipboard";
import { Favicon, Icon, LiquidGlass, Markdown, TextInput, ToolbarPill } from "arko/widgets";
import {
  activate,
  active,
  activeChanged,
  layout as readTabLayout,
  list as listTabs,
  navigate,
  open,
  restoreLayout,
  updated,
} from "arko/tabs";
import { call } from "arko/browser";
import {
  PROVIDER_META,
  allowsDefaultModel,
  canRefreshModels,
  checkTarget,
  command,
  displayModelLabel,
  effectiveEndpoint,
  explainFailure,
  isLocalServer,
  isOpenCodeProvider,
  modelOptionsFor,
  pageOf,
  pickDefaultProvider,
  proposal,
  providerNeedsSetup,
  providers,
  quickKeyProviders,
  resolveModel,
  resolveTransport,
  sameTab,
  splitThinkTags,
  supportsApiKey,
  supportsCli,
} from "./chat";
import type {
  ActionProposal,
  ApiKeyMap,
  EndpointConfig,
  Message,
  ModelOption,
  Page,
  Provider,
  ProviderEndpointMap,
  ProviderModeMap,
  ProviderState,
  ProviderStatus,
  Snapshot,
  Tab,
  TabGroupPlan,
  TransportMode,
} from "./chat";
import {
  buildPiSystemPrompt,
  extractPiTextToolCalls,
  formatCliPromptFromPiConversation,
  livePageOf,
  runPiAgent,
} from "./pi";
import type {
  LivePageState,
  PiAgentController,
  PiApprovalDecision,
  PiApprovalRequest,
  PiToolStep,
} from "./pi";
import {
  extractPageContent,
  importLocalEndpoint,
  loadApiKeys,
  loadPrefs,
  loadSessions,
  prepareDshPatch,
  probeLocal,
  refreshProviderModels,
  run,
  runPiHttpTurn,
  savePrefs,
  saveProviderApiKey,
  saveSessions,
} from "./run";
import type { SavedSession, StreamPartial } from "./run";

type Turn = Message & {
  pages?: Array<{ title: string; url: string }>;
  provider?: string;
  model?: string;
  harness?: string;
  steps?: PiToolStep[];
};
type StreamingState = StreamPartial & { steps?: PiToolStep[] };
type PendingApprovalState = {
  request: PiApprovalRequest;
  resolve: (decision: PiApprovalDecision) => void;
};
type MenuKind = "provider" | "model" | "tabs" | "history" | null;

let handle = 0,
  changing = false;
let generation = 0;
let current: (PiAgentController & { result: Promise<unknown> }) | { result: Promise<unknown>; stop: () => void; steer?: (msg: string) => void } | undefined;
const watchers = new Map<number, (shown: boolean) => void>();
const newChatListeners = new Set<() => void>();
let globalListenersWired = false;

const GROUP_COLORS = ["blue", "purple", "green", "orange", "cyan", "pink", "yellow"] as const;
const headerIconButton =
  "flex items-center justify-center size-7 rounded-full hover:bg-surface-hover active:bg-selected cursor-pointer";
const starterPill =
  "flex flex-row items-center justify-between gap-2.5 w-full h-9 px-3.5 rounded-xl bg-surface/85 hover:bg-surface-hover active:bg-selected border border-border/60 hover:border-border shadow-2xs text-[12.5px] text-foreground cursor-pointer";
const describe = (error: unknown) => (error instanceof Error ? error.message : String(error));

function isWebTab(tab: Tab | null | undefined): tab is Tab {
  return Boolean(tab && !tab.private && /^https?:\/\//i.test(tab.url));
}

function hostOf(url: string) {
  const part = url.split("/")[2] || "";
  return (part.split("@").pop() || "").replace(/^www\./i, "");
}

function maskKey(key: string): string {
  const trimmed = key.trim();
  if (!trimmed) return "";
  if (trimmed.length <= 8) return "••••••••";
  return trimmed.slice(0, 5) + "••••" + trimmed.slice(-4);
}

function makeSessionId(): string {
  return "s_" + Date.now().toString(36) + "_" + Math.random().toString(36).slice(2, 7);
}

function formatTime(ts: number): string {
  const diffMin = Math.max(0, Math.floor((Date.now() - ts) / 60000));
  if (diffMin < 1) return "刚刚";
  if (diffMin < 60) return `${diffMin} 分钟前`;
  const diffHr = Math.floor(diffMin / 60);
  if (diffHr < 24) return `${diffHr} 小时前`;
  return `${Math.floor(diffHr / 24)} 天前`;
}

function dotClass(state?: ProviderState) {
  if (state === "ready") return "size-1.5 rounded-full bg-success shrink-0";
  if (state === "installed") return "size-1.5 rounded-full bg-accent shrink-0";
  if (state === "auth" || state === "setup") return "size-1.5 rounded-full bg-warning shrink-0";
  return "size-1.5 rounded-full bg-muted/50 shrink-0";
}

function badgeClass(state?: ProviderState) {
  if (state === "ready") return "text-[11px] font-medium text-success";
  if (state === "installed") return "text-[11px] font-medium text-accent";
  if (state === "auth" || state === "setup") return "text-[11px] font-medium text-warning";
  return "text-[11px] text-muted";
}

function modelPlaceholder(provider: Provider, transport: "http" | "cli") {
  if (transport === "cli" && isOpenCodeProvider(provider)) {
    return "输入 服务商/模型（如 moonshotai-cn/kimi-k3.1-pro）…";
  }
  if (provider === "Ollama") return "输入本地模型名（如 qwen3.8:8b）…";
  if (provider === "LM Studio") return "输入 LM Studio 已加载模型 ID…";
  if (provider === "OpenRouter" || provider === "SiliconFlow") {
    return "输入模型 ID（如 deepseek-ai/DeepSeek-V4.1-Flash）…";
  }
  return "输入或搜索自定义模型 ID…";
}

function proposalMeta(item: ActionProposal) {
  if (item.groups && item.groups.length > 0) {
    return {
      icon: "Folder",
      heading: "建议智能整理标签页",
      target: item.groups.map((g) => `${g.title} (${g.tabIds.length})`).join(" · "),
    };
  }
  if (item.row) {
    return { icon: "Wand", heading: "建议页面点击", target: item.row.name };
  }
  if (item.label.startsWith("Google 搜索 · ")) {
    return {
      icon: "Search",
      heading: "建议网页搜索",
      target: item.label.slice("Google 搜索 · ".length),
    };
  }
  return {
    icon: "Globe",
    heading: "建议打开网页",
    target: item.url || item.label,
  };
}

function sync(shown: boolean) {
  for (const notifyView of watchers.values()) notifyView(shown);
}

async function openDock() {
  if (handle || changing) return;
  changing = true;
  try {
    handle = await registerDock({
      id: "arko-chat.right",
      title: "Arko Chat",
      edge: "right",
      header: false,
      view: "src/panel.tsx",
    });
    sync(handle !== 0);
  } catch (error) {
    void notify("Arko Chat", describe(error));
  } finally {
    changing = false;
  }
}

async function toggle() {
  if (changing) return;
  changing = true;
  try {
    if (handle) {
      generation++;
      current?.stop();
      await unregister(handle);
      handle = 0;
    } else {
      handle = await registerDock({
        id: "arko-chat.right",
        title: "Arko Chat",
        edge: "right",
        header: false,
        view: "src/panel.tsx",
      });
    }
    sync(handle !== 0);
  } catch (error) {
    void notify("Arko Chat", describe(error));
  } finally {
    changing = false;
  }
}

function handleCommand(cmdId: string) {
  if (cmdId === "arko-chat.toggle") {
    void toggle();
  } else if (cmdId === "arko-chat.new") {
    void openDock().then(() => {
      for (const listener of newChatListeners) listener();
    });
  }
}

function ensureGlobalCommands() {
  if (globalListenersWired) return;
  globalListenersWired = true;
  chromeCommand?.on?.((ev: { id?: string; command?: string }) => {
    const id = ev?.id || ev?.command || "";
    if (id) handleCommand(id);
  });
  shortcutFired?.on?.((ev: { command?: string }) => {
    if (ev?.command) handleCommand(ev.command);
  });
}

ensureGlobalCommands();

export function Toolbar(_props?: {}, cx?: ViewContext<{}>) {
  const [shown, setShown] = cx ? cx.useState(() => handle !== 0) : [handle !== 0, undefined];
  if (cx && setShown) {
    if (watchers.size >= 32 && !watchers.has(cx.viewId)) {
      const oldest = watchers.keys().next().value;
      if (oldest !== undefined) watchers.delete(oldest);
    }
    watchers.set(cx.viewId, setShown);
  }
  return <ToolbarPill icon="Sparkles" label="Chat" active={shown} onClick={() => void toggle()} />;
}

async function captureTab(tab: Tab, includeCdp = true): Promise<Page> {
  if (tab.private || !/^https?:\/\//i.test(tab.url)) throw Error("请选择普通 HTTP(S) 网页标签");
  const [snapshot, extracted] = await Promise.all([
    call("tabs.snapshot", {
      tab: tab.id,
      maxRefs: 180,
      maxTextBytes: 20000,
      wholePage: true,
    }) as Promise<Snapshot>,
    includeCdp ? extractPageContent(tab.id) : Promise.resolve(undefined),
  ]);
  return pageOf(tab, snapshot, extracted);
}

async function captureLivePage(
  tab: Tab,
  options?: { includeOffscreen?: boolean; includeExcerpt?: boolean },
): Promise<LivePageState> {
  if (tab.private || !/^https?:\/\//i.test(tab.url)) throw Error("请选择普通 HTTP(S) 网页标签");
  const includeOffscreen = Boolean(options?.includeOffscreen);
  const includeExcerpt = options?.includeExcerpt !== false;
  const [snapshot, extracted] = await Promise.all([
    call("tabs.snapshot", {
      tab: tab.id,
      maxRefs: 180,
      maxTextBytes: 24000,
      wholePage: includeOffscreen,
    }) as Promise<Snapshot & { snapshotGen?: number; modal?: unknown }>,
    includeExcerpt ? extractPageContent(tab.id) : Promise.resolve(undefined),
  ]);
  return livePageOf(tab, snapshot, extracted, includeOffscreen);
}

function stepStatusIcon(status: PiToolStep["status"]): { name: string; color: string } {
  if (status === "done") return { name: "Check", color: "success" };
  if (status === "waiting") return { name: "ExclamationCircleFill", color: "warning" };
  if (status === "error") return { name: "ExclamationCircleFill", color: "danger" };
  if (status === "skipped") return { name: "XMark", color: "muted" };
  return { name: "Sparkles", color: "accent" };
}

function applyTabGroups(groups: TabGroupPlan[], windowId?: string, profile?: string) {
  if (typeof readTabLayout !== "function" || typeof restoreLayout !== "function") {
    throw Error("当前版本暂不支持自动分组");
  }
  const currentLayout = readTabLayout({ windowId, profile }) as Record<string, any>;
  const existingTabs: Array<Record<string, any>> = Array.isArray(currentLayout?.tabs)
    ? currentLayout.tabs
    : [];
  const existingGroups: Array<Record<string, any>> = Array.isArray(currentLayout?.groups)
    ? currentLayout.groups
    : [];
  const tabGroupAssign = new Map<string, string>();
  const createdGroups = groups.map((plan, idx) => {
    const gid = `ai-group-${Date.now().toString(36)}-${idx + 1}`;
    for (const tid of plan.tabIds) tabGroupAssign.set(tid, gid);
    return {
      id: gid,
      title: plan.title,
      color: GROUP_COLORS[idx % GROUP_COLORS.length],
      icon: null,
      collapsed: false,
      pinned: false,
      parentId: null,
    };
  });
  const pinnedTabs = existingTabs.filter((t) => Boolean(t.pinKind));
  const unpinnedTabs = existingTabs
    .filter((t) => !t.pinKind)
    .map((t) => {
      const assigned = tabGroupAssign.get(String(t.id));
      return assigned ? { ...t, groupId: assigned } : t;
    });
  restoreLayout({
    ...currentLayout,
    closeOthers: true,
    tabs: [...pinnedTabs, ...unpinnedTabs],
    groups: [...existingGroups, ...createdGroups],
  });
}

export default function Chat(_props: {}, cx: ViewContext<{}>) {
  const [provider, select] = cx.useState<Provider>("Claude");
  const [statuses, setStatuses] = cx.useState<Partial<Record<Provider, ProviderStatus>>>({});
  const [menu, show] = cx.useState<MenuKind>(null);
  const [models, setModels] = cx.useState<Record<string, string>>({});
  const [discovered, setDiscovered] = cx.useState<Record<string, ModelOption[]>>({});
  const [apiKeys, setApiKeys] = cx.useState<ApiKeyMap>({});
  const [keyDraft, setKeyDraft] = cx.useState("");
  const [revealKey, setRevealKey] = cx.useState(false);
  const [showAdvancedUrl, setShowAdvancedUrl] = cx.useState(false);
  const [endpoints, setEndpoints] = cx.useState<ProviderEndpointMap>({});
  const [modes, setModes] = cx.useState<ProviderModeMap>({});
  const [customConfig, setCustomConfig] = cx.useState<EndpointConfig>({
    baseUrl: "",
    model: "",
    anthropic: false,
  });
  const [editingKey, setEditingKey] = cx.useState(false);
  const [refreshingModels, setRefreshingModels] = cx.useState(false);

  const [sessionId, setSessionId] = cx.useState<string>(() => makeSessionId());
  const [sessions, setSessions] = cx.useState<SavedSession[]>([]);
  const [messages, setMessages] = cx.useState<Turn[]>([]);
  const [streamingTurn, setStreamingTurn] = cx.useState<StreamingState | null>(null);
  const [expandedThinking, setExpandedThinking] = cx.useState<Record<number, boolean>>({});
  const [copiedIdx, setCopiedIdx] = cx.useState<number | null>(null);

  const [draft, edit] = cx.useState("");
  const [liveTab, setLiveTab] = cx.useState<Tab | null>(() => active());
  const [followPage, setFollowPage] = cx.useState(true);
  const [extraTabs, setExtraTabs] = cx.useState<Tab[]>([]);
  const [windowTabs, setWindowTabs] = cx.useState<Tab[]>([]);
  const [pending, propose] = cx.useState<ActionProposal | undefined>(undefined);
  const [pendingApproval, setPendingApproval] = cx.useState<PendingApprovalState | undefined>(undefined);
  const [status, report] = cx.useState("");
  const [busy, wait] = cx.useState(false);

  const lock = cx.useRef(false);
  const origin = cx.useRef<Tab | null>(null);
  const wired = cx.useRef(false);
  const streamThrottle = cx.useRef<number>(0);

  const customApi = provider === "自定义 API";
  const localServer = isLocalServer(provider);
  const providerInfo = statuses[provider];
  const currentMode: TransportMode = modes[provider] || "auto";
  const endpoint = effectiveEndpoint(provider, apiKeys, endpoints, customConfig);
  const hasSavedKey = Boolean(apiKeys[provider]?.trim());
  const transport = resolveTransport(provider, providerInfo, hasSavedKey, currentMode);
  const providerDiscovered = discovered[provider];
  const modelOptions = modelOptionsFor(provider, providerInfo, providerDiscovered, transport);
  const model = resolveModel(provider, models, providerInfo, customConfig, providerDiscovered, transport);
  const activeModelLabel = displayModelLabel(provider, model, modelOptions, providerInfo, transport);
  const webTab = isWebTab(liveTab) ? liveTab : null;
  const needsSetup = providerNeedsSetup(
    provider,
    providerInfo,
    apiKeys,
    endpoints,
    customConfig,
    currentMode,
  );
  const showSetupCard = editingKey || (needsSetup && supportsApiKey(provider));
  const hasBlockingApproval = Boolean(pending || pendingApproval);
  const canSteer = Boolean(busy && !hasBlockingApproval && draft.trim() && current?.steer);
  const canSend = (Boolean(draft.trim()) && !busy && !hasBlockingApproval) || canSteer;
  const activeHarnessName =
    transport === "cli" ? PROVIDER_META[provider].cliProgram || "cli" : "Pi";
  const fallback = providers.find((item) => item !== provider && statuses[item]?.state === "ready");
  const refreshable = canRefreshModels(provider, transport, endpoint);

  const attachedTabs: Tab[] = [];
  if (followPage && webTab) attachedTabs.push(webTab);
  for (const t of extraTabs) {
    if (isWebTab(t) && !attachedTabs.some((a) => a.id === t.id)) {
      attachedTabs.push(t);
    }
  }

  async function refreshStatuses(
    nextCustom = customConfig,
    nextKeys = apiKeys,
    nextEndpoints = endpoints,
    nextModes = modes,
    savedProvider?: Provider,
    currentModels = models,
  ) {
    try {
      const found = await probeLocal(nextCustom, nextKeys, nextEndpoints, nextModes);
      setStatuses(found);
      if (savedProvider !== undefined || !statuses[provider]) {
        const chosen = pickDefaultProvider(found, savedProvider);
        select(chosen);
        setKeyDraft(nextKeys[chosen] || "");
      }
      let patched: Record<string, string> | undefined;
      for (const local of ["Ollama", "LM Studio"] as const) {
        const first = found[local]?.models?.[0];
        if (first && !currentModels[local]) {
          patched = { ...(patched || currentModels), [local]: first };
        }
      }
      if (patched) setModels(patched);
    } catch {}
  }

  function persist(
    nextProvider = provider,
    nextModels = models,
    nextCustom = customConfig,
    nextDiscovered = discovered,
    nextEndpoints = endpoints,
    nextModes = modes,
    nextFollow = followPage,
  ) {
    void savePrefs({
      provider: nextProvider,
      models: nextModels,
      discovered: nextDiscovered,
      custom: nextCustom,
      endpoints: nextEndpoints,
      modes: nextModes,
      followPage: nextFollow,
    });
  }

  function recordSession(nextTurns: Turn[], usedProvider = provider, usedModel = model) {
    if (!nextTurns.length) return;
    const firstUser = nextTurns.find((t) => t.role === "user")?.text || "新对话";
    const title = firstUser.replace(/\s+/g, " ").trim().slice(0, 42) || "新对话";
    const entry: SavedSession = {
      id: sessionId,
      title,
      updatedAt: Date.now(),
      provider: usedProvider,
      model: usedModel,
      turns: nextTurns,
    };
    const updatedList = [entry, ...sessions.filter((s) => s.id !== sessionId)].slice(0, 20);
    setSessions(updatedList);
    void saveSessions(updatedList);
  }

  function startNewChat() {
    if (lock.current) {
      generation++;
      current?.stop();
    }
    setSessionId(makeSessionId());
    setMessages([]);
    setStreamingTurn(null);
    setExpandedThinking({});
    setExtraTabs([]);
    propose(undefined);
    if (pendingApproval) {
      pendingApproval.resolve("abort");
      setPendingApproval(undefined);
    }
    report("");
    edit("");
    show(null);
  }

  if (!wired.current) {
    wired.current = true;
    newChatListeners.add(startNewChat);
    activeChanged?.on?.((next: Tab | null) => {
      setLiveTab(next);
    });
    updated?.on?.((next: Tab | null) => {
      setLiveTab((prev) => (prev && next && prev.id === next.id ? next : prev));
      setExtraTabs((prev) =>
        prev.map((item) => (next && item.id === next.id ? next : item)).filter((item) => isWebTab(item)),
      );
    });
    void Promise.resolve()
      .then(async () => {
        const [prefs, loadedKeys, savedSessions] = await Promise.all([
          loadPrefs(),
          loadApiKeys(),
          loadSessions(),
        ]);
        const loadedModels = prefs.models || {};
        const loadedDiscovered = prefs.discovered || {};
        const loadedCustom = prefs.custom || { baseUrl: "", model: "", anthropic: false };
        const loadedEndpoints = prefs.endpoints || {};
        const loadedModes = prefs.modes || {};
        setApiKeys(loadedKeys);
        if (prefs.models) setModels(loadedModels);
        if (prefs.discovered) setDiscovered(loadedDiscovered);
        if (prefs.custom) setCustomConfig(loadedCustom);
        if (prefs.endpoints) setEndpoints(loadedEndpoints);
        if (prefs.modes) setModes(loadedModes);
        if (typeof prefs.followPage === "boolean") setFollowPage(prefs.followPage);
        if (savedSessions.length > 0) {
          setSessions(savedSessions);
        }
        await refreshStatuses(
          loadedCustom,
          loadedKeys,
          loadedEndpoints,
          loadedModes,
          prefs.provider,
          loadedModels,
        );
      })
      .catch(() => {});
  }

  function switchProvider(next: Provider) {
    if (busy) return;
    select(next);
    setKeyDraft(apiKeys[next] || "");
    setRevealKey(false);
    setShowAdvancedUrl(Boolean(endpoints[next]?.baseUrl));
    show(null);
    report("");
    const nextNeedsKey = providerNeedsSetup(
      next,
      statuses[next],
      apiKeys,
      endpoints,
      customConfig,
      modes[next] || "auto",
    );
    setEditingKey(nextNeedsKey && supportsApiKey(next));
    persist(next);
  }

  function switchTransportMode(nextMode: TransportMode) {
    if (busy) return;
    const nextModes = { ...modes, [provider]: nextMode };
    setModes(nextModes);
    persist(provider, models, customConfig, discovered, endpoints, nextModes);
    void refreshStatuses(customConfig, apiKeys, endpoints, nextModes);
  }

  function updateModel(value: string) {
    if (busy) return;
    if (customApi) {
      const nextCustom = { ...customConfig, model: value };
      const nextModels = { ...models, [provider]: value };
      setCustomConfig(nextCustom);
      setModels(nextModels);
      persist(provider, nextModels, nextCustom);
      void refreshStatuses(nextCustom, apiKeys, endpoints, modes);
      return;
    }
    const key = transport === "cli" ? `${provider}:cli` : provider;
    const nextModels = { ...models, [key]: value, [provider]: value };
    setModels(nextModels);
    persist(provider, nextModels);
  }

  function chooseModel(value: string) {
    updateModel(value);
    show(null);
  }

  async function commitApiKey(rawKey?: string) {
    const val = (rawKey ?? keyDraft).trim();
    if (/[\r\n]/.test(val)) {
      report("API Key 不能包含换行符");
      return;
    }
    const nextKeys: ApiKeyMap = { ...apiKeys };
    if (val) nextKeys[provider] = val;
    else delete nextKeys[provider];
    setApiKeys(nextKeys);
    setKeyDraft(val);
    await saveProviderApiKey(provider, val);
    const nextModes: ProviderModeMap = val
      ? { ...modes, [provider]: "api" }
      : { ...modes, [provider]: "auto" };
    setModes(nextModes);
    persist(provider, models, customConfig, discovered, endpoints, nextModes);
    await refreshStatuses(customConfig, nextKeys, endpoints, nextModes);
    if (val && (!customApi || customConfig.baseUrl.trim())) {
      setEditingKey(false);
      report("");
    }
  }

  function updateProviderBaseUrl(url: string) {
    if (customApi) {
      const nextCustom = { ...customConfig, baseUrl: url };
      setCustomConfig(nextCustom);
      persist(provider, models, nextCustom);
      void refreshStatuses(nextCustom, apiKeys, endpoints, modes);
      return;
    }
    const nextEndpoints: ProviderEndpointMap = {
      ...endpoints,
      [provider]: { ...endpoints[provider], baseUrl: url },
    };
    setEndpoints(nextEndpoints);
    persist(provider, models, customConfig, discovered, nextEndpoints);
    void refreshStatuses(customConfig, apiKeys, nextEndpoints, modes);
  }

  async function refreshModelsList() {
    if (busy || refreshingModels) return;
    setRefreshingModels(true);
    report("");
    try {
      const list = await refreshProviderModels(provider, providerInfo?.bin, endpoint, transport);
      await refreshStatuses();
      if (list.length) {
        const nextDiscovered = { ...discovered, [provider]: list };
        setDiscovered(nextDiscovered);
        const firstId = list[0]?.id || "";
        if (!allowsDefaultModel(provider, transport) && !model && firstId) {
          updateModel(firstId);
        }
        persist(provider, models, customConfig, nextDiscovered);
      }
    } catch (error) {
      report(explainFailure(provider, describe(error)).message);
    } finally {
      setRefreshingModels(false);
    }
  }

  async function importConfig() {
    if (busy) return;
    const found = await importLocalEndpoint();
    if (!found) {
      report("未检测到 ~/.claude/settings.json、~/.codex/auth.json 或 OpenCode 中的 API Key 配置");
      return;
    }
    report("");
    const targetProvider = found.provider;
    select(targetProvider);
    const nextKeys = { ...apiKeys };
    if (found.config.apiKey) {
      nextKeys[targetProvider] = found.config.apiKey;
      setKeyDraft(found.config.apiKey);
      await saveProviderApiKey(targetProvider, found.config.apiKey);
    }
    setApiKeys(nextKeys);
    const nextEndpoints: ProviderEndpointMap = {
      ...endpoints,
      [targetProvider]: {
        baseUrl: found.config.baseUrl,
        anthropic: found.config.anthropic,
      },
    };
    setEndpoints(nextEndpoints);
    const nextModels = found.config.model
      ? { ...models, [targetProvider]: found.config.model }
      : models;
    setModels(nextModels);
    setEditingKey(false);
    persist(targetProvider, nextModels, customConfig, discovered, nextEndpoints);
    await refreshStatuses(customConfig, nextKeys, nextEndpoints, modes);
  }

  async function perform(task: () => Promise<void>) {
    if (lock.current) return;
    lock.current = true;
    wait(true);
    report("");
    show(null);
    try {
      await task();
    } catch (error) {
      const explained = explainFailure(provider, describe(error));
      report(explained.message);
    } finally {
      lock.current = false;
      wait(false);
      setStreamingTurn(null);
    }
  }

  function openTabPicker() {
    if (busy) return;
    if (menu === "tabs") {
      show(null);
      return;
    }
    try {
      const current = active();
      const all = (typeof listTabs === "function" ? listTabs() : []) as Tab[];
      const candidates = all.filter(
        (t) => isWebTab(t) && (!current || t.windowId === current.windowId),
      );
      setWindowTabs(candidates);
    } catch {
      setWindowTabs(webTab ? [webTab] : []);
    }
    show("tabs");
  }

  function toggleExtraTab(target: Tab) {
    if (webTab && target.id === webTab.id) {
      const nextFollow = !followPage;
      setFollowPage(nextFollow);
      persist(provider, models, customConfig, discovered, endpoints, modes, nextFollow);
      return;
    }
    setExtraTabs((prev) =>
      prev.some((t) => t.id === target.id)
        ? prev.filter((t) => t.id !== target.id)
        : [...prev.slice(-3), target],
    );
  }

  function toggleFollowCurrent() {
    if (busy) return;
    const nextFollow = !followPage;
    setFollowPage(nextFollow);
    persist(provider, models, customConfig, discovered, endpoints, modes, nextFollow);
  }

  function sendPrompt(value: string, options?: { forceCurrentPage?: boolean; includeWindowTabs?: boolean; baseTurns?: Turn[] }) {
    const text = value.trim();
    if (!text || pending || pendingApproval) return;
    if (busy && current?.steer) {
      current.steer(text);
      edit("");
      return;
    }
    if (busy) return;
    if (text.length > 6000) return report("请将单次提问控制在 6000 字以内");
    if (editingKey && keyDraft.trim() && keyDraft.trim() !== (apiKeys[provider] || "")) {
      void commitApiKey(keyDraft).then(() => sendPrompt(text, options));
      return;
    }
    if (needsSetup) {
      if (supportsApiKey(provider)) {
        setEditingKey(true);
        report(`请先在上方填入 ${provider} 的 API Key（或切换至本机已就绪 Client）`);
      } else {
        report(providerInfo?.hint || `${provider} 尚未就绪，请检查配置或切换其他 AI 服务`);
      }
      return;
    }

    void perform(async () => {
      const token = generation;
      const tab = active();
      if (tab?.private) throw Error("隐私窗口不支持发送 AI 请求，请切换到普通窗口");

      const tabsToCapture: Tab[] = [];
      if ((options?.forceCurrentPage || followPage) && isWebTab(tab)) {
        tabsToCapture.push(tab);
      }
      for (const extra of extraTabs) {
        if (isWebTab(extra) && !tabsToCapture.some((t) => t.id === extra.id)) {
          tabsToCapture.push(extra);
        }
      }

      const capturedPages: Page[] = [];
      let initialLivePage: LivePageState | undefined;
      for (let i = 0; i < tabsToCapture.length; i++) {
        try {
          if (i === 0) {
            const [captured, live] = await Promise.all([
              captureTab(tabsToCapture[i], true),
              captureLivePage(tabsToCapture[i], { includeOffscreen: false, includeExcerpt: true }),
            ]);
            capturedPages.push(captured);
            initialLivePage = live;
          } else {
            const captured = await captureTab(tabsToCapture[i], true);
            capturedPages.push(captured);
          }
        } catch {}
      }

      let candidateOpenTabs: Tab[] | undefined;
      try {
        const listed = (typeof listTabs === "function" ? listTabs() : []) as Tab[];
        const filtered = listed.filter(
          (t) => isWebTab(t) && (!tab || t.windowId === tab.windowId),
        );
        if (options?.includeWindowTabs || filtered.length > 0) {
          candidateOpenTabs = filtered;
        }
      } catch {}

      if (token !== generation) throw Error("已停止");
      origin.current = tab;

      const priorTurns = options?.baseTurns ?? messages;
      const userTurn: Turn = capturedPages.length
        ? {
            role: "user",
            text,
            pages: capturedPages.map((p) => ({ title: p.tab.title, url: p.tab.url })),
          }
        : { role: "user", text };
      const next: Turn[] = [...priorTurns.slice(-36), userTurn];
      const history: Message[] = next.map((item) => ({ role: item.role, text: item.text }));

      if (current) throw Error("请等待当前回复完成");

      let lastStepsHash = "";
      const onAgentUpdate = (snap: { text: string; reasoning?: string; steps: PiToolStep[] }) => {
        const now = Date.now();
        const stepsHash = snap.steps.map((s) => `${s.id}:${s.status}`).join("|");
        if (stepsHash === lastStepsHash && now - streamThrottle.current < 36) return;
        lastStepsHash = stepsHash;
        streamThrottle.current = now;
        setStreamingTurn({
          text: snap.text,
          reasoning: snap.reasoning,
          steps: snap.steps,
        });
      };

      const browserDriver = {
        getActiveTab: () => active(),
        listWindowTabs: (winId?: string) => {
          try {
            const all = (typeof listTabs === "function" ? listTabs() : []) as Tab[];
            return all.filter((t) => isWebTab(t) && (!winId || t.windowId === winId));
          } catch {
            return [];
          }
        },
        inspectTab: (targetTab: Tab, opts?: { includeOffscreen?: boolean; includeExcerpt?: boolean }) =>
          captureLivePage(targetTab, opts),
        actOnTab: async (tabId: string, params: Record<string, any>) =>
          (await call("tabs.act", { tab: tabId, ...params })) as Record<string, any>,
        scrollTab: async (tabId: string, deltaY: number) => {
          await call("tabs.input", {
            tab: tabId,
            action: "wheel",
            x: 420,
            y: 360,
            deltaX: 0,
            deltaY,
          });
        },
        waitTabSettled: async (tabId: string, timeoutMs = 1500) => {
          await call("tabs.waitSettled", { tab: tabId, timeoutMs }).catch(() => {});
        },
        openTabUrl: async (
          url: string,
          opts: { windowId: string; profile: string; inCurrentTab?: boolean; tabId?: string },
        ) => {
          if (opts.inCurrentTab && opts.tabId) {
            if (typeof navigate === "function") {
              await navigate(opts.tabId, url);
            } else {
              await call("tabs.act", { tab: opts.tabId, action: "navigate", url, settle: true });
            }
            return active();
          }
          const created = (await open(url, { windowId: opts.windowId, profile: opts.profile })) as unknown;
          if (!created) throw Error("无法打开新标签页");
          if (typeof created === "object" && created !== null && "id" in (created as Record<string, any>)) {
            return created as Tab;
          }
          return active();
        },
        activateTab: async (tabId: string) => {
          if (typeof activate === "function") {
            await activate(tabId);
          }
        },
        organizeWindowTabs: (groups: TabGroupPlan[], windowId?: string, profile?: string) => {
          applyTabGroups(groups, windowId, profile);
        },
      };

      edit("");
      if (editingKey) setEditingKey(false);
      setMessages(next);
      setStreamingTurn({ text: "", steps: [] });

      try {
        const dshPatch =
          transport === "cli" && provider === "DeepSeek" && model ? await prepareDshPatch(model) : undefined;
        const agent = runPiAgent({
          initialPages: capturedPages,
          initialLivePage,
          openTabs: candidateOpenTabs,
          history,
          driver: browserDriver,
          onUpdate: onAgentUpdate,
          requestApproval: (req) =>
            new Promise<PiApprovalDecision>((resolve) => {
              setPendingApproval({
                request: req,
                resolve: (decision) => {
                  setPendingApproval(undefined);
                  resolve(decision);
                },
              });
            }),
          runModelTurn: (conversation, systemPrompt, useNativeTools, onPartial) => {
            if (transport === "http") {
              return runPiHttpTurn(
                provider,
                model,
                conversation,
                endpoint,
                systemPrompt,
                useNativeTools,
                onPartial,
              );
            }
            const cliSystem = buildPiSystemPrompt(
              capturedPages,
              initialLivePage,
              candidateOpenTabs,
              false,
            );
            const cliPrompt = formatCliPromptFromPiConversation(
              useNativeTools ? cliSystem : systemPrompt,
              conversation,
            );
            const task = run(
              command(provider as any, model, cliPrompt, dshPatch),
              providerInfo?.bin,
              180000,
              onPartial,
            );
            return {
              stop: task.stop,
              result: task.result.then((rawOut) => {
                const split = splitThinkTags(rawOut);
                const extracted = extractPiTextToolCalls(split.text);
                return {
                  text: extracted.cleanText,
                  reasoning: split.reasoning || undefined,
                  toolCalls: extracted.toolCalls,
                };
              }),
            };
          },
        });
        current = agent;
        const out = await agent.result;

        const primaryPage = capturedPages[0];
        const fallbackProposal = !out.steps.length
          ? proposal(out.text, primaryPage, candidateOpenTabs)
          : undefined;
        if (fallbackProposal) propose(fallbackProposal);

        const completed: Turn[] = [
          ...next,
          {
            role: "assistant",
            text: out.text,
            reasoning: out.reasoning,
            steps: out.steps.length ? out.steps : undefined,
            provider,
            model: activeModelLabel,
            harness: activeHarnessName,
          },
        ];
        setMessages(completed);
        recordSession(completed, provider, activeModelLabel);
      } catch (error) {
        setPendingApproval(undefined);
        if (describe(error) === "已停止") {
          const partialText = streamingTurn?.text?.trim();
          const partialSteps = streamingTurn?.steps?.length ? streamingTurn.steps : undefined;
          if (partialText || partialSteps) {
            const partialCompleted: Turn[] = [
              ...next,
              {
                role: "assistant",
                text: (partialText ? partialText + "\n\n" : "") + "*(已停止)*",
                reasoning: streamingTurn?.reasoning,
                steps: partialSteps,
                provider,
                model: activeModelLabel,
                harness: activeHarnessName,
              },
            ];
            setMessages(partialCompleted);
            recordSession(partialCompleted, provider, activeModelLabel);
            return;
          }
        }
        setMessages(priorTurns);
        edit(text);
        throw error;
      } finally {
        current = undefined;
      }
    });
  }

  function regenerateLast() {
    if (busy || pending || pendingApproval || !messages.length) return;
    let lastUserIdx = -1;
    for (let i = messages.length - 1; i >= 0; i--) {
      if (messages[i].role === "user") {
        lastUserIdx = i;
        break;
      }
    }
    if (lastUserIdx === -1) return;
    const targetPrompt = messages[lastUserIdx].text;
    const baseTurns = messages.slice(0, lastUserIdx);
    sendPrompt(targetPrompt, { baseTurns });
  }

  async function copyTurn(idx: number, text: string) {
    try {
      await writeClipboard(text);
      setCopiedIdx(idx);
      setTimeout(() => {
        setCopiedIdx((prev) => (prev === idx ? null : prev));
      }, 1600);
    } catch {}
  }

  function confirm() {
    if (pendingApproval) {
      pendingApproval.resolve("approve");
      return;
    }
    if (!pending) return;
    void perform(async () => {
      const action = pending;
      propose(undefined);
      const tab = origin.current || active();
      if (action.groups && action.groups.length > 0) {
        applyTabGroups(action.groups, action.windowId || tab?.windowId, action.profile || tab?.profile);
      } else if (action.url) {
        if (!tab) throw Error("未找到当前窗口");
        if (!(await open(action.url, { windowId: tab.windowId, profile: tab.profile })))
          throw Error("无法打开新标签页");
      } else if (action.page && action.row) {
        if (!tab || !sameTab(tab, active())) throw Error("当前标签页已变化，操作已取消");
        const { page, row } = action;
        checkTarget(page, row, await captureTab(page.tab, false));
        const result = (await call("tabs.click", { tab: page.tab.id, ref: row.ref })) as { clicked: boolean };
        if (!result.clicked) throw Error("页面元素无法安全点击");
      } else {
        throw Error("未知操作");
      }
      const appended: Turn[] = [
        ...messages,
        { role: "assistant", text: "已执行 · **" + action.label + "**", provider },
      ];
      setMessages(appended);
      recordSession(appended, provider, activeModelLabel);
    });
  }

  const meta = pendingApproval
    ? {
        icon: pendingApproval.request.icon,
        heading: pendingApproval.request.heading,
        target: pendingApproval.request.target,
        reason: pendingApproval.request.reason,
        inLoop: true,
      }
    : pending
      ? { ...proposalMeta(pending), reason: "", inLoop: false }
      : null;
  const dualCapable = supportsApiKey(provider) && supportsCli(provider);
  const customBaseValue = customApi
    ? customConfig.baseUrl
    : endpoints[provider]?.baseUrl || "";

  return (
    <div class="relative flex flex-col size-full bg-background text-foreground">
      <div class="flex flex-row items-center justify-between gap-1 shrink-0 h-[42px] pl-2.5 pr-1.5 bg-surface/30 border-b border-border/45">
        <div class="flex flex-row items-center gap-1 min-w-0 flex-1">
          <div
            class={
              "flex flex-row items-center gap-1.5 h-7 pl-2.5 pr-2 rounded-full border cursor-pointer shrink-0 max-w-[108px] " +
              (menu === "provider"
                ? "bg-selected border-border"
                : "bg-surface/65 hover:bg-surface-hover active:bg-selected border-border/50 hover:border-border/85")
            }
            onClick={() => !busy && show(menu === "provider" ? null : "provider")}
          >
            <div class={dotClass(providerInfo?.state)} />
            <div class="text-[12px] font-medium text-foreground truncate">{provider}</div>
            <Icon name="ChevronDown" size={10} color="muted" />
          </div>
          <div
            class={
              "flex flex-row items-center gap-1 h-7 pl-2.5 pr-2 rounded-full border cursor-pointer min-w-0 flex-1 max-w-[138px] " +
              (menu === "model"
                ? "bg-selected border-border"
                : "bg-surface/45 hover:bg-surface-hover active:bg-selected border-border/45 hover:border-border/85")
            }
            onClick={() => !busy && show(menu === "model" ? null : "model")}
          >
            <div class="text-[11.5px] font-medium text-muted truncate flex-1">{activeModelLabel}</div>
            <Icon name="ChevronDown" size={10} color="muted" />
          </div>
        </div>
        <div class="flex flex-row items-center gap-0.5 shrink-0">
          {supportsApiKey(provider) ? (
            <div
              class={
                headerIconButton +
                (showSetupCard ? " bg-accent/15" : needsSetup ? " bg-warning/15" : "")
              }
              onClick={() => {
                if (busy) return;
                show(null);
                setKeyDraft(apiKeys[provider] || "");
                setEditingKey(!showSetupCard);
              }}
            >
              <Icon
                name="Key"
                size={12}
                color={needsSetup ? "warning" : hasSavedKey ? "accent" : "muted"}
              />
            </div>
          ) : null}
          {sessions.length > 0 ? (
            <div
              class={headerIconButton + (menu === "history" ? " bg-selected" : "")}
              onClick={() => !busy && show(menu === "history" ? null : "history")}
            >
              <Icon name="History" size={12.5} color="muted" />
            </div>
          ) : null}
          <div class={headerIconButton} onClick={startNewChat}>
            <Icon name="Plus" size={13} color="muted" />
          </div>
          <div class={headerIconButton} onClick={() => void toggle()}>
            <Icon name="XMark" size={12} color="muted" />
          </div>
        </div>
      </div>

      {showSetupCard ? (
        <div class="flex flex-col gap-2 mx-3 mt-2 p-3 rounded-2xl bg-surface/85 border border-border/75 shadow-xs shrink-0">
          <div class="flex flex-row items-center justify-between gap-2">
            <div class="flex flex-row items-center gap-1.5 min-w-0">
              <Icon name="Key" size={12} color="accent" />
              <div class="text-[12px] font-semibold text-foreground truncate">
                {provider + " 接入配置"}
              </div>
            </div>
            <div class="flex flex-row items-center gap-1.5 shrink-0">
              <div
                class="px-2 py-0.5 rounded-full bg-accent/14 hover:bg-accent/22 text-[11px] font-medium text-accent cursor-pointer"
                onClick={() => void importConfig()}
              >
                导入本机配置
              </div>
              {!needsSetup ? (
                <div
                  class="flex items-center justify-center size-5 rounded-full hover:bg-surface-hover cursor-pointer"
                  onClick={() => setEditingKey(false)}
                >
                  <Icon name="XMark" size={10} color="muted" />
                </div>
              ) : null}
            </div>
          </div>

          <div class="flex flex-row flex-wrap gap-1">
            {quickKeyProviders.slice(0, 6).map((item) => {
              const activeChip = item === provider;
              const readyChip = statuses[item]?.state === "ready";
              return (
                <div
                  key={item}
                  class={
                    "flex flex-row items-center gap-1 px-2 py-0.5 rounded-full text-[11px] border cursor-pointer " +
                    (activeChip
                      ? "bg-foreground text-background border-foreground font-medium"
                      : "bg-background/60 hover:bg-surface-hover text-muted border-border/60")
                  }
                  onClick={() => switchProvider(item)}
                >
                  {readyChip && !activeChip ? (
                    <div class="size-1 rounded-full bg-success shrink-0" />
                  ) : null}
                  <div>{item}</div>
                </div>
              );
            })}
          </div>

          {dualCapable ? (
            <div class="flex flex-row items-center justify-between gap-2 px-1">
              <div class="text-[11px] text-muted">执行引擎</div>
              <div class="flex flex-row items-center gap-1">
                <div
                  class={
                    "px-2 py-0.5 rounded-full text-[11px] cursor-pointer " +
                    (transport === "cli"
                      ? "bg-selected text-foreground font-medium border border-border/80"
                      : "text-muted hover:bg-surface-hover")
                  }
                  onClick={() => switchTransportMode("cli")}
                >
                  {"本机 Client" + (providerInfo?.cliReady ? " (默认)" : " (未就绪)")}
                </div>
                <div
                  class={
                    "px-2 py-0.5 rounded-full text-[11px] cursor-pointer " +
                    (transport === "http"
                      ? "bg-selected text-foreground font-medium border border-border/80"
                      : "text-muted hover:bg-surface-hover")
                  }
                  onClick={() => switchTransportMode("api")}
                >
                  API Key (Pi)
                </div>
              </div>
            </div>
          ) : null}

          {customApi ? (
            <div class="flex flex-row items-center gap-1">
              <div
                class={
                  "px-2 py-0.5 rounded-full text-[11px] cursor-pointer " +
                  (!customConfig.anthropic
                    ? "bg-foreground text-background font-medium"
                    : "text-muted hover:bg-surface-hover")
                }
                onClick={() => {
                  const next = { ...customConfig, anthropic: false };
                  setCustomConfig(next);
                  persist(provider, models, next);
                }}
              >
                OpenAI 兼容
              </div>
              <div
                class={
                  "px-2 py-0.5 rounded-full text-[11px] cursor-pointer " +
                  (customConfig.anthropic
                    ? "bg-foreground text-background font-medium"
                    : "text-muted hover:bg-surface-hover")
                }
                onClick={() => {
                  const next = { ...customConfig, anthropic: true };
                  setCustomConfig(next);
                  persist(provider, models, next);
                }}
              >
                Anthropic 协议
              </div>
            </div>
          ) : null}

          {transport === "http" ? (
            <div class="flex flex-col gap-1.5">
              {customApi || showAdvancedUrl ? (
                <TextInput
                  class="border border-border/60 bg-background/80 px-2.5 h-7 rounded-lg"
                  value={customBaseValue}
                  placeholder={
                    customApi
                      ? "接口地址（如 https://api.openai.com/v1）"
                      : `默认 ${PROVIDER_META[provider].defaultBaseUrl || ""}（可填代理地址）`
                  }
                  onChange={(v: string) => updateProviderBaseUrl(v)}
                />
              ) : null}

              {customApi ? (
                <TextInput
                  class="border border-border/60 bg-background/80 px-2.5 h-7 rounded-lg"
                  value={model}
                  placeholder="模型 ID（如 gpt-6.2-sol / deepseek-flash）"
                  onChange={(v: string) => updateModel(v)}
                />
              ) : null}

              <div class="flex flex-row items-center gap-1.5">
                <div class="flex-1 min-w-0">
                  <TextInput
                    class="border border-border/60 bg-background/80 px-2.5 h-7 rounded-lg"
                    value={revealKey || !hasSavedKey || keyDraft !== (apiKeys[provider] || "") ? keyDraft : maskKey(keyDraft)}
                    placeholder={PROVIDER_META[provider].keyPlaceholder || "粘贴 API Key 立即可用…"}
                    onChange={(v: string) => setKeyDraft(v)}
                    onSubmit={(v: string) => void commitApiKey(v)}
                  />
                </div>
                {hasSavedKey ? (
                  <div
                    class="flex items-center justify-center size-7 rounded-lg hover:bg-surface-hover cursor-pointer shrink-0"
                    onClick={() => setRevealKey(!revealKey)}
                  >
                    <Icon name={revealKey ? "EyeSlash" : "Eye"} size={12} color="muted" />
                  </div>
                ) : null}
                <div
                  class="flex items-center justify-center h-7 px-3 rounded-lg bg-foreground hover:opacity-90 text-background text-[11.5px] font-medium cursor-pointer shrink-0"
                  onClick={() => void commitApiKey()}
                >
                  保存
                </div>
              </div>

              <div class="flex flex-row items-center justify-between px-0.5 pt-0.5">
                <div class="text-[10.5px] text-muted truncate">
                  默认由内置 Pi Harness 驱动多步网页操作，密钥存于系统钥匙串
                </div>
                <div class="flex flex-row items-center gap-2 shrink-0">
                  {!customApi ? (
                    <div
                      class="text-[10.5px] text-muted hover:text-foreground cursor-pointer"
                      onClick={() => setShowAdvancedUrl(!showAdvancedUrl)}
                    >
                      {showAdvancedUrl ? "收起地址" : "自定义地址"}
                    </div>
                  ) : null}
                  {hasSavedKey ? (
                    <div
                      class="text-[10.5px] text-danger hover:opacity-80 cursor-pointer"
                      onClick={() => void commitApiKey("")}
                    >
                      清除密钥
                    </div>
                  ) : null}
                </div>
              </div>
            </div>
          ) : (
            <div class="text-[11.5px] leading-relaxed text-muted px-1">
              {providerInfo?.cliReady
                ? `已连接本机 ${PROVIDER_META[provider].cliProgram} 工具，无需额外配置 API Key。`
                : `本机未检测到已登录的 ${PROVIDER_META[provider].cliProgram}，建议切换上方「API Key 直连」免安装即刻使用。`}
            </div>
          )}
        </div>
      ) : null}

      {localServer && !model ? (
        <div class="flex flex-row items-center justify-between gap-2 mx-3 mt-2 px-3 py-1.5 rounded-xl bg-surface/75 border border-border/60 shrink-0">
          <div class="text-[11.5px] text-muted truncate">
            {providerInfo?.hint || "点击上方模型菜单选择本地模型"}
          </div>
          <div
            class="text-[11px] font-medium text-accent hover:opacity-80 cursor-pointer shrink-0"
            onClick={() => !busy && show("model")}
          >
            选择模型
          </div>
        </div>
      ) : null}

      {!messages.length && !streamingTurn ? (
        <div
          class={
            "flex flex-col flex-1 min-h-0 items-center justify-center px-4 pb-3 gap-4 overflow-y-scroll " +
            (menu ? "opacity-35" : "")
          }
        >
          <div class="flex flex-col items-center gap-2 text-center">
            <div class="flex items-center justify-center size-10 rounded-2xl bg-surface/85 border border-border/60 shadow-2xs">
              <Icon name="Sparkles" size={19} color="accent" />
            </div>
            <div class="text-[17px] font-semibold text-foreground">有什么可以帮你？</div>
            <div class="text-[12px] leading-relaxed text-muted text-center max-w-[256px]">
              {needsSetup && supportsApiKey(provider)
                ? `在上方粘贴 ${provider} API Key 即可免本地环境直连对话`
                : webTab
                  ? `结合「${hostOf(webTab.url)}」正文精读问答，或跨标签页对比与整理`
                  : `使用 ${provider} (${activeModelLabel}) 流式对话、阅读网页或管理标签`}
            </div>
          </div>
          <div class="flex flex-col items-center gap-1.5 w-full max-w-[280px]">
            <div
              class={starterPill}
              onClick={() => !menu && sendPrompt("总结当前网页的核心内容与三个关键要点", { forceCurrentPage: true })}
            >
              <div class="flex flex-row items-center gap-2 min-w-0">
                <Icon name="Sparkles" size={13} color="accent" />
                <div class="truncate">总结当前页核心要点</div>
              </div>
              <Icon name="ArrowUpRight" size={11} color="muted" />
            </div>
            <div
              class={starterPill}
              onClick={() =>
                !menu &&
                sendPrompt("精读当前网页正文，提炼核心结论、重要数据与行动建议", { forceCurrentPage: true })
              }
            >
              <div class="flex flex-row items-center gap-2 min-w-0">
                <Icon name="Reader" size={13} color="muted" />
                <div class="truncate">精读正文与提炼关键结论</div>
              </div>
              <Icon name="ArrowUpRight" size={11} color="muted" />
            </div>
            <div
              class={starterPill}
              onClick={() =>
                !menu &&
                sendPrompt(
                  "如果我在当前网页选中了文字，请翻译并通俗解释选中段落；若未选中，请解读本页最核心的一段内容",
                  { forceCurrentPage: true },
                )
              }
            >
              <div class="flex flex-row items-center gap-2 min-w-0">
                <Icon name="TextFormat" size={13} color="muted" />
                <div class="truncate">翻译与解读网页选中段落</div>
              </div>
              <Icon name="ArrowUpRight" size={11} color="muted" />
            </div>
            <div
              class={starterPill}
              onClick={() =>
                !menu &&
                sendPrompt("请根据当前窗口已打开的网页主题，帮我智能归类并整理成清晰的标签页分组", {
                  includeWindowTabs: true,
                })
              }
            >
              <div class="flex flex-row items-center gap-2 min-w-0">
                <Icon name="Folder" size={13} color="muted" />
                <div class="truncate">按主题智能整理当前标签页</div>
              </div>
              <Icon name="ArrowUpRight" size={11} color="muted" />
            </div>
          </div>
        </div>
      ) : (
        <div
          class={
            "flex flex-col flex-1 min-h-0 gap-4 px-3.5 py-3 overflow-y-scroll " +
            (menu ? "opacity-35" : "")
          }
        >
          {messages.map((m, i) =>
            m.role === "user" ? (
              <div key={i} class="flex flex-col items-end gap-1 w-full">
                {m.pages && m.pages.length > 0 ? (
                  <div class="flex flex-row flex-wrap justify-end gap-1 max-w-[88%]">
                    {m.pages.map((pg, pi) => (
                      <div
                        key={pi}
                        class="flex flex-row items-center gap-1.5 px-2 py-0.5 rounded-full bg-surface/75 border border-border/50 max-w-[180px]"
                      >
                        <Favicon url={pg.url} title={pg.title} size={11} />
                        <div class="text-[10.5px] text-muted truncate">
                          {pg.title || hostOf(pg.url)}
                        </div>
                      </div>
                    ))}
                  </div>
                ) : null}
                <div class="max-w-[88%] px-3.5 py-2.5 rounded-[18px] rounded-br-md bg-surface border border-border/60 text-[13.5px] leading-relaxed text-foreground">
                  {m.text}
                </div>
              </div>
            ) : (
              <div key={i} class="flex flex-col gap-1.5 w-full px-0.5">
                {m.reasoning ? (
                  <div class="flex flex-col rounded-xl bg-surface/55 border border-border/50 overflow-hidden">
                    <div
                      class="flex flex-row items-center justify-between px-2.5 py-1.5 hover:bg-surface-hover cursor-pointer"
                      onClick={() =>
                        setExpandedThinking({ ...expandedThinking, [i]: !expandedThinking[i] })
                      }
                    >
                      <div class="flex flex-row items-center gap-1.5">
                        <Icon name="Sparkles" size={11} color="accent" />
                        <div class="text-[11.5px] font-medium text-muted">已深度思考</div>
                      </div>
                      <Icon
                        name={expandedThinking[i] ? "ChevronUp" : "ChevronDown"}
                        size={10}
                        color="muted"
                      />
                    </div>
                    {expandedThinking[i] ? (
                      <div class="px-2.5 pb-2 pt-0.5 text-[12px] leading-relaxed text-muted border-t border-border/40">
                        {m.reasoning}
                      </div>
                    ) : null}
                  </div>
                ) : null}
                {m.steps && m.steps.length > 0 ? (
                  <div class="flex flex-col gap-1 px-2.5 py-2 rounded-xl bg-surface/50 border border-border/45">
                    {m.steps.map((st) => {
                      const ic = stepStatusIcon(st.status);
                      return (
                        <div key={st.id} class="flex flex-row items-center justify-between gap-2 text-[11.5px]">
                          <div class="flex flex-row items-center gap-1.5 min-w-0 flex-1">
                            <Icon name={ic.name} size={11} color={ic.color} />
                            <div class="text-foreground truncate">{st.label}</div>
                          </div>
                          {st.detail ? (
                            <div class="text-[10.5px] text-muted truncate max-w-[128px] shrink-0">{st.detail}</div>
                          ) : null}
                        </div>
                      );
                    })}
                  </div>
                ) : null}
                <Markdown source={m.text} />
                <div class="flex flex-row items-center justify-between pt-0.5">
                  <div class="flex flex-row items-center gap-1">
                    <div
                      class="flex flex-row items-center gap-1 px-2 py-0.5 rounded-md hover:bg-surface-hover text-[11px] text-muted hover:text-foreground cursor-pointer"
                      onClick={() => void copyTurn(i, m.text)}
                    >
                      <Icon
                        name={copiedIdx === i ? "Check" : "Copy"}
                        size={11}
                        color={copiedIdx === i ? "success" : "muted"}
                      />
                      <div>{copiedIdx === i ? "已复制" : "复制"}</div>
                    </div>
                    {i === messages.length - 1 && !busy ? (
                      <div
                        class="flex flex-row items-center gap-1 px-2 py-0.5 rounded-md hover:bg-surface-hover text-[11px] text-muted hover:text-foreground cursor-pointer"
                        onClick={regenerateLast}
                      >
                        <Icon name="Reload" size={10.5} color="muted" />
                        <div>重新生成</div>
                      </div>
                    ) : null}
                  </div>
                  {m.provider ? (
                    <div class="text-[10.5px] text-muted truncate max-w-[180px]">
                      {(m.harness ? m.harness + " · " : "") + m.provider + (m.model ? " · " + m.model : "")}
                    </div>
                  ) : null}
                </div>
              </div>
            ),
          )}

          {busy ? (
            <div class="flex flex-col gap-2 w-full px-0.5">
              {streamingTurn?.reasoning ? (
                <div class="flex flex-col rounded-xl bg-surface/60 border border-border/55 px-2.5 py-2 gap-1">
                  <div class="flex flex-row items-center gap-1.5">
                    <Icon name="Sparkles" size={11} color="accent" />
                    <div class="text-[11.5px] font-medium text-accent">正在深度思考…</div>
                  </div>
                  <div class="text-[12px] leading-relaxed text-muted max-h-28 overflow-y-scroll">
                    {streamingTurn.reasoning}
                  </div>
                </div>
              ) : null}
              {streamingTurn?.steps && streamingTurn.steps.length > 0 ? (
                <div class="flex flex-col gap-1 px-2.5 py-2 rounded-xl bg-surface/55 border border-border/50">
                  {streamingTurn.steps.map((st) => {
                    const ic = stepStatusIcon(st.status);
                    return (
                      <div key={st.id} class="flex flex-row items-center justify-between gap-2 text-[11.5px]">
                        <div class="flex flex-row items-center gap-1.5 min-w-0 flex-1">
                          <Icon name={ic.name} size={11} color={ic.color} />
                          <div class="text-foreground truncate">{st.label}</div>
                        </div>
                        {st.detail ? (
                          <div class="text-[10.5px] text-muted truncate max-w-[128px] shrink-0">{st.detail}</div>
                        ) : st.status === "running" ? (
                          <div class="text-[10.5px] text-accent shrink-0">执行中…</div>
                        ) : st.status === "waiting" ? (
                          <div class="text-[10.5px] text-warning shrink-0">待确认</div>
                        ) : null}
                      </div>
                    );
                  })}
                </div>
              ) : null}
              {streamingTurn?.text ? (
                <Markdown source={streamingTurn.text} />
              ) : !streamingTurn?.reasoning && !(streamingTurn?.steps && streamingTurn.steps.length > 0) ? (
                <div class="flex flex-row items-center gap-2 px-1 py-0.5">
                  <Icon name="Sparkles" size={12} color="accent" />
                  <div class="text-[12px] font-medium text-muted">
                    {activeHarnessName + " · " + provider + (activeModelLabel ? " · " + activeModelLabel : "") + " 正在响应…"}
                  </div>
                </div>
              ) : null}
            </div>
          ) : null}
        </div>
      )}

      {status ? (
        <div class="flex flex-col gap-2 mx-3 mb-2 px-3 py-2.5 rounded-xl bg-danger/10 border border-danger/25 shrink-0">
          <div class="flex flex-row items-start justify-between gap-2">
            <div class="flex flex-row items-start gap-2 min-w-0 flex-1">
              <div class="mt-0.5 shrink-0">
                <Icon name="ExclamationCircleFill" size={13} color="danger" />
              </div>
              <div class="text-[12px] leading-snug text-danger max-h-20 overflow-y-scroll flex-1">
                {status}
              </div>
            </div>
            <div
              class="flex items-center justify-center size-5 rounded-md hover:bg-danger/15 cursor-pointer shrink-0"
              onClick={() => report("")}
            >
              <Icon name="XMark" size={10} color="danger" />
            </div>
          </div>
          <div class="flex flex-row justify-end gap-1.5">
            {supportsApiKey(provider) && !editingKey ? (
              <div
                class="px-2.5 py-1 rounded-full bg-surface hover:bg-surface-hover border border-border/70 text-[11px] font-medium text-foreground cursor-pointer"
                onClick={() => {
                  setEditingKey(true);
                  report("");
                }}
              >
                配置 API Key
              </div>
            ) : null}
            {fallback ? (
              <div
                class="px-2.5 py-1 rounded-full bg-surface hover:bg-surface-hover border border-border/70 text-[11px] font-medium text-foreground cursor-pointer"
                onClick={() => {
                  switchProvider(fallback);
                }}
              >
                {"切换至已就绪的 " + fallback}
              </div>
            ) : null}
          </div>
        </div>
      ) : null}

      {(pending || pendingApproval) && meta ? (
        <div class="flex flex-col gap-2.5 mx-3 mb-2 p-3 rounded-2xl bg-elevated border border-border/80 shadow-xs shrink-0">
          <div class="flex flex-row items-start gap-2.5">
            <div class="flex items-center justify-center size-7 rounded-lg bg-accent/14 shrink-0 mt-0.5">
              <Icon name={meta.icon} size={14} color="accent" />
            </div>
            <div class="flex flex-col gap-0.5 min-w-0 flex-1">
              <div class="text-[11px] font-medium text-muted">{meta.heading}</div>
              <div class="text-[12.5px] font-medium text-foreground leading-snug">{meta.target}</div>
              {meta.reason ? (
                <div class="text-[11px] text-muted leading-snug">{meta.reason}</div>
              ) : null}
            </div>
          </div>
          <div class="flex flex-row justify-end gap-1.5">
            <div
              class="flex items-center justify-center h-7 px-2.5 rounded-full border border-border/70 hover:bg-surface-hover text-[11.5px] font-medium text-muted hover:text-foreground cursor-pointer"
              onClick={() => {
                if (pendingApproval) pendingApproval.resolve("abort");
                else propose(undefined);
              }}
            >
              {meta.inLoop ? "停止" : "取消"}
            </div>
            {meta.inLoop ? (
              <div
                class="flex items-center justify-center h-7 px-2.5 rounded-full border border-border/70 hover:bg-surface-hover text-[11.5px] font-medium text-foreground cursor-pointer"
                onClick={() => pendingApproval?.resolve("skip")}
              >
                跳过此步
              </div>
            ) : null}
            <div
              class="flex flex-row items-center justify-center gap-1 h-7 px-3.5 rounded-full bg-foreground hover:opacity-90 text-background text-[12px] font-medium cursor-pointer"
              onClick={confirm}
            >
              <div>{meta.inLoop ? "确认并继续" : "确认执行"}</div>
              <Icon name="ArrowUpRight" size={11} color="background" />
            </div>
          </div>
        </div>
      ) : null}

      <div class="relative shrink-0 mx-3 mb-3 rounded-[20px] border border-border/80 shadow-sm overflow-hidden">
        <LiquidGlass radius={20} />
        <div class="relative flex flex-col gap-2 px-3 pt-2.5 pb-2.5">
          {extraTabs.length > 0 ? (
            <div class="flex flex-row flex-wrap gap-1">
              {extraTabs.map((t) => (
                <div
                  key={t.id}
                  class="flex flex-row items-center gap-1 h-6 pl-2 pr-1.5 rounded-full bg-accent/12 border border-accent/25 max-w-[156px] cursor-pointer"
                  onClick={() => toggleExtraTab(t)}
                >
                  <Favicon url={t.url} title={t.title} size={11} />
                  <div class="text-[11px] text-foreground truncate">{t.title || hostOf(t.url)}</div>
                  <Icon name="XMark" size={9} color="muted" />
                </div>
              ))}
            </div>
          ) : null}

          <TextInput
            class="border-0 px-0.5 h-7"
            value={draft}
            placeholder={
              hasBlockingApproval
                ? "请先确认、跳过或停止上方操作…"
                : busy
                  ? "执行中可输入补充指令实时纠偏…"
                  : attachedTabs.length > 1
                    ? `结合 ${attachedTabs.length} 个标签页询问 ${provider}…`
                    : followPage && webTab
                      ? `结合当前网页询问 ${provider}…`
                      : `询问 ${provider}…`
            }
            onChange={(v: string) => {
              if (!hasBlockingApproval) edit(v);
            }}
            onSubmit={(v: string) => sendPrompt(v)}
          />

          <div class="flex flex-row items-center justify-between gap-1.5">
            <div class="flex flex-row items-center gap-1 min-w-0 flex-1">
              {followPage && webTab ? (
                <div
                  class="flex flex-row items-center gap-1.5 h-7 pl-2 pr-2 rounded-full bg-accent/14 hover:bg-accent/22 border border-accent/30 min-w-0 max-w-[178px] cursor-pointer"
                  onClick={toggleFollowCurrent}
                >
                  <Favicon url={webTab.url} title={webTab.title} size={12} />
                  <div class="text-[11.5px] font-medium text-foreground truncate">
                    {webTab.title || hostOf(webTab.url)}
                  </div>
                  <Icon name="XMark" size={9.5} color="muted" />
                </div>
              ) : (
                <div
                  class="flex flex-row items-center gap-1.5 h-7 px-2.5 rounded-full border border-border/75 bg-surface/55 hover:bg-surface-hover min-w-0 max-w-[168px] cursor-pointer"
                  onClick={toggleFollowCurrent}
                >
                  {webTab ? (
                    <Favicon url={webTab.url} title={webTab.title} size={12} />
                  ) : (
                    <Icon name="Plus" size={11} color="muted" />
                  )}
                  <div class="text-[11.5px] font-medium text-muted truncate">
                    {webTab ? "关联 · " + hostOf(webTab.url) : "关联当前页"}
                  </div>
                </div>
              )}

              <div
                class={
                  "flex flex-row items-center justify-center gap-1 h-7 px-2 rounded-full border cursor-pointer shrink-0 " +
                  (menu === "tabs" || extraTabs.length > 0
                    ? "bg-selected border-border text-foreground"
                    : "border-border/70 bg-surface/45 hover:bg-surface-hover text-muted")
                }
                onClick={openTabPicker}
              >
                <Icon name="Tabs" size={11.5} color={extraTabs.length > 0 ? "accent" : "muted"} />
                {extraTabs.length > 0 ? (
                  <div class="text-[11px] font-medium text-accent">{"+" + extraTabs.length}</div>
                ) : null}
              </div>
            </div>

            {busy ? (
              <div class="flex flex-row items-center gap-1 shrink-0">
                {canSteer ? (
                  <div
                    class="flex items-center justify-center size-7 rounded-full bg-accent hover:opacity-85 shrink-0 cursor-pointer"
                    onClick={() => sendPrompt(draft)}
                  >
                    <Icon name="ArrowUp" size={13} color="background" />
                  </div>
                ) : null}
                <div
                  class="flex items-center justify-center size-7 rounded-full bg-foreground/14 hover:bg-foreground/22 shrink-0 cursor-pointer"
                  onClick={() => {
                    generation++;
                    current?.stop();
                  }}
                >
                  <div class="size-2.5 rounded-[2px] bg-foreground" />
                </div>
              </div>
            ) : (
              <div
                class={
                  "flex items-center justify-center size-7 rounded-full shrink-0 " +
                  (canSend
                    ? "bg-foreground hover:opacity-85 cursor-pointer shadow-2xs"
                    : "bg-foreground/10 opacity-50 cursor-default")
                }
                onClick={() => canSend && sendPrompt(draft)}
              >
                <Icon name="ArrowUp" size={13} color={canSend ? "background" : "muted"} />
              </div>
            )}
          </div>
        </div>
      </div>

      {menu ? (
        <div
          class="absolute top-[42px] inset-x-0 bottom-0 occlude"
          onClick={() => show(null)}
        />
      ) : null}

      {menu === "provider" ? (
        <div class="absolute top-[44px] left-2.5 right-2.5 rounded-2xl border border-border/80 shadow-lg overflow-hidden occlude">
          <LiquidGlass radius={16} />
          <div class="relative flex flex-col p-1.5 gap-0.5 max-h-[388px] overflow-y-scroll bg-elevated/94">
            <div class="flex flex-row items-center justify-between px-2.5 pt-1 pb-0.5">
              <div class="text-[11px] font-medium text-muted">主流 AI 服务（支持 API Key 或本机环境）</div>
              <div
                class="flex flex-row items-center gap-1 text-[11px] text-muted hover:text-foreground cursor-pointer"
                onClick={() => void refreshStatuses()}
              >
                <Icon name="Reload" size={10} color="muted" />
                <div>刷新状态</div>
              </div>
            </div>

            {providers.map((name) => {
              const chosen = name === provider;
              const info = statuses[name];
              return (
                <div
                  key={name}
                  class={
                    "flex flex-row items-center justify-between min-h-9 py-1 px-2.5 rounded-lg text-[12.5px] cursor-pointer gap-2 " +
                    (chosen
                      ? "bg-selected font-medium text-foreground"
                      : "text-foreground hover:bg-surface-hover")
                  }
                  onClick={() => (chosen ? show("model") : switchProvider(name))}
                >
                  <div class="flex flex-col min-w-0 flex-1">
                    <div class="flex flex-row items-center gap-2">
                      <div class={dotClass(info?.state)} />
                      <div class="truncate">{name}</div>
                    </div>
                    <div class="text-[10.5px] text-muted truncate pl-3.5">
                      {PROVIDER_META[name].tagline}
                    </div>
                  </div>
                  <div class="flex flex-row items-center gap-1.5 shrink-0">
                    {info?.badge ? <div class={badgeClass(info.state)}>{info.badge}</div> : null}
                    {chosen ? <Icon name="Check" size={12} color="accent" /> : null}
                  </div>
                </div>
              );
            })}

            <div class="flex flex-row items-center justify-between px-2.5 pt-1.5 pb-1 mt-0.5 border-t border-border/50">
              <div class="text-[11px] text-muted">切换服务商保留当前对话上下文</div>
              <div
                class="text-[11px] font-medium text-accent hover:opacity-80 cursor-pointer"
                onClick={() => show("model")}
              >
                选择模型 →
              </div>
            </div>
          </div>
        </div>
      ) : null}

      {menu === "model" ? (
        <div class="absolute top-[44px] left-2.5 right-2.5 rounded-2xl border border-border/80 shadow-lg overflow-hidden occlude">
          <LiquidGlass radius={16} />
          <div class="relative flex flex-col p-2 gap-1.5 bg-elevated/94">
            <div class="flex flex-row items-center justify-between px-1.5 pt-0.5">
              <div class="text-[11px] font-medium text-muted">
                {provider + (transport === "cli" ? " (本机 CLI) 模型" : " 模型")}
              </div>
              <div class="flex flex-row items-center gap-2.5">
                {supportsApiKey(provider) ? (
                  <div
                    class="text-[11px] text-muted hover:text-foreground cursor-pointer"
                    onClick={() => {
                      show(null);
                      setKeyDraft(apiKeys[provider] || "");
                      setEditingKey(true);
                    }}
                  >
                    密钥设置
                  </div>
                ) : null}
                {refreshable ? (
                  <div
                    class="flex flex-row items-center gap-1 text-[11px] text-muted hover:text-foreground cursor-pointer"
                    onClick={() => void refreshModelsList()}
                  >
                    <Icon name="Reload" size={10} color="muted" />
                    <div>{refreshingModels ? "刷新中…" : "拉取列表"}</div>
                  </div>
                ) : null}
              </div>
            </div>

            <TextInput
              class="border border-border/50 bg-background/80 px-2.5 h-7 rounded-lg"
              value={model}
              placeholder={modelPlaceholder(provider, transport)}
              onChange={(v: string) => updateModel(v)}
              onSubmit={() => show(null)}
            />

            <div class="flex flex-col gap-0.5 max-h-[280px] overflow-y-scroll">
              {allowsDefaultModel(provider, transport) ? (
                <div
                  key="__default__"
                  class={
                    "flex flex-row items-center justify-between h-8 px-2.5 rounded-lg text-[12.5px] cursor-pointer " +
                    (!model.trim()
                      ? "bg-selected font-medium text-foreground"
                      : "text-foreground hover:bg-surface-hover")
                  }
                  onClick={() => chooseModel("")}
                >
                  <div class="truncate">默认模型</div>
                  <div class="flex flex-row items-center gap-1.5 shrink-0">
                    <div class="text-[11px] text-muted max-w-[128px] truncate">
                      {providerInfo?.defaultModel || "跟随工具默认"}
                    </div>
                    {!model.trim() ? <Icon name="Check" size={12} color="accent" /> : null}
                  </div>
                </div>
              ) : null}

              {modelOptions.map((option) => {
                const chosen = option.id === model.trim();
                return (
                  <div
                    key={option.id}
                    class={
                      "flex flex-row items-center justify-between min-h-8 py-1 px-2.5 rounded-lg text-[12.5px] cursor-pointer gap-2 " +
                      (chosen
                        ? "bg-selected font-medium text-foreground"
                        : "text-foreground hover:bg-surface-hover")
                    }
                    onClick={() => chooseModel(option.id)}
                  >
                    <div class="flex flex-col min-w-0 flex-1">
                      <div class="truncate">{option.label}</div>
                      {option.detail && option.detail !== option.label ? (
                        <div class="text-[10.5px] text-muted truncate">{option.detail}</div>
                      ) : null}
                    </div>
                    {chosen ? <Icon name="Check" size={12} color="accent" /> : null}
                  </div>
                );
              })}

              {!allowsDefaultModel(provider, transport) && !modelOptions.length ? (
                <div class="px-2.5 py-2 text-[11.5px] leading-relaxed text-muted">
                  {providerInfo?.hint || "可在上方直接输入模型 ID，或点击拉取列表"}
                </div>
              ) : null}
            </div>
          </div>
        </div>
      ) : null}

      {menu === "tabs" ? (
        <div class="absolute bottom-[96px] left-3 right-3 rounded-2xl border border-border/80 shadow-lg overflow-hidden occlude">
          <LiquidGlass radius={16} />
          <div class="relative flex flex-col p-2 gap-1 max-h-[260px] overflow-y-scroll bg-elevated/95">
            <div class="flex flex-row items-center justify-between px-2 py-0.5">
              <div class="text-[11px] font-medium text-muted">选择要一并对比或阅读的网页（最多 5 个）</div>
              <div
                class="text-[11px] text-accent cursor-pointer"
                onClick={() => show(null)}
              >
                完成
              </div>
            </div>
            {windowTabs.length === 0 ? (
              <div class="px-2 py-3 text-[12px] text-muted text-center">当前窗口暂无可附加的普通网页</div>
            ) : (
              windowTabs.map((t) => {
                const isCurrent = Boolean(webTab && t.id === webTab.id);
                const checked = isCurrent ? followPage : extraTabs.some((x) => x.id === t.id);
                return (
                  <div
                    key={t.id}
                    class={
                      "flex flex-row items-center justify-between gap-2 h-8 px-2 rounded-lg text-[12px] cursor-pointer " +
                      (checked ? "bg-selected text-foreground font-medium" : "hover:bg-surface-hover text-foreground")
                    }
                    onClick={() => toggleExtraTab(t)}
                  >
                    <div class="flex flex-row items-center gap-2 min-w-0 flex-1">
                      <Favicon url={t.url} title={t.title} size={13} />
                      <div class="truncate flex-1">{t.title || hostOf(t.url)}</div>
                    </div>
                    <div class="flex flex-row items-center gap-1.5 shrink-0">
                      {isCurrent ? <div class="text-[10.5px] text-muted">当前页</div> : null}
                      {checked ? <Icon name="Check" size={12} color="accent" /> : null}
                    </div>
                  </div>
                );
              })
            )}
          </div>
        </div>
      ) : null}

      {menu === "history" ? (
        <div class="absolute top-[44px] left-2.5 right-2.5 rounded-2xl border border-border/80 shadow-lg overflow-hidden occlude">
          <LiquidGlass radius={16} />
          <div class="relative flex flex-col p-2 gap-1 max-h-[300px] overflow-y-scroll bg-elevated/95">
            <div class="flex flex-row items-center justify-between px-2 py-0.5">
              <div class="text-[11px] font-medium text-muted">最近对话记录</div>
              <div
                class="text-[11px] text-danger hover:opacity-80 cursor-pointer"
                onClick={() => {
                  setSessions([]);
                  void saveSessions([]);
                  show(null);
                }}
              >
                清空记录
              </div>
            </div>
            {sessions.map((item) => {
              const activeSession = item.id === sessionId;
              return (
                <div
                  key={item.id}
                  class={
                    "flex flex-row items-center justify-between gap-2 min-h-9 py-1 px-2.5 rounded-lg cursor-pointer " +
                    (activeSession ? "bg-selected" : "hover:bg-surface-hover")
                  }
                  onClick={() => {
                    setSessionId(item.id);
                    setMessages(item.turns);
                    propose(undefined);
                    report("");
                    show(null);
                  }}
                >
                  <div class="flex flex-col min-w-0 flex-1">
                    <div class="text-[12.5px] font-medium text-foreground truncate">{item.title}</div>
                    <div class="text-[10.5px] text-muted truncate">
                      {item.provider + " · " + formatTime(item.updatedAt)}
                    </div>
                  </div>
                  <div
                    class="flex items-center justify-center size-6 rounded-md hover:bg-danger/15 cursor-pointer shrink-0"
                    onClick={() => {
                      const nextList = sessions.filter((s) => s.id !== item.id);
                      setSessions(nextList);
                      void saveSessions(nextList);
                      if (item.id === sessionId) startNewChat();
                    }}
                  >
                    <Icon name="Trash" size={11} color="muted" />
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      ) : null}
    </div>
  );
}
