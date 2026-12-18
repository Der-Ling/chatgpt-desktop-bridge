# ChatGPT Desktop Bridge

[简体中文](README.md) · **English** · [Release notes](RELEASE_NOTES.md) · [Privacy](PRIVACY.en.md)

See when a ChatGPT conversation is thinking, working or finished in Clawd on Desk for Windows. Local Codex notifications continue to use their existing hooks. This is an independent project with no official affiliation with ChatGPT, Codex or Clawd on Desk.

**First public beta candidate · v2.2.0-beta.1**

The monitor still reports the 2.1.0 configuration version. Isolated tests covered setup, scheduled execution and uninstall recovery. Full sign-in and live client integration on a separate Windows account still need verification.

The original Bridge code and documentation are available under the [MIT License](LICENSE). Clawd on Desk, ChatGPT and Codex are distributed separately under their own terms.

## How it works

- Windows UI Automation reads the mode selector, stop button and processing indicators in the sidebar. The monitor reconciles foreground and background observations. Detection while minimized or unfocused depends on which controls remain accessible.
- If available, the local thread catalog helps distinguish GPT conversations from local Codex threads by title and metadata. Distinguishable conversations can run in parallel. The Bridge does not install a browser extension or modify Codex hooks.
- The Bridge sends state changes to Clawd's local Custom Agent HTTP endpoint. **Updates can contain conversation titles.** Read the [privacy notes](PRIVACY.en.md) before installing.

## Requirements

- Windows desktop, Windows PowerShell 5.1, ChatGPT for Windows and Clawd on Desk. The integration targets Clawd 1.7.0. Other versions need verification.
- Node.js with built-in `node:sqlite` on PATH. Tests used Node.js 24.14.1. No npm install is required.
- Optional startup needs the ScheduledTasks module, Windows Script Host, VBScript and permission to change the current user's sign-in entry and create a scheduled task. Use manual mode if policy restricts those components.

## First installation

**Check available custom application slots in Clawd.** Version 1.7.0 keeps the first 32 valid applications with distinct IDs. Disabled applications still count. A new installation needs a free slot. An existing visible registration can be updated in its original directory.

1. Extract the entire package to a fixed folder that you can write to and other users cannot modify. Open Windows PowerShell there as a regular user. Run Clawd once to initialize its settings, then exit it completely from the tray. Back up your preferences. Avoid registering multiple copies.
2. Run each command separately. Stop on any error. At the prompt, enter the full path to Clawd on Desk.exe without surrounding quotes.

```powershell
node.exe --no-warnings -e "require('node:sqlite')"
$exe = Read-Host 'Clawd on Desk.exe full path'
node.exe .\scripts\configure.cjs "$exe"
node.exe .\scripts\configure.cjs --check
powershell.exe -NoProfile -File .\scripts\register-agent.ps1
```

3. If you see `32/32`, registration left preferences and backups untouched. Remove an application you no longer need in Clawd, exit Clawd and retry only the registration command. Avoid truncating the preferences file. A previous Bridge entry beyond the first 32 valid slots also needs room.
4. Open Clawd, verify that the Bridge is listed once and enabled, then open ChatGPT. Run both commands below. Check that Clawd and the monitor report running. A missing scheduled task is normal in manual mode.

```powershell
powershell.exe -NoProfile -File .\scripts\start-monitor.ps1
powershell.exe -NoProfile -File .\scripts\status-monitor.ps1
```

Observe an ordinary GPT conversation. Clawd should reflect the start and end of generation. Status output may include local paths and titles. Keep it private.

To stop, run `powershell.exe -NoProfile -File .\scripts\stop-monitor.ps1`. This leaves a manual stop marker. Run start-monitor.ps1 again to clear it. Stop the monitor yourself in manual mode.

### Optional startup and recovery

Verify manual mode first. This command backs up the current user's Clawd sign-in entry, points it to the combined launcher and schedules a check every minute. **Clawd will start at sign-in even if it did not previously start automatically.**

```powershell
powershell.exe -NoProfile -File .\scripts\install-startup.ps1
```

The task is named `ChatGPT Desktop Bridge Supervisor`. Each invocation runs once and exits. It can start the monitor when Clawd is running and request shutdown on a subsequent check after the exit grace period. Investigate conflicting entries and permission errors before retrying. Review any legacy shortcuts separately.

## Configuration and upgrades

The generator reads [config.example.json](config.example.json) and refuses to overwrite an existing `config.json`. UTF-8 with or without a BOM works. Use `--check` for an existing configuration. It checks the directory-specific ID, executable and basic numeric settings. It does not validate the client interface or database schema.

| Field | Purpose |
| --- | --- |
| agentId | Derived from the absolute path to the CMD launcher. Uninstall before moving the directory |
| clawdPath | Absolute path to Clawd on Desk.exe |
| catalogDb | Defaults to `.codex\sqlite\codex.db` under the user profile. UIA works without it, but title matching and Codex filtering may degrade |
| pollMilliseconds, idlePollMilliseconds, waitPollMilliseconds | Active, idle and waiting intervals in milliseconds. Start with the defaults |
| recognition | English and Chinese control names and mode expressions. Recheck after client updates |
| supervisor | Grace period, heartbeat expiry and retry backoff in seconds |

Stop the monitor and back up the directory before upgrading. Update program files in place, preserving configuration, logs and backups. Check configuration before restarting. Use the PowerShell registration and removal scripts so that the Clawd exit check runs. Follow device policy if scripts are blocked.

## Uninstall

1. If you enabled startup, run `powershell.exe -NoProfile -File .\scripts\uninstall-startup.ps1`. It removes the task for this installation and restores the prior sign-in command or removes the entry it added. Independent edits are preserved.
2. Run `powershell.exe -NoProfile -File .\scripts\stop-monitor.ps1`. If exit is unconfirmed, check status, logs and process identity before proceeding.
3. Exit Clawd from the tray and run `powershell.exe -NoProfile -File .\scripts\unregister-agent.ps1`. Reopen Clawd to verify removal. If the ID or path differs, recover the original directory and configuration first.
4. Files, configuration, logs and backups remain in place. Decide what to retain after verifying recovery. If needed, compare preferences with a backup while Clawd is closed and restore only the affected entries.

## Troubleshooting and limits

- Check the manual stop marker, Agent enablement, control language, catalog access and diagnostics under `logs`. A task appearing in the status report does not guarantee successful execution.
- Identical titles, unread prefixes, renames, hidden sidebars and temporary UIA failures may cause missed, duplicate or premature transitions. A background completion can look like a manual stop. Cloud Codex tasks are unverified.
- HTTP failures or reconnection can lose final events. Long tasks may lack refreshes and window loss can leave stale diagnostics. The supervisor can miss a hang when the heartbeat file is absent. It avoids forced termination if it cannot verify ownership.
- Long-term memory behavior is under evaluation. Observed system-wide changes have not been attributed to a single component.

## Offline regression

Run `node.exe --no-warnings tests/run.cjs` from the project root. The suite uses a temporary directory, synthetic preferences and catalog data, simulated UIA, HTTP, task and registry interfaces, and a short-lived child process. No live clients are required. Review isolation and update the pinned hashes after source changes.

PASS means expected behavior, REPRO means a known issue was reproduced and FAIL means an unexpected failure. With `--strict`, REPRO also causes a nonzero exit. Report minimal reproduction steps with invented titles. Do not post raw logs.
