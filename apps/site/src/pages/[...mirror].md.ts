import type { APIRoute, GetStaticPaths } from "astro";
import { agentBenchSummary, compareAgainst } from "../data/benchCompare";
import { FAQ } from "../data/faq";
import { FACTS, LONG, SHORT } from "../data/press";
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

const MIRRORS = [
  "index",
  "arc",
  "cli",
  "linux",
  "zh",
  "zh/downloads",
  "benchmarks",
  "downloads",
  "vs/chrome",
  "vs/zen",
  "vs/brave",
  "vs/dia",
  "vs/helium",
  "guides/import-from-arc",
  "guides/browser-without-ai",
  "guides/claude-code-browser",
] as const;

type MirrorSlug = (typeof MIRRORS)[number];

export const getStaticPaths: GetStaticPaths = () => MIRRORS.map((mirror) => ({ params: { mirror } }));

function renderMirror(mirror: MirrorSlug, home: string): string {
  const url = (path: string) => new URL(path, home).href;
  const vsChrome = compareAgainst("chrome");
  const vsDia = compareAgainst("dia");
  const vsHelium = compareAgainst("helium");
  const agent = agentBenchSummary();
  const tableRows = (cmp: typeof vsDia) => [
    `| Benchmark (${cmp.date}, ${cmp.machine}) | Arko | ${cmp.rivalName} | Result |`,
    "| --- | ---: | ---: | --- |",
    ...cmp.rows.map((r) => `| ${r.label} | ${r.arkoText} | ${r.rivalText} | ${r.deltaText} |`),
  ];

  switch (mirror) {
    case "index":
      return [
        "# Arko — Room to browse.",
        "",
        `Canonical URL: ${home}`,
        "",
        SHORT,
        "",
        LONG,
        "",
        "## Facts",
        ...FACTS.map((f) => `- **${f.term}:** ${f.value}`),
        "",
        "## FAQ",
        ...FAQ.flatMap((q) => [`### ${q.question}`, q.answer, ""]),
      ].join("\n");
    case "arc":
    case "guides/import-from-arc":
      return [
        "# Move from Arc to Arko",
        "",
        `Canonical URL: ${url(mirror === "arc" ? "arc/" : "guides/import-from-arc/")}`,
        "",
        "Arko is a free, open-source Chromium alternative to Arc with a collapsible vertical sidebar, spaces as profiles, nested pinned folders, 3-pane Split View, Shift-click Peek, Little Arko quick windows, built-in uBlock Origin, and accountless encrypted sync.",
        "",
        "## One-Click Arc Import (`Arko > Import from Another Browser... > Arc`)",
        "- Spaces -> Profiles with matching names, icons, colors and gradient themes",
        "- Pinned tabs & nested folders -> Pinned sidebar rows and full folder hierarchy",
        "- Favorites -> Top sidebar tiles",
        "- Split views -> Multi-pane splits (up to 3 panes)",
        "- Saved passwords, cookies, bookmarks & history -> Chromium profile (unlocked once via macOS Keychain)",
        "- Air Traffic Control -> Link routing rules in Arc's exact order",
        "- Extensions -> Chrome Web Store reinstall checklist (uBlock Origin already built in)",
      ].join("\n");
    case "cli":
    case "guides/claude-code-browser":
      return [
        "# Arko CLI — Browser Automation for Claude Code, Codex & Scripts",
        "",
        `Canonical URL: ${url(mirror === "cli" ? "cli/" : "guides/claude-code-browser/")}`,
        "",
        "Enable `Settings > Plugins > Command Line` inside Arko to put `arko` on your PATH and run `arko skills install --auto`.",
        "",
        "- `arko browse`: Full Chrome DevTools Protocol automation over your real logged-in Chromium profiles in off-screen background tabs (`arko browse script --close`).",
        "- `arko computer`: Native macOS desktop automation alongside browser tabs.",
        "- Security: Mode `0600` local UNIX socket (`ArkoControl.sock`), code-signature check, interactive approval prompt, and live Stop button. Zero cloud proxy.",
        "",
        "## 144-Run Browser Agent Token Benchmarks (8 Web Apps, 100% Pass Rate)",
        ...agent.map((a) => `- **${a.agent}:** Arko ${a.arko} tokens vs Aside ${a.aside} vs OpenCode Browse ${a.opencode}`),
      ].join("\n");
    case "linux":
      return [
        "# Arko for Linux & NixOS",
        "",
        `Canonical URL: ${url("linux/")}`,
        "",
        `Native Rust + Vulkan GPUI sidebar browser on de-Googled Chromium for Linux (${LINUX_ARCH_LABEL}).`,
        "",
        `- NixOS / Nix Flakes: \`nix run ${NIX_FLAKE}\` (or \`${NIX_FLAKE}#nightly\`)`,
        `- Arch Linux / Omarchy signed pacman repo: \`https://mistbreak.github.io/arko/arch/stable/$arch\` (\`sudo pacman -Syu --needed arko-bin\`)`,
        "- Fedora / RHEL / openSUSE signed RPM repo: `https://mistbreak.github.io/arko/rpm/arko.repo`",
        `- Debian 13+ / Ubuntu 24.04+ .deb, Flatpak, and portable download (v${LINUX_VERSION}): ${LINUX_TARBALL}`,
        `- Full Linux documentation: ${url("docs/linux")}`,
      ].join("\n");
    case "zh":
      return [
        "# Arko 浏览器 — 免费开源的 Chromium 侧边栏浏览器",
        "",
        `Canonical URL: ${url("zh/")}`,
        "",
        "Arko 采用 Rust + GPUI 原生渲染界面与去 Google 后台服务的 Chromium 内核（Helium 隐私补丁），开箱内置完整版 uBlock Origin，桌面核心底座零强制 AI 代码、零加密货币与广告推广。",
        "",
        "- **一键导入 Arc：** 迁移 Spaces（保留图标与渐变主题）、固定标签、多层嵌套文件夹、三栏分屏、密码 Cookie 与 Air Traffic Control 链接分流规则。",
        "- **免账号端到端加密同步：** 通过你自己的 iCloud Drive 或任意本地同步目录（如 Syncthing / Nextcloud）在 macOS、Windows、Linux (含 NixOS)、iPhone/iPad 与 Android 间加密同步。",
        "- **Claude Code / Codex 浏览器自动化：** 开启可选 Command Line 插件后，使用 `arko browse` 直接在后台驱动已登录 Profile，144 次基准测试 100% 通过且 Token 消耗显著低于 Playwright MCP。",
      ].join("\n");
    case "zh/downloads":
      return [
        "# 下载 Arko 浏览器",
        "",
        `Canonical URL: ${url("zh/downloads/")}`,
        "",
        `- macOS (${MIN_MACOS}+, ${MAC_ARCH_LABEL}): \`brew install --cask MistBreak/tap/arko\` · Apple Silicon v${VERSION} (${DMG_SIZE}) ${DMG}${INTEL_DMG && INTEL_VERSION ? ` · Intel v${INTEL_VERSION} ${INTEL_DMG}` : ""}`,
        `- Windows (${WINDOWS_ARCH_LABEL}): x64 ${WINDOWS_SETUP.x64} · Arm64 ${WINDOWS_SETUP.arm64}`,
        `- Linux (${LINUX_ARCH_LABEL}): v${LINUX_VERSION} ${LINUX_TARBALL} · Nix flake \`nix run ${NIX_FLAKE}\``,
        `- iPhone & iPad (TestFlight): ${TESTFLIGHT}`,
        `- Android (签名 APK v${ANDROID_VERSION}): ${ANDROID_APK}`,
        `- 源码仓库 (GPL-3.0): ${REPO}`,
      ].join("\n");
    case "benchmarks":
      return [
        "# Arko Mac Browser & Agent Benchmarks",
        "",
        `Canonical URL: ${url("benchmarks/")}`,
        "",
        ...tableRows(vsChrome),
        "",
        ...tableRows(vsDia),
        "",
        ...tableRows(vsHelium),
        "",
        "## Agent Token Benchmarks",
        ...agent.map((a) => `- **${a.agent}:** Arko ${a.arko} vs Aside ${a.aside} vs OpenCode Browse ${a.opencode}`),
      ].join("\n");
    case "downloads":
      return [
        "# Download Arko",
        "",
        `Canonical URL: ${url("downloads/")}`,
        "",
        `- macOS (${MIN_MACOS}+, ${MAC_ARCH_LABEL}): \`brew install --cask MistBreak/tap/arko\` · Apple Silicon v${VERSION} (${DMG_SIZE}) ${DMG}${INTEL_DMG && INTEL_VERSION ? ` · Intel v${INTEL_VERSION} ${INTEL_DMG}` : ""}`,
        `- Windows (${WINDOWS_ARCH_LABEL}): x64 ${WINDOWS_SETUP.x64} · Arm64 ${WINDOWS_SETUP.arm64}`,
        `- Linux (${LINUX_ARCH_LABEL}): v${LINUX_VERSION} ${LINUX_TARBALL} · Nix flake \`nix run ${NIX_FLAKE}\``,
        `- iPhone & iPad (TestFlight): ${TESTFLIGHT}`,
        `- Android (signed APK v${ANDROID_VERSION}): ${ANDROID_APK}`,
        `- Source (GPL-3.0): ${REPO}`,
      ].join("\n");
    case "vs/chrome":
      return [
        "# Arko vs Google Chrome",
        "",
        `Canonical URL: ${url("vs/chrome/")}`,
        "",
        `Same Chromium engine and Chrome Web Store extensions, with Google background services removed, full uBlock Origin built in, an Arc-style collapsible sidebar, accountless encrypted sync, and zero built-in AI. Arko led Chrome in ${vsChrome.wins} of ${vsChrome.total} tests.`,
        "",
        ...tableRows(vsChrome),
      ].join("\n");
    case "vs/dia":
      return [
        "# Arko vs Dia",
        "",
        `Canonical URL: ${url("vs/dia/")}`,
        "",
        `Arko gives you a collapsible vertical sidebar (or horizontal tabs), built-in uBlock Origin, accountless encrypted sync, zero built-in desktop AI, and an optional CLI across Mac, Windows, Linux, iOS, and Android. Arko led Dia in ${vsDia.wins} of ${vsDia.total} Mac tests.`,
        "",
        ...tableRows(vsDia),
      ].join("\n");
    case "vs/helium":
      return [
        "# Arko vs Helium",
        "",
        `Canonical URL: ${url("vs/helium/")}`,
        "",
        `Both share Helium's Chromium privacy patches and built-in uBlock Origin. Arko adds a native Rust/GPUI vertical sidebar, nested folders, 3-pane Split View, one-click Arc import, encrypted phone sync, and the arko CLI, leading in ${vsHelium.wins} of ${vsHelium.total} tests.`,
        "",
        ...tableRows(vsHelium),
      ].join("\n");
    case "vs/zen":
      return [
        "# Arko vs Zen Browser",
        "",
        `Canonical URL: ${url("vs/zen/")}`,
        "",
        "Both Arko and Zen are free, open-source vertical-tab browsers with no built-in desktop AI. Zen runs on Firefox/Gecko; Arko runs on de-Googled Chromium with full Chrome Web Store compatibility, built-in uBlock Origin, automatic one-click Arc import (spaces, folders, passwords, cookies, Air Traffic Control rules), native iPhone/Android companion apps with accountless encrypted sync, and the arko CLI for Claude Code & Codex.",
      ].join("\n");
    case "vs/brave":
      return [
        "# Arko vs Brave",
        "",
        `Canonical URL: ${url("vs/brave/")}`,
        "",
        "Arko delivers de-Googled Chromium privacy and full uBlock Origin out of the box with zero crypto wallets, BAT rewards, VPN upsells, sponsored new-tab ads, or built-in Leo AI—plus a native Rust/GPUI Arc-style sidebar, 3-pane Split View, one-click Arc import, and folder-based end-to-end encrypted sync.",
      ].join("\n");
    case "guides/browser-without-ai":
      return [
        "# A Fast Chromium Browser Without Built-in AI — Arko",
        "",
        `Canonical URL: ${url("guides/browser-without-ai/")}`,
        "",
        "Arko's base desktop browser contains and runs zero AI code: no AI chat sidebar, no omnibox prompt hijacking, no selection rewrite popups, and zero page content sent to vendor model servers. Combined with Helium's de-Googled Chromium patches and built-in uBlock Origin, Arko cold-launches in ~313 ms and idles at ~3.5 mW with 11 tabs open. Users who want terminal automation can enable the optional local Command Line plugin.",
      ].join("\n");
  }
}

export const GET: APIRoute = ({ params, site }) => {
  const home = homeUrl(site);
  const mirror = params.mirror as MirrorSlug;
  return new Response(`${renderMirror(mirror, home)}\n`, {
    headers: { "Content-Type": "text/markdown; charset=utf-8" },
  });
};
