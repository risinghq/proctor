# Development

```
mise run check
```

`check` runs `lint` (PSScriptAnalyzer and ShellCheck) and `test` (Pester),
defined in [mise.toml](../mise.toml). It needs `pwsh` on the PATH; the tasks
install missing modules for the current user.

## Windows PowerShell 5.1

The laptops run Windows PowerShell 5.1; `mise run check` runs `pwsh`. CI runs
lint, tests and the round trip under 5.1, so a change can pass locally and fail
there. For example, 5.1 cannot call `Contains` on `$PSBoundParameters`.

PSScriptAnalyzer expects `ShouldProcess` support on a function whose verb
changes state, such as `New`, `Set` or `Remove`, and a byte order mark on a
file with non-ASCII text.

## Unit tests

[tests/Proctor.Tests.ps1](../tests/Proctor.Tests.ps1) is a Pester suite
against the pure logic in [proctor.psm1](../packages/core/proctor.psm1): config parsing,
the exam-state machine, the version-folder helpers and the URL ACL
decisions. [tests/KioskServer.Tests.ps1](../tests/KioskServer.Tests.ps1)
starts the kiosk server and asks it over HTTP.

[tests/KioskPage.Tests.ps1](../tests/KioskPage.Tests.ps1) and
[tests/ConsolePage.Tests.ps1](../tests/ConsolePage.Tests.ps1) load the student
page and the room page in headless Edge or Chrome, answer their requests and
stop answering, to check what a person sees. They are skipped on a machine with
neither browser.

## Screenshots

```
mise run screenshots
```

[tools/screenshots.ps1](../tools/screenshots.ps1) renders the student page and
the room page with sample data into [docs/images](images). Run it after a
change to either page and commit the images. It needs Edge, Chrome or
Chromium. A drawn sample sheet stands in for the PDF viewer, which a headless
browser leaves blank.

## Round trip

CI runs [tests/RoundTrip.ps1](../tests/RoundTrip.ps1) on a Windows runner
(see [.github/workflows/ci.yml](../.github/workflows/ci.yml)): a real
install against a local SMB share, sync, server, probe of the student
lockdown, then uninstall and a clean-state check. Run it locally on a
Windows machine as administrator:

```powershell
.\tests\RoundTrip.ps1
```

The round trip changes local accounts, auto-logon, firewall rules and kiosk
settings. Never run it on a machine you want to keep. CI covers Server only;
[Test VMs](test-vm.md) runs it on a disposable Windows 11 Home or Pro VM, and
checks that the kiosk starts after a restart.

## Release

CI builds the release package with `git archive` and runs the round trip from
the unpacked package. Push a version tag on a merged commit to publish it:

```bash
git tag -s v0.1.0 -m v0.1.0
git push origin v0.1.0
```

When the checks pass, CI creates the GitHub release with
`proctor-<tag>.zip`. A new folder in the repository that a laptop or the room
PC needs must be added to the `git archive` line in
[ci.yml](../.github/workflows/ci.yml).
