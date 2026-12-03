# shared/registry — estate-wide private image registry (shared-role refit)

Refit of the S1-era build-start TLS + basic-auth registry stack
(`security-buildstart/registry/compose.tls.yaml`) onto the ADR-0004
(D-deploy-roles) shared-role shape: one script, final-era state directly,
idempotent, smoke-gated. Serves ALL agent-system pairs from its own VM
(`role: registry`).

## What it deploys (on the registry VM)

- **registry:2** behind TLS (internal-CA leaf) with **bcrypt htpasswd**
  basic auth (bcrypt is the only hash registry's htpasswd auth accepts).
- **Delete enabled** (`REGISTRY_STORAGE_DELETE_ENABLED=true`) — the
  retention tooling depends on it.
- **Retention/GC, keep-last-N** (default 3, `REGISTRY_GC_KEEP_LAST` in
  `hosts.env`): a staged `registry-retain.sh` lists repos, deletes oldest
  manifests via the API, then `registry garbage-collect`; cron'd weekly
  (and run once at install). Disk threshold (`REGISTRY_DISK_ALERT_PCT`,
  default 80) checked and warned.
- **LAN-only UFW**: `:5000` reachable from the deployment network only;
  plain HTTP is refused (400) by the TLS-configured server itself.
- Staged state: `/opt/ea/deploy-v2/shared/registry/{compose.yaml,certs/,auth/,data/,registry-retain.sh}`
  — `data/` holds estate images and is never wiped by this script.
- Workstation trust: the internal CA is installed into
  `/etc/docker/certs.d/<host>:<port>/ca.crt` so local `docker push/pull`
  (and the smoke round-trip) work.

## Credentials + TLS material (vault-first, D-secret-vault)

    export INFISICAL_URL=https://192.0.2.16        # vault VM (RFC 5737 example)
    export INFISICAL_PROJECT_ID=<shared-spine project ID>
    export INFISICAL_SERVICE_TOKEN=<service token for that project>
    export K1_INSECURE_TLS=1                       # vault's internal-CA TLS

Keys read: `REGISTRY_USER`, `REGISTRY_PASS`, `REGISTRY_TLS_CERT`,
`REGISTRY_TLS_KEY`, `REGISTRY_CA_CERT` (PEMs may be stored with literal
`\n` escapes — unescaped on read).

**Fallbacks (each warned):**
- No service token → staged gitignored `deploy-v2/shared/registry/.env`
  (0600, `REGISTRY_USER`/`REGISTRY_PASS`) — first bring-up only; the vault
  is the source of truth per ADR-0004.
- No TLS material in the vault → mints an internal CA + leaf **on the VM**
  with openssl (S1-era bootstrap exception). Preferred convergence: mint
  once, store in Infisical, re-run — vault material then wins.

## Run

    bash deploy-v2/shared/registry/install.sh --check-only   # preview
    bash deploy-v2/shared/registry/install.sh                # deploy + smoke
    bash deploy-v2/shared/registry/install.sh --no-gc        # skip the GC pass

## Smoke suite (ADR-0004 §4, non-zero exit on first failure)

| # | Assertion |
|---|---|
| S1 | TLS login (`/v2/` with credentials, `--cacert` internal CA) → 200 |
| S2 | auth-negative (no credentials) → 401 |
| S3 | push (`ea/smoke:<tag>`) → pull **by digest** → delete manifest (202) |
| S4 | plain HTTP request → 400 |

Smoke never records credential values; the throwaway digest is the only
identifier logged.

## Evidence

`evidence/` — see its README (logs + smoke files, captured at run time).

## Credential distribution rule (carried from S1)

Registry basic-auth exists only in the install scripts' environment /
vault — never in compose files or tracked files. Executors receive pull
credentials through the project-pair scope (`project/xb` reads them from
Infisical per-project scopes), not from this directory.
