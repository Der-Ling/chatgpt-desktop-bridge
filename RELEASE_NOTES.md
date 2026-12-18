# ChatGPT Desktop Bridge v2.2.0-beta.1

[简体中文安装指南](README.md) · [English installation guide](README.en.md) · [MIT](LICENSE)

## 首次公开测试候选版

适用于 Windows 上的 ChatGPT 与 Clawd on Desk。Bridge 通过 Windows UI Automation 识别前台和后台对话活动，在本机向 Clawd 上报状态，保留原有 Codex Hooks。

- 合并当前对话和侧边栏的重复活动，保留能区分的并行对话。复用窗口根对象，失效时重新绑定，并限制标题缓存。
- 按安装路径生成配置，支持 UTF-8 BOM。注册前检查 Clawd 1.7.0 的 32 个有效应用名额。满额时不会删除其他应用或覆盖偏好。
- 支持手动启停，以及可选的登录启动和每分钟巡检。注册前备份偏好，卸载时核对条目归属。

**安装前**请阅读[隐私说明](PRIVACY.md)。状态可能包含对话标题。解压到固定目录，按安装指南先验证手动模式。已有安装请先备份并停止监听器，保留原路径、配置及备份。不要直接覆盖整个安装目录。遇到问题可停止监听器并恢复备份中的程序文件。

**验证范围**包括离线回归、隔离注册与注销、Windows 测试键和真实计划任务的创建、定时运行及清理。尚未在独立账户完整验收真实客户端登录。相同或变化的标题、UIA 缺失、HTTP 中断以及心跳文件缺失仍可能影响状态同步。长期内存趋势仍在评估。配置中的 `monitorVersion` 沿用 2.1.0。

## First public beta candidate

The Bridge detects active and background conversations in ChatGPT for Windows through Windows UI Automation. It reports status locally to Clawd on Desk and keeps native Codex hooks intact.

- Reconcile duplicate foreground and sidebar activity while tracking distinguishable conversations in parallel. Reuse and rebind the window root and limit the title cache.
- Generate a directory-specific configuration with UTF-8 BOM support. Check Clawd 1.7.0's 32 custom application slots before registration. A full list leaves other apps and preferences untouched.
- Start manually or opt into sign-in startup and minute checks. Registration backs up preferences and removal verifies ownership.

**Before installing**, read the [privacy notes](PRIVACY.en.md). Updates may include conversation titles. Extract to a fixed directory and test manual mode first. For upgrades, make a backup and stop the monitor. Keep the original path, configuration and backups. Avoid replacing the entire directory. To roll back, stop the monitor and restore the previous program files from your backup.

**Validation** covers offline regression, isolated registration and removal, a Windows test registry key, and real task creation, timed execution and cleanup. Full client sign-in on a separate Windows account remains unverified. Similar or changing titles, missing UIA controls, interrupted HTTP requests and absent heartbeat files may affect synchronization. Long-term memory use is under evaluation. The configuration's `monitorVersion` remains 2.1.0.
