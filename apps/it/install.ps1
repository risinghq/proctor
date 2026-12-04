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
$InformationPreference = 'Continue'

Import-Module (Join-Path $PSScriptRoot '..\..\packages\core\proctor.psm1') -Force

$proctor = Read-ProctorSetting -Bound $PSBoundParameters -Config $Config

$credential = $ShareCredential
$credPath = Join-Path $proctor.DataDir 'share.cred'
if ($null -eq $credential -and $proctor.ShareUser -and -not (Test-Path $credPath)) {
    try {
        $password = Read-Host "Password for share account $($proctor.ShareUser)" -AsSecureString
    }
    catch {
        throw "Cannot prompt for the share password in a non-interactive session; pass -ShareCredential or pre-seed $credPath"
    }
    if ($password.Length -eq 0) {
        throw "Empty password for share account $($proctor.ShareUser)"
    }
    $credential = New-Object System.Management.Automation.PSCredential -ArgumentList $proctor.ShareUser, $password
}

$editionId = Get-WindowsEditionId
$lockdownMode = Get-LockdownMode -EditionId $editionId

Write-Information 'proctor'
Write-Information "  User:      $($proctor.UserName)"
Write-Information "  Exam:      $($proctor.ExamTitle)"
Write-Information "  Share:     $($proctor.NetworkPath)"
Write-Information "  Kiosk URL: $($proctor.KioskUrl)"
Write-Information "  Edition:   $editionId"
Write-Information "  Lockdown:  $lockdownMode"
if ($proctor.ConsoleUrl) {
    Write-Information "  Console:   $($proctor.ConsoleUrl)"
}
Write-Information ''

$urlAclPlan = Get-KioskUrlPlan -Config $proctor

Write-Information 'Creating kiosk folder...'
New-KioskFolder -Path $proctor.KioskDir

Write-Information 'Creating student account...'
$sid = Set-StudentAccount -UserName $proctor.UserName

Write-Information 'Creating user profile...'
$profilePath = New-LocalProfile -Sid $sid -UserName $proctor.UserName
Write-Information "  Profile: $profilePath"

Set-KioskAcl -Path $proctor.KioskDir -UserName $proctor.UserName

if ($credential) {
    Write-Information 'Storing share credential...'
    Install-ShareCredential -Credential $credential -DataDir $proctor.DataDir
}
elseif ($proctor.ShareUser) {
    Write-Information 'Share credential already stored'
}

if ($proctor.ConsoleUrl) {
    Write-Information 'Storing console settings...'
    @{ device = $proctor.DeviceNumber; url = $proctor.ConsoleUrl; fingerprint = $proctor.ConsoleFingerprint } |
        ConvertTo-Json |
        Set-Content -Path (Join-Path $proctor.DataDir 'console.json') -Encoding UTF8
    Install-ConsoleToken -Token $proctor.ConsoleToken -DataDir $proctor.DataDir
}
else {
    # A reinstall without console keys must drop a previous install's files,
    # or the server keeps heartbeating to the console it no longer has.
    Remove-Item -Path (Join-Path $proctor.DataDir 'console.json'), `
        (Join-Path $proctor.DataDir 'console.cred') -Force -ErrorAction SilentlyContinue
}

Write-Information 'Setting auto-logon...'
Set-AutoLogon -UserName $proctor.UserName

Write-Information 'Enabling task scheduler history...'
Enable-TaskHistory

$hive = Mount-UserHive -Sid $sid
try {
    Write-Information 'Setting Edge policies...'
    Set-EdgePolicy -HiveRoot $hive.Root -KioskUrl $proctor.KioskUrl

    if ($lockdownMode -eq 'RegistryLockdown') {
        Write-Information 'Setting shell restrictions and the kiosk shell...'
        Set-ExplorerRestriction -HiveRoot $hive.Root
        Set-KioskShell -HiveRoot $hive.Root -CommandLine (Get-KioskCommandLine -Config $proctor)
        Set-AccessibilityHotkey -HiveRoot $hive.Root -Enabled $false
    }
}
finally {
    Dismount-UserHive -Hive $hive
}

if ($lockdownMode -eq 'AssignedAccess') {
    Write-Information 'Configuring Assigned Access kiosk...'
    Set-AssignedAccessKiosk -Config $proctor -HelperPath (Join-Path $PSScriptRoot '..\laptop\src\assigned-access.ps1')
}

Write-Information 'Setting firewall rules...'
Set-FirewallLockdown -Sid $sid -BlockRuleName $proctor.BlockRuleName

Write-Information 'Writing kiosk files...'
Install-KioskFile -Config $proctor -SourceRoot (Join-Path $PSScriptRoot '..\..')

Write-Information 'Reserving the kiosk URL...'
$urlAclCreated = Add-KioskUrlAcl -Prefix $proctor.KioskUrl -Plan $urlAclPlan

Write-Information 'Writing install metadata...'
$urlAclSddl = if ($urlAclCreated) { Get-ProctorUrlAclSddl } else { $false }
Save-ProctorInstallInfo -Config $proctor -UrlAclCreated $urlAclCreated -UrlAclSddl $urlAclSddl

Write-Information 'Registering sync task...'
Register-SyncTask -TaskName $proctor.TaskName -ScriptPath "$($proctor.KioskDir)\sync-exam.ps1"

Write-Information 'Registering the kiosk server task...'
Register-ServerTask -TaskName $proctor.ServerTaskName -ScriptPath "$($proctor.KioskDir)\server.ps1" -Port $proctor.Port

Write-Information ''
Write-Information 'Install complete. Restart the laptop to start the exam kiosk.'
