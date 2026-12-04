Describe 'kiosk server' {
    BeforeAll {
        $root = Join-Path $PSScriptRoot '..'
        Copy-Item (Join-Path $root 'apps\laptop\src\server.ps1'), (Join-Path $root 'packages\core\proctor.psm1') `
            -Destination $TestDrive
        New-Item -Path (Join-Path $TestDrive 'Logs') -ItemType Directory | Out-Null
        $probe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
        $probe.Start()
        $port = $probe.LocalEndpoint.Port
        $probe.Stop()
        $script:url = "http://127.0.0.1:$port"
        $script:server = Start-Process -FilePath (Get-Process -Id $PID).Path -PassThru -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $TestDrive 'server.ps1')`"",
            '-Port', $port, '-KioskDir', "`"$TestDrive`"", '-DataDir', "`"$TestDrive`"")
        $deadline = (Get-Date).AddSeconds(30)
        do {
            try { $script:first = Invoke-RestMethod -Uri "$url/state?from=check" -TimeoutSec 2 }
            catch { Start-Sleep -Milliseconds 200 }
        } while (-not $first -and (Get-Date) -lt $deadline)
    }

    AfterAll {
        if ($server) {
            Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue
            $server.WaitForExit(10000) | Out-Null
        }
    }

    It 'reports the student screen only after the page itself has asked' {
        $first.pageSeen | Should -BeFalse
        (Invoke-RestMethod -Uri "$url/state?from=check").pageSeen | Should -BeFalse
        (Invoke-RestMethod -Uri "$url/state").pageSeen | Should -BeTrue
        (Invoke-RestMethod -Uri "$url/state?from=check").pageSeen | Should -BeTrue
    }
}
