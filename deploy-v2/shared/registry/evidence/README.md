# shared/registry/evidence — captured at run time

Everything in this directory is produced by `install.sh` during a real run
(ADR-0004 D-deploy-gates: per-component smoke evidence, non-zero exit on the
first failed assertion). Nothing is committed as a pre-built result.

- `install-<UTC timestamp>.log` — full install transcript (TLS-mint or
  STAGED-ENV warnings included).
- `smoke-<UTC timestamp>.txt` — the §4 smoke suite output: TLS login 200,
  auth-negative 401, push/pull/delete round-trip (digest noted), plain
  HTTP 400.

Rules: no credential or key material ever appears here; VM addresses are
recorded as RFC 5737 placeholders only.
