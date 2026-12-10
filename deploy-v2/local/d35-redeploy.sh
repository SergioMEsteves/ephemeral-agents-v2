#!/usr/bin/env bash
# Estate D-35 redeploy: lifecycle+worker on vm-xb (podman), manager + cos on vm-xa (docker).
# Runs inside ea-ws after `ONLY="lifecycle+worker manager" s2-images.sh` (S2 gate PASS).
set -euo pipefail
REPO=/root/Projects/AI/ephemeral-agents-v2; D="$REPO/deploy-v2"; . "$D/m0/hosts.env"
P='sudo -u poc env XDG_RUNTIME_DIR=/run/user/$(id -u poc) podman'; TAG=1.0.0; REG=192.168.1.214:5000
EV="$D/m0/evidence/d35-redeploy-$(date +%Y%m%d).log"
log(){ printf '[d35 %s] %s\n' "$(date -u +%H:%M:%SZ)" "$*" | tee -a "$EV"; }

log "vm-xb: retag fresh lifecycle/worker from registry, recreate"
for i in lifecycle worker; do
  ssh "$VM_XB" "$P pull -q $REG/ea/$i:$TAG >/dev/null && $P tag $REG/ea/$i:$TAG docker.io/ea/$i:$TAG" && log "  $i retagged"
done
ssh "$VM_XB" "cd /opt/ea/deploy-v2/m2 && $P compose up -d --force-recreate lifecycle worker" 2>&1 | tail -3 | tee -a "$EV"

log "vm-xa: load manager, ship cos entrypoint (GIT_BASE=ADO), recreate manager + cos"
docker save ea/manager:$TAG | ssh "$VM_XA" "docker load -q" | tee -a "$EV"
GIT_BASE="https://dev.azure.com/pccarx/ditb-test/_git"
sed "s#https://github.com/arvisdev/#${GIT_BASE}/#g" "$REPO/version 2/cos-profile/cos-entrypoint.sh" > /tmp/cos-entrypoint.sh
grep -q "$GIT_BASE/llm-wiki" /tmp/cos-entrypoint.sh && log "  entrypoint wiki -> ADO"
scp -q /tmp/cos-entrypoint.sh "$VM_XA:/tmp/"
ssh "$VM_XA" "sudo cp -p /opt/ea/cos/profile/cos-entrypoint.sh /opt/ea/cos/profile/cos-entrypoint.sh.bak-d35 && sudo install -m 755 -o poc -g poc /tmp/cos-entrypoint.sh /opt/ea/cos/profile/cos-entrypoint.sh"
# the CoS wiki checkout lives in its state dir; drop it so it re-clones from ADO
ssh "$VM_XA" "docker exec ea-m5-cos sh -c 'rm -rf /work/llm-wiki'" || true
ssh "$VM_XA" "cd /opt/ea/deploy-v2/m5 && docker compose up -d --force-recreate manager && docker compose --profile cos up -d --force-recreate cos" 2>&1 | tail -3 | tee -a "$EV"
sleep 25
ssh "$VM_XB" "$P ps --format '{{.Names}} {{.Status}}'" | grep -E 'lifecycle|worker' | tee -a "$EV"
ssh "$VM_XA" "docker ps --format '{{.Names}} {{.Status}}'" | grep ea-m5 | tee -a "$EV"
ssh "$VM_XA" "docker logs --since 2m ea-m5-cos 2>&1 | grep -E 'self-report|wiki-degrade|READY' | tail -4" | tee -a "$EV"
ssh "$VM_XA" "docker exec ea-m5-cos git -C /work/llm-wiki remote get-url origin" | tee -a "$EV"
ssh "$VM_XA" "docker logs --since 2m ea-m5-manager 2>&1 | tail -5" | tee -a "$EV"
