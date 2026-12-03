# deploy-v2/project — the project pair role scripts (ADR-0004 D-deploy-roles)

These role scripts are the DEPLOYMENT path for a new project (ADR-0004 §1,
D-deploy-roles). They produce the FINAL-era state of each VM directly — no
milestone ordering, no milestone-era staged config, no ledger-24
order-sensitivity class. The m0–m5 milestone scripts are retired to
gate/evidence harnesses.

```
project/
  hosts.env.example        per-project inputs (copy to hosts.env, gitignored)
  xa/install.sh            gateway + manager + CoS profile  (front-of-house VM)
  xa/compose.yaml          the front-of-house compose (final-era shape)
  xb/install.sh            broker + temporal + pg + bridge + worker/lifecycle
                           + executors (execution VM)
  xb/compose.yaml          the execution compose (final-era shape)
  xb/ea-egress-firewall.sh the executor egress allow-list (D-APlus-egress)
  <role>/evidence/         each run's smoke evidence (written by the scripts)
```

## The pair model (D6-REV)

**One project = one (VM-Xa, VM-Xb) pair.** An Xb MAY serve multiple Xa's
(the coexistence machinery supports it), but the standard configuration is
the pair — one large project per pair, matching the single-large-project
design. N+1 onboarding = deploy one new pair; the shared spine
(infisical, hindsight, registry) is untouched.

Everything the pair deploys is named from the project:
compose project `ea-<PROJECT_NAME>-xa` / `ea-<PROJECT_NAME>-xb`, container
names `ea-<PROJECT_NAME>-*`. Two pairs can coexist on an estate without
compose-project, container-name, or port collisions (each VM belongs to one
pair; shared spine is separate VMs).

## Inputs

- `deploy-v2/m0/hosts.env` (auto-loaded when present): shared-spine values
  (hindsight/registry IPs, GitHub org/repos, model defaults, TTL).
- `deploy-v2/project/hosts.env` (required; copy from `hosts.env.example`):
  `PROJECT_NAME` (required — derives every name), the pair's ssh targets
  and IPs, vault coordinates, engine, ports, firewall CIDR, ea-net subnet,
  podman pasta alias.
- The Infisical service token: `INFISICAL_TOKEN` env or
  `INFISICAL_TOKEN_FILE` (default `deploy-v2/project/.infisical-token`,
  gitignored). Scope = the project's own Infisical scope.

## Vault contract (D-secret-vault)

The vault is authoritative; every on-disk credential is a **derived
artifact of a vault read** (staged 0600, `umask 077`, merge-never-clobber).
Per-project Infisical scope keys:

| Key | Consumed by | Purpose |
|---|---|---|
| `RABBITMQ_PASS` | xa (manager) + xb (broker, worker) | AMQP credential |
| `TEMPORAL_DB_PASS` | xb | Temporal's Postgres |
| `COS_SESSION_TOKEN` | xa (CoS) + the Desktop connection | session token |
| `COS_API_TOKEN` | xa (CoS) | gateway API token |
| `LLM_PROXY_COS_TOKEN` | xa (CoS) | llm-proxy CoS-class token |
| `HINDSIGHT_WRITE_TOKEN` | xa (CoS) | memory write scope |
| `OPENROUTER_API_KEY` | xa (CoS) | owner-amended provider key (ledger 15) |
| `AGENT_LIST_READ_TOKEN` | xa (manager) | agent-roster read token |
| `GITHUB_APP_ID` / `INSTALLATION_ID` | xb (lifecycle, spawn) | GitHub App |
| `LLM_WIKI_REPO_URL` / `LLM_WIKI_READ_TOKEN` | xb (executor boot) | wiki hydration |
| `ANTHROPIC_BASE_URL` / `ANTHROPIC_API_KEY` | xb (executor spawn) | model router |
| `MODEL_DEFAULT` | xb (executor spawn) | default model |

Out of the vault by design: the Infisical server's own bootstrap secrets,
and the GitHub App **private key** (`/opt/ea/secrets/app-key.pem` on VM-Xb,
owner-placed, 0600 — key material never passes through a vault read).

The D-offboard re-mint rule ("a credential minted for project N never
authenticates project N+1") is enforced by scoping: each project reads only
its own Infisical scope, with a scope-limited service token.

## Final-era state carried by these scripts

| Item | Where |
|---|---|
| Executor default `hermes` | xb compose: `EA_EXECUTOR_DEFAULT: hermes` (m5-era flip, made in one pass; stub stays the rollback pin) |
| Executor image switch | xb compose: `EA_IMAGE_HERMES` / `EA_IMAGE_CODER` / `EA_IMAGE` (stub) tag pins, no-pull gate asserted |
| H2 untrusted-memory wrapper | asserted in xb §2: the built `ea/hermes-ephemeral` entrypoint must contain `BEGIN/END UNTRUSTED MEMORY` markers (D-mem-governance) |
| Egress policy pins | xb §4: `ea-egress-firewall.sh` installed as `ea-egress-firewall.service` (enabled oneshot, survives reboot); topology values from `/usr/local/etc/ea-egress.env`; podman mode pins the pasta alias via `EA_SPAWN_NETWORK=pasta:-o,<alias>` in the lifecycle env |
| Engine per machine | `ENGINE` (hosts.env): docker, or **rootless Podman on the execution VM only** (carried ADR decision). Every vm-xb container command goes through `xb_engine()`; podman mode rewrites the staged socket mount to the poc user's `podman.sock` (docker-compatible API) |

## Idempotency contract

Every script is safe to re-run; a re-run converges on the same final state:

1. **Queue topology declared exactly once (OQ4).** xb probes the mgmt API
   for `ea-tasks` before any PUT; only a definitive 200 means "already
   declared" — 404, empty, or 401 all declare (the empty-probe misread bit
   the first fresh-estate build).
2. **Staged `.env` is merge-never-clobber.** Staged keys win; keys not
   re-staged are preserved. This kills the ledger-19/ledger-24 class
   (an earlier stage clobbering a later milestone's credentials).
3. **Compose `up -d` converges.** No `down`, no volume deletion; health
   checks assert the running state.
4. **Egress policy + sysctl staging are idempotent** (`iptables -C` before
   `-I`; `tee` of unit files is idempotent; service is enabled + restarted).
5. **Vault reads are pure reads.** No re-minting on re-run; if a key is
   missing or empty, the script fails loudly with the remediation instead
   of inventing a value.

## Smoke suites (ADR-0004 §4, D-deploy-gates)

| Component | Assertions |
|---|---|
| project/xa | gateway `:8083/healthz` → 200; CoS container healthy + all vault-sourced allow-list credentials present in its env (denied keys asserted absent); desktop-connection check = **manual step recorded in evidence** (`desktop-connection-MANUAL.md`) |
| project/xb | broker: `ea-tasks` declared with `x-max-priority=3` + ≥ 1 consumer; temporal healthy; **executor spawn → report `status: success` → zero survivors** (the end-to-end acceptance; coded assertions executed at validation time — the pair's gateway must be up, so run xa first) |

Every script exits non-zero on the first failed smoke assertion and writes
its evidence under `<role>/evidence/`.

## Run order

```
bash deploy-v2/project/xa/install.sh        # front-of-house first (e2e needs it)
bash deploy-v2/project/xb/install.sh        # execution VM (runs the e2e acceptance)
```

`--check-only` previews without changes. `xb/install.sh --skip-e2e`
stages/brings up without the end-to-end spawn (defer to validation time).

## Open items

- The orchestrator (`deploy.sh`, ADR-0004 P4) will drive both roles with
  `--project <name>` and emit the per-component verdict table; these
  scripts are its leaf commands.
- Capacity: one Xb per pair concentrates broker + Temporal + up to 5
  executors on one VM (review finding F9, still open) — the §9.3 soak gate
  remains the scaling control.
- Scope keys are created per project at P1 (Infisical bootstrap); these
  scripts assume the scope exists and fail with a named key if not.
