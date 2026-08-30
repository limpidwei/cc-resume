# list-tabs.ps1 — diagnostics: show every Windows Terminal window, its tabs, and
# the tail of the active tab. Read-only; sends no keystrokes.
#
#   .\list-tabs.ps1
#   .\list-tabs.ps1 -TailLines 25 -VisitAll
#
[CmdletBinding()]
param(
    [int]$TailLines = 12,
    # Select each tab in turn to read its contents (Windows Terminal only exposes
    # the active tab to UI Automation). Restores the original tab afterwards.
    [switch]$VisitAll
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes

$AE = [System.Windows.Automation.AutomationElement]
$TS = [System.Windows.Automation.TreeScope]

$procs = @(Get-Process WindowsTerminal -ErrorAction SilentlyContinue)
if ($procs.Count -eq 0) { Write-Output 'no WindowsTerminal process'; return }

function Read-Active($win) {
    $c = New-Object System.Windows.Automation.PropertyCondition($AE::ClassNameProperty, 'TermControl')
    $tc = $win.FindFirst($TS::Descendants, $c)
    if (-not $tc) { return '' }
    ($tc.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)).DocumentRange.GetText(-1)
}
function Show-Tail($txt, $n) {
    ($txt -split "`r?`n" | Where-Object { $_.Trim() -ne '' } | Select-Object -Last $n) |
        ForEach-Object { Write-Output ('      ' + $_.Trim()) }
}

foreach ($p in $procs) {
    $cond = New-Object System.Windows.Automation.PropertyCondition($AE::ProcessIdProperty, $p.Id)
    foreach ($win in $AE::RootElement.FindAll($TS::Children, $cond)) {
        Write-Output ('WINDOW hwnd=' + $win.Current.NativeWindowHandle + ' title=' + $win.Current.Name)
        $tc = New-Object System.Windows.Automation.PropertyCondition(
            $AE::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem)
        $tabs = $win.FindAll($TS::Descendants, $tc)
        $orig = -1
        for ($i = 0; $i -lt $tabs.Count; $i++) {
            $sp = $tabs.Item($i).GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
            if ($sp.Current.IsSelected) { $orig = $i }
        }
        for ($i = 0; $i -lt $tabs.Count; $i++) {
            $mark = if ($i -eq $orig) { '*' } else { ' ' }
            Write-Output ("  [$i]$mark " + $tabs.Item($i).Current.Name)
        }
        if ($VisitAll) {
            for ($i = 0; $i -lt $tabs.Count; $i++) {
                ($tabs.Item($i).GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)).Select()
                Start-Sleep -Milliseconds 900
                Write-Output ("  ---- tab[$i] tail ----")
                Show-Tail (Read-Active $win) $TailLines
            }
            if ($orig -ge 0) {
                ($tabs.Item($orig).GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)).Select()
            }
        } else {
            Write-Output '  ---- active tab tail ----'
            Show-Tail (Read-Active $win) $TailLines
        }
    }
}
