#!/usr/bin/env bash
# ea-diagnostics.sh — per-VM diagnostic sweep (ADR-0005 D-diagnostic-tiers,
# Tier B full / Tier C self-report). STRICTLY READ-ONLY: no service restarts,
# no bring-up runs, no marker writes; the only file it may touch is its own
# --out report. Remediation stays in the watchdog/runbook lane.
#
#   ea-diagnostics.sh --self-report            # runs ON a VM: LOCAL state only
#   ea-diagnostics.sh --full                   # run from VM-Xa: local sweep +
#                                              # comm-check connectivity matrix
#                                              # FROM this VM
#   ea-diagnostics.sh --full --quick           # skip substrate sections
#   ea-diagnostics.sh --role <r> [...]         # override role autodetect
#   ea-diagnostics.sh --check-only             # static validation, no probes
#   ea-diagnostics.sh [...] --out <file>       # optional report/evidence file
#
# Role autodetect: /etc/ea-selfheal/<role>.env (staged by install-selfheal.sh;
# EA_ROLE key). Engine/ports/paths are read from it, but its CONTENTS are
# never printed — no credential-shaped value ever leaves the machine.
#
# Sections: (a) services — every container status + healthcheck state +
# restart count; (b) watchdog — timer/cron state, degraded markers
# (/var/lib/ea-watchdog/degraded-*), ea-stack.service state; (c) work pipeline
# (xb role) — ea-tasks queue family + consumers + depth, temporal workflow
# list (tolerated absent), last report age; (d) substrate — disk >80% alert,
# memory, load, engine service status, journal errors since boot, clock skew;
# (e) connectivity (--full) — the comm-check matrix FROM this VM.
#
# Cross-VM self-reports in --full happen OUTSIDE this script: the caller runs
# `ssh <vm> ea-diagnostics.sh --self-report` for each VM listed in hosts.env
# and concatenates the tables. Tier C is operator-authorized ssh; this script
# itself never opens a network session beyond plain curl/ping probes.
#
# Output: severity-ranked verdict table (FAIL > DEGRADED > PASS), then
# evidence lines ONLY for non-PASS items, then RUNBOOK pointers per failed
# group. Exit 0 = all PASS, 1 = any DEGRADED, 2 = any FAIL.
set -u -o pipefail

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || echo "ea-diagnostics.sh")"
RESILIENCE_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
D2="$(cd "$RESILIENCE_DIR/.." && pwd)"

MODE="" ROLE="" QUICK=0 CHECK_ONLY=0 OUT=""
usage() { sed 's/^# \{0,1\}//' "$0" | sed -n '1,46p'; exit 0; }
while [ $# -gt 0 ]; do
  case "$1" in
    --self-report) MODE="self"  ; shift ;;
    --full)        MODE="full"  ; shift ;;
    --quick)       QUICK=1      ; shift ;;
    --check-only)  CHECK_ONLY=1 ; shift ;;
    --role)        ROLE="${2:?--role needs a value}" ; shift 2 ;;
    --out)         OUT="${2:?--out needs a file}"    ; shift 2 ;;
    -h|--help)     usage ;;
    *) echo "unknown arg: $1" >&2 ; exit 2 ;;
  esac
done
# --check-only alone is valid (static validation); otherwise a mode is required.
if [ -z "$MODE" ] && [ "$CHECK_ONLY" = 0 ]; then
  echo "usage: $0 --self-report | --full [--quick] [--role <r>] | --check-only" >&2 ; exit 2
fi

# ---------------------------------------------------------------- masking
# Mask credential-shaped values in captured evidence before it is stored or
# printed. Env file contents are never read; this is belt-and-braces for
# engine/journal output that could embed a token.
mask() { sed -E \
  -e 's/([Tt]oken|[Kk]ey|[Pp]ass(word)?|[Ss]ecret|[Aa]uth)[= :]+[^[:space:]]+/\1=<MASKED>/g' \
  -e 's/[A-Za-z0-9+\/_-]{32,}/<MASKED-LONG-TOKEN>/g' ; }

# ---------------------------------------------------------------- records
CHECKS=""    # severity|group|name|evidence   (one line per check)
RUNBOOK=""   # one runbook pointer per failed GROUP
add() {      # add <PASS|DEGRADED|FAIL> <group> <name> [evidence]
  CHECKS="${CHECKS}$1|$2|$3|${4:-}
"
}
add_runbook() { case "$1" in
  services)  RUNBOOK="${RUNBOOK}RUNBOOK: deploy-v2/RUNBOOK-V2-INCIDENT.md §2 (single service crash) / §3 (pair crash)\n" ;;
  watchdog)  RUNBOOK="${RUNBOOK}RUNBOOK: deploy-v2/RUNBOOK-V2-INCIDENT.md §2 / §5 (standing drills)\n" ;;
  work)      RUNBOOK="${RUNBOOK}RUNBOOK: deploy-v2/RUNBOOK-V2-INCIDENT.md §0 (triage table, xb rows)\n" ;;
  substrate) RUNBOOK="${RUNBOOK}RUNBOOK: deploy-v2/RUNBOOK-V2-INCIDENT.md §1 (host reboot — expect self-heal)\n" ;;
  connect)   RUNBOOK="${RUNBOOK}RUNBOOK: deploy-v2/RUNBOOK-V2-INCIDENT.md §4 (shared-spine degradation) / §6 (VM-Xa down)\n" ;;
esac ; }

# ------------------------------------------------------------ local inputs
# Role config staged by install-selfheal.sh (0600). CLI --role wins.
CONF_ROLE="" ENGINE="docker"
PORT_GATEWAY="${PORT_PIPELINE_GATEWAY:-8083}"
PORT_COS="${PORT_COS_BACKEND:-8084}"
PORT_HINDSIGHT="${PORT_HINDSIGHT:-8081}"
PORT_REGISTRY="${PORT_REGISTRY:-5000}"
STACK_HOME="${EA_STACK_HOME:-/opt/ea/deploy-v2}"
MARKER_DIR="${EA_MARKER_DIR:-/var/lib/ea-watchdog}"
REPORTS_DIR="${EA_REPORTS_DIR:-$STACK_HOME/reports}"

if [ -n "$ROLE" ]; then
  CONF_ROLE="$ROLE"
else
  for f in /etc/ea-selfheal/*.env; do
    [ -f "$f" ] || continue
    r="$(basename "$f" .env)"
    if [ -z "$CONF_ROLE" ]; then CONF_ROLE="$r"
    elif [ "$CONF_ROLE" != "$r" ]; then CONF_ROLE="__ambiguous"
    fi
  done
fi
if [ -n "$CONF_ROLE" ] && [ -f "/etc/ea-selfheal/$CONF_ROLE.env" ]; then
  while IFS='=' read -r k v; do
    v="${v%\"}"; v="${v#\"}"
    case "$k" in
      EA_ROLE)               if [ -z "$ROLE" ]; then CONF_ROLE="${v:-$CONF_ROLE}"; fi ;;
      ENGINE)                if [ "$ENGINE" = docker ] && [ -n "$v" ]; then ENGINE="$v"; fi ;;
      STACK_HOME|EA_STACK_HOME) if [ -n "$v" ]; then STACK_HOME="$v"; REPORTS_DIR="${EA_REPORTS_DIR:-$STACK_HOME/reports}"; fi ;;
      PORT_PIPELINE_GATEWAY) if [ "$PORT_GATEWAY" = 8083 ] && [ -n "$v" ]; then PORT_GATEWAY="$v"; fi ;;
      PORT_COS_BACKEND)      if [ "$PORT_COS" = 8084 ] && [ -n "$v" ]; then PORT_COS="$v"; fi ;;
      PORT_HINDSIGHT)        if [ "$PORT_HINDSIGHT" = 8081 ] && [ -n "$v" ]; then PORT_HINDSIGHT="$v"; fi ;;
      PORT_REGISTRY)         if [ "$PORT_REGISTRY" = 5000 ] && [ -n "$v" ]; then PORT_REGISTRY="$v"; fi ;;
    esac
  done < <(grep -E '^[A-Za-z_]+=' "/etc/ea-selfheal/$CONF_ROLE.env")
fi

# engine-aware container command. docker = root engine. podman = ROOTLESS on
# the xb VM, run as the poc user through a LOGIN SHELL (the xb rootless-podman
# login-shell rule: a plain `sudo -u poc podman` has no XDG_RUNTIME_DIR and
# only the login shell sources it).
ENGINE_USER="${ENGINE_USER:-poc}"
container() {
  if [ "$ENGINE" = "podman" ]; then
    sudo -u "$ENGINE_USER" -i podman "$@"
  else
    $DOCKER_CMD "$@"
  fi
}
# Engine autodetect (no role config staged yet, or wrong default): if the
# configured engine's query fails, try the other path before giving up.
# Ledger: the execution VM is rootless podman — a docker default there must
# self-correct, or every diagnostic reads as total failure.
DOCKER_CMD="docker"
detect_engine() {
  if docker ps >/dev/null 2>&1; then ENGINE=docker; DOCKER_CMD="docker"; return 0; fi
  # docker present but permission-denied for this user (no docker group) — sudo
  if sudo -n docker ps >/dev/null 2>&1; then ENGINE=docker; DOCKER_CMD="sudo -n docker"; return 0; fi
  if sudo -u "$ENGINE_USER" -i podman ps >/dev/null 2>&1; then ENGINE=podman; return 0; fi
  return 1
}
detect_engine || true

# ------------------------------------------------- section (a): services
sweep_services() {
  local rows bad name status hc rc ev
  if ! rows="$(container ps --format '{{.Names}}\t{{.Status}}' 2>/dev/null)"; then
    add FAIL services "container engine query" \
      "engine query failed (docker/podman not reachable as $(id -un) — for rootless podman run the script AS a user with 'sudo -u $ENGINE_USER -i podman' access)"
    add_runbook services
    return
  fi
  if [ -z "$rows" ]; then
    add FAIL services "containers running" "no containers at all (engine reachable, stack not up)"
    add_runbook services
    return
  fi
  bad=0
  while IFS=$'\t' read -r name status; do
    [ -n "$name" ] || continue
    hc="$(container inspect --format '{{if .Config.Healthcheck}}{{.State.Health.Status}}{{else}}none{{end}}' "$name" 2>/dev/null || echo '?')"
    rc="$(container inspect --format '{{.RestartCount}}' "$name" 2>/dev/null || echo '?')"
    ev=""
    case "$hc" in
      healthy|none) : ;;
      '?') ev="$ev healthcheck=unknown" ; bad=1 ;;
      *)   ev="$ev healthcheck=$hc" ; bad=1 ;;
    esac
    case "$rc" in
      '?') ev="$ev restarts=unknown" ;;
      *)   if [ "$rc" -ge 3 ] 2>/dev/null; then
             # two-sample check: LOOPING means the count is still RISING.
             # A cumulative count (e.g. scar tissue from an earlier race on a
             # container now stable for hours) is history, not an active fault.
             local rc2
             sleep 3
             rc2="$(container inspect --format '{{.RestartCount}}' "$name" 2>/dev/null || echo '?')"
             if [ "$rc2" != '?' ] && [ "$rc2" -gt "$rc" ] 2>/dev/null; then
               ev="$ev restarts=$rc→$rc2 in 3s (RESTART-LOOPING)"; bad=1
             else
               ev="$ev restarts=$rc (historical, stable)"
             fi
           fi ;;
    esac
    case "$status" in
      Up*)
        if [ -n "$ev" ]; then
          add DEGRADED services "container $name" "status: $status ·$ev"
          bad=1
        fi
        ;;
      *) add FAIL services "container $name" "status: $status ·$ev" ; bad=1 ;;
    esac
  done <<EOF
$rows
EOF
  if [ "$bad" = 0 ]; then
    add PASS services "all containers running, healthchecks green, restart counts < 3"
  fi
}

# ------------------------------------------------- section (b): watchdog
sweep_watchdog() {
  local t active stack_state marker m age
  if command -v systemctl >/dev/null 2>&1; then
    active="$(systemctl is-active ea-watchdog.timer 2>/dev/null || true)"
    case "$active" in
      active) add PASS watchdog "ea-watchdog.timer: active" ;;
      *)      add DEGRADED watchdog "ea-watchdog.timer" "timer state: '${active:-not-installed}' (runbook §2: watchdog not watching this VM)" ;;
    esac
    if [ -f /etc/cron.d/ea-watchdog ]; then
      add PASS watchdog "cron fallback present (/etc/cron.d/ea-watchdog)"
    fi
    stack_state="$(systemctl is-active ea-stack.service 2>/dev/null || true)"
    if ! systemctl cat ea-stack.service >/dev/null 2>&1; then
      add PASS watchdog "ea-stack.service: not installed yet (staged at the R3 resilience install)"
    else
      case "$stack_state" in
        active)  add PASS watchdog "ea-stack.service (boot bring-up): active" ;;
        failed)  add FAIL watchdog "ea-stack.service (boot bring-up)" "unit state: failed — boot bring-up failed; 'systemctl status ea-stack.service' for the log" ;;
        *)       add DEGRADED watchdog "ea-stack.service (boot bring-up)" "unit state: '${stack_state:-unknown}'" ;;
      esac
    fi
  else
    add DEGRADED watchdog "systemd" "systemctl not present; watchdog state unverifiable on this VM"
  fi
  marker=0
  for m in "$MARKER_DIR"/degraded-*; do
    [ -e "$m" ] || continue
    marker=1
    age=$(( ($(date +%s) - $(stat -c %Y "$m" 2>/dev/null || date +%s)) / 60 ))
    add FAIL watchdog "degraded marker: $m" \
      "content: '$(head -c 200 "$m" | mask)' · marker age: ${age} min · persistent failure after the watchdog's one self-heal attempt"
  done
  [ "$marker" = 0 ] && add PASS watchdog "no degraded markers under $MARKER_DIR"
}

# ------------------------------------------------- section (c): work (xb)
sweep_work() {
  # Only the xb role has a work pipeline; spine/xa fronts have no broker.
  [ "$CONF_ROLE" = "xb" ] || return 0
  local broker q bad name cons msgs ev line
  broker="$(container ps --format '{{.Names}}' 2>/dev/null | grep -Ei 'rabbitmq|broker' | head -1 || true)"
  if [ -z "$broker" ]; then
    add FAIL work "broker container" "no broker container running — publishes fail, task intake stopped (runbook §0 xb row)"
    add_runbook work
    return
  fi
  if q="$(container exec "$broker" rabbitmqctl list_queues name consumers messages 2>/dev/null | grep -E '(^|[[:space:]])ea-tasks')"; then
    [ -n "$q" ] && bad=0 || bad=1
    if [ -z "$q" ]; then
      add FAIL work "ea-tasks queue" "declared queues query empty — ea-tasks not declared"
      add_runbook work
    else
      while read -r name cons msgs; do
        [ -n "$name" ] || continue
        cons="${cons:-0}"; msgs="${msgs:-0}"
        case "$name" in
          *.dlq)
            # The DLQ never has a consumer BY DESIGN (it holds rejected
            # messages for triage). Depth is the signal, not consumers.
            if [ "$msgs" -gt 0 ]; then
              add DEGRADED work "queue $name" "depth=$msgs — rejected messages awaiting triage (runbook §0)"
              bad=1
            fi ;;
          *)
            if [ "$cons" -lt 1 ]; then
              add FAIL work "queue $name consumer" "0 consumers — worker not attached (depth $msgs)"
              bad=1
            elif [ "$msgs" -gt 50 ]; then
            add DEGRADED work "queue $name depth" "depth=$msgs with $cons consumers — backlog building (bridge/worker slow or silent)"
            bad=1
            fi ;;
        esac
      done <<EOF
$q
EOF
      [ "$bad" = 0 ] && add PASS work "ea-tasks queue family: consumers attached, no backlog"
      [ "$bad" = 1 ] && add_runbook work
    fi
  else
    add FAIL work "rabbitmqctl list_queues" "broker present but the rabbitmqctl query failed"
    add_runbook work
  fi
  # Temporal probe: query INSIDE the temporal container (the frontend port
  # is internal to ea-net — a host-side CLI cannot reach :7233 and a failure
  # there is a false alarm, not a service fault).
  local tc
  tc="$(container ps --format '{{.Names}}' 2>/dev/null | grep -Ei 'temporal-temporal|temporal-1' | grep -v postgres | head -1 || true)"
  if [ -n "$tc" ] && container exec "$tc" temporal workflow list --address localhost:7233 >/dev/null 2>&1; then
    add PASS work "temporal workflow list answered (in-container)"
  elif [ -n "$tc" ]; then
    add DEGRADED work "temporal workflow list" "container present but the query failed (temporal/pg degraded)"
    add_runbook work
  else
    add DEGRADED work "temporal container" "not found — workflow engine down"
    add_runbook work
  fi
  if [ -d "$REPORTS_DIR" ]; then
    if find "$REPORTS_DIR" -type f -newermt '-48 hours' 2>/dev/null | grep -q .; then
      add PASS work "reports dir has a file newer than 48 h"
    else
      add DEGRADED work "reports dir stale" "no report file newer than 48 h in $REPORTS_DIR — work pipeline may be stalled"
      add_runbook work
    fi
  fi
}

# ------------------------------------------------- section (c2): role-specific
sweep_role_specific() {
  case "$CONF_ROLE" in
    registry)
      if [ -f /etc/cron.d/ea-registry-retain ] || crontab -l 2>/dev/null | grep -q registry-retain; then
        add PASS role "registry GC retain cron present"
      else
        add DEGRADED role "registry GC retain cron" "absent — unbounded tag growth (runbook §4)"
      fi
      ;;
    hindsight)
      # two candidate ports: the shared-era 8081 and the coexistence-era 8082
      # (the first deployment's store lives on 8082; new estates use 8081)
      code1="$(curl -s --max-time 6 -o /dev/null -w '%{http_code}' http://localhost:${PORT_HINDSIGHT:-8081}/healthz 2>/dev/null)"
      code2="$(curl -s --max-time 6 -o /dev/null -w '%{http_code}' http://localhost:${PORT_HINDSIGHT_ALT:-8082}/healthz 2>/dev/null)"
      if [ "$code1" = 200 ] || [ "$code2" = 200 ]; then
        add PASS role "hindsight local /healthz → 200 (port ${code1:+${PORT_HINDSIGHT:-8081}}${code2:+ ${PORT_HINDSIGHT_ALT:-8082}})"
      else
        add FAIL role "hindsight local /healthz" "→ ${code1:-none}/${code2:-none} on both ports — memory store degraded (hydrate-without-memory boots; runbook §4)"
      fi
      ;;
    vault)
      code="$(curl -sk --max-time 6 -o /dev/null -w '%{http_code}' https://localhost:${PORT_VAULT:-443}/api/healthz 2>/dev/null)"
      case "$code" in
        200) add PASS role "vault local /api/healthz → 200" ;;
        *)   add FAIL role "vault local /api/healthz" "→ HTTP ${code:-none} — vault degraded: no NEW credential minting (runbook §4)" ;;
      esac
      ;;
  esac
}

# ------------------------------------------------- section (d): substrate
sweep_substrate() {
  local v used tot
  v="$(df -h --output=pcent / 2>/dev/null | tail -1 | tr -dc '0-9')"
  if [ -n "$v" ]; then
    if [ "$v" -gt 90 ]; then
      add FAIL substrate "disk /" "df -h: / at ${v}% (>90 — prune or extend)"
      add_runbook substrate
    elif [ "$v" -gt 80 ]; then
      add DEGRADED substrate "disk /" "df -h: / at ${v}% (>80 alert threshold)"
      add_runbook substrate
    else
      add PASS substrate "disk /: ${v}%"
    fi
  fi
  v="$(free -m 2>/dev/null | awk '/^Mem:/{print $3, $2}')"
  used="${v%% *}"; tot="${v##* }"
  if [ -n "$used" ] && [ "$tot" -gt 0 ] 2>/dev/null && [ $((used * 100 / tot)) -gt 90 ]; then
    add DEGRADED substrate "memory" "free -m: ${used}/${tot} MB (>90% used)"
    add_runbook substrate
  elif [ -n "$used" ]; then
    add PASS substrate "memory: ${used}/${tot} MB used"
  fi
  v="$(cut -d' ' -f1 /proc/loadavg 2>/dev/null)"
  local ncpu
  ncpu="$(nproc 2>/dev/null || echo 1)"
  if [ -n "$v" ]; then
    if awk "BEGIN{exit !($v > $ncpu*2)}"; then
      add DEGRADED substrate "load" "loadavg $v > 2× cores ($ncpu)"
      add_runbook substrate
    else
      add PASS substrate "loadavg $v (cores $ncpu)"
    fi
  fi
  if command -v systemctl >/dev/null 2>&1; then
    # FUNCTIONAL probe first: the engine that can list containers is alive.
    # (podman.socket may read 'inactive' while login-shell podman works fine —
    # asserting the unit produced a false alarm on the execution VM.)
    if container ps >/dev/null 2>&1; then
      add PASS substrate "engine ($ENGINE): functional (ps ok)"
    else
      local esvc="docker"
      [ "$ENGINE" = "podman" ] && esvc="podman.socket"
      v="$(systemctl is-active "$esvc" 2>/dev/null || true)"
      case "$v" in
        active) add DEGRADED substrate "engine $esvc active but non-functional" "unit up, engine query fails" ; add_runbook substrate ;;
        *)      add FAIL substrate "engine service $esvc" "state: '${v:-unknown}' — nothing container-side can run" ; add_runbook substrate ;;
      esac
    fi
  fi
  v="$(journalctl -p err --since boot --no-pager 2>/dev/null | tail -5)"
  if [ -n "$v" ]; then
    add DEGRADED substrate "journal errors since boot" \
      "$(printf '%s' "$v" | mask | tr '\n' ' ' | cut -c1-300)"
    add_runbook substrate
  else
    add PASS substrate "journal: no error-level entries since boot"
  fi
  if command -v timedatectl >/dev/null 2>&1; then
    if timedatectl show 2>/dev/null | grep -q 'NTPSynchronized=yes'; then
      add PASS substrate "clock NTP-synchronized"
    else
      add DEGRADED substrate "clock skew" \
        "timedatectl: NTP not synchronized — TLS/AMQP handshakes and token expiry fail on skew"
      add_runbook substrate
    fi
  fi
}

# ------------------------------------------------- section (e): connectivity
sweep_connectivity() {
  # The comm-check matrix FROM THIS VM (run on VM-Xa in --full). Zero secrets:
  # hosts.env IP/port coordinates only; no tokens passed to curl.
  local hr="$D2/m0/hosts.env" code XH XR XV
  XH="${IP_HINDSIGHT:-${VM_HINDSIGHT:-}}"
  XR="${VM_REGISTRY:-}"
  XV="${VM_VAULT:-}"
  if [ -f "$hr" ]; then
    # shellcheck disable=SC1090
    . "$hr"
    XH="${IP_HINDSIGHT:-${VM_HINDSIGHT:-$XH}}"
    XR="${VM_REGISTRY:-$XR}"
    XV="${VM_VAULT:-$XV}"
  fi
  if [ -n "$XH" ]; then
    code="$(curl -s --max-time 8 -o /dev/null -w '%{http_code}' "http://$XH:$PORT_HINDSIGHT/healthz" 2>/dev/null)" ; code="${code:-000}"
    if [ "$code" = "200" ]; then
      add PASS connect "hindsight $XH:$PORT_HINDSIGHT /healthz → 200"
    else
      add FAIL connect "hindsight $XH:$PORT_HINDSIGHT" "/healthz → HTTP $code (memory hydration warns boots while down; reports still flow)"
      add_runbook connect
    fi
  fi
  if [ -n "$XR" ]; then
    code="$(curl -ks --max-time 8 -o /dev/null -w '%{http_code}' "https://$XR:$PORT_REGISTRY/v2/" 2>/dev/null)" ; code="${code:-000}"
    case "$code" in
      200|401) add PASS connect "registry $XR:$PORT_REGISTRY /v2/ → $code (401 anonymous = healthy)" ;;
      *) add FAIL connect "registry $XR:$PORT_REGISTRY" \
           "/v2/ → HTTP $code — no NEW executor spawns while down (in-flight work completes)"
         add_runbook connect ;;
    esac
  fi
  if [ -n "$XV" ]; then
    if curl -ks --max-time 8 "https://$XV" -o /dev/null 2>/dev/null; then
      add PASS connect "vault $XV TLS endpoint reachable"
    else
      add FAIL connect "vault $XV" \
        "TLS endpoint unreachable — no NEW credential minting while down (staged derived envs keep running work booting)"
      add_runbook connect
    fi
  fi
  if [ -n "${VM_XB:-}" ]; then
    if ping -c 1 -W 2 "$VM_XB" >/dev/null 2>&1; then
      add PASS connect "VM-Xb ($VM_XB) ICMP reachable from here"
    else
      add FAIL connect "VM-Xb ($VM_XB)" "no ICMP reply from this VM — that pair's tasks are stopped (per-pair isolation keeps other pairs unaffected)"
      add_runbook connect
    fi
  fi
}

# ---------------------------------------------------------------- report
report() {
  local ranked table ev rb hdr
  ranked="$(printf '%s' "$CHECKS" | grep -v '^$' | sort -t'|' -k1,1 | awk -F'|' '
    $1=="FAIL" {f[fN++]=$0} $1=="DEGRADED" {d[dN++]=$0} $1=="PASS" {p[pN++]=$0}
    END {for(i=0;i<fN;i++) print f[i]; for(i=0;i<dN;i++) print d[i]; for(i=0;i<pN;i++) print p[i]}')"
  hdr="$(printf '== ea-diagnostics — %s sweep — role: %s — host: %s — %s ==\n' \
    "$MODE" "${CONF_ROLE:-<unknown>}" "$(hostname 2>/dev/null || echo '?')" "$(date -u +%FT%TZ)")"
  table="$(printf '%s' "$ranked" | awk -F'|' '{printf "%-9s [%s] %s\n", $1, $2, $3}')"
  ev="$(printf '%s' "$ranked" | awk -F'|' '$1!="PASS" && $4!="" {printf "  evidence [%s] %s: %s\n", $2, $3, $4}')"
  rb=""
  if printf '%s' "$ranked" | grep -qE '^(FAIL|DEGRADED)'; then rb="$(printf '%b' "$RUNBOOK")"; fi
  local body="$hdr
== verdict table (FAIL > DEGRADED > PASS) ==
$table"
  [ -n "$ev" ] && body="$body
== evidence (non-PASS only) ==
$ev"
  [ -n "$rb" ] && body="$body
== runbook pointers ==
$rb"
  printf '%s\n' "$body"
  # Persistence (D-diagnostic-tiers): every run leaves a timestamped trail.
  # Default home /var/lib/ea-diagnostics (writable on any VM); the caller
  # (CoS skill / operator) may override with --out — the Tier-B flow points
  # --out at the project repo's deploy-v2/diagnostics/ so the trail lands
  # where the evidence convention can adopt it. EA_NO_SAVE=1 disables.
  if [ -z "$OUT" ] && [ "${EA_NO_SAVE:-}" != "1" ]; then
    local diag_dir="${EA_DIAG_DIR:-/var/lib/ea-diagnostics}"
    mkdir -p "$diag_dir" 2>/dev/null || diag_dir="/tmp"
    OUT="$diag_dir/ea-diag-${CONF_ROLE:-unknown}-$(date -u +%Y%m%dT%H%M%SZ).log"
  fi
  [ -n "$OUT" ] && { printf '%s\n' "$body" > "$OUT" 2>/dev/null || true; [ -f "$OUT" ] && printf 'saved: %s\n' "$OUT"; }
  if printf '%s' "$ranked" | grep -q '^FAIL'; then exit 2
  elif printf '%s' "$ranked" | grep -q '^DEGRADED'; then exit 1
  else exit 0
  fi
}

# -------------------------------------------------------------- check-only
if [ "$CHECK_ONLY" = 1 ]; then
  echo "check-only: mode=$MODE role=${CONF_ROLE:-<none>} engine=$ENGINE quick=$QUICK"
  echo "check-only: role config /etc/ea-selfheal/${CONF_ROLE}.env: $([ -n "$CONF_ROLE" ] && [ -f "/etc/ea-selfheal/$CONF_ROLE.env" ] && echo present || echo absent)"
  echo "check-only: marker dir: $MARKER_DIR · stack home: $STACK_HOME · reports: $REPORTS_DIR"
  echo "check-only: STRICTLY READ-ONLY — no restarts, no bring-up, no marker writes; only --out is written"
  echo "check-only OK"
  exit 0
fi

sweep_services
sweep_watchdog
sweep_role_specific
[ "$QUICK" = 1 ] || sweep_substrate
[ "$QUICK" = 1 ] || sweep_work
[ "$MODE" = "full" ] && sweep_connectivity
report
