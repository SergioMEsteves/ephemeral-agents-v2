#!/usr/bin/env bash
# ea-reachcheck.sh — Tier A reachability check (ADR-0005 D-diagnostic-tiers).
#
# Desktop-LOCAL, ZERO estate credentials: reads deploy-v2/m0/hosts.env (IPs
# and ports only — gitignored, no secrets) or --host/--port overrides, and
# answers "which link is broken" from the workstation. Works PRECISELY when
# VM-Xa is down (Tier B's CoS-side sweep needs Xa alive).
#
#   ea-reachcheck.sh [--check-only] [--host VM_XA=192.0.2.10]... [--out <file>]
#
# Probes (read-only, network-only):
#   - ICMP ping each estate VM (XA, XB, hindsight, registry, vault)
#   - ARP entry presence per VM (ip neigh)
#   - default-gateway (router) ping — the router-vs-VM discriminator
#   - TCP connect: VM_XA PORT_PIPELINE_GATEWAY (:8083) + PORT_COS_BACKEND
#     (:8084); registry :5000; hindsight :8081 + :8082; vault :443
#   - HTTP GET /healthz (no auth) where the port answers
#
# Classification per VM: REACHABLE / PORT-OPEN-APP-FAILING / UNREACHABLE,
# then a network-level verdict (router vs VM vs service).
#
# Exit 0 = all reachable; 1 = degraded (port/app); 2 = unreachable.
set -u -o pipefail

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
RESILIENCE_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
D2="$(cd "$RESILIENCE_DIR/.." && pwd)"
HOSTS_ENV="${EA_REACHCHECK_HOSTS_ENV:-$D2/m0/hosts.env}"
CHECK_ONLY=0
OUT=""

usage() { sed 's/^# \{0,1\}//' "$0" | sed -n '1,25p'; exit 0; }
while [ $# -gt 0 ]; do
  case "$1" in
    --check-only) CHECK_ONLY=1; shift ;;
    --out)        OUT="${2:?--out needs a file}"; shift 2 ;;
    --host)       OVERRIDES="${OVERRIDES:-} ${2:?--host needs VAR=value}"; shift 2 ;;
    -h|--help)    usage ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

# --------------------------------------------------------------- inputs
# ONLY hosts.env (IPs/ports). Never read project envs, vault tokens, or
# anything else — the desktop holds no estate credentials by design.
load_hosts() {
  if [ -f "$HOSTS_ENV" ]; then
    # shellcheck disable=SC1090
    . "$HOSTS_ENV"
  else
    echo "note: $HOSTS_ENV not found — using defaults/overrides only" >&2
  fi
  # --host      VM_XA=192.0.2.10 overrides (also accepts NAME= style)
  for kv in ${OVERRIDES:-}; do
    case "$kv" in
      *=*) printf '%s\n' "${kv%%=*}=${kv#*=}" ;;
    esac
  done | while IFS='=' read -r k v; do
    case "$k" in
      VM_XA|VM_XB|VM_HINDSIGHT|VM_REGISTRY|VM_VAULT|IP_HINDSIGHT|IP_REGISTRY|\
      NETPLAN_IP_XA|NETPLAN_IP_XB|NETPLAN_IP_3|PORT_PIPELINE_GATEWAY|\
      PORT_COS_BACKEND|PORT_HINDSIGHT|PORT_HINDSIGHT_BACKEND|PORT_REGISTRY) export "$k=$v" ;;
    esac
  done
}

# resolve <alias-var> <ip-var>: prefer the explicit IP var, fall back to the
# alias value (a resolvable hostname or literal IP); aliases alone are fine
# for the desktop when DNS/ssh-config resolution covers them.
addr() {
  local primary="$1" fallback="$2"
  eval "local p=\"\${$primary:-}\" f=\"\${$fallback:-}\""
  printf '%s' "${p:-$f}"
}

port_of() {
  local var="$1" def="$2"
  eval "local v=\"\${$var:-}\""
  printf '%s' "${v:-$def}"
}

# ---------------------------------------------------------------- probes
ip_ping()   { ping -c 1 -W 2 "$1" >/dev/null 2>&1; }
arp_seen()  { ip neigh show 2>/dev/null | grep -qE "(^| )$1 "; }
tcp_open()  { timeout 4 bash -c ">/dev/tcp/$1/$2" >/dev/null 2>&1; }
httpz() {   # httpz <ip> <port> → prints HTTP code (000 = no answer)
  # TLS-aware: a plain-HTTP probe against a TLS-only endpoint yields 000 —
  # retry once over https (-k; we are classifying reachability, not trusting
  # content — the registry :5000 case).
  local c
  c="$(curl -s --max-time 6 -o /dev/null -w '%{http_code}' "http://$1:$2/healthz" 2>/dev/null)"
  # 000 = no answer; 400 = "plain HTTP to a TLS port" signature — both retry https
  case "${c:-000}" in
    000|400) c="$(curl -sk --max-time 6 -o /dev/null -w '%{http_code}' "https://$1:$2/healthz" 2>/dev/null)" ;;
  esac
  printf '%s' "${c:-000}"
}

# ---------------------------------------------------------------- main
if [ "$CHECK_ONLY" = 1 ]; then
  echo "check-only: hosts.env=$HOSTS_ENV ($([ -f "$HOSTS_ENV" ] && echo present || echo MISSING))"
  echo "check-only: probe plan = ping(5 VMs) + ARP + default-gw ping + TCP 8083/8084(XA) + 5000(reg) + 8081/8082(hind) + 443(vault) + /healthz"
  echo "check-only: zero credentials read; no writes outside --out; network probes only"
  echo "check-only OK"
  exit 0
fi

load_hosts >/dev/null
# Re-resolve after the override subshell: overrides exported in a pipe
# subshell do not persist, so re-source and re-apply (same rules).
if [ -f "$HOSTS_ENV" ]; then . "$HOSTS_ENV"; fi
for kv in ${OVERRIDES:-}; do
  case "$kv" in
    *=*) eval "export ${kv%%=*}=\"\$(printf '%s' \"${kv#*=}\" | tr -d '\"')\"" 2>/dev/null || true ;;
  esac
done

XA="$(addr NETPLAN_IP_XA VM_XA)"
XB="$(addr NETPLAN_IP_XB VM_XB)"
HINDSIGHT="$(addr IP_HINDSIGHT VM_HINDSIGHT)"
[ -z "$HINDSIGHT" ] && HINDSIGHT="$(addr NETPLAN_IP_3 VM_3)"
REGISTRY="$(addr IP_REGISTRY VM_REGISTRY)"
VAULT="${VM_VAULT:-}"
PORT_GATEWAY="$(port_of PORT_PIPELINE_GATEWAY 8083)"
PORT_COS="$(port_of PORT_COS_BACKEND 8084)"
PORT_H1="$(port_of PORT_HINDSIGHT 8081)"
PORT_H2="$(port_of PORT_HINDSIGHT_BACKEND 8082)"
PORT_REG="$(port_of PORT_REGISTRY 5000)"

GW="$(ip route show default 2>/dev/null | awk '{print $3; exit}')"

TABLE=""
EVIDENCE=""
add_row() { TABLE="$TABLE$1\n"; }
add_ev()  { [ -n "${1:-}" ] && EVIDENCE="$EVIDENCE$1\n"; return 0; }

# probe_vm <label> <addr> <port-list "<port:healthz-codes>"> — classify and
# append the verdict row + evidence for non-green checks.
probe_vm() {
  local label="$1" ip="$2" ports="$3"
  if [ -z "$ip" ]; then
    add_row "UNREACHABLE  $label  (address not configured — set it in hosts.env or --host)"
    return
  fi
  local alive=0 arp=""
  ip_ping "$ip" && alive=1
  if ip_ping "$GW" 2>/dev/null; then ROUTER_UP=1; fi
  if arp_seen "$ip"; then arp="ARP yes"; else arp="ARP no"; fi
  if [ "$alive" = 0 ]; then
    if arp_seen "$ip"; then
      add_row "UNREACHABLE  $label ($ip) — no ICMP reply but an ARP entry exists (host on link, down or filtering ICMP)"
      add_ev "evidence $label: ping $ip failed; $arp"
    else
      add_row "UNREACHABLE  $label ($ip) — no ICMP reply, no ARP entry (host down or absent from the LAN)"
      add_ev "evidence $label: ping $ip failed; $arp"
    fi
    return
  fi
  # Tier A answers "which LINK is broken": a VM is APP-FAILING only when ALL
  # of its probed ports fail. A single failing port is a partial — noted as
  # evidence, not a verdict (e.g. an auth-protected or legacy port).
  local p spec fail=0 total=0
  for spec in $ports; do
    p="${spec%%|*}"; [ -n "$p" ] || continue
    total=$((total+1))
    if tcp_open "$ip" "$p"; then
      # 200 = healthy; 401 = alive (auth required — registry/CoS backend);
      # 404 = alive, probe path may differ; 000/5xx = app failing.
      local code
      code="$(httpz "$ip" "$p")"
      case "$code" in
        200|401) ;;
        30[12]) ;;  # redirect to a login page = alive
        404) add_ev "evidence $label: TCP $ip:$p OPEN, /healthz → HTTP 404 (alive; probe path may differ)" ;;
        000) add_ev "evidence $label: TCP $ip:$p OPEN but /healthz got no answer"; fail=$((fail+1)) ;;
        *)   add_ev "evidence $label: TCP $ip:$p OPEN but /healthz → HTTP $code (app failing)"; fail=$((fail+1)) ;;
      esac
    else
      add_ev "evidence $label: TCP $ip:$p CLOSED (connection refused/timeout)"; fail=$((fail+1))
    fi
  done
  if [ "$total" = 0 ]; then
    add_row "REACHABLE    $label ($ip) — ICMP OK (no application ports probed)"
  elif [ "$fail" = 0 ]; then
    add_row "REACHABLE    $label ($ip) — ICMP OK, all probed ports healthy"
  elif [ "$fail" = "$total" ]; then
    add_row "PORT-OPEN-APP-FAILING  $label ($ip) — ICMP OK but NO probed port healthy; see evidence below"
  else
    add_row "REACHABLE (partial)  $label ($ip) — ICMP OK; $((total-fail))/$total ports healthy; see evidence below"
  fi
}

ROUTER_UP=0
[ -n "$GW" ] && ip_ping "$GW" && ROUTER_UP=1

probe_vm "VM-Xa (gateway/CoS)"   "$XA" "$PORT_GATEWAY| $PORT_COS| "
probe_vm "VM-Xb (execution)"     "$XB" ""
probe_vm "hindsight (memory)"    "$HINDSIGHT" "$PORT_H1| $PORT_H2| "
probe_vm "registry"              "$REGISTRY" "$PORT_REG| "
probe_vm "vault"                 "$VAULT" ""

# ------------------------------------------------------- network verdict
VERDICT=""
if [ "$ROUTER_UP" = 0 ]; then
  VERDICT="ROUTER: the LAN default gateway ($GW) does not answer ICMP — every VM may show UNREACHABLE because of the ROUTER, not the VMs. Check the router first."
elif arp_seen "$XA" 2>/dev/null && ! ip_ping "$XA" 2>/dev/null; then
  VERDICT="VM: the router answers but VM-Xa ($XA) does not — VM-Xa itself is down (this is the Tier-A-detectable Xa-down class)."
elif [ "$(httpz "$XA" "$PORT_GATEWAY")" != "200" ]; then
  VERDICT="SERVICE: VM-Xa answers ping but the gateway :$PORT_GATEWAY /healthz fails — the machine is up, the SERVICE is degraded."
else
  VERDICT="LINK: workstation → router → VM-Xa → services all answer. From the network's view nothing is broken; anything still 'off' is application-side (run Tier B)."
fi

# ---------------------------------------------------------------- output
OUT_TEXT="$(printf '== ea-reachcheck — Tier A (desktop-local, zero-credential) ==\n%s\n== network verdict ==\n%s\n' \
  "$(printf '%b' "$TABLE")" "$VERDICT")"
if [ -n "$EVIDENCE" ]; then
  OUT_TEXT="$OUT_TEXT$(printf '== evidence (non-green only) ==\n%s' "$(printf '%b' "$EVIDENCE")")"
fi
OUT_TEXT="$OUT_TEXT$(printf '%s\n' "run: $(date -u +%FT%TZ)")"

printf '%s\n' "$OUT_TEXT"
if [ -n "$OUT" ]; then
  # The only write this script may make: its own --out report file.
  printf '%s\n' "$OUT_TEXT" > "$OUT"
fi

# exit: 0 all reachable, 1 app/port degraded, 2 unreachable
if printf '%s' "$OUT_TEXT" | grep -q UNREACHABLE; then exit 2
elif printf '%s' "$OUT_TEXT" | grep -q 'APP-FAILING'; then exit 1
else exit 0
fi
