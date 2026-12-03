#!/usr/bin/env bash
# ea-watchdog.sh — per-role smoke probe → one self-heal attempt → escalate
# (ADR-0005 D-watchdog). Runs LOCALLY on the role's VM, from the
# ea-watchdog.service unit (triggered every 5 min by ea-watchdog.timer), or by
# hand during the R3/R4 drills.
#
#   ea-watchdog.sh --role {xb|xa|hindsight|registry|vault} [--check-only]
#                   [--bringup '<cmd>'] [--stack-home <dir>]
#
# Probe shapes reuse deploy-v2/comm-check.sh assertions, made LOCAL (this VM,
# no ssh):
#   xb        containers up (broker present) · broker queue ea-tasks has ≥1
#             consumer · worker registered ("Started Worker" in logs)
#   xa        gateway :8083/healthz → 200 · CoS container present
#   hindsight /healthz → 200
#   registry  TLS :5000/v2/ → 200 or 401 (anonymous = 401, healthy)
#   vault     TLS endpoint reachable
#
# Failure policy (deliberately bounded — one attempt per cycle, a crash loop
# escalates instead of hammering):
#   1. probe fails → run the role bring-up ONCE (same command ea-stack.service
#      runs at boot; convergent, safe against an in-flight bring-up)
#   2. re-probe → pass: log the silent self-heal, CLEAR any degraded marker
#   3. still failing → write /var/lib/ea-watchdog/degraded-<role> and emit an
#      ESCALATION line to stdout AND `logger` (journal + syslog) for the
#      dashboard/CoS to surface. Recovery clears the marker.
#   --check-only: syntax/shape validation only — no probes executed, no
#   markers written, no bring-up run.
set -euo pipefail

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
RESILIENCE_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
STACK_HOME="$(cd "$RESILIENCE_DIR/../.." && pwd)"   # deploy-v2/.. = repo root on the VM

MARKER_DIR="${EA_MARKER_DIR:-/var/lib/ea-watchdog}"   # override for drills/tests
ROLE=""
CHECK_ONLY=0
BRINGUP_CMD="${EA_BRINGUP_CMD:-}"
PORT_GATEWAY="${PORT_PIPELINE_GATEWAY:-8083}"
PORT_HINDSIGHT="${PORT_HINDSIGHT:-8081}"
PORT_REGISTRY="${PORT_REGISTRY:-5000}"
VAULT_URL_LOCAL="${EA_VAULT_URL_LOCAL:-https://localhost}"
ENGINE="${ENGINE:-docker}"

usage() { sed 's/^# \{0,1\}//' "$0" | sed -n '1,30p'; exit 0; }
while [ $# -gt 0 ]; do
  case "$1" in
    --role)       ROLE="${2:?--role needs a value}"; shift 2 ;;
    --check-only) CHECK_ONLY=1; shift ;;
    --bringup)    BRINGUP_CMD="${2:?--bringup needs a value}"; shift 2 ;;
    --stack-home) STACK_HOME="${2:?--stack-home needs a value}"; shift 2 ;;
    -h|--help)    usage ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done
case "$ROLE" in
  xb|xa|hindsight|registry|vault) : ;;
  *) echo "usage: $0 --role {xb|xa|hindsight|registry|vault}" >&2; exit 2 ;;
esac

# Role config staged by install-selfheal.sh: fill only what the caller did not
# set (bring-up command, engine, probe ports). CLI/env wins.
_CONF="/etc/ea-selfheal/$ROLE.env"
if [ -f "$_CONF" ]; then
  while IFS='=' read -r k v; do
    v="${v%\"}"; v="${v#\"}"   # strip surrounding quotes staged by install-selfheal.sh
    case "$k" in
      EA_BRINGUP_CMD)  if [ -z "$BRINGUP_CMD" ]; then BRINGUP_CMD="$v"; fi ;;
      ENGINE)          if [ "$ENGINE" = docker ] && [ -n "$v" ]; then ENGINE="$v"; fi ;;
      PORT_PIPELINE_GATEWAY) if [ "$PORT_GATEWAY" = 8083 ]; then PORT_GATEWAY="$v"; fi ;;
      PORT_HINDSIGHT)  if [ "$PORT_HINDSIGHT" = 8081 ]; then PORT_HINDSIGHT="$v"; fi ;;
      PORT_REGISTRY)   if [ "$PORT_REGISTRY" = 5000 ]; then PORT_REGISTRY="$v"; fi ;;
      EA_VAULT_URL_LOCAL) VAULT_URL_LOCAL="$v" ;;
    esac
  done < <(grep -E '^[A-Za-z_]+=' "$_CONF")
fi

MARKER="$MARKER_DIR/degraded-$ROLE"
log()      { printf '[ea-watchdog %s] %s\n' "$ROLE" "$*" ; }
escalate() { printf '%s\n' "$*" ; logger -t "ea-watchdog-$ROLE" -- "$*" 2>/dev/null || true ; }

# engine-aware container command (LOCAL; rootless-podman path per the ledger
# login-shell rule is handled by the bring-up command, not here — probes are
# read-only so a plain sudo -u podman ps suffices)
CONTAINER() {
  if [ "$ENGINE" = "podman" ]; then
    sudo -u "$(logname 2>/dev/null || echo poc)" XDG_RUNTIME_DIR="/run/user/$(id -u "$(logname 2>/dev/null || echo poc)")" podman "$@"
  else
    docker "$@"
  fi
}

# ------------------------------------------------------------------ probes
# check <name> <cmd…> — the comm-check.sh shape: PASS/FAIL tally.
PASS=0 ; FAIL=0 ; FAILED_CHECKS=""
check() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then
    log "PASS  $name"; PASS=$((PASS+1))
  else
    log "FAIL  $name"; FAIL=$((FAIL+1)); FAILED_CHECKS="$FAILED_CHECKS|$name"
    return 1
  fi
}

# probe_xb: containers up (broker present) · ea-tasks has ≥1 consumer · worker registered
probe_xb() {
  local names broker worker
  if ! names="$(CONTAINER ps --format '{{.Names}}' 2>/dev/null)"; then
    log "FAIL  xb: containers up (broker present) — engine query failed"
    FAIL=$((FAIL+1)); FAILED_CHECKS="$FAILED_CHECKS|xb containers"
    return 1
  fi
  broker="$(printf '%s\n' "$names" | grep broker | head -1 || true)"
  worker="$(printf '%s\n' "$names" | grep -E 'worker' | head -1 || true)"
  if [ -n "$broker" ]; then
    log "PASS  xb: containers up (broker: $broker)"; PASS=$((PASS+1))
    if ! CONTAINER exec "$broker" rabbitmqctl list_queues name consumers 2>/dev/null | grep -qE '^ea-tasks[[:space:]]+[1-9]'; then
      log "FAIL  xb: ea-tasks has no consumer"; FAIL=$((FAIL+1)); FAILED_CHECKS="$FAILED_CHECKS|xb queue consumer"
    else
      log "PASS  xb: ea-tasks has a consumer"; PASS=$((PASS+1))
    fi
    if [ -n "$worker" ]; then
      if CONTAINER logs "$worker" 2>&1 | grep -q "Started Worker"; then
        log "PASS  xb: worker registered"; PASS=$((PASS+1))
      else
        log "FAIL  xb: worker registered"; FAIL=$((FAIL+1)); FAILED_CHECKS="$FAILED_CHECKS|xb worker"
      fi
    else
      log "FAIL  xb: worker registered (no worker container)"; FAIL=$((FAIL+1)); FAILED_CHECKS="$FAILED_CHECKS|xb worker"
    fi
  else
    log "FAIL  xb: containers up (broker present)"; FAIL=$((FAIL+1)); FAILED_CHECKS="$FAILED_CHECKS|xb broker container"
  fi
  [ "$FAIL" -eq 0 ]
}

probe_xa() {
  local code
  code="$(curl -s --max-time 8 -o /dev/null -w '%{http_code}' "http://localhost:$PORT_GATEWAY/healthz" || true)"
  if [ "$code" = "200" ]; then
    log "PASS  xa: gateway :$PORT_GATEWAY/healthz → 200"; PASS=$((PASS+1))
  else
    log "FAIL  xa: gateway :$PORT_GATEWAY/healthz (got ${code:-no-response})"; FAIL=$((FAIL+1)); FAILED_CHECKS="$FAILED_CHECKS|xa gateway"
  fi
  if CONTAINER ps --format '{{.Names}}' 2>/dev/null | grep -qi cos; then
    log "PASS  xa: CoS container present"; PASS=$((PASS+1))
  else
    log "FAIL  xa: CoS container present"; FAIL=$((FAIL+1)); FAILED_CHECKS="$FAILED_CHECKS|xa cos container"
  fi
  [ "$FAIL" -eq 0 ]
}

probe_hindsight() {
  check "hindsight: /healthz → 200" \
    bash -c "curl -s --max-time 8 -o /dev/null -w '%{http_code}' http://localhost:$PORT_HINDSIGHT/healthz | grep -q 200"
  [ "$FAIL" -eq 0 ]
}

probe_registry() {
  check "registry: TLS :$PORT_REGISTRY/v2/ → 200|401" \
    bash -c "curl -ks --max-time 8 -o /dev/null -w '%{http_code}' https://localhost:$PORT_REGISTRY/v2/ | grep -qE '200|401'"
  [ "$FAIL" -eq 0 ]
}

probe_vault() {
  check "vault: TLS endpoint reachable" \
    curl -ks --max-time 8 "$VAULT_URL_LOCAL" -o /dev/null
  [ "$FAIL" -eq 0 ]
}

probe() {
  case "$ROLE" in
    xb)        probe_xb ;;
    xa)        probe_xa ;;
    hindsight) probe_hindsight ;;
    registry)  probe_registry ;;
    vault)     probe_vault ;;
  esac
}

# ------------------------------------------------------------------ self-heal
self_heal_once() {
  if [ -z "$BRINGUP_CMD" ]; then
    escalate "ea-watchdog[$ROLE]: self-heal SKIPPED — no bring-up command configured (EA_BRINGUP_CMD / --bringup); probe failed: ${FAILED_CHECKS#|}"
    return 1
  fi
  log "probe FAILED (${FAILED_CHECKS#|}) — self-heal attempt 1/1: $BRINGUP_CMD"
  local sheal_log="$MARKER_DIR/last-selfheal-$ROLE.log"
  [ -d "$MARKER_DIR" ] || sheal_log="/tmp/ea-watchdog-last-selfheal-$ROLE.log"
  if bash -c "$BRINGUP_CMD" >>"$sheal_log" 2>&1; then
    log "bring-up command exited 0"
  else
    log "bring-up command exited non-zero (see $sheal_log)"
  fi
}

# ------------------------------------------------------------------ main
if [ "$CHECK_ONLY" = 1 ]; then
  # Static validation only: role/config sanity, no probes, no bring-up, no writes.
  log "check-only: role=$ROLE stack-home=$STACK_HOME engine=$ENGINE"
  log "check-only: bring-up cmd: ${BRINGUP_CMD:-<unset — self-heal would skip>}"
  log "check-only: marker would be $MARKER"
  [ -d "$RESILIENCE_DIR" ] || { log "FAIL: $RESILIENCE_DIR missing"; exit 1; }
  log "check-only OK"
  exit 0
fi

# Marker dir is best-effort: a non-writable /var/lib must never kill a probe
# cycle (the escalation line still goes to stdout/logger).
if ! mkdir -p "$MARKER_DIR" 2>/dev/null; then
  log "WARN: cannot create $MARKER_DIR — degraded markers disabled this cycle"
fi

if probe; then
  # Healthy: clear any stale degraded marker (recovery signal).
  if [ -f "$MARKER" ]; then
    rm -f "$MARKER" 2>/dev/null || log "WARN: could not remove marker $MARKER"
    escalate "ea-watchdog[$ROLE]: RECOVERED — degraded marker cleared ($MARKER)"
  else
    log "healthy ($PASS checks passed)"
  fi
  exit 0
fi

# Probe failed → one self-heal attempt → re-probe.
if self_heal_once && probe; then
  log "self-heal successful"
  if [ -f "$MARKER" ]; then
    rm -f "$MARKER" 2>/dev/null || log "WARN: could not remove marker $MARKER"
    escalate "ea-watchdog[$ROLE]: RECOVERED after self-heal — degraded marker cleared"
  fi
  exit 0
fi

# Persistent failure: marker + escalation (the dashboard/CoS surface reads this).
touch "$MARKER" 2>/dev/null || log "WARN: could not write marker $MARKER (escalation still emitted)"
escalate "ea-watchdog[$ROLE]: DEGRADED — persistent failure after 1 self-heal attempt; failed checks: ${FAILED_CHECKS#|}; marker: $MARKER; run deploy-v2/RUNBOOK-V2-INCIDENT.md triage"
exit 1
