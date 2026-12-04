#!/usr/bin/env bash
# D-29 remediation (owner-approved 2026-12-04): rebuild all 9 images on current Debian
# security updates, redeploy to vm-xb/vm-xa/hindsight, pre-check with the M5 §6 trivy
# commands, then re-run M5 from §4 (TP regression rule: rebuild => §4 re-run).
# Runs inside ea-ws. Never prints secrets.
set -euo pipefail
REPO=/root/Projects/AI/ephemeral-agents-v2; D="$REPO/deploy-v2"; cd "$REPO"
. "$D/m0/hosts.env"
EV="$D/m0/evidence/m5-d29-rebuild-$(date +%Y%m%d).log"
log(){ printf '[d29 %s] %s\n' "$(date -u +%H:%M:%SZ)" "$*" | tee -a "$EV"; }
P='sudo -u poc env XDG_RUNTIME_DIR=/run/user/$(id -u poc) podman'
TAG=1.0.0
REG=192.168.1.214:5000
START=$(( $(date -u +%s) - 120 ))

if [ "${D29_FROM:-1}" -le 1 ]; then
log "1/5 build all 9 (no-cache, --pull) + push to registry + S2 digest gate"
NO_CACHE=1 ENGINE=podman bash "$D/local/s2-images.sh" 2>&1 | tee -a "$EV"
else log "D29_FROM=${D29_FROM} — skipping 1/5 (S2 gate already PASS this rebuild)"; fi

if [ "${D29_FROM:-1}" -le 3 ]; then
log "2/5 redeploy vm-xb ($VM_XB): load 6 images, retag localhost/ aliases, recreate services"
for i in topic-bridge lifecycle worker executor-stub hermes-ephemeral claude-coder; do
  # S2's digest gate already pulled the fresh image from the registry onto vm-xb: retag it
  # (no 4 GB re-transfer — vm-xb disk is 30 G); fall back to docker save|load otherwise.
  if ssh "$VM_XB" "$P image exists $REG/ea/$i:$TAG && [ \$($P image inspect --format '{{.Created}}' $REG/ea/$i:$TAG | cut -c1-10) = $(date -u +%F) ]"; then
    ssh "$VM_XB" "$P tag $REG/ea/$i:$TAG docker.io/ea/$i:$TAG" && log "  retag $REG/ea/$i -> docker.io/ea/$i"
  else
    docker save ea/$i:$TAG | ssh "$VM_XB" "$P load -q" | tee -a "$EV"
  fi
  ssh "$VM_XB" "$P image exists localhost/ea/$i:$TAG && $P tag docker.io/ea/$i:$TAG localhost/ea/$i:$TAG || true"
done
ssh "$VM_XB" "$P image prune -f >/dev/null; df -h / | tail -1" | tee -a "$EV"   # drop superseded untagged layers
ssh "$VM_XB" "cd /opt/ea/deploy-v2/m1 && $P compose up -d --force-recreate topic-bridge" 2>&1 | tail -2 | tee -a "$EV"
ssh "$VM_XB" "cd /opt/ea/deploy-v2/m2 && $P compose up -d --force-recreate lifecycle worker" 2>&1 | tail -3 | tee -a "$EV"

log "3/5 redeploy vm-xa ($VM_XA) gateway+manager and hindsight ($VM_HINDSIGHT) api"
docker save ea/gateway:$TAG ea/manager:$TAG | ssh "$VM_XA" "docker load -q" | tee -a "$EV"
ssh "$VM_XA" "cd /opt/ea/deploy-v2/m5 && docker compose up -d --force-recreate gateway manager" 2>&1 | tail -2 | tee -a "$EV"
docker save ea/hindsight-api:$TAG | ssh "$VM_HINDSIGHT" "docker load -q" | tee -a "$EV"
ssh "$VM_HINDSIGHT" "cd /opt/ea/deploy-v2/m4/hindsight && docker compose up -d --force-recreate hindsight-api" 2>&1 | tail -2 | tee -a "$EV"
sleep 20
else log "D29_FROM=${D29_FROM} — skipping 2-3/5 (already redeployed)"; fi

log "4/5 running-image check (image each container runs was built by THIS rebuild)"
# Image IDs differ across engines (Docker Desktop containerd = manifest digest, podman = config
# digest), so compare each running image's Created timestamp (nanosecond, set at build) with the
# image just built in ea-ws. $2 must end in the image name. (Earlier "Created >= script start"
# check was wrong on resume: the build ran in a previous invocation.)
bad=0
ep(){ date -u -d "$(echo "$1" | sed -E 's/ \+0000 UTC$/Z/; s/ /T/')" +%s.%N 2>/dev/null || echo 0; }
chk(){ local img want got; img="${2##*/}"; img="${img#ea-m1-}"; img="${img#ea-m2-}"; img="${img#ea-m5-}"; img="${img#ea-}"; img="${img%-1}"
  want="$(ep "$(docker image inspect --format '{{.Created}}' ea/$img:$TAG)")"; got="$(ep "$3")"
  if [ "$want" = "$got" ] && [ "$got" != 0 ]; then log "  OK  $1 $2 = fresh ea/$img ($3)"; else log "  BAD $1 $2 runs build $3, fresh ea/$img is $want"; bad=1; fi; }
for n in ea-m1-topic-bridge-1 ea-m2-lifecycle-1 ea-m2-worker-1; do
  chk vm-xb $n "$(ssh "$VM_XB" "$P image inspect --format '{{.Created}}' \$($P inspect --format '{{.Image}}' $n)")"; done
for i in executor-stub hermes-ephemeral claude-coder; do
  for n in docker.io localhost; do
    c="$(ssh "$VM_XB" "$P image inspect --format '{{.Created}}' $n/ea/$i:$TAG 2>/dev/null" || true)"
    [ -n "$c" ] && chk "vm-xb" "$n/ea/$i" "$c"
  done; done
for i in gateway manager; do chk vm-xa ea-m5-$i "$(ssh "$VM_XA" "docker image inspect --format '{{.Created}}' \$(docker inspect --format '{{.Image}}' ea-m5-$i)")"; done
chk hindsight ea-hindsight-api "$(ssh "$VM_HINDSIGHT" "docker image inspect --format '{{.Created}}' \$(docker inspect --format '{{.Image}}' ea-hindsight-api)")"
ssh "$VM_XB" "$P ps --format '{{.Names}} {{.Status}}'" | grep -E 'topic-bridge|lifecycle|worker' | tee -a "$EV"
ssh "$VM_XA" "docker ps --format '{{.Names}} {{.Status}}'" | grep ea-m5 | tee -a "$EV"
ssh "$VM_HINDSIGHT" "docker ps --format '{{.Names}} {{.Status}}'" | grep hindsight | tee -a "$EV"
[ "$bad" = 0 ] || { log "FAIL: deployed image mismatch — stopping before M5"; exit 1; }

log "5/5 trivy pre-check (same flags as M5 §6) — fail fast before the 15-min E2E"
tf=0
for i in topic-bridge lifecycle worker executor-stub hermes-ephemeral claude-coder hindsight-api gateway manager; do
  E=""; [ $i = claude-coder ] && E="--skip-dirs /usr/local/lib/node_modules"
  if [ $i = hermes-ephemeral ]; then
    trivy image -q --scanners vuln,secret --severity HIGH,CRITICAL --ignore-unfixed --skip-dirs /root/.hermes/hermes-agent \
      --skip-files '/root/.hermes/installs/**/agent/redact_secret_sources.py' --format json ea/$i:$TAG > /tmp/d29-he.json 2>/dev/null || true
    r="$(python3 -c "import json; d=json.load(open('/tmp/d29-he.json')); R=d.get('Results',[]); print(sum(len(x.get('Vulnerabilities') or []) for x in R if x.get('Class')!='lang-pkgs'), sum(len(x.get('Secrets') or []) for x in R))")"
    [ "$r" = "0 0" ] && log "  clean ea/$i (lang-pkgs residual accepted)" || { log "  FINDINGS ea/$i (os-vulns secrets) = $r"; tf=1; }
  else
    trivy image -q --exit-code 1 --scanners vuln,secret --severity HIGH,CRITICAL --ignore-unfixed $E ea/$i:$TAG > /tmp/d29-$i.txt 2>&1 \
      && log "  clean ea/$i" || { log "  FINDINGS ea/$i"; grep -E '│ [a-z0-9.+-]+ +│ CVE' /tmp/d29-$i.txt | head -5 | tee -a "$EV"; tf=1; }
  fi
done
[ "$tf" = 0 ] || { log "FAIL: trivy pre-check still has findings — STOP (one-fix rule)"; exit 1; }

log "M5 re-run from §4 (run3)"
cp "$D/m3/evidence/m3-tests.txt" /tmp/m3-tests.pre-m5-run3.bak 2>/dev/null || true
set +e
AGENT_LIST_READ_TOKEN="$(cat /root/secrets/ea-wiki-read.token)" ASSUME_YES=1 M5_FROM=4 E2E_TIMEOUT_S=1200 \
  bash "$D/m5/install.sh" > "$D/m0/evidence/s6-m5-podman-20261204-run3.log" 2>&1
rc=$?
echo "exit=$rc" >> "$D/m0/evidence/s6-m5-podman-20261204-run3.log"
log "M5 run3 exit=$rc"
exit $rc
