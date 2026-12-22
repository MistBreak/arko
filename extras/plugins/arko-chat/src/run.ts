import { spawn, kill, output, exit, write, closeStdin } from "arko/process";
import { exists, paths, readText } from "arko/fs";
import { fetch } from "arko/net";
import { get, set } from "arko/storage";

import { answer, httpAnswer, httpRequest, isProvider, parseImportedConfig } from "./chat";
import type { EndpointConfig, HttpProvider, Prefs, Provider, ProviderStatus } from "./chat";

type Event = { id: number; stream: "stdout" | "stderr"; data: string } | { id: number; code: number | null };

const PREFS_KEY = "prefs";

function homeDir(): string | null {
  try {
    return paths().homeDir;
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

export function run([program, ...args]: string[], resolvedBin?: string) {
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
    const timer = setTimeout(() => finish(Error("等待超时，请检查工具是否已登录")), 180000);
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

async function geminiReady(home: string | null) {
  if (!home) return false;
  const [settings, envText] = await Promise.all([
    safeRead(home + "/.gemini/settings.json"),
    safeRead(home + "/.gemini/.env"),
  ]);
  if (envText && /^\s*GEMINI_API_KEY\s*=\s*\S+/m.test(envText)) return true;
  if (!settings) return false;
  try {
    const parsed = JSON.parse(settings);
    return Boolean(parsed?.selectedAuthType || parsed?.security?.auth?.selectedType);
  } catch {
    return false;
  }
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
    geminiAuth,
    dshHome,
    opencodeAuth,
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
    geminiReady(home),
    home ? safeExists(home + "/.dsh") : Promise.resolve(false),
    home ? safeExists(home + "/.local/share/opencode/auth.json") : Promise.resolve(false),
  ]);

  const cli = (
    bin: string | undefined,
    authed: boolean,
    loginHint: string,
    installedOnly = false,
  ): ProviderStatus => {
    if (!bin) return { state: "missing", badge: "未安装", hint: loginHint };
    if (!authed) return { state: "auth", badge: "需登录", bin, hint: loginHint };
    return installedOnly
      ? { state: "installed", badge: "已安装", bin }
      : { state: "ready", badge: "就绪", bin };
  };

  const openState = cli(
    opencodeBin,
    opencodeAuth,
    "桌面端登录态不互通，请在终端运行 opencode auth 登录服务商并填写 服务商/模型 ID",
  );
  const customReady = Boolean(custom?.baseUrl?.trim() && custom?.model?.trim());

  return {
    Antigravity: cli(agyBin, agyAuth, "请在终端运行 agy login 登录 Antigravity"),
    Codex: cli(codexBin, codexAuth, "与 ChatGPT.app 不互通，请在终端运行 codex login"),
    Claude: cli(claudeBin, claudeAuth, "与 Claude.app 不互通，请在终端运行 claude login"),
    Gemini: cli(geminiBin, geminiAuth, "与 Gemini.app 不互通，请在终端运行 gemini 完成登录"),
    DeepSeek: cli(
      dshBin,
      dshHome,
      "请在终端运行 dsh web 在 Models 页保存 DeepSeek API Key",
      true,
    ),
    Kimi: openState,
    "智谱 GLM": openState,
    千问: openState,
    Ollama: ollama,
    "LM Studio": lmStudio,
    "自定义 API": customReady
      ? { state: "ready", badge: "已配置" }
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

export async function loadPrefs(): Promise<Prefs> {
  try {
    const raw = (await get(PREFS_KEY)) as Record<string, any> | null;
    if (!raw || typeof raw !== "object") return {};
    return {
      provider: isProvider(raw.provider) ? raw.provider : undefined,
      models: raw.models && typeof raw.models === "object" ? (raw.models as Record<string, string>) : undefined,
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
