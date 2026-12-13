# ephemeral-agent-org

![License](https://img.shields.io/badge/license-Apache--2.0-blue) ![Language](https://img.shields.io/badge/language-Go%20%2B%20Shell-informational) ![Status](https://img.shields.io/badge/status-core%20proven%2C%20deploy%20layer%20in%20validation-orange)

An organization of AI agents that runs real work on real hardware: durable
orchestration, a role roster, ephemeral single-task workers, scoped
credentials, and institutional memory. A human talks to the system in
conversation; the system turns that conversation into approved work
packages, executes each one in an ephemeral container that gets a real
token, does the work against a real repo, writes a report, and disappears —
leaving zero survivors. **The manager (deterministic Go, never an agent) is the
contract-enforcer: the agent proposes, the code disposes.**

**Multiple business domains on one platform.** Each domain — business
analysis, engineering, legal, research — can have its own Chief-of-Staff
coordinator with its own human-in-the-loop desktop client, all sharing one
ephemeral-execution pool (segregation of duties). One person can start with a
single coordinator covering every domain; a staffed company can run one
coordinator per domain, adding them one at a time with no re-architecture.

![Ephemeral Agents v2 — Architecture & Pipeline](assets/architecture-pipeline.jpg)

## What's shipped

A running record of what has been delivered, newest first. Anything marked
*validation pending* is built and merged but not yet proven on a live estate
run — honest status stays in [Honest status](#honest-status) below.

<details>
<summary><strong>2026-12-12 — multi-domain scaling + provider-agnostic LLM access</strong> <em>(validation pending)</em></summary>

- The scaling model made official (ADR-0009): a **project = one shared
  execution pool (VM-Xb)**; a **domain = its own Chief-of-Staff + gateway
  (VM-Xa)** with its own human-in-the-loop Desktop client. One person can run
  a single CoS covering every domain; a staffed company can run one CoS per
  domain — segregation of duties — growing one domain at a time with no
  re-architecture (ADR-0010).
- Shared-pool multi-tenancy (ADR-0011): per-domain response routing
  (`reply_to` in the message contract) so a report always lands at the
  Chief-of-Staff that issued the work — the correctness blocker for N CoS
  instances sharing one pool, now implemented in the manager, publisher, and
  topic-bridge.
- Domain isolation boundaries (ADR-0012): per-domain memory/vault scopes and
  firewall allow-lists; the small-end single-CoS trade-off recorded as an
  accepted risk with peel-off as the remedy.
- Provider-agnostic LLM access (ADR-0013): the llm-proxy speaks OpenRouter,
  any OpenAI-compatible endpoint, or Anthropic natively — upstream is
  configuration, never a hardcode. Standing privacy rule: **provider keys are
  never persisted in this repo** (VM env files / vault only).

</details>

<details>
<summary><strong>2026-11-23 — public launch, v2.0.0</strong></summary>

- The full gated build proven end to end: conversation → work package →
  ephemeral executor → report, zero survivors; per-task GitHub tokens issued
  and revoked-verified; the Chief-of-Staff front door live from the Desktop
  (M0–M5 gates PASS, signed evidence).
- The Second Edition book and user manual; repo de-identified in files and
  full history.

</details>

<details>
<summary><strong>2026-11-08 — authorship & licensing</strong></summary>

- Apache-2.0 with a full AUTHORSHIP record: human-authored designs, AI as
  rules-bound implementer.

</details>

## Architecture

```
desktop (conversation)
   │
   ▼
Chief-of-Staff (resident Hermes agent, VM-Xa)
   │  proposes work packages
   ▼
gateway (ea/gateway, VM-Xa :8083)
   │
   ▼
manager (ea/manager — deterministic Go: validates every proposal
   │      against the roster index, schema, and manifest)
   ▼
queue (RabbitMQ on VM-Xb: ea-tasks → topic-bridge → Temporal workflows)
   │
   ▼
executors (ephemeral containers on VM-Xb: ea/hermes-ephemeral,
   │        ea/claude-coder — hydrate persona/wiki/memory, scoped
   │        per-task GitHub token, revoked at reap)
   ▼
reports (/reports/<task_id>.json — outcome + artifact pointer)
```

Supporting services: lifecycle + worker (spawn/reap, response publishing),
hindsight memory (pgvector store on the memory VM, pointer-store convention),
llm-proxy (model calls with per-class tokens and spend caps), private
registry (digest-pinned image sourcing). Isolation ladder: co-located
containers now (zero-survivors enforced), rootless + egress allow-list as a
gated follow-up, sandbox rungs trigger-gated.

## Getting started

- **Collect your inputs first:** `deploy-v2/INSTALL-INPUTS-CHECKLIST.md` —
  every account, key, address, and decision you need before the first build
  step, with stop conditions.
- **Read the book:** `version 2/book/` — the system in plain language: the
  architecture, the work order, the executors, the front door, two
  organizations on one estate, building from scratch, and the Evaluator's
  Guide. A rendered PDF edition of the full book (cover page, all sixteen
  chapters and the four specials, with the diagrams) lives at the repo
  root: [`ephemeral-agents-v2-book.pdf`](ephemeral-agents-v2-book.pdf).
- **Read the user manual:** `version 2/user-manual/` — for the non-technical
  end user of the Desktop + Chief of Staff. A rendered PDF edition lives at
  the repo root: [`ephemeral-agents-v2-user-manual.pdf`](ephemeral-agents-v2-user-manual.pdf) (VERSION 0.9).
- **Deploy:** `deploy-v2/RUNBOOK-V2-BUILD.md` — the staged build from a bare
  PVE host: chassis (m0) → adapter (m1) → lifecycle (m2) → executors (m3) →
  memory (m4) → front-of-house + CoS (m5), each stage gated before the next.
  Have your Desktop agent run it for you by installing the
  `deploy-v2/skills/ea-install/` skill (book Special 4).
- **Onboard a project:** `deploy-v2/RUNBOOK-V2-NEW-PROJECT.md` — the
  template-onboarding flow (ADR-0002).

## Repo layout

```
version 2/            design record + book (M1 CoS design, platform design,
  book/               impact inventory, issue ledger, ADRs under version 2/)
deploy-v2/            the deploy layer: m0–m5 installs + gates, runbooks,
                      contract tests, rename script, security staging
services/             Go modules (manager, topic-bridge, lifecycle, worker,
                      hindsight-api, gateway source)
schemas/              message contract (schemas/message-v1.json — the task
                      envelope; evolves additively, field+consumer same change)
WORKING-STATE.md      living continuity (current state, decisions, next actions)
decision-log.md       append-only decisions (date, rationale, rejected alternatives)
```

## Honest status

**Proven (gated, signed evidence in `deploy-v2/m*/evidence/`):**

- The full pipeline end to end: conversation → work package → ephemeral
  executor → report, zero survivors (M0–M5 gates all PASS).
- Ephemeral execution with real work: clone → edit → commit → push on a
  live repo; scoped per-task token issued and revoked (verified dead).
- Coexistence on one estate: the neighboring first-organization stack and
  this build run side by side with distinct compose namespaces, queues,
  volumes, and ports; the queue-direct publish fix removes the first-start
  race between the two bridges.
- Memory: fresh pgvector store, hydration contract, pointer-store
  convention; isolation between the two organizations' stores verified.
- Failure paths: crash recovery with an independent reaper (the
  load-bearing test), timeout TTL clamp, restart-durable stack, token
  revocation race closed.
- The Chief-of-Staff front door: the resident CoS Hermes agent on the
  front-of-house VM, driven live from the Desktop over the native gateway
  connection; approval-hash retry integrity + mismatch-reject enforced
  manager-side (TP-M1-COS PASS; the D12 board state is reboot-durable on
  a named mount, asserted by the compose).

**Built and gated on the workstation, pending live-estate proof
(validation pending):**

- Executor/definition contract enforcement (ADR-0008 companion): the
  manager deterministically rejects routing a hydration-dependent agent
  definition to the brief-only `ea/claude-coder` executor.
- Project-declared executor toolchains (ADR-0014, accepted with owner
  rulings): each project declares a `toolchains: []` block (pinned
  versions, exact build/test/lint commands); onboarding bakes a
  project-scoped toolchain layer over the language-free base coder image;
  the coder entrypoint runs lint (warn-only) then build and test
  (blocking) after the edit and before any push. Contract suite 20/20;
  full chain exercised VM-free; the executor-level smoke in the real
  image is the remaining proof.

**Designed but not yet built (tracked in `version 2/V2-gap-analysis.md`):**

- Rootless execution + egress allow-list (isolation rung A+), digest-pinned
  spawn path re-verification, capacity model + soak test, key vault,
  embeddings provider decision, dependency refresh pipeline, multi-project
  template onboarding (ADR-0002 shape decided, not built).

**Pending refinements (deliberate, post-publication):** the two
owner-drawn topology diagrams for the book's ch11/ch14 slots (anchors in
place, drawings to follow); the built-template freeze (`vm-xlg-built`,
book ch16 §16.3) and the first newcomer-exercised run of the offboard
runbook.

## Authorship

Concept, designs, and specifications: Ronald A Steinhauer — A&R Visual
Development Inc (conceived May 13, 2026); AI served as research assistant
and rules-bound implementer. See [AUTHORSHIP.md](AUTHORSHIP.md).

## License & notices

- [LICENSE](LICENSE)
- [NOTICE](NOTICE)
- [THIRDPARTY-NOTICES.md](THIRDPARTY-NOTICES.md)
