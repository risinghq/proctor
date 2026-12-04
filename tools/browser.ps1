# Loads a page in headless Edge or Chrome, for the browser tests and the
# screenshots.

function Find-Browser {
    @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
        (Get-Command google-chrome, chromium, microsoft-edge -CommandType Application -ErrorAction SilentlyContinue |
            Select-Object -First 1 -ExpandProperty Source)
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}

function Close-BrowserRun {
    # On Windows, helper processes can outlive the browser and keep files of
    # the run open, which fails the removal of the test folder.
    param([System.Diagnostics.Process]$Process, [string]$Run)

    if (-not $Process.HasExited) { $Process.Kill() }
    if ($env:OS -ne 'Windows_NT') { return }
    $mark = "*$(Split-Path -Leaf $Run)*"
    $helpers = @(Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like $mark })
    foreach ($helper in $helpers) {
        Stop-Process -Id $helper.ProcessId -Force -ErrorAction SilentlyContinue
        Wait-Process -Id $helper.ProcessId -Timeout 10 -ErrorAction SilentlyContinue
    }
}

function Invoke-PageRun {
    # Loads / for Seconds of page time and returns what the browser printed.
    # Output says what to produce. Respond is called with each requested path
    # and returns @{ Bytes; ContentType } or @{ Status }.
    param([string]$Browser, [scriptblock]$Respond, [int]$Seconds, [string]$WorkDir, [string[]]$Output)

    $probe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $probe.Start()
    $port = $probe.LocalEndpoint.Port
    $probe.Stop()
    $listener = New-Object System.Net.HttpListener
    $listener.Prefixes.Add("http://localhost:$port/")
    $listener.Start()

    $run = Join-Path $WorkDir ([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $run | Out-Null
    $out = Join-Path $run 'stdout.txt'
    # A basic password store keeps Linux Chrome from waiting on a locked keyring.
    $arguments = @('--headless', '--disable-gpu', '--no-first-run', '--password-store=basic',
        "--user-data-dir=`"$(Join-Path $run 'profile')`"", "--virtual-time-budget=$($Seconds * 1000)") +
        $Output + "http://localhost:$port/"
    $process = Start-Process -FilePath $Browser -PassThru -RedirectStandardOutput $out `
        -RedirectStandardError (Join-Path $run 'browser.log') -ArgumentList $arguments
    try {
        $deadline = (Get-Date).AddSeconds(60)
        $pending = $listener.GetContextAsync()
        while (-not $process.HasExited) {
            if ((Get-Date) -gt $deadline) { throw 'the browser did not finish within 60 s' }
            if (-not $pending.Wait(100)) { continue }
            $context = $pending.Result
            $pending = $listener.GetContextAsync()
            $answer = & $Respond $context.Request.Url.AbsolutePath
            if ($answer.Status) { $context.Response.StatusCode = $answer.Status }
            else {
                $context.Response.ContentType = $answer.ContentType
                $context.Response.OutputStream.Write($answer.Bytes, 0, $answer.Bytes.Length)
            }
            $context.Response.Close()
        }
        $process.WaitForExit()
    }
    finally {
        Close-BrowserRun -Process $process -Run $run
        $listener.Close()
    }
    return Get-Content -LiteralPath $out -Raw -Encoding UTF8
}

function Get-PageDom {
    param([string]$Browser, [scriptblock]$Respond, [int]$Seconds, [string]$WorkDir)

    Invoke-PageRun @PSBoundParameters -Output '--dump-dom'
}

function Save-PageScreenshot {
    param([string]$Browser, [scriptblock]$Respond, [int]$Seconds, [string]$WorkDir,
        [string]$Path, [int]$Width, [int]$Height)

    $null = Invoke-PageRun -Browser $Browser -Respond $Respond -Seconds $Seconds -WorkDir $WorkDir `
        -Output "--screenshot=`"$Path`"", "--window-size=$Width,$Height", '--hide-scrollbars'
    if (-not (Test-Path -LiteralPath $Path)) { throw "the browser wrote no screenshot to $Path" }
}

function Get-JsonAnswer {
    param([object]$Value)
    @{ Bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Value -Depth 4 -Compress))
        ContentType = 'application/json' }
}
