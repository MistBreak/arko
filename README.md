# Arko — Open-Source Arc Browser Alternative with Dia-Style AI

**The open-source, region-free native macOS browser built on Swift 6, AppKit/SwiftUI 120Hz CoreAnimation, and Embedded Chromium (CEF) — uniting Arc's spatial workflow with Dia-style native AI. Import your Arc Spaces in one click before Arc sunsets on December 22, 2026.**

English | [简体中文](./README.zh-CN.md) · [Website](https://mistbreak.github.io/arko/) · [Download](https://github.com/MistBreak/arko/releases/latest)

[![Release](https://img.shields.io/github/v/release/MistBreak/arko?style=flat-square&label=Release)](https://github.com/MistBreak/arko/releases)
[![License](https://img.shields.io/badge/License-Apache--2.0%20%2B%20Commons%20Clause%20(Non--Commercial)-4f46e5?style=flat-square)](./LICENSE)
[![Engine](https://img.shields.io/badge/Engine-Swift%206%20%2B%20WebKit%2FCEF%20(macOS)%20%7C%20Chromium%20(Win)-0ea5e9?style=flat-square)](./CONTEXT_HANDOFF.md)
[![Platform](https://img.shields.io/badge/Platform-macOS%2014%2B%20%7C%20Windows-64748b?style=flat-square)](https://github.com/MistBreak/arko/releases)

<p align="center">
  <img src="./docs/screenshot.png" width="920" alt="Arko: a Work space with Favorites, pinned folders, Today tabs, and a Chat sidebar citing those tabs">
</p>

A Work space on the left, the page in the middle, and Chat on the right — citing the tabs that are already open.

---

## Why Arko?

**Arc** changed how we live on the web — introducing Spaces, a 3-tier vertical sidebar (`Favorites`, `Pinned`, `Today`), effortless Split View, and a calm, distraction-free frame.

Now, **Arc is sunsetting — the desktop app stops working on December 22, 2026** — as official focus shifts to **Dia**. Yet **Dia is unavailable in many regions** due to regional and account restrictions — leaving countless users stranded between a disappearing browser they love, an AI successor they cannot access, and open-source alternatives mostly built on Firefox rather than Chromium.

**That is why Arko exists.** **Arko** (*"Arc"* in Esperanto) brings **Arc's spatial Chromium experience** and **Dia-inspired native AI** together into an **open-source, local-first browser that works everywhere**:

- **Local Subscription Apps First · Zero Region Locks**: Directly reuse your signed-in local **Claude (`claude`)**, **Codex · ChatGPT (`codex`)**, **Grok (`grok`)**, **Gemini (`gemini`)**, and **Cursor (`cursor-agent`)** subscriptions in-browser with zero API keys — plus optional **Local Ollama** and BYOK API fallbacks (**OpenAI**, **Anthropic**, **Gemini**).
- **1-Click Migration Before Arc Sunsets**: Losslessly import your **Arc Spaces (`StorableSidebar.json`)**, Favorites grid, Pinned tabs & folders, plus **Chrome**, **Brave**, and **Edge** profiles, Bookmarks, History, and Safe Storage cookies on first launch.
- **True Native Swift 6 + Embedded Chromium Engine**: Built on native AppKit/SwiftUI 120Hz `CATransaction` compositing + multi-process Embedded Chromium (`CEF`) with kernel-level C++ CDP `Accessibility.getFullAXTree` and Chrome MV3 extensions.
- **Arc Spatial Workflow × Dia-Style AI**: M:N **Profiles & Spaces**, adaptive `Favorites` grid, `Pinned` tabs with origin restore, **Today Auto-Archive & Archive Drawer**, **Air Traffic Control** URL routing, **Site Boosts**, **Little Arc** & **Peek**, **`⌃Tab` MRU Switcher**, and **Split View** — paired with `@` multi-tab/space context, `arko://chat/` tabs, `⌘J` personal-voice inline writing, and a closed-loop ReAct browser agent.
- **One-Click In-App Updates**: Background release checks against `MistBreak/arko` with single-click download, install, and restart across macOS, Windows, and Linux.
- **Bilingual Out of the Box**: Clean **English** UI by default with instant real-time switching to **Simplified Chinese (`简体中文`)**.

---

## Core Features

### 1. Arc-Inspired Spatial Sidebar, Spaces & Calm UI
- **3-Tier Vertical Sidebar**:
  - **Favorites Grid**: Top 1–4 column adaptive icon tiles that stay accessible across workflows.
  - **Pinned Tabs**: Space-specific permanent tabs above the divider — click the pin badge anytime to snap back to the original pinned URL.
  - **Today Tabs**: Ephemeral daily tabs below the divider with one-click **Clear** and color-coded collapsible tab groups (plus `/organize` AI auto-grouping).
- **Fluid Spaces (`Profiles`)**: Isolate Work, Personal, and Research contexts with custom ambient tint themes and smooth trackpad two-finger horizontal swiping (`⌃⌥←` / `⌃⌥→`).
- **Split View (`⇧⌘\`) & Focus Mode (`⇧⌘S`)**: Drag any tab onto the right-side viewport dropzone for side-by-side browsing, collapse the sidebar into a 100% borderless canvas, or switch to Classic Horizontal Tabs (`⌘\`).
- **Title-First Smart Bar**: Calmly displays `Domain · Page Title` during reading and expands to the full URL + quick actions (Reader View, Zoom, Inline Write, Bookmark) on hover.

### 2. Chat as a First-Class Tab (`arko://chat/`) & AI Sidebar (`⌘E`)
- **Reads Between the Tabs**: Type `@` in `arko://newtab`, the `⌘K` Command Bar, or the `⌘E` AI Sidebar to cite multiple open tabs, semantic `@History`, or `@Memory`.
- **Dock & Undock Freely**: Pop any `⌘E` sidebar conversation out into a full-width `arko://chat/` tab, collapse it back to the sidebar, or pair a Chat Tab alongside a PR or paper in Split View.
- **Autonomous Browser & Coding Agent (`⚡ Agent`)**: Optional multi-step agent loop capable of deterministic `[e1]..[e95]` DOM inspection, multimodal page screenshots, form interaction, multi-tab orchestration, and local workspace code navigation.

### 3. 60fps In-Page Magic (Isolated World + Closed Shadow DOM)
- **Selection Floating Bar**: Highlight text on any non-sensitive webpage to summon a frosted-glass pill (`✨ Ask Arko` · `🌐 Translate` · `📝 Summarize` · `💬 Quote` · `Copy`) with zero webpage CSS/JS pollution.
- **`⌘J` Write in Your Voice**: Focus any `<textarea>` or rich editor to draft, polish, translate, or smart-fill forms informed by your local `@Memory` vault (physically blocked on banking and password pages).
- **Distraction-Free Reader View (`⇧⌘R`)**: Strip page clutter in one shortcut with sans/serif typography toggles, reading time estimates, AI summaries, and clean Markdown export.

### 4. One-Click Auto-Update
- Arko automatically checks [GitHub Releases](https://github.com/MistBreak/arko/releases) in the background (configurable in `Settings → Updates & License`).
- When a new version drops, an Arc-style update pill appears right inside the sidebar — click **Download** and **Restart to Update** to upgrade seamlessly (supports both Apple-signed and ad-hoc/unsigned macOS bundles via automatic quarantine cleanup, plus Windows NSIS and Linux AppImage).

---

## Installation

Download the latest installer for your platform from [**GitHub Releases**](https://github.com/MistBreak/arko/releases):

- **macOS (Apple Silicon & Intel)**: `Arko-<version>-arm64.dmg` / `Arko-<version>-x64.dmg`
- **Windows**: `Arko-Setup-<version>.exe`
- **Linux**: `Arko-<version>.AppImage`

> **macOS First-Run Note (Unsigned Community Builds)**: If macOS Gatekeeper prompts that the app is unverified, run `xattr -cr /Applications/Arko.app` once in Terminal. Subsequent **One-Click Updates** inside Arko handle this automatically.

---

## Migrate from Arc Before It Shuts Down (Dec 22, 2026)

Arc's desktop app stops working on **December 22, 2026**. Move to Arko while Arc can still open:

1. **Download Arko** for your platform from [Releases](https://github.com/MistBreak/arko/releases/latest) and launch it.
2. In the first-run **Import** dialog, pick **Arc Browser**. Arko reads Arc's `StorableSidebar.json` and keeps your sidebar order: Spaces, Favorites, Pinned tabs and folders.
3. Profiles, signed-in sessions, extensions, bookmarks, and history come along. Arc can stay open while you import.
4. Coming from **Dia**, **Chrome**, **Edge**, or **Brave** instead? Pick it in the same dialog.
5. Select your signed-in local **Claude / Codex / Grok / Gemini / Cursor** subscription in `Settings → AI Engine` (or add an optional BYOK key / local Ollama) to turn on Chat, `@` tab context, and `⌘J` writing.

---

## Quick Start (Build from Source)

### Prerequisites
- **Node.js** `>= 20`
- **pnpm** `>= 9`

```bash
# Clone the repository
git clone https://github.com/MistBreak/arko.git
cd arko

# Install dependencies & fetch Embedded Chromium CEF SDK
pnpm install
pnpm run cef:fetch

# Build & launch native Arko.app
pnpm run dev

# Run full verification gate suite (Manifests + C++20 + Swift 6 XCTest + Self-Check)
pnpm run verify:chromium-fork
```

### Packaging Desktop Installers

```bash
pnpm run dist:mac     # Build macOS Release Arko.app + .dmg + .zip + SHA-512 latest-mac.yml
```

---

## Keyboard Shortcuts

*(All shortcuts work even when focus is inside a webpage.)*

| Shortcut | Action |
| :--- | :--- |
| `⌘T` / `⌘L` | Open unified Command Bar (`⌘T` New Tab / `⌘L` Focus Address Bar) |
| `⇧⌘C` | **Copy Current Page URL** (Arc signature shortcut) |
| `⌘E` | Toggle right-hand **Dia AI Copilot Sidebar** |
| `⌘J` | **Inline Write (`Write in Your Voice`)** anchored at webpage cursor |
| `⇧⌘R` | Toggle **Arko Reader View** on the active webpage |
| `⌃⇧\` | Toggle side-by-side **Split View** |
| `⇧⌘L` / `⌘S` | Switch **Vertical Sidebar / Horizontal Tabs** · Toggle Sidebar |
| `⌥⌘[` / `⌥⌘]` / `⌃1`–`⌃9` | Switch **Space** (or two-finger swipe on sidebar) |
| `⇧⌘B` / `⌥⌘B` | Toggle **Compact Top Bar** · Open **Site Boosts** |
| `⌘W` / `⇧⌘T` / `⇧⌘D` | Close Tab / **Reopen Closed Tab** / **Pin or Unpin Tab** |
| `⌃Tab` / `⇧⌘[` / `⇧⌘]` | **Visual MRU Tab Switcher** · Previous / Next Tab |
| `⌘1` – `⌘9` | Jump to tab `1`–`8` (`⌘9` jumps to last tab) |
| `⌘=` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Actual Size (`100%`) |
| `⌘[` / `⌘]` / `⌘R` / `⌘.` | Back / Forward / Reload / Stop Loading |
| `⌘F` / `⌘G` / `⌘Y` / `⌘,` | Floating Find in Page / Find Next / Library & Archive / Settings |

---

## Automated Releases & One-Click Update Pipeline

Pushing a semantic version tag automatically triggers [`.github/workflows/release.yml`](./.github/workflows/release.yml) to typecheck, compile, and publish multi-platform installers to `MistBreak/arko` GitHub Releases:

```bash
git tag v0.1.0
git push origin v0.1.0
```

Once published, all installed Arko clients detect the new release and offer **One-Click Download & Restart**.

---

## FAQ

### What happens when Arc browser sunsets?
The Browser Company is sunsetting Arc in favor of Dia. The Arc desktop app for macOS and Windows stops working on **December 22, 2026**. Export or import your data before then; Arko can import your Arc Spaces, pinned tabs, bookmarks, and history directly from your local Arc profile.

### What is the best open-source Arc alternative on Chromium?
Arko is a free, open-source Arc alternative built on Chromium (Electron). It keeps Arc's vertical sidebar, Spaces, Favorites / Pinned / Today tabs, Split View, and command bar, and runs on macOS, Windows, and Linux.

### Is Arko a Dia browser alternative?
Yes. Arko brings Dia-style AI to a browser you can use in any region: chat with your open tabs via `@`, open Chat as a tab (`arko://chat/`), write inline with `⌘J`, and run an optional browser agent. You bring your own API key (OpenAI, Anthropic Claude, Google Gemini, or local Ollama); no waitlist or region-locked account.

### How is Arko different from Zen Browser?
Zen is built on Firefox (Gecko). Arko is built on Chromium, so Chrome-only sites, Chrome DevTools, and Chrome extensions behave the way Arc users expect.

### Can I keep my Arc Spaces and pinned tabs?
Yes. On first launch, Arko reads Arc's `StorableSidebar.json` and restores Spaces, the Favorites grid, and Pinned tabs and folders in Arc's sidebar order.

### Is Arko free?
Yes, for personal, academic, and everyday workplace use. See [License](#license-non-commercial).

---

## License (Non-Commercial)

Copyright © 2026 **MistBreak** ([github.com/MistBreak](https://github.com/MistBreak)).

Arko is licensed under the **Apache License 2.0 with Commons Clause v1.0** — see [LICENSE](./LICENSE) for the full text.

- **Permitted**: Free personal, academic, research, and everyday workplace browsing; viewing, forking, modifying, and contributing to the source code.
- **Prohibited (Without Written Permission)**: Selling Arko or derivative works, offering paid hosted/managed services built substantially on Arko, or bundling Arko into commercial OEM/enterprise distributions without commercial authorization from **MistBreak**.
