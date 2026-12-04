# Uninstall

In an administrator window prepared as for the [install](install.md):

```powershell
.\apps\it\uninstall.ps1 -UserName Alumno-01 -Force
```

or with the config and parameters of the [install](install.md). Without
`-Force` it asks for confirmation. It works after an incomplete install.

## What it removes

- The sync task and the kiosk server task.
- The loopback URL reservation — only when Proctor created it, recorded in
  `install.json` (see [Architecture](architecture.md)).
- The firewall block rule.
- The Edge policies, registry restrictions and kiosk shell.
- Assigned Access and auto-logon. An automatic sign-in that was set before
  the install is not restored.
- `C:\Kiosk` and `C:\ProgramData\proctor`, including the share credential
  and cached exam versions.
- The student account and its profile.

## Failed steps

Uninstall runs each removal as a step and reports the outcome per step.
When a step throws, uninstall continues with the remaining steps, prints
the failed steps at the end and exits nonzero — fix the cause and run it
again.
