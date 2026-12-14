#!/usr/bin/env bash
# =============================================================================
# project/xa — FRONT-OF-HOUSE role install (final-era state, not a replay)
# =============================================================================
# ADR-0004 D-deploy-roles / D6-REV: one project = one (VM-Xa, VM-Xb) pair;
# this script produces the pair's front-of-house FINAL-era state directly:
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
#   COS_API_TOKEN, HINDSIGHT_WRITE_TOKEN, OPENROUTER_API_KEY
#
# Read-only outside deploy-v2/project/**. RFC 5737 IPs only in tracked files.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"   # FIX-ADR0004-G41: script is 3 levels deep (deploy-v2/project/xb); ../.. landed in deploy-v2/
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
[ -f "$REPO_ROOT/deploy-v2/hosts.env" ] && { set -a; . "$REPO_ROOT/deploy-v2/hosts.env"; set +a; }   # FIX-ADR0004-G40: the shared spine's inputs file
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
PORT_MEMORY="${PORT_MEMORY:-8081}"       # FIX-ADR0004-G26
GIT_PROVIDER="${GIT_PROVIDER:-github}"   # FIX-ADR0004-G25: github | ado (estate D-35)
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
  local key="$1" val token cfg base cacert=()
  base="${VAULT_URL:-${INFISICAL_URL:-}}"   # FIX-ADR0004-G40: shared spine names it INFISICAL_URL
  [ -n "$base" ] || die "VAULT_URL / INFISICAL_URL not set"
  token="${INFISICAL_TOKEN:-}"   # FIX-ADR0004-G11: universal-auth access token (shared/infisical login) or a service token
  if [ -z "$token" ] && [ -n "${INFISICAL_TOKEN_FILE:-}" ]; then
    [ -r "$INFISICAL_TOKEN_FILE" ] || die "INFISICAL_TOKEN_FILE $INFISICAL_TOKEN_FILE missing/unreadable"
    token="$(cat "$INFISICAL_TOKEN_FILE")"
  fi
  [ -n "$token" ] || die "no Infisical token (INFISICAL_TOKEN or INFISICAL_TOKEN_FILE)"
  [ -n "${INFISICAL_CACERT:-}" ] && cacert=(--cacert "$INFISICAL_CACERT")   # FIX-ADR0004-G12: verify the internal CA
  cfg="$(printf 'header = "Authorization: Bearer %s"\n' "$token")"
  val="$(printf '%s' "$cfg" | curl -sf --max-time 15 "${cacert[@]}" -K - \
    "$base/api/v3/secrets/raw/$key?workspaceId=$INFISICAL_PROJECT_ID&environment=${INFISICAL_ENVIRONMENT:-prod}")" \
    || die "vault read failed for '$key'"
  # FIX-ADR0004-G15: the raw endpoint returns JSON; extract .secret.secretValue (was: whole body staged as the value)
  val="$(printf '%s' "$val" | python3 -c 'import json,sys; sys.stdout.write(json.load(sys.stdin)["secret"]["secretValue"])')" \
    || die "vault response for '$key' is not raw-secret JSON"
  [ -n "$val" ] || die "vault returned an empty value for '$key' — mint it in the $PROJECT_NAME scope first"
  printf '%s' "$val"
}

vault_try() { ( vault_get "$1" ) 2>/dev/null || true; }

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
  # FIX-ADR0004-G37: the CoS runs ea/hermes-ephemeral but xa never built/loaded it
  # (compose up failed "pull access denied" on a fresh Xa). Build it here too.
  docker build -f "$REPO_ROOT/deploy-v2/m3/hermes-ephemeral/Dockerfile" \
    --build-arg HERMES_INSTALLER_URL="${HERMES_INSTALLER_URL:-https://hermes-agent.nousresearch.com/install.sh}" \
    "$REPO_ROOT/deploy-v2/m3/hermes-ephemeral" -t "ea/hermes-ephemeral:$IMAGE_TAG"
  if [ "${XA_SKIP_LOAD:-0}" = "1" ]; then
    log "XA_SKIP_LOAD=1 — the build host IS $VM_XA (DOCKER_HOST=ssh://$VM_XA); no save/load"
  else
    docker save "ea/gateway:$IMAGE_TAG" "ea/manager:$IMAGE_TAG" "ea/hermes-ephemeral:$IMAGE_TAG" | ssh "$VM_XA" "docker load"
  fi
  ok "§1 images built + loaded on $VM_XA"
}

# ---------------------------------------------------------------- §2 stage
stage_assets() {
  log "§2 — stage compose + profile + vault-derived .env on $VM_XA ($STAGE_DIR)"
  if [ "$CHECK_ONLY" = "1" ]; then
    log "check-only: would read vault keys RABBITMQ_PASS AGENT_LIST_READ_TOKEN LLM_PROXY_COS_TOKEN COS_SESSION_TOKEN COS_API_TOKEN HINDSIGHT_WRITE_TOKEN LLM_WIKI_REPO_URL (+ optional OPENROUTER_API_KEY)"
    return 0
  fi
  ssh "$VM_XA" "sudo mkdir -p $STAGE_DIR /opt/ea/cos/profile /opt/ea/cos/state /opt/ea/cos/roster /opt/ea/repos /opt/ea/reports && sudo chown -R poc:poc /opt/ea"
  # CoS profile material (persona + persistent entrypoint) + roster checkout
  # FIX-ADR0004-G38: stage the whole cos-profile (ESTATE.md deployment map + estate
  # skills ea-estate/ea-dispatch/ado-read, estate D-38) — only AGENTS.md and the
  # entrypoint were staged, so the CoS booted without its skills or deployment map.
  rsync -az --delete --exclude 'git-credentials' "$REPO_ROOT/version 2/cos-profile/" "$VM_XA:/opt/ea/cos/profile/"
  ssh "$VM_XA" "chmod 755 /opt/ea/cos/profile/cos-entrypoint.sh"
  # FIX-ADR0004-G25: the compose mounts /opt/ea/cos/profile/git-credentials but nothing
  # created it (docker then bind-mounts an empty DIRECTORY). Stage the read credential.
  local gc="$PROJ/xa/.env.gitcred.staged.$$"
  if [ "$GIT_PROVIDER" = "ado" ]; then
    printf 'https://ea:%s@%s\n' "$(vault_get AGENT_LIST_READ_TOKEN)" "${GIT_HOST:-dev.azure.com}" > "$gc"
  else
    printf 'https://x-access-token:%s@github.com\n' "$(vault_get AGENT_LIST_READ_TOKEN)" > "$gc"
  fi
  scp -q "$gc" "$VM_XA:/opt/ea/cos/profile/git-credentials" && rm -f "$gc"
  ssh "$VM_XA" "chmod 600 /opt/ea/cos/profile/git-credentials"
  # Roster catalog provenance: repo@ref is recorded in the install log and
  # the staged .env so every gate names the catalog state it ran against.
  local roster_url="${AGENT_LIST_REPO:-https://github.com/${GITHUB_ORG:-arvisdev}/${ROSTER_REPO##*/}.git}"
  log "catalog: $roster_url@${ROSTER_REF:-<default-branch>}"
  local clone_cmd="test -d /opt/ea/cos/roster/.git || git -c credential.helper='store --file=/opt/ea/cos/profile/git-credentials' clone --depth 1"
  if [ -n "${ROSTER_REF:-}" ]; then
    clone_cmd="$clone_cmd --branch $ROSTER_REF"
  fi
  clone_cmd="$clone_cmd $roster_url /opt/ea/cos/roster"
  ssh "$VM_XA" "$clone_cmd" \
    || warn "roster checkout failed (CoS serves a stale roster until it succeeds)"
  rsync -az "$PROJ/xa/compose.yaml" "$VM_XA:$STAGE_DIR/compose.yaml"

  # ---- vault-derived .env (merge-never-clobber): staged keys WIN; keys not
  # re-staged are preserved. Every value here is a vault read, not hand truth.
  local tmp="$PROJ/xa/.env.staged.$$"
  umask 077
  {
    printf 'PROJECT_NAME=%s\n' "$PROJECT_NAME"
    printf 'IMAGE_TAG=%s\n' "$IMAGE_TAG"
    printf 'IP_XA=%s\nIP_XB=%s\nIP_HINDSIGHT=%s\n' "$IP_XA" "$IP_XB" "$IP_HINDSIGHT"
    printf 'BROKER_HOST=%s\n' "$IP_XB"
    printf 'PORT_PIPELINE_GATEWAY=%s\nPORT_COS_BACKEND=%s\n' "$PORT_PIPELINE_GATEWAY" "$PORT_COS_BACKEND"
    printf 'AGENT_LIST_REPO=%s\n' "${AGENT_LIST_REPO:-https://github.com/${GITHUB_ORG:-arvisdev}/${ROSTER_REPO:-agent-roster}.git}"   # FIX-ADR0004-G25
    printf 'ROSTER_REF=%s\n' "${ROSTER_REF:-}"
    printf 'DEMO_REPO=%s\n' "${DEMO_REPO:?DEMO_REPO not set in hosts.env}"
    printf 'MODEL_DEFAULT=%s\n' "${MODEL_DEFAULT:?MODEL_DEFAULT not set in hosts.env}"
    printf 'RABBITMQ_PASS=%s\n' "$(vault_get RABBITMQ_PASS)"
    printf 'AGENT_LIST_READ_TOKEN=%s\n' "$(vault_get AGENT_LIST_READ_TOKEN)"
    printf 'LLM_PROXY_COS_TOKEN=%s\n' "$(vault_get LLM_PROXY_COS_TOKEN)"
    printf 'COS_SESSION_TOKEN=%s\n' "$(vault_get COS_SESSION_TOKEN)"
    printf 'COS_API_TOKEN=%s\n' "$(vault_get COS_API_TOKEN)"
    printf 'HINDSIGHT_WRITE_TOKEN=%s\n' "$(vault_get HINDSIGHT_WRITE_TOKEN)"
    printf 'OPENROUTER_API_KEY=%s\n' "$(vault_try OPENROUTER_API_KEY)"   # FIX-ADR0004-G36: optional
    printf 'PORT_MEMORY=%s\n' "$PORT_MEMORY"
    printf 'LLM_WIKI_REPO_URL=%s\n' "$(vault_get LLM_WIKI_REPO_URL)"
    printf 'EA_ALLOWED_EXECUTORS=%s\n' "${EA_ALLOWED_EXECUTORS:-hermes,coder}"
  } > "$tmp"
  scp -q "$tmp" "$VM_XA:$STAGE_DIR/.env.staged" && rm -f "$tmp"
  ssh "$VM_XA" "cd $STAGE_DIR && umask 077 && \
    if [ -f .env ]; then awk -F= '!seen[\$1]++' .env.staged .env > .env.merged; else cp .env.staged .env.merged; fi && \
    chmod 600 .env.merged && mv .env.merged .env && rm -f .env.staged"
  ok "§2 staged (compose + profile + vault-derived .env, 0600)"
}

# ---------------------------------------------------------------- §3b CoS egress
# FIX-ADR0004-G39 (estate D-37 containment): the role had no CoS egress policy. The
# CoS may reach only the pair's llm-proxy/broker on Xb, Hindsight, the registry and the
# internet; every other private range is dropped + logged. Systemd oneshot, idempotent.
install_cos_egress() {
  local net="${COMPOSE_NAME}_default"
  printf 'EA_NET=%s\nXB=%s\nHINDSIGHT=%s\nHINDSIGHT_PORT=%s\nREGISTRY=%s\n' \
    "$net" "$IP_XB" "$IP_HINDSIGHT" "$PORT_MEMORY" "${IP_REGISTRY:-$IP_XB}" \
    | ssh "$VM_XA" 'sudo tee /usr/local/etc/ea-cos-egress.env >/dev/null && sudo chmod 600 /usr/local/etc/ea-cos-egress.env'
  cat "$PROJ/xa/cos-egress.sh" | ssh "$VM_XA" 'sudo tee /usr/local/bin/ea-cos-egress.sh >/dev/null && sudo chmod 750 /usr/local/bin/ea-cos-egress.sh'
  ssh "$VM_XA" 'sudo tee /etc/systemd/system/ea-cos-egress.service >/dev/null' <<'UNIT'
[Unit]
Description=ea CoS egress allow-list (estate D-37)
After=docker.service
Requires=docker.service
[Service]
Type=oneshot
ExecStartPre=/bin/sleep 10
ExecStart=/usr/local/bin/ea-cos-egress.sh
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
UNIT
  ssh "$VM_XA" 'sudo systemctl daemon-reload && sudo systemctl enable ea-cos-egress.service >/dev/null 2>&1 && sudo /usr/local/bin/ea-cos-egress.sh && sudo systemctl start ea-cos-egress.service' \
    || die "ea-cos-egress failed on $VM_XA"
  ok "§3b CoS egress allow-list active (ea-cos-egress.service)"
}

# ---------------------------------------------------------------- §3 bring-up
bring_up() {
  log "§3 — compose up ($COMPOSE_NAME) + firewall"
  if [ "$CHECK_ONLY" = "1" ]; then return 0; fi
  ssh "$VM_XA" "cd $STAGE_DIR && docker compose up -d"
  install_cos_egress
  if ssh "$VM_XA" "sudo -n ufw status 2>/dev/null | grep -q 'Status: active'"; then
    local cidr="${GATEWAY_ALLOW_CIDR:-}"
    if [ -n "$cidr" ]; then
      ssh "$VM_XA" "sudo -n ufw allow from $cidr to any port $PORT_PIPELINE_GATEWAY proto tcp \
        && sudo -n ufw allow from $cidr to any port $PORT_COS_BACKEND proto tcp" \
        || die "ufw rules failed on $VM_XA"
      ok "§3   UFW: $PORT_PIPELINE_GATEWAY (gateway) + $PORT_COS_BACKEND (CoS) open from $cidr"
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
  for kv in MODEL_API_TOKEN GATEWAY_SESSION_TOKEN GATEWAY_API_TOKEN HINDSIGHT_WRITE_TOKEN; do   # FIX-ADR0004-G36: OPENROUTER optional
    grep -Eq "^$kv=..+" "$EVIDENCE/cos-env.txt" || env_missing+=("$kv")
  done
  [ "${#env_missing[@]}" -eq 0 ] || die "smoke: CoS container missing vault-sourced credentials: ${env_missing[*]}"
  # allow-list: no credential-shaped keys beyond the allow-list may appear
  for kv in GITHUB_TOKEN GITHUB_READ_TOKEN RABBITMQ_URL TEMPORAL_ADDRESS REGISTRY LLM_UPSTREAM_KEY GIT_WRITE_TOKEN; do
    grep -q "^$kv=" "$EVIDENCE/cos-env.txt" && die "smoke: denied key $kv present in the CoS profile env"
  done
  # FIX-ADR0004-G35: the env dump is evidence in the repo tree — keep key NAMES only
  sed -i 's/=.*$/=<redacted>/' "$EVIDENCE/cos-env.txt"
  # D-37: lateral LAN reach from the CoS must be blocked; the llm-proxy must answer
  ssh "$VM_XA" "docker exec $container bash -c '</dev/tcp/$IP_XB/9999'" >/dev/null 2>&1 \
    || die "smoke: CoS cannot reach the llm-proxy at $IP_XB:9999"
  # probe a port that IS listening (Hindsight VM sshd) so "blocked" is not a false pass
  local lp="${LATERAL_PROBE:-$IP_HINDSIGHT:22}"
  if ssh "$VM_XA" "docker exec $container timeout 5 bash -c '</dev/tcp/${lp%:*}/${lp#*:}'" >/dev/null 2>&1; then
    die "smoke: CoS reached $lp — egress allow-list not effective"
  fi
  echo "CoS egress : llm-proxy reachable, lateral $lp blocked : PASS"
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
