BeforeDiscovery {
    . (Join-Path $PSScriptRoot '..\tools\browser.ps1')
    $script:browserPath = Find-Browser
}

Describe 'console page in a browser' -Skip:(-not $script:browserPath) -ForEach @{ Browser = $script:browserPath } {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\tools\browser.ps1')
        . (Join-Path $PSScriptRoot '..\apps\room\page.ps1')
        $files = Get-ConsolePage -Language en -SessionKey 'abc'

        $silent = @{ device = '01'; lastSeen = [datetimeoffset]::UtcNow.ToString('o'); phase = 'open'
            pdfVersion = 'ABCDEF0123'; lockdownMode = 'kiosk'; clockOffset = 0; flags = @('page-silent')
            flagSince = @{ 'page-silent' = [datetimeoffset]::UtcNow.AddMinutes(-3).ToString('o') } }
        $exam = @{ id = 'a' * 32; title = 'Midterm'; folders = @('Device 01', 'Device 02')
            opensAt = [datetimeoffset]::UtcNow.AddHours(-1).ToString('o')
            closesAt = [datetimeoffset]::UtcNow.AddHours(1).ToString('o') }
        $published = @{ exams = @($exam); folders = @('Device 01', 'Device 02') }

        # /devices answers for the first Answers requests and fails afterwards,
        # as a stopped console would.
        function Get-ConsoleDom {
            param([int]$Answers, [int]$Seconds)

            $asked = @{ Devices = 0; Answers = $Answers }
            Get-PageDom -Browser $Browser -Seconds $Seconds -WorkDir $TestDrive -Respond {
                param($path)
                if ($files.ContainsKey($path)) { return $files[$path] }
                if ($path -eq '/publication') { return Get-JsonAnswer -Value $published }
                if ($path -eq '/devices' -and $asked.Devices++ -lt $asked.Answers) { return Get-JsonAnswer -Value @($silent) }
                return @{ Status = 503 }
            }
        }
    }

    It 'says what is wrong with a computer and since when' {
        $dom = Get-ConsoleDom -Answers 100 -Seconds 6

        $dom | Should -Match 'class="flag" title="page-silent">\d{1,2}:\d{2}[^<]* The exam screen is not responding'
        $dom | Should -Match 'id="stale" role="alert" hidden'
    }

    It 'lists the published exam with its folders and fills them into the form' {
        $dom = Get-ConsoleDom -Answers 100 -Seconds 6

        $dom | Should -Match '<strong>Midterm</strong><span>Opens [^<]+ Closes [^<]+</span>'
        # Start has nothing left to do on an open exam; close does.
        $dom | Should -Match '<button class="start" type="button" data-until="\d+" disabled="">Start now</button>'
        $dom | Should -Match '<button class="close" type="button" data-until="\d+">Close now</button>'
    }

    It 'marks the table as old when the console stops answering' {
        $dom = Get-ConsoleDom -Answers 1 -Seconds 8

        $dom | Should -Match 'id="stale" role="alert">The console is not answering\. The table shows \d{1,2}:\d{2}'
        $dom | Should -Match '<table id="devices" class="stale">'
    }
}
