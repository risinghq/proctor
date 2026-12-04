#Requires -RunAsAdministrator
# Installs Proctor with no share and no console, for Test-Boot.ps1 to look at
# after a reboot.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))

& powershell.exe -NonInteractive -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $root 'apps\it\install.ps1') `
    -Server 127.0.0.1 -Share absent -DeviceNumber 01 -ExamTitle 'Boot check'
exit $LASTEXITCODE
