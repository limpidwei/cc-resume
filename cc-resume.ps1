# cc-resume.ps1
# Wake up Claude Code sessions running in Windows Terminal after an API quota
# window resets: type a message into every Claude Code tab, verify whether the
# tab is still rate-limited, and retry only the ones that are.
#
# No third-party dependencies. UI Automation + clipboard + SendKeys only.
#
#   .\cc-resume.ps1                          # send the default message once per round
#   .\cc-resume.ps1 -DryRun                  # paste then backspace, never submits
#   .\cc-resume.ps1 -Message "continue"      # custom message
#   .\cc-resume.ps1 -TabMatch "claude"       # match tabs by a different title substring
#
[CmdletBinding()]
param(
    # Text submitted to each Claude Code tab. Default: the Chinese word for
    # "continue", built from code points so this file stays pure ASCII.
    [string]$Message = '',

    # Tab-title substring that identifies a Claude Code tab. Claude Code
    # prefixes the terminal title with U+2733 while a session is active.
    [string]$TabMatch = '',

    # How many send-and-verify rounds to attempt. 1 = fire once and stop, which
    # keeps your Claude Code context clean. Raise it only if the reset time is
    # uncertain and you accept extra "continue" turns in the transcript.
    [int]$MaxRounds = 1,

    # Seconds between rounds (only still-limited tabs are retried).
    [int]$GapSeconds = 300,

    # Seconds to wait after submitting before reading the tab back.
    [int]$SettleSeconds = 45,

    # Paste the message and remove it again instead of submitting. Use this to
    # prove tab targeting works without touching your sessions.
    [switch]$DryRun,

    [string]$LogFile = ''
)

if ([string]::IsNullOrEmpty($Message))  { $Message  = [string]([char]0x7EE7) + [string]([char]0x7EED) }
if ([string]::IsNullOrEmpty($TabMatch)) { $TabMatch = [string]([char]0x2733) }
if ([string]::IsNullOrEmpty($LogFile)) {
    $dir = Join-Path $env:LOCALAPPDATA 'cc-resume'
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $LogFile = Join-Path $dir 'cc-resume.log'
}

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms

Add-Type @'
using System;
using System.Runtime.InteropServices;
public class CcResumeWin32 {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
}
'@

function Write-Log($msg) {
    $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $msg
    Write-Output $line
    try { Add-Content -Path $LogFile -Value $line -Encoding utf8 } catch {}
}

# ---------- UI Automation helpers ----------

$AE = [System.Windows.Automation.AutomationElement]
$TS = [System.Windows.Automation.TreeScope]

function Get-TerminalWindows {
    # Every Windows Terminal top-level window (all windows share one process).
    $procs = @(Get-Process WindowsTerminal -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return @() }
    $out = @()
    foreach ($p in $procs) {
        $cond = New-Object System.Windows.Automation.PropertyCondition($AE::ProcessIdProperty, $p.Id)
        foreach ($w in $AE::RootElement.FindAll($TS::Children, $cond)) { $out += $w }
    }
    return $out
}
function Get-Tabs($win) {
    $c = New-Object System.Windows.Automation.PropertyCondition(
        $AE::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem)
    return $win.FindAll($TS::Descendants, $c)
}
function Get-SelPattern($tab) {
    $tab.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
}
function Select-Tab($tab)  { (Get-SelPattern $tab).Select() }
function Test-TabSelected($tab) { (Get-SelPattern $tab).Current.IsSelected }

function Read-ActiveTerminalText($win) {
    # Windows Terminal only exposes a TermControl for the ACTIVE tab, so the
    # tab must be selected before reading it.
    $c = New-Object System.Windows.Automation.PropertyCondition($AE::ClassNameProperty, 'TermControl')
    $tc = $win.FindFirst($TS::Descendants, $c)
    if (-not $tc) { return '' }
    ($tc.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)).DocumentRange.GetText(-1)
}
function Set-WindowForeground($hwnd) {
    if ([CcResumeWin32]::IsIconic($hwnd)) {
        [CcResumeWin32]::ShowWindow($hwnd, 9) | Out-Null   # SW_RESTORE
        Start-Sleep -Milliseconds 800
    }
    [CcResumeWin32]::SetForegroundWindow($hwnd) | Out-Null
    Start-Sleep -Milliseconds 500
    return ([CcResumeWin32]::GetForegroundWindow() -eq $hwnd)
}

# ---------- rate-limit detection ----------

# Markers seen in Claude Code output when the upstream API refuses the request.
# Covers Anthropic-hosted limits and Anthropic-compatible providers (Kimi,
# GLM, DeepSeek, OpenRouter ...). '403' / '429' are HTTP codes Claude Code
# prints verbatim in its error line.
$LimitPatterns = @(
    'usage limit', 'rate limit', 'rate_limit', 'quota',
    'too many requests', 'insufficient', 'exceeded',
    'membership/subscription', 'upgrade your plan',
    'API Error: 429', 'API Error: 403', 'HTTP 429', 'HTTP 403'
)
function Test-Limited($text) {
    foreach ($p in $LimitPatterns) { if ($text -match [regex]::Escape($p)) { return $true } }
    return $false
}
function Get-TextAfterMarker($text, $marker) {
    # Only the output that appeared AFTER the message we just submitted counts.
    # Old error lines still in the scrollback would otherwise cause endless retries.
    $pos = $text.LastIndexOf($marker)
    if ($pos -lt 0) { return '' }
    return $text.Substring($pos + $marker.Length)
}
function Get-Tail($text, $n) {
    $lines = ($text -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    return (($lines | Select-Object -Last $n) -join ' | ')
}
function Compact($text, $max) {
    $s = ($text -replace "`r?`n", ' ') -replace '\s+', ' '
    if ($s.Length -gt $max) { $s = $s.Substring(0, $max) }
    return $s.Trim()
}

# ---------- main loop ----------

Write-Log ('===== cc-resume start (dryRun=' + [bool]$DryRun + ' rounds=' + $MaxRounds + ') =====')
$pending = $null      # $null = first round, hit every match; later = names to retry
$anySent = 0

for ($round = 1; $round -le $MaxRounds; $round++) {
  try {
    $windows = Get-TerminalWindows
    if ($windows.Count -eq 0) { Write-Log 'no Windows Terminal window found'; break }

    $poked = @()

    foreach ($win in $windows) {
        $hwnd = [IntPtr]$win.Current.NativeWindowHandle
        $tabs = Get-Tabs $win
        if ($tabs.Count -eq 0) { continue }

        $origIdx = -1
        for ($i = 0; $i -lt $tabs.Count; $i++) { if (Test-TabSelected $tabs.Item($i)) { $origIdx = $i } }

        # Resolve targets by title every round: indexes shift when tabs move.
        $targets = @()
        for ($i = 0; $i -lt $tabs.Count; $i++) {
            $nm = $tabs.Item($i).Current.Name
            if ($nm -like "*$TabMatch*") {
                if ($null -eq $pending -or $pending -contains $nm) { $targets += $i }
            }
        }
        if ($targets.Count -eq 0) { continue }

        Write-Log ("round $round : window=" + $win.Current.NativeWindowHandle + " targets=" + $targets.Count)
        Write-Log ('foreground ok = ' + (Set-WindowForeground $hwnd))

        foreach ($idx in $targets) {
            $nm = $tabs.Item($idx).Current.Name
            Select-Tab $tabs.Item($idx)
            Start-Sleep -Milliseconds 1000
            Set-WindowForeground $hwnd | Out-Null

            # SendKeys cannot type non-ASCII, so paste from the clipboard.
            Set-Clipboard -Value $Message
            Start-Sleep -Milliseconds 300
            [System.Windows.Forms.SendKeys]::SendWait('^v')
            Start-Sleep -Milliseconds 800
            $pasted = (Read-ActiveTerminalText $win) -match [regex]::Escape($Message)
            if (-not $pasted) {
                # Most likely the window lost the foreground race. Retry once.
                Write-Log "paste not visible in tab[$idx], retrying once"
                Set-WindowForeground $hwnd | Out-Null
                [System.Windows.Forms.SendKeys]::SendWait('^v')
                Start-Sleep -Milliseconds 900
                $pasted = (Read-ActiveTerminalText $win) -match [regex]::Escape($Message)
            }

            if ($DryRun) {
                for ($k = 0; $k -lt $Message.Length; $k++) {
                    [System.Windows.Forms.SendKeys]::SendWait('{BACKSPACE}')
                    Start-Sleep -Milliseconds 150
                }
                Write-Log "dry-run tab[$idx] $nm (pasted=$pasted, cleared)"
            } else {
                [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
                Start-Sleep -Milliseconds 1500
                $anySent++
                $poked += @{ Window = $win; Name = $nm; Orig = $origIdx }
                Write-Log "sent tab[$idx] $nm (pasted=$pasted)"
            }
        }

        if ($DryRun -and $origIdx -ge 0) { Select-Tab $tabs.Item($origIdx) }
    }

    if ($DryRun) { Write-Log 'dry run complete'; break }
    if ($poked.Count -eq 0) { Write-Log 'no matching tab left -> done'; break }

    Start-Sleep -Seconds $SettleSeconds

    # Verify: read each poked tab and decide whether it is still limited.
    $stillLimited = @()
    foreach ($win in ($poked | ForEach-Object { $_.Window } | Select-Object -Unique)) {
        $names = @($poked | Where-Object { $_.Window -eq $win } | ForEach-Object { $_.Name })
        $orig  = ($poked | Where-Object { $_.Window -eq $win } | Select-Object -First 1).Orig
        $tabs  = Get-Tabs $win
        for ($i = 0; $i -lt $tabs.Count; $i++) {
            $nm = $tabs.Item($i).Current.Name
            if ($names -notcontains $nm) { continue }
            Select-Tab $tabs.Item($i)
            Start-Sleep -Milliseconds 1200
            $full  = Read-ActiveTerminalText $win
            $after = Get-TextAfterMarker $full $Message
            if ([string]::IsNullOrWhiteSpace($after)) { $after = Get-Tail $full 8 }
            $probe = Compact $after 700
            if (Test-Limited $probe) { $stillLimited += $nm; Write-Log "STILL LIMITED: $nm :: $probe" }
            else { Write-Log "RESUMED: $nm :: $probe" }
        }
        if ($orig -ge 0 -and $orig -lt $tabs.Count) { Select-Tab $tabs.Item($orig) }
    }

    if ($stillLimited.Count -eq 0) { Write-Log 'all tabs resumed -> exit'; break }
    $pending = $stillLimited
    if ($round -lt $MaxRounds) { Write-Log "retrying $($pending.Count) tab(s) in $GapSeconds s"; Start-Sleep -Seconds $GapSeconds }
  }
  catch {
    Write-Log ('ERROR: ' + $_.Exception.Message)
    Start-Sleep -Seconds 60
  }
}
Write-Log ("===== cc-resume end (messages sent: $anySent) =====")
