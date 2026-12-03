#!/usr/bin/env bash
# ea-bringup.sh — resolve and run a role's converged bring-up (ADR-0005).
# Shared by ea-stack.service (ExecStart) and ea-watchdog.sh (self-heal).
#
#   ea-bringup.sh <role>
#
# Reads /etc/ea-selfheal/<role>.env (staged by install-selfheal.sh) and executes
# $EA_BRINGUP_CMD — the LOCAL converged bring-up command the role's deploy
# script exported. Idempotent by contract (the role scripts converge).
set -euo pipefail
ROLE="${1:-}"
case "$ROLE" in
  xb|xa|hindsight|registry|vault) : ;;
  *) echo "usage: $0 {xb|xa|hindsight|registry|vault}" >&2; exit 2 ;;
esac
CONF="/etc/ea-selfheal/$ROLE.env"
[ -f "$CONF" ] || { echo "ea-bringup[$ROLE]: no config $CONF (run install-selfheal.sh --role $ROLE)" >&2; exit 1; }
set -a; . "$CONF"; set +a
[ -n "${EA_BRINGUP_CMD:-}" ] || { echo "ea-bringup[$ROLE]: EA_BRINGUP_CMD unset in $CONF" >&2; exit 1; }
printf 'ea-bringup[%s] running: %s\n' "$ROLE" "$EA_BRINGUP_CMD" >&2
exec bash -c "$EA_BRINGUP_CMD"
