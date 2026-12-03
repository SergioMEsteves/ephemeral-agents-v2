# verification/ — the "prove it" layer

Every claim that work is done carries its evidence here. The layer is
universal; the subfolder depends on the domain:

- `tests/` — coding: test definitions + recorded, dated runs.
- `compliance/` — legal/business: compliance checks with met/not-met
  evidence per criterion.
- `review/` — research/QA: peer review, QA evidence, validation runs.

Rule: evidence is dated and names the spec/criterion it proves.
"Done" without evidence here is not done.

What does NOT belong here: the deliverables themselves (→
`deliverables/`), requirements (→ `requirements/`).
