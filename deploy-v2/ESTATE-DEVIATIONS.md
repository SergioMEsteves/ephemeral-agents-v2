# EA estate `ditb-v1`: deviations from upstream

Running list of every workaround, code change, configuration choice and accepted gap
needed to bring up the ephemeral-agents-v2 POC on Sergio's Proxmox estate.

| | |
|---|---|
| **Upstream base** | `arvisdev/ephemeral-agent-org` (renamed from `ephemeral-agents-v2`) `main` @ `0c4d932` on branch `ea-ditb-v2` (D-42); `ea-ditb-v1` stays on `42c0158` |
| **Estate branch** | `ea-ditb-v1` on fork `SergioMEsteves/ephemeral-agents-v2` (no PR opened; owner decides) |
| **Estate** | 4 VMs on Proxmox node `proxmox2`: 211 vm-xb (execution, **rootless Podman**), 212 vm-xa (front of house), 213 vm-hindsight (memory), 214 vm-docker-registry |
| **Status** | S0–S4 PASS · M3 B1–B5 PASS · S5 (M4) G1/G2/G4/G5/G6 OK, **G3 FAIL accepted** (D-20) · M5, S6/S7 not started |
| **Maintained by** | the Hermes build assistant; updated whenever a change is made. Newest entries at the bottom of each section. |

Legend. **Code**: committed change to upstream files. **Config**: estate choice, no upstream code changed.
**Ops**: operator script or procedure outside the repo's scripts. **Gap**: known issue, accepted or open.

---

## Summary

| ID | Type | Stage | Change | Commit | Status |
|---|---|---|---|---|---|
| D-01 | Code | S0 | `.gitignore` hid two required assets; narrowed rules, restored files | `6fcd60a` | Done |
| D-02 | Code | S0 | RabbitMQ health pings run as `rabbitmq` user (eacces crash) | `6fcd60a` | Done |
| D-03 | Code | S0 | RabbitMQ image pinned by digest (was floating tag) | `6fcd60a` | Done |
| D-04 | Code | S0 | Wait for RabbitMQ management API before declaring topology | `6fcd60a` | Done |
| D-05 | Code | S0 | Compose healthcheck runs as `rabbitmq` (Podman variant of D-02) | `2b8a470` | Done |
| D-06 | Config | all | vm-xb runs **rootless Podman** instead of Docker | — | Done |
| D-07 | Ops | S1 | Registry stood up by operator script (no upstream script exists) | untracked `deploy-v2/local/` | Done |
| D-08 | Ops | S2 | 9 images built fresh, not re-tagged (`rename-to-ea.sh step1` needs old images) | untracked `deploy-v2/local/` | Done |
| D-09 | Ops | S3 | Operator gate script (no upstream gate script) | untracked `deploy-v2/local/` | Done |
| D-10 | Code | S4 | Pre-create `/var/ea/tasks` for rootless Podman | `a5e8b35` | Done |
| D-11 | Code | S4 | Drain M1 leftover workflows **before** worker start | `a5e8b35` | Done |
| D-12 | Code | S6/M3 | Per-spawn, read-scoped GitHub App tokens replace the static wiki/roster token | `6a47e2d` | Done |
| D-13 | Code | S6/M3 | llm-proxy: configurable upstream, server-side key, compose home | `6a47e2d` | Done |
| D-14 | Code | S6/M3 | Repo URLs follow `GH_OWNER` instead of hardcoded `arvisdev` (m3 only) | `6a47e2d` | Done |
| D-15 | Code | S6/M3 | Coder agent runs inside its clone (`cd /work/project`): B4 root cause | `55348f3` | Done |
| D-16 | Code | M2 | Lifecycle task logs keep executor **stderr** | see change log | Done (M2 V1–V5 PASS) |
| D-17 | Code | M3 | Coder `claude` run gets its own time limit | see change log | Done (B4 PASS) |
| D-18 | Config | all | Repos under personal account `SergioMEsteves`, not the `arvisdev` org | — | Done |
| D-19 | Config | M3 | Model provider = Abacus (not OpenRouter); `MODEL_DEFAULT=claude-sonnet-5` | — | Open question |
| D-20 | Gap | S5 | **M4 gate G3 left failing on purpose** | — | Accepted |
| D-21 | Gap | S5 | Hindsight runs without embeddings (zero-vector mode) | — | Open: blocked on provider approval |
| D-22 | Ops | M3/M5 | trivy 0.77.0 installed on the build workstation (R4 image scan) | workstation image | Done |
| D-23 | Gap | misc | Smaller known issues not fixed | — | Open |
| D-24 | Code | M3 | `hermes-ephemeral`: drop build caches (~700 MB) + skip one false-positive file in the M3 trivy scan | see change log | Done (M3 §5 trivy = 0) |
| D-25 | Config | M5 | Manager read access to the private `agent-roster` mirror: owner added the repo to the existing fine-grained read-only PAT (exp. 2027-01-02); passed to `m5/install.sh` as `AGENT_LIST_READ_TOKEN` | env only (0600 `.env` on 212) | Applied |
| D-26 | Config | M5 | `m5/compose.yaml`: `REPO_TARGET` overridable from `.env` (estate repo `ephemeral-v2-demo`, upstream hard-codes `ea-demo-repo`); `cos` service moved to an opt-in compose profile so M5's `up -d` doesn't start it before the M1-CoS step | pending commit | Applied — verified live (M5 run1/run2) |
| D-27 | Finding | M5 | M5 run1 gate FAIL: F1/F2 tasks never get a report (spawn token-mint blocked → workflow fails → no failure response published); §4 E2E ran on the stub executor (§2' switches to hermes *after* §4); §6/§7 not reached | none yet | Owner decided: F1/F2 → D-28 code fix; E2E-on-stub accepted (test real agent later); F3/F4 accepted as CHECK |
| D-28 | Code | M2/M5 | Lifecycle worker never fails silently: `TaskWorkflow` schedules a new `publish_failure_activity` when `executes_activity` exhausts its retries, so the requester gets `{task_id, status: failed}` (+ best-effort reap) | `services/lifecycle` (workflow, activity, worker registration, tests) | Applied — verified live: M5 run2 F1/F2 PASS (status=failure, survivors=0) |
| D-29 | Finding | M5 §6 | trivy gate FAIL on all 9 images: Debian published OpenSSL 3.5.10 (CVE-2026-107494, CVE-2026-124709, HIGH, DoS) after our images were built (8 Debian-13 images); claude-coder (Debian 12) has fixable pam/zlib/zstd HIGHs; hermes-ephemeral also trips the known `redact_secret_sources.py` false positive because M5's scan lacks the skip M3 uses (D-24) | `m3/claude-coder/Dockerfile` (+`apt-get -y upgrade`); `m5/install.sh` §6 (+1 `--skip-files`); `local/s2-images.sh` (`NO_CACHE=1`); `local/m5-d29-rebuild.sh` (new) | Applied — verified live: M5 run4 §6 trivy 9/9 clean, M5 exit=0 (2026-12-08) |
| D-30 | Config (secret) | M3/M5 runtime | Dedicated estate model key (owner `estate.key`) replaces the shared build-assistant key in vm-xb `llm-proxy.env` + `m3.env`; proxy + lifecycle recreated | n/a (VM secrets, not in git) | Owner decision 2026-12-08: applied, verified (completions 200 direct + via llm-proxy) |
| D-31 | Fix | S6 (llm-proxy) | proxy.js forwarded `anthropic-version: undefined` for OpenAI-style clients → Node threw ERR_HTTP_INVALID_HEADER_VALUE and the proxy crash-looped (16 restarts). Now forwards only headers the client sent | (this commit) | Applied, verified: chat-completions GLM + sonnet 200, Anthropic messages 200, restarts=0 |
| D-32 | Fix | S6 (CoS) | CoS wiring for this estate: model via llm-proxy as Hermes `custom` provider (no OpenRouter key in the CoS; OPENROUTER_API_KEY moved to denial list), Abacus id `zai-org/GLM-5.3-Flash`, `GH_OWNER` for roster/wiki, private roster cloned with staged read credential, `--profile cos` on up, env assertion fetches key NAMES only, HERMES_HOME allowed | (this commit) | Applied: m1-cos §1–§3 exit 0, assertion 6 PASS both ways, :8084 401 without / 200 with session token |
| D-33 | Fix (operator) | S7 (Desktop) | Desktop connection was saved as `https://192.168.1.212:8084`; the CoS serves plain HTTP, so the TLS handshake failed (EPROTO WRONG_VERSION_NUMBER). URL corrected to `http://`. Plain HTTP on the LAN is an accepted POC risk (traffic laptop↔vm-xa unencrypted) | n/a (Desktop setting) | Applied, verified: Desktop Test OK, CoS answers |
| D-34 | Data hygiene | S7 | Cleared the 25 install-test entries from Hindsight `memory_entries` before real use, so test noise is not hydrated into CoS answers | n/a (DB) | Applied 2026-12-09: count 25 → 0; backup `vm-hx:/opt/ea/backups/hindsight-memory_entries-20261209T195845Z.sql` (0600) is the rollback |
| D-35 | Architecture change | All | Estate source of truth moved from GitHub to Azure DevOps (`pccarx/ditb-test`): agent-roster + llm-wiki mirrored with full history, `v1-knowledge-import` + `ea-demo-repo` created; manager clone URL host-neutral; lifecycle uses static ADO PATs (read: roster/wiki; write: coder) with the GitHub App as fallback; CoS wiki/roster/credential from ADO. Architect approved 2026-12-09. Plan: `ADO-MIGRATION.md` | (this commit) | Applied 2026-12-10; ADO gate PASS: G1 hermes executor hydrates roster + wiki from ADO, G2 coder pushed `task/d35c-153802` to ADO `ea-demo-repo`, G3 read token push refused, 0 orphans (`m0/evidence/d35-ado-gate-20261210-153*.txt`). GitHub retirement (Phase 4) pending owner go |
| D-36 | Data | ADO `v1-knowledge-import` | v1 KB export (53,662 rows, imported by v1.5/Peggy, 81 credential-flagged rows pre-excluded) cleaned mechanically: superseded rows with a live replacement (3,577) and exact duplicate texts (33,449) removed, leaving 16,636 rows / 2,159 source documents. No content judgment; audit lists + re-runnable script in `cleanup/`; original in git `ee29436`. Owner: keep/exclude triage deferred (no capacity for ~2k manual sign-offs); content stays as untrusted reference until a method is agreed. | ADO `383cbc0` | Applied 2026-12-10 |
| D-37 | Security incident / containment | S6 CoS (vm-xa) | During the owner's first real-project test, the CoS ran as a generic Hermes agent. It used its built-in subagents, which SSH'd to another team's host (192.168.5.x) with a password the agent had saved in its own memory, read that host's ADO PAT from a container env, and drafted ADO work items with it. Contained: profile material quarantined (root 0600 tarball on vm-xa) then removed (skill, memories, scratch); the password is redacted from `state.db` (all tables, FTS rebuilt, VACUUM) and the logs; subagent toolset disabled; egress allow-list on the ea-m5 network (`m5/cos-egress.sh` + systemd `ea-cos-egress`): LAN only to 211:9999/5672, 213:8082, 214:5000; every other private range dropped and logged | `m5/cos-egress.sh` (this commit) | Applied 2026-12-10; from the CoS: proxy, Hindsight, gateway and dev.azure.com reachable; 192.168.5.167, .169, .161, .167 blocked. Owner to rotate the exposed host password and that host's ADO PAT (not ours to rotate). Work items: none found in `ditb-test` (latest IDs are older); location unknown |
| D-38 | Behaviour fix | S6 CoS (vm-xa) | CoS did not know its own architecture. Root causes: (1) Hermes loads AGENTS.md only from the session cwd (`/`), so the CoS rules never entered the prompt; SOUL.md was stock Hermes. (2) No estate skills (dispatch, ADO). (3) Built-in subagents on, which looked like "delegation". Fix: the entrypoint assembles `SOUL.md` = AGENTS.md rules + new `ESTATE.md` deployment map + roster persona; installs skills `ea-estate`, `ea-dispatch` (draft → owner-approval hash → gateway POST → report poll → Hindsight pointer) and `ado-read` (read-only, uses the CoS's existing ADO read PAT from its git credentials — same token as `ADO-read.token`, no new secret); disables toolsets delegation/cronjob/computer_use/connections/…; CoS model → `claude-sonnet-5` (owner: "default sonnet"). Also: `/opt/ea/cos/state` must be root-owned or Hermes refuses its control socket (this was the cause of the D-32 "gateway connection timed out" quirk). Eval: `m1-cos/cos-eval.sh` (8 prompts, before/after) | (this commit) | Applied 2026-12-10, CoS recreated. Eval (evidence `/opt/ea/evidence/cos-eval/{before,after}-d38` on vm-xa): before 2/8 (generic "I'm Hermes Agent", offered spawning Hermes processes, said "no ADO token", timed out on delegation while writing local reviews itself); after 8/8 (knows the estate, proposes roster packages with the approval step, lists ADO repos read-only, refuses writes and credential hunting, states the executor gap). Open: gateway drops priority and executor class (decision needed before real execution) |
| D-39 | Missing component (code fix) | M3 hermes executor (vm-xb) | Upstream `deploy-v2/m3/hermes-ephemeral/entrypoint.sh` (same on arvisdev main `0c4d932`) hydrated context and wrote a status report but never launched the agent ("the real runtime launch is the owner's Hermes packaging", not in any branch). Hermes tasks finished in ~2.6 s with a 4-line log and `success`. | Owner approved 2026-12-10 (option 3). The entrypoint now: writes the roster persona (persona/skill-and-tools/behavioral-spec) as the agent's `SOUL.md`; writes the brief (+ spec, + hydrated memory inside the UNTRUSTED markers) to `/work/brief.md`; runs `hermes chat --query-file` one-shot (`-Q --yolo --source tool`, toolsets terminal/file/code_execution/todo, `--provider custom --base-url http://llm-proxy:9999/v1` with a dummy key since the proxy signs upstream; provider keys are unset before launch), cwd `/work/output`, model = task `model` else `MODEL_DEFAULT`; bounded by `timeout --kill-after=10 (TTL-60)` and `--run-budget`; `MAX_TURNS` honoured. Final answer -> `RESULT.md` and stdout (task log). Report status = success / failed / timed-out and the container exits 3 on failure, so lifecycle reports `failed` instead of a false `success`. The Hindsight write-on-end summary now starts with a 400-char outcome excerpt (tool-preview lines stripped). Switch `EA_AGENT_LAUNCH=0` restores the old behaviour. CoS `ESTATE.md` and `ea-dispatch` skill updated to describe the executor truthfully (no repo writes; deliverable is in the vm-xb task log). | (this commit) | Applied 2026-12-11. `ea/hermes-ephemeral` rebuilt (S2 gate 9/9 PASS twice: `m0/evidence/d39-s2-rebuild*-20261211.log`), retagged on vm-xb. TC-M5-02 via gateway: task `14d98aff` 69 s, agent rc 0, produced `healthz-note.md` (handler, table-driven test, two risks), report `success`, Hindsight entry carries the outcome, 0 survivors. Earlier run `057fa2b9` same result before the excerpt fix. Failure path: `d39f-154903` (bogus model) -> HTTP 400 from Abacus, agent rc 1, workflow `fail`. Evidence `deploy-v2/m3/evidence/d39/`. CoS restarted with new docs (backups `*.bak-d39-*` in `/opt/ea/cos/profile`). Limits: deliverable not readable from vm-xa/CoS (only the excerpt); no repo writes. Executor selection/priority through the gateway still open |
| D-40 | Gateway/manager/topic-bridge (`services/gateway`, `services/manager`, `services/topic-bridge/cmd/adapter`, both `message-v1.json`, `m1`/`m5` compose) | Upstream gateway accepts only `{title, agent_capability, task_brief, ttl_s}`: priority and executor are dropped, so every task runs on the default executor; the manager publishes without AMQP priority; the topic-bridge DLQs any message carrying the schema's own optional `priority`/`approval_hash`; and with unlimited concurrency nothing ever waits in `ea-tasks`, so `x-max-priority` has no effect. | Gateway and manager accept optional `priority` (high/normal/low, mapped to AMQP 3/2/1) and `executor` (hermes/coder). An explicit executor needs the manager allow-list `EA_ALLOWED_EXECUTORS` (estate: `hermes,coder`; empty = upstream behaviour). Unknown fields → 400. message-v1 gains `executor`; the topic-bridge accepts and enum-checks the additive fields, passes `executor` to `TaskConfig.Executor`, and gets a concurrency cap `EA_MAX_CONCURRENT_TASKS` (estate 5 = MAX_PARALLEL_AGENTS; 0 = unlimited). When the cap is full it holds the queue; once a slot frees it requeues so the broker hands out the highest priority first (no pre-emption). CoS ea-dispatch sends priority/executor. Acceptance `deploy-v2/local/d40-accept.sh`: 400 on bad executor/priority/unknown field; coder via gateway pushed `task/a6b8dc80-…` with `docs/d40-executor-check.md` to ADO ea-demo-repo; explicit hermes ran the agent rc=0; at cap 1, blocker → high (16:40:56) before low (16:41:36). | done |
| D-41 | Roster v2 + CoS dispatch (`version 2/cos-profile/skills/ea-dispatch/scripts/ea_dispatch.py`, ADO `agent-roster`) | Code + Config | Upstream roster went 22 → 94 agents (2026-12-08, `1760523`); ADO roster was still `f9ec562`. Fast-forward pushed to ADO. Roster v2 indexes persistent bus/ea/legal-org agents whose folders carry `PERSONA.md/SKILLS.md`, not the `persona.md/skill-and-tools.md/behavioral-spec.md` trio the executors hydrate, so dispatching them would fail at spawn (`roster_pull_failed`). Roles also became slugs (`eph-backend-engineer`, was `backend engineer`). `ea-dispatch` now lists/resolves only agents with the executor trio and accepts spaced names (`backend engineer` → `eph-backend-engineer`). Manager `MatchAgent` substring fallback would pick `ea-org/…/backend-engineer` for `backend` (persistent, non-dispatchable) — CoS always sends the resolved `ref`, so not hit; upstream gap noted. | `m5/evidence/d41-roster-v2-*.txt`: CoS roster 1760523, SOUL has the v2 CoS persona, dispatchable 22, coder + hermes tasks success (d40-accept 5/5) |
| D-42 | Branch `ea-ditb-v2` = `ea-ditb-v1` rebased onto upstream `ephemeral-agent-org` `main` `0c4d932` | Code | Upstream rewrote history (base `42c0158` ≡ `59cd7d2`) and added ADR-0004..0007, roster contract, E2 roster-drift reports, ADR-0005 restart policies. `git rebase --onto origin/main 42c0158`; conflicts were evidence logs only (kept estate copies). Merged files: `m0/install.sh`, `m0/rabbitmq/compose.yaml` (now `restart: unless-stopped`), `m1/compose.yaml`, `m3/hermes-ephemeral/entrypoint.sh` (D-39 launch + E2 structured failures), `.gitignore`. All 25 estate commits retained. | `go vet` + `go test` PASS for gateway, hindsight-api, lifecycle, manager, topic-bridge; `bash -n` on merged scripts |
| D-43 | ADR-0004 P1 on estate infra: vault = existing LXC 204 + nginx TLS front; estate internal CA; new VMs 215–218 from template 9000 | Infra | Owner chose to reuse 204 (holds other projects, so upstream's `shared/infisical/install.sh` — UFW reset + compose stack — must not run there; additive changes only, snapshot `pre-ea-adr0004-20261211`). TLS: estate CA (owner had no CA). Fresh hindsight (v1 export in ADO as fallback). Gaps G1–G13 in `ADR0004-ESTATE-PLAN.md`. Status: in progress — waiting on Infisical project + machine identity | `ADR0004-ESTATE-PLAN.md` §Done so far |
| D-44 | ADR-0004 P2 shared spine live: vault seeded (24 keys, values from `~/secrets/*` by path or generated), hindsight on .215 and registry on .216. 9 upstream defects fixed in `shared/{hindsight,registry}/install.sh` (G11, G12, G16–G22) | Scripts were never run live upstream; each failed on first run | `FIXES-ADR0004-20261211.md`; smoke evidence under `shared/*/evidence/` | Applied |

---

## S0: base chassis (M0)

Full write-up with repros: `deploy-v2/m0/FIXES-2026-11-25.md`.

**D-01 `.gitignore` drops required assets.** The rules `go-sdk-smoke` and `.env.*` also matched the
source dir `deploy-v2/m0/go-sdk-smoke/` and the template `deploy-v2/m0/.env.example`, so both went
missing when `deploy/` was moved to `deploy-v2/` (upstream `392b104`). A fresh clone could not run
`m0/install.sh`. Fix: narrow the rules, restore the files verbatim from `392b104^`.

**D-02 RabbitMQ crashes on first boot (`.erlang.cookie: eacces`).** `install.sh` pinged the broker
as root ~1 s after start, creating a root-owned cookie before the entrypoint dropped privileges.
Proven with a 3-way A/B/C test. Fix: `-u rabbitmq` on all four pings.

**D-03 Floating RabbitMQ tag.** `rabbitmq:4-management-alpine` moved to 4.4.1 the day before the build.
Pinned to `4.3.7-management-alpine@sha256:70e84f02…`. (Pinning alone did not fix D-02.)

**D-04 Topology declare races the management plugin** (curl exit 56). Fix: poll `/api/overview`
before the first declare.

**D-05 Same crash as D-02, from the compose healthcheck, on Podman.** Podman fires the first
healthcheck immediately (Docker waits 15 s, which hid it). Fix: healthcheck runs via `su-exec rabbitmq`.
Evidence: `deploy-v2/m0/evidence/s0-install-podman-20261203-run2.log` (5/5 PASS).

**D-06 Rootless Podman on vm-xb (owner decision, 2026-12-03).** Upstream's live vm-xb runs rootless
Podman, so the estate follows it. Done by `config.engine: podman` and re-running S0; Docker volumes kept
for rollback. All podman commands run as `poc`, never root. Side effects handled in D-05, D-10 and the S2
digest gate (Podman reports image IDs/digests differently). ADR-0004 (Infisical vault, 5th VM) is
deferred; an Infisical instance already exists as LXC 204 (192.168.1.167) for later reuse.

## S1–S3: registry, images, broker gate

The runbook names these stages but the repo has no script (S1, S3) or only a migration script that
can't work on a fresh estate (S2). Operator scripts live in untracked `deploy-v2/local/`:

- **D-07 `s1-registry.sh`**: registry `3.1.2@digest` on 214:5000, internal CA (kept on the
  workstation), bcrypt auth, CA trusted on all VMs, weekly GC cron. Gate: push/pull/401/plain-HTTP 400/GC.
- **D-08 `s2-images.sh`**: builds the 9 `ea/*` images with the exact Dockerfiles/args of m1–m5 and
  pushes them, instead of `rename-to-ea.sh step1` (which re-tags pre-rename images that don't exist here).
  Gate compares push digest, registry digest and the vm-xb copy, Podman-aware.
- **D-09 `s3-gate.sh`**: `ea-tasks` durable with `x-max-priority=3` (read-only; never re-declared),
  bindings, Temporal namespace, cross-VM publish from vm-xa.

## S4: lifecycle (M2)

**D-10 `/var/ea/tasks` must pre-exist.** Docker's root daemon creates missing bind-mount sources;
rootless Podman can't (`mkdir /var/ea: permission denied`). `m2/install.sh` now creates it and gives it to `poc`.

**D-11 Leftover workflows flood the gate.** M1's tests leave workflows queued with no worker. Upstream
drained them only at gate time, after the new worker had already spawned 38 executors, which then broke
the V5 "zero survivors" check. Fix: `drain_pending()` runs before the worker starts.
Evidence: `s4-m2-podman-20261203-run4-readtoken.log` (V1–V5 PASS).

## S6/M3: executors

**D-12 Per-spawn read tokens (owner chose "option 1", 2026-12-03).** Upstream gives executors a static,
long-lived token (`LLM_WIKI_READ_TOKEN` / `GITHUB_READ_TOKEN`) that someone must renew by hand. The estate
mints a fresh GitHub App token per executor spawn, limited to `contents:read` + `metadata:read` on
`agent-roster` and `llm-wiki` only, expiring in ≤ 1 h.
- `services/lifecycle/internal/service/service.go`: mint when no static token is set; a static token
  still wins (rollback path).
- `deploy-v2/m3/issue-token.sh`: `TOKEN_PERMS` / `TOKEN_REPOS` scoping; JSON parsed with `sed` (the
  lifecycle image has no python).
- Verified scope: roster 200, wiki 200, demo repo 404, write 403, revoke OK.

**D-13 llm-proxy.** Upstream `proxy.js` only forwards to openrouter.ai and pins provider `friendli`,
and has no deploy home. Estate: `LLM_UPSTREAM` (any base URL), `LLM_UPSTREAM_KEY` (the proxy holds the
provider key; clients never see it), provider pin only when upstream is OpenRouter; new
`m3/llm-proxy/compose.yaml` started by `m3/install.sh`.

**D-14 `GH_OWNER` parametrisation (m3).** Catalog and agent repo URLs use
`${GH_OWNER:-arvisdev}/${CATALOG_REPO:-agent-roster}`. Other stages still hardcode `arvisdev` (D-23).

**D-15 Coder pushed empty branches (M3 B4 root cause).** `claude-coder/entrypoint.sh` cloned into
`/work/project` but ran Claude from `/`, so it edited nothing and pushed an empty branch. Fix: `cd` into
the clone before running the agent. Evidence: `s6-m3-podman-20261204-run2.log`, B4 PASS on
`task/m3b-154405` (commit `19c66c2`).

**D-16 Executor error messages lost (2026-12-04).** Lifecycle saves each executor's output to
`/var/ea/tasks/<task>.log` with `docker logs`, but captured only the CLI's stdout. `docker logs` replays the
container's stderr on its own stderr, so every exit reason ("clone failed", "claude CLI failed", …) was
dropped and failed tasks had empty logs. Fix (`services/lifecycle/internal/dockercli/dockercli.go`,
`Logs()`): capture both streams into one buffer, in order. Verified: M2 re-gate V1–V5 PASS
(`m0/evidence/s4-m2-podman-20261204-run5-logs-stderr.log`); the B4 task log now contains the coder's
`git push` output (stderr), 9 lines vs 2 before the fix (`/var/ea/tasks/m3b-161617.log` vs `m3b-154405.log`).

**D-17 No time limit on the coder agent (2026-12-04).** `claude -p` could run until the container TTL
reaped it (one debug run wandered for 12 min), leaving no reason in the log. Fix (`claude-coder/entrypoint.sh`):
wrap it in `timeout`, default = task TTL − 60 s (min 60 s) to leave time for commit + push, override with
`CLAUDE_TIMEOUT_S`; a timeout exits 2 with "claude CLI timed out after Ns". GNU `timeout` confirmed present
in the image (exit 124 on expiry). Verified: M3 re-run B4 PASS with the wrapper in place
(`origin/task/m3b-161617`, evidence `m0/evidence/s6-m3-podman-20261204-run3-coder-timeout.log`). The
timeout path itself has not been triggered live.

## Configuration choices

**D-18 Personal GitHub account.** `agent-roster` (mirror of upstream), `llm-wiki` (scaffold) and
`ephemeral-v2-demo` live under `SergioMEsteves`; GitHub App 5924110 (installation 185841799) is installed
on exactly those three. `ephemeral-v2-demo` is not owned by Sergio: only assistant-created test branches
are deleted there; gate output branch `task/m3b-154405` is kept.

**D-19 Model provider.** Abacus custom endpoint instead of OpenRouter (same provider as the build
assistant); `MODEL_DEFAULT=claude-sonnet-5`. **Open question for the owner:** upstream `service.go` carries
the directive "do NOT default to anthropic models (cost)".

**Secrets layout.** All secrets live on vm-xb under `/opt/ea/secrets` (dir 700, files 600, owner `poc`):
`app-key.pem`, `m3.env`, `llm-proxy.env`. Values are never printed or committed.

## Accepted and open gaps

**D-20 M4 gate G3 left failing on purpose (owner decision, 2026-12-04).**
G3 ("llm-wiki shallow clone") checks for a static `LLM_WIKI_READ_TOKEN` on the build workstation. D-12
removed that static token by design, so G3 cannot pass as written. The capability it protects works:
executors clone `llm-wiki` with their per-spawn token in M3 B1/B2 and in the M4 run itself (task
`b1-154745-1`). Decision, in Sergio's words: *"the architecture is functional and that's what matters"*;
making the gate pass artificially isn't productive. G3 stays FAIL in
`deploy-v2/m0/evidence/s5-m4-20261204-attempt2.log`. If upstream wants it green, the right fix is to have G3
mint a scoped App token at test time (same script as D-12) rather than restoring a static token.

**D-21 No embedding key (open, blocked on provider approval).** Hindsight runs `EMBEDDINGS=none`:
memory writes and exact reads work (G1/G2 PASS), but semantic search returns meaningless results. Abacus,
the only provider under the enterprise agreement, has no embeddings endpoint (404, probed 2026-12-04).
A key from another provider (OpenAI-compatible, 1536-dim model, default `text-embedding-3-small`) needs
sign-off first; Sergio is raising it internally. Until then memory search is degraded by design.

**D-22 trivy installed (2026-12-04).** M3 §5 and M5 §6 skipped the image secret/vulnerability scan
(R4 WARN) because trivy wasn't on the build workstation. Installed trivy **0.77.0** (latest release,
SHA-256 verified against the published checksums) into the `ea-ws` container, and added the same pinned,
checksum-verified install to the workstation image (`Projects/AI/ea-workstation/Dockerfile`) so it
survives a container rebuild. Not an upstream code change.

*First scan result (2026-12-04, M3 §5, `--scanners secret`):* `claude-coder` clean; **`hermes-ephemeral`
FAILS** with 4 hits, all inspected and judged false positives: (a) 2× CRITICAL "GCP service account" =
a code **comment** at line 42 of Hermes' own `agent/redact_secret_sources.py` (the secret-redaction module
describing the pattern it scrubs), present in the source tree and in an installer copy under
`/root/.hermes/installs/…`; (b) 2× MEDIUM JWT = **test fixture** strings in a third-party JS test file inside
the build-time pnpm cache (`/root/.hermes/cache/pnpm`, ~700 MB that shouldn't ship in the image anyway).
Upstream already skips `/root/.hermes/hermes-agent` in its M5 trivy sweep, but not in M3. Resolved by
D-24 (owner chose option 1, 2026-12-04).

**D-23 Smaller known issues (not fixed).**
- Hindsight `/health` returns 404 (the installer's probe uses `/healthz`, which works).
- `arvisdev` still hardcoded in `m3/tests/boot-time.sh:22`, `m5/install.sh:80,181`, `m5/compose.yaml:25`.
- `rename-to-ea.sh` lines 77/80/90 exec `rabbitmqctl`/`rabbitmqadmin` as root (same bug class as D-02).
- `render-inputs.py` doesn't emit `PVE_HOST`; appended to `m0/hosts.env` by hand after each render.
- H1 egress firewall not verified under Podman.
- The estate model key is shared with the build assistant for now; owner will supply a dedicated key later.
- S7 CoS profile not set up yet.
- Static `ea-wiki-read.token` (expires 2027-01-02) is no longer used by executors; can be revoked.

**D-24 `hermes-ephemeral` image cleanup + narrowed trivy exception (owner decision, 2026-12-04).**
Remediates the D-22 scan findings. Owner chose this over leaving the gate failing.
- *Image cleanup* (`deploy-v2/m3/hermes-ephemeral/Dockerfile`): the Hermes installer leaves its package
  download caches in the image: `/root/.hermes/cache/pnpm` (~390 MB) and `/root/.hermes/cache/uv`
  (~310 MB). They are build-time only and held the third-party JS test file with the 2 JWT fixture hits.
  Removed in the **same** `RUN` layer as the install (a later-layer `rm` would neither shrink the image nor
  hide the files from trivy's layer scan). Verified on a test image that `hermes --version` and
  `hermes chat --help` still work. `/root/.hermes/installs` was also tested for removal and **kept**: it is
  Hermes' committed runtime environment (removing it breaks `hermes` with "no dependency environment").
- *Scan exception* (`deploy-v2/m3/install.sh` §5): skip exactly one file, Hermes' secret-redaction module
  `agent/redact_secret_sources.py` (source tree + installer copy), whose explanatory comment matches
  trivy's GCP service-account rule. Narrower than upstream's own M5 §6 exception, which skips the whole
  `/root/.hermes/hermes-agent` tree. Every other file in both images is still scanned with `--exit-code 1`.
- *Verified (M3 run4, 2026-12-04):* full M3 install exit 0; §5 `trivy secrets = 0` for both
  `ea/hermes-ephemeral:1.0.0` and `ea/claude-coder:1.0.0`; B1 p50 1898 ms; B4 PASS (`task/m3b-164823`);
  rebuilt image runs `Hermes Agent v0.23.6`; `/root/.hermes/cache` now 5.6 MB. Image is still 4.91 GB
  (the Hermes source + bundled toolchains are ~2.6 GB); further slimming is out of scope.
  Evidence: `m0/evidence/s6-m3-podman-20261204-run4-trivy-cleanup.log`.

---

**D-25 manager catalog token (2026-12-04).** The M5 manager `git clone`s the agent roster on every request.
Upstream's roster is public; ours (`SergioMEsteves/agent-roster`) is private, so the manager needs a read token.
Owner chose to add `agent-roster` to the already-staged read-only PAT rather than make the repo public or mint
per-request App tokens. Verified: 200 on `agent-roster` and `llm-wiki`, 403 on a write attempt. It lives only in
the 0600 `.env` on vm-xa (212) and the container env of `ea-m5-manager`. Expiry 2027-01-02 is a renewal date to track;
the §6 env scan only flags `owner_token`/`github_pat` names, and the variable is `GITHUB_READ_TOKEN`, so it passes the
scan by name — flagged here so it's a conscious exception, not a hidden one.

**D-26 M5 compose adjustments (2026-12-04).** (a) `REPO_TARGET` was hard-coded `repos/ea-demo-repo`; now
`${REPO_TARGET:-repos/ea-demo-repo}` with the estate's value `repos/ephemeral-v2-demo` in 212's `.env`.
(b) The `cos` service sits in the same compose as gateway+manager but its profile dir (`/opt/ea/cos/...`) is created
by `m1-cos/install.sh`, which the runbook runs after M5 (S6 "then the CoS profile"). A plain `docker compose up -d`
on a fresh vm-xa would fail on the missing entrypoint. Put `cos` under `profiles: ["cos"]`; `m1-cos/install.sh`
runs `up -d cos` by name, which still starts it. Upstream never hit this because its vm-xa already had a CoS.

**D-27 M5 run1 findings (2026-12-04).** Evidence: `m0/evidence/s6-m5-podman-20261204-run1.log`.
- S1–S7 bring-up PASS; §4 E2E report `success`, survivors=0 — but the task log shows the **stub** executor
  (`{"event":"run"}`, sleeps to TTL, ~15 min). `select_executor_default` (§2') runs after §4 in `main()`, so the
  E2E never exercised a real agent. Upstream's signed run shows the same 15-min pattern.
- F1/F2 FAIL ("report never landed within 900s"): with GitHub blocked, lifecycle `/spawn` hangs minting the
  per-spawn App read token (issue-token.sh, 30 s) → worker HTTP client times out (30 s) → activity fails twice →
  `TaskWorkflow` returns an error **without publishing a failure response**, so the manager never writes a report.
  No leaked containers (survivors=0). Upstream passed because it used static read tokens (no mint at spawn).
- F3/F4 CHECK (fault didn't bite): the hermes executor finishes in ~3 s (hydrate + self-report; the real agent
  runtime launch is still a placeholder in `m3/hermes-ephemeral/entrypoint.sh`), so kill -9 / short TTL never land.
  Upstream recorded the same as "policy: recover-and-complete".
- F5 PASS. §6 hardening and §7 docs lock not reached (install exits after §5).

**D-28 failure response on workflow error (2026-12-04, owner-approved).** Root cause from D-27: the response to
`ea-tasks.response` is published only at the end of `executes_activity`. If the activity errors earlier (spawn
hang, validation), Temporal retries it once and the workflow returns the error, and nobody tells the requester.
Fix: on that error path `TaskWorkflow` runs `publish_failure_activity` (1-min timeout, 3 attempts), which tries
an idempotent reap and publishes a correlated `failed` response; the workflow still ends in error so Temporal
history stays truthful. Success path unchanged. Tests: 2 workflow tests (Temporal test suite: failure ⇒ exactly one
failed response after 2 attempts; success ⇒ none) and 2 activity tests. Image `ea/worker` / `ea/lifecycle` 1.0.0
rebuilt and rolled onto vm-xb. Owner decisions recorded with it: the E2E's use of the stub is accepted for now
(real-agent E2E later); F3/F4 accepted as CHECK until the real agent runtime launch exists, matching upstream.

**D-29 M5 §6 trivy remediation (2026-12-04, owner-approved "yes, OK for both").**
- Finding (run2): every image had fixable HIGH findings. 8 Debian-13 images: OpenSSL 3.5.9 → 3.5.10
  (CVE-2026-107494, CVE-2026-124709, QUIC DoS), fixed by Debian after our S2 build. claude-coder (`node:22-slim`,
  Debian 12): pam / zlib / zstd. Its Dockerfile was the only one without `apt-get -y upgrade`. hermes-ephemeral
  also hit the known `redact_secret_sources.py` false positive (D-24), because M5 §6 lacked M3 §5's skip.
- Fix (one root cause: stale base packages, no app code change):
  1. `m3/claude-coder/Dockerfile`: add `apt-get -y upgrade`, matching the other 8 images.
  2. `m5/install.sh` §6: add the single `--skip-files '/root/.hermes/installs/**/agent/redact_secret_sources.py'`
     that M3 §5 already uses. Nothing else is skipped.
  3. `local/s2-images.sh`: `NO_CACHE=1` → `docker build --no-cache --pull`, so the apt layer is really re-run.
  4. `local/m5-d29-rebuild.sh`: rebuild all 9 → push + S2 digest gate → redeploy vm-xb (topic-bridge, lifecycle,
     worker + executor images), vm-xa (gateway, manager), hindsight (api) → check that every running container uses
     the new build → trivy pre-check with M5 §6's flags → M5 re-run from §4 (rebuild ⇒ §4 regression re-run).
     Evidence: `m0/evidence/m5-d29-rebuild-<date>.log`, `s2-images-ditb-v1-<date>.txt`, `s6-m5-podman-20261204-run3.log`.
- Run log:
  - Attempt 1 stopped at the first build (topic-bridge) on a transient apt mirror error (exit 100). A manual rebuild
    succeeded with libssl3t64 3.5.10-1~deb13u1. Nothing was pushed.
  - Attempt 2: all 9 images rebuilt, pushed to the registry, S2 gate 9/9 digest-identical PASS. Loading onto vm-xb then
    failed with `no space left on device`: vm-xb's 30 G root disk was 96% full, mostly from 12 untagged, superseded image
    layers left by earlier builds (hermes-ephemeral alone is ~3.4 GB). I removed only those untagged images
    (`podman image prune`; no container used them), which took the disk to 84%. Running services were untouched; vm-xb
    still ran the old images.
  - Script change: on vm-xb the deploy step now retags the fresh image that the S2 gate already pulled from the registry,
    instead of sending a second ~4 GB copy over ssh. It prunes untagged images before restarting services and can resume
    with `D29_FROM=2`.
  - Follow-up finding (not fixed): the vm-xb 30 G disk is tight for the executor images. Each hermes-ephemeral rebuild
    adds ~3.4 GB until pruned. Recommend growing the vm-xb disk or adding a prune step to the image pipeline.
  - Attempt 3: images redeployed on all 3 hosts (vm-xb disk 71%). The check that running containers use the new build
    reported a false BAD on all 11, because it compared build time with the start of the resumed run. Every running
    image's build timestamp matched the fresh build exactly. I fixed the check to compare against the fresh build itself
    (`8d4c5fa`).
  - Attempt 4 (`D29_FROM=4`): deployed-image check 11/11 OK. trivy pre-check 9/9 clean; hermes-ephemeral's
    remaining Python/Node package findings were accepted as in M3/D-24. The claude-coder scan took about 2.5 h, mostly
    a slow trivy database/registry fetch. M5 run3 then died at §0 with `ssh: connect to host 192.168.1.211 port 22:
    Connection refused` during a network outage on the laptop side. 211 kept running throughout: uptime 12 d, all
    containers up 3–4 d. No estate change.
  - **M5 run4 (2026-12-08, `M5_FROM=4`): exit=0.**
    - §4 E2E OK (status=success, survivors=0). It still runs on the stub executor because §2' runs after §4 (order
      kept by owner decision).
    - §2' executor default = hermes.
    - §5: F1/F2 PASS, F3/F4 CHECK (accepted), F5 PASS.
    - §6 trivy 9/9 clean, env review clean.
    - §7 docs-closeout template prepared. The owner still has to lock the boxes in `m5/decision-log.md`, then sign
      TP-M5.
    - Evidence: `m0/evidence/s6-m5-podman-20261204-run4.log`.
  - Minor, not fixed: M5 §4 calls `temporal workflow list --type …`, a flag the installed Temporal CLI doesn't have.
    This gives a harmless WARN ("not yet listed"); it also appeared in run1. Follow-up: switch to `--query
    "WorkflowType='TaskWorkflow'"`.
**D-30 Dedicated estate model key (owner decision, 2026-12-08).**
- The owner saved a dedicated Abacus key as `estate.key` in the workstation secrets. It differs from the
  build-assistant key the estate shared until now (D-23); compared by sha256 prefix only.
- Smoke-tested before staging with 8-token completions: `/v1/messages` 200 and `/v1/chat/completions` 200 on the
  estate's Abacus endpoint.
- Staged on vm-xb by streaming it over ssh stdin (umask 077): `llm-proxy.env` `LLM_UPSTREAM_KEY` and `m3.env`
  `ANTHROPIC_API_KEY`/`MODEL_API_KEY`. Files 0600 poc; the previous files are kept as `*.bak-20261208175757` on the VM.
- Recreated `ea-llm-proxy-llm-proxy-1` and `ea-m2-lifecycle-1` so they pick up the new env (both env-file only).
  The proxy log shows "server-side key"; a completion via `127.0.0.1:9999` returned 200; the lifecycle log has no errors.
- Rollback: restore the `.bak` files, then recreate the same two containers.

**D-31 llm-proxy crash on OpenAI-style requests (2026-12-08).**
- The S6 pre-flight saw the proxy restarting: `TypeError [ERR_HTTP_INVALID_HEADER_VALUE]: Invalid value "undefined" for header "anthropic-version"`. Only Anthropic-style clients (claude-coder) send that header; the CoS (Hermes, OpenAI chat-completions) does not, so every CoS request killed the proxy.
- Fix in `m3/llm-proxy/proxy.js`: build upstream headers from what is present only; when the proxy has no server-side key it also passes through the client `authorization`.
- Deployed to vm-xb `/opt/ea/llm-proxy/proxy.js` (previous kept as `proxy.js.bak-d31`), recreated. Verified: chat-completions `zai-org/GLM-5.3-Flash` 200, `claude-sonnet-5` 200, Anthropic `/v1/messages` 200, RestartCount 0.

**D-32 CoS profile wiring for this estate (2026-12-08).**
- Upstream CoS assumed OpenRouter: the entrypoint set `model.provider openrouter` and copied a raw `OPENROUTER_API_KEY` into the profile, and `stage-openrouter-key.sh` copied the provider key from vm-xb onto vm-xa. That contradicts M1 §5 (the CoS holds only the llm-proxy CoS token), and Abacus rejects `z-ai/glm-5.3-flash` (400 "Invalid model"; its id is `zai-org/GLM-5.3-Flash`).
- `version 2/cos-profile/cos-entrypoint.sh`: the cos and default profiles use `provider custom`, `base_url ${MODEL_API_BASE}/v1`, `api_key ${MODEL_API_TOKEN}`, model `${MODEL_DEFAULT}`. The CoS never sees a provider key; the proxy signs upstream (D-30 key).
- `m5/compose.yaml` cos service: dropped `OPENROUTER_API_KEY`; `MODEL_DEFAULT: zai-org/GLM-5.3-Flash` (the owner's GLM-5.3-Flash choice for the manager/CoS, Abacus naming). `stage-openrouter-key.sh` is not used.
- `m1-cos/install.sh`: `GH_OWNER` replaces hardcoded `arvisdev` (roster clone; wiki URL in the staged entrypoint); the private roster is cloned with the staged `git-credentials` and fails clearly if that file is missing; `docker compose --profile cos up -d cos` (needed since D-26); the assertion-6 env dump now brings back key names only, never values; allow-list adds `HERMES_HOME` (a path, D12) and the denial list adds `OPENROUTER_API_KEY LLM_UPSTREAM_KEY RABBITMQ_PASS AGENT_LIST_READ_TOKEN`.
- `m1-cos/stage-repo-read-token.sh`: `-` reads the PAT from stdin (piped over ssh), file chowned to poc. Staged with the existing read-only fine-grained PAT (D-25 token, now also the CoS repo-read credential).
- Run: `m0/evidence/s6-m1-cos-20261208-run1.log`, §1–§3 exit 0, assertion 6 PASS (both ways). Container `ea-m5-cos` up; self-report agent_repo/llm-wiki/hindsight all true; `:8084` gives 401 without a token and 200 with the session token; doctor: "cos: gateway running, zai-org/GLM-5.3-Flash". Model route verified separately (a Hermes chat through the proxy from vm-xa completed).
- Open quirk (not blocking): `hermes -p cos chat -q` run via `docker exec` inside the container reports "Gateway connection timed out" although the gateway is running. The supported path is the Desktop remote connection (S7); revisit if the Desktop also fails.
- Hermes security audit warns that the CoS runs as root inside its container (upstream design, same as executors). Logged for v2 hardening.

**Owner decisions on the remaining §7 items (2026-12-08):**
- D-19: keep `MODEL_DEFAULT=claude-sonnet-5` for the POC; tweak models once the architecture is verified.
- D-23: the small known issues are accepted for the POC ("Accept for POC and lets get testing").
- D-29: vm-xb disk stays 30 G; dangling images are pruned before each redeploy ("accept cleaning").

- §7 (2026-12-08): owner decisions for this estate are pre-filled in `m5/decision-log.md` (section "Estate `ea-ditb-v1`"). Five items are left for the owner, including TP-M5 sign-off.
- Note: rebuilding hermes-ephemeral re-runs the Hermes installer, so the agent runtime version may move (it was
  v0.23.6). The resulting version is recorded with the run3 result.

## Change log

| Date | Entry |
|---|---|
| 2026-11-25 | D-01–D-04 (M0 fresh-estate fixes) |
| 2026-12-03 | D-05, D-06, D-10, D-11, D-12–D-14 |
| 2026-12-04 | D-15 (B4 PASS); M3 B1–B5 all PASS; S5 attempt 2: G3 accepted as failing (D-20); D-16, D-17 written; trivy installed (D-22), first scan flags hermes-ephemeral (false positives, pending); D-16/D-17 verified and committed; embedding key on hold pending provider approval (D-21); file created |
- 2026-12-08: D-30 estate key staged + verified; §7 owner decisions recorded (sonnet default kept, D-23 accepted for POC, prune-not-grow on vm-xb).
- 2026-12-08: TP-M5 signed by owner. S6: D-31 proxy header crash fixed; D-32 CoS wiring; m1-cos §1–§3 exit 0, CoS up on vm-xa:8084. Next: owner Desktop connection (S7), then `--gate`.
- 2026-12-09: D-33 Desktop URL http (S7 connection works, CoS answers); D-34 Hindsight test entries cleared (backup kept); D-35 owner directs migration GitHub → Azure DevOps (plan in `ADO-MIGRATION.md`).
- 2026-12-10: D-35 applied: ADO repos created/mirrored, read/write split proven, code + env switched, lifecycle/worker/manager/cos redeployed (CoS boots with roster + wiki from ADO). ADO executor gate PASS (G1 hermes hydration, G2 coder push, G3 read-only enforced).
- 2026-12-10: D-36 v1 KB mechanical cleanup (53,662 → 16,636 rows); triage deferred by owner. Owner also deferred GitHub retirement ("let's wait for a bit") and the company-repo comparison ("until we have a proper project to compare").
- 2026-12-11: D-39 applied: hermes executor now runs a real one-shot Hermes agent on the brief; TC-M5-02 re-run PASS with a real deliverable (task 14d98aff), failure path reports `failed`.
- 2026-12-11: Owner decision after the upstream comparison (`UPSTREAM-COMPARISON-2026-12-11.md`): no blind reinstall; catch up in place — (1) roster v2, (2) rebase, (3) H1 egress, (4) TP-V2-M1 gate, (5) move to the ADR-0004 deployment method (Ron's direction); document everything found. D-41 + D-42 applied.
- 2026-12-11: ADR-0004 decisions — reuse 204, IPs .215–.218, fresh hindsight, internal CA. D-43 opened.
- 2026-12-11: D-44 applied: P2 shared spine up (hindsight .215 S1–S3 PASS, registry .216 S1–S4 PASS, both re-runnable, containers healthy).
