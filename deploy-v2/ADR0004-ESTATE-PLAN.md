# ADR-0004 deployment method on estate `ditb` — plan and findings (2026-12-11)

Owner decision (2026-12-11): move to the new deployment method (shared spine + project pair,
`deploy.sh`), per Ron. Document everything found. Branch `ea-ditb-v2` (= estate fixes rebased on
upstream `ephemeral-agent-org` `0c4d932`).

## What the method is (ADR-0004)

- **Shared spine**, one VM each, serving every project: Infisical (vault) → Hindsight → registry.
- **Project pair** per project: VM-Xa (gateway, manager, CoS) + VM-Xb (rabbitmq, temporal+pg,
  topic-bridge, lifecycle, worker, executors, egress firewall).
- Secrets: Infisical is the source of truth; on-disk `.env` files are derived from a vault read.
- `deploy.sh` runs the role scripts in order with a smoke suite each; the pair acceptance is one
  end-to-end task (gateway → executor → report, zero survivors).
- Same services and images as today. It changes the *install path*, not the runtime.

## Upstream status of these scripts (important)

| Phase | Upstream gate | Status upstream |
|---|---|---|
| P1 Infisical | TP-P1 | not run live ("built VM-free", commit `b1a9d1e`) |
| P2 hindsight/registry refit | TP-P2 | not run live |
| P3 pair scripts on live pair | TP-P3 | not run live |
| P4 `deploy.sh` | TP-P4 | not run live |
| P5 first clean 5-VM deploy | TP-P5 | not run live |

No `project/*/evidence` exists upstream. **Our run is the first live execution.** Expect defects;
each one goes in `FIXES-ADR0004-<date>.md` and on a fork branch for Ron.

## Gaps found by reading the scripts (before any run)

| # | Gap | Where | Estate fix (planned) |
|---|---|---|---|
| G1 | **No llm-proxy in the pair.** xa compose points the CoS at `http://${IP_XB}:9999`, the egress firewall allows :9999, but `project/xb/compose.yaml` has no llm-proxy service and no script installs it | `project/xb/compose.yaml` | Add the m3 llm-proxy (with our D-13/D-31 `LLM_UPSTREAM` changes) to the xb compose |
| G2 | Roster clone and `AGENT_LIST_REPO` hardcoded to `https://github.com/${GITHUB_ORG:-arvisdev}/…` | `project/xa/install.sh:158,173` | `GIT_BASE` (ADO) like D-35 |
| G3 | Executor tokens assume a **GitHub App** (`GITHUB_APP_ID`, `INSTALLATION_ID`, `app-key.pem`, preflight dies without it) | `project/xb/install.sh:255-275`, xb compose | Our D-35 ADO read/write token path (`ADO-{read,write}.token` per spawn) |
| G4 | CoS provider key = `OPENROUTER_API_KEY` | xa install + compose | Abacus via llm-proxy (D-19/D-30/D-32); CoS needs only the proxy CoS token |
| G5 | Our D-40 settings absent: `EA_ALLOWED_EXECUTORS`, `EA_MAX_CONCURRENT_TASKS`, priority; D-37 CoS egress containment | xa/xb compose | Port |
| G6 | Our D-38 CoS profile (SOUL assembly, ea-dispatch, ado-read, ESTATE.md) vs upstream xa CoS profile staging | `project/xa/install.sh` | Use `version 2/cos-profile` from our branch (already rebased) |
| G7 | xb rabbitmq healthcheck runs as root (D-02/D-05 cookie bug) | `project/xb/compose.yaml:~45` | Same fix as m0 |
| G8 | Hindsight memory scheme: v1 m4 store has our data; `shared/hindsight` is a refit with its own schema | `shared/hindsight/install.sh` | Decide: fresh store (we cleared test data in D-34, so little is lost) or migrate |
| G9 | Infisical needs operator TLS material (`tls/infisical.crt|key`) and a minted project-scoped service token | `shared/infisical` | Self-signed CA on the workstation, or internal CA |
| G10 | Infisical VM spec 2c/4G/40G; existing LXC 204 (`infisical`, .167) is 10G disk | ADR-0004 recorded row | New VM, or reuse 204 after resize |

| G11 | Scripts expect an `INFISICAL_SERVICE_TOKEN` Bearer. Current Infisical prefers machine identities (universal auth: client id/secret → short-lived access token). | all vault readers | Machine identity `ea-ditb-deployer`; deploy wrapper logs in and exports the access token as `INFISICAL_SERVICE_TOKEN` per run |
| G12 | `shared/hindsight` + `shared/registry` read `GET /api/v3/secrets/<KEY>` and parse `secret.secretValue`; that endpoint is the encrypted (non-raw) one. xa/xb use `/api/v3/secrets/raw/` (correct) | `shared/hindsight/install.sh:114`, `shared/registry/install.sh:106` | Switch to `/raw/` (expected to fail on first run otherwise; verify) |
| G13 | `shared/infisical/install.sh` assumes a fresh VM with compose; estate reuses existing native LXC 204 (other projects live there) | `shared/infisical` | Do NOT run it on 204. Additive only: nginx TLS front on :443, project `ea-ditb`, machine identity. Smoke assertions run by hand (below) |

## Owner decisions (2026-12-11)

1. Vault: **reuse LXC 204** (`infisical`, 192.168.1.167). Already initialised (1 org, 2 users, 6 other projects, e.g. BA-in-a-box, Pharmagenetic-in-a-box) — left untouched. Snapshot `pre-ea-adr0004-20261211` taken first.
2. IPs: **.215 hindsight, .216 registry, .217 Xa, .218 Xb** (.219 spare). VMIDs = last octet.
3. Memory: **fresh hindsight**; the v1 export in ADO is the fallback source if needed.
4. TLS: owner unsure → **estate internal CA** (`CN=EA ditb internal CA`, 10 y, keyUsage set). CA key on the workstation at `~/secrets/ea-ca/` (and `ea-ws:/root/ea-ca`), never on a VM. Leaf for 192.168.1.167 (825 d). CA cert installed in the trust store of 204 and the four new VMs. Can be replaced by a company CA later by re-issuing leaves only.

## Done so far (P1 infra)

| Item | State |
|---|---|
| 204 TLS front | nginx `192.168.1.167:443` → Infisical `:8080` (existing HTTP endpoint unchanged); `openssl s_client` verify 0 with the estate CA |
| Template | VMID 9000 `ubuntu-2610-ea-base` (Ubuntu 26.10 cloud image, sha256 checked, cloud-init user `poc` + workstation key) |
| VMs | 215 hindsight 4c/8G/40G · 216 registry 2c/4G/80G · 217 Xa 4c/8G/40G · 218 Xb 8c/16G/80G — all docker 29.7 / compose 2.40, 218 rootless podman 5.8.6 + linger; onboot=1 |
| Waiting on owner | Infisical UI: project `ea-ditb` + machine identity (click-steps in the chat / below) |

## Capacity

proxmox2: 56 CPU, 629 GB RAM (95 GB used), `proxmox2-data` ZFS 2.2 TB free. A full new 5-VM set
fits alongside the current four VMs.

## Proposed sequence

1. P1: vault VM + Infisical (scripted), owner bootstraps the admin account in the UI, scope keys loaded.
2. Port G1–G7 on `ea-ditb-v2` (fork branch, for Ron).
3. P2: shared hindsight + registry.
4. P3/P5: deploy the pair. Steps 3 (H1 egress firewall) and 4 (TP-V2-M1 gate) of the catch-up
   plan become part of the pair deploy and its acceptance instead of being applied to the old VMs.
5. Cutover: Desktop → new CoS; old 211–214 stopped (not deleted) for one week, then removed.
