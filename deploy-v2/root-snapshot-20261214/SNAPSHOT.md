# Root-install snapshot — upstream `origin/main` 887bc28, 2026-12-14

Owner direction (Ron via Sergio): fresh install, **no estate deviations**, record where
the pure upstream install lands. Shared Infisical (LXC 204) kept as is — upstream's
`infisical` component NOT run; only additive changes inside the `ea-ditb` project.

## Estate state going in
- VMs 215 (memory), 216 (registry), 217 (Xa), 218 (Xb): destroyed and re-cloned from
  template 9000 (Ubuntu 26.10), cloud-init, `poc` + passwordless sudo.
- Base prerequisite (runbook S0 "docker on every VM"): `docker.io` 29.7.2,
  `docker-compose-v2` 2.40.3, `docker-buildx`, `jq` from Ubuntu archive; `poc` in docker group.
- Engine: `docker` (upstream default in inputs.yaml.example).
- Provider: Abacus via upstream's built-in `provider_access.mode: anthropic` + `upstream_url`.
- Git host: GitHub `SergioMEsteves/*`, App 5924110 (installation 185841799 on
  agent-roster, llm-wiki, ephemeral-v2-demo).
- Vault: `ea-ditb` project gained environment `production` (upstream reads that slug;
  the project only had `prod`) populated with the prod keys + `GITHUB_APP_ID`,
  `INSTALLATION_ID`, `PROVIDER_API_KEY`, GitHub `LLM_WIKI_*`, `AGENT_LIST_READ_TOKEN`.
- Operator env only (no file edits): `INFISICAL_SERVICE_TOKEN`, `INFISICAL_PROJECT_ID`,
  `CURL_CA_BUNDLE`, `SSH_USER=poc`, `UFW_CIDR`, `ASSUME_YES=1`.
- Run: `bash deploy-v2/deploy.sh --only <component>` from an unmodified `git archive` of 887bc28.

## Machines (ADR-0004 D-shared-spine: first deployment = 5 VMs, Xa = front, Xb = execution)

| Role | VM | IP |
|---|---|---|
| front_of_house = project `ditb` VM-Xa | 217 ditb-v2-xa-217 | .217 |
| execution = project `ditb` VM-Xb | 218 ditb-v2-xb-218 | .218 |
| memory | 215 ditb-v2-hindsight-215 | .215 |
| registry | 216 ditb-v2-registry-216 | .216 |
| vault (existing, untouched) | LXC 204 | .167 |

(VMs 219/220 were briefly created as separate front/exec machines and destroyed the same day — that reading contradicted the ADR.)

## Result after F1 (see FIXES.md): 0/4 PASS, failure points moved for xa/xb

| # | Component | Fails at | Cause (upstream code) | Log |
|---|---|---|---|---|
| R1 | inputs | `render-inputs.py --check` | `semantic: project IPs overlap machine IPs`. ADR-0004 says first deployment = 5 VMs (vault, hindsight, registry, VM-Xa, VM-Xb), i.e. front/exec ARE the pair, but `render-inputs.py:84-87` forbids pair IPs equal to machine IPs. Upstream's own `inputs.yaml.example` (front .10/.11, pair .10/.11) fails `--check` the same way. Worked around by rendering with temporary pair IPs, then restoring .217/.218 in the generated files. | — |
| R2 | inputs | rendered `project/hosts.env` | `INFISICAL_PROJECT_ID=<fill: …>` placeholder; `IP_XA`/`IP_XB` (required by xa/xb `:?`) not emitted. Filled by hand. | — |
| R3 | deploy.sh --check-only | de-identification guard | greps `deploy-v2/project` incl. the gitignored generated `hosts.env*` → always FAIL on any real estate. | `check-only.log` |
| R4 | hindsight | vault read | `vault_get` uses the legacy non-raw `GET /api/v3/secrets/<key>` → 404 "Blind index for project … not found" (endpoint only works on legacy E2EE projects). Tested both envs: non-raw `prod` 404, non-raw `production` 404, raw `prod` 200, raw `production` 200 — **the env slug is not the cause; the endpoint is.** Separately, shared scripts hardcode `environment=prod` while render-inputs.py and shared/infisical's own smoke test use `production` (upstream internally inconsistent). | `hindsight.log` |
| R5 | hindsight | `docker build` | builds `services/hindsight-api` with `-f services/hindsight-api/Dockerfile`, which does not exist (the Dockerfile is `deploy-v2/m4/hindsight/Dockerfile.api`). | `hindsight.log` |
| R6 | registry | vault read | same non-raw 404 as R4 → `REGISTRY_USER unavailable`. | `registry.log` |
| R7/R8 | project-xa/xb | inputs load | `REPO_ROOT` off by one → **fixed as F1** (FIXES.md). | — |
| R9 | project-xa/xb | vault read (all keys) | `vault_get` prints the whole raw JSON response instead of `.secret.secretValue` → every staged value in xa `.env` and xb `.env`/`m3.env` is a ~600-char JSON blob (0600 on the VM; verified by length/shape only). | — |
| R10 | project-xb | §3 m3.env check | `grep -q '^KEY=..+'` is BRE, so `+` is literal → check fails even for non-empty values (`echo K=abc \| grep -c '^K=..+'` = 0). Reported "empty/missing keys: GITHUB_APP_ID …" though all 7 were written (as JSON, R9). | `project-xb.log` |
| R11 | project-xa | §2 roster clone | anonymous `git clone https://github.com/<org>/<roster>.git` — fails for a private roster (warn only; AGENT_LIST_READ_TOKEN is staged but not used for the clone). | `project-xa.log` |
| R12 | project-xa | §3 compose up | xa compose `cos` uses `ea/hermes-ephemeral:1.0.0`, but only xb builds that image and loads it on **Xb**; xa never builds/loads/pulls it, and deploy.sh runs xa before xb → `pull access denied for ea/hermes-ephemeral` (related to G42 short image names). | `project-xa.log` |

Defects known from the audit but not reached (they sit behind R4–R8):
short image names (G42), plain rabbitmq healthcheck (G33), topic-bridge env (G34),
no llm-proxy service in xb compose (G24), hindsight 8081 vs xa 8082 (G26),
smoke container name `ea-<p>-temporal-1` vs `container_name: ea-<p>-temporal`,
`OPENROUTER_API_KEY:?` hard requirement in xa compose (masked here by PROVIDER_API_KEY fallback in install.sh only).

## Not done (by direction)
No patches applied. Earlier estate fixes for R4–R8 exist on fork branch `ea-ditb-v2`
(parked WIP P3 commit) and can be re-applied once the architect weighs in.

## Re-run after F2/F3 (2026-12-14, same day)

Pre-check: upstream `origin/main` still 887bc28; VMs 215-218 + LXC 204 running, sizes ≥ `m0/vm-sizing.sh`
recommended, docker 29.7.2 / compose 2.40.3, install tree in ea-ws = `git archive` 9249ad8 + generated inputs only.

| Component | Result | Notes | Log |
|---|---|---|---|
| hindsight | **PASS** | after F2 (raw vault endpoint) + F3 (Dockerfile.api); smoke S1-S3 PASS | `hindsight-f3.log` |
| registry | FAIL at smoke S3 push | vault reads OK (F2), registry up on TLS, S1 login 200, S2 401 PASS. Push: `x509: certificate signed by unknown authority`. | `registry-f2.log` |
| project-xa / xb | not re-run | waiting on registry | — |

**R13 (environment, not upstream code):** `shared/registry/install.sh:298-302` installs the CA into the
workstation's `/etc/docker/certs.d/<host:port>/` and warns the daemon may need a restart. Our workstation
`ea-ws` is a container on **Docker Desktop**: that directory is inside the container, while the daemon that
pushes is Docker Desktop's VM, which does not trust the estate CA. Probe: manual `docker push 192.168.1.216:5000/probe:1`
from ea-ws → same x509 error. Also noted: the smoke never runs `docker login`, and ea-ws has no
`auths` entry for the registry → after trust is fixed, S3 may hit 401 next (runbook S1 lists `docker login` as an operator step).

## R13 resolved by environment config only (no code change)

1. **CA trust:** the CA (sha256 `bf78bdc24b0e`, same as `/root/ea-ca/ca.crt`) was already at
   `%USERPROFILE%\.docker\certs.d\192.168.1.216:5000\ca.crt`. Per Docker Desktop docs (Windows FAQ,
   "How do I add client certificates?"), that folder is copied into the Desktop VM's `/etc/docker/certs.d`
   **at start**, so a restart is required. This is the Desktop equivalent of the script's own hint
   (`install.sh:305` "docker daemon may need a restart to pick up the CA"). `docker desktop restart` (owner approved).
2. **docker login:** the runbook's S1 row (`RUNBOOK-V2-BUILD.md:72`, "`docker login` from every consumer")
   and upstream's own S1 gate evidence (`m0/evidence/s1-registry-gate.txt`, "docker login succeeded") make it an
   operator step; the script never logs in. Done once in ea-ws with the vault's `REGISTRY_USER`/`REGISTRY_PASS`
   (`--password-stdin`, no value printed).

Result: push OK. Registry re-run (unmodified script) now fails one step later → R14.

## R14 — registry smoke S3 "pull by digest": wrong digest picked on a containerd image store

- **Fails at:** `shared/registry/install.sh:335-337`. `digest = RepoDigests[0]` after the push, then `docker pull <repo>@digest`.
- **Observed:** `RepoDigests` = `sha256:a46257e0…` for all three names (busybox, probe, ea/smoke). That is busybox's
  **multi-arch index** digest from Docker Hub. The push printed `a46257e0… -> f97baa53…`: only the linux/amd64 manifest
  was pushed. `pull @a46257e0…` → `not found`; `pull @f97baa53…` → OK; the registry's `Docker-Content-Digest` for the tag = `f97baa53…`.
- **Why environment-sensitive:** the workstation daemon (Docker Desktop 29.9.3) uses the containerd image store
  (`DriverStatus driver-type io.containerd.snapshotter.v1`), as do the estate VMs (29.7.2). On the classic
  overlay2 store, RepoDigests after a push holds the pushed manifest digest and the same line works. Upstream has
  no committed registry smoke evidence (only `evidence/README.md`), so the architect's engine can't be confirmed from the repo.
- **Cleanup:** probe manifests (`probe:1`, `ea/smoke:probe`) deleted from the registry (202). Local tags removed.
- Log: `registry-r13.log`.

## R15 — registry exits non-zero after a full PASS (EXIT trap references a function-local)

- After F4, every step logs OK and `=== shared/registry install complete ===`, then
  `install.sh: line 1: cacert: unbound variable` → rc 1 → verdict FAIL.
- **Upstream code (since b1a9d1e):** `smoke()` declares `local cacert=…` (`install.sh:321`) and sets
  `trap 'rm -f "$cacert"' EXIT` (`:323`). The EXIT trap fires at script exit, after `smoke()` returned and the local is
  gone. Under `set -u` (`:53`) the expansion aborts with exit 1.
- **Repro (bash 5.3.9, ea-ws):** `set -euo pipefail; f(){ local x=/tmp/a; trap 'rm -f "$x"' EXIT; }; f; echo body-ok`
  → prints `body-ok`, then `x: unbound variable`, rc=1.
- Registry itself is up, healthy for push/pull, smoke file says all PASS. Only the exit status is wrong.

## R16 — registry re-run (no restart between runs) fails S3 "no digest after push"

- Registry PASS (rc 0) right after `docker restart ea-registry`. An immediate second run fails at S3: the HEAD on the new tag
  returns 404 `unknown manifest … revision=sha256:f97baa53…`, although the PUT returned 201 and the tag file exists on disk.
- **Mechanism (observed):** every S3 deletes the busybox manifest it pushed (`install.sh:338`, by design). The next run pushes
  the **same** digest again. registry:2 (go1.20.8 build, `cache: blobdescriptor: inmemory`, the image's default config) keeps
  serving 404 for that revision until the process restarts. Same behaviour seen during the R14 probe (HEAD 404 → restart → re-push → 200).
- **Upstream claim affected:** header "safe to re-run" and D-deploy-roles "idempotent". First run on a fresh registry passes;
  re-runs fail unless the registry is restarted in between. The architect's front-to-back run would be a first run.
- Logs: `registry-f5.log` (PASS), `registry-f5-rerun.log` (FAIL).

## R12 — operator step, not code: CoS image hand-loaded onto Xa

- Option b (deploy Xb first, then copy the image) **does** change things. It inverts deploy.sh's ADR-0004 §5 order (xa → xb), and Xb's
  e2e smoke needs Xa's gateway up (`project/xb/install.sh:419-437`), so Xb would fail its own smoke. Not used.
- Done instead (the owner's call, to replicate the likely state of the architect's estate): `docker save ea/hermes-ephemeral:1.0.0 | ssh Xa docker load`
  from the ea-ws build cache (image 1757e49ec7b7 — the same ID now on Xb, built by project/xb §2 at 15:50Z).
  No code change. **Open issue for the architect:** nothing in deploy-v2 gets this image onto Xa on a fresh estate.

## R17 — project/xa CoS smoke doesn't wait for the healthcheck on first start (logged, no fix)

- First run with a fresh container: the gateway smoke polls 40×3s (`project/xa/install.sh:260`), but `smoke_cos` checks health once
  (`:271-272`) about 1s after `compose up`. CoS needs ~10–30s to bind :8080 (the compose healthcheck is 10s interval × 12 retries) → `health=starting` → FAIL.
- An immediate re-run (container already healthy, not recreated) → **project-xa PASS, rc 0** (gateway 200, CoS healthy +
  vault creds + allow-list clean, desktop connection = MANUAL step per upstream).
- Only fails on a fresh estate's first run. A one-line poll loop mirroring `smoke_gateway` would fix it; not applied (owner: log and move on, as for R16).

## Status after F7

| component | result |
|---|---|
| hindsight | PASS |
| registry | PASS (first run; R16 on re-run) |
| project-xa | PASS (re-run; R17 on first run; R12 hand-load) |
| project-xb | FAIL at §5 (R18) after F6 + F8 + App key placed |

## project-xb: App key (operator input, no code change)

- First F8 run stopped at the documented owner step `GitHub App key missing at /opt/ea/secrets/app-key.pem`
  (`project/README.md:69`, `INSTALL-INPUTS-CHECKLIST.md` A3). Placed the estate's existing App key (App 5924110, ea-ws
  `/root/secrets/ea-app.pem`) there, chmod 600 poc. Parses as an RSA private key. Log: `project-xb-f8.log`.

## R18 — project/xb declares broker topology before the broker exists (fresh Xb)

- **Order in `main()` (`project/xb/install.sh:465-478`):** … `install_egress_policy` → **`declare_topology` (§5)** → `bring_up` (§6, `compose up -d`,
  which is the only thing that starts `rabbitmq`, `compose.yaml:27`).
- On a fresh Xb (0 containers, no `ea-net`, no volumes) the §5 heredoc's first `curl -XPUT 127.0.0.1:15672/...` gets connection refused (rc 7).
  `set -e` in the heredoc → non-zero → the script exits under `set -e` with **no `die` message**. The log just ends after `§4 … active`, then verdict FAIL.
- Side effect: `/tmp/rmq-cfg` (0600, poc, holds the RabbitMQ user/pass) is left on Xb, because its `rm -f` is after the failing curl.
- **Sibling reference:** `m0/install.sh:401-449` `deploy_rabbitmq` does `compose up -d` → polls `rabbitmq-diagnostics -q ping`
  40×3s → **then** `declare_topology`. project/xb kept the declare but lost the bring-up-and-wait before it.
- **Likely why the architect didn't hit it:** a broker already running on his Xb from an earlier install would answer §5. Inference only.
- Log: `project-xb-f8b.log`.

## R19 — project/xb compose.yaml rejected by Docker Compose: `pids_limit` + `deploy.resources.limits` without `pids`

- F9 run (`project-xb-f9.log`): `ea-net` created, then `compose up -d rabbitmq` →
  `services.postgres: can't set distinct values on 'pids_limit' and 'deploy.resources.limits.pids': invalid compose project`.
  `docker compose config` on Xb reports the same for `services.rabbitmq`. The whole file fails to load, so §6 would fail the same way (F9 itself not yet exercised).
- **Upstream code (since 0d88266, ADR-0005 D-pair-crash-domain):** all 6 services in `project/xb/compose.yaml` have
  `pids_limit: ${EA_PIDS_LIMIT:-512}` plus a `deploy.resources.limits` block with memory/cpus only. It's the only compose file in the repo with pids caps.
- **Minimal repro (3 files, busybox):** `pids_limit` + `deploy.limits{memory}` → same error; `pids_limit` + `deploy.limits{memory,pids}` (equal) → OK;
  `deploy.limits{memory,pids}` only → OK. Same results on **Compose 2.40.3** (Xb, Ubuntu `docker-compose-v2`, per m0 §1) and **5.8.0** (ea-ws).
- `ENGINE=docker` here = the documented default (`INSTALL-INPUTS-CHECKLIST.md` F5, `inputs.yaml.example:185`).
  **Inference only:** the architect's Xb likely used rootless podman (ADR-0004 "podman deployments stay"), whose compose path may not apply this check.
- **Podman re-test (`project-xb-podman.log`, ENGINE=podman, PODMAN_ALIAS=192.168.1.219, PODMAN_IF=eth0):** §1 rootless podman OK, §2–§4 OK, then the
  **same error**: `podman compose` runs `/usr/libexec/docker/cli-plugins/docker-compose` (the plugin m0 §2 installs on every VM). Upstream recorded the
  same delegation on their vm-xb (`WORKING-STATE.md:771` "podman compose on vm-xb delegates to the docker-compose provider"). So the engine is not the
  difference; the **docker-compose version** is. The architect's plugin likely predates this validation (it is reported against Compose v2/v5 in
  the wild). `podman-compose config` (1.6.0) accepts the file, but upstream never selects that provider.

## R20 — RabbitMQ crashes at first boot when a root `rabbitmq-diagnostics` runs before the server writes its cookie

- F10 run (`project-xb-f10.log`, ENGINE=podman): compose file now valid; `ea-ditb-rabbitmq` created and started, then **exited (1)** after ~6 s:
  `Error when reading /var/lib/rabbitmq/.erlang.cookie: eacces`. In the volume the cookie is owned by **0:0** mode 0400; the server runs as rabbitmq (100:101).
- **Mechanism:** image `rabbitmq:4-management-alpine` (4.4.1, created 2026-12-09) runs as root, chowns `/var/lib/rabbitmq`, then `su-exec rabbitmq`.
  `rabbitmq-diagnostics` started via `exec` / healthcheck runs as **root**. If it runs before the server has created the cookie, the CLI creates it as root, and the server then can't read it.
- **Isolated on Xb (throwaway containers, same image):**

  | case | result |
  |---|---|
  | plain run; named vol; `--pids-limit 512`; `--memory 1g --cpus 1`; all combined | starts OK |
  | `exec … rabbitmq-diagnostics ping` right after start (podman **and** docker) | **eacces, exits** |
  | compose-equivalent healthcheck only (podman runs the 1st check at +0.1 s) | **eacces, exits** |
  | exec 3 s after start | OK |
  | exec as `--user rabbitmq` | OK |
  | `--user rabbitmq` + named volume + healthcheck + immediate exec (podman); same on docker | **OK, ping OK** |

- So under podman the compose healthcheck alone kills a fresh broker (F9's immediate ping does the same under either engine). `m0/rabbitmq/compose.yaml`
  has the same healthcheck and m0 §3 the same immediate exec loop. **Inference only:** the architect's image/timing let the server win the race
  (his broker volume would then keep a good cookie forever after).

## R21 — topic-bridge has no `environment:` in project/xb compose

- F11 run: §7 smoke `FAIL: smoke: ea-tasks consumers=0`. `ea-ditb-topic-bridge` restart-loops: `RABBITMQ_URL is required`
  (`services/topic-bridge/cmd/adapter/main.go:273-278`). Inside the container no RABBITMQ_/TEMPORAL_/TASKS_ variables are set.
- `project/xb/compose.yaml` topic-bridge (b1a9d1e → abab923, unchanged at 887bc28, origin/main has no newer commit) has image, depends_on, networks,
  restart, deploy, and **no environment block**. The pre-V2 `m1/compose.yaml:9-19` sets RABBITMQ_URL, TEMPORAL_ADDR, TEMPORAL_NAMESPACE,
  TASKS_EXCHANGE, TASKS_QUEUE, DLQ_QUEUE.

## R23 — project/xb broker smoke has no wait (same class as R17)

- F13 run (`project-xb-f13.log`): `§6 stack up` at 18:15:26, smoke at 18:15:28 → `ea-tasks consumers=0`. The bridge logged
  `connected; consuming ea-tasks` at 18:15:25 but the mgmt API hadn't reported the consumer yet. 30 s later: `ea-tasks` 1 consumer, `ea-tasks.response` 1,
  all 6 containers up, 0 restarts. Immediate re-run: `broker : … consumers=1 : PASS`. Logged only, as R16/R17.

## R24 — project/xb temporal smoke execs a compose-default container name that doesn't exist

- Re-run (`project-xb-f13-rerun.log`): `Error: no container with name or ID "ea-ditb-temporal-1"` → `FAIL: smoke: temporal not healthy`.
- `smoke_temporal` (`project/xb/install.sh:420/422`, since b1a9d1e) execs `ea-${PROJECT_NAME}-temporal-1`. But `project/xb/compose.yaml:57` sets
  `container_name: ea-${PROJECT_NAME}-temporal`, so that name exists under neither engine. `-1` is the m0-era compose default (`ea-m0-temporal-temporal-1`, `m2/install.sh:232`).
- Temporal itself is fine: `podman exec ea-ditb-temporal temporal operator cluster health` → `SERVING`.

## R25 — project/xa stages AGENT_LIST_REPO with the org twice

- F14 run (`project-xb-f14.log`): broker PASS, temporal PASS, then e2e via the Xa gateway →
  `git clone of the agent catalog failed: … repository 'https://github.com/SergioMEsteves/SergioMEsteves/agent-roster/' not found` (manager, `services/manager/main.go:260`).
- `project/xa/install.sh:203` (b1a9d1e): `printf 'AGENT_LIST_REPO=https://github.com/%s/%s.git' "$GITHUB_ORG" "${ROSTER_REPO:-arvisdev/agent-roster}"`.
  ROSTER_REPO is `owner/repo` (`inputs.yaml.example:117` `roster: example-corp/agent-roster`, rendered by `render-inputs.py:257/310`), so the org is prefixed twice.
  Upstream's own default (`arvisdev` + `arvisdev/agent-roster`) gives the same double path.
- The roster clone 21 lines up in the same function (`:182`) strips it correctly: `${ROSTER_REPO##*/}`. That's why Xa's own roster checkout worked (F7) and only the manager fails.

## R26 — every e2e spawn fails: lifecycle refuses a multi-line BEHAVIORAL_SPEC

- F15 run (`project-xb-f15.log`): gateway accepted `task_id=a57050af-…`, then `FAIL: e2e: report never landed within 900s`.
  Temporal: `TaskWorkflow` **Failed** — `spawn: lifecycle POST /spawn: 500 container create: dockercli: env value for "BEHAVIORAL_SPEC" contains a newline, which --env-file cannot carry`.
  No executor container was created; queues empty; nothing to reap.
- Two upstream commits, a day apart, combine into this:
  - `b4e34b1` (2026-12-12, security re-review): `services/lifecycle/internal/dockercli/dockercli.go:114-126` hands executor env to docker via a 0600 `--env-file`
    (keeps secrets out of argv) and rejects any value with a newline, because env-files are line-based.
  - `b5ca1f3`/`3b62b13` (2026-12-13): `services/manager/main.go:381-383` appends `"\n\n## Work package (task brief)\n" + brief` to the spec, which
    `lifecycle/internal/service/service.go:361` passes as `BEHAVIORAL_SPEC`. Any request with a `task_brief` — including the installer's own e2e
    (`project/xb/install.sh:437`) — therefore produces a newline and is refused. The spec content from the roster is markdown, so multi-line anyway.
- The images are built from the checked-out source by `project/xb/install.sh:215-227`, so this is what 887bc28 ships.

## R27 — hermes executor can't clone a private roster: GITHUB_READ_TOKEN is never staged on Xb

- F16 run (`project-xb-f16.log`): spawn succeeded (`container_id ad22c42a…`), container exited 2 after ~40 s, reaped `exited-2`;
  report `status=failure`, `task failed (no reason supplied by the worker)`. Workflow `Completed`.
- Cause, reproduced on Xb with the same image and env (`r26probe.sh`): the entrypoint (`m3/hermes-ephemeral/entrypoint.sh:53-58`) clones
  `https://x-access-token:${GITHUB_READ_TOKEN}@github.com/SergioMEsteves/agent-roster.git` → `fail roster_pull_failed`, exit 2.
  The token is empty: lifecycle passes `GITHUB_READ_TOKEN=` from its env (`service.go:391`, `m3FromEnv` `:333`), but `project/xb/install.sh`
  writes only 7 keys into `m3.env` (`:281-289`) and none of them is GITHUB_READ_TOKEN. `m3/m3.env.example:5` says
  "App installation token injected by lifecycle at spawn", but only the coder path issues one (`service.go:399`).
- Why the architect wouldn't see it: `arvisdev/agent-roster` is **public** (`gh api` `private=false`), and a clone with an empty token succeeds
  against a public repo (verified inside the image: rc 0). `SergioMEsteves/agent-roster` is **private**.
- Xa already reads the same roster with vault key `AGENT_LIST_READ_TOKEN` (`project/xa/install.sh:183` roster clone, `:208` manager .env).
- Side note: the executor's stdout (self-report) wasn't in `/var/ea/tasks/<id>.log` (0 bytes) — not investigated.
- **Status:** not fixed. Owner switched the estate to the architect's public `arvisdev/agent-roster` (F15 revision), which needs no token.
  Still applies to any estate with a private roster. Also: the clone failures in these runs were caused by R28 at the same time.

## R28 — estate: podman egress alias 192.168.1.219 had no upstream route (not an upstream bug)

- After the roster switch, the task still failed `roster_pull_failed`. On the spawn network `pasta:-o,192.168.1.219`, DNS (169.254.1.1, 8.8.8.8)
  and GitHub-by-IP timed out; plain `pasta` resolved fine. The allow-list rules counted the packets as accepted, so the firewall wasn't dropping them.
- Host-side, bound to .219: LAN registry `.216:5000` answered, but ping to the router 192.168.1.1 and anything off-LAN failed; .218 worked.
  Neither ea-ws nor the operator PC could ping .219; Xa could. Most likely a router-side entry for .219 (stale/reserved). Cause not confirmed.
- Operator fix (estate input only, per "use whatever address works"): removed .219 and its OUTPUT rules, tested free `192.168.1.230`
  (DNS OK, github 200, registry reachable), set `PODMAN_ALIAS=192.168.1.230` in `project/hosts.env`. The install re-adds alias + rules.
- **Verified (`project-xb-alias230.log`):** project-xb **PASS** — broker, temporal, `e2e: report status=success`, `zero survivors`
  (task `13f8cb69-7cbe-480e-955b-c32ac0ce3b2d`).

## Full estate pass (ADR-0004 P5 shape) — 2026-12-14 20:45–20:49Z

| Component | Result | Time | Log |
|---|---|---|---|
| infisical | not run (owner: shared LXC 204, `ea-ditb` project only) | — | — |
| hindsight | PASS (S1–S3) | 12 s | `full-pass/hindsight.log` |
| registry | PASS (S1–S4), after `docker restart ea-registry` (R16 operator step) | 8 s | `full-pass/registry.log` |
| project-xa | PASS (gateway 200, CoS healthy + allow-list clean) | 16 s | `full-pass/project-xa.log` |
| project-xb | PASS (broker, temporal, e2e `status=success`, zero survivors; task `8f4c0b2e-cf4c-4220-8537-b6d9632f3e77`) | 197 s | `full-pass/project-xb.log` |

Total 239 s on an already-built estate (images cached), so this is a re-run time, not the "< 1 h from scratch" P5 measure.
`contract-tests/run.py`: 20/20 green (roster `arvisdev/agent-roster`). Desktop connection (project/xa manual step): pending owner.

## R29 — comm-check.sh: broker check greps for a container named `broker`; repo check doubles the org

- `comm-check.sh --project ditb`: 11 PASS, 2 FAIL.
- `:142-143` (b1a9d1e) greps `ps` for `broker`; project/xb compose pins `container_name: ea-${PROJECT_NAME}-rabbitmq` (`:28`).
  The same `rabbitmqctl list_queues` against `ea-ditb-rabbitmq`, run as the check's own `sudo -u $(logname) … podman` → `ea-tasks 1`.
- `:117` builds `https://github.com/${GITHUB_ORG}/${DEMO_REPO}.git`; DEMO_REPO is `owner/repo` (`inputs.yaml.example:128`, `render-inputs.py:313`)
  → `github.com/SergioMEsteves/SergioMEsteves/ephemeral-v2-demo`. Same class as R25. The repo itself is reachable.
- Also: comm-check globs `project/hosts.env.*`, so backup files (`hosts.env.bak-*`) count as extra pairs. Operator: backups moved to
  `/root/hosts-env-backups/` on ea-ws; `hosts.env.ditb` synced to `hosts.env` (it still had `ENGINE=docker`, alias `192.0.2.15`).
- **Fixed: F19** (owner approved 2026-12-14): 13 PASS, 0 FAIL.

## R30 — executor never reaches hindsight: HINDSIGHT_URL is not staged on Xb

- Every executor self-report shows `"hindsight": "false"`. Lifecycle passes `HINDSIGHT_URL` from `m3.env` (`service.go` passThrough);
  `podman exec ea-ditb-lifecycle printenv HINDSIGHT_URL` → unset. project/xb writes 7 keys to `m3.env` (`install.sh:282-289`), not HINDSIGHT_URL.
- The older m4 installer adds it (`m4/install.sh:214-230`, "HINDSIGHT_URL rides the env_file (m3.env)"); project/xa stages it for the CoS
  (`project/xa/compose.yaml:78`, `:8082`). The entrypoint degrades gracefully (M4 rollback §5), so the e2e still passes.
- Second finding: the shared hindsight VM publishes `:8081` (`shared/hindsight/install.sh:87`, `HINDSIGHT_PORT`/`PORT_MEMORY` default 8081;
  `comm-check.sh:89`); nothing listens on `.215:8082` (the m4-era single-VM port). So the CoS's `HINDSIGHT_URL` (`:8082`) was dead too.
- **Fixed: F18** (owner approved 2026-12-14). Executor self-report now `"hindsight": "true"` with memory entries returned; CoS → hindsight 200.

## R31 — CoS chat fails from Hermes Desktop: model hardcoded to OpenRouter GLM

- Operator connected Desktop to `ditb-cos` (`.217:8084`); every message → `provider_not_configured`. CoS log:
  `resolve_provider_client: openrouter requested but OPENROUTER_API_KEY not set`.
- `version 2/cos-profile/cos-entrypoint.sh` sets `model.default z-ai/glm-5.3-flash`, `model.provider openrouter` for `cos` and `default`,
  ignoring `MODEL_DEFAULT` which compose already passes. `inputs.yaml.example:142-143`: "the platform never hardcodes a provider".
  The estate's model is Abacus (`MODEL_ACCESS_MODE=anthropic`, `MODEL_UPSTREAM_URL`, `MODEL_DEFAULT=claude-sonnet-5`).
- The key was staged to `/root/.hermes/...`, but `HERMES_HOME=/state` (D12), so the serving profile's `.env` never got it either.
- The compose's `MODEL_API_BASE` points at an llm-proxy on Xb `:9999`, which no project installer starts (only `restart-stack.sh:72`).
- **Fixed: F17** (owner request 2026-12-14).

## R32 — `hermes chat` CLI inside the CoS refuses `/state` (owned by poc, process is root) — logged, no fix

- `project/xa/install.sh:165` `chown -R poc:poc /opt/ea` (b1a9d1e); the container runs as root. Hermes v0.23.5's gateway discovery
  (`hermes_cli/gateway_runtime_discovery.py:85-88`) rejects a control path not owned by the current uid → `unsafe_control_path`.
- Affects only an operator running `hermes -p cos chat` inside the container; the served dashboard/backend (what Desktop uses) is unaffected.
  F17 verification used a root-owned copy of the live `config.yaml` + `.env`.

## Status after F17–F19 (2026-12-14 21:25–21:40Z)

| Step | Result | Log |
|---|---|---|
| project-xa | 1st run: FAIL `health=starting` (R17, CoS recreated); re-run PASS | `f17-19/project-xa.log`, `project-xa-rerun.log` |
| CoS model config | `cos` + `default`: `custom`, `claude-sonnet-5`, `https://pccarx-szqzrq.abacus.ai`, `anthropic_messages`, `key_env PROVIDER_API_KEY` | — |
| CoS chat (live profile config) | `PONG` | — |
| project-xb | PASS; e2e `c36d97bb-e009-40ce-8e20-ebb4807f23fd` success, zero survivors, `"hindsight": "true"` | `f17-19/project-xb.log` |
| comm-check | 13 PASS, 0 FAIL | `f17-19/comm-check.log` |

## R33 — CoS tells the owner it has no gateway/roster connection (it has both)

- Owner chat via Desktop: CoS said "I don't have a working roster/gateway connection in this environment". Session log: it searched only
  `/state/profiles/cos` for roster/gateway config. `AGENTS.md` never names `$GATEWAY_URL`, the request shape, or `/work/roster`.
  Probes from the container: gateway healthz 200, roster index mounted. Also: D12's kanban board toolset was disabled.
- **Fixed: F20** (owner approved 2026-12-14). The CoS had written the wrong conclusion into a self-authored skill
  (`skills/bus-org/work-package-intake`, step 1); the new prompt block overrides it ("check these before saying any plumbing is missing").

## R34 — project-xa doesn't restart the CoS when only its profile files change — logged, no fix

- `project/xa/install.sh:167-170` copies `AGENTS.md` + `cos-entrypoint.sh` into `/opt/ea/cos/profile`, but `compose up -d` sees no
  container change, so the running CoS keeps the old prompt/toolsets (the entrypoint copies them at boot). Operator step for F20:
  `docker restart ea-ditb-cos` (user-approved). Same class as R16 (operator restart).

## Note — hermes-ephemeral executor is a boot/report shell, not an agent run

- `m3/hermes-ephemeral/entrypoint.sh:121-123` (0de5c97, 12-03): "the real runtime launch is the owner's Hermes packaging"; the script writes
  `report.json status=success` after hydration. The e2e task brief (create `acceptance.txt`) is therefore not executed; the demo repo is unchanged
  (`ephemeral-v2-demo` HEAD still `a0c074c`). This is upstream's documented state; recorded so the e2e PASS isn't over-read.
- **Superseded by C1 (R35):** the step is now completed in the entrypoint (see FIXES.md C1); hermes tasks run the agent and fail honestly.

## R35 — CoS packages "succeed" with no deliverable: the hermes executor never ran an agent

- 4 CoS submissions (`8e03b86e`, `18774d80`, `099dd387`, `423aac51`) returned `success`; their logs held only the self-report + memory dump.
  Cause: the placeholder above. Upstream deploy folder (`arvisdev/ephemeral-agent-org` @887bc28, `deploy-v2` tree sha1 `05a89df…`) is
  byte-identical to ours, and the only agent launch is coder's `claude -p`. Coder is deploy-wide (`EA_EXECUTOR_DEFAULT`, xb `compose.yaml:137`),
  and the manager rejects persona-hydrated agents for coder (`message.go:182`), so switching executors is not a route.
- **Resolved by C1** (completion of step 4/5). Those 4 tasks must be resubmitted to get output.

## R22 — worker + lifecycle are not on `ea-net` in project/xb compose

- `ea-ditb-worker` restart-loops: `temporal dial … lookup temporal … ` (DNS). Networks: worker and lifecycle are on `ea-ditb-xb_default` only;
  rabbitmq/temporal/postgres/topic-bridge are on `ea-net` (the only network with the `temporal`/`rabbitmq` aliases).
- Those two services have no `networks:` key. Pre-V2 `m1`/`m2` compose put **everything** on `ea-net` via `networks: default: external, name: ea-net`;
  project/xb declares `ea-net` as a plain external network, so services without `networks:` fall to the project default network.
- Lifecycle reports healthy (its check only opens :8090), but it can't reach rabbitmq (response publisher) or be reached by the worker by name either way.
