# Lockdown

The student sees a full-screen Edge window on `http://127.0.0.1:<port>/`.
Everything else is locked.

## Per edition

- **Pro, Education, Enterprise** — Assigned Access runs the account as a
  single-app kiosk: Edge opens the kiosk URL full screen at sign-in.
- **Home, Server** — no Assigned Access, so
  [shell.ps1](../apps/laptop/src/shell.ps1) replaces Explorer as the student's
  shell. There is no taskbar, Start menu or desktop. The script opens Edge in
  kiosk mode once the kiosk server answers, and opens it again if it closes.
  Registry restrictions disable the Run dialog, the command prompt and Task
  Manager, and the hotkeys that open the Sticky Keys, Filter Keys and Toggle
  Keys prompts.

Edge policies disable downloads, printing, the context menu, sign-in,
translation, screenshots and background running, and block `file://` pages.
They also disable the Edge shortcuts that open a window, panel or prompt over
the exam, such as help, developer tools and clearing data. Reading shortcuts
such as zoom, find, back and reload still work.

## Keys

What a student gets on Windows 11 Home:

| Keys | Result |
| --- | --- |
| Win, Win+R, Win+E, Alt+Tab, Alt+F4, Ctrl+Shift+Esc | Nothing. |
| Ctrl+N, Ctrl+Shift+N, Ctrl+T, Ctrl+W, Ctrl+Shift+W, Ctrl+O | Nothing. |
| F1, F11, F12, Ctrl+Shift+I, Ctrl+U, Ctrl+P, Ctrl+S, Ctrl+Shift+S, Ctrl+H, Ctrl+J, Ctrl+L, Ctrl+Shift+Delete | Nothing. |
| F3, Ctrl+G | The find bar. Esc closes it. |
| Shift+Esc | The browser task manager, with **End task** disabled. Esc closes it. |
| Win+L; Sign out or Switch user from Ctrl+Alt+Del | The sign-in screen. **Sign in** returns to the exam without a password. |
| Change a password from Ctrl+Alt+Del | Blocked. |

Touch gestures and USB media are untested. The automatic tests do not press
these keys; try them on a [test VM](test-vm.md).

## The account

The student account signs in automatically at boot. It has no password. The
password never expires and the student cannot set one: Windows stops auto-logon
in both cases.
Lock, Switch user and Sign out stay available (see [Keys](#keys)). The
installer adds the account to the Users group so the sign-in screen lists it.
The account cannot reach the internet: a firewall rule blocks all its outbound
traffic. Loopback is never filtered, so the page still reaches the kiosk
server on 127.0.0.1. The account cannot change the clock, read
`C:\ProgramData\proctor` (only SYSTEM and Administrators may), or reach
other devices' folders on the share — the sync runs as SYSTEM, not as the
student.

## The kiosk server

A `HttpListener` bound to `http://127.0.0.1:<port>/` serves the page as
SYSTEM. It is not reachable from the network. `/exam.pdf` answers only
while the exam is open or unscheduled, so the PDF is not reachable before
`opensAt` or after `closesAt`.

The installer prints the edition it found and the lockdown it applied.

## References

- [Assigned Access](https://learn.microsoft.com/en-us/windows/configuration/assigned-access/):
  the editions that have it.
- [Edge kiosk mode](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-configure-kiosk-mode):
  the kiosk types and the keys kiosk mode blocks by itself.
- [ConfigureKeyboardShortcuts](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/configurekeyboardshortcuts)
  and its
  [command names](https://learn.microsoft.com/en-us/deployedge/edge-learnmore-configurable-edge-commands).
  The names include `task_manager` and `web_capture`, but listing them does not
  disable Shift+Esc or Ctrl+Shift+S.
- [WebCaptureEnabled](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/webcaptureenabled):
  turns off the capture that Ctrl+Shift+S opens.
- [TaskManagerEndProcessEnabled](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/taskmanagerendprocessenabled):
  disables **End task**.
- [Shift+Esc on Microsoft Q&A](https://learn.microsoft.com/en-us/answers/questions/5626401/how-to-disable-the-keyboard-shortcut-shift-esc-to):
  a moderator reports that the `task_manager` command does not work.
- [DeveloperToolsAvailability](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/developertoolsavailability):
  turns off developer tools and view source.
