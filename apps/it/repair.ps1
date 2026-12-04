#Requires -RunAsAdministrator
# Installs again, starts the tasks and runs the check, whose exit code it
# returns. With no arguments it uses the settings install recorded.
[CmdletBinding()]
param(
    [string]$Server,
    [string]$Share,
    [string]$UserPrefix,
    [string]$DeviceNumber,
    [string]$ExamTitle,
    [ValidateSet('es', 'en')]
    [string]$Language,
    [string]$ShareUser,
    [pscredential]$ShareCredential,
    [int]$Port,
    [string]$ConsoleUrl,
    [string]$ConsoleToken,
    [string]$ConsoleTokensFile,
    [string]$ConsoleFingerprint,
    [string]$Config
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\..\packages\core\proctor.psm1') -Force
$settings = Read-ProctorSetting -Bound $PSBoundParameters -Config $Config -UseRecord
$arguments = @{
    Server = $settings.Server; Share = $settings.Share; UserPrefix = $settings.UserPrefix
    DeviceNumber = $settings.DeviceNumber; ExamTitle = $settings.ExamTitle; Language = $settings.Language
    ShareUser = $settings.ShareUser; Port = $settings.Port; ConsoleUrl = $settings.ConsoleUrl
    ConsoleToken = $settings.ConsoleToken; ConsoleFingerprint = $settings.ConsoleFingerprint
}
if ($ShareCredential) { $arguments.ShareCredential = $ShareCredential }
& (Join-Path $PSScriptRoot 'install.ps1') @arguments

Import-Module (Join-Path $PSScriptRoot '..\..\packages\core\proctor.psm1') -Force
Start-ScheduledTask -TaskName $settings.TaskName
Start-ScheduledTask -TaskName $settings.ServerTaskName
$deadline = (Get-Date).AddSeconds(60)
do {
    try {
        $state = Invoke-RestMethod -Uri "$($settings.KioskUrl)state?from=check" -TimeoutSec 2
        $sync = Get-ScheduledTask -TaskName $settings.TaskName -ErrorAction Stop
        $info = Get-ScheduledTaskInfo -TaskName $settings.TaskName -ErrorAction Stop
        if ($sync.State -ne 'Running' -and $info.LastRunTime.Year -ge 2000 -and $info.LastTaskResult -ne 267009 -and
            (-not $settings.ConsoleUrl -or $state.clockSource -eq 'console')) { break }
        Start-Sleep -Seconds 1
    }
    catch { Start-Sleep -Seconds 1 }
} while ((Get-Date) -lt $deadline)
& (Join-Path $PSScriptRoot 'check.ps1')
exit $LASTEXITCODE
