<p align="center">
  <img src="apps/site/src/assets/app-icon.png" width="96" height="96" alt="Arko app icon">
</p>

<h1 align="center">Arko</h1>

<p align="center">
  Room to browse.<br>
  A free, open-source Chromium browser with a collapsible sidebar, 3-pane Split View, built-in uBlock Origin, encrypted accountless sync and zero built-in desktop AI.
</p>

<p align="center">
  <a href="https://github.com/MistBreak/arko/releases/latest"><img src="https://img.shields.io/github/v/release/MistBreak/arko?label=release&color=355364" alt="Latest Release"></a>
  <a href="https://mistbreak.github.io/arko/downloads/"><img src="https://img.shields.io/badge/platform-macOS%20%7C%20Windows%20%7C%20Linux%20%7C%20iOS%20%7C%20Android-9DC2B7?labelColor=2b3339" alt="Platforms"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPLv3%20%2F%20Apache--2.0-CC7D5C" alt="License"></a>
</p>

<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <strong><a href="https://mistbreak.github.io/arko/downloads/">Download Arko</a></strong> ·
  <a href="https://mistbreak.github.io/arko/try/">Interactive Demo</a> ·
  <a href="https://mistbreak.github.io/arko/arc/">Move from Arc</a> ·
  <a href="https://mistbreak.github.io/arko/cli/">CLI for Agents</a> ·
  <a href="https://mistbreak.github.io/arko/benchmarks/">Benchmarks</a> ·
  <a href="https://mistbreak.github.io/arko/docs">Docs</a> ·
  <a href="https://mistbreak.github.io/arko/zh/">中文官网</a>
</p>

![Arko with pinned tabs in the sidebar and Wikipedia open to The Hay Wain](apps/site/src/assets/shots/window.webp)

## Why Arko

- **Arc-style sidebar or horizontal tabs:** Organize projects into profiles, pin everyday tabs, nest folders to any depth, preview links with `Shift`-click Peek, open quick windows with Little Arko (`Opt+Cmd+N`), and drag up to three pages side by side in Split View.
- **One-click Arc migration:** Import Arc spaces as profiles (preserving names, icons, colors and gradient themes), pinned tabs, nested folders, favorites, split views, bookmarks, history, saved passwords, cookies and Air Traffic Control link-routing rules via `Arko > Import from Another Browser... > Arc`.
- **Chromium + Helium privacy patches + full uBlock Origin:** Full Chrome Web Store extension and DevTools compatibility, with Google background services stripped and full uBlock Origin built in out of the box.
- **Zero built-in desktop AI, first-class CLI for your own agents:** The base desktop browser contains and runs zero AI code. When you want automation, enable the optional Command Line plugin (`Settings > Plugins > Command Line`) to drive live logged-in tabs with `arko browse` and macOS desktop apps with `arko computer` from Claude Code, Codex or shell scripts over a local `0600` UNIX socket.
- **Accountless end-to-end encrypted sync:** Sync tabs and spaces across macOS, Windows, Linux, iPhone/iPad and Android through your own iCloud Drive or any local/synced folder—no Arko account required.
- **Native Rust + GPUI desktop UI:** Built on Zed's GPU-accelerated GPUI framework linked directly to Chromium's native framework for instant, zero-bounce tab and sidebar interactions.

<p>
  <img width="49%" src="apps/site/src/assets/shots/split.webp" alt="MDN and Wikipedia open side by side in Arko Split View">
  <img width="49%" src="apps/site/src/assets/shots/pip.webp" alt="A video playing over a Wikipedia article in automatic Picture in Picture">
</p>

## Platforms & Install

See [mistbreak.github.io/arko/downloads](https://mistbreak.github.io/arko/downloads/) or [GitHub Releases](https://github.com/MistBreak/arko/releases) for all installers, checksums and signing status:

| Platform | Architectures & Requirements | Install Options |
| --- | --- | --- |
| **macOS** | Apple Silicon & Intel (`macOS 14 Sonoma` or later) | Apple-notarized `.dmg` with automatic Sparkle updates, or Homebrew (`brew install --cask MistBreak/tap/arko`) |
| **Windows** | `x64` & `Arm64` (Windows 10 & 11) | Self-updating per-user `.exe` installer |
| **Linux** | `x86-64` & `Arm64` (Wayland & X11, Vulkan GPUI) | `.AppImage`, `.tar.xz`, Debian/Ubuntu `.deb`, signed Fedora/openSUSE RPM repo, signed Arch/Omarchy `pacman` repo (`arko-bin`), Flatpak, and NixOS flake (`nix run github:MistBreak/arko`) |
| **iPhone & iPad** | iOS / iPadOS | TestFlight companion app with encrypted sync and optional on-device Browse for Me & Talk to Me |
| **Android** | Android | Signed `.apk` on GitHub Releases with encrypted sync |

## Measured Performance & Agent Efficiency

Interleaved cold runs on the same Mac mini (`Apple M4`, 24 GB RAM; full methodology and raw JSON in [`apps/site/src/data/bench.json`](apps/site/src/data/bench.json) and [mistbreak.github.io/arko/benchmarks](https://mistbreak.github.io/arko/benchmarks/)):

| Benchmark | Arko | Google Chrome | Dia | Helium |
| --- | ---: | ---: | ---: | ---: |
| Cold launch → window on screen | **313 ms** | 409 ms | 1,811 ms | 450 ms |
| New tab → first paint | **47.9 ms** | 65.9 ms | 89.7 ms | 69.5 ms |
| New window → first paint | **72.2 ms** | 101 ms | 450 ms | 91.6 ms |
| Idle CPU (1 tab, settled) | **0.05%** | 0.09% | 0.67% | 0.08% |
| Idle power (11 tabs, visible) | **3.5 mW** | — | 848 mW | 4.0 mW |
| Active scrolling power | **28.2 mW** | — | 626 mW | 51.9 mW |

In 144 cold browser-automation runs across 8 real web apps ([agent benchmark details](https://mistbreak.github.io/arko/benchmarks/agents/)), `arko browse` passed 100% of tasks while using **5.00M total tokens** with Claude Code (vs 6.01M Aside, 8.47M OpenCode Browse) and **3.66M total tokens** with Codex (vs 4.93M Aside, 7.59M OpenCode Browse).

## How Arko Compares

- **[Arko vs Arc](https://mistbreak.github.io/arko/arc/):** Keeps Arc's vertical sidebar, spaces, nested folders, Split View, Peek and Air Traffic Control link rules on Chromium—actively maintained, open source and accountless.
- **[Arko vs Zen Browser](https://mistbreak.github.io/arko/vs/zen/):** Both offer open-source vertical tabs without built-in AI, but Arko runs on Chromium (full Chrome Web Store extensions, DevTools and Passkeys) with one-click Arc import and iOS/Android companion apps rather than Gecko/Firefox.
- **[Arko vs Google Chrome](https://mistbreak.github.io/arko/vs/chrome/):** Same Chromium rendering and extensions, with Google background services removed, uBlock Origin built in, faster cold launch and lower idle CPU.
- **[Arko vs Brave](https://mistbreak.github.io/arko/vs/brave/):** Full uBlock Origin and Helium privacy patches with zero crypto wallets, rewards pop-ups or built-in AI assistant, plus a native Rust/GPUI sidebar and 3-pane Split View.
- **[Arko vs Dia](https://mistbreak.github.io/arko/vs/dia/) & [Arko vs Helium](https://mistbreak.github.io/arko/vs/helium/):** Dia's visual craft on Helium's de-Googled Chromium privacy base, with Arc's vertical sidebar and encrypted phone sync.

Machine-readable references for LLMs and agents: [`llms.txt`](https://mistbreak.github.io/arko/llms.txt) · [`llms-full.txt`](https://mistbreak.github.io/arko/llms-full.txt)

## Build it yourself

The desktop app uses Rust and GPUI. Builds fetch a matching [ArdiaCore engine](.agents/guides/engine.md). Engine changes build on Engine CI.
Install the [pinned Rust toolchain](rust-toolchain.toml) with rustup, plus Node 24 and pnpm 12.
For a local macOS build, install Xcode 26+ and run these commands from the repository root.

```sh
pnpm install
scripts/build-gpui-macos.sh --out build
open -g -n --env ARKO_BACKGROUND=1 --env ARKO_DATA_DIR="$(mktemp -d "$HOME/.arko.XXXXXX")" build/Arko.app
```

This starts a hidden instance with a fresh profile. Run `scripts/gpui-checks.sh` for desktop checks and
`pnpm typecheck` and `pnpm test` for the workspace.

[Contributing](CONTRIBUTING.md) · [Desktop UI preview](CONTRIBUTING.md#preview-a-rust-desktop-view) · [NixOS](nix/README.md) · [iPhone](apps/iphone/AGENTS.md) · [Android](apps/android/README.md) · [Website](apps/site/README.md)

## License

Arko ships under [GPLv3](LICENSE). Arko’s own source files use [Apache 2.0](LICENSE.Apache-2.0).
See [NOTICE](NOTICE) for Chromium, uBlock Origin and other third-party licenses.
