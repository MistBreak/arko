# Arko Browser (`MistBreak/arko`) — Route-A Adaptive Dual-Engine Architecture Summary

> 本文件供后续开发会话快速接手使用，记录 Route-A 颠覆性重构后的核心架构、模块拓扑与验证门禁。

## 1. 核心架构基线（Route-A 自适应双擎 + 纯 Chrome Runtime + 离屏影子 Agent + 事件溯源 SQLite + UDS 安全桥）
- **产品名称**：**Arko** (`Arko Browser` v0.6.0) — 应用 ID `com.mistbreak.arko`，内置协议 `arko://newtab`、`arko://chat/<threadId>`。
- **自适应双引擎与跨引擎登录态热同步 (`WebSurfaceBackend.swift` + `CEFWebSurfaceBackend.swift`)**：
  - **真双擎智能路由 (`ArkoNativeRuntime.resolveEngine`)**：阅读/文档/PDF/内置页面默认自动路由至 **120Hz 低功耗原生 `WKWebView`（含每 Profile 独立 `WKWebExtensionController`）**；复杂 WebApp、开发调试、`chrome://*` 与 Chrome Web Store 自动路由至 **100% 纯 `CEF_RUNTIME_STYLE_CHROME` 多进程 Chromium M156**（已彻底废除 `CEF_RUNTIME_STYLE_ALLOY`、OSR 纹理拷贝与伪 Fork 脚手架）。
  - **跨引擎 Cookie 双向热同步 (`CompositeWebSurfaceBackend.syncCookiesBetweenEngines`)**：空间切换渲染引擎时自动双向同步 `WKHTTPCookieStore` ↔ `CefCookieManager`，保持登录态零丢失。
- **模块化 `CEFBridgeObjC` 多 Profile 真 Chrome Runtime (`native/Sources/CEFBridgeObjC/`)**：
  - `arko_cef_semantics.mm`：零 `libcef` 符号依赖的 CDP `AXTree` 转换器、增量 `ArkoAxTreeCacheRef` 与 **CDP `Network` JSON/GraphQL 结构化响应环形缓冲 (`ArkoNetworkApiRingRef`)**。
  - `arko_cef_lifecycle.mm`：120Hz 持久化 `CFRunLoopSource` 消息泵、Seatbelt 子进程沙箱、**按 Profile 独立 `<root_cache_path>/Profile_<key>` 完整 Chromium `Profile` 隔离**（独立 Cookie、WebAuthn Passkeys、Autofill 与 `extensions::ExtensionSystem`）及 Cookie 导入导出。
  - `arko_cef_chrome_surface.mm`：纯 `CEF_RUNTIME_STYLE_CHROME` 连续圆角子窗口同步宿主 + **离屏后台影子标签页模式 (`is_shadow_agent`)** + 强制 `arko_isolated` 隔离执行世界。
- **硬件置顶 HUD 浮层合成器 (`NativeWindowCompositor.swift`)**：
  - 顶层浮层（`⌘T` 命令栏、Hover-Peek 侧边栏、Peek 预览卡片、`⌘J` 光标帮写、页内查找与 MV3 扩展弹窗）托管于 WindowServer 置顶透明点击穿透子窗口 `ArkoHardwareOverlayWindow`，彻底消除旧版 `modalOverlayOccluded` 黑屏遮挡。
- **零主世界污染（`arko_isolated`）+ WebMCP + 后台并行影子 Agent (`WebPageAgentScript.swift` + `ArkoShadowAgentPool.swift`)**：
  - 所有内部脚本挂载于隔离世界 `globalThis.$arko`（网页主世界零 `window.__arko*` 暴露），支持声明式 **WebMCP (`application/mcp+json` / `[data-mcp-tool]`)** 工具发现。
  - `ArkoShadowAgentPool` 支持在不抢占当前窗口焦点与鼠标的前提下，共享当前 Space 登录态并行抓取多页面（融合内核 `AXTree` + CDP `Network` JSON/GraphQL 响应 + WebMCP 工具），并经过端侧 `NaturalLanguage` 意图识别与本地 PII 隐私脱敏 (`ArkoNativeRuntime.redactSensitivePII`)。
- **单一事实源 HLC 事件溯源 SQLite WAL + `0600` Unix Domain Socket 控制桥**：
  - 已彻底移除 `ChromiumBridgeCpp` 重复状态镜像；`ArkoSQLiteStore` 内置混合逻辑时钟（HLC）CRDT 操作日志表 `workspace_oplog`。
  - `ArkoLocalControlServer` 与 `resources/cli/arko-cli.cjs` 默认升级为 **`AF_UNIX` Unix Domain Socket（`chmod 0600` + 内核 `getpeereid` 同 UID 校验，默认零本地 TCP 端口暴露）**，提供 18 个 MCP `2024-11-05` 工具（新增 `run_shadow_task`、`capture_network_apis`、`read_workspace_oplog`）。

## 2. 常用命令
- `pnpm run cef:fetch`：下载并校验官方 CEF M156 SDK，编译 `libcef_dll_wrapper.a`
- `pnpm run verify`：运行全量 Route-A 架构不变式校验 + Node 测试 + Swift 6 XCTest + 原生宿主自检
- `pnpm run dev`：构建并启动 `dist/Arko.app`
- `pnpm run dist:mac`：构建 Release 生产包（`.app` / `.dmg` / `.zip` / `latest-mac.yml` SHA-512）
