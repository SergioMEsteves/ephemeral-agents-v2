# requirements/ — the "what and why" layer

Everything the system needs to know about WHAT to build and WHY lives
here. This layer is universal across domains: a legal project, a
business-analysis project, a coding project, and a research project all
use the same shape.

- `business/` — Business Requirements Documentation (objectives, scope,
  constraints), from the BA agents or the owner.
- `behavioral/` — Behavioral Specifications per feature/case/study:
  structured, verifiable contracts with acceptance criteria.
- `traceability.md` — the chain: business requirement → behavioral spec
  → work package → verification evidence → deliverable.

What does NOT belong here: finished work (→ `deliverables/`), test
evidence (→ `verification/`), company-wide conventions (→ `standards/`).

EXAMPLE: a BA agent's completed BRD for the project lands here as a
commit, e.g. `business/brd-2026-01-scope.md` — exactly as an owner
upload of the same document would.

**Your format, your standard, your quality.** The shapes described above
are the built-in default, not a mandate. Declare your own requirements
convention in `project.yaml` (`requirements_standard: standards/…`) and
the system reads, classifies, and writes requirements YOUR way. The
platform does not judge whether a requirement or specification is good —
that determination belongs to your organization (garbage in, garbage
out). The one thing the system always enforces is the traceability chain
(business requirement → behavioral spec → work package → verification
evidence → deliverable), which may be rendered in your own format but
must stay complete.
