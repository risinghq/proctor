# Shared functions for proctor's install and uninstall entry points.
# Pure functions (config resolution, template expansion, XML building) take
# values and return values; every function that touches the system is named
# after what it changes.

function Get-ConfigValue {
    param(
        [hashtable]$Parameters,
        [hashtable]$File,
        [string]$Name,
        [string]$Default
    )

    if ($Parameters.ContainsKey($Name) -and -not [string]::IsNullOrWhiteSpace([string]$Parameters[$Name])) {
        return ([string]$Parameters[$Name]).Trim()
    }
    if ($File.ContainsKey($Name) -and -not [string]::IsNullOrWhiteSpace([string]$File[$Name])) {
        return ([string]$File[$Name]).Trim()
    }
    return $Default
}

function Read-ProctorConfigFile {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path $Path)) {
        throw "Config file not found: $Path"
    }

    $json = Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $values = @{}
    foreach ($property in $json.PSObject.Properties) {
        $values[$property.Name] = [string]$property.Value
    }
    return $values
}

function Resolve-ProctorConfig {
    [CmdletBinding()]
    param(
        [hashtable]$Parameters = @{},
        [hashtable]$File = @{}
    )

    $server = Get-ConfigValue -Parameters $Parameters -File $File -Name 'Server' -Default $null
    $share = Get-ConfigValue -Parameters $Parameters -File $File -Name 'Share' -Default $null
    $userPrefix = Get-ConfigValue -Parameters $Parameters -File $File -Name 'UserPrefix' -Default 'Alumno'
    $deviceNumber = Get-ConfigValue -Parameters $Parameters -File $File -Name 'DeviceNumber' -Default $null
    $examTitle = Get-ConfigValue -Parameters $Parameters -File $File -Name 'ExamTitle' -Default $null
    $language = Get-ConfigValue -Parameters $Parameters -File $File -Name 'Language' -Default 'es'
    $shareUser = Get-ConfigValue -Parameters $Parameters -File $File -Name 'ShareUser' -Default $null
    $port = Get-ConfigValue -Parameters $Parameters -File $File -Name 'Port' -Default '8471'
    $consoleUrl = Get-ConfigValue -Parameters $Parameters -File $File -Name 'ConsoleUrl' -Default $null
    $consoleToken = Get-ConfigValue -Parameters $Parameters -File $File -Name 'ConsoleToken' -Default $null
    $consoleFingerprint = Get-ConfigValue -Parameters $Parameters -File $File -Name 'ConsoleFingerprint' -Default $null

    # Share accepts either a path under the server ("sidera\Examenes") or a
    # full UNC ("\\server\sidera\Examenes"); in the UNC form the server inside
    # it must agree with -Server.
    if (-not [string]::IsNullOrWhiteSpace($share) -and $share.StartsWith('\\')) {
        $parts = $share.TrimStart('\').Split('\', 2)
        if ($parts.Count -lt 2 -or [string]::IsNullOrWhiteSpace($parts[0]) -or [string]::IsNullOrWhiteSpace($parts[1])) {
            throw "Share must include a path after the server name: '$share'"
        }
        if (-not [string]::IsNullOrWhiteSpace($server) -and $server -ne $parts[0]) {
            throw "Server '$server' does not match the share '$share'"
        }
        $server = $parts[0]
        $share = $parts[1]
    }

    if ([string]::IsNullOrWhiteSpace($server)) {
        throw 'Server is required (parameter or config file)'
    }
    if ([string]::IsNullOrWhiteSpace($share)) {
        throw 'Share is required (parameter or config file)'
    }
    if ([string]::IsNullOrWhiteSpace($deviceNumber) -or $deviceNumber -notmatch '^\d{2}$') {
        throw "DeviceNumber must be two digits, got '$deviceNumber'"
    }
    if ([string]::IsNullOrWhiteSpace($examTitle)) {
        throw 'ExamTitle is required (parameter or config file)'
    }
    if ($language -notin 'es', 'en') {
        throw "Language must be 'es' or 'en', got '$language'"
    }
    if ($userPrefix -notmatch '^[A-Za-z][A-Za-z0-9_-]*$') {
        throw "UserPrefix must start with a letter and contain only letters, digits, '-' or '_': '$userPrefix'"
    }
    if ($port -notmatch '^\d+$' -or [int]$port -lt 1 -or [int]$port -gt 65535) {
        throw "Port must be a number between 1 and 65535, got '$port'"
    }
    $port = [int]$port

    # URL and token are all or nothing: a URL without a token gets every
    # heartbeat refused, a token without a URL has nowhere to go.
    if (-not [string]::IsNullOrWhiteSpace($consoleUrl)) {
        if ($consoleUrl -notmatch '^https?://[^\s/]+(:\d+)?/?$') {
            throw "ConsoleUrl must be an http(s) URL such as 'http://192.168.5.30:8480', got '$consoleUrl'"
        }
        $uri = [uri]$consoleUrl
        if ($uri.Scheme -ne 'https' -and -not $uri.IsLoopback) {
            throw 'ConsoleUrl must use HTTPS for a remote console'
        }
        $consoleUrl = $consoleUrl.TrimEnd('/')
        if ([string]::IsNullOrWhiteSpace($consoleToken)) {
            throw 'ConsoleToken is required when ConsoleUrl is set'
        }
    }
    elseif (-not [string]::IsNullOrWhiteSpace($consoleToken)) {
        throw 'ConsoleUrl is required when ConsoleToken is set'
    }

    if ([string]::IsNullOrWhiteSpace($consoleFingerprint)) {
        $consoleFingerprint = $null
    }
    else {
        if (-not $consoleUrl -or ([uri]$consoleUrl).Scheme -ne 'https') {
            throw 'ConsoleFingerprint needs an https ConsoleUrl'
        }
        $consoleFingerprint = ($consoleFingerprint -replace '[:\s]', '').ToUpperInvariant()
        if ($consoleFingerprint -notmatch '^[0-9A-F]{64}$') {
            throw 'ConsoleFingerprint must be the 64 hex digits the console prints'
        }
    }

    $share = $share -replace '/', '\'
    $share = $share.Trim('\')
    $userName = "$userPrefix-$deviceNumber"

    if ($userName.Length -gt 20) {
        throw "User name '$userName' is longer than 20 characters"
    }

    $deviceFolder = '{0} {1}' -f (@{ es = 'Dispositivo'; en = 'Device' })[$language], $deviceNumber

    [pscustomobject]@{
        Server         = $server
        Share          = $share
        UserPrefix     = $userPrefix
        DeviceNumber   = $deviceNumber
        ExamTitle      = $examTitle
        Language       = $language
        UserName       = $userName
        DeviceFolder   = $deviceFolder
        NetworkPath    = "\\$server\$share\$deviceFolder"
        ShareUser      = $shareUser
        Port           = $port
        ConsoleUrl     = $consoleUrl
        ConsoleToken   = $consoleToken
        ConsoleFingerprint = $consoleFingerprint
        KioskDir       = 'C:\Kiosk'
        DataDir        = 'C:\ProgramData\proctor'
        KioskUrl       = "http://127.0.0.1:$port/"
        TaskName       = "ExamSync-$userName"
        ServerTaskName = "ExamServer-$userName"
        BlockRuleName  = "BlockInternet-$userName"
    }
}

$script:SettingNames = 'Server', 'Share', 'UserPrefix', 'DeviceNumber', 'ExamTitle', 'Language', 'ShareUser', 'Port',
    'ConsoleUrl', 'ConsoleToken', 'ConsoleTokensFile', 'ConsoleFingerprint'

function Get-ConsoleTokenFromFile {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$DeviceNumber
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Console tokens file not found: $Path" }
    $tokens = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    $token = $tokens.PSObject.Properties[$DeviceNumber]
    if (-not $token) { throw "The console tokens file has no token for device '$DeviceNumber': $Path" }
    return [string]$token.Value
}

function Read-ProctorSetting {
    # The settings an IT script runs with: its own parameters over the config
    # file. With UseRecord and neither given, the ones install recorded.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Bound,
        [string]$Config,
        [switch]$UseRecord,
        [string]$DataDir = 'C:\ProgramData\proctor'
    )

    $parameters = @{}
    foreach ($name in $script:SettingNames) {
        # Windows PowerShell 5.1 cannot call Contains on $PSBoundParameters.
        if ($Bound.Keys -contains $name) { $parameters[$name] = $Bound[$name] }
    }
    $file = @{}
    if ($Config) { $file = Read-ProctorConfigFile -Path $Config }

    if ($UseRecord -and -not $Config -and $parameters.Count -eq 0) {
        $info = Read-ProctorInstallInfo -DataDir $DataDir
        if (-not $info -or -not $info.PSObject.Properties['settings']) {
            throw 'This laptop has no install record of its settings. Pass -Config or the install parameters.'
        }
        foreach ($property in $info.settings.PSObject.Properties) {
            if ($null -ne $property.Value) { $parameters[$property.Name] = [string]$property.Value }
        }
        if ($parameters['ConsoleUrl']) { $parameters['ConsoleToken'] = Read-ConsoleToken -DataDir $DataDir }
    }

    # A tokens file named on the command line outranks a token in the config,
    # so one shared config can serve every laptop.
    $tokensFile = $null
    if (-not $parameters['ConsoleToken']) {
        if ($parameters['ConsoleTokensFile']) { $tokensFile = $parameters['ConsoleTokensFile'] }
        elseif (-not $file['consoleToken'] -and $file['consoleTokensFile']) {
            $tokensFile = $file['consoleTokensFile']
            if (-not [System.IO.Path]::IsPathRooted($tokensFile)) {
                $tokensFile = Join-Path (Split-Path -Parent (Resolve-Path -LiteralPath $Config).ProviderPath) $tokensFile
            }
        }
    }
    if ($tokensFile) {
        $device = Get-ConfigValue -Parameters $parameters -File $file -Name 'DeviceNumber' -Default ''
        $parameters['ConsoleToken'] = Get-ConsoleTokenFromFile -Path $tokensFile -DeviceNumber $device
    }

    return Resolve-ProctorConfig -Parameters $parameters -File $file
}

function Get-UninstallUserName {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$UserName,
        [hashtable]$Parameters = @{},
        [hashtable]$File = @{}
    )

    if (-not [string]::IsNullOrWhiteSpace($UserName)) {
        return $UserName
    }

    $prefix = Get-ConfigValue -Parameters $Parameters -File $File -Name 'UserPrefix' -Default 'Alumno'
    $deviceNumber = Get-ConfigValue -Parameters $Parameters -File $File -Name 'DeviceNumber' -Default $null
    if ([string]::IsNullOrWhiteSpace($deviceNumber) -or $deviceNumber -notmatch '^\d{2}$') {
        throw 'DeviceNumber or UserName is required'
    }
    return "$prefix-$deviceNumber"
}

function Expand-ProctorTemplate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)][hashtable]$Values
    )

    $result = $Text
    foreach ($key in $Values.Keys) {
        $result = $result.Replace("{{$key}}", [string]$Values[$key])
    }
    if ($result -match '\{\{[A-Za-z]+\}\}') {
        throw "Template token '$($Matches[0])' has no value"
    }
    return $result
}

function ConvertFrom-Iso8601 {
    [CmdletBinding()]
    [OutputType([datetimeoffset])]
    param(
        [AllowNull()]
        [object]$Value,
        [Parameter(Mandatory)]
        [string]$Name
    )

    # The contract is strict ISO-8601 with an explicit Z or +-HH:MM offset.
    # PS5.1 leaves JSON values as strings, so a suffix regex plus
    # TryParseExact rejects culture shapes. PS7 converts ISO strings to
    # DateTime: Utc means Z, Local means +-HH:MM, and Unspecified means the
    # source carried no offset.
    if ($Value -is [datetime]) {
        if ($Value.Kind -eq [datetimekind]::Unspecified) {
            throw "$Name must be an ISO-8601 timestamp with an explicit offset"
        }
        return [datetimeoffset]$Value
    }
    $text = [string]$Value
    $instant = [datetimeoffset]::MinValue
    if ($text -notmatch '(Z|[+-]\d{2}:\d{2})$' -or
        -not [datetimeoffset]::TryParseExact($text,
            [string[]]@('yyyy-MM-ddTHH:mm:ssK', 'yyyy-MM-ddTHH:mm:ss.FFFFFFFK'),
            [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None,
            [ref]$instant)) {
        throw "$Name must be an ISO-8601 timestamp with an explicit offset"
    }
    return $instant
}

function Get-ExamState {
    [CmdletBinding()]
    param(
        # [object] keeps $null distinct from '': a missing file is phase
        # 'none', an existing empty or whitespace file is 'error'. A [string]
        # parameter coerces $null to '' and blurs the two.
        [AllowNull()]
        [AllowEmptyString()]
        [object]$Json,
        [Parameter(Mandatory)]
        [datetimeoffset]$Now
    )

    # Phase 'none' is the unscheduled mode: no exam.json at all. A file that
    # exists but cannot be parsed or validated is phase 'error': the caller
    # logs it once per bad version and the exam never opens on a bad schedule.
    $state = [pscustomobject]@{
        Phase            = 'none'
        Title            = $null
        SecondsUntilOpen = $null
        SecondsLeft      = $null
        Malformed        = $false
    }

    if ($null -eq $Json) {
        return $state
    }
    if ([string]::IsNullOrWhiteSpace($Json)) {
        $state.Phase = 'error'
        $state.Malformed = $true
        return $state
    }

    try {
        $spec = $Json | ConvertFrom-Json -ErrorAction Stop
        if ($null -eq $spec -or $spec -isnot [pscustomobject]) {
            throw 'exam.json must be a JSON object'
        }
        # The schedule fields live at the top level and each must be strict
        # ISO-8601 with an explicit offset.
        $parsed = @{}
        foreach ($name in 'opensAt', 'closesAt') {
            $prop = $spec.PSObject.Properties[$name]
            if ($null -eq $prop) {
                throw "$name must be an ISO-8601 timestamp with an explicit offset"
            }
            $parsed[$name] = ConvertFrom-Iso8601 -Value $prop.Value -Name $name
        }
        $opensAt = $parsed.opensAt
        $closesAt = $parsed.closesAt
        if ($closesAt -le $opensAt) {
            throw 'closesAt must be after opensAt'
        }
    }
    catch {
        $state.Phase = 'error'
        $state.Malformed = $true
        return $state
    }

    if (-not [string]::IsNullOrWhiteSpace([string]$spec.title)) {
        $state.Title = [string]$spec.title
    }

    if ($Now -lt $opensAt) {
        $state.Phase = 'waiting'
        $state.SecondsUntilOpen = [int][math]::Ceiling(($opensAt - $Now).TotalSeconds)
    }
    elseif ($Now -lt $closesAt) {
        $state.Phase = 'open'
        $state.SecondsLeft = [int][math]::Ceiling(($closesAt - $Now).TotalSeconds)
    }
    else {
        $state.Phase = 'closed'
    }
    return $state
}

function Test-ExamPdfServable {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$Phase
    )

    # The PDF is served in 'open' and in 'none' (unscheduled exams keep the
    # show-it-whenever-present behavior). It is never served while waiting,
    # closed, or on a broken schedule.
    return $Phase -eq 'open' -or $Phase -eq 'none'
}

function Get-ExamClock {
    [CmdletBinding()]
    [OutputType([datetimeoffset])]
    param(
        [Parameter(Mandatory)]
        [datetimeoffset]$LocalNow,
        [AllowNull()]
        [Nullable[System.TimeSpan]]$Offset
    )

    # A null offset means no console reply has arrived yet and the exam runs
    # on the local clock; a zero offset is a real answer from the console.
    if ($null -eq $Offset) {
        return $LocalNow
    }
    return $LocalNow.Add([timespan]$Offset)
}

function Get-ConsoleClockOffset {
    [CmdletBinding()]
    [OutputType([timespan])]
    param(
        [Parameter(Mandatory)]
        [datetimeoffset]$SentAt,
        [Parameter(Mandatory)]
        [datetimeoffset]$ReceivedAt,
        [Parameter(Mandatory)]
        [datetimeoffset]$ServerTime
    )

    # serverTime is compared with the local instant halfway through the
    # request, so a slow reply does not read as clock skew. Ticks arithmetic:
    # .NET Framework has no TimeSpan division operator.
    $midpoint = $SentAt.AddTicks([long](($ReceivedAt - $SentAt).Ticks / 2))
    return $ServerTime - $midpoint
}

function Read-ConsoleHeartbeat {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [object]$Json
    )

    # Every throw here maps to a 400: a beat the console cannot read writes
    # nothing into the device table. pdfVersion is the one field that may be
    # absent: a laptop with no exam synced yet reports nothing.
    $spec = $null
    try {
        $spec = $Json | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $spec = $null
    }
    # [pscustomobject] matches the ETS wrapper on any value, so a JSON string
    # or array is rejected through IEnumerable instead.
    if ($null -eq $spec -or $spec -isnot [pscustomobject] -or $spec -is [System.Collections.IEnumerable]) {
        throw 'heartbeat body must be a JSON object'
    }

    # A [string] cast would accept any JSON shape: each field must carry a
    # real string, and pdfVersion must be present while allowing a null
    # value for a laptop with no exam synced yet.
    foreach ($name in 'device', 'machineId', 'phase', 'lockdownMode') {
        $prop = $spec.PSObject.Properties[$name]
        if ($null -eq $prop -or $prop.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($prop.Value)) {
            throw "heartbeat field '$name' must be a non-empty string"
        }
    }
    $pdfProp = $spec.PSObject.Properties['pdfVersion']
    if ($null -eq $pdfProp) {
        throw "heartbeat field 'pdfVersion' is required"
    }
    $pdfVersion = $pdfProp.Value
    if ($null -ne $pdfVersion -and $pdfVersion -isnot [string]) {
        throw "heartbeat field 'pdfVersion' must be a string or null"
    }

    return @{
        Device       = [string]$spec.device
        MachineId    = [string]$spec.machineId
        BootTime     = ConvertFrom-Iso8601 -Value $spec.bootTime -Name 'bootTime'
        Phase        = [string]$spec.phase
        PdfVersion   = if ([string]::IsNullOrWhiteSpace($pdfVersion)) { $null } else { $pdfVersion }
        PublicationId = if ($spec.publicationId -is [string]) { $spec.publicationId } else { $null }
        SyncStatus = if ($spec.syncStatus -in @('ok', 'error', 'unknown')) { $spec.syncStatus } else { 'unknown' }
        LockdownMode = [string]$spec.lockdownMode
        # Absent from laptops installed before the field existed.
        PageSilentSeconds = if ($spec.pageSilentSeconds -is [int] -or $spec.pageSilentSeconds -is [long]) {
            [long]$spec.pageSilentSeconds
        } else { $null }
        SentAt       = ConvertFrom-Iso8601 -Value $spec.sentAt -Name 'sentAt'
    }
}

function Test-ConsoleAuthorization {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowNull()]
        [string]$Header,
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Token
    )

    # Case-sensitive: the token is the shared secret, and a near match is a
    # wrong match. A blank secret must never authorize a request.
    if ([string]::IsNullOrWhiteSpace($Token)) {
        return $false
    }
    return $Header -ceq "Bearer $Token"
}

function Get-CertificateFingerprint {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate)

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Certificate.RawData)).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Invoke-ConsoleRequest {
    # Returns any HTTP reply, whatever its status, and throws when there is none.
    # With a fingerprint the server must present exactly that certificate; its
    # name, issuer and dates are not consulted. Without one Windows decides.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Uri,
        [string]$Method = 'GET',
        [string]$Body,
        [string]$Token,
        [string]$Fingerprint,
        [int]$TimeoutSec = 10
    )

    $request = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create($Uri)
    $request.Method = $Method
    $request.Timeout = $TimeoutSec * 1000
    $request.ReadWriteTimeout = $TimeoutSec * 1000
    # A redirect would carry the request past the pinned server.
    $request.AllowAutoRedirect = $false
    if ($Fingerprint) {
        # A pooled connection is not validated again, so one accepted under
        # another fingerprint must not be reused.
        $request.ConnectionGroupName = $Fingerprint
        # The callback runs on a thread without a PowerShell runspace, so it
        # cannot be a script block.
        if (-not ('Proctor.CertificatePin' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Net.Security;
using System.Security.Cryptography;
namespace Proctor {
    public static class CertificatePin {
        public static RemoteCertificateValidationCallback For(string fingerprint) {
            return (sender, certificate, chain, errors) => {
                if (certificate == null) return false;
                using (var sha = SHA256.Create()) {
                    var actual = BitConverter.ToString(sha.ComputeHash(certificate.GetRawCertData())).Replace("-", "");
                    return string.Equals(actual, fingerprint, StringComparison.OrdinalIgnoreCase);
                }
            };
        }
    }
}
'@
        }
        $request.ServerCertificateValidationCallback = [Proctor.CertificatePin]::For($Fingerprint)
    }
    if ($Token) { $request.Headers['Authorization'] = "Bearer $Token" }
    try {
        if ($Body) {
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
            $request.ContentType = 'application/json; charset=utf-8'
            $request.ContentLength = $bytes.Length
            $stream = $request.GetRequestStream()
            try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
        }
        $response = $request.GetResponse()
    }
    catch {
        $failure = $_.Exception
        while ($failure -and $failure -isnot [System.Net.WebException]) { $failure = $failure.InnerException }
        if (-not $failure -or -not $failure.Response) { throw }
        $response = $failure.Response
    }
    try {
        $reader = New-Object System.IO.StreamReader -ArgumentList $response.GetResponseStream()
        try { $content = $reader.ReadToEnd() } finally { $reader.Dispose() }
        [pscustomobject]@{ StatusCode = [int]$response.StatusCode; Content = $content }
    }
    finally { $response.Close() }
}

function Get-ConsoleFlag {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Entry,
        [Parameter(Mandatory)]
        [datetimeoffset]$Now,
        [string]$MajorityVersion
    )

    $flags = @()
    if (($Now - $Entry.LastSeen).TotalSeconds -ge 15) {
        $flags += 'offline'
    }
    elseif ($Entry.PageSilentSeconds -ge 15) {
        $flags += 'page-silent'
    }
    if ($Entry.RebootedAt -and ($Now - $Entry.RebootedAt).TotalSeconds -lt 300) {
        $flags += 'rebooted'
    }
    $recentIds = @($Entry.RecentMachineIds.Keys | Where-Object {
        ($Now - $Entry.RecentMachineIds[$_]).TotalSeconds -le 60
    })
    if ($recentIds.Count -gt 1) {
        $flags += 'duplicate'
    }
    if ($Entry.SyncStatus -eq 'error') { $flags += 'sync-error' }
    if ($Entry.SyncStatus -eq 'unknown') { $flags += 'sync-unknown' }
    if ([math]::Abs($Entry.ClockOffset.TotalSeconds) -ge 30) { $flags += 'clock-offset' }
    if ($MajorityVersion -and $Entry.PdfVersion -and $Entry.PdfVersion -ne $MajorityVersion) {
        $flags += 'wrong-version'
    }
    return [string[]]$flags
}

function Get-ConsoleDeviceRow {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Devices,
        [Parameter(Mandatory)]
        [datetimeoffset]$Now
    )

    # The majority version is decided over the laptops that reported one.
    $counts = @{}
    foreach ($entry in $Devices.Values) {
        if ($entry.PdfVersion) {
            $counts[$entry.PdfVersion] = 1 + [int]$counts[$entry.PdfVersion]
        }
    }
    $orderedCounts = @($counts.GetEnumerator() | Sort-Object -Property Value -Descending)
    $majority = if ($orderedCounts.Count -gt 0 -and
        ($orderedCounts.Count -eq 1 -or $orderedCounts[0].Value -gt $orderedCounts[1].Value)) {
        $orderedCounts[0].Key
    }
    else {
        $null
    }

    $rows = foreach ($device in ($Devices.Keys | Sort-Object)) {
        $entry = $Devices[$device]
        [pscustomobject]@{
            device       = $device
            lastSeen     = $entry.LastSeen.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
            phase        = $entry.Phase
            pdfVersion   = $entry.PdfVersion
            publicationId = $entry.PublicationId
            syncStatus   = $entry.SyncStatus
            lockdownMode = $entry.LockdownMode
            machineId    = $entry.MachineId
            clockOffset  = [math]::Round($entry.ClockOffset.TotalSeconds, 1)
            flags        = @(Get-ConsoleFlag -Entry $entry -Now $Now -MajorityVersion $majority)
        }
    }
    return @($rows)
}

function Add-ConsoleFlagSince {
    # Gives each row a flagSince map. Seen carries the first time a flag was
    # observed between calls, and forgets a flag once it clears, so a flag that
    # returns starts a new time. An offline laptop dates from its last signal.
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Rows,
        [Parameter(Mandatory)]
        [hashtable]$Seen,
        [Parameter(Mandatory)]
        [datetimeoffset]$Now
    )

    $active = @{}
    foreach ($row in $Rows) {
        $since = @{}
        foreach ($flag in $row.flags) {
            $key = "$($row.device)/$flag"
            if (-not $Seen.ContainsKey($key)) { $Seen[$key] = $Now.ToUniversalTime().ToString('o') }
            $active[$key] = $true
            $since[$flag] = if ($flag -eq 'offline' -and $row.lastSeen) { $row.lastSeen } else { $Seen[$key] }
        }
        $row | Add-Member -NotePropertyName flagSince -NotePropertyValue $since -Force
    }
    foreach ($key in @($Seen.Keys)) {
        if (-not $active.ContainsKey($key)) { $Seen.Remove($key) }
    }
}

function Set-SyncStatus {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DataDir,
        [Parameter(Mandatory)][ValidateSet('ok', 'error')][string]$Status
    )

    $path = Join-Path $DataDir 'sync.status'
    if ($PSCmdlet.ShouldProcess($path, "Record sync result $Status")) {
        Set-Content -LiteralPath $path -Value $Status -NoNewline -Encoding ASCII
    }
}

function Get-SyncStatus {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$DataDir)

    # The sync runs every minute and records only finished runs, so an old file
    # means the sync hangs or no longer runs. Asking Task Scheduler instead can
    # block the caller forever.
    $file = Get-Item -LiteralPath (Join-Path $DataDir 'sync.status') -ErrorAction SilentlyContinue
    if (-not $file -or $file.LastWriteTime -lt (Get-Date).AddMinutes(-5)) {
        return 'unknown'
    }
    $status = "$(Get-Content -LiteralPath $file.FullName -Raw -ErrorAction SilentlyContinue)".Trim()
    if ($status -in @('ok', 'error')) { return $status }
    return 'unknown'
}

function Resolve-ExamVersion {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$DataDir)

    # current.txt names the version folder the sync last published; a request
    # reads exam.json and Exam.pdf only from the folder it resolves to.
    $pointer = Join-Path $DataDir 'exam\current.txt'
    if (-not (Test-Path $pointer)) {
        return $null
    }
    $name = (Get-Content -Path $pointer -Raw).Trim()
    $dir = Join-Path (Join-Path $DataDir 'exam') $name
    if ([string]::IsNullOrWhiteSpace($name) -or -not (Test-Path $dir -PathType Container)) {
        return $null
    }
    return $dir
}

function Get-ExamVersionsToPrune {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [string[]]$Names,
        [Parameter(Mandatory)][string]$Current
    )

    # Keeps the current version and the one before it; version names are
    # timestamps, so a sort is a chronological order.
    $sorted = @($Names | Sort-Object)
    $keep = @($sorted | Where-Object { $_ -le $Current } | Sort-Object -Descending | Select-Object -First 2)
    return @($sorted | Where-Object { $_ -notin $keep })
}

function Test-ExamVersionChanged {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [string]$CurrentDir,
        $NetworkPdf,
        $NetworkExamJson
    )

    # A file absent from a reachable share must be absent locally, so a
    # presence change also counts as a change.
    foreach ($pair in @(@($NetworkPdf, 'Exam.pdf'), @($NetworkExamJson, 'exam.json'))) {
        $networkFile = $pair[0]
        $localPath = if ($CurrentDir) { Join-Path $CurrentDir $pair[1] } else { $null }
        if ($null -eq $networkFile) {
            if ($localPath -and (Test-Path $localPath)) { return $true }
        } else {
            if (-not ($localPath -and (Test-Path $localPath))) { return $true }
            $localHash = (Get-FileHash $localPath -Algorithm SHA256).Hash
            $networkHash = (Get-FileHash $networkFile.FullName -Algorithm SHA256).Hash
            if ($localHash -ne $networkHash) { return $true }
        }
    }
    return $false
}

function Get-LockdownMode {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$EditionId)

    # Server editions (incl. ServerEnterprise) have no supported Assigned
    # Access bridge; check them before the client-edition match.
    if ($EditionId -like 'Server*' -or $EditionId -like 'AzureStack*' -or $EditionId -like 'HyperV*') {
        return 'RegistryLockdown'
    }
    if ($EditionId -match '^Professional|^Education|^IoTEnterprise|^Enterprise') {
        return 'AssignedAccess'
    }
    return 'RegistryLockdown'
}

function Get-WindowsEditionId {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name EditionID).EditionID
}

function Get-EdgeInstallPath {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $candidates = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    )
    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) {
            return $candidate
        }
    }
    return $candidates[0]
}

function Get-KioskCommandLine {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)]$Config)

    'powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}\shell.ps1" -EdgePath "{1}" -KioskUrl "{2}"' -f
        $Config.KioskDir, (Get-EdgeInstallPath), $Config.KioskUrl
}

function ConvertTo-AssignedAccessXml {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$UserName,
        [Parameter(Mandatory)][string]$KioskUrl,
        [Parameter(Mandatory)][string]$EdgePath
    )

    $arguments = "--kiosk $KioskUrl --edge-kiosk-type=fullscreen --no-first-run"
    $profileId = '{9A2A490F-10F6-4764-974A-43B19E722C23}'

    @"
<?xml version="1.0" encoding="utf-8"?>
<AssignedAccessConfiguration
    xmlns="http://schemas.microsoft.com/AssignedAccess/2017/config"
    xmlns:v4="http://schemas.microsoft.com/AssignedAccess/2021/config">
  <Profiles>
    <Profile Id="$profileId">
      <KioskModeApp v4:ClassicAppPath="$EdgePath" v4:ClassicAppArguments="$arguments" />
    </Profile>
  </Profiles>
  <Configs>
    <Config>
      <Account>$UserName</Account>
      <DefaultProfile Id="$profileId" />
    </Config>
  </Configs>
</AssignedAccessConfiguration>
"@
}

function Enable-TaskHistory {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    $log = Get-WinEvent -ListLog 'Microsoft-Windows-TaskScheduler/Operational'
    if (-not $log.IsEnabled) {
        if ($PSCmdlet.ShouldProcess('Microsoft-Windows-TaskScheduler/Operational', 'enable log')) {
            $log.IsEnabled = $true
            $log.SaveChanges()
        }
    }
}

function New-KioskFolder {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Path)

    if ($PSCmdlet.ShouldProcess($Path, 'create kiosk folders')) {
        New-Item -Path "$Path\Logs" -ItemType Directory -Force | Out-Null
    }
}

function Set-KioskAcl {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$UserName
    )

    if ($PSCmdlet.ShouldProcess($Path, "grant ReadAndExecute to $UserName")) {
        $acl = Get-Acl -Path $Path
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $UserName, 'ReadAndExecute', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
        $acl.SetAccessRule($rule)
        Set-Acl -Path $Path -AclObject $acl
    }
}

function Set-StudentAccount {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$UserName)

    $user = Get-LocalUser -Name $UserName -ErrorAction SilentlyContinue
    if ($null -eq $user) {
        if ($PSCmdlet.ShouldProcess($UserName, 'create local account without password')) {
            $user = New-LocalUser -Name $UserName -NoPassword -FullName $UserName `
                -Description 'Proctor exam account' -AccountNeverExpires
        }
    }
    if ($PSCmdlet.ShouldProcess($UserName, 'enable local account')) {
        Enable-LocalUser -Name $UserName
        # Auto-logon signs in with an empty password. It stops when that password
        # expires or when the student sets one from the Ctrl+Alt+Del screen.
        Set-LocalUser -Name $UserName -PasswordNeverExpires $true -UserMayChangePassword $false
        # The sign-in screen leaves out an account that is in no group, and the
        # student needs it there to get back after signing out.
        try {
            Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $UserName -ErrorAction Stop
        } catch [Microsoft.PowerShell.Commands.MemberExistsException] {
            Write-Verbose "$UserName is already in the Users group."
        }
    }
    return (Get-LocalUser -Name $UserName).SID.Value
}

function New-LocalProfile {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Sid,
        [Parameter(Mandatory)][string]$UserName
    )

    $existingProfile = Get-CimInstance Win32_UserProfile -Filter "SID='$Sid'" -ErrorAction SilentlyContinue
    if ($existingProfile) {
        return $existingProfile.LocalPath
    }

    if ($PSCmdlet.ShouldProcess($UserName, 'create profile')) {
        # userenv!CreateProfile builds the profile without an interactive logon.
        if (-not ('Proctor.Native.UserEnv' -as [type])) {
            $signature = @'
[DllImport("userenv.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern int CreateProfile(
    [MarshalAs(UnmanagedType.LPWStr)] string pszUserSid,
    [MarshalAs(UnmanagedType.LPWStr)] string pszUserName,
    [MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszProfilePath,
    uint cchProfilePath);
'@
            Add-Type -MemberDefinition $signature -Name UserEnv -Namespace Proctor.Native
        }
        # MAX_PATH: cchProfilePath above 260 makes the RPC stub fail the call.
        $buffer = New-Object System.Text.StringBuilder -ArgumentList 260
        $hresult = [Proctor.Native.UserEnv]::CreateProfile($Sid, $UserName, $buffer, 260)
        if ($hresult -eq 0) {
            return $buffer.ToString()
        }
        if ($hresult -eq 0x800700B7) {
            $created = Get-CimInstance Win32_UserProfile -Filter "SID='$Sid'" -ErrorAction SilentlyContinue
            if ($created) {
                return $created.LocalPath
            }
        }
        [System.Runtime.InteropServices.Marshal]::ThrowExceptionForHR($hresult)
    }
}

function Set-AutoLogon {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$UserName)

    $winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    if ($PSCmdlet.ShouldProcess($winlogon, "set auto-logon for $UserName")) {
        Set-ItemProperty -Path $winlogon -Name 'AutoAdminLogon' -Value '1' -Type String
        Set-ItemProperty -Path $winlogon -Name 'DefaultUserName' -Value $UserName -Type String
        Set-ItemProperty -Path $winlogon -Name 'DefaultDomainName' -Value $env:COMPUTERNAME -Type String
        Set-ItemProperty -Path $winlogon -Name 'DefaultPassword' -Value '' -Type String
        Remove-ItemProperty -Path $winlogon -Name 'AutoLogonCount' -ErrorAction SilentlyContinue
    }
}

function Clear-AutoLogon {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    $winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    if ($PSCmdlet.ShouldProcess($winlogon, 'clear auto-logon')) {
        Set-ItemProperty -Path $winlogon -Name 'AutoAdminLogon' -Value '0' -Type String
        foreach ($name in 'DefaultUserName', 'DefaultDomainName', 'DefaultPassword', 'AutoLogonCount', 'ForceAutoLogon') {
            Remove-ItemProperty -Path $winlogon -Name $name -ErrorAction SilentlyContinue
        }
    }
}

function Mount-UserHive {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][string]$Sid)

    $live = "Registry::HKEY_USERS\$Sid"
    if (Test-Path $live) {
        return @{ Root = $live; HiveName = $null }
    }

    $existingProfile = Get-CimInstance Win32_UserProfile -Filter "SID='$Sid'" -ErrorAction SilentlyContinue
    if (-not $existingProfile) {
        throw "No profile exists for SID $Sid"
    }
    $ntuser = Join-Path $existingProfile.LocalPath 'NTUSER.DAT'
    if (-not (Test-Path $ntuser)) {
        throw "NTUSER.DAT not found at $ntuser"
    }

    $hiveName = "ProctorHive_$Sid"
    & reg.exe load "HKLM\$hiveName" $ntuser | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "reg load failed for $ntuser"
    }
    return @{ Root = "Registry::HKEY_LOCAL_MACHINE\$hiveName"; HiveName = $hiveName }
}

function Dismount-UserHive {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][hashtable]$Hive)

    if ($null -eq $Hive.HiveName) {
        return
    }
    if ($PSCmdlet.ShouldProcess($Hive.HiveName, 'unload registry hive')) {
        # PowerShell's registry provider keeps key handles open until they are
        # collected, and reg unload fails while any handle remains.
        foreach ($attempt in 1..5) {
            [gc]::Collect()
            [gc]::WaitForPendingFinalizers()
            & reg.exe unload "HKLM\$($Hive.HiveName)" 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) {
                return
            }
            Start-Sleep -Seconds 1
        }
        throw "reg unload failed for HKLM\$($Hive.HiveName)"
    }
}

function Set-EdgePolicy {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$HiveRoot,
        [Parameter(Mandatory)][string]$KioskUrl
    )

    if (-not $PSCmdlet.ShouldProcess("$HiveRoot\Software\Policies\Microsoft\Edge", 'set Edge policies')) {
        return
    }

    $edgeKey = "$HiveRoot\Software\Policies\Microsoft\Edge"
    if (-not (Test-Path $edgeKey)) {
        New-Item -Path $edgeKey -Force | Out-Null
    }

    $policies = @{
        'PrintingEnabled'              = 0
        'AllowFileSelectionDialogs'    = 0
        'DownloadRestrictions'         = 3
        'HideFirstRunExperience'       = 1
        'BrowserSignin'                = 0
        'SyncDisabled'                 = 1
        'ContextMenuEnabled'           = 0
        'SavingBrowserHistoryDisabled' = 1
        'DiskCacheSize'                = 1
        'ClearBrowsingDataOnExit'      = 1
        'DefaultCookiesSetting'        = 4
        'SitePerProcess'               = 0
        # The page comes from the kiosk server; nothing should load file://.
        'AllowFileAccessFromFiles'     = 0
        'RestoreOnStartup'             = 4
        'TranslateEnabled'             = 0
        # A closed kiosk window must end the process, so the shell relaunches it.
        'BackgroundModeEnabled'        = 0
        'StartupBoostEnabled'          = 0
        # Edge ignores the shortcut list for these two. Shift+Esc still opens the
        # browser task manager, so it must not be able to end the exam page.
        'TaskManagerEndProcessEnabled' = 0
        'WebCaptureEnabled'            = 0
    }
    foreach ($policy in $policies.GetEnumerator()) {
        Set-ItemProperty -Path $edgeKey -Name $policy.Key -Value $policy.Value -Type DWord
    }

    Set-ItemProperty -Path $edgeKey -Name 'NewTabPageLocation' -Value $KioskUrl -Type String

    # Kiosk mode leaves these active, and each opens something over the exam or
    # in place of it: the help window ignores Ctrl+W, and the F12 prompt links to
    # a denied settings page.
    $shortcuts = @{ disabled = @(
            'help_page', 'send_feedback', 'open_file', 'new_window', 'new_inprivate_window', 'new_tab'
            'history', 'downloads', 'favorites', 'favorite_this_tab', 'favorite_all_tabs'
            'show_favorites_bar_toggle', 'focus_favorites', 'dev_tools', 'dev_tools_console'
            'dev_tools_elements', 'dev_tools_toggle', 'view_source'
            'clear_browsing_data', 'settings_and_more_menu', 'focus_settings_and_more'
            'focus_address_bar', 'focus_search', 'sidebar_search_selected_text', 'profile'
            'duplicate_tab', 'reopen_tab', 'print', 'system_print', 'save_page'
            'web_select', 'read_aloud_toggle', 'immersive_reader_toggle', 'caret_browsing_toggle'
            'vertical_tabs_toggle', 'new_application_guard_window'
        ) }
    Set-ItemProperty -Path $edgeKey -Name 'ConfigureKeyboardShortcuts' -Value (ConvertTo-Json -InputObject $shortcuts -Compress) -Type String

    $clearListKey = "$edgeKey\ClearBrowsingDataOnExitList"
    if (-not (Test-Path $clearListKey)) {
        New-Item -Path $clearListKey -Force | Out-Null
    }
    foreach ($name in 'browsing_history', 'download_history', 'cookies_and_other_site_data', 'cached_images_and_files') {
        Set-ItemProperty -Path $clearListKey -Name $name -Value $name -Type String
    }

    $startupKey = "$edgeKey\RestoreOnStartupURLs"
    if (-not (Test-Path $startupKey)) {
        New-Item -Path $startupKey -Force | Out-Null
    }
    Set-ItemProperty -Path $startupKey -Name '1' -Value $KioskUrl -Type String
}

function Set-ExplorerRestriction {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$HiveRoot)

    if ($PSCmdlet.ShouldProcess($HiveRoot, 'set shell restrictions (NoRun, DisableCMD, DisableTaskMgr)')) {
        $explorerKey = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer"
        if (-not (Test-Path $explorerKey)) {
            New-Item -Path $explorerKey -Force | Out-Null
        }
        Set-ItemProperty -Path $explorerKey -Name 'NoRun' -Value 1 -Type DWord

        $systemKey = "$HiveRoot\Software\Policies\Microsoft\Windows\System"
        if (-not (Test-Path $systemKey)) {
            New-Item -Path $systemKey -Force | Out-Null
        }
        Set-ItemProperty -Path $systemKey -Name 'DisableCMD' -Value 1 -Type DWord

        $policiesSystemKey = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\System"
        if (-not (Test-Path $policiesSystemKey)) {
            New-Item -Path $policiesSystemKey -Force | Out-Null
        }
        Set-ItemProperty -Path $policiesSystemKey -Name 'DisableTaskMgr' -Value 1 -Type DWord
    }
}

function Remove-ExplorerRestriction {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$HiveRoot)

    if ($PSCmdlet.ShouldProcess($HiveRoot, 'remove shell restrictions')) {
        $explorerKey = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer"
        if (Test-Path $explorerKey) {
            Remove-ItemProperty -Path $explorerKey -Name 'NoRun' -ErrorAction SilentlyContinue
        }

        $systemKey = "$HiveRoot\Software\Policies\Microsoft\Windows\System"
        if (Test-Path $systemKey) {
            Remove-ItemProperty -Path $systemKey -Name 'DisableCMD' -ErrorAction SilentlyContinue
        }

        $policiesSystemKey = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\System"
        if (Test-Path $policiesSystemKey) {
            Remove-ItemProperty -Path $policiesSystemKey -Name 'DisableTaskMgr' -ErrorAction SilentlyContinue
        }
    }
}

function Remove-EdgePolicy {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$HiveRoot)

    $edgeKey = "$HiveRoot\Software\Policies\Microsoft\Edge"
    if ((Test-Path $edgeKey) -and $PSCmdlet.ShouldProcess($edgeKey, 'remove Edge policies')) {
        Remove-Item -Path $edgeKey -Recurse -Force
    }
}

function Set-KioskShell {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$HiveRoot,
        [Parameter(Mandatory)][string]$CommandLine
    )

    # The policy key, unlike Winlogon\Shell, is not writable by the student.
    $key = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\System"
    if ($PSCmdlet.ShouldProcess($key, 'replace the shell')) {
        if (-not (Test-Path $key)) {
            New-Item -Path $key -Force | Out-Null
        }
        Set-ItemProperty -Path $key -Name 'Shell' -Value $CommandLine -Type String
    }
}

function Remove-KioskShell {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$HiveRoot)

    $key = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\System"
    if ((Test-Path $key) -and $PSCmdlet.ShouldProcess($key, 'restore the shell')) {
        Remove-ItemProperty -Path $key -Name 'Shell' -ErrorAction SilentlyContinue
    }
}

function Set-AccessibilityHotkey {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$HiveRoot,
        [Parameter(Mandatory)][bool]$Enabled
    )

    # Windows' default flags, and the same flags without the hotkey bit (4).
    $flags = @{
        'StickyKeys'        = @('510', '506')
        'Keyboard Response' = @('126', '122')
        'ToggleKeys'        = @('62', '58')
    }
    $root = "$HiveRoot\Control Panel\Accessibility"
    if ($PSCmdlet.ShouldProcess($root, "set accessibility hotkeys enabled: $Enabled")) {
        foreach ($feature in $flags.GetEnumerator()) {
            $key = "$root\$($feature.Key)"
            if (-not (Test-Path $key)) {
                New-Item -Path $key -Force | Out-Null
            }
            $value = if ($Enabled) { $feature.Value[0] } else { $feature.Value[1] }
            Set-ItemProperty -Path $key -Name 'Flags' -Value $value -Type String
        }
    }
}

function Set-FirewallLockdown {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Sid,
        [Parameter(Mandatory)][string]$BlockRuleName
    )

    if (-not $PSCmdlet.ShouldProcess($BlockRuleName, 'replace firewall rule')) {
        return
    }

    # One rule: the student gets no outbound at all. The sync task runs as
    # SYSTEM, so an SMB exception would only let the student read other
    # devices' exam folders.
    Get-NetFirewallRule -DisplayName $BlockRuleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule

    New-NetFirewallRule -DisplayName $BlockRuleName `
        -Direction Outbound `
        -Action Block `
        -LocalUser "D:(A;;CC;;;$Sid)" | Out-Null
}

function Remove-FirewallLockdown {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$BlockRuleName)

    if ($PSCmdlet.ShouldProcess($BlockRuleName, 'remove firewall rule')) {
        Get-NetFirewallRule -DisplayName $BlockRuleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    }
}

function Set-ProctorDataAcl {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Path)

    if ($PSCmdlet.ShouldProcess($Path, 'restrict ACL to SYSTEM and Administrators')) {
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
            $identity = New-Object System.Security.Principal.SecurityIdentifier($sid)
            $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $identity, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
            $acl.AddAccessRule($rule)
        }
        Set-Acl -Path $Path -AclObject $acl
    }
}

function Install-ShareCredential {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][pscredential]$Credential,
        [Parameter(Mandatory)][string]$DataDir
    )

    if (-not $PSCmdlet.ShouldProcess("$DataDir\share.cred", 'store share credential')) {
        return
    }

    Add-Type -AssemblyName System.Security
    New-Item -Path $DataDir -ItemType Directory -Force | Out-Null
    Set-ProctorDataAcl -Path $DataDir

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Credential.GetNetworkCredential().Password)
    $blob = [System.Security.Cryptography.ProtectedData]::Protect(
        $bytes, $null, [System.Security.Cryptography.DataProtectionScope]::LocalMachine)
    $content = $Credential.UserName + "`n" + [Convert]::ToBase64String($blob)
    Set-Content -Path (Join-Path $DataDir 'share.cred') -Value $content -Encoding ASCII
}

function Install-ConsoleToken {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Token,
        [Parameter(Mandatory)][string]$DataDir
    )

    if (-not $PSCmdlet.ShouldProcess("$DataDir\console.cred", 'store console token')) {
        return
    }

    Add-Type -AssemblyName System.Security
    New-Item -Path $DataDir -ItemType Directory -Force | Out-Null
    Set-ProctorDataAcl -Path $DataDir

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Token)
    $blob = [System.Security.Cryptography.ProtectedData]::Protect(
        $bytes, $null, [System.Security.Cryptography.DataProtectionScope]::LocalMachine)
    Set-Content -Path (Join-Path $DataDir 'console.cred') -Value ([Convert]::ToBase64String($blob)) -Encoding ASCII
}

function Read-ConsoleToken {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$DataDir)

    $path = Join-Path $DataDir 'console.cred'
    if (-not (Test-Path $path)) {
        return $null
    }
    Add-Type -AssemblyName System.Security
    $blob = [Convert]::FromBase64String((Get-Content $path -Raw).Trim())
    $bytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
        $blob, $null, [System.Security.Cryptography.DataProtectionScope]::LocalMachine)
    return [System.Text.Encoding]::UTF8.GetString($bytes)
}

function Save-ProctorInstallInfo {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]$Config,
        [bool]$UrlAclCreated = $false,
        $UrlAclSddl = $false
    )

    # The port lives here so uninstall removes the URL ACL install added,
    # even when uninstall is called with only -UserName. urlAclCreated
    # records whether the reservation is Proctor's to delete. check and repair
    # run from settings, which holds no secret. installedAt tells check
    # whether Windows has restarted since.
    $path = Join-Path $Config.DataDir 'install.json'
    if ($PSCmdlet.ShouldProcess($path, 'write install metadata')) {
        New-Item -Path $Config.DataDir -ItemType Directory -Force | Out-Null
        Set-ProctorDataAcl -Path $Config.DataDir
        $settings = [ordered]@{
            server = $Config.Server; share = $Config.Share; userPrefix = $Config.UserPrefix
            deviceNumber = $Config.DeviceNumber; examTitle = $Config.ExamTitle; language = $Config.Language
            shareUser = $Config.ShareUser; port = $Config.Port
            consoleUrl = $Config.ConsoleUrl; consoleFingerprint = $Config.ConsoleFingerprint
        }
        [ordered]@{
            port = $Config.Port; urlAclCreated = $UrlAclCreated; urlAclSddl = $UrlAclSddl
            installedAt = [datetimeoffset]::Now.ToString('o'); settings = $settings
        } | ConvertTo-Json | Set-Content -Path $path -Encoding UTF8
    }
}

function Read-ProctorInstallInfo {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$DataDir)

    # Missing metadata means an install predates it and the caller falls back
    # to the configured port. An existing but unreadable file must fail loud:
    # guessing the port can leave the real URL ACL behind.
    # Absence must be confirmed, not inferred from an error: an access error
    # on the file or its folder is a failure, never "no metadata".
    $path = Join-Path $DataDir 'install.json'
    if (-not (Test-Path -LiteralPath $path -ErrorAction Stop)) {
        return $null
    }
    try {
        $info = Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "Cannot read install metadata at $path : $($_.Exception.Message). Pass -Port explicitly or fix the file."
    }
    $port = 0
    if ($null -eq $info -or $null -eq $info.port -or
        -not [int]::TryParse([string]$info.port, [ref]$port) -or
        $port -lt 1 -or $port -gt 65535) {
        throw "Install metadata at $path has an invalid port '$($info.port)'. Pass -Port explicitly or fix the file."
    }
    # Older installs record no urlAclCreated; a missing flag must read as
    # false so uninstall never deletes a reservation it cannot prove is ours.
    $aclProperty = $info.PSObject.Properties['urlAclCreated']
    if ($null -eq $aclProperty) {
        $info | Add-Member -NotePropertyName urlAclCreated -NotePropertyValue $false
    }
    elseif ($aclProperty.Value -isnot [bool]) {
        throw "Install metadata at $path has an invalid urlAclCreated '$($info.urlAclCreated)'; it must be true or false. Fix the file."
    }
    $sddlProperty = $info.PSObject.Properties['urlAclSddl']
    if ($null -eq $sddlProperty) {
        $info | Add-Member -NotePropertyName urlAclSddl -NotePropertyValue $false
    }
    else {
        $sddl = $sddlProperty.Value
        $isValid = ($sddl -is [string] -and -not [string]::IsNullOrWhiteSpace($sddl)) -or
            ($sddl -is [bool] -and -not $sddl)
        if (-not $isValid) {
            throw "Install metadata at $path has an invalid urlAclSddl '$sddl'; it must be an SDDL string or false. Fix the file."
        }
    }
    if ($info.urlAclCreated -eq $true -and $info.urlAclSddl -isnot [string]) {
        throw "Install metadata at $path records urlAclCreated but no urlAclSddl. Fix the file."
    }
    return $info
}

function Remove-ProctorData {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$DataDir)

    if ((Test-Path -LiteralPath $DataDir -ErrorAction Stop) -and $PSCmdlet.ShouldProcess($DataDir, 'remove proctor data')) {
        Remove-Item $DataDir -Recurse -Force
    }
}

function Invoke-SystemTask {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$TaskName,
        [Parameter(Mandatory)][string]$Arguments,
        [Parameter(Mandatory)][string]$ResultPath
    )

    # The MDM WMI bridge only accepts calls from a SYSTEM token, so the apply
    # and clear run inside a one-shot scheduled task and report through a file.
    if (Test-Path $ResultPath) {
        Remove-Item $ResultPath -Force
    }

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -ExecutionPolicy Bypass $Arguments"
    $principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' `
        -LogonType ServiceAccount -RunLevel Highest

    if (-not $PSCmdlet.ShouldProcess($TaskName, 'run as SYSTEM')) {
        return
    }

    Register-ScheduledTask -TaskName $TaskName -Action $action -Principal $principal | Out-Null
    try {
        Start-ScheduledTask -TaskName $TaskName
        $deadline = (Get-Date).AddMinutes(2)
        do {
            Start-Sleep -Seconds 2
            $state = (Get-ScheduledTask -TaskName $TaskName).State
        } while ($state -eq 'Running' -and (Get-Date) -lt $deadline)
    }
    finally {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    }

    if (-not (Test-Path $ResultPath)) {
        throw "System task '$TaskName' produced no result at $ResultPath (last state: $state)"
    }
    $result = (Get-Content -Path $ResultPath -Raw).Trim()
    if ($result -ne 'ok') {
        throw $result
    }
}

function Set-AssignedAccessKiosk {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]$Config,
        [Parameter(Mandatory)][string]$HelperPath
    )

    $edgePath = Get-EdgeInstallPath
    $xml = ConvertTo-AssignedAccessXml -UserName $Config.UserName -KioskUrl $Config.KioskUrl -EdgePath $edgePath

    New-Item -Path $Config.DataDir -ItemType Directory -Force | Out-Null
    Set-ProctorDataAcl -Path $Config.DataDir
    $xmlPath = Join-Path $Config.DataDir 'assigned-access.xml'
    Set-Content -Path $xmlPath -Value $xml -Encoding UTF8

    Invoke-SystemTask -TaskName 'ProctorAssignedAccessApply' `
        -Arguments "-File `"$HelperPath`" -Apply `"$xmlPath`" -Result `"$($Config.DataDir)\aa-result.txt`"" `
        -ResultPath "$($Config.DataDir)\aa-result.txt"
}

function Clear-AssignedAccessKiosk {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DataDir,
        [Parameter(Mandatory)][string]$HelperPath
    )

    New-Item -Path $DataDir -ItemType Directory -Force | Out-Null
    Set-ProctorDataAcl -Path $DataDir

    Invoke-SystemTask -TaskName 'ProctorAssignedAccessClear' `
        -Arguments "-File `"$HelperPath`" -Clear -Result `"$DataDir\aa-clear.txt`"" `
        -ResultPath "$DataDir\aa-clear.txt"
}

function Install-KioskFile {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]$Config,
        [Parameter(Mandatory)][string]$SourceRoot
    )

    $values = @{
        ExamTitle   = $Config.ExamTitle
        UserName    = $Config.UserName
        Language    = $Config.Language
        NetworkPath = $Config.NetworkPath
    }

    foreach ($name in 'index.html', 'sync-exam.ps1') {
        $source = Join-Path $SourceRoot "apps\laptop\src\$name"
        $content = Get-Content -Path $source -Raw -Encoding UTF8
        # Escaping is per file type: HTML values must not become markup;
        # ps1 templates place tokens inside single-quoted strings, so the
        # only escape needed is a doubled quote.
        $escaped = @{}
        foreach ($key in $values.Keys) {
            if ($name -eq 'index.html') {
                $escaped[$key] = [System.Net.WebUtility]::HtmlEncode([string]$values[$key])
            } else {
                $escaped[$key] = ([string]$values[$key]) -replace "'", "''"
            }
        }
        $filled = Expand-ProctorTemplate -Text $content -Values $escaped
        $destination = Join-Path $Config.KioskDir $name
        if ($PSCmdlet.ShouldProcess($destination, 'write file')) {
            Set-Content -Path $destination -Value $filled -Encoding UTF8
        }
    }

    # The server and its module carry no template tokens and are copied as-is.
    foreach ($source in 'apps\laptop\src\server.ps1', 'apps\laptop\src\shell.ps1', 'packages\core\proctor.psm1') {
        $name = Split-Path $source -Leaf
        $destination = Join-Path $Config.KioskDir $name
        if ($PSCmdlet.ShouldProcess($destination, 'write file')) {
            Copy-Item -Path (Join-Path $SourceRoot $source) -Destination $destination -Force
        }
    }
}

function Register-SyncTask {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$TaskName,
        [Parameter(Mandatory)][string]$ScriptPath
    )

    if (-not $PSCmdlet.ShouldProcess($TaskName, 'register scheduled task')) {
        return
    }

    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($existing) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    }

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`""
    $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 1)
    $trigger.Repetition.StopAtDurationEnd = $false

    # SYSTEM: an S4U token carries no network credentials, and Windows 11 24H2
    # refuses guest and anonymous SMB by default. SYSTEM connects to the share
    # with the credential stored under $DataDir.
    $principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable

    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
        -Principal $principal -Settings $settings | Out-Null
}

function Register-ServerTask {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$TaskName,
        [Parameter(Mandatory)][string]$ScriptPath,
        [Parameter(Mandatory)][int]$Port
    )

    if (-not $PSCmdlet.ShouldProcess($TaskName, 'register scheduled task')) {
        return
    }

    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.State -eq 'Running') {
            Stop-ScheduledTask -TaskName $TaskName
        }
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    }

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`" -Port $Port"
    $trigger = New-ScheduledTaskTrigger -AtStartup

    # SYSTEM decides the phase: the student account can neither change the
    # clock the phase calculation trusts nor read the exam window early.
    $principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -StartWhenAvailable -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
        -ExecutionTimeLimit ([TimeSpan]::Zero)

    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
        -Principal $principal -Settings $settings | Out-Null
}

function Remove-ProctorTask {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$TaskName)

    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task -and $PSCmdlet.ShouldProcess($TaskName, 'unregister scheduled task')) {
        if ($task.State -eq 'Running') {
            Stop-ScheduledTask -TaskName $TaskName
        }
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    }
}

function Read-UrlAclRegistry {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    # HTTP.sys names each URL reservation value by the reserved URL. Its data
    # is the SDDL as a string or a binary security descriptor, depending on
    # the Windows build, so both are read as SDDL. Only a missing key means no
    # reservations; any other read error throws.
    $map = @{}
    $path = 'HKLM:\SYSTEM\CurrentControlSet\Services\HTTP\Parameters\UrlAclInfo'
    if (-not (Test-Path -LiteralPath $path -ErrorAction Stop)) {
        return $map
    }
    $key = Get-Item -LiteralPath $path -ErrorAction Stop
    foreach ($name in $key.GetValueNames()) {
        $value = $key.GetValue($name)
        if ($value -is [byte[]]) {
            $value = (New-Object System.Security.AccessControl.RawSecurityDescriptor -ArgumentList $value, 0).GetSddlForm(
                [System.Security.AccessControl.AccessControlSections]::All)
        }
        $map[$name] = [string]$value
    }
    return $map
}

function Get-UrlAclReservation {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Prefix)

    # $null when no reservation exists; otherwise the stored prefix and the
    # SDDL, for the caller's ownership decision and error messages.
    $reservations = Read-UrlAclRegistry
    $name = $reservations.Keys | Where-Object { $_ -ieq $Prefix } | Select-Object -First 1
    if (-not $name) {
        return $null
    }
    $sddl = $reservations[$name]
    # User is only for messages: translate each SID, keep the SID on failure.
    $user = [regex]::Matches($sddl, 'S-\d+(-\d+)*') | ForEach-Object {
        try {
            ([System.Security.Principal.SecurityIdentifier]$_.Value).Translate([System.Security.Principal.NTAccount]).Value
        }
        catch { $_.Value }
    } | Select-Object -Unique
    return [pscustomobject]@{ Prefix = $name; User = ($user -join ', '); Sddl = $sddl }
}

function Get-ProctorUrlAclSddl {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    # The exact ACL Proctor writes on the URL reservation: grant GENERIC
    # EXECUTE (listen) to SYSTEM and nothing else. Ownership checks compare
    # against this string, so it is also passed to netsh on create.
    return 'D:(A;;GX;;;SY)'
}

function Get-UrlAclPlan {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [bool]$Exists,
        [string]$Sddl,
        $PriorInfo,
        [Parameter(Mandatory)][int]$Port
    )

    # Proctor owns the reservation only when a previous install recorded
    # that it created it for this same port and the current ACL still is
    # exactly what install wrote. Anything else that exists may belong to
    # another application or an administrator.
    if (-not $Exists) {
        return 'Create'
    }
    if ($null -ne $PriorInfo -and $PriorInfo.urlAclCreated -eq $true -and
        [int]$PriorInfo.port -eq $Port -and
        [string]$PriorInfo.urlAclSddl -eq $Sddl) {
        return 'Keep'
    }
    return 'Fail'
}

function Test-PortChangeAllowed {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        $PriorInfo,
        [Parameter(Mandatory)][int]$Port
    )

    # A recorded port is the port of a previous install: reinstalling on a
    # different one would orphan its URL reservation, so it must refuse.
    if ($null -eq $PriorInfo) {
        return $true
    }
    return [int]$PriorInfo.port -eq $Port
}

function Get-KioskUrlPlan {
    # What install will do with the kiosk's URL reservation. Throws when this
    # laptop cannot take these settings, before anything has changed.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)]$Config)

    $priorInfo = $null
    if (Test-Path (Join-Path $Config.DataDir 'install.json')) {
        try { $priorInfo = Read-ProctorInstallInfo -DataDir $Config.DataDir }
        catch { throw 'unreadable install.json; run uninstall.ps1 first' }
    }
    # A recorded port is the port of a previous install: a different one would
    # orphan its URL reservation, so a port change requires an uninstall first.
    if (-not (Test-PortChangeAllowed -PriorInfo $priorInfo -Port $Config.Port)) {
        throw "proctor is installed on port $($priorInfo.port); run uninstall.ps1 before installing on port $($Config.Port)"
    }
    # A foreign reservation on the port means the kiosk server can never listen.
    $reservation = Get-UrlAclReservation -Prefix $Config.KioskUrl
    $plan = Get-UrlAclPlan -Exists ($null -ne $reservation) -Sddl $reservation.Sddl -PriorInfo $priorInfo -Port $Config.Port
    if ($plan -eq 'Fail') {
        throw "URL prefix $($Config.KioskUrl) is already reserved by $($reservation.User) (netsh http show urlacl url=$($Config.KioskUrl)). Pick a different -Port or remove that reservation."
    }
    return $plan
}

function Get-LogonNotice {
    # Windows shows a logon notice before it signs anyone in, which stops
    # the student's automatic sign-in.
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $policy = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction Stop
    # A stock Windows 11 holds one NUL character in the empty notice text.
    return "$($policy.legalnoticecaption)$($policy.legalnoticetext)".Replace("`0", '').Trim()
}

function Add-KioskUrlAcl {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Prefix,
        [Parameter(Mandatory)][ValidateSet('Create', 'Keep')][string]$Plan
    )

    # Returns $true when the reservation exists and is Proctor's after the
    # call. 'Keep' means the caller already proved the existing reservation
    # is Proctor's through install.json, so it must not be rewritten.
    if (-not $PSCmdlet.ShouldProcess($Prefix, 'reserve URL for SYSTEM')) {
        return $false
    }
    if ($Plan -eq 'Keep') {
        return $true
    }
    & netsh.exe http add urlacl "url=$Prefix" "sddl=$(Get-ProctorUrlAclSddl)" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "netsh could not reserve $Prefix for SYSTEM"
    }
    return $true
}

function Test-UrlAclRemoval {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        $InstallInfo,
        [string]$Sddl
    )

    # Uninstall may delete the URL reservation only when this install wrote
    # it and the ACL is still the exact SDDL install recorded; anything else
    # belongs to another application or an administrator.
    return ($null -ne $InstallInfo -and $InstallInfo.urlAclCreated -eq $true -and
        [string]$InstallInfo.urlAclSddl -eq $Sddl)
}

function Remove-KioskUrlAcl {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Prefix)

    if ($PSCmdlet.ShouldProcess($Prefix, 'remove URL reservation')) {
        # The caller proves ownership through install.json before calling.
        if (Get-UrlAclReservation -Prefix $Prefix) {
            & netsh.exe http delete urlacl "url=$Prefix" | Out-Null
            if ($LASTEXITCODE -ne 0) {
                throw "netsh could not delete the reservation for $Prefix"
            }
        }
    }
}

function Remove-UserLockdown {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Sid)

    # On a partial install there may be no profile yet; nothing to clean.
    if (-not (Get-CimInstance Win32_UserProfile -Filter "SID='$Sid'" -ErrorAction SilentlyContinue) -and
        -not (Test-Path "Registry::HKEY_USERS\$Sid")) {
        return
    }

    $hive = Mount-UserHive -Sid $Sid
    try {
        Remove-EdgePolicy -HiveRoot $hive.Root
        Remove-ExplorerRestriction -HiveRoot $hive.Root
        Remove-KioskShell -HiveRoot $hive.Root
        Set-AccessibilityHotkey -HiveRoot $hive.Root -Enabled $true
    }
    finally {
        Dismount-UserHive -Hive $hive
    }
}

function Stop-UserSession {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$UserName)

    $owned = @(Get-Process -IncludeUserName -ErrorAction SilentlyContinue |
        Where-Object { $_.UserName -and ($_.UserName -split '\\')[-1] -eq $UserName })
    $sessions = @($owned | Where-Object { $_.SessionId -gt 0 } |
        Select-Object -ExpandProperty SessionId -Unique)
    if ($sessions) {
        if (-not ('Proctor.NativeSessions' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Proctor {
    public static class NativeSessions {
        [DllImport("wtsapi32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool WTSLogoffSession(IntPtr server, int sessionId, bool wait);
        [DllImport("wtsapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool WTSQuerySessionInformation(IntPtr server, int sessionId, int infoClass, out IntPtr buffer, out int bytes);
        [DllImport("wtsapi32.dll")]
        private static extern void WTSFreeMemory(IntPtr buffer);
        public static string UserName(int sessionId) {
            IntPtr buffer;
            int bytes;
            if (!WTSQuerySessionInformation(IntPtr.Zero, sessionId, 5, out buffer, out bytes))
                throw new System.ComponentModel.Win32Exception();
            try { return Marshal.PtrToStringUni(buffer); }
            finally { WTSFreeMemory(buffer); }
        }
    }
}
'@
        }
        foreach ($sessionId in $sessions) {
            if ([Proctor.NativeSessions]::UserName($sessionId) -ne $UserName) { continue }
            if ($PSCmdlet.ShouldProcess($UserName, "log off session $sessionId")) {
                if (-not [Proctor.NativeSessions]::WTSLogoffSession([IntPtr]::Zero, $sessionId, $true)) {
                    throw "Could not log off session $sessionId for ${UserName}: $([ComponentModel.Win32Exception]::new().Message)"
                }
            }
        }
    }

    foreach ($process in $owned) {
        if ($PSCmdlet.ShouldProcess("$($process.Name) ($($process.Id))", 'stop student process')) {
            Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        }
    }
}

function Remove-UserProfile {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Sid,
        [int]$TimeoutSeconds = 60
    )

    # The User Profile Service unloads a hive some seconds after its last
    # logon session ends; until then deletion fails with 0x80070020.
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ($true) {
        $userProfile = Get-CimInstance Win32_UserProfile -Filter "SID='$Sid'" -ErrorAction SilentlyContinue
        if ($null -eq $userProfile -or -not $PSCmdlet.ShouldProcess($Sid, 'remove profile')) {
            return
        }
        try {
            $userProfile | Remove-CimInstance -ErrorAction Stop
            return
        }
        catch {
            if ((Get-Date) -ge $deadline) {
                $loaded = @("Registry::HKEY_USERS\$Sid", "Registry::HKEY_LOCAL_MACHINE\ProctorHive_$Sid") | Where-Object { Test-Path $_ }
                throw "Profile $Sid is still loaded after $TimeoutSeconds s (hives loaded: $($loaded -join ', ')): $($_.Exception.Message)"
            }
            & reg.exe unload "HKU\$Sid" 2>$null | Out-Null
            & reg.exe unload "HKU\$($Sid)_Classes" 2>$null | Out-Null
            Start-Sleep -Seconds 3
        }
    }
}

function Remove-StudentAccount {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$UserName
    )

    $user = Get-LocalUser -Name $UserName -ErrorAction SilentlyContinue
    if ($null -eq $user) {
        return
    }

    if (-not $PSCmdlet.ShouldProcess($UserName, 'remove local account and profile')) {
        return
    }

    Stop-UserSession -UserName $UserName
    Remove-UserProfile -Sid $user.SID.Value

    Remove-LocalUser -Name $UserName

    $leftover = "C:\Users\$UserName"
    if (Test-Path $leftover) {
        Remove-Item $leftover -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Remove-KioskFolder {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Path)

    if ((Test-Path -LiteralPath $Path -ErrorAction Stop) -and $PSCmdlet.ShouldProcess($Path, 'remove kiosk folder')) {
        Remove-Item $Path -Recurse -Force
    }
}

Export-ModuleMember -Function @(
    'Get-ConfigValue',
    'Read-ProctorConfigFile',
    'Resolve-ProctorConfig',
    'Get-ConsoleTokenFromFile',
    'Read-ProctorSetting',
    'Get-KioskUrlPlan',
    'Get-LogonNotice',
    'Get-UninstallUserName',
    'Expand-ProctorTemplate',
    'Get-ExamState',
    'Test-ExamPdfServable',
    'ConvertFrom-Iso8601',
    'Get-ExamClock',
    'Get-ConsoleClockOffset',
    'Read-ConsoleHeartbeat',
    'Test-ConsoleAuthorization',
    'Get-ConsoleFlag',
    'Get-ConsoleDeviceRow',
    'Add-ConsoleFlagSince',
    'Set-SyncStatus',
    'Get-SyncStatus',
    'Resolve-ExamVersion',
    'Get-ExamVersionsToPrune',
    'Test-ExamVersionChanged',
    'Test-UrlAclRemoval',
    'Get-LockdownMode',
    'Get-WindowsEditionId',
    'Get-EdgeInstallPath',
    'Get-KioskCommandLine',
    'ConvertTo-AssignedAccessXml',
    'Enable-TaskHistory',
    'New-KioskFolder',
    'Set-KioskAcl',
    'Set-StudentAccount',
    'New-LocalProfile',
    'Set-AutoLogon',
    'Clear-AutoLogon',
    'Mount-UserHive',
    'Dismount-UserHive',
    'Set-EdgePolicy',
    'Remove-EdgePolicy',
    'Set-ExplorerRestriction',
    'Remove-ExplorerRestriction',
    'Set-KioskShell',
    'Remove-KioskShell',
    'Set-AccessibilityHotkey',
    'Set-FirewallLockdown',
    'Remove-FirewallLockdown',
    'Set-ProctorDataAcl',
    'Install-ShareCredential',
    'Install-ConsoleToken',
    'Read-ConsoleToken',
    'Get-CertificateFingerprint',
    'Invoke-ConsoleRequest',
    'Save-ProctorInstallInfo',
    'Read-ProctorInstallInfo',
    'Remove-ProctorData',
    'Invoke-SystemTask',
    'Set-AssignedAccessKiosk',
    'Clear-AssignedAccessKiosk',
    'Install-KioskFile',
    'Register-SyncTask',
    'Register-ServerTask',
    'Remove-ProctorTask',
    'Get-UrlAclReservation',
    'Get-ProctorUrlAclSddl',
    'Get-UrlAclPlan',
    'Test-PortChangeAllowed',
    'Add-KioskUrlAcl',
    'Remove-KioskUrlAcl',
    'Remove-UserLockdown',
    'Remove-StudentAccount',
    'Remove-KioskFolder'
)
