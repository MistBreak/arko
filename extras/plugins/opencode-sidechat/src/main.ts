import { list, kill } from "arko/process";
import { fired } from "arko/shortcuts";

fired.on((event: { command: string }) => {
  if (event.command !== "opencode-sidechat.stop") return;
  for (const running of list()) kill(running.id, "term").catch(() => {});
});
