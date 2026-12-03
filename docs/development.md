# Development

```
mise run check
```

`check` runs `lint` (PSScriptAnalyzer) and `test` (Pester), defined in
[mise.toml](../mise.toml). Both need `pwsh` on the PATH; the tasks install
missing modules for the current user.

## Unit tests

[tests/Proctor.Tests.ps1](../tests/Proctor.Tests.ps1) is a Pester suite
against the pure logic in [proctor.psm1](../packages/core/proctor.psm1): config parsing,
the exam-state machine, the version-folder helpers and the URL ACL
decisions.

## Round trip

CI runs [tests/RoundTrip.ps1](../tests/RoundTrip.ps1) on a Windows runner
(see [.github/workflows/ci.yml](../.github/workflows/ci.yml)): a real
install against a local SMB share, sync, server, probe of the student
lockdown, then uninstall and a clean-state check. Run it locally on a
Windows machine as administrator:

```powershell
.\tests\RoundTrip.ps1
```

## Hyper-V guest validation

The round trip changes local accounts, auto-logon, firewall rules and kiosk
settings. Use a disposable Windows VM, never a workstation or a VM containing
valuable data. Create and license Windows using Microsoft's normal setup. Finish
setup and make an administrator account before running the test. PowerShell
Direct requires the VM to run on this Windows Hyper-V host.

From an elevated Windows PowerShell session on the host, use the VM's ID and
choose the edition to verify:

```powershell
Get-VM | Select-Object Name, Id, State
.\tools\windows\Invoke-VmRoundTrip.ps1 -VMId <id> -Edition Home `
    -ResultsDirectory C:\proctor-results -Disposable
```

The runner prompts for the guest administrator credential, checks the actual
edition and elevation, copies the current checkout into a new guest directory,
then runs the round trip. It saves guest details, the exit status and both logs
under a unique directory in the results directory. It leaves the VM and guest
files in place for diagnosis. A timeout or nonzero exit fails the command; the
logs may be incomplete after a timeout. The round trip requires guest network
access to test the firewall. A passing automated run does not establish that
interactive kiosk startup works after reboot; check that separately.
