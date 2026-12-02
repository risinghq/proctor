#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Config,
    [pscredential]$ShareCredential
)

$ErrorActionPreference = 'Stop'
$arguments = @{ Config = $Config }
if ($ShareCredential) { $arguments.ShareCredential = $ShareCredential }
& (Join-Path $PSScriptRoot 'install.ps1') @arguments
Import-Module (Join-Path $PSScriptRoot '..\..\packages\core\proctor.psm1') -Force
$settings = Resolve-ProctorConfig -File (Read-ProctorConfigFile -Path $Config)
Start-ScheduledTask -TaskName $settings.TaskName
Start-ScheduledTask -TaskName $settings.ServerTaskName
$deadline = (Get-Date).AddSeconds(60)
do {
    try {
        $state = Invoke-RestMethod -Uri "$($settings.KioskUrl)state" -TimeoutSec 2
        $sync = Get-ScheduledTask -TaskName $settings.TaskName -ErrorAction Stop
        $info = Get-ScheduledTaskInfo -TaskName $settings.TaskName -ErrorAction Stop
        if ($sync.State -ne 'Running' -and $info.LastRunTime.Year -ge 2000 -and $info.LastTaskResult -ne 267009 -and
            (-not $settings.ConsoleUrl -or $state.clockSource -eq 'console')) { break }
        Start-Sleep -Seconds 1
    }
    catch { Start-Sleep -Seconds 1 }
} while ((Get-Date) -lt $deadline)
& (Join-Path $PSScriptRoot 'check.ps1') -Config $Config
exit $LASTEXITCODE
