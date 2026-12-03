# <project-name> — project front door

This repository is a **stamped project scaffold** (ADR-0007 D-scaffold,
from `project-template/`). It is the single source of truth for this
project (D4): every durable artifact — requirements, specs, decisions,
standards, verification evidence, deliverables — lives here and nowhere
else durably.

## What this project is

<!-- One paragraph: the project's purpose in plain language. -->

## How to work with it

- **Work enters through requirements/**: the Chief-of-Staff decomposes
  work FROM `requirements/behavioral/` into work packages; each package
  references a behavioral spec and a `repo_target` declared in
  `project.yaml`.
- **Material enters through the CoS**: uploads are incorporated via the
  routing table (standards → `standards/`, decisions → `adr/`,
  requirements → `requirements/`, verification → `verification/`,
  finished work → `deliverables/`), always as commits, never by agents
  writing directly to the workstation or the desktop.
- **Everything is verified**: evidence lands under `verification/` and is
  linked from `requirements/traceability.md`.

## The layout

| Path | What lives there |
| :-- | :-- |
| `project.yaml` | the manifest the manager validates |
| `requirements/` | business requirements + behavioral specs + traceability |
| `verification/` | tests / compliance / review evidence |
| `deliverables/` | finished outputs (layout declared by `project_type`) |
| `standards/` | company standards the agents must follow |
| `adr/` | architectural decision records |
| `reports/` | pointers to task reports (content lives with the report system) |
| `decision-log.md` | dated, append-only decision entries |
| `WORKING-STATE.md` | current position — read first in every new session |
| `ISSUE-LEDGER.md` | numbered issues: symptom → wrong assumption → root cause → rule |

Start at `WORKING-STATE.md`.
