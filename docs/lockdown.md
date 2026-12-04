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

Edge does not let a policy disable Shift+Esc. It opens the browser task manager
with **End task** disabled. Esc closes it.

## The account

The student account signs in automatically at boot. It has no password. The
password never expires and the student cannot set one: Windows stops auto-logon
in both cases.
Lock, Switch user and Sign out stay available. Each leads to the sign-in screen,
where **Sign in** returns the student to the exam without a password. The
installer adds the account to the Users group so that screen lists it.
It cannot reach the internet: a firewall rule blocks all its outbound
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
