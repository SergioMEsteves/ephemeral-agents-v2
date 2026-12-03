# reports/ — task report pointers

Reports are **pointers, not content**: task reports are large and
derivable, so their content lives with the report system (the manager
serves `/reports/<task_id>.json`); this folder records WHERE each
report is and what it concluded.

File convention: one pointer per task — `<task_id>.md` containing the
task title, date, status, artifact pointer, and a one-line conclusion.

EXAMPLE: `b3f2…e91.md` — "spec-001 endpoint implemented; artifact:
commit abc1234 on task/spec-001; report: manager /reports/<task_id>.json."

What does NOT belong here: the report JSON bodies, duplicated reports.
