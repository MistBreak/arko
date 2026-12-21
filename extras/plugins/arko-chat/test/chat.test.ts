import { test, expect, mock } from "bun:test";
import manifest from "../plugin.json";
import { answer, command, providers, proposal, pageOf, request, checkTarget, sameTab } from "../src/chat";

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

test("all tools use declared executables with separate arguments", () => {
  const programs = providers.map((provider) => {
    const args = command(provider, "vendor/model", "one $(two)");
    expect(args.at(-1)).toBe("one $(two)");
    return args[0];
  });
  expect([...new Set(programs)]).toEqual(manifest.capabilities.process);
  expect(() => command("Kimi", "--wrong", "hi")).toThrow();
  expect(answer("opencode", '{"type":"text","part":{"text":"hi"}}\n{"type":"step_finish"}')).toBe("hi");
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
let spawn = async () => ({ id: 1 });
mock.module("arko/process", () => ({
  output,
  exit,
  spawn: () => spawn(),
  write: async () => {},
  closeStdin: () => true,
  kill: async (id: number) => {
    killed.push(id);
  },
}));
const { run } = await import("../src/run");
test("replay output arriving before spawn resolves, ignoring unrelated processes", async () => {
  spawn = async () => {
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
const jsx = (_type: string, props: unknown) => props;
mock.module("react/jsx-dev-runtime", () => ({ jsxDEV: jsx }));
mock.module("react/jsx-runtime", () => ({ jsx }));
mock.module("arko/chrome", () => ({ registerDock, unregister, notify: mock() }));
mock.module("arko/widgets", () => ({ TextInput: mock(), LiquidGlass: mock() }));
mock.module("arko/tabs", () => ({ active: mock(), open: mock() }));
mock.module("arko/browser", () => ({ call: mock() }));

test("startup opens one right dock and the toolbar can close and reopen it", async () => {
  const plugin = await import("../" + manifest.main);
  const button = plugin[manifest.contributes.slots[0].export]();
  expect(button.children).toBe("AI");
  expect(registerDock).toHaveBeenCalledTimes(1);
  expect(registerDock).toHaveBeenCalledWith({
    id: "arko-chat.right",
    title: "Arko Chat",
    edge: "right",
    view: manifest.contributes.slots[0].view,
  });
  button.onClick();
  await Promise.resolve();
  expect(unregister).toHaveBeenCalledWith(7);
  button.onClick();
  button.onClick();
  expect(registerDock).toHaveBeenCalledTimes(2);
});
