# ChatGPT Desktop Bridge

**让 Clawd 桌宠显示 ChatGPT 的工作状态。** 切到其他窗口后，看一眼桌宠，就知道 ChatGPT 还在思考、正在生成，还是已经结束。

[安装指南](INSTALL.md) · [English](README.en.md) · [更新说明](RELEASE_NOTES.md)

| 你在做什么 | Clawd 会显示什么 |
| --- | --- |
| 向 ChatGPT 提问 | 随回答进度显示思考、工作和结束状态 |
| 切换对话或最小化窗口 | 继续显示可识别的后台任务 |
| 同时运行多个 GPT 对话 | 分别显示能区分的对话，合并前台与侧栏的重复提示 |
| 同时使用本地 Codex | 保留 Codex 原生提示，无需修改 Hooks |

## 开始使用

适用于 Windows 版 ChatGPT 和 Clawd on Desk。需要 Windows PowerShell 5.1 和带内置 SQLite 的 Node.js。无需浏览器扩展或 API 密钥。

1. 下载并解压 v2.2.0-beta.1 源码包到固定目录。
2. 按[安装指南](INSTALL.md)生成配置、注册 Bridge 并启动监听。可选随 Clawd 自动启动。

Bridge 通过 Windows 辅助功能接口识别状态。后台识别取决于客户端提供的控件，同名对话可能合并。**本机上报可能包含对话标题。** 详见[隐私说明](PRIVACY.md)。

独立社区项目，与 ChatGPT、Codex 和 Clawd on Desk 均无官方隶属关系。采用 [MIT 许可证](LICENSE)。
