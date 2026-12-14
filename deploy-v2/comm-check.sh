#!/usr/bin/env bash
# comm-check.sh — communication check ONLY (no deployment, no work execution).
#
# Verifies connectivity and reachability among:
#   - the shared service VMs (Infisical vault, hindsight, docker registry)
#   - the project pairs (VM-Xa front-of-house, VM-Xb execution) — MULTI-XA:
#     every configured Xa is checked in turn, including pairs that share ONE
#     VM-Xb (a shared pool renders one hosts.env.<name> per Xa front)
#   - the configured Git repository (GitHub by default; the tracker-agnostic
#     exporter design in ADR-0001 keeps ADO/Jira as swap-ins, not yet built)
#
# Per Xa, checked with clear per-pair PASS/FAIL lines:
#   shared-service health (once, up front) — vault / hindsight / registry
#   VM-Xa + VM-Xb ssh reachable
#   Xa → vault, Xa → hindsight, Xb → registry, Xb → hindsight
#   that Xa's gateway :<PORT_PIPELINE_GATEWAY> 200
#   that Xa's CoS container (ea-<project>-cos) healthy
#   broker reachability + ea-tasks queue declared with >= 1 consumer
#   git ls-remote on the pair's configured repo
#
# This is the post-deployment verification for subsequent project deployments
# (the full system-test suite runs ONCE at initial validation, never per
# project). ALL pairs are checked — no exit on first failure — and the
# verdict aggregates every pair; exit non-zero on any failed assertion.
#
#   comm-check.sh [--project <name>] [--evidence <dir>] [--quiet]
set -u -o pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
D2="$ROOT/deploy-v2"
PROJECT="" ; EVIDENCE="" ; QUIET=0
while [ $# -gt 0 ]; do
  case "$1" in
    --project)  PROJECT="${2:?}"; shift 2 ;;
    --evidence) EVIDENCE="${2:?}"; shift 2 ;;
    --quiet)    QUIET=1; shift ;;
    -h|--help)  sed -n '2,40p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done
log() { [ "$QUIET" = 1 ] || printf '%s\n' "$*"; }
EVIDENCE="${EVIDENCE:-$D2/comm-check-evidence}"
mkdir -p "$EVIDENCE"
RESULT_LOG="$EVIDENCE/comm-check-$(date -u +%Y%m%dT%H%M%SZ).log"
exec > >(tee -a "$RESULT_LOG") 2>&1

# ---------------------------------------------------------------- inputs
set -a; [ -f "$D2/m0/hosts.env" ] && . "$D2/m0/hosts.env"; set +a
ENGINE="${ENGINE:-docker}"

# env_get FILE KEY DEFAULT — read one KEY out of a hosts.env file
# (inline comments stripped). Not sourced: keeps per-pair values scoped.
env_get() {
  local val
  val="$(grep -E "^$2=" "$1" 2>/dev/null | head -1 | cut -d= -f2- | sed 's/[[:space:]]*#.*//' )"
  printf '%s' "${val:-$3}"
}

# --- enumerate the pairs to check -------------------------------------------
# One hosts.env.<safe-name> per project (rendered by render-inputs.py; a
# shared VM-Xb pool renders one per Xa front). --project narrows to one.
PAIRS=()
if [ -n "$PROJECT" ]; then
  safe="$(printf '%s' "$PROJECT" | tr -c 'A-Za-z0-9' '_' | tr 'A-Z' 'a-z')"
  [ -f "$D2/project/hosts.env.$safe" ] || { echo "FAIL: deploy-v2/project/hosts.env.$safe missing"; exit 1; }
  PAIRS=("$D2/project/hosts.env.$safe")
else
  for f in "$D2"/project/hosts.env.*; do
    case "$f" in *.example|*.example_project|*.bak|*.bak-*) continue ;; esac   # installer/operator backups are not pairs (F19, R29)
    [ -f "$f" ] && PAIRS+=("$f")
  done
  if [ "${#PAIRS[@]}" -eq 0 ] && [ -f "$D2/project/hosts.env" ]; then
    PAIRS=("$D2/project/hosts.env")
  fi
fi
[ "${#PAIRS[@]}" -gt 0 ] || { echo "FAIL: no project hosts.env.* found (run render-inputs.py --render)"; exit 1; }

PASS=0 ; FAIL=0
check() {  # check <name> <cmd...>
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then log "PASS  $name"; PASS=$((PASS+1)); return 0
  else log "FAIL  $name"; FAIL=$((FAIL+1)); return 1; fi
}

log "== communication check — ${#PAIRS[@]} pair(s) ($(date -u +%FT%TZ)) =="

# --- shared spine (checked ONCE — every pair consumes the same services)
IP_HINDSIGHT="${IP_HINDSIGHT:-${VM_HINDSIGHT:-}}"
PORT_HINDSIGHT="${PORT_HINDSIGHT:-8081}"
IP_REGISTRY="${IP_REGISTRY:-${VM_REGISTRY:-}}"
VAULT_URL="${VAULT_URL:-https://${VM_VAULT:-}}"
check "shared: vault TLS endpoint reachable"       curl -ks --max-time 8 "$VAULT_URL" -o /dev/null
check "shared: hindsight /healthz 200"             bash -c "curl -s --max-time 8 -o /dev/null -w '%{http_code}' http://$IP_HINDSIGHT:$PORT_HINDSIGHT/healthz | grep -q 200"
check "shared: registry TLS endpoint reachable"    bash -c "curl -ks --max-time 8 -o /dev/null -w '%{http_code}' https://$IP_REGISTRY:5000/v2/ | grep -qE '200|401'"

# --- per-pair checks ---------------------------------------------------------
xb_rt() {  # engine-aware runtime for VM-Xb container commands
  if [ "$1" = "podman" ]; then
    echo 'sudo -u $(logname 2>/dev/null || echo arvisdev) XDG_RUNTIME_DIR=/run/user/$(id -u $(logname 2>/dev/null || echo 1000)) podman'
  else
    echo docker
  fi
}

for PAIR_FILE in "${PAIRS[@]}"; do
  P_NAME="$(env_get "$PAIR_FILE" PROJECT_NAME "$(basename "$PAIR_FILE" | sed 's/hosts.env.//;s/hosts.env//')")"
  P_VMXA="$(env_get "$PAIR_FILE" VM_XA "")"
  P_VMXB="$(env_get "$PAIR_FILE" VM_XB "")"
  P_PORT_GW="$(env_get "$PAIR_FILE" PORT_PIPELINE_GATEWAY 8083)"
  P_PORT_HINDSIGHT="$(env_get "$PAIR_FILE" PORT_HINDSIGHT "$PORT_HINDSIGHT")"
  P_IP_HINDSIGHT="$(env_get "$PAIR_FILE" IP_HINDSIGHT "$IP_HINDSIGHT")"
  P_IP_REGISTRY="$(env_get "$PAIR_FILE" IP_REGISTRY "$IP_REGISTRY")"
  P_VAULT_URL="$(env_get "$PAIR_FILE" VAULT_URL "$VAULT_URL")"
  P_ENGINE="$(env_get "$PAIR_FILE" ENGINE "$ENGINE")"
  P_REPO="$(env_get "$PAIR_FILE" REPO_URL "")"
  [ -z "$P_REPO" ] && P_REPO="$(env_get "$PAIR_FILE" DEMO_REPO "")" \
    && [ -n "$P_REPO" ] && P_REPO="https://github.com/${P_REPO}.git"   # DEMO_REPO is owner/repo (inputs.yaml.example:128) (F19, R29)

  log "--- pair: $P_NAME (Xa=$P_VMXA Xb=$P_VMXB gateway=:$P_PORT_GW) ---"
  [ -n "$P_VMXA" ] && [ -n "$P_VMXB" ] || { log "FAIL  $P_NAME: pair config incomplete (VM_XA/VM_XB)"; FAIL=$((FAIL+1)); continue; }

  # pair VM reachability
  check "$P_NAME: VM-Xa ($P_VMXA) ssh reachable"      ssh -o ConnectTimeout=8 -o BatchMode=yes "$P_VMXA" true
  check "$P_NAME: VM-Xb ($P_VMXB) ssh reachable"      ssh -o ConnectTimeout=8 -o BatchMode=yes "$P_VMXB" true

  # pair ↔ shared spine (checked FROM the pair, not the workstation)
  check "$P_NAME: VM-Xa → vault reachable"            ssh -o BatchMode=yes "$P_VMXA" "curl -ks --max-time 8 $P_VAULT_URL -o /dev/null"
  check "$P_NAME: VM-Xa → hindsight reachable"        ssh -o BatchMode=yes "$P_VMXA" "curl -s --max-time 8 -o /dev/null http://$P_IP_HINDSIGHT:$P_PORT_HINDSIGHT/healthz"
  check "$P_NAME: VM-Xb → registry reachable"         ssh -o BatchMode=yes "$P_VMXB" "curl -ks --max-time 8 https://$P_IP_REGISTRY:5000/v2/ -o /dev/null"
  check "$P_NAME: VM-Xb → hindsight reachable"        ssh -o BatchMode=yes "$P_VMXB" "curl -s --max-time 8 -o /dev/null http://$P_IP_HINDSIGHT:$P_PORT_HINDSIGHT/healthz"

  # pair front door (THIS Xa's gateway, on ITS port)
  check "$P_NAME: gateway :$P_PORT_GW 200"            bash -c "curl -s --max-time 8 -o /dev/null -w '%{http_code}' http://$P_VMXA:$P_PORT_GW/healthz | grep -q 200"

  # that Xa's CoS container healthy
  check "$P_NAME: CoS container ea-$P_NAME-cos healthy" \
    ssh -o BatchMode=yes "$P_VMXA" "docker inspect ea-$P_NAME-cos --format '{{.State.Health.Status}}' 2>/dev/null | grep -qx healthy"

  # execution side: broker reachable + queue declared + consumer present
  # (engine-aware; the queue topology is per shared VM-Xb, checked per pair)
  P_XB_RT="$(xb_rt "$P_ENGINE")"
  # broker container: project/xb/compose.yaml pins container_name ea-<project>-rabbitmq (F19, R29)
  P_BROKER="ea-$P_NAME-rabbitmq"
  check "$P_NAME: broker reachable + ea-tasks declared + consumer" \
    ssh -o BatchMode=yes "$P_VMXB" "$P_XB_RT exec $P_BROKER rabbitmqctl list_queues name consumers 2>/dev/null | grep -E '^ea-tasks[[:space:]]+[1-9]'"

  # git repository integration (GitHub; the configured repo for this project)
  if [ -n "$P_REPO" ]; then
    check "$P_NAME: git repo reachable: $P_REPO" bash -c "git ls-remote --heads '$P_REPO' >/dev/null 2>&1"
  else
    log "SKIP  $P_NAME: git repo check (no REPO_URL/DEMO_REPO configured)"
  fi
done

log "== comm-check verdict: $PASS PASS, $FAIL FAIL =="
[ "$FAIL" = 0 ] && exit 0 || exit 1
