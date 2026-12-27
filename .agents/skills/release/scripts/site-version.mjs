#!/usr/bin/env node
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";

const [version] = process.argv.slice(2);
const stable = /^\d+\.\d+\.\d+$/.test(version ?? "");
const nightly = /^\d+\.\d+\.\d+-nightly\.\d+$/.test(version ?? "");
if (!stable && !nightly) {
  console.error(
    "usage: site-version.mjs <version>: points the site's downloads at that published release (a stable moves the Mac and README downloads, and the Intel Mac one when it has Arko-<version>-x86_64.dmg; any release with a Linux tarball moves the Linux one)",
  );
  process.exit(64);
}
const root = execFileSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" }).trim();
const repo = "MistBreak/arko";
const assets = JSON.parse(execFileSync("gh", ["release", "view", `v${version}`, "-R", repo, "--json", "assets"], { encoding: "utf8" })).assets;
const releasePath = `${root}/apps/site/src/data/release.json`;
const release = JSON.parse(readFileSync(releasePath, "utf8"));

const linuxName = `Arko-${version}-linux-x64.tar.xz`;
if (assets.some((asset) => asset.name === linuxName)) release.linux = version;
else console.log(`note: v${version} has no ${linuxName}, so the Linux download stays on ${release.linux}`);

const winX64Name = `Arko-${version}-windows-x64-setup.exe`;
const winArm64Name = `Arko-${version}-windows-arm64-setup.exe`;
if (assets.some((asset) => asset.name === winX64Name) && assets.some((asset) => asset.name === winArm64Name)) {
  release.windows = version;
} else {
  console.log(`note: v${version} lacks ${winX64Name} or ${winArm64Name}, so the Windows download stays on ${release.windows}`);
}

if (nightly) {
  const nightlyDmg = assets.find((asset) => asset.name === `Arko-${version}.dmg` || asset.name === `Arko-${version}-arm64.dmg`);
  if (nightlyDmg) release.nightly = version;
  if (assets.some((asset) => asset.name === `Arko-${version}-x86_64.dmg` || asset.name === `Arko-${version}-x64.dmg`)) release.nightlyIntel = version;
  writeFileSync(releasePath, `${JSON.stringify(release)}\n`);
  console.log(`site: Nightly ${release.nightly ?? "unchanged"}; Linux ${release.linux}; the Mac download stays on ${release.version}`);
  process.exit(0);
}

const dmgName = `Arko-${version}.dmg`;
const dmg = assets.find((asset) => asset.name === dmgName);
if (!dmg) {
  console.error(`v${version} has no ${dmgName}: publish it first`);
  process.exit(1);
}

const intelName = `Arko-${version}-x86_64.dmg`;
if (assets.some((asset) => asset.name === intelName)) release.intel = version;
else console.log(`note: v${version} has no ${intelName}, so the Intel Mac download stays on ${release.intel ?? "the Intel nightly"}`);

writeFileSync(releasePath, `${JSON.stringify({ ...release, version, dmgBytes: dmg.size })}\n`);

const megabytes = Math.round(dmg.size / 1e6);
const readmePath = `${root}/README.md`;
const readme = readFileSync(readmePath, "utf8");
const updated = readme
  .replace(/releases\/(?:latest\/download|download\/v[\d.]+)\/Arko-[\d.]+\.dmg/g, `releases/download/v${version}/${dmgName}`)
  .replace(/Download Arko [\d.]+/g, `Download Arko ${version}`)
  .replace(/\d+ MB DMG/g, `${megabytes} MB DMG`)
  .replace(/It’s \d+ MB/g, `It’s ${megabytes} MB`);
writeFileSync(readmePath, updated);
console.log(`site and README: Arko ${version}, ${megabytes} MB (${dmg.size} bytes); Intel Mac ${release.intel ?? "nightly only"}; Windows ${release.windows}; Linux ${release.linux}`);
