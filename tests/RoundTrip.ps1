#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$InformationPreference = 'Continue'

$root = Split-Path -Path $PSScriptRoot -Parent
$shareName = 'ProctorExamShare'
$shareDir = 'C:\proctor-share'
$deviceDir = Join-Path -Path $shareDir -ChildPath 'Device 01'
$fixture = Join-Path -Path $root -ChildPath 'tests\fixtures\exam.pdf'
$userName = 'Alumno-01'
$kioskPort = 8472
$kioskBase = "http://127.0.0.1:$kioskPort"
$shareUser = 'proctor-share'
$sharePassword = 'CI-Share-Read-Only-7'
$consoleToken = 'CI-Console-Token-7'
$otherToken = 'CI-Console-Token-99'
$tlsToken = 'CI-Console-Token-98'
$tokensFile = Join-Path $env:TEMP 'proctor-device-tokens.json'
@{ '01' = $consoleToken; '99' = $otherToken; '98' = $tlsToken } |
    ConvertTo-Json | Set-Content -Path $tokensFile -Encoding UTF8

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw "ASSERT FAILED: $Message"
    }
    Write-Information "  ok: $Message"
}

function Get-KioskStatusCode {
    param([string]$Url)
    try {
        return [int](Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 10).StatusCode
    }
    catch {
        return [int]$_.Exception.Response.StatusCode
    }
}

function Get-FreePort {
    $probe = New-Object System.Net.Sockets.TcpListener -ArgumentList ([System.Net.IPAddress]::Loopback), 0
    $probe.Start()
    $port = $probe.LocalEndpoint.Port
    $probe.Stop()
    return $port
}

function Invoke-TestConsole {
    # Returns the process and the certificate fingerprint the console printed.
    param([string]$Arguments)
    $log = Join-Path $env:TEMP "proctor-console-$([guid]::NewGuid().ToString('N'))"
    $script = Join-Path -Path $root -ChildPath 'apps\room\console.ps1'
    $process = Start-Process -FilePath 'powershell.exe' -PassThru -WindowStyle Hidden `
        -ArgumentList "-NonInteractive -NoProfile -ExecutionPolicy Bypass -File `"$script`" $Arguments" `
        -RedirectStandardOutput "$log.out" -RedirectStandardError "$log.err"
    # A first start in a VM on a loaded host has taken almost four minutes.
    $deadline = (Get-Date).AddMinutes(6)
    do {
        $printed = [string](Get-Content -Path "$log.out" -Raw -ErrorAction SilentlyContinue)
        if ($printed -match 'consoleFingerprint: ([0-9A-F]{64})') {
            return [pscustomobject]@{ Process = $process; Fingerprint = $Matches[1] }
        }
        Start-Sleep -Milliseconds 500
    } while (-not $process.HasExited -and (Get-Date) -lt $deadline)
    throw "the console printed no fingerprint: $(Get-Content -Path "$log.err" -Raw -ErrorAction SilentlyContinue)"
}

function Wait-KioskServer {
    # A first start on a freshly cloned VM on a busy host has taken over a minute.
    param([string]$Url)
    $deadline = (Get-Date).AddMinutes(3)
    do {
        if ((Get-KioskStatusCode -Url "$Url/state") -eq 200) { return $true }
        Start-Sleep -Seconds 1
    } while ((Get-Date) -lt $deadline)
    return $false
}

function Get-ConsoleStatusCode {
    param([string]$Body)
    try {
        Invoke-WebRequest -Uri "$consoleBase/heartbeat" -Method Post -Body $Body `
            -ContentType 'application/json' -Headers @{ Authorization = "Bearer $otherToken" } `
            -UseBasicParsing -TimeoutSec 10 | Out-Null
        return 200
    }
    catch {
        return [int]$_.Exception.Response.StatusCode
    }
}

function Get-CurrentExamDir {
    # The version folder the sync last published under the data dir; $null
    # when the sync has never completed.
    return Resolve-ExamVersion -DataDir 'C:\ProgramData\proctor'
}

function Wait-TaskResult {
    # The task also runs every minute, so a run can begin between two queries.
    # 267009 (SCHED_S_TASK_RUNNING) marks a result that is not final.
    param([string]$TaskName)
    $deadline = (Get-Date).AddMinutes(2)
    do {
        $task = Get-ScheduledTask -TaskName $TaskName
        $info = Get-ScheduledTaskInfo -TaskName $TaskName
        if ($task.State -eq 'Ready' -and $info.LastTaskResult -ne 267009) { return $info }
        Start-Sleep -Seconds 1
    } while ((Get-Date) -lt $deadline)
    throw "$TaskName still running after 2 minutes"
}

function Get-SyncRunResult {
    # A start is ignored while a run is in progress, and that run may predate
    # the caller's changes to the share. Wait for it to end first.
    param([string]$TaskName)
    Wait-TaskResult -TaskName $TaskName | Out-Null
    Start-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 2
    return Wait-TaskResult -TaskName $TaskName
}

function Invoke-SyncTask {
    param([string]$TaskName)
    $info = Get-SyncRunResult -TaskName $TaskName
    Write-Information "  LastTaskResult: $($info.LastTaskResult)"
    if ($info.LastTaskResult -ne 0) {
        Get-Content -Path 'C:\Kiosk\Logs\*.log' -ErrorAction SilentlyContinue
        throw "sync task failed with result $($info.LastTaskResult)"
    }
}

function Write-ExamJson {
    param([datetimeoffset]$OpensAt, [datetimeoffset]$ClosesAt)
    @{
        title    = 'CI exam window'
        opensAt  = $OpensAt.ToString('o')
        closesAt = $ClosesAt.ToString('o')
    } | ConvertTo-Json | Set-Content -Path (Join-Path $deviceDir 'exam.json') -Encoding UTF8
}

Import-Module (Join-Path -Path $root -ChildPath 'packages\core\proctor.psm1') -Force

Write-Information 'Checking device token provisioning...'
$generatedTokensName = "proctor-generated-$([guid]::NewGuid().ToString('N')).json"
$generatedTokensPath = Join-Path $env:TEMP $generatedTokensName
Push-Location $env:TEMP
try {
    & (Join-Path $root 'apps\room\create-tokens.ps1') -OutputPath $generatedTokensName -DeviceNumber @('01', '02')
}
finally { Pop-Location }
$generatedTokens = Get-Content $generatedTokensPath -Raw | ConvertFrom-Json
Assert-True ($generatedTokens.'01' -and $generatedTokens.'02' -and $generatedTokens.'01' -cne $generatedTokens.'02') 'each device gets a distinct token'
Assert-True ((Get-Acl $generatedTokensPath).AreAccessRulesProtected) 'token file does not inherit broad permissions'
Remove-Item $generatedTokensPath -Force

Write-Information 'Setting up the exam share...'
New-Item -Path $deviceDir -ItemType Directory -Force | Out-Null
Copy-Item -Path $fixture -Destination (Join-Path $deviceDir 'exam.pdf') -Force

$securePassword = New-Object System.Security.SecureString
foreach ($c in $sharePassword.ToCharArray()) {
    $securePassword.AppendChar($c)
}
New-LocalUser -Name $shareUser -Password $securePassword -PasswordNeverExpires -AccountNeverExpires | Out-Null
New-SmbShare -Name $shareName -Path $shareDir -ReadAccess $shareUser -FullAccess 'Administrators' | Out-Null
& icacls.exe $shareDir /inheritance:r /grant 'Administrators:(OI)(CI)F' /grant 'SYSTEM:(OI)(CI)F' /grant "${shareUser}:(OI)(CI)R" | Out-Null

$shareAccess = (Get-SmbShareAccess -Name $shareName).AccountName
Assert-True (@($shareAccess | Where-Object { $_ -match 'Everyone|ANONYMOUS LOGON' }).Count -eq 0) 'share allows no Everyone or anonymous access'

Write-Information ''
Write-Information 'Checking console.ps1 rolls back a failed start...'
$busyPort = Get-FreePort
$busyTlsPort = Get-FreePort
$busyRuleName = "ProctorConsole-$busyPort"
$busyRuleDescription = 'pre-existing rule from RoundTrip'
New-NetFirewallRule -DisplayName $busyRuleName -Description $busyRuleDescription `
    -Direction Inbound -Action Allow -Protocol TCP -LocalPort $busyPort -Profile Private | Out-Null
$squatter = New-Object System.Net.Sockets.TcpListener -ArgumentList ([System.Net.IPAddress]::Any), $busyPort
$squatter.Start()
$consoleScript = Join-Path -Path $root -ChildPath 'apps\room\console.ps1'
$busyStdout = Join-Path -Path $env:TEMP -ChildPath "proctor-console-$busyPort.out"
$busyStderr = Join-Path -Path $env:TEMP -ChildPath "proctor-console-$busyPort.err"
$busyProcess = Start-Process -FilePath 'powershell.exe' -Wait -PassThru -NoNewWindow `
    -ArgumentList "-NonInteractive -NoProfile -ExecutionPolicy Bypass -File `"$consoleScript`" -Port $busyPort -TlsPort $busyTlsPort -TokensFile `"$tokensFile`"" `
    -RedirectStandardOutput $busyStdout -RedirectStandardError $busyStderr
$busyExit = $busyProcess.ExitCode
Remove-Item -Path $busyStdout, $busyStderr -Force -ErrorAction SilentlyContinue
$squatter.Stop()
try {
    Assert-True ($busyExit -ne 0) 'console.ps1 exits nonzero when the port is taken'
    Assert-True ($null -eq (Get-UrlAclReservation -Prefix "http://+:$busyPort/")) 'failed console start removes its URL reservation'
    Assert-True ($null -eq (Get-UrlAclReservation -Prefix "https://+:$busyTlsPort/")) 'failed console start removes its TLS reservation'
    $keptBusyRules = @(Get-NetFirewallRule -DisplayName $busyRuleName -ErrorAction SilentlyContinue)
    Assert-True ($keptBusyRules.Count -eq 1) 'pre-existing firewall rule survives a failed console start'
    Assert-True ($keptBusyRules[0].Description -eq $busyRuleDescription) 'pre-existing firewall rule keeps its definition'
    Assert-True (-not (Get-NetFirewallRule -DisplayName "$busyRuleName-*" -ErrorAction SilentlyContinue)) 'failed console start removes its session firewall rule'
}
finally {
    Get-NetFirewallRule -DisplayName $busyRuleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
}

Write-Information ''
Write-Information 'Starting the console...'
$consolePort = Get-FreePort
$tlsPort = Get-FreePort
# A test-only skew of ten minutes proves the laptops follow the console
# clock: a window that opens in five local minutes reads as open to them.
$roomConsole = Invoke-TestConsole -Arguments "-Port $consolePort -TokensFile `"$tokensFile`" -ClockSkewSeconds 600 -SharePath `"$shareDir`" -TlsPort $tlsPort"
$consoleBase = "http://127.0.0.1:$consolePort"

$configPath = Join-Path -Path $env:TEMP -ChildPath 'proctor-ci.json'
@{
    server       = '127.0.0.1'
    share        = $shareName
    userPrefix   = 'Alumno'
    deviceNumber = '01'
    examTitle    = 'CI exam'
    language     = 'en'
    shareUser    = $shareUser
    port         = $kioskPort
    consoleUrl   = "https://localhost:$tlsPort"
    consoleToken = $consoleToken
    consoleFingerprint = $roomConsole.Fingerprint
} | ConvertTo-Json | Set-Content -Path $configPath -Encoding UTF8

$shareCredential = New-Object System.Management.Automation.PSCredential -ArgumentList $shareUser, $securePassword
# A PSCredential cannot cross a powershell.exe -File boundary; the string
# form is bound as a username and the binder prompts for a password, which
# hangs CI. Seed share.cred through the same function install uses, and
# pass shareUser in the config instead.
Install-ShareCredential -Credential $shareCredential -DataDir 'C:\ProgramData\proctor'

Write-Information ''
Write-Information 'Running install.ps1...'
& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $root -ChildPath 'apps\it\install.ps1') `
    -Config $configPath
Assert-True ($LASTEXITCODE -eq 0) 'install.ps1 exits 0'

$editionId = Get-WindowsEditionId
Write-Information ''
Write-Information "Edition: $editionId"
Write-Information "Lockdown: $(Get-LockdownMode -EditionId $editionId)"

Write-Information 'Checking install state...'
$account = Get-LocalUser -Name $userName -ErrorAction SilentlyContinue
Assert-True ($null -ne $account) "account $userName exists"
$sid = $account.SID.Value
Assert-True ($null -eq $account.PasswordExpires) 'student password never expires'
Assert-True (@(Get-LocalGroupMember -SID 'S-1-5-32-545' | Where-Object { $_.SID.Value -eq $sid }).Count -eq 1) 'student is a user, so the sign-in screen lists the account'

$profileEntry = Get-CimInstance Win32_UserProfile -Filter "SID='$sid'" -ErrorAction SilentlyContinue
Assert-True ($null -ne $profileEntry) 'profile exists without a logon'
Assert-True (Test-Path (Join-Path $profileEntry.LocalPath 'NTUSER.DAT')) 'NTUSER.DAT exists'

$winlogon = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Assert-True ($winlogon.AutoAdminLogon -eq '1') 'auto-logon enabled'
Assert-True ($winlogon.DefaultUserName -eq $userName) 'auto-logon targets the student'

Assert-True ($null -ne (Get-NetFirewallRule -DisplayName "BlockInternet-$userName" -ErrorAction SilentlyContinue)) 'outbound block rule exists'
Assert-True ($null -eq (Get-NetFirewallRule -DisplayName "AllowSMB-$userName" -ErrorAction SilentlyContinue)) 'no SMB allow rule for the student'

# Read the hive before the probe: its logon loads the hive under HKU, and
# handles this process opens there would keep it loaded through uninstall.
$hive = Mount-UserHive -Sid $sid
try {
    Assert-True (Test-Path "$($hive.Root)\Software\Policies\Microsoft\Edge") 'Edge policies in the student hive'
    if ((Get-LockdownMode -EditionId $editionId) -eq 'RegistryLockdown') {
        Assert-True (Test-Path "$($hive.Root)\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer") 'Explorer restrictions in the student hive'
        $system = Get-ItemProperty -Path "$($hive.Root)\Software\Microsoft\Windows\CurrentVersion\Policies\System"
        Assert-True ($system.Shell -like '*\shell.ps1*') 'kiosk shell replaces Explorer'
        $sticky = Get-ItemProperty -Path "$($hive.Root)\Control Panel\Accessibility\StickyKeys"
        Assert-True ($sticky.Flags -eq '506') 'the Sticky Keys hotkey is off'
    }
}
finally {
    Dismount-UserHive -Hive $hive
}

if ((Get-LockdownMode -EditionId $editionId) -eq 'AssignedAccess') {
    $probe = Join-Path $root 'tests\AssignedAccessProbe.ps1'
    $resultPath = 'C:\ProgramData\proctor\assigned-access-probe.txt'
    Invoke-SystemTask -TaskName 'ProctorAssignedAccessProbe' `
        -Arguments "-File `"$probe`" -UserName `"$userName`" -KioskUrl `"$kioskBase/`" -Result `"$resultPath`"" `
        -ResultPath $resultPath
    Write-Information '  ok: Assigned Access names the student and kiosk URL'
}

$blockFilter = Get-NetFirewallRule -DisplayName "BlockInternet-$userName" | Get-NetFirewallSecurityFilter
Assert-True ($blockFilter.LocalUser -match [regex]::Escape($sid)) 'block rule applies to the student SID'

# Windows Firewall never filters loopback, so the probe dials an outside host.
# The admin control connection shows the host is reachable from this runner. It
# is an address because the test VM resolves no names.
$probeTarget = '1.1.1.1'
$control = New-Object System.Net.Sockets.TcpClient
$controlConnected = $false
try {
    $controlConnect = $control.BeginConnect($probeTarget, 443, $null, $null)
    $controlConnected = $controlConnect.AsyncWaitHandle.WaitOne(5000) -and $control.Connected
}
finally {
    $control.Close()
}
Assert-True $controlConnected "admin reaches $($probeTarget):443"

Write-Information "Checking the student cannot reach $($probeTarget):443..."
$probeScript = 'C:\Users\Public\fw-probe.ps1'
$probeResult = 'C:\Users\Public\fw-probe.txt'
if (Test-Path $probeResult) { Remove-Item $probeResult -Force }
@"
`$target = '$probeTarget'
`$result = "C:\Users\Public\fw-probe.txt"
try {
    `$client = New-Object System.Net.Sockets.TcpClient
    `$connect = `$client.BeginConnect(`$target, 443, `$null, `$null)
    if (`$connect.AsyncWaitHandle.WaitOne(5000) -and `$client.Connected) {
        "connected" | Set-Content -Path `$result
    } else {
        "blocked" | Set-Content -Path `$result
    }
} catch {
    "blocked" | Set-Content -Path `$result
}
"@ | Set-Content -Path $probeScript -Encoding UTF8

# Start-Process -Credential logs on without loading the student profile, so
# the hive stays unloaded and uninstall can delete the profile afterwards.
$probePasswordPlain = "P!$([guid]::NewGuid().ToString('N').Substring(0, 16))"
$probePassword = New-Object System.Security.SecureString
foreach ($c in $probePasswordPlain.ToCharArray()) { $probePassword.AppendChar($c) }
Set-LocalUser -Name $userName -Password $probePassword
try {
    $probeCredential = New-Object System.Management.Automation.PSCredential($userName, $probePassword)
    $probeProcess = Start-Process -FilePath 'powershell.exe' -Credential $probeCredential `
        -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$probeScript`"" `
        -WorkingDirectory 'C:\Users\Public' -WindowStyle Hidden -Wait -PassThru
    Write-Information "  probe exit code: $($probeProcess.ExitCode)"
}
finally {
    try {
        # Set-LocalUser cannot set an empty password; ADSI can.
        $account = [ADSI]"WinNT://$env:COMPUTERNAME/$userName,user"
        $account.Invoke('SetPassword', '')
    } catch {
        Write-Warning "Could not restore the empty password: $($_.Exception.Message)"
    }
}

$probeOut = Get-Content -Path $probeResult -TotalCount 1 -ErrorAction SilentlyContinue
Write-Information "  probe result: $probeOut"
Assert-True ($probeProcess.ExitCode -eq 0) "probe ran (exit $($probeProcess.ExitCode))"
Assert-True ($probeOut -eq 'blocked') 'student cannot open an outbound connection'
Assert-True (-not (Test-Path "Registry::HKEY_USERS\$sid")) 'probe left the student hive unloaded'

Assert-True (Test-Path 'C:\Kiosk\index.html') 'index.html deployed'
Assert-True (Test-Path 'C:\Kiosk\sync-exam.ps1') 'sync-exam.ps1 deployed'
Assert-True (Test-Path 'C:\Kiosk\server.ps1') 'server.ps1 deployed'
Assert-True (Test-Path 'C:\Kiosk\proctor.psm1') 'proctor.psm1 deployed'

$kioskAcl = Get-Acl -Path 'C:\Kiosk'
$studentRights = $kioskAcl.Access | Where-Object { $_.IdentityReference -match [regex]::Escape($userName) }
Assert-True ($null -ne $studentRights) 'student has an explicit ACE on C:\Kiosk'
Assert-True (@($studentRights | Where-Object { $_.FileSystemRights -match 'Write|Modify|FullControl' }).Count -eq 0) 'student cannot write C:\Kiosk'

$credAcl = Get-Acl -Path 'C:\ProgramData\proctor\share.cred'
$credSids = $credAcl.Access | ForEach-Object { $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value }
Assert-True ($credSids.Count -eq 2 -and $credSids -contains 'S-1-5-18' -and $credSids -contains 'S-1-5-32-544') 'share.cred readable only by SYSTEM and Administrators'
Assert-True ((Get-Acl -Path 'C:\ProgramData\proctor').AreAccessRulesProtected) 'proctor data folder inherits no other ACEs'


$task = Get-ScheduledTask -TaskName "ExamSync-$userName" -ErrorAction SilentlyContinue
Assert-True ($null -ne $task) 'sync task registered'
Assert-True ($task.Principal.LogonType -eq 'ServiceAccount') 'task logon type is ServiceAccount'
Assert-True ($task.Principal.UserId -match 'SYSTEM') 'task runs as SYSTEM'

$serverTask = Get-ScheduledTask -TaskName "ExamServer-$userName" -ErrorAction SilentlyContinue
Assert-True ($null -ne $serverTask) 'server task registered'
Assert-True ($serverTask.Principal.UserId -match 'SYSTEM') 'server task runs as SYSTEM'
Assert-True ($serverTask.Triggers[0].CimClass.CimClassName -eq 'MSFT_TaskBootTrigger') 'server task starts at boot'
Assert-True ($null -ne (Get-UrlAclReservation -Prefix "$kioskBase/")) 'URL ACL reserved for the kiosk port'

Write-Information ''
Write-Information 'Checking install refuses a different port...'
$installJsonBefore = Get-Content -Path 'C:\ProgramData\proctor\install.json' -Raw
$serverTaskBefore = (Get-ScheduledTask -TaskName "ExamServer-$userName").Actions[0].Arguments
& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $root -ChildPath 'apps\it\install.ps1') `
    -Config $configPath -Port 8473
Assert-True ($LASTEXITCODE -ne 0) 'install refuses a port change while installed'
Assert-True (Test-Path 'C:\ProgramData\proctor\install.json') 'install metadata records the port'
Assert-True ((Get-Content -Path 'C:\ProgramData\proctor\install.json' -Raw) -eq $installJsonBefore) 'refused install leaves install.json unchanged'
Assert-True (((Get-ScheduledTask -TaskName "ExamServer-$userName").Actions[0].Arguments) -eq $serverTaskBefore) 'refused install leaves the server task unchanged'

Write-Information ''
Write-Information 'Checking install refuses a foreign URL reservation...'
$proctorSddl = Get-ProctorUrlAclSddl
& netsh.exe http delete urlacl "url=$kioskBase/" | Out-Null
& netsh.exe http add urlacl "url=$kioskBase/" "sddl=D:(A;;GX;;;SY)(A;;GX;;;BA)" | Out-Null
& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $root -ChildPath 'apps\it\install.ps1') `
    -Config $configPath
Assert-True ($LASTEXITCODE -ne 0) 'install fails on a foreign URL reservation'
Assert-True ($null -ne (Get-UrlAclReservation -Prefix "$kioskBase/")) 'foreign reservation untouched by install'
Assert-True ((Get-Content -Path 'C:\ProgramData\proctor\install.json' -Raw) -eq $installJsonBefore) 'failed install leaves install.json unchanged'
Assert-True (((Get-ScheduledTask -TaskName "ExamServer-$userName").Actions[0].Arguments) -eq $serverTaskBefore) 'failed install leaves the server task unchanged'
& netsh.exe http delete urlacl "url=$kioskBase/" | Out-Null
& netsh.exe http add urlacl "url=$kioskBase/" "sddl=$proctorSddl" | Out-Null

Write-Information ''
Write-Information 'Running the sync task...'
Invoke-SyncTask -TaskName "ExamSync-$userName"
Write-Information '  ok: sync task last result is 0'

$examDir = Get-CurrentExamDir
Assert-True ($null -ne $examDir) 'sync published an exam version'
Assert-True (Test-Path (Join-Path $examDir 'Exam.pdf')) 'Exam.pdf was copied from the share'
Assert-True (-not (Test-Path 'C:\Kiosk\Exam.pdf')) 'C:\Kiosk holds no readable Exam.pdf'
Assert-True (-not (Test-Path 'C:\ProgramData\proctor\Exam.pdf')) 'no Exam.pdf at the data folder root'
$localHash = (Get-FileHash -Path (Join-Path $examDir 'Exam.pdf') -Algorithm SHA256).Hash
$fixtureHash = (Get-FileHash -Path $fixture -Algorithm SHA256).Hash
Write-Information "  copied:  $localHash"
Write-Information "  fixture: $fixtureHash"
Assert-True ($localHash -eq $fixtureHash) 'copied PDF matches the fixture'

Write-Information ''
Write-Information 'Starting the kiosk server...'
Start-ScheduledTask -TaskName "ExamServer-$userName"
Assert-True (Wait-KioskServer -Url $kioskBase) '/state answers on the kiosk port'

Write-Information ''
Write-Information 'Checking the waiting phase...'
Write-ExamJson -OpensAt (Get-Date).AddHours(1) -ClosesAt (Get-Date).AddHours(2)
Invoke-SyncTask -TaskName "ExamSync-$userName"
$examDir = Get-CurrentExamDir
Assert-True ($null -ne $examDir) 'sync published an exam version'
Assert-True (Test-Path (Join-Path $examDir 'exam.json')) 'exam.json was copied from the share'
Assert-True (-not (Test-Path 'C:\Kiosk\exam.json')) 'C:\Kiosk holds no readable exam.json'
# The version folder must inherit the data folder ACL: protected rules on
# it would mean the student could be granted access separately.
Assert-True (-not (Get-Acl -Path $examDir).AreAccessRulesProtected) 'exam version folder inherits the data folder ACL'
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.phase -eq 'waiting') 'state is waiting before opensAt'
Assert-True ($state.secondsUntilOpen -gt 0) 'waiting state counts the seconds to opensAt'
Assert-True ((Get-KioskStatusCode -Url "$kioskBase/exam.pdf") -eq 404) 'exam.pdf is 404 while waiting'
$dataAcl = Get-Acl -Path 'C:\ProgramData\proctor'
Assert-True ($null -eq ($dataAcl.Access | Where-Object { $_.IdentityReference -match [regex]::Escape($sid) })) 'student has no ACE on the proctor data folder'

Write-Information ''
Write-Information 'Checking the open phase...'
Write-ExamJson -OpensAt (Get-Date).AddHours(-1) -ClosesAt (Get-Date).AddHours(1)
Invoke-SyncTask -TaskName "ExamSync-$userName"
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.phase -eq 'open') 'state is open inside the window'
Assert-True ($state.secondsLeft -gt 0) 'open state counts the seconds left'
Assert-True (-not [string]::IsNullOrEmpty($state.pdfVersion)) 'open state reports the PDF version'
Assert-True ((Get-KioskStatusCode -Url "$kioskBase/exam.pdf") -eq 200) 'exam.pdf is 200 while open'
Invoke-WebRequest -Uri "$kioskBase/exam.pdf" -UseBasicParsing -TimeoutSec 10 -OutFile "$env:TEMP\rt-exam.pdf"
$servedHash = (Get-FileHash -Path "$env:TEMP\rt-exam.pdf" -Algorithm SHA256).Hash
Assert-True ($servedHash -eq $fixtureHash) 'served PDF matches the fixture'

Write-Information ''
Write-Information 'Checking the closed phase...'
Write-ExamJson -OpensAt (Get-Date).AddHours(-2) -ClosesAt (Get-Date).AddHours(-1)
Invoke-SyncTask -TaskName "ExamSync-$userName"
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.phase -eq 'closed') 'state is closed after closesAt'
Assert-True ((Get-KioskStatusCode -Url "$kioskBase/exam.pdf") -eq 404) 'exam.pdf is 404 after closesAt'

Write-Information ''
Write-Information 'Checking the error phase...'
'{ not json' | Set-Content -Path (Join-Path $deviceDir 'exam.json') -Encoding UTF8
Invoke-SyncTask -TaskName "ExamSync-$userName"
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.phase -eq 'error') 'state is error on a malformed exam.json'
Assert-True ((Get-KioskStatusCode -Url "$kioskBase/exam.pdf") -eq 404) 'exam.pdf is 404 on a broken schedule'

'' | Set-Content -Path (Join-Path $deviceDir 'exam.json') -Encoding UTF8
Invoke-SyncTask -TaskName "ExamSync-$userName"
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.phase -eq 'error') 'state is error on an empty exam.json'
Assert-True ((Get-KioskStatusCode -Url "$kioskBase/exam.pdf") -eq 404) 'exam.pdf is 404 on an empty schedule'

'{ "metadata": { "opensAt": "2026-03-10T08:00:00+00:00", "closesAt": "2026-03-10T12:00:00+00:00" } }' |
    Set-Content -Path (Join-Path $deviceDir 'exam.json') -Encoding UTF8
Invoke-SyncTask -TaskName "ExamSync-$userName"
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.phase -eq 'error') 'state is error on a nested-only schedule'
Assert-True ((Get-KioskStatusCode -Url "$kioskBase/exam.pdf") -eq 404) 'exam.pdf is 404 on a nested-only schedule'
Remove-Item -Path (Join-Path $deviceDir 'exam.json') -Force

Write-Information ''
Write-Information 'Checking a denied exam.json keeps the cached schedule...'
Write-ExamJson -OpensAt (Get-Date).AddHours(-1) -ClosesAt (Get-Date).AddHours(1)
Invoke-SyncTask -TaskName "ExamSync-$userName"
$examDir = Get-CurrentExamDir
Assert-True (Test-Path (Join-Path $examDir 'exam.json')) 'cached exam.json present before the denial'
$shareExamJson = Join-Path $deviceDir 'exam.json'
icacls.exe $shareExamJson /deny "${shareUser}:R" | Out-Null
$info = Get-SyncRunResult -TaskName "ExamSync-$userName"
Assert-True ($info.LastTaskResult -ne 0) 'sync task fails when exam.json is unreadable'
Assert-True ((Get-Content -Path 'C:\ProgramData\proctor\sync.status' -Raw) -eq 'error') 'a failed sync records an error'
Assert-True ((Get-CurrentExamDir) -eq $examDir) 'failed sync keeps the previous version current'
Assert-True (Test-Path (Join-Path $examDir 'exam.json')) 'cached exam.json kept on a denied share file'
icacls.exe $shareExamJson /remove:d $shareUser | Out-Null
Remove-Item -Path $shareExamJson -Force
Invoke-SyncTask -TaskName "ExamSync-$userName"
$examDir = Get-CurrentExamDir
Assert-True (-not (Test-Path (Join-Path $examDir 'exam.json'))) 'cached exam.json removed when the source file is deleted'

Write-Information ''
Write-Information 'Checking the sync publishes a consistent version pair...'
Write-ExamJson -OpensAt (Get-Date).AddHours(-1) -ClosesAt (Get-Date).AddHours(1)
Invoke-SyncTask -TaskName "ExamSync-$userName"
Assert-True ((Get-KioskStatusCode -Url "$kioskBase/exam.pdf") -eq 200) 'exam.pdf is served on an open schedule'
$previousDir = Get-CurrentExamDir
Write-ExamJson -OpensAt (Get-Date).AddHours(1) -ClosesAt (Get-Date).AddHours(2)
Invoke-SyncTask -TaskName "ExamSync-$userName"
$examDir = Get-CurrentExamDir
Assert-True ($examDir -ne $previousDir) 'new schedule published under a new version folder'
Assert-True (Test-Path (Join-Path $examDir 'exam.json')) 'new version holds the schedule'
Assert-True (Test-Path (Join-Path $examDir 'Exam.pdf')) 'new version holds the PDF'
Assert-True (Test-Path $previousDir) 'the version before the current one is kept'
$versionCount = @(Get-ChildItem -Path 'C:\ProgramData\proctor\exam' -Directory).Count
Assert-True ($versionCount -le 2) 'older versions are pruned'
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.phase -eq 'waiting') 'state is waiting after the future schedule lands'
Assert-True ((Get-KioskStatusCode -Url "$kioskBase/exam.pdf") -eq 404) 'exam.pdf stays 404 on the future schedule'
Remove-Item -Path (Join-Path $deviceDir 'exam.json') -Force

Write-Information ''
Write-Information 'Checking the console...'
$ready = $false
$deadline = (Get-Date).AddSeconds(20)
do {
    $rows = $null
    try {
        $rows = (Invoke-RestMethod -Uri "$consoleBase/devices" -TimeoutSec 5)
    }
    catch {
        $rows = @()
    }
    if (@($rows | Where-Object { $_.device -eq '01' -and $_.phase }).Count -gt 0) {
        $ready = $true
    }
    else {
        Start-Sleep -Seconds 2
    }
} while (-not $ready -and (Get-Date) -lt $deadline)
Assert-True $ready '/devices lists device 01 with its phase within 20 s'
Invoke-SyncTask -TaskName "ExamSync-$userName"
$synced = $false
$deadline = (Get-Date).AddSeconds(20)
do {
    $device = (Invoke-RestMethod -Uri "$consoleBase/devices" -TimeoutSec 5) | Where-Object { $_.device -eq '01' }
    $synced = $device.syncStatus -eq 'ok'
    if (-not $synced) { Start-Sleep -Seconds 2 }
} while (-not $synced -and (Get-Date) -lt $deadline)
Assert-True $synced 'the heartbeat reports the last sync result'
$tlsBeat = @{ device = '98'; machineId = 'tls-test'; bootTime = ([datetimeoffset]::UtcNow).ToString('o')
    phase = 'waiting'; pdfVersion = $null; lockdownMode = 'test'; syncStatus = 'error'; sentAt = ([datetimeoffset]::UtcNow).ToString('o')
} | ConvertTo-Json -Compress
$tlsRequest = @{ Method = 'POST'; Uri = "https://localhost:$tlsPort/heartbeat"; Fingerprint = $roomConsole.Fingerprint }
$tlsReply = Invoke-ConsoleRequest @tlsRequest -Body $tlsBeat -Token $tlsToken
Assert-True ($tlsReply.StatusCode -eq 200 -and ($tlsReply.Content | ConvertFrom-Json).serverTime) 'authenticated heartbeat succeeds over pinned TLS'
$checkScript = Join-Path $root 'apps\it\check.ps1'
# With -Config, then with no arguments, which reads what install recorded.
foreach ($arguments in @(@('-Config', $configPath), @())) {
    $checkOutput = @(& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File $checkScript @arguments)
    $checkOutput | ForEach-Object { Write-Information "  $_" }
    Assert-True ($LASTEXITCODE -eq 2) "IT check asks for the restart after install ($arguments)"
    Assert-True (@($checkOutput | Where-Object { $_ -like 'FAIL *' }).Count -eq 0) 'IT check fails nothing on the installed laptop'
    Assert-True ($checkOutput -contains 'PASS console connection') 'IT check reaches the pinned console'
    Assert-True (@($checkOutput | Where-Object { $_ -like 'PENDING student screen*' }).Count -eq 1) 'IT check does not pass the student screen before the restart'
}

# The same process just accepted this server, so a refusal here also shows a
# pooled connection is not handed to a request pinned to something else.
$otherPinConfig = Join-Path $env:TEMP 'proctor-ci-other-pin.json'
foreach ($pin in @(('0' * 64), $null)) {
    $other = Get-Content -Path $configPath -Raw | ConvertFrom-Json
    $other.consoleFingerprint = $pin
    $other | ConvertTo-Json | Set-Content -Path $otherPinConfig -Encoding UTF8
    $output = @(& (Join-Path $root 'apps\it\preflight.ps1') -Config $otherPinConfig -ShareCredential $shareCredential)
    Assert-True (@($output | Where-Object { $_ -like 'FAIL console TLS connection*' }).Count -eq 1) "preflight refuses the console certificate with fingerprint '$pin'"
}
Remove-Item -Path $otherPinConfig -Force

$secondConsole = Start-Process -FilePath 'powershell.exe' -Wait -PassThru -WindowStyle Hidden `
    -ArgumentList "-NonInteractive -NoProfile -ExecutionPolicy Bypass -File `"$consoleScript`" -Port $busyPort -TlsPort $tlsPort -TokensFile `"$tokensFile`""
Assert-True ($secondConsole.ExitCode -ne 0) 'a second console refuses the TLS port of a running one'

$wrongToken = Invoke-ConsoleRequest @tlsRequest -Body $tlsBeat -Token $consoleToken
Assert-True ($wrongToken.StatusCode -eq 401) 'device tokens cannot impersonate another device'
$rebootedBeat = $tlsBeat | ConvertFrom-Json
$rebootedBeat.bootTime = ([datetimeoffset]::UtcNow.AddMinutes(1)).ToString('o')
$rebootedBeat = $rebootedBeat | ConvertTo-Json -Compress
1..2 | ForEach-Object {
    Invoke-ConsoleRequest @tlsRequest -Body $rebootedBeat -Token $tlsToken | Out-Null
}
$tlsRow = (Invoke-RestMethod -Uri "$consoleBase/devices" -TimeoutSec 5) | Where-Object { $_.device -eq '98' }
Assert-True ($tlsRow.flags -contains 'rebooted') 'reboot alert survives a subsequent heartbeat'
Assert-True ($tlsRow.flags -contains 'sync-error') 'a reported sync failure is shown to the supervisor'


$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.clockSource -eq 'console') '/state reports clockSource console'
Assert-True (Test-Path 'C:\ProgramData\proctor\console.cred') 'console token stored encrypted'
Assert-True ((Get-Content -Path 'C:\ProgramData\proctor\install.json' -Raw) -notmatch [regex]::Escape($consoleToken)) 'install.json holds no console token'

$badBeat = @{
    device       = '99'
    machineId    = 'bad'
    bootTime     = '2026-03-10T08:00:00Z'
    phase        = 'none'
    lockdownMode = 'RegistryLockdown'
    sentAt       = '2026-03-10T09:00:00Z'
}
Assert-True ((Get-ConsoleStatusCode -Body ($badBeat | ConvertTo-Json -Compress)) -eq 400) 'heartbeat without pdfVersion gets 400'
$badBeat['pdfVersion'] = @{}
Assert-True ((Get-ConsoleStatusCode -Body ($badBeat | ConvertTo-Json -Compress)) -eq 400) 'heartbeat with non-string pdfVersion gets 400'
$badBeat['pdfVersion'] = $null
Assert-True ((Get-ConsoleStatusCode -Body ($badBeat | ConvertTo-Json -Compress)) -eq 200) 'heartbeat with null pdfVersion gets 200'

Write-Information 'Checking the exam follows the console clock...'
Write-ExamJson -OpensAt (Get-Date).AddMinutes(5) -ClosesAt (Get-Date).AddMinutes(65)
Invoke-SyncTask -TaskName "ExamSync-$userName"
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.phase -eq 'open') 'a schedule five minutes ahead reads open on the console clock'
Remove-Item -Path (Join-Path $deviceDir 'exam.json') -Force

Write-Information 'Publishing from the room console...'
$page = (Invoke-WebRequest -Uri "$consoleBase/" -UseBasicParsing).Content
$match = [regex]::Match($page, 'name="proctor-session" content="([0-9a-f]+)"')
Assert-True $match.Success 'room page carries a session key'
$assets = Invoke-WebRequest -Uri "$consoleBase/console.js" -UseBasicParsing
Assert-True ($assets.StatusCode -eq 200) 'console serves the room page script'
$publication = @{
    pdf = [Convert]::ToBase64String([IO.File]::ReadAllBytes($fixture))
    title = 'Console exam'
    opensAt = ([datetimeoffset]::Now.AddMinutes(-5)).ToString('o')
    closesAt = ([datetimeoffset]::Now.AddMinutes(30)).ToString('o')
    folders = @('Device 01')
} | ConvertTo-Json -Compress
try {
    Invoke-WebRequest -Uri "$consoleBase/publish" -Method Post -Body $publication -ContentType 'application/json' `
        -Headers @{ Origin = 'http://attacker.invalid'; 'X-Proctor-Session' = $match.Groups[1].Value } -UseBasicParsing | Out-Null
    throw 'cross-origin publication was accepted'
}
catch {
    Assert-True ([int]$_.Exception.Response.StatusCode -eq 403) 'console rejects a cross-origin publication'
}
$result = Invoke-WebRequest -Uri "$consoleBase/publish" -Method Post -Body $publication -ContentType 'application/json' `
    -Headers @{ Origin = $consoleBase; 'X-Proctor-Session' = $match.Groups[1].Value } -UseBasicParsing
Assert-True ($result.StatusCode -eq 200) 'console accepts a local publication'
Invoke-SyncTask -TaskName "ExamSync-$userName"
$published = Get-Content (Join-Path (Get-CurrentExamDir) 'exam.json') -Raw | ConvertFrom-Json
Assert-True ($published.title -eq 'Console exam') 'console publication reaches the laptop'
$publicationId = (Get-Content (Join-Path (Get-CurrentExamDir) 'publication.txt') -Raw).Trim()
Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10 | Out-Null
$reported = $false
$deadline = (Get-Date).AddSeconds(20)
do {
    $rows = (Invoke-RestMethod -Uri "$consoleBase/devices" -TimeoutSec 5)
    $device = $rows | Where-Object { $_.device -eq '01' }
    $reported = $device.publicationId -eq $publicationId -and $device.flags -notcontains 'publication-pending'
    if (-not $reported) { Start-Sleep -Seconds 1 }
} while (-not $reported -and (Get-Date) -lt $deadline)
Assert-True $reported 'console confirms the exact publication on the laptop'

Write-Information 'Closing the exam from the room console...'
$listed = Invoke-RestMethod -Uri "$consoleBase/publication" -TimeoutSec 10
$current = @($listed.exams) | Where-Object { $_.id -eq $publicationId }
Assert-True ($current.title -eq 'Console exam') 'console lists the current publication'
$change = @{ id = $publicationId; action = 'close' } | ConvertTo-Json -Compress
$closing = Invoke-WebRequest -Uri "$consoleBase/reschedule" -Method Post -Body $change -ContentType 'application/json' `
    -Headers @{ Origin = $consoleBase; 'X-Proctor-Session' = $match.Groups[1].Value } -UseBasicParsing
Assert-True ($closing.StatusCode -eq 200) 'console closes the exam without a new upload'
Invoke-SyncTask -TaskName "ExamSync-$userName"
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.phase -eq 'closed') 'the laptop reads the exam as closed'
$publicationId = (Get-Content (Join-Path (Get-CurrentExamDir) 'publication.txt') -Raw).Trim()
Assert-True ($publicationId -ne $current.id) 'closing publishes a new version'

Write-Information 'Checking room recovery after a restart...'
$recoveryPort = Get-FreePort
$recoveryTlsPort = Get-FreePort
$recoveryShare = Join-Path $env:TEMP "proctor-recovery-$recoveryPort"
$recovery = (Invoke-TestConsole -Arguments "-Port $recoveryPort -TlsPort $recoveryTlsPort -TokensFile `"$tokensFile`" -SharePath `"$recoveryShare`"").Process
try {
    $recoveryBase = "http://127.0.0.1:$recoveryPort"
    $recoveryDevice = (Invoke-RestMethod -Uri "$recoveryBase/devices" -TimeoutSec 30) | Where-Object { $_.device -eq '01' }
    Assert-True ($recoveryDevice.flags -contains 'publication-unknown') 'unavailable share reports unknown publication'
    New-Item -ItemType Directory -Path (Join-Path $recoveryShare 'Device 01') -Force | Out-Null
    Copy-Item (Join-Path $deviceDir 'publication.txt') (Join-Path $recoveryShare 'Device 01')
    $recoveryPage = (Invoke-WebRequest -Uri "$recoveryBase/" -UseBasicParsing).Content
    $recoveryKey = [regex]::Match($recoveryPage, 'name="proctor-session" content="([0-9a-f]+)"').Groups[1].Value
    Invoke-WebRequest -Uri "$recoveryBase/recover" -Method Post -UseBasicParsing `
        -Headers @{ Origin = $recoveryBase; 'X-Proctor-Session' = $recoveryKey } | Out-Null
    $recoveryDevice = (Invoke-RestMethod -Uri "$recoveryBase/devices") | Where-Object { $_.device -eq '01' }
    Assert-True ($recoveryDevice.flags -contains 'publication-pending') 'rechecked share restores the expected publication'
    Assert-True ($recoveryDevice.flags -notcontains 'publication-unknown') 'rechecked share clears the unknown flag'
}
finally {
    Remove-Item $recoveryShare -Recurse -Force -ErrorAction SilentlyContinue
    Stop-Process -Id $recovery.Id -Force -ErrorAction SilentlyContinue
    & netsh.exe http delete urlacl "url=http://+:$recoveryPort/" | Out-Null
    & netsh.exe http delete sslcert "ipport=0.0.0.0:$recoveryTlsPort" | Out-Null
    & netsh.exe http delete urlacl "url=https://+:$recoveryTlsPort/" | Out-Null
    Get-NetFirewallRule -DisplayName "ProctorConsole-$recoveryPort*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
}


Write-Information 'Checking the console flags a silent laptop...'
Stop-ScheduledTask -TaskName "ExamServer-$userName"
$offline = $false
$deadline = (Get-Date).AddSeconds(30)
do {
    $rows = (Invoke-RestMethod -Uri "$consoleBase/devices" -TimeoutSec 5)
    $device = $rows | Where-Object { $_.device -eq '01' }
    if ($device -and $device.flags -contains 'offline') {
        $offline = $true
    }
    else {
        Start-Sleep -Seconds 2
    }
} while (-not $offline -and (Get-Date) -lt $deadline)
Assert-True $offline 'offline flag appears when heartbeats stop'
Stop-Process -Id $roomConsole.Process.Id -Force
$roomConsole.Process.WaitForExit()

# The forced stop left the TLS reservation and binding in place.
Write-Information 'Checking a restarted console keeps its certificate...'
$restarted = Invoke-TestConsole -Arguments "-Port $consolePort -TokensFile `"$tokensFile`" -TlsPort $tlsPort"
Assert-True ($restarted.Fingerprint -eq $roomConsole.Fingerprint) 'a restarted console prints the same fingerprint'
$reply = Invoke-ConsoleRequest -Uri "https://localhost:$tlsPort/" -Fingerprint $roomConsole.Fingerprint
Assert-True ($reply.StatusCode -in @(200, 403)) 'a restarted console answers over pinned TLS'
Stop-Process -Id $restarted.Process.Id -Force
$restarted.Process.WaitForExit()

# A request counter keeps the old console's port answering through the
# reinstall: a dead endpoint could not prove the server stopped POSTing.
$script:oldBeats = [hashtable]::Synchronized(@{
    Count    = 0
    Ready    = $false
    Error    = $null
    Stop     = $false
    listener = $null
})
$counterRunspace = [runspacefactory]::CreateRunspace()
$counterRunspace.Open()
$counterRunspace.SessionStateProxy.SetVariable('oldBeats', $script:oldBeats)
$counterRunspace.SessionStateProxy.SetVariable('oldPort', $tlsPort)
$counterPs = [powershell]::Create()
$counterPs.Runspace = $counterRunspace
[void]$counterPs.AddScript({
    try {
        $l = New-Object System.Net.HttpListener
        $l.Prefixes.Add("https://+:$oldPort/")
        $l.Start()
        $oldBeats['listener'] = $l
        $oldBeats['Ready'] = $true
        while ($l.IsListening) {
            $ctx = $l.GetContext()
            $oldBeats['Count'] = $oldBeats['Count'] + 1
            $ctx.Response.StatusCode = 200
            $ctx.Response.Close()
        }
    }
    catch {
        if (-not $oldBeats['Stop']) {
            $oldBeats['Error'] = $_.Exception.Message
        }
    }
})
$counterInvoke = $counterPs.BeginInvoke()
$deadline = (Get-Date).AddSeconds(10)
while (-not $script:oldBeats['Ready'] -and -not $script:oldBeats['Error'] -and (Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 100
}
if ($script:oldBeats['Error']) {
    throw "counter ready failed: $($script:oldBeats['Error'])"
}
Assert-True ($script:oldBeats['Ready']) 'counter ready'
Invoke-ConsoleRequest @tlsRequest -Body '{}' | Out-Null
Assert-True ($script:oldBeats['Count'] -eq 1) 'probe POST reaches the old console'
$script:oldBeats['Count'] = 0

Write-Information ''
Write-Information 'Reinstalling without console settings...'
Get-Content -Path $configPath -Raw | ConvertFrom-Json |
    Select-Object -Property * -ExcludeProperty consoleUrl, consoleToken, consoleFingerprint |
    ConvertTo-Json | Set-Content -Path $configPath -Encoding UTF8
& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $root -ChildPath 'apps\it\install.ps1') `
    -Config $configPath
Assert-True ($LASTEXITCODE -eq 0) 'reinstall without console settings exits 0'
Assert-True (-not (Test-Path 'C:\ProgramData\proctor\console.json')) 'reinstall drops console.json'
Assert-True (-not (Test-Path 'C:\ProgramData\proctor\console.cred')) 'reinstall drops console.cred'
Start-ScheduledTask -TaskName "ExamServer-$userName"
Assert-True (Wait-KioskServer -Url $kioskBase) 'kiosk server is back after the reinstall'
$state = Invoke-RestMethod -Uri "$kioskBase/state" -TimeoutSec 10
Assert-True ($state.clockSource -eq 'local') 'server falls back to the local clock with no console configured'
Start-Sleep -Seconds 8
Assert-True ($script:oldBeats['Count'] -eq 0) 'no heartbeat reaches the old console after the reinstall'
$script:oldBeats['Stop'] = $true
if ($script:oldBeats['listener']) {
    $script:oldBeats['listener'].Stop()
    $script:oldBeats['listener'].Close()
}
$counterPs.EndInvoke($counterInvoke) | Out-Null
$counterPs.Dispose()
$counterRunspace.Close()
$counterRunspace.Dispose()
& netsh.exe http delete urlacl "url=http://+:$consolePort/" | Out-Null
# The forced console stop leaves its TLS binding for the request counter.
& netsh.exe http delete sslcert "ipport=0.0.0.0:$tlsPort" | Out-Null
& netsh.exe http delete urlacl "url=https://+:$tlsPort/" | Out-Null
Get-ChildItem 'Cert:\LocalMachine\My' |
    Where-Object { (Get-CertificateFingerprint -Certificate $_) -eq $roomConsole.Fingerprint } |
    Remove-Item -Force
Get-NetFirewallRule -DisplayName "ProctorConsole-$consolePort*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule

Write-Information ''
Write-Information 'Checking the sync task fails without share access...'
$badPassword = New-Object System.Security.SecureString
foreach ($c in 'wrong-password'.ToCharArray()) {
    $badPassword.AppendChar($c)
}
Install-ShareCredential -Credential (New-Object System.Management.Automation.PSCredential -ArgumentList $shareUser, $badPassword) `
    -DataDir 'C:\ProgramData\proctor'
$info = Get-SyncRunResult -TaskName "ExamSync-$userName"
Write-Information "  LastTaskResult: $($info.LastTaskResult)"
Assert-True ($info.LastTaskResult -ne 0) 'sync task fails with a bad credential'
$examDir = Get-CurrentExamDir
Assert-True ($null -ne $examDir -and (Test-Path (Join-Path $examDir 'Exam.pdf'))) 'Exam.pdf survives an unreachable share'

Install-ShareCredential -Credential $shareCredential -DataDir 'C:\ProgramData\proctor'

Write-Information 'Publishing an exam as one version...'
& (Join-Path $root 'apps\room\publish.ps1') -Pdf $fixture -SharePath $shareDir `
    -DeviceFolder 'Device 01' -Title 'Published exam' `
    -OpensAt ([datetimeoffset]::Now.AddMinutes(-5)) -ClosesAt ([datetimeoffset]::Now.AddMinutes(30))
Invoke-SyncTask -TaskName "ExamSync-$userName"
$examDir = Get-CurrentExamDir
Assert-True ((Get-FileHash (Join-Path $examDir 'Exam.pdf')).Hash -eq (Get-FileHash $fixture).Hash) 'published PDF reaches laptop'
$published = Get-Content (Join-Path $examDir 'exam.json') -Raw | ConvertFrom-Json
Assert-True ($published.title -eq 'Published exam') 'published schedule reaches laptop with the PDF'

Write-Information ''
Write-Information 'Checking preflight rejects a bad share credential...'
$preflightScript = Join-Path $root 'apps\it\preflight.ps1'
$badCredential = New-Object System.Management.Automation.PSCredential -ArgumentList $shareUser, $badPassword
$preflightOutput = @(& $preflightScript -Config $configPath -ShareCredential $badCredential)
Assert-True ($LASTEXITCODE -ne 0) 'preflight fails for a bad share credential'
Assert-True (@($preflightOutput | Where-Object { $_ -like 'FAIL exam share*' }).Count -eq 1) 'preflight identifies the share failure'

Write-Information 'Checking preflight on a ready laptop and with a logon notice...'
$preflightOutput = @(& $preflightScript -Config $configPath -ShareCredential $shareCredential)
$preflightOutput | ForEach-Object { Write-Information "  $_" }
Assert-True ($LASTEXITCODE -eq 0) 'preflight passes on a ready laptop'
$noticeKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$noticeBefore = [string](Get-ItemProperty -Path $noticeKey).legalnoticecaption
Set-ItemProperty -Path $noticeKey -Name legalnoticecaption -Value 'Proctor test notice'
try {
    $preflightOutput = @(& $preflightScript -Config $configPath -ShareCredential $shareCredential)
    Assert-True (@($preflightOutput | Where-Object { $_ -like 'FAIL automatic sign-in*' }).Count -eq 1) 'preflight reports a logon notice'
}
finally {
    Set-ItemProperty -Path $noticeKey -Name legalnoticecaption -Value $noticeBefore
}

Write-Information 'Checking IT diagnosis and repair...'
$repairScript = Join-Path $root 'apps\it\repair.ps1'
Disable-NetFirewallRule -DisplayName "BlockInternet-$userName"
$checkOutput = @(& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File $checkScript)
Assert-True ($LASTEXITCODE -eq 1) 'check fails for a disabled student firewall rule'
Assert-True (@($checkOutput | Where-Object { $_ -like 'FAIL student firewall rule*' }).Count -eq 1) 'check names the firewall rule'
& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File $repairScript
Assert-True ($LASTEXITCODE -eq 2) 'repair from the install record leaves only the restart'
Assert-True ((Get-NetFirewallRule -DisplayName "BlockInternet-$userName").Enabled -eq 'True') 'student firewall rule is enabled after repair'

Write-Information 'Checking uninstall refuses a corrupt install record...'
'{ bad json' | Set-Content -Path 'C:\ProgramData\proctor\install.json' -Encoding UTF8
& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $root -ChildPath 'apps\it\uninstall.ps1') -Force -UserName $userName
Assert-True ($LASTEXITCODE -ne 0) 'uninstall fails on corrupt install metadata'
Assert-True ($null -ne (Get-UrlAclReservation -Prefix "$kioskBase/")) 'URL ACL survives the failed uninstall'

$sddl = Get-ProctorUrlAclSddl
'{ "port": ' + $kioskPort + ', "urlAclCreated": true, "urlAclSddl": "' + $sddl + '" }' |
    Set-Content -Path 'C:\ProgramData\proctor\install.json' -Encoding UTF8

Write-Information ''
Write-Information (& netsh.exe http show urlacl "url=$kioskBase/" | Out-String)
$registryReservation = Get-UrlAclReservation -Prefix "$kioskBase/"
Write-Information "  registry reservation: $($registryReservation.Sddl)"
[gc]::Collect()
[gc]::WaitForPendingFinalizers()
Write-Information 'Running uninstall.ps1...'
& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $root -ChildPath 'apps\it\uninstall.ps1') -Force -UserName $userName
Assert-True ($LASTEXITCODE -eq 0) 'uninstall.ps1 exits 0'

Write-Information 'Checking the laptop is back to a clean state...'
Assert-True ($null -eq (Get-ScheduledTask -TaskName "ExamSync-$userName" -ErrorAction SilentlyContinue)) 'sync task removed'
Assert-True ($null -eq (Get-ScheduledTask -TaskName "ExamServer-$userName" -ErrorAction SilentlyContinue)) 'server task removed'
Assert-True ($null -eq (Get-UrlAclReservation -Prefix "$kioskBase/")) 'URL ACL removed'
Assert-True ($null -eq (Get-NetFirewallRule -DisplayName "BlockInternet-$userName" -ErrorAction SilentlyContinue)) 'block rule removed'
Assert-True ($null -eq (Get-LocalUser -Name $userName -ErrorAction SilentlyContinue)) 'student account removed'
Assert-True ($null -eq (Get-CimInstance Win32_UserProfile -Filter "SID='$sid'" -ErrorAction SilentlyContinue)) 'profile removed'
Assert-True (-not (Test-Path "C:\Users\$userName")) 'profile folder removed'
Assert-True (-not (Test-Path 'C:\Kiosk')) 'C:\Kiosk removed'
Assert-True (-not (Test-Path 'C:\ProgramData\proctor')) 'C:\ProgramData\proctor removed'

$winlogon = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Assert-True ($winlogon.AutoAdminLogon -ne '1') 'auto-logon cleared'

Write-Information ''
Write-Information 'Checking uninstall leaves a reservation whose ACL changed...'
New-Item -Path 'C:\ProgramData\proctor' -ItemType Directory -Force | Out-Null
'{ "port": ' + $kioskPort + ', "urlAclCreated": true, "urlAclSddl": "' + $sddl + '" }' |
    Set-Content -Path 'C:\ProgramData\proctor\install.json' -Encoding UTF8
& netsh.exe http add urlacl "url=$kioskBase/" "sddl=D:(A;;GX;;;SY)(A;;GX;;;BA)" | Out-Null
& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $root -ChildPath 'apps\it\uninstall.ps1') -Force -UserName $userName `
    -ConsoleUrl 'https://room:8443' -ConsoleTokensFile 'tokens.json'
Assert-True ($LASTEXITCODE -eq 0) 'uninstall takes install arguments and exits 0 on a changed reservation ACL'
Assert-True ($null -ne (Get-UrlAclReservation -Prefix "$kioskBase/")) 'reservation with a different ACL survives uninstall'
& netsh.exe http delete urlacl "url=$kioskBase/" | Out-Null
Assert-True ($null -eq (Get-UrlAclReservation -Prefix "$kioskBase/")) 'URL ACL removed'
Assert-True (-not (Test-Path 'C:\ProgramData\proctor')) 'C:\ProgramData\proctor removed again'

Remove-SmbShare -Name $shareName -Force
Remove-LocalUser -Name $shareUser
Remove-Item -Path 'C:\Users\Public\fw-probe.ps1', 'C:\Users\Public\fw-probe.txt' -Force -ErrorAction SilentlyContinue
Write-Information ''
Write-Information 'Round trip passed'
