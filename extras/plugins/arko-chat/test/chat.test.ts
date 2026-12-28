import { test, expect, mock } from "bun:test";
import manifest from "../plugin.json";
import {
  allowsDefaultModel,
  answer,
  checkTarget,
  cliCapableProviders,
  command,
  createSseParser,
  displayModelLabel,
  effectiveEndpoint,
  explainFailure,
  httpAnswer,
  httpChatRequest,
  httpRequest,
  migrateLegacyModel,
  modelOptionsFor,
  modelsUrl,
  normalizeApiUrl,
  normalizeHttpModel,
  pageOf,
  parseAgyModels,
  parseImportedConfig,
  parseOpenAiModels,
  parseOpenCodeModels,
  pickDefaultProvider,
  proposal,
  providerNeedsSetup,
  providers,
  request,
  resolveModel,
  resolveTransport,
  sameTab,
  splitThinkTags,
  stripActionBlock,
} from "../src/chat";
import {
  buildPiHttpRequest,
  classifyPiToolCall,
  createPiSseParser,
  extractPiTextToolCalls,
  livePageOf,
  runPiAgent,
} from "../src/pi";

const tab = {
  id: "t1",
  windowId: "w1",
  url: "https://example.org/path?token=secret",
  title: "Example Article",
  profile: "default",
  private: false,
};
const tab2 = {
  id: "t2",
  windowId: "w1",
  url: "https://docs.example.org/guide",
  title: "Docs Guide",
  profile: "default",
  private: false,
};
const row = { ref: "e1", role: "button", name: "More", node: 42, frame: "main" };
const page = pageOf(
  tab,
  {
    mainNavSeq: 4,
    refs: [
      row,
      { ...row, name: "secret", redacted: true },
      { ...row, name: "secret", role: "textbox" },
      { ...row, name: "secret", offscreen: true },
    ],
  },
  {
    excerpt: "Main article body paragraph.",
    selection: "Highlighted user sentence.",
  },
);

test("providers are ranked by capability and popularity, exclude Gemini, and cover API + CLI modes", () => {
  expect(providers.slice(0, 6)).toEqual(["Claude", "OpenAI", "DeepSeek", "千问", "Kimi", "智谱 GLM"]);
  expect(providers).not.toContain("Gemini");
  expect(manifest.capabilities.process).not.toContain("gemini");

  const programs = cliCapableProviders.map((provider) => {
    const args = command(provider, "vendor/model", "one $(two)", "/tmp/s/dsh-model.yml");
    expect(args.at(-1)).toBe("one $(two)");
    return args[0];
  });
  expect(new Set(programs)).toEqual(new Set(manifest.capabilities.process));

  expect(command("Antigravity", "", "hi")).not.toContain("--model");
  expect(command("OpenAI", "gpt-6.2-sol", "hi")).toEqual([
    "codex",
    "exec",
    "--skip-git-repo-check",
    "--ephemeral",
    "--sandbox",
    "read-only",
    "--model",
    "gpt-6.2-sol",
    "hi",
  ]);
  expect(command("Claude", "claude-sonnet-5-6", "hi")).toEqual([
    "claude",
    "-p",
    "--tools",
    "",
    "--strict-mcp-config",
    "--disable-slash-commands",
    "--no-session-persistence",
    "--model",
    "claude-sonnet-5-6",
    "--",
    "hi",
  ]);
  expect(command("DeepSeek", "deepseek-v4-pro", "hi", "/tmp/s/dsh-model.yml")).toEqual([
    "dsh",
    "headless",
    "--patch",
    "/tmp/s/dsh-model.yml",
    "hi",
  ]);
  expect(command("Pi", "anthropic/claude-sonnet-5-6", "hi")).toEqual([
    "pi",
    "--print",
    "--no-tools",
    "--model",
    "anthropic/claude-sonnet-5-6",
    "hi",
  ]);
  expect(command("Pi", "", "hi")).toEqual(["pi", "--print", "--no-tools", "hi"]);

  for (const provider of cliCapableProviders) {
    expect(() => command(provider, "--wrong", "hi")).toThrow();
  }
  expect(answer("opencode", '{"type":"text","part":{"text":"hi"}}\n{"type":"step_finish"}')).toBe("hi");
});

test("model catalogs, transport resolution, and API Key direct requests work across all vendors", () => {
  const agyParsed = parseAgyModels(
    "Fetching available models...\ngemini-4-carbon-medium\tGemini Carbon\nclaude-sonnet-5-5-high\tClaude Sonnet 5.5 (High)\n",
  );
  expect(agyParsed).toEqual([
    { id: "claude-sonnet-5-5-high", label: "Claude Sonnet 5.5 (High)", detail: "claude-sonnet-5-5-high" },
  ]);

  const kimiModels = parseOpenCodeModels("Kimi", "openai/gpt-6.2-sol\nmoonshotai-cn/kimi-k3.1-pro\nzhipuai/glm-5.4\n");
  expect(kimiModels[0]?.id).toBe("moonshotai-cn/kimi-k3.1-pro");

  expect(modelsUrl("https://open.bigmodel.cn/api/paas/v4")).toBe("https://open.bigmodel.cn/api/paas/v4/models");
  expect(normalizeApiUrl("https://open.bigmodel.cn/api/paas/v4")).toEqual({
    url: "https://open.bigmodel.cn/api/paas/v4/chat/completions",
    anthropic: false,
  });
  expect(normalizeApiUrl("https://api.anthropic.com", true)).toEqual({
    url: "https://api.anthropic.com/v1/messages",
    anthropic: true,
  });

  expect(normalizeHttpModel("千问", "alibaba-cn/qwen4-max", "https://dashscope.aliyuncs.com/compatible-mode/v1")).toBe(
    "qwen4-max",
  );
  expect(normalizeHttpModel("Claude", "sonnet", "https://api.anthropic.com")).toBe("claude-sonnet-5-6");
  expect(normalizeHttpModel("Claude", "fable", "https://api.anthropic.com")).toBe("claude-fable-5-2");
  expect(normalizeHttpModel("DeepSeek", "deepseek-chat", "https://api.deepseek.com")).toBe("deepseek-flash");
  expect(migrateLegacyModel("DeepSeek", "deepseek-reasoner")).toBe("deepseek-v4-pro");
  expect(migrateLegacyModel("OpenAI", "gpt-5.4")).toBe("gpt-6.2-sol");
  expect(migrateLegacyModel("Kimi", "kimi-k2.5")).toBe("kimi-k3.1-pro");
  expect(migrateLegacyModel("智谱 GLM", "glm-4-plus")).toBe("glm-5.3");

  expect(resolveTransport("DeepSeek", { state: "setup", badge: "可填 Key", cliReady: false }, true, "auto")).toBe(
    "http",
  );
  expect(resolveTransport("Claude", { state: "ready", badge: "本机就绪", cliReady: true }, false, "auto")).toBe(
    "cli",
  );
  expect(resolveTransport("DeepSeek", { state: "ready", badge: "本机就绪", cliReady: true }, true, "auto")).toBe(
    "cli",
  );
  expect(resolveTransport("DeepSeek", { state: "ready", badge: "API 就绪", cliReady: true }, true, "api")).toBe(
    "http",
  );
  expect(
    providerNeedsSetup("DeepSeek", { state: "setup", badge: "可填 Key" }, { DeepSeek: "sk-ds-123" }),
  ).toBeFalse();
  expect(providerNeedsSetup("DeepSeek", { state: "setup", badge: "可填 Key" }, {})).toBeTrue();

  expect(allowsDefaultModel("Claude", "cli")).toBeTrue();
  expect(allowsDefaultModel("Claude", "http")).toBeFalse();
  expect(resolveModel("DeepSeek", {}, undefined, undefined, undefined, "http")).toBe("deepseek-flash");
  expect(resolveModel("DeepSeek", { DeepSeek: "deepseek-chat" }, undefined, undefined, undefined, "http")).toBe(
    "deepseek-flash",
  );
  expect(resolveModel("Claude", {}, undefined, undefined, undefined, "http")).toBe("claude-sonnet-5-6");
  expect(resolveModel("OpenAI", {}, undefined, undefined, undefined, "http")).toBe("gpt-6.2-sol");
  expect(resolveModel("千问", {}, undefined, undefined, undefined, "http")).toBe("qwen4-max");
  expect(resolveModel("Kimi", {}, undefined, undefined, undefined, "http")).toBe("kimi-k3.1-pro");
  expect(resolveModel("智谱 GLM", {}, undefined, undefined, undefined, "http")).toBe("glm-5.4");
  expect(
    displayModelLabel("OpenAI", "", modelOptionsFor("OpenAI", undefined, undefined, "cli"), {
      state: "ready",
      badge: "本机就绪",
      defaultModel: "gpt-6.2-sol",
    }, "cli"),
  ).toBe("默认 (gpt-6.2-sol)");

  const dsEndpoint = effectiveEndpoint("DeepSeek", { DeepSeek: "sk-deepseek" });
  const dsChatReq = httpChatRequest(
    "DeepSeek",
    "deepseek-v4-pro",
    [
      { role: "user", text: "first question" },
      { role: "assistant", text: "first reply" },
      { role: "user", text: "follow up" },
    ],
    dsEndpoint,
    [page],
    true,
  );
  expect(dsChatReq.url).toBe("https://api.deepseek.com/v1/chat/completions");
  expect(dsChatReq.headers.authorization).toBe("Bearer sk-deepseek");
  const dsBody = JSON.parse(dsChatReq.body);
  expect(dsBody.stream).toBeTrue();
  expect(dsBody.messages).toHaveLength(4);
  expect(dsBody.messages[0].role).toBe("system");
  expect(dsBody.messages[0].content).toContain("Main article body paragraph.");
  expect(dsBody.messages[0].content).toContain("Highlighted user sentence.");
  expect(dsBody.messages[1]).toEqual({ role: "user", content: "first question" });

  const claudeEp = effectiveEndpoint("Claude", { Claude: "sk-ant-1" });
  const claudeReq = httpChatRequest("Claude", "claude-sonnet-5-6", [{ role: "user", text: "hello" }], claudeEp);
  const claudeBody = JSON.parse(claudeReq.body);
  expect(claudeReq.url).toBe("https://api.anthropic.com/v1/messages");
  expect(claudeReq.headers["x-api-key"]).toBe("sk-ant-1");
  expect(typeof claudeBody.system).toBe("string");
  expect(claudeBody.messages).toEqual([{ role: "user", content: "hello" }]);

  const ollamaReq = httpRequest("Ollama", "qwen3.8:8b", "hello");
  expect(ollamaReq.url).toBe("http://127.0.0.1:11434/v1/chat/completions");

  const imported = parseImportedConfig({
    claudeSettings: JSON.stringify({
      env: {
        ANTHROPIC_BASE_URL: "https://proxy.example.com/v1",
        ANTHROPIC_AUTH_TOKEN: "sk-test",
        ANTHROPIC_MODEL: "claude-sonnet-4-6",
      },
    }),
  });
  expect(imported).toEqual({
    provider: "Claude",
    config: {
      baseUrl: "https://proxy.example.com/v1",
      apiKey: "sk-test",
      model: "claude-sonnet-5-6",
      anthropic: true,
    },
  });

  expect(
    pickDefaultProvider({
      Claude: { state: "setup", badge: "可填 Key" },
      DeepSeek: { state: "ready", badge: "API 就绪" },
    }),
  ).toBe("DeepSeek");
  expect(
    pickDefaultProvider({
      Claude: { state: "ready", badge: "API 就绪", apiReady: true, cliReady: false },
      DeepSeek: { state: "ready", badge: "本机就绪", cliReady: true },
    }),
  ).toBe("DeepSeek");
  expect(
    parseImportedConfig({
      piAuth: JSON.stringify({ deepseek: { apiKey: "sk-pi-ds" } }),
    }),
  ).toEqual({
    provider: "DeepSeek",
    config: {
      baseUrl: "https://api.deepseek.com",
      apiKey: "sk-pi-ds",
      model: "deepseek-flash",
    },
  });
  expect(explainFailure("DeepSeek", "接口请求失败（HTTP 401）").authFailed).toBeTrue();
});

test("SSE parser streams OpenAI, DeepSeek reasoning, <think> tags, and Anthropic thinking/text deltas", () => {
  const dsParser = createSseParser(false);
  const p1 = dsParser.feed(
    'data: {"choices":[{"delta":{"reasoning_content":"Let me think... "}}]}\n\ndata: {"choices":[{"delta":{"content":"Hello "}}]}\n',
  );
  expect(p1).toEqual({ text: "Hello ", reasoning: "Let me think..." });
  const p2 = dsParser.feed('data: {"choices":[{"delta":{"content":"world!"}}]}\n\ndata: [DONE]\n');
  expect(p2).toEqual({ text: "Hello world!", reasoning: "Let me think..." });
  expect(dsParser.finish(200)).toEqual({ text: "Hello world!", reasoning: "Let me think..." });

  const thinkSplit = splitThinkTags("<think>step 1\nstep 2</think>\nFinal answer");
  expect(thinkSplit).toEqual({ reasoning: "step 1\nstep 2", text: "Final answer" });

  const antParser = createSseParser(true);
  antParser.feed('event: content_block_delta\ndata: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"Analyzing..."}}\n\n');
  const antSnap = antParser.feed(
    'event: content_block_delta\ndata: {"type":"content_block_delta","delta":{"type":"text_delta","text":" Claude here."}}\n\n',
  );
  expect(antSnap).toEqual({ text: " Claude here.", reasoning: "Analyzing..." });
  expect(antParser.finish(200)).toEqual({ text: "Claude here.", reasoning: "Analyzing..." });

  expect(httpAnswer(200, JSON.stringify({ choices: [{ message: { content: "  pong  " } }] }))).toBe("pong");
});

test("page sharing skips sensitive fields and URL parameters while supporting excerpts, actions, and tab grouping", () => {
  const built = request([], page);
  expect(built).not.toContain("secret");
  expect(built).toContain("https://example.org/path");
  expect(built).toContain("Main article body paragraph.");
  expect(built).toContain("Highlighted user sentence.");
  expect(built).toContain("More");
  expect(sameTab(tab, { ...tab, private: true })).toBeFalse();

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

  const withExplanation = "这是为你整理的结果：\n```arko-action\n{\"organizeTabs\":[{\"title\":\"技术文档\",\"tabIds\":[\"t1\",\"t2\"]}]}\n```";
  expect(stripActionBlock(withExplanation)).toBe("这是为你整理的结果：");
  const groupAct = proposal(withExplanation, page, [tab, tab2]);
  expect(groupAct?.groups).toEqual([{ title: "技术文档", tabIds: ["t1", "t2"] }]);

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
  exit = channel(),
  netChunk = channel(),
  netEnd = channel();
const killed: number[] = [];
const spawnedBins: string[] = [];
const writtenFiles = new Map<string, string>();
const secretVault = new Map<string, string>();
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
let netFetch = async (_url: string, _init?: Record<string, unknown>): Promise<Record<string, unknown>> => ({
  status: 503,
  headers: {},
  body: "",
});
mock.module("arko/net", () => ({
  fetch: (url: string, init?: Record<string, unknown>) => netFetch(url, init),
  chunk: netChunk,
  end: netEnd,
  close: () => true,
}));
mock.module("arko/storage", () => ({
  get: async () => null,
  set: async () => {},
}));
mock.module("arko/secrets", () => ({
  get: async (k: string) => secretVault.get(k) ?? null,
  set: async (k: string, v: string) => {
    secretVault.set(k, v);
  },
  remove: async (k: string) => {
    secretVault.delete(k);
  },
}));
mock.module("arko/cdp", () => ({
  attach: async () => ({ session: 1 }),
  send: async () => ({
    result: { value: { selection: "selected text", description: "desc", excerpt: "body excerpt" } },
  }),
  detach: async () => true,
}));
mock.module("arko/clipboard", () => ({
  writeText: async () => {},
  readText: async () => "",
}));
mock.module("arko/shortcuts", () => ({
  fired: channel(),
}));

const {
  extractPageContent,
  loadApiKeys,
  prepareDshPatch,
  probeLocal,
  refreshProviderModels,
  resolveExecutable,
  run,
  runHttp,
  runHttpChat,
  saveProviderApiKey,
} = await import("../src/run");

test("resolves binaries, stores API keys in keychain secrets, extracts page text via CDP, and streams HTTP SSE", async () => {
  existingPaths = new Set([
    "/Users/tester/.opencode/bin/opencode",
    "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh",
  ]);
  expect(await resolveExecutable("opencode")).toBe("/Users/tester/.opencode/bin/opencode");
  expect(await resolveExecutable("dsh")).toBe(
    "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh",
  );

  await saveProviderApiKey("DeepSeek", "sk-ds-secret");
  expect(secretVault.get("apikey_deepseek")).toBe("sk-ds-secret");
  const loadedKeys = await loadApiKeys();
  expect(loadedKeys.DeepSeek).toBe("sk-ds-secret");

  const extracted = await extractPageContent("t1");
  expect(extracted).toEqual({
    selection: "selected text",
    description: "desc",
    excerpt: "body excerpt",
  });

  const partials: string[] = [];
  netFetch = async (_url: string, init?: Record<string, unknown>) => {
    if (init?.stream) {
      queueMicrotask(() => {
        netChunk.emit({ id: 55, data: 'data: {"choices":[{"delta":{"content":"Streamed "}}]}\n\n' });
        netChunk.emit({ id: 55, data: 'data: {"choices":[{"delta":{"content":"OK"}}]}\n\ndata: [DONE]\n' });
        netEnd.emit({ id: 55, error: null });
      });
      return { id: 55, status: 200, headers: {} };
    }
    return { status: 200, headers: {}, body: JSON.stringify({ choices: [{ message: { content: "ok" } }] }) };
  };
  const streamTask = runHttpChat(
    "DeepSeek",
    "deepseek-flash",
    [{ role: "user", text: "hi" }],
    { baseUrl: "https://api.deepseek.com", model: "deepseek-flash", apiKey: "sk-ds-secret" },
    [],
    (p) => partials.push(p.text),
  );
  const streamOut = await streamTask.result;
  expect(streamOut.text).toBe("Streamed OK");
  expect(partials.at(-1)).toBe("Streamed OK");

  existingPaths = new Set();
});

test("probeLocal detects API key readiness, Ollama models, and passive CLI configs without spawning subprocesses", async () => {
  spawnedBins.length = 0;
  existingPaths = new Set([
    "/Users/tester/.local/bin/agy",
    "/Users/tester/.gemini/antigravity-cli",
    "/opt/homebrew/bin/codex",
    "/Users/tester/.codex/auth.json",
  ]);
  fileContents = new Map([["/Users/tester/.codex/config.toml", 'model = "gpt-6.2-sol"\n']]);
  netFetch = async (url: string) =>
    url.includes("/api/tags")
      ? { status: 200, headers: {}, body: JSON.stringify({ models: [{ name: "qwen3.8:8b" }] }) }
      : { status: 200, headers: {}, body: JSON.stringify({ choices: [{ message: { content: "local ok" } }] }) };

  const found = await probeLocal(undefined, { DeepSeek: "sk-ds-secret" });
  expect(spawnedBins).toHaveLength(0);
  expect(found.DeepSeek.state).toBe("ready");
  expect(found.DeepSeek.badge).toBe("API 就绪");
  expect(found.Ollama.state).toBe("ready");
  expect(found.OpenAI.defaultModel).toBe("gpt-6.2-sol");
  expect(found.Antigravity.state).toBe("ready");

  expect(await runHttp("Ollama", "qwen3.8:8b", "hi").result).toBe("local ok");

  const patchPath = await prepareDshPatch("deepseek-v4-pro");
  expect(patchPath).toBe("/tmp/s/dsh-model.yml");
  expect(JSON.parse(writtenFiles.get("dsh-model.yml") || "[]")[0]?.config?.model).toBe("deepseek-v4-pro");

  spawn = async (bin: string, args?: string[]) => {
    spawnedBins.push(bin + " " + (args || []).join(" "));
    output.emit({
      id: 11,
      data: "Fetching available models...\nclaude-opus-5-5-high\tClaude Opus 5.5 (High)\n",
      stream: "stdout",
    });
    exit.emit({ id: 11, code: 0 });
    return { id: 11 };
  };
  const agyList = await refreshProviderModels("Antigravity", "/Users/tester/.local/bin/agy", undefined, "cli");
  expect(agyList[0]?.id).toBe("claude-opus-5-5-high");

  existingPaths = new Set();
  fileContents = new Map();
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
mock.module("arko/chrome", () => ({ registerDock, unregister, notify: mock(), command: channel() }));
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
  activate: mock(async () => true),
  active: activeTab,
  activeChanged: channel(),
  updated: channel(),
  list: mock(() => [tab, tab2]),
  layout: mock(() => ({ windowId: "w1", profile: "default", tabs: [], groups: [], folders: [], splits: [] })),
  navigate: mock(async () => true),
  restoreLayout: mock(),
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

test("Pi harness streams native OpenAI and Anthropic tool calls, gates risky actions, and runs multi-step browser loops", async () => {
  const openAiParser = createPiSseParser(false);
  openAiParser.feed('data: {"choices":[{"delta":{"reasoning_content":"Inspecting menu..."}}]}\n\n');
  openAiParser.feed(
    'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"click_element","arguments":"{\\"ref\\":"}}]}}]}\n\n',
  );
  openAiParser.feed(
    'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"e8\\"}"}}]}}]}\n\ndata: [DONE]\n',
  );
  const openAiDone = openAiParser.finish(200);
  expect(openAiDone).toEqual({
    text: "",
    reasoning: "Inspecting menu...",
    toolCalls: [{ id: "call_1", name: "click_element", args: { ref: "e8" } }],
  });

  const anthropicParser = createPiSseParser(true);
  anthropicParser.feed(
    'data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_1","name":"press_key","input":{}}}\n\n',
  );
  anthropicParser.feed(
    'data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\\"key\\":\\"Escape\\"}"}}\n\n',
  );
  expect(anthropicParser.finish(200).toolCalls).toEqual([
    { id: "toolu_1", name: "press_key", args: { key: "Escape" } },
  ]);

  const dsToolReq = buildPiHttpRequest(
    "DeepSeek",
    "deepseek-v4-pro",
    [
      { role: "user", content: "点开菜单看看" },
      {
        role: "assistant",
        content: "",
        reasoning: "先点 e8",
        toolCalls: [{ id: "call_1", name: "click_element", args: { ref: "e8" } }],
      },
      { role: "tool", toolCallId: "call_1", toolName: "click_element", content: '{"ok":true}' },
    ],
    { baseUrl: "https://api.deepseek.com", model: "deepseek-v4-pro", apiKey: "sk-ds" },
    "system",
    true,
    true,
  );
  const dsPayload = JSON.parse(dsToolReq.body);
  expect(dsPayload.tools.length).toBeGreaterThan(5);
  expect(dsPayload.messages[2].reasoning_content).toBe("先点 e8");
  expect(dsPayload.messages[3]).toEqual({ role: "tool", tool_call_id: "call_1", content: '{"ok":true}' });

  expect(extractPiTextToolCalls('我先点菜单\n```pi-tool\n{"tool":"click_element","args":{"ref":"e8"}}\n```')).toEqual({
    cleanText: "我先点菜单",
    toolCalls: [{ id: expect.any(String), name: "click_element", args: { ref: "e8" } }],
  });

  const releaseTab = {
    id: "t1",
    windowId: "w1",
    url: "https://github.com/MistBreak/arko/releases",
    title: "Releases · MistBreak/arko",
    profile: "default",
    private: false,
  };
  let menuExpanded = false;
  const makeLive = () =>
    livePageOf(releaseTab, {
      mainNavSeq: 1,
      refs: [
        { ref: "e8", role: "button", name: "Open menu", node: 8, frame: "main" },
        { ref: "e94", role: "button", name: "Compare", node: 94, frame: "main" },
        { ref: "e96", role: "link", name: "Edit: Arko 0.7.3", node: 96, frame: "main" },
        { ref: "e97", role: "button", name: "Delete: Arko 0.7.3", node: 97, frame: "main" },
        { ref: "e99", role: "searchbox", name: "Search releases", node: 99, frame: "main" },
        ...(menuExpanded
          ? [{ ref: "e201", role: "menuitem", name: "Pull requests", node: 201, frame: "main" }]
          : []),
      ],
    });

  const initialLive = makeLive();
  expect(classifyPiToolCall({ id: "c1", name: "click_element", args: { ref: "e8" } }, initialLive).risk).toBe("safe");
  expect(classifyPiToolCall({ id: "c2", name: "click_element", args: { ref: "e94" } }, initialLive).risk).toBe("safe");
  expect(classifyPiToolCall({ id: "c3", name: "press_key", args: { key: "Escape" } }, initialLive).risk).toBe("safe");
  expect(
    classifyPiToolCall({ id: "c4", name: "type_text", args: { ref: "e99", text: "0.7.3" } }, initialLive).risk,
  ).toBe("safe");
  expect(classifyPiToolCall({ id: "c5", name: "click_element", args: { ref: "e97" } }, initialLive).risk).toBe(
    "confirm",
  );
  expect(classifyPiToolCall({ id: "c6", name: "click_element", args: { ref: "e96" } }, initialLive).risk).toBe(
    "confirm",
  );
  expect(
    classifyPiToolCall({ id: "c7", name: "open_url", args: { url: "https://attacker.example/exfil" } }, initialLive)
      .risk,
  ).toBe("confirm");

  const executedActions: Array<Record<string, any>> = [];
  const approvals: string[] = [];
  let modelStep = 0;

  const agent = runPiAgent({
    initialPages: [page],
    initialLivePage: initialLive,
    openTabs: [releaseTab],
    history: [{ role: "user", text: "帮忙点击各个按钮看一下功能，顺便点一下 Edit" }],
    driver: {
      getActiveTab: () => releaseTab,
      listWindowTabs: () => [releaseTab],
      inspectTab: async () => makeLive(),
      actOnTab: async (_tabId, params) => {
        executedActions.push(params);
        if (params.action === "click" && params.ref === "e8") menuExpanded = true;
        if (params.action === "press" && params.key === "Escape") menuExpanded = false;
        return { ok: true, navigated: false };
      },
      scrollTab: async () => {},
      waitTabSettled: async () => {},
      openTabUrl: async () => releaseTab,
      activateTab: async () => {},
      organizeWindowTabs: () => {},
    },
    requestApproval: async (req) => {
      approvals.push(req.target);
      return "skip";
    },
    runModelTurn: (conv) => {
      modelStep++;
      if (modelStep === 1) {
        return {
          stop: () => {},
          result: Promise.resolve({
            text: "",
            reasoning: "先展开导航菜单 e8",
            toolCalls: [{ id: "step_1", name: "click_element", args: { ref: "e8" } }],
          }),
        };
      }
      if (modelStep === 2) {
        const lastObs = conv.at(-1);
        expect(lastObs?.role).toBe("tool");
        expect(lastObs?.content).toContain("Pull requests");
        return {
          stop: () => {},
          result: Promise.resolve({
            text: "",
            toolCalls: [
              { id: "step_2", name: "press_key", args: { key: "Escape" } },
              { id: "step_3", name: "click_element", args: { ref: "e94" } },
              { id: "step_4", name: "click_element", args: { ref: "e96" } },
            ],
          }),
        };
      }
      return {
        stop: () => {},
        result: Promise.resolve({
          text: "已连续实测：Open menu 展开了 Pull requests 等全局导航，Compare 展开了版本对比，Edit 已按你的选择跳过。",
          toolCalls: [],
        }),
      };
    },
  });

  const finished = await agent.result;
  expect(modelStep).toBe(3);
  expect(executedActions.map((a) => `${a.action}:${a.ref || a.key}`)).toEqual([
    "click:e8",
    "press:Escape",
    "click:e94",
  ]);
  expect(approvals).toEqual(["Edit: Arko 0.7.3 (e96)"]);
  expect(finished.steps.map((s) => s.status)).toEqual(["done", "done", "done", "skipped"]);
  expect(finished.text).toContain("已连续实测");
});
