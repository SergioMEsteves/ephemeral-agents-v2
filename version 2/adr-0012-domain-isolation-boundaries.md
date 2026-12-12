# ADR-0012 — Domain isolation boundaries: memory, vault, firewall, credentials

**Status:** ACCEPTED (owner, 2026-12-12) — owner-verified multi-domain
scaling analysis. The small-end confidentiality cost is recorded as an
ACCEPTED RISK with its remedy named.
**Date:** 2026-12-12
**Origin:** With N domains sharing one pool (ADR-0011), the isolation
question moves from projects to domains: what must never cross a domain
boundary, and where is sharing accepted? This ADR names the boundaries so
attach/offboard procedures have a checklist to enforce.

---

## 1. Decisions

| ID | Decision | Rationale |
| :-- | :-- | :-- |
| **D-hindsight-scope** | **Hindsight memory is scoped per domain**: each domain's CoS and executors hydrate from (and the CoS writes back to) its own Hindsight scope; a domain's memory never hydrates into another domain's context. The scope key is the existing per-project scope pattern extended to per-domain granularity. | Memory is the highest-value confidentiality surface — it aggregates everything a domain has ever done. |
| **D-vault-scope** | **Infisical scopes are per domain**: credentials minted for one domain's work exist only in that domain's scope, following the standing re-mint rule (a credential minted for one context never authenticates another). Offboard deletes the domain scope whole. | Credential blast radius must equal domain blast radius. |
| **D-ufw-per-xa** | **UFW allow-lists are per VM-Xa**: each domain's front-of-house VM carries its own allow-list (desktop, gateway, CoS endpoints, its paths to the shared spine). A compromised or misconfigured Xa cannot widen another domain's network surface. | Per-Xa firewalls keep the network boundary aligned with the domain boundary even though the pool is shared. |
| **D-cred-scoping** | **All credentials are scoped per domain**: gateway session tokens, llm-proxy class tokens, Hindsight tokens, tracker credentials — each domain's CoS holds exactly its domain's credentials (the enumerated-allow-list contract, V2-M1 §5, applies per domain CoS instance). | Follows from the re-mint rule and the allow-list contract; nothing new is invented, the existing contract simply instantiates N times. |
| **D-single-cos-risk (ACCEPTED RISK)** | Under `cos_scope: single` (ADR-0010), one CoS's context spans ALL domains: memory pointers, conversation history, and judgment context are shared across domains by design. **This is an accepted confidentiality cost for the small end of the spectrum.** The named remedy is the peel-off: growing a domain (or a confidentiality requirement) past that cost is exactly the `single → per-domain` peel-off, which requires no re-architecture (ADR-0010). The risk is accepted, recorded, and removable by design — not hidden. | The one-person configuration is the intended entry point; denying it for confidentiality reasons would force the company configuration on day one. Naming the remedy in the risk record is what makes the acceptance honest. |

## 2. Consequences

- Attach/offboard procedures carry this table as their isolation
  checklist: per-domain Hindsight scope, Infisical scope, UFW list, and
  credential set — created whole on attach, removed whole on offboard
  (ADR-0011 D-offboard).
- The soak gate and gate battery verify the boundaries, not just the
  routes: a cross-domain recall attempt (Hindsight) and a cross-domain
  credential use are negative gate cases.
- Under `single`, the boundaries above collapse to one shared context —
  the accepted risk — and the gate asserts that state honestly rather
  than pretending isolation that does not exist.
