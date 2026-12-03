#Requires -RunAsAdministrator
# Runs tests\RoundTrip.ps1 from this checkout copy in the signed-in desktop
# session. An SSH session has none, and the student probe cannot start without
# one.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateRange(1, 120)][int]$TimeoutMinutes
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$taskName = 'ProctorRoundTrip'
$log = Join-Path $root 'roundtrip.log'
$user = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$arguments = "/c powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File `"$root\tests\RoundTrip.ps1`" > `"$log`" 2>&1"
$action = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument $arguments
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes $TimeoutMinutes)
Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings -Force | Out-Null

$started = Get-Date
Start-ScheduledTask -TaskName $taskName
$deadline = $started.AddMinutes($TimeoutMinutes)
do {
    Start-Sleep -Seconds 2
    $task = Get-ScheduledTask -TaskName $taskName
    $info = Get-ScheduledTaskInfo -TaskName $taskName
    $finished = $info.LastRunTime -ge $started.AddSeconds(-2) -and $task.State -ne 'Running'
} while (-not $finished -and (Get-Date) -lt $deadline)

Get-Content -LiteralPath $log
if (-not $finished) {
    Stop-ScheduledTask -TaskName $taskName
    throw "Round trip did not finish in $TimeoutMinutes minutes."
}
exit $info.LastTaskResult
