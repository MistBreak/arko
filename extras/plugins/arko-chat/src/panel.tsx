import type { ViewContext } from "arko/ui";
import { registerDock, unregister, notify } from "arko/chrome";
import { Favicon, Icon, LiquidGlass, Markdown, TextInput, ToolbarPill } from "arko/widgets";
import { active, activeChanged, open, updated } from "arko/tabs";
import { call } from "arko/browser";
import {
  allowsDefaultModel,
  canRefreshModels,
  checkTarget,
  cliProviders,
  command,
  displayModelLabel,
  explainFailure,
  httpProviders,
  isHttpProvider,
  isOpenCodeProvider,
  modelOptionsFor,
  pageOf,
  pickDefaultProvider,
  proposal,
  providers,
  request,
  resolveModel,
  sameTab,
} from "./chat";
import type {
  EndpointConfig,
  Message,
  ModelOption,
  Provider,
  ProviderState,
  ProviderStatus,
  Snapshot,
  Tab,
} from "./chat";
import {
  importLocalEndpoint,
  loadPrefs,
  prepareDshPatch,
  probeLocal,
  refreshProviderModels,
  run,
  runHttp,
  savePrefs,
} from "./run";

type Turn = Message & {
  page?: { title: string; url: string };
};
type MenuKind = "provider" | "model" | null;

let handle = 0,
  changing = false;
let generation = 0;
let current: { result: Promise<string>; stop: () => void } | undefined;
const watchers = new Map<number, (shown: boolean) => void>();
const headerIconButton =
  "flex items-center justify-center size-7 rounded-full hover:bg-surface-hover active:bg-selected cursor-pointer";
const starterPill =
  "flex flex-row items-center justify-center gap-2 h-9 px-4 rounded-full bg-surface/85 hover:bg-surface-hover active:bg-selected border border-border/60 hover:border-border shadow-2xs text-[13px] text-foreground cursor-pointer";
const describe = (error: unknown) => (error instanceof Error ? error.message : String(error));

function isWebTab(tab: Tab | null | undefined): tab is Tab {
  return Boolean(tab && !tab.private && /^https?:\/\//i.test(tab.url));
}

function hostOf(url: string) {
  const part = url.split("/")[2] || "";
  return (part.split("@").pop() || "").replace(/^www\./i, "");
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

function modelPlaceholder(provider: Provider) {
  if (isOpenCodeProvider(provider)) return "输入 服务商/模型（如 moonshotai/kimi-k2.5）…";
  if (provider === "Ollama") return "输入本地模型名（如 qwen2.5:7b）…";
  if (provider === "LM Studio") return "输入 LM Studio 已加载模型 ID…";
  if (provider === "自定义 API") return "输入模型 ID（如 gpt-4.1 / claude-sonnet-4-5）…";
  return "留空使用默认，或输入自定义模型 ID…";
}

function proposalMeta(item: NonNullable<ReturnType<typeof proposal>>) {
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

async function toggle() {
  if (changing) return;
  changing = true;
  try {
    if (handle) {
      generation++;
      current?.stop();
      await unregister(handle);
      handle = 0;
    } else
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

async function capture(tab: Tab) {
  if (!sameTab(tab, active()) || !/^https?:\/\//i.test(tab.url)) throw Error("请重新选择普通网页");
  const snapshot = (await call("tabs.snapshot", {
    tab: tab.id,
    maxRefs: 150,
    maxTextBytes: 12000,
  })) as Snapshot;
  if (!sameTab(tab, active())) throw Error("当前页已变化");
  return pageOf(tab, snapshot);
}

export default function Chat(_props: {}, cx: ViewContext<{}>) {
  const [provider, select] = cx.useState<Provider>("Antigravity");
  const [statuses, setStatuses] = cx.useState<Partial<Record<Provider, ProviderStatus>>>({});
  const [menu, show] = cx.useState<MenuKind>(null);
  const [models, setModels] = cx.useState<Record<string, string>>({});
  const [discovered, setDiscovered] = cx.useState<Record<string, ModelOption[]>>({});
  const [refreshingModels, setRefreshingModels] = cx.useState(false);
  const [endpoint, setEndpoint] = cx.useState<EndpointConfig>({
    baseUrl: "",
    model: "",
    apiKey: "",
    anthropic: false,
  });
  const [editingApi, setEditingApi] = cx.useState(false);
  const [messages, setMessages] = cx.useState<Turn[]>([]);
  const [draft, edit] = cx.useState("");
  const [liveTab, setLiveTab] = cx.useState<Tab | null>(() => active());
  const [attached, attach] = cx.useState<Tab | null>(null);
  const [pending, propose] = cx.useState<ReturnType<typeof proposal>>(undefined);
  const [status, report] = cx.useState("");
  const [busy, wait] = cx.useState(false);
  const lock = cx.useRef(false);
  const origin = cx.useRef<Tab | null>(null);
  const wired = cx.useRef(false);

  const customApi = provider === "自定义 API";
  const localServer = provider === "Ollama" || provider === "LM Studio";
  const providerInfo = statuses[provider];
  const providerDiscovered = discovered[provider];
  const modelOptions = modelOptionsFor(provider, providerInfo, providerDiscovered);
  const model = resolveModel(provider, models, providerInfo, endpoint, providerDiscovered);
  const activeModelLabel = displayModelLabel(provider, model, modelOptions, providerInfo);
  const webTab = isWebTab(liveTab) ? liveTab : null;
  const canSend = Boolean(draft.trim()) && !busy && !pending;
  const fallback = providers.find((item) => item !== provider && statuses[item]?.state === "ready");
  const apiReady = Boolean(endpoint.baseUrl.trim() && model.trim());
  const refreshable = canRefreshModels(provider, endpoint);

  async function refreshStatuses(
    customOverride?: EndpointConfig,
    savedProvider?: Provider,
    currentModels?: Record<string, string>,
  ) {
    try {
      const found = await probeLocal(customOverride ?? endpoint);
      setStatuses(found);
      if (savedProvider !== undefined) {
        const chosen = pickDefaultProvider(found, savedProvider);
        select(chosen);
      }
      const baseModels = currentModels ?? models;
      let patched: Record<string, string> | undefined;
      for (const local of ["Ollama", "LM Studio"] as const) {
        const first = found[local]?.models?.[0];
        if (first && !baseModels[local]) {
          patched = { ...(patched || baseModels), [local]: first };
        }
      }
      if (patched) setModels(patched);
    } catch {}
  }

  if (!wired.current) {
    wired.current = true;
    activeChanged?.on?.((next: Tab | null) => {
      setLiveTab(next);
      attach((prev) => (prev && sameTab(prev, next) ? next : null));
    });
    updated?.on?.((next: Tab | null) => {
      setLiveTab((prev) => (prev && next && prev.id === next.id ? next : prev));
      attach((prev) => (prev && next && prev.id === next.id ? (sameTab(prev, next) ? next : null) : prev));
    });
    void Promise.resolve()
      .then(async () => {
        const prefs = await loadPrefs();
        const loadedModels = prefs.models || {};
        const loadedDiscovered = prefs.discovered || {};
        const loadedCustom = prefs.custom || { baseUrl: "", model: "", apiKey: "", anthropic: false };
        if (prefs.models) setModels(loadedModels);
        if (prefs.discovered) setDiscovered(loadedDiscovered);
        if (prefs.custom) setEndpoint(loadedCustom);
        await refreshStatuses(loadedCustom, prefs.provider, loadedModels);
      })
      .catch(() => {});
  }

  function persist(
    nextProvider: Provider,
    nextModels = models,
    nextCustom = endpoint,
    nextDiscovered = discovered,
  ) {
    void savePrefs({
      provider: nextProvider,
      models: nextModels,
      discovered: nextDiscovered,
      custom: nextCustom,
    });
  }

  function reset(next: Provider) {
    if (lock.current) return;
    const nextReady = Boolean(endpoint.baseUrl.trim() && (endpoint.model.trim() || models[next]?.trim()));
    select(next);
    show(null);
    attach(null);
    setMessages([]);
    propose(undefined);
    report("");
    edit("");
    if (next === "自定义 API" && !nextReady) setEditingApi(true);
    persist(next);
  }

  function updateModel(value: string) {
    if (busy) return;
    if (customApi) {
      const nextCustom = { ...endpoint, model: value };
      const nextModels = { ...models, [provider]: value };
      setEndpoint(nextCustom);
      setModels(nextModels);
      persist(provider, nextModels, nextCustom);
      void refreshStatuses(nextCustom);
      return;
    }
    const nextModels = { ...models, [provider]: value };
    setModels(nextModels);
    persist(provider, nextModels, endpoint);
  }

  function chooseModel(value: string) {
    updateModel(value);
    show(null);
  }

  async function refreshModelsList() {
    if (busy || refreshingModels) return;
    setRefreshingModels(true);
    report("");
    try {
      const list = await refreshProviderModels(provider, providerInfo?.bin, endpoint);
      await refreshStatuses();
      if (list.length) {
        const nextDiscovered = { ...discovered, [provider]: list };
        setDiscovered(nextDiscovered);
        const firstId = list[0]?.id || "";
        if (!allowsDefaultModel(provider) && !model && firstId) {
          if (customApi) {
            const nextCustom = { ...endpoint, model: firstId };
            setEndpoint(nextCustom);
            persist(provider, models, nextCustom, nextDiscovered);
          } else {
            const nextModels = { ...models, [provider]: firstId };
            setModels(nextModels);
            persist(provider, nextModels, endpoint, nextDiscovered);
          }
        } else {
          persist(provider, models, endpoint, nextDiscovered);
        }
      }
    } catch (error) {
      report(explainFailure(provider, describe(error)).message);
    } finally {
      setRefreshingModels(false);
    }
  }

  function updateEndpoint(patch: Partial<EndpointConfig>) {
    if (busy) return;
    const nextCustom = { ...endpoint, ...patch };
    setEndpoint(nextCustom);
    persist(provider, models, nextCustom);
    void refreshStatuses(nextCustom);
  }

  async function importConfig() {
    if (busy) return;
    const found = await importLocalEndpoint();
    if (!found) {
      report("未找到 ~/.claude/settings.json 或 ~/.gemini/.env 中的可用 API 配置");
      return;
    }
    report("");
    setEndpoint(found);
    setEditingApi(false);
    persist(provider, models, found);
    await refreshStatuses(found);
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
    }
  }

  function pickCurrentPage(promptText?: string) {
    if (busy) return;
    const tab = active();
    if (!isWebTab(tab)) {
      report("请在普通窗口打开网页");
      return;
    }
    setLiveTab(tab);
    attach(tab);
    report("");
    if (promptText !== undefined) edit(promptText);
  }

  function toggleAttach() {
    if (busy) return;
    if (attached) {
      attach(null);
      return;
    }
    pickCurrentPage();
  }

  function send(value: string) {
    const text = value.trim();
    if (!text || pending) return;
    if (text.length > 3000) return report("请将问题缩短到 3000 字以内");
    void perform(async () => {
      const token = generation;
      const tab = active();
      if (tab?.private) throw Error("请在普通窗口使用 Chat");
      const page = attached ? await capture(attached) : undefined;
      if (token !== generation) throw Error("已停止");
      origin.current = tab;
      const userTurn: Turn = page
        ? { role: "user", text, page: { title: page.tab.title, url: page.tab.url } }
        : { role: "user", text };
      const next: Turn[] = [...messages.slice(-38), userTurn];
      const history: Message[] = next.map((item) => ({ role: item.role, text: item.text }));
      const prompt = request(history, page);
      if (current) throw Error("请等待上一次回复结束");
      const dshPatch = provider === "DeepSeek" && model ? await prepareDshPatch(model) : undefined;
      const task = isHttpProvider(provider)
        ? runHttp(provider, model, prompt, endpoint)
        : run(command(provider, model, prompt, dshPatch), providerInfo?.bin);
      current = task;
      edit("");
      attach(null);
      if (customApi && apiReady) setEditingApi(false);
      setMessages(next);
      try {
        const reply = await task.result;
        const action = proposal(reply, page);
        propose(action);
        setMessages([...next, { role: "assistant", text: action ? "已为你准备好操作，确认后执行：" : reply }]);
      } catch (error) {
        setMessages(messages);
        edit(text);
        throw error;
      } finally {
        current = undefined;
      }
    });
  }

  function confirm() {
    if (!pending) return;
    void perform(async () => {
      propose(undefined);
      const tab = origin.current;
      if (!tab || !sameTab(tab, active())) throw Error("当前标签页已变化，操作已取消");
      if (pending.url) {
        if (!(await open(pending.url, { windowId: tab.windowId, profile: tab.profile })))
          throw Error("无法打开新标签页");
      } else if (pending.page && pending.row) {
        const { page, row } = pending;
        checkTarget(page, row, await capture(page.tab));
        const result = (await call("tabs.click", { tab: page.tab.id, ref: row.ref })) as { clicked: boolean };
        if (!result.clicked) throw Error("页面元素无法安全点击");
      } else throw Error("未知操作");
      setMessages([...messages.slice(0, -1), { role: "assistant", text: "已执行 · **" + pending.label + "**" }]);
    });
  }

  const meta = pending ? proposalMeta(pending) : null;
  const setupHint =
    providerInfo?.hint && providerInfo.state !== "ready" && providerInfo.state !== "installed"
      ? providerInfo.hint
      : "";

  return (
    <div class="relative flex flex-col size-full bg-background text-foreground">
      <div class="flex flex-row items-center justify-between gap-1.5 shrink-0 h-[41px] pl-2.5 pr-2 bg-surface/30 border-b border-border/45">
        <div class="flex flex-row items-center gap-1.5 min-w-0 flex-1">
          <div
            class={
              "flex flex-row items-center gap-1.5 h-7 pl-2.5 pr-2 rounded-full border cursor-pointer shrink-0 max-w-[116px] " +
              (menu === "provider"
                ? "bg-selected border-border"
                : "bg-surface/65 hover:bg-surface-hover active:bg-selected border-border/50 hover:border-border/85")
            }
            onClick={() => !busy && show(menu === "provider" ? null : "provider")}
          >
            <div class={dotClass(providerInfo?.state)} />
            <div class="text-[12.5px] font-medium text-foreground truncate">{provider}</div>
            <Icon name="ChevronDown" size={10} color="muted" />
          </div>
          <div
            class={
              "flex flex-row items-center gap-1 h-7 pl-2.5 pr-2 rounded-full border cursor-pointer min-w-0 flex-1 max-w-[152px] " +
              (menu === "model"
                ? "bg-selected border-border"
                : "bg-surface/45 hover:bg-surface-hover active:bg-selected border-border/45 hover:border-border/85")
            }
            onClick={() => !busy && show(menu === "model" ? null : "model")}
          >
            <div class="text-[12px] font-medium text-muted truncate flex-1">{activeModelLabel}</div>
            <Icon name="ChevronDown" size={10} color="muted" />
          </div>
        </div>
        <div class="flex flex-row items-center gap-0.5 shrink-0">
          <div class={headerIconButton} onClick={() => reset(provider)}>
            <Icon name="Plus" size={13} color="muted" />
          </div>
          <div class={headerIconButton} onClick={() => void toggle()}>
            <Icon name="XMark" size={12} color="muted" />
          </div>
        </div>
      </div>

      {localServer && !model ? (
        <div class="flex flex-row items-center justify-between gap-2 mx-3 mt-1 px-3 py-1.5 rounded-xl bg-surface/75 border border-border/60 shrink-0">
          <div class="text-[11.5px] text-muted truncate">
            {providerInfo?.hint || "点击上方模型菜单选择或输入本地模型"}
          </div>
          <div
            class="text-[11px] font-medium text-accent hover:opacity-80 cursor-pointer shrink-0"
            onClick={() => !busy && show("model")}
          >
            选择模型
          </div>
        </div>
      ) : null}

      {customApi ? (
        apiReady && !editingApi ? (
          <div class="flex flex-row items-center justify-between gap-2 mx-3 mt-1 px-3 py-1.5 rounded-xl bg-surface/70 border border-border/60 shrink-0">
            <div class="flex flex-row items-center gap-1.5 min-w-0">
              <div class="size-1.5 rounded-full bg-success shrink-0" />
              <div class="text-[11.5px] text-muted truncate">{hostOf(endpoint.baseUrl)}</div>
            </div>
            <div
              class="text-[11px] font-medium text-muted hover:text-foreground cursor-pointer shrink-0"
              onClick={() => !busy && setEditingApi(true)}
            >
              接口设置
            </div>
          </div>
        ) : (
          <div class="flex flex-col gap-2 mx-3 mt-1 p-3 rounded-2xl bg-surface/80 border border-border/70 shrink-0">
            <div class="flex flex-row items-center justify-between gap-2">
              <div class="flex flex-row items-center gap-1">
                <div
                  class={
                    "px-2 py-0.5 rounded-full text-[11px] cursor-pointer " +
                    (!endpoint.anthropic ? "bg-foreground text-background font-medium" : "text-muted hover:bg-surface-hover")
                  }
                  onClick={() => updateEndpoint({ anthropic: false })}
                >
                  OpenAI 兼容
                </div>
                <div
                  class={
                    "px-2 py-0.5 rounded-full text-[11px] cursor-pointer " +
                    (endpoint.anthropic ? "bg-foreground text-background font-medium" : "text-muted hover:bg-surface-hover")
                  }
                  onClick={() => updateEndpoint({ anthropic: true })}
                >
                  Anthropic
                </div>
              </div>
              <div
                class="px-2 py-0.5 rounded-full bg-accent/14 hover:bg-accent/22 text-[11px] font-medium text-accent cursor-pointer"
                onClick={() => void importConfig()}
              >
                导入本机配置
              </div>
            </div>
            <TextInput
              class="border-0 bg-background/70 px-2.5 h-7 rounded-lg"
              value={endpoint.baseUrl}
              placeholder="接口地址（如 https://api.openai.com/v1）"
              onChange={(v: string) => updateEndpoint({ baseUrl: v })}
            />
            <TextInput
              class="border-0 bg-background/70 px-2.5 h-7 rounded-lg"
              value={model}
              placeholder="模型 ID（如 gpt-4.1 / claude-sonnet-4-5）"
              onChange={(v: string) => updateModel(v)}
            />
            <div class="flex flex-row items-center gap-2">
              <div class="flex-1 min-w-0">
                <TextInput
                  class="border-0 bg-background/70 px-2.5 h-7 rounded-lg"
                  value={endpoint.apiKey || ""}
                  placeholder="API Key（本地免密端口可留空）"
                  onChange={(v: string) => updateEndpoint({ apiKey: v })}
                />
              </div>
              {apiReady ? (
                <div
                  class="flex items-center justify-center h-7 px-3 rounded-lg bg-foreground text-background text-[12px] font-medium cursor-pointer shrink-0"
                  onClick={() => setEditingApi(false)}
                >
                  完成
                </div>
              ) : null}
            </div>
          </div>
        )
      ) : null}

      {!messages.length ? (
        <div
          class={
            "flex flex-col flex-1 min-h-0 items-center justify-center px-5 pb-4 gap-5 " +
            (menu ? "opacity-35" : "")
          }
        >
          <div class="flex flex-col items-center gap-2.5 text-center">
            <div class="flex items-center justify-center size-11 rounded-2xl bg-surface/85 border border-border/60 shadow-2xs">
              <Icon name="Sparkles" size={20} color="accent" />
            </div>
            <div class="text-[18px] font-semibold text-foreground">有什么可以帮你？</div>
            <div class="text-[12.5px] leading-relaxed text-muted text-center max-w-[248px]">
              {setupHint
                ? setupHint
                : webTab
                  ? "随时询问 " + provider + "，或结合「" + hostOf(webTab.url) + "」开始对话"
                  : "与本机 " + provider + " 对话，按需附加当前页或确认执行操作"}
            </div>
          </div>
          <div class="flex flex-col items-center gap-2 w-full">
            <div class={starterPill} onClick={() => !menu && pickCurrentPage("总结当前页的三个要点")}>
              <Icon name="Sparkles" size={13} color="accent" />
              <div>总结当前页要点</div>
            </div>
            <div class={starterPill} onClick={() => !menu && pickCurrentPage("提炼当前页的核心结论与关键信息")}>
              <Icon name="Reader" size={13} color="muted" />
              <div>提炼核心结论</div>
            </div>
            <div
              class={starterPill}
              onClick={() => {
                if (menu || busy) return;
                report("");
                edit("搜索 ");
              }}
            >
              <Icon name="Search" size={13} color="muted" />
              <div>搜索相关网页</div>
            </div>
          </div>
        </div>
      ) : (
        <div
          class={
            "flex flex-col flex-1 min-h-0 gap-4 px-3.5 py-3.5 overflow-y-scroll " +
            (menu ? "opacity-35" : "")
          }
        >
          {messages.map((m, i) =>
            m.role === "user" ? (
              <div key={i} class="flex flex-col items-end gap-1 w-full">
                {m.page ? (
                  <div class="flex flex-row items-center gap-1.5 px-2.5 py-0.5 rounded-full bg-surface/75 border border-border/50 max-w-[82%]">
                    <Favicon url={m.page.url} title={m.page.title} size={11} />
                    <div class="text-[11px] text-muted truncate">
                      {m.page.title || hostOf(m.page.url)}
                    </div>
                  </div>
                ) : null}
                <div class="max-w-[86%] px-3.5 py-2.5 rounded-[18px] rounded-br-md bg-surface border border-border/60 text-[13.5px] leading-relaxed text-foreground">
                  {m.text}
                </div>
              </div>
            ) : (
              <div key={i} class="flex flex-col gap-1.5 w-full px-0.5">
                <Markdown source={m.text} />
              </div>
            ),
          )}
          {busy ? (
            <div class="flex flex-row items-center gap-2 px-1 py-0.5">
              <Icon name="Sparkles" size={12} color="accent" />
              <div class="text-[12px] font-medium text-muted">
                {provider + (model ? " · " + activeModelLabel : "") + " 正在思考…"}
              </div>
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
          {fallback ? (
            <div class="flex flex-row justify-end">
              <div
                class="px-2.5 py-1 rounded-full bg-surface hover:bg-surface-hover border border-border/70 text-[11px] font-medium text-foreground cursor-pointer"
                onClick={() => {
                  select(fallback);
                  persist(fallback);
                  report("");
                }}
              >
                {"切换到已就绪的 " + fallback}
              </div>
            </div>
          ) : null}
        </div>
      ) : null}

      {pending && meta ? (
        <div class="flex flex-col gap-2.5 mx-3 mb-2 p-3 rounded-2xl bg-elevated border border-border/80 shadow-xs shrink-0">
          <div class="flex flex-row items-start gap-2.5">
            <div class="flex items-center justify-center size-7 rounded-lg bg-accent/14 shrink-0 mt-0.5">
              <Icon name={meta.icon} size={14} color="accent" />
            </div>
            <div class="flex flex-col gap-0.5 min-w-0 flex-1">
              <div class="text-[11px] font-medium text-muted">{meta.heading}</div>
              <div class="text-[13px] font-medium text-foreground leading-snug">{meta.target}</div>
            </div>
          </div>
          <div class="flex flex-row justify-end gap-1.5">
            <div
              class="flex items-center justify-center h-7 px-3 rounded-full border border-border/70 hover:bg-surface-hover text-[12px] font-medium text-muted hover:text-foreground cursor-pointer"
              onClick={() => {
                propose(undefined);
                setMessages([...messages.slice(0, -1), { role: "assistant", text: "已取消该操作。" }]);
              }}
            >
              取消
            </div>
            <div
              class="flex flex-row items-center justify-center gap-1 h-7 px-3.5 rounded-full bg-foreground hover:opacity-90 text-background text-[12px] font-medium cursor-pointer"
              onClick={confirm}
            >
              <div>确认执行</div>
              <Icon name="ArrowUpRight" size={11} color="background" />
            </div>
          </div>
        </div>
      ) : null}

      <div class="relative shrink-0 mx-3 mb-3 rounded-[20px] border border-border/80 shadow-sm overflow-hidden">
        <LiquidGlass radius={20} />
        <div class="relative flex flex-col gap-2 px-3 pt-2.5 pb-2.5">
          <TextInput
            class="border-0 px-0.5 h-7"
            value={draft}
            placeholder={pending ? "请先确认或取消上方操作…" : "询问 " + provider + "…"}
            onChange={(v: string) => {
              if (!busy) edit(v);
            }}
            onSubmit={send}
          />
          <div class="flex flex-row items-center justify-between gap-2">
            {attached ? (
              <div
                class="flex flex-row items-center gap-1.5 h-7 pl-2 pr-2 rounded-full bg-accent/14 hover:bg-accent/22 border border-accent/30 min-w-0 max-w-[216px] cursor-pointer"
                onClick={toggleAttach}
              >
                <Favicon url={attached.url} title={attached.title} size={13} />
                <div class="text-[12px] font-medium text-foreground truncate">
                  {attached.title || hostOf(attached.url)}
                </div>
                <Icon name="XMark" size={10} color="muted" />
              </div>
            ) : (
              <div
                class="flex flex-row items-center gap-1.5 h-7 px-2.5 rounded-full border border-border/75 bg-surface/55 hover:bg-surface-hover min-w-0 max-w-[208px] cursor-pointer"
                onClick={toggleAttach}
              >
                {webTab ? (
                  <Favicon url={webTab.url} title={webTab.title} size={12} />
                ) : (
                  <Icon name="Plus" size={11} color="muted" />
                )}
                <div class="text-[12px] font-medium text-muted truncate">
                  {webTab ? "当前页 · " + hostOf(webTab.url) : "当前页"}
                </div>
              </div>
            )}
            {busy ? (
              <div
                class="flex items-center justify-center size-7 rounded-full bg-foreground/12 hover:bg-foreground/20 shrink-0 cursor-pointer"
                onClick={() => {
                  generation++;
                  current?.stop();
                }}
              >
                <div class="size-2.5 rounded-[2px] bg-foreground" />
              </div>
            ) : (
              <div
                class={
                  "flex items-center justify-center size-7 rounded-full shrink-0 " +
                  (canSend
                    ? "bg-foreground hover:opacity-85 cursor-pointer shadow-2xs"
                    : "bg-foreground/10 opacity-50 cursor-default")
                }
                onClick={() => canSend && send(draft)}
              >
                <Icon name="ArrowUp" size={13} color={canSend ? "background" : "muted"} />
              </div>
            )}
          </div>
        </div>
      </div>

      {menu ? (
        <div
          class="absolute top-[41px] inset-x-0 bottom-0 occlude"
          onClick={() => show(null)}
        />
      ) : null}

      {menu === "provider" ? (
        <div class="absolute top-[43px] left-2.5 w-[240px] rounded-2xl border border-border/80 shadow-lg overflow-hidden occlude">
          <LiquidGlass radius={16} />
          <div class="relative flex flex-col p-1.5 gap-0.5 max-h-[360px] overflow-y-scroll bg-elevated/92">
            <div class="flex flex-row items-center justify-between px-2.5 pt-1 pb-0.5">
              <div class="text-[11px] font-medium text-muted">本机 CLI 工具</div>
              <div
                class="flex flex-row items-center gap-1 text-[11px] text-muted hover:text-foreground cursor-pointer"
                onClick={() => void refreshStatuses()}
              >
                <Icon name="Reload" size={10} color="muted" />
                <div>检测</div>
              </div>
            </div>
            {cliProviders.map((name) => {
              const chosen = name === provider;
              const info = statuses[name];
              return (
                <div
                  key={name}
                  class={
                    "flex flex-row items-center justify-between h-8 px-2.5 rounded-lg text-[13px] cursor-pointer " +
                    (chosen
                      ? "bg-selected font-medium text-foreground"
                      : "text-foreground hover:bg-surface-hover")
                  }
                  onClick={() => (chosen ? show("model") : reset(name))}
                >
                  <div class="flex flex-row items-center gap-2 min-w-0">
                    <div class={dotClass(info?.state)} />
                    <div class="truncate">{name}</div>
                  </div>
                  <div class="flex flex-row items-center gap-1.5 shrink-0">
                    {info?.badge ? <div class={badgeClass(info.state)}>{info.badge}</div> : null}
                    {chosen ? <Icon name="Check" size={12} color="accent" /> : null}
                  </div>
                </div>
              );
            })}
            <div class="px-2.5 pt-2 pb-0.5 mt-0.5 border-t border-border/50 text-[11px] font-medium text-muted">
              本地服务与自定义接口
            </div>
            {httpProviders.map((name) => {
              const chosen = name === provider;
              const info = statuses[name];
              return (
                <div
                  key={name}
                  class={
                    "flex flex-row items-center justify-between h-8 px-2.5 rounded-lg text-[13px] cursor-pointer " +
                    (chosen
                      ? "bg-selected font-medium text-foreground"
                      : "text-foreground hover:bg-surface-hover")
                  }
                  onClick={() => (chosen ? show("model") : reset(name))}
                >
                  <div class="flex flex-row items-center gap-2 min-w-0">
                    <div class={dotClass(info?.state)} />
                    <div class="truncate">{name}</div>
                  </div>
                  <div class="flex flex-row items-center gap-1.5 shrink-0">
                    {info?.badge ? <div class={badgeClass(info.state)}>{info.badge}</div> : null}
                    {chosen ? <Icon name="Check" size={12} color="accent" /> : null}
                  </div>
                </div>
              );
            })}
            <div class="flex flex-row items-center justify-between px-2.5 pt-1.5 pb-1 mt-0.5 border-t border-border/50">
              <div class="text-[11px] text-muted">切换工具将开启新对话</div>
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
        <div class="absolute top-[43px] left-2.5 right-2.5 rounded-2xl border border-border/80 shadow-lg overflow-hidden occlude">
          <LiquidGlass radius={16} />
          <div class="relative flex flex-col p-2 gap-1.5 bg-elevated/92">
            <div class="flex flex-row items-center justify-between px-1.5 pt-0.5">
              <div class="text-[11px] font-medium text-muted">{provider + " 模型"}</div>
              <div class="flex flex-row items-center gap-2.5">
                {customApi ? (
                  <div
                    class="text-[11px] text-muted hover:text-foreground cursor-pointer"
                    onClick={() => {
                      show(null);
                      setEditingApi(true);
                    }}
                  >
                    接口设置
                  </div>
                ) : null}
                {refreshable ? (
                  <div
                    class="flex flex-row items-center gap-1 text-[11px] text-muted hover:text-foreground cursor-pointer"
                    onClick={() => void refreshModelsList()}
                  >
                    <Icon name="Reload" size={10} color="muted" />
                    <div>{refreshingModels ? "刷新中…" : "刷新列表"}</div>
                  </div>
                ) : null}
              </div>
            </div>

            <TextInput
              class="border-0 bg-background/75 px-2.5 h-7 rounded-lg"
              value={model}
              placeholder={modelPlaceholder(provider)}
              onChange={(v: string) => updateModel(v)}
              onSubmit={() => show(null)}
            />

            <div class="flex flex-col gap-0.5 max-h-[268px] overflow-y-scroll">
              {allowsDefaultModel(provider) ? (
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

              {!allowsDefaultModel(provider) && !modelOptions.length ? (
                <div class="px-2.5 py-2 text-[11.5px] leading-relaxed text-muted">
                  {providerInfo?.hint || "可在上方直接输入模型 ID，或点击右上角刷新列表"}
                </div>
              ) : null}
            </div>
          </div>
        </div>
      ) : null}
    </div>
  );
}
