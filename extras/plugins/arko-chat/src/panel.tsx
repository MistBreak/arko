import type { ViewContext } from "arko/ui";
import { registerDock, unregister, notify } from "arko/chrome";
import { TextInput, LiquidGlass } from "arko/widgets";
import { active, open } from "arko/tabs";
import { call } from "arko/browser";
import { providers, command, proposal, pageOf, checkTarget, sameTab, request } from "./chat";
import type { Message, Tab, Snapshot, Provider } from "./chat";
import { run } from "./run";

let handle = 0,
  changing = false;
let generation = 0;
let current: ReturnType<typeof run> | undefined;
const chip = "flex flex-row items-center px-2 py-1 rounded-lg text-xs cursor-pointer hover:bg-surface-hover";
const primary = "px-3 py-1 rounded-full text-sm bg-accent text-white cursor-pointer";
const describe = (error: unknown) => (error instanceof Error ? error.message : String(error));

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
        view: "src/panel.tsx",
      });
  } catch (error) {
    void notify("Arko Chat", describe(error));
  } finally {
    changing = false;
  }
}

void toggle();

export function Toolbar() {
  return (
    <div
      class="flex flex-row items-center justify-center size-7 rounded-full bg-accent text-white text-xs font-semibold cursor-pointer"
      onClick={() => void toggle()}
    >
      AI
    </div>
  );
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
  const [provider, select] = cx.useState<Provider>("Codex");
  const [menu, show] = cx.useState(false);
  const [models, setModels] = cx.useState<Record<string, string>>({});
  const [messages, setMessages] = cx.useState<Message[]>([]);
  const [draft, edit] = cx.useState("");
  const [attached, attach] = cx.useState<Tab | null>(null);
  const [pending, propose] = cx.useState<ReturnType<typeof proposal>>(undefined);
  const [status, report] = cx.useState("");
  const [busy, wait] = cx.useState(false);
  const lock = cx.useRef(false);
  const origin = cx.useRef<Tab | null>(null);
  const custom = ["Kimi", "智谱 GLM", "千问"].includes(provider);
  const model = models[provider] || "";

  function reset(next: Provider) {
    if (lock.current) return;
    select(next);
    show(false);
    attach(null);
    setMessages([]);
    propose(undefined);
    report("");
    edit("");
  }
  async function perform(task: () => Promise<void>) {
    if (lock.current) return;
    lock.current = true;
    wait(true);
    report("");
    show(false);
    try {
      await task();
    } catch (error) {
      report(describe(error));
    } finally {
      lock.current = false;
      wait(false);
    }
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
      const next: Message[] = [...messages.slice(-38), { role: "user", text }];
      const args = command(provider, model, request(next, page));
      if (current) throw Error("请等待上一次回复结束");
      const task = run(args);
      current = task;
      edit("");
      attach(null);
      setMessages(next);
      try {
        const reply = await task.result;
        const action = proposal(reply, page);
        propose(action);
        setMessages([...next, { role: "assistant", text: action ? "建议操作" : reply }]);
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
      setMessages([...messages.slice(0, -1), { role: "assistant", text: "已执行 · " + pending.label }]);
    });
  }
  return (
    <div class="flex flex-col size-full bg-background text-foreground">
      <div class="flex flex-row items-center justify-between shrink-0 p-3">
        <div class="text-sm font-semibold cursor-pointer" onClick={() => !busy && show(!menu)}>
          {provider + "  ⌄"}
        </div>
        <div class="flex flex-row items-center">
          <div class={chip} onClick={() => reset(provider)}>
            ＋ 新对话
          </div>
          <div class={chip} onClick={() => void toggle()}>
            关闭
          </div>
        </div>
      </div>
      {menu ? (
        <div class="flex flex-col mx-3 p-2 rounded-xl bg-surface border border-border">
          {providers.map((name) => (
            <div key={name} class={chip} onClick={() => (name === provider ? show(false) : reset(name))}>
              {name + (name === provider ? "  ✓" : "")}
            </div>
          ))}
          <div class="text-xs text-muted p-2">切换工具将开始新对话</div>
        </div>
      ) : null}
      {custom ? (
        <div class="mx-3 p-2 rounded-lg bg-surface">
          <TextInput
            value={model}
            placeholder="OpenCode 服务商/模型 ID"
            onChange={(v: string) => {
              if (!busy && !messages.length) setModels({ ...models, [provider]: v });
            }}
          />
          <div class="text-xs text-muted">
            {messages.length ? "新建对话后可更换模型" : "填写 opencode models 中的完整 ID"}
          </div>
        </div>
      ) : null}
      <div class="flex flex-col flex-1 min-h-0 gap-4 p-3 overflow-y-scroll">
        {!messages.length && !menu ? (
          <div class="flex flex-col gap-3 mt-6">
            <div class="text-xl font-semibold">想做点什么？</div>
            <div class="text-sm text-muted">
              使用本机工具对话。选中当前页后，会发送页面标题、站点和可见内容。
            </div>
            <div
              class={chip + " bg-surface"}
              onClick={() => {
                const tab = active();
                if (!tab || tab.private) return report("请在普通窗口打开网页");
                attach(tab);
                edit("总结当前页的三个要点");
              }}
            >
              总结当前页
            </div>
            <div class={chip + " bg-surface"} onClick={() => edit("搜索 ")}>
              搜索网页
            </div>
          </div>
        ) : null}
        {messages.map((m, i) => (
          <div key={i} class={m.role === "user" ? "p-3 rounded-xl bg-surface text-sm" : "text-sm"}>
            {m.text}
          </div>
        ))}
        {busy ? <div class="text-xs text-muted">处理中…</div> : null}
      </div>
      {status ? <div class="mx-3 max-h-24 overflow-y-scroll text-xs text-danger">{status}</div> : null}
      {pending ? (
        <div class="flex flex-col gap-2 mx-3 p-3 rounded-xl bg-surface">
          <div class="text-sm">{pending.label}</div>
          <div class="flex flex-row justify-end gap-2">
            <div
              class={chip}
              onClick={() => {
                propose(undefined);
                setMessages([...messages.slice(0, -1), { role: "assistant", text: "已取消" }]);
              }}
            >
              取消
            </div>
            <div class={primary} onClick={confirm}>
              确认执行
            </div>
          </div>
        </div>
      ) : null}
      <div class="relative shrink-0 m-3 rounded-2xl overflow-hidden">
        <LiquidGlass radius={18} />
        <div class="relative flex flex-col gap-3 p-3">
          <TextInput
            value={draft}
            placeholder={pending ? "请先确认或取消操作" : "询问 " + provider + "…"}
            onChange={(v: string) => {
              if (!busy) edit(v);
            }}
            onSubmit={send}
          />
          <div class="flex flex-row items-center justify-between gap-2">
            <div
              class={chip + " min-w-0 truncate"}
              onClick={() => {
                if (busy) return;
                const tab = active();
                if (!attached && (!tab || tab.private)) return report("请在普通窗口打开网页");
                attach(attached ? null : tab);
              }}
            >
              {attached ? "× " + attached.title.slice(0, 18) : "＋ 当前页"}
            </div>
            {busy ? (
              <div
                class={chip}
                onClick={() => {
                  generation++;
                  current?.stop();
                }}
              >
                停止
              </div>
            ) : (
              <div class={primary} onClick={() => send(draft)}>
                发送 ↑
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
