#!/usr/bin/env bash
# comm-check.sh — communication check ONLY (no deployment, no work execution).
#
# Verifies connectivity and reachability among:
#   - the shared service VMs (Infisical vault, hindsight, docker registry)
#   - one project VM pair (VM-Xa front-of-house, VM-Xb execution)
#   - the configured Git repository (GitHub by default; the tracker-agnostic
#     exporter design in ADR-0001 keeps ADO/Jira as swap-ins, not yet built)
#
# This is the post-deployment verification for subsequent project deployments
# (the full system-test suite runs ONCE at initial validation, never per
# project). Exits non-zero on the first failed assertion.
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
    -h|--help)  sed -n '2,17p' "$0"; exit 0 ;;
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
PROJ_HOSTS="$D2/project/hosts.env"
if [ -n "$PROJECT" ]; then
  safe="$(printf '%s' "$PROJECT" | tr -c 'A-Za-z0-9' '_' | tr 'A-Z' 'a-z')"
  [ -f "$D2/project/hosts.env.$safe" ] || { echo "FAIL: deploy-v2/project/hosts.env.$safe missing"; exit 1; }
  PROJ_HOSTS="$D2/project/hosts.env.$safe"
fi
[ -f "$PROJ_HOSTS" ] || { echo "FAIL: $PROJ_HOSTS missing (run render-inputs.py --render)"; exit 1; }
set -a; . "$PROJ_HOSTS"; set +a

: "${VM_XA:?VM_XA not set}" ; : "${VM_XB:?VM_XB not set}"
IP_HINDSIGHT="${IP_HINDSIGHT:-${VM_HINDSIGHT:-}}"
PORT_HINDSIGHT="${PORT_HINDSIGHT:-8081}"
IP_REGISTRY="${IP_REGISTRY:-${VM_REGISTRY:-}}"
VAULT_URL="${VAULT_URL:-https://${VM_VAULT:-}}"
PORT_PIPELINE_GATEWAY="${PORT_PIPELINE_GATEWAY:-8083}"
ENGINE="${ENGINE:-docker}"
PROJECT_NAME="${PROJECT_NAME:-${PROJECT:-}}"

PASS=0 ; FAIL=0
check() {  # check <name> <cmd...>
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then log "PASS  $name"; PASS=$((PASS+1)); return 0
  else log "FAIL  $name"; FAIL=$((FAIL+1)); return 1; fi
}

log "== communication check — project: ${PROJECT_NAME:-<active>} ($(date -u +%FT%TZ)) =="

# --- shared spine
check "vault TLS endpoint reachable"        curl -ks --max-time 8 "$VAULT_URL" -o /dev/null
check "hindsight /healthz 200"              bash -c "curl -s --max-time 8 -o /dev/null -w '%{http_code}' http://$IP_HINDSIGHT:$PORT_HINDSIGHT/healthz | grep -q 200"
check "registry TLS endpoint reachable"     bash -c "curl -ks --max-time 8 -o /dev/null -w '%{http_code}' https://$IP_REGISTRY:5000/v2/ | grep -qE '200|401'"

# --- project pair VM reachability
XA_NAME="${VM_XA_NAME:-vm-xa}"; XB_NAME="${VM_XB_NAME:-vm-xb}"
check "VM-Xa ($VM_XA) ssh reachable"        ssh -o ConnectTimeout=8 -o BatchMode=yes "$VM_XA" true
check "VM-Xb ($VM_XB) ssh reachable"        ssh -o ConnectTimeout=8 -o BatchMode=yes "$VM_XB" true

# --- pair ↔ shared spine (checked FROM the pair, not the workstation)
check "VM-Xa → vault reachable"             ssh -o BatchMode=yes "$VM_XA" "curl -ks --max-time 8 $VAULT_URL -o /dev/null"
check "VM-Xa → hindsight reachable"         ssh -o BatchMode=yes "$VM_XA" "curl -s --max-time 8 -o /dev/null http://$IP_HINDSIGHT:$PORT_HINDSIGHT/healthz"
check "VM-Xb → registry reachable"          ssh -o BatchMode=yes "$VM_XB" "curl -ks --max-time 8 https://$IP_REGISTRY:5000/v2/ -o /dev/null"
check "VM-Xb → hindsight reachable"         ssh -o BatchMode=yes "$VM_XB" "curl -s --max-time 8 -o /dev/null http://$IP_HINDSIGHT:$PORT_HINDSIGHT/healthz"

# --- pair front door
check "gateway :$PORT_PIPELINE_GATEWAY 200" bash -c "curl -s --max-time 8 -o /dev/null -w '%{http_code}' http://$VM_XA:$PORT_PIPELINE_GATEWAY/healthz | grep -q 200"

# --- execution side: broker queue declared + consumer present (engine-aware)
XB_RT="docker"; [ "$ENGINE" = "podman" ] && XB_RT="sudo -u \$(logname 2>/dev/null || echo arvisdev) XDG_RUNTIME_DIR=/run/user/\$(id -u \$(logname 2>/dev/null || echo 1000)) podman"
check "broker queue ea-tasks declared + consumer" \
  ssh -o BatchMode=yes "$VM_XB" "$XB_RT ps --format '{{.Names}}' | grep -q broker && $XB_RT exec \$( $XB_RT ps --format '{{.Names}}' | grep broker | head -1 ) rabbitmqctl list_queues name consumers 2>/dev/null | grep -E '^ea-tasks[[:space:]]+[1-9]'"

# --- git repository integration (GitHub; the configured repo for this project)
REPO="${REPO_URL:-}"
[ -z "$REPO" ] && [ -n "${DEMO_REPO:-}" ] && REPO="https://github.com/${GITHUB_ORG:-arvisdev}/${DEMO_REPO}.git"
if [ -n "$REPO" ]; then
  check "git repo reachable: $REPO" bash -c "git ls-remote --heads '$REPO' >/dev/null 2>&1"
else
  log "SKIP  git repo check (no REPO_URL/DEMO_REPO configured)"
fi

log "== comm-check verdict: $PASS PASS, $FAIL FAIL =="
[ "$FAIL" = 0 ] && exit 0 || exit 1
