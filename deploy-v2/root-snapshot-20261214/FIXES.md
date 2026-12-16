# Root-install fixes (applied on top of upstream 887bc28)

Each entry = one minimal fix, its own commit, logged for the architect.
Everything not listed here is upstream as-is.

## F1 — project/xa + project/xb `REPO_ROOT` off by one level

- **Upstream code (since b1a9d1e, 2026-12-02):** `REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"`
  in `deploy-v2/project/xa/install.sh:44` and `deploy-v2/project/xb/install.sh:43`.
  `SCRIPT_DIR` is `deploy-v2/project/xa`, so `../..` = `deploy-v2/`, and every later
  path (`$REPO_ROOT/deploy-v2/project/hosts.env`, `$REPO_ROOT/services/...`) points at
  `deploy-v2/deploy-v2/...`.
- **Symptom:** `FAIL: deploy-v2/project/hosts.env missing (copy hosts.env.example)` before any VM contact.
- **Reference:** the sibling shared scripts get it right — `shared/hindsight/install.sh:56-57`
  (`DEPLOY_V2=$SCRIPT_DIR/../..`, `REPO_ROOT=$DEPLOY_V2/..`).
- **Fix:** `../..` → `../../..` in both files (1 line each).
- **Verified:** with the fix, xa loads hosts.env, builds gateway/manager, loads them on the
  Xa VM, stages the vault-derived .env (vault reads OK), and reaches §3 compose up;
  xb loads, verifies docker on Xb, reaches §2 image build.

## F2 — shared/hindsight + shared/registry read the vault via the non-raw endpoint (R4, R6)

- **Upstream code (since b1a9d1e, 2026-12-02):** `vault_get` in `deploy-v2/shared/hindsight/install.sh:114`
  and `deploy-v2/shared/registry/install.sh:106` call `GET /api/v3/secrets/<key>`.
- **Symptom:** `curl: (22) … 404` → JSONDecodeError → `HINDSIGHT_DB_PASS unavailable` / `REGISTRY_USER unavailable`.
- **Mechanism:** the non-raw endpoint only serves legacy E2EE projects ("Blind index for project … not found");
  probe matrix: non-raw prod/production 404, raw prod/production 200 → endpoint, not env slug.
- **Reference:** the sibling project scripts use `/api/v3/secrets/raw/<key>` (`project/xa/install.sh:104`,
  `project/xb/install.sh:126`); the raw response has the same `.secret.secretValue` shape the parser expects.
- **Fix:** `/api/v3/secrets/` → `/api/v3/secrets/raw/` (1 line each + the hindsight doc comment).
  `environment=prod` left as upstream (the project has both `prod` and `production`).
- **Verified:** hindsight re-run passes `prereqs` (vault reads OK) and reaches the image build (R5).
  Log: `hindsight-f2.log`.

## F3 — shared/hindsight builds with a Dockerfile that does not exist (R5)

- **Upstream code (since b1a9d1e):** `deploy-v2/shared/hindsight/install.sh:173-175`
  `docker build services/hindsight-api -f services/hindsight-api/Dockerfile` (fallback: no `-f` at all).
- **Symptom:** `failed to read dockerfile: open Dockerfile: no such file or directory`.
- **Mechanism:** the only hindsight Dockerfile in the repo is `deploy-v2/m4/hindsight/Dockerfile.api`.
- **Reference:** sibling `deploy-v2/m4/install.sh:160` — `docker build -f "$M4/hindsight/Dockerfile.api" "$REPO_ROOT/services/hindsight-api"`.
- **Fix:** point both build lines at `deploy-v2/m4/hindsight/Dockerfile.api` (context unchanged).
- **Verified:** hindsight component PASS — image built + loaded, pg healthy, smoke S1 /healthz, S2 scope
  write/recall/read-back, S3 pgvector all PASS. Log: `hindsight-f3.log`. (Script notes UFW inactive on the VM.)

## F4 — shared/registry smoke S3 takes the pre-push index digest on a containerd image store (R14)

- **Upstream code (since b1a9d1e):** `deploy-v2/shared/registry/install.sh:335`
  `digest = docker inspect {{index .RepoDigests 0}}` after `docker push`.
- **Symptom:** `S3 push/pull/delete round-trip (pull by digest) : FAIL`.
- **Mechanism:** on the containerd image store (Docker Desktop 29.9.3 here; estate VMs 29.7.2 are the same), RepoDigests
  keeps busybox's multi-arch **index** digest (`a46257e0…`). The push sends only the amd64 manifest (`a46257e0… -> f97baa53…`),
  so `pull @a46257e0…` = not found. `pull @f97baa53…` = OK.
- **Reference:** the same smoke function already talks to the registry API with curl (`--cacert "$cacert" -u …`) for
  S1, S2 and the S3 delete. The fix reads the digest the same way.
- **Fix:** read `Docker-Content-Digest` from `HEAD /v2/ea/smoke/manifests/<tag>` (manifest + index Accept types). Works on both image stores.
- **Verified:** registry re-run S1, S2, **S3 (digest f97baa53…)** and S4 all PASS. Log: `registry-f4.log`.
- **Note (my probe, not upstream):** the first F4 run reported "no digest". Cause: I had deleted the `f97baa53…`
  manifest during the R14 probe. registry:2 `blobdescriptor: inmemory` cache then 404'd re-pushes of that same digest until
  a container restart. Shown by: HEAD 404 → `docker restart ea-registry` → re-push → HEAD 200; a fresh image (alpine) was 200 at once.
  Probe tags deleted and the registry restarted clean before the verifying run.

## F5 — shared/registry EXIT trap expands a function-local after it is gone (R15)

- **Upstream code (since b1a9d1e):** `smoke()` has `local cacert=…` (`install.sh:321`) and `trap 'rm -f "$cacert"' EXIT` (`:323`), with `set -u` (`:53`).
- **Symptom:** after `=== shared/registry install complete ===`: `line 1: cacert: unbound variable` → rc 1 → verdict FAIL.
- **Mechanism:** the single-quoted trap is expanded at script exit, when `smoke()`'s local is out of scope.
  Minimal repro (bash 5.3.9): `set -euo pipefail; f(){ local x=/tmp/a; trap 'rm -f "$x"' EXIT; }; f` → `x: unbound variable`, rc 1.
- **Fix:** `trap "rm -f '$cacert'" EXIT`. The path is expanded when the trap is set (it is a fixed `/tmp/ea-registry-ca.<pid>.crt`, no quotes in it).
- **Verified:** repro with the fixed form → rc 0, temp file removed. Registry component **PASS, rc 0**, S1-S4 PASS, no new
  `/tmp/ea-registry-ca.*` left. (The two leftovers in ea-ws are from earlier failing runs; removed.) Log: `registry-f5.log`.

## F6 — project/xa + project/xb stage the whole vault JSON response as each secret value (R9)

- **Upstream code (since b1a9d1e):** `vault_get` in `project/xa/install.sh:103-104` and `project/xb/install.sh:125-126`,
  plus `vault_get_soft` in `project/xa/install.sh:118-119`, `printf` the raw body of `GET /api/v3/secrets/raw/<key>`.
- **Symptom:** every staged value in the 0600 `.env` files was a ~600-char JSON object (checked by length/shape only).
- **Mechanism:** Infisical's raw endpoint returns `{"secret":{…,"secretValue":"…"}}`. Nothing extracts the value.
- **Reference:** the shared scripts' parser, `python3 -c 'import json,sys; print(json.load(sys.stdin)["secret"]["secretValue"])'`
  (`shared/hindsight/install.sh:116`, `shared/registry/install.sh:108`).
- **Fix:** pipe the curl output through that same parser in all three functions. The `|| die` and empty-value checks are unchanged
  (pipefail makes a curl failure still die).
- **Verified (xa):** staged `/opt/ea/deploy-v2/project/ditb/xa/.env` now has 22 keys, all plain values (none start with `{`;
  e.g. RABBITMQ_PASS len 43, AGENT_LIST_READ_TOKEN len 93). xa then stops at R12 (unchanged). xb is verified when it runs. Log: `project-xa-f6.log`.

## F7 — project/xa roster clone is anonymous; a private agent-roster cannot be cloned (R11)

- **Upstream code (since b1a9d1e):** `project/xa/install.sh:175-181` clones `https://github.com/$GITHUB_ORG/<roster>.git` with no credentials.
- **Symptom:** `fatal: could not read Username for 'https://github.com'` → WARN → CoS has no roster.
- **Reference:** the same token is already vault-staged for the manager as `GITHUB_READ_TOKEN` (`project/xa/compose.yaml:35`). The
  x-access-token URL injection is copied verbatim from `m4/install.sh:282` and `m3/hermes-ephemeral/entrypoint.sh:53`.
- **Fix:** read `AGENT_LIST_READ_TOKEN` with `vault_get_soft`. If it is set, clone via `https://x-access-token:<tok>@github.com/…`, then
  `git remote set-url origin` back to the token-free URL (no token at rest in `.git/config`). stderr is redacted. If the token
  is missing, it behaves exactly as upstream (anonymous, WARN only).
- **Verified:** clone OK, origin = `https://github.com/SergioMEsteves/agent-roster.git`, HEAD f704e4b. CoS self-report
  `agent_repo:true`. 0 unredacted token occurrences in the logs. Logs: `project-xa-f7.log`, `project-xa-f7-rerun.log`.

## F8 — project/xb m3.env non-empty check uses `+` in a BRE (R10)

- **Upstream code (since b1a9d1e):** `project/xb/install.sh:295` `grep -q '^$mk=..+'`. In POSIX basic regex `+` is a literal character,
  so the check fails for every real value: `echo K=abc | grep -c '^K=..+'` → 0.
- **Symptom (first snapshot):** `m3.env staged with empty/missing keys: GITHUB_APP_ID …` with all keys present.
- **Fix:** `grep -Eq` (ERE). Same pattern, now meaning what the comment says. Checked: `K=abc` → 1, `K=a` → 0, `K=` → 0.
- **Verified:** with F6 (plain values) + F8, project-xb §3 → `OK - §3 staged (compose + vault-derived .env + m3.env + App key present)`.
  Log: `project-xb-f8b.log`.

## F10 — project/xb compose: pids cap moved into `deploy.resources.limits` (R19)

- **Upstream code (since 0d88266, ADR-0005 D-pair-crash-domain):** all 6 services set `pids_limit: ${EA_PIDS_LIMIT:-512}` next to a
  `deploy.resources.limits` block (memory/cpus). Docker Compose rejects the whole file:
  `can't set distinct values on 'pids_limit' and 'deploy.resources.limits.pids'` (Compose 2.40.3 on Xb and 5.8.0; `podman compose` delegates to the
  same docker-compose plugin, `WORKING-STATE.md:771`).
- **Fix:** drop `pids_limit`, add `pids: ${EA_PIDS_LIMIT:-512}` inside each existing `limits:` block. Same cap, same variable, same per-service scope.
- **Verified:** `docker compose config -q` OK with the staged `.env`; through `podman compose`, all 6 services resolve to `pids: 512`.
  In the F10 run the compose project loaded and `ea-ditb-rabbitmq` was created and started (`project-xb-f10.log`). The next failure is R20, not the file.

## F9 — project/xb §5 starts the broker and waits for it before declaring topology (R18)

- **Upstream code (b1a9d1e/abab923):** `main()` runs `declare_topology` (§5, mgmt-API curls) before `bring_up` (§6), the only step that starts
  `rabbitmq`. On a fresh Xb the first curl is refused and the script exits under `set -e` with no message; `/tmp/rmq-cfg` (broker creds) is left behind.
- **Fix:** at the top of `declare_topology` (after the check-only guard): create `ea-net` if missing (same command as m0), `compose up -d rabbitmq`,
  then poll `rabbitmq-diagnostics -q ping` 40×3 s. The `main()` order and the declare itself are unchanged; §6 then finds rabbitmq already running.
- **Sibling reference:** `m0/install.sh:401-449` `deploy_rabbitmq`: network → compose up → ping loop 40×3 s → `declare_topology`.
- **Verified (`project-xb-f11.log`, with F11):** `OK - §5 broker topology declared (agent.tasks + ea-tasks x-max-priority=3 + binding + dlq + response)`;
  §6 `Container ea-ditb-rabbitmq Running` → `Healthy`; `/tmp/rmq-cfg` removed.

## F11 — project/xb rabbitmq runs as the image's `rabbitmq` user (R20)

- **Upstream code:** the `rabbitmq` service runs as the image default (root, then `su-exec rabbitmq`). Health checks and `exec` run as root. If one runs
  before the server writes `.erlang.cookie`, the CLI creates it 0400 root:root and the server dies with `eacces`. Podman runs the first health check at
  +0.1 s, so a fresh broker never survives under ENGINE=podman. F9's immediate ping triggers it under docker too. Isolation table in SNAPSHOT R20.
- **Fix:** `user: rabbitmq` on the service (one line + comment). Server, health check and exec then share one owner of the cookie.
- **Trade-off:** the image's root-only `chown` of `/var/lib/rabbitmq` is skipped. Not needed on a new named volume (the image dir is already 100:101).
- **Verified:** throwaway test (podman + docker, named volume + health check + immediate ping) → server up, ping OK. Live run (`project-xb-f11.log`):
  broker stays up and healthy; §5 and §6 pass.

## F12 — project/xb topic-bridge gets its environment (R21)

- **Upstream code (b1a9d1e → 887bc28):** the `topic-bridge` service has no `environment:` block; the binary exits `RABBITMQ_URL is required`
  (`services/topic-bridge/cmd/adapter/main.go:273-278`) in a restart loop, so `ea-tasks` has 0 consumers.
- **Fix:** the six variables from the pre-V2 `m1/compose.yaml:9-19` (RABBITMQ_URL, TEMPORAL_ADDR, TEMPORAL_NAMESPACE, TASKS_EXCHANGE, TASKS_QUEUE,
  DLQ_QUEUE), same values. RABBITMQ_URL uses `${RABBITMQ_PASS}` from the vault-derived `.env`, exactly like the worker's line in the same file.
- **Verified (`project-xb-f13.log`):** bridge `connected; consuming ea-tasks (exchange agent.tasks, prefetch=1, manual ack), DLQ ea-tasks.dlq`;
  re-run smoke `broker : ea-tasks declared (x-max-priority=3), consumers=1 : PASS`.

## F13 — project/xb worker + lifecycle on `ea-net` (R22)

- **Upstream code:** `worker` and `lifecycle` have no `networks:` key, so they land on the project default network. The `temporal`/`rabbitmq` aliases
  live only on `ea-net`. The worker restart-loops on `lookup temporal`.
- **Fix:** `networks: ea-net` with aliases `[lifecycle]` / `[worker]`, the same shape as the other four services. Sibling: pre-V2 `m2/compose.yaml`
  put every service on `ea-net` (`networks: default: external, name: ea-net`).
- **Verified (`project-xb-f13.log`):** worker `Started Worker Namespace default TaskQueue ea-tasks`, lifecycle healthy, `ea-tasks.response` 1 consumer,
  0 restarts on all 6 containers.

## F14 — project/xb temporal smoke uses the real container name (R24)

- **Upstream code (`project/xb/install.sh:420/422`):** execs `ea-${PROJECT_NAME}-temporal-1`; compose pins `container_name: ea-${PROJECT_NAME}-temporal`.
- **Fix:** drop the `-1` (both lines). Same commands, same fallback.
- **Verified:** `podman exec ea-ditb-temporal temporal operator cluster health` → `SERVING`. Full run: see below.

## F15 — project/xa AGENT_LIST_REPO uses the repo name only (R25)

- **Upstream code (`project/xa/install.sh:203`, b1a9d1e):** `https://github.com/$GITHUB_ORG/${ROSTER_REPO}` with ROSTER_REPO in `owner/repo` form
  (`inputs.yaml.example:117`) → `…/SergioMEsteves/SergioMEsteves/agent-roster`; the manager's catalog clone 404s.
- **Fix:** `${ROSTER_REPO##*/}`, the exact expression the same function already uses for the roster clone at `:182`.
- **Verified:** project-xa PASS (`project-xa-f15-1.log`, first try); `docker exec ea-ditb-manager printenv AGENT_LIST_REPO` →
  `https://github.com/SergioMEsteves/agent-roster.git`; the e2e request is now accepted (`task_id=a57050af-…`, `project-xb-f15.log`).
  It then fails further on (R26).
- **Revised (owner decision: use the architect's public `arvisdev/agent-roster`):** the `##*/` strip meant `ROSTER_REPO`'s owner was ignored and
  `GITHUB_ORG` substituted, so `roster: arvisdev/agent-roster` would still clone `SergioMEsteves/agent-roster`. Both `:182` (upstream's roster clone)
  and `:203` now use the full documented `owner/repo` form (`https://github.com/${ROSTER_REPO}.git`); `:203` reuses `$roster_url`, so the CoS
  checkout and the manager can't diverge. Inputs set to `ROSTER_REPO=arvisdev/agent-roster`, no `ROSTER_REF` pin; operator removed the stale
  `/opt/ea/cos/roster` on Xa (the clone is `test -d … ||`).
  Verified (`project-xa-f15b.log`): PASS; manager `AGENT_LIST_REPO` and CoS roster origin both `https://github.com/arvisdev/agent-roster.git` @ f704e4b.
  Full e2e green afterwards (`project-xb-alias230.log`, see R28).
## F16 — lifecycle passes executor env by name, not via `--env-file` (R26)

- **Upstream code:** `b4e34b1` (12-12) moved executor env into a 0600 `--env-file` and rejects any value containing a newline
  (`services/lifecycle/internal/dockercli/dockercli.go`). `b5ca1f3`/`3b62b13` (12-13) made BEHAVIORAL_SPEC always multi-line (spec + `## Work package`
  + brief, `services/manager/main.go:381-383`). Result: every spawn → `500 … contains a newline, which --env-file cannot carry`.
- **Fix:** keep the security intent (no secret values in argv / `/proc/<pid>/cmdline`) with a carrier that has no line format:
  the values go into the docker client's own process env (`cmd.Env`) and argv carries only `-e KEY` (docker and podman read the value from the
  client env). `/proc/<pid>/environ` is owner-only, like the 0600 file was. Env-file write/remove and the newline check are removed;
  `run()` gains a `runEnv()` variant, every other call is unchanged.
- **Test:** new `dockercli_test.go` — a fake `docker` shows a multi-line spec arrives byte-exact, neither the spec nor a secret is in argv,
  no env-file is written. `go test ./...` for lifecycle green in `golang:1.26` (the Dockerfile's build image).
- **Verified (`project-xb-f16.log`):** spawn succeeds (`container_id ad22c42a…`), the executor runs and is reaped; workflow `Completed`.
  The task then fails inside the executor (R27).

## F17 — CoS model config from the estate's model inputs, not a hardcoded OpenRouter GLM (R31)

- **Upstream code:** `version 2/cos-profile/cos-entrypoint.sh` sets `model.default z-ai/glm-5.3-flash` + `model.provider openrouter` for the `cos`
  and `default` profiles, and mirrors only `OPENROUTER_API_KEY` into `/root/.hermes/{,profiles/cos/}.env`. The estate model is Abacus
  (`inputs.yaml` model: `provider abacus`, `access_mode anthropic`, `upstream_url`, `default claude-sonnet-5`); `inputs.yaml.example:142-143`
  says the platform never hardcodes a provider. Desktop chat → `provider_not_configured`.
- **Fix (3 files, additive):**
  - `cos-entrypoint.sh`: `set_model()` picks the provider from `MODEL_ACCESS_MODE` (the same key/values the llm-proxy reads,
    `m3/llm-proxy/proxy.js`; staged by `project/xb/install.sh:268-271`). `openrouter` (the default when unset) = the previous behaviour.
    `anthropic` / `openai-compatible` → Hermes `custom` provider: `base_url=$MODEL_UPSTREAM_URL`, `api_mode` `anthropic_messages` /
    `chat_completions`, `key_env PROVIDER_API_KEY` (Hermes `runtime_provider_custom.py` key_env support). Model = `MODEL_DEFAULT`, fallback
    the old GLM. `stage_key` also mirrors `PROVIDER_API_KEY` and writes to `$HERMES_HOME` when it isn't `/root/.hermes` (D12 moved it to `/state`).
  - `project/xa/install.sh` stages `MODEL_ACCESS_MODE` + `MODEL_UPSTREAM_URL` into the Xa `.env` next to `MODEL_DEFAULT`;
    `project/xa/compose.yaml` passes them to the CoS (allow-list `m1-cos/install.sh:128` is a prefix set that already covers `MODEL_*`; smoke PASS).
- **Why direct upstream, not the compose's `MODEL_API_BASE` (llm-proxy on Xb :9999):** no project installer starts the proxy (only
  `restart-stack.sh:72`); `.218:9999` has no listener. Direct calls to the upstream from the CoS return 200 on both `/v1/messages` and
  `/v1/chat/completions`. If the architect wants all model traffic through the proxy, `MODEL_UPSTREAM_URL` is the one value to repoint.
- **Verified:** both profiles' config: `custom` / `claude-sonnet-5` / `https://pccarx-szqzrq.abacus.ai` / `anthropic_messages` / `key_env`.
  `PROVIDER_API_KEY` present in `/state/.env` and `/state/profiles/cos/.env`. `hermes chat` with the live profile config → `PONG`.
  project-xa: first run FAIL `health=starting` (R17 — CoS was recreated), re-run PASS (`f17-19/project-xa-rerun.log`).

## F18 — executor + CoS reach the shared hindsight (R30)

- **Upstream code:** project/xb's `m3.env` heredoc (`install.sh:282-289`) has no `HINDSIGHT_URL`, so lifecycle's passthrough gives executors
  none (`"hindsight": "false"` in every self-report). Precedent: `m4/install.sh:214-230` adds it to `m3.env`. The CoS had one, but on `:8082`
  (m4 single-VM port); the shared hindsight VM publishes `:8081` (`shared/hindsight/install.sh:87`; `comm-check.sh:89 PORT_HINDSIGHT=8081`).
- **Fix:** `PORT_HINDSIGHT` (default `${PORT_MEMORY:-8081}`, the shared installer's own key) in project/xb + project/xa; `HINDSIGHT_URL=http://$IP_HINDSIGHT:$PORT_HINDSIGHT`
  in `m3.env`; the Xb egress allow-list (`ea-egress-firewall.sh`) takes `HINDSIGHT_PORT` (default 8082 = unchanged for m4 callers); the CoS
  compose URL uses `${PORT_HINDSIGHT:-8081}`.
- **Verified:** project-xb PASS, e2e `c36d97bb-…` success; self-report `"hindsight": "true"` with memory entries; firewall has alias→.215:8081;
  CoS `HINDSIGHT_URL=http://192.168.1.215:8081` → `/healthz` 200 (`f17-19/project-xb.log`).

## F19 — comm-check: broker container name, DEMO_REPO URL, backup files (R29)

- `:142-143` grep `broker` → the pinned `ea-$P_NAME-rabbitmq` (project/xb `compose.yaml:28`).
- `:117` `github.com/${GITHUB_ORG}/${DEMO_REPO}` → `github.com/${DEMO_REPO}` (DEMO_REPO is `owner/repo`, `inputs.yaml.example:128`; same as F15).
- Pair glob skips `*.bak` / `*.bak-*` (installer/operator backups are not pairs).
- **Verified:** `comm-check.sh --project ditb` → 13 PASS, 0 FAIL (`f17-19/comm-check.log`).

## F20 — CoS prompt says where the gateway/roster are; kanban board enabled (R33)

- **Upstream code:** `version 2/cos-profile/AGENTS.md` tells the CoS to submit through the gateway and check the roster index, but gives
  neither the location nor the request shape. The CoS searched only its profile dir and told the owner "I don't have a working
  roster/gateway connection". Both were reachable from the container: `$GATEWAY_URL/healthz` 200, an empty POST returned the gateway's
  own validation error, `/work/roster/index.json` mounted (111 entries). Separately, D12 (`V2-M1-cos-design.md:38`, ADR-0001) puts the
  work board on the native Hermes kanban, but the `kanban` toolset is off by default in Hermes v0.23.5.
- **Fix:**
  - `AGENTS.md`: a "Where things are" block (+14 lines, rules untouched): `POST $GATEWAY_URL/` with `{title, agent_capability, task_brief, ttl_s?}`
    (`services/gateway/main.go:42-47,105`; same body as `project/xb/install.sh:441`), `GET $GATEWAY_URL/gateway/reports/<id>`,
    roster `/work/roster/index.json` (the file the manager reads, `services/manager/message.go` ParseAgentIndex), only
    `consumption: runtime` targets (ADR-0008 §2), kanban board (D12), hindsight endpoints (`services/hindsight-api/main.go:20-22`).
  - `cos-entrypoint.sh`: `hermes -p cos config set toolsets '["kanban"]'` (Hermes' profile-wide kanban opt-in, `tools/kanban_tools.py:47`).
- **Verified:** project-xa PASS (`f20/project-xa-1.log`); after a CoS restart (R34): prompt block present, `kanban` enabled. Same question
  to the CoS before/after: before → "Roster: NOT found … can't name two legal agent_refs"; after → "Gateway: reachable (healthz → 200).
  Roster: readable … ephemeral-org/eph-backend-engineer and ephemeral-org/eph-behavioral-specification-specialist … No submission made."

---

# Completions (upstream step left as a placeholder — filled, not fixed)

## C1 — hermes-ephemeral entrypoint step 4/5: actually run the Hermes agent (R35)

- **Upstream state:** `m3/hermes-ephemeral/entrypoint.sh:121-123` (0de5c97, 12-03) reads "4/5. launch the Hermes agent runtime with
  persona + spec; write the task report (the real runtime launch is the owner's Hermes packaging …)" but contains no launch. The image
  installs Hermes (`Dockerfile`, `HERMES_INSTALLER_URL`, `/root/.local/bin/hermes`) and the lifecycle already passes the model env at
  spawn (`services/lifecycle/internal/service/service.go:370-396`: `ANTHROPIC_BASE_URL`, `ANTHROPIC_API_KEY`, `MODEL`/`MODEL_DEFAULT`,
  `MAX_TURNS`, `TASK_PROMPT` = spec + brief, `TTL`). Every task therefore reported `success` with only the self-report. The 4 CoS packages
  (`8e03b86e`, `18774d80`, `099dd387`, `423aac51`) produced no deliverable, and the xb e2e brief (`acceptance.txt`) never executed.
  The sibling `m3/claude-coder/entrypoint.sh:47` does launch its agent (`claude -p`), which is why coder evidence shows real commits (m3b).
- **Completion (entrypoint only; no service, compose, image, or env change):**
  - Model wiring: Hermes `custom` provider on `$ANTHROPIC_BASE_URL`, `api_mode anthropic_messages`, key from `ANTHROPIC_API_KEY` staged into
    `$HERMES_HOME/.env`, model `MODEL` → `MODEL_DEFAULT`. Copied from `version 2/cos-profile/cos-entrypoint.sh` `set_model`/`stage_key`
    (F17); `m3.env.example:6-7` declares the router as Anthropic-compatible.
  - Persona: `persona.md` + `skill-and-tools.md` + `behavioral-spec.md` concatenated into `/work/task/AGENTS.md` (the working-dir context
    file Hermes loads). Also includes the llm-wiki path, and the hydrated memory under an UNTRUSTED-data heading (H2 rule, same as the log wrapper).
  - Run: `hermes chat -Q --yolo -t file,terminal [--max-turns $MAX_TURNS] -q "$TASK_PROMPT"`, bounded by `timeout TTL-60s` so it ends before the reaper.
  - Output: the agent writes `/work/out/deliverable.md`. The entrypoint prints the final response and the deliverable between markers on stdout,
    because Reap keeps only the container log (`/var/ea/tasks/<id>.log`) and deletes the work dir (`service.go` Reap). The report contract is unchanged.
  - Failure: if the model can't be reached, the run exits non-zero or times out, or no deliverable is written, the entrypoint calls `fail agent_run_failed …`
    (exit 2). The lifecycle maps that to `failed` (`activity.go:111-114`), so a silent `success` is no longer possible.
  - M4 write-on-end: `summary` = the agent's final response (first 160 chars) instead of the behavioral spec header.
- **Probe that shaped it:** in the image with the m3.env values, `hermes chat -Q -q …` → PONG. `--source executor` → `invalid_params`
  (Hermes v0.23.5), so it is not used.
- **Not done (left to the architect):** where deliverables should live long-term (the log is the only surviving artifact today; the report
  contract's `branch`/`commit_sha` applies to coder). The executor still runs as root (Hermes' security audit warns; same as upstream's image).
- **Verified:** contract-tests 20/20 (`spawn-env` guard included); `deploy.sh --only project-xb` PASS (`c1/project-xb-1.log`); e2e
  `6540ed77-…` `success` and the task log now carries the agent's run: `acceptance.txt` created with `ok`, plus a deliverable report
  (`c1/e2e-6540ed77.log`).

---

# Owner-directed changes (not upstream fixes)

## O1 — Deliverables land in Azure DevOps where the CoS can read them

- **Owner direction (2026-12-16):** "Let's have deliverables live inside ADO (ditb-test project, ea-demo repo). CoS was unable to
  effectively use his agent outputs because they are outside of his access." Also: "ephemeral gets a write token CoS only read."
- **Why it's needed:** after C1 the only copy of a deliverable is `/var/ea/tasks/<id>.log` on Xb. The CoS (Xa) has no access to it.
- **Pre-existing, reused:**
  - Earlier estate deviation D-35 (`7301947`): org `pccarx`, project `ditb-test`.
  - Infisical `ea-ditb` already holds `ADO_READ_TOKEN` (Code: Read) and `ADO_WRITE_TOKEN` (Code: Read & write).
  - The repo is **`ea-demo-repo`**; `ea-demo` returns 404 in ADO.
  - One new vault key, non-secret: `DELIVERABLE_REPO_URL=https://dev.azure.com/pccarx/ditb-test/_git/ea-demo-repo`.
- **Changes** (four commits):
  1. `928c5e3` lifecycle: `DELIVERABLE_REPO_URL`/`DELIVERABLE_WRITE_TOKEN` are added to `m3FromEnv` and passed in `spawnEnv` **for hermes only**.
     If unset, behaviour is upstream's (log-only). Covered by `TestDeliverableEnvHermesOnly`, which asserts coder never gets them.
  2. `dff042b` project/xb: `m3.env` gets `DELIVERABLE_REPO_URL` and `DELIVERABLE_WRITE_TOKEN` (= vault `ADO_WRITE_TOKEN`), and both join the existing non-empty check.
  3. `c4d4425` executor:
     - After C1's deliverable check, it clones the repo, creates branch `task/<task_id>`, commits `deliverables/<task_id>/`
       (`deliverable.md`, `final.txt`, `TASK.md` with brief/agent/time; `agent.err` excluded) and pushes.
     - The token lives only in the URL and git output is redacted. A failed clone or push → `fail deliverable_push_failed` → task `failed`.
     - `report.json` `artifact` now names the branch and commit.
     - Branch shape follows `m5/report-contract.md` (`artifact.branch = task/<task_id>`); the push pattern follows sibling `claude-coder/entrypoint.sh`.
  4. `9f0de23` project/xa + CoS:
     - Writes `/opt/ea/cos/profile/git-credentials` with the **read** PAT. The compose already mounts it at `/root/.git-credentials:ro` and
       `cos-entrypoint.sh:18` enables `credential.helper store`, but no project/xa step wrote the file, so docker had created an empty
       directory there. Same file shape as `m1-cos/stage-repo-read-token.sh`.
     - Adds `DELIVERABLE_REPO_URL` to the CoS env, and a "Deliverables" bullet to the CoS prompt's "Where things are" block (F20).
- **Not changed:** the manager/gateway report still says `artifact=/var/ea/tasks/<id>.log`. The lifecycle builds that pointer
  (`activity.go:75`) and doesn't read the executor's `report.json`. The CoS finds the deliverable from the task_id (`task/<task_id>`).
  Making the report carry the branch would be a lifecycle/manager change; left for the architect.
- **Verified:**
  - `go test ./internal/service/` ok; contract-tests 20/20.
  - project-xb PASS (`o1/project-xb-1.log`). e2e `f6cf64a6-…` success, log shows `DELIVERABLE PUSHED … commit d63eb14`.
    The ADO branch `task/f6cf64a6-…` holds `TASK.md`, `deliverable.md`, `final.txt`.
  - project-xa: 1st run FAIL `health=starting` (known R17 race), re-run PASS (`o1/project-xa-rerun.log`).
  - Inside `ea-ditb-cos`: `git clone -b task/f6cf64a6-…` of `$DELIVERABLE_REPO_URL` succeeds.
  - A real push with `ADO_READ_TOKEN` is rejected (rc=1), so the CoS is read-only.
  - Cosmetic: git prints "unable to write credential store: Device or resource busy" after a clone (the helper tries to rewrite the `:ro` mount). Harmless.
- **O1 follow-up (2026-12-16) — CoS couldn't use the credential.**
  - **Symptom:** the CoS's own `git ls-remote` failed with "could not read Username" and `unable to read config file '/state/profiles/cos/home/.gitconfig'`.
  - **Cause:** Hermes runs the profile's terminal tool with `HOME=$HERMES_HOME/profiles/cos/home`, so `cos-entrypoint.sh:18`'s
    `git config --global credential.helper store` (written to `/root/.gitconfig`) is never seen. The credential file itself was fine:
    `ls-remote` as container root returned HEAD.
  - **Fix:** `cos-entrypoint.sh` also writes `profiles/cos/home/.gitconfig` with `credential.helper "store --file /root/.git-credentials"`
    (the same mounted read-only file; no copy).
  - **Verified:** applied live to the running container. With that HOME, `git ls-remote $DELIVERABLE_REPO_URL` lists 6 `task/*` branches.
  - The same gap affected upstream's GitHub read credential for the CoS since D12 (`HERMES_HOME=/state`).

## O1b — Write PAT kept from the agent; deliverables merged to main

- **Owner direction (2026-12-16):** approved all three recommendations: token isolation, auto-merge via PR, cleanup of agent-made `ea/*` branches/PRs.
- **Finding that triggered it:**
  - O1's `unset DELIVERABLE_WRITE_TOKEN` ran *after* `hermes chat`, so the agent had the write PAT for its whole run.
  - Three of the four package agents found it and pushed their own `ea/*` branches and opened PRs #3092–3094 (the CoS brief asked them to).
  - The fourth (medgemma2, `8e5ecf7b`) didn't spot it and reported "no credential". Its executor push `task/8e5ecf7b` had in fact succeeded, as had all four.
- **Changes:**
  - `98ebe6c` executor:
    1. At start, if `DELIVERABLE_WRITE_TOKEN` is set, the script re-execs itself via `env -u` and passes the value on a pipe fd.
       It reads that fd into a non-exported shell var and closes it. A plain `unset` would leave the token in PID 1's `/proc/1/environ`.
       Tested: `env`, `/proc/self/environ` and child processes don't see it, fd 9 is closed, and the value is intact.
    2. AGENTS.md tells the agent not to push, open PRs, or hunt for credentials.
    3. After pushing `task/<id>`, the executor creates a PR to the repo's default branch and sets auto-complete
       (`noFastForward`, `deleteSourceBranch`) through the ADO REST API.
       Per-task paths mean PRs can't conflict. A PR failure is only a WARN, because the deliverable is already on `task/<id>`.
  - `81c4f07` CoS prompt: deliverables are on `main` under `deliverables/<task_id>/`; workers have no repo credentials and must not be asked to push, branch or open PRs.
- **Why not upstream's model unchanged:** upstream's per-task branch (`m3/install.sh:339`, report contract `artifact.branch`) is kept,
  but upstream has no merge step at all. Branches were left for human review, which suits code but leaves document deliverables
  spread across branches and `main` empty. The PR keeps the per-commit review record (completed PR) while main accumulates outputs.
- **Cleanup:** PRs 3092/3093/3094 abandoned; branches `ea/clawbio-evaluation`, `ea/governance-obligation-map`, `ea/pypgx-feasibility` deleted.
- **Backfill:** the four pre-O1b package branches were merged through the same PR path:
  3096 (`05e31d72` governance), 3097 (`0284f86d` ClawBio), 3098 (`836c1115` PyPGx), 3099 (`8e5ecf7b` medgemma2). All completed.
- **Verified:**
  - contract-tests 20/20; project-xb PASS (`o1/project-xb-o1b.log`).
  - e2e `0717e445` pushed `task/…` `888fd4e` and opened PR 3095, which completed into `main` (`84fe78f`). Its log has 0 token or `EA_DTOK` mentions.
  - project-xa PASS (`o1/project-xa-o1b.log`). The CoS needed a manual restart to pick up the new prompt (R34).
  - From the CoS (profile HOME, read token), a clone of `main` shows all 5 `deliverables/<id>/`.

## O1c — Workers can read earlier deliverables; failures are visible but don't accumulate

- **Owner direction (2026-12-16):** approved (1) preload deliverables into the worker and (2) publish failures, adding:
  "I'd rather the failed runs not build up in the final repo over time if possible."
- **Finding:** synthesis task `9fc2bd58` (eph-enterprise-architect) failed honestly.
  - Its brief cited `deliverables/<id>/deliverable.md` for three earlier tasks, all on `main`, but workers have no repo view or credential.
  - The gateway said "no reason supplied by the worker": the lifecycle maps only the exit code, and the executor's
    self-report reason never leaves the container (upstream behaviour; `manager/message.go:440`, `activity.go:110-114`).
- **Changes:**
  - `2adb8ad` executor:
    1. Before the agent runs, a best-effort shallow clone of the default branch goes to `/work/deliverables`, then `.git` is
       removed: the agent gets files only, with no remote and no credential. A failure degrades without failing the task, like llm-wiki §2b.
       AGENTS.md points at `/work/deliverables/deliverables/<task_id>/deliverable.md`.
    2. Publishing is factored into `publish_out <branch> <msg>`, used for both success and failure.
    3. `fail()` after the agent has run (`AGENT_RAN=1`, excluding `deliverable_push_failed`, non-recursive) writes `FAILED.md`
       (reason/detail/time) next to `final.txt` and pushes branch **`failed/<YYYYMMDD>/<task_id>`**.
       - There is **no PR**, so it never reaches `main`.
       - Each publish also deletes `failed/<date>/*` branches older than `FAILED_KEEP_DAYS` (default 14), so failures don't pile up
         and pruning needs no cron.
       - The failed status and exit code are unchanged.
  - `f9c7bb3` CoS prompt: cite sources as `/work/deliverables/...`, never ask workers to clone/push/branch/PR, and find failure reports on `failed/*`.
- **Verified:**
  - contract-tests 20/20; project-xb PASS (`o1/project-xb-o1c.log`).
  - e2e `32681950` was published and merged (PR 3107). project-xa PASS (`o1/project-xa-o1c.log`) and the CoS restarted (R34).
  - Failure probe `8a46b313`:
    - the agent listed `/work/deliverables/deliverables` (preload works);
    - the gateway reported failure;
    - branch `failed/20261216/8a46b313-…` holds `FAILED.md` (reason `agent_run_failed`, detail "agent finished without writing …"),
      `final.txt` and `TASK.md`;
    - from the CoS (read token) it is listed and cloneable; `main` does **not** contain it;
    - the log has 0 token mentions.
  - The prune selector picks only `failed/<8-digit date older than cutoff>/…`, checked against sample refs. The real deletion runs on the first publish 14 days on.

