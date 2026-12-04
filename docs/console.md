# Console

```powershell
.\apps\room\console.ps1 -Port 8480 -TokensFile .\device-tokens.json -SharePath C:\ExamShare `
    -TlsPort 8481
```

![The room console with one exam published, two laptops ready and two with
problems](images/console.png)

Run as administrator on one Windows PC in the room, in a window prepared as
for the [install](install.md). Open the page on the
console PC at `http://localhost:<port>/`. Each laptop's exam window follows
this machine's clock. The page is in Spanish; `-Language en` shows it in
English.

## Requirements

- Windows 10 or 11, or Windows Server. PowerShell 5.1, included in Windows.
- Administrator rights, for the URL reservations and firewall rules.
- A JSON file mapping each two-digit device number to a unique secret. Create
  a restricted file with:

  ```powershell
  .\apps\room\create-tokens.ps1 -OutputPath .\device-tokens.json -DeviceNumber '01','02'
  ```
- The laptops installed with `consoleUrl`, `consoleFingerprint` and their own
  secret from that file. See [Install](install.md#many-laptops).

## Certificate

The first start creates a self-signed certificate named `proctor console` in
`LocalMachine\My`. Later starts reuse it. The console prints the two values
each laptop needs:

```text
consoleUrl: https://ROOM-PC:8481
consoleFingerprint: <64 hex digits>
```

A laptop with a fingerprint accepts that certificate and no other. It needs no
certificate authority and no change to its trusted certificates. A new console
PC or a new certificate has a new fingerprint: update every laptop's config and
install again.

To serve a certificate from your own authority, pass
`-CertificateThumbprint` and leave `consoleFingerprint` out of the config. Its
name must match the console URL, and each laptop must trust the authority.

## Publish an exam

Choose a PDF, title, opening and closing time in the room page. The folders
field fills with the share folders of the registered devices; remove the ones
that do not take this exam. Select Publish. The page reports success or the
device where publication stopped. If it stops, fix the error and publish again.
Laptops sync once a minute.

**Published now** lists each exam that a device folder points at, with its
times and folders. Start now and Close now ask for confirmation, then publish
the same PDF again with the new time. Nothing is uploaded again. A closed exam
cannot be reopened; publish it with new times.

The room page and its endpoints accept requests from the console PC only.

## What it does

On start the console reserves the room page URL for the current user, binds the
certificate to the TLS port and allows that port on Private networks. It
removes the TLS reservation, binding and firewall rules when it stops normally,
and the room page reservation if it created it. The certificate stays.
While it runs it accepts `POST /heartbeat` from the laptops and serves the
page, which polls `/devices` every two seconds. When the console stops
answering, the page says so and greys out the table, with the time of its last
answer.

Each registered device has a row with its last heartbeat, phase, PDF version,
lockdown mode, clock offset and flags. The offset is the console's clock minus
the laptop's clock.

## Flags

The page shows each flag as a sentence that says what to do, with the time the
console first saw it. Hover over the sentence to see the flag's name.

- `offline`: no heartbeat has arrived, or the last one was at least 15 s ago.
- `page-silent`: the laptop reports, but its exam page has not asked the laptop
  for the exam state in 15 s. The browser is closed, frozen or never loaded.
- `rebooted`: the device reported a new boot time in the last five minutes.
- `duplicate`: two machine ids for one device number in the last 60 s.
- `wrong-version`: the PDF version differs from the majority.
- `publication-pending`: the device has not reported the published PDF and schedule.
- `publication-unknown`: the console cannot read the expected publication from the share.
- `schedule-error`: the laptop reports an invalid schedule.
- `sync-error`: the last exam sync failed.
- `sync-unknown`: the laptop cannot report a sync result.
- `clock-offset`: the laptop clock differs by at least 30 seconds.

## Clock

Each heartbeat reply carries the console's time. The laptop sets its exam
clock to the console's and falls back to its own clock only when no reply
has arrived yet. Stopping the console does not stop an exam in progress.

## State

The device table lives in memory. On restart the console reads expected
publication versions from the share, and laptops reappear within seconds.
If the share was unavailable, select Recheck share when it is back. `-ClockSkewSeconds` adds a fixed
skew to the reported time and exists for tests.
