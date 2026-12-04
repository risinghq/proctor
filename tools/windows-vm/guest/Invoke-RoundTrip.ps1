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
# The task reports its own exit code in a file. A scheduler query can fail with
# "file not found" while the round trip registers and removes tasks.
$result = Join-Path $root 'roundtrip.exit'
Remove-Item -LiteralPath $result -ErrorAction SilentlyContinue
$arguments = "/v:on /c powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File `"$root\tests\RoundTrip.ps1`" > `"$log`" 2>&1 & >`"$result`" echo !errorlevel!"
$action = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument $arguments
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes $TimeoutMinutes)
Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings -Force | Out-Null

Start-ScheduledTask -TaskName $taskName
$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
do {
    Start-Sleep -Seconds 2
    $code = "$(Get-Content -LiteralPath $result -ErrorAction SilentlyContinue)".Trim()
} while (-not $code -and (Get-Date) -lt $deadline)

Get-Content -LiteralPath $log
if (-not $code) {
    Stop-ScheduledTask -TaskName $taskName
    throw "Round trip did not finish in $TimeoutMinutes minutes."
}
exit [int]$code
