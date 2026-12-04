# Architecture

Follow one exam from the share to the screen.

[install.ps1](../apps/it/install.ps1) resolves the config, applies the edition's
lockdown, registers two scheduled tasks and writes the install record —
all through [proctor.psm1](../packages/core/proctor.psm1), which holds every function
that touches the system.

## Core data

- `C:\ProgramData\proctor\install.json` — port, whether Proctor created the
  URL reservation plus its SDDL, the install time and the install settings
  without the console token. Uninstall reads the reservation; check and repair
  read the settings and the time.
- `C:\ProgramData\proctor\share.cred` — the share credential,
  DPAPI-encrypted (LocalMachine scope).
- `C:\ProgramData\proctor\console.json` — the device number, console URL and
  certificate fingerprint, written when the laptop is installed against a
  console.
- `C:\ProgramData\proctor\console.cred` — the console token,
  DPAPI-encrypted (LocalMachine scope).
- `C:\ProgramData\proctor\exam\<yyyyMMddHHmmssfff>` — one folder per exam
  version, holding `Exam.pdf` and `exam.json`.
- `C:\ProgramData\proctor\exam\current.txt` — points to the current
  version folder; swapped atomically after a version is complete.
- `C:\ProgramData\proctor\sync.status` — `ok` or `error`, written by the
  sync when a run finishes. The heartbeat reports it, and reports `unknown`
  once it is five minutes old.

## Share publication

The console writes the PDF and schedule into a new immutable folder under
`publications/<id>` for each device. It then atomically replaces that device's
`publication.txt` pointer. The sync reads the pointer once and copies both
files from that folder. An invalid pointer or incomplete folder fails the sync
and leaves the laptop's current version intact. Publication across devices is
sequential; a failure can leave earlier devices on the new version.

## The sync

The sync task runs [sync-exam.ps1](../apps/laptop/src/sync-exam.ps1) as SYSTEM
every minute. It mounts the share root with `share.cred`, copies the
newest PDF and `exam.json` from the device folder into a fresh version
folder, then repoints `current.txt`. A failure before the swap changes
nothing; it prunes all but the current version and the one before it.

## The server

The server task runs [server.ps1](../apps/laptop/src/server.ps1) as SYSTEM,
started at boot and restarted on failure. It binds a `HttpListener` to
`http://127.0.0.1:<port>/`. Each request resolves `current.txt` once and
reads `exam.json` and `Exam.pdf` from that one version folder, so the
state and the PDF always come from the same version. `/state` returns the
phase; `/exam.pdf` answers only in the `open` and `none` phases. Logs go
to `C:\Kiosk\Logs\server_*.log`.

When `console.json` names a console, the server also posts a heartbeat to
it every five seconds on a background runspace, so a slow or dead console
never blocks a request. Each reply carries the console's time; the server
keeps the offset and runs the exam window on it (`clockSource` in `/state`
reports `console`, `local` until the first reply lands). The student page asks
for `/state`, so the heartbeat also reports how long ago that last was
(`pageSilentSeconds`), counted from the server's start, and `/state` says
whether it ever was (`pageSeen`). Check and repair ask with `?from=check`,
which counts for neither.

## The console

[console.ps1](../apps/room/console.ps1) runs on the proctor's machine. It
serves the room page locally and accepts authenticated remote heartbeats over
TLS with its own [certificate](console.md#certificate). Laptops pin its
fingerprint through `Invoke-ConsoleRequest` in
[proctor.psm1](../packages/core/proctor.psm1), the one path to the console. The
page polls `/devices` for each registered device's state and flags.
The device table lives in memory. The console reads expected publication IDs
from each device's share pointer at startup and after publication, including
when publication fails partway through. If it cannot read the share, it flags
publication status as unknown.

## The page

[C:\Kiosk\index.html](../apps/laptop/src/index.html) polls `/state` every three
seconds and renders the phase — waiting countdown, the PDF with time
left, or the closed screen. Edge opens it full screen from the kiosk
configuration [assigned-access.ps1](../apps/laptop/src/assigned-access.ps1)
produces on Pro, Education and Enterprise. On Home and Server
[shell.ps1](../apps/laptop/src/shell.ps1) opens it in place of Explorer.
