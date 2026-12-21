import assert from "node:assert/strict";
import { resolve } from "node:path";
import test from "node:test";
import { armLaunchOptions, chromiumSwitches, gpuiSwitchArgs, parseArm } from "./scroll-frames-arm.mjs";

const launchBase = { data: "/tmp/scroll-data", port: 9561, startUrl: "http://127.0.0.1:9571/article" };

test("xbench forwards feature lists and repeated V8 options without swallowing instance settings", () => {
  const env = {
    ARKO_INSTANCE: "updateFeed=http://localhost/appcast.xml,chromiumSwitches=--disable-features=A,B --js-flags=--trace-gc,allowAudio",
    ARKO_CHROMIUM_SWITCHES: "--js-flags=--memory-reducer-delay-ms=4000",
  };
  assert.deepEqual(gpuiSwitchArgs(chromiumSwitches(env)), [
    "--disable-features=A,B", "--js-flags=--trace-gc", "--js-flags=--memory-reducer-delay-ms=4000",
  ]);
  assert.deepEqual(chromiumSwitches({}), []);
});

test("parseArm and armLaunchOptions forward direct Chromium switches via argv for GPUI", () => {
  const uncapped = parseArm("battery=/tmp/Arko.app,battery");
  const capped = parseArm("capped=/tmp/Arko.app,battery,--energy-saver-fps-limit=30");
  assert.equal(uncapped.label, "battery");
  assert.equal(uncapped.app, resolve("/tmp/Arko.app"));
  assert.equal(uncapped.battery, true);
  assert.deepEqual(uncapped.env, {});
  assert.deepEqual(uncapped.args, []);
  assert.deepEqual(capped.env, {});
  assert.deepEqual(capped.args, ["--energy-saver-fps-limit=30"]);

  const uncappedLaunch = armLaunchOptions(uncapped, launchBase);
  const cappedLaunch = armLaunchOptions(capped, launchBase);
  assert.deepEqual(uncappedLaunch.test, { lowPowerMode: true });
  assert.equal(uncappedLaunch.args, undefined);
  assert.deepEqual(cappedLaunch.test, { lowPowerMode: true });
  assert.deepEqual(cappedLaunch.args, ["--energy-saver-fps-limit=30"]);
});

test("parseArm extracts chromiumSwitches from ARKO_INSTANCE and ARKO_CHROMIUM_SWITCHES into GPUI argv", () => {
  const arm = parseArm(
    "capped=/tmp/Arko.app,battery,ARKO_INSTANCE=allowAudio,chromiumSwitches=--enable-features=Foo,Bar --energy-saver-fps-limit=30",
  );
  assert.equal(arm.battery, true);
  assert.equal(
    arm.env.ARKO_INSTANCE,
    "allowAudio,chromiumSwitches=--enable-features=Foo,Bar --energy-saver-fps-limit=30",
  );
  assert.deepEqual(arm.args, ["--enable-features=Foo,Bar", "--energy-saver-fps-limit=30"]);
  assert.deepEqual(armLaunchOptions(arm, launchBase).args, [
    "--enable-features=Foo,Bar",
    "--energy-saver-fps-limit=30",
  ]);

  const legacy = parseArm("legacy=/tmp/Arko.app,ARKO_CHROMIUM_SWITCHES=--energy-saver-fps-limit=30 --v=1");
  assert.deepEqual(legacy.args, ["--energy-saver-fps-limit=30", "--v=1"]);
  assert.deepEqual(armLaunchOptions(legacy, launchBase).args, ["--energy-saver-fps-limit=30", "--v=1"]);
});

test("parseArm preserves comma-separated values in direct switches and list env vars", () => {
  const arm = parseArm(
    "combo=/tmp/Arko.app,ARKO_SWITCHES=a=on,b=off,ARKO_INSTANCE=chromiumSwitches=--v=1,--enable-features=A,B,--energy-saver-fps-limit=30,battery",
  );
  assert.equal(arm.battery, true);
  assert.deepEqual(arm.env, {
    ARKO_SWITCHES: "a=on,b=off",
    ARKO_INSTANCE: "chromiumSwitches=--v=1",
  });
  assert.deepEqual(arm.args, ["--v=1", "--enable-features=A,B", "--energy-saver-fps-limit=30"]);
});

test("gpuiSwitchArgs prefixes engine-only separator only when a switch would be eaten by Arko CLI", () => {
  assert.deepEqual(gpuiSwitchArgs([]), []);
  assert.deepEqual(gpuiSwitchArgs(["--energy-saver-fps-limit=30"]), ["--energy-saver-fps-limit=30"]);
  assert.deepEqual(gpuiSwitchArgs(["-v=1", "--energy-saver-fps-limit=30"]), [
    "--",
    "-v=1",
    "--energy-saver-fps-limit=30",
  ]);
  assert.deepEqual(gpuiSwitchArgs(["--version"]), ["--", "--version"]);
  assert.deepEqual(gpuiSwitchArgs(["--", "-v=1"]), ["--", "-v=1"]);
});

test("parseArm rejects malformed arm specifications", () => {
  assert.throws(() => parseArm("missing-equals"), /invalid --arm/);
  assert.throws(() => parseArm("label="), /missing app path/);
  assert.throws(() => parseArm("label=/tmp/Arko.app,stray"), /invalid --arm option/);
});
