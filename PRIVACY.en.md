# Data and privacy

[简体中文](PRIVACY.md) · [Back to the project](README.en.md)

The Bridge runs under your Windows account. This page describes only the Bridge. Clawd, ChatGPT and Codex each control how they handle their own data.

| Operation | Data involved |
| --- | --- |
| Interface detection | Windows UI Automation exposes window and control information, including mode, titles, status and button labels. Visible text may be sensitive |
| Local thread catalog | When available, the read-only SQLite lookup uses thread IDs, titles, timestamps, sources and asynchronous status. The query does not request message body fields |
| Local updates | The Bridge reads Clawd connection details from `.clawd/runtime.json` under the user profile and uses HTTP on `127.0.0.1`. Requests may include the Agent ID, session ID, title, event and state. Shortening titles does not guarantee anonymity |
| Registration and removal | With Clawd closed, the scripts update `clawd-on-desk/clawd-prefs.json` under the user's roaming application data folder. The full preferences backup in `backup` may contain settings for other applications |
| Optional startup | The scripts change the current user's `com.clawd.on-desk` Run entry and create a task. The saved original command may include paths and arguments |

## Local files

- `config.json` contains local paths and an Agent ID. The `logs` folder contains diagnostics, process IDs, heartbeat and status files, and catalog query inputs and results. These may include titles, paths, thread identifiers, timestamps and errors. Some files remain after stopping or uninstalling.
- Keep the installation and recovery files in `backup` in a folder writable only by trusted users. Avoid publicly synchronized folders.
- The Bridge does not require account passwords, cookies or API keys. Keep them out of the configuration. The Bridge has no remote reporting or automatic log upload feature.

## Reporting problems

Share versions, interface language, minimal steps, expected behavior and sanitized error types. Replace titles with invented examples. Remove paths, account information, identifiers and private timelines. Do not post raw screenshots, logs, backups, databases, preferences or monitoring tables.
