---
name: cc-resume
description: Wake idle Claude Code tabs after a rate-limit reset.
version: 1.0.0
author: limpidwei, Hermes Agent
license: MIT
platforms: [windows]
metadata:
  hermes:
    tags: [claude-code, windows-terminal, scheduling, ui-automation, rate-limit]
    related_skills: [claude-code]
---

# cc-resume Skill

Schedule a keystroke into every Claude Code tab in Windows Terminal so stalled
sessions restart themselves the moment an API quota window reopens — typically
while the user is asleep. Backed by `cc-resume.ps1` (UI Automation + clipboard +
SendKeys, no dependencies). It does not unlock the machine and does not work on
`conhost` windows or VS Code terminals.

## When to Use

- User's Claude Code sessions are stuck on `usage limit` / `429` / `403` and the
  quota resets at a known hour.
- User asks to "send continue to all my Claude Code windows at 3:55am".
- Don't use for: launching new Claude Code sessions (use the `claude-code` skill),
  or for terminals other than Windows Terminal.

## Prerequisites

- Windows Terminal hosting the Claude Code sessions; tab titles carry the `✳`
  marker Claude Code sets while a session is live.
- Repo cloned somewhere stable, e.g. `terminal(command="git clone https://github.com/limpidwei/cc-resume.git")`.
- Machine stays **awake and unlocked** at fire time. Injected keystrokes cannot
  cross the Windows lock screen; screen-off is fine, `Win+L` is fatal.

## How to Run

Always dry-run first, then schedule:

```
terminal(command='powershell.exe -NoProfile -ExecutionPolicy Bypass -File "<repo>/cc-resume.ps1" -DryRun')
terminal(command='powershell.exe -NoProfile -ExecutionPolicy Bypass -File "<repo>/install-task.ps1" -At "03:55"')
```

## Quick Reference

| Purpose | Command |
|---|---|
| List windows/tabs | `list-tabs.ps1 [-VisitAll -TailLines 25]` |
| Prove targeting | `cc-resume.ps1 -DryRun` |
| Send now | `cc-resume.ps1 -MaxRounds 1` |
| Schedule once | `install-task.ps1 -At '03:55'` |
| Schedule daily | `install-task.ps1 -At '03:55' -Daily` |
| Unschedule | `install-task.ps1 -Remove` |
| Task state | `Get-ScheduledTaskInfo -TaskName CC_Resume_Quota` |
| Log | `%LOCALAPPDATA%\cc-resume\cc-resume.log` |

## Procedure

1. Confirm the sessions live in Windows Terminal and read their titles with
   `list-tabs.ps1`. Completion criterion: every Claude Code tab the user named
   appears in the output with a `✳` title (otherwise pass `-TabMatch`).
2. Run `cc-resume.ps1 -DryRun`. Completion criterion: `pasted=True` for each
   target tab. `pasted=False` means keystrokes are not landing — stop and fix
   before scheduling.
3. Register the task with `install-task.ps1 -At '<HH:mm>'`. Completion criterion:
   output shows `state : Ready`, the expected `next run`, `wake : True`, and
   `logon: Interactive`.
4. Verify power settings so the box is awake: `terminal(command="powercfg /q SCHEME_CURRENT SUB_SLEEP STANDBYIDLE")`.
   Completion criterion: AC standby timeout is `0x00000000`, or the user is told
   sleep may block the run.
5. Tell the user the one behavioural requirement: do not lock the screen.

## Pitfalls

- **Default is one round.** Extra rounds inject extra "continue" turns into the
  Claude Code transcript and burn context. Only raise `-MaxRounds` when the reset
  time is genuinely uncertain, and say so.
- **Verification must look after the marker.** Old rate-limit lines sit in the
  scrollback forever; judging by screen tail alone reports false `STILL LIMITED`.
  The script slices text after the submitted message — keep that behaviour.
- **Only the active tab is readable.** Windows Terminal exposes one `TermControl`;
  reading another tab requires selecting it, so the screen visibly switches.
- **`SendKeys` cannot type CJK.** The message goes via clipboard `Ctrl+V`, which
  overwrites the user's clipboard.
- **Task must be `Interactive`.** "Run whether user is logged on or not" lands in
  session 0 and silently reaches nothing.
- **`foreground ok = False` is not fatal** when `pasted=True`; trust `pasted`.

## Verification

After the scheduled run, read the log and report per tab:

```
terminal(command='powershell.exe -NoProfile -Command "Get-Content $env:LOCALAPPDATA\\cc-resume\\cc-resume.log -Tail 20"')
```

`RESUMED: <tab>` means the session picked the work back up; `STILL LIMITED: <tab>`
means the quota had not reset yet and the user must re-fire with a later `-At`.
