#!/usr/bin/env bash
# =============================================================================
# shared/registry — refit of the S1-era TLS + basic-auth registry stack onto
# the shared-role shape (ADR-0004 D-deploy-roles). FINAL-era state directly:
# no milestone switching, no milestone prereqs, safe to re-run.
# =============================================================================
# What it deploys (on the registry VM only):
#   - registry:2 behind TLS (internal-CA leaf) + bcrypt htpasswd basic auth,
#     delete ENABLED (retention tooling depends on it), LAN-only UFW on :5000
#   - retention/GC: keep-last-N per repo (weekly cron on the VM) +
#     registry garbage-collect; disk alert threshold checked in the smoke
#   - credentials + TLS material sourced VAULT-FIRST from self-hosted
#     Infisical (D-secret-vault); mint/staged fallbacks emit an explicit
#     warning
#   - ADR-0004 §4 smoke suite: TLS login 200 · auth-negative 401 ·
#     push/pull/delete round-trip · plain HTTP 400. Exits non-zero on the
#     FIRST failed assertion.
#
# Usage:  bash deploy-v2/shared/registry/install.sh [--check-only] [--no-gc]
#
# Configuration (hosts.env auto-loaded; env overrides win):
#   VM_REGISTRY / VM_REGISTRY_NAME  registry VM (RFC 5737 example 192.0.2.13)
#   REGISTRY_PORT                   default 5000 (hosts.env PORT_REGISTRY)
#   REGISTRY_GC_KEEP_LAST           default 3 (hosts.env)
#   REGISTRY_DISK_ALERT_PCT         default 80 (hosts.env)
#   SSH_USER                        ssh user on the VM
#
# Vault mechanism (same as shared/hindsight — Infisical HTTP API with a
# service token; INFISICAL_URL / INFISICAL_PROJECT_ID /
# INFISICAL_SERVICE_TOKEN in the environment, K1_INSECURE_TLS=1 for the
# vault's internal-CA TLS). Secrets read:
#   REGISTRY_USER       basic-auth username (e.g. ea)
#   REGISTRY_PASS       basic-auth password
#   REGISTRY_TLS_CERT   leaf certificate, PEM (single-line \n-escaped)
#   REGISTRY_TLS_KEY    leaf private key, PEM
#   REGISTRY_CA_CERT    internal CA cert, PEM (also written to the
#                       workstation /etc/docker/certs.d trust dir)
# PEM values in Infisical may be stored with literal "\n" escapes or real
# newlines; both are unescaped on read.
#
# Fallbacks (each with an explicit warning):
#   - no service token → staged gitignored deploy-v2/shared/registry/.env
#     (0600; REGISTRY_USER/REGISTRY_PASS) — first-bring-up only, vault is
#     the source of truth per ADR-0004.
#   - no TLS material in the vault → mint an internal CA + leaf ON the
#     registry VM with openssl (bootstrap exception, S1-era mechanism,
#     warned). Preferred path: mint once, store in Infisical, re-run —
#     the script is idempotent and vault material then wins.
#
# Rollback: compose down on the VM; ./data holds estate images — never
# deleted by this script.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_V2="$(cd "$SCRIPT_DIR/../.." && pwd)"
EVIDENCE="$SCRIPT_DIR/evidence"
mkdir -p "$EVIDENCE"
LOG="$EVIDENCE/install-$(date -u +%Y%m%dT%H%M%SZ).log"

CHECK_ONLY=0; NO_GC=0
for arg in "$@"; do
  case "$arg" in
    --check-only) CHECK_ONLY=1 ;;
    --no-gc) NO_GC=1 ;;
    -h|--help) sed 's/^# \{0,1\}//' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 64 ;;
  esac
done

# ---------------------------------------------------------------- hosts.env
if   [ -f "$DEPLOY_V2/hosts.env" ];     then set -a; . "$DEPLOY_V2/hosts.env"; set +a
elif [ -f "$DEPLOY_V2/m0/hosts.env" ]; then set -a; . "$DEPLOY_V2/m0/hosts.env"; set +a
else
  warn_hosts() { echo "WARN: no hosts.env found (deploy-v2/hosts.env or deploy-v2/m0/hosts.env) — falling back to env/RFC 5737 defaults" >&2; }
  warn_hosts
fi

VM_REGISTRY="${VM_REGISTRY:-192.0.2.13}"            # RFC 5737 placeholder
VM_REGISTRY_NAME="${VM_REGISTRY_NAME:-vm-registry}"
SSH_USER="${SSH_USER:-}"
REGISTRY_VM="${SSH_USER:+$SSH_USER@}${VM_REGISTRY_NAME}"
REGISTRY_PORT="${REGISTRY_PORT:-${PORT_REGISTRY:-5000}}"
REGISTRY_HOSTPORT="$VM_REGISTRY:$REGISTRY_PORT"
REGISTRY_URL="https://$REGISTRY_HOSTPORT"
REGISTRY_GC_KEEP_LAST="${REGISTRY_GC_KEEP_LAST:-3}"
REGISTRY_DISK_ALERT_PCT="${REGISTRY_DISK_ALERT_PCT:-80}"
UFW_CIDR="${UFW_CIDR:-192.0.2.0/24}"                # deployment network (placeholder)

log()  { printf '[registry %s] %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$LOG"; }
ok()   { log "OK   - $*"; }
warn() { log "WARN - $*"; }
die()  { log "FAIL: $*"; exit 1; }

remote() {
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: remote($REGISTRY_VM): $*"; return 0; fi
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$REGISTRY_VM" "$*"
}

# ---------------------------------------------------------------- vault reads
vault_get() {  # KEY -> stdout (unescaped PEM supported)
  local key="$1" v
  [ -n "${INFISICAL_SERVICE_TOKEN:-${INFISICAL_TOKEN:-}}" ] && [ -n "${INFISICAL_URL:-}" ] || return 1
  local curlargs=(curl -fsS --max-time 10)
  [ "${K1_INSECURE_TLS:-0}" = "1" ] && curlargs+=(-k)
  [ -n "${INFISICAL_CACERT:-}" ] && curlargs+=(--cacert "$INFISICAL_CACERT")  # FIX-ADR0004-G12: verify internal CA instead of -k
  v="$("${curlargs[@]}" "$INFISICAL_URL/api/v3/secrets/raw/$key?environment=${INFISICAL_ENVIRONMENT:-prod}&workspaceId=${INFISICAL_PROJECT_ID:-}" \
        -H "Authorization: Bearer ${INFISICAL_SERVICE_TOKEN:-${INFISICAL_TOKEN:-}}" \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["secret"]["secretValue"])')" || return 1
  printf '%b\n' "$v"   # \n-escaped PEM -> real newlines
}

vault_or_env() {
  local var="$1" v
  if v="$(vault_get "$var")"; then
    printf -v "$var" '%s' "$v"; export "$var"
    return 0
  fi
  local envf="$SCRIPT_DIR/.env"
  if [ -z "${INFISICAL_SERVICE_TOKEN:-${INFISICAL_TOKEN:-}}" ] && [ -f "$envf" ]; then
    v="$(grep -E "^${var}=" "$envf" | head -1 | cut -d= -f2-)"
    if [ -n "$v" ]; then
      printf -v "$var" '%s' "$v"; export "$var"
      warn "STAGED-ENV FALLBACK: $var read from $envf, not Infisical — the vault is the source of truth (ADR-0004 D-secret-vault); stage it and re-run"
      return 0
    fi
  fi
  return 1
}

# ---------------------------------------------------------------- prereqs
prereqs() {
  log "prereqs"
  # basic-auth credentials: always required
  vault_or_env REGISTRY_USER || die "REGISTRY_USER unavailable: no Infisical service token (set INFISICAL_URL / INFISICAL_PROJECT_ID / INFISICAL_SERVICE_TOKEN) and no staged $SCRIPT_DIR/.env"
  vault_or_env REGISTRY_PASS || die "REGISTRY_PASS unavailable (same rule)"
  [ "$CHECK_ONLY" = "0" ] || return 0
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$REGISTRY_VM" "docker version >/dev/null" \
    || die "$REGISTRY_VM not reachable / docker down"
  ok "prereqs"
}

# ---------------------------------------------------------------- TLS material
# Vault-first: fetch leaf + CA PEMs; if absent, mint internal CA + leaf on
# the VM (S1-era mechanism, warned — bootstrap exception).
tls_material() {
  if vault_or_env REGISTRY_TLS_CERT && vault_or_env REGISTRY_TLS_KEY && vault_or_env REGISTRY_CA_CERT; then
    ok "TLS material: read from Infisical"
    return 0
  fi
  warn "TLS material not in the vault — MINTING an internal CA + leaf on $VM_REGISTRY_NAME (bootstrap exception; store in Infisical and re-run to converge)"
  [ "$CHECK_ONLY" = "1" ] && return 0
  remote 'set -e
    cd /opt/ea/deploy-v2/shared/registry
    if [ ! -s certs/ca.crt ]; then
      mkdir -p certs
      openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes \
        -keyout certs/ca.key -out certs/ca.crt \
        -subj "/CN=ea-internal-ca" >/dev/null 2>&1
      openssl req -newkey rsa:4096 -nodes -keyout certs/registry.key -out /tmp/reg.csr \
        -subj "/CN='"$VM_REGISTRY"'" >/dev/null 2>&1
      printf "subjectAltName=IP:'"$VM_REGISTRY"',DNS:'"$VM_REGISTRY_NAME"'\\nkeyUsage=digitalSignature,keyEncipherment\\nextendedKeyUsage=serverAuth\\n" > /tmp/reg.ext
      openssl x509 -req -in /tmp/reg.csr -CA certs/ca.crt -CAkey certs/ca.key -CAcreateserial \
        -out certs/registry.crt -days 365 -sha256 -extfile /tmp/reg.ext >/dev/null 2>&1
      rm -f /tmp/reg.csr /tmp/reg.ext
      chmod 600 certs/ca.key certs/registry.key; chmod 644 certs/ca.crt certs/registry.crt
      echo MINTED
    else echo KEPT; fi'
  # pull the minted material back so smoke + workstation trust use it
  REGISTRY_CA_CERT="$(ssh "$REGISTRY_VM" 'cat /opt/ea/deploy-v2/shared/registry/certs/ca.crt')"
  REGISTRY_TLS_CERT="$(ssh "$REGISTRY_VM" 'cat /opt/ea/deploy-v2/shared/registry/certs/registry.crt')"
  REGISTRY_TLS_KEY="$(ssh "$REGISTRY_VM" 'cat /opt/ea/deploy-v2/shared/registry/certs/registry.key')"
}

# ---------------------------------------------------------------- deploy
deploy() {
  log "deploying registry on $REGISTRY_VM (TLS + bcrypt auth, delete enabled, GC keep-last-$REGISTRY_GC_KEEP_LAST)"
  if [ "$CHECK_ONLY" = "1" ]; then
    log "check-only: would stage /opt/ea/deploy-v2/shared/registry/ (compose, certs, auth, retain cron)"
    return 0
  fi
  remote "sudo mkdir -p /opt/ea/deploy-v2/shared/registry/{certs,auth,data} && sudo chown -R \"\$(id -un):\$(id -gn)\" /opt/ea/deploy-v2/shared/registry"
  # ---- TLS material (vault PEMs, or minted on-VM above)
  if [ -n "${REGISTRY_TLS_CERT:-}" ] && [ -n "${REGISTRY_TLS_KEY:-}" ] && [ -n "${REGISTRY_CA_CERT:-}" ]; then
    printf '%s\n' "$REGISTRY_TLS_CERT" | ssh "$REGISTRY_VM" 'cat > /opt/ea/deploy-v2/shared/registry/certs/registry.crt'
    printf '%s\n' "$REGISTRY_TLS_KEY"  | ssh "$REGISTRY_VM" 'cat > /opt/ea/deploy-v2/shared/registry/certs/registry.key'
    printf '%s\n' "$REGISTRY_CA_CERT"  | ssh "$REGISTRY_VM" 'cat > /opt/ea/deploy-v2/shared/registry/certs/ca.crt'
    remote 'chmod 600 /opt/ea/deploy-v2/shared/registry/certs/registry.key
            chmod 644 /opt/ea/deploy-v2/shared/registry/certs/registry.crt /opt/ea/deploy-v2/shared/registry/certs/ca.crt'
  fi
  # ---- htpasswd (bcrypt — the ONLY hash registry:2's htpasswd auth accepts)
  local hash
  if remote "command -v htpasswd >/dev/null" 2>/dev/null; then
    hash="$(remote "htpasswd -Bbn '$REGISTRY_USER' '$REGISTRY_PASS'")"
  else
    hash="$(docker run --rm httpd:alpine htpasswd -Bbn "$REGISTRY_USER" "$REGISTRY_PASS")"
  fi
  printf '%s\n' "$hash" | ssh "$REGISTRY_VM" 'cat > /opt/ea/deploy-v2/shared/registry/auth/htpasswd'
  remote 'chmod 600 /opt/ea/deploy-v2/shared/registry/auth/htpasswd'
  # ---- compose
  ssh "$REGISTRY_VM" "cat > /opt/ea/deploy-v2/shared/registry/compose.yaml" <<'YAML'
name: ea-registry
services:
  registry:
    container_name: ea-registry
    image: registry:2
    restart: unless-stopped
    environment:
      REGISTRY_HTTP_TLS_CERTIFICATE: /certs/registry.crt
      REGISTRY_HTTP_TLS_KEY: /certs/registry.key
      REGISTRY_AUTH: htpasswd
      REGISTRY_AUTH_HTPASSWD_REALM: ea-registry
      REGISTRY_AUTH_HTPASSWD_PATH: /auth/htpasswd
      REGISTRY_STORAGE_DELETE_ENABLED: "true"        # retention requires delete
      REGISTRY_STORAGE_FILESYSTEM_ROOTDIRECTORY: /data
    ports:
      - "5000:5000"   # TLS + basic auth only; plain HTTP is refused (400)
    volumes:
      - ./data:/data:rw        # estate images (2.2G in the live registry — never wiped)
      - ./certs:/certs:ro      # internal-CA leaf (0600 key on host)
      - ./auth:/auth:ro        # bcrypt htpasswd (from the vault read)
    healthcheck:
      # GET /v2/ returns 401 unauthenticated BY DESIGN (basic auth) — the
      # probe asserts that 401 arrives: endpoint up, TLS + auth chain alive
      # (curl /v2/ with the auth pair would need the password inside the
      # compose env, which the no-secrets-in-compose rule forbids).
      # registry:2 is alpine/busybox — wget is present, curl is not.
      # FIX-ADR0004-G22: the port is TLS-only (plain HTTP -> 400, see smoke S4),
      # so probe https; cert check skipped because the leaf SAN is the LAN IP.
      test: ["CMD-SHELL", "wget -S -T 5 --no-check-certificate -O /dev/null https://127.0.0.1:5000/v2/ 2>&1 | grep -q '401 Unauthorized'"]
      interval: 15s
      timeout: 10s
      retries: 5
YAML
  remote "cd /opt/ea/deploy-v2/shared/registry && docker compose up -d"
  local i
  for i in $(seq 1 30); do
    remote "curl -sk -o /dev/null $REGISTRY_URL/v2/ -u '$REGISTRY_USER:$REGISTRY_PASS'" 2>/dev/null && break
    sleep 2
    [ "$i" = 30 ] && die "registry TLS endpoint never came up"
  done
  ok "registry up: $REGISTRY_URL"
}

# ---------------------------------------------------------------- retention/GC
# keep-last-N per repo (manifest DELETE requires REGISTRY_STORAGE_DELETE_ENABLED)
# + registry garbage-collect. Staged on the VM and cron'd weekly; the local
# runner runs it once now unless --no-gc.
stage_gc() {
  [ "$CHECK_ONLY" = "1" ] && { log "check-only: would stage registry-retain.sh + weekly cron"; return 0; }
  ssh "$REGISTRY_VM" "cat > /opt/ea/deploy-v2/shared/registry/registry-retain.sh" <<SCRIPT
#!/usr/bin/env bash
# registry-retain — keep-last-N manifests per repo, then garbage-collect.
# Staged by shared/registry/install.sh; runs weekly via cron.
# FIX-ADR0004-G16: HOST is the registry IP (leaf SAN), not localhost. Uses the same
# basic-auth pair from the vault read (baked at staging, 0600 file).
set -euo pipefail
KEEP=\${REGISTRY_GC_KEEP_LAST:-$REGISTRY_GC_KEEP_LAST}
USER="$REGISTRY_USER"; PASS="$REGISTRY_PASS"
HOST="https://$REGISTRY_HOSTPORT"; CA="--cacert /opt/ea/deploy-v2/shared/registry/certs/ca.crt"
for repo in \$(curl -s \$CA -u "\$USER:\$PASS" "\$HOST/v2/_catalog" | python3 -c 'import json,sys; print(*json.load(sys.stdin).get("repositories",[]),sep="\n")'); do
  tags=\$(curl -s \$CA -u "\$USER:\$PASS" "\$HOST/v2/\$repo/tags/list" \
        | python3 -c 'import json,sys; t=json.load(sys.stdin).get("tags") or []; [print(x) for x in t[:-KEEP]] if KEEP>=0 else None' 2>/dev/null || true)
  for tag in \$tags; do
    digest=\$(curl -s \$CA -u "\$USER:\$PASS" -I -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' \
             "\$HOST/v2/\$repo/manifests/\$tag" | tr -d '\r' | awk -F': ' 'tolower(\$1)=="docker-content-digest" {print \$2}')
    [ -n "\$digest" ] && curl -s \$CA -u "\$USER:\$PASS" -X DELETE "\$HOST/v2/\$repo/manifests/\$digest" >/dev/null \
      && echo "retained-\$KEEP: deleted \$repo:\$tag" || true
  done
done
docker exec ea-registry registry garbage-collect /etc/docker/registry/config.yml >/dev/null 2>&1 || true
echo "registry GC done \$(date -u)"
SCRIPT
  remote "chmod 700 /opt/ea/deploy-v2/shared/registry/registry-retain.sh"
  # cron: weekly GC pass (FIFO-safe idempotent staging)
  remote "crontab -l 2>/dev/null | grep -qF 'registry-retain.sh' || (crontab -l 2>/dev/null; echo '17 4 * * 0 /opt/ea/deploy-v2/shared/registry/registry-retain.sh >> /opt/ea/deploy-v2/shared/registry/gc.log 2>&1') | crontab -"
  # disk alert threshold: check now, log only (alerting infra is estate-level)
  remote "df --output=pcent /opt/ea/deploy-v2/shared/registry/data | tail -1 | tr -dc 0-9" > /dev/null
  if [ "$(remote "df --output=pcent / | tail -1 | tr -dc 0-9")" -ge "$REGISTRY_DISK_ALERT_PCT" ]; then
    warn "registry VM disk >= ${REGISTRY_DISK_ALERT_PCT}% (REGISTRY_DISK_ALERT_PCT) — run GC / expand the volume"
  fi
  if [ "$NO_GC" != "1" ]; then
    log "running one retention/GC pass now (--no-gc skips)"
    remote "/opt/ea/deploy-v2/shared/registry/registry-retain.sh" | tail -5 || warn "GC pass reported errors — check gc.log"
  fi
  ok "retention/GC staged (keep-last-$REGISTRY_GC_KEEP_LAST, weekly cron)"
}

# ---------------------------------------------------------------- firewall
open_firewall() {
  # LAN-only: :5000 reachable from the deployment network ONLY; SSH baseline untouched
  if [ "$CHECK_ONLY" = "1" ]; then log "check-only: would open UFW $REGISTRY_PORT from $UFW_CIDR only"; return 0; fi
  remote "sudo -n ufw status | grep -q 'Status: active'" \
    || { log "UFW not active on $REGISTRY_VM — skipped (LAN-only policy unenforced; record in evidence)"; return 0; }
  remote "sudo -n ufw allow from $UFW_CIDR to any port $REGISTRY_PORT proto tcp" || die "ufw rule failed on $REGISTRY_VM"
  ok "UFW: $REGISTRY_PORT open on $REGISTRY_VM from $UFW_CIDR only"
}

# ---------------------------------------------------------------- workstation trust
trust_workstation() {
  # docker on the workstation (push/pull + executors) must trust the internal CA
  [ "$CHECK_ONLY" = "1" ] && { log "check-only: would install the CA into /etc/docker/certs.d/$REGISTRY_HOSTPORT"; return 0; }
  if [ -n "${REGISTRY_CA_CERT:-}" ]; then
    local dir="/etc/docker/certs.d/$REGISTRY_HOSTPORT"
    sudo mkdir -p "$dir"
    printf '%s\n' "$REGISTRY_CA_CERT" | sudo tee "$dir/ca.crt" >/dev/null
    chmod 644 "$dir/ca.crt"
    ok "workstation CA trust installed: $dir/ca.crt"
    warn "docker daemon may need a restart to pick up the CA (systemd: sudo systemctl restart docker)"
  else
    log "no CA material available for workstation trust — push/pull smoke will fail until it is installed"
  fi
}

# ---------------------------------------------------------------- smoke suite
# ADR-0004 §4: TLS login 200 · auth-negative 401 · push/pull/delete
# round-trip · plain HTTP 400. Exits non-zero on the FIRST failed assertion.
smoke() {
  log "smoke suite -> $EVIDENCE/"
  [ "$CHECK_ONLY" = "1" ] && { log "check-only: smoke suite skipped"; return 0; }
  local out="$EVIDENCE/smoke-$(date -u +%Y%m%dT%H%M%SZ).txt"
  echo "# registry smoke — $(date -u) · ADR-0004 §4 suite (no secret values recorded)" > "$out"
  fail_assert() { echo "$1 : FAIL" | tee -a "$out"; die "smoke: $1"; }
  pass_assert() { echo "$1 : PASS" | tee -a "$out"; ok "$1"; }
  local cacert="/tmp/ea-registry-ca.$$.crt" code img digest r
  printf '%s\n' "$REGISTRY_CA_CERT" > "$cacert"
  trap "rm -f '$cacert'" EXIT   # FIX-ADR0004-G20: expand now; local var is unbound at EXIT under set -u
  # S1 — TLS login 200 (auth-positive over TLS)
  code="$(curl -s -o /dev/null -w '%{http_code}' --cacert "$cacert" -u "$REGISTRY_USER:$REGISTRY_PASS" "$REGISTRY_URL/v2/")"
  [ "$code" = "200" ] && pass_assert "S1 TLS login 200" || fail_assert "S1 TLS login 200 (got $code)"
  # S2 — auth-negative 401 (no credentials)
  code="$(curl -s -o /dev/null -w '%{http_code}' --cacert "$cacert" "$REGISTRY_URL/v2/")"
  [ "$code" = "401" ] && pass_assert "S2 auth-negative 401" || fail_assert "S2 auth-negative 401 (got $code)"
  # S3 — push/pull/delete round-trip with a tiny throwaway tag
  img="ea/smoke:$((RANDOM))"
  # FIX-ADR0004-G18: registry is basic-auth; push needs a docker login first
  printf '%s' "$REGISTRY_PASS" | docker login "$REGISTRY_HOSTPORT" -u "$REGISTRY_USER" --password-stdin >/dev/null 2>&1 \
    || fail_assert "S3 push/pull/delete round-trip (docker login)"
  # FIX-ADR0004-G21: unique content per run. Re-pushing busybox:1 reuses a
  # manifest digest a previous smoke run DELETEd -> registry:2 answers 404 for
  # the tag, so the suite was not re-runnable. A one-line label changes the digest.
  docker pull busybox:1 >/dev/null 2>&1 \
    && printf 'FROM busybox:1\nLABEL ea.smoke=%s\n' "${img#ea/smoke:}-$(date +%s)" \
       | docker build -q -t "$REGISTRY_HOSTPORT/$img" - >/dev/null 2>&1 \
    || fail_assert "S3 push/pull/delete round-trip (cannot prepare busybox:1)"
  docker push "$REGISTRY_HOSTPORT/$img" >/dev/null 2>&1 || fail_assert "S3 push/pull/delete round-trip (push)"
  # FIX-ADR0004-G19: with the containerd image store (Docker >= 29 default)
  # RepoDigests[0] is the upstream multi-arch INDEX digest, but push uploads
  # only the local platform manifest -> ask the registry for the pushed digest.
  digest="$(curl -sI --cacert "$cacert" -u "$REGISTRY_USER:$REGISTRY_PASS" \
             -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.docker.distribution.manifest.list.v2+json' \
             "$REGISTRY_URL/v2/ea/smoke/manifests/${img#ea/smoke:}" | tr -d '\r' | awk -F': ' 'tolower($1)=="docker-content-digest" {print $2}')"
  [ -n "$digest" ] || fail_assert "S3 push/pull/delete round-trip (no digest after push)"
  docker pull "$REGISTRY_HOSTPORT/$img@$digest" >/dev/null 2>&1 || fail_assert "S3 push/pull/delete round-trip (pull by digest)"
  code="$(curl -s -o /dev/null -w '%{http_code}' --cacert "$cacert" -u "$REGISTRY_USER:$REGISTRY_PASS" \
           -X DELETE "$REGISTRY_URL/v2/ea/smoke/manifests/$digest")"
  docker logout "$REGISTRY_HOSTPORT" >/dev/null 2>&1 || true
  [ "$code" = "202" ] && pass_assert "S3 push/pull/delete round-trip (digest $digest)" || fail_assert "S3 push/pull/delete round-trip (delete got $code)"
  # S4 — plain HTTP 400 (registry refuses non-TLS on a TLS-configured port)
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://$REGISTRY_HOSTPORT/v2/")"
  [ "$code" = "400" ] && pass_assert "S4 plain HTTP 400" || fail_assert "S4 plain HTTP 400 (got $code)"
  ok "smoke suite PASS ($out)"
}

# ---------------------------------------------------------------- main
main() {
  log "=== shared/registry install start (check-only=$CHECK_ONLY no-gc=$NO_GC) ==="
  prereqs
  tls_material
  deploy
  stage_gc
  open_firewall
  trust_workstation
  smoke
  log "=== shared/registry install complete ==="
}
main
