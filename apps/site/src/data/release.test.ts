import assert from "node:assert/strict";
import { test } from "node:test";
import { linuxTarball, macDmg, windowsInstaller } from "./desktopAssets.ts";
import release from "./release.json" with { type: "json" };
import { DMG, INTEL_DMG, LINUX_TARBALL, NIGHTLY, NIGHTLY_INTEL, NIGHTLY_INTEL_VERSION, NIGHTLY_VERSION, WINDOWS_SETUP } from "./release.ts";

const downloads = "https://github.com/MistBreak/arko/releases/download";

test("Windows links use the published installer for each architecture", () => {
  const { windows } = release;
  assert.match(windows, /^\d+\.\d+\.\d+(-nightly\.\d+)?$/);
  for (const arch of ["x64", "arm64"] as const) {
    assert.equal(WINDOWS_SETUP[arch], `${downloads}/v${windows}/${windowsInstaller(windows, arch)}`);
  }
});

test("Linux, stable Mac and nightly Mac downloads resolve to published GitHub release assets", () => {
  const { version, intel, linux } = release;
  assert.equal(LINUX_TARBALL, `${downloads}/v${linux}/${linuxTarball(linux)}`);
  assert.equal(DMG, `${downloads}/v${version}/${macDmg(version)}`);
  assert.equal(INTEL_DMG, `${downloads}/v${intel}/${macDmg(intel, true)}`);
  assert.equal(
    NIGHTLY,
    NIGHTLY_VERSION ? `${downloads}/v${NIGHTLY_VERSION}/${macDmg(NIGHTLY_VERSION)}` : "https://github.com/MistBreak/arko/releases",
  );
  assert.equal(
    NIGHTLY_INTEL,
    NIGHTLY_INTEL_VERSION ? `${downloads}/v${NIGHTLY_INTEL_VERSION}/${macDmg(NIGHTLY_INTEL_VERSION, true)}` : null,
  );
});
