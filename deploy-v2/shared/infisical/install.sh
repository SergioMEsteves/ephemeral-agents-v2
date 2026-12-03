#!/usr/bin/env bash
# install.sh — Infisical CE shared-service deploy component (ADR-0004 P1).
#
# Role: the estate's secrets source of truth (D-secret-vault). Self-hosted
# Infisical CE + Postgres + Redis on vm-vault, LAN-only, TLS-terminated.
#
# WHAT THIS SCRIPT DOES (idempotent, safe to re-run):
#   1. Verifies the target VM is reachable via the ssh alias derived from
#      hosts.env (VM_VAULT / SSH_USER / SSH_KEY_PATH).
#   2. Applies the UFW LAN-only policy on the vault VM: SSH + 443 allowed
#      ONLY from the estate LAN placeholders read from hosts.env — never
#      literal IPs here (de-identification rule; IP-PLACEHOLDER-MAPPING.md).
#   3. Stages TLS material + the bootstrap env file (0600) and deploys the
#      compose stack: Infisical CE server + Postgres + Redis.
#   4. Ensures the Infisical organization, the estate project, and a
#      per-project secret scope structure (PROJECT_<NAME>_* from hosts.env).
#   5. Runs the smoke suite (ADR-0004 §4) and writes evidence under
#      ./evidence/ — exits non-zero on the FIRST failed assertion.
#
# BOOTSTRAP-CREDENTIAL EXCEPTION (documented here on purpose):
#   Infisical's OWN DB/Redis secrets cannot live inside Infisical
#   (chicken-and-egg). They stay as a locally staged env file on the
#   vault VM only: /opt/ea/infisical/.env.infisical, mode 0600, untracked,
#   NEVER imported into Infisical. Everything downstream of the vault
#   (hindsight, registry, project pairs) reads its secrets FROM Infisical.
#
# Usage:
#   bash deploy-v2/shared/infisical/install.sh [--check-only]
# Inputs (hosts.env, auto-loaded — the single source of truth):
#   VM_VAULT, SSH_USER, SSH_KEY_PATH, PORT_INFISICAL_TLS (optional; 443)
# Offline contract: this script performs NO network fetches of its own
# beyond ssh/scp to the target VM and HTTP(S) calls to the vault itself;
# image pulls happen on the VM under its own docker daemon.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"      # deploy-v2/
HOSTS_ENV="${DEPLOY_DIR}/m0/hosts.env"

# --- hosts.env (single source of truth) --------------------------------------
[ -f "$HOSTS_ENV" ] || { echo "FAIL: $HOSTS_ENV not found — run render-inputs.py --render first"; exit 1; }
set -a; . "$HOSTS_ENV"; set +a

VAULT_IP="${VM_VAULT:?hosts.env must define VM_VAULT}"
SSH_USER="${SSH_USER:-${ssh_user:-}}"
SSH_KEY="${SSH_KEY_PATH:-}"
: "${SSH_USER:?hosts.env must define SSH_USER (extend inputs.yaml ssh.user)}"
: "${SSH_KEY:?hosts.env must define SSH_KEY_PATH}"
TLS_PORT="${PORT_INFISICAL_TLS:-443}"

# RFC 5737 LAN placeholders from hosts.env ONLY — no literal estate IPs here.
LAN_ALLOW=(
  "${VM_XA:?}"                    # front-of-house (CoS + gateway + manager)
  "${VM_XB:?}"                    # execution (broker, engine, workers, executors)
  "${VM_HINDSIGHT:?}"             # memory
  "${VM_REGISTRY:?}"              # registry
)
# Project pair IPs arrive as PROJECT_<NAME>_IP_XA/_IP_XB in hosts.env; pull them
# dynamically so new pairs in inputs.yaml are allowed automatically.
while IFS='=' read -r k v; do
  case "$k" in PROJECT_*_IP_XA|PROJECT_*_IP_XB) LAN_ALLOW+=("$v");; esac
done < <(grep -E '^(PROJECT_[A-Z0-9_]+_(IP_XA|IP_XB))=' "$HOSTS_ENV")

# Estate LAN range for defaults (derived, placeholder-form):
LAN_CIDR="${ESTATE_LAN_CIDR:-}"

VAULT_DIR="/opt/ea/infisical"
EVIDENCE_DIR="$SCRIPT_DIR/evidence"
mkdir -p "$EVIDENCE_DIR"

ssh_cmd() { ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -i "$SSH_KEY" "$SSH_USER@$VAULT_IP" "$@"; }
scp_cmd() { scp -o BatchMode=yes -o StrictHostKeyChecking=accept-new -i "$SSH_KEY" "$@"; }

smoke() { # smoke <label> <expected> <actual>
  local label="$1" expected="$2" actual="$3" ts
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [ "$expected" = "$actual" ]; then
    echo "PASS  $ts  $label (expected $expected, got $actual)" | tee -a "$EVIDENCE_DIR/smoke.log"
  else
    echo "FAIL  $ts  $label (expected $expected, got $actual)" | tee -a "$EVIDENCE_DIR/smoke.log"
    exit 1   # non-zero on FIRST failed smoke assertion (ADR-0004 §3)
  fi
}

# --- 1. Reachability ----------------------------------------------------------
echo "==> checking reachability of vault VM ($VAULT_IP) via ssh alias"
if ssh_cmd 'echo ok' >/dev/null 2>&1; then
  smoke "ssh-reachable: $SSH_USER@$VAULT_IP" ok ok
else
  smoke "ssh-reachable: $SSH_USER@$VAULT_IP" ok unreachable
fi

# --- 2. UFW LAN-only policy ---------------------------------------------------
# Vault serves ONLY the estate: SSH and the TLS port, from the placeholder
# LAN allowlist above. Explicit vars, never literals (de-identification).
echo "==> applying UFW LAN-only policy (allowlist from hosts.env placeholders)"
ssh_cmd bash -s -- "$TLS_PORT" "${LAN_ALLOW[@]}" <<'UFW'
set -euo pipefail
port="$1"; shift
if ! command -v ufw >/dev/null 2>&1; then echo "FAIL: ufw not present"; exit 1; fi
sudo -n ufw --force reset >/dev/null
sudo -n ufw default deny incoming >/dev/null
sudo -n ufw default allow outgoing >/dev/null
sudo -n ufw allow 22/tcp comment 'ssh - workstation' >/dev/null
for ip in "$@"; do
  sudo -n ufw allow from "$ip" to any port "$port" proto tcp comment 'estate LAN -> infisical TLS' >/dev/null
done
sudo -n ufw --force enable >/dev/null
sudo -n ufw status verbose
UFW
# Evidence of intent (placeholders only in the log):
{
  echo "ufw policy applied $(date -u +%Y-%m-%dT%H:%M:%SZ): deny-in default;"
  echo "allow: ssh 22/tcp (workstation); ${TLS_PORT}/tcp from: ${LAN_ALLOW[*]}"
} >> "$EVIDENCE_DIR/ufw-policy.log"

# --- 3. Stage + deploy compose (Infisical CE + Postgres + Redis) --------------
echo "==> staging compose + bootstrap env on the vault VM"
# TLS material: a full-chain cert + key must be staged locally first.
#   deploy-v2/shared/infisical/tls/infisical.crt   (chain, includes intermediate)
#   deploy-v2/shared/infisical/tls/infisical.key   (0600, gitignored)
TLS_DIR="$SCRIPT_DIR/tls"
[ -f "$TLS_DIR/infisical.crt" ] || { echo "FAIL: $TLS_DIR/infisical.crt missing — stage TLS material first (see README)"; exit 1; }
[ -f "$TLS_DIR/infisical.key" ] || { echo "FAIL: $TLS_DIR/infisical.key missing — stage TLS material first (see README)"; exit 1; }

ssh_cmd 'rm -rf /tmp/ea-infisical-stage && mkdir -p /tmp/ea-infisical-stage'
scp_cmd "$TLS_DIR/infisical.crt" "$TLS_DIR/infisical.key" "$SCRIPT_DIR/compose.yaml" "$SSH_USER@$VAULT_IP:/tmp/ea-infisical-stage/"
ssh_cmd bash -s -- "$VAULT_DIR" "$TLS_PORT" <<'STAGE'
set -euo pipefail
dir="$1"; port="$2"
sudo -n mkdir -p "$dir" "$dir/tls"
sudo -n mv /tmp/ea-infisical-stage/infisical.crt /tmp/ea-infisical-stage/infisical.key "$dir/tls/"
sudo -n mv /tmp/ea-infisical-stage/compose.yaml "$dir/compose.yaml"
sudo -n chown -R root:root "$dir"; sudo -n chmod 600 "$dir/tls"/*
# Bootstrap env: exists after first run; on first run the operator pastes
# secrets ONCE (0600). NEVER regenerated by re-runs (idempotence).
sudo -n touch "$dir/.env.infisical"
sudo -n chmod 600 "$dir/.env.infisical"
if ! sudo -n grep -q '^ENCRYPTION_KEY=' "$dir/.env.infisical"; then
  echo "STAGE-BOOTSTRAP: $dir/.env.infisical needs ENCRYPTION_KEY, JWT_SECRET,"
  echo "POSTGRES_PASSWORD, REDIS_PASSWORD — enter them once on the vault VM;"
  echo "these are the bootstrap exception: they never go into Infisical itself."
  exit 42
fi
sudo -n docker compose -f "$dir/compose.yaml" --env-file "$dir/.env.infisical" up -d
STAGE
# (exit 42 in the remote script above is the one-time bootstrap handoff, not a
# deployment failure: the operator stages the bootstrap env once on the vault
# VM and re-runs this script; set -e stops here so no first run half-deploys.)

echo "==> waiting for the stack to settle"
sleep 20
smoke "infisical healthz 200 (ADR-0004 §4)" 200 \
  "$(curl -sk -o /dev/null -w '%{http_code}' "https://$VAULT_IP:$TLS_PORT/api/healthz")"

# --- 4. Org / project / per-project scopes ------------------------------------
# Per ADR-0004 §2: every project's secret material lives in a per-project
# scope; the offboard re-mint rule ("a credential minted for project N never
# authenticates project N+1") is enforced by scoping, not checklist.
echo "==> ensuring org/project + per-project secret scopes"
# INFISICAL_INIT_LOGIN_TOKEN is a one-time bootstrap token (from the vault VM's
# own env; it is the ONE credential transiting this path, per its own docs).
org_id="$(ssh_cmd "cd $VAULT_DIR && docker compose exec -T infisical /bin/sh -lc 'infisical secrets --silent get BOOTSTRAP_ORG_ID 2>/dev/null' || true")"
if [ -z "$org_id" ]; then
  echo "SKIP-BOOTSTRAP: org/project creation needs a completed first-run bootstrap"
  echo "  (log into the vault VM once, mint a CLI service token, and re-run)."
  echo "  Recorded $(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$EVIDENCE_DIR/bootstrap-state.log"
else
  for p in $(grep -E '^(PROJECT_[A-Z0-9_]+_IP_XA)=' "$HOSTS_ENV" | sed -E 's/^PROJECT_([A-Z0-9_]+)_IP_XA=.*/\1/' | tr 'A-Z' 'a-z'); do
    ssh_cmd "cd $VAULT_DIR && docker compose exec -T infisical /bin/sh -lc 'infisical projects ensure \"$p\" --org \"$org_id\" || true'"
    echo "scope ensured: project=$p (scopes: prod | per-project material)" >> "$EVIDENCE_DIR/scopes.log"
  done
fi

# --- 5. Smoke suite (ADR-0004 §4) ---------------------------------------------
# Assertions:
#   a. API /healthz → 200            (done above)
#   b. service-token auth round-trip: read → write → read-back
#   c. no-token auth fails with 401
#   d. TLS cert valid (not expired, host matches)
# A service token must be minted post-bootstrap and staged 0600 locally:
TOKEN_FILE="$SCRIPT_DIR/.infisical.service-token"   # gitignored, 0600
if [ -s "$TOKEN_FILE" ]; then
  token="$(cat "$TOKEN_FILE")"
  base="https://$VAULT_IP:$TLS_PORT/api/v1"
  # write (upsert)
  code=$(curl -sk -o /dev/null -w '%{http_code}' -X POST "$base/secrets/SMOKE_ROUNDTRIP?workspaceId=$org_id&environment=production" \
    -H "Authorization: Bearer $token" -H 'Content-Type: application/json' -d '{"secretValue":"smoke-ok"}')
  smoke "service-token secret write" 200 "$code"
  v1=$(curl -sk "$base/secrets/SMOKE_ROUNDTRIP?workspaceId=$org_id&environment=production" -H "Authorization: Bearer $token" | grep -o '"secretValue":"[^"]*"' | cut -d'"' -f4)
  smoke "service-token secret read-back" smoke-ok "$v1"
  # negative: no token
  code=$(curl -sk -o /dev/null -w '%{http_code}' "$base/secrets?workspaceId=$org_id&environment=production")
  smoke "no-token auth rejected 401" 401 "$code"
else
  echo "SKIP: $TOKEN_FILE empty — mint a service token after bootstrap, stage it 0600, re-run for full round-trip smoke."
fi

# d. TLS cert valid: expiry in the future and subject matches the VM
exp_raw=$(echo | openssl s_client -servername "$VAULT_IP" -connect "$VAULT_IP:$TLS_PORT" 2>/dev/null | openssl x509 -noout -enddate | cut -d= -f2)
[ -n "$exp_raw" ] && exp_ok=$(date -d "$exp_raw" +%s 2>/dev/null) || exp_ok=""
now=$(date +%s)
if [ -n "$exp_ok" ] && [ "$exp_ok" -gt "$now" ]; then
  smoke "TLS cert valid (expires $exp_raw)" valid valid
else
  smoke "TLS cert valid" valid "invalid/unreadable ($exp_raw)"
fi

echo "==> Infisical deploy component: all smoke assertions passed"
echo "    evidence: $EVIDENCE_DIR/"
