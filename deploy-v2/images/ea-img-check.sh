#!/usr/bin/env bash
# ea-img-check.sh — ADR-0006 D-img-check-cron: the 24-hour upstream version
# probe. NOTIFY-ONLY: it never builds, never pushes, never changes anything.
# It compares the latest upstream versions against the recorded pins and, on
# a difference, emits a REFRESH-AVAILABLE notice (logger + a marker file the
# watchdog/dashboard channel surfaces) naming the refresh path
# (deploy-v2/images/refresh.sh, gated per OQ-I2).
#
#   ea-img-check.sh [--once] [--quiet]
#
# Upstream probes:
#   claude-code: npm registry dist-tags for @anthropic-ai/claude-code
#   hermes:      the installer script's declared version (best effort — the
#                official installer carries a VERSION= declaration; if the
#                layout changes, the result degrades to UNKNOWN with a note,
#                never a false alarm)
#
# Recorded pins live in deploy-v2/image-versions.env (written by refresh.sh
# at every build; gitignored — runtime state). Exit 0 = current, 1 = refresh
# available, 2 = probe failure (UNKNOWN on any channel).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PINS="$ROOT/deploy-v2/images/versions.env"
MARKER_DIR="${EA_IMGCHECK_DIR:-/var/lib/ea-imgcheck}"
QUIET=0
while [ $# -gt 0 ]; do
  case "$1" in
    --quiet) QUIET=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done
log() { [ "$QUIET" = 1 ] || printf '%s\n' "$*"; }
mkdir -p "$MARKER_DIR" 2>/dev/null || MARKER_DIR="$HOME/.ea-imgcheck"
mkdir -p "$MARKER_DIR" 2>/dev/null || MARKER_DIR="/tmp/ea-imgcheck"
mkdir -p "$MARKER_DIR" 2>/dev/null || true

# ---- recorded pins (key=value lines; written by refresh.sh) ---------------
pin() {  # pin <KEY> → prints the recorded value or ''
  awk -F= -v k="$1" '$1==k {print $2}' "$PINS" 2>/dev/null || true
}
HERMES_PIN="$(pin UPSTREAM_hermes)"
CODER_PIN="$(pin UPSTREAM_claude-code)"
[ -s "$PINS" ] || log "NOTE: $PINS missing/empty — refresh.sh writes it at the next build; comparing against repo defaults where known"

# ---- upstream probes -------------------------------------------------------
# The official installer installs from the git repo and tracks GitHub
# releases — the authoritative upstream version is the latest release tag.
HERMES_LATEST="UNKNOWN"
HERMES_NOTE=""
v="$(curl -fsSL --max-time 20 "https://api.github.com/repos/NousResearch/hermes-agent/releases/latest" 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin).get("tag_name",""))' 2>/dev/null || true)"
if [ -n "$v" ]; then HERMES_LATEST="$v"; else HERMES_NOTE="GitHub releases API unreachable or empty (network?)"; fi

CODER_LATEST="UNKNOWN"
c="$(curl -fsSL --max-time 20 "https://registry.npmjs.org/@anthropic-ai/claude-code/latest" 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin).get("version",""))' 2>/dev/null || true)"
[ -n "$c" ] && CODER_LATEST="$c"

# ---- compare + notify -------------------------------------------------------
available=0 ; unknown=0
notice=""
for pair in "hermes:$HERMES_PIN:$HERMES_LATEST" "claude-code:$CODER_PIN:$CODER_LATEST"; do
  name="${pair%%:*}"; rest="${pair#*:}"; pinv="${rest%%:*}"; latest="${rest#*:}"
  if [ "$latest" = "UNKNOWN" ]; then
    unknown=1
    notice="$notice${notice:+; }$name upstream version UNKNOWN${HERMES_NOTE:+ ($HERMES_NOTE)}"
  elif [ -n "$pinv" ] && [ "$latest" != "$pinv" ]; then
    available=1
    notice="$notice${notice:+; }$name: recorded $pinv → upstream $latest"
  elif [ -z "$pinv" ]; then
    notice="$notice${notice:+; }$name: no recorded pin (first build pending); upstream $latest"
  fi
done

stamp="$(date -u +%FT%TZ)"
if [ "$available" = 1 ]; then
  printf 'REFRESH-AVAILABLE %s — %s\n' "$stamp" "$notice" | tee "$MARKER_DIR/refresh-available"
  logger -t ea-imgcheck "REFRESH-AVAILABLE: $notice" 2>/dev/null || true
  log "ACTION: propose/refresh via deploy-v2/images/refresh.sh (gated per ADR-0006 OQ-I2)"
  exit 1
elif [ "$unknown" = 1 ]; then
  printf 'PROBE-DEGRADED %s — %s\n' "$stamp" "$notice" | tee "$MARKER_DIR/probe-degraded"
  exit 2
else
  rm -f "$MARKER_DIR/refresh-available" "$MARKER_DIR/probe-degraded" 2>/dev/null || true
  log "UP-TO-DATE $stamp — hermes=${HERMES_LATEST:-n/a} claude-code=${CODER_LATEST:-n/a} (pins: ${HERMES_PIN:-unset}/${CODER_PIN:-unset})"
  exit 0
fi
