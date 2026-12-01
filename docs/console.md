# Console

```powershell
.\apps\room\console.ps1 -Port 8480 -Token <secret> -SharePath C:\ExamShare
```

Run as administrator on one Windows PC in the room. Open the page on the console PC at
`http://localhost:<port>/`. The page shows every laptop that checks in. Each laptop's
exam window follows this machine's clock, not its own.

## Requirements

- Windows 10 or 11, or Windows Server. PowerShell 5.1, included in Windows.
- Administrator rights, for the URL reservation and the firewall rule.
- The laptops installed with `consoleUrl` and `consoleToken` — see
  [Install](install.md).

## Publish an exam

Choose a PDF, title, opening and closing time, and the device folders in the
room page. Use the folder names on the share, separated by commas. Select
Publish. The page reports success or the device where publication stopped. If it stops,
fix the error and publish again. Laptops sync once a minute.

The room page and publication endpoint accept requests from the console PC only.

## What it does

On start the console reserves the URL `http://+:<port>/` for the current
user and allows the port inbound on Private networks. Both are removed when
the console stops. While it runs it accepts `POST /heartbeat` from the
laptops and serves the page, which polls `/devices` every two seconds.

One row per device number: last seen, phase, PDF version, lockdown mode,
clock offset, and flags. The offset is the console's clock minus the
laptop's estimate; near zero is healthy.

## Flags

- `offline`: no heartbeat for 15 s.
- `rebooted`: the boot time changed since the last heartbeat.
- `duplicate`: two machine ids for one device number in the last 60 s.
- `wrong-version`: the PDF version differs from the majority.
- `publication-pending`: the device has not reported the published PDF and schedule.
- `schedule-error`: the laptop reports an invalid schedule.

## Clock

Each heartbeat reply carries the console's time. The laptop sets its exam
clock to the console's and falls back to its own clock only when no reply
has arrived yet. Stopping the console does not stop an exam in progress.

## State

The device table and expected publication versions live in memory only.
Restarting the console starts from empty; laptops reappear within seconds. `-ClockSkewSeconds` adds a fixed
skew to the reported time and exists for tests.
