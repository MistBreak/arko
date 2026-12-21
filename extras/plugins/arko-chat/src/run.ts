import { spawn, kill, output, exit, write, closeStdin } from "arko/process";

import { answer } from "./chat";

type Event = { id: number; stream: "stdout" | "stderr"; data: string } | { id: number; code: number | null };

export function run([program, ...args]: string[]) {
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
        const started = await spawn(program, args, { cwd: "." });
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
