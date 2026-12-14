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
