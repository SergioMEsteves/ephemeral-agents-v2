# ADR-0010 — CoS granularity spectrum: `cos_scope: single | per-domain`

**Status:** ACCEPTED (owner, 2026-12-12) — owner-verified multi-domain
scaling analysis; implementation authorized the same day.
**Date:** 2026-12-12
**Origin:** ADR-0009 fixed the domain as the scaling unit but left the
Chief-of-Staff granularity open: must every domain have its own resident
CoS, or can one CoS serve several domains? The answer differs by customer
size, so the decision is a **declared spectrum**, not a single shape.

---

## 1. Decision

1. **`project.yaml` gains `cos_scope`** with exactly two values:
   - `single` — one CoS instance covers ALL of the project's domains
     (the one-person configuration; one VM-Xa, one gateway, one desktop
     connection, N domains routed conversationally by that CoS).
   - `per-domain` — one CoS instance per domain, each on its own VM-Xa
     with its own gateway and HITL desktop client (the staffed-company
     configuration).
   The field is declared, read by the CoS, and validated by the manager
   per the established manifest pattern (same class as `isolation_tier`,
   ADR-0002). The `single` scope is the default — it is the smallest
   footprint and matches the day-one operator.
2. **Peel-off must require no re-architecture.** Growing from `single` to
   `per-domain` — splitting one domain out of the shared CoS — is a
   provisioning + re-pointing operation only: provision the new VM-Xa +
   CoS for that domain, re-point the domain's work to the new CoS, and
   flip the declaration. No pipeline change, no schema change, no pool
   change. This "peel-off with zero re-architecture" property is the
   acceptance criterion any future scope mechanism must satisfy.
3. **The spectrum is a growth path, not a fork.** The same platform
   serves both ends; nothing is built for one endpoint that the other
   cannot use. Under `single`, the one CoS's judgment context covers all
   domains — accepted with the confidentiality cost named in ADR-0012,
   whose named remedy IS the peel-off.

## 2. Consequences

- The original D6 decision ("one project = one VM-Xa = one resident CoS")
  is superseded in general: under `single` one CoS serves N domains, so
  the CoS count no longer equals the domain count, let alone the project
  count.
- Manifest validation: an out-of-range `cos_scope` is rejected
  deterministically (the priority-field pattern). The attach/offboard
  procedures read the field to decide what to provision.
- Rejected alternative (recorded): making granularity an estate-level or
  hard-coded choice. Rejected because the spectrum varies per customer,
  and growth must not require editing the platform — only the project's
  own declaration.
