#!/usr/bin/env bash
# =============================================================================
# project/xa — FRONT-OF-HOUSE role install (final-era state, not a replay)
# =============================================================================
# ADR-0004 D-deploy-roles / D6-REV: one project = one (VM-Xa, VM-Xb) pair;
# MULTI-XA: every Xa is independently deployable — the compose project,
# container names, and stage dir are PROJECT_NAME-derived, and every port is
# env-overridable per Xa, so N Xa fronts (each its own project/domain name)
# can run against ONE shared VM-Xb without colliding.
# This script produces the pair's front-of-house FINAL-era state directly:
#   gateway + manager (Go) + CoS profile service on the project's VM-Xa,
#   compose project + container names derived from PROJECT_NAME (hosts.env),
#   every credential staged as a DERIVED ARTIFACT of an Infisical vault read
#   (D-secret-vault), session token staged for the desktop connection.
#
# Smoke suite per ADR-0004 §4 (project/xa):
#   gateway :8083 healthz 200
#   CoS container healthy, credentials vault-sourced (allow-list asserted)
#   desktop-connection check — MANUAL evidence step (recorded, never probed)
#
# Usage:  bash deploy-v2/project/xa/install.sh [--check-only]
# Idempotent (safe re-run): staged .env uses merge-never-clobber (staged keys
# win; existing keys not re-staged are preserved — the ledger-19 class of
# clobbered CoS credentials cannot recur); compose up -d converges.
#
# Inputs (deploy-v2/project/hosts.env; shared values from deploy-v2/m0/hosts.env):
#   PROJECT_NAME (required — names the compose project ea-${PROJECT_NAME}-xa)
#   VM_XA (ssh target), IP_XA, IP_XB, IP_HINDSIGHT
#   VAULT_URL, INFISICAL_PROJECT_ID, INFISICAL_ENVIRONMENT, INFISICAL_TOKEN_FILE
#   PORT_PIPELINE_GATEWAY (8083), PORT_COS_BACKEND (8084), GATEWAY_ALLOW_CIDR
#   IMAGE_TAG
# Vault keys read (per-project Infisical scope):
#   RABBITMQ_PASS, AGENT_LIST_READ_TOKEN, LLM_PROXY_COS_TOKEN, COS_SESSION_TOKEN,
#   COS_API_TOKEN, HINDSIGHT_WRITE_TOKEN, PROVIDER_API_KEY
#     (PROVIDER_API_KEY is the provider-agnostic key; estates minted before
#      that change keep it under the legacy name OPENROUTER_API_KEY — read
#      as a fallback, never renamed silently)
#
# Read-only outside deploy-v2/project/**. RFC 5737 IPs only in tracked files.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"   # project/xa -> deploy-v2 -> repo root
PROJ="$REPO_ROOT/deploy-v2/project"
EVIDENCE="$PROJ/xa/evidence"
LOG="$EVIDENCE/install-xa.log"
mkdir -p "$EVIDENCE"

CHECK_ONLY=0
ASSUME_YES="${ASSUME_YES:-0}"
for arg in "$@"; do
  case "$arg" in
    --check-only) CHECK_ONLY=1 ;;
    -h|--help) sed 's/^# \{0,1\}//' "$0"; exit 0 ;;
    *) echo "unknown option: $arg"; exit 64 ;;
  esac
done

# ---------------------------------------------------------------- inputs
# shared-spine values first (non-fatal when absent), then the project file (required)
[ -f "$REPO_ROOT/deploy-v2/m0/hosts.env" ] && { set -a; . "$REPO_ROOT/deploy-v2/m0/hosts.env"; set +a; }
[ -f "$PROJ/hosts.env" ] && { set -a; . "$PROJ/hosts.env"; set +a; } \
  || { echo "FAIL: deploy-v2/project/hosts.env missing (copy hosts.env.example)"; exit 1; }

PROJECT_NAME="${PROJECT_NAME:?PROJECT_NAME not set in deploy-v2/project/hosts.env}"
VM_XA="${VM_XA:?VM_XA not set}"
IP_XA="${IP_XA:?IP_XA not set}"
IP_XB="${IP_XB:?IP_XB not set}"
IP_HINDSIGHT="${IP_HINDSIGHT:?IP_HINDSIGHT not set}"
IMAGE_TAG="${IMAGE_TAG:-1.0.0}"
PORT_PIPELINE_GATEWAY="${PORT_PIPELINE_GATEWAY:-8083}"
PORT_COS_BACKEND="${PORT_COS_BACKEND:-8084}"
GATEWAY_URL="http://$IP_XA:$PORT_PIPELINE_GATEWAY"
COMPOSE_NAME="ea-${PROJECT_NAME}-xa"
STAGE_DIR="/opt/ea/deploy-v2/project/$PROJECT_NAME/xa"

log()  { printf '[xa %s] %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$LOG"; }
ok()   { log "OK   - $*"; }
warn() { log "WARN - $*"; }
die()  { log "FAIL: $*"; exit 1; }
confirm() {
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: would apply — $*"; return 0; fi
  if [ "$ASSUME_YES" = "1" ]; then log "assumed — $*"; else
    local ans=""; read -r -p "  proceed? [y/N] " ans
    [ "$ans" = "y" ] || die "aborted by operator"
  fi
}

# ---------------------------------------------------------------- vault read
# D-secret-vault: Infisical (self-hosted, LAN-only) is the secrets source of
# truth. vault_get KEY -> value on stdout. The service token is staged to a
# curl auth config from stdin (0600, removed after) — never in argv/logs.
vault_get() {
  local key="$1" val token cfg
  token="${INFISICAL_TOKEN:-}"
  if [ -z "$token" ] && [ -n "${INFISICAL_TOKEN_FILE:-}" ]; then
    [ -r "$INFISICAL_TOKEN_FILE" ] || die "INFISICAL_TOKEN_FILE $INFISICAL_TOKEN_FILE missing/unreadable"
    token="$(cat "$INFISICAL_TOKEN_FILE")"
  fi
  [ -n "$token" ] || die "no Infisical service token (INFISICAL_TOKEN or INFISICAL_TOKEN_FILE)"
  cfg="$(printf 'header = "Authorization: Bearer %s"\n' "$token")"
  val="$(printf '%s' "$cfg" | curl -sf --max-time 15 -K - \
    "$VAULT_URL/api/v3/secrets/raw/$key?workspaceId=$INFISICAL_PROJECT_ID&environment=$INFISICAL_ENVIRONMENT" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["secret"]["secretValue"])')" \
    || die "vault read failed for '$key' (check VAULT_URL / project scope / service token)"
  [ -n "$val" ] || die "vault returned an empty value for '$key' — mint it in the $PROJECT_NAME scope first"
  printf '%s' "$val"
}
# vault_get_soft KEY — like vault_get but returns empty on ANY failure
# (used for keys with a legacy alias; never for load-bearing secrets).
vault_get_soft() {
  local key="$1" token=""
  token="${INFISICAL_TOKEN:-}"
  if [ -z "$token" ] && [ -n "${INFISICAL_TOKEN_FILE:-}" ] && [ -r "$INFISICAL_TOKEN_FILE" ]; then
    token="$(cat "$INFISICAL_TOKEN_FILE")"
  fi
  [ -n "$token" ] || return 1
  printf 'header = "Authorization: Bearer %s"\n' "$token" | curl -sf --max-time 15 -K - \
    "$VAULT_URL/api/v3/secrets/raw/$key?workspaceId=$INFISICAL_PROJECT_ID&environment=$INFISICAL_ENVIRONMENT" 2>/dev/null \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["secret"]["secretValue"])' 2>/dev/null
}

# ---------------------------------------------------------------- assets
check_assets() {
  local missing=() f
  for f in \
    "$REPO_ROOT/services/gateway" \
    "$REPO_ROOT/services/manager" \
    "$REPO_ROOT/deploy-v2/m5/Dockerfile" \
    "$REPO_ROOT/version 2/cos-profile/AGENTS.md" \
    "$REPO_ROOT/version 2/cos-profile/cos-entrypoint.sh" \
    "$PROJ/xa/compose.yaml"
  do [ -e "$f" ] || missing+=("$f"); done
  [ "${#missing[@]}" -eq 0 ] || {
    if [ "$CHECK_ONLY" = "1" ]; then
      log "check-only: missing assets (not a failure in check-only):"; printf '  %s\n' "${missing[@]}"; exit 0
    fi
    die "missing assets: ${missing[*]}"
  }
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$VM_XA" true \
    || die "cannot ssh to $VM_XA (the project pair's front-of-house VM)"
  ok "assets + reachability"
}

# ---------------------------------------------------------------- §1 build
build_images() {
  log "§1 — build ea/gateway:$IMAGE_TAG + ea/manager:$IMAGE_TAG (Go, multi-stage)"
  confirm "build gateway + manager images"
  if [ "$CHECK_ONLY" = "1" ]; then return 0; fi
  command -v docker >/dev/null || die "docker toolchain not found on the build host"
  docker build -f "$REPO_ROOT/deploy-v2/m5/Dockerfile" "$REPO_ROOT/services/gateway" -t "ea/gateway:$IMAGE_TAG"
  docker build -f "$REPO_ROOT/deploy-v2/m5/Dockerfile" "$REPO_ROOT/services/manager"  -t "ea/manager:$IMAGE_TAG"
  docker save "ea/gateway:$IMAGE_TAG" "ea/manager:$IMAGE_TAG" | ssh "$VM_XA" "docker load"
  ok "§1 images built + loaded on $VM_XA"
}

# ---------------------------------------------------------------- §2 stage
stage_assets() {
  log "§2 — stage compose + profile + vault-derived .env on $VM_XA ($STAGE_DIR)"
  if [ "$CHECK_ONLY" = "1" ]; then
    log "check-only: would read vault keys RABBITMQ_PASS AGENT_LIST_READ_TOKEN LLM_PROXY_COS_TOKEN COS_SESSION_TOKEN COS_API_TOKEN HINDSIGHT_WRITE_TOKEN OPENROUTER_API_KEY"
    return 0
  fi
  ssh "$VM_XA" "sudo mkdir -p $STAGE_DIR /opt/ea/cos/profile /opt/ea/cos/state /opt/ea/cos/roster /opt/ea/repos /opt/ea/reports && sudo chown -R poc:poc /opt/ea"
  # CoS profile material (persona + persistent entrypoint) + roster checkout
  scp -q "$REPO_ROOT/version 2/cos-profile/AGENTS.md" \
         "$REPO_ROOT/version 2/cos-profile/cos-entrypoint.sh" "$VM_XA:/tmp/"
  ssh "$VM_XA" "sudo cp /tmp/AGENTS.md $STAGE_DIR/AGENTS.md && sudo cp /tmp/cos-entrypoint.sh $STAGE_DIR/cos-entrypoint.sh \
    && sudo mv $STAGE_DIR/AGENTS.md $STAGE_DIR/cos-entrypoint.sh /opt/ea/cos/profile/ \
    && sudo chmod 755 /opt/ea/cos/profile/cos-entrypoint.sh && rm -f /tmp/AGENTS.md /tmp/cos-entrypoint.sh"
  # Roster catalog provenance: repo@ref is recorded in the install log and
  # the staged .env so every gate names the catalog state it ran against.
  log "catalog: ${ROSTER_REPO:-agent-roster}@${ROSTER_REF:-<default-branch>}"
  local clone_cmd="test -d /opt/ea/cos/roster/.git || git clone --depth 1"
  if [ -n "${ROSTER_REF:-}" ]; then
    clone_cmd="$clone_cmd --branch $ROSTER_REF"
  fi
  # Private roster: authenticate with the vault read token, the same x-access-token
  # URL injection as m4/install.sh:282 and m3/hermes-ephemeral/entrypoint.sh:53.
  # Never printed; stderr redacted; origin reset to the token-free URL after clone.
  local roster_url="https://github.com/${ROSTER_REPO}.git" rtok clone_url   # owner/repo as documented (F15, R25)
  rtok="$(vault_get_soft AGENT_LIST_READ_TOKEN || true)"
  clone_url="$roster_url"
  [ -z "$rtok" ] || clone_url="${roster_url/https:\/\//https:\/\/x-access-token:${rtok}@}"
  clone_cmd="$clone_cmd '$clone_url' /opt/ea/cos/roster && git -C /opt/ea/cos/roster remote set-url origin '$roster_url'"
  ssh "$VM_XA" "$clone_cmd" 2>&1 | sed 's#x-access-token:[^@]*@#x-access-token:<redacted>@#g' \
    || warn "roster checkout failed (CoS serves a stale roster until it succeeds)"
  rsync -az "$PROJ/xa/compose.yaml" "$VM_XA:$STAGE_DIR/compose.yaml"

  # ---- vault-derived .env (merge-never-clobber): staged keys WIN; keys not
  # re-staged are preserved. Every value here is a vault read, not hand truth.
  local tmp="$PROJ/xa/.env.staged.$$" pkey
  umask 077
  {
    printf 'PROJECT_NAME=%s\n' "$PROJECT_NAME"
    printf 'IMAGE_TAG=%s\n' "$IMAGE_TAG"
    printf 'IP_XA=%s\nIP_XB=%s\nIP_HINDSIGHT=%s\n' "$IP_XA" "$IP_XB" "$IP_HINDSIGHT"
    printf 'PORT_HINDSIGHT=%s\n' "${PORT_HINDSIGHT:-${PORT_MEMORY:-8081}}"   # shared hindsight port (F18, R30)
    printf 'BROKER_HOST=%s\n' "$IP_XB"
    printf 'PORT_PIPELINE_GATEWAY=%s\nPORT_COS_BACKEND=%s\n' "$PORT_PIPELINE_GATEWAY" "$PORT_COS_BACKEND"
    # Broker host port on the (possibly shared) VM-Xb — per-Xa overridable.
    printf 'PORT_BROKER_AMQP=%s\nPORT_LLM_PROXY=%s\n' "${PORT_BROKER_AMQP:-5672}" "${PORT_LLM_PROXY:-9999}"
    printf 'AGENT_LIST_REPO=%s\n' "$roster_url"   # same URL as the roster clone above (F15, R25)
    printf 'ROSTER_REF=%s\n' "${ROSTER_REF:-}"
    printf 'DEMO_REPO=%s\n' "${DEMO_REPO:?DEMO_REPO not set in hosts.env}"
    printf 'MODEL_DEFAULT=%s\n' "${MODEL_DEFAULT:?MODEL_DEFAULT not set in hosts.env}"
    # CoS provider shape — same keys xb/install.sh stages for the llm-proxy (F17, R31)
    printf 'MODEL_ACCESS_MODE=%s\nMODEL_UPSTREAM_URL=%s\n' "${MODEL_ACCESS_MODE:-openrouter}" "${MODEL_UPSTREAM_URL:-}"
    printf 'RABBITMQ_PASS=%s\n' "$(vault_get RABBITMQ_PASS)"
    printf 'AGENT_LIST_READ_TOKEN=%s\n' "$(vault_get AGENT_LIST_READ_TOKEN)"
    printf 'LLM_PROXY_COS_TOKEN=%s\n' "$(vault_get LLM_PROXY_COS_TOKEN)"
    printf 'COS_SESSION_TOKEN=%s\n' "$(vault_get COS_SESSION_TOKEN)"
    printf 'COS_API_TOKEN=%s\n' "$(vault_get COS_API_TOKEN)"
    printf 'HINDSIGHT_WRITE_TOKEN=%s\n' "$(vault_get HINDSIGHT_WRITE_TOKEN)"
    # Provider-agnostic key staging: PROVIDER_API_KEY is the platform-neutral
    # name. Estates minted before the provider-agnostic change hold the key
    # under the legacy OpenRouter-era name — fall back so both layouts work.
    # The VALUE goes into the 0600 staged .env only; it is never in git.
    pkey="$(vault_get_soft PROVIDER_API_KEY || true)"
    [ -n "$pkey" ] || pkey="$(vault_get OPENROUTER_API_KEY)"
    printf 'PROVIDER_API_KEY=%s\nOPENROUTER_API_KEY=%s\n' "$pkey" "$pkey"
  } > "$tmp"
  scp -q "$tmp" "$VM_XA:$STAGE_DIR/.env.staged" && rm -f "$tmp"
  ssh "$VM_XA" "cd $STAGE_DIR && umask 077 && \
    if [ -f .env ]; then awk -F= '!seen[\$1]++' .env.staged .env > .env.merged; else cp .env.staged .env.merged; fi && \
    chmod 600 .env.merged && mv .env.merged .env && rm -f .env.staged"
  # O1: CoS READ credential for the deliverables repo (ADO). compose mounts
  # /opt/ea/cos/profile/git-credentials -> /root/.git-credentials:ro and
  # cos-entrypoint.sh enables credential.helper store, but no project/xa step
  # wrote the file (docker then creates an empty dir at the bind source).
  # Same file shape as m1-cos/stage-repo-read-token.sh; read-only PAT only.
  local rdtok; rdtok="$(vault_get ADO_READ_TOKEN)"
  printf 'https://ea:%s@dev.azure.com\n' "$rdtok" | ssh "$VM_XA" "sudo bash -c 'f=/opt/ea/cos/profile/git-credentials; \
    [ -d \$f ] && rmdir \$f; umask 077; cat > \$f && chmod 600 \$f'" \
    || die "staging CoS git-credentials (ADO read) failed"
  printf 'DELIVERABLE_REPO_URL=%s\n' "$(vault_get DELIVERABLE_REPO_URL)" | ssh "$VM_XA" "cd $STAGE_DIR && umask 077 && \
    grep -v '^DELIVERABLE_REPO_URL=' .env > .env.n; cat >> .env.n && mv .env.n .env"
  ok "§2 staged (compose + profile + vault-derived .env, 0600)"
}

# ---------------------------------------------------------------- §3 bring-up
bring_up() {
  log "§3 — compose up ($COMPOSE_NAME) + firewall"
  if [ "$CHECK_ONLY" = "1" ]; then return 0; fi
  ssh "$VM_XA" "cd $STAGE_DIR && docker compose up -d"
  if ssh "$VM_XA" "sudo -n ufw status 2>/dev/null | grep -q 'Status: active'"; then
    # GATEWAY_ALLOW_CIDR accepts ONE CIDR or a comma/space-separated LIST —
    # multi-Xa estates name every source allowed to reach this Xa's ports.
    local cidr entries
    entries="$(printf '%s' "${GATEWAY_ALLOW_CIDR:-}" | tr ',[:space:]' '  ')"
    if [ -n "$entries" ]; then
      local rc=0
      for cidr in $entries; do
        ssh "$VM_XA" "sudo -n ufw allow from $cidr to any port $PORT_PIPELINE_GATEWAY proto tcp \
          && sudo -n ufw allow from $cidr to any port $PORT_COS_BACKEND proto tcp" || rc=1
      done
      [ "$rc" = "0" ] || die "ufw rules failed on $VM_XA"
      ok "§3   UFW: $PORT_PIPELINE_GATEWAY (gateway) + $PORT_COS_BACKEND (CoS) open from: $(printf '%s' "$entries" | tr ' ' ',')"
    else
      warn "§3   GATEWAY_ALLOW_CIDR unset — UFW openings skipped"
    fi
  else
    log "§3   UFW not active on $VM_XA — skipped"
  fi
  ok "§3 bring-up complete"
}

# ---------------------------------------------------------------- §4 smoke
# ADR-0004 §4 (project/xa): gateway 200; CoS healthy w/ vault-sourced creds;
# desktop-connection check = manual evidence step.
smoke_gateway() {
  local i
  for i in $(seq 1 40); do
    curl -sf "$GATEWAY_URL/healthz" >/dev/null 2>&1 && break
    sleep 3
    [ "$i" = 40 ] && die "smoke: gateway /healthz never came up at $GATEWAY_URL"
  done
  echo "gateway $GATEWAY_URL/healthz : HTTP $(curl -s -o /dev/null -w '%{http_code}' "$GATEWAY_URL/healthz") : PASS"
}

smoke_cos() {
  local container="ea-${PROJECT_NAME}-cos"
  local health env_missing=() kv
  health="$(ssh "$VM_XA" "docker inspect $container --format '{{.State.Health.Status}}'" 2>/dev/null || echo missing)"
  [ "$health" = "healthy" ] || die "smoke: $container health=$health (want healthy)"
  ssh "$VM_XA" "docker inspect $container --format '{{range .Config.Env}}{{println .}}{{end}}'" > "$EVIDENCE/cos-env.txt"
  # vault-sourced credentials present in the running container's env
  for kv in MODEL_API_TOKEN GATEWAY_SESSION_TOKEN GATEWAY_API_TOKEN HINDSIGHT_WRITE_TOKEN; do
    grep -Eq "^$kv=..+" "$EVIDENCE/cos-env.txt" || env_missing+=("$kv")
  done
  # provider key: PROVIDER_API_KEY or its legacy alias OPENROUTER_API_KEY
  grep -Eq '^(PROVIDER_API_KEY|OPENROUTER_API_KEY)=..+' "$EVIDENCE/cos-env.txt" \
    || env_missing+=("PROVIDER_API_KEY")
  [ "${#env_missing[@]}" -eq 0 ] || die "smoke: CoS container missing vault-sourced credentials: ${env_missing[*]}"
  # allow-list: no credential-shaped keys beyond the allow-list may appear
  for kv in GITHUB_TOKEN GITHUB_READ_TOKEN RABBITMQ_URL TEMPORAL_ADDRESS REGISTRY; do
    grep -q "^$kv=" "$EVIDENCE/cos-env.txt" && die "smoke: denied key $kv present in the CoS profile env"
  done
  echo "CoS $container : healthy, vault-sourced credentials present, allow-list clean : PASS"
}

smoke_desktop_manual() {
  # Manual step, recorded as evidence (ADR-0004 §4): the owner adds the CoS
  # backend to Hermes Desktop → Settings → Gateways as a named remote gateway
  # at VM-XA:$PORT_COS_BACKEND with COS_SESSION_TOKEN. The token's VALUE is
  # never printed — it lives in the vault (key COS_SESSION_TOKEN, project
  # scope $PROJECT_NAME) and in the staged 0600 .env on $VM_XA.
  local f="$EVIDENCE/desktop-connection-MANUAL.md"
  [ -f "$f" ] || cat > "$f" <<EOF
# Desktop connection — MANUAL evidence step (project $PROJECT_NAME)
- Date initiated: $(date -u +%F)
- Owner action: Hermes Desktop → Settings → Gateways → add remote gateway
  name: $PROJECT_NAME-cos
  address: $IP_XA:$PORT_COS_BACKEND
  session token: Infisical key COS_SESSION_TOKEN (project scope $PROJECT_NAME),
  also staged at $STAGE_DIR/.env on $VM_XA (0600). Do NOT paste the value here.
- Acceptance: a live request to the CoS from the desktop gets a response and
  the board is reachable. Record PASS/FAIL + date below when done.
- Result: <record>
EOF
  log "smoke: desktop connection recorded as a MANUAL step -> $f (operator completes it)"
}

run_smoke() {
  log "§4 — smoke suite (ADR-0004 §4 project/xa)"
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: skip smoke"; return 0; fi
  {
    echo "# project/xa smoke — project $PROJECT_NAME — $(date -u)"
    smoke_gateway
    smoke_cos
    echo "desktop connection : MANUAL (see desktop-connection-MANUAL.md)"
  } | tee "$EVIDENCE/smoke-xa.txt"
  smoke_desktop_manual
  if grep -q FAIL "$EVIDENCE/smoke-xa.txt"; then die "smoke failures above"; fi
  ok "§4 smoke green"
}

# ---------------------------------------------------------------- main
main() {
  log "=== project/xa install start (project=$PROJECT_NAME check-only=$CHECK_ONLY) ==="
  check_assets
  build_images
  stage_assets
  bring_up
  run_smoke
  log "=== project/xa install complete ==="
}
main
