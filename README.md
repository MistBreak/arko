<p align="center">
  <img src="apps/site/src/assets/app-icon.png" width="96" height="96" alt="">
</p>

<h1 align="center">Arko</h1>

<p align="center">
  Room to browse.<br>
  An open-source Chromium browser with a collapsible sidebar, split views and built-in uBlock Origin.
</p>

<p align="center">
  <strong><a href="https://github.com/MistBreak/arko/releases">Download Arko</a></strong> ·
  <a href="https://github.com/MistBreak/arko/issues">Report a bug</a>
</p>

![Arko with pinned tabs in the sidebar and Wikipedia open to The Hay Wain](apps/site/src/assets/shots/window.webp)

## Install

The GPUI preview targets Apple Silicon Macs running macOS 14 or later. See [GitHub Releases](https://github.com/MistBreak/arko/releases) for downloads and signing status. The previous stable release remains available [here](https://github.com/MistBreak/arko/releases/tag/v0.7.0).

## On desktop

Pin your everyday tabs, keep work and personal profiles separate, and drag a tab onto the page to open up to three panes.
Switch tabs during a video and it floats into the corner. Install extensions from the Chrome Web Store.

<p>
  <img width="49%" src="apps/site/src/assets/shots/split.webp" alt="MDN and Wikipedia open side by side">
  <img width="49%" src="apps/site/src/assets/shots/pip.webp" alt="A video playing over a Wikipedia article in Picture in Picture">
</p>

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

[Contributing](CONTRIBUTING.md) · [Desktop UI preview](CONTRIBUTING.md#preview-a-rust-desktop-view) · [iPhone](apps/iphone/AGENTS.md) · [Android](apps/android/README.md) · [Website](apps/site/README.md)

## License

Arko ships under [GPLv3](LICENSE). Arko’s own source files use [Apache 2.0](LICENSE.Apache-2.0).
See [NOTICE](NOTICE) for Chromium, uBlock Origin and other third-party licenses.
