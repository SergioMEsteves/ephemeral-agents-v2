# M5 decision log — open items locked (2026-11-07)

- [x] **VM numbering (carried from M0)** — final scheme recorded: 1000 vm-ephemeral-agents, 1001 vm-docker-registry, 1500 vm-keycloack, 2000 vm-hermes-agent, 2001 vm-hindsight, 3002 vm-n8n (owner-managed, stopped). Estate-wide ens18 IP reassignment applied 2026-11-07 (.223/.198/.224/.233); all repo refs, compose files, daemon.json and hosts.env updated (commit 1b72825).
- [x] **Topic/queue message shapes** — `schemas/message-v1.json` is the contract; versioned by filename. The manager composes the work package into `behavioral_spec` (spec content + task brief, Note-1 job); the lifecycle splits `agent_ref` (URL#folder) into AGENT_REF + AGENT_REPO_URL at the M2/M3 boundary. No correlation_id; task_id is the sole key.
- [x] **Concurrency model** — **one-coder-per-task** (M3 §3 default): each task gets a dedicated `task/<task_id>` branch; sequential tasks proven by TC-M3-07 (tc07-seq-1/2/3b markers landed in order). N-parallel + worktrees is a recorded **V2 open item**.
- [x] **Ephemeral isolation level** — co-located containers on vm-xb for the POC (network `poc-net`, label-driven reaper, zero-survivors gate). Per-task VMs / stronger isolation explicitly **deferred to V2** (isolation level was an open M2/M4 question; decided: defer).
- [x] **llm-wiki repo curation owner + cadence (from M4)** — D-curation (2026-11-04): owner = the Human-In-The-Loop (HITL); append-only, need-driven; recorded in the llm-wiki repo's CHANGELOG.md.

## POC-closure decisions recorded during M5 (2026-11-07)

- **Executor default**: `POC_EXECUTOR_DEFAULT=hermes` (stub remains the rollback pin). The M5 §4 acceptance ran on the hermes executor (hydration + report chain); TC-M5-02(c)'s commit evidence was produced by a coder-routed acceptance request through the identical gateway→manager→queue path (commit 962c3ce on `task/364022fd-4ed1-46b7-9c02-015a3ee9a9ca`, /healthz handler verified on a fresh clone).
- **Entrypoint TASK_PROMPT guard** (root cause, run 16→17): the hermes entrypoint referenced `$TASK_PROMPT` under `set -u`; spec-composed work packages leave task_prompt empty, so the lifecycle now coalesces empty TaskPrompt→BehavioralSpec and the entrypoint guards the var (commit 21cac07).
- **llm-proxy canonicalized** (root cause, run 17 coder retry): the sanitize fix lived only in `/tmp/proxy.js` on vm-xb and was lost on redeploy → OpenRouter 422 `is_error` returned. Proxy v3 (sanitize + provider pin + /hello) is now in-repo at `deploy-v2/m3/llm-proxy/proxy.js` (commit 607b5f6); never configure it from /tmp again.
- **M0 gate-2 idempotent re-run race**: the cross-VM publish test counts queue depth 2 s after publish; with live consumers the durable queue drains instantly. Proven live during M5 (publish `routed:true`, delivered counter 60→61) — test-design race, not a defect; M0 stays closed.
- **§4 gate hardened**: the acceptance check now dies unless the report `status` is `success` (run 16's "artifact chain verified" only checked reaped cleanliness — closed; commit 21cac07).
- **§6 accepted residuals (per the M3 TC-M3-06 precedent)**: secrets=0 and fixable HIGH/CRITICAL=0 are hard gates; unfixed base-image OS CVEs and the pinned third-party CLIs' bundled dependency trees (Claude Code CLI 2.1.318, Hermes Agent v0.23.0 lang-pkgs) are recorded residuals — fixes live upstream, not in these images.
- **Embeddings interim** (from M4): `EMBEDDINGS=none` (no embeddings provider available in the estate); NaN-safe zero-vector fallback. **V2 open item**.

## Version 2 open items list

1. Multi-flow concurrency: N-parallel coders + git worktrees (M3 §3 alternative).
2. Ephemeral isolation level: per-task VMs or stronger sandboxing vs. co-located containers.
3. Embeddings provider for Hindsight semantic retrieval (none available in the estate today).
4. Long-term queue shape and topic/queue schema evolution beyond message-v1.
5. Key vault / secrets management (fine-grained PATs, per-VM vault) — interim gitignored m3.env is POC-only.
6. llm-wiki curation automation beyond the HITL append-only cadence.
7. Upstream dependency refreshes: Claude Code CLI >2.1.318 and Hermes Agent >v0.23.0 to clear the bundled-dep residuals.
8. ARCHITECTURE.md / Initial-Foundation-Design-Document.md topology diagrams to be re-drawn by the owner after design validation (intentionally untouched by automation).

## Post-close decision (2026-11-08): catalog switched to agent-roster

- **D-catalog-realization (2026-11-08):** the machine-readable catalog the
  manager matches against and the executors hydrate from is now
  **`agent-roster`** (AGENT ROSTER (ephemeral-org)) — replacing the planned
  Available Agent List. The roster repository carries: a root `index.json`
  (22 eph-* entries in the wrapped `{"agents":[…]}` shape, fields
  ref/name/role/folder/skills/spec_ref) and, per eph-* folder, the three
  hydration files the executor contract requires (`persona.md`,
  `skill-and-tools.md`, `behavioral-spec.md`). Rationale: one source of
  truth serves both the human staff directory (the roster documents) and
  the machine catalog — no "documentation copy" that can drift.
- The roster repository's layout contract (`agent-roster` /
  `available-agent-list` repos; example seed in `deploy-v2/m5/agent-list-example/`)
  is the baselined design record; this entry is the realizing decision
  per the version-closure rule (nothing is edited inside a baselined doc set).
- **Estate applied:** m5-manager `AGENT_LIST_REPO` switched to
  `agent-roster.git` and the container recreated; live smoke verified —
  capability "risk assessment" routed to
  `ephemeral-org/eph-risk-assessment-analyst`, the executor hydrated all
  three persona files (boot 1457 ms), report `status: success`.
- Repo commits: agent-roster `f9ec562` (catalog files), ephemeral-agents
  `a1e7dea` (references), README/comment sync this pass.

## Estate `ea-ditb-v1` (Proxmox VMs 211–214) — M5 §7 lock (pre-filled 2026-12-08, owner review pending)

Pre-filled from decisions the owner (Sergio Esteves) already made during this install. Each one is cross-referenced
to `deploy-v2/ESTATE-DEVIATIONS.md` (D-NN). Boxes marked `[x]` are already-made owner decisions. Boxes marked `[ ]`
still need the owner. The upstream entries above are kept unchanged (version-closure rule).

### The five §7 open items, re-confirmed for this estate

- [x] **VM numbering / addressing**: this estate uses Proxmox node `proxmox2`. VM 211 `ditb-v1-execution-host-211`
  (vm-xb, rootless Podman, D-06), 212 `ditb-v1-front-host-212` (vm-xa), 213 `ditb-v1-memory-host-213` (hindsight),
  214 `ditb-v1-registry-host-214` (TLS registry `192.168.1.214:5000`). IPs 192.168.1.211–214. Source:
  `m0/hosts.env`. Supersedes the 1000/1001/2000/2001 scheme above for this estate only.
- [x] **Topic/queue message shapes**: unchanged. `schemas/message-v1.json` is the contract; `ea-tasks` is declared
  once with `x-max-priority` (S3). Addition (D-28): when a task exhausts its retries, the requester receives
  `{task_id, status: failed}` instead of silence. Verified M5 run2/run4 F1/F2.
- [x] **Concurrency model**: one coder per task (upstream default kept). N-parallel coders stay a V2 item.
- [x] **Ephemeral isolation level**: co-located containers on vm-xb (rootless Podman, `poc-net`, zero-survivors
  gate) for the POC. Run4: 0 survivors after §4 and after every F1–F5 injection. Stronger isolation stays a V2 item.
- [x] **llm-wiki curation owner + cadence**: unchanged. HITL owner, append-only, need-driven (D-curation).

### Owner decisions recorded during this estate's install

- [x] **Repos under the owner's personal GitHub account** `SergioMEsteves`, not the `arvisdev` org; GitHub App
  5924110 issues per-spawn, read-scoped tokens (D-18, D-12, D-14). No push to arvisdev without an owner decision.
- [x] **Catalog access**: the manager reads the private `agent-roster` through the owner's existing fine-grained,
  read-only PAT (expires 2027-01-02), passed as env `AGENT_LIST_READ_TOKEN` (D-25).
- [x] **Demo target repo** `ephemeral-v2-demo` via an overridable `REPO_TARGET`; `cos` moved to an opt-in compose
  profile until the S7/M1-CoS step (D-26). Branch rule: the assistant deletes only branches it created there.
- [x] **Failure reporting fix** (D-27 → D-28): the lifecycle publishes a failure response when execution exhausts
  its retries. Verified live (M5 run2 + run4, F1/F2 `status=failure`, survivors=0).
- [x] **F3/F4 accepted as CHECK, not PASS**: the injected fault didn't trigger, so the fault path wasn't exercised.
  The rest of the chain is clean (`status=success`, survivors=0). Accepted by the owner; not counted as a pass.
- [x] **§4 E2E on the stub executor**: §2' (executor default = hermes) runs after §4 per the upstream order; the
  owner declined reordering. The hermes path is exercised by §5 F5 and by M3.
- [x] **§6 credential hardening, residual policy** (D-24, D-29): secrets=0 and fixable HIGH/CRITICAL=0 are hard
  gates. Exactly one file-level exception in the hermes-ephemeral scan: `redact_secret_sources.py` (scanner false
  positive, identical in M3 and M5). Hermes lang-pkgs and Claude Code `node_modules` are recorded residuals. After the
  D-29 no-cache rebuild (Debian OpenSSL 3.5.10, claude-coder `apt-get upgrade`), M5 run4 trivy is clean on 9/9 images
  (2026-12-08).
- [x] **M4 gate G3 left failing on purpose** (D-20): the architecture works, and an artificial pass isn't
  productive. Kept on the list for the owner's superiors.
- [x] **Embeddings**: `EMBEDDINGS=none`, zero-vector mode (D-21). A provider outside Abacus needs approval first
  (enterprise agreement). V2 open item #3 unchanged.
- [x] **Secrets vault**: deferred to ADR-0004 (owner: "cross that bridge when we get there"). An Infisical instance
  already exists (LXC 204, 192.168.1.167) as the likely target. V2 open item #5 unchanged.

### Owner decisions on the remaining items (2026-12-08)

- [x] **Model default stays `claude-sonnet-5`** for the POC (D-19). Owner: "leave at default sonnet for now. Once we
  verify the architecture works we can tweak models." This knowingly departs from the upstream no-Anthropic-default
  directive (2026-11-06) until the architecture is verified; to be revisited afterwards.
- [x] **Dedicated estate model key** staged (D-30). The owner saved it as `estate.key` in the workstation secrets. It
  replaced the shared build-assistant key in vm-xb `/opt/ea/secrets/llm-proxy.env` and `m3.env` (0600 poc; backups
  `*.bak-20261208175757`). Verified with a real 8-token completion: direct `/v1/messages` 200, `/v1/chat/completions`
  200, via llm-proxy `:9999` 200. Values never printed.
- [x] **Known small issues accepted for the POC** (D-23). Owner: "Accept for POC and lets get testing." Fix later.
- [x] **vm-xb disk stays 30 G**; dangling images are pruned before each redeploy (D-29). The disk is not grown.
  `local/m5-d29-rebuild.sh` already prunes.
- [x] **TP-M5 sign-off** for this estate — SIGNED by the owner (Sergio Esteves) 2026-12-08, in chat: "TP-M5 signed. go ahead": M5 run4 2026-12-08 exit=0 (§4 OK, §2' OK, F1/F2/F5 PASS, F3/F4 CHECK,
  §6 9/9 clean). Evidence: `m0/evidence/s6-m5-podman-20261204-run4.log`. Signed by the owner, not the build
  assistant. (The 2026-11-15 TP-M5 in `m5/evidence/tp-m5-results.md` is upstream's estate, not this one.)

### V2 open items: no change from the upstream list above, plus

9. Executor-image disk hygiene: add a prune step to the image pipeline, or size the execution host for repeated
   rebuilds (owner chose pruning over a bigger disk for the POC).
10. Make F3/F4 injections actually trigger their fault paths (currently CHECK).

