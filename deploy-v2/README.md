# deploy-v2/ — the V2 deploy layer

One tree: everything needed to install, run, and verify the V2 (Second
Edition) estate from a bare PVE host. Nothing in this tree depends on any
other deploy tree.

## Layout

- `m0/` — chassis stage: host provisioning, netplan, docker, UFW, name
  resolution (`install.sh`, `vm-sizing.sh`, `hosts.env.example`,
  `rabbitmq/`, `temporal/`, `go-sdk-smoke/`, `tests/`, `decision-log.md`,
  `evidence/`).
- `m1/` — topic-bridge image and compose, publish/verify flow (`install.sh`,
  `Dockerfile`, `compose.yaml`, `tests/`, `evidence/`).
- `m1-cos/` — CoS Hermes profile service (resident, `restart: unless-stopped`).
- `m2/` — lifecycle + worker services (`install.sh`, `compose.yaml`,
  `compose.m3-era.yaml`, `Dockerfile.services`, `executor-stub/`, `tests/`,
  `evidence/`).
- `m3/` — executor images and tokens (`hermes-ephemeral/`, `claude-coder/`,
  `issue-token.sh`, `llm-proxy/`, `m3.env.example`, `install.sh`,
  `concurrency-decision.md`, `evidence/`).
- `m4/` — hindsight memory stack (`hindsight/` compose + initdb, `install.sh`,
  `evidence/`).
- `m5/` — gateway + manager + CoS profile compose, agent list example,
  end-to-end deploy (`compose.yaml`, `install.sh`, `e2e-deploy.sh`,
  `Dockerfile`, `set-executor-default.py`, `report-contract.md`,
  `agent-list-example/`, `decision-log.md`, `evidence/`).

## Top-level deliverables

- `RUNBOOK-V2-BUILD.md` — the clean-build runbook: bare PVE host → passed
  TP-V2-M1 gate, stage by stage (S0–S7), each step naming its script or doc.
- `RUNBOOK-V2-NEW-PROJECT.md` — the per-project replication recipe for
- `RUNBOOK-V2-OFFBOARD.md` — retiring a finished project and handing the estate to the next one (book ch16 §16.6; Path A CoS reset / Path B estate reclone)
  adopting teams.
- `PREBUILD-CHECKLIST.md` — per-VM pre-build checklist (VM-Xa, VM-Xb, memory
  VM, registry VM, PVE host) with source decisions.
- `contract-tests/` — the reusable contract test suite (`run.py`): message-v1,
  catalog shape, spawn-env entrypoint guards. Run at every stage boundary.
- `rename-to-ea.sh` — the `ea-` naming script: re-tag images by digest,
  declare `ea-tasks` with `x-max-priority`, baseline test path under ea names.
- `security-buildstart/` — secret inventory and rotation expectations,
  registry TLS/basic-auth compose template, build-start security staging.
- `restart-stack.sh` — post-reboot bring-up of the stack in dependency order
  (`bash restart-stack.sh <execution-host>`).
- `check-workstation.sh` — verify the build workstation (docker, go, temporal
  CLI, gh, rsync, SSH auth) before running `m0/install.sh`.

## Conventions

- Secrets are never committed: per-milestone `*.env.example` files document
  the variables; real values live in gitignored env files (0600) staged at
  deploy time (`.env.registry` for the registry, milestone `.env` files).
- Composes parameterize every credential (`${VAR:?set VAR in .env}`); no
  literal secrets in tracked files.
- Every milestone gate signs its evidence into `m*/evidence/`; decision
  records live in `m*/decision-log.md` (and the root `decision-log.md`).
- Container/network/image names use the `ea-` family (`ea-net`, `ea/…`
  images, `ea-*` containers and queues); paths on the estate root at
  `/opt/ea/`.

## When a step fails

Each runbook stage names the script or doc section that owns it — failures
route there. If a milestone install fails, re-run it: every `install.sh` is
idempotent (safe to re-run against a partially configured host). For
post-reboot orphans, `restart-stack.sh` brings the stack back in dependency
order.

## Simplified deployment path (ADR-0004 role scripts)

The milestone `m0–m5` scripts below are the **gate/evidence harnesses**. The
deployment path is the role scripts (D-deploy-roles):

```
deploy-v2/shared/{infisical,hindsight,registry}/install.sh   # shared spine (one VM each)
deploy-v2/project/{xa,xb}/install.sh                          # one project = one (Xa, Xb) pair
deploy-v2/deploy.sh        # orchestrator: dependency order, --only, --project,
                           # --emit-script <name> (standalone per-project .sh), --check-only
deploy-v2/comm-check.sh    # communication check ONLY (subsequent projects: no full suite)
deploy-v2/teardown-project.sh  # remove a project + its pair (--destroy-vms opt-in)
```

Configuration: add the `vault` machine and `projects:` entries to
`deploy-v2/inputs.yaml`, then `python3 render-inputs.py inputs.yaml --render`
(writes `m0/hosts.env` and per-project `project/hosts.env.<name>`). Secrets
are read from self-hosted Infisical (D-secret-vault); staged `.env` files are
derived artifacts. Each component is idempotent with its own smoke suite;
evidence lands in that component's `evidence/` at run time.
