import { SHORT } from "../data/press";
import type { APIRoute } from "astro";
import { agentBenchSummary, compareAgainst } from "../data/benchCompare";
import {
  ANDROID_APK,
  ANDROID_VERSION,
  DMG,
  DMG_SIZE,
  INTEL_DMG,
  INTEL_VERSION,
  LINUX_ARCH_LABEL,
  LINUX_TARBALL,
  LINUX_VERSION,
  MAC_ARCH_LABEL,
  MIN_MACOS,
  NIX_FLAKE,
  REPO,
  TESTFLIGHT,
  VERSION,
  WINDOWS_ARCH_LABEL,
  WINDOWS_SETUP,
} from "../data/release";
import { homeUrl } from "../data/site";

export const GET: APIRoute = ({ site }) => {
  const home = homeUrl(site);
  const url = (path: string) => new URL(path, home).href;
  const vsDia = compareAgainst("dia");
  const vsHelium = compareAgainst("helium");
  const vsChrome = compareAgainst("chrome");
  const agent = agentBenchSummary();
  const row = (cmp: typeof vsDia, id: string) => cmp.rows.find((r) => r.id === id);

  const launchDia = row(vsDia, "launch-window");
  const launchHelium = row(vsHelium, "launch-window");
  const launchChrome = row(vsChrome, "launch-window");
  const linkDia = row(vsDia, "launch-link");
  const newTabChrome = row(vsChrome, "newtab");
  const powerIdleDia = row(vsDia, "power-idle-visible");
  const scrollHelium = row(vsHelium, "power-scroll");

  const speedBullets = [
    launchDia && launchHelium && launchChrome
      ? `  - Cold launch to window: ${launchDia.arkoText} vs Chrome ${launchChrome.rivalText} (${launchChrome.deltaText}), Helium ${launchHelium.rivalText} (${launchHelium.deltaText}) and Dia ${launchDia.rivalText} (${launchDia.deltaText}).`
      : null,
    linkDia ? `  - Cold launch to link painted: ${linkDia.arkoText} vs Dia ${linkDia.rivalText} (${linkDia.deltaText}).` : null,
    newTabChrome ? `  - New tab first paint: ${newTabChrome.arkoText} vs Chrome ${newTabChrome.rivalText} (${newTabChrome.deltaText}).` : null,
    powerIdleDia && scrollHelium
      ? `  - Idle visible power (11 tabs): ${powerIdleDia.arkoText} vs Dia ${powerIdleDia.rivalText} (${powerIdleDia.deltaText}); scrolling power ${scrollHelium.arkoText} vs Helium ${scrollHelium.rivalText} (${scrollHelium.deltaText}).`
      : null,
    ...agent.map(
      (a) => `  - Browser agent benchmark (${a.agent}, 8 real web apps): Arko ${a.arko} tokens (100% pass rate) vs Aside ${a.aside} and OpenCode Browse ${a.opencode}.`,
    ),
  ].filter((line): line is string => Boolean(line));

  const intelPart = INTEL_DMG && INTEL_VERSION ? ` · Intel v${INTEL_VERSION} — ${INTEL_DMG}` : "";

  const lines = [
    "# Arko",
    "",
    `> ${SHORT}`,
    "",
    "## Browser features",
    "- Organize tabs in a collapsible sidebar (or horizontal tabs) with pinned pages, nested folders and separate profiles. Split View fits three pages. Peek previews a link without leaving the current page.",
    "- Import Arc spaces as profiles with their icons, themes, tabs, nested folders, favorites, split views and Air Traffic Control link rules. On Mac, you can also import saved passwords and cookies.",
    "- Runs on Chromium with Chrome Web Store extensions, built-in uBlock Origin and Helium’s privacy patches (Google background services removed). Sync files are encrypted end to end and stored in iCloud Drive or a folder you choose—no Arko account required.",
    "- Zero built-in desktop AI. Install the optional Command Line plugin to automate live logged-in tabs with `arko browse` or native Mac apps with `arko computer` from Claude Code, Codex or scripts.",
    `- **Measured speed and battery efficiency (${vsDia.date}, ${vsDia.machine}):**`,
    ...speedBullets,
    "",
    "## Platforms & Direct Downloads",
    `- **macOS (${MIN_MACOS}+, ${MAC_ARCH_LABEL}, notarized by Apple):** \`brew install --cask MistBreak/tap/arko\` · Apple Silicon v${VERSION} (${DMG_SIZE}) — ${DMG}${intelPart}`,
    `- **Windows (${WINDOWS_ARCH_LABEL}, self-updating installer):** x64 ${WINDOWS_SETUP.x64} · Arm64 ${WINDOWS_SETUP.arm64}`,
    `- **Linux (${LINUX_ARCH_LABEL}; AppImage, tarball, deb, signed RPM & pacman repos, Flatpak, Nix flake \`${NIX_FLAKE}\`):** v${LINUX_VERSION} — ${LINUX_TARBALL}`,
    `- **iPhone & iPad (TestFlight, syncs with desktop, on-device Browse for Me & Talk to Me):** ${TESTFLIGHT}`,
    `- **Android (signed APK, direct download):** v${ANDROID_VERSION} — ${ANDROID_APK}`,
    "",
    "## Core Pages",
    `- [Home](${url("")}) ([Markdown](${url("index.md")})): Overview, live interactive sidebar demo, CLI benchmarks, browser benchmarks, FAQ and downloads.`,
    `- [Moving from Arc](${url("arc/")}) ([Markdown](${url("arc.md")})): What transfers from Arc, how browsers compare and when Arc stops opening.`,
    `- [Import from Arc Guide](${url("guides/import-from-arc/")}) ([Markdown](${url("guides/import-from-arc.md")})): Step-by-step migration checklist for spaces, pinned tabs, passwords, cookies, themes and Air Traffic Control rules.`,
    `- [Arko CLI for Agents](${url("cli/")}) ([Markdown](${url("cli.md")})): Drive Arko with \`arko browse\` and macOS with \`arko computer\` from Claude Code or Codex, with install steps, security model, and 144-run token benchmarks.`,
    `- [Claude Code & Codex Browser Guide](${url("guides/claude-code-browser/")}) ([Markdown](${url("guides/claude-code-browser.md")})): Automate logged-in Chromium profiles locally without Playwright MCP token bloat.`,
    `- [Browser Without Built-in AI](${url("guides/browser-without-ai/")}) ([Markdown](${url("guides/browser-without-ai.md")})): Why Arko ships zero AI code in the desktop browser and keeps automation opt-in.`,
    `- [Arko on Linux & NixOS](${url("linux/")}) ([Markdown](${url("linux.md")})): Native Wayland/X11 Vulkan GPUI browser with Nix flake, pacman, RPM, deb, AppImage and Flatpak packages.`,
    `- [Benchmarks](${url("benchmarks/")}) ([Markdown](${url("benchmarks.md")})): Full side-by-side speed, CPU, Speedometer 3, power, and agent token benchmarks with reproducible harness and raw JSON.`,
    `- [Arko vs Google Chrome](${url("vs/chrome/")}) ([Markdown](${url("vs/chrome.md")})): Measured Mac benchmarks, privacy, uBlock Origin and vertical sidebar vs Chrome.`,
    `- [Arko vs Zen Browser](${url("vs/zen/")}) ([Markdown](${url("vs/zen.md")})): Chromium + Chrome extensions + Arc import + phone sync vs Zen on Gecko/Firefox.`,
    `- [Arko vs Brave](${url("vs/brave/")}) ([Markdown](${url("vs/brave.md")})): Full uBlock Origin and zero crypto/AI bloat vs Brave.`,
    `- [Arko vs Dia](${url("vs/dia/")}) ([Markdown](${url("vs/dia.md")})): Compare tabs, AI approach, privacy and Mac performance.`,
    `- [Arko vs Helium](${url("vs/helium/")}) ([Markdown](${url("vs/helium.md")})): Compare performance, power, sidebar tabs, Arc import, sync and automation.`,
    `- [Downloads](${url("downloads/")}) ([Markdown](${url("downloads.md")})): Latest builds and install commands for macOS, Windows, Linux, iPhone and Android.`,
    `- [中文介绍 (Chinese Overview)](${url("zh/")}) ([Markdown](${url("zh.md")})): 开源 Chromium 侧边栏浏览器、Arc 一键迁移、分屏与 Claude Code / Codex 自动化指南。`,
    `- [中文下载页 (Chinese Downloads)](${url("zh/downloads/")}) ([Markdown](${url("zh/downloads.md")})): macOS、Windows、Linux、iPhone 与 Android 中文安装包与首次启动指引。`,
    `- [Live Interactive Demo](${url("try/")}): Click through Arko's real sidebar, split view, command bar and profiles in your browser.`,
    `- [Documentation](${url("docs")}): Full user manual and CLI reference.`,
    `- [Release Notes](${url("release-notes/")}): Stable releases and nightly changes.`,
    `- [Press Kit & Facts](${url("press/")}): Official descriptions, facts table, logos, colors and 2x screenshots.`,
    "",
    "## Full Reference & Source",
    `- [Full LLM Reference](${url("llms-full.txt")}): Complete single-file specification with full benchmark tables, Arc import mapping, CLI documentation, competitor matrix, and FAQ.`,
    `- [Source Code (GitHub, GPL-3.0)](${REPO})`,
  ];

  return new Response(`${lines.join("\n")}\n`, {
    headers: { "Content-Type": "text/plain; charset=utf-8" },
  });
};
