> ## ⚠️ 已退役 / Deprecated (2026-10-21)
>
> 本项目已被 **[quota-nanny](https://github.com/limpidwei/quota-nanny)** 取代。
>
> cc-resume 用 PowerShell UI Automation 往 Windows Terminal 标签页里"敲回车"——
> 能工作，但依赖 GUI 状态、只能盯本机交互式会话。quota-nanny 用纯 shell
> 「探测-退避-复活」：每 30 分钟一个最小探测请求，额度恢复后执行你指定的
> 续跑命令并自动退出。零 GUI、跨平台（PowerShell + bash）、几乎零 token 成本。
>
> **This repo is archived and kept for reference only. Use
> [quota-nanny](https://github.com/limpidwei/quota-nanny) instead.**
>
> ---

# cc-resume

Wake up idle **Claude Code** sessions in Windows Terminal after an API rate-limit
window resets — while you are asleep.

You hit the 5-hour usage limit at 11pm. Three Claude Code tabs are sitting on
`403 You've reached your 5-hour usage limit`, each with unfinished work. The quota
comes back at ~3:50am. You do not want to get up at 3:50am to type "continue"
three times.

`cc-resume` is a scheduled task that does it for you: it finds every Claude Code
tab, submits your message into each one, then reads the screen back to record
whether the session actually resumed.

Pure PowerShell + UI Automation. No dependencies, no extension, nothing to log in to.

---

## Quick start

```powershell
git clone https://github.com/limpidwei/cc-resume.git
cd cc-resume

# 1. prove tab targeting works — pastes "继续" then backspaces it away, never submits
.\cc-resume.ps1 -DryRun

# 2. schedule the real thing for 03:55 tonight
.\install-task.ps1 -At '03:55'

# later: remove it
.\install-task.ps1 -Remove
```

`-DryRun` output you want to see:

```
round 1 : window=1248138 targets=3
dry-run tab[1] ✳ project-a (pasted=True, cleared)
dry-run tab[2] ✳ project-b (pasted=True, cleared)
dry-run tab[3] ✳ project-c (pasted=True, cleared)
```

`pasted=True` means the keystrokes really landed in that tab. If you see
`pasted=False`, fix that before scheduling anything.

---

## How it works

1. **Find the tabs.** UI Automation enumerates `TabItem` elements of every
   Windows Terminal window and matches titles against `-TabMatch` (default
   `U+2733 ✳`, the marker Claude Code puts in the terminal title). Matching by
   title, not by index, so reordered tabs still get the right message.
2. **Type into each one.** `SendKeys` cannot type non-ASCII, so the message goes
   through the clipboard: `Set-Clipboard` → `Ctrl+V` → verify the text is visible
   on screen → `Enter`.
3. **Verify.** After `-SettleSeconds` (default 45) it re-reads each tab and looks
   *only at the output that appeared after the submitted message* — old error
   lines in the scrollback must not count. If a rate-limit marker shows up, the
   tab is logged as `STILL LIMITED`, otherwise `RESUMED`.
4. **Restore.** The tab that was active before the run is re-selected, so you
   come back to the screen you left.

Default is **one round** — one "continue" per tab, then exit. That keeps the
Claude Code transcript clean. If the reset time is fuzzy, `-MaxRounds 6
-GapSeconds 300` retries *only the still-limited tabs* every 5 minutes, at the
cost of extra turns in your session history.

---

## Requirements and hard limits

- Windows 10/11 with **Windows Terminal** (the classic `conhost` window is not supported).
- **The machine must be awake and unlocked.** Keystroke injection cannot cross the
  Windows lock screen — if you press `Win+L` before bed, the task will run and
  fail. The screen turning off on its own is fine; sleep is handled by the task's
  `WakeToRun` flag, but a locked session is not.
- The task must run with `LogonType Interactive` (that is what `install-task.ps1`
  does). A "run whether user is logged on or not" task executes in session 0 and
  cannot reach your desktop.
- Windows Terminal only exposes the **active** tab to UI Automation, so the script
  switches tabs while it works. Don't fight it for the keyboard during the run.

## Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `-Message` | `继续` | Text submitted into each tab (`continue` works just as well) |
| `-TabMatch` | `✳` | Tab-title substring identifying a Claude Code tab |
| `-MaxRounds` | `1` | Send-and-verify rounds; >1 retries only still-limited tabs |
| `-GapSeconds` | `300` | Wait between rounds |
| `-SettleSeconds` | `45` | Wait before reading the tab back |
| `-DryRun` | off | Paste and erase, never submit |
| `-LogFile` | `%LOCALAPPDATA%\cc-resume\cc-resume.log` | Log path |

`install-task.ps1` takes `-At '03:55'`, `-Daily`, `-TaskName`, `-MaxRounds`,
`-Message`, `-Remove`.

## Troubleshooting

| Symptom | Cause |
|---|---|
| `no Windows Terminal window found` | Sessions are in `conhost`/VS Code, not Windows Terminal |
| `targets=0` | Tab titles don't contain `✳` — pass `-TabMatch` with a substring of your actual titles (`list-tabs.ps1` prints them) |
| `pasted=False` twice | Another app is holding the foreground, or the session is locked |
| Everything logged as `STILL LIMITED` | The quota really hadn't reset yet; schedule later or raise `-MaxRounds` |
| Task ran, log is empty | Task ran in session 0 — re-register with `install-task.ps1` |

`list-tabs.ps1` dumps every window, every tab title, and the tail of the active
tab — start there when targeting misbehaves.

## Provider notes

Rate-limit detection is text matching on what Claude Code prints, so it works
with Anthropic and with Anthropic-compatible providers (Kimi, GLM, DeepSeek,
OpenRouter …). Add your provider's wording to `$LimitPatterns` in `cc-resume.ps1`
if a limit message slips through.

## Use it from Hermes Agent

`hermes-skill/SKILL.md` is a ready-made [Hermes Agent](https://hermes-agent.nousresearch.com)
skill. Copy the folder into `~/.hermes/skills/` (Windows:
`%LOCALAPPDATA%\hermes\skills\`) and the agent can schedule the wake-up for you
in one sentence.

## License

MIT

---

## 中文说明

半夜额度用完，三个 Claude Code 窗口卡在 `403 usage limit`，活干不完，额度凌晨 3:50
才恢复 —— 这个脚本就是替你在 3:55 挨个发一句「继续」。

原理：UI Automation 枚举 Windows Terminal 的标签，按标题里的 `✳`（Claude Code
活动标记）定位，用剪贴板粘贴 + 回车提交（`SendKeys` 打不出中文），45 秒后回读屏幕，
只看这条消息之后的输出来判断是真的恢复了还是仍然受限，全过程写日志。

用法：先 `.\cc-resume.ps1 -DryRun` 确认 `pasted=True`，再
`.\install-task.ps1 -At '03:55'` 注册计划任务，`-Remove` 卸载。

两个硬限制：只支持 Windows Terminal；**电脑不能锁屏**（`Win+L` 之后模拟按键送不进桌面，
屏幕自动黑掉没关系，睡眠会被 `WakeToRun` 唤醒）。
