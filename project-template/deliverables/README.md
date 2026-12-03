# deliverables/ — the project's actual outputs

Finished work products land here. **The layout is DECLARED by
`project_type` in `project.yaml`** — this is the one domain-varying
part of the scaffold; the rest of the project is domain-neutral.

The four example layouts:

| project_type | deliverables/ layout |
| :-- | :-- |
| `code` | `src/`, `docs/`, `migrations/` |
| `legal` | `filings/`, `opinions/`, `correspondence/` |
| `business` | `analyses/`, `models/`, `presentations/` |
| `research` | `data/`, `findings/`, `publications/` |

`custom` declares its own layout in `project.yaml` (extend the
`deliverables:` key or document it here). Whatever the layout, each
finished deliverable is reachable from `requirements/traceability.md`.

What does NOT belong here: work in progress (link its work package),
evidence (→ `verification/`).
