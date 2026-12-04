BeforeDiscovery {
    . (Join-Path $PSScriptRoot '..\tools\browser.ps1')
    $script:browserPath = Find-Browser
}

Describe 'kiosk page in a browser' -Skip:(-not $script:browserPath) -ForEach @{ Browser = $script:browserPath } {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\tools\browser.ps1')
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

            $asked = @{ State = 0; Answers = $Answers; Reply = $State }
            Get-PageDom -Browser $Browser -Seconds $Seconds -WorkDir $TestDrive -Respond {
                param($path)
                if ($path -eq '/') { return @{ Bytes = $page; ContentType = 'text/html; charset=utf-8' } }
                if ($path -ne '/state') { return @{ Status = 404 } }
                if ($asked.State++ -lt $asked.Answers) { return Get-JsonAnswer -Value $asked.Reply }
                return @{ Status = 503 }
            }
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
