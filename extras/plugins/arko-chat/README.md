# Arko Chat

Arko 默认内置并启用 Arko Chat，顶部地址栏右侧常驻「Chat」胶囊按钮，也可使用快捷键 `⇧⌘E`（或命令栏「打开或收起 Arko Chat」）随时展开或收起右侧 AI 面板。可在「设置 → 插件」中关闭或重新启用。

## 双通道接入：录入 API Key 即开即用 + 本机工具自动识别

按使用热度与模型能力排序，无需安装本地命令行环境即可直接粘贴 API Key（加密保存在系统钥匙串 `arko/secrets`）使用；若本机已安装对应 CLI 或本地模型服务，也会自动识别就绪状态：

| 服务商 | API Key 直连 | 本机环境支持 |
| --- | --- | --- |
| Claude | Anthropic `/v1/messages`（支持自定义中转地址） | `claude -p`（自动读取 `~/.claude/settings.json`） |
| OpenAI | OpenAI `/v1/chat/completions`（GPT-5.4 / GPT-4.1 / o3） | `codex exec`（自动读取 `~/.codex/config.toml`） |
| DeepSeek | DeepSeek 官方接口（V3 与 R1 深度思考流式输出） | `dsh headless`（支持 `--patch` 切换模型） |
| 千问 | 阿里云百炼 DashScope 兼容接口（Qwen3 Max / QwQ） | `opencode run --model` |
| Kimi | Moonshot Kimi 官方接口（Kimi K2.5 / 128K 长文本） | `opencode run --model` |
| 智谱 GLM | 智谱 BigModel `/api/paas/v4`（GLM-5 / GLM-Z1） | `opencode run --model` |
| OpenRouter | 单个 API Key 聚合全球主流大模型 | — |
| SiliconFlow | 硅基流动高速开源大模型聚合 | — |
| Antigravity | — | `agy --print`（支持 `agy models` 刷新列表） |
| Ollama | 本机 `http://127.0.0.1:11434` 免密直连 | 自动探测已拉取模型 |
| LM Studio | 本机 `http://127.0.0.1:1234` 免密直连 | 自动探测已加载模型 |
| 自定义 API | 任意 OpenAI `/v1/chat/completions` 或 Anthropic `/v1/messages` 接口 | 支持一键导入本机配置 |

## 核心体验特性

- **SSE 实时流式输出与深度思考折叠**：API 直连与 CLI 输出均实时流式渲染，自动识别 DeepSeek R1、Claude Thinking、QwQ 等模型的推理过程并支持一键折叠/展开。
- **网页正文精读、划词识别与多标签页对比**：默认持续跟随当前网页上下文（连续追问不掉线），自动提取网页正文摘要与鼠标选中的文字段落，并可通过输入栏「标签页」按钮同时附加最多 5 个已打开标签页进行跨页对比汇总。
- **安全确认式浏览器协同操作**：支持在回复末尾建议打开 HTTPS 网页、网页搜索、点击当前页链接/按钮，或按主题一键将当前窗口散乱标签页智能归类分组（均需用户在卡片中点击「确认执行」后生效）。
- **无损切换模型与会话历史**：切换模型或服务商不会清空当前对话，支持一键复制、重新生成及最近 20 条会话持久化记录。

## 检查与打包

在本目录运行 `bun test`。修改清单或 `src/` 代码后，同步更新 `crates/arko-app/src/plugins/v3/bundled.rs` 中的 `PAYLOAD` 目录摘要并运行 `cargo test -p arko-app packaged_chat_supersedes_old_copies_and_respects_disable`。
