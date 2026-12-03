#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)][guid]$VMId,
    [Parameter(Mandatory)][ValidateSet('Home', 'Pro', 'Enterprise')][string]$Edition,
    [Parameter(Mandatory)][string]$ResultsDirectory,
    [Parameter(Mandatory)][switch]$Disposable,
    [pscredential]$Credential,
    [ValidateRange(1, 120)][int]$TimeoutMinutes = 20
)

$ErrorActionPreference = 'Stop'
if (-not $Disposable) { throw 'The round trip changes Windows accounts and settings. Supply -Disposable for a disposable VM.' }
$vm = Get-VM -Id $VMId -ErrorAction Stop
if ($vm.State -ne 'Running') { throw "VM $VMId must be running with Windows setup complete." }
if (-not $Credential) { $Credential = Get-Credential -Message 'Administrator account inside the disposable test VM' }
if (-not $Credential) { throw 'A guest administrator credential is required.' }

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$runId = [guid]::NewGuid().ToString('N')
$results = Join-Path ([IO.Path]::GetFullPath($ResultsDirectory)) $runId
New-Item -ItemType Directory -Path $results -Force | Out-Null
$target = "C:\proctor-validation-$runId"
$session = $null
try {
    $session = New-PSSession -VMId $VMId -Credential $Credential -ErrorAction Stop
    $guest = Invoke-Command -Session $session -ScriptBlock {
        $os = Get-CimInstance Win32_OperatingSystem
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        @{
            caption = $os.Caption
            version = $os.Version
            edition = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID
            elevated = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        }
    }
    $guest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $results 'guest.json') -Encoding UTF8
    $matchesEdition = switch ($Edition) {
        'Home' { $guest.edition -match '^Core' }
        'Pro' { $guest.edition -match '^Professional' }
        'Enterprise' { $guest.edition -match '^Enterprise' }
    }
    if (-not $guest.elevated -or -not $matchesEdition) {
        throw "Expected elevated Windows $Edition; guest is $($guest.caption), edition $($guest.edition), elevated=$($guest.elevated)."
    }
    Invoke-Command -Session $session -ScriptBlock {
        $path = $using:target
        if (Test-Path -LiteralPath $path) { throw "Guest directory already exists: $path" }
        New-Item -ItemType Directory -Path $path | Out-Null
    }
    foreach ($item in @('apps', 'packages', 'tests')) {
        Copy-Item -LiteralPath (Join-Path $root $item) -Destination $target -ToSession $session -Recurse
    }
    $timeoutMilliseconds = $TimeoutMinutes * 60000
    $result = Invoke-Command -Session $session -ScriptBlock {
        $path = $using:target
        $timeout = $using:timeoutMilliseconds
        $arguments = "-NonInteractive -NoProfile -ExecutionPolicy Bypass -File `"$path\tests\RoundTrip.ps1`""
        $process = Start-Process powershell.exe -ArgumentList $arguments -PassThru -WindowStyle Hidden `
            -RedirectStandardOutput "$path\stdout.log" -RedirectStandardError "$path\stderr.log"
        $null = $process.Handle
        if (-not $process.WaitForExit($timeout)) {
            $process.Kill()
            return @{ exitCode = $null; timedOut = $true }
        }
        $process.Refresh()
        return @{ exitCode = $process.ExitCode; timedOut = $false }
    }
    $result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $results 'result.json') -Encoding UTF8
    foreach ($name in @('stdout.log', 'stderr.log')) {
        Copy-Item -FromSession $session -Path "$target\$name" -Destination $results -ErrorAction Continue
    }
    if ($result.timedOut -or $null -eq $result.exitCode -or $result.exitCode -ne 0) {
        throw "Round trip failed or timed out. Results: $results"
    }
    Write-Output "Round trip passed. Results: $results"
}
finally {
    if ($session) { Remove-PSSession $session }
}
