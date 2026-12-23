# Arko Chat

macOS 版 Arko 随应用内置 Chat，顶部地址栏右侧常驻「Chat」胶囊入口。与 Dia 一致，启动浏览器时默认不展开面板；点击顶部地址栏右侧的「Chat」胶囊按钮即可从右侧滑出或收起面板。可在「设置 → 插件」关闭或重新启用 Arko Chat。顶部工具胶囊旁常驻模型选择器，可在对话过程中随时切换具体模型或输入自定义模型 ID；切换工具、关闭面板或新建对话会清空当前会话。打开面板只会无进程检测本机工具与本地服务状态，只有发送消息或手动点击「刷新列表」时才会发起请求。

## 使用本机工具与本地服务

| 菜单 | 运行方式与模型选择 |
| --- | --- |
| Antigravity | `agy --print`（自动查找 `~/.local/bin` 与 `Antigravity.app`，支持切换 `--model` 与通过 `agy models` 刷新模型列表） |
| Codex | `codex exec`（支持切换 `--model`，自动识别 `~/.codex/config.toml` 默认模型） |
| Claude | `claude -p`（支持切换 `--model`，自动识别 `~/.claude/settings.json` 模型配置） |
| Gemini | `gemini -p`（支持切换 `--model`，自动识别 `~/.gemini/settings.json` 默认模型） |
| DeepSeek | `dsh headless`（支持 `DeepSeek Harness.app` 内置 CLI 与本机 `dsh`，可通过 `--patch` 切换 V3 / R1 / Flash 模型） |
| Kimi、智谱 GLM、千问 | `opencode run --model`（内置常用预设，支持自动读取 OpenCode 配置或调用 `opencode models` 刷新列表） |
| Ollama | 本机 `http://127.0.0.1:11434`（自动列出已拉取模型，免命令行登录） |
| LM Studio | 本机 `http://127.0.0.1:1234`（自动读取已加载模型，免命令行登录） |
| 自定义 API | OpenAI `/v1/chat/completions` 或 Anthropic `/v1/messages` 兼容接口，支持一键导入 `~/.claude/settings.json`（如 CC Switch）或 `~/.gemini/.env` 配置，并可从 `/v1/models` 刷新模型列表 |

独立网页封装桌面端（如 `ChatGPT.app`、`Claude.app`、`Gemini.app`、`Kimi.app`、`Qianwen.app`）的沙盒登录态不会自动同步给对应 CLI。面板会自动检测并优先选中本机已就绪的本地服务或 CLI；若某个 CLI 登录过期，会提示对应的终端登录命令并提供一键切换到已就绪工具重试。

## 页面和操作

普通对话会把最近的对话内容发送给所选工具或接口。点击「＋ 当前页」只授权下一次请求附带站点、标题和最多 100 个可见元素的名称与角色。插件排除标记为敏感的元素和常见输入框，页面文字仍可能包含个人信息。隐私窗口不支持发送请求。

试试输入“打开 https://example.org/”，或附加当前页后输入“点击下一页”。每次回复最多建议一项操作，可打开 HTTPS 网页、用 Google 搜索，或点击本页的按钮和链接。先核对目标再确认。切换标签页、导航、目标消失或发生变化时，请重新提问。长页面只分享部分内容。

插件可调用本机命令行进程或配置好的 HTTP(S) 模型接口。外部工具可能使用云端模型、独立权限、日志和会话存储。Antigravity、DeepSeek 和 OpenCode 通过进程参数接收提示词，可能被本机其他程序看到。操作确认只约束插件调用的浏览器接口，无法限制外部工具自己拥有的权限。请使用可信的工具和受限配置，避免分享敏感信息。

## 检查

在本目录运行 `bun test`。测试使用模拟进程与网络事件，无需登录或调用模型。

## macOS 打包

打包脚本将清单和三个源码模块放在 `Contents/Resources/Plugins/arko-chat`。插件管理器只对内容校验通过的内置副本提供默认开启状态。旧版同名插件继续保留在原目录。修改清单或运行时代码后，请按 `plugins/official/tree.rs` 的目录摘要格式更新 `crates/arko-app/src/plugins/v3/bundled.rs` 中的 `PAYLOAD`，并运行 `packaged_chat_supersedes_old_copies_and_respects_disable`。
