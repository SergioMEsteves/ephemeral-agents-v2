# shared/hindsight — estate-wide memory service (shared-role refit)

Refit of the m4-era memory stack onto the ADR-0004 (D-deploy-roles) shared-role
shape: one script, final-era state directly, idempotent, smoke-gated. It serves
ALL agent-system pairs estate-wide from its own VM (`role: memory` in
`inputs.yaml` — the old per-pair coexistence port shift to 8082 is gone; the
dedicated VM publishes **8081**).

## What it deploys (on the memory VM)

- **pgvector/pgvector:pg16** + the Go **hindsight-api** (compose project
  `ea-hindsight`, its own Postgres instance — never shared), schema per the
  POC contract (`memory_entries`, `vector(1536)`, `session`/`cross-task` scopes).
- Image transport: built locally from `services/hindsight-api/` and
  `docker save | ssh docker load` — the shared registry deploys AFTER hindsight
  (vault-first ordering), so the registry cannot be the transport here.
- **LAN-only UFW** for the API port.
- Staged state: `/opt/ea/deploy-v2/shared/hindsight/{compose.yaml,initdb.sql,.env}`
  — the `.env` is a **derived artifact of a vault read** (0600, untracked),
  rewritten on every run.

## Credentials (vault-first, D-secret-vault)

Secrets are read from self-hosted Infisical over its HTTP API with a service
token (never stored in any tracked file):

    export INFISICAL_URL=https://192.0.2.16        # vault VM (RFC 5737 example)
    export INFISICAL_PROJECT_ID=<shared-spine project ID>
    export INFISICAL_SERVICE_TOKEN=<service token for that project>
    export K1_INSECURE_TLS=1                       # vault's internal-CA TLS, LAN only

Keys read: `HINDSIGHT_DB_PASS`, `EMBEDDING_PROVIDER` (`http` | `none`),
`EMBEDDING_API_KEY` (required unless provider is `none`).

**Fallback:** with no service token, the script reads the staged gitignored
`deploy-v2/shared/hindsight/.env` (0600) and prints an explicit warning —
per ADR-0004 that file is a derived artifact, not hand-authored truth; use it
for first bring-up only, then stage the values in the vault and re-run.

## Run

    bash deploy-v2/shared/hindsight/install.sh --check-only   # preview
    bash deploy-v2/shared/hindsight/install.sh                # deploy + smoke

Safe to re-run: re-syncs files, `compose up -d`, re-verifies; volumes are
never touched (data volume `ea-hindsight-pg-data`).

## Smoke suite (ADR-0004 §4, non-zero exit on first failure)

| # | Assertion |
|---|---|
| S1 | `/healthz` → 200 |
| S2 | scope write (`cross-task`) → pointer recall from a **different** `task_id` via `q=` → read-back by the writer's `task_id` |
| S3 | pgvector store reachable (`SELECT extname` = `vector` on the isolated instance) |

## Evidence

`evidence/` — see its README. Logs are timestamped; smoke files record PASS
lines only and contain no secret values.

## Out of scope here

llm-wiki is a git repo executors clone at boot — no `LLMWIKI_URL`, nothing
installed by this script. Wiring `HINDSIGHT_URL` into lifecycle/executor env
is the project-pair scripts' job (`project/xa`, `project/xb`).
