#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(Mandatory)][string[]]$DeviceNumber
)

$ErrorActionPreference = 'Stop'
if ($DeviceNumber.Count -eq 0 -or @($DeviceNumber | Where-Object { $_ -notmatch '^\d{2}$' }).Count -gt 0) {
    throw 'Device numbers must each have two digits.'
}
if (@($DeviceNumber | Select-Object -Unique).Count -ne $DeviceNumber.Count) { throw 'Device numbers must be unique.' }
$path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
$file = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
$file.Close()
try {
    $acl = New-Object System.Security.AccessControl.FileSecurity
    $acl.SetAccessRuleProtection($true, $false)
    $identities = @(([Security.Principal.WindowsIdentity]::GetCurrent()).User.Value, 'S-1-5-18', 'S-1-5-32-544') | Select-Object -Unique
    foreach ($identity in $identities) {
        $sid = New-Object Security.Principal.SecurityIdentifier($identity)
        $rule = New-Object Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', 'Allow')
        $acl.AddAccessRule($rule)
    }
    Set-Acl -LiteralPath $path -AclObject $acl
    $tokens = @{}
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        foreach ($device in $DeviceNumber) {
            $bytes = New-Object byte[] 32
            $rng.GetBytes($bytes)
            $tokens[$device] = [Convert]::ToBase64String($bytes)
        }
    }
    finally { $rng.Dispose() }
    $tokens | ConvertTo-Json | Set-Content -LiteralPath $path -Encoding UTF8
    Write-Output "Created device token file: $path"
}
catch {
    Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    throw
}
