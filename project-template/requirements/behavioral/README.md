# requirements/behavioral/ — Behavioral Specifications

One structured, verifiable contract per feature/case/study. This is the
layer the Chief-of-Staff decomposes work FROM: every work package
carries a `behavioral_spec` reference into this folder, regardless of
domain.

- **Coding spec:** "the system shall …" + acceptance criteria (tests).
- **Legal spec:** obligations and filings + what evidence proves each.
- **Business spec:** the analysis deliverable's required content + how
  correctness is judged.
- **Research spec:** hypothesis + method + what result counts.

File convention: `spec-<nnn>-<slug>.md`. Start from
`spec-template.md` in this folder.

What does NOT belong here: business objectives (→ `business/`), the
actual test code or evidence (→ `verification/`).
