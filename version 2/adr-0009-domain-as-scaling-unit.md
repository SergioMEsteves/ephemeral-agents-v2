# ADR-0009 — Domain-as-Scaling-Unit: the project owns one pool; domains are the scaling unit

**Status:** ACCEPTED (owner, 2026-12-12) — from the owner-verified
multi-domain scaling analysis of 2026-12-12; implementation authorized the
same day (the deploy layer implements the attach/offboard procedures in the
same pass; this ADR records the decision, not those file diffs).
**Date:** 2026-12-12
**Origin:** The recorded identity decisions (D6, then D6-REV in ADR-0004)
tied growth to pairs: one project = one (VM-Xa, VM-Xb) pair. Real usage
showed a different growth pattern: a single operator first runs MANY
organizational domains (legal, business, coding, research) through one
Chief-of-Staff before ever needing a second machine — and a staffed company
later needs one CoS per domain, not one per machine. The unit of growth is
the **domain**, not the pair and not the VM. This ADR makes that the
recorded model.

---

## 1. Decisions

| ID | Decision | Rationale |
| :-- | :-- | :-- |
| **D-domain-model** | A **project** owns exactly one shared **VM-Xb execution pool** (Temporal, RabbitMQ, ephemeral executors). A **domain** is one VM-Xa CoS + gateway + HITL desktop client. N domain CoS instances share the one project pool. Segregation of duties: Xa = judgment and HITL per domain; Xb = execution for the project as a whole. | Separating the judgment plane (per-domain, human-facing) from the execution plane (per-project, pooled) matches how the workload actually scales: domains grow one at a time without re-provisioning execution machinery. |
| **D-spectrum** | The model spans a spectrum from one person to a staffed company: **one person** = a single CoS covering ALL domains (`cos_scope: single`, one VM-Xa); **a staffed company** = `cos_scope: per-domain`, one VM-Xa per domain. Growth is one domain at a time along the spectrum. ADR-0010 records the `cos_scope` declaration and the peel-off path. | The spectrum, not either endpoint, is the requirement: the same architecture must serve the solo operator on day one and the company later, with a migration that is provisioning, not re-architecture. |
| **D-supersedes-pair-identity** | **D6-REV2 replaces D6-REV** as the identity decision: the (VM-Xa, VM-Xb) pair remains a valid, proven configuration — it is the **N=1 case** of this model (one domain CoS, one pool). The pair identity ("one project = one pair") no longer holds in general. | Record supersedes, never deletes: D6-REV's pairing stays true for the single-domain deployment and is preserved in ADR-0004; this ADR generalizes it. |
| **D-growth-unit** | N+1 growth = **attach one domain** (provision one VM-Xa + CoS, attach to the existing pool per ADR-0011) — the shared spine is untouched and the pool is untouched except for the capacity re-measure. | This is the property that makes domains the scaling unit: onboarding cost is O(domain), not O(infrastructure). |

## 2. Consequences

- The topology vocabulary changes: "pair" names a deployment shape (N=1),
  not the identity rule. Documents stating the pair identity carry
  superseded-by notes pointing here.
- Operational isolation per pair (ADR-0005 D-pair-crash-domain) is
  re-read as **per-domain isolation on the CoS side** and per-project
  isolation on the pool side; the compose namespace model
  (`ea-<project>-*`) continues to name project-level resources.
- The deploy layer gains domain-attach and domain-offboard procedures
  (recorded as required in ADR-0011); the runbook gate battery is renamed
  accordingly (N-DOMAIN-REBOOT replaces N-PAIR-REBOOT).
- Capacity planning moves from per-pair to per-domain-attach soak
  re-measurement (ADR-0011).
