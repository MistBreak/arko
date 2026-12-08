import assert from "node:assert/strict";
import test from "node:test";
import { sideLaunchEnv } from "./launch-env.mjs";

const shared = ["DYLD_INSERT_LIBRARIES=/tmp/shared.dylib", "ARKO_X=1"];
const controlOnly = ["DYLD_INSERT_LIBRARIES=/tmp/control.dylib", "ARKO_SWITCHES=freezeWatchOff=on"];

test("the control loads the shared libraries and its own, and gets its own variables", () => {
  const { extra, libraries } = sideLaunchEnv(shared, controlOnly, "control", ["ARKO_INSTANCE=1"]);
  assert.deepEqual(libraries, ["/tmp/shared.dylib", "/tmp/control.dylib"]);
  assert.deepEqual(extra, ["ARKO_X=1", "ARKO_SWITCHES=freezeWatchOff=on", "ARKO_INSTANCE=1"]);
});

test("the switches written for a launch are the whole value after ARKO_SWITCHES=", () => {
  assert.equal(sideLaunchEnv([], controlOnly, "control").switches, "freezeWatchOff=on");
  assert.equal(sideLaunchEnv(["ARKO_SWITCHES=a=on,b=off"], [], "candidate").switches, "a=on,b=off");
  assert.equal(sideLaunchEnv([], controlOnly, "candidate").switches, undefined);
});

test("the candidate gets none of the control's libraries or variables", () => {
  const { extra, libraries } = sideLaunchEnv(shared, controlOnly, "candidate");
  assert.deepEqual(libraries, ["/tmp/shared.dylib"]);
  assert.deepEqual(extra, ["ARKO_X=1"]);
});
