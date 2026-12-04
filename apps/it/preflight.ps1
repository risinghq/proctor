#Requires -RunAsAdministrator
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
$settings = Read-ProctorSetting -Bound $PSBoundParameters -Config $Config
$failed = 0
$credential = $ShareCredential
function Test-Requirement {
    param([string]$Name, [scriptblock]$Check)
    try { & $Check; Write-Output "PASS $Name" }
    catch { $script:failed++; Write-Output "FAIL $Name - $($_.Exception.Message)" }
}

Test-Requirement 'Microsoft Edge' {
    if (-not (Test-Path -LiteralPath (Get-EdgeInstallPath) -PathType Leaf)) { throw 'Edge is not installed.' }
}
Test-Requirement 'Windows edition' {
    $edition = Get-WindowsEditionId
    if (-not $edition) { throw 'Windows edition could not be determined.' }
    Write-Output "  $edition : $(Get-LockdownMode -EditionId $edition)"
}
Test-Requirement 'automatic sign-in' {
    if (Get-LogonNotice) { throw 'A logon notice is set, so Windows cannot sign the student in. Remove the "Interactive logon" message policy.' }
}
Test-Requirement 'kiosk port' {
    Get-KioskUrlPlan -Config $settings | Out-Null
}
Test-Requirement 'exam share' {
    if (-not $credential -and $settings.ShareUser) {
        $credential = Get-Credential -UserName $settings.ShareUser -Message 'Exam share credential'
        if (-not $credential) { throw 'No share credential was supplied.' }
    }
    $driveName = 'ProctorPreflight' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $drive = $null
    try {
        if ($credential) {
            $drive = New-PSDrive -Name $driveName -PSProvider FileSystem `
                -Root (Split-Path $settings.NetworkPath -Parent) -Credential $credential -ErrorAction Stop
            $devicePath = "${driveName}:\$($settings.DeviceFolder)"
        } else { $devicePath = $settings.NetworkPath }
        if (-not (Test-Path -LiteralPath $devicePath -PathType Container -ErrorAction Stop)) {
            throw "Device folder is not reachable: $devicePath"
        }
        Get-ChildItem -LiteralPath $devicePath -ErrorAction Stop | Out-Null
    }
    finally { if ($drive) { Remove-PSDrive -Name $driveName -Force } }
}
if ($settings.ConsoleUrl) {
    Test-Requirement 'console TLS connection' {
        $reply = Invoke-ConsoleRequest -Uri ($settings.ConsoleUrl + '/') -Fingerprint $settings.ConsoleFingerprint
        # The room page answers only the console PC; 403 is a laptop's normal reply.
        if ($reply.StatusCode -notin @(200, 403)) { throw "The console answered $($reply.StatusCode)." }
    }
}
if ($failed -gt 0) { exit 1 }
exit 0
