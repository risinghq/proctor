# proctor

proctor locks a Windows laptop down for an exam. The institution publishes a
PDF to its SMB share; the laptop shows it full screen during the scheduled
window and nothing else. Students answer on paper. Uninstalling removes what
the install added.

<table>
  <tr>
    <th width="50%">Before the exam</th>
    <th width="50%">During the exam</th>
  </tr>
  <tr>
    <td><a href="docs/exam-window.md"><img src="docs/images/student-waiting.png" alt="Waiting screen with a countdown to the start"></a></td>
    <td><a href="docs/exam-window.md"><img src="docs/images/student-open.png" alt="The exam with the time remaining"></a></td>
  </tr>
  <tr>
    <th>Five minutes left</th>
    <th>Time is up</th>
  </tr>
  <tr>
    <td><a href="docs/exam-window.md"><img src="docs/images/student-warning.png" alt="The exam with the five minute warning"></a></td>
    <td><a href="docs/exam-window.md"><img src="docs/images/student-closed.png" alt="Screen saying the exam time has ended"></a></td>
  </tr>
  <tr>
    <th colspan="2">Room console</th>
  </tr>
  <tr>
    <td colspan="2"><a href="docs/console.md"><img src="docs/images/console.png" alt="The room console: the published exam and the state of each laptop"></a></td>
  </tr>
</table>

```powershell
.\apps\it\install.ps1 -Config .\config.json
```

Minimal `config.json` (see [docs/install.md](docs/install.md) for every
option):

```json
{
  "server": "192.168.5.30",
  "share": "sidera/Examenes",
  "deviceNumber": "01",
  "examTitle": "Math midterm"
}
```

To publish an exam, use the room [console](docs/console.md), or drop the PDF
in `\\<server>\<share>\Dispositivo 01`. See
[docs/send-an-exam.md](docs/send-an-exam.md).

- Single-app kiosk on Pro, Education and Enterprise; on Home and Server the
  kiosk replaces the Windows desktop.
- Scheduled exam window from `exam.json`, with a countdown on screen.
- The PDF is served only while the exam is open.
- The student account has no internet access: a firewall rule blocks all
  its outbound traffic.
- The share credential is stored DPAPI-encrypted, readable only by SYSTEM
  and Administrators.
- The exam PDF lands in a folder only SYSTEM and Administrators can read.
- Auto-logon signs the student in at boot; no password is needed.
- An optional [console](docs/console.md) on one machine shows which laptops
  are ready, and every exam window follows its clock.
- Uninstall removes what install added: tasks, firewall rule, kiosk
  settings, account, profile and files.

See the [manual](docs/readme.md) and
[development](docs/development.md).
