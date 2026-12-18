# ChatGPT Desktop Bridge

**简体中文** · [English](README.en.md) · [版本说明](RELEASE_NOTES.md) · [数据与隐私](PRIVACY.md)

在 Windows 上，让 Clawd on Desk 显示普通 ChatGPT 桌面对话的思考、工作与结束状态，同时保留本地 Codex 的原生提示。项目独立维护，与 ChatGPT、Codex、Clawd on Desk 均无官方隶属关系。

**首次公开测试候选版 · v2.2.0-beta.1**

监听器仍使用 2.1.0 配置版本号。已验证隔离安装、计划任务触发及卸载恢复。独立账户的完整登录和真实客户端联动仍待验收。

本项目的独立代码和文档采用 [MIT 许可证](LICENSE)。本仓库不分发 Clawd on Desk、ChatGPT 或 Codex，这些软件各自的许可条款仍适用。

## 工作方式

- 监听器用 Windows UI Automation 读取桌面窗口的模式、停止按钮及侧边栏“处理中”等标志，合并当前对话和后台记录。失焦或最小化时，识别取决于客户端是否继续提供控件。
- 如果本地线程目录可用，按标题和元数据辅助区分普通 GPT 与本地 Codex。多个可区分的对话可以同时显示。不安装浏览器扩展，不修改 Codex Hooks。
- 通过 Clawd 的本机 Custom Agent HTTP 接口上报。**上报可能带对话标题。** 安装前请阅读[数据与隐私说明](PRIVACY.md)。

## 环境

- Windows 桌面、Windows PowerShell 5.1、ChatGPT Windows 客户端、Clawd on Desk。项目对接的 Clawd 版本为 1.7.0，其他版本需要验证。
- 使用带内置 `node:sqlite` 的 Node.js。隔离测试环境为 24.14.1，无需 npm 安装。新开 PowerShell 后确认 `node.exe` 在 PATH 上。
- 可选自启动需要 Windows 的 ScheduledTasks 模块、Windows Script Host 和 VBScript，以及修改当前账户登录项和创建任务的权限。组织策略禁用这些组件时使用手动启动。

## 首次安装

**先检查 Clawd 的自定义应用名额。** Clawd 1.7.0 最多保留 32 个有效且 ID 不重复的应用。停用仍占名额。首次注册需要至少一个空位，已有可见的 Bridge 条目可在原安装路径更新。

1. 将完整源码放在当前用户可写、其他用户不可随意修改的固定目录。使用普通账户，在该目录打开 Windows PowerShell。先运行一次 Clawd 完成初始配置，再从托盘彻底退出 Clawd。安装前备份原有偏好。不要同时注册多个 Bridge 副本。
2. 逐条执行下列命令，任一步报错就先停下排查。提示时输入 Clawd 可执行文件的完整路径，无需加引号。

```powershell
node.exe --no-warnings -e "require('node:sqlite')"
$exe = Read-Host 'Clawd on Desk.exe full path'
node.exe .\scripts\configure.cjs "$exe"
node.exe .\scripts\configure.cjs --check
powershell.exe -NoProfile -File .\scripts\register-agent.ps1
```

3. 如果出现 `32/32`，本次注册未写入偏好或备份。在 Clawd 中移除确认不再需要的自定义应用，退出 Clawd 后只重试注册命令。请勿手动截断偏好文件。已在第 32 个有效名额之后的旧条目同样需要腾出空间。
4. 打开 Clawd，确认自定义应用中只有一个对应条目且已启用。启动 ChatGPT，再运行以下两条命令。检查 Clawd 和 monitor 均为 running。手动模式没有计划任务是正常的。

```powershell
powershell.exe -NoProfile -File .\scripts\start-monitor.ps1
powershell.exe -NoProfile -File .\scripts\status-monitor.ps1
```

验证时观察一次普通 GPT 对话，确认 Clawd 的状态随生成开始和结束而变化。状态输出可能包含本地路径和标题，请勿直接公开。

停止时使用 `powershell.exe -NoProfile -File .\scripts\stop-monitor.ps1`。这会保留手动停止标记，再次运行 start-monitor.ps1 即可解除。手动模式下请自行停止监听器。

### 可选的登录启动和异常恢复

先确认手动模式工作正常。执行以下命令会备份当前用户的 Clawd 登录项，将它改为联合启动器，并创建每分钟运行一次的巡检任务。**即使原来没有登录项，安装后也会在登录时启动 Clawd。**

```powershell
powershell.exe -NoProfile -File .\scripts\install-startup.ps1
```

任务名为 `ChatGPT Desktop Bridge Supervisor`。Clawd 启动后，巡检可拉起监听器。退出 Clawd 后，巡检在宽限期结束后的下一轮请求停止。每次巡检都会退出。遇到同名外部任务、登录项冲突或无权限时，请先检查原有设置。旧版快捷方式需自行核对，新脚本不会删除它。

## 配置和升级

[配置模板](config.example.json)由生成器读取。实际配置是本机的 `config.json`，支持 UTF-8 有或无 BOM。已有配置只需执行 `--check`，生成器拒绝覆盖。检查包括目录对应的 ID、可执行文件及基础数值范围，不验证客户端 UI 和数据库结构。

| 字段 | 用途 |
| --- | --- |
| agentId | 根据当前目录内 CMD 启动器的完整路径计算。移动目录前先在旧位置卸载 |
| clawdPath | Clawd on Desk.exe 的绝对路径 |
| catalogDb | 默认指向用户目录下的 `.codex\sqlite\codex.db`。缺失时仍可使用 UIA，本地线程过滤和标题关联会受限 |
| pollMilliseconds、idlePollMilliseconds、waitPollMilliseconds | 活跃、空闲、等待时的轮询间隔，单位为毫秒。建议先保持默认值 |
| recognition | 中英文控件名称和模式表达式。客户端更新可能需要重新验证 |
| supervisor | 宽限期、心跳过期和重试退避设置，单位为秒 |

升级前先停止监听器并备份原目录。保留配置、日志及备份，在原路径更新程序文件，检查配置后再启动。注册与注销请使用 PowerShell 入口，它会检查 Clawd 是否已退出。若执行策略阻止脚本，请遵守设备策略并复核源码。

## 卸载

1. 若启用了登录启动，先运行 `powershell.exe -NoProfile -File .\scripts\uninstall-startup.ps1`。它移除本目录的巡检任务，恢复原登录项或移除本工具新增的值。用户后来改过的登录项会保留。
2. 运行 `powershell.exe -NoProfile -File .\scripts\stop-monitor.ps1`。若提示未确认退出，请检查状态与日志，确认进程身份后再继续。
3. 从托盘退出 Clawd，运行 `powershell.exe -NoProfile -File .\scripts\unregister-agent.ps1`。重新打开 Clawd 检查条目已移除。遇到 ID 或路径不匹配时，先找回原安装路径及配置，避免误删其他应用。
4. 以上操作保留项目文件、配置、日志和备份。确认恢复成功后再自行决定如何保管或清理。若需恢复偏好，请在 Clawd 退出后对照备份，只恢复需要的条目，避免覆盖其他改动。

## 故障与限制

- 看不到状态时先检查是否手动停止、Clawd 是否启用该 Agent、控件语言、目录库是否可读及 `logs` 下的诊断信息。状态脚本显示的任务存在性不能证明每次巡检成功。
- 同名对话、未读前缀、标题变化、侧边栏隐藏及 UIA 暂时缺失，都可能导致漏报、误结束或重复显示。后台自然完成与手动停止难以区分。线上 Codex 任务尚未充分验证。
- HTTP 失败或重连时可能丢失结束事件。长任务可能缺乏刷新，窗口消失时诊断可能过期。心跳文件完全缺失时，巡检可能无法发现卡死。无法验证进程身份时不会强制结束。
- 长期资源趋势仍在评估。没有足够证据将整机内存变化归因于某个组件。

## 离线回归

从根目录运行 `node.exe --no-warnings tests/run.cjs`。测试只在临时目录运行，使用合成目录库、模拟 UIA、HTTP、偏好、任务和登录项，并启动一个限时退出的测试进程。无需打开客户端。修改源码后须复核隔离边界并更新测试中的校验值。

PASS 为预期行为，REPRO 表示复现已知问题，FAIL 表示意外失败。加 `--strict` 后，存在 REPRO 也会以非零状态退出。提交问题时请使用模拟标题和最小复现步骤，不要附上原始日志。
