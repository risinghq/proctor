# The exam window

Schedule the exam with an `exam.json` next to the PDF in the device folder
(see [Send an exam](send-an-exam.md)):

```json
{
  "title": "Math midterm",
  "opensAt": "2026-03-10T09:00:00+01:00",
  "closesAt": "2026-03-10T11:00:00+01:00"
}
```

## Fields

- `opensAt` — ISO-8601 timestamp with an offset, when the exam opens.
- `closesAt` — ISO-8601 timestamp with an offset, when it closes.
- `title` — replaces the installed exam title on screen when present.

The laptop decides the phase from the [console's clock](console.md#clock), or
from its own when no console has answered; the student account cannot change
that clock. The sync mirrors `exam.json` into the same version folder as the
PDF, so the server always reads a consistent pair.

## Phases

- **waiting** — before `opensAt`: a waiting screen with a countdown. The
  PDF is not served.
- **open** — between `opensAt` and `closesAt`: the PDF and the time left.
- **closed** — after `closesAt`: a "time is up" screen; the PDF is hidden.
- **error** — an invalid `exam.json`: a schedule-error screen telling
  students to notify the proctor. The PDF is not served, and an error
  lands in `C:\Kiosk\Logs\server_*.log`.
- **none** — no `exam.json`: the exam is unscheduled; the PDF shows
  whenever it is present, with no countdown.

## What the student sees

| Waiting | Open |
| --- | --- |
| ![Waiting screen with a countdown to the start](images/student-waiting.png) | ![The exam with the time remaining](images/student-open.png) |
| **Five minutes left** | **Closed** |
| ![The exam with the five minute warning](images/student-warning.png) | ![Screen saying the exam time has ended](images/student-closed.png) |

The time left changes colour with five minutes and with one minute to go, and a
notice says so for 15 seconds. The page counts the time itself: it closes the
exam at `closesAt` even if the kiosk server has stopped. When the server has not
answered for 10 seconds, the page keeps the exam on screen and tells the student
to notify the proctor.

## Invalid schedules

`exam.json` is invalid when it does not parse, when a timestamp is not
ISO-8601 or carries no offset, or when `closesAt` is at or before
`opensAt`.
