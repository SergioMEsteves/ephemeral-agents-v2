#!/usr/bin/env bash
# =============================================================================
# project/xb — EXECUTION role install (final-era state, not a replay)
# =============================================================================
# ADR-0004 D-deploy-roles / D6-REV: this script produces the pair's execution
# VM FINAL-era state in ONE pass (no milestone ordering):
#   broker (RabbitMQ, ea-tasks family, x-max-priority declared exactly once)
#   + temporal + its Postgres + topic-bridge + worker/lifecycle
#   + executors (hermes-ephemeral + claude-coder), EA_EXECUTOR_DEFAULT=hermes
#   + container engine (ENGINE: docker | rootless podman via xb_engine())
#   + the static executor egress allow-list (D-APlus-egress) installed as a
#     systemd oneshot (ea-egress-firewall) — docker DOCKER-USER + podman
#     pasta-alias OUTPUT rules; spawn path pins the alias via EA_NETWORK.
#
# Smoke suite per ADR-0004 §4 (project/xb):
#   queue declared + >= 1 consumer
#   temporal healthy
#   executor spawn -> report status:success -> zero survivors
#     (THE end-to-end acceptance — coded assertions, executed at validation
#     time; the pair's gateway must be up, i.e. run xa/install.sh first)
#
# Usage:  bash deploy-v2/project/xb/install.sh [--check-only] [--skip-e2e]
# Idempotent (safe re-run): queue topology probe-then-declare (OQ4 single
# declaration point); staged .env is merge-never-clobber; compose up -d
# converges; egress firewall + sysctl staging are idempotent.
#
# Inputs: deploy-v2/project/hosts.env (+ shared values from m0/hosts.env).
# Vault keys read (per-project Infisical scope): RABBITMQ_PASS, TEMPORAL_DB_PASS,
#   GITHUB_APP_ID, INSTALLATION_ID, LLM_WIKI_REPO_URL, LLM_WIKI_READ_TOKEN,
#   ANTHROPIC_BASE_URL, ANTHROPIC_API_KEY, MODEL_DEFAULT.
#
# Read-only outside deploy-v2/project/**. RFC 5737 IPs only in tracked files.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"   # FIX-ADR0004-G41: script is 3 levels deep (deploy-v2/project/xb); ../.. landed in deploy-v2/
PROJ="$REPO_ROOT/deploy-v2/project"
EVIDENCE="$PROJ/xb/evidence"
LOG="$EVIDENCE/install-xb.log"
mkdir -p "$EVIDENCE"

CHECK_ONLY=0; SKIP_E2E=0
ASSUME_YES="${ASSUME_YES:-0}"
for arg in "$@"; do
  case "$arg" in
    --check-only) CHECK_ONLY=1 ;;
    --skip-e2e) SKIP_E2E=1 ;;
    -h|--help) sed 's/^# \{0,1\}//' "$0"; exit 0 ;;
    *) echo "unknown option: $arg"; exit 64 ;;
  esac
done

# ---------------------------------------------------------------- inputs
[ -f "$REPO_ROOT/deploy-v2/m0/hosts.env" ] && { set -a; . "$REPO_ROOT/deploy-v2/m0/hosts.env"; set +a; }
[ -f "$REPO_ROOT/deploy-v2/hosts.env" ] && { set -a; . "$REPO_ROOT/deploy-v2/hosts.env"; set +a; }   # FIX-ADR0004-G40: the shared spine's inputs file
[ -f "$PROJ/hosts.env" ] && { set -a; . "$PROJ/hosts.env"; set +a; } \
  || { echo "FAIL: deploy-v2/project/hosts.env missing (copy hosts.env.example)"; exit 1; }

PROJECT_NAME="${PROJECT_NAME:?PROJECT_NAME not set in deploy-v2/project/hosts.env}"
VM_XB="${VM_XB:?VM_XB not set}"
IP_XB="${IP_XB:?IP_XB not set}"
IP_HINDSIGHT="${IP_HINDSIGHT:?IP_HINDSIGHT not set}"
IP_REGISTRY="${IP_REGISTRY:?IP_REGISTRY not set}"
IMAGE_TAG="${IMAGE_TAG:-1.0.0}"
ENGINE="${ENGINE:-podman}"
EA_TTL_DEFAULT="${EA_TTL_DEFAULT:-1800}"
GATEWAY_ALLOW_CIDR="${GATEWAY_ALLOW_CIDR:-}"
PODMAN_ALIAS="${PODMAN_ALIAS:-192.0.2.15}"
PODMAN_IF="${PODMAN_IF:-ens18}"
GIT_PROVIDER="${GIT_PROVIDER:-github}"   # FIX-ADR0004-G25: github (App) | ado (static PATs, estate D-35)
PORT_MEMORY="${PORT_MEMORY:-8081}"       # FIX-ADR0004-G26: shared/hindsight serves on PORT_MEMORY (default 8081), not 8082
COMPOSE_NAME="ea-${PROJECT_NAME}-xb"
STAGE_DIR="/opt/ea/deploy-v2/project/$PROJECT_NAME/xb"
SECRETS_DIR="/opt/ea/secrets"

log()  { printf '[xb %s] %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$LOG"; }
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

# ---------------------------------------------------------------- engine
# ENGINE (docker | podman) — podman = ROOTLESS Podman on the EXECUTION VM
# only. Every vm-xb container command goes through xb_engine().
xb_engine() {
  if [ "$ENGINE" = "podman" ]; then
    echo 'sudo -u poc env XDG_RUNTIME_DIR=/run/user/$(id -u poc) podman'
  else
    echo docker
  fi
}
# xb_own_staged — podman compose runs as poc, so staged files must be owned
# by poc (docker mode runs as the ssh user; no change needed).
xb_own_staged() {
  if [ "$ENGINE" = "podman" ]; then
    ssh "$VM_XB" "sudo chown poc:poc $* 2>/dev/null || true"
  fi
}

# ---------------------------------------------------------------- vault read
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

# vault_try KEY -> value or empty (optional keys; never dies)
vault_try() { ( vault_get "$1" ) 2>/dev/null || true; }

# ---------------------------------------------------------------- assets
check_assets() {
  local missing=() f
  for f in \
    "$REPO_ROOT/services/topic-bridge" \
    "$REPO_ROOT/services/lifecycle" \
    "$REPO_ROOT/deploy-v2/m2/Dockerfile.services" \
    "$REPO_ROOT/deploy-v2/m2/executor-stub/Dockerfile" \
    "$REPO_ROOT/deploy-v2/m3/hermes-ephemeral/Dockerfile" \
    "$REPO_ROOT/deploy-v2/m3/hermes-ephemeral/entrypoint.sh" \
    "$REPO_ROOT/deploy-v2/m3/claude-coder/Dockerfile" \
    "$REPO_ROOT/deploy-v2/m3/issue-token.sh" \
    "$PROJ/xb/compose.yaml" \
    "$PROJ/xb/ea-egress-firewall.sh"
  do [ -e "$f" ] || missing+=("$f"); done
  [ "${#missing[@]}" -eq 0 ] || {
    if [ "$CHECK_ONLY" = "1" ]; then
      log "check-only: missing assets (not a failure):"; printf '  %s\n' "${missing[@]}"; exit 0
    fi
    die "missing assets: ${missing[*]}"
  }
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$VM_XB" true \
    || die "cannot ssh to $VM_XB (the project pair's execution VM)"
  ok "assets + reachability"
}

# ---------------------------------------------------------------- §1 engine + fw
setup_engine() {
  log "§1 — container engine on $VM_XB (ENGINE=$ENGINE)"
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: skip engine setup"; return 0; fi
  ssh "$VM_XB" "id poc >/dev/null 2>&1 || sudo useradd -m -s /bin/bash poc; sudo usermod -aG sudo poc"
  if [ "$ENGINE" = "podman" ]; then
    ssh "$VM_XB" "command -v podman >/dev/null || { sudo apt-get update && sudo apt-get install -y podman podman-compose; }"
    ssh "$VM_XB" "sudo sysctl -w kernel.unprivileged_userns_clone=1 user.max_user_namespaces=28633 >/dev/null \
      && echo 'kernel.unprivileged_userns_clone=1' | sudo tee /etc/sysctl.d/70-podman-userns.conf >/dev/null \
      && echo 'user.max_user_namespaces=28633' | sudo tee -a /etc/sysctl.d/70-podman-userns.conf >/dev/null"
    ssh "$VM_XB" "grep -q '^poc:' /etc/subuid || echo 'poc:100000:65536' | sudo tee -a /etc/subuid >/dev/null; \
      grep -q '^poc:' /etc/subgid || echo 'poc:100000:65536' | sudo tee -a /etc/subgid >/dev/null"
    ssh "$VM_XB" "sudo loginctl enable-linger poc; sudo -u poc env XDG_RUNTIME_DIR=/run/user/\$(id -u poc) systemctl --user enable --now podman.socket"
    ssh "$VM_XB" "sudo -u poc env XDG_RUNTIME_DIR=/run/user/\$(id -u poc) podman run --rm alpine echo ok >/dev/null" \
      || die "podman not usable as the poc user on $VM_XB (rootless rule: podman is NEVER run as root)"
    ssh "$VM_XB" "sudo -u poc env XDG_RUNTIME_DIR=/run/user/\$(id -u poc) podman compose version >/dev/null" \
      || die "podman compose missing on $VM_XB (podman-compose installed?)"
    # FIX-ADR0004-G27: pin ALL rootless egress (incl. the ea-net bridge's rootless netns)
    # to PODMAN_ALIAS via containers.conf, so the OUTPUT allow-list sees executors that
    # stay on ea-net (they need the llm-proxy/rabbitmq aliases). Per-container
    # EA_NETWORK=pasta:-o,<alias> took executors OFF ea-net and broke http://llm-proxy:9999.
    if [ -n "${PODMAN_ALIAS:-}" ]; then
      ssh "$VM_XB" "sudo ip addr show dev $PODMAN_IF | grep -q '$PODMAN_ALIAS/' || sudo ip addr add $PODMAN_ALIAS/24 dev $PODMAN_IF"
      printf '[network]\npasta_options = ["-o", "%s"]\n' "$PODMAN_ALIAS" \
        | ssh "$VM_XB" "sudo -u poc mkdir -p ~poc/.config/containers && sudo -u poc tee ~poc/.config/containers/containers.conf >/dev/null"
    fi
    # FIX-ADR0004-G28: Ubuntu's pasta AppArmor profile denies SIGTERM from podman, so
    # netns teardown fails ("rootless netns: kill network process: permission denied").
    ssh "$VM_XB" "test -f /etc/apparmor.d/local/usr.bin.pasta && ! sudo grep -q 'peer=podman' /etc/apparmor.d/local/usr.bin.pasta \
      && { echo 'signal (receive) set=(term, kill, int) peer=podman,' | sudo tee -a /etc/apparmor.d/local/usr.bin.pasta >/dev/null; \
           sudo apparmor_parser -r /etc/apparmor.d/usr.bin.pasta; } || true"
    ok "§1 rootless podman verified as poc on $VM_XB"
  else
    ssh "$VM_XB" "command -v docker >/dev/null || { sudo apt-get update && sudo apt-get install -y docker.io; }; \
      docker compose version >/dev/null 2>&1 || sudo apt-get install -y docker-compose-v2; sudo usermod -aG docker poc"
    ssh "$VM_XB" "docker run --rm alpine echo ok >/dev/null" || die "docker not usable on $VM_XB"
    ok "§1 docker verified on $VM_XB"
  fi
}

open_firewall() {
  local cidr="${GATEWAY_ALLOW_CIDR:-}"
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: would open UFW 5672,7233,15672 on $VM_XB from ${cidr:-<unset>}"; return 0; fi
  if ! ssh "$VM_XB" "sudo -n ufw status 2>/dev/null | grep -q 'Status: active'"; then
    log "§1b   UFW not active on $VM_XB — nothing to open"; return 0
  fi
  [ -n "$cidr" ] || { warn "§1b GATEWAY_ALLOW_CIDR unset — UFW openings skipped"; return 0; }
  ssh "$VM_XB" "sudo -n ufw allow from $cidr to any port 5672 proto tcp \
    && sudo -n ufw allow from $cidr to any port 7233 proto tcp \
    && sudo -n ufw allow from $cidr to any port 15672 proto tcp \
    && sudo -n ufw allow from $cidr to any port 9999 proto tcp" \
    || die "ufw rules failed on $VM_XB"
  ok "§1b UFW: 5672 (AMQP) + 7233 (Temporal) + 15672 (mgmt) + 9999 (llm-proxy, G24) open from $cidr"
}

# ---------------------------------------------------------------- §2 build
build_and_load() {
  log "§2 — build + load the stack images onto $VM_XB (tag $IMAGE_TAG)"
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: skip build"; return 0; fi
  command -v docker >/dev/null || die "docker toolchain not found on the build host"
  # Go services (one multi-stage Dockerfile; MAIN selects the binary)
  docker build -f "$REPO_ROOT/deploy-v2/m5/Dockerfile" --build-arg MAIN=./cmd/adapter \
    "$REPO_ROOT/services/topic-bridge" -t "ea/topic-bridge:$IMAGE_TAG"
  docker build -f "$REPO_ROOT/deploy-v2/m2/Dockerfile.services" \
    -t "ea/lifecycle:$IMAGE_TAG" -t "ea/worker:$IMAGE_TAG" "$REPO_ROOT/services/lifecycle"
  docker build -f "$REPO_ROOT/deploy-v2/m2/executor-stub/Dockerfile" \
    "$REPO_ROOT/deploy-v2/m2/executor-stub" -t "ea/executor-stub:$IMAGE_TAG"
  # executors run their own tooling runtimes — outside the Go mandate
  [ -n "${HERMES_INSTALLER_URL:-}" ] || HERMES_INSTALLER_URL="https://hermes-agent.nousresearch.com/install.sh"
  [ -n "${CLAUDE_CODE_VERSION:-}" ] || CLAUDE_CODE_VERSION="2.1.318"
  docker build -f "$REPO_ROOT/deploy-v2/m3/hermes-ephemeral/Dockerfile" \
    --build-arg HERMES_INSTALLER_URL="$HERMES_INSTALLER_URL" \
    "$REPO_ROOT/deploy-v2/m3/hermes-ephemeral" -t "ea/hermes-ephemeral:$IMAGE_TAG"
  docker build -f "$REPO_ROOT/deploy-v2/m3/claude-coder/Dockerfile" \
    --build-arg CLAUDE_CODE_VERSION="$CLAUDE_CODE_VERSION" \
    "$REPO_ROOT/deploy-v2/m3/claude-coder" -t "ea/claude-coder:$IMAGE_TAG"
  docker save \
    "ea/topic-bridge:$IMAGE_TAG" "ea/lifecycle:$IMAGE_TAG" "ea/worker:$IMAGE_TAG" \
    "ea/executor-stub:$IMAGE_TAG" "ea/hermes-ephemeral:$IMAGE_TAG" "ea/claude-coder:$IMAGE_TAG" \
    | ssh "$VM_XB" "$(xb_engine) load"
  ok "§2 six images built + loaded on $VM_XB"
}

# H2 assertion: the built hermes executor image must carry the untrusted-memory
# wrapper (D-mem-governance) — hydrated memory is data, wrapped in explicit
# BEGIN/END UNTRUSTED MEMORY markers with per-entry provenance.
assert_h2_wrapper() {
  if [ "$CHECK_ONLY" = "1" ]; then return 0; fi
  ssh "$VM_XB" "$(xb_engine) run --rm --entrypoint /bin/sh ea/hermes-ephemeral:$IMAGE_TAG -c \
    \"grep -q 'BEGIN UNTRUSTED MEMORY' /usr/local/bin/entrypoint.sh && grep -q 'END UNTRUSTED MEMORY' /usr/local/bin/entrypoint.sh\"" \
    || die "H2 wrapper missing in ea/hermes-ephemeral:$IMAGE_TAG — entrypoint must wrap hydrated memory in UNTRUSTED MEMORY markers (D-mem-governance)"
  ok "H2 untrusted-memory wrapper present in the executor image (asserted)"
}

# ---------------------------------------------------------------- §3 stage
stage_assets() {
  log "§3 — stage compose + .env + secrets on $VM_XB ($STAGE_DIR)"
  if [ "$CHECK_ONLY" = "1" ]; then
    log "check-only: would read vault keys RABBITMQ_PASS TEMPORAL_DB_PASS LLM_WIKI_REPO_URL LLM_WIKI_READ_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_API_KEY MODEL_DEFAULT LLM_UPSTREAM LLM_UPSTREAM_KEY + (ado: ADO_READ_TOKEN ADO_WRITE_TOKEN | github: GITHUB_APP_ID INSTALLATION_ID)"
    return 0
  fi
  ssh "$VM_XB" "sudo mkdir -p $STAGE_DIR $SECRETS_DIR /opt/ea/deploy-v2/m3 /opt/ea/llm-proxy /var/ea/tasks && sudo chown -R poc:poc /opt/ea /var/ea/tasks"
  rsync -az "$PROJ/xb/compose.yaml" "$VM_XB:$STAGE_DIR/compose.yaml"
  rsync -az "$REPO_ROOT/deploy-v2/m3/issue-token.sh" "$VM_XB:/opt/ea/deploy-v2/m3/issue-token.sh"

  # ---- vault-derived .env (merge-never-clobber; staged keys win)
  local tmp="$PROJ/xb/.env.staged.$$"
  umask 077
  {
    printf 'PROJECT_NAME=%s\n' "$PROJECT_NAME"
    printf 'IMAGE_TAG=%s\n' "$IMAGE_TAG"
    printf 'EA_TTL_DEFAULT=%ss\n' "$EA_TTL_DEFAULT"
    printf 'RABBITMQ_PASS=%s\n' "$(vault_get RABBITMQ_PASS)"
    printf 'TEMPORAL_DB_PASS=%s\n' "$(vault_get TEMPORAL_DB_PASS)"
    # FIX-ADR0004-G27: executors stay on ea-net (egress pinned by containers.conf instead)
    printf 'EA_SPAWN_NETWORK=ea-net\n'
    printf 'EA_MAX_CONCURRENT_TASKS=%s\n' "${EA_MAX_CONCURRENT_TASKS:-5}"   # estate D-40
  } > "$tmp"
  scp -q "$tmp" "$VM_XB:$STAGE_DIR/.env.staged" && rm -f "$tmp"
  ssh "$VM_XB" "cd $STAGE_DIR && umask 077 && \
    if [ -f .env ]; then awk -F= '!seen[\$1]++' .env.staged .env > .env.merged; else cp .env.staged .env.merged; fi && \
    chmod 600 .env.merged && mv .env.merged .env && rm -f .env.staged"

  # ---- per-run executor secrets (m3.env) — every value a vault read
  # FIX-ADR0004-G25: GIT_PROVIDER=ado stages the estate D-35 static PATs instead of the
  # GitHub App (GITHUB_APP_ID/INSTALLATION_ID/app-key.pem were unconditionally required).
  # FIX-ADR0004-G26: HINDSIGHT_URL was never staged, so executors ran without memory.
  local m3tmp="$PROJ/xb/.env.m3.staged.$$" req_keys
  {
    printf 'HINDSIGHT_URL=http://%s:%s\n' "$IP_HINDSIGHT" "$PORT_MEMORY"
    printf 'LLM_WIKI_REPO_URL=%s\n' "$(vault_get LLM_WIKI_REPO_URL)"
    printf 'LLM_WIKI_READ_TOKEN=%s\n' "$(vault_try LLM_WIKI_READ_TOKEN)"
    printf 'ANTHROPIC_BASE_URL=%s\n' "$(vault_get ANTHROPIC_BASE_URL)"
    printf 'ANTHROPIC_API_KEY=%s\n' "$(vault_get ANTHROPIC_API_KEY)"
    printf 'MODEL_DEFAULT=%s\n' "$(vault_get MODEL_DEFAULT)"
    if [ "$GIT_PROVIDER" = "ado" ]; then
      printf 'EA_GITHUB_URL_PREFIX=%s\n' "${GIT_URL_PREFIX:?GIT_URL_PREFIX required for GIT_PROVIDER=ado}"
      printf 'EA_READ_TOKEN_REPOS=%s\n' "${EA_READ_TOKEN_REPOS:-}"
      printf 'GITHUB_READ_TOKEN=%s\n' "$(vault_get ADO_READ_TOKEN)"
      printf 'GIT_WRITE_TOKEN=%s\n' "$(vault_get ADO_WRITE_TOKEN)"
    else
      printf 'GITHUB_APP_ID=%s\n' "$(vault_get GITHUB_APP_ID)"
      printf 'INSTALLATION_ID=%s\n' "$(vault_get INSTALLATION_ID)"
    fi
  } > "$m3tmp"
  scp -q "$m3tmp" "$VM_XB:$SECRETS_DIR/m3.env" && rm -f "$m3tmp"
  ssh "$VM_XB" "chmod 600 $SECRETS_DIR/m3.env && chown poc:poc $SECRETS_DIR/m3.env"
  # every vault key must have landed non-empty — an empty m3.env value means a
  # silent executor failure later; fail here instead
  local mk miss_keys=""
  req_keys="HINDSIGHT_URL LLM_WIKI_REPO_URL ANTHROPIC_BASE_URL ANTHROPIC_API_KEY MODEL_DEFAULT"
  if [ "$GIT_PROVIDER" = "ado" ]; then req_keys="$req_keys GITHUB_READ_TOKEN GIT_WRITE_TOKEN EA_GITHUB_URL_PREFIX"
  else req_keys="$req_keys GITHUB_APP_ID INSTALLATION_ID"; fi
  for mk in $req_keys; do
    ssh "$VM_XB" "grep -Eq '^$mk=..+' $SECRETS_DIR/m3.env" || miss_keys="$miss_keys $mk"
  done
  [ -z "$miss_keys" ] || die "m3.env staged with empty/missing keys:$miss_keys (check the vault scope)"
  if [ "$GIT_PROVIDER" != "ado" ]; then
    # GitHub App private key must already be on the VM (owner-supplied, never in the vault)
    ssh "$VM_XB" "sudo bash -c 'test -r $SECRETS_DIR/app-key.pem'" \
      || die "GitHub App key missing at $SECRETS_DIR/app-key.pem on $VM_XB (owner places it, chmod 600; never in git or an image)"
    ssh "$VM_XB" "sudo chmod 600 $SECRETS_DIR/app-key.pem && sudo chown poc:poc $SECRETS_DIR/app-key.pem"
  fi

  # ---- llm-proxy (FIX-ADR0004-G24): the ADR-0004 layout had no llm-proxy, yet the CoS
  # (MODEL_API_BASE=http://IP_XB:9999) and the hermes executor (http://llm-proxy:9999/v1)
  # both depend on it. It signs upstream calls itself; clients never hold the provider key.
  rsync -az "$REPO_ROOT/deploy-v2/m3/llm-proxy/proxy.js" "$VM_XB:/opt/ea/llm-proxy/proxy.js" 2>/dev/null \
    || { ssh "$VM_XB" "sudo mkdir -p /opt/ea/llm-proxy && sudo chown poc:poc /opt/ea/llm-proxy"; \
         rsync -az "$REPO_ROOT/deploy-v2/m3/llm-proxy/proxy.js" "$VM_XB:/opt/ea/llm-proxy/proxy.js"; }
  local lptmp="$PROJ/xb/.env.llmproxy.staged.$$"
  { printf 'LLM_UPSTREAM=%s\n' "$(vault_get LLM_UPSTREAM)"
    printf 'LLM_UPSTREAM_KEY=%s\n' "$(vault_get LLM_UPSTREAM_KEY)"; } > "$lptmp"
  scp -q "$lptmp" "$VM_XB:$SECRETS_DIR/llm-proxy.env" && rm -f "$lptmp"
  ssh "$VM_XB" "chmod 600 $SECRETS_DIR/llm-proxy.env && chown poc:poc $SECRETS_DIR/llm-proxy.env"
  for mk in LLM_UPSTREAM LLM_UPSTREAM_KEY; do
    ssh "$VM_XB" "grep -Eq '^$mk=..+' $SECRETS_DIR/llm-proxy.env" || die "llm-proxy.env missing $mk"
  done

  # ---- engine-aware socket mount rewrite (staged copy only; repo compose stays docker-shaped)
  if [ "$ENGINE" = "podman" ]; then
    local uid; uid="$(ssh "$VM_XB" "id -u poc")"
    ssh "$VM_XB" "sed -i 's|/var/run/docker.sock:/var/run/docker.sock|/run/user/$uid/podman/podman.sock:/var/run/docker.sock|' $STAGE_DIR/compose.yaml"
  fi
  xb_own_staged "$STAGE_DIR/compose.yaml" "$STAGE_DIR/.env" "$STAGE_DIR"
  ok "§3 staged (compose + vault-derived .env + m3.env + llm-proxy.env, git=$GIT_PROVIDER, engine=$ENGINE)"
}

# ---------------------------------------------------------------- §4 egress
install_egress_policy() {
  # D-APlus-egress: static executor egress allow-list, installed as an
  # idempotent systemd oneshot so the policy survives reboot (docker mode
  # reapplies DOCKER-USER after Docker creates its chains).
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: would install ea-egress-firewall on $VM_XB"; return 0; fi
  printf 'LAN=%s\nEA_NET=%s\nREGISTRY=%s\nHINDSIGHT=%s\nHINDSIGHT_PORT=%s\nBROKER=%s\nPODMAN_SRC=%s\nPODMAN_IF=%s\n' \
    "${GATEWAY_ALLOW_CIDR:-192.0.2.0/24}" "${EA_NET:-172.18.0.0/16}" "$IP_REGISTRY" "$IP_HINDSIGHT" "$PORT_MEMORY" "$IP_XB" "$PODMAN_ALIAS" "$PODMAN_IF" \
    | ssh "$VM_XB" 'sudo tee /usr/local/etc/ea-egress.env >/dev/null && sudo chmod 600 /usr/local/etc/ea-egress.env'
  cat "$PROJ/xb/ea-egress-firewall.sh" | ssh "$VM_XB" 'sudo tee /usr/local/bin/ea-egress-firewall.sh >/dev/null && sudo chmod 750 /usr/local/bin/ea-egress-firewall.sh'
  ssh "$VM_XB" 'sudo tee /etc/systemd/system/ea-egress-firewall.service >/dev/null' <<'UNIT'
[Unit]
Description=ea executor egress allow-list (D-APlus-egress)
After=network-pre.target docker.service podman.service
Wants=network-pre.target
[Service]
Type=oneshot
ExecStart=/usr/local/bin/ea-egress-firewall.sh
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
UNIT
  ssh "$VM_XB" 'sudo systemctl daemon-reload && sudo systemctl enable ea-egress-firewall.service && sudo systemctl restart ea-egress-firewall.service' \
    || die "ea-egress-firewall service failed on $VM_XB"
  ssh "$VM_XB" 'sudo systemctl is-active ea-egress-firewall.service >/dev/null' \
    || die "ea-egress-firewall not active on $VM_XB"
  ok "§4 egress allow-list installed + active (ea-egress-firewall.service)"
}

# ---------------------------------------------------------------- §5 topology
declare_topology() {
  # ea-tasks family, x-max-priority declared EXACTLY once (OQ4): probe before
  # PUT. Only a definitive 200 means declared; 404/empty/401 all declare —
  # a fresh-estate boot must not be misread as already-declared.
  local base="http://127.0.0.1:15672" probe
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: skip topology declare"; return 0; fi
  # FIX-ADR0004-G29: ran BEFORE bring_up (broker not listening -> curl exit 7 aborted the
  # install on a fresh VM). Now runs after bring_up and waits for the mgmt API.
  local i
  for i in $(seq 1 40); do
    ssh "$VM_XB" "curl -s -o /dev/null http://127.0.0.1:15672/" && break
    sleep 5; [ "$i" = 40 ] && die "rabbitmq mgmt API never came up on $VM_XB"
  done
  probe="$(ssh "$VM_XB" "PW=\$(grep '^RABBITMQ_PASS=' $STAGE_DIR/.env | cut -d= -f2); \
    curl -s -o /dev/null -w '%{http_code}' -u ea:\$PW $base/api/queues/%2F/ea-tasks 2>/dev/null || true")"
  if [ "$probe" = "200" ]; then
    log "§5   topology already declared (idempotent)"
    return 0
  fi
  # password via stdin curl config (0600, removed after) — never argv/logs
  ssh "$VM_XB" "PW=\$(grep '^RABBITMQ_PASS=' $STAGE_DIR/.env | cut -d= -f2); \
    printf 'user = \"ea:%s\"\\n' \"\$PW\" > /tmp/rmq-cfg && chmod 600 /tmp/rmq-cfg"
  ssh "$VM_XB" "B=$base bash -s" <<'RABBIT_API'
set -e
B=${B:-http://127.0.0.1:15672}
curl -s -K /tmp/rmq-cfg -XPUT "$B/api/exchanges/%2F/agent.tasks" -d '{"type":"topic","durable":true}' -H 'content-type: application/json'
curl -s -K /tmp/rmq-cfg -XPUT "$B/api/queues/%2F/ea-tasks" -d '{"durable":true,"arguments":{"x-max-priority":3}}' -H 'content-type: application/json'
curl -s -K /tmp/rmq-cfg -XPOST "$B/api/bindings/%2F/e/agent.tasks/q/ea-tasks" -d '{"routing_key":"ea.tasks.#","properties_key":""}' -H 'content-type: application/json'
curl -s -K /tmp/rmq-cfg -XPUT "$B/api/queues/%2F/ea-tasks.dlq" -d '{"durable":true}' -H 'content-type: application/json'
curl -s -K /tmp/rmq-cfg -XPUT "$B/api/queues/%2F/ea-tasks.response" -d '{"durable":true}' -H 'content-type: application/json'
rm -f /tmp/rmq-cfg
RABBIT_API
  ok "§5 broker topology declared (agent.tasks + ea-tasks x-max-priority=3 + binding + dlq + response)"
}

# ---------------------------------------------------------------- §6 bring-up
bring_up() {
  log "§6 — compose up ($COMPOSE_NAME)"
  if [ "$CHECK_ONLY" = "1" ]; then return 0; fi
  ssh "$VM_XB" "$(xb_engine) network inspect ea-net >/dev/null 2>&1 || $(xb_engine) network create ea-net"
  ssh "$VM_XB" "cd $STAGE_DIR && $(xb_engine) compose up -d"
  # no-pull gate: pinned executor images must exist locally before serving
  ssh "$VM_XB" "$(xb_engine) image inspect ea/hermes-ephemeral:$IMAGE_TAG >/dev/null && \
    $(xb_engine) image inspect ea/claude-coder:$IMAGE_TAG >/dev/null && \
    $(xb_engine) image inspect ea/executor-stub:$IMAGE_TAG >/dev/null" \
    || die "no-pull gate: a pinned image is missing on $VM_XB (re-run §2)"
  ok "§6 stack up, no-pull gate green"
}

# ---------------------------------------------------------------- §7 smoke
rmq_stat() {  # $1 queue name -> json of the queue record
  ssh "$VM_XB" "PW=\$(grep '^RABBITMQ_PASS=' $STAGE_DIR/.env | cut -d= -f2); \
    curl -s -u ea:\$PW http://127.0.0.1:15672/api/queues/%2F/$1"
}
smoke_queue() {
  local consumers
  # broker reachable
  ssh "$VM_XB" "cd $STAGE_DIR && $(xb_engine) compose exec -T rabbitmq su-exec rabbitmq rabbitmq-diagnostics -q ping" >/dev/null 2>&1 \
    || die "smoke: rabbitmq not serving on $VM_XB"
  # x-max-priority declared
  rmq_stat ea-tasks | grep -q '"x-max-priority":3' || die "smoke: ea-tasks lacks x-max-priority=3"
  # >= 1 consumer on the work queue
  consumers="$(rmq_stat ea-tasks | grep -o '"consumers":[0-9]*' | cut -d: -f2 || echo 0)"
  [ "${consumers:-0}" -ge 1 ] || die "smoke: ea-tasks consumers=$consumers (want >= 1 — worker/lifecycle path down)"
  echo "broker : ea-tasks declared (x-max-priority=3), consumers=$consumers : PASS"
}
smoke_temporal() {
  # FIX-ADR0004-G30: compose sets container_name ea-<project>-temporal (no "-1" suffix)
  ssh "$VM_XB" "$(xb_engine) exec ea-${PROJECT_NAME}-temporal temporal operator cluster health 2>/dev/null" \
    | grep -Eq "SERVING|HEALTHY" \
    || ssh "$VM_XB" "$(xb_engine) exec ea-${PROJECT_NAME}-temporal bash -c '</dev/tcp/127.0.0.1/7233'" \
    || die "smoke: temporal not healthy on $VM_XB"
  echo "temporal : healthy : PASS"
}
smoke_llm_proxy() {   # FIX-ADR0004-G24
  local i code
  for i in $(seq 1 20); do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://$IP_XB:9999/api/hello" || true)"
    [ "$code" = "200" ] && break; sleep 3
  done
  [ "$code" = "200" ] || die "smoke: llm-proxy http://$IP_XB:9999/api/hello -> $code"
  echo "llm-proxy : http://$IP_XB:9999/api/hello 200 : PASS"
}
# THE end-to-end acceptance (ADR-0004 §4 project/xb): executor spawn → report
# status:success → zero survivors. Coded here; executed at validation time
# (requires the pair's gateway up — run project/xa first).
smoke_e2e() {
  local gateway="http://${IP_XA:-}:$PORT_PIPELINE_GATEWAY" resp task_id i survivors rstatus rfile
  rfile="$EVIDENCE/e2e-report.json"
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: e2e assertions coded (gateway POST -> report -> survivors)"; return 0; fi
  [ -n "${IP_XA:-}" ] || die "e2e: IP_XA not set — the pair's gateway address is required"
  [ -n "${VM_XA:-}" ] || die "e2e: VM_XA not set — needed to read the report off the front VM"
  log "§7   e2e: one real request via the gateway (executor default: hermes)"
  resp="$(curl -s --max-time 20 -X POST "$gateway/" -H 'content-type: application/json' \
    -d '{"title":"project-xb acceptance","agent_capability":"ephemeral-org/eph-backend-engineer","task_brief":"Project-pair acceptance task: create a file named acceptance.txt containing the text ok in the project repo and finish."}')" \
    || die "e2e: gateway unreachable at $gateway (run project/xa first)"
  task_id="$(printf '%s' "$resp" | sed -n 's/.*"task_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
  [ -n "$task_id" ] || die "e2e: gateway response has no task_id (report-contract): $resp"
  echo "e2e: task_id=$task_id accepted"
  # the report lands on VM-XA (manager writes /opt/ea/reports/<task_id>.json)
  for i in $(seq 1 90); do
    if ssh "$VM_XA" "test -f /opt/ea/reports/$task_id.json" >/dev/null 2>&1; then break; fi
    sleep 10
    [ "$i" = 90 ] && die "e2e: report never landed within 900s (task_id=$task_id)"
  done
  ssh "$VM_XA" "cat /opt/ea/reports/$task_id.json" > "$rfile"
  rstatus="$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('status',''))" "$rfile" 2>/dev/null || echo unreadable)"
  [ "$rstatus" = "success" ] || die "e2e: report status=$rstatus (want success) — see $rfile"
  echo "e2e: report status=success : PASS"
  # zero survivors
  # FIX-ADR0004-G31: the report can land before the reaper removes the container; allow one reaper interval
  for i in $(seq 1 12); do
    survivors="$(ssh "$VM_XB" "$(xb_engine) ps -a --filter label=ea.owner=lifecycle -q | wc -l")"
    [ "$survivors" = "0" ] && break; sleep 5
  done
  [ "$survivors" = "0" ] || die "e2e: $survivors survivor container(s) — zero-survivors guarantee violated"
  echo "e2e: zero survivors : PASS"
}

run_smoke() {
  log "§7 — smoke suite (ADR-0004 §4 project/xb)"
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: skip smoke"; return 0; fi
  {
    echo "# project/xb smoke — project $PROJECT_NAME — $(date -u)"
    smoke_queue
    smoke_temporal
    smoke_llm_proxy
    if [ "$SKIP_E2E" = "1" ]; then
      echo "e2e spawn/report/survivors : SKIPPED (--skip-e2e) — run at validation time"
    else
      smoke_e2e
    fi
  } | tee "$EVIDENCE/smoke-xb.txt"
  if grep -q "FAIL" "$EVIDENCE/smoke-xb.txt"; then die "smoke failures above"; fi
  ok "§7 smoke green"
}

# ---------------------------------------------------------------- main
main() {
  log "=== project/xb install start (project=$PROJECT_NAME engine=$ENGINE check-only=$CHECK_ONLY) ==="
  check_assets
  setup_engine
  open_firewall
  build_and_load
  assert_h2_wrapper
  stage_assets
  install_egress_policy
  bring_up
  declare_topology
  run_smoke
  log "=== project/xb install complete ==="
}
main
