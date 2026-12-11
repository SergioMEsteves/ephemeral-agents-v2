#!/usr/bin/env bash
# =============================================================================
# shared/hindsight — refit of the m4-era memory stack onto the shared-role
# shape (ADR-0004 D-deploy-roles). FINAL-era state directly: no milestone
# switching, no milestone prereqs, safe to re-run.
# =============================================================================
# What it deploys (on the memory VM only — its own Postgres instance, never
# shared):
#   - pgvector/pgvector:pg16 + the hindsight-api Go service (compose project
#     ea-hindsight), LAN-reachable on HINDSIGHT_PORT (default 8081)
#   - credentials sourced VAULT-FIRST from self-hosted Infisical
#     (D-secret-vault); a staged-env fallback is allowed ONLY with an
#     explicit warning
#   - LAN-only UFW for the API port
#   - ADR-0004 §4 smoke suite: /healthz 200 · scope write → pointer recall →
#     read-back · pgvector store reachable. Exits non-zero on the FIRST
#     failed assertion.
#
# Usage:  bash deploy-v2/shared/hindsight/install.sh [--check-only]
#   --check-only   preview: log what would change, touch nothing remote
#   --help         this text
#
# Configuration (hosts.env is auto-loaded; env overrides win):
#   VM_HINDSIGHT      memory VM address (hosts.env; RFC 5737 example 192.0.2.12)
#   VM_HINDSIGHT_NAME memory VM hostname for ssh (hosts.env)
#   HINDSIGHT_PORT    host port (default 8081 — dedicated VM, no 8082 shift)
#   IMAGE_TAG         hindsight-api image tag (default 1.0.0)
#   SSH_USER          ssh user on the VM (default: your current user)
#
# Vault mechanism (D-secret-vault, vault-first):
#   Secrets are read from self-hosted Infisical over its HTTP API using an
#   Infisical SERVICE TOKEN. You supply, in the environment (never in any
#   tracked file):
#     INFISICAL_URL          e.g. https://192.0.2.16 (the vault VM)
#     INFISICAL_PROJECT_ID   project/workspace ID that holds the shared spine
#     INFISICAL_SERVICE_TOKEN  a service token scoped to that project
#   Secrets read (shared-spine scope):
#     HINDSIGHT_DB_PASS      Postgres password for the hindsight stack
#     EMBEDDING_PROVIDER     http | none   (EMBEDDINGS mode; D-embed)
#     EMBEDDING_API_KEY      provider key (required unless PROVIDER=none)
#   K1_INSECURE_TLS=1 lets curl accept the vault's internal-CA TLS (LAN only).
#
#   FALLBACK (explicit warning emitted): if no service token is present, the
#   script reads the staged gitignored file deploy-v2/shared/hindsight/.env
#   (0600) for the same keys. Per ADR-0004 the .env on disk is a DERIVED
#   ARTIFACT of a vault read — the fallback is for first-bring-up only; move
#   the values into Infisical and re-run.
#
# Assets required in the repo:
#   services/hindsight-api/   (Go API; built here and docker-saved to the VM)
# Rollback: compose down on the VM; volumes only on a true re-do.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_V2="$(cd "$SCRIPT_DIR/../.." && pwd)"
REPO_ROOT="$(cd "$DEPLOY_V2/.." && pwd)"
EVIDENCE="$SCRIPT_DIR/evidence"
mkdir -p "$EVIDENCE"
LOG="$EVIDENCE/install-$(date -u +%Y%m%dT%H%M%SZ).log"

CHECK_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --check-only) CHECK_ONLY=1 ;;
    -h|--help) sed 's/^# \{0,1\}//' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 64 ;;
  esac
done

# ---------------------------------------------------------------- hosts.env
# deploy-v2/hosts.env is the shared-era source of truth; m0/hosts.env is the
# milestone-era path still produced by render-inputs.py — load whichever
# exists (deploy-v2/hosts.env wins). set -a so children inherit.
if   [ -f "$DEPLOY_V2/hosts.env" ];     then set -a; . "$DEPLOY_V2/hosts.env"; set +a
elif [ -f "$DEPLOY_V2/m0/hosts.env" ]; then set -a; . "$DEPLOY_V2/m0/hosts.env"; set +a
else
  warn_hosts() { echo "WARN: no hosts.env found (deploy-v2/hosts.env or deploy-v2/m0/hosts.env) — falling back to env/RFC 5737 defaults" >&2; }
  warn_hosts
fi
# hosts.env vars are referenced by name below (SC2034 intentional)

VM_HINDSIGHT="${VM_HINDSIGHT:-192.0.2.12}"          # RFC 5737 placeholder
VM_HINDSIGHT_NAME="${VM_HINDSIGHT_NAME:-vm-hindsight}"
SSH_USER="${SSH_USER:-}"
HINDSIGHT_VM="${SSH_USER:+$SSH_USER@}${VM_HINDSIGHT_NAME}"
HINDSIGHT_PORT="${HINDSIGHT_PORT:-${PORT_MEMORY:-8081}}"
IMAGE_TAG="${IMAGE_TAG:-1.0.0}"
HINDSIGHT_URL="http://${VM_HINDSIGHT}:${HINDSIGHT_PORT}"
UFW_CIDR="${UFW_CIDR:-192.0.2.0/24}"                # deployment network (placeholder)

log()  { printf '[hindsight %s] %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$LOG"; }
ok()   { log "OK   - $*"; }
warn() { log "WARN - $*"; }
die()  { log "FAIL: $*"; exit 1; }

remote() {  # remote <cmd…> — run on the memory VM (or echo under --check-only)
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: remote($HINDSIGHT_VM): $*"; return 0; fi
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$HINDSIGHT_VM" "$*"
}

# ---------------------------------------------------------------- vault reads
# vault_get KEY — Infisical-first secret read. Mechanism: HTTP API
#   GET  $INFISICAL_URL/api/v3/secrets/KEY?environment=prod&workspaceId=$ID
#   Authorization: Bearer $INFISICAL_SERVICE_TOKEN
# (the `infisical` CLI wraps the same endpoint if you prefer it). On success
# the value goes to stdout; the raw token/secret never touches a tracked
# file and never appears in the log.
vault_get() {
  local key="$1"
  if [ -n "${INFISICAL_SERVICE_TOKEN:-${INFISICAL_TOKEN:-}}" ] && [ -n "${INFISICAL_URL:-}" ]; then
    local curlargs=(curl -fsS --max-time 10)
    [ "${K1_INSECURE_TLS:-0}" = "1" ] && curlargs+=(-k)
  [ -n "${INFISICAL_CACERT:-}" ] && curlargs+=(--cacert "$INFISICAL_CACERT")  # FIX-ADR0004-G12: verify internal CA instead of -k
    "${curlargs[@]}" "$INFISICAL_URL/api/v3/secrets/raw/$key?environment=${INFISICAL_ENVIRONMENT:-prod}&workspaceId=${INFISICAL_PROJECT_ID:-}" \
      -H "Authorization: Bearer ${INFISICAL_SERVICE_TOKEN:-${INFISICAL_TOKEN:-}}" \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["secret"]["secretValue"])'
    return 0
  fi
  return 1
}

# vault_or_env VAR — set $VAR from the vault; else from staged .env with an
# explicit warning; else empty (caller decides whether that is fatal).
vault_or_env() {
  local var="$1" v
  if v="$(vault_get "$var")"; then
    printf -v "$var" '%s' "$v"; export "$var"
    return 0
  fi
  local envf="$SCRIPT_DIR/.env"
  if [ -z "${INFISICAL_SERVICE_TOKEN:-${INFISICAL_TOKEN:-}}" ] && [ -f "$envf" ]; then
    v="$(grep -E "^${var}=" "$envf" | head -1 | cut -d= -f2-)"
    if [ -n "$v" ]; then
      printf -v "$var" '%s' "$v"; export "$var"
      warn "STAGED-ENV FALLBACK: $var read from $envf, not Infisical — the vault is the source of truth (ADR-0004 D-secret-vault); stage it in the vault and re-run"
      return 0
    fi
  fi
  return 1
}

# ---------------------------------------------------------------- prereqs
prereqs() {
  log "prereqs"
  local t; t="$(mktemp)"
  # assets (local, cheap): the Go API service must exist to build
  [ -d "$REPO_ROOT/services/hindsight-api" ] || die "missing asset: services/hindsight-api/ (build it first, per the POC Go convention)"
  [ -f "$DEPLOY_V2/m4/hindsight/Dockerfile.api" ] || die "missing asset: deploy-v2/m4/hindsight/Dockerfile.api"
  # remote reachability + docker
  if [ "$CHECK_ONLY" = "0" ]; then
    ssh -o BatchMode=yes -o ConnectTimeout=8 "$HINDSIGHT_VM" "docker version >/dev/null" 2>"$t" \
      || die "$HINDSIGHT_VM not reachable / docker down ($(cat "$t"))"
    # name resolution both ways (estate rule: one mechanism, pve_dns or hosts_file)
    remote "getent hosts $VM_HINDSIGHT_NAME >/dev/null" || warn "$VM_HINDSIGHT_NAME does not resolve on the VM itself — PVE DNS or /etc/hosts, single-mechanism rule"
  fi
  # credentials: DB password is always required
  vault_or_env HINDSIGHT_DB_PASS || die "HINDSIGHT_DB_PASS unavailable: no Infisical service token (set INFISICAL_URL / INFISICAL_PROJECT_ID / INFISICAL_SERVICE_TOKEN) and no staged $SCRIPT_DIR/.env"
  if vault_or_env EMBEDDING_PROVIDER; then :; else EMBEDDING_PROVIDER="http"; fi
  if [ "$EMBEDDING_PROVIDER" != "none" ] && [ "${EMBEDDING_API_KEY:-}" = "" ]; then
    vault_or_env EMBEDDING_API_KEY || warn "EMBEDDING_API_KEY unset — hindsight runs the zero-vector fallback (EMBEDDINGS=none): writes succeed, reads are meaningless (D-embed)"
  fi
  ok "prereqs"
}

# ---------------------------------------------------------------- deploy
deploy() {
  log "deploying hindsight on $HINDSIGHT_VM (final-era state)"
  if [ "$CHECK_ONLY" = "1" ]; then
    log "check-only: would build ea/hindsight-api:$IMAGE_TAG and stage /opt/ea/deploy-v2/shared/hindsight/"
    return 0
  fi
  # 1. build + ship the API image (registry-first ordering means the shared
  #    registry may not exist yet — docker save/load is the transport)
  # FIX-ADR0004-G17: services/hindsight-api has no Dockerfile; the image recipe
  # lives at deploy-v2/m4/hindsight/Dockerfile.api (same as m4/install.sh).
  docker build -f "$DEPLOY_V2/m4/hindsight/Dockerfile.api" "$REPO_ROOT/services/hindsight-api" \
    -t "ea/hindsight-api:$IMAGE_TAG"
  docker save "ea/hindsight-api:$IMAGE_TAG" | ssh "$HINDSIGHT_VM" "docker load"
  # 2. stage: /opt/ea is root-owned — create with sudo, then hand to the ssh user
  remote "sudo mkdir -p /opt/ea/deploy-v2/shared/hindsight && sudo chown -R \"\$(id -un):\$(id -gn)\" /opt/ea/deploy-v2/shared"
  umask 077
  # derived artifact: written from the vault read each run (0600, untracked)
  {
    echo "HINDSIGHT_DB_PASS=$HINDSIGHT_DB_PASS"
    echo "EMBEDDING_PROVIDER=$EMBEDDING_PROVIDER"
    [ -n "${EMBEDDING_API_KEY:-}" ] && echo "EMBEDDING_API_KEY=$EMBEDDING_API_KEY"
    echo "HINDSIGHT_PORT=$HINDSIGHT_PORT"
    echo "IMAGE_TAG=$IMAGE_TAG"
  } > "$SCRIPT_DIR/.env"
  chmod 600 "$SCRIPT_DIR/.env"
  ssh "$HINDSIGHT_VM" "cat > /opt/ea/deploy-v2/shared/hindsight/.env" < "$SCRIPT_DIR/.env"
  ssh "$HINDSIGHT_VM" "cat > /opt/ea/deploy-v2/shared/hindsight/initdb.sql" <<'SQL'
-- shared hindsight schema (ADR-0004 P2 refit of the m4-era POC contract)
CREATE EXTENSION IF NOT EXISTS vector;
CREATE TABLE IF NOT EXISTS memory_entries (
  task_id   text,
  agent_ref text,
  scope     text,              -- 'session' | 'cross-task'
  body      jsonb,
  embedding vector(1536),      -- dim per provider (1536 = text-embedding-3-small);
                               -- changing provider/dimension forces a table rebuild
  created   timestamptz default now()
);
SQL
  ssh "$HINDSIGHT_VM" "cat > /opt/ea/deploy-v2/shared/hindsight/compose.yaml" <<'YAML'
name: ea-hindsight
services:
  hindsight-pg:
    container_name: ea-hindsight-pg
    image: "pgvector/pgvector:pg16"        # pgvector in one image (pin) — plain postgres:16 lacks `vector`
    environment:
      POSTGRES_DB: hindsight
      POSTGRES_USER: hindsight
      POSTGRES_PASSWORD: ${HINDSIGHT_DB_PASS}
    volumes:
      - "ea-hindsight-pg-data:/var/lib/postgresql/data"
      - "./initdb.sql:/docker-entrypoint-initdb.d/01-init.sql:ro"
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U hindsight"]
      interval: 10s
  hindsight-api:
    container_name: ea-hindsight-api
    image: "ea/hindsight-api:${IMAGE_TAG}"
    environment:
      DB_DSN: "postgres://hindsight:${HINDSIGHT_DB_PASS}@hindsight-pg:5432/hindsight?sslmode=disable"
      LISTEN: "0.0.0.0:8081"
      EMBEDDINGS: ${EMBEDDING_PROVIDER}
      EMBEDDING_API_KEY: ${EMBEDDING_API_KEY:-}
    depends_on:
      hindsight-pg:
        condition: service_healthy
    restart: unless-stopped
    healthcheck:
      # /healthz is the API's own probe (install §-wait and the smoke suite
      # S1 both key on it). The image (debian-slim, Dockerfile.api installs
      # only ca-certificates) ships no curl/wget — a TCP connect on the
      # listen port via bash is the in-container equivalent.
      test: ["CMD-SHELL", "bash -c '</dev/tcp/127.0.0.1/8081'"]
      interval: 10s
      timeout: 5s
      retries: 12
    ports:
      - "${HINDSIGHT_PORT}:8081"   # dedicated memory VM — 8081, no coexistence shift
volumes:
  ea-hindsight-pg-data: {}
YAML
  remote "cd /opt/ea/deploy-v2/shared/hindsight && docker compose up -d"
  local i
  for i in $(seq 1 40); do
    remote "curl -sf $HINDSIGHT_URL/healthz >/dev/null" 2>/dev/null && break
    sleep 3
    [ "$i" = 40 ] && die "hindsight /healthz never came up (pgvector image? .env pass? API image load?)"
  done
  ok "hindsight up: $HINDSIGHT_URL"
}

# ---------------------------------------------------------------- firewall
open_firewall() {
  # owner baseline = SSH only; this script owns ONLY the API port, LAN-restricted
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: would open UFW $HINDSIGHT_PORT from $UFW_CIDR"; return 0; fi
  remote "sudo -n ufw status | grep -q 'Status: active'" \
    || { log "UFW not active on $HINDSIGHT_VM — skipped (LAN-only policy unenforced; record in evidence)"; return 0; }
  remote "sudo -n ufw allow from $UFW_CIDR to any port $HINDSIGHT_PORT proto tcp" \
    || die "ufw rule failed on $HINDSIGHT_VM"
  ok "UFW: $HINDSIGHT_PORT open on $HINDSIGHT_VM from $UFW_CIDR only"
}

# ---------------------------------------------------------------- smoke suite
# ADR-0004 §4: /healthz 200 · scope write → pointer recall → read-back ·
# pgvector store reachable. Exits non-zero on the FIRST failed assertion.
smoke() {
  log "smoke suite -> $EVIDENCE/"
  [ "$CHECK_ONLY" = "1" ] && { log "check-only: smoke suite skipped"; return 0; }
  local out="$EVIDENCE/smoke-$(date -u +%Y%m%dT%H%M%SZ).txt"
  echo "# hindsight smoke — $(date -u) · ADR-0004 §4 suite" > "$out"
  fail_assert() { echo "$1 : FAIL" | tee -a "$out"; die "smoke: $1"; }
  pass_assert() { echo "$1 : PASS" | tee -a "$out"; ok "$1"; }
  local task_id="smoke-$(date -u +%Y%m%dT%H%M%S)"
  local code body r recall pgv
  # S1 — /healthz 200
  code="$(remote "curl -s -o /dev/null -w '%{http_code}' $HINDSIGHT_URL/healthz")"
  [ "$code" = "200" ] && pass_assert "S1 /healthz 200" || fail_assert "S1 /healthz 200 (got $code)"
  # S2 — scope write → pointer recall → read-back (cross-task scope so a
  #     DIFFERENT task_id can recall the entry by query = the pointer path)
  body="{\"task_id\":\"$task_id\",\"agent_ref\":\"smoke\",\"scope\":\"cross-task\",\"body\":{\"summary\":\"$task_id\",\"learning\":\"install.sh smoke entry\"}}"
  r="$(remote "curl -s -XPOST $HINDSIGHT_URL/memory/write -H 'content-type: application/json' -d '$body'")"
  [ -n "$r" ] && [ "$r" != "CURL-FAIL" ] || fail_assert "S2 scope write (write=$r)"
  recall="$(remote "curl -s \"$HINDSIGHT_URL/memory/read?task_id=other-$task_id&scope=cross-task&q=$task_id\"")"
  r="$(remote "curl -s \"$HINDSIGHT_URL/memory/read?task_id=$task_id&scope=cross-task\"")"
  echo "$r" | grep -q "$task_id" && echo "$recall" | grep -q "$task_id" \
    && pass_assert "S2 scope write -> pointer recall -> read-back" \
    || fail_assert "S2 scope write -> pointer recall -> read-back (recall=$recall read=$r)"
  # S3 — pgvector store reachable (extension present in its OWN Postgres instance)
  pgv="$(remote "docker exec ea-hindsight-pg psql -U hindsight -tAc \"SELECT extname FROM pg_extension WHERE extname='vector'\"")"
  [ "$pgv" = "vector" ] && pass_assert "S3 pgvector store reachable (isolated instance ea-hindsight-pg)" \
    || fail_assert "S3 pgvector store reachable (got '$pgv')"
  ok "smoke suite PASS ($out)"
}

# ---------------------------------------------------------------- main
main() {
  log "=== shared/hindsight install start (check-only=$CHECK_ONLY) ==="
  prereqs
  deploy
  open_firewall
  smoke
  log "=== shared/hindsight install complete ==="
}
main
