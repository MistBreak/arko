import assert from "node:assert/strict";
import test from "node:test";
import { sideLaunchEnv, startupTrace } from "./launch-env.mjs";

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

test("startup traces pass Chromium flags in GPUI argv and legacy instance settings", () => {
  const { args, env } = startupTrace(true, "startup,toplevel", "/tmp/launch files/trace.json");
  assert.deepEqual(env, []);
  assert.deepEqual(args, [
    "--trace-startup=startup,toplevel", "--trace-startup-file=/tmp/launch files/trace.json",
    "--trace-startup-duration=4", "--trace-startup-format=json",
  ]);
  assert.deepEqual(startupTrace(false, "startup,toplevel", "/tmp/launch files/trace.json"), {
    args: [], env: [`ARKO_INSTANCE=chromiumSwitches=${args.join(" ")}`],
  });
});
