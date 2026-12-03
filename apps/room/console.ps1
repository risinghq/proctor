#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [int]$Port = 8480,
    [Parameter(Mandatory)]
    [string]$TokensFile,
    [int]$ClockSkewSeconds = 0,
    [string]$SharePath,
    [int]$TlsPort = 8481,
    [string]$CertificateThumbprint
)

$ErrorActionPreference = 'Stop'
$InformationPreference = 'Continue'

Import-Module (Join-Path $PSScriptRoot '..\..\packages\core\proctor.psm1') -Force
. (Join-Path $PSScriptRoot 'publications.ps1')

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

$page = @'
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>proctor console</title>
    <style>
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body {
            font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif;
            background: #f5f5f5;
            color: #1a1a1a;
            padding: 2rem;
        }
        h1 { font-size: 1.4rem; font-weight: 700; margin-bottom: 1rem; }
        table {
            width: 100%;
            border-collapse: collapse;
            background: #fff;
            border: 1px solid rgba(0, 0, 0, 0.1);
            border-radius: 6px;
            overflow: hidden;
        }
        th, td {
            text-align: left;
            padding: 8px 14px;
            font-size: 0.9rem;
            border-bottom: 1px solid rgba(0, 0, 0, 0.07);
        }
        th {
            background: rgba(0, 0, 0, 0.04);
            font-weight: 600;
            color: #4a4a4a;
        }
        tr:last-child td { border-bottom: none; }
        tr.problem td { background: #fdecea; }
        .flag {
            display: inline-block;
            background: #c0392b;
            color: #fff;
            border-radius: 4px;
            padding: 1px 8px;
            font-size: 0.75rem;
            font-weight: 600;
            margin-right: 4px;
        }
        .muted { color: #8a8a8a; }
        .num { font-variant-numeric: tabular-nums; }
    </style>
</head>
<body>
    <h1>proctor console</h1>
    <form id="publish">
        <label>PDF <input id="pdf" type="file" accept="application/pdf" required></label>
        <label>Title <input id="title" required></label>
        <label>Opens <input id="opens" type="datetime-local" step="1" required></label>
        <label>Closes <input id="closes" type="datetime-local" step="1" required></label>
        <label>Device folders (comma separated) <input id="folders" placeholder="Device 01, Device 02" required></label>
        <button type="submit">Publish schedule</button>
        <button type="button" id="start-now">Start now</button>
        <button type="button" id="close-now">Close now</button>
        <p id="publish-result" role="status"></p>
    </form>
    <button id="recover" type="button">Recheck share</button>
    <p id="recovery-result" role="status"></p>
    <table>
        <thead>
            <tr>
                <th>Device</th>
                <th>Last seen</th>
                <th>Phase</th>
                <th>PDF version</th>
                <th>Lockdown</th>
                <th>Clock offset</th>
                <th>Flags</th>
            </tr>
        </thead>
        <tbody id="rows"></tbody>
    </table>
    <script>
        function localTime(date) {
            return new Date(date.getTime() - date.getTimezoneOffset() * 60000).toISOString().slice(0, 19);
        }
        document.getElementById('start-now').addEventListener('click', function() {
            document.getElementById('opens').value = localTime(new Date());
            document.getElementById('publish').requestSubmit();
        });
        document.getElementById('close-now').addEventListener('click', function() {
            const now = new Date();
            const opens = document.getElementById('opens');
            if (!opens.value || new Date(opens.value) >= now) opens.value = localTime(new Date(now.getTime() - 60000));
            document.getElementById('closes').value = localTime(now);
            document.getElementById('publish').requestSubmit();
        });
        document.getElementById('recover').addEventListener('click', async function() {
            const result = document.getElementById('recovery-result');
            try {
                const response = await fetch('/recover', { method: 'POST', headers: { 'X-Proctor-Session': '__SESSION__' } });
                result.textContent = await response.text();
                poll();
            } catch (error) { result.textContent = 'Share check failed: ' + error.message; }
        });
        document.getElementById('publish').addEventListener('submit', async function(event) {
            event.preventDefault();
            const result = document.getElementById('publish-result');
            const file = document.getElementById('pdf').files[0];
            if (file.size > 20 * 1024 * 1024) { result.textContent = 'PDF exceeds 20 MB.'; return; }
            const reader = new FileReader();
            reader.onload = async function() {
                try {
                    const response = await fetch('/publish', {
                        method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Proctor-Session': '__SESSION__' },
                        body: JSON.stringify({ pdf: reader.result.split(',')[1], title: document.getElementById('title').value,
                            opensAt: new Date(document.getElementById('opens').value).toISOString(),
                            closesAt: new Date(document.getElementById('closes').value).toISOString(),
                            folders: document.getElementById('folders').value.split(',').map(function(x) { return x.trim(); }) })
                    });
                    result.textContent = await response.text();
                } catch (error) { result.textContent = 'Publication failed: ' + error.message; }
            };
            reader.readAsDataURL(file);
        });
        function ago(iso) {
            if (!iso) return 'never';
            const seconds = Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 1000));
            return seconds + ' s ago';
        }
        function poll() {
            fetch('/devices', { cache: 'no-store' })
                .then(function(response) { return response.ok ? response.json() : []; })
                .then(function(rows) {
                    const body = document.getElementById('rows');
                    body.textContent = '';
                    rows.forEach(function(row) {
                        const tr = document.createElement('tr');
                        if (row.flags.length > 0) tr.className = 'problem';
                        const cells = [
                            row.device,
                            ago(row.lastSeen),
                            row.phase || '-',
                            row.pdfVersion ? row.pdfVersion.substring(0, 8) : '-',
                            row.lockdownMode || '-',
                            (row.clockOffset >= 0 ? '+' : '') + row.clockOffset + ' s'
                        ];
                        cells.forEach(function(text, i) {
                            const td = document.createElement('td');
                            td.textContent = text;
                            if (i === 1 || i === 5) td.className = 'num';
                            tr.appendChild(td);
                        });
                        const flags = document.createElement('td');
                        row.flags.forEach(function(name) {
                            const span = document.createElement('span');
                            span.className = 'flag';
                            span.textContent = name;
                            flags.appendChild(span);
                        });
                        tr.appendChild(flags);
                        body.appendChild(tr);
                    });
                })
                .catch(function() {});
        }
        poll();
        setInterval(poll, 2000);
    </script>
</body>
</html>
'@

$sessionKey = [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
$page = $page.Replace('__SESSION__', $sessionKey)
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
if ($SharePath) {
    try { $expectedVersions = Get-RoomPublication -SharePath $SharePath -Devices @($deviceTokens.Keys) }
    catch { $publicationUnknown = $true; Write-Warning $_.Exception.Message }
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
                $entry.LastSeen = $now
                $entry.ClockOffset = $now - $beat.SentAt
                $entry.RecentMachineIds[$beat.MachineId] = $now
                $serverTime = $now.AddSeconds($ClockSkewSeconds)
                $reply = @{ serverTime = $serverTime.ToString('o') } | ConvertTo-Json -Compress
                Send-ConsoleResponse -Context $context -StatusCode 200 `
                    -Bytes ([System.Text.Encoding]::UTF8.GetBytes($reply)) `
                    -ContentType 'application/json; charset=utf-8'
            }
            elseif ($method -eq 'POST' -and $path -eq '/recover') {
                $localHost = $context.Request.Url.Host -in @('localhost', '127.0.0.1', '::1')
                $origin = $context.Request.Headers['Origin']
                $expectedOrigin = $context.Request.Url.GetLeftPart([System.UriPartial]::Authority)
                if (-not $context.Request.IsLocal -or -not $localHost -or
                    $origin -cne $expectedOrigin -or $context.Request.Headers['X-Proctor-Session'] -cne $sessionKey) {
                    Send-ConsoleResponse -Context $context -StatusCode 403
                    continue
                }
                try {
                    $expectedVersions = Get-RoomPublication -SharePath $SharePath -Devices @($deviceTokens.Keys)
                    $publicationUnknown = $false
                    Send-ConsoleResponse -Context $context -StatusCode 200 -Bytes ([Text.Encoding]::UTF8.GetBytes('Share checked.'))
                }
                catch {
                    $publicationUnknown = $true
                    Send-ConsoleResponse -Context $context -StatusCode 400 -Bytes ([Text.Encoding]::UTF8.GetBytes($_.Exception.Message))
                }
            }
            elseif ($method -eq 'POST' -and $path -eq '/publish') {
                $localHost = $context.Request.Url.Host -in @('localhost', '127.0.0.1', '::1')
                $origin = $context.Request.Headers['Origin']
                $expectedOrigin = $context.Request.Url.GetLeftPart([System.UriPartial]::Authority)
                if (-not $context.Request.IsLocal -or -not $localHost -or
                    $origin -cne $expectedOrigin -or $context.Request.Headers['X-Proctor-Session'] -cne $sessionKey) {
                    Send-ConsoleResponse -Context $context -StatusCode 403
                    continue
                }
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
                    $expectedVersions = Get-RoomPublication -SharePath $SharePath -Devices @($deviceTokens.Keys)
                    $publicationUnknown = $false
                    Send-ConsoleResponse -Context $context -StatusCode 200 `
                        -Bytes ([Text.Encoding]::UTF8.GetBytes(($result -join "`n")))
                }
                catch {
                    $failure = $_.Exception.Message
                    try {
                        $expectedVersions = Get-RoomPublication -SharePath $SharePath -Devices @($deviceTokens.Keys)
                        $publicationUnknown = $false
                    } catch { $publicationUnknown = $true }
                    Send-ConsoleResponse -Context $context -StatusCode 400 `
                        -Bytes ([Text.Encoding]::UTF8.GetBytes($failure))
                }
                finally { Remove-Item -LiteralPath $temporaryPdf -Force -ErrorAction SilentlyContinue }
            }
            elseif ($method -eq 'GET' -and $path -eq '/devices') {
                if (-not $context.Request.IsLocal -or $context.Request.Url.Host -notin @('localhost', '127.0.0.1', '::1')) {
                    Send-ConsoleResponse -Context $context -StatusCode 403
                    continue
                }
                $rows = @(Get-ConsoleDeviceRow -Devices $devices -Now ([datetimeoffset]::UtcNow))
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
                $json = ConvertTo-Json -InputObject @($rows) -Compress
                if (-not $json) { $json = '[]' }
                Send-ConsoleResponse -Context $context -StatusCode 200 `
                    -Bytes ([System.Text.Encoding]::UTF8.GetBytes($json)) `
                    -ContentType 'application/json; charset=utf-8'
            }
            elseif ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html')) {
                if (-not $context.Request.IsLocal -or $context.Request.Url.Host -notin @('localhost', '127.0.0.1', '::1')) {
                    Send-ConsoleResponse -Context $context -StatusCode 403
                    continue
                }
                Send-ConsoleResponse -Context $context -StatusCode 200 `
                    -Bytes ([System.Text.Encoding]::UTF8.GetBytes($page)) `
                    -ContentType 'text/html; charset=utf-8'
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
