# ChatGPT Desktop Bridge

**See what ChatGPT is doing on your Clawd desktop pet.** Switch to another window and glance at Clawd to see whether ChatGPT is thinking, generating a response or finished.

[Setup guide](INSTALL.en.md) · [简体中文](README.md) · [Release notes](RELEASE_NOTES.md)

| When you… | Clawd shows… |
| --- | --- |
| Ask ChatGPT a question | Thinking, working and completion states as the reply progresses |
| Switch chats or minimize ChatGPT | Background tasks that remain detectable |
| Run several GPT conversations | Separate activity for distinguishable chats, with duplicate foreground and sidebar signals merged |
| Use local Codex alongside ChatGPT | Native Codex notifications with no changes to hooks |

## Get started

For ChatGPT on Windows and Clawd on Desk. Requires Windows PowerShell 5.1 and Node.js with built-in SQLite. No browser extension or API key needed.

1. Download the v2.2.0-beta.1 source package and extract it to a permanent folder.
2. Follow the [setup guide](INSTALL.en.md) to configure, register and start the Bridge. Automatic startup with Clawd is optional.

The Bridge reads status through Windows UI Automation. Background detection depends on the controls exposed by the client. Chats with identical titles may merge. **Local updates can include conversation titles.** Read the [privacy notes](PRIVACY.en.md).

An independent community project unaffiliated with ChatGPT, Codex or Clawd on Desk. [MIT License](LICENSE).
