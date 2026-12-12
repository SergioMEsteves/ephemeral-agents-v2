# V2 decision log — append-only

Every decision that shapes Version 2 is recorded here with its date,
rationale, and rejected alternatives. This log is the complete decision
record for the Second Edition; earlier decisions are carried forward as
this build's own stated facts.

## 2026-11-08 · V2 kickoff — two-repo split

- **Decision:** Version 2 is developed in this **private** repository;
  the V1 record (`arvisdev/ephemeral-agents`) stays **public and frozen**.
- **Rationale:** GitHub visibility is per-repo, not per-folder. The V1
  record (thesis, design, proof, book) is a public artifact; V2 work needs
  private freedom. Two repos give both without per-folder ACLs (which
  GitHub does not offer) or mirror-push discipline (which risks leaks).
- **Rejected alternatives:** making the whole repo private at V2 (hides the
  public V1 record); keeping V2 in the public repo uncommitted (no version
  control for the most important work); fork-with-deletions (V1 content
  would remain in this repo's history; a fresh init with a hash citation is
  cleaner).
- **V1 baseline cited:** `arvisdev/ephemeral-agents @
  14bf62dc81729ed0ece355c30b5b6888d4fbf058`.

## 2026-11-08 — Baseline sync from the V1 record

- Synced the V1 record at `3c2b723` into this repo: the book (15 chapters,
  including the Evaluator's Guide and the reboot/restart lessons), the full
  executable layer (`deploy/`: idempotent install scripts, parameterized
  compose files, `deploy/restart-stack.sh`, operational notes in
  `deploy/README.md`), the license set, and the de-identified record
  documents (findings report, retrospective).
- All synced content carries V1's de-identification sweep: no IP addresses,
  usernames, passwords, or API keys in any tracked file; configuration values
  are env-driven (gitignored env files supply them at deploy time).
- Standing rule adopted: V2 begins from a synced baseline and stays synced —
  V1 fixes are backported here (and vice versa per the established
  convention); the reference hash above is re-cited, never "latest."
- First milestone unchanged: the Chief-of-Staff Hermes agent (see README).

## 2026-11-08 — V1 history rewrite; reference hash rotated

- The V1 public repo purged `POC-IP-Addresses.txt` (the estate IP inventory)
  from its entire git history (git-filter-repo, force-pushed): the owner
  ruled no IP addresses may be retrievable from any downloadable artifact,
  and history counts. All V1 commit hashes changed as a result.
- Reference hash rotated: the V1 baseline this repo cites is now
  `4de7a06` (the rewritten equivalent of the previously cited `3c2b723`).
  The synced `book/` and `deploy/` trees are content-identical to the
  previously synced state — only V1's `version 1/` documents (not carried
  here) changed in the same sweep (private llm-wiki URL references
  replaced with non-linking placeholders because the private repo 404s for
  public visitors).
- Note: previously cited hashes (`14bf62d`, `3c2b723`) no longer resolve on
  the V1 remote; this log retains them deliberately as historical markers.

## 2026-11-09 — V2-M1 open questions settled; design doc drafted

- **Q1 (desktop↔CoS connection):** authenticated HTTP API on the
  front-of-house VM (vm-xa, :8090), consumed by the desktop Hermes as a
  tool; desktop stays credential-free. Owner took the recommendation.
- **Q2 (approval mode):** ask-before-submit — CoS proposes the
  decomposition, owner approves, then it submits. Autonomous mode deferred
  to a later, separately-gated change.
- Design doc drafted: `version 2/V2-M1-cos-design.md` (API surface, runtime
  shape, strict credential contract — one model key + gateway client only,
  no GitHub token / queue access; conversation protocol with failure
  behavior; TP-V2-M1 gate plan; rejected alternatives).
- Next: owner reviews the draft, then build (CoS container + compose on
  vm-xa) and the TP-V2-M1 gate.

## 2026-11-09 (later) — V2-M1 design rethought: native gateway link; CoS management model

The owner reopened the desktop↔VM-Xa design before review. Verified against
the official Hermes docs (`user-guide/multi-connection-desktop`) that Hermes
Desktop natively registers multiple named, always-connected remote gateway
connections (session-token auth) — so draft v1's bespoke CoS HTTP API is
unnecessary. Decisions recorded in the rewritten
`version 2/V2-M1-cos-design.md` (DRAFT v2):

- **Q1 reversed:** connection = native Hermes Desktop gateway registry; no
  bespoke CoS HTTP API. Draft v1's API design moves to rejected
  alternatives.
- **D3** CoS = Hermes profile on the VM-Xa gateway (long-lived Hermes Agent
  instance with the CoS persona), not a hand-rolled service.
- **D4/D5** the project's source of truth is the git repo the VM-Xa agent
  works from; the desktop holds no project state (it may upload files into
  the session). "VM-Xa" now means any VM with a Hermes Agent deployed.
- **D6** one project = one VM-Xa = one gateway = one resident CoS; desktop
  registers N gateways; projects isolated by default.
- **D7** CoS management model: best-fit agent selection from the roster;
  own working backlog for ordering; change-request triage; escalate to the
  owner with exact questions when judgment is insufficient.
- **D8/D9** prioritization: CoS *declares* an optional `priority` field in
  message-v1; manager validates and applies; RabbitMQ/Temporal enforce.
  Parallelism: independent packages submitted concurrently (pipeline
  already concurrent).
- **D10** change management: no mid-flight interruption of ephemeral
  agents; additive info held, corrective info becomes a follow-on revision
  package after completion; true cancellation deferred to a later gated
  milestone.
- New open questions OQ1 (priority encoding), OQ2 (project naming UX),
  OQ3 (VM-Xb worker capacity).
- Note: the `priority` field is a deliberate, gated change to the
  "manager unchanged" boundary (schema + pass-through); TP-V2-M1 gate
  updated accordingly.

## 2026-11-09 (second update) — harness policy; VM-Xb carryover

- **Executor harness set stays at two** (owner): `poc/claude-coder` for
  IT/code-artifact work, `poc/hermes-ephemeral` for everything else — the
  roster's existing Image mapping, now recorded as design policy with its
  rationale (IDE-vs-editor analogy), the harness≠model rule, and admission
  criteria for any future third harness (bake-off on a fixed model; the
  2026-11-09 evaluation named OpenCode the leading contender, Codex CLI
  second; deferred, not built).
- **VM-Xb carries over essentially unchanged** for the V2 test run: only
  VM-Xa changes (CoS profile added beside the unchanged gateway/manager).
  Conditional VM-Xb items only: queue `x-max-priority` redeclare if/when
  the priority field lands (OQ4: with M1 vs. post-first-proof), and
  optional worker-capacity tuning (OQ3). V2 gets its own demo repo
  (e.g. `ephemeral-v2-demo`), a GitHub-side item.
- Design doc updated: new §8 (Executor harness policy), §9 (VM-Xb
  carryover), OQ4 added; model specification & configurables recorded as a
  deferred topic.

## 2026-11-09 (third update) — repo manifest; concurrency resolution

- **Single-repo-per-project is the default convention; multi-repo is
  declared, not assumed** (owner): a per-project manifest (config file in
  the project repo) declares the repo layout; the CoS reads it, the manager
  validates `repo_target` against it. New design §10.
- **V1 open item 1 (multi-flow concurrency) resolved** (design §11):
  worktrees rejected as unnecessary in the ephemeral model; M1 keeps
  same-repo coder tasks sequential via the CoS backlog (cross-agent-type /
  cross-repo parallelism already live); safe parallelism arrives later via
  an optional file-scope declaration with deterministic manager exclusion
  (omitted scope = exclusive — safe by default).
- Open questions OQ5 list extended: model specification & configurables
  (deferred topic, likely manifest-hosted) and secure key management
  (deferred at the owner's request; D-secret-vault baseline).

## 2026-11-09 (fourth update) — open-items queue adopted; config structure reset

- **9-item open-items queue adopted** (owner): the remaining V1→V2 topics are
  worked one-by-one, with owner clarifying questions per item. Order:
  (1) model specification & configurables, (2) secure key management,
  (3) ephemeral isolation level, (4) embeddings provider, (5) llm-wiki
  curation automation, (6) upstream dependency refresh policy, (7) umbrella
  compose / reboot-surviving stack, (8) contract test suite,
  (9) production-hardening list (ch15 POC boundary).
- **Item 1 opened and reset:** the model-specification/config-file structure
  discussion (config file format, project.yaml field structure, precedence
  chains, roster→catalog derivation) was opened 2026-11-09 and **stopped by
  the owner before any decision landed — it restarts from scratch later**.
  Nothing from that discussion is a decision. §10 (manifest concept) and
  §11 (concurrency rules) remain decided as previously committed.

## 2026-11-10 — platform decisions: naming, memory, concurrency, embeddings, queue policy, isolation ladder, V1 lessons

- **V2 naming family adopted (owner):** V2 is production-bound, not a POC.
  All V2-owned components use the `ea-` family: network `ea-net`,
  images `ea/hermes-ephemeral` / `ea/claude-coder`, env prefix `EA_*`,
  `ea-*` container/queue names. Decided now, executed as the opening
  action of the V2 build phase; the baseline-synced `deploy/` tree keeps
  V1 names until then (it is verbatim V1 evidence). From the rename
  onward, V2 design docs reference only V2 names; V1 carryover is stated
  once as provenance.
- **Memory pointer-store convention adopted (owner):** documents live
  only in the project repo; Hindsight stores pointers only; CoS on VM-Xa
  writes, memory VM stores, repo is content. Pointers also live in the
  repo's own history index. New doc `version 2/V2-platform-design.md` §2.
- **Concurrency default decided (owner):** default 5 ephemeral agents in
  flight, configurable per project via the manifest
  (`max_parallel_agents`); M1 keeps same-repo coder tasks sequential
  (design §11); full effect when the scope-declaration milestone lands.
- **Embeddings provider resolved as policy (owner):** evidence-driven —
  build M1 on the zero-vector fallback; trigger a small self-hosted
  embeddings model on the memory VM only if pointer recall proves poor.
- **Queue-shape policy adopted (owner):** message-v1 evolves additively
  only; breaking changes trigger a versioned message-v2 with transition;
  new message types as small gated additions; topic topology unchanged
  until a new type is needed.
- **Isolation level decided (owner):** ladder with tripwires — A
  (co-located containers) for M1; A+ (rootless runtime + per-task egress
  allow-list) adopted as a separately-gated hardening change immediately
  after M1's gate; B (gVisor-class) triggered by untrusted task content;
  C (per-task micro-VM) triggered by multi-tenant or outside-the-boundary
  execution. Full pros/cons and triggers in platform-design §6.
- **V1 lessons pre-applied (owner):** the V2 build reproduces the V1
  build process with each V1 lesson mapped to the concrete build step
  that embodies it (platform-design §7): repo-canonical runtime
  artifacts, contract tests before gates, artifact-naming gate
  assertions, integration-path gates, baked reboot survival, registry
  pinning, hard hygiene gates, upstream pin tracking, envelope
  self-sufficiency, inventory-first chassis.
- New document: `version 2/V2-platform-design.md` (DRAFT v1) records all
  of the above; WORKING-STATE updated to match.

## 2026-11-10 (second) — end-to-end design review; findings accepted and applied; build-phase plan

- **Full end-to-end design review performed** (enterprise architecture,
  software engineering, network engineering, security architecture, SRE —
  28 findings: 4 critical, 10 major, 9 minor, 5 observation) and the
  findings **accepted by the owner**. Verdict: approve with conditions —
  no owner-decided item reopened.
- **Critical findings applied:** (1) schema-evolution mechanics corrected
  — message-v1's `additionalProperties: false` contradicts the
  "consumers tolerate unknowns" wording; additive fields now land in the
  schema with defaults, in the same gated change as their consumers
  (platform §5). (2) Prompt-injection steering of the CoS: structured
  diff-style proposal surface, hash-pinned approval payload, untrusted-
  content rules in the persona, submit audit log (M1 design §7
  assertions 9–10). (3) The no-submit-without-approval invariant is now
  gate-asserted (M1 §7.9). (4) Registry transport integrity — TLS +
  internal CA + basic auth + digest-pinned pulls, as a small gated item
  at build start, not the deferred vault (platform §9.1).
- **Major findings applied:** CoS state persistence specified
  (`cos-state/state.json` in the project repo, written per transition —
  M1 §6.8); failure behaviors completed (ambiguous submit with stable
  task_id, manager rejection, never-reporting task, crash between
  approval and submit, partial parallel submit — M1 §6); credential
  contract enforcement honesty — capability assertion added (M1 §5,
  assertion 11); A+ re-specified as segmentation + rootless, gate asserts
  both (platform §9.2); llm-proxy/Hindsight auth + reach restriction
  (§9.1); dashboard publisher-identity control within the LAN-open
  decision (§9.1); GitHub token custody + accepted residual on rung A
  (§9.1); capacity model + 5-concurrent soak test + OOM kill-order
  (§9.3); CoS observability minimum (§9.3); D6 explicitly supersedes the
  2026-11-08 "no new VM" note for multi-project growth (§9.4); judgment
  corpus as non-signed pre-gate eval and persona-change regression
  harness (M1 §7).
- **Build-phase file-level impact inventory adopted (owner directive):**
  before the first V2 milestone runs, every file required for a full
  clean V2 build/deployment/installation/checks is enumerated and mapped
  (file → change → decision/finding served → gate that exercises it);
  the rename micro-gate and all later gates assert against it (platform
  §9.5).
- **V2 build process committed (owner directive):** V2 reproduces the V1
  process end-to-end — staged M0-style build with per-stage checks,
  per-milestone TPs and signed results under the gate rule, a **V2 issue
  ledger** (symptom → wrong assumption → root cause → the rule we now
  follow) so V2's own issues and corrective actions become part of the
  V2 documentation, a contract test suite as a named TP-V2-M1
  prerequisite, and a closing findings report (platform §9.6).
- **Rename execution order fixed:** rename completes before any OQ4
  queue redeclare; rename is its own micro-gate (grep-clean, baseline
  re-run green under ea names, digest-equality re-tag, committed V1→V2
  mapping table) (platform §9.7).
- **V2 book timing decided (owner):** the V2 edition of the book is
  written **after** the full V2 installation/deployment is proven
  working — the closing deliverable — so that everything the V2 build
  found (issue ledger, corrective actions, measured numbers, gate
  evidence) is written into it from the record rather than predicted
  before the fact. It is sequenced after the closing findings report in
  the platform-design §9.6 build process; it is not part of the build
  phase.

## 2026-11-10 (third) — second-pass end-to-end design review; report persisted

- **Second-pass review performed** against the amended design set (same
  five expert lenses; closure verification + fresh analysis). Verdict:
  **ready-with-conditions**; all first-review closures verified as
  correctly applied, none reopened owner decisions. Full report persisted
  as `version 2/audits/2026-11-10-design-review.md`.
- **Convergent critical finding (both panels, introduced by the
  amendments):** `cos-state/state.json` (M1 §6.8) contradicts the §5
  credential contract — the CoS is denied a GitHub token yet must push
  state and read repo truth. **Owner decision required:** (a) scoped
  repo credential for the CoS (amend §5 + assertion 6), or (b) local
  volume + Hindsight pointer (amend §6.8). Blocks TP-V2-M1 signature.
- Other majors: state push-race convention undefined; approval-hash
  verifier unowned (gateway "unchanged" vs need for a hash check —
  manager is the natural verifier, must be enumerated); assertion 11
  untestable at M1 (mark conditional/deferred to A+); assertion 2 needs
  the OQ4-conditional marking; A+ segmentation severs the memory-
  hydration contract (choose: forwarder read-only allow-list or
  spawn-side hydration); shared Hindsight token gives executors write
  (choose: write/read token split); judgment corpus not yet runnable.
- Four conditions before the build gate: (1) resolve the CoS credential
  contradiction; (2) reconcile assertions 2/3/10/11; (3) record the A+
  memory-hydration + token-split decisions; (4) fix doc drift
  (WORKING-STATE next actions, subsumed queue items, stale cross-refs).
- Residuals recorded: the §9.1 controls create new secrets whose
  staging/rotation is unspecified (vault deferred — their staging must
  still be named in the gated items); prompt-injection soft residuals
  accepted for rung A/M1 (human approval loop remains the real control;
  watch-item for isolation rung B).

## 2026-11-10 (fourth) — D12 adopted: kanban board as the CoS work board

- **D12 (owner):** the CoS maintains its work state on its **native
  Hermes kanban board** — one per project CoS; card = work package
  (agent_ref, behavioral_spec, priority, ttl, dependencies); columns
  proposed → owner-approved → submitted → in-flight → reported → rolled
  up; corrective follow-ons as linked cards; report events move cards.
- **The board is the desk, never the door:** the queue (RabbitMQ/
  Temporal) remains the only execution truth; cards reach "submitted"
  only via the approval flow (gateway → manager validation); board state
  reflects, never drives, queue state — gate-asserted (TP 9 amended).
- **This RESOLVES the second-pass review's condition 1 (critical)** — the
  `cos-state/state.json` mechanism, which would have required the CoS to
  push to GitHub in violation of §5's no-GitHub-token contract, is
  **replaced** by the board as the CoS state store of record: it lives
  with the CoS profile on VM-Xa, is reboot-durable, and needs no new
  credential. The project repo remains the source of truth for project
  content (D4); the board for CoS work state.
- Board history doubles as the submit-side audit trail (the observability
  minimum). Desktop-side board visibility is a named build-time
  verification item. Docs amended: M1 design (D12 row, §6.8 mechanism,
  failure-behavior recovery, TP assertion 9), feature list (§1).

## 2026-11-10 (fifth) — third-pass end-to-end review; report updated

- **Third-pass review performed** (same two-panel method) against the
  fully amended state; the updated report is persisted in
   `version 2/audits/2026-11-10-design-review.md` (third-pass section appended).
  - **Closures verified:** D12 confirmed by both panels as the correct
   resolution of the credential contradiction; assertion conditionals
   consistent; A+ hydration/token-split decisions recorded correctly. No
   owner-decided item reopened.
  - **Verdict: ready-with-conditions (narrowing).** New findings, both
   panels convergent on the substantive two: (1) the approval-hash
   mechanism has no honest transport — the manager can't read the board,
   a message-carried hash is tautological; fix = message-v1 hash field +
   M1 manager check downgraded to retry integrity + mismatch-reject,
   §7.10 reworded to tamper-evidence, canonicalization defined, gateway-
   side approval registration as the later enforcement change;
   (2) the board's durability/fail-safe story is asserted not specified —
   fix = storage as build-time verification item, backup/export,
   fail-safe-to-no-submit on ambiguous/unreadable state, write-ahead
   ordering, corruption case in TP 7. Plus: §5's "exactly three
   credentials" must be restated as the enumerated allow-list now that
   the CoS legitimately holds a Hindsight write token and the llm-proxy
   CoS-class token (a conforming build would fail assertion 6 as
   written); the judgment corpus remains not runnable (carried through
   both passes — fixtures, location, threshold required before the gate);
   and the minor/drift set (audit-trail provenance split — board =
   intent trail, gateway/manager log = enforcement trail; board/queue
   reconcile + terminal states; TP board-inspection path; advisory-only
   attribution header; A+ hydration re-verification list + write-back
   actor; new cross-VM llm-proxy dependency; doc drift).
  - **Five conditions remain** before the build gate opens (report §5):
   §5 allow-list restatement, hash-mechanism fix, board durability
   contract, runnable judgment corpus, drift pass. With those applied,
   the design is ready to build.

## 2026-11-10 (sixth) — de-POC sweep: V2 repo carries no redundant POC documents

- **Owner directive:** remove POC-related documents not needed for V2;
  modify those that are needed to reference V2 instead.
- **Removed from V2 (owner directive):** the two root POC documents —
  `Initial-POC-Findings-Report.md` (the signed V1 evidence record) and
  `POC-Retrospective-and-Insights.md` (the lessons digest). They are
  V1-record artifacts, verbatim in the frozen public V1 repo
  (github.com/arvisdev/ephemeral-agents, HEAD `2c97797…` — verified
  present before removal); duplicating them here served no V2 purpose
  and the V2 docs already cite V1 by hash. V2's own findings report and
  issue ledger are build-phase closing deliverables (platform §9.6).
  README and book/README pointers updated to cite the V1 location.
- **Deliberately retained:** `book/` (the V1 record's book — provenance
  for the design docs, "V2 extends or supersedes, never silently
  rewrites"); `deploy/` (the V1 evidence baseline — its V1 names are
  retained until the `ea-` rename micro-gate, platform §1); the `poc-*`
  name references inside `deploy/` (V1 evidence verbatim).
- **Modified:** `schemas/message-v1.json` metadata de-POC'd — title
  ("ephemeral-agents POC task message" → "ephemeral-agents task
  message") and description ("Owned by the M1 delivery plan WP-1.1" →
  the V2 schema-policy owner reference, platform §5). Metadata-only
  change: no field, required, or additionalProperties semantics touched
  — the §5 rule ("title corrected at the same first touch") is satisfied
  early by this owner-directed sweep, recorded here as that first
  touch.

## 2026-11-10 (seventh) — D12-rev: two-tier work board; conditions 2–3 applied; ADR-0001

- **D12-rev (owner): the two-tier work board.** Tier 1 — the **master
  plan** on an external tracker (GitHub Issues default; ADO/Jira
  swap-in): the CoS decomposes the behavioral specification into the
  complete plan, published by an **exporter** that holds the tracker
  credential (the CoS never does). The master plan is the plan of
  record: durable off VM-Xa, human-reviewable in the approval flow, and
  the intent audit trail. Tier 2 — the **working set** on the CoS's
  local Hermes board: the CoS pulls a logical subset (unblocked,
  priority-ordered, within the 5-agent window) and drives it through
  approval → submit → report. Direction of truth: tracker = plan;
  gateway/manager/queue = execution; local board = cache. Status flows
  up; plan content flows down only via explicit subset-pull;
  offline-tolerant. Desk-never-door unchanged. Full rationale,
  consequences, and rejected alternatives: `version 2/adr-0001-cos-work-board.md`.
- **Documentation directive (owner):** the work-board and approval areas
  are complex — the V2 book must give them special plain-language
  attention for the general reader, and architectural decision records
  (this ADR-0001 is the first) carry the senior-technical depth. ADRs
  join the V2 documentation set as a standing class.
- **Condition 2 applied (owner-approved recommendation):** the
  approval-hash mechanism is now honest — `approval_hash` as an additive
  message-v1 field (SHA-256, UTF-8, whitespace-exact canonicalization)
  landing in the same gated change as the manager check; M1 manager
  checks = retry integrity + mismatch-reject-and-surface; §7.10 reworded
  to tamper-evidence (the ask-before-submit loop remains the control);
  gateway-side approval registration recorded as the later enforcement
  upgrade; the TP mismatch test injects on the manager side.
- **Condition 3 applied (on the D12-rev basis):** the durability
  contract — master plan survives total VM-Xa loss by construction;
  working set rebuilt by re-pull with approval-state re-verification;
  fail-safe to no-submit on ambiguous/unreadable approval state;
  write-ahead ordering (approval precedes submit attempt; "submitted"
  follows gateway ack); forced-corruption case added to TP assertion 7;
  build-time verification items named (board storage medium, desktop
  visibility, cross-project isolation, board-history retention, tracker
  choice, exporter credential staging).
- **Condition 1** was applied in the previous commit (the §5 four-
  credential allow-list). Remaining conditions: 4 (runnable judgment
  corpus) and 5 (drift pass).

## 2026-11-10 (eighth) — conditions 4 and 5 applied; design ready to build

- **Condition 4 applied (owner-approved):** the judgment corpus is now
  runnable — `version 2/judgment-corpus/` in the V2 repo; two layers
  (Layer 1 machine-checkable fixtures — agent_ref, executor class incl.
  the §8 edge cases, priority class, dependency edges,
  additive/corrective label, plus ambiguity fixtures whose expected
  behavior is escalation-with-no-submission — scored exact-match, 100%
  required; Layer 2 judgmental remainder — behavioral_spec quality —
  unscored, owner-reviewed in the gate evidence); 10–15 initial
  fixtures; re-run on CoS persona or roster-context change (manual rule
  at M1; joins CI later); remains a non-signed pre-gate eval.
- **Condition 5 applied (drift pass, all items):** audit-trail provenance
  split (tracker = intent, board = working intent, gateway/manager logs
  = enforcement; gateway submit-logging = build-time verification item);
  board/queue reconciliation (in-flight trigger = gateway ack, verified
  at build; on-boot/on-demand reconcile sweep; terminal
  archived-with-status states for manager-rejected/voided/TTL-failed on
  both tiers); TP board-inspection path defined (store read or CoS
  status verb, named at build); attribution header declared advisory
  (caps key on token + container identity); A+ gate re-verification
  list named (M4_MEMORY_HYDRATE semantics, entrypoint path, lifecycle
  token custody) + degraded-mode rule (Hindsight down at spawn ⇒ fail
  or logged-degraded, never silent) + the **CoS as the memory write-back
  actor** added to §6's results loop; the CoS→VM-Xb llm-proxy cross-VM
  dependency added to the §9.5 endpoint table; M1 §1 "unchanged" wording
  corrected; assertion 12's pass artifact stated (the written scoping
  decision); feature-list least-privilege and approval-integrity lines
  corrected; manifest-check milestone named in the open questions;
  WORKING-STATE header and next-action item 4 status-corrected.
- **All five third-pass conditions are applied. Design verdict: ready to
  build.** Next: the build phase opens with the `ea-` rename micro-gate
  and the file-level impact inventory, then the staged build and M1 /
  TP-V2-M1. Open questions OQ1/OQ4 remain owner calls (recommended:
  coarse 3-level priority encoding; priority field lands with M1 per
  the field+consumer rule).

## 2026-11-10 (ninth) — OQ1 and OQ4 closed; no open questions block the build

- **OQ1 CLOSED (owner):** the message-v1 `priority` encoding is the
  coarse enum `high` / `normal` / `low`. Rationale: the declarer is an
  LLM — a 1–10 scale would carry precision the judgment source doesn't
  have; three levels survive judgment, make declare-everything-high
  skew visible and auditable (the manager logs the declared value), and
  map cleanly onto RabbitMQ `x-max-priority` / Temporal priorities.
  Finer ordering stays in the CoS's own backlog sequence and submission
  timing. Out-of-range values are rejected outright by the manager.
- **OQ4 CLOSED (owner):** the `priority` field is implemented **with
  M1** — field and consumer land in the same gated change (platform §5
  rule); the `x-max-priority` queue argument is declared once, under
  the final `ea-*` name, during the rename's queue re-creation (the
  rename-before-OQ4 rule, platform §9.7, is thereby satisfied
  naturally). Deferral's "first test run touches only VM-Xa" benefit
  was already superseded by the build-start security items.
- TP assertions 2 and 3 are now **unconditional** (the former
  OQ4-conditional markings removed); the M1 gate plan has no deferred
  clauses except assertion 11 (A+-deferred, by design) and assertion 12
  (conditional-by-design, pass artifact = the written scoping
  decision).
- **No open questions block the build.** Remaining open items are
  OQ2 (desktop naming UX — cosmetic, decided at setup), OQ3 (worker
  capacity — decided by the §9.3 capacity model at build), and the
  queued/deferred topics. **The build phase may open:** `ea-` rename
  micro-gate → file-level impact inventory + endpoint table →
  build-start security items → staged build → M1 / TP-V2-M1.

## 2026-11-12 — estate reboot recovery pending; VM cleanup for V2 readiness

- **Estate state found after host reboot:** all four VMs reachable
  (.198/.224/.233/.223 ping + service endpoints OK — gateway :8080,
  hindsight :8081, registry :5000 all 200), but the reboot orphaned four
  containers: `temporal-temporal-1` + `temporal-postgres-1` **Exited
  (255)** on the execution VM (worker + topic-bridge crash-looping on
  `temporal:7233` DNS — the documented §14.8 failure pattern), and
  `hindsight-hindsight-pg-1` **Exited (255)** on the memory VM (the
  hindsight API answers 200 but runs degraded, without its pgvector
  database). Bring-up pending owner go-ahead (Temporal first per §14.8,
  then hindsight-pg; worker/bridge self-heal via restart policy).
- **VM cleanup for V2 readiness (owner directive), conservative:**
  - Execution VM (.224): removed stale images — the three
    `192.0.2.14:5000/poc/*` copies (old registry address before the
    .198 reassignment), `rabbitmq:3-management` (the compose pins
    `4-management-alpine`), `temporalio/auto-setup:latest` (compose pins
    `1.27.0`); cleared 646 old POC task logs in `/var/poc/tasks`
    (sudo — container-owned; curated evidence lives in the workstation
    `deploy/m*/evidence/` tree). Kept: registry-backed images, the local
    `poc/worker|topic-bridge|executor-stub|lifecycle` images (NOT in the
    registry catalog — required for bring-up; executor-stub stays as the
    M3 rollback default), `node:20-slim` (the running llm-proxy's base),
    all infra images in use, and `/opt/poc/{deploy,llm-proxy,secrets}`
    (the GitHub App credentials and env contracts the V2 build reuses).
  - Front-of-house (.233): 7 dangling images pruned (381.6 MB); already
    the clean V2 foundation (gateway + manager + portainer only).
  - Memory VM (.223): 1 dangling image pruned (20.9 MB); hindsight
    stack kept.
  - Registry VM (.198): removed the dead v1-era `dr-ui` registry-UI
    container and both its images (the atcol Grails app known broken
    against the v2 registry API); registry data untouched — the
    `poc/*` image repositories are the source for the `ea-` re-tag
    (rename micro-gate re-tags without rebuild, digest-equality).
  - Untouched everywhere: volumes, secrets, and the registry catalog.

## 2026-11-11 · Pre-build gap closure (owner directive: address gaps before declare-start)

- **Directive:** close every non-blocking gap so the build can start on
  instruction — write what is missing, apply tests where needed, and state
  what must be addressed on each VM before the first build step. No builds,
  no deployments, no estate modifications (standing read-only rule).
- **Done (commit f451791 + this entry):**
  1. **Go services ported ea-named** from the V1 baseline into `services/`
     (gateway, manager, lifecycle, hindsight-api, topic-bridge): all
     `POC_*`→`EA_*`, `poc-net`→`ea-net`, `poc/…` images→`ea/…`,
     `/opt/poc`→`/opt/ea`, queue `poc-tasks`→`ea-tasks`, container prefix
     `poc-`→`ea-`, labels `poc.task`/`poc.expires`/`poc.owner`→`ea.*`.
     Zero `poc` tokens remain. All five modules `go test` green.
  2. **M1 manager gated changes written and unit-tested**
     (`services/manager/m1.go` + `m1_test.go`): the OQ1 `priority` coarse
     enum (validate + pass-through, out-of-range rejected) and the
     `approval_hash` verification (SHA-256 over UTF-8 behavioral_spec,
     whitespace-exact; HashLedger enforces retry integrity across §6
     retries and mismatch-reject-and-surface, including declared-vs-
     computed on first submission). This is the §4 field+consumer gated
     change, prepared but not deployed.
  3. **schemas/message-v1.json** gained `priority` (enum high|normal|low)
     and `approval_hash` (64-hex pattern) additively — same gated change
     as the consumer per platform §5.
  4. **Contract test suite** (`deploy-v2/contract-tests/run.py`, stdlib +
     jsonschema): message-v1 (10 cases), catalog shape, spawn-env
     entrypoint guards. 14/14 green; it caught a real guard question on
     its first run (false positive resolved: `${TTL%s}` operator
     expansion and prior-assignment tracking now modeled).
  5. **Estate rename execution script staged** (`deploy-v2/rename-to-ea.sh`,
     bash -n clean, NOT executed): step 1 re-tag with digest-equality
     verification per image (hard-fail on mismatch), step 2 `ea-tasks`
     queue declared once with `x-max-priority`, step 3 baseline test path
     under ea names.
  6. **Build-start security staging** (`deploy-v2/security-buildstart/`):
     secret inventory table (where each §9.1 secret is staged while the
     vault is deferred + rotation expectations), registry TLS/basic-auth
     compose template (placeholders only), `.gitignore` gained `.env.*`
     (the `*.env` pattern did not cover `.env.registry`-style names).
  7. **Per-VM pre-build checklist** (`deploy-v2/PREBUILD-CHECKLIST.md`):
     VM-Xa, VM-Xb, memory VM, registry VM, PVE host — every item with its
     source decision; the estate half of the rename and the security
     stage land there at declare-start.
- **Decision:** the declare-start gate is the checklist's last unchecked
  box — owner instruction. Nothing in this entry was executed against the
  estate.

## 2026-11-17 — ADR-0002: two-template onboarding (VM-Xlg / VM-Xsm)

- **Context:** the owner agreed D6 (one project = one VM = one gateway =
  one CoS) is right for large projects but an annoyance for several small
  projects, and proposed two onboarding templates: VM-Xlg (the existing
  one-project-one-VM rule) and VM-Xsm (one VM hosting multiple small
  project stacks). Hermes Agent recommended formalizing the choice as an
  onboarding decision recorded in the project manifest, with the Xsm
  chassis deferred to its own milestone, and the owner chose option (b):
  record the decision + dry-run the recipe against the existing VM-Xa.
- **Decision (ADR-0002, `version 2/adr-0002-template-onboarding.md`):**
  1. **VM-Xlg** = today's rule unchanged; onboarding = the existing
     7-step checklist. VM-Xa stays the first Xlg instance and the live
     front-of-house; new clones are `vm-xlg-2`, `vm-xsm-1`, … — the
     template lives in the PVE template + recipe, not in renaming a
     running VM.
  2. **VM-Xsm** = one VM, N small project stacks, each with its own
     compose namespace (`ea-<proj>-`), gateway port, CoS container,
     queues, volumes, repo mount, Hindsight scope key. Decided shape;
     **chassis stage deliberately deferred** until the first real
     small-project onboarding.
  3. **Declaration:** `project.yaml` gains `isolation_tier: xlg | xsm`,
     written at onboarding, read by the CoS, validated by the manager
     like `repo_target` (same pattern as the priority field).
  4. **Honest coupling named:** Xsm shares resource ceilings and the
     secrets surface; never shares compose names, ports, queues,
     volumes, or scope keys; the shared exchange keeps queue-direct
     publishing per project queue.
- **Files changed:** ADR-0002 created; `RUNBOOK-V2-NEW-PROJECT.md` gained
  the template-selection section and the manifest step references
  `isolation_tier`; M1 design §10 manifest shape gains the field.
  This entry also closes review finding M9 (D6's supersession of the
  POC-era no-new-VM decision is now explicit).
- **Dry-run of the 7-step checklist against the existing VM-Xa**
  (table-top, read-only; each "create fresh" step verified as "current
  instance matches the recipe"):
  1. VM provisioned / static IP / hosts.env — ✓ (`VM_XA=192.0.2.10`).
  2. Stack deployed, digest-pinned images — ✓ (gateway :8083, manager,
     CoS :8084, `ea/*` images).
  3. Project repo + manifest — **✗ gap:** the recipe's own first project
     (ephemeral-agents-v2) has no `project.yaml` yet. Expected: the
     manifest is a manifest-milestone deliverable (M1 §10 queues it after
     M1), but the recipe reads as if it exists at onboarding. Fix: the
     runbook step 3 should state the manifest is written when the
     manifest-check milestone lands, not assumed at onboarding.
  4. CoS profile provisioned — ✓ (`cos` profile, model pinned, key staged).
  5. Desktop registry entry — ✓ (`ea-cos`, session-token auth).
  6. Smoke — **pending:** TP-V2-M1 is the milestone this smoke belongs to.
  7. Record — ✓ (this entry).
- **Verdict:** the Xlg recipe matches reality except step 3's manifest
  timing; the two gaps are documentation, not estate work. The Xsm
  chassis milestone is queued behind the first real small-project
  onboarding.

## 2026-11-17 — Book Special-3: connecting the Desktop to a project

- **Gap closed:** the textbook had no plain-language procedure for the
  desktop↔agent-machine connection (the 2026-11-08 textbook-gap finding);
  the operator steps existed only in `RUNBOOK-V2-BUILD.md` stage S7.
- **Change:** `version 2/book/special-3-connecting-your-desktop.md` — the
  one-time wiring in plain language: what the CoS backend is (distinct
  from the pipeline gateway :8083), the seven desktop steps, the session
  token as the Desktop's only credential (link-security rule), the
  test semantics, the three failure modes, and the reconnect-after-reboot
  property (TP-V2-M1 assertion 12). Book README Part III updated.
  Commit c6f0842.

## 2026-11-18 — Second-Edition reorganization: repo-wide V1-reference sweep (ADR-0002 follow-on)

- **Decision (owner):** the Second-Edition rule is formalized — this repo is
  a standalone Second Edition; version 1 (the POC) will be archived and
  unavailable, so no references or pointers to it may remain anywhere in the
  repo. This is a follow-on to ADR-0002 (template onboarding): the
  coexistence rules stay live on the estate, but the documentation no longer
  names version 1 — live coexistence identifiers (the first organization's
  `poc-*` containers, `poc-net`, `POC_*` env vars, `/opt/poc` paths, the
  shared `agent.tasks` exchange) keep their real names and are attributed to
  the first organization / the neighboring stack on the estate.
- **Passes 1–3 executed:**
  - Pass 1 (book): `version 2/book/` made fully self-contained; root `book/`
    removed; V1 references rewritten as V2 fact.
  - Pass 2 (deploy): deploy layer consolidated into `deploy-v2/`; the
    V1-baseline `deploy/` tree deleted; all path references fixed.
  - Pass 3 (sweep, this entry): repo-wide grep for `V1|version 1|first
    edition|version 1/|book/ch|poc/|/opt/poc` across md/sh/py/go/yaml/json;
    every hit categorized and resolved — (a) contract identifiers kept
    (`message-v1` schema name; M2 gate test-case names V1–V5; "DRAFT v1"
    document-revision labels); (b) live coexistence identifiers kept and
    re-attributed to the first organization; (c) dated history left as dated
    history (this log's dated entries, WORKING-STATE.md dated updates,
    deploy-v2/m*/decision-log.md, evidence dirs); (d) everything else
    rewritten as V2 fact — design docs, runbooks, install scripts, compose
    comments, Go comments, README.
- **Standing rule superseded:** the rule that the version-1 record is always
  cited by pinned commit hash is retired. Version 1 references are being
  eliminated from the repo entirely; the repo's own record (design docs,
  book, deploy layer, this log) is the provenance.
- **Rationale (archive-impending):** version 1 will be archived and
  unavailable. Any reference to it — hash citations, `version 1/` path
  pointers, "carried from V1" phrasing — would become a dangling pointer the
  moment the archive lands. Every V1-derived rule/lesson is restated as this
  build's own statement of fact so the record is self-contained.
- **Verification:** final grep clean except the categorized exceptions above;
  README rewritten as the standalone project's front door (no V1 references,
  no "successor to" framing); WORKING-STATE.md carries a matching dated
  update. No commit made (owner commits).

## 2026-11-18 — Newcomer pre-install checklist

- **Context:** the owner asked whether a newcomer has a checklist for
  gathering everything needed before installation. The inputs existed
  (runbook §1, secret-staging map, PREBUILD-CHECKLIST, book ch14) but were
  split across artifacts with no standalone "collect first" worksheet.
- **Decision:** one standalone artifact, `deploy-v2/INSTALL-INPUTS-CHECKLIST.md`
  — accounts/access (GitHub org, gh login, App + installs), network/machines
  (PVE host, 4 static IPs, name-resolution choice, poc SSH user, firewall
  plan), repos and keys (roster, llm-wiki, demo/target repo, model key via
  llm-proxy only, optional embedding key), secrets the install mints (not
  brought), workstation tooling, configuration values (TTL, concurrency cap,
  GC policy, ADR-0002 template choice), and stop conditions before stage 0.
  Cross-referenced from the README's Getting-started section as the first
  step.

## 2026-11-18 — Machine-readable install inputs (inputs.yaml + renderer)

- **Context:** the owner asked for a single file a newcomer completes and
  "uploads" so the system configures itself from it, complementing the
  INSTALL-INPUTS-CHECKLIST.
- **Decision:** one annotated template `deploy-v2/inputs.yaml.example`
  (gitignored once copied to `inputs.yaml`) holding every estate input:
  name-resolution choice, the 4 machines (role/name/IP/VMID), SSH user +
  key path, GitHub org/App id/repos (roster, wiki, demo), model provider +
  default + key path, optional embedding block, config values (TTL,
  concurrency, registry GC, isolation tier per ADR-0002), and host ports.
  **Secrets are referenced BY PATH only, never by value** — the
  de-identification rule is enforced by the renderer, which refuses any
  secret-shaped literal (ghp_/sk-/private-key blocks/Bearer tokens).
- **Renderer** `deploy-v2/render-inputs.py` (+ `inputs.schema.json`):
  `--check` validates against the JSON schema (fallback semantic checks),
  verifies referenced files exist, and runs the secret guard;
  `--render` writes `deploy-v2/m0/hosts.env` (the install scripts' single
  source of truth for names/IPs/VMIDs — the inventory-first rule, now
  generated rather than hand-edited) and prints the per-stage staging plan.
- **Tested by execution:** example passes --check except the two
  intentional missing-key paths; happy-path --render produces the hosts.env
  block; an injected `ghp_` token is correctly rejected (exit 1) — a bug
  found during testing (de-identification checks were skipped when
  jsonschema was present) was root-caused and fixed.
- **Scope note:** this is estate-level *install-time* input, distinct from
  the per-project `project.yaml` manifest (M1 §10) and from the reset
  model-specification topic; if the estate-configuration discussion
  restarts, this file is its natural anchor.

## 2026-11-18 — Agent-executed install: the ea-install skill + book Special 4

- **Context:** the owner asked whether the Desktop user could run the
  full build with a prompt that reads inputs.yaml and the required files.
  Design discussion concluded: the prompt is the trigger; a skill is the
  procedure — a bare prompt would be per-session improvisation over a
  7-stage runbook.
- **Decision:** an agent-execution layer over the runbook, as the
  `ea-install` skill (repo copy: `deploy-v2/skills/ea-install/SKILL.md`,
  installed by copying to the workstation agent's `~/.hermes/skills/`).
  Hard rules: refuse remote/CoS sessions; never read secret values (paths
  only); never skip a stage or gate; stop at every gate and report
  (unattended mode only on explicit owner grant); one root-cause fix per
  failed gate then surface; evidence stays in deploy-v2/mN/evidence/.
  The runbook remains the single source of truth — the skill is the
  agent-execution layer over it, not a replacement.
- **Book:** `version 2/book/special-4-driving-the-install.md` — the
  plain-language walkthrough (when / where / how, setup, a build day,
  what the agent will never do, the honest boundary). Cross-referenced
  from the book README Part III, the README Getting-started section,
  and INSTALL-INPUTS-CHECKLIST.md.
- **Boundaries:** the skill executes commands; the owner still supplies
  inputs, approves at every gate, makes the Desktop connection, and
  signs the TPs.

## 2026-11-19 — Container engine choice (docker | podman)

- **Decision:** the estate's install inputs gain `config.engine`
  (`docker` | `podman`, default `docker`). `docker` keeps today's estate
  unchanged.
- **Phase 1 scope:** when `engine=podman`, the EXECUTION VM only (vm-xb,
  the "execution" role machine) runs ROOTLESS Podman — podman +
  podman-compose installed and run as the `poc` user (never root), with
  subuid/subgid ranges, unprivileged-userns kernel settings and loginctl
  linger. Every other VM (front-of-house, memory, registry) stays Docker.
- **Rationale:** rootless Podman eliminates the worst failure mode — a
  container escape reaching the root Docker daemon that owns the
  execution VM. All vm-xb ports (5672, 7233, 8080, 15672) are >1024, so
  rootless works without root.
- **Plumbing:** `render-inputs.py` writes `ENGINE=<docker|podman>` into
  `hosts.env` (the scripts' single source of truth); every stage script
  that runs docker/compose on vm-xb branches through `xb_engine()` and
  the lifecycle's docker.sock mount is rewritten to the poc user's
  rootless podman.sock (Docker-compatible API) in podman mode.
- **Book reference:** ch14 (operator chapter) — the container-escape
  hardening rung.

| D-offboard | **Project retirement procedure** (owner, 2026-11-22): a finished project is cleaned so the estate serves the next project without a full redeploy. Two paths: **A — CoS reset** (same repo/topology: drain in-flight work, compose down the front-of-house, clear `/opt/ea/cos/state` + `/opt/ea/repos`, remint the session token, fresh Desktop connection, clear the old Hindsight scope rows); **B — estate reclone** (different repo: Path A's steps 1–2, verify the repo archive is fully pushed, reclone the four VMs from `vm-xlg-built`/`ubuntu-24-ea-base`, re-mint everything, gates as acceptance, register the new project). The re-mint rule is absolute: a credential minted for project N never authenticates project N+1. Seven state pockets must be emptied in both paths (in-flight work, CoS state volumes, minted credentials, App installation, Desktop connection, tracker, Hindsight scope). | 2026-11-22 | Owner directive: the full clean/renew process must be in the textbook so a newcomer reuses as much of the system as possible without redeploying every piece. Book ch16 §16.6 + `deploy-v2/RUNBOOK-V2-OFFBOARD.md`. Honest note: no offboard automation yet — checklist only; built template not yet frozen (freeze = prerequisite for cheap Path B). |

| D-APlus-egress | **Executor egress allow-list** (executed 2026-11-24, ADR-0003 H1a): static egress policy for the `ea-net` bridge enforced in Docker's `DOCKER-USER` chain on the execution VM — allow intra-`ea-net`, registry :5000, Hindsight :8082, llm-proxy :9999 (host-IP rule), internet TCP 80/443; everything else from the bridge subnet drops. Implemented as idempotent script `/usr/local/bin/ea-egress-firewall.sh` + systemd unit (`ea-egress-firewall.service`, after docker). TP-H1a all-PASS (11 assertions) with evidence in `deploy-v2/h1/evidence/` + `deploy-v2/h1/tp-h1a-results.md`. Side finding: llm-proxy's standalone container had been lost at reboot (no compose/unit anywhere) — recreated from repo-staged source; ledger follow-up to give it a deploy-tree home. | 2026-11-24 | ADR-0003 H1a (post-publication architecture audit P1: no egress filtering). Closes the network half of audit Law 6's rung-A gap; engine half (rootless Podman, H1b) remains planned. |

| D-APlus-egress (addendum) | **Re-verification tightened the policy** (2026-11-24): the second gate run caught container→own-host :22 OPEN (container→host-IP traverses ufw INPUT, which allowed ssh from Anywhere) — closed with `ufw insert 1 deny proto tcp from 172.18.0.0/16 to any port 22`. Re-run: 12/12 PASS incl. live e2e `fb913c37`. Standing rule recorded: host INPUT rules must never use source-less allows for services reachable from the bridge. | 2026-11-24 | Owner-requested re-verification of the executed P1 fix. |

| D-mem-governance | **Memory-injection governance** (executed 2026-11-24, ADR-0003 H2): hydrated memory is untrusted data — the executor entrypoint emits `/memory/read` results inside explicit `BEGIN/END UNTRUSTED MEMORY` markers with per-entry provenance (`task_id`, `agent_ref`, server-stamped `created`); the CoS AGENTS.md gains rules 9–11 (untrusted-data rule, 90-day staleness re-validation, load-bearing memory is CoS-written only); platform design §2 amended. TP-H2 all-PASS incl. a canary injection test running the real entrypoint against a poisoned memory entry. CoS rules deployed live (container restarted, :8084 healthy). Executor image rebuild deferred to the H1b session (hydration currently inactive in the live executor env, so the unguarded path is dormant). | 2026-11-24 | ADR-0003 H2 (post-publication architecture audit P1: no provenance/trust marking, no staleness policy, self-referential write loop). |

| D-eval-ci | **Continuous evaluation** (executed 2026-11-24, ADR-0003 H3): the judgment corpus is now a CI gate — `.github/workflows/judgment-corpus.yml` runs the 13-fixture self-check (0 errors required) on any PR/push touching the CoS profile, the corpus, the executor entrypoint, or the m5 compose; `ci-roster-index.json` is the generated 11-ref roster subset that keeps the gate self-contained (regenerate it from the live roster whenever fixtures gain refs). Layer-2 judgmental review + monthly trajectory sampling are owned by `deploy-v2/RUNBOOK-V2-EVAL-CADENCE.md` with the sampler at `deploy-v2/h3/trajectory-sample.sh`. TP-H3: positive (corpus green) and negative (injected bad-enum + nonexistent-ref fixture correctly fails with named error) both PASS; sampler live-verified against the real log volume. | 2026-11-24 | ADR-0003 H3 (post-publication architecture audit P1: manual episodic corpus, unowned Layer-2 cadence, no trajectory review). |

| D-APlus-podman | **Rootless Podman migration + PidsLimit compat fix** (executed 2026-11-25, ADR-0003 H1b): the execution VM's executor path now runs rootless Podman (compose socket mount rewritten to the poc user's podman.sock, spawn via the docker-compat API, pinned egress network `pasta:-o,192.0.2.15`). Migration surfaced a real podman-compat bug: the Docker CLI always sends an explicit `HostConfig.PidsLimit: 0`, which podman's compat layer maps to cgroup `pids.max=1` — the executor could run exactly one process, bash hit endless `fork: Resource temporarily unavailable`, and every spawn died exit-254 in ~16 s with an empty artifact log. Fix: lifecycle spawn now emits an explicit `--pids-limit` (default 512, env `EA_PIDS_LIMIT`) — which also makes the pids budget a pinned safety property instead of a silent API accident. Verified live: e2e `af4489c5` gateway→manager→queue→executor→report `status: success`, exit-0, zero survivors. Evidence: `deploy-v2/h1/evidence/e2e-report-podman.json` + `podman-reap-evidence.txt`. | 2026-11-25 | ADR-0003 H1b (audit Law 6 rung-A engine half: root daemon exposure). Podman 5.7.0 compat quirk discovered by bisection: compat create without the PidsLimit field -> 2048; with the field at 0 -> 1. |

## 2026-11-25 — ADR-0004: simplified deployment — shared spine + paired project VMs

- **Decision (owner, this session):** deployment is refactored from the
  milestone-staged m0–m5 install chain into role-shaped, independently
  installable and independently testable components. Full record:
  `version 2/adr-0004-simplified-deployment.md` (ACCEPTED).
- **D-shared-spine:** three shared services on their OWN VMs serving all
  pairs — Infisical (vault), hindsight (memory), docker registry. First
  deployment = 5 VMs (infisical, hindsight, registry, VM-Xa, VM-Xb).
- **D-secret-vault LANDS:** self-hosted Infisical (CE, on-prem, LAN-only;
  Cloud rejected as a de-identification break) becomes the secrets source
  of truth; runtime `.env` files become derived artifacts of vault reads
  (0600, untracked); compose `${VAR}` interpolation contract unchanged.
  Exception: Infisical's own bootstrap credentials stay locally staged.
- **D-deploy-roles:** `deploy-v2/shared/{infisical,hindsight,registry}/install.sh`
  + `deploy-v2/project/{xa,xb}/install.sh` + `deploy-v2/deploy.sh`
  orchestrator (`--only`, `--project`), each idempotent with its own smoke
  suite; m0–m5 scripts retire to gate/evidence harnesses. Kills the
  ledger-24 order-sensitivity class.
- **D6-REV:** one project = one (VM-Xa, VM-Xb) pair; an Xb MAY serve
  multiple Xa's, but the standard configuration is the pair (owner: load/
  latency rationale; single-large-project design preserved). N+1
  onboarding = one new pair, shared spine untouched.
- **D-deploy-gates:** light smoke suite per component on every deployment;
  the pair's acceptance always includes one end-to-end
  (gateway→manager→queue→executor→report); full TP batteries remain for
  changes to the system itself.
- **Engine carried:** rootless Podman on the execution VM via the
  `xb_engine()` pattern (ADR-0003 H1b result).
- **NOT a version tree:** the wave stays inside the standalone repo per
  the Second-Edition rule — ADR-0003 pattern, deploy-v2 subtrees, book
  revisions of ch14/ch16 at P6. No `version 2.5/` tree.
- **Build plan:** P0 this record → P1 Infisical VM (TP-P1) → P2 shared
  hindsight/registry refits (TP-P2) → P3 project xa/xb role scripts,
  idempotency-verified on the LIVE pair (TP-P3) → P4 orchestrator (TP-P4)
  → P5 first clean 5-VM deployment, wall-clock recorded, target < 1 h
  (TP-P5) → P6 N+1 onboarding + book ch14/ch16 revisions (TP-P6).
- **Status:** ADR written but UNCOMMITTED (owner to call commit/push;
  ADR-0003 remains untracked pending its own go).

## 2026-11-29 — Project template + upload-incorporate path (plan recorded)

- **Decision (owner, this session):** the repo gains a clean project
  scaffold for adopters plus the defined route by which their material
  becomes project data. Full record and build plan:
  `version 2/V2-project-template-design.md` (PLANNED, committed this day).
- **D-template-scaffold:** ship `project-template/` — a fill-in project
  workspace (project.yaml manifest, decision log, WORKING-STATE, issue
  ledger, standards/, adr/, tests/, reports/, src/, docs/) with plain-language
  per-folder READMEs; adopters start their project from it, not from the
  platform's own tree.
- **D-init-script:** `deploy-v2/init-project.sh` stamps the scaffold into a
  new repo (declared-configuration pattern, same as inputs.yaml + renderer).
- **D-incorporation-path:** uploaded material enters the project ONLY via
  desktop upload → CoS → classification per a fixed routing table →
  owner-confirmed commit → project repo push. The desktop stays stateless —
  it is a courier, never a filing cabinet; the project repo is the single
  source of truth (D4).
- **D-incorporation-routing:** standards → standards/, decisions → adr/
  (draft ADRs), tests → tests/, agent files → the agent source repo,
  knowledge → the knowledge source repo, code → src/ or the declared code
  repo. Ambiguous uploads get one clarifying question; credential-shaped
  content is refused and routed to the vault channel; amendments supersede,
  never overwrite.
- **D-template-not-platform-tree:** the project repo holds only the
  scaffold; the platform deploys from this repo per the role-script model.
- **Open:** OQ-T1 (roster as separate adopter repo vs agents/ folder —
  separate repo proposed), OQ-T2 (reports mirrored vs pointer convention —
  pointers proposed). Build plan P1–P5 with a TP-TEMPLATE gate in the design
  doc; build not started.

## 2026-11-29 — Domain-neutral scaffold revision (same-day addendum)

- **Trigger (owner):** the system serves legal, business-analysis, coding,
  and research projects — the first scaffold draft was coding-shaped
  (top-level `src/`, `tests/`).
- **Decision:** the scaffold fixes the universal lifecycle — intent →
  requirements → specifications → work → verification → deliverables — and
  makes ONLY the deliverable layout a declared per-project choice via
  `project_type` in `project.yaml` (code | legal | business | research |
  custom).
- **D-requirements-layer (added):** `requirements/` with `business/` (BA
  agents' Business Requirements Documentation, any domain),
  `behavioral/` (Behavioral Specifications — verifiable contracts and
  acceptance criteria per feature/case/study), and `traceability.md`
  (business requirement → behavioral spec → work packages → verification
  evidence → deliverable). Work packages' existing `behavioral_spec` field
  references these specs regardless of domain.
- **D-verification-layer (added):** `tests/` generalizes to
  `verification/` (tests/ for code, compliance/ for legal/business
  met-not-met evidence, review/ for research/QA evidence).
- **D-deliverables-declared (added):** top-level `src/` removed;
  `deliverables/` layout declared by project_type (code → src/…; legal →
  filings/, opinions/, correspondence/; business → analyses/, models/;
  research → data/, findings/, publications/).
- **Routing table updated:** requirements → `requirements/`, verification
  material → `verification/`, finished work → `deliverables/<declared>`.
  Agent-produced output follows the same table — the CoS incorporates, agents
  never write directly.
- Full revised scaffold in `version 2/V2-project-template-design.md` §4
  (committed with this entry).

## 2026-12-01 — The user manual: a standalone deliverable for the non-technical end user

- **Trigger (owner):** the technical book serves the installer/operator;
  the system's end users — non-technical — had no document of their own.
  The owner specified generalized scenarios (business analyst, business
  manager building project requirements, legal counsel, researcher, and
  further non-technical personas) as illustrations of flexibility, not
  per-use-case how-tos.
- **Decision (owner):** the manual is its OWN book — not chapters or
  specials interwoven into the technical book — in its own folder
  `version 2/user-manual/`, a sibling of `book/`. Markdown only until
  the owner has read, reviewed, and approved the content; rendering
  (PDF/DOCX) comes after approval.
- **Delivered (same day, owner-approved):** README + 7 chapters —
  welcome; getting started; how work happens (ask → plan → review in
  the plan of record → approve → workers → report); asking for what you
  want; five scenario narratives; staying in charge; when something
  feels off. All guarantees are grounded in the design record
  (desk-never-door, ask-before-submit, version-pinned approval,
  report-closes-work, desktop statelessness, library-as-source-of-truth)
  translated to user-level language with zero infrastructure exposure.
- **D-user-manual-versioning:** the manual carries its own version line,
  independent of the repo's other records. **v0.9** = markdown content
  approved by the owner (2026-12-01). **v1.0** gates on the owner
  creating and inserting the manual's images, then reviewing the
  illustrated result. No rendered edition exists at v0.9.
- **Companion-record updates:** WORKING-STATE twenty-sixth update
  records the deliverable; the status header in
  `user-manual/README.md` carries the version and its gate.

## 2026-12-02 — Simplified-deployment workflow built VM-free (owner directive)

- **Trigger (owner):** the deployment workflow was specified (initial
  validation: shared spine → first project pair → full system-test suite →
  test-project teardown; subsequent projects: a dedicated .sh per VM pair
  deploying without the full suite, comm-check only). Inspection found the
  workflow designed in ADR-0004 but NOT built. The estate router is failing
  IP assignment (replacement purchased), so **no new VMs and no teardown**
  until it is fixed — everything buildable VM-free was built now, and
  read-only checks ran against the existing VMs.
- **Decision (owner):** GitHub is the Git/tracker integration for the
  validation run (ADO/Jira remain designed swap-ins via ADR-0001; not built).
- **Built (this entry, no VM contact):**
  - `deploy-v2/shared/infisical/` — vault component (compose + TLS + LAN-only
    UFW + per-project scopes + smoke suite; bootstrap-credential exception
    enforced structurally; exit 42 bootstrap handoff on first run).
  - `deploy-v2/shared/hindsight/` + `deploy-v2/shared/registry/` — the m4 and
    S1 stacks refit to the shared-role shape (final-era state, vault-first
    credentials with warned staged fallback, smoke suites per ADR-0004 §4).
  - `deploy-v2/project/{xa,xb}/` — pair role scripts emitting FINAL-era state
    in one pass (executor default, podman pasta alias, H2 wrapper assertion,
    egress firewall service, per-project `ea-<name>-*` naming, OQ4
    probe-then-declare), smoke suites including the coded end-to-end
    acceptance (`--skip-e2e` defers execution to validation time).
  - `deploy-v2/deploy.sh` — orchestrator (dependency order, `--only`,
    `--project`, `--emit-script`, `--check-only`, verdict table).
  - `deploy-v2/comm-check.sh` — the communication check: shared spine, pair
    reachability, pair↔spine paths, gateway, broker queue + consumer,
    `git ls-remote` (GitHub). No work execution.
  - `deploy-v2/teardown-project.sh` — project removal per the
    single-project rule (drain → down → vault scope delete → scope retired →
    opt-in `--destroy-vms`/`--purge-volumes` → evidence).
  - `deploy-v2/render-inputs.py` — `vault` machine role + `projects:` section
    (schema extended); renders per-project `project/hosts.env.<name>` and the
    active `project/hosts.env`.
- **Verified statically:** `bash -n` on all nine scripts; schema + renderer
  `--check` exit 0; de-identification grep clean (RFC 5737 only in tracked
  files); `deploy.sh --check-only` all OK; `--emit-script` wrapper generated
  and syntax-checked.
- **Validated live (read-only):** `comm-check.sh` ran against the existing
  estate — 9 PASS / 3 FAIL, every FAIL a true condition (vault not yet
  deployed; vm-xb execution stack down — zero docker containers, podman
  socket inactive, the known reboot-orphan class; restart pending owner call).
  vm-xa trio Up 5 days + gateway 200; hindsight 8082 200; registry TLS 401;
  all four VMs reach the router gateway. vm-xb's `.250` pasta alias confirmed
  — Infisical at `.210` stands.
- **Placeholder correction:** vm-vault is `192.0.2.16` per
  IP-PLACEHOLDER-MAPPING.md (a draft used `.14`, the earlier-registry row).
- **Not yet done (gated on the router):** P1–P6 execution — live smoke
  suites, the full system-test suite, teardown execution, the first clean
  5-VM deployment, N+1 onboarding.

## 2026-12-03 — ADR-0005 operational resilience: self-healing estates (built VM-free)

- **Trigger (owner):** for company deployments running many project pairs,
  reboots/VM crashes must not depend on a human remembering a runbook —
  preventative, built-in self-healing is required. The V2 record already
  proves the data half (durable queues, ephemeral executors, reaper); the
  bring-up half failed three times in operation (11-11 hindsight-pg orphan
  ~38 h; 11-12 temporal orphaned by `restart: no`; 12-03 broker missing from
  the restart path + temporal/postgres cold-start race). Every prior fix was
  procedural; this ADR makes them mechanical.
- **ADR-0005 ACCEPTED (owner):** D-self-heal-boot (boot-time bring-up unit
  wrapping the proven converged restart scripts), D-healthchecks (every
  long-running service probed; `restart: unless-stopped` mandatory),
  D-watchdog (5-min per-VM probe → one self-heal attempt → degrade marker +
  escalation), D-pair-crash-domain (per-pair boot units/watchdogs/resource
  caps — one pair's crash invisible to others; noisy-neighbor caps),
  D-spine-degradation (shared-spine failure = DEGRADED not DEAD, per-service
  semantics recorded), D-reboot-gates (REBOOT-DRILL and N-PAIR-REBOOT added
  as standing TP cases — the 12-03 broker gap is exactly what the drill
  catches).
- **Built (VM-free):** `deploy-v2/resilience/` (install-selfheal.sh with
  --check-only/--uninstall, systemd unit templates validated with
  systemd-analyze, ea-bringup.sh, ea-watchdog.sh — probe/self-heal/marker/
  RECOVERED semantics live-tested, cron fallback for systemd-less hosts,
  README with the degradation table + drill procedures, GATES.md with the
  WP-R1/WP-R2 case definitions); `RUNBOOK-V2-INCIDENT.md` (role-keyed
  triage: symptom → first command → verify → escalate); compose amendments
  across m0/m1/m2 + shared/infisical + project/xb (restart policies,
  healthchecks incl. bash-TCP fallbacks for curl-less images, per-service
  pids/memory/CPU caps env-overridable) — heredoc composes inside the
  hindsight/registry install scripts amended in place (they have no
  standalone compose.yaml); book ch14 §14.8 rewritten ("reboots are
  non-events", incidents kept as ledger lessons), ch16 §16.7 N-pair
  operations added, user manual ch7 degradation section added.
- **Verified:** bash -n ×3 (+ amended install scripts), yaml.safe_load ×7
  composes, systemd-analyze on rendered units, --check-only for all 5 roles,
  marker-path + engine-rule alignment fixes applied (GATES + runbook aligned
  to `/var/lib/ea-watchdog/degraded-<role>`; runbook carries the rootless
  podman login-shell engine rule). Marker path discrepancy between two
  subagent deliverables caught in verification and aligned.
- **Router-gated (R3/R4):** live boot-unit install + REBOOT-DRILL per VM +
  N-PAIR-REBOOT drill; these close before ADR-0004 P5 (the waves converge on
  the clean 5-VM deployment).

## 2026-12-03 (second) — D-diagnostic-tiers: desktop-runnable estate diagnostics

- **Trigger (owner):** when things go badly wrong the diagnostic must be
  runnable from the user's Hermes Desktop — including when VM-Xa itself is
  down (the CoS is unreachable precisely when Tier B is needed). Constraint
  honored: the desktop stays stateless and holds no estate secrets.
- **Decision (ADR-0005 addendum, owner): D-diagnostic-tiers.** Tier A —
  `ea-reachcheck.sh` (workstation-local, ZERO credentials: ping/ARP + TCP +
  /healthz classification per VM, router-vs-VM-vs-service verdict) answers
  "which link is broken" and works precisely when VM-Xa is down. Tier B —
  `ea-diagnostics.sh --full` via the CoS skill (`deploy-v2/skills/
  ea-diagnostics/`): the full estate sweep (services + healthchecks +
  restart counts, watchdog markers, queue family + temporal in-container,
  substrate, connectivity). Tier C — `--self-report` on any reachable VM
  via operator-authorized ssh (read-only). Diagnostics NEVER mutate;
  remediation stays in the watchdog/runbook lane; reports name the
  runbook section that applies.
- **Built + verified:** both scripts bash -n clean and LIVE-VALIDATED
  read-only against the estate: Tier A correctly classifies all 5 VMs
  (xa reachable incl. CoS 302-to-login, xb reachable, hindsight partial —
  legacy 8081 dead / live 8082 fine, registry alive via TLS-fallback
  404-on-/healthz, vault on-link-but-down = Infisical not yet deployed);
  Tier C on vm-xb reports the truthful state (work pipeline PASS, temporal
  answered in-container, bridge/worker restart counters noted as historical
  via two-sample check, watchdog not yet installed = R3).
- **Live-validation defects found and fixed** (the value of running it for
  real): `add_ev` appended `$2` while callers pass `$1` — evidence was
  silently dropped; 401/302/404 misclassified as app-failing (auth and
  redirects are alive); plain-HTTP probe against the TLS registry read 000/400
  (https fallback added); `add_ev`/`BASH_SOURCE` unbound under `bash -s`;
  engine autodetect now self-corrects docker→rootless podman; DLQ consumer
  requirement removed (depth is the DLQ signal, consumers are not expected
  by design); temporal probe moved in-container (:7233 is ea-net-internal —
  a host-side CLI failure was a false alarm); restart-looping now requires a
  RISING count (cumulative counts are history, not an active fault);
  `ea-stack.service` not-installed reads as PASS with the R3 note.
- **Docs:** RUNBOOK-V2-INCIDENT §6 (VM-Xa down: what is/isn't lost + tier
  flow); user manual ch7 "If the Chief of Staff itself is unreachable";
  resilience README tiers index. Rendered hosts.env now carries VM_VAULT
  (the local inputs.yaml vault address is the real LAN one; tracked files
  keep RFC 5737).

## 2026-12-03 (third) — diagnostics persistence + spine coverage; ADR-0006 image lifecycle DRAFTED

- **Owner directive:** diagnostics must cover the shared-spine VMs and
  persist a paper trail; all operational discussion points land in the book
  and manual; the image-refresh gap (executor images are pinned snapshots —
  ea/hermes-ephemeral bundles Hermes v0.23.0, ea/claude-coder pins
  CLAUDE_CODE_VERSION=2.1.318, and no procedure exists to produce a new tag)
  must be addressed.
- **Diagnostics hardened (live-validated on the spine):** role-specific
  sweeps added (registry GC-cron presence; hindsight dual-port healthz —
  shared-era 8081 + coexistence-era 8082, pass-on-either; vault
  /api/healthz); docker sudo fallback in engine autodetect (hindsight's
  engine is root-owned, no group access for the ssh user); every run now
  persists a timestamped report (default /var/lib/ea-diagnostics on the VM,
  --out override; EA_NO_SAVE=1 disables). deploy-v2/diagnostics/ created
  (runtime reports gitignored, deliberate evidence commits per the evidence
  convention); the ea-diagnostics skill now instructs Tier B to point --out
  into the repo's diagnostics dir. Live spine validation: vm-hindsight
  self-report truthful (services green via the sudo fallback, dual-port
  healthz PASS, persistence saved).
- **ADR-0006 DRAFTED (owner review pending): image lifecycle.** Proposals:
  D-img-versioning (immutable MAJOR.MINOR.PATCH tags, digest evidence),
  D-img-refresh (refresh.sh — cache-bust per ledger 17, trivy, gate-before-
  push), D-img-rollout (per-pair, one at a time, instant rollback),
  D-img-cadence (event-driven: security/capability/floor — no calendar),
  D-img-nonexec (platform images follow repo code changes, not refresh
  cadence), D-img-gate (REFRESH-DRILL standing case). Build I1–I2 VM-free;
  I3 live drill after the R3 reboot drill. Open: OQ-I1 tag scheme,
  OQ-I2 refresh authorization.
- **Registry verification recorded (owner question):** the initial-deploy
  teardown CANNOT remove the executor images — teardown touches no registry
  artifacts; the no-pull rule requires the pinned images for every
  subsequent pair. Live catalog: 11 ea/* repos incl. ea/hermes-ephemeral:1.0.0
  and ea/claude-coder:1.0.0. Caveat recorded: the workstation's local
  .env.registry password is stale vs the live registry (401 from the
  workstation; the registry VM's staged 0600 copy works) — re-sync at next
  registry interaction, or let vault-first (ADR-0004) obsolete it.

## 2026-12-03 (fourth) — ADR-0006 ACCEPTED and built (I1+I2, VM-free)

- **Owner decisions:** ADR-0006 ACCEPTED with D-img-check-cron added at
  acceptance (24h upstream probe, notify-only — the check is automatic, the
  adopt is gated). OQ-I1: plain MAJOR.MINOR.PATCH image tags, bundled
  upstream versions recorded in labels + evidence. OQ-I2: agent-proposed
  refresh with owner approval; PATCH-level bumps standing-approved; MINOR/
  MAJOR explicit.
- **Built:**
  - `deploy-v2/images/ea-img-check.sh` — the 24h probe: Hermes latest via
    the GitHub releases API (the official installer installs from the
    NousResearch/hermes-agent repo and tracks releases — an installer-script
    VERSION grep was tried first and correctly degraded, the installer
    carries no version declaration), Claude Code via the npm registry
    dist-tags. Compares against `deploy-v2/images/versions.env`; on drift
    emits REFRESH-AVAILABLE (logger + marker for the watchdog/dashboard
    channel); probe-degraded (UNKNOWN) is reported, never a false alarm.
  - `deploy-v2/images/refresh.sh` — the only path to a new tag: cache-bust
    build (ledger 17), trivy, gate-before-push on ONE pair (pair smoke +
    E2E; failure leaves the registry untouched), push, versions.env update,
    rollback = the previous tag. Authorization gate per OQ-I2.
  - `deploy-v2/images/versions.env` — the tracked canonical pins, seeded
    with the initial deploy's recorded baseline (hermes 0.23.0,
    claude-code 2.1.318, both tags 1.0.0).
  - README with the cron install line; REFRESH-DRILL case (WP-I1) added to
    the gate battery in resilience/GATES.md.
- **The probe is live and already truthful:** first run reports
  REFRESH-AVAILABLE — hermes recorded 0.23.0 → upstream v0.23.6;
  claude-code recorded 2.1.318 → upstream 2.1.335. Two real refresh
  candidates queued for the post-router validation window (the refresh run
  itself is I3, gated on estate access).
- **Acceptance-record finding:** the hermes executor Dockerfile's installer
  default is LATEST-at-build (unpinned) — the same tag built months apart
  can carry different Hermes code. The fix is mandated in the ADR (pin the
  installer revision at build time or capture+assert the installed version);
  refresh.sh always pins. The role-script default inherits the pin from
  versions.env at the next build-host pass.
- **I3 (REFRESH-DRILL live)** waits for estate access (post-router); the
  two pending upstream refreshes make it the natural first drill.

## 2026-12-03 (fifth) — ADR-0007 ACCEPTED and built (O1–O3, VM-free)

- **Owner directive:** circle-back on teardown of the initial set and the
  build-out of project pairs 2, 3, 4… — each must start from a clean,
  separate environment meeting the FULL agent-system requirements, and the
  **project Git repository structure** is the core of that requirement
  (owner-prompted: a repo without the manifest/behavioral-spec/verification
  layers cannot accept agent work). Second exposure: the technical operator
  was implicitly assumed to be the owner.
- **ADR-0007 ACCEPTED:** D-scaffold (the stamped repo structure per the
  committed template design §4), D-scaffold-validate (validated against the
  MANAGER's actual manifest rules, not a shape copy), D-init
  (init-project.sh), D-onboard (onboard-project.sh one-command flow, comm-
  check only for projects 2+), D-clean-slate (mechanical zero-carryover TP
  case), D-onboard-hitl (explicit AUTOMATED/HITL boundary: CoS proposes the
  onboarding as work packages, owner approves — desk-never-door; HITL points
  = declaration, plan approval, GitHub App install, Desktop paste),
  D-operator + D-operator-docs (two trust tiers: operator build-host +
  operator Desktop driving the skills from the operator's clone vs end-user
  stateless Desktop + session token; book Special 5 + de-personalization).
- **Built:**
  - `project-template/` (23 files) + `validate-scaffold.py` (manager-rule
    validator; --self-test stamps and validates a temp copy) +
    `deploy-v2/init-project.sh` (stamp, placeholder substitution, validate,
    optional git init, --check-only, refuses non-empty targets without
    --force). Verified end-to-end: stamp of a legal-type project into a
    temp dir → validator OK → git commit; negative test lists 4 failures;
    idempotency + bad-type rejection behave as specified.
  - `deploy-v2/onboard-project.sh` (steps a–h with an AUTOMATED/HITL column,
    two explicit HITL pauses, --skip-pair/--attach-existing, evidence under
    onboarding/evidence/) + `deploy-v2/onboarding/CLEAN-SLATE.md` (WP-O1:
    fresh vault scope w/ prior-token 401 negative, zero cross-project
    recall, namespace audit, no orphaned credentials, scaffold manifest-
    valid) + RUNBOOK-V2-NEW-PROJECT re-aligned to the role-script path with
    an honest status block.
  - `version 2/book/special-5-the-operator-environment.md` (two-tier table,
    from-nothing operator setup, credential boundaries, day-one
    verification) + de-personalization pass (INSTALL-INPUTS-CHECKLIST,
    check-workstation.sh echo text, RUNBOOK-V2-BUILD §1/S7) + book README
    specials list.
- **Verified:** bash -n ×3; validator --self-test OK; onboard --check-only
  exit 0 with the verdict table; end-to-end stamp test green; RFC 5737
  clean; evidence-dir gitignore confirmed.
- **Open (recorded, resolved at O4):** exact Infisical scope-create endpoint
  shape (verify against the deployed CE version); whether the Hindsight
  scope-key registration has a real API or is convention-only. O4 (live
  onboarding of project 2 + CLEAN-SLATE gate) is router-gated, converging
  with ADR-0004 P6.

## 2026-12-03 — D-requirements-standard: the organization owns requirements format and quality

Owner topic (design discussion, same session): the project template's built-in
requirements shape was too restrictive — organizations differ in how they write
and consume business requirements and specifications, in BOTH directions
(reading/classifying uploads, and producing specs).

- **Decision (owner):** the supplying ORGANIZATION owns the format and the
  quality of its requirements. A project may declare its own requirements
  standard (`requirements_standard` in `project.yaml`, repo-relative pointer to
  an owner-supplied document under `standards/`); the CoS and spec-producing
  agents follow it when consuming and producing. The platform NEVER judges
  whether a requirement or specification is good — quality determination is the
  organization's responsibility; garbage in, garbage out is stated as DESIGNED
  BEHAVIOR and reinforced in the documentation as a major topic. The one
  machine-enforced contract is the traceability skeleton (business requirement →
  behavioral spec → work package → verification evidence → deliverable),
  renderable in the organization's own format but always complete. Refinement
  agents improve requirements per the standard, but refinement is proposed work
  through the normal approval flow — never a platform-side quality gate.
- **Where:** `version 2/V2-project-template-design.md` (decisions table row +
  new section 4.1 + rejected alternative "platform-enforced requirements
  quality standard" + P4 corpus note);
  `project-template/project.yaml` (optional `requirements_standard` field);
  `project-template/requirements/README.md` (your-format-your-quality note);
  `project-template/validate-scaffold.py` (optional-field check: declared
  pointer must resolve to an existing repo file — content never validated;
  verified self-test OK / declared-OK PASS / missing-file REJECTED);
  `version 2/book/special-6-your-requirements-your-standard.md` (new
  plain-language special, the ADR/book pairing for this policy);
  `version 2/book/README.md` (specials list); user manual chapter 4 ("Your
  format, your standard — and the garbage-in rule"; manual stays v0.9 pending
  owner review).
- **Configuration-topic flag (standing convention):** `requirements_standard`
  is a per-project declarable setting — added to the configuration-topic queue.
- **Build impact:** lands with the project-template build (P1–P5, TP-TEMPLATE
  gate); build not started.

## 2026-12-03 (second) — Rafa-Ross contributor attribution root-caused and removed (both repos)

- **Symptom:** GitHub listed `Rafa-Ross` as a contributor on both repos despite
  past "removal" passes claiming success.
- **Wrong assumption (past passes):** that contributor identity is driven by the
  commit AUTHOR NAME or by scrubbing IPs/hashes. It is not.
- **Root cause:** GitHub attributes a commit to whatever account has VERIFIED
  the commit's email address. `hermes@nousresearch.com` (Hermes's commit
  email) is a verified email on the GitHub account `Rafa-Ross` — so every
  commit signed with it (105 in the first-build repo, 55 in this repo) was
  attributed to that account. The counts matched the per-email commit counts
  exactly; confirmed via the commits API (`author.login: Rafa-Ross` on a
  hermes-mail commit, `arvisdev` on a noreply commit).
- **Rule now followed:** GitHub-facing commit metadata uses ONLY
  `arvisdev@users.noreply.github.com` (the standing convention) — the email,
  not the name, is the attribution key. Author name "Hermes Agent" stays
  (authorship honesty per AUTHORSHIP.md; the name does not affect attribution).
- **Fix:** `git filter-repo` email-callback rewrite in BOTH repos
  (email-only; all trees and messages byte-identical), force-pushed
  (this repo: `439302d` → `14ed6a7`; first-build repo: `c2649a7` → `6f3c41a`).
  Verified: commits API attributes 196/196 and 130/130 commits to `arvisdev`;
  zero `hermes@nousresearch.com` remains in either history. The
  `/contributors` endpoint is GitHub-side cached and may lag up to ~24h.
- **Pre-rewrite backup branches:** `backup-pre-rafa-20261203` in each local
  clone (post-rewrite refs — created just before filtering; old hashes remain
  in local reflogs only).

## 2026-12-03 — attribution policy: commits attribute to the owner only

Owner directive (restated): the assistant performs all writing under the
owner's direction and approval — it is a tool, not an author — so commit
attribution must point at the owner only. Every commit's author/committer
email in this repository is now `arvisdev@users.noreply.github.com`
(git filter-repo email-only rewrite, force-pushed; no file content or
commit-message changes). This closes the recurrence found today: commits
made after the December 3 morning rewrite still carried
`hermes@nousresearch.com` from the workstation's git config, which
re-exposed the Rafa-Ross attribution path, plus one historical commit
authored with the owner's personal Gmail. The workstation git identity
(local and global) is set to the noreply address so future commits
cannot regress. Author name fields are kept as-is (metadata labels,
not attribution); AUTHORSHIP.md remains the intellectual-authority record.

## 2026-12-03 — D-clock-sync: estate time sync is an asserted install prerequisite

Edge-case closure (E4, clock skew): TTL/reaper math, token expiry, TLS
handshakes, and Temporal timeouts assume synchronized clocks, but nothing
asserted synchronization — the chassis stage installed chrony without
verifying it. Decision (ADR-0005 addendum D-clock-sync): the m0 chassis
stage now hard-fails if chronyd is not running, waits up to 30s for NTP
convergence (WARN-only when the estate cannot reach time sources — an
air-gapped estate records its own time source), and ea-diagnostics
re-asserts NTPSynchronized on every sweep (already present). Owner
directive context: edge-case resolution plan v2, Track A slice 1.

## 2026-12-03 — Edge-case Track A: D-stale-ref-policy + partial-decomposition rule

Owner-approved edge-case resolution plan v2 (Track A, repo-only slices).

D-stale-ref-policy (E2, platform design §9.8): a work package whose
agent_ref no longer resolves at execution time FAILS with a distinct
reason (roster_pull_failed / stale_ref) via the executor's structured
self-report, is surfaced to the owner on the board, and is NEVER silently
re-routed — re-selection is a judgment act returning to the CoS. The
hermes-ephemeral entrypoint now emits the structured failure report; the
claude-coder entrypoint has no roster-pull path (unchanged); the contract
suite gained four exact-match-semantics checks against the live catalog
(20/20 green); a report-token-leak hazard introduced mid-slice was caught
and fixed byte-level (SAFE_URL redaction before any report write).

Partial-decomposition rule (E3, V2-M1-cos-design §6.8 + assertion 13):
the CoS reconciles from its own durable state (working board + per-package
submit ledger) — approved/submitted packages stand, task_ids never
regenerated, the remainder is re-proposed for owner approval, ambiguous
state fails safe to no-submit, the tracker gains no new write path.
Assertion 13 is LIVE-INJECTION (estate-gated); VM-free part = design text
+ corpus fixture F14 (14 fixtures, self-check clean) + CoS profile rule 12.

## 2026-12-12 · ADR-0008 — catalog consumption contract

- **Decision:** the agent-roster index.json classifies every agent entry
  (`consumption`: runtime | persona; `lifecycle`: standing | ephemeral) and
  the manager enforces that only `consumption:"runtime"` entries are
  work-package targets. Explicit persona classifications are always rejected;
  absent classifications warn-and-proceed until EA_STRICT_CATALOG=true
  (strict defaults on at the next signed milestone exercising a classified
  roster).
- **Rationale:** until now nothing deterministic prevented the manager from
  routing a package at a bus-org/ea-org/legal-org persona — only the
  executor map's accident of configuration. Enforcement moves into the
  manager, matching 'the agent proposes, the code disposes'. Recorded as
  `version 2/adr-0008-catalog-consumption-contract.md`; implemented in
  services/manager (AgentIndexEntry + resolveAgent check + unit tests).
- **Rejected alternatives:** consuming the derived index-runtime.json
  (second required file, new failure mode, no enforcement gain);
  moving ephemeral-org definitions into this repo (forks the single
  catalog). See the ADR for the full list.

## 2026-12-12 · D6-REV2 — the multi-domain scaling model (ADR-0009…0013)

- **Trigger:** the owner-verified multi-domain scaling analysis of
  2026-12-12; implementation authorized the same day. The pair-identity
  decisions (D6, then D6-REV) tied growth to pairs; real growth runs
  along domains — a solo operator runs many organizational domains
  through one CoS before needing a second machine, and a staffed company
  later needs one CoS per domain.
- **Decision (D6-REV2, owner):**
  - **ADR-0009 — domain-as-scaling-unit:** a **project** owns ONE shared
    VM-Xb execution pool (Temporal, RabbitMQ, ephemeral executors); a
    **domain** is one VM-Xa CoS + gateway + HITL desktop client; N domain
    CoS instances share the one pool (segregation of duties). Spectrum:
    one person (single CoS over ALL domains) → staffed company (one
    VM-Xa per domain), growing one domain at a time. The (VM-Xa, VM-Xb)
    pair becomes the **N=1 case**. D6-REV2 replaces D6-REV as the
    identity decision.
  - **ADR-0010 — CoS granularity spectrum:** `cos_scope: single |
    per-domain` recorded in `project.yaml`; the single→per-domain
    **peel-off** must require no re-architecture — provisioning +
    re-pointing only.
  - **ADR-0011 — shared VM-Xb multi-tenancy:** per-domain manager
    response queues routed by `reply_to`; per-Xa task ingress; ONE shared
    Temporal namespace; pool capacity **re-measured per domain attach**
    (soak gate — a failing soak blocks the attach); cross-domain resource
    quotas recorded as DEFERRED (not rejected); **domain-offboard is a
    REQUIRED procedure** (teardown of one domain CoS without touching the
    shared pool; the deploy layer implements it in this same pass).
  - **ADR-0012 — domain isolation boundaries:** Hindsight and Infisical
    scopes per domain; UFW allow-lists per VM-Xa; credentials scoped per
    domain. The `single`-scope shared coordinator context is an ACCEPTED
    confidentiality risk for the small end, with the peel-off named as
    the remedy.
  - **ADR-0013 — provider-agnostic LLM access:** the llm-proxy upstream
    is configuration (`openrouter` default | `openai-compatible` |
    `anthropic`); **standing privacy rule: provider keys are NEVER
    persisted in the repo** — env files / Infisical only, referenced by
    `provider_key_path`; same force as the existing credential rules.
  - **Gate deltas:** **N-DOMAIN-REBOOT replaces N-PAIR-REBOOT** as the
    standing gate case; per-domain-attach soak re-measure; domain-offboard
    procedure recorded as REQUIRED (implemented deploy-side this pass —
    behavior described here, not file diffs).
- **Rejected alternatives (summary):** keeping the pair as the identity
  (over-provisions the solo operator, under-provisions the staffed
  company); per-domain Temporal namespaces (machinery cost with no
  isolation the message layer doesn't provide); cross-domain quotas now
  (no observed contention at the N the model first serves — deferred with
  a trigger); building scope granularity for one endpoint only (forks the
  spectrum). Full lists in the ADRs.
- **Superseded-by notes added (no history rewritten):** V2-M1
  D6 row + §5 OPENROUTER_API_KEY item; ADR-0004 D6-REV row; ADR-0005
  D-pair-crash-domain row (gate renamed N-DOMAIN-REBOOT); ADR-0006
  D-img-rollout row; V2-platform-design §9.4; V2-project-template-design
  governing constraints. Provider-only claims generified in
  V2-M1 §5 and the V2-impact-inventory egress table (dated ledger
  entries keep their original wording).
- **Book follow-up flagged (NOT edited here):** book ch14 and ch16 carry
  pair-identity and N-PAIR-REBOOT statements that now trail the domain
  model (ch14 "one pair can never starve a neighbor"; ch16 per-pair
  boot/watchdog framing; the N-PAIR-REBOOT naming in both) — they need a
  follow-up revision pass against ADR-0009–0012 before the next printing.
