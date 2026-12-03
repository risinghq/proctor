param(
    [int]$Port = 8471,
    [string]$KioskDir = 'C:\Kiosk',
    [string]$DataDir = 'C:\ProgramData\proctor'
)

$ErrorActionPreference = 'Stop'

# Exam content lives in the data folder, restricted to SYSTEM and
# Administrators; the student-readable kiosk folder holds only page files.
$kioskPath = $KioskDir
$logsPath = Join-Path $kioskPath 'Logs'
$indexPath = Join-Path $kioskPath 'index.html'
$logFile = Join-Path $logsPath "server_$(Get-Date -Format 'yyyyMMdd').log"

Import-Module (Join-Path $PSScriptRoot 'proctor.psm1') -Force

function Write-ServerLog {
    param([string]$Level, [string]$Message)
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Add-Content -Path $logFile -Value "[$timestamp] [$Level] $Message"
}

function Send-Response {
    param(
        [Parameter(Mandatory)][System.Net.HttpListenerContext]$Context,
        [Parameter(Mandatory)][int]$StatusCode,
        [byte[]]$Bytes = @(),
        [string]$ContentType = 'text/plain; charset=utf-8'
    )
    $response = $Context.Response
    $response.StatusCode = $StatusCode
    $response.ContentType = $ContentType
    if ($Bytes.Length -gt 0) {
        $response.ContentLength64 = $Bytes.Length
        $response.OutputStream.Write($Bytes, 0, $Bytes.Length)
    }
    $response.OutputStream.Close()
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://127.0.0.1:$Port/")
$listener.Start()
Write-ServerLog 'INFO' "kiosk server listening on http://127.0.0.1:$Port/"

$script:pdfVersion = $null
$script:pdfVersionKey = $null
$script:lastBadJson = $null

# When install wrote console.json the server heartbeats to the proctor's
# console every 5 s on its own runspace, so a slow or dead console can never
# block a page request. The shared table carries the last computed clock
# offset back and the current phase and PDF version forward.
$script:beat = [hashtable]::Synchronized(@{ Offset = $null; Phase = 'none'; PdfVersion = $null; PublicationId = $null })
$heartbeat = $null
$heartbeatRunspace = $null
$consolePath = Join-Path $DataDir 'console.json'
if (Test-Path $consolePath) {
    try {
        $consoleSpec = Get-Content $consolePath -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        $consoleSpec = $null
        Write-ServerLog 'WARN' "console.json is malformed; heartbeats are off: $($_.Exception.Message)"
    }
    if ($consoleSpec.url) {
        try {
            $consoleUri = [uri]$consoleSpec.url
            if ($consoleUri.Scheme -ne 'https' -and ($consoleUri.Scheme -ne 'http' -or -not $consoleUri.IsLoopback)) {
                throw 'Remote console URLs must use HTTPS'
            }
        }
        catch {
            Write-ServerLog 'ERROR' "Console URL rejected: $($_.Exception.Message)"
            $consoleSpec.url = $null
        }
    }
    $consoleToken = Read-ConsoleToken -DataDir $DataDir
    if ($consoleSpec.url -and $consoleToken) {
        Write-ServerLog 'INFO' "heartbeats to console $($consoleSpec.url) as device $($consoleSpec.device)"
        $heartbeatRunspace = [runspacefactory]::CreateRunspace()
        $heartbeatRunspace.Open()
        $heartbeatRunspace.SessionStateProxy.SetVariable('beat', @{
            Url       = $consoleSpec.url.TrimEnd('/') + '/heartbeat'
            Token     = $consoleToken
            Fingerprint = [string]$consoleSpec.fingerprint
            Device    = [string]$consoleSpec.device
            MachineId = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Cryptography').MachineGuid
            BootTime  = [datetimeoffset](Get-CimInstance Win32_OperatingSystem).LastBootUpTime
            Lockdown  = Get-LockdownMode -EditionId (Get-WindowsEditionId)
            SyncTask  = [string]$consoleSpec.syncTask
            Shared    = $script:beat
            Module    = Join-Path $PSScriptRoot 'proctor.psm1'
            LogFile   = $logFile
        })
        $heartbeat = [powershell]::Create().AddScript({
            Import-Module $beat.Module -Force
            while ($true) {
                try {
                    $sentAt = [datetimeoffset]::Now
                    $syncStatus = 'unknown'
                    if ($beat.SyncTask) {
                        try {
                            $task = Get-ScheduledTask -TaskName $beat.SyncTask -ErrorAction Stop
                            $info = Get-ScheduledTaskInfo -TaskName $beat.SyncTask -ErrorAction Stop
                            $syncStatus = if ($task.State -eq 'Running' -or $info.LastTaskResult -eq 267009) { 'running' }
                                elseif ($info.LastRunTime.Year -lt 2000) { 'unknown' }
                                elseif ($info.LastTaskResult -eq 0) { 'ok' } else { 'error' }
                        } catch { $syncStatus = 'unknown' }
                    }
                    $body = @{
                        device       = $beat.Device
                        machineId    = $beat.MachineId
                        bootTime     = $beat.BootTime.ToUniversalTime().ToString('o')
                        phase        = $beat.Shared.Phase
                        pdfVersion   = $beat.Shared.PdfVersion
                        publicationId = $beat.Shared.PublicationId
                        lockdownMode = $beat.Lockdown
                        syncStatus   = $syncStatus
                        sentAt       = $sentAt.ToUniversalTime().ToString('o')
                    } | ConvertTo-Json -Compress
                    $answer = Invoke-ConsoleRequest -Method POST -Uri $beat.Url -Body $body `
                        -Token $beat.Token -Fingerprint $beat.Fingerprint -TimeoutSec 5
                    $receivedAt = [datetimeoffset]::Now
                    if ($answer.StatusCode -ne 200) { throw "the console answered $($answer.StatusCode)" }
                    $reply = $answer.Content | ConvertFrom-Json
                    $serverTime = [datetimeoffset]::Parse($reply.serverTime, [cultureinfo]::InvariantCulture)
                    $beat.Shared.Offset = Get-ConsoleClockOffset -SentAt $sentAt `
                        -ReceivedAt $receivedAt -ServerTime $serverTime
                }
                catch {
                    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
                    Add-Content -Path $beat.LogFile -Value "[$stamp] [WARN] console heartbeat failed: $($_.Exception.Message)" -ErrorAction SilentlyContinue
                }
                Start-Sleep -Seconds 5
            }
        })
        $heartbeat.Runspace = $heartbeatRunspace
        $heartbeat.BeginInvoke() | Out-Null
    }
    elseif ($consoleSpec.url) {
        Write-ServerLog 'WARN' 'console.json is set but console.cred is missing; heartbeats are off'
    }
}

function Get-KioskState {
    # $VersionDir is the one folder the request resolved from current.txt;
    # state and PDF come from that same version, so a sync swapping the
    # pointer can never mix a new PDF with an old schedule.
    param([string]$VersionDir)

    $raw = $null
    $examJsonPath = if ($VersionDir) { Join-Path $VersionDir 'exam.json' } else { $null }
    if ($examJsonPath -and (Test-Path $examJsonPath)) {
        $raw = Get-Content -Path $examJsonPath -Raw -Encoding UTF8
        # Get-Content returns $null for an empty file; an existing file must
        # never read as missing, or a blank schedule would expose the PDF.
        if ($null -eq $raw) { $raw = '' }
    }
    $state = Get-ExamState -Json $raw -Now (Get-ExamClock -LocalNow ([datetimeoffset]::Now) -Offset $script:beat.Offset)
    $script:beat.Phase = $state.Phase
    if ($state.Malformed -and $raw -ne $script:lastBadJson) {
        Write-ServerLog 'ERROR' 'exam.json is malformed; the exam is blocked until the schedule is fixed'
        $script:lastBadJson = $raw
    }

    # A version folder is complete before it is published and never modified
    # afterwards, so its name alone is a valid cache key for the hash.
    $pdfPath = if ($VersionDir) { Join-Path $VersionDir 'Exam.pdf' } else { $null }
    if ($pdfPath -and (Test-Path $pdfPath)) {
        if ($VersionDir -ne $script:pdfVersionKey) {
            $script:pdfVersionKey = $VersionDir
            $script:pdfVersion = (Get-FileHash -Path $pdfPath -Algorithm SHA256).Hash
        }
    }
    else {
        $script:pdfVersion = $null
        $script:pdfVersionKey = $null
    }
    $script:beat.PdfVersion = $script:pdfVersion
    $publicationPath = if ($VersionDir) { Join-Path $VersionDir 'publication.txt' } else { $null }
    $script:beat.PublicationId = if ($publicationPath -and (Test-Path $publicationPath)) {
        (Get-Content $publicationPath -Raw).Trim()
    } else { $null }
    return $state
}

try {
while ($listener.IsListening) {
    $context = $listener.GetContext()
    try {
        $path = $context.Request.Url.AbsolutePath
        if ($path -eq '/' -or $path -eq '/index.html') {
            Send-Response -Context $context -StatusCode 200 `
                -Bytes ([System.IO.File]::ReadAllBytes($indexPath)) `
                -ContentType 'text/html; charset=utf-8'
        }
        elseif ($path -eq '/state') {
            $state = Get-KioskState -VersionDir (Resolve-ExamVersion -DataDir $DataDir)
            $json = @{
                phase            = $state.Phase
                title            = $state.Title
                secondsUntilOpen = $state.SecondsUntilOpen
                secondsLeft      = $state.SecondsLeft
                pdfVersion       = $script:pdfVersion
                clockSource      = if ($null -ne $script:beat.Offset) { 'console' } else { 'local' }
            } | ConvertTo-Json -Compress
            Send-Response -Context $context -StatusCode 200 `
                -Bytes ([System.Text.Encoding]::UTF8.GetBytes($json)) `
                -ContentType 'application/json; charset=utf-8'
        }
        elseif ($path -eq '/exam.pdf') {
            $versionDir = Resolve-ExamVersion -DataDir $DataDir
            $state = Get-KioskState -VersionDir $versionDir
            $pdfPath = if ($versionDir) { Join-Path $versionDir 'Exam.pdf' } else { $null }
            if ((Test-ExamPdfServable -Phase $state.Phase) -and $pdfPath -and (Test-Path $pdfPath)) {
                Send-Response -Context $context -StatusCode 200 `
                    -Bytes ([System.IO.File]::ReadAllBytes($pdfPath)) `
                    -ContentType 'application/pdf'
            }
            else {
                Send-Response -Context $context -StatusCode 404
            }
        }
        else {
            Send-Response -Context $context -StatusCode 404
        }
    }
    catch {
        Write-ServerLog 'ERROR' "request failed: $($_.Exception.Message)"
        try {
            Send-Response -Context $context -StatusCode 500
        }
        catch {
            Write-ServerLog 'ERROR' "could not send the error response: $($_.Exception.Message)"
        }
    }
}
}
finally {
    if ($heartbeat) {
        $heartbeat.Stop()
        $heartbeat.Dispose()
    }
    if ($heartbeatRunspace) {
        $heartbeatRunspace.Close()
        $heartbeatRunspace.Dispose()
    }
}
