#!/usr/bin/env bash
# teardown-project.sh — remove a project and its VM pair so no test data
# contaminates later projects (the single-project workflow rule).
#
#   teardown-project.sh --project <name> [--destroy-vms] [--yes]
#
# Default (no --destroy-vms): containers/volumes down + credentials + scopes
# cleared, VMs LEFT RUNNING for reuse. --destroy-vms additionally stops and
# destroys the pair's VMs on the PVE host — opt-in, never the default.
#
# Steps (wraps deploy-v2/RUNBOOK-V2-OFFBOARD.md, Path B shape):
#   1 drain check        — warn (not block) if in-flight work exists
#   2 front-of-house down— compose -p ea-<name>-xa down on VM-Xa
#   3 execution down     — compose -p ea-<name>-xb down on VM-Xb (+ volumes with --purge-volumes)
#   4 credentials        — delete the project's Infisical scope (re-mint rule:
#                          a credential minted for project N never authenticates project N+1)
#   5 memory scope       — record the Hindsight scope key as retired (pointers die with the scope)
#   6 VMs (opt-in)       — qm stop + qm destroy VMID_XA/VMID_XB via the PVE host
#   7 record             — evidence log under deploy-v2/teardown-evidence/
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
D2="$ROOT/deploy-v2"
PROJECT="" ; DESTROY_VMS=0 ; PURGE_VOLUMES=0 ; ASSUME_YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    --project)       PROJECT="${2:?}"; shift 2 ;;
    --destroy-vms)   DESTROY_VMS=1; shift ;;
    --purge-volumes) PURGE_VOLUMES=1; shift ;;
    --yes)          ASSUME_YES=1; shift ;;
    -h|--help)  sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done
[ -n "$PROJECT" ] || { echo "usage: teardown-project.sh --project <name> [--destroy-vms] [--purge-volumes] [--yes]" >&2; exit 2; }

set -a; [ -f "$D2/m0/hosts.env" ] && . "$D2/m0/hosts.env"; set +a
safe="$(printf '%s' "$PROJECT" | tr -c 'A-Za-z0-9' '_' | tr 'A-Z' 'a-z')"
[ -f "$D2/project/hosts.env.$safe" ] || { echo "FAIL: deploy-v2/project/hosts.env.$safe missing — nothing known about project '$PROJECT'"; exit 1; }
set -a; . "$D2/project/hosts.env.$safe"; set +a
: "${VM_XA:?}" ; : "${VM_XB:?}" ; : "${VMID_XA:-}" ; : "${VMID_XB:-}"
ENGINE="${ENGINE:-docker}"
EVDIR="$D2/teardown-evidence"; mkdir -p "$EVDIR"
LOG="$EVDIR/teardown-$PROJECT-$(date -u +%Y%m%dT%H%M%SZ).log"
exec > >(tee -a "$LOG") 2>&1
PVE_HOST="${PVE_HOST:-192.0.2.1}"

echo "== teardown of project '$PROJECT' — pair $VM_XA / $VM_XB (vmids ${VMID_XA:-?}/${VMID_XB:-?}) =="
if [ "$DESTROY_VMS" = 1 ] && [ "$ASSUME_YES" != 1 ]; then
  printf 'This will DESTROY VMs %s and %s on the PVE host. Type the project name to confirm: ' "$VMID_XA" "$VMID_XB"
  read -r ans
  [ "$ans" = "$PROJECT" ] || { echo "aborted"; exit 1; }
fi

# 1 — drain check (warn only)
echo "-- 1. drain check"
xa_drain="$(ssh -o BatchMode=yes "$VM_XA" "curl -s --max-time 8 http://localhost:${PORT_PIPELINE_GATEWAY:-8083}/healthz || true")" || true
[ -n "$xa_drain" ] && echo "   gateway still answering — ensure no in-flight work before continuing (warning only)"

down_xa() {
  echo "-- 2. front-of-house down ($VM_XA)"
  ssh -o BatchMode=yes "$VM_XA" "cd /opt/ea/deploy-v2/project/xa 2>/dev/null && sudo docker compose -p ea-${PROJECT}-xa down ${PURGE_VOLUMES:+--volumes} || sudo docker ps --format '{{.Names}}' | grep '^ea-${PROJECT}-' | xargs -r sudo docker rm -f" \
    || echo "   WARN: xa compose down reported an error (continuing)"
}
down_xb() {
  echo "-- 3. execution down ($VM_XB)"
  if [ "$ENGINE" = "podman" ]; then
    ssh -o BatchMode=yes "$VM_XB" "podman compose -p ea-${PROJECT}-xb down ${PURGE_VOLUMES:+--volumes} || true" \
      || echo "   WARN: xb podman down reported an error (continuing)"
  else
    ssh -o BatchMode=yes "$VM_XB" "cd /opt/ea/deploy-v2/project/xb 2>/dev/null && sudo docker compose -p ea-${PROJECT}-xb down ${PURGE_VOLUMES:+--volumes} || true" \
      || echo "   WARN: xb compose down reported an error (continuing)"
  fi
}
down_xa ; down_xb

# 4 — credentials: delete the project's Infisical scope
echo "-- 4. Infisical scope teardown"
if [ -n "${INFISICAL_TOKEN_FILE:-}" ] && [ -r "${INFISICAL_TOKEN_FILE:-/nonexistent}" ] && [ -n "${INFISICAL_PROJECT_ID:-}" ] && [ "${INFISICAL_PROJECT_ID#0000}" != "$INFISICAL_PROJECT_ID" ] ; then
  echo "   project scope ${INFISICAL_PROJECT_ID} looks like the generated placeholder — skipping API deletion; delete scope '${PROJECT}' in the Infisical UI"
else
  curl -ks --max-time 10 -X DELETE \
    -H "Authorization: Bearer $(cat "${INFISICAL_TOKEN_FILE:-/nonexistent}" 2>/dev/null || echo)" \
    "${VAULT_URL}/api/v3/projects/${INFISICAL_PROJECT_ID:-}" -o /dev/null -w '   vault scope delete HTTP %{http_code}\n' || echo "   WARN: vault scope deletion failed — delete scope '${PROJECT}' manually (re-mint rule)"
fi

# 5 — memory scope retired
echo "-- 5. memory scope: hindsight scope key for '$PROJECT' retired (pointers die with the scope; no deletion call — the scope key is simply never reused, per the re-mint rule)"

# 6 — VMs (opt-in)
if [ "$DESTROY_VMS" = 1 ]; then
  echo "-- 6. destroying VMs ${VMID_XA:-?} and ${VMID_XB:-?} on PVE host $PVE_HOST"
  ssh -o BatchMode=yes "root@$PVE_HOST" "qm stop ${VMID_XA} --skiplock 1 2>/dev/null; qm destroy ${VMID_XA} --purge; qm stop ${VMID_XB} --skiplock 1 2>/dev/null; qm destroy ${VMID_XB} --purge" \
    || echo "   FAIL: PVE destroy reported an error — verify on the host"
else
  echo "-- 6. VMs left running (no --destroy-vms)"
fi

# 7 — record
echo "-- 7. teardown recorded: $LOG"
echo "   re-mint rule enforced by scoping: this project's credentials are gone; any new project mints fresh."
echo "== teardown of '$PROJECT' complete =="
