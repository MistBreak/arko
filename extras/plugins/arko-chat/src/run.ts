import { spawn, kill, output, exit, write, closeStdin } from "arko/process";
import { exists, paths, readText, writeText } from "arko/fs";
import { chunk, close, end, fetch } from "arko/net";
import { get, set } from "arko/storage";
import { get as getSecret, remove as removeSecret, set as setSecret } from "arko/secrets";
import { attach as attachCdp, detach as detachCdp, send as sendCdp } from "arko/cdp";

import {
  PROVIDER_META,
  answer,
  apiCapableProviders,
  createSseParser,
  effectiveEndpoint,
  filterOpenCodeModelIds,
  httpAnswerDetailed,
  httpChatRequest,
  isOpenCodeProvider,
  isProvider,
  migrateLegacyModel,
  modelsUrl,
  parseAgyModels,
  parseImportedConfig,
  parseOpenAiModels,
  parseOpenCodeModels,
  providers,
  secretKeyFor,
  splitThinkTags,
  supportsApiKey,
  supportsCli,
  validModelId,
} from "./chat";
import type {
  ApiKeyMap,
  EndpointConfig,
  Message,
  ModelOption,
  Page,
  PageExtract,
  Prefs,
  Provider,
  ProviderEndpointMap,
  ProviderModeMap,
  ProviderStatus,
  Tab,
} from "./chat";
import { buildPiHttpRequest, createPiSseParser, stripPiToolBlocks } from "./pi";
import type { PiModelTurnResult, PiToolStep, PiTurnMessage } from "./pi";

type ProcEvent =
  | { id: number; stream: "stdout" | "stderr"; data: string }
  | { id: number; code: number | null };
type NetChunkEvent = { id: number; data: string };
type NetEndEvent = { id: number; error: string | null };

export type StreamPartial = { text: string; reasoning?: string };
export type SavedSession = {
  id: string;
  title: string;
  updatedAt: number;
  provider: Provider;
  model?: string;
  turns: Array<
    Message & {
      pages?: Array<{ title: string; url: string }>;
      provider?: string;
      model?: string;
      harness?: string;
      steps?: PiToolStep[];
    }
  >;
};

const PREFS_KEY = "prefs_v2";
const LEGACY_PREFS_KEY = "prefs";
const SESSIONS_KEY = "chat_sessions_v1";
const DSH_PATCH_FILE = "dsh-model.yml";
const memorySecrets = new Map<string, string>();

const PAGE_EXTRACT_SCRIPT = `(() => {
  const clean = (s, cap) => String(s || "").replace(/\\u00a0/g, " ").replace(/[ \\t]+/g, " ").replace(/\\n{3,}/g, "\\n\\n").trim().slice(0, cap);
  const selection = clean(window.getSelection ? window.getSelection().toString() : "", 3500);
  const metaDesc = document.querySelector('meta[name="description"],meta[property="og:description"]');
  const description = clean(metaDesc ? metaDesc.getAttribute("content") : "", 500);
  const root = document.querySelector("article, main, [role='main'], .markdown-body, .post-content, .article-content") || document.body;
  let excerpt = "";
  if (root) {
    const raw = clean(root.innerText || root.textContent || "", 13000);
    excerpt = raw.length >= 160 || root === document.body ? raw : clean(document.body ? document.body.innerText : "", 13000);
  }
  return { selection, description, excerpt };
})()`;

function homeDir(): string | null {
  try {
    return paths().homeDir;
  } catch {
    return null;
  }
}

function storageDir(): string | null {
  try {
    return paths().storageDir;
  } catch {
    return null;
  }
}

function expandHome(raw: string, home: string | null) {
  if (!home) return raw;
  if (raw === "~") return home;
  if (raw.startsWith("~/")) return home + raw.slice(1);
  return raw;
}

function candidates(program: string, home: string | null): string[] {
  const map: Record<string, string[]> = {
    agy: [
      "~/.local/bin/agy",
      "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
      "~/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
      "/opt/homebrew/bin/agy",
      "/usr/local/bin/agy",
    ],
    codex: ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "~/.local/bin/codex"],
    claude: ["~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"],
    dsh: [
      "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh",
      "~/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh",
      "~/.local/bin/dsh",
      "/opt/homebrew/bin/dsh",
      "/usr/local/bin/dsh",
    ],
    opencode: [
      "~/.opencode/bin/opencode",
      "~/.local/bin/opencode",
      "/opt/homebrew/bin/opencode",
      "/usr/local/bin/opencode",
    ],
    pi: [
      "~/.local/bin/pi",
      "/opt/homebrew/bin/pi",
      "/usr/local/bin/pi",
      "~/.npm-global/bin/pi",
      "~/.bun/bin/pi",
    ],
  };
  return (map[program] || [])
    .filter((item) => home || !item.startsWith("~"))
    .map((item) => expandHome(item, home));
}

async function safeExists(path: string) {
  try {
    return Boolean(await exists(path));
  } catch {
    return false;
  }
}

async function safeRead(path: string) {
  try {
    if (!(await safeExists(path))) return;
    return await readText(path);
  } catch {
    return;
  }
}

export async function resolveExecutable(program: string) {
  const home = homeDir();
  for (const candidate of candidates(program, home)) {
    if (await safeExists(candidate)) return candidate;
  }
}

export async function prepareDshPatch(model: string): Promise<string | undefined> {
  const picked = model.trim();
  if (!picked || !validModelId(picked)) return;
  const dir = storageDir();
  if (!dir) return;
  const payload = JSON.stringify([{ id: "agent-default-model", config: { model: picked } }]) + "\n";
  await writeText(DSH_PATCH_FILE, payload);
  return dir.replace(/\/+$/, "") + "/" + DSH_PATCH_FILE;
}

export async function extractPageContent(tabId: string): Promise<PageExtract | undefined> {
  let sessionId = 0;
  try {
    const attached = (await Promise.race([
      attachCdp(tabId),
      new Promise<never>((_, reject) => setTimeout(() => reject(Error("cdp timeout")), 1500)),
    ])) as { session?: number } | undefined;
    if (!attached || typeof attached.session !== "number") return;
    sessionId = attached.session;
    const evaluated = (await Promise.race([
      sendCdp(
        sessionId,
        "Runtime.evaluate",
        {
          expression: PAGE_EXTRACT_SCRIPT,
          returnByValue: true,
          awaitPromise: false,
        },
        null as unknown as string,
      ),
      new Promise<never>((_, reject) => setTimeout(() => reject(Error("eval timeout")), 1500)),
    ])) as Record<string, any> | undefined;
    const val = evaluated?.result?.value;
    if (!val || typeof val !== "object") return;
    return {
      selection: typeof val.selection === "string" ? val.selection : undefined,
      description: typeof val.description === "string" ? val.description : undefined,
      excerpt: typeof val.excerpt === "string" ? val.excerpt : undefined,
    };
  } catch {
    return;
  } finally {
    if (sessionId) {
      await detachCdp(sessionId).catch(() => {});
    }
  }
}

export function run(
  [program, ...args]: string[],
  resolvedBin?: string,
  timeoutMs = 180000,
  onProgress?: (partial: StreamPartial) => void,
) {
  let stop = () => {};
  const result = new Promise<string>((resolve, reject) => {
    let id = 0,
      done = false,
      stdout = "",
      stderr = "";
    const early: ProcEvent[] = [];
    const terminate = (pid: number) => kill(pid, "kill").catch(() => {});
    function finish(error?: unknown, text = "") {
      if (done) return;
      done = true;
      clearTimeout(timer);
      offOutput();
      offExit();
      if (id) void terminate(id);
      if (error) reject(error);
      else resolve(text);
    }
    function emitPartial() {
      if (!onProgress || !stdout) return;
      try {
        const preview = program === "opencode" ? answer("opencode", stdout) : stdout.trimStart();
        if (!preview) return;
        const split = splitThinkTags(preview);
        onProgress({ text: stripPiToolBlocks(split.text), reasoning: split.reasoning || undefined });
      } catch {}
    }
    function receive(event: ProcEvent) {
      if (done) return;
      if (!id) {
        if (early.length >= 256) return finish(Error("工具启动时输出过多"));
        early.push(event);
        return;
      }
      if (event.id !== id) return;
      if ("data" in event) {
        if (event.stream === "stderr") stderr = (stderr + event.data).slice(-500);
        else {
          stdout += event.data;
          emitPartial();
        }
        if (stdout.length > 320000) finish(Error("回复过长，请缩小问题范围"));
        return;
      }
      id = 0;
      try {
        const text = answer(program, stdout);
        if (event.code !== 0 || !text)
          throw Error(program + " 未返回有效回答，请检查登录或改用 API Key。" + stderr);
        finish(undefined, text);
      } catch (error) {
        finish(error);
      }
    }
    const offOutput = output.on(receive);
    const offExit = exit.on(receive);
    const timer = setTimeout(() => finish(Error("等待超时，请检查网络连接或登录状态")), timeoutMs);
    stop = () => finish(Error("已停止"));
    void Promise.resolve()
      .then(async () => {
        if (done) return;
        const piped = ["codex", "claude"].includes(program);
        const input = piped ? args.pop() : undefined;
        if (program === "codex") args.push("-");
        let started: { id: number };
        try {
          started = await spawn(resolvedBin || program, args, { cwd: "." });
        } catch (firstError) {
          if (done || resolvedBin || !/wasn't found on PATH/i.test(String(firstError))) throw firstError;
          const fallback = await resolveExecutable(program);
          if (!fallback || done) throw firstError;
          started = await spawn(fallback, args, { cwd: "." });
        }
        if (done) return terminate(started.id);
        id = started.id;
        for (const event of early) receive(event);
        early.length = 0;
        if (done) return;
        if (input) await write(id, input + "\n");
        if (!done) closeStdin(id);
      })
      .catch(finish);
  });
  return { result, stop: () => stop() };
}

export function runHttpChat(
  provider: Provider,
  model: string,
  messages: Message[],
  endpoint: EndpointConfig,
  pages: Page[] = [],
  onProgress?: (partial: StreamPartial) => void,
  openTabs?: Tab[],
) {
  let stop = () => {};
  const result = new Promise<StreamPartial>((resolve, reject) => {
    let done = false;
    let streamId = 0;
    let offChunk = () => {};
    let offEnd = () => {};
    const earlyChunks: NetChunkEvent[] = [];
    let earlyEnd: NetEndEvent | undefined;

    function cleanup() {
      offChunk();
      offEnd();
      if (streamId) {
        try {
          close?.(streamId);
        } catch {}
        streamId = 0;
      }
    }

    function finish(error?: unknown, out?: StreamPartial) {
      if (done) return;
      done = true;
      cleanup();
      if (error) reject(error);
      else resolve(out || { text: "" });
    }

    stop = () => finish(Error("已停止"));

    void Promise.resolve()
      .then(async () => {
        const prepared = httpChatRequest(provider, model, messages, endpoint, pages, true, openTabs);
        const parser = createSseParser(prepared.anthropic);
        let status = 200;

        if (chunk?.on && end?.on) {
          offChunk = chunk.on((ev: NetChunkEvent) => {
            if (done) return;
            if (!streamId) {
              if (earlyChunks.length < 512) earlyChunks.push(ev);
              return;
            }
            if (ev.id !== streamId) return;
            const snap = parser.feed(ev.data);
            if (status >= 200 && status < 300) onProgress?.(snap);
          });
          offEnd = end.on((ev: NetEndEvent) => {
            if (done) return;
            if (!streamId) {
              earlyEnd = ev;
              return;
            }
            if (ev.id !== streamId) return;
            streamId = 0;
            if (ev.error) {
              finish(Error(ev.error));
              return;
            }
            try {
              finish(undefined, parser.finish(status));
            } catch (err) {
              finish(err);
            }
          });
        }

        const response = (await fetch(prepared.url, {
          method: "POST",
          headers: prepared.headers,
          body: prepared.body,
          timeoutMs: 180000,
          stream: Boolean(chunk?.on && end?.on),
        })) as { id?: number; status: number; body?: string };

        if (done) {
          if (typeof response?.id === "number") {
            try {
              close?.(response.id);
            } catch {}
          }
          return;
        }

        status = response.status;
        if (typeof response?.id === "number" && chunk?.on && end?.on) {
          streamId = response.id;
          for (const ev of earlyChunks) {
            if (ev.id === streamId) {
              const snap = parser.feed(ev.data);
              if (status >= 200 && status < 300) onProgress?.(snap);
            }
          }
          earlyChunks.length = 0;
          if (earlyEnd && earlyEnd.id === streamId) {
            streamId = 0;
            if (earlyEnd.error) finish(Error(earlyEnd.error));
            else finish(undefined, parser.finish(status));
          }
          return;
        }

        const answered = httpAnswerDetailed(response.status, response.body || "");
        onProgress?.(answered);
        finish(undefined, answered);
      })
      .catch(finish);
  });
  return { result, stop: () => stop() };
}

export function runPiHttpTurn(
  provider: Provider,
  model: string,
  conversation: PiTurnMessage[],
  endpoint: EndpointConfig,
  systemPrompt: string,
  useNativeTools = true,
  onProgress?: (partial: StreamPartial) => void,
) {
  let stop = () => {};
  const result = new Promise<PiModelTurnResult>((resolve, reject) => {
    let done = false;
    let streamId = 0;
    let offChunk = () => {};
    let offEnd = () => {};
    const earlyChunks: NetChunkEvent[] = [];
    let earlyEnd: NetEndEvent | undefined;

    function cleanup() {
      offChunk();
      offEnd();
      if (streamId) {
        try {
          close?.(streamId);
        } catch {}
        streamId = 0;
      }
    }

    function finish(error?: unknown, out?: PiModelTurnResult) {
      if (done) return;
      done = true;
      cleanup();
      if (error) reject(error);
      else resolve(out || { text: "", toolCalls: [] });
    }

    stop = () => finish(Error("已停止"));

    void Promise.resolve()
      .then(async () => {
        const prepared = buildPiHttpRequest(
          provider,
          model,
          conversation,
          endpoint,
          systemPrompt,
          useNativeTools,
          true,
        );
        const parser = createPiSseParser(prepared.anthropic);
        let status = 200;

        if (chunk?.on && end?.on) {
          offChunk = chunk.on((ev: NetChunkEvent) => {
            if (done) return;
            if (!streamId) {
              if (earlyChunks.length < 512) earlyChunks.push(ev);
              return;
            }
            if (ev.id !== streamId) return;
            const snap = parser.feed(ev.data);
            if (status >= 200 && status < 300) onProgress?.(snap);
          });
          offEnd = end.on((ev: NetEndEvent) => {
            if (done) return;
            if (!streamId) {
              earlyEnd = ev;
              return;
            }
            if (ev.id !== streamId) return;
            streamId = 0;
            if (ev.error) {
              finish(Error(ev.error));
              return;
            }
            try {
              finish(undefined, parser.finish(status));
            } catch (err) {
              finish(err);
            }
          });
        }

        const response = (await fetch(prepared.url, {
          method: "POST",
          headers: prepared.headers,
          body: prepared.body,
          timeoutMs: 180000,
          stream: Boolean(chunk?.on && end?.on),
        })) as { id?: number; status: number; body?: string };

        if (done) {
          if (typeof response?.id === "number") {
            try {
              close?.(response.id);
            } catch {}
          }
          return;
        }

        status = response.status;
        if (typeof response?.id === "number" && chunk?.on && end?.on) {
          streamId = response.id;
          for (const ev of earlyChunks) {
            if (ev.id === streamId) {
              const snap = parser.feed(ev.data);
              if (status >= 200 && status < 300) onProgress?.(snap);
            }
          }
          earlyChunks.length = 0;
          if (earlyEnd && earlyEnd.id === streamId) {
            streamId = 0;
            if (earlyEnd.error) finish(Error(earlyEnd.error));
            else finish(undefined, parser.finish(status));
          }
          return;
        }

        parser.feed(response.body || "");
        const answered = parser.finish(response.status);
        onProgress?.({ text: answered.text, reasoning: answered.reasoning });
        finish(undefined, answered);
      })
      .catch(finish);
  });
  return { result, stop: () => stop() };
}

export function runHttp(
  provider: Provider,
  model: string,
  prompt: string,
  custom?: EndpointConfig,
) {
  const endpoint = custom || {
    baseUrl: PROVIDER_META[provider].defaultBaseUrl || "",
    model,
    anthropic: PROVIDER_META[provider].anthropic,
  };
  const task = runHttpChat(provider, model, [{ role: "user", text: prompt }], endpoint, []);
  return {
    result: task.result.then((res) => res.text),
    stop: task.stop,
  };
}

async function probeOllama(): Promise<ProviderStatus> {
  try {
    const res = await fetch("http://127.0.0.1:11434/api/tags", { timeoutMs: 600 });
    if (res.status < 200 || res.status >= 300) return { state: "offline", badge: "未启动" };
    const parsed = JSON.parse(res.body || "{}");
    const models = Array.isArray(parsed?.models)
      ? parsed.models.map((m: any) => String(m?.name || "").trim()).filter(Boolean)
      : [];
    return models.length
      ? { state: "ready", badge: "本地就绪", models, apiReady: true }
      : { state: "setup", badge: "无模型", hint: "Ollama 已启动，请执行 ollama pull 拉取模型" };
  } catch {
    return { state: "offline", badge: "未启动", hint: "打开本机 Ollama 客户端即可免密钥运行" };
  }
}

async function probeLmStudio(): Promise<ProviderStatus> {
  try {
    const res = await fetch("http://127.0.0.1:1234/v1/models", { timeoutMs: 600 });
    if (res.status < 200 || res.status >= 300) return { state: "offline", badge: "未启动" };
    const parsed = JSON.parse(res.body || "{}");
    const models = Array.isArray(parsed?.data)
      ? parsed.data.map((m: any) => String(m?.id || "").trim()).filter(Boolean)
      : [];
    return models.length
      ? { state: "ready", badge: "本地就绪", models, apiReady: true }
      : { state: "setup", badge: "无模型", hint: "LM Studio 服务已开启，请先加载模型" };
  } catch {
    return { state: "offline", badge: "未启动", hint: "在 LM Studio 开启 Local Server（端口 1234）即可使用" };
  }
}

async function readCodexHints(home: string | null): Promise<{ defaultModel?: string; models: string[] }> {
  if (!home) return { models: [] };
  const [configToml, cacheJson] = await Promise.all([
    safeRead(home + "/.codex/config.toml"),
    safeRead(home + "/.codex/models_cache.json"),
  ]);
  const models: string[] = [];
  let defaultModel: string | undefined;
  if (configToml) {
    const hit = /^\s*model\s*=\s*["']([a-zA-Z0-9_.:/-]+)["']\s*$/m.exec(configToml);
    if (hit?.[1] && validModelId(hit[1])) {
      defaultModel = hit[1];
      models.push(hit[1]);
    }
  }
  if (cacheJson) {
    try {
      const parsed = JSON.parse(cacheJson);
      const list = Array.isArray(parsed?.models) ? parsed.models : [];
      for (const item of list) {
        const slug = String(item?.slug || item?.id || "").trim();
        if (validModelId(slug) && !models.includes(slug)) models.push(slug);
      }
    } catch {}
  }
  return { defaultModel, models };
}

async function readClaudeHints(home: string | null): Promise<{ defaultModel?: string; models: string[] }> {
  if (!home) return { models: [] };
  const raw = await safeRead(home + "/.claude/settings.json");
  if (!raw) return { models: [] };
  try {
    const parsed = JSON.parse(raw);
    const env = parsed?.env && typeof parsed.env === "object" ? parsed.env : {};
    const candidatesList = [
      parsed?.model,
      env.ANTHROPIC_MODEL,
      env.ANTHROPIC_DEFAULT_SONNET_MODEL,
      env.ANTHROPIC_DEFAULT_OPUS_MODEL,
      env.ANTHROPIC_DEFAULT_HAIKU_MODEL,
    ]
      .map((item) => String(item || "").trim())
      .filter((item) => validModelId(item));
    const unique = [...new Set(candidatesList)];
    return { defaultModel: unique[0], models: unique };
  } catch {
    return { models: [] };
  }
}

async function readPiHints(home: string | null): Promise<{ defaultModel?: string; models: string[] }> {
  if (!home) return { models: [] };
  const [settingsRaw, modelsRaw] = await Promise.all([
    safeRead(home + "/.pi/agent/settings.json"),
    safeRead(home + "/.pi/agent/models.json"),
  ]);
  const models: string[] = [];
  let defaultModel: string | undefined;
  if (settingsRaw) {
    try {
      const parsed = JSON.parse(settingsRaw);
      const prov = typeof parsed?.defaultProvider === "string" ? parsed.defaultProvider.trim() : "";
      const mod = typeof parsed?.defaultModel === "string" ? parsed.defaultModel.trim() : "";
      const combined = prov && mod && !mod.includes("/") ? `${prov}/${mod}` : mod;
      if (combined && validModelId(combined)) {
        defaultModel = combined;
        models.push(combined);
      }
    } catch {}
  }
  if (modelsRaw) {
    try {
      const parsed = JSON.parse(modelsRaw);
      const provs = parsed?.providers && typeof parsed.providers === "object" ? parsed.providers : {};
      for (const [vendor, entry] of Object.entries<any>(provs)) {
        const list = Array.isArray(entry?.models) ? entry.models : [];
        for (const item of list) {
          const id = typeof item === "string" ? item.trim() : String(item?.id || "").trim();
          const full = id && !id.includes("/") ? `${vendor}/${id}` : id;
          if (full && validModelId(full) && !models.includes(full)) models.push(full);
        }
      }
    } catch {}
  }
  return { defaultModel, models };
}

async function readOpenCodeConfigModels(home: string | null): Promise<string[]> {
  if (!home) return [];
  const raw = await safeRead(home + "/.config/opencode/opencode.json");
  if (!raw) return [];
  try {
    const parsed = JSON.parse(raw);
    const out: string[] = [];
    if (typeof parsed?.model === "string" && validModelId(parsed.model, true)) {
      out.push(parsed.model.trim());
    }
    const provs = parsed?.provider && typeof parsed.provider === "object" ? parsed.provider : {};
    for (const [vendor, entry] of Object.entries<any>(provs)) {
      const modelsObj = entry?.models && typeof entry.models === "object" ? entry.models : {};
      for (const modelKey of Object.keys(modelsObj)) {
        const combined = `${vendor}/${modelKey}`;
        if (validModelId(combined, true) && !out.includes(combined)) out.push(combined);
      }
    }
    return out;
  } catch {
    return [];
  }
}

export async function refreshProviderModels(
  provider: Provider,
  resolvedBin?: string,
  endpoint?: EndpointConfig,
  transport: "http" | "cli" = "http",
): Promise<ModelOption[]> {
  if (provider === "Ollama") {
    const status = await probeOllama();
    return (status.models || []).map((id) => ({ id, label: id }));
  }
  if (provider === "LM Studio") {
    const status = await probeLmStudio();
    return (status.models || []).map((id) => ({ id, label: id }));
  }
  if (transport === "cli") {
    if (provider === "Antigravity") {
      const out = await run(["agy", "models"], resolvedBin, 15000).result;
      return parseAgyModels(out);
    }
    if (isOpenCodeProvider(provider)) {
      const raw = await run(["opencode", "models"], resolvedBin, 15000).result;
      return parseOpenCodeModels(provider, raw);
    }
    return [];
  }
  const baseUrl = (endpoint?.baseUrl || PROVIDER_META[provider].defaultBaseUrl || "").trim();
  if (!baseUrl) throw Error("请先填写接口地址");
  const url = modelsUrl(baseUrl);
  const headers: Record<string, string> = {};
  const key = (endpoint?.apiKey || "").trim();
  if (key && !/[\r\n]/.test(key)) {
    headers.authorization = "Bearer " + key;
    if (endpoint?.anthropic ?? PROVIDER_META[provider].anthropic) {
      headers["x-api-key"] = key;
      headers["anthropic-version"] = "2023-06-01";
    }
  }
  const res = await fetch(url, { headers, timeoutMs: 5000 });
  if (res.status < 200 || res.status >= 300) throw Error(`无法读取模型列表（HTTP ${res.status}）`);
  return parseOpenAiModels(res.body || "");
}

export async function probeLocal(
  custom?: EndpointConfig,
  apiKeys: ApiKeyMap = {},
  endpoints: ProviderEndpointMap = {},
  modes: ProviderModeMap = {},
): Promise<Record<Provider, ProviderStatus>> {
  const home = homeDir();
  const [
    ollama,
    lmStudio,
    agyBin,
    codexBin,
    claudeBin,
    dshBin,
    opencodeBin,
    piBin,
    agyAuth,
    codexAuth,
    claudeAuth,
    dshHome,
    opencodeAuth,
    piAuth,
    codexHints,
    claudeHints,
    openCodeModels,
    piHints,
  ] = await Promise.all([
    probeOllama(),
    probeLmStudio(),
    resolveExecutable("agy"),
    resolveExecutable("codex"),
    resolveExecutable("claude"),
    resolveExecutable("dsh"),
    resolveExecutable("opencode"),
    resolveExecutable("pi"),
    home ? safeExists(home + "/.gemini/antigravity-cli") : Promise.resolve(false),
    home ? safeExists(home + "/.codex/auth.json") : Promise.resolve(false),
    home
      ? Promise.all([
          safeExists(home + "/.claude.json"),
          safeExists(home + "/.claude/.credentials.json"),
        ]).then(([a, b]) => a || b)
      : Promise.resolve(false),
    home ? safeExists(home + "/.dsh") : Promise.resolve(false),
    home ? safeExists(home + "/.local/share/opencode/auth.json") : Promise.resolve(false),
    home
      ? Promise.all([
          safeExists(home + "/.pi/agent/auth.json"),
          safeExists(home + "/.pi/agent/models.json"),
          safeExists(home + "/.pi/agent/settings.json"),
        ]).then(([a, b, c]) => a || b || c)
      : Promise.resolve(false),
    readCodexHints(home),
    readClaudeHints(home),
    readOpenCodeConfigModels(home),
    readPiHints(home),
  ]);

  const hybrid = (
    target: Provider,
    bin: string | undefined,
    cliAuthed: boolean,
    extra?: { models?: string[]; defaultModel?: string },
  ): ProviderStatus => {
    const ep = effectiveEndpoint(target, apiKeys, endpoints, custom);
    const hasKey = Boolean(ep.apiKey);
    const mode = modes[target] || "auto";
    const cliReady = Boolean(bin && cliAuthed);
    const patch = {
      bin,
      cliReady,
      apiReady: hasKey,
      ...(extra?.models?.length ? { models: extra.models } : {}),
      ...(extra?.defaultModel ? { defaultModel: extra.defaultModel } : {}),
    };
    if (mode === "api" && hasKey) {
      return { state: "ready", badge: "API 就绪", ...patch };
    }
    if (mode === "cli" && cliReady) {
      return { state: "ready", badge: "本机 CLI", ...patch };
    }
    if (cliReady) {
      return { state: "ready", badge: "本机就绪", ...patch };
    }
    if (hasKey) {
      return { state: "ready", badge: "API 就绪", ...patch };
    }
    if (supportsApiKey(target)) {
      return {
        state: "setup",
        badge: "可填 Key",
        hint: `粘贴 ${target} API Key 立即可用` + (bin ? "（或登录本机 CLI）" : ""),
        ...patch,
      };
    }
    if (!bin) {
      return { state: "missing", badge: "未安装", hint: `未检测到本机 ${target} CLI`, ...patch };
    }
    return { state: "auth", badge: "需登录", hint: `请在终端完成 ${target} CLI 登录`, ...patch };
  };

  const openCodeFor = (target: Provider) => {
    const filtered = filterOpenCodeModelIds(target, openCodeModels).map((item) => item.id);
    return hybrid(target, opencodeBin, opencodeAuth || openCodeModels.length > 0, {
      models: filtered,
    });
  };

  const customEp = effectiveEndpoint("自定义 API", apiKeys, endpoints, custom);
  const customReady = Boolean(customEp.baseUrl);

  return {
    Claude: hybrid("Claude", claudeBin, claudeAuth, claudeHints),
    OpenAI: hybrid("OpenAI", codexBin, codexAuth, codexHints),
    DeepSeek: hybrid("DeepSeek", dshBin, dshHome),
    千问: openCodeFor("千问"),
    Kimi: openCodeFor("Kimi"),
    "智谱 GLM": openCodeFor("智谱 GLM"),
    OpenRouter: hybrid("OpenRouter", undefined, false),
    SiliconFlow: hybrid("SiliconFlow", undefined, false),
    Pi: piBin
      ? piAuth
        ? {
            state: "ready",
            badge: "本机就绪",
            bin: piBin,
            cliReady: true,
            ...(piHints.models.length ? { models: piHints.models } : {}),
            ...(piHints.defaultModel ? { defaultModel: piHints.defaultModel } : {}),
          }
        : { state: "auth", badge: "需登录", bin: piBin, hint: "请在终端运行 pi 完成登录配置" }
      : { state: "missing", badge: "未安装", hint: "未检测到本机 Pi CLI（录入任意 API Key 即可使用内置 Pi Harness）" },
    Antigravity: agyBin
      ? agyAuth
        ? { state: "ready", badge: "本机就绪", bin: agyBin, cliReady: true }
        : { state: "auth", badge: "需登录", bin: agyBin, hint: "请在终端运行 agy login 登录" }
      : { state: "missing", badge: "未安装", hint: "未检测到本机 Antigravity CLI" },
    Ollama: ollama,
    "LM Studio": lmStudio,
    "自定义 API": customReady
      ? {
          state: "ready",
          badge: "已配置",
          apiReady: true,
          models: custom?.model ? [custom.model.trim()] : undefined,
        }
      : {
          state: "setup",
          badge: "需配置",
          hint: "填写任意 OpenAI 或 Anthropic 兼容接口地址与 API Key",
        },
  };
}

export async function importLocalEndpoint() {
  const home = homeDir();
  if (!home) return;
  const [claudeSettings, codexAuth, openCodeConfig, piAuth] = await Promise.all([
    safeRead(home + "/.claude/settings.json"),
    safeRead(home + "/.codex/auth.json"),
    safeRead(home + "/.config/opencode/opencode.json"),
    safeRead(home + "/.pi/agent/auth.json"),
  ]);
  return parseImportedConfig({ claudeSettings, codexAuth, openCodeConfig, piAuth });
}

export async function loadApiKeys(): Promise<ApiKeyMap> {
  const out: ApiKeyMap = {};
  await Promise.all(
    apiCapableProviders.map(async (provider) => {
      const keyName = secretKeyFor(provider);
      if (!keyName) return;
      try {
        const stored = await getSecret(keyName);
        if (typeof stored === "string" && stored.trim()) {
          out[provider] = stored.trim();
          return;
        }
      } catch {}
      const fallback = memorySecrets.get(keyName);
      if (fallback) out[provider] = fallback;
    }),
  );
  return out;
}

export async function saveProviderApiKey(provider: Provider, value: string): Promise<void> {
  const keyName = secretKeyFor(provider);
  if (!keyName) return;
  const trimmed = value.trim();
  if (!trimmed) {
    memorySecrets.delete(keyName);
    try {
      await removeSecret(keyName);
    } catch {}
    return;
  }
  memorySecrets.set(keyName, trimmed);
  try {
    await setSecret(keyName, trimmed);
  } catch {}
}

function sanitizeDiscovered(raw: unknown): Record<string, ModelOption[]> | undefined {
  if (!raw || typeof raw !== "object") return;
  const out: Record<string, ModelOption[]> = {};
  for (const [key, list] of Object.entries(raw as Record<string, unknown>)) {
    if (!Array.isArray(list)) continue;
    const items: ModelOption[] = [];
    for (const item of list.slice(0, 80)) {
      if (!item || typeof item !== "object") continue;
      const id = String((item as any).id || "").trim();
      const label = String((item as any).label || id).trim();
      const detail = typeof (item as any).detail === "string" ? (item as any).detail : undefined;
      if (id) items.push({ id, label: label || id, detail });
    }
    if (items.length) out[key] = items;
  }
  return Object.keys(out).length ? out : undefined;
}

function migrateLegacyProvider(raw: unknown): Provider | undefined {
  if (raw === "Codex") return "OpenAI";
  return isProvider(raw) ? raw : undefined;
}

export async function loadPrefs(): Promise<Prefs> {
  try {
    const v2 = (await get(PREFS_KEY)) as Record<string, any> | null;
    const legacy = v2 ? null : ((await get(LEGACY_PREFS_KEY)) as Record<string, any> | null);
    const raw = v2 || legacy;
    if (!raw || typeof raw !== "object") return {};
    if (legacy?.custom?.apiKey && typeof legacy.custom.apiKey === "string") {
      await saveProviderApiKey("自定义 API", legacy.custom.apiKey);
    }
    const endpoints: ProviderEndpointMap = {};
    if (raw.endpoints && typeof raw.endpoints === "object") {
      for (const name of providers) {
        const item = raw.endpoints[name];
        if (item && typeof item === "object") {
          endpoints[name] = {
            baseUrl: typeof item.baseUrl === "string" ? item.baseUrl : undefined,
            anthropic: typeof item.anthropic === "boolean" ? item.anthropic : undefined,
          };
        }
      }
    }
    const modes: ProviderModeMap = {};
    if (raw.modes && typeof raw.modes === "object") {
      for (const name of providers) {
        const m = raw.modes[name];
        if (m === "auto" || m === "api" || m === "cli") modes[name] = m;
      }
    }
    let migratedModels: Record<string, string> | undefined;
    if (raw.models && typeof raw.models === "object") {
      migratedModels = {};
      for (const [k, v] of Object.entries(raw.models as Record<string, unknown>)) {
        if (typeof v !== "string") continue;
        const baseName = k.endsWith(":cli") ? k.slice(0, -4) : k;
        migratedModels[k] = isProvider(baseName) ? migrateLegacyModel(baseName, v) : v.trim();
      }
    }
    return {
      provider: migrateLegacyProvider(raw.provider),
      models: migratedModels,
      discovered: sanitizeDiscovered(raw.discovered),
      endpoints: Object.keys(endpoints).length ? endpoints : undefined,
      modes: Object.keys(modes).length ? modes : undefined,
      followPage: typeof raw.followPage === "boolean" ? raw.followPage : undefined,
      custom:
        raw.custom && typeof raw.custom === "object"
          ? {
              baseUrl: String(raw.custom.baseUrl || ""),
              model: String(raw.custom.model || ""),
              anthropic: Boolean(raw.custom.anthropic),
            }
          : undefined,
    };
  } catch {
    return {};
  }
}

export async function savePrefs(prefs: Prefs) {
  try {
    const cleanCustom = prefs.custom
      ? {
          baseUrl: prefs.custom.baseUrl,
          model: prefs.custom.model,
          anthropic: prefs.custom.anthropic,
        }
      : undefined;
    await set(PREFS_KEY, { ...prefs, custom: cleanCustom });
  } catch {}
}

export async function loadSessions(): Promise<SavedSession[]> {
  try {
    const raw = await get(SESSIONS_KEY);
    if (!Array.isArray(raw)) return [];
    return raw
      .filter((s) => s && typeof s === "object" && typeof s.id === "string" && Array.isArray(s.turns))
      .slice(0, 20) as SavedSession[];
  } catch {
    return [];
  }
}

export async function saveSessions(sessions: SavedSession[]): Promise<void> {
  try {
    const trimmed = sessions.slice(0, 20).map((session) => ({
      ...session,
      title: session.title.slice(0, 80),
      turns: session.turns.slice(-32).map((t) => ({
        role: t.role,
        text: t.text.slice(0, 16000),
        reasoning: t.reasoning ? t.reasoning.slice(0, 6000) : undefined,
        pages: t.pages?.slice(0, 5),
        provider: t.provider,
        model: t.model,
        harness: t.harness,
        steps: t.steps?.slice(0, 16),
        provider: t.provider,
        model: t.model,
      })),
    }));
    await set(SESSIONS_KEY, trimmed);
  } catch {}
}
