# V2 Project Template & Upload-Incorporate Path — Design Plan

**Status:** PLANNED — recorded 2026-11-29, committed same day (owner-directed plan development). Build not started.
**Owner:** arvisdev · **Author:** Hermes Agent

## 1. Goal

A cloner of `ephemeral-agents-v2` today gets the platform (services, deploy layer) bundled with the
platform project's own design record. An adopter who wants to run the system for **their own company
project** has no clean starting point and no defined place for their content. This design adds two
things:

1. **A clean project scaffold** — a ready-made project workspace shape that ships with the repo,
   giving an adopter's project a defined home for everything the system requires: company standards,
   architectural decision records, project tests, code, agent definitions, and the standing project
   machinery (decision log, issue ledger, work board, reports).
2. **The upload-and-incorporate path** — the defined route by which the adopter moves material
   from their local workstation into the project: upload through the Hermes Desktop to the project's
   Chief-of-Staff, which incorporates it into the project repo (the single source of truth) in the
   right place, making it a versioned, agent-consumable source.

## 2. Governing constraints (already-decided facts this builds on)

- **One project = one VM-Xa = one gateway = one CoS = one primary repo** (V2-M1 architecture).
  Multi-repo is a declared exception via a per-project manifest.
- **The desktop is stateless.** It connects to N agent systems concurrently and therefore holds NO
  project data as a source. The workstation may stage files locally, but staged files are a courier
  load, not a source; they become project data only when incorporated into the project repo.
- **The repo is the single source of truth** (D4): standards, ADRs, tests, code, agent files — once
  incorporated, all of it lives in the project's git repository and nowhere else durably.
- **Executors hydrate from git sources** (agent-roster shallow-clone, llm-wiki shallow-clone,
  hindsight pointer-store): incorporated content becomes agent-usable when it lands in a repo the
  executors are wired to read.
- **Second-Edition rule:** the template and its docs read as standalone statements; no first-build
  references.

## 3. Decisions table

| ID | Decision | Rationale |
|----|----------|-----------|
| D-template-scaffold | Ship a `project-template/` directory in the repo: a clean, fill-in project workspace shape an adopter copies (or stamps out via the init script) as their project repo. | Adopters need a defined "a place for everything" starting point; today the platform's own tree is the only shape, and it mixes platform + platform-project record. |
| D-init-script | Provide `deploy-v2/init-project.sh` that stamps the scaffold into a new repo (renames placeholders, writes project.yaml, git-inits) instead of instructing manual copy-paste. | One command removes copy-drift; the install inputs pattern (inputs.yaml + renderer) already established declared-configuration as this system's way. |
| D-project-manifest | The scaffold's root carries a `project.yaml` (manifest: project name, repo URL, declared single/multi-repo, `project_type` (code, legal, business, research, custom) + the declared deliverable layout, agent source repos, CoS/VM endpoints by reference). | The multi-repo exception is already "declared, not assumed" — the manifest is where that declaration lives, and the CoS/manager read it for routing and repo targets. Declaring the project type makes the scaffold domain-neutral: only the deliverable layout varies per domain. |
| D-incorporation-path | Uploaded material enters the project ONLY via: desktop upload → CoS → CoS classifies per the incorporation routing table → CoS (or a directed work package) commits it to the project repo → repo push. Direct agent-side workstation reads are not the incorporation path. | Enforces desktop statelessness and single-source-of-truth in one move; the CoS is already the judgment layer at intake. |
| D-incorporation-routing | The CoS incorporates uploaded material by class: standards → `standards/`, decisions → `adr/` (as draft ADRs for owner sign-off), requirements (business docs, behavioral specs) → `requirements/`, verification material → `verification/`, finished work products → `deliverables/` per the declared project_type layout, agent files → the agent source repo (roster), documents/knowledge → the knowledge source repo. Each incorporation is a commit with an attribution line naming the uploader and session date. The same table routes agent-produced output (a BA agent's requirements document lands in `requirements/` exactly as an uploaded one would) — the CoS incorporates, agents never write directly. | A fixed routing table makes "into the project properly" deterministic and auditable across every domain the system serves; ambiguous uploads are a clarification question, never a guess. |
| D-template-not-platform-tree | The adopter's project repo contains ONLY the scaffold; the platform (`services/`, `deploy-v2/`) is deployed from the ephemeral-agents-v2 repo, not copied into the project. | One project = one repo applies to the PROJECT; the platform is shared machinery deployed per estate, and copying it per-project recreates divergence. |
| D-standards-hygiene | Uploaded company material is incorporated as the owner's own content with no re-identification requirement — but the project repo is the adopter's, so the platform's de-identification rule applies to the PLATFORM repo only. | The adopter's standards/UI guides are legitimately theirs to store; the no-IP/no-handle rule governs what this project publishes, not what adopters publish in their own repos. |

## 4. The scaffold shape

```
<project-repo>/
├── project.yaml            # manifest: name, repo URL, single/multi-repo declaration,
│                           # project_type (code | legal | business | research | custom)
│                           # + the declared deliverable layout, agent + knowledge source
│                           # repos, CoS/VM endpoint references
├── README.md               # project front door (what this project is, how to work with it)
├── decision-log.md         # dated decision entries (the standing convention, carried here)
├── WORKING-STATE.md        # current position, for any resumer (human or agent)
├── issue-ledger.md         # numbered issues: symptom → wrong assumption → root cause → rule
│
├── requirements/           # the "what and why" layer — universal across domains
│   ├── business/           # Business Requirements Documentation from the BA agents
│   │                       # (objectives, scope, constraints — legal, business, code,
│   │                       # or research: the shape is the same)
│   ├── behavioral/         # Behavioral Specifications per feature/case/study
│   │                       # (structured, verifiable contracts + acceptance criteria;
│   │                       # a legal spec = obligations/filings, a research spec =
│   │                       # hypothesis/method, a coding spec = "the system shall…")
│   └── traceability.md     # business requirement → behavioral spec → work packages →
│                           # verification evidence → deliverable
├── verification/           # the "prove it" layer — universal
│   ├── tests/              # coding: test definitions + recorded runs (dated)
│   ├── compliance/         # legal/business: compliance checks, met/not-met evidence
│   └── review/             # research/QA: peer review, QA evidence, validation runs
├── deliverables/           # the project's actual outputs — layout DECLARED by project_type
│                           #   code → src/, docs/, migrations/
│                           #   legal → filings/, opinions/, correspondence/
│                           #   business → analyses/, models/, presentations/
│                           #   research → data/, findings/, publications/
├── standards/              # company design standards, UI styling guides, conventions
│   ├── design/
│   ├── ui-styling/
│   └── coding/
├── adr/                    # the project's own architectural decision records
├── reports/                # task reports returned by the system (/reports/<task_id>.json mirrors)
└── docs/                   # everything else the project accumulates
```

Every folder in the scaffold ships with a short `README.md` in plain language: what belongs here,
what does not, and one realistic example line — the same teaching pattern as the install-inputs
checklist (`# EXAMPLE:` comments). Folder READMEs are written domain-neutrally, with one example
per major domain type (code, legal, business, research).

**Domain neutrality is the design rule:** the system serves legal, business-analysis, coding, and
research projects alike. The scaffold fixes the universal lifecycle — intent → requirements →
specifications → work → verification → deliverables — and makes ONLY the deliverable layout a
declared, per-project choice (`project_type` in `project.yaml`). Work packages carry a
`behavioral_spec` reference into `requirements/behavioral/` regardless of domain (a "draft the
complaint" package and an "implement the endpoint" package differ only in agent_ref and spec ref),
and the traceability chain makes a legal project as auditable as a coding one.

## 5. The upload-and-incorporate path (failure behaviors included)

Flow: **local file → desktop upload into the project CoS conversation → CoS classifies
(D-incorporation-routing) → confirm-or-clarify with the owner in the same conversation →
incorporation work package or direct CoS commit → project repo push → pointer recorded**.

Failure behaviors, stated per failure point (the design-doc minimum for an estate component):

1. **Ambiguous classification** — CoS asks one clarifying question in the desktop conversation;
   never guesses a destination folder.
2. **Duplicate/updated version of an existing standard or ADR** — CoS treats it as an amendment:
   dated addendum or ADR supersession, never a silent overwrite; the owner confirms supersession
   in conversation.
3. **Upload lands but the repo push fails** — CoS reports the failure in the conversation, retains
   the classified intent, and retries; no partial incorporation is reported as done.
4. **Sensitive-looking content** (credential-shaped strings) — CoS refuses to incorporate, states
   why, and directs the owner to the project's secret channel (per-project vault scope) instead.
5. **Owner uploads while work packages are in flight** — incorporation is sequenced: classify and
   confirm immediately, commit after in-flight packages that touch the same files report, per the
   wait-then-follow-on change-management rule.

## 6. Build plan (gated phases)

- **P1 — Scaffold + docs:** `project-template/` in the repo with per-folder READMEs,
  `project.yaml.example`, and the template section of the design doc finalized. Verify: scaffold
  exists, every folder has its README, no placeholder leaks (hygiene scan).
- **P2 — Init script:** `deploy-v2/init-project.sh` (bash -n clean): stamps the scaffold, renders
  `project.yaml` from answered prompts, git-inits, prints next steps. Verify: run in a scratch dir,
  compare tree to the template, re-run idempotency check.
- **P3 — CoS incorporation procedure:** the routing table and failure behaviors land in the CoS
  profile (persona/behavioral spec) and as a book special ("Special 5: Starting your project —
  the template and uploading your standards"). Desktop→CoS upload path verified live against the
  running estate: upload a test standard, confirm classification prompt, confirm commit + push +
  pointer.
- **P4 — Judgment-corpus extension:** fixtures for the incorporation decisions (classify correctly,
  refuse credential-shaped content, amendment-not-overwrite) added to the corpus so persona changes
  regress against them.
- **P5 — Gate:** a TP-TEMPLATE gate run: scaffold stamp-out proof, init-script idempotency, one
  live upload-incorporate-push cycle, corpus run — all-PASS before the milestone is signed.

## 7. Rejected alternatives

- **Adopters copy the whole repo as their project** — rejected: mixes platform with project,
  recreates the parallel-tree divergence the reorganization removed, and bloats every project with
  machinery it deploys elsewhere.
- **Desktop-side direct git push to the project repo** — rejected: the desktop is stateless and
  must not hold project credentials or become a second writer; the CoS is the incorporation gate.
- **Free-form uploads without a routing table** — rejected: "include it properly" must be
  deterministic and auditable, not a per-upload judgment call the next session can't reproduce.

## 8. Open questions

- OQ-T1: Does the adopter's agent roster live in a separate adopter-owned repo (mirroring the
  agent-source pattern) or as an `agents/` folder inside the project repo? Default proposed:
  separate repo (keeps the roster the shared catalog), declared in `project.yaml`.
- OQ-T2: Should `reports/` mirror task reports into the project repo, or does the project rely on
  the gateway's report endpoint plus a pointer convention? Default proposed: pointers (the
  pointer-store convention already governs memory; reports are large and derivable).
