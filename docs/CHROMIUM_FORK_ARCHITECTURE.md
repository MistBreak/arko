# Arko Chromium Fork Architecture (Arc & Dia Full-Stack Parity)

> 本分支体系（研发分支 `feat/chromium-fork` → 测试门禁分支 `test/chromium-fork`）专用于将 Arko 从 Electron 外壳全面升级为对标 **The Browser Company（Arc & Dia）** 的 **Custom Chromium Fork + Swift 6 / C++20 原生宿主 + Mojo 原生 AI 引擎** 架构。

---

## 1. 技术栈全面对标矩阵（Arc & Dia Parity）

| 架构层级 | 旧版基线 (`main` Electron) | 改造目标 (`feat/chromium-fork` — 对标 Arc & Dia) |
| :--- | :--- | :--- |
| **原生宿主与 UI 壳层** | Electron `BrowserWindow` + HTML/React 模拟侧边栏 | **Swift 6 + SwiftUI / AppKit**（通过 `.interoperabilityMode(.Cxx)` 零拷贝直连 C++20 `ChromiumBridgeCpp`），原生 `NSWindow` / `CAMetalLayer` 120Hz 合成 |
| **浏览器内核层** | 受限的 Electron `WebContentsView` | **自维护 Chromium Fork (`chromium/src` + Quilt 补丁队列)**，定制无边框 `BrowserView` / `RenderWidgetHostViewMac` |
| **浏览器扩展生态** | 部分 `session.loadExtension` 支持，缺失完整 API | **完整 Chromium `extensions::ExtensionSystem`**（MV2/MV3、Chrome Web Store 直装、1Password/Bitwarden Native Messaging） |
| **Arc 核心交互模型** | 单进程状态模拟分屏与空间 | **内核级 `ProfileManager` 空间隔离**（每个 Space 独立 Cookie/StoragePartition）+ 原生三层标签（Favorites / Pinned / Today 自动归档）+ Split View / Peek / Little Arc 视口编排 |
| **Dia 原生 AI 运行时** | JS Preload 注入抓取 DOM，开销高易受 CSP 限制 | **Chromium 内核级 `ui::AXTree` 语义快照 + `arko_ai.mojom` Mojo IPC**，原生驱动 `@tab` 多标签上下文、`⌘J` 光标内联写作与安全受控 Agent 动作 |
| **媒体、安全与同步** | 无官方 DRM / 受限 WebAuthn | **Widevine CDM（Netflix/Spotify 播放）**、原生 Touch ID Passkeys (`WebAuthn`)、Chromium PasswordManager / Autofill |

---

## 2. 分支拓扑与“先测后合、问题打回继续升级”闭环

```
feat/chromium-fork (.worktrees/chromium-fork)
   │
   │ 1. 持续改造 / 升级 Chromium 基线与 Swift+C++ 模块
   │ 2. 执行全量门禁: pnpm run verify:chromium-fork
   │    ├─ Gate 1: Chromium Lockfile / GN Args / Mojo / Patch Series 完整性校验
   │    ├─ Gate 2: TypeScript 全量类型契约检查 (node + web)
   │    ├─ Gate 3: Node 安全与核心回归测试套件
   │    └─ Gate 4: Swift 6 ↔ C++20 (ArkoBrowserCore) 编译与 XCTest + Host 自检
   ▼
[全部通过才允许执行 pnpm run promote:test]
   │
   ▼
test/chromium-fork (.worktrees/chromium-fork-test)  ◄── 人工验收测试分支
   │
   ├── 若人工验证发现问题 ──► 在研发分支执行:
   │                         pnpm run qa:reject -- "具体问题描述" [--chromium <新基线版本>]
   │                         自动递增迭代号 (0.4.0-chromium.N -> N+1)，继续升级修复后重走门禁合并
   │
   └── 若人工验证完全通过 ──► pnpm run qa:approve（标记 QA 签收通过，准予后续合入主干）
```

---

## 3. 目录结构说明

- `chromium/upstream.lock.json`：锁定上游 Chromium 版本号、`depot_tools` 源、GN 构建目标及补丁序列清单。
- `chromium/QA_STATE.json`：记录当前改造迭代号（`forkIteration`）、QA 验收状态及历史打回/升级审计日志。
- `chromium/args/{release,debug}.gn`：生产包与增量组件构建的 Chromium GN 编译参数。
- `chromium/mojo/arko_ai.mojom`：对标 Dia 的 Browser ↔ Renderer ↔ Swift Host Mojo AI 接口定义。
- `chromium/patches/`：按序维护的 Chromium 源码补丁集（`series` 清单驱动，支持跨 Chromium 大版本平滑升级 rebase）。
- `native/`：Swift 6 + C++20 原生引擎桥接与宿主包（`ChromiumBridgeCpp`、`ArkoBrowserCore`、`ArkoMacHost`、`ArkoBrowserCoreTests`）。
- `scripts/chromium/`：源码拉取引导（`bootstrap-chromium.mjs`）、四重自动化门禁（`verify-fork.mjs`）、受控合并测试分支（`promote-to-test.mjs`）与问题打回升级脚本（`qa-feedback.mjs`）。

---

## 4. 常用工作流命令（在 `.worktrees/chromium-fork` 下执行）

```bash
# 0. 一键向 Google 官方 Chromium Dash 同步最新 Stable 版本号、Commit Hash 与补丁头
pnpm run chromium:sync-latest

# 1. 检查本机 Chromium M159 编译环境与补丁队列就绪度（加 --fetch 正式拉取源码）
pnpm run chromium:bootstrap -- --check-only

# 2. 编译并直接打开原生 Swift 6 + C++20 桌面端应用 (dist/native/Arko Native.app)
pnpm run dev:native

# 3. 运行四重自动化测试门禁（Swift/C++20 + TS + 单元测试 + 补丁与 C++ 版本头一致性校验）
pnpm run verify:chromium-fork

# 4. 测试全部通过后，受控合并到 test/chromium-fork 测试分支（未通过测试会自动拦截拒绝合并）
pnpm run promote:test

# 5. 如果在 .worktrees/chromium-fork-test 验证仍有问题，打回并开启下一轮升级迭代
pnpm run qa:reject -- "描述验证发现的问题"

# 6. 测试分支人工验证完全没问题后签收确认
pnpm run qa:approve
```
