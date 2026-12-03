# ADR-0007 — Project Onboarding: the clean-slate contract and the operator track

**Status:** ACCEPTED (owner, 2026-12-03) — build authorized VM-free; live
gates wait for estate access (post-router), converging with ADR-0004 P6.
**Date:** 2026-12-03
**Origin:** Owner directive. The initial project VM set runs full validation
then is torn down; project pairs 2, 3, 4… must each start from a **clean,
separate environment that meets the full agent-system requirements from its
first minute** — and the *Git repository* structure is the core of that
requirement (owner-prompted): a project repo without the manifest, the
behavioral-spec layer, or the verification layer cannot accept agent work
(the manager rejects unmanifested targets; the CoS has nothing to decompose;
reports have nowhere to land). The second exposure: the **technical operator**
was implicitly assumed to be the owner — a company deployment needs an
explicit operator environment (own workstation/build host, own Desktop, own
credential tier) distinct from the end user.

---

## 1. Decisions

| ID | Decision | Rationale |
| :-- | :-- | :-- |
| **D-scaffold** | `project-template/` — the complete stamped project repo structure per `V2-project-template-design.md` §4 (domain-neutral): `project.yaml` manifest (repo layout, `isolation_tier`, `project_type`, concurrency scope), `requirements/` (business/ + behavioral/ + traceability.md), `verification/` (tests \| compliance \| review), `deliverables/` (layout declared by `project_type`), `adr/`, `standards/`, decision log, WORKING-STATE.md, issue ledger, `reports/` (pointer convention). Per-folder plain-language READMEs. | The repo IS the single source of truth (D4) and the memory pointer-store target; a stamped repo must satisfy every structural requirement from minute one, not accumulate them ad hoc. |
| **D-scaffold-validate** | The scaffold validator asserts the stamped repo against the **manager's actual manifest-validation rules** (not a shape copy): project.yaml parses, all declared repos exist, every field the manager reads is present. A stamped repo is proven acceptable to the pipeline. | Shape-similar is not acceptable; the gate is the real validator. |
| **D-init** | `deploy-v2/init-project.sh` stamps the scaffold into a new repo (declared-configuration pattern, same as inputs.yaml + renderer). | One command, no improvisation. |
| **D-onboard** | `deploy-v2/onboard-project.sh <name>` — the one-command flow for project N: inputs verify → per-project `hosts.env.<name>` + standalone `deploy-project-<N>.sh` emitted → pair deployed (or attached) → Infisical scope created → memory scope key registered → scaffold stamped/pushed → **comm-check only** (never the full suite) → verdict. Wraps existing pieces; builds no new pipeline machinery. | The pieces exist; the flow sequences and verifies them. |
| **D-clean-slate** | A CLEAN-SLATE gate (standing TP case) mechanically asserts zero carryover at onboarding: fresh vault scope (prior tokens 401), fresh memory scope (zero cross-project recall), namespace/queue audit (no collisions, no orphans), no orphaned credentials, scaffold present with required files non-empty and manifest-valid. | "Clean slate" asserted by design is not clean slate asserted by evidence. |
| **D-onboard-hitl** | The automation/HITL boundary is explicit and auditable: onboarding is proposed by the CoS as work packages through the normal approval flow (desk-never-door applies — the plan does not execute until owner approval); execution is fully automated after approval. HITL points: the onboarding declaration (conversation), the plan approval, the GitHub App install on the new repo (owner browser action — deliberate credential boundary), the Desktop connection paste. Onboarding is thereby auditable in the tracker (plan of record shows what was created and who approved). | One approval, one browser action, one paste — the owner's role is decisions at credential boundaries, not labor. |
| **D-operator** | Two trust tiers, two roles: the **operator** (tech team) has a build-host workstation (deploy tree clone, toolchain via `check-workstation.sh`, estate ssh keys placed at provisioning, gh org auth, PVE access) and their own Hermes Desktop whose local agent drives the install/onboarding skills from their clone; the **end user** has only the Desktop + a CoS session token (stateless). The operator's Desktop is NOT project-connected like a user's — it works from the operator's machine against the deploy tree. | The architecture already embodies this split (ssh keys vs session tokens); it must become explicit, documented, and repeatable from nothing. |
| **D-operator-docs** | The book (already "written for the person who deployed it") gains a dedicated operator-environment special — "setting up YOUR operator environment, from nothing" — plus a de-personalization pass over INSTALL-INPUTS-CHECKLIST / check-workstation / RUNBOOK-V2-BUILD (owner-specific paths → role-neutral). The user manual gains only the existing pointer. | Scattered owner-centric assumptions become an explicit repeatable setup. |

## 2. Deliverables

```
project-template/                      # the stamped scaffold (D-scaffold)
  + validate-scaffold.py               # manager-rule validator (D-scaffold-validate)
deploy-v2/init-project.sh              # stamp a new repo (D-init)
deploy-v2/onboard-project.sh           # one-command onboarding (D-onboard)
deploy-v2/onboarding/CLEAN-SLATE.md    # the gate case (D-clean-slate)
version 2/book/special-5-the-operator-environment.md   # D-operator-docs
+ de-personalization pass: INSTALL-INPUTS-CHECKLIST, check-workstation.sh,
  RUNBOOK-V2-BUILD, RUNBOOK-V2-NEW-PROJECT (re-aligned to the role-script path)
```

## 3. Build plan

| Phase | Work | Gate |
| :-- | :-- | :-- |
| **O1** | Scaffold + validator + init-project.sh (VM-free) | bash -n / validator self-test against the m5 example |
| **O2** | onboard-project.sh + CLEAN-SLATE gate case (VM-free) | bash -n + --check-only |
| **O3** | Operator special + de-personalization pass (docs) | owner review |
| **O4** | Live: onboard project 2 on the estate, CLEAN-SLATE gate green | TP-O4 (post-router, with ADR-0004 P6) |

## 4. Consequences

- The initial validation project and projects 2+ share one onboarding flow;
  only the *verification depth* differs (full suite once, comm-check + gate
  after).
- The scaffold makes the requirements layer the entry point for work: the
  CoS decomposes FROM `requirements/behavioral/`, closing the loop the
  template design opened.
- The operator track makes the estate deployable by someone who is not the
  owner — the property company deployments need.
