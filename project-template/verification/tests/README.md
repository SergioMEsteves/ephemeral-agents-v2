# verification/tests/ — coding evidence

Test definitions plus recorded, dated runs. A run record names the
commit, the test set, and pass/fail per test.

EXAMPLE: `run-2026-01-15.md` — "full suite on commit abc1234: 42/42
pass; 1 skipped (documented reason)."

EXAMPLE (test definition): a failing test written first from an
acceptance criterion in `requirements/behavioral/spec-001`, then made
to pass.

What does NOT belong here: production test files that ship with the
code (those live in the primary repo's source tree) — this folder holds
the project-level record.
