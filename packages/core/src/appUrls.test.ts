import assert from "node:assert/strict";
import { test } from "node:test";
import { appUrlRoute } from "./appUrls.ts";

test("plugin pages use a distinct native host and keep settings routes intact", () => {
  for (const address of ["arko://plugin/reading/progress", "arko://plugin", "arko://plugin/a/b/c"]) {
    assert.deepEqual(appUrlRoute(address), { kind: "page", page: "plugin" });
  }
  assert.deepEqual(appUrlRoute("arko://settings/plugins"), { kind: "settings", section: "plugins" });
  assert.deepEqual(appUrlRoute("arko://plugins"), { kind: "engine", url: "chrome://plugins" });
});
