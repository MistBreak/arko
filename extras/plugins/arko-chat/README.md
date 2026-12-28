# Arko Chat

Arko 默认内置并启用 Arko Chat，顶部地址栏右侧常驻「Chat」胶囊按钮，也可使用快捷键 `⇧⌘E`（或命令栏「打开或收起 Arko Chat」）随时展开或收起右侧 AI 面板。可在「设置 → 插件」中关闭或重新启用。

## 双层引擎：默认优先调用本机 Client + 仅填 API Key 默认启用内置 Pi Harness

按使用热度与模型能力排序：当检测到本机已安装并登录对应命令行 Client（如 `pi`、`dsh`、`claude`、`codex`、`opencode`、`agy`）时，默认优先调用本机 Client；若仅粘贴录入 API Key（加密保存在系统钥匙串 `arko/secrets`），则默认通过内置 **Pi Agent Harness** 直连运行：

| 服务商 | API Key 直连（内置 Pi Harness） | 本机 Client 支持（就绪时默认优先） |
| --- | --- | --- |
| Claude | Anthropic `/v1/messages`（原生 `tool_use` 多步循环） | `claude -p`（自动读取 `~/.claude/settings.json`） |
| OpenAI | OpenAI `/v1/chat/completions`（原生 `tool_calls` 多步循环） | `codex exec`（自动读取 `~/.codex/config.toml`） |
| DeepSeek | DeepSeek 官方接口（V4.1 Flash / V4 Pro 推理流式工具循环） | `dsh headless`（支持 `--patch` 切换模型） |
| 千问 | 阿里云百炼 DashScope 兼容接口 | `opencode run --model` |
| Kimi | Moonshot Kimi 官方接口 | `opencode run --model` |
| 智谱 GLM | 智谱 BigModel `/api/paas/v4` | `opencode run --model` |
| OpenRouter | 单个 API Key 聚合全球主流大模型 | — |
| SiliconFlow | 硅基流动高速开源大模型聚合 | — |
| Pi | — | `pi --print`（自动读取 `~/.pi/agent/`） |
| Antigravity | — | `agy --print`（支持 `agy models` 刷新列表） |
| Ollama | 本机 `http://127.0.0.1:11434` 免密直连 | 自动探测已拉取模型 |
| LM Studio | 本机 `http://127.0.0.1:1234` 免密直连 | 自动探测已加载模型 |
| 自定义 API | 任意 OpenAI `/v1/chat/completions` 或 Anthropic `/v1/messages` 接口 | 支持一键导入本机配置 |

## 核心体验特性

- **Pi 多步连续网页操作循环（Observe → Act → Observe）**：基于 `tabs.act` 与 `tabs.snapshot` 原子执行页面点击、搜索过滤输入、按键（如 `Escape` 收起菜单）、上下滚动与跨标签切换，动作执行后自动等待页面稳定并将最新 DOM 状态回传模型继续下一步推理，不再“点一下就停”。
- **风险分级安全闸门与中途插话纠偏（Steer）**：无副作用的导航菜单展开、只读探索与滚动免确认连续执行；涉及删除、编辑、提交、下载、支付敏感站点、打开外部链接或重组标签页时自动挂起等待确认（支持「确认并继续」「跳过此步」或「停止」），执行中途还可随时输入补充指令实时纠偏。
- **SSE 实时流式输出与深度思考折叠**：API 直连与本机 Client 输出均实时流式渲染动作步骤条与推理过程，支持一键折叠/展开。
- **网页正文精读、划词识别与多标签页对比**：默认持续跟随当前网页上下文，自动提取网页正文摘要与鼠标选中的文字段落，并可同时附加最多 5 个已打开标签页跨页对比。
- **无损切换模型与会话历史**：切换模型或服务商不会清空当前对话，支持一键复制、重新生成及最近 20 条会话持久化记录。

## 检查与打包

在本目录运行 `bun test`。修改清单或 `src/` 代码后，同步更新 `crates/arko-app/src/plugins/v3/bundled.rs` 中的 `PAYLOAD` 目录摘要并运行 `cargo test -p arko-app packaged_chat_supersedes_old_copies_and_respects_disable`。
