# Arko Chat

macOS 版 Arko 随应用提供 Chat，普通窗口启动后默认显示右侧面板。点击顶部地址栏右侧的「AI」可收起或重新打开。若希望以后启动时不再显示，在「设置 → 插件」关闭 Arko Chat，重新启用也在这里操作。若看不到顶部按钮，请在「设置 → 外观」关闭极简模式，并将地址栏设为顶部工具栏。切换工具、关闭面板或新建对话会清空当前会话。只有发送消息时才会启动所选工具。

## 使用本机工具

| 菜单 | 所需命令 |
| --- | --- |
| Codex | `codex exec` |
| Claude | `claude -p` |
| Gemini | `gemini -p` |
| Antigravity | `agy --print` |
| DeepSeek Harness | `dsh headless` |
| Kimi、智谱 GLM、千问 | `opencode run --model` |

请先在终端完成相应工具的登录。最后三项共用 OpenCode 适配器，从 `opencode models` 中选取已接入的服务商和模型，将完整的 `服务商/模型` 填入面板。实际调用由这个 ID 决定，菜单名称只用于区分输入。桌面应用的登录状态不会自动导入。

## 页面和操作

普通对话会把最近的对话内容发送给所选工具。点击「＋ 当前页」只授权下一次请求附带站点、标题和最多 100 个可见元素的名称与角色。插件排除标记为敏感的元素和常见输入框，页面文字仍可能包含个人信息。隐私窗口不支持发送请求。

试试输入“打开 https://example.org/”，或附加当前页后输入“点击下一页”。每次回复最多建议一项操作，可打开 HTTPS 网页、用 Google 搜索，或点击本页的按钮和链接。先核对目标再确认。切换标签页、导航、目标消失或发生变化时，请重新提问。长页面只分享部分内容。

插件使用本机命令行进程。工具可能使用云端模型、独立权限、日志和会话存储。Antigravity、DeepSeek 和 OpenCode 通过进程参数接收提示词，可能被本机其他程序看到。操作确认只约束插件调用的浏览器接口，无法限制外部工具自己拥有的权限。请使用可信的工具和受限配置，避免分享敏感信息。

## 检查

在本目录运行 `bun test`。测试使用模拟进程事件，无需登录或调用模型。

## macOS 打包

打包脚本将清单和三个源码模块放在 `Contents/Resources/Plugins/arko-chat`。插件管理器只对内容校验通过的内置副本提供默认开启状态。旧版同名插件继续保留在原目录。修改清单或运行时代码后，请按 `plugins/official/tree.rs` 的目录摘要格式更新 `crates/arko-app/src/plugins/v3/bundled.rs` 中的 `PAYLOAD`，并运行 `packaged_chat_supersedes_old_copies_and_respects_disable`。
