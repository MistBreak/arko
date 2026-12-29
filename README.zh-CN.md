<p align="center">
  <img src="apps/site/src/assets/app-icon.png" width="96" height="96" alt="Arko 应用图标">
</p>

<h1 align="center">Arko</h1>

<p align="center">
  留出空间，纯粹浏览。<br>
  免费开源的 Chromium 侧边栏浏览器——支持可折叠垂直侧边栏、三栏分屏、内置完整版 uBlock Origin、免账号端到端加密同步，以及按需启用的本地 AI 与 Agent 自动化插件。
</p>

<p align="center">
  <a href="https://github.com/MistBreak/arko/releases/latest"><img src="https://img.shields.io/github/v/release/MistBreak/arko?label=release&color=355364" alt="最新版本"></a>
  <a href="https://mistbreak.github.io/arko/zh/downloads/"><img src="https://img.shields.io/badge/platform-macOS%20%7C%20Windows%20%7C%20Linux%20%7C%20iOS%20%7C%20Android-9DC2B7?labelColor=2b3339" alt="支持平台"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPLv3%20%2F%20Apache--2.0-CC7D5C" alt="开源协议"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

<p align="center">
  <strong><a href="https://mistbreak.github.io/arko/zh/downloads/">下载 Arko</a></strong> ·
  <a href="https://mistbreak.github.io/arko/zh/">中文官网</a> ·
  <a href="https://mistbreak.github.io/arko/try/">在线交互体验</a> ·
  <a href="https://mistbreak.github.io/arko/arc/">从 Arc 迁移</a> ·
  <a href="https://mistbreak.github.io/arko/cli/">Agent 命令行</a> ·
  <a href="https://mistbreak.github.io/arko/benchmarks/">性能基准</a> ·
  <a href="https://mistbreak.github.io/arko/docs">使用文档</a>
</p>

![Arko 侧边栏固定标签页与网页浏览界面](apps/site/src/assets/shots/window.webp)

## 为什么选择 Arko

- **Arc 风格侧边栏与 Dia 顶部地址栏自由切换：** 按项目划分独立配色 Profile 空间，支持固定常用标签页、无限层级嵌套文件夹、`Shift` 点击悬浮预览（Peek）、`Opt+Cmd+N` 快捷小窗（Little Arko），以及最多三栏并排分屏（Split View）。
- **一键无损迁移 Arc：** 通过 `Arko > Import from Another Browser... > Arc`，将 Arc 的 Spaces 完整导入为 Profile（保留名称、图标、配色与渐变主题），同步迁移固定标签、多层文件夹、收藏磁贴、分屏视图、书签历史、已保存密码、登录态 Cookie 以及 Air Traffic Control 链接自动分流规则。
- **Chromium 内核 + Helium 隐私补丁 + 内置完整版 uBlock Origin：** 100% 兼容 Chrome Web Store 扩展生态与开发者工具，剥离 Google 后台遥测与追踪服务，开箱自带完整版 uBlock Origin，切换标签页看视频自动进入画中画（PiP）。
- **纯净底座 + 按需启用的本地插件与 Agent CLI：** 浏览器核心底座不含强制云端 AI 绑定与推广弹窗。需要自动化或对话辅助时，可按需开启官方插件（如 `Arko Chat` 右侧面板直连 API Key / Ollama / LM Studio / 本机 CLI，或开启 `Settings > Plugins > Command Line` 通过本地 `0600` UNIX Socket 用 `arko browse` 驱动已登录标签页）。
- **免注册账号的端到端加密同步：** 通过你自己的 iCloud Drive 或任意本地同步文件夹（如 Syncthing、Nextcloud），在 macOS、Windows、Linux、iPhone/iPad 与 Android 间端到端加密同步标签页与空间，无需注册 Arko 云账号。
- **Rust + GPUI 原生渲染界面：** 基于 GPU 加速的原生 Rust/GPUI 框架直连 Chromium 原生层，启动迅速、交互零卡顿、静置功耗极低。

<p>
  <img width="49%" src="apps/site/src/assets/shots/split.webp" alt="Arko 三栏分屏并排查看文档">
  <img width="49%" src="apps/site/src/assets/shots/pip.webp" alt="切换标签页自动开启视频画中画">
</p>

## 支持平台与下载安装

前往 [中文下载页](https://mistbreak.github.io/arko/zh/downloads/) 或 [GitHub Releases](https://github.com/MistBreak/arko/releases) 获取各平台安装包与 SHA-256 校验值：

| 平台 | 架构与系统要求 | 安装方式 |
| --- | --- | --- |
| **macOS** | Apple Silicon 与 Intel（`macOS 14 Sonoma` 及以上） | `.dmg` 安装包（支持自动更新），或 Homebrew：`brew install --cask MistBreak/tap/arko` |
| **Windows** | `x64` 与 `Arm64`（Windows 10 / 11） | 免管理员权限的单用户自更新 `.exe` 安装程序 |
| **Linux** | `x86-64` 与 `Arm64`（Wayland & X11，Vulkan GPUI） | `.AppImage`、`.tar.xz`、Debian/Ubuntu `.deb`、签名 Fedora/openSUSE RPM 源、签名 Arch `pacman` 源（`arko-bin`）、Flatpak 及 NixOS Flake（`nix run github:MistBreak/arko`） |
| **iPhone & iPad** | iOS / iPadOS | TestFlight 移动端应用（支持加密同步与端侧摘要浏览） |
| **Android** | Android | GitHub Releases 签名 `.apk` 直装包（支持加密同步） |

> **首次启动签名提示：** 若当前下载的社区构建采用本地 ad hoc 签名，macOS 首次启动提示拦截时可在「**系统设置 → 隐私与安全性**」底部点击「**仍要打开**」；Windows 首次运行安装包如遇 SmartScreen 提示，点击「**更多信息 (More info) → 仍要运行 (Run anyway)**」即可。

## 实测性能与 Agent Token 效率

在同一台 Mac mini（`Apple M4`，24 GB 内存）上交替冷启动实测（完整测试方法与原始数据见 [`apps/site/src/data/bench.json`](apps/site/src/data/bench.json) 与 [性能基准页](https://mistbreak.github.io/arko/benchmarks/)）：

| 测试项目 | Arko | Google Chrome | Dia | Helium |
| --- | ---: | ---: | ---: | ---: |
| 冷启动 → 窗口上屏 | **313 ms** | 409 ms | 1,811 ms | 450 ms |
| 新建标签页 → 首帧渲染 | **47.9 ms** | 65.9 ms | 89.7 ms | 69.5 ms |
| 新建窗口 → 首帧渲染 | **72.2 ms** | 101 ms | 450 ms | 91.6 ms |
| 单标签页静置 CPU 占用 | **0.05%** | 0.09% | 0.67% | 0.08% |
| 11 标签页可见静置功耗 | **3.5 mW** | — | 848 mW | 4.0 mW |
| 连续滚动网页功耗 | **28.2 mW** | — | 626 mW | 51.9 mW |

在覆盖 8 款真实 Web 应用的 144 次浏览器自动化基准测试中（[Agent 基准详情](https://mistbreak.github.io/arko/benchmarks/agents/)），`arko browse` 以 **100% 任务通过率** 完成测试，配合 Claude Code 仅消耗 **5.00M 总 Token**（对比 Aside 6.01M、OpenCode Browse 8.47M），配合 Codex 仅消耗 **3.66M 总 Token**（对比 Aside 4.93M、OpenCode Browse 7.59M）。

## 浏览器横向对比

- **[Arko 对比 Arc](https://mistbreak.github.io/arko/arc/)：** 在 Chromium 上完整延续 Arc 的垂直侧边栏、Spaces、多层文件夹、分屏、Peek 与分流规则，开源免费、持续维护且无需账号。
- **[Arko 对比 Zen Browser](https://mistbreak.github.io/arko/vs/zen/)：** 同样开源且无臃肿内置 AI，但 Arko 基于 Chromium（完整支持 Chrome 扩展、DevTools 与 Passkey），并提供一键导入 Arc 与 iOS/Android 移动端同步。
- **[Arko 对比 Google Chrome](https://mistbreak.github.io/arko/vs/chrome/)：** 相同网页渲染与扩展生态，剥离 Google 后台服务、内置完整版 uBlock Origin，冷启动更快、静置更省电。
- **[Arko 对比 Brave](https://mistbreak.github.io/arko/vs/brave/)：** 拥有去 Google 隐私补丁与完整版 uBlock Origin，但零加密货币钱包、零积分弹窗广告，外加原生 Rust/GPUI 侧边栏与三栏分屏。
- **[Arko 对比 Dia](https://mistbreak.github.io/arko/vs/dia/) 与 [Helium](https://mistbreak.github.io/arko/vs/helium/)：** 融合 Dia 的视觉细节、Helium 的隐私底座与 Arc 的空间工作流。

面向大模型与 Agent 的结构化说明：[`llms.txt`](https://mistbreak.github.io/arko/llms.txt) · [`llms-full.txt`](https://mistbreak.github.io/arko/llms-full.txt)

## 从源码本地构建

桌面端采用 Rust 与 GPUI 构建，编译时会自动拉取匹配的预编译 [ArdiaCore 引擎](.agents/guides/engine.md)（引擎层改动在 Engine CI 构建）。
请先通过 `rustup` 安装 [固定的 Rust 工具链](rust-toolchain.toml)，并安装 Node 24 与 pnpm 12。在 macOS 上安装 Xcode 26+ 后，于仓库根目录运行：

```sh
pnpm install
scripts/build-gpui-macos.sh --out build
open -g -n --env ARKO_BACKGROUND=1 --env ARKO_DATA_DIR="$(mktemp -d "$HOME/.arko.XXXXXX")" build/Arko.app
```

以上命令会使用全新临时配置在后台启动测试实例。桌面端代码检查可运行 `scripts/gpui-checks.sh`，工作区类型与单元测试可运行 `pnpm typecheck` 与 `pnpm test`。

[参与贡献](CONTRIBUTING.md) · [桌面 UI 预览](CONTRIBUTING.md#preview-a-rust-desktop-view) · [NixOS](nix/README.md) · [iPhone](apps/iphone/AGENTS.md) · [Android](apps/android/README.md) · [官网源码](apps/site/README.md)

## 开源许可

Arko 发行版遵循 [GPLv3](LICENSE) 协议；Arko 自有源码文件采用 [Apache 2.0](LICENSE.Apache-2.0) 协议。
Chromium、uBlock Origin 及其他第三方组件许可详见 [NOTICE](NOTICE)。
