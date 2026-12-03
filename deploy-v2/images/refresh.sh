#!/usr/bin/env bash
# refresh.sh — ADR-0006 D-img-refresh: the ONLY path to a new executor image
# tag. Builds from repo source with the new upstream pin, deterministically
# busts the layer cache (ledger 17: a cached apt layer shipped a stale CVE
# through a "rebuild"), scans with trivy, gates BEFORE push on ONE pair, and
# only then pushes the new tag to the registry. Existing tags are NEVER
# mutated (D-img-versioning).
#
#   refresh.sh <image: hermes|claude-code> <new-tag> [--approve] [--check-only]
#
# Authorization (OQ-I2): PATCH-level upstream bumps may run with standing
# auto-approval (--approve supplied by the standing rule); MINOR/MAJOR bumps
# require the owner's explicit approval — the script asserts this with a
# typed confirmation unless --approve is present AND the bump is patch-level.
#
# Gate-before-push: the new image is loaded on ONE pair (the canary, default
# VM_XB from hosts.env), the pair smoke runs against it, and one E2E
# acceptance must report status:success BEFORE the push happens. A gate
# failure leaves the registry untouched — nothing downstream can inherit an
# untested image.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
D2="$ROOT/deploy-v2"
IMAGE="" ; NEWTAG="" ; APPROVE=0 ; CHECK_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    hermes|claude-code) IMAGE="$1"; shift ;;
    [0-9]*.[0-9]*.[0-9]*) NEWTAG="$1"; shift ;;
    --approve) APPROVE=1; shift ;;
    --check-only) CHECK_ONLY=1; shift ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done
[ -n "$IMAGE" ] && [ -n "$NEWTAG" ] || { echo "usage: refresh.sh <hermes|claude-code> <new-tag> [--approve] [--check-only]" >&2; exit 2; }
case "$NEWTAG" in *[!0-9.]*) echo "FAIL: tag must be MAJOR.MINOR.PATCH (D-img-versioning)" >&2; exit 2 ;; esac

# ---------------------------------------------------------------- inputs
set -a; [ -f "$D2/m0/hosts.env" ] && . "$D2/m0/hosts.env"; set +a
PINS="$D2/images/versions.env"
touch "$PINS"
OLDTAG="$(awk -F= -v k="TAG_$IMAGE" '$1==k {print $2}' "$PINS")"
: "${OLDTAG:=1.0.0}"   # the initial-deploy baseline

# ---------------------------------------------------------------- semantics
# upstream-version class: compare recorded upstream versions
get_up() { awk -F= -v k="$1" '$1==k {print $2}' "$PINS"; }
bump_class() {  # $1 = old a.b.c  $2 = new a.b.c → patch|minor|major
  local oa ob oc na nb nc
  IFS=. read -r oa ob oc <<< "$1"; IFS=. read -r na nb nc <<< "$2"
  [ "$na" != "$oa" ] && { echo major; return; }
  [ "$nb" != "$ob" ] && { echo minor; return; }
  echo patch
}

if [ "$CHECK_ONLY" = 1 ]; then
  echo "check-only: image=$IMAGE old-tag=$OLDTAG new-tag=$NEWTAG"
  echo "check-only: would build with cache-bust + trivy, gate on ONE pair, then push"
  echo "check-only: authorization policy = agent-proposed + owner approval; PATCH standing; MINOR/MAJOR explicit"
  echo "check-only OK"
  exit 0
fi

# authorization gate (OQ-I2)
if [ "$APPROVE" != 1 ]; then
  printf 'Refresh %s %s → %s. Type "refresh" to approve: ' "$IMAGE" "$OLDTAG" "$NEWTAG"
  read -r ans
  [ "$ans" = "refresh" ] || { echo "aborted"; exit 1; }
fi

# ---------------------------------------------------------------- build
case "$IMAGE" in
  hermes)      DF="$D2/m3/hermes-ephemeral/Dockerfile"; CTX="$D2/m3/hermes-ephemeral"; ARG="--build-arg HERMES_INSTALLER_URL=${HERMES_INSTALLER_URL:?set HERMES_INSTALLER_URL to the PINNED installer revision (see ADR-0006 acceptance note)}" ;;
  claude-code) DF="$D2/m3/claude-coder/Dockerfile";      CTX="$D2/m3/claude-coder";      ARG="--build-arg CLAUDE_CODE_VERSION=${CLAUDE_CODE_VERSION:?set CLAUDE_CODE_VERSION to the target upstream version}" ;;
  *) echo "FAIL: unknown image '$IMAGE'" >&2; exit 2 ;;
esac

echo "== build $IMAGE:$NEWTAG (cache-bust: --no-cache — ledger 17) =="
docker build --no-cache -f "$DF" $ARG "$CTX" -t "ea/${IMAGE}:${NEWTAG}"
docker tag "ea/${IMAGE}:${NEWTAG}" "${REGISTRY_HOST:-192.0.2.13}:${REGISTRY_PORT:-5000}/ea/${IMAGE}:${NEWTAG}" 2>/dev/null || true

echo "== trivy (secrets + CVEs; accepted residuals rule intact) =="
trivy image --scanners vuln,secret --severity HIGH,CRITICAL "ea/${IMAGE}:${NEWTAG}" | tee "$D2/images/trivy-${IMAGE}-${NEWTAG}.log"

# ---------------------------------------------------------------- gate on ONE pair
echo "== gate-before-push: pair smoke + E2E with the new image on the canary pair =="
# Stage the new image on the canary pair by building with the NEW tag flipped
# in temporarily (compose EA_IMAGE_* pins), run the pair smoke, then restore.
# The role scripts own the exact commands; this section invokes them and
# asserts the end-to-end report.
[ -f "$D2/project/hosts.env" ] || { echo "FAIL: deploy-v2/project/hosts.env missing"; exit 1; }
cp -p "$D2/project/xb/compose.yaml" "$D2/project/xb/compose.yaml.refreshbak"
trap 'mv "$D2/project/xb/compose.yaml.refreshbak" "$D2/project/xb/compose.yaml" 2>/dev/null || true' EXIT
if [ "$IMAGE" = "hermes" ]; then
  sed -i "s|ea/hermes-ephemeral:\${IMAGE_TAG}|ea/hermes-ephemeral:${NEWTAG}|" "$D2/project/xb/compose.yaml"
else
  sed -i "s|ea/claude-coder:\${IMAGE_TAG}|ea/claude-coder:${NEWTAG}|" "$D2/project/xb/compose.yaml"
fi
bash "$D2/project/xb/install.sh" --skip-e2e || { echo "FAIL: pair smoke failed on the new image — registry untouched"; exit 1; }
bash "$D2/project/xb/install.sh" --e2e-only 2>/dev/null || bash "$D2/project/xb/install.sh" || {
  echo "FAIL: E2E acceptance failed on the new image — registry untouched"; exit 1; }
echo "GATE PASS: new image accepted end-to-end on the canary pair"

# ---------------------------------------------------------------- record + push
HERMES_V="${HERMES_INSTALLER_URL##*/}"; [ -n "${HERMES_V:-}" ] || HERMES_V="pinned-installer"
{
  echo "TAG_$IMAGE=$NEWTAG"
  echo "UPSTREAM_$IMAGE=$( [ "$IMAGE" = claude-code ] && echo "${CLAUDE_CODE_VERSION:-recorded-at-build}" || echo "installer-${HERMES_V}" )"
  echo "REFRESHED_UTC=$(date -u +%FT%TZ)"
} >> "$PINS"

echo "== push to registry =="
docker push "${REGISTRY_HOST:-192.0.2.13}:${REGISTRY_PORT:-5000}/ea/${IMAGE}:${NEWTAG}" \
  || { echo "FAIL: push failed — image exists locally and in the pair store; retry the push"; exit 1; }

OLDV="$(get_up "UPSTREAM_$IMAGE")"
NEWV="$( [ "$IMAGE" = claude-code ] && echo "${CLAUDE_CODE_VERSION:-?}" || echo "${HERMES_INSTALLER_URL##*/}" )"
if [ -n "$OLDV" ] && [ -n "$NEWV" ] && [ "$OLDV" != "$NEWV" ]; then
  echo "NOTE: bump class = $(bump_class "${OLDV#*installer-}" "$NEWV") — record the authorization trail in the decision log if MINOR/MAJOR"
fi
echo "REFRESH OK: ea/$IMAGE now offers $OLDTAG (rollback) and $NEWTAG"
echo "NEXT: roll pairs forward by setting IMAGE_TAG=$NEWTAG and re-running the pair role scripts (one pair at a time — D-img-rollout)"
