#Requires -RunAsAdministrator
# Reports whether an installed laptop is ready. With no arguments it checks
# against the settings install recorded. Exit 0: ready. Exit 1: something is
# wrong. Exit 2: nothing is wrong, but Windows has not restarted since install.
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
$info = Read-ProctorInstallInfo -DataDir $settings.DataDir
$restartPending = $false
if ($info -and $info.PSObject.Properties['installedAt']) {
    $bootedAt = [datetimeoffset](Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $restartPending = $bootedAt -lt [datetimeoffset]$info.installedAt
}
$failed = 0

function Test-ItemState {
    # AfterRestart marks what only a restart can make true.
    param([string]$Name, [scriptblock]$Check, [switch]$AfterRestart)
    try {
        & $Check
        Write-Output "PASS $Name"
    }
    catch {
        if ($AfterRestart -and $restartPending) {
            Write-Output "PENDING $Name - $($_.Exception.Message)"
        }
        else {
            $script:failed++
            Write-Output "FAIL $Name - $($_.Exception.Message)"
        }
    }
}

Test-ItemState 'student account' {
    $account = Get-LocalUser -Name $settings.UserName -ErrorAction Stop
    if (-not $account.Enabled) { throw 'Account is disabled.' }
    if ($account.PasswordExpires) { throw "Its password expires on $($account.PasswordExpires)." }
    if ($account.UserMayChangePassword) { throw 'The student may set a password.' }
}
Test-ItemState 'automatic sign-in' {
    $winlogon = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    if ($winlogon.AutoAdminLogon -ne '1' -or $winlogon.DefaultUserName -ne $settings.UserName) {
        throw "Windows does not sign in $($settings.UserName)."
    }
    if (Get-LogonNotice) { throw 'A logon notice stops the automatic sign-in.' }
}
foreach ($taskName in @($settings.TaskName, $settings.ServerTaskName)) {
    Test-ItemState "scheduled task $taskName" {
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
        if ($task.State -eq 'Disabled') { throw 'Task is disabled.' }
    }
    # A run that failed is a fault now; only a missing run can wait for the restart.
    $run = Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction SilentlyContinue
    $neverRan = $run -and $run.LastRunTime.Year -lt 2000
    Test-ItemState "last run of $taskName" -AfterRestart:$neverRan {
        $run = Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction Stop
        if ($taskName -eq $settings.TaskName -and $run.LastRunTime.Year -lt 2000) { throw 'Sync has not run.' }
        if ($run.LastRunTime.Year -ge 2000 -and $run.LastTaskResult -notin @(0, 267009)) {
            throw "Last result: $($run.LastTaskResult)."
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
$state = $null
Test-ItemState 'kiosk server' -AfterRestart {
    # from=check keeps this request from counting as the student's screen.
    $script:state = Invoke-RestMethod -Uri "$($settings.KioskUrl)state?from=check" -TimeoutSec 10
    if ($script:state.phase -notin @('waiting', 'open', 'closed', 'none')) { throw "Unhealthy phase: $($script:state.phase)." }
    if ($settings.ConsoleUrl -and $script:state.clockSource -ne 'console') { throw 'The console clock has not been received.' }
}
Test-ItemState 'student screen' -AfterRestart {
    if ($restartPending) { throw 'Not shown yet.' }
    if (-not $state.pageSeen) { throw 'The exam page has not loaded since Windows started. Look at the student screen.' }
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
if ($restartPending) {
    Write-Output 'RESTART NEEDED - restart the laptop, then run check.ps1 again.'
    exit 2
}
Write-Output 'READY'
exit 0
