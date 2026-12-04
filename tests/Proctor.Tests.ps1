BeforeAll {
    Import-Module (Join-Path -Path $PSScriptRoot -ChildPath '..\packages\core\proctor.psm1') -Force
}

Describe 'Resolve-ProctorConfig' {
    It 'applies defaults and derives account, folder and share path' {
        $config = Resolve-ProctorConfig -Parameters @{
            Server       = '192.168.5.30'
            Share        = 'sidera\Examenes'
            DeviceNumber = '01'
            ExamTitle    = 'Examen'
        }

        $config.UserPrefix | Should -Be 'Alumno'
        $config.Language | Should -Be 'es'
        $config.UserName | Should -Be 'Alumno-01'
        $config.DeviceFolder | Should -Be 'Dispositivo 01'
        $config.NetworkPath | Should -Be '\\192.168.5.30\sidera\Examenes\Dispositivo 01'
        $config.Port | Should -Be 8471
        $config.KioskUrl | Should -Be 'http://127.0.0.1:8471/'
        $config.TaskName | Should -Be 'ExamSync-Alumno-01'
        $config.ServerTaskName | Should -Be 'ExamServer-Alumno-01'
    }

    It 'lets parameters override the config file' {
        $config = Resolve-ProctorConfig -Parameters @{
            Server       = '10.0.0.5'
            DeviceNumber = '03'
        } -File @{
            Server       = '192.168.5.30'
            Share        = 'exams'
            DeviceNumber = '01'
            ExamTitle    = 'Midterm'
            Language     = 'en'
        }

        $config.Server | Should -Be '10.0.0.5'
        $config.DeviceNumber | Should -Be '03'
        $config.Share | Should -Be 'exams'
        $config.ExamTitle | Should -Be 'Midterm'
        $config.Language | Should -Be 'en'
        $config.DeviceFolder | Should -Be 'Device 03'
        $config.NetworkPath | Should -Be '\\10.0.0.5\exams\Device 03'
    }

    It 'takes the share user from the config file' {
        $config = Resolve-ProctorConfig -Parameters @{
            Server       = 'files'
            Share        = 'exams'
            DeviceNumber = '01'
            ExamTitle    = 'Exam'
        } -File @{
            shareUser = 'lector'
        }

        $config.ShareUser | Should -Be 'lector'
        (Resolve-ProctorConfig -Parameters @{
            Server       = 'files'
            Share        = 'exams'
            DeviceNumber = '01'
            ExamTitle    = 'Exam'
        }).ShareUser | Should -BeNullOrEmpty
    }

    It 'takes the server out of a full UNC share' {
        $config = Resolve-ProctorConfig -Parameters @{
            Share        = '\\files\Examenes'
            DeviceNumber = '02'
            ExamTitle    = 'Examen'
        }

        $config.Server | Should -Be 'files'
        $config.Share | Should -Be 'Examenes'
        $config.NetworkPath | Should -Be '\\files\Examenes\Dispositivo 02'
    }

    It 'rejects a server that disagrees with the UNC share' {
        {
            Resolve-ProctorConfig -Parameters @{
                Server       = '10.0.0.5'
                Share        = '\\files\Examenes'
                DeviceNumber = '02'
                ExamTitle    = 'Examen'
            }
        } | Should -Throw '*does not match*'
    }

    It 'normalizes forward slashes and trailing separators in the share' {
        $config = Resolve-ProctorConfig -Parameters @{
            Server       = 'files'
            Share        = 'sidera/Examenes/'
            DeviceNumber = '02'
            ExamTitle    = 'Examen'
        }

        $config.NetworkPath | Should -Be '\\files\sidera\Examenes\Dispositivo 02'
    }

    It 'rejects a missing server' {
        { Resolve-ProctorConfig -Parameters @{
                Share        = 'exams'
                DeviceNumber = '01'
                ExamTitle    = 'Exam'
            } } | Should -Throw '*Server is required*'
    }

    It 'rejects a missing share' {
        { Resolve-ProctorConfig -Parameters @{
                Server       = 'files'
                DeviceNumber = '01'
                ExamTitle    = 'Exam'
            } } | Should -Throw '*Share is required*'
    }

    It 'rejects a missing exam title' {
        { Resolve-ProctorConfig -Parameters @{
                Server       = 'files'
                Share        = 'exams'
                DeviceNumber = '01'
            } } | Should -Throw '*ExamTitle is required*'
    }

    It 'rejects a device number that is not two digits' {
        { Resolve-ProctorConfig -Parameters @{
                Server       = 'files'
                Share        = 'exams'
                DeviceNumber = '1'
                ExamTitle    = 'Exam'
            } } | Should -Throw '*two digits*'

        { Resolve-ProctorConfig -Parameters @{
                Server       = 'files'
                Share        = 'exams'
                DeviceNumber = '123'
                ExamTitle    = 'Exam'
            } } | Should -Throw '*two digits*'
    }

    It 'rejects an unsupported language' {
        { Resolve-ProctorConfig -Parameters @{
                Server       = 'files'
                Share        = 'exams'
                DeviceNumber = '01'
                ExamTitle    = 'Exam'
                Language     = 'fr'
            } } | Should -Throw "*'es' or 'en'*"
    }

    It 'builds the kiosk URL from the configured port' {
        $config = Resolve-ProctorConfig -Parameters @{
            Server       = 'files'
            Share        = 'exams'
            DeviceNumber = '01'
            ExamTitle    = 'Exam'
            Port         = '9000'
        }

        $config.Port | Should -Be 9000
        $config.KioskUrl | Should -Be 'http://127.0.0.1:9000/'
    }

    It 'rejects a port outside the TCP range' {
        { Resolve-ProctorConfig -Parameters @{
                Server       = 'files'
                Share        = 'exams'
                DeviceNumber = '01'
                ExamTitle    = 'Exam'
                Port         = '70000'
            } } | Should -Throw '*Port*'
    }
}

Describe 'Get-ExamState' {
    BeforeAll {
        $script:spec = '{ "title": "Midterm", "opensAt": "2026-03-10T09:00:00+00:00", "closesAt": "2026-03-10T11:00:00+00:00" }'
    }

    It 'is none when there is no exam.json' {
        $state = Get-ExamState -Json $null -Now ([datetimeoffset]'2026-03-10T09:30:00+00:00')
        $state.Phase | Should -Be 'none'
        $state.Malformed | Should -BeFalse
    }

    It 'is error when the file is empty' {
        $state = Get-ExamState -Json '' -Now ([datetimeoffset]'2026-03-10T09:30:00+00:00')
        $state.Phase | Should -Be 'error'
        $state.Malformed | Should -BeTrue
    }

    It 'is error when the file is whitespace only' {
        $state = Get-ExamState -Json "   `n  " -Now ([datetimeoffset]'2026-03-10T09:30:00+00:00')
        $state.Phase | Should -Be 'error'
        $state.Malformed | Should -BeTrue
    }

    It 'is error when the file is malformed' {
        $state = Get-ExamState -Json '{ not json' -Now ([datetimeoffset]'2026-03-10T09:30:00+00:00')
        $state.Phase | Should -Be 'error'
        $state.Malformed | Should -BeTrue
    }

    It 'is error when a date does not parse' {
        $bad = '{ "opensAt": "soon", "closesAt": "2026-03-10T11:00:00+00:00" }'
        $state = Get-ExamState -Json $bad -Now ([datetimeoffset]'2026-03-10T09:30:00+00:00')
        $state.Phase | Should -Be 'error'
        $state.Malformed | Should -BeTrue
    }

    It 'is error when a timestamp carries no offset' {
        $bad = '{ "opensAt": "2026-03-10T08:00:00", "closesAt": "2026-03-10T12:00:00" }'
        $state = Get-ExamState -Json $bad -Now ([datetimeoffset]'2026-03-10T09:30:00+00:00')
        $state.Phase | Should -Be 'error'
        $state.Malformed | Should -BeTrue
    }

    It 'is error when the schedule fields are not top-level' {
        $bad = '{ "metadata": { "opensAt": "2026-03-10T08:00:00+00:00", "closesAt": "2026-03-10T12:00:00+00:00" } }'
        $state = Get-ExamState -Json $bad -Now ([datetimeoffset]'2026-03-10T09:30:00+00:00')
        $state.Phase | Should -Be 'error'
        $state.Malformed | Should -BeTrue
    }

    It 'is error when a timestamp is not ISO-8601' {
        $bad = '{ "opensAt": "March 10 2026 08:00 +00:00", "closesAt": "2026-03-10T12:00:00+00:00" }'
        $state = Get-ExamState -Json $bad -Now ([datetimeoffset]'2026-03-10T09:30:00+00:00')
        $state.Phase | Should -Be 'error'
        $state.Malformed | Should -BeTrue
    }

    It 'is error when the window closes before it opens' {
        $bad = '{ "opensAt": "2026-03-10T11:00:00+00:00", "closesAt": "2026-03-10T09:00:00+00:00" }'
        $state = Get-ExamState -Json $bad -Now ([datetimeoffset]'2026-03-10T09:30:00+00:00')
        $state.Phase | Should -Be 'error'
        $state.Malformed | Should -BeTrue
    }

    It 'is waiting just before opensAt and counts the seconds to it' {
        $state = Get-ExamState -Json $spec -Now ([datetimeoffset]'2026-03-10T08:59:30+00:00')
        $state.Phase | Should -Be 'waiting'
        $state.SecondsUntilOpen | Should -Be 30
        $state.Title | Should -Be 'Midterm'
    }

    It 'is open at opensAt' {
        $state = Get-ExamState -Json $spec -Now ([datetimeoffset]'2026-03-10T09:00:00+00:00')
        $state.Phase | Should -Be 'open'
        $state.SecondsLeft | Should -Be 7200
    }

    It 'is open inside the window and counts the seconds left' {
        $state = Get-ExamState -Json $spec -Now ([datetimeoffset]'2026-03-10T10:00:00+00:00')
        $state.Phase | Should -Be 'open'
        $state.SecondsLeft | Should -Be 3600
    }

    It 'is closed at closesAt' {
        $state = Get-ExamState -Json $spec -Now ([datetimeoffset]'2026-03-10T11:00:00+00:00')
        $state.Phase | Should -Be 'closed'
        $state.SecondsLeft | Should -BeNullOrEmpty
    }

    It 'is closed after closesAt' {
        $state = Get-ExamState -Json $spec -Now ([datetimeoffset]'2026-03-10T11:00:01+00:00')
        $state.Phase | Should -Be 'closed'
    }

    It 'compares instants across offsets' {
        $state = Get-ExamState -Json $spec -Now ([datetimeoffset]'2026-03-10T06:00:00-03:00')
        $state.Phase | Should -Be 'open'
    }
}

Describe 'Test-ExamPdfServable' {
    It 'serves the PDF in phase <Phase>' -TestCases @(
        @{ Phase = 'open' },
        @{ Phase = 'none' }
    ) {
        param([string]$Phase)
        Test-ExamPdfServable -Phase $Phase | Should -BeTrue
    }

    It 'hides the PDF in phase <Phase>' -TestCases @(
        @{ Phase = 'waiting' },
        @{ Phase = 'closed' },
        @{ Phase = 'error' }
    ) {
        param([string]$Phase)
        Test-ExamPdfServable -Phase $Phase | Should -BeFalse
    }
}

Describe 'Get-SyncStatus' {
    BeforeEach {
        $script:statusDir = Join-Path ([System.IO.Path]::GetTempPath()) ('proctor-sync-' + [guid]::NewGuid())
        New-Item -Path $statusDir -ItemType Directory -Force | Out-Null
    }

    AfterEach {
        Remove-Item -Path $statusDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'is unknown before the first sync finishes' {
        Get-SyncStatus -DataDir $statusDir | Should -Be 'unknown'
    }

    It 'reports the last finished run' {
        Set-SyncStatus -DataDir $statusDir -Status 'error'
        Get-SyncStatus -DataDir $statusDir | Should -Be 'error'
        Set-SyncStatus -DataDir $statusDir -Status 'ok'
        Get-SyncStatus -DataDir $statusDir | Should -Be 'ok'
    }

    It 'is unknown once the sync stops finishing runs' {
        Set-SyncStatus -DataDir $statusDir -Status 'ok'
        (Get-Item -Path (Join-Path $statusDir 'sync.status')).LastWriteTime = (Get-Date).AddMinutes(-6)
        Get-SyncStatus -DataDir $statusDir | Should -Be 'unknown'
    }
}

Describe 'Resolve-ExamVersion' {
    BeforeAll {
        $script:dataDir = Join-Path ([System.IO.Path]::GetTempPath()) ('proctor-ver-' + [guid]::NewGuid())
        $script:examDir = Join-Path $dataDir 'exam'
        New-Item -Path $examDir -ItemType Directory -Force | Out-Null
    }

    AfterAll {
        Remove-Item -Path $dataDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'returns null when current.txt is missing' {
        Resolve-ExamVersion -DataDir $dataDir | Should -BeNullOrEmpty
    }

    It 'returns null when current.txt names a folder that does not exist' {
        '20260310090000000' | Set-Content -Path (Join-Path $examDir 'current.txt')
        Resolve-ExamVersion -DataDir $dataDir | Should -BeNullOrEmpty
    }

    It 'resolves the version folder current.txt names' {
        $versionDir = Join-Path $examDir '20260310090000000'
        New-Item -Path $versionDir -ItemType Directory | Out-Null
        Resolve-ExamVersion -DataDir $dataDir | Should -Be $versionDir
    }
}

Describe 'Get-ExamVersionsToPrune' {
    It 'keeps the current version and the one before it' {
        $names = '20260310080000000', '20260310090000000', '20260310100000000'
        Get-ExamVersionsToPrune -Names $names -Current '20260310100000000' |
            Should -Be '20260310080000000'
    }

    It 'prunes nothing when only two versions exist' {
        $names = '20260310090000000', '20260310100000000'
        Get-ExamVersionsToPrune -Names $names -Current '20260310100000000' |
            Should -BeNullOrEmpty
    }

    It 'prunes every folder but the current one' {
        $names = '20260310080000000', '20260310090000000', '20260310100000000'
        $prune = Get-ExamVersionsToPrune -Names $names -Current '20260310090000000'
        $prune | Should -HaveCount 1
        $prune | Should -Contain '20260310100000000'
    }
}

Describe 'Test-ExamVersionChanged' {
    BeforeAll {
        $script:dataDir = Join-Path ([System.IO.Path]::GetTempPath()) ('proctor-chg-' + [guid]::NewGuid())
        New-Item -Path $dataDir -ItemType Directory -Force | Out-Null
        'pdf-a' | Set-Content -Path (Join-Path $dataDir 'a.pdf')
        'pdf-b' | Set-Content -Path (Join-Path $dataDir 'b.pdf')
        '{ }' | Set-Content -Path (Join-Path $dataDir 'exam.json')
    }

    AfterAll {
        Remove-Item -Path $dataDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'is true when there is no current version' {
        $pdf = Get-Item (Join-Path $dataDir 'a.pdf')
        Test-ExamVersionChanged -CurrentDir $null -NetworkPdf $pdf -NetworkExamJson $null |
            Should -BeTrue
    }

    It 'is false when the version matches the share files byte for byte' {
        $versionDir = Join-Path $dataDir 'v1'
        New-Item -Path $versionDir -ItemType Directory | Out-Null
        Copy-Item (Join-Path $dataDir 'a.pdf') (Join-Path $versionDir 'Exam.pdf')
        Copy-Item (Join-Path $dataDir 'exam.json') (Join-Path $versionDir 'exam.json')
        $pdf = Get-Item (Join-Path $dataDir 'a.pdf')
        $json = Get-Item (Join-Path $dataDir 'exam.json')
        Test-ExamVersionChanged -CurrentDir $versionDir -NetworkPdf $pdf -NetworkExamJson $json |
            Should -BeFalse
    }

    It 'is true when the share has no exam.json but the version does' {
        $versionDir = Join-Path $dataDir 'v2'
        New-Item -Path $versionDir -ItemType Directory | Out-Null
        Copy-Item (Join-Path $dataDir 'a.pdf') (Join-Path $versionDir 'Exam.pdf')
        Copy-Item (Join-Path $dataDir 'exam.json') (Join-Path $versionDir 'exam.json')
        $pdf = Get-Item (Join-Path $dataDir 'a.pdf')
        Test-ExamVersionChanged -CurrentDir $versionDir -NetworkPdf $pdf -NetworkExamJson $null |
            Should -BeTrue
    }

    It 'is true when the PDF content differs' {
        $versionDir = Join-Path $dataDir 'v3'
        New-Item -Path $versionDir -ItemType Directory | Out-Null
        Copy-Item (Join-Path $dataDir 'a.pdf') (Join-Path $versionDir 'Exam.pdf')
        $pdf = Get-Item (Join-Path $dataDir 'b.pdf')
        Test-ExamVersionChanged -CurrentDir $versionDir -NetworkPdf $pdf -NetworkExamJson $null |
            Should -BeTrue
    }
}

Describe 'Get-UrlAclReservation' {
    It 'returns null when the registry key is missing' {
        Mock -ModuleName proctor Read-UrlAclRegistry { return @{} }
        Get-UrlAclReservation -Prefix 'http://127.0.0.1:8471/' | Should -BeNullOrEmpty
    }

    It 'returns null when the URL is not reserved' {
        Mock -ModuleName proctor Read-UrlAclRegistry { return @{ 'http://other.example/' = 'D:(A;;GX;;;SY)' } }
        Get-UrlAclReservation -Prefix 'http://127.0.0.1:8471/' | Should -BeNullOrEmpty
    }

    It 'returns the stored reservation with its SDDL' {
        Mock -ModuleName proctor Read-UrlAclRegistry { return @{ 'http://127.0.0.1:8471/' = 'D:(A;;GX;;;SY)' } }
        $reservation = Get-UrlAclReservation -Prefix 'http://127.0.0.1:8471/'
        $reservation.Prefix | Should -Be 'http://127.0.0.1:8471/'
        $reservation.Sddl | Should -Be 'D:(A;;GX;;;SY)'
    }

    It 'matches the URL case-insensitively' {
        Mock -ModuleName proctor Read-UrlAclRegistry { return @{ 'HTTP://127.0.0.1:8471/' = 'D:(A;;GX;;;SY)' } }
        (Get-UrlAclReservation -Prefix 'http://127.0.0.1:8471/').Sddl | Should -Be 'D:(A;;GX;;;SY)'
    }
}

Describe 'Get-UrlAclPlan' {
    It 'creates the reservation when none exists' {
        Get-UrlAclPlan -Exists $false -PriorInfo $null -Port 8471 | Should -Be 'Create'
    }

    It 'keeps a reservation Proctor recorded for the same port and SDDL' {
        $info = [pscustomobject]@{ port = 8471; urlAclCreated = $true; urlAclSddl = 'D:(A;;GX;;;SY)' }
        Get-UrlAclPlan -Exists $true -Sddl 'D:(A;;GX;;;SY)' -PriorInfo $info -Port 8471 | Should -Be 'Keep'
    }

    It 'fails a foreign reservation <Name>' -TestCases @(
        @{ Name = 'with no install metadata'; Info = $null; Sddl = 'D:(A;;GX;;;SY)' },
        @{ Name = 'when a previous install did not create it'; Info = [pscustomobject]@{ port = 8471; urlAclCreated = $false; urlAclSddl = $false }; Sddl = 'D:(A;;GX;;;SY)' },
        @{ Name = 'recorded on a different port'; Info = [pscustomobject]@{ port = 9000; urlAclCreated = $true; urlAclSddl = 'D:(A;;GX;;;SY)' }; Sddl = 'D:(A;;GX;;;SY)' },
        @{ Name = 'when the SDDL changed'; Info = [pscustomobject]@{ port = 8471; urlAclCreated = $true; urlAclSddl = 'D:(A;;GX;;;SY)' }; Sddl = 'D:(A;;GX;;;SY)(A;;GX;;;BA)' }
    ) {
        param($Info, [string]$Sddl)
        Get-UrlAclPlan -Exists $true -Sddl $Sddl -PriorInfo $Info -Port 8471 | Should -Be 'Fail'
    }
}

Describe 'Test-PortChangeAllowed' {
    It 'allows the port when there is no previous install' {
        Test-PortChangeAllowed -PriorInfo $null -Port 8471 | Should -BeTrue
    }

    It 'allows reinstalling on the recorded port' {
        $info = [pscustomobject]@{ port = 8471 }
        Test-PortChangeAllowed -PriorInfo $info -Port 8471 | Should -BeTrue
    }

    It 'refuses a different port' {
        $info = [pscustomobject]@{ port = 8471 }
        Test-PortChangeAllowed -PriorInfo $info -Port 9000 | Should -BeFalse
    }
}

Describe 'Test-UrlAclRemoval' {
    It 'is true when the install created the reservation and the SDDL still matches' {
        $info = [pscustomobject]@{ urlAclCreated = $true; urlAclSddl = 'D:(A;;GX;;;SY)' }
        Test-UrlAclRemoval -InstallInfo $info -Sddl 'D:(A;;GX;;;SY)' | Should -BeTrue
    }

    It 'is false <Name>' -TestCases @(
        @{ Name = 'when the SDDL changed'; Info = [pscustomobject]@{ urlAclCreated = $true; urlAclSddl = 'D:(A;;GX;;;SY)' }; Sddl = 'D:(A;;GX;;;SY)(A;;GX;;;BA)' },
        @{ Name = 'when the reservation is gone'; Info = [pscustomobject]@{ urlAclCreated = $true; urlAclSddl = 'D:(A;;GX;;;SY)' }; Sddl = $null },
        @{ Name = 'when the install did not create it'; Info = [pscustomobject]@{ urlAclCreated = $false; urlAclSddl = $false }; Sddl = 'D:(A;;GX;;;SY)' },
        @{ Name = 'when there is no metadata'; Info = $null; Sddl = 'D:(A;;GX;;;SY)' }
    ) {
        param($Info, [string]$Sddl)
        Test-UrlAclRemoval -InstallInfo $Info -Sddl $Sddl | Should -BeFalse
    }
}

Describe 'Read-ProctorInstallInfo' {
    BeforeAll {
        $script:dataDir = Join-Path ([System.IO.Path]::GetTempPath()) ('proctor-test-' + [guid]::NewGuid())
        New-Item -Path $dataDir -ItemType Directory -Force | Out-Null
    }

    AfterAll {
        Remove-Item -Path $dataDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'returns null when the metadata file is absent' {
        Read-ProctorInstallInfo -DataDir $dataDir | Should -BeNullOrEmpty
    }

    It 'throws on an access error even when errors are non-terminating' {
        $ErrorActionPreference = 'Continue'
        '{ "port": 8472 }' | Set-Content -Path (Join-Path $dataDir 'install.json')
        Mock -ModuleName proctor Get-Content { throw [System.UnauthorizedAccessException]'access denied' }
        { Read-ProctorInstallInfo -DataDir $dataDir } | Should -Throw
    }

    It 'returns the recorded port' {
        '{ "port": 8472 }' | Set-Content -Path (Join-Path $dataDir 'install.json')
        (Read-ProctorInstallInfo -DataDir $dataDir).port | Should -Be 8472
    }

    It 'throws when the file is invalid JSON' {
        '{ bad json' | Set-Content -Path (Join-Path $dataDir 'install.json')
        { Read-ProctorInstallInfo -DataDir $dataDir } | Should -Throw '*Pass -Port explicitly*'
    }

    It 'throws on an invalid port <Json>' -TestCases @(
        @{ Json = '{}' },
        @{ Json = '{ "port": "not-a-port" }' },
        @{ Json = '{ "port": 0 }' },
        @{ Json = '{ "port": 70000 }' }
    ) {
        param([string]$Json)
        $Json | Set-Content -Path (Join-Path $dataDir 'install.json')
        { Read-ProctorInstallInfo -DataDir $dataDir } | Should -Throw '*invalid port*'
    }

    It 'reads urlAclCreated <Json>' -TestCases @(
        @{ Json = '{ "port": 8472, "urlAclCreated": true, "urlAclSddl": "D:(A;;GX;;;SY)" }'; Expected = $true },
        @{ Json = '{ "port": 8472, "urlAclCreated": false }'; Expected = $false }
    ) {
        param([string]$Json, [bool]$Expected)
        $Json | Set-Content -Path (Join-Path $dataDir 'install.json')
        (Read-ProctorInstallInfo -DataDir $dataDir).urlAclCreated | Should -Be $Expected
    }

    It 'reads a missing urlAclCreated as false' {
        '{ "port": 8472 }' | Set-Content -Path (Join-Path $dataDir 'install.json')
        (Read-ProctorInstallInfo -DataDir $dataDir).urlAclCreated | Should -BeFalse
    }

    It 'throws on a non-boolean urlAclCreated <Json>' -TestCases @(
        @{ Json = '{ "port": 8472, "urlAclCreated": "yes" }' },
        @{ Json = '{ "port": 8472, "urlAclCreated": 1 }' }
    ) {
        param([string]$Json)
        $Json | Set-Content -Path (Join-Path $dataDir 'install.json')
        { Read-ProctorInstallInfo -DataDir $dataDir } | Should -Throw '*invalid urlAclCreated*'
    }

    It 'reads urlAclSddl recorded next to urlAclCreated' {
        '{ "port": 8472, "urlAclCreated": true, "urlAclSddl": "D:(A;;GX;;;SY)" }' |
            Set-Content -Path (Join-Path $dataDir 'install.json')
        $info = Read-ProctorInstallInfo -DataDir $dataDir
        $info.urlAclSddl | Should -Be 'D:(A;;GX;;;SY)'
    }

    It 'reads a missing urlAclSddl as false' {
        '{ "port": 8472, "urlAclCreated": false }' | Set-Content -Path (Join-Path $dataDir 'install.json')
        (Read-ProctorInstallInfo -DataDir $dataDir).urlAclSddl | Should -BeFalse
    }

    It 'throws when urlAclCreated is true but urlAclSddl is missing or not a string' {
        '{ "port": 8472, "urlAclCreated": true }' | Set-Content -Path (Join-Path $dataDir 'install.json')
        { Read-ProctorInstallInfo -DataDir $dataDir } | Should -Throw '*urlAclSddl*'

        '{ "port": 8472, "urlAclCreated": true, "urlAclSddl": 4 }' |
            Set-Content -Path (Join-Path $dataDir 'install.json')
        { Read-ProctorInstallInfo -DataDir $dataDir } | Should -Throw '*urlAclSddl*'
    }
}

Describe 'Get-UninstallUserName' {
    It 'returns the explicit user name' {
        Get-UninstallUserName -UserName 'Alumno-07' | Should -Be 'Alumno-07'
    }

    It 'derives the user name from prefix and device' {
        Get-UninstallUserName -Parameters @{ DeviceNumber = '04' } |
            Should -Be 'Alumno-04'
    }

    It 'requires a device number or a user name' {
        { Get-UninstallUserName } | Should -Throw
    }
}

Describe 'Read-ProctorSetting' {
    BeforeAll {
        $script:folder = Join-Path ([System.IO.Path]::GetTempPath()) ('proctor-test-' + [guid]::NewGuid())
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        $script:config = Join-Path $folder 'config.json'
        @{ server = 'files'; share = 'exams'; examTitle = 'Midterm'; deviceNumber = '01'
            consoleUrl = 'https://192.168.5.30:8480'; consoleTokensFile = 'tokens.json' } |
            ConvertTo-Json | Set-Content -Path $config
        '{ "01": "first-secret", "02": "second-secret" }' | Set-Content -Path (Join-Path $folder 'tokens.json')
    }

    AfterAll {
        Remove-Item -Path $folder -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'takes each laptop its own token from a tokens file beside the shared config' {
        (Read-ProctorSetting -Bound @{} -Config $config).ConsoleToken | Should -Be 'first-secret'
        $second = Read-ProctorSetting -Bound @{ DeviceNumber = '02' } -Config $config
        $second.ConsoleToken | Should -Be 'second-secret'
        $second.UserName | Should -Be 'Alumno-02'
    }

    It 'reads the parameters a script was called with' {
        function Invoke-Caller {
            [CmdletBinding()]
            param([string]$DeviceNumber, [string]$Config)
            Read-ProctorSetting -Bound $PSBoundParameters -Config $Config
        }

        (Invoke-Caller -DeviceNumber '02' -Config $config).UserName | Should -Be 'Alumno-02'
    }

    It 'prefers a token given on the command line' {
        (Read-ProctorSetting -Bound @{ ConsoleToken = 'typed' } -Config $config).ConsoleToken | Should -Be 'typed'
    }

    It 'refuses a device the tokens file does not list' {
        { Read-ProctorSetting -Bound @{ DeviceNumber = '09' } -Config $config } | Should -Throw "*no token for device '09'*"
    }

    It 'ignores arguments that are not settings' {
        $settings = Read-ProctorSetting -Bound @{ Force = $true; Config = $config } -Config $config
        $settings.DeviceNumber | Should -Be '01'
    }

    It 'reads back what install recorded, without keeping the token in the record' {
        Mock -ModuleName proctor Set-ProctorDataAcl {}
        Mock -ModuleName proctor Read-ConsoleToken { 'stored-secret' }
        $installed = Read-ProctorSetting -Bound @{ DeviceNumber = '02'; Port = 8472; Language = 'en' } -Config $config
        $installed.DataDir = Join-Path $folder 'data'
        Save-ProctorInstallInfo -Config $installed -UrlAclCreated $false -UrlAclSddl $false

        $recorded = Read-ProctorSetting -Bound @{} -UseRecord -DataDir $installed.DataDir

        foreach ($name in 'Server', 'Share', 'UserName', 'ExamTitle', 'Language', 'Port', 'ConsoleUrl') {
            $recorded.$name | Should -Be $installed.$name
        }
        $recorded.ConsoleToken | Should -Be 'stored-secret'
        Get-Content -Path (Join-Path $installed.DataDir 'install.json') -Raw | Should -Not -Match 'secret'
    }

    It 'says what to pass on a laptop with no record' {
        { Read-ProctorSetting -Bound @{} -UseRecord -DataDir (Join-Path $folder 'absent') } |
            Should -Throw '*Pass -Config*'
    }
}

Describe 'Get-LogonNotice' {
    It 'reads the notice <Caption>/<Text> as <Expected>' -ForEach @(
        @{ Caption = ''; Text = "`0"; Expected = '' }
        @{ Caption = 'Exam room'; Text = "`0"; Expected = 'Exam room' }
        @{ Caption = ''; Text = 'Authorised use only'; Expected = 'Authorised use only' }
    ) {
        Mock -ModuleName proctor Get-ItemProperty {
            [pscustomobject]@{ legalnoticecaption = $Caption; legalnoticetext = $Text }
        }
        Get-LogonNotice | Should -BeExactly $Expected
    }
}

Describe 'Expand-ProctorTemplate' {
    It 'replaces every token' {
        $result = Expand-ProctorTemplate -Text 'a={{A}} b={{B}}' -Values @{ A = '1'; B = '2' }
        $result | Should -Be 'a=1 b=2'
    }

    It 'throws when a token is left over' {
        { Expand-ProctorTemplate -Text 'a={{A}}' -Values @{} } | Should -Throw '*{{A}}*'
    }
}

Describe 'Get-LockdownMode' {
    It 'uses Assigned Access on Pro, Education and Enterprise' {
        Get-LockdownMode -EditionId 'Professional' | Should -Be 'AssignedAccess'
        Get-LockdownMode -EditionId 'ProfessionalN' | Should -Be 'AssignedAccess'
        Get-LockdownMode -EditionId 'ProfessionalWorkstation' | Should -Be 'AssignedAccess'
        Get-LockdownMode -EditionId 'Education' | Should -Be 'AssignedAccess'
        Get-LockdownMode -EditionId 'Enterprise' | Should -Be 'AssignedAccess'
        Get-LockdownMode -EditionId 'EnterpriseS' | Should -Be 'AssignedAccess'
        Get-LockdownMode -EditionId 'IoTEnterprise' | Should -Be 'AssignedAccess'
    }

    It 'uses the registry lockdown on Home and Server' {
        Get-LockdownMode -EditionId 'Core' | Should -Be 'RegistryLockdown'
        Get-LockdownMode -EditionId 'CoreSingleLanguage' | Should -Be 'RegistryLockdown'
        Get-LockdownMode -EditionId 'ServerStandard' | Should -Be 'RegistryLockdown'
        Get-LockdownMode -EditionId 'ServerDatacenter' | Should -Be 'RegistryLockdown'
        Get-LockdownMode -EditionId 'ServerEnterprise' | Should -Be 'RegistryLockdown'
        Get-LockdownMode -EditionId 'ServerRdsh' | Should -Be 'RegistryLockdown'
    }
}

Describe 'ConvertTo-AssignedAccessXml' {
    It 'produces a valid single-app kiosk configuration for the account' {
        $xml = ConvertTo-AssignedAccessXml -UserName 'Alumno-01' `
            -KioskUrl 'http://127.0.0.1:8471/' `
            -EdgePath 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'

        $doc = [xml]$xml
        $config = $doc.AssignedAccessConfiguration
        $app = $config.Profiles.Profile.KioskModeApp
        $app.HasAttribute('AppUserModelId') | Should -BeFalse
        $v4 = 'http://schemas.microsoft.com/AssignedAccess/2021/config'
        $app.GetAttribute('ClassicAppPath', $v4) |
            Should -Be 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
        $app.GetAttribute('ClassicAppArguments', $v4) |
            Should -BeLike '*--kiosk http://127.0.0.1:8471/*fullscreen*'
        $config.Configs.Config.Account | Should -Be 'Alumno-01'
    }
}

Describe 'kiosk file templates' {
    BeforeAll {
        function Get-TemplateValue {
            @{
                ExamTitle   = 'Examen de prueba'
                UserName    = 'Alumno-01'
                Language    = 'es'
                NetworkPath = '\\files\Examenes\Dispositivo 01'
            }
        }
    }

    It 'fills index.html with no token left over' {
        $raw = Get-Content -Path (Join-Path -Path $PSScriptRoot -ChildPath '..\apps\laptop\src\index.html') -Raw -Encoding UTF8
        $filled = Expand-ProctorTemplate -Text $raw -Values (Get-TemplateValue)

        $filled | Should -BeLike '*Examen de prueba*'
        $filled | Should -BeLike "*const LANG = 'es'*"
        $filled | Should -BeLike '*<div class="badge">Alumno-01</div>*'
    }

    It 'fills sync-exam.ps1 with the device share path' {
        $raw = Get-Content -Path (Join-Path -Path $PSScriptRoot -ChildPath '..\apps\laptop\src\sync-exam.ps1') -Raw -Encoding UTF8
        $filled = Expand-ProctorTemplate -Text $raw -Values (Get-TemplateValue)

        $filled | Should -BeLike "*'\\files\Examenes\Dispositivo 01'*"
    }

    It 'renders a hostile exam title as inert text in index.html' {
        $config = [pscustomobject]@{
            ExamTitle   = '</title><script>alert(1)</script>'
            UserName    = 'Alumno-01'
            Language    = 'es'
            NetworkPath = '\\files\Examenes\Dispositivo 01'
            KioskDir    = $TestDrive
        }
        Install-KioskFile -Config $config -SourceRoot (Join-Path $PSScriptRoot '..')

        $html = Get-Content -Path (Join-Path $TestDrive 'index.html') -Raw -Encoding UTF8
        $html | Should -BeLike '*&lt;/title&gt;&lt;script&gt;alert(1)&lt;/script&gt;*'
        $html | Should -Not -BeLike '*<script>alert(1)</script>*'
    }

    It 'renders a quote and dollar in NetworkPath as a parseable literal' {
        $networkPath = '\\files\Exam''enes\Dispo$sitivo 01'
        $config = [pscustomobject]@{
            ExamTitle   = 'Examen'
            UserName    = 'Alumno-01'
            Language    = 'es'
            NetworkPath = $networkPath
            KioskDir    = $TestDrive
        }
        Install-KioskFile -Config $config -SourceRoot (Join-Path $PSScriptRoot '..')

        $script = Get-Content -Path (Join-Path $TestDrive 'sync-exam.ps1') -Raw -Encoding UTF8
        $errors = $null
        $tokens = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script, [ref]$tokens, [ref]$errors)
        $errors.Count | Should -Be 0

        $assignment = $ast.Find({
                param($node)
                $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $node.Left.VariablePath.UserPath -eq 'networkPath'
            }, $true)
        $assignment.Right.Expression.Value | Should -Be $networkPath
    }

    It 'keeps page strings for both languages' {
        $raw = Get-Content -Path (Join-Path -Path $PSScriptRoot -ChildPath '..\apps\laptop\src\index.html') -Raw -Encoding UTF8

        $raw | Should -BeLike '*es:*'
        $raw | Should -BeLike '*en:*'
        $raw | Should -BeLike '*Waiting for the exam*'
        $raw | Should -BeLike '*Esperando examen*'
    }
}

Describe 'Resolve-ProctorConfig console keys' {
    It 'accepts consoleUrl and consoleToken together' {
        $config = Resolve-ProctorConfig -Parameters @{
            Server       = 'files'
            Share        = 'exams'
            DeviceNumber = '01'
            ExamTitle    = 'Exam'
            ConsoleUrl   = 'https://192.168.5.30:8480/'
            ConsoleToken = 'room-secret'
        }

        $config.ConsoleUrl | Should -Be 'https://192.168.5.30:8480'
        $config.ConsoleToken | Should -Be 'room-secret'
    }

    It 'leaves the console keys empty when neither is given' {
        $config = Resolve-ProctorConfig -Parameters @{
            Server       = 'files'
            Share        = 'exams'
            DeviceNumber = '01'
            ExamTitle    = 'Exam'
        }

        $config.ConsoleUrl | Should -BeNullOrEmpty
        $config.ConsoleToken | Should -BeNullOrEmpty
    }

    It 'rejects a consoleUrl without a token' {
        {
            Resolve-ProctorConfig -Parameters @{
                Server       = 'files'
                Share        = 'exams'
                DeviceNumber = '01'
                ExamTitle    = 'Exam'
                ConsoleUrl   = 'https://192.168.5.30:8480'
            }
        } | Should -Throw '*ConsoleToken is required*'
    }

    It 'rejects a consoleToken without a URL' {
        {
            Resolve-ProctorConfig -Parameters @{
                Server       = 'files'
                Share        = 'exams'
                DeviceNumber = '01'
                ExamTitle    = 'Exam'
                ConsoleToken = 'room-secret'
            }
        } | Should -Throw '*ConsoleUrl is required*'
    }

    It 'rejects unencrypted remote console connections' {
        { Resolve-ProctorConfig -Parameters @{
            Server = 'files'; Share = 'exams'; DeviceNumber = '01'; ExamTitle = 'Exam'
            ConsoleUrl = 'http://192.168.5.30:8480'; ConsoleToken = 'secret'
        } } | Should -Throw '*HTTPS*'
    }

    It 'rejects a consoleUrl that is not an http URL' {
        {
            Resolve-ProctorConfig -Parameters @{
                Server       = 'files'
                Share        = 'exams'
                DeviceNumber = '01'
                ExamTitle    = 'Exam'
                ConsoleUrl   = 'file://share/8480'
                ConsoleToken = 'room-secret'
            }
        } | Should -Throw '*ConsoleUrl*'
    }

    It 'accepts a console fingerprint with colons or lowercase digits' {
        $config = Resolve-ProctorConfig -Parameters @{
            Server = 'files'; Share = 'exams'; DeviceNumber = '01'; ExamTitle = 'Exam'
            ConsoleUrl = 'https://room:8481'; ConsoleToken = 'secret'
            ConsoleFingerprint = (('ab:' * 32).TrimEnd(':'))
        }

        $config.ConsoleFingerprint | Should -BeExactly ('AB' * 32)
    }

    It 'rejects a console fingerprint of the wrong length' {
        { Resolve-ProctorConfig -Parameters @{
            Server = 'files'; Share = 'exams'; DeviceNumber = '01'; ExamTitle = 'Exam'
            ConsoleUrl = 'https://room:8481'; ConsoleToken = 'secret'; ConsoleFingerprint = 'AB' * 20
        } } | Should -Throw '*64 hex digits*'
    }

    It 'rejects a console fingerprint without an https URL' {
        { Resolve-ProctorConfig -Parameters @{
            Server = 'files'; Share = 'exams'; DeviceNumber = '01'; ExamTitle = 'Exam'
            ConsoleUrl = 'http://127.0.0.1:8480'; ConsoleToken = 'secret'; ConsoleFingerprint = 'AB' * 32
        } } | Should -Throw '*https ConsoleUrl*'
    }
}

Describe 'Invoke-ConsoleRequest' {
    BeforeAll {
        $key = [System.Security.Cryptography.RSA]::Create(2048)
        $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
            'CN=not-the-host-name', $key, [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $created = $request.CreateSelfSigned([datetimeoffset]::Now.AddDays(-1), [datetimeoffset]::Now.AddDays(1))
        # Windows cannot serve TLS with the in-memory key; a reloaded PFX works everywhere.
        $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new(
            $created.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx))
        $script:fingerprint = Get-CertificateFingerprint -Certificate $certificate

        $server = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $server.Start()
        $script:uri = "https://127.0.0.1:$($server.LocalEndpoint.Port)/heartbeat"
        $serving = [powershell]::Create().AddScript({
            param($Server, $Certificate)
            while ($true) {
                $client = $Server.AcceptTcpClient()
                try {
                    $tls = [System.Net.Security.SslStream]::new($client.GetStream())
                    $tls.AuthenticateAsServer($Certificate)
                    $reader = [System.IO.StreamReader]::new($tls)
                    $head = @()
                    while ($line = $reader.ReadLine()) { $head += $line }
                    $seen = if ($head -contains 'Authorization: Bearer secret') { 'token' } else { 'anonymous' }
                    $bytes = [System.Text.Encoding]::ASCII.GetBytes(
                        "HTTP/1.1 401 Unauthorized`r`nContent-Length: $($seen.Length)`r`nConnection: close`r`n`r`n$seen")
                    $tls.Write($bytes, 0, $bytes.Length)
                    $tls.Flush()
                }
                catch { Write-Verbose $_.Exception.Message }
                finally { $client.Dispose() }
            }
        }).AddArgument($server).AddArgument($certificate)
        $serving.BeginInvoke() | Out-Null
    }

    AfterAll {
        $server.Stop()
        $serving.Dispose()
    }

    It 'returns the reply of a server presenting the pinned certificate' {
        $reply = Invoke-ConsoleRequest -Uri $uri -Fingerprint $fingerprint -Token 'secret'

        $reply.StatusCode | Should -Be 401
        $reply.Content | Should -Be 'token'
    }

    It 'refuses a server presenting another certificate' {
        { Invoke-ConsoleRequest -Uri $uri -Fingerprint ('0' * 64) -Token 'secret' } | Should -Throw
    }

    It 'refuses an untrusted certificate when nothing is pinned' {
        { Invoke-ConsoleRequest -Uri $uri -Token 'secret' } | Should -Throw
    }
}

Describe 'Get-ExamClock' {
    It 'returns the local time when there is no console offset' {
        $now = [datetimeoffset]'2026-03-10T09:30:00+00:00'
        Get-ExamClock -LocalNow $now -Offset $null | Should -Be $now
    }

    It 'adds a positive offset to the local time' {
        $now = [datetimeoffset]'2026-03-10T09:30:00+00:00'
        Get-ExamClock -LocalNow $now -Offset ([timespan]::FromMinutes(10)) |
            Should -Be ([datetimeoffset]'2026-03-10T09:40:00+00:00')
    }

    It 'adds a negative offset to the local time' {
        $now = [datetimeoffset]'2026-03-10T09:30:00+00:00'
        Get-ExamClock -LocalNow $now -Offset ([timespan]::FromMinutes(-5)) |
            Should -Be ([datetimeoffset]'2026-03-10T09:25:00+00:00')
    }
}

Describe 'Get-ConsoleClockOffset' {
    It 'compares serverTime with the local midpoint of the request' {
        $offset = Get-ConsoleClockOffset `
            -SentAt ([datetimeoffset]'2026-03-10T09:00:00+00:00') `
            -ReceivedAt ([datetimeoffset]'2026-03-10T09:00:00.100+00:00') `
            -ServerTime ([datetimeoffset]'2026-03-10T09:00:05+00:00')

        $offset.TotalMilliseconds | Should -Be 4950
    }

    It 'is negative when the laptop clock is ahead' {
        $offset = Get-ConsoleClockOffset `
            -SentAt ([datetimeoffset]'2026-03-10T09:00:00+00:00') `
            -ReceivedAt ([datetimeoffset]'2026-03-10T09:00:00+00:00') `
            -ServerTime ([datetimeoffset]'2026-03-10T08:59:30+00:00')

        $offset.TotalSeconds | Should -Be -30
    }
}

Describe 'Read-ConsoleHeartbeat' {
    BeforeAll {
        $script:beatJson = '{ "device": "01", "machineId": "9f8a-...", "bootTime": "2026-03-10T08:00:00Z", "phase": "open", "pdfVersion": "abcdef", "lockdownMode": "RegistryLockdown", "sentAt": "2026-03-10T09:00:00Z" }'
    }

    It 'parses a complete heartbeat' {
        $beat = Read-ConsoleHeartbeat -Json $beatJson

        $beat.Device | Should -Be '01'
        $beat.MachineId | Should -Be '9f8a-...'
        $beat.BootTime | Should -Be ([datetimeoffset]'2026-03-10T08:00:00+00:00')
        $beat.Phase | Should -Be 'open'
        $beat.PdfVersion | Should -Be 'abcdef'
        $beat.LockdownMode | Should -Be 'RegistryLockdown'
        $beat.SentAt | Should -Be ([datetimeoffset]'2026-03-10T09:00:00+00:00')
    }

    It 'reads how long the exam page has been silent, when the laptop says' {
        $spec = $beatJson | ConvertFrom-Json
        (Read-ConsoleHeartbeat -Json $beatJson).PageSilentSeconds | Should -BeNullOrEmpty
        $spec | Add-Member -NotePropertyName pageSilentSeconds -NotePropertyValue 42
        (Read-ConsoleHeartbeat -Json ($spec | ConvertTo-Json -Compress)).PageSilentSeconds | Should -Be 42
    }

    It 'allows a null pdfVersion' {
        $beat = Read-ConsoleHeartbeat -Json '{ "device": "01", "machineId": "m", "bootTime": "2026-03-10T08:00:00Z", "phase": "none", "pdfVersion": null, "lockdownMode": "AssignedAccess", "sentAt": "2026-03-10T09:00:00Z" }'
        $beat.PdfVersion | Should -BeNullOrEmpty
    }

    It 'rejects a heartbeat without the pdfVersion property' {
        $spec = @{
            device       = '01'
            machineId    = 'm'
            bootTime     = '2026-03-10T08:00:00Z'
            phase        = 'open'
            lockdownMode = 'RegistryLockdown'
            sentAt       = '2026-03-10T09:00:00Z'
        }
        { Read-ConsoleHeartbeat -Json ($spec | ConvertTo-Json -Compress) } |
            Should -Throw "*'pdfVersion'*"
    }

    It 'rejects a non-string value for <Field>' -TestCases @(
        @{ Field = 'device'; Value = 5 },
        @{ Field = 'machineId'; Value = $true },
        @{ Field = 'phase'; Value = @{} },
        @{ Field = 'lockdownMode'; Value = 42 },
        @{ Field = 'pdfVersion'; Value = @{} }
    ) {
        param($Field, $Value)
        $spec = @{
            device       = '01'
            machineId    = 'm'
            bootTime     = '2026-03-10T08:00:00Z'
            phase        = 'open'
            pdfVersion   = 'abc'
            lockdownMode = 'RegistryLockdown'
            sentAt       = '2026-03-10T09:00:00Z'
        }
        $spec[$Field] = $Value
        { Read-ConsoleHeartbeat -Json ($spec | ConvertTo-Json -Compress) } |
            Should -Throw "*'$Field'*"
    }

    It 'rejects a body that is not a JSON object <Json>' -TestCases @(
        @{ Json = $null },
        @{ Json = '' },
        @{ Json = '{ not json' },
        @{ Json = '[1,2]' },
        @{ Json = '"text"' }
    ) {
        param([string]$Json)
        try {
            $null = Read-ConsoleHeartbeat -Json $Json
            $err = ''
        }
        catch {
            $err = $_.Exception.Message
        }
        $err | Should -BeLike '*JSON object*'
    }

    It 'rejects a missing field <Field>' -TestCases @(
        @{ Field = 'device' },
        @{ Field = 'machineId' },
        @{ Field = 'phase' },
        @{ Field = 'lockdownMode' }
    ) {
        param([string]$Field)
        $spec = @{
            device       = '01'
            machineId    = 'm'
            bootTime     = '2026-03-10T08:00:00Z'
            phase        = 'open'
            pdfVersion   = 'abc'
            lockdownMode = 'RegistryLockdown'
            sentAt       = '2026-03-10T09:00:00Z'
        }
        $spec.Remove($Field)
        { Read-ConsoleHeartbeat -Json ($spec | ConvertTo-Json -Compress) } |
            Should -Throw "*'$Field'*"
    }

    It 'rejects a bad timestamp <Field>' -TestCases @(
        @{ Field = 'bootTime' },
        @{ Field = 'sentAt' }
    ) {
        param([string]$Field)
        $spec = @{
            device       = '01'
            machineId    = 'm'
            bootTime     = '2026-03-10T08:00:00Z'
            phase        = 'open'
            pdfVersion   = 'abc'
            lockdownMode = 'RegistryLockdown'
            sentAt       = '2026-03-10T09:00:00Z'
        }
        $spec[$Field] = 'not a timestamp'
        { Read-ConsoleHeartbeat -Json ($spec | ConvertTo-Json -Compress) } |
            Should -Throw "*$Field*ISO-8601*"
    }
}

Describe 'Test-ConsoleAuthorization' {
    It 'accepts the matching bearer token' {
        Test-ConsoleAuthorization -Header 'Bearer room-secret' -Token 'room-secret' | Should -BeTrue
    }

    It 'rejects a missing header' {
        Test-ConsoleAuthorization -Header $null -Token 'room-secret' | Should -BeFalse
    }

    It 'rejects a wrong token' {
        Test-ConsoleAuthorization -Header 'Bearer wrong' -Token 'room-secret' | Should -BeFalse
    }

    It 'rejects a token with the wrong case' {
        Test-ConsoleAuthorization -Header 'Bearer Room-Secret' -Token 'room-secret' | Should -BeFalse
    }

    It 'rejects a non-bearer scheme' {
        Test-ConsoleAuthorization -Header 'Basic room-secret' -Token 'room-secret' | Should -BeFalse
    }

    It 'rejects an empty token' {
        Test-ConsoleAuthorization -Header 'Bearer ' -Token '' | Should -BeFalse
    }
}

Describe 'Get-ConsoleDeviceRow' {
    BeforeAll {
        function Get-ConsoleEntry {
            param(
                [datetimeoffset]$LastSeen = ([datetimeoffset]::UtcNow),
                [datetimeoffset]$BootTime = ([datetimeoffset]'2026-03-10T08:00:00+00:00'),
                $RebootedAt = $null,
                [string]$PdfVersion = 'v1',
                [hashtable]$RecentMachineIds = @{ 'mid-1' = [datetimeoffset]::UtcNow }
            )
            @{
                LastSeen         = $LastSeen
                BootTime         = $BootTime
                RebootedAt       = $RebootedAt
                MachineId        = 'mid-1'
                Phase            = 'open'
                PdfVersion       = $PdfVersion
                LockdownMode     = 'RegistryLockdown'
                ClockOffset      = [timespan]::FromMilliseconds(4)
                RecentMachineIds = $RecentMachineIds
            }
        }
    }

    It 'flags nothing on a healthy device' {
        $rows = Get-ConsoleDeviceRow -Devices @{ '01' = Get-ConsoleEntry } -Now ([datetimeoffset]::UtcNow)
        @($rows)[0].flags | Should -BeNullOrEmpty
    }

    It 'flags a silent exam page after 15 s, and only on a laptop that still reports' {
        $now = [datetimeoffset]::UtcNow
        $silent = Get-ConsoleEntry -LastSeen $now
        $silent.PageSilentSeconds = 15
        $gone = Get-ConsoleEntry -LastSeen $now.AddSeconds(-20)
        $gone.PageSilentSeconds = 60
        $live = Get-ConsoleEntry -LastSeen $now
        $live.PageSilentSeconds = 14

        $rows = @(Get-ConsoleDeviceRow -Devices @{ '01' = $silent; '02' = $gone; '03' = $live } -Now $now)

        $rows[0].flags | Should -Be @('page-silent')
        $rows[1].flags | Should -Be @('offline')
        $rows[2].flags | Should -BeNullOrEmpty
    }

    It 'dates a flag from when it appeared, until it clears' {
        $start = [datetimeoffset]'2026-03-10T09:00:00+00:00'
        $seen = @{}
        function Get-Since {
            param([string[]]$Flags, [int]$Minute)
            $row = [pscustomobject]@{ device = '01'; lastSeen = '2026-03-10T08:59:00.0000000+00:00'; flags = $Flags }
            Add-ConsoleFlagSince -Rows @($row) -Seen $seen -Now $start.AddMinutes($Minute)
            $row.flagSince
        }

        $first = (Get-Since -Flags 'page-silent' -Minute 0)['page-silent']
        (Get-Since -Flags 'page-silent' -Minute 5)['page-silent'] | Should -Be $first
        $null = Get-Since -Flags @() -Minute 6
        (Get-Since -Flags 'page-silent' -Minute 7)['page-silent'] | Should -Not -Be $first
        (Get-Since -Flags 'offline' -Minute 8)['offline'] | Should -Be '2026-03-10T08:59:00.0000000+00:00'
    }

    It 'flags offline after 15 s without a heartbeat' {
        $rows = Get-ConsoleDeviceRow -Devices @{
            '01' = Get-ConsoleEntry -LastSeen ([datetimeoffset]::UtcNow.AddSeconds(-16))
        } -Now ([datetimeoffset]::UtcNow)
        @($rows)[0].flags | Should -Contain 'offline'
    }

    It 'does not flag offline at 14 s' {
        $rows = Get-ConsoleDeviceRow -Devices @{
            '01' = Get-ConsoleEntry -LastSeen ([datetimeoffset]::UtcNow.AddSeconds(-14))
        } -Now ([datetimeoffset]::UtcNow)
        @($rows)[0].flags | Should -Not -Contain 'offline'
    }

    It 'flags offline at exactly 15 s' {
        $now = [datetimeoffset]::UtcNow
        $rows = Get-ConsoleDeviceRow -Devices @{
            '01' = Get-ConsoleEntry -LastSeen $now.AddSeconds(-15)
        } -Now $now
        @($rows)[0].flags | Should -Contain 'offline'
    }

    It 'keeps a recent reboot flagged' {
        $rows = Get-ConsoleDeviceRow -Devices @{
            '01' = Get-ConsoleEntry -RebootedAt ([datetimeoffset]::UtcNow.AddSeconds(-10))
        } -Now ([datetimeoffset]::UtcNow)
        @($rows)[0].flags | Should -Contain 'rebooted'
    }

    It 'clears an old reboot flag' {
        $rows = Get-ConsoleDeviceRow -Devices @{
            '01' = Get-ConsoleEntry -RebootedAt ([datetimeoffset]::UtcNow.AddMinutes(-6))
        } -Now ([datetimeoffset]::UtcNow)
        @($rows)[0].flags | Should -Not -Contain 'rebooted'
    }

    It 'flags duplicate when two machineIds report one device in 60 s' {
        $rows = Get-ConsoleDeviceRow -Devices @{
            '01' = Get-ConsoleEntry -RecentMachineIds @{
                'mid-1' = [datetimeoffset]::UtcNow
                'mid-2' = [datetimeoffset]::UtcNow.AddSeconds(-30)
            }
        } -Now ([datetimeoffset]::UtcNow)
        @($rows)[0].flags | Should -Contain 'duplicate'
    }

    It 'clears duplicate once the older machineId leaves the 60 s window' {
        $rows = Get-ConsoleDeviceRow -Devices @{
            '01' = Get-ConsoleEntry -RecentMachineIds @{
                'mid-1' = [datetimeoffset]::UtcNow
                'mid-2' = [datetimeoffset]::UtcNow.AddSeconds(-61)
            }
        } -Now ([datetimeoffset]::UtcNow)
        @($rows)[0].flags | Should -Not -Contain 'duplicate'
    }

    It 'flags wrong-version on the device outside the majority' {
        $rows = @(Get-ConsoleDeviceRow -Now ([datetimeoffset]::UtcNow) -Devices @{
            '01' = Get-ConsoleEntry -PdfVersion 'v1'
            '02' = Get-ConsoleEntry -PdfVersion 'v1'
            '03' = Get-ConsoleEntry -PdfVersion 'v2'
        })
        ($rows | Where-Object { $_.device -eq '03' }).flags | Should -Contain 'wrong-version'
        ($rows | Where-Object { $_.device -eq '01' }).flags | Should -Not -Contain 'wrong-version'
    }

    It 'does not flag a version when the reported versions are tied' {
        $rows = @(Get-ConsoleDeviceRow -Now ([datetimeoffset]::UtcNow) -Devices @{
            '01' = Get-ConsoleEntry -PdfVersion 'v1'
            '02' = Get-ConsoleEntry -PdfVersion 'v2'
        })
        $rows.flags | Should -Not -Contain 'wrong-version'
    }

    It 'orders rows by device number' {
        $rows = @(Get-ConsoleDeviceRow -Now ([datetimeoffset]::UtcNow) -Devices @{
            '03' = Get-ConsoleEntry
            '01' = Get-ConsoleEntry
            '02' = Get-ConsoleEntry
        })
        $rows[0].device | Should -Be '01'
        $rows[1].device | Should -Be '02'
        $rows[2].device | Should -Be '03'
    }
}

Describe 'Room publication' {
    BeforeEach {
        $share = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -Path (Join-Path $share 'Device 01') -ItemType Directory -Force | Out-Null
    }

    It 'publishes a complete PDF and schedule, then switches to the next version' {
        $publish = Join-Path $PSScriptRoot '..\apps\room\publish.ps1'
        $pdf = Join-Path $PSScriptRoot 'fixtures\exam.pdf'
        $opens = [datetimeoffset]::Now.AddMinutes(5)
        $closes = $opens.AddHours(1)
        & $publish -Pdf $pdf -SharePath $share -DeviceFolder 'Device 01' -Title 'First' -OpensAt $opens -ClosesAt $closes
        $device = Join-Path $share 'Device 01'
        $first = Get-Content (Join-Path $device 'publication.txt') -Raw
        & $publish -Pdf $pdf -SharePath $share -DeviceFolder 'Device 01' -Title 'Second' -OpensAt $opens -ClosesAt $closes
        $second = Get-Content (Join-Path $device 'publication.txt') -Raw
        $second | Should -Not -Be $first
        $version = Join-Path (Join-Path $device 'publications') $second
        (Get-FileHash (Join-Path $version 'Exam.pdf')).Hash | Should -Be (Get-FileHash $pdf).Hash
        (Get-Content (Join-Path $version 'exam.json') -Raw | ConvertFrom-Json).title | Should -Be 'Second'
    }

    It 'rejects an invalid device before changing any device' {
        $publish = Join-Path $PSScriptRoot '..\apps\room\publish.ps1'
        $pdf = Join-Path $PSScriptRoot 'fixtures\exam.pdf'
        { & $publish -Pdf $pdf -SharePath $share -DeviceFolder @('Device 01', '../escape') -Title 'Exam' `
            -OpensAt ([datetimeoffset]::Now) -ClosesAt ([datetimeoffset]::Now.AddHours(1)) } | Should -Throw
        Test-Path (Join-Path $share 'Device 01/publication.txt') | Should -BeFalse
    }
}

Describe 'Get-ConsolePage' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\apps\room\page.ps1')
    }

    It 'fills the language and session key into the HTML and nowhere else' {
        $page = Get-ConsolePage -Language 'es' -SessionKey 'abc123'
        $html = [Text.Encoding]::UTF8.GetString($page['/'].Bytes)

        $html | Should -BeLike '*<html lang="es">*'
        $html | Should -BeLike '*name="proctor-session" content="abc123"*'
        $html | Should -Not -BeLike '*{{*'
        [Text.Encoding]::UTF8.GetString($page['/console.js'].Bytes) | Should -Not -BeLike '*abc123*'
    }

    It 'serves the script and style the HTML asks for, with UTF-8 types' {
        $page = Get-ConsolePage -Language 'en' -SessionKey 'abc123'
        $html = [Text.Encoding]::UTF8.GetString($page['/'].Bytes)

        foreach ($path in [regex]::Matches($html, '(?:src|href)="(/[^"]+)"') | ForEach-Object { $_.Groups[1].Value }) {
            $page[$path].ContentType | Should -BeLike '*charset=utf-8'
            $page[$path].Bytes.Length | Should -BeGreaterThan 0
        }
        [Text.Encoding]::UTF8.GetString($page['/console.js'].Bytes) | Should -BeLike '*Cerrar ahora*'
    }
}

Describe 'Room publication recovery' {
    It 'reads each device publication from the share' {
        . (Join-Path $PSScriptRoot '..\apps\room\publications.ps1')
        $share = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $device = Join-Path $share 'Device 01'
        New-Item -ItemType Directory -Path $device -Force | Out-Null
        $id = [guid]::NewGuid().ToString('N')
        Set-Content -LiteralPath (Join-Path $device 'publication.txt') -Value $id
        $versions = Get-RoomPublication -SharePath $share -Devices @('01', '02')
        $versions['01'] | Should -Be $id
        $versions.ContainsKey('02') | Should -BeFalse
    }

    It 'rejects conflicting publication pointers for one device' {
        . (Join-Path $PSScriptRoot '..\apps\room\publications.ps1')
        $share = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($name in 'Device 01', 'Dispositivo 01') {
            $device = Join-Path $share $name
            New-Item -ItemType Directory -Path $device -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $device 'publication.txt') -Value ([guid]::NewGuid().ToString('N'))
        }
        { Get-RoomPublication -SharePath $share -Devices @('01') } | Should -Throw '*Multiple*'
    }
}

Describe 'Room schedule changes' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '..\apps\room\publications.ps1')
        $script:now = [datetimeoffset]'2026-03-10T09:00:00+00:00'
    }

    BeforeEach {
        $share = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($name in 'Device 01', 'Dispositivo 02') {
            New-Item -ItemType Directory -Path (Join-Path $share $name) -Force | Out-Null
        }
        $null = & (Join-Path $PSScriptRoot '..\apps\room\publish.ps1') -Pdf (Join-Path $PSScriptRoot 'fixtures\exam.pdf') `
            -SharePath $share -DeviceFolder 'Device 01', 'Dispositivo 02' -Title 'Midterm' `
            -OpensAt $now.AddHours(1) -ClosesAt $now.AddHours(2)

        function Get-Published {
            Get-RoomExam -SharePath $share -Publications (Get-RoomPublication -SharePath $share -Devices @('01', '02'))
        }
    }

    It 'lists one exam with every folder that points at it' {
        $exam = @(Get-Published)

        $exam.Count | Should -Be 1
        $exam[0].title | Should -Be 'Midterm'
        $exam[0].folders | Should -Be @('Device 01', 'Dispositivo 02')
        [datetimeoffset]$exam[0].opensAt | Should -Be $now.AddHours(1)
    }

    It 'closes an unopened exam now with the same PDF in every folder' {
        $before = Get-Published

        $null = Publish-RoomSchedule -SharePath $share -Devices @('01', '02') -Id $before.id -Action close -Now $now

        $after = @(Get-Published)
        $after.Count | Should -Be 1
        $after[0].id | Should -Not -Be $before.id
        $after[0].folders | Should -Be $before.folders
        [datetimeoffset]$after[0].closesAt | Should -Be $now
        [datetimeoffset]$after[0].opensAt | Should -BeLessThan $now
        $pdf = Join-Path $share "Dispositivo 02\publications\$($after[0].id)\Exam.pdf"
        (Get-FileHash $pdf).Hash | Should -Be (Get-FileHash (Join-Path $PSScriptRoot 'fixtures\exam.pdf')).Hash
    }

    It 'starts an exam now and keeps its closing time' {
        $null = Publish-RoomSchedule -SharePath $share -Devices @('01', '02') -Id (Get-Published).id -Action start -Now $now

        [datetimeoffset](Get-Published).opensAt | Should -Be $now
        [datetimeoffset](Get-Published).closesAt | Should -Be $now.AddHours(2)
    }

    It 'refuses a publication that was replaced meanwhile' {
        $old = (Get-Published).id
        $null = Publish-RoomSchedule -SharePath $share -Devices @('01', '02') -Id $old -Action start -Now $now

        { Publish-RoomSchedule -SharePath $share -Devices @('01', '02') -Id $old -Action close -Now $now } |
            Should -Throw '*no longer current*'
    }

    It 'refuses to reopen a closed exam' {
        { Publish-RoomSchedule -SharePath $share -Devices @('01', '02') -Id (Get-Published).id -Action start -Now $now.AddHours(3) } |
            Should -Throw '*already closed*'
    }
}
