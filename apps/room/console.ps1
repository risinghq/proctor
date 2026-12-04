#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [int]$Port = 8480,
    [Parameter(Mandatory)]
    [string]$TokensFile,
    [int]$ClockSkewSeconds = 0,
    [string]$SharePath,
    [int]$TlsPort = 8481,
    [string]$CertificateThumbprint,
    [ValidateSet('es', 'en')]
    [string]$Language = 'es'
)

$ErrorActionPreference = 'Stop'
$InformationPreference = 'Continue'

Import-Module (Join-Path $PSScriptRoot '..\..\packages\core\proctor.psm1') -Force
. (Join-Path $PSScriptRoot 'publications.ps1')
. (Join-Path $PSScriptRoot 'page.ps1')

$tokenData = Get-Content -LiteralPath $TokensFile -Raw -ErrorAction Stop | ConvertFrom-Json
$deviceTokens = @{}
foreach ($property in $tokenData.PSObject.Properties) {
    if ($property.Name -notmatch '^[0-9]{2}$' -or $property.Value -isnot [string] -or
        [string]::IsNullOrWhiteSpace($property.Value)) { throw 'Invalid device token file.' }
    if ($deviceTokens.Values -ccontains $property.Value) { throw 'Device tokens must be unique.' }
    $deviceTokens[$property.Name] = $property.Value
}
if ($deviceTokens.Count -eq 0) { throw 'The device token file is empty.' }

function Send-ConsoleResponse {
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

function Test-ConsoleLocal {
    param([Parameter(Mandatory)][System.Net.HttpListenerContext]$Context)
    return $Context.Request.IsLocal -and $Context.Request.Url.Host -in @('localhost', '127.0.0.1', '::1')
}

function Test-ConsoleAction {
    # A change to the share needs the console's own page: a local request from
    # the same origin that carries this run's session key.
    param([Parameter(Mandatory)][System.Net.HttpListenerContext]$Context)
    return (Test-ConsoleLocal -Context $Context) -and
        $Context.Request.Headers['Origin'] -ceq $Context.Request.Url.GetLeftPart([System.UriPartial]::Authority) -and
        $Context.Request.Headers['X-Proctor-Session'] -ceq $sessionKey
}

function Send-ConsoleText {
    param(
        [Parameter(Mandatory)][System.Net.HttpListenerContext]$Context,
        [Parameter(Mandatory)][int]$StatusCode,
        [Parameter(Mandatory)][string]$Text,
        [string]$ContentType = 'text/plain; charset=utf-8'
    )
    Send-ConsoleResponse -Context $Context -StatusCode $StatusCode `
        -Bytes ([Text.Encoding]::UTF8.GetBytes($Text)) -ContentType $ContentType
}

function Sync-ExpectedVersion {
    # Reads what the share now publishes. A failure keeps the last answer and
    # marks it unknown.
    try {
        $script:expectedVersions = Get-RoomPublication -SharePath $SharePath -Devices @($deviceTokens.Keys)
        $script:publicationUnknown = $false
    }
    catch {
        $script:publicationUnknown = $true
        throw
    }
}

function Get-RoomRow {
    # Every registered device with its flags. Runs on each heartbeat as well as
    # for the page, so a flag keeps its start time while no page is open.
    $now = [datetimeoffset]::UtcNow
    $rows = @(Get-ConsoleDeviceRow -Devices $devices -Now $now)
    foreach ($device in $deviceTokens.Keys) {
        if (-not $devices.ContainsKey($device)) {
            $rows += [pscustomobject]@{ device = $device; lastSeen = $null; phase = $null
                pdfVersion = $null; publicationId = $null; lockdownMode = $null; machineId = $null; clockOffset = 0
                flags = @('offline') }
        }
    }
    foreach ($row in $rows) {
        $expected = $expectedVersions[$row.device]
        if ($publicationUnknown) { $row.flags = @($row.flags) + 'publication-unknown' }
        if ($expected) {
            $row.flags = @($row.flags | Where-Object { $_ -ne 'wrong-version' })
            if ($row.publicationId -ne $expected) {
                $row.flags = @($row.flags) + 'publication-pending'
            }
        }
        if ($row.phase -eq 'error') { $row.flags = @($row.flags) + 'schedule-error' }
    }
    Add-ConsoleFlagSince -Rows $rows -Seen $flagSeen -Now $now
    return $rows | Sort-Object device
}

$sessionKey = [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
$page = Get-ConsolePage -Language $Language -SessionKey $sessionKey

function Get-ConsoleCertificate {
    # Laptops pin this certificate, so it is created once and reused. Replacing it
    # means giving every laptop the new fingerprint.
    $name = 'proctor console'
    $existing = Get-ChildItem Cert:\LocalMachine\My |
        Where-Object { $_.FriendlyName -eq $name -and $_.HasPrivateKey } |
        Sort-Object NotBefore -Descending | Select-Object -First 1
    if ($existing) { return $existing }
    New-SelfSignedCertificate -Subject "CN=$name" -DnsName $env:COMPUTERNAME, 'localhost' -FriendlyName $name `
        -CertStoreLocation Cert:\LocalMachine\My -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddYears(10)
}

$prefix = "http://+:$Port/"
$ruleName = "ProctorConsole-$Port"
$sessionRuleName = "$ruleName-$PID"

# The console is session-scoped: it reserves the URL prefix for the current
# user and opens the port on Private networks, then puts both back on exit.
# A prefix or firewall rule someone else already owns is left alone. Every
# piece of that state is created inside the try so a failed start still runs
# the rollback for whatever did get created.
$devices = @{}
$expectedVersions = @{}
$publicationUnknown = $false
$flagSeen = @{}
if ($SharePath) {
    try { Sync-ExpectedVersion }
    catch { Write-Warning $_.Exception.Message }
}
$listener = $null
$listenerStarted = $false
$createdAcl = $false
$createdTlsRule = $null
$createdTlsAcl = $false
$createdTlsBinding = $false
$tlsPrefix = "https://+:$TlsPort/"
$tlsAddress = "0.0.0.0:$TlsPort"
$appId = '{5f6d3d94-b7af-4499-b19d-b3c0959fc7ac}'
try {
    if ($TlsPort -eq $Port) { throw 'The TLS port must differ from the room page port.' }
    # Checked before anything below replaces state a running console would own.
    if (Get-NetTCPConnection -State Listen -LocalPort $TlsPort -ErrorAction SilentlyContinue) {
        throw "The TLS port is in use: $TlsPort"
    }
    if ($CertificateThumbprint) {
        if ($CertificateThumbprint -notmatch '^[a-fA-F0-9]{40}$') { throw 'Invalid certificate thumbprint.' }
        $certificate = Get-Item "Cert:\LocalMachine\My\$CertificateThumbprint" -ErrorAction Stop
        if (-not $certificate.HasPrivateKey) { throw 'The TLS certificate needs a private key.' }
    }
    else { $certificate = Get-ConsoleCertificate }
    # A console that was killed leaves its reservation and binding behind. Both
    # are recognised as the console's own and replaced; anyone else's stop the start.
    $sid = ([System.Security.Principal.WindowsIdentity]::GetCurrent()).User.Value
    $sddl = "D:(A;;GX;;;$sid)"
    $reservation = Get-UrlAclReservation -Prefix $tlsPrefix
    if ($reservation -and $reservation.Sddl -ne $sddl) { throw "The TLS URL is already reserved: $tlsPrefix" }
    if (-not $reservation) {
        & netsh.exe http add urlacl "url=$tlsPrefix" "sddl=$sddl" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not reserve $tlsPrefix" }
    }
    $createdTlsAcl = $true
    if ((& netsh.exe http show sslcert "ipport=$tlsAddress" | Out-String) -match $appId) {
        & netsh.exe http delete sslcert "ipport=$tlsAddress" | Out-Null
    }
    & netsh.exe http add sslcert "ipport=$tlsAddress" "certhash=$($certificate.Thumbprint)" "appid=$appId" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not bind the TLS certificate to $tlsAddress" }
    $createdTlsBinding = $true
    $createdTlsRule = New-NetFirewallRule -DisplayName "$sessionRuleName-TLS" -Direction Inbound -Action Allow `
        -Protocol TCP -LocalPort $TlsPort -Profile Private
    if (-not (Get-UrlAclReservation -Prefix $prefix)) {
        $sid = ([System.Security.Principal.WindowsIdentity]::GetCurrent()).User.Value
        & netsh.exe http add urlacl "url=$prefix" "sddl=D:(A;;GX;;;$sid)" | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "netsh could not reserve $prefix for the current user"
        }
        $createdAcl = $true
    }

    $listener = New-Object System.Net.HttpListener
    $listener.Prefixes.Add($prefix)
    $listener.Prefixes.Add($tlsPrefix)
    $listener.Start()
    $listenerStarted = $true
    Write-Information "console listening on $prefix (devices page: http://localhost:$Port/)"
    Write-Information "consoleUrl: https://$($env:COMPUTERNAME):$TlsPort"
    Write-Information "consoleFingerprint: $(Get-CertificateFingerprint -Certificate $certificate)"

    while ($listener.IsListening) {
        $context = $listener.GetContext()
        try {
            $method = $context.Request.HttpMethod
            $path = $context.Request.Url.AbsolutePath
            if ($method -eq 'POST' -and $path -eq '/heartbeat') {
                if (-not $context.Request.IsSecureConnection -and -not $context.Request.IsLocal) {
                    Send-ConsoleResponse -Context $context -StatusCode 403
                    continue
                }
                if ($context.Request.ContentLength64 -lt 1 -or $context.Request.ContentLength64 -gt 16384) {
                    Send-ConsoleResponse -Context $context -StatusCode 400
                    continue
                }
                $reader = New-Object System.IO.StreamReader -ArgumentList $context.Request.InputStream, $context.Request.ContentEncoding
                $bodyText = $reader.ReadToEnd()
                $reader.Close()
                try {
                    $beat = Read-ConsoleHeartbeat -Json $bodyText
                }
                catch {
                    Send-ConsoleResponse -Context $context -StatusCode 400 `
                        -Bytes ([System.Text.Encoding]::UTF8.GetBytes($_.Exception.Message))
                    continue
                }
                $deviceToken = $deviceTokens[$beat.Device]
                if (-not $deviceToken -or -not (Test-ConsoleAuthorization -Header $context.Request.Headers['Authorization'] -Token $deviceToken)) {
                    Send-ConsoleResponse -Context $context -StatusCode 401
                    continue
                }
                $now = [datetimeoffset]::UtcNow
                $entry = $devices[$beat.Device]
                if ($null -eq $entry) {
                    $entry = @{ RecentMachineIds = @{} }
                    $devices[$beat.Device] = $entry
                }
                if ($entry.BootTime -and $entry.BootTime -ne $beat.BootTime) {
                    $entry.RebootedAt = $now
                }
                $entry.BootTime = $beat.BootTime
                $entry.MachineId = $beat.MachineId
                $entry.Phase = $beat.Phase
                $entry.PdfVersion = $beat.PdfVersion
                $entry.PublicationId = $beat.PublicationId
                $entry.SyncStatus = $beat.SyncStatus
                $entry.LockdownMode = $beat.LockdownMode
                $entry.PageSilentSeconds = $beat.PageSilentSeconds
                $entry.LastSeen = $now
                $entry.ClockOffset = $now - $beat.SentAt
                $entry.RecentMachineIds[$beat.MachineId] = $now
                $null = Get-RoomRow
                $serverTime = $now.AddSeconds($ClockSkewSeconds)
                $reply = @{ serverTime = $serverTime.ToString('o') } | ConvertTo-Json -Compress
                Send-ConsoleResponse -Context $context -StatusCode 200 `
                    -Bytes ([System.Text.Encoding]::UTF8.GetBytes($reply)) `
                    -ContentType 'application/json; charset=utf-8'
            }
            elseif ($method -eq 'POST' -and $path -in @('/recover', '/publish', '/reschedule') -and
                -not (Test-ConsoleAction -Context $context)) {
                Send-ConsoleResponse -Context $context -StatusCode 403
            }
            elseif ($method -eq 'POST' -and $path -eq '/recover') {
                try {
                    Sync-ExpectedVersion
                    Send-ConsoleText -Context $context -StatusCode 200 -Text 'Share checked.'
                }
                catch { Send-ConsoleText -Context $context -StatusCode 400 -Text $_.Exception.Message }
            }
            elseif ($method -eq 'POST' -and $path -eq '/reschedule') {
                if (-not $SharePath -or $context.Request.ContentLength64 -lt 1 -or
                    $context.Request.ContentLength64 -gt 1024) {
                    Send-ConsoleText -Context $context -StatusCode 400 -Text 'Set -SharePath and name a publication.'
                    continue
                }
                try {
                    $reader = New-Object IO.StreamReader -ArgumentList $context.Request.InputStream, $context.Request.ContentEncoding
                    try { $request = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Close() }
                    # The laptops run on this clock, so "now" is read from it too.
                    $result = Publish-RoomSchedule -SharePath $SharePath -Devices @($deviceTokens.Keys) -Id $request.id `
                        -Action $request.action -Now ([datetimeoffset]::Now.AddSeconds($ClockSkewSeconds))
                    Sync-ExpectedVersion
                    Send-ConsoleText -Context $context -StatusCode 200 -Text ($result -join "`n")
                }
                catch {
                    $failure = $_.Exception.Message
                    try { Sync-ExpectedVersion } catch { Write-Warning $_.Exception.Message }
                    Send-ConsoleText -Context $context -StatusCode 400 -Text $failure
                }
            }
            elseif ($method -eq 'POST' -and $path -eq '/publish') {
                if (-not $SharePath -or $context.Request.ContentLength64 -lt 1 -or
                    $context.Request.ContentLength64 -gt 30000000) {
                    Send-ConsoleResponse -Context $context -StatusCode 400 `
                        -Bytes ([Text.Encoding]::UTF8.GetBytes('Set -SharePath and select a PDF under 20 MB.'))
                    continue
                }
                $temporaryPdf = Join-Path ([IO.Path]::GetTempPath()) ("proctor-$([guid]::NewGuid().ToString('N')).pdf")
                try {
                    $reader = New-Object IO.StreamReader -ArgumentList $context.Request.InputStream, $context.Request.ContentEncoding
                    try { $publication = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Close() }
                    foreach ($folder in $publication.folders) {
                        if ($folder -notmatch '^(Device|Dispositivo) ([0-9]{2})$' -or
                            -not $deviceTokens.ContainsKey($Matches[2])) {
                            throw "Device folder is not registered: $folder"
                        }
                    }
                    [IO.File]::WriteAllBytes($temporaryPdf, [Convert]::FromBase64String($publication.pdf))
                    $result = & (Join-Path $PSScriptRoot 'publish.ps1') -Pdf $temporaryPdf -SharePath $SharePath `
                        -DeviceFolder $publication.folders -Title $publication.title `
                        -OpensAt ([datetimeoffset]::Parse($publication.opensAt)) `
                        -ClosesAt ([datetimeoffset]::Parse($publication.closesAt))
                    Sync-ExpectedVersion
                    Send-ConsoleText -Context $context -StatusCode 200 -Text ($result -join "`n")
                }
                catch {
                    $failure = $_.Exception.Message
                    try { Sync-ExpectedVersion } catch { Write-Warning $_.Exception.Message }
                    Send-ConsoleText -Context $context -StatusCode 400 -Text $failure
                }
                finally { Remove-Item -LiteralPath $temporaryPdf -Force -ErrorAction SilentlyContinue }
            }
            elseif ($method -eq 'GET' -and $path -in @('/devices', '/publication') -and
                -not (Test-ConsoleLocal -Context $context)) {
                Send-ConsoleResponse -Context $context -StatusCode 403
            }
            elseif ($method -eq 'GET' -and $path -eq '/devices') {
                $json = ConvertTo-Json -InputObject @(Get-RoomRow) -Depth 4 -Compress
                if (-not $json) { $json = '[]' }
                Send-ConsoleText -Context $context -StatusCode 200 -Text $json -ContentType 'application/json; charset=utf-8'
            }
            elseif ($method -eq 'GET' -and $path -eq '/publication') {
                try {
                    $exams = @()
                    $folders = @()
                    if ($SharePath) {
                        Sync-ExpectedVersion
                        $exams = @(Get-RoomExam -SharePath $SharePath -Publications $expectedVersions)
                        # The list only fills the form, so a doubled folder must not hide the exams.
                        try { $folders = @((Get-RoomFolder -SharePath $SharePath -Devices @($deviceTokens.Keys)).Values | Sort-Object) }
                        catch { Write-Warning $_.Exception.Message }
                    }
                    $json = ConvertTo-Json -InputObject @{ exams = $exams; folders = $folders } -Depth 4 -Compress
                    Send-ConsoleText -Context $context -StatusCode 200 -Text $json -ContentType 'application/json; charset=utf-8'
                }
                catch { Send-ConsoleText -Context $context -StatusCode 400 -Text $_.Exception.Message }
            }
            elseif ($method -eq 'GET' -and $page.ContainsKey($path)) {
                if (-not (Test-ConsoleLocal -Context $context)) {
                    Send-ConsoleResponse -Context $context -StatusCode 403
                    continue
                }
                Send-ConsoleResponse -Context $context -StatusCode 200 -Bytes $page[$path].Bytes `
                    -ContentType $page[$path].ContentType
            }
            else {
                Send-ConsoleResponse -Context $context -StatusCode 404
            }
        }
        catch {
            try {
                Send-ConsoleResponse -Context $context -StatusCode 500
            }
            catch {
                Write-Warning "could not send the error response: $($_.Exception.Message)"
            }
        }
    }
}
finally {
    if ($listenerStarted) {
        $listener.Stop()
        $listener.Close()
    }
    if ($createdTlsBinding) { & netsh.exe http delete sslcert "ipport=$tlsAddress" | Out-Null }
    if ($createdTlsAcl) { & netsh.exe http delete urlacl "url=$tlsPrefix" | Out-Null }
    if ($createdTlsRule) { Remove-NetFirewallRule -Name $createdTlsRule.Name }
    if ($createdAcl) {
        & netsh.exe http delete urlacl "url=$prefix" | Out-Null
    }
}
