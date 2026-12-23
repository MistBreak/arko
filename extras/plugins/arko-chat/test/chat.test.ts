import { test, expect, mock } from "bun:test";
import manifest from "../plugin.json";
import {
  allowsDefaultModel,
  answer,
  cliProviders,
  command,
  displayModelLabel,
  explainFailure,
  httpAnswer,
  httpRequest,
  modelOptionsFor,
  modelsUrl,
  normalizeApiUrl,
  parseAgyModels,
  parseImportedConfig,
  parseOpenAiModels,
  parseOpenCodeModels,
  pickDefaultProvider,
  providers,
  proposal,
  pageOf,
  request,
  resolveModel,
  checkTarget,
  sameTab,
} from "../src/chat";

const tab = {
  id: "t",
  windowId: "a",
  url: "https://example.org/path?token=secret",
  title: "Example",
  profile: "default",
  private: false,
};
const row = { ref: "e1", role: "button", name: "More", node: 42, frame: "main" };
const page = pageOf(tab, {
  mainNavSeq: 4,
  refs: [
    row,
    { ...row, name: "secret", redacted: true },
    { ...row, name: "secret", role: "textbox" },
    { ...row, name: "secret", offscreen: true },
  ],
});

test("all CLI tools use declared executables, pass explicit models, and reject flag injection", () => {
  const programs = cliProviders.map((provider) => {
    const args = command(provider, "vendor/model", "one $(two)", "/tmp/s/dsh-model.yml");
    expect(args.at(-1)).toBe("one $(two)");
    return args[0];
  });
  expect([...new Set(programs)]).toEqual(manifest.capabilities.process);
  expect(providers).toContain("Ollama");
  expect(providers).toContain("LM Studio");
  expect(providers).toContain("自定义 API");

  expect(command("Antigravity", "", "hi")).not.toContain("--model");
  expect(command("Antigravity", "gemini-4-carbon-medium", "hi")).toEqual([
    "agy",
    "--mode",
    "plan",
    "--sandbox",
    "--disable-slash-commands",
    "--model",
    "gemini-4-carbon-medium",
    "--print",
    "hi",
  ]);
  expect(command("Codex", "gpt-5.4", "hi")).toEqual([
    "codex",
    "exec",
    "--skip-git-repo-check",
    "--ephemeral",
    "--sandbox",
    "read-only",
    "--model",
    "gpt-5.4",
    "hi",
  ]);
  expect(command("Claude", "claude-sonnet-4-6", "hi")).toEqual([
    "claude",
    "-p",
    "--tools",
    "",
    "--strict-mcp-config",
    "--disable-slash-commands",
    "--no-session-persistence",
    "--model",
    "claude-sonnet-4-6",
    "--",
    "hi",
  ]);
  expect(command("Gemini", "gemini-2.5-flash", "hi")).toEqual([
    "gemini",
    "--model",
    "gemini-2.5-flash",
    "-p",
    "hi",
  ]);
  expect(command("DeepSeek", "deepseek-reasoner", "hi", "/tmp/s/dsh-model.yml")).toEqual([
    "dsh",
    "headless",
    "--patch",
    "/tmp/s/dsh-model.yml",
    "hi",
  ]);
  expect(command("DeepSeek", "", "hi", "/tmp/s/dsh-model.yml")).toEqual(["dsh", "headless", "hi"]);

  for (const provider of cliProviders) {
    expect(() => command(provider, "--wrong", "hi")).toThrow();
  }
  expect(answer("opencode", '{"type":"text","part":{"text":"hi"}}\n{"type":"step_finish"}')).toBe("hi");
});

test("model catalogs, discovery parsers, and model resolution cover every provider", () => {
  const agyParsed = parseAgyModels(
    "Fetching available models...\ngemini-4-carbon-medium\tGemini Carbon (Medium)\nclaude-sonnet-5-5-high\tClaude Sonnet 5.5 (High)\n",
  );
  expect(agyParsed).toEqual([
    { id: "gemini-4-carbon-medium", label: "Gemini Carbon (Medium)", detail: "gemini-4-carbon-medium" },
    { id: "claude-sonnet-5-5-high", label: "Claude Sonnet 5.5 (High)", detail: "claude-sonnet-5-5-high" },
  ]);

  const kimiModels = parseOpenCodeModels("Kimi", "openai/gpt-5\nmoonshotai/kimi-k2.5\nzhipuai/glm-5\n");
  expect(kimiModels[0]?.id).toBe("moonshotai/kimi-k2.5");
  expect(kimiModels.map((m) => m.id)).toEqual(["moonshotai/kimi-k2.5", "openai/gpt-5", "zhipuai/glm-5"]);

  expect(modelsUrl("https://api.example.com/v1/chat/completions")).toBe("https://api.example.com/v1/models");
  expect(modelsUrl("https://api.example.com")).toBe("https://api.example.com/v1/models");
  expect(
    parseOpenAiModels(JSON.stringify({ data: [{ id: "gpt-4.1" }, { id: "claude-sonnet-4-6", display_name: "Sonnet 4.6" }] })),
  ).toEqual([
    { id: "gpt-4.1", label: "gpt-4.1", detail: undefined },
    { id: "claude-sonnet-4-6", label: "Sonnet 4.6", detail: "claude-sonnet-4-6" },
  ]);

  expect(allowsDefaultModel("Antigravity")).toBeTrue();
  expect(allowsDefaultModel("Kimi")).toBeFalse();
  expect(allowsDefaultModel("Ollama")).toBeFalse();

  const antigravityOptions = modelOptionsFor("Antigravity", { state: "ready", badge: "就绪" });
  expect(antigravityOptions.length).toBeGreaterThan(3);
  expect(resolveModel("Antigravity", {})).toBe("");
  expect(
    displayModelLabel("Antigravity", "gemini-4-carbon-medium", antigravityOptions, { state: "ready", badge: "就绪" }),
  ).toBe("Gemini Carbon (Medium)");
  expect(
    displayModelLabel("Codex", "", modelOptionsFor("Codex"), {
      state: "ready",
      badge: "就绪",
      defaultModel: "gpt-5.4",
    }),
  ).toBe("默认 (gpt-5.4)");
  expect(resolveModel("Kimi", {})).toBe("moonshotai/kimi-k2.5");
});

test("local servers, custom APIs, config import, and smart defaults work cleanly", () => {
  expect(normalizeApiUrl("http://127.0.0.1:11434")).toEqual({
    url: "http://127.0.0.1:11434/v1/chat/completions",
    anthropic: false,
  });
  expect(normalizeApiUrl("https://api.anthropic.com", true)).toEqual({
    url: "https://api.anthropic.com/v1/messages",
    anthropic: true,
  });
  const ollamaReq = httpRequest("Ollama", "qwen2.5:7b", "hello");
  expect(ollamaReq.url).toBe("http://127.0.0.1:11434/v1/chat/completions");
  expect(JSON.parse(ollamaReq.body).model).toBe("qwen2.5:7b");

  const imported = parseImportedConfig({
    claudeSettings: JSON.stringify({
      env: {
        ANTHROPIC_BASE_URL: "https://proxy.example.com/v1",
        ANTHROPIC_AUTH_TOKEN: "sk-test",
        ANTHROPIC_MODEL: "claude-sonnet-4-5",
      },
    }),
  });
  expect(imported).toEqual({
    baseUrl: "https://proxy.example.com/v1",
    apiKey: "sk-test",
    model: "claude-sonnet-4-5",
    anthropic: true,
  });
  const customReq = httpRequest("自定义 API", "", "ping", imported);
  expect(customReq.url).toBe("https://proxy.example.com/v1/messages");
  expect(customReq.headers["x-api-key"]).toBe("sk-test");

  expect(
    httpAnswer(200, JSON.stringify({ choices: [{ message: { content: "  pong  " } }] })),
  ).toBe("pong");
  expect(
    httpAnswer(200, JSON.stringify({ content: [{ type: "text", text: "anthropic reply" }] })),
  ).toBe("anthropic reply");
  expect(() => httpAnswer(401, JSON.stringify({ error: { message: "bad key" } }))).toThrow("bad key");

  expect(
    pickDefaultProvider({
      Gemini: { state: "auth", badge: "需登录" },
      Antigravity: { state: "ready", badge: "就绪" },
      Codex: { state: "ready", badge: "就绪" },
    }),
  ).toBe("Antigravity");
  expect(
    pickDefaultProvider({
      Ollama: { state: "ready", badge: "本地就绪", models: ["qwen2.5:7b"] },
      Antigravity: { state: "ready", badge: "就绪" },
    }),
  ).toBe("Ollama");

  expect(explainFailure("Codex", "auth error code: token_revoked").authFailed).toBeTrue();
  expect(explainFailure("Claude", "OAuth session expired").authFailed).toBeTrue();
  expect(explainFailure("Gemini", "Please set an Auth method").authFailed).toBeTrue();
});

test("page sharing skips sensitive fields and URL parameters", () => {
  expect(request([], page)).not.toContain("secret");
  expect(request([], page)).toContain("More");
  expect(request([])).not.toContain("example.org/path");
  expect(sameTab(tab, { ...tab, private: true })).toBeFalse();
});
test("invalid actions stay inert", () => {
  for (const data of [
    { open: "javascript:alert(1)" },
    { open: "file:///etc/passwd" },
    { open: "https://a.net@b.com" },
    { click: "e2" },
    { search: "a", click: "e1" },
    { method: "tabs.close" },
  ]) {
    expect(proposal(JSON.stringify(data), page)).toBeUndefined();
  }
  expect(proposal('{"click":"e1"}')).toBeUndefined();
  expect(proposal('{"open":"https://example.org"}')?.url).toBe("https://example.org");
  expect(proposal('{"search":"a&b"}')?.url).toEndWith("a%26b");
});
test("reject navigation, tab changes and replaced nodes before confirmation", () => {
  expect(proposal('{"click":"e1"}', page)?.row).toEqual(row);
  checkTarget(page, row, page);
  for (const fresh of [
    { ...page, seq: 5 },
    { ...page, tab: { ...tab, id: "b" } },
    { ...page, rows: [{ ...row, node: 43 }] },
    { ...page, rows: [] },
  ]) {
    expect(() => checkTarget(page, row, fresh)).toThrow();
  }
});

function channel() {
  const listeners = new Set<(e: unknown) => void>();
  return {
    on(fn: (e: unknown) => void) {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },
    emit(e: unknown) {
      for (const fn of listeners) fn(e);
    },
    listeners,
  };
}
const output = channel(),
  exit = channel();
const killed: number[] = [];
const spawnedBins: string[] = [];
const writtenFiles = new Map<string, string>();
let fileContents = new Map<string, string>();
let existingPaths = new Set<string>();
let spawn = async (bin: string, _args?: string[]) => {
  spawnedBins.push(bin);
  return { id: 1 };
};
mock.module("arko/process", () => ({
  output,
  exit,
  spawn: (bin: string, args?: string[]) => spawn(bin, args),
  write: async () => {},
  closeStdin: () => true,
  kill: async (id: number) => {
    killed.push(id);
  },
}));
mock.module("arko/fs", () => ({
  paths: () => ({
    homeDir: "/Users/tester",
    storageDir: "/tmp/s",
    pluginDir: "/tmp/p",
    dataDir: "/tmp/d",
    configDir: "/tmp/c",
  }),
  exists: async (path: string) => existingPaths.has(path) || fileContents.has(path),
  readText: async (path: string) => fileContents.get(path) || "",
  writeText: async (path: string, content: string) => {
    writtenFiles.set(path, content);
  },
}));
let netFetch = async (_url: string) => ({ status: 503, headers: {}, body: "" });
mock.module("arko/net", () => ({
  fetch: (url: string) => netFetch(url),
}));
mock.module("arko/storage", () => ({
  get: async () => null,
  set: async () => {},
}));

const { prepareDshPatch, probeLocal, refreshProviderModels, resolveExecutable, run, runHttp } = await import(
  "../src/run"
);
test("resolves user-local and app-bundle binaries when login PATH omits them", async () => {
  existingPaths = new Set([
    "/Users/tester/.opencode/bin/opencode",
    "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh",
  ]);
  expect(await resolveExecutable("opencode")).toBe("/Users/tester/.opencode/bin/opencode");
  expect(await resolveExecutable("dsh")).toBe(
    "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh",
  );
  spawnedBins.length = 0;
  spawn = async (bin: string) => {
    spawnedBins.push(bin);
    if (bin === "opencode") throw Error("opencode wasn't found on PATH");
    output.emit({ id: 9, data: '{"type":"text","part":{"text":"recovered"}}\n', stream: "stdout" });
    exit.emit({ id: 9, code: 0 });
    return { id: 9 };
  };
  expect(await run(["opencode"]).result).toBe("recovered");
  expect(spawnedBins).toEqual(["opencode", "/Users/tester/.opencode/bin/opencode"]);
  existingPaths = new Set();
});

test("probeLocal detects live Ollama models and passive CLI model configs without spawning subprocesses", async () => {
  spawnedBins.length = 0;
  existingPaths = new Set([
    "/Users/tester/.local/bin/agy",
    "/Users/tester/.gemini/antigravity-cli",
    "/opt/homebrew/bin/codex",
    "/Users/tester/.codex/auth.json",
  ]);
  fileContents = new Map([
    ["/Users/tester/.codex/config.toml", 'model = "gpt-5.4"\n'],
  ]);
  netFetch = async (url: string) =>
    url.includes("11434")
      ? { status: 200, headers: {}, body: JSON.stringify({ models: [{ name: "qwen2.5:7b" }] }) }
      : { status: 503, headers: {}, body: "" };
  const found = await probeLocal();
  expect(spawnedBins).toHaveLength(0);
  expect(found.Ollama.state).toBe("ready");
  expect(found.Ollama.models).toEqual(["qwen2.5:7b"]);
  expect(found.Antigravity.state).toBe("ready");
  expect(found.Codex.defaultModel).toBe("gpt-5.4");
  expect(found.Gemini.state).toBe("missing");

  netFetch = async () => ({
    status: 200,
    headers: {},
    body: JSON.stringify({ choices: [{ message: { content: "local ok" } }] }),
  });
  expect(await runHttp("Ollama", "qwen2.5:7b", "hi").result).toBe("local ok");

  const patchPath = await prepareDshPatch("deepseek-reasoner");
  expect(patchPath).toBe("/tmp/s/dsh-model.yml");
  expect(JSON.parse(writtenFiles.get("dsh-model.yml") || "[]")[0]?.config?.model).toBe("deepseek-reasoner");

  spawn = async (bin: string, args?: string[]) => {
    spawnedBins.push(bin + " " + (args || []).join(" "));
    output.emit({
      id: 11,
      data: "Fetching available models...\ngemini-4-neon-high\tGemini Neon (High)\n",
      stream: "stdout",
    });
    exit.emit({ id: 11, code: 0 });
    return { id: 11 };
  };
  const agyList = await refreshProviderModels("Antigravity", "/Users/tester/.local/bin/agy");
  expect(agyList[0]?.id).toBe("gemini-4-neon-high");

  existingPaths = new Set();
  fileContents = new Map();
});

test("replay output arriving before spawn resolves, ignoring unrelated processes", async () => {
  spawn = async (bin: string) => {
    spawnedBins.push(bin);
    output.emit({ id: 2, data: "other", stream: "stdout" });
    output.emit({ id: 1, data: "answer", stream: "stdout" });
    exit.emit({ id: 1, code: 0 });
    return { id: 1 };
  };
  expect(await run(["codex"]).result).toBe("answer");
  expect(output.listeners.size + exit.listeners.size).toBe(0);
});
test("stop during startup also kills the late process", async () => {
  const started = Promise.withResolvers<{ id: number }>();
  spawn = () => started.promise;
  const task = run(["codex"]);
  await Promise.resolve();
  task.stop();
  started.resolve({ id: 7 });
  await expect(task.result).rejects.toThrow("已停止");
  expect(killed).toContain(7);
  expect(output.listeners.size + exit.listeners.size).toBe(0);
});

const registerDock = mock(async () => 7);
const unregister = mock(async () => true);
const jsx = (type: unknown, props: unknown) =>
  typeof type === "function" ? (type as (p: unknown) => unknown)(props) : { type, ...(props as object) };
mock.module("react/jsx-dev-runtime", () => ({ jsxDEV: jsx, jsxs: jsx }));
mock.module("react/jsx-runtime", () => ({ jsx, jsxs: jsx }));
mock.module("arko/chrome", () => ({ registerDock, unregister, notify: mock() }));
mock.module("arko/widgets", () => ({
  TextInput: (props: unknown) => ({ widget: "TextInput", ...(props as object) }),
  LiquidGlass: (props: unknown) => ({ widget: "LiquidGlass", ...(props as object) }),
  Icon: (props: unknown) => ({ widget: "Icon", ...(props as object) }),
  Markdown: (props: unknown) => ({ widget: "Markdown", ...(props as object) }),
  Favicon: (props: unknown) => ({ widget: "Favicon", ...(props as object) }),
  ToolbarPill: (props: unknown) => ({ widget: "ToolbarPill", ...(props as object) }),
}));
const activeTab = mock(() => tab);
mock.module("arko/tabs", () => ({
  active: activeTab,
  activeChanged: channel(),
  updated: channel(),
  open: mock(),
}));
mock.module("arko/browser", () => ({ call: mock() }));

test("starts closed like Dia and clicking Chat slides the right dock open and closed", async () => {
  const plugin = await import("../" + manifest.main);
  let state = false;
  const cx = {
    viewId: 1,
    useState(initial: boolean | (() => boolean)) {
      state = typeof initial === "function" ? initial() : initial;
      return [
        state,
        (next: boolean) => {
          state = next;
        },
      ] as const;
    },
  };
  const render = () => plugin[manifest.contributes.slots[0].export]({}, cx);
  const button = render();
  expect(registerDock).toHaveBeenCalledTimes(0);
  expect(state).toBe(false);
  expect(button.widget).toBe("ToolbarPill");
  expect(button.icon).toBe("Sparkles");
  expect(button.label).toBe("Chat");
  expect(button.active).toBe(false);
  button.onClick();
  button.onClick();
  await Promise.resolve();
  expect(registerDock).toHaveBeenCalledTimes(1);
  expect(registerDock).toHaveBeenCalledWith({
    id: "arko-chat.right",
    title: "Arko Chat",
    edge: "right",
    header: false,
    view: manifest.contributes.slots[0].view,
  });
  expect(state).toBe(true);
  expect(plugin[manifest.contributes.slots[0].export]().active).toBe(true);
  button.onClick();
  await Promise.resolve();
  expect(unregister).toHaveBeenCalledWith(7);
  expect(state).toBe(false);
  expect(plugin[manifest.contributes.slots[0].export]().active).toBe(false);
});

test("renders header model selector pill, Dia-style welcome, borderless glass composer and live site context", async () => {
  const plugin = await import("../" + manifest.main);
  const slots: unknown[] = [];
  const makeCx = () => {
    let cursor = 0;
    return {
      viewId: 2,
      useState<T>(initial: T | (() => T)) {
        const idx = cursor++;
        if (!(idx in slots)) {
          slots[idx] = typeof initial === "function" ? (initial as () => T)() : initial;
        }
        return [
          slots[idx] as T,
          (next: T | ((prev: T) => T)) => {
            slots[idx] = typeof next === "function" ? (next as (prev: T) => T)(slots[idx] as T) : next;
          },
        ] as const;
      },
      useRef<T>(initial: T) {
        const idx = cursor++;
        if (!(idx in slots)) slots[idx] = { current: initial };
        return slots[idx] as { current: T };
      },
    };
  };
  const root = plugin.default({}, makeCx());
  const tree = JSON.stringify(root);
  expect(tree).toContain("有什么可以帮你？");
  expect(tree).toContain("默认模型");
  expect(tree).toContain("example.org");
  expect(tree).toContain("border-0 px-0.5 h-7");
  expect(tree).toContain("Favicon");

  const headerLeft = root.children[0].children[0];
  const modelPill = headerLeft.children[1];
  modelPill.onClick();
  const opened = JSON.stringify(plugin.default({}, makeCx()));
  expect(opened).toContain("Antigravity 模型");
  expect(opened).toContain("Gemini Carbon (Medium)");
  expect(opened).toContain("occlude");
});
