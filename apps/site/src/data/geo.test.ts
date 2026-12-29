import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { OPERATING_SYSTEMS } from "./jsonLd.ts";
import { FACTS } from "./press.ts";
import { PAGES } from "./site.ts";

const siteRoot = new URL("../../", import.meta.url);
const distDir = new URL("dist/", siteRoot);
const readDist = (rel: string) => readFileSync(new URL(rel, distDir), "utf8");

test("platform facts stay unified across JSON-LD and press metadata", () => {
  assert.match(OPERATING_SYSTEMS, /Apple Silicon and Intel/);
  assert.match(OPERATING_SYSTEMS, /x86-64 and Arm64, Wayland and X11/);
  const platformsFact = FACTS.find((f) => f.term === "Platforms")?.value ?? "";
  assert.match(platformsFact, /Apple Silicon and Intel/);
  assert.match(platformsFact, /github:MistBreak\/arko/);
});

test("built llms.txt, llms-full.txt, sitemap.xml and Markdown mirrors cover all GEO pages cleanly", (t) => {
  if (!existsSync(new URL("llms.txt", distDir))) {
    t.skip("dist not built yet");
    return;
  }

  const llms = readDist("llms.txt");
  const full = readDist("llms-full.txt");
  for (const doc of [llms, full]) {
    assert.doesNotMatch(doc, /\bundefined\b|\bNaN\b/);
    assert.match(doc, /Apple Silicon and Intel/);
    assert.match(doc, /x86-64 and Arm64, Wayland and X11/);
    assert.match(doc, /github:MistBreak\/arko/);
    assert.match(doc, /vs\/chrome\//);
    assert.match(doc, /vs\/zen\//);
    assert.match(doc, /vs\/brave\//);
    assert.match(doc, /zh\//);
  }

  const sitemap = readDist("sitemap.xml");
  for (const key of ["vsChrome", "vsZen", "vsBrave", "linux", "zh", "zhDownloads", "noAi", "claudeBrowser"] as const) {
    assert.match(sitemap, new RegExp(`/arko/${PAGES[key]}</loc>`), key);
  }

  for (const mirror of [
    "index.md",
    "arc.md",
    "cli.md",
    "linux.md",
    "zh.md",
    "zh/downloads.md",
    "benchmarks.md",
    "downloads.md",
    "vs/chrome.md",
    "vs/zen.md",
    "vs/brave.md",
    "vs/dia.md",
    "vs/helium.md",
    "guides/import-from-arc.md",
    "guides/browser-without-ai.md",
    "guides/claude-code-browser.md",
  ]) {
    const body = readDist(mirror);
    assert.match(body, /^# /, mirror);
    assert.match(body, /Canonical URL: https:\/\/mistbreak\.github\.io\/arko\//, mirror);
    assert.doesNotMatch(body, /\bundefined\b/, mirror);
  }
});

test("robots.txt and nginx bot mirror cover major global and Chinese AI search crawlers", () => {
  const robotsSrc = readFileSync(new URL("../pages/robots.txt.ts", import.meta.url), "utf8");
  const nginx = readFileSync(new URL("../../../../infra/site/nginx.conf", import.meta.url), "utf8");
  for (const bot of [
    "OAI-SearchBot",
    "ChatGPT-User",
    "PerplexityBot",
    "Perplexity-User",
    "Claude-SearchBot",
    "Claude-User",
    "Google-Extended",
    "Meta-ExternalAgent",
    "DuckAssistBot",
    "Bytespider",
  ]) {
    assert.match(robotsSrc, new RegExp(`"${bot}"`));
    assert.match(nginx, new RegExp(bot, "i"));
  }
});
