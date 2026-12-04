BeforeDiscovery {
    $candidates = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
        (Get-Command google-chrome, chromium, microsoft-edge -CommandType Application -ErrorAction SilentlyContinue |
            Select-Object -First 1 -ExpandProperty Source)
    )
    $script:browserPath = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}

Describe 'kiosk page in a browser' -Skip:(-not $script:browserPath) -ForEach @{ Browser = $script:browserPath } {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '..\packages\core\proctor.psm1') -Force
        $config = [pscustomobject]@{
            ExamTitle   = 'Midterm'
            UserName    = 'Student-01'
            Language    = 'en'
            NetworkPath = '\\files\exams\Device 01'
            KioskDir    = $TestDrive
        }
        Install-KioskFile -Config $config -SourceRoot (Join-Path $PSScriptRoot '..')
        $page = [IO.File]::ReadAllBytes((Join-Path $TestDrive 'index.html'))

        # Loads the installed page and returns its DOM after Seconds of page
        # time. /state answers with State for the first Answers requests and
        # fails afterwards, as a stopped kiosk server would.
        function Get-KioskDom {
            param([hashtable]$State, [int]$Answers, [int]$Seconds)

            $probe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
            $probe.Start()
            $port = $probe.LocalEndpoint.Port
            $probe.Stop()
            $listener = New-Object System.Net.HttpListener
            $listener.Prefixes.Add("http://localhost:$port/")
            $listener.Start()

            $run = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $run | Out-Null
            $out = Join-Path $run 'dom.html'
            $process = Start-Process -FilePath $Browser -PassThru -RedirectStandardOutput $out `
                -RedirectStandardError (Join-Path $run 'browser.log') -ArgumentList @(
                # A basic password store keeps Linux Chrome from waiting on a locked keyring.
                '--headless', '--disable-gpu', '--no-first-run', '--password-store=basic',
                "--user-data-dir=`"$(Join-Path $run 'profile')`"",
                "--virtual-time-budget=$($Seconds * 1000)", '--dump-dom', "http://localhost:$port/")
            try {
                $asked = 0
                $deadline = (Get-Date).AddSeconds(60)
                $pending = $listener.GetContextAsync()
                while (-not $process.HasExited) {
                    if ((Get-Date) -gt $deadline) { throw 'the browser did not finish within 60 s' }
                    if (-not $pending.Wait(100)) { continue }
                    $context = $pending.Result
                    $pending = $listener.GetContextAsync()
                    $path = $context.Request.Url.AbsolutePath
                    $bytes = [byte[]]@()
                    if ($path -eq '/') {
                        $bytes = $page
                        $context.Response.ContentType = 'text/html; charset=utf-8'
                    }
                    elseif ($path -eq '/state' -and $asked++ -lt $Answers) {
                        $bytes = [Text.Encoding]::UTF8.GetBytes(($State | ConvertTo-Json -Compress))
                        $context.Response.ContentType = 'application/json'
                    }
                    elseif ($path -eq '/state') {
                        $context.Response.StatusCode = 503
                    }
                    else {
                        $context.Response.StatusCode = 404
                    }
                    if ($bytes.Length) { $context.Response.OutputStream.Write($bytes, 0, $bytes.Length) }
                    $context.Response.Close()
                }
                $process.WaitForExit()
            }
            finally {
                if (-not $process.HasExited) { $process.Kill() }
                $listener.Close()
            }
            return Get-Content -LiteralPath $out -Raw -Encoding UTF8
        }

        function Get-OpenState {
            param([int]$SecondsLeft)
            @{ phase = 'open'; title = 'Midterm'; secondsUntilOpen = $null; secondsLeft = $SecondsLeft; pdfVersion = 'AB' }
        }
    }

    It 'closes the exam on time after the server stops answering' {
        $dom = Get-KioskDom -State (Get-OpenState -SecondsLeft 8) -Answers 1 -Seconds 20

        $dom | Should -Match 'id="closed" style="display: flex;"'
        $dom | Should -Match '<iframe id="pdf" src="about:blank" style="display: none;">'
        $dom | Should -Match 'id="notice"[^>]*display: block;[^>]*>This computer lost its connection'
    }

    It 'keeps an open exam on screen and reports the lost connection' {
        $dom = Get-KioskDom -State (Get-OpenState -SecondsLeft 3600) -Answers 1 -Seconds 20

        $dom | Should -Match '<iframe id="pdf" src="/exam\.pdf\?v=AB[^"]*" style="display: block;">'
        $dom | Should -Match 'id="notice"[^>]*display: block;[^>]*>This computer lost its connection'
    }

    It 'warns when less than five minutes are left' {
        $dom = Get-KioskDom -State (Get-OpenState -SecondsLeft 240) -Answers 100 -Seconds 8

        $dom | Should -Match 'class="timer soon" id="timer"'
        $dom | Should -Match 'id="notice"[^>]*display: block;[^>]*>Less than 5 minutes left'
    }

    It 'raises the warning in the last minute' {
        $dom = Get-KioskDom -State (Get-OpenState -SecondsLeft 50) -Answers 100 -Seconds 8

        $dom | Should -Match 'class="timer urgent" id="timer"'
        $dom | Should -Match 'id="notice"[^>]*display: block;[^>]*>Less than 1 minute left'
    }
}
