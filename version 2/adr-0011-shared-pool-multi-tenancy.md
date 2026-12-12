# ADR-0011 — Shared VM-Xb multi-tenancy: routing N domain CoS instances onto one pool

**Status:** ACCEPTED (owner, 2026-12-12) — owner-verified multi-domain
scaling analysis; the deploy layer implements the attach/offboard
procedures in this same pass. This ADR records the decision and the
required gate; it does not restate the implementation diffs.
**Date:** 2026-12-12
**Origin:** ADR-0009 put N domain CoS instances on one shared VM-Xb
execution pool. Multi-tenancy of the pool was previously a coexistence
edge case (ADR-0004's "an Xb MAY serve multiple Xa's"); under the
domain model it is the standard configuration and needs named routing,
capacity, and lifecycle mechanics.

---

## 1. Decisions

| ID | Decision | Rationale |
| :-- | :-- | :-- |
| **D-reply-routing** | **Reply routing by `reply_to`**: each domain manager gets its own **response queue**, and a domain CoS instance publishes with its domain's `reply_to`; reports return only to the originating domain. Response-queue naming is per-domain (`ea-<project>-<domain>-reply` shape), consistent with the existing `ea-<project>-*` namespace convention. | Reports are the one flow that must never cross domains; a shared response queue would leak every domain's work to every CoS. Queue-level addressing is the mechanism the broker already enforces. |
| **D-ingress** | **Per-Xa task ingress**: each domain VM-Xa submits through its own gateway→manager path; the manager stamps the message so the pool knows which domain a task belongs to (queue-level segregation, no shared credentials between CoS instances). | Ingress identity is the precondition for every downstream rule (routing, scoping, caps). |
| **D-shared-namespace** | **One shared Temporal namespace** for the project's pool. Domains share the workflow namespace and task queues; domain separation rests on message-level routing, not namespace partitions. | Namespace-per-domain would multiply Temporal machinery for no isolation the message layer doesn't already provide; the pool is a shared resource by design (ADR-0009). |
| **D-attach-soak** | **Pool capacity is re-measured per domain attach.** Attaching a domain runs a **soak gate** against the shared pool (the established 5-concurrent soak-test pattern, platform §9.3) BEFORE the domain goes live: the pool must sustain its existing domains' load PLUS the new domain's projected load. Failing the soak blocks the attach — the remedy is pool capacity, not acceptance of starvation. | Noisy-neighbor starvation is the standing risk of a shared pool (D-pair-crash-domain, ADR-0005); a measured attach converts that risk into a gate. |
| **D-no-cross-quota** | **Cross-domain resource quotas are DEFERRED** (recorded as deferred, not rejected): per-domain caps on pool consumption (CPU/memory/pids per domain's traffic share) are not built initially. Until they land, fairness between domains is the soak gate + the existing per-project caps, and a domain that overloads the pool surfaces at the next soak re-measure. | The soak gate bounds the damage for the small-N deployments this model first serves; quota machinery is worth building only when N or contention makes the gate insufficient. |
| **D-offboard** | **Domain-offboard is a REQUIRED procedure**: teardown of one domain CoS without touching the shared pool — drain the domain's in-flight work, compose down the domain's VM-Xa stack, remove the domain's response queue and per-domain scopes (Hindsight/Infisical per ADR-0012), retire the domain's credentials, and leave the pool and all other domains running. The deploy layer implements it in this pass; the procedure is REQUIRED, not optional. | Without a domain-level offboard, a departed domain leaves orphaned queues, scopes, and credentials on the shared pool — the multi-tenant analogue of the single-project offboard (D-offboard, 2026-11-22). |

## 2. Gate deltas (required)

- **N-DOMAIN-REBOOT replaces N-PAIR-REBOOT** as the standing gate case:
  multiple DOMAIN CoS instances on one shared pool reboot together;
  assert per-domain routing survives (each `reply_to` still returns to
  its own domain) and no cross-domain interference. The old N-PAIR-REBOOT
  asserted the same property for pairs; the renamed case asserts it for
  the general configuration.
- The per-domain-attach **soak re-measure** is a required gate step of
  every attach (D-attach-soak) and of the domain-offboard verification
  (capacity returns after detach).

## 3. Consequences

- The pool becomes the multi-tenant component it already secretly was;
  its contracts (reply routing, ingress identity, soak gates) are now
  explicit and gate-asserted rather than accidental.
- Cross-domain quota is the recorded deferred item to watch: it triggers
  when domains demonstrably contend at the gate.
- The coexistence-era "Xb MAY serve multiple Xa's" statement in ADR-0004
  is superseded by this ADR's named mechanics (superseded-by note added
  there).
