[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Pdf,
    [Parameter(Mandatory)][string]$SharePath,
    [Parameter(Mandatory)][string[]]$DeviceFolder,
    [Parameter(Mandatory)][string]$Title,
    [Parameter(Mandatory)][datetimeoffset]$OpensAt,
    [Parameter(Mandatory)][datetimeoffset]$ClosesAt
)

$ErrorActionPreference = 'Stop'
if ($ClosesAt -le $OpensAt) { throw 'The closing time must be after the opening time.' }
if ([string]::IsNullOrWhiteSpace($Title)) { throw 'The exam title is required.' }
if (-not (Test-Path -LiteralPath $Pdf -PathType Leaf)) { throw 'The PDF file does not exist.' }
if ([IO.Path]::GetExtension($Pdf) -ine '.pdf') { throw 'The exam must be a PDF file.' }
if (-not (Test-Path -LiteralPath $SharePath -PathType Container)) { throw 'The share is not reachable.' }
foreach ($folder in $DeviceFolder) {
    if ($folder -notmatch '^(Device|Dispositivo) [0-9]{2}$') { throw "Invalid device folder: $folder" }
    if (-not (Test-Path -LiteralPath (Join-Path $SharePath $folder) -PathType Container)) {
        throw "Device folder does not exist: $folder"
    }
}

$version = [guid]::NewGuid().ToString('N')
$schedule = @{ title = $Title; opensAt = $OpensAt.ToString('o'); closesAt = $ClosesAt.ToString('o') } |
    ConvertTo-Json -Compress
foreach ($folder in $DeviceFolder) {
    try {
    $device = Join-Path $SharePath $folder
    $target = Join-Path (Join-Path $device 'publications') $version
    New-Item -Path $target -ItemType Directory -Force | Out-Null
    Copy-Item -LiteralPath $Pdf -Destination (Join-Path $target 'Exam.pdf')
    Set-Content -LiteralPath (Join-Path $target 'exam.json') -Value $schedule -Encoding UTF8
    $pointer = Join-Path $device 'publication.txt'
    $temporary = Join-Path $device ("publication-$version.tmp")
    Set-Content -LiteralPath $temporary -Value $version -Encoding ASCII -NoNewline
    if (Test-Path -LiteralPath $pointer) {
        [IO.File]::Replace($temporary, $pointer, [NullString]::Value)
    } else {
        [IO.File]::Move($temporary, $pointer)
    }
    Write-Output "$folder published $version"
    }
    catch { throw "Publication stopped at $folder. Earlier devices may already have received it. $($_.Exception.Message)" }
}
