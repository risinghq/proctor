# Install

```powershell
.\apps\it\install.ps1 -Config .\config.json
```

Run as administrator on each laptop. Running it twice produces the same
result. The command runs from the repository root. Restart the laptop
afterwards: it signs in the student and opens the kiosk.

## Preflight

```powershell
.\apps\it\preflight.ps1 -Config .\config.json
```

The preflight checks Edge, the Windows edition, share access and the TLS
connection to the configured console. It prompts for the share credential if
the config names a share user. It exits nonzero when a check fails.

## Requirements

- Windows 10 or 11, or Windows Server. PowerShell 5.1, included in Windows.
- Microsoft Edge installed.
- An SMB share on the local network, with one read-only account for the
  laptops (for example `proctor-lectura`). The account must be
  authenticated: Windows 11 24H2 refuses guest and anonymous SMB
  connections by default.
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

## Check and repair

```powershell
.\apps\it\check.ps1 -Config .\config.json
.\apps\it\repair.ps1 -Config .\config.json
```

The check reports the student account, tasks, firewall rule, kiosk files,
server response, console credentials and console connection. It exits nonzero if a
check fails. It checks the last sync result; it does not run a new sync or
prove that a student cannot bypass the lockdown.

Repair reapplies the installation, starts the sync and server tasks, then
runs the check. It uses the stored share credential when one exists.
