import { spawn, kill, output, exit, write, closeStdin } from "arko/process";
import { exists, paths, readText, writeText } from "arko/fs";
import { fetch } from "arko/net";
import { get, set } from "arko/storage";

import {
  answer,
  filterOpenCodeModelIds,
  httpAnswer,
  httpRequest,
  isOpenCodeProvider,
  isProvider,
  modelsUrl,
  parseAgyModels,
  parseImportedConfig,
  parseOpenAiModels,
  parseOpenCodeModels,
  validModelId,
} from "./chat";
import type {
  EndpointConfig,
  HttpProvider,
  ModelOption,
  Prefs,
  Provider,
  ProviderStatus,
} from "./chat";

type Event = { id: number; stream: "stdout" | "stderr"; data: string } | { id: number; code: number | null };

const PREFS_KEY = "prefs";
const DSH_PATCH_FILE = "dsh-model.yml";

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
    gemini: ["/opt/homebrew/bin/gemini", "/usr/local/bin/gemini", "~/.local/bin/gemini"],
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

export function run([program, ...args]: string[], resolvedBin?: string, timeoutMs = 180000) {
  let stop = () => {};
  const result = new Promise<string>((resolve, reject) => {
    let id = 0,
      done = false,
      stdout = "",
      stderr = "";
    const early: Event[] = [];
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
    function receive(event: Event) {
      if (done) return;
      if (!id) {
        if (early.length >= 256) return finish(Error("工具启动时输出过多"));
        early.push(event);
        return;
      }
      if (event.id !== id) return;
      if ("data" in event) {
        if (event.stream === "stderr") stderr = (stderr + event.data).slice(-500);
        else stdout += event.data;
        if (stdout.length > 256000) finish(Error("回复过长，请缩小问题范围"));
        return;
      }
      id = 0;
      try {
        const text = answer(program, stdout);
        if (event.code !== 0 || !text) throw Error(program + " 未返回有效回答，请检查登录与配置。" + stderr);
        finish(undefined, text);
      } catch (error) {
        finish(error);
      }
    }
    const offOutput = output.on(receive);
    const offExit = exit.on(receive);
    const timer = setTimeout(() => finish(Error("等待超时，请检查工具是否已登录")), timeoutMs);
    stop = () => finish(Error("已停止"));
    void Promise.resolve()
      .then(async () => {
        if (done) return;
        const piped = ["codex", "claude", "gemini"].includes(program);
        const input = piped ? args.pop() : undefined;
        if (program === "codex") args.push("-");
        if (program === "gemini") args.push("Answer the request from stdin.");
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

export function runHttp(provider: HttpProvider, model: string, prompt: string, custom?: EndpointConfig) {
  let stop = () => {};
  const result = new Promise<string>((resolve, reject) => {
    let done = false;
    const finish = (error?: unknown, text = "") => {
      if (done) return;
      done = true;
      if (error) reject(error);
      else resolve(text);
    };
    stop = () => finish(Error("已停止"));
    void Promise.resolve()
      .then(async () => {
        const prepared = httpRequest(provider, model, prompt, custom);
        const response = await fetch(prepared.url, {
          method: "POST",
          headers: prepared.headers,
          body: prepared.body,
          timeoutMs: 180000,
        });
        if (done) return;
        finish(undefined, httpAnswer(response.status, response.body || ""));
      })
      .catch(finish);
  });
  return { result, stop: () => stop() };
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
      ? { state: "ready", badge: "本地就绪", models }
      : { state: "setup", badge: "无模型", hint: "Ollama 已运行，请先执行 ollama pull 拉取模型" };
  } catch {
    return { state: "offline", badge: "未启动", hint: "打开本机 Ollama 客户端即可免登录本地运行" };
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
      ? { state: "ready", badge: "本地就绪", models }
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

async function readGeminiInfo(home: string | null): Promise<{ ready: boolean; defaultModel?: string; models: string[] }> {
  if (!home) return { ready: false, models: [] };
  const [settings, envText] = await Promise.all([
    safeRead(home + "/.gemini/settings.json"),
    safeRead(home + "/.gemini/.env"),
  ]);
  const hasEnvKey = Boolean(envText && /^\s*GEMINI_API_KEY\s*=\s*\S+/m.test(envText));
  if (!settings) return { ready: hasEnvKey, models: [] };
  try {
    const parsed = JSON.parse(settings);
    const ready = hasEnvKey || Boolean(parsed?.selectedAuthType || parsed?.security?.auth?.selectedType);
    const rawModel = typeof parsed?.model === "string" ? parsed.model : parsed?.model?.name;
    const picked = String(rawModel || "").trim();
    const models = validModelId(picked) ? [picked] : [];
    return { ready, defaultModel: models[0], models };
  } catch {
    return { ready: hasEnvKey, models: [] };
  }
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
  custom?: EndpointConfig,
): Promise<ModelOption[]> {
  if (provider === "Ollama") {
    const status = await probeOllama();
    return (status.models || []).map((id) => ({ id, label: id }));
  }
  if (provider === "LM Studio") {
    const status = await probeLmStudio();
    return (status.models || []).map((id) => ({ id, label: id }));
  }
  if (provider === "自定义 API") {
    if (!custom?.baseUrl?.trim()) throw Error("请先填写自定义 API 接口地址");
    const url = modelsUrl(custom.baseUrl);
    const headers: Record<string, string> = {};
    const key = (custom.apiKey || "").trim();
    if (key && !/[\r\n]/.test(key)) {
      headers.authorization = "Bearer " + key;
      if (custom.anthropic) {
        headers["x-api-key"] = key;
        headers["anthropic-version"] = "2023-06-01";
      }
    }
    const res = await fetch(url, { headers, timeoutMs: 4000 });
    if (res.status < 200 || res.status >= 300) throw Error(`无法读取模型列表（HTTP ${res.status}）`);
    return parseOpenAiModels(res.body || "");
  }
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

export async function probeLocal(custom?: EndpointConfig): Promise<Record<Provider, ProviderStatus>> {
  const home = homeDir();
  const [
    ollama,
    lmStudio,
    agyBin,
    codexBin,
    claudeBin,
    geminiBin,
    dshBin,
    opencodeBin,
    agyAuth,
    codexAuth,
    claudeAuth,
    geminiInfo,
    dshHome,
    opencodeAuth,
    codexHints,
    claudeHints,
    openCodeModels,
  ] = await Promise.all([
    probeOllama(),
    probeLmStudio(),
    resolveExecutable("agy"),
    resolveExecutable("codex"),
    resolveExecutable("claude"),
    resolveExecutable("gemini"),
    resolveExecutable("dsh"),
    resolveExecutable("opencode"),
    home ? safeExists(home + "/.gemini/antigravity-cli") : Promise.resolve(false),
    home ? safeExists(home + "/.codex/auth.json") : Promise.resolve(false),
    home
      ? Promise.all([
          safeExists(home + "/.claude.json"),
          safeExists(home + "/.claude/.credentials.json"),
        ]).then(([a, b]) => a || b)
      : Promise.resolve(false),
    readGeminiInfo(home),
    home ? safeExists(home + "/.dsh") : Promise.resolve(false),
    home ? safeExists(home + "/.local/share/opencode/auth.json") : Promise.resolve(false),
    readCodexHints(home),
    readClaudeHints(home),
    readOpenCodeConfigModels(home),
  ]);

  const cli = (
    bin: string | undefined,
    authed: boolean,
    loginHint: string,
    extra?: { installedOnly?: boolean; models?: string[]; defaultModel?: string },
  ): ProviderStatus => {
    const patch = {
      ...(extra?.models?.length ? { models: extra.models } : {}),
      ...(extra?.defaultModel ? { defaultModel: extra.defaultModel } : {}),
    };
    if (!bin) return { state: "missing", badge: "未安装", hint: loginHint, ...patch };
    if (!authed) return { state: "auth", badge: "需登录", bin, hint: loginHint, ...patch };
    return extra?.installedOnly
      ? { state: "installed", badge: "已安装", bin, ...patch }
      : { state: "ready", badge: "就绪", bin, ...patch };
  };

  const openCodeFor = (target: Provider) => {
    const filtered = filterOpenCodeModelIds(target, openCodeModels).map((item) => item.id);
    return cli(
      opencodeBin,
      opencodeAuth || openCodeModels.length > 0,
      "桌面端登录态不互通，请在终端运行 opencode auth 登录服务商并在模型菜单选择模型",
      { models: filtered },
    );
  };
  const customReady = Boolean(custom?.baseUrl?.trim() && custom?.model?.trim());

  return {
    Antigravity: cli(agyBin, agyAuth, "请在终端运行 agy login 登录 Antigravity"),
    Codex: cli(codexBin, codexAuth, "与 ChatGPT.app 不互通，请在终端运行 codex login", codexHints),
    Claude: cli(claudeBin, claudeAuth, "与 Claude.app 不互通，请在终端运行 claude login", claudeHints),
    Gemini: cli(geminiBin, geminiInfo.ready, "与 Gemini.app 不互通，请在终端运行 gemini 完成登录", {
      defaultModel: geminiInfo.defaultModel,
      models: geminiInfo.models,
    }),
    DeepSeek: cli(dshBin, dshHome, "请在终端运行 dsh web 在 Models 页保存 DeepSeek API Key", {
      installedOnly: true,
    }),
    Kimi: openCodeFor("Kimi"),
    "智谱 GLM": openCodeFor("智谱 GLM"),
    千问: openCodeFor("千问"),
    Ollama: ollama,
    "LM Studio": lmStudio,
    "自定义 API": customReady
      ? { state: "ready", badge: "已配置", models: custom?.model ? [custom.model.trim()] : undefined }
      : { state: "setup", badge: "需配置", hint: "可连接本机客户端本地端口、CC Switch 或任意兼容 API" },
  };
}

export async function importLocalEndpoint() {
  const home = homeDir();
  if (!home) return;
  const [claudeSettings, geminiEnv] = await Promise.all([
    safeRead(home + "/.claude/settings.json"),
    safeRead(home + "/.gemini/.env"),
  ]);
  return parseImportedConfig({ claudeSettings, geminiEnv });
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

export async function loadPrefs(): Promise<Prefs> {
  try {
    const raw = (await get(PREFS_KEY)) as Record<string, any> | null;
    if (!raw || typeof raw !== "object") return {};
    return {
      provider: isProvider(raw.provider) ? raw.provider : undefined,
      models: raw.models && typeof raw.models === "object" ? (raw.models as Record<string, string>) : undefined,
      discovered: sanitizeDiscovered(raw.discovered),
      custom:
        raw.custom && typeof raw.custom === "object"
          ? {
              baseUrl: String(raw.custom.baseUrl || ""),
              model: String(raw.custom.model || ""),
              apiKey: String(raw.custom.apiKey || ""),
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
    await set(PREFS_KEY, prefs);
  } catch {}
}
