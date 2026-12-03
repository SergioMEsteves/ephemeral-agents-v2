#!/usr/bin/env bash
# install-selfheal.sh — stage ADR-0005 resilience onto ONE VM (D-self-heal-boot,
# D-watchdog). Runs ON the target VM — called by the role install scripts at
# deploy time (over their existing ssh session) or by the operator in a VM
# shell. NO live ssh of its own: the caller owns transport and inputs.
#
#   install-selfheal.sh --role {xb|xa|hindsight|registry|vault} [--uninstall]
#                       [--stack-home /opt/ea] [--check-only]
#
# What it stages (idempotent — re-running converges):
#   /etc/systemd/system/ea-stack.service      boot bring-up oneshot (D-self-heal-boot)
#   /etc/systemd/system/ea-watchdog.service   watchdog cycle unit (D-watchdog)
#   /etc/systemd/system/ea-watchdog.timer     5-minute cadence
#   <stack-home>/deploy-v2/resilience/ea-watchdog.sh   (copied from this tree)
#   /etc/ea-selfheal/<role>.env               role config (bring-up cmd, engine)
#   cron fallback: /etc/cron.d/ea-watchdog    ONLY when systemd is absent
#
# ENABLE happens at role-script install time — the caller runs
# `systemctl enable ea-stack.service && systemctl enable --now
# ea-watchdog.timer` after this script exits 0. See README.md.
#
# Inputs the deploy scripts must provide (env, or /etc/ea-selfheal/<role>.env
# from a prior run):
#   EA_ROLE           role name (or set via --role)
#   EA_STACK_HOME     repo root on this VM (default /opt/ea)
#   EA_BRINGUP_CMD    the role's LOCAL converged bring-up command (REQUIRED for
#                     install; see README "Bring-up command contract")
#   ENGINE            docker | podman (default docker) — picks the
#                     After= engine target in the boot unit
#   EA_VAULT_URL_LOCAL vault probe URL (vault role only; default https://localhost)
#   EA_PORT_*         probe port overrides (gateway 8083, hindsight 8081,
#                     registry 5000)
#
# RFC 5737 discipline: any example address in messages is 192.0.2.x. The
# script never writes real estate addresses — inputs arrive via env on the VM.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STACK_HOME_DEFAULT="/opt/ea"
ROLE=""
UNINSTALL=0
CHECK_ONLY=0
SYSTEMD_UNIT_DIR="/etc/systemd/system"
CONF_DIR="/etc/ea-selfheal"

usage() { sed 's/^# \{0,1\}//' "$0" | sed -n '1,40p'; exit 0; }
while [ $# -gt 0 ]; do
  case "$1" in
    --role)       ROLE="${2:?--role needs a value}"; shift 2 ;;
    --uninstall)  UNINSTALL=1; shift ;;
    --check-only) CHECK_ONLY=1; shift ;;
    --stack-home) STACK_HOME_DEFAULT="${2:?--stack-home needs a value}"; shift 2 ;;
    -h|--help)    usage ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done
ROLE="${ROLE:-${EA_ROLE:-}}"
case "$ROLE" in
  xb|xa|hindsight|registry|vault) : ;;
  *) echo "usage: $0 --role {xb|xa|hindsight|registry|vault} [--uninstall] [--check-only]" >&2; exit 2 ;;
esac

STACK_HOME="${EA_STACK_HOME:-$STACK_HOME_DEFAULT}"
ENGINE="${ENGINE:-docker}"
RESILIENCE_DEST="$STACK_HOME/deploy-v2/resilience"
CONF="$CONF_DIR/$ROLE.env"

have_systemd() { [ -d /run/systemd/system ]; }
msg()  { printf '[selfheal %s] %s\n' "$ROLE" "$*"; }
fail() { printf '[selfheal %s] FAIL: %s\n' "$ROLE" "$*" >&2; exit 1; }
need_root() {
  [ "$(id -u)" = 0 ] || fail "run as root (or via the deploy script's sudo ssh session): $*"
}

# ---------------------------------------------------------------- check-only
if [ "$CHECK_ONLY" = 1 ]; then
  msg "check-only: static validation — nothing staged, nothing enabled"
  for u in units/ea-stack.service.tpl units/ea-watchdog.service units/ea-watchdog.timer; do
    [ -f "$SCRIPT_DIR/$u" ] || fail "missing template: $u"
  done
  [ -f "$SCRIPT_DIR/ea-watchdog.sh" ] || fail "missing ea-watchdog.sh"
  [ -f "$SCRIPT_DIR/ea-bringup.sh" ] || fail "missing ea-bringup.sh"
  bash -n "$SCRIPT_DIR/ea-watchdog.sh" || fail "ea-watchdog.sh fails bash -n"
  bash -n "$SCRIPT_DIR/ea-bringup.sh" || fail "ea-bringup.sh fails bash -n"
  for t in units/ea-stack.service.tpl units/ea-watchdog.service; do
    grep -q '__EA_ROLE__' "$SCRIPT_DIR/$t" || fail "$t lost its __EA_ROLE__ placeholder"
  done
  grep -q '__EA_CONF__' "$SCRIPT_DIR/units/ea-stack.service.tpl" \
    || fail "ea-stack.service.tpl lost its __EA_CONF__ placeholder"
  grep -q '__EA_AFTER__' "$SCRIPT_DIR/units/ea-stack.service.tpl" \
    || fail "ea-stack.service.tpl lost its engine placeholder (__EA_AFTER__)"
  case "$ENGINE" in docker|podman) : ;; *) fail "ENGINE must be docker|podman (got $ENGINE)" ;; esac
  if [ -n "${EA_BRINGUP_CMD:-}" ]; then
    bash -n <(printf '%s\n' "$EA_BRINGUP_CMD") || fail "EA_BRINGUP_CMD is not valid shell syntax"
    msg "check-only: bring-up cmd parses: $EA_BRINGUP_CMD"
  else
    msg "check-only: EA_BRINGUP_CMD unset (install would require it; probes-only mode unaffected)"
  fi
  msg "check-only: templates present, placeholders intact, scripts syntax-clean, engine=$ENGINE"
  msg "check-only OK"
  exit 0
fi

# ---------------------------------------------------------------- uninstall
if [ "$UNINSTALL" = 1 ]; then
  need_root "--uninstall"
  have_systemd && {
    systemctl stop "ea-watchdog.timer" 2>/dev/null || true
    systemctl disable "ea-watchdog.timer" "ea-stack.service" 2>/dev/null || true
    rm -f "$SYSTEMD_UNIT_DIR/ea-stack.service" "$SYSTEMD_UNIT_DIR/ea-watchdog.service" "$SYSTEMD_UNIT_DIR/ea-watchdog.timer"
    systemctl daemon-reload
    msg "units removed"
  }
  if [ -f /etc/cron.d/ea-watchdog ]; then rm -f /etc/cron.d/ea-watchdog; msg "cron fallback removed"; fi
  if [ -f "$CONF" ]; then rm -f "$CONF"; msg "config removed: $CONF"; fi
  msg "watchdog script left in place at $RESILIENCE_DEST/ea-watchdog.sh (remove the tree manually if intended)"
  msg "uninstall complete"
  exit 0
fi

# ---------------------------------------------------------------- install
[ -n "${EA_BRINGUP_CMD:-}" ] || fail "EA_BRINGUP_CMD unset — the caller (role install script) must export the role's LOCAL converged bring-up command (README: Bring-up command contract)"
case "$ENGINE" in docker|podman) : ;; *) fail "ENGINE must be docker|podman (got $ENGINE)" ;; esac
need_root "staging units under /etc/systemd/system"
[ -f "$SCRIPT_DIR/ea-watchdog.sh" ] || fail "run me from the repo's deploy-v2/resilience/ tree"

case "$ENGINE" in
  docker) EA_AFTER="docker.service" ;;
  podman) EA_AFTER="podman.socket" ;;
esac

# 1. config file first (units read the bring-up command from it via the
#    systemd EnvironmentFile= mechanism — see substitution below)
install -d -m 0755 "$CONF_DIR"
umask 077
{
  echo "EA_ROLE=\"$ROLE\""
  echo "EA_STACK_HOME=\"$STACK_HOME\""
  echo "EA_BRINGUP_CMD=\"$(printf '%s' "$EA_BRINGUP_CMD" | sed 's/"/\\"/g')\""
  echo "ENGINE=\"$ENGINE\""
  [ -n "${EA_VAULT_URL_LOCAL:-}" ] && echo "EA_VAULT_URL_LOCAL=\"$EA_VAULT_URL_LOCAL\""
  [ -n "${EA_PORT_GATEWAY:-}" ] && echo "PORT_PIPELINE_GATEWAY=\"$EA_PORT_GATEWAY\""
  [ -n "${EA_PORT_HINDSIGHT:-}" ] && echo "PORT_HINDSIGHT=\"$EA_PORT_HINDSIGHT\""
  [ -n "${EA_PORT_REGISTRY:-}" ] && echo "PORT_REGISTRY=\"$EA_PORT_REGISTRY\""
} > "$CONF"
chmod 0600 "$CONF"
msg "staged $CONF"

# 2. watchdog script in place on this VM
install -d -m 0755 "$RESILIENCE_DEST"
install -m 0755 "$SCRIPT_DIR/ea-watchdog.sh" "$RESILIENCE_DEST/ea-watchdog.sh"
msg "staged $RESILIENCE_DEST/ea-watchdog.sh"

# 3. units — placeholders substituted (never edited on the VM)
substitute() {  # substitute <tpl> <dest>
  sed -e "s|__EA_ROLE__|$ROLE|g" \
      -e "s|__EA_STACK_HOME__|$STACK_HOME|g" \
      -e "s|__EA_AFTER__|$EA_AFTER|g" \
      -e "s|__EA_CONF__|$CONF|g" \
      "$1" > "$2"
  chmod 0644 "$2"
}
substitute "$SCRIPT_DIR/units/ea-stack.service.tpl" "$SYSTEMD_UNIT_DIR/ea-stack.service"
substitute "$SCRIPT_DIR/units/ea-watchdog.service" "$SYSTEMD_UNIT_DIR/ea-watchdog.service"
install -m 0644 "$SCRIPT_DIR/units/ea-watchdog.timer" "$SYSTEMD_UNIT_DIR/ea-watchdog.timer"
install -m 0755 "$SCRIPT_DIR/ea-bringup.sh" "$RESILIENCE_DEST/ea-bringup.sh"
msg "staged systemd units (engine After=$EA_AFTER) + $RESILIENCE_DEST/ea-bringup.sh"

# 4. cron fallback only when systemd is absent (bare containers/chroot)
if ! have_systemd; then
  umask 022
  cat > /etc/cron.d/ea-watchdog <<EOF
# ADR-0005 D-watchdog — role $ROLE (staged by install-selfheal.sh)
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
*/5 * * * * root . $CONF && $RESILIENCE_DEST/ea-watchdog.sh --role $ROLE >>/var/log/ea-watchdog-$ROLE.log 2>&1
EOF
  chmod 0644 /etc/cron.d/ea-watchdog
  msg "no systemd — cron fallback staged at /etc/cron.d/ea-watchdog (skip unit enable)"
fi

# 5. systemd-analyze verify when available (unit lint, non-fatal on old systemd)
if have_systemd && command -v systemd-analyze >/dev/null 2>&1; then
  systemd-analyze verify "$SYSTEMD_UNIT_DIR/ea-stack.service" "$SYSTEMD_UNIT_DIR/ea-watchdog.service" "$SYSTEMD_UNIT_DIR/ea-watchdog.timer" 2>&1 | grep -v '^- ' || true
fi

msg "staged. ENABLE at role-script install time (caller responsibility):"
msg "  systemctl enable ea-stack.service && systemctl enable --now ea-watchdog.timer"
