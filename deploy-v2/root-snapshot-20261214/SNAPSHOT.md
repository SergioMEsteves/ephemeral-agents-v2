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

## Machines (corrected)

| Role | VM | IP |
|---|---|---|
| estate front_of_house | 219 ditb-v2-front-219 | .219 |
| estate execution | 220 ditb-v2-exec-220 | .220 |
| memory | 215 ditb-v2-hindsight-215 | .215 |
| registry | 216 ditb-v2-registry-216 | .216 |
| vault (existing, untouched) | LXC 204 | .167 |
| project `ditb` Xa / Xb | 217 / 218 | .217 / .218 |

## Result: every component fails in its first seconds (0/4 PASS; re-confirmed after the R1 correction)

| # | Component | Fails at | Cause (upstream code) | Log |
|---|---|---|---|---|
| R1 | inputs | ~~`render-inputs.py --check`~~ **RESOLVED — operator error, not upstream** | First attempt reused the project pair (217/218) as the estate `front_of_house`/`execution` machines → `project IPs overlap machine IPs`. Upstream intends the estate-level front/exec machines to have *different* IPs from each project pair. Fixed by creating VM 219 `ditb-v2-front-219` and VM 220 `ditb-v2-exec-220` (template 9000, 4c/8G/40G, docker 29.7.2); `--check` now passes with no IP swap. | — |
| R2 | inputs | rendered `project/hosts.env` | `INFISICAL_PROJECT_ID=<fill: …>` placeholder; `IP_XA`/`IP_XB` (required by xa/xb `:?`) not emitted. Filled by hand. | — |
| R3 | deploy.sh --check-only | de-identification guard | greps `deploy-v2/project` incl. the gitignored generated `hosts.env*` → always FAIL on any real estate. | `check-only.log` |
| R4 | hindsight | vault read | non-raw `GET /api/v3/secrets/<key>?environment=prod` → 404 on current Infisical (xa/xb use `/secrets/raw/`). Also hardcodes env `prod` while project scripts use `production`. Fails silently ("OK prereqs") then | `hindsight.log` |
| R5 | hindsight | `docker build` | builds `services/hindsight-api` with `-f services/hindsight-api/Dockerfile`, which does not exist (the Dockerfile is `deploy-v2/m4/hindsight/Dockerfile.api`). | `hindsight.log` |
| R6 | registry | vault read | same non-raw 404 as R4 → `REGISTRY_USER unavailable`. | `registry.log` |
| R7 | project-xa | inputs load | `REPO_ROOT="$SCRIPT_DIR/../.."` resolves to `deploy-v2/`, so it looks for `deploy-v2/deploy-v2/project/hosts.env` → "hosts.env missing" (= earlier G41). | `project-xa.log` |
| R8 | project-xb | inputs load | same as R7. | `project-xb.log` |

Defects known from the audit but not reached (they sit behind R4–R8):
short image names (G42), plain rabbitmq healthcheck (G33), topic-bridge env (G34),
no llm-proxy service in xb compose (G24), hindsight 8081 vs xa 8082 (G26),
smoke container name `ea-<p>-temporal-1` vs `container_name: ea-<p>-temporal`,
`OPENROUTER_API_KEY:?` hard requirement in xa compose (masked here by PROVIDER_API_KEY fallback in install.sh only).

## Not done (by direction)
No patches applied. Earlier estate fixes for R4–R8 exist on fork branch `ea-ditb-v2`
(parked WIP P3 commit) and can be re-applied once the architect weighs in.
