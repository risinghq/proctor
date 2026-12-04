# Renders the student and room pages with sample data into docs/images.
# Headless browsers do not paint their PDF viewer, so an HTML sheet stands in
# for the exam PDF.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'browser.ps1')
. (Join-Path $root 'apps/room/page.ps1')
Import-Module (Join-Path $root 'packages/core/proctor.psm1') -Force

$browser = Find-Browser
if (-not $browser) { throw 'screenshots need Edge, Chrome or Chromium' }
$images = Join-Path $root 'docs/images'
$work = Join-Path ([IO.Path]::GetTempPath()) "proctor-screenshots-$PID"
New-Item -ItemType Directory -Force -Path $images, $work | Out-Null

function Get-HtmlAnswer {
    param([string]$Html)
    @{ Bytes = [Text.Encoding]::UTF8.GetBytes($Html); ContentType = 'text/html; charset=utf-8' }
}

$sheet = @'
<!DOCTYPE html>
<meta charset="utf-8">
<style>
    body { margin: 0; background: #e6e6e6; font: 17px/1.5 Georgia, serif; color: #222; }
    main { width: 640px; margin: 4px auto; padding: 88px 80px; min-height: 900px; background: #fff; }
    h1 { margin: 0; font-size: 28px; }
    li { margin-top: 28px; }
</style>
<main>
    <h1>Math midterm</h1>
    <p>Sample exam. Answer on the paper sheet.</p>
    <ol>
        <li>Solve for x: 3x + 7 = 31.</li>
        <li>A rectangle has a perimeter of 36 cm. Its length is twice its width. Find its area.</li>
        <li>Factor x&sup2; &minus; 5x + 6.</li>
        <li>Find the slope of the line through (1, 2) and (4, 11).</li>
        <li>A price rises by 20% and then falls by 20%. How does it compare with the first price?</li>
    </ol>
</main>
'@

try {
    $config = [pscustomobject]@{
        ExamTitle   = 'Math midterm'
        UserName    = 'Student-01'
        Language    = 'en'
        NetworkPath = '\\files\exams\Device 01'
        KioskDir    = $work
    }
    Install-KioskFile -Config $config -SourceRoot $root
    $kiosk = Get-HtmlAnswer -Html ([IO.File]::ReadAllText((Join-Path $work 'index.html')))
    $exam = Get-HtmlAnswer -Html $sheet

    $views = @(
        @{ Name = 'student-waiting'; State = @{ phase = 'waiting'; secondsUntilOpen = 754 } }
        @{ Name = 'student-open'; State = @{ phase = 'open'; secondsLeft = 2712; pdfVersion = 'sample' } }
        @{ Name = 'student-warning'; State = @{ phase = 'open'; secondsLeft = 247; pdfVersion = 'sample' } }
        @{ Name = 'student-closed'; State = @{ phase = 'closed' } }
    )
    foreach ($view in $views) {
        $state = @{ title = 'Math midterm'; secondsUntilOpen = $null; secondsLeft = $null; pdfVersion = $null }
        foreach ($key in $view.State.Keys) { $state[$key] = $view.State[$key] }
        Save-PageScreenshot -Browser $browser -Seconds 8 -WorkDir $work -Width 1280 -Height 720 `
            -Path (Join-Path $images "$($view.Name).png") -Respond {
            param($path)
            if ($path -eq '/') { return $kiosk }
            if ($path -eq '/state') { return Get-JsonAnswer -Value $state }
            if ($path -eq '/exam.pdf') { return $exam }
            return @{ Status = 404 }
        }
    }

    $now = [datetimeoffset]::UtcNow
    function Get-SampleDevice {
        param([string]$Number, [string]$Mode, [string[]]$Flags = @())
        $since = @{}
        foreach ($flag in $Flags) { $since[$flag] = $now.AddMinutes(-3).ToString('o') }
        @{ device = $Number; lastSeen = $now.ToString('o'); phase = 'open'; pdfVersion = '9F2C41AB'
            lockdownMode = $Mode; clockOffset = 0; flags = $Flags; flagSince = $since }
    }
    $missing = Get-SampleDevice -Number '04' -Mode $null -Flags 'offline'
    $missing.lastSeen = $null
    $missing.phase = $null
    $missing.pdfVersion = $null
    $devices = @(
        Get-SampleDevice -Number '01' -Mode 'AssignedAccess'
        Get-SampleDevice -Number '02' -Mode 'RegistryLockdown'
        Get-SampleDevice -Number '03' -Mode 'AssignedAccess' -Flags 'page-silent'
        $missing
    )
    $folders = @('Device 01', 'Device 02', 'Device 03', 'Device 04')
    $published = @{ folders = $folders; exams = @(@{
                id = 'a' * 32; title = 'Math midterm'; folders = $folders
                opensAt = $now.AddMinutes(-15).ToString('o'); closesAt = $now.AddMinutes(45).ToString('o') }) }
    $files = Get-ConsolePage -Language en -SessionKey 'sample'
    Save-PageScreenshot -Browser $browser -Seconds 6 -WorkDir $work -Width 1280 -Height 580 `
        -Path (Join-Path $images 'console.png') -Respond {
        param($path)
        if ($files.ContainsKey($path)) { return $files[$path] }
        if ($path -eq '/publication') { return Get-JsonAnswer -Value $published }
        if ($path -eq '/devices') { return Get-JsonAnswer -Value $devices }
        return @{ Status = 404 }
    }
}
finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
Get-ChildItem -LiteralPath $images -Filter *.png | Select-Object Name, Length
