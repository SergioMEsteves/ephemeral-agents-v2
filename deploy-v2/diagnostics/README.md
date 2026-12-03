# deploy-v2/diagnostics/ — the diagnostic paper trail

Every diagnostic run persists a timestamped report. On-VM runs default to
`/var/lib/ea-diagnostics/` (always writable); **Tier B (the CoS full sweep)
passes `--out deploy-v2/diagnostics/…`** so the report lands in the project
repo checkout on VM-Xa, where the evidence convention can adopt it.

Convention (mirrors `evidence/`): runtime reports are gitignored by default;
a report that documents an incident, a gate, or a support escalation is
committed deliberately under a name that says what it is
(`2026-12-03-xa-down-reachcheck.log`). Reports must never contain
credential-shaped values — the scripts mask, and the committer checks.
