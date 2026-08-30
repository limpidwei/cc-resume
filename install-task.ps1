# install-task.ps1 — register (or re-register) the scheduled task that runs cc-resume.ps1
#
#   .\install-task.ps1                       # today/tomorrow at 03:55, one-shot
#   .\install-task.ps1 -At '04:10'
#   .\install-task.ps1 -Daily                # every day at that time
#   .\install-task.ps1 -Remove
#
[CmdletBinding()]
param(
    [string]$At = '03:55',
    [string]$TaskName = 'CC_Resume_Quota',
    [switch]$Daily,
    [switch]$Remove,
    [int]$MaxRounds = 1,
    [string]$Message = ''
)
$ErrorActionPreference = 'Stop'

if ($Remove) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Output "removed task $TaskName"
    return
}

$script = Join-Path $PSScriptRoot 'cc-resume.ps1'
if (-not (Test-Path $script)) { throw "cc-resume.ps1 not found next to this file: $script" }

$argLine = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $script + '"' +
           ' -MaxRounds ' + $MaxRounds
if (-not [string]::IsNullOrEmpty($Message)) { $argLine += ' -Message "' + $Message + '"' }

$when = [datetime]::Today.Add([timespan]::Parse($At))
if (-not $Daily -and $when -lt (Get-Date)) { $when = $when.AddDays(1) }

$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $argLine
$trigger = if ($Daily) { New-ScheduledTaskTrigger -Daily -At $when }
           else        { New-ScheduledTaskTrigger -Once  -At $when }

# Interactive logon type is mandatory: keystroke injection only reaches the
# desktop when the task runs inside the user's interactive session.
$principal = New-ScheduledTaskPrincipal -UserId ($env:USERDOMAIN + '\' + $env:USERNAME) `
             -LogonType Interactive -RunLevel Limited
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
             -StartWhenAvailable -WakeToRun -ExecutionTimeLimit (New-TimeSpan -Hours 2)

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Principal $principal -Settings $settings -Force | Out-Null

$t = Get-ScheduledTask -TaskName $TaskName
$i = Get-ScheduledTaskInfo -TaskName $TaskName
Write-Output ('task     : ' + $TaskName)
Write-Output ('state    : ' + $t.State)
Write-Output ('next run : ' + $i.NextRunTime)
Write-Output ('action   : ' + $t.Actions[0].Execute + ' ' + $t.Actions[0].Arguments)
Write-Output ('wake     : ' + $t.Settings.WakeToRun + '  logon: ' + $t.Principal.LogonType)
