# Runs once, elevated, at the first logon of a new base image. vm.sh waits for
# the marker this writes.
$ErrorActionPreference = 'Stop'
Start-Transcript -Path C:\OEM\setup.log

$install = Start-Process msiexec.exe -Wait -PassThru -ArgumentList '/i C:\OEM\openssh.msi /qn /norestart'
if ($install.ExitCode -ne 0) { throw "OpenSSH install failed with $($install.ExitCode)" }
$keys = 'C:\ProgramData\ssh\administrators_authorized_keys'
New-Item -ItemType Directory -Path (Split-Path $keys) -Force | Out-Null
Copy-Item C:\OEM\authorized_key $keys -Force
# sshd ignores the file when anyone else can write it.
icacls.exe $keys /inheritance:r /grant '*S-1-5-32-544:F' '*S-1-5-18:F' | Out-Null
New-ItemProperty -Path HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -PropertyType String -Force `
    -Value C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe | Out-Null
Set-Service sshd -StartupType Automatic
Start-Service sshd
New-NetFirewallRule -Name proctor-vm-ssh -DisplayName 'proctor test VM SSH' -Direction Inbound `
    -Protocol TCP -LocalPort 22 -Action Allow -Profile Any | Out-Null

# An update reboot or a locked screen in the middle of a test run fails it, and
# update work in a fresh clone starves the tests. Windows Home ignores the update
# server policies, and the Store and Defender update on their own, so no name
# resolves in this guest. NoAutoUpdate holds back what was downloaded before.
Add-DnsClientNrptRule -Namespace '.' -NameServers '127.0.0.1'
$update = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
New-Item -Path $update -Force | Out-Null
Set-ItemProperty -Path $update -Name NoAutoUpdate -Value 1 -Type DWord
powercfg.exe /hibernate off
powercfg.exe /change monitor-timeout-ac 0
powercfg.exe /change standby-timeout-ac 0
Set-LocalUser -Name $env:USERNAME -PasswordNeverExpires $true

New-Item -ItemType Directory -Path C:\proctor-vm -Force | Out-Null
New-Item -ItemType File -Path C:\proctor-vm\ready -Force | Out-Null
Stop-Transcript
