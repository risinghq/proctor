#Requires -RunAsAdministrator
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Config)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\..\packages\core\proctor.psm1') -Force
$settings = Resolve-ProctorConfig -File (Read-ProctorConfigFile -Path $Config)
$failed = 0

function Test-ItemState {
    param([string]$Name, [scriptblock]$Check)
    try {
        & $Check
        Write-Output "PASS $Name"
    }
    catch {
        $script:failed++
        Write-Output "FAIL $Name - $($_.Exception.Message)"
    }
}

Test-ItemState 'student account' {
    if (-not (Get-LocalUser -Name $settings.UserName -ErrorAction Stop).Enabled) { throw 'Account is disabled.' }
}
foreach ($taskName in @($settings.TaskName, $settings.ServerTaskName)) {
    Test-ItemState "scheduled task $taskName" {
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
        if ($task.State -eq 'Disabled') { throw 'Task is disabled.' }
        $info = Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction Stop
        if ($taskName -eq $settings.TaskName -and $info.LastRunTime.Year -lt 2000) { throw 'Sync has not run.' }
        if ($info.LastRunTime.Year -ge 2000 -and $info.LastTaskResult -notin @(0, 267009)) {
            throw "Last result: $($info.LastTaskResult)."
        }
    }
}
Test-ItemState 'student firewall rule' {
    $rule = Get-NetFirewallRule -DisplayName $settings.BlockRuleName -ErrorAction Stop
    $rule = @($rule | Where-Object { $_.Enabled -eq 'True' -and $_.Action -eq 'Block' -and $_.Direction -eq 'Outbound' })
    if ($rule.Count -ne 1) { throw 'Expected one enabled outbound block rule.' }
    $sid = (Get-LocalUser -Name $settings.UserName -ErrorAction Stop).SID.Value
    $filter = $rule[0] | Get-NetFirewallSecurityFilter
    if ($filter.LocalUser -notmatch [regex]::Escape($sid)) { throw 'The rule does not target the student account.' }
}
Test-ItemState 'kiosk files' {
    foreach ($name in 'index.html', 'server.ps1', 'shell.ps1', 'sync-exam.ps1', 'proctor.psm1') {
        if (-not (Test-Path -LiteralPath (Join-Path $settings.KioskDir $name) -PathType Leaf)) { throw "Missing $name." }
    }
}
Test-ItemState 'kiosk server' {
    $response = Invoke-RestMethod -Uri "$($settings.KioskUrl)state" -TimeoutSec 10
    if ($response.phase -notin @('waiting', 'open', 'closed', 'none')) { throw "Unhealthy phase: $($response.phase)." }
    if ($settings.ConsoleUrl -and $response.clockSource -ne 'console') { throw 'The console clock has not been received.' }
}
if ($settings.ConsoleUrl) {
    Test-ItemState 'console settings' {
        $path = Join-Path $settings.DataDir 'console.json'
        $stored = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        if ($stored.url.TrimEnd('/') -ne $settings.ConsoleUrl -or $stored.device -ne $settings.DeviceNumber) {
            throw 'Installed console settings differ from the config.'
        }
        if ([string]$stored.fingerprint -ne [string]$settings.ConsoleFingerprint) {
            throw 'The installed console fingerprint differs from the config.'
        }
        if ((Read-ConsoleToken -DataDir $settings.DataDir) -cne $settings.ConsoleToken) {
            throw 'The installed console credential differs from the config.'
        }
    }
    Test-ItemState 'console connection' {
        $reply = Invoke-ConsoleRequest -Uri ($settings.ConsoleUrl + '/') -Fingerprint $settings.ConsoleFingerprint
        # The room page answers only the console PC; 403 is a laptop's normal reply.
        if ($reply.StatusCode -notin @(200, 403)) { throw "The console answered $($reply.StatusCode)." }
    }
}
if ($failed -gt 0) { exit 1 }
exit 0
