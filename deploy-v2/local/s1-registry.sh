#!/usr/bin/env bash
# S1 Registry — operator script for estate ditb-v1 (run inside the ea-ws workstation container).
# Follows RUNBOOK-V2-BUILD S1 + security-buildstart/README §1 + the WORKING-STATE 2026-11-13 S1 record:
#   registry v3 (TLS via internal CA, bcrypt htpasswd, delete enabled), CA distributed to every VM,
#   docker login from consumers, weekly GC + 80% disk alert. Secrets are generated, never printed.
# Guard (decision-log "Live-registry incident" rule): target hostname must match and data dir must be empty
# on first apply.
set -euo pipefail
REPO=/root/Projects/AI/ephemeral-agents-v2
. "$REPO/deploy-v2/m0/hosts.env"
R="$VM_REGISTRY"; PORT="${PORT_REGISTRY:-5000}"; RH="$R:$PORT"
EXPECT_HOST="$VM_REGISTRY_NAME"
IMAGE="registry:3.1.2@sha256:82f6ff4a7f982960c8aa51617fea3aabc485df6e55cce80d22deb1de36f1bc3c"
ENVF="$REPO/deploy-v2/.env.registry"
CAD=/root/secrets/ea-registry-ca
EVD="$REPO/deploy-v2/m0/evidence"; EV="$EVD/s1-registry-gate-ditb-v1-$(date +%Y%m%d).txt"
CONSUMERS=("$VM_XA" "$VM_XB" "$VM_HINDSIGHT" "$VM_REGISTRY")
log(){ printf '[s1 %s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die(){ log "FAIL: $*"; exit 1; }

# --- 0. guard -------------------------------------------------------------------
h="$(ssh "$R" hostnamectl --static)"; [ "$h" = "$EXPECT_HOST" ] || die "target hostname '$h' != '$EXPECT_HOST'"
if ssh "$R" "sudo test -d /opt/ea/registry/data && sudo find /opt/ea/registry/data -mindepth 1 -print -quit | grep -q ."; then
  ssh "$R" "docker ps --format '{{.Names}}' | grep -qx ea-registry-registry-1" \
    || die "/opt/ea/registry/data is non-empty but no ea registry is running — refusing (incident rule)"
  log "existing ea registry with data — idempotent re-apply (data dir preserved)"
fi
log "guard OK: $h, registry dir safe"

# --- 1. credentials (gitignored 0600; never echoed) ------------------------------
git -C "$REPO" check-ignore -q deploy-v2/.env.registry || die ".env.registry not gitignored"
if ! grep -q '^REGISTRY_PASS=' "$ENVF" 2>/dev/null; then
  umask 077; { echo "REGISTRY_HOST=$RH"; echo "REGISTRY_USER=ea"; echo "REGISTRY_PASS=$(openssl rand -hex 24)"; } > "$ENVF"
  log "generated $ENVF (0600)"
fi
chmod 600 "$ENVF"
REGISTRY_USER="$(grep '^REGISTRY_USER=' "$ENVF" | cut -d= -f2)"
pass(){ grep '^REGISTRY_PASS=' "$ENVF" | cut -d= -f2 | tr -d '\n'; }

# --- 2. internal CA + leaf (CA key stays on the workstation) ---------------------
mkdir -p "$CAD"; chmod 700 "$CAD"
if [ ! -f "$CAD/ca.key" ]; then
  openssl req -x509 -newkey rsa:4096 -nodes -sha256 -days 3650 -subj "/CN=ea-ditb-v1-internal-ca" \
    -keyout "$CAD/ca.key" -out "$CAD/ca.crt" 2>/dev/null
  log "internal CA created ($CAD, 10y)"
fi
if [ ! -f "$CAD/registry.crt" ] || ! openssl x509 -in "$CAD/registry.crt" -noout -checkend 2592000 >/dev/null; then
  openssl req -newkey rsa:2048 -nodes -sha256 -subj "/CN=$R" -keyout "$CAD/registry.key" -out "$CAD/registry.csr" 2>/dev/null
  printf 'subjectAltName=IP:%s,DNS:%s\nextendedKeyUsage=serverAuth\nkeyUsage=digitalSignature,keyEncipherment\n' "$R" "$EXPECT_HOST" > "$CAD/leaf.ext"
  openssl x509 -req -in "$CAD/registry.csr" -CA "$CAD/ca.crt" -CAkey "$CAD/ca.key" -CAcreateserial \
    -days 365 -sha256 -extfile "$CAD/leaf.ext" -out "$CAD/registry.crt" 2>/dev/null
  log "leaf cert issued (IP SAN $R, 1y)"
fi
chmod 600 "$CAD"/*.key

# --- 3. htpasswd (bcrypt — registry v3 rejects apr1); password via stdin ---------
HTP="$(pass | docker run --rm -i httpd:2.4-alpine htpasswd -niB "$REGISTRY_USER" 2>/dev/null)"
case "$HTP" in "$REGISTRY_USER:\$2y\$"*) ;; *) die "htpasswd generation failed" ;; esac

# --- 4. stage + apply on the registry VM ----------------------------------------
ssh "$R" "sudo mkdir -p /opt/ea/registry/{data,certs,auth} && sudo chown -R poc:poc /opt/ea && chmod 700 /opt/ea/registry/certs /opt/ea/registry/auth"
sed -e "s|image: registry:2|image: \"$IMAGE\"|" "$REPO/deploy-v2/security-buildstart/registry/compose.tls.yaml" \
  | sed '1i name: ea-registry' | ssh "$R" "cat > /opt/ea/registry/compose.yaml"
scp -q "$CAD/registry.crt" "$CAD/registry.key" "$CAD/ca.crt" "$R:/opt/ea/registry/certs/"
printf '%s\n' "$HTP" | ssh "$R" "umask 077; cat > /opt/ea/registry/auth/htpasswd"
ssh "$R" "chmod 600 /opt/ea/registry/certs/registry.key /opt/ea/registry/auth/htpasswd; cd /opt/ea/registry && docker compose up -d --quiet-pull 2>&1 | tail -1"
for i in $(seq 1 30); do
  c="$(ssh "$R" "curl -s -o /dev/null -w '%{http_code}' --cacert /opt/ea/registry/certs/ca.crt https://$RH/v2/ 2>/dev/null || true")"
  [ "$c" = "401" ] && break; sleep 2; [ "$i" = 30 ] && die "registry not answering TLS on $RH (last=$c)"
done
log "registry up on https://$RH (401 unauthenticated, as expected)"

# --- 5. CA + docker login on every consumer VM -----------------------------------
for v in "${CONSUMERS[@]}"; do
  ssh "$v" "sudo mkdir -p /etc/docker/certs.d/$RH && sudo tee /etc/docker/certs.d/$RH/ca.crt >/dev/null" < "$CAD/ca.crt"
  pass | ssh "$v" "docker login -u $REGISTRY_USER --password-stdin $RH >/dev/null 2>&1" && log "login OK on $v" || die "docker login failed on $v"
done

# --- 6. GC weekly (Mon 03:00) + 80% disk alert ------------------------------------
ssh "$R" "sudo tee /etc/cron.d/ea-registry >/dev/null" <<CRON
# ea registry maintenance (S1): weekly GC + disk alert at ${REGISTRY_DISK_ALERT_PCT:-80}%
0 3 * * 1 root docker exec ea-registry-registry-1 registry garbage-collect --delete-untagged /etc/distribution/config.yml >> /var/log/ea-registry-gc.log 2>&1
*/30 * * * * root p=\$(df --output=pcent /opt/ea/registry/data | tail -1 | tr -dc 0-9); [ "\$p" -ge ${REGISTRY_DISK_ALERT_PCT:-80} ] && logger -t ea-registry "ALERT registry disk \$p% >= ${REGISTRY_DISK_ALERT_PCT:-80}%"
CRON
log "GC cron installed (dry-run checked in the gate after the first push; GC errors on an empty store)"

# --- 7. gate: push / pull / auth-negative / plain-HTTP ---------------------------
mkdir -p "$EVD"
T="$RH/ea/s1-test:1"
{
echo "S1 registry TLS gate — estate ditb-v1, $(date -u +%FT%TZ)"
echo "registry: $IMAGE on $EXPECT_HOST ($RH), TLS internal CA, bcrypt htpasswd, delete enabled"
ssh "$VM_XA" "docker pull -q alpine:3 >/dev/null && docker tag alpine:3 $T && docker push -q $T >/dev/null" \
  && d="$(ssh "$VM_XA" "docker inspect --format '{{index .RepoDigests 0}}' $T" | grep "$RH" || true)" \
  && echo "1) push from $VM_XA: PASS ($T ${d##*@})" || { echo "1) push from $VM_XA: FAIL"; }
ssh "$VM_XB" "docker rmi -f $T >/dev/null 2>&1; docker pull -q $T >/dev/null" \
  && echo "2) pull from $VM_XB: PASS" || echo "2) pull from $VM_XB: FAIL"
c="$(ssh "$VM_HINDSIGHT" "curl -s -o /dev/null -w '%{http_code}' --cacert /etc/docker/certs.d/$RH/ca.crt -u ea:wrong-password https://$RH/v2/_catalog")"
[ "$c" = 401 ] && echo "3) auth-negative from $VM_HINDSIGHT: PASS (401)" || echo "3) auth-negative from $VM_HINDSIGHT: FAIL ($c)"
c="$(ssh "$VM_HINDSIGHT" "curl -s -o /dev/null -w '%{http_code}' http://$RH/v2/")"
[ "$c" = 400 ] && echo "4) plain HTTP refused: PASS (400)" || echo "4) plain HTTP refused: FAIL ($c)"
ssh "$R" "docker exec ea-registry-registry-1 registry garbage-collect --dry-run /etc/distribution/config.yml >/dev/null 2>&1" \
  && echo "5) GC dry-run (non-empty store): PASS" || echo "5) GC dry-run: FAIL"
echo "CA distributed to /etc/docker/certs.d/$RH/ca.crt on ${CONSUMERS[*]}; docker login OK on all"
echo "GC: /etc/cron.d/ea-registry (Mon 03:00 garbage-collect --delete-untagged; disk alert ${REGISTRY_DISK_ALERT_PCT:-80}%)"
} | tee "$EV"
grep -q FAIL "$EV" && die "S1 gate has failures (see $EV)"
log "S1 gate: all checks PASS"
