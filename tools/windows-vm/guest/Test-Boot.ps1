#Requires -RunAsAdministrator
# Runs after the reboot that follows Install-BootCheck.ps1: the student must be
# signed in to a kiosk page that talks to the server, and the kiosk must come
# back after Edge ends.
$ErrorActionPreference = 'Stop'
$InformationPreference = 'Continue'
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
Import-Module (Join-Path $root 'packages\core\proctor.psm1') -Force

$userName = 'Alumno-01'
$port = 8471

function Get-StudentProcess {
    param([string]$Name)
    @(Get-CimInstance Win32_Process -Filter "Name='$Name'" | Where-Object {
            (Invoke-CimMethod -InputObject $_ -MethodName GetOwner -ErrorAction SilentlyContinue).User -eq $userName
        })
}

# Only a loaded page polls the server; an Edge error page holds no connection.
function Get-KioskPageProcess {
    $edge = Get-StudentProcess -Name 'msedge.exe'
    if (-not ($edge | Where-Object { $_.CommandLine -like '*--kiosk*' })) { return }
    $clients = @(Get-NetTCPConnection -RemoteAddress 127.0.0.1 -RemotePort $port -State Established -ErrorAction SilentlyContinue)
    if ($clients | Where-Object { $edge.ProcessId -contains $_.OwningProcess }) {
        $edge | Where-Object { $_.CommandLine -like '*--kiosk*' -and $_.CommandLine -notlike '*--type=*' }
    }
}

function Wait-KioskPage {
    param([string]$Message, [int[]]$NotProcessId = @())
    $deadline = (Get-Date).AddMinutes(5)
    do {
        $kiosk = @(Get-KioskPageProcess | Where-Object { $NotProcessId -notcontains $_.ProcessId })
        if ($kiosk) {
            Write-Information "  ok: $Message"
            return $kiosk
        }
        Start-Sleep -Seconds 3
    } while ((Get-Date) -lt $deadline)
    Get-StudentProcess -Name 'msedge.exe' | Select-Object ProcessId, CommandLine | Format-List | Out-String -Width 300 | Write-Information
    Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4624, 4625 } -MaxEvents 10 |
        Select-Object TimeCreated, Id, @{ n = 'User'; e = { $_.Properties[5].Value } } | Out-String | Write-Information
    throw "ASSERT FAILED: $Message"
}

# Starts the program directly: the Home lockdown disables cmd.exe for the student.
function Invoke-StudentCommand {
    param([string]$Program, [string]$Argument)
    $name = 'ProctorBootProbe'
    $action = New-ScheduledTaskAction -Execute $Program -Argument $Argument
    $principal = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\$userName" -LogonType Interactive
    Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Force | Out-Null
    try {
        $started = Get-Date
        Start-ScheduledTask -TaskName $name
        $deadline = $started.AddMinutes(2)
        do {
            Start-Sleep -Seconds 2
            $info = Get-ScheduledTaskInfo -TaskName $name
            $finished = $info.LastRunTime -ge $started.AddSeconds(-2) -and (Get-ScheduledTask -TaskName $name).State -ne 'Running'
        } while (-not $finished -and (Get-Date) -lt $deadline)
        if (-not $finished) { throw "ASSERT FAILED: the student command did not finish: $Program $Argument" }
        return $info.LastTaskResult
    }
    finally {
        Unregister-ScheduledTask -TaskName $name -Confirm:$false
    }
}

$first = Wait-KioskPage -Message 'the student is signed in and the kiosk page polls the server'

# The sync item fails here, because the boot check installs with no share.
$checkOutput = @(& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'apps\it\check.ps1'))
$checkOutput | ForEach-Object { Write-Information "  $_" }
foreach ($item in 'student account', 'automatic sign-in', 'kiosk server', 'student screen') {
    if ($checkOutput -notcontains "PASS $item") { throw "ASSERT FAILED: check.ps1 does not pass '$item' after the restart" }
}
if (@($checkOutput | Where-Object { $_ -like 'PENDING *' -or $_ -like 'RESTART NEEDED*' })) {
    throw 'ASSERT FAILED: check.ps1 still waits for a restart after one'
}
Write-Information '  ok: check.ps1 sees the student screen after the restart'

$lockdown = Get-LockdownMode -EditionId (Get-WindowsEditionId)
if ($lockdown -eq 'RegistryLockdown') {
    if (Get-StudentProcess -Name 'explorer.exe') { throw 'ASSERT FAILED: Explorer runs in the student session' }
    Write-Information '  ok: no Explorer in the student session'

    # The first command shows that the probe can write the student's registry.
    if ((Invoke-StudentCommand reg.exe 'add HKCU\Software\ProctorProbe /f') -ne 0) {
        throw 'ASSERT FAILED: the probe cannot write as the student'
    }
    $policy = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System'
    if ((Invoke-StudentCommand reg.exe "add $policy /v Shell /d explorer.exe /f") -eq 0) {
        throw 'ASSERT FAILED: the student can replace the kiosk shell'
    }
    Write-Information '  ok: the student cannot replace the kiosk shell'
}

$password = "-NoProfile -Command `"([adsi]'WinNT://$env:COMPUTERNAME/$userName,user').ChangePassword('', 'Pr0be-Passw0rd!')`""
# The first attempt shows that the probe can change a password the account allows.
Set-LocalUser -Name $userName -UserMayChangePassword $true
if ((Invoke-StudentCommand powershell.exe $password) -ne 0) { throw 'ASSERT FAILED: the probe cannot change the password' }
([adsi]"WinNT://$env:COMPUTERNAME/$userName,user").Invoke('SetPassword', '')
Set-LocalUser -Name $userName -UserMayChangePassword $false
if ((Invoke-StudentCommand powershell.exe $password) -eq 0) { throw 'ASSERT FAILED: the student can set a password' }
Write-Information '  ok: the student cannot set a password'

$first | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Wait-KioskPage -Message 'the kiosk page comes back after Edge ends' -NotProcessId $first.ProcessId | Out-Null
Write-Information 'Boot check passed'
