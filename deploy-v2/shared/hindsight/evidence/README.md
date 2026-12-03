# shared/hindsight/evidence — captured at run time

Everything in this directory is produced by `install.sh` during a real run
(ADR-0004 D-deploy-gates: each component writes its own smoke evidence and
exits non-zero on the first failed assertion). Nothing is committed as a
pre-built result.

- `install-<UTC timestamp>.log` — full install transcript (incl. any
  STAGED-ENV FALLBACK / mint warnings).
- `smoke-<UTC timestamp>.txt` — the §4 smoke suite output: `/healthz` 200,
  scope write → pointer recall → read-back, pgvector reachable.

Rules: no secret values ever appear here; VM addresses recorded in evidence
use the estate's placeholders (RFC 5737) after de-identification review.
