#!/usr/bin/env bash
# D-40 (gateway executor + priority): redeploy topic-bridge (vm-xb) and
# gateway+manager (vm-xa) after `ONLY="topic-bridge gateway manager" s2-images.sh`,
# and push the D-40 compose changes. Runs inside ea-ws. Never prints secrets.
set -euo pipefail
REPO=/root/Projects/AI/ephemeral-agents-v2; D="$REPO/deploy-v2"; cd "$REPO"
. "$D/m0/hosts.env"
EV="$D/m0/evidence/d40-deploy-$(date +%Y%m%d).log"
log(){ printf '[d40 %s] %s\n' "$(date -u +%H:%M:%SZ)" "$*" | tee -a "$EV"; }
P='sudo -u poc env XDG_RUNTIME_DIR=/run/user/$(id -u poc) podman'
TAG=1.0.0; REG=192.168.1.214:5000; TS=$(date +%Y%m%dT%H%M%S)

log "1/3 vm-xb ($VM_XB): retag topic-bridge, install m1 compose, recreate"
ssh "$VM_XB" "$P pull -q $REG/ea/topic-bridge:$TAG >/dev/null && $P tag $REG/ea/topic-bridge:$TAG docker.io/ea/topic-bridge:$TAG && ($P image exists localhost/ea/topic-bridge:$TAG && $P tag $REG/ea/topic-bridge:$TAG localhost/ea/topic-bridge:$TAG || true)"
ssh "$VM_XB" "cp -p /opt/ea/deploy-v2/m1/compose.yaml /opt/ea/deploy-v2/m1/compose.yaml.bak-d40-$TS"
scp -q "$D/m1/compose.yaml" "$VM_XB:/opt/ea/deploy-v2/m1/compose.yaml"
ssh "$VM_XB" "cd /opt/ea/deploy-v2/m1 && $P compose up -d --force-recreate topic-bridge" 2>&1 | tail -2 | tee -a "$EV"
ssh "$VM_XB" "$P image prune -f >/dev/null; df -h / | tail -1" | tee -a "$EV"

log "2/3 vm-xa ($VM_XA): load gateway+manager, install m5 compose, recreate"
docker save ea/gateway:$TAG ea/manager:$TAG | ssh "$VM_XA" "docker load -q" | tee -a "$EV"
ssh "$VM_XA" "cp -p /opt/ea/deploy-v2/m5/compose.yaml /opt/ea/deploy-v2/m5/compose.yaml.bak-d40-$TS"
scp -q "$D/m5/compose.yaml" "$VM_XA:/opt/ea/deploy-v2/m5/compose.yaml"
ssh "$VM_XA" "cd /opt/ea/deploy-v2/m5 && docker compose up -d --force-recreate gateway manager" 2>&1 | tail -2 | tee -a "$EV"
ssh "$VM_XA" "docker image prune -f >/dev/null" || true
sleep 10

log "3/3 checks"
ssh "$VM_XB" "$P logs --since 2m ea-m1-topic-bridge-1 2>&1 | grep -E 'concurrency cap|connected' | tail -2" | tee -a "$EV"
ssh "$VM_XA" "curl -sf http://127.0.0.1:8083/healthz; echo; docker exec ea-m5-manager printenv EA_ALLOWED_EXECUTORS" | tee -a "$EV"
log "done (backups: compose.yaml.bak-d40-$TS on both hosts)"
