import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { launchVariables } from "../../../../scripts/lib/instance.mjs";

export function filmEnv(data, scene = {}) {
  const home = join(data, "home");
  const downloads = join(data, "downloads");
  for (const folder of [home, downloads]) mkdirSync(folder, { recursive: true });
  return {
    ARKO_BACKGROUND: "1",
    ARKO_DATA_DIR: data,
    ARKO_TEST_INPUT: "1",
    ARKO_FRAME_TAP: join(data, "tap"),
    ...launchVariables({ instance: { downloadsDir: downloads, ...scene.instance } }),
    ...scene.env,
    HOME: home,
    CFFIXED_USER_HOME: home,
  };
}
