# Install

Download `proctor-<version>.zip` from the
[releases](https://github.com/risinghq/proctor/releases) and unpack it. Open
PowerShell as administrator in the unpacked `proctor` folder, with your
`config.json` there:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\apps\it\install.ps1 -Config .\config.json
```

The first line lets that window run the downloaded scripts; Windows blocks
them by default (see
[execution policies](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies)).
Run the install on each laptop. Running it twice produces the same result.
Restart the laptop afterwards: it signs in the student and opens the kiosk. The
commands below run from the same window and folder.

`preflight.ps1`, `install.ps1`, `check.ps1`, `repair.ps1` and
`uninstall.ps1` take the same config file and parameters.

## Preflight

```powershell
.\apps\it\preflight.ps1 -Config .\config.json
```

Run it before the install. It checks Edge, the Windows edition, that no logon
notice blocks the automatic sign-in, that the kiosk port is usable, share
access and the TLS connection to the configured console. It prompts for the
share credential if the config names a share user. It exits 1 when a check
fails.

## Requirements

- Windows 10 or 11, or Windows Server. PowerShell 5.1, included in Windows.
- Microsoft Edge installed.
- An SMB share on the local network, with one read-only account for the
  laptops (for example `proctor-lectura`). The account must be
  authenticated: Windows 11 24H2 refuses guest and anonymous SMB
  connections by default (see
  [guest logons](https://learn.microsoft.com/en-us/windows-server/storage/file-server/enable-insecure-guest-logons-smb2-and-smb3)).
- No "Interactive logon" message policy. Windows waits at the notice instead
  of signing the student in.
- Administrator rights for the install.

## Options

Every option can come from the JSON file or a parameter; a parameter wins
over the file. See [config.example.json](../config.example.json).

| Config key | Parameter | Description | Default |
| --- | --- | --- | --- |
| `server` | `-Server` | Name or IP of the server holding the share. | (required) |
| `share` | `-Share` | Share path under the server. A full UNC path also works: `\\192.168.5.30\sidera\Examenes`. | (required) |
| `userPrefix` | `-UserPrefix` | Prefix for the student account. The account is `<prefix>-<NN>`. | `Alumno` |
| `deviceNumber` | `-DeviceNumber` | Device number, two digits. It picks the share folder `Dispositivo <NN>` (`Device <NN>` in English). | (required) |
| `examTitle` | `-ExamTitle` | Title shown on screen. | (required) |
| `language` | `-Language` | Page language: `es` or `en`. | `es` |
| `shareUser` | `-ShareUser` | Share account with read access. The installer asks for the password on screen. | (no credential) |
| — | `-ShareCredential` | A ready-made credential, for scripted runs. Replaces `-ShareUser`. | |
| `port` | `-Port` | Loopback port for the kiosk server. | `8471` |
| `consoleUrl` | `-ConsoleUrl` | HTTPS URL of the [console](console.md), for example `https://console.example.org:8481`. | (no console) |
| `consoleToken` | `-ConsoleToken` | Device-specific secret from the console token file. Stored DPAPI-encrypted in `console.cred`, never in `install.json`. Required with `consoleUrl`. | (no console) |
| `consoleTokensFile` | `-ConsoleTokensFile` | The console token file itself, in place of `consoleToken`: this laptop's secret is read by its device number. A relative path in the config starts at the config's folder. | |
| `consoleFingerprint` | `-ConsoleFingerprint` | The 64 hex digits the console prints. The laptop accepts only that [certificate](console.md#certificate). Needs an HTTPS `consoleUrl`. | (Windows certificate trust) |
| — | `-Config` | Path to the JSON file. | |

With `-ShareUser` the installer asks for the password on screen; it never
goes in the file or the command line. The password is stored
DPAPI-encrypted in `C:\ProgramData\proctor\share.cred`, readable only by
SYSTEM and Administrators. Without a share user the sync connects to the
share anonymously — see [Send an exam](send-an-exam.md).

The install creates the passwordless student account, builds its profile
without anyone signing in, and points auto-logon at it. It registers the
sync task and the kiosk server task, reserves the loopback URL, applies the
lockdown for the edition found, and writes `install.json` for
[uninstall](uninstall.md). Reinstalling on a different port is refused;
uninstall first.

## Many laptops

Use one config for the room, without `deviceNumber` and `consoleToken`. Keep
it beside the token file and name that file in `consoleTokensFile`. Then only
the device number differs:

```powershell
.\apps\it\install.ps1 -Config .\config.json -DeviceNumber 07
```

The token file holds every laptop's secret. Keep it on the install media; the
install copies only this laptop's secret.

## Check and repair

After the restart:

```powershell
.\apps\it\check.ps1
```

With no arguments the check uses the settings the install recorded. It also
takes `-Config` and the parameters, to compare the laptop with them. It
reports the student account, automatic sign-in, tasks and their last results,
firewall rule, kiosk files, server response, whether the student screen has
loaded the exam page, console settings and console connection. It does not run
a new sync or prove that a student cannot bypass the lockdown.

| Exit | Meaning |
| --- | --- |
| 0 | `READY` |
| 1 | A check failed. |
| 2 | `RESTART NEEDED`: nothing failed, but Windows has not restarted since the install. The lines marked `PENDING` can only pass after it. |

```powershell
.\apps\it\repair.ps1
```

Repair reapplies the installation, starts the sync and server tasks, then
runs the check and returns its exit code. It uses the recorded settings, or
the config and parameters given, and the stored share credential. A repair
needs a restart again.
