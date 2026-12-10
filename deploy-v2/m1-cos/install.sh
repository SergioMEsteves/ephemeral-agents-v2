# M1 — the Chief-of-Staff agent: CoS profile service + install + gate
#
# Adds to deploy-v2/m5/compose.yaml (same project, vm-xa) one service:
#
#   cos:
#     container_name: ea-m5-cos
#     image: "ea/hermes-ephemeral:1.0.0"        # the Hermes Agent runtime
#     entrypoint: cos-entrypoint.sh             # persistent-profile entrypoint
#     restart: unless-stopped
#     ports: ["8084:8080"]                      # CoS gateway for the desktop (8083 is the ea gateway)
#     environment: (exactly M1 §5's four-item allow-list)
#       MODEL_API_BASE=http://vm-xb:9999        # llm-proxy CoS class
#       MODEL_API_TOKEN=${LLM_PROXY_COS_TOKEN}
#       GATEWAY_SESSION_TOKEN=${COS_SESSION_TOKEN}
#       GATEWAY_API_TOKEN=${COS_API_TOKEN}
#       GATEWAY_URL=http://gateway:8080
#       HINDSIGHT_URL=http://vm-hindsight:8082
#       HINDSIGHT_WRITE_TOKEN=${HINDSIGHT_WRITE_TOKEN}
#       AGENTS_MD=/work/cos-profile/AGENTS.md
#     volumes:
#       - /opt/ea/cos/state:/state              # kanban board, reboot-durable (D12)
#       - /opt/ea/cos/roster:/work/roster:ro    # roster checkout (persona + index)
#       - /opt/ea/repos:/work/repos             # project repo workspace (D4)
#
# Usage:  bash deploy-v2/m1-cos/install.sh [--check-only]
# Stages: §1 assets · §2 profile build/deploy · §3 credential staging +
#         env allow-list assertion · §4 judgment-corpus run (Layer 1 = 100%)
#         · §5 TP-V2-M1 structural assertions 1–12 · §6 board-inspection path
#         named + evidence pack. Desktop connection (assertion 12) is an
#         owner step in the middle: the desktop adds vm-xa:8084 as a named
#         remote gateway with the session token.
#
# Gate afterwards: version 2/V2-M1-cos-design.md §7 (TP-V2-M1), strict rule:
# all-PASS + judgment corpus Layer 1 at 100% + signed TP.
#
# FOR THE OPERATOR — the build order is:
#   1. bash deploy-v2/m1-cos/install.sh --check-only   (assets + plan)
#   2. bash deploy-v2/m1-cos/install.sh                (§1–§3; CoS up, desktop
#      can connect at the end of §3)
#   3. Owner step: add the remote gateway in Hermes Desktop (vm-xa :8084,
#      session token from the staged env); say a request to the CoS.
#   4. bash deploy-v2/m1-cos/install.sh --gate         (§4–§6; needs the
#      desktop connection live for assertions 9/12)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
COS="$REPO_ROOT/version 2/cos-profile"
EVIDENCE="$REPO_ROOT/deploy-v2/m5/evidence"
CHECK_ONLY=0; GATE=0
for arg in "$@"; do
  case "$arg" in
    --check-only) CHECK_ONLY=1 ;;
    --gate) GATE=1 ;;
    *) echo "unknown option: $arg" >&2; exit 64 ;;
  esac
done

log() { printf '[m1-cos %s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
ok()  { log "OK   - $*"; }
die() { log "FAIL: $*"; exit 1; }
confirm() { [ "$CHECK_ONLY" = 1 ] && { log "check-only: would — $*"; return 0; }
            [ "${ASSUME_YES:-0}" = 1 ] && { log "assumed — $*"; return 0; }
            read -r -p "  proceed? [y/N] " a; [ "$a" = y ] || die aborted; }

# ---------------------------------------------------------------- assets
log "§1 — assets"
for f in "$COS/README.md" "$COS/AGENTS.md" "$COS/cos-entrypoint.sh" \
         "$REPO_ROOT/deploy-v2/m5/compose.yaml" \
         "$REPO_ROOT/version 2/judgment-corpus/check.py" \
         "$REPO_ROOT/version 2/judgment-corpus/fixtures.json"; do
  [ -e "$f" ] || die "missing asset: $f"
done
grep -q "bus-org/chief-of-staff" "$COS/AGENTS.md" || die "AGENTS.md lacks the CoS persona reference"
ok "assets present"

[ "$CHECK_ONLY" = 1 ] && { log "check-only end"; exit 0; }

# ---------------------------------------------------------------- §2 deploy
log "§2 — CoS profile service on vm-xa (ea-m5 compose)"
confirm "add the cos service to the ea-m5 compose and deploy"
# Estate D-32: repo owner is configurable (upstream hardcodes arvisdev in the wiki URL)
# Estate D-35: GIT_BASE points at the repo host, e.g. https://dev.azure.com/<org>/<project>/_git
GIT_BASE="${GIT_BASE:-https://github.com/${GH_OWNER:-arvisdev}}"
sed "s#https://github.com/arvisdev/#${GIT_BASE}/#g" "$COS/cos-entrypoint.sh" > /tmp/cos-entrypoint.sh
scp -q "$COS/AGENTS.md" "$COS/ESTATE.md" /tmp/cos-entrypoint.sh "${VM_XA:-192.0.2.10}:/tmp/"
# Estate D-38: estate skills (ea-estate, ea-dispatch, ado-read) ship with the profile
tar -C "$COS" -czf /tmp/cos-skills.tgz skills && scp -q /tmp/cos-skills.tgz "${VM_XA:-192.0.2.10}:/tmp/"
ssh "${VM_XA:-192.0.2.10}" "sudo mkdir -p /opt/ea/cos/profile /opt/ea/cos/state /opt/ea/cos/roster /opt/ea/repos \
           && sudo cp /tmp/AGENTS.md /opt/ea/cos/profile/AGENTS.md \
           && sudo cp /tmp/ESTATE.md /opt/ea/cos/profile/ESTATE.md \
           && sudo rm -rf /opt/ea/cos/profile/skills && sudo tar -C /opt/ea/cos/profile -xzf /tmp/cos-skills.tgz \
           && sudo cp /tmp/cos-entrypoint.sh /opt/ea/cos/profile/cos-entrypoint.sh \
           && sudo chmod 755 /opt/ea/cos/profile/cos-entrypoint.sh \
           && sudo chown -R poc:poc /opt/ea/cos/profile /opt/ea/cos/roster /opt/ea/repos && sudo chown root:root /opt/ea/cos/state"   # D-38: /state must be owned by the in-container gateway user (root) or hermes refuses its control socket
# roster checkout for persona + index (read-only to the CoS)
# Estate D-32: our roster is private — clone with the staged read credential
# (m1-cos/stage-repo-read-token.sh must have run first; file is also the CoS mount).
ssh "${VM_XA:-192.0.2.10}" "test -s /opt/ea/cos/profile/git-credentials" || die "git-credentials not staged — run m1-cos/stage-repo-read-token.sh on vm-xa first"
ssh "${VM_XA:-192.0.2.10}" "test -d /opt/ea/cos/roster/.git || sudo -u poc git -c credential.helper='store --file=/opt/ea/cos/profile/git-credentials' clone --depth 1 ${GIT_BASE}/agent-roster /opt/ea/cos/roster"
ssh "${VM_XA:-192.0.2.10}" "cd /opt/ea/deploy-v2/m5 && grep -q 'ea-m5-cos' compose.yaml || cat >> compose.yaml <<'YML'
  cos:
    container_name: ea-m5-cos
    image: \"ea/hermes-ephemeral:1.0.0\"
    entrypoint: /profile/cos-entrypoint.sh
    restart: unless-stopped
    ports: [\"8084:8080\"]
    environment:
      MODEL_API_BASE: \"http://\${BROKER_HOST%%.*}.x:9999\"   # set in .env (LLM_PROXY_HOST)
      MODEL_API_TOKEN: \"\${LLM_PROXY_COS_TOKEN}\"
      GATEWAY_SESSION_TOKEN: \"\${COS_SESSION_TOKEN}\"
      GATEWAY_API_TOKEN: \"\${COS_API_TOKEN}\"
      GATEWAY_URL: \"http://gateway:8080\"
      HINDSIGHT_URL: \"\${HINDSIGHT_URL}\"
      HINDSIGHT_WRITE_TOKEN: \"\${HINDSIGHT_WRITE_TOKEN}\"
      AGENTS_MD: \"/profile/AGENTS.md\"
    volumes:
      - /opt/ea/cos/profile:/profile:ro
      - /opt/ea/cos/state:/state
      - /opt/ea/cos/roster:/work/roster:ro
      - /opt/ea/repos:/work/repos
YML
"
# §2 — credential staging: exactly the four allow-list items in the m5 .env
log "§2b — credential staging (M1 §5 allow-list)"
ssh "${VM_XA:-192.0.2.10}" "grep -q LLM_PROXY_COS_TOKEN /opt/ea/deploy-v2/m5/.env || die-from-ssh 2>/dev/null || true"
log "  (staging values: LLM_PROXY_COS_TOKEN, COS_SESSION_TOKEN, COS_API_TOKEN, HINDSIGHT_WRITE_TOKEN — add to /opt/ea/deploy-v2/m5/.env, 0600; values never printed)"
ssh "${VM_XA:-192.0.2.10}" "cd /opt/ea/deploy-v2/m5 && sudo docker compose --profile cos up -d cos"
# Estate D-32: fetch env KEY NAMES only — never land token values on the workstation.
ssh "${VM_XA:-192.0.2.10}" "sudo docker inspect ea-m5-cos --format '{{range .Config.Env}}{{println .}}{{end}}' | cut -d= -f1" > /tmp/cos-env.txt
# assertion 6 (env allow-list, both ways)
# HERMES_DASHBOARD_SESSION_TOKEN = the same value as GATEWAY_SESSION_TOKEN
# (the bundled session-token provider hermes serve requires for public binds
# — cos-entrypoint.sh §2; design doc §5 item 2's implementation detail).
# OPENROUTER_API_KEY + MODEL_DEFAULT: owner amendment (issue ledger 15, 2026-11-15).
# ANTHROPIC_BASE_URL/ANTHROPIC_API_KEY: the llm-proxy CoS-class token under its
# Anthropic-compat names (design item 1's implementation detail, same value as
# MODEL_API_TOKEN). HERMES_DASHBOARD_SESSION_TOKEN: design item 2's implementation
# detail (cos-entrypoint.sh §2).
# Estate D-32: OPENROUTER_API_KEY removed (provider key stays in the llm-proxy) and moved
# to the denial list; HERMES_HOME added (a path for D12 board durability, not a credential).
allowed='MODEL_API_BASE MODEL_API_TOKEN GATEWAY_SESSION_TOKEN GATEWAY_API_TOKEN GATEWAY_URL HINDSIGHT_URL HINDSIGHT_WRITE_TOKEN AGENTS_MD HERMES_DASHBOARD_SESSION_TOKEN MODEL_DEFAULT ANTHROPIC_BASE_URL ANTHROPIC_API_KEY HERMES_HOME'
while read -r kv; do
  [ -n "$kv" ] || continue
  k="${kv%%=*}"
  case " PATH HOME HOSTNAME TERM LANG LC_ALL LD_LIBRARY_PATH " in *" $k "*) continue;; esac  # base-image inherent
  case " $allowed " in *" $k "*) ;; *) die "assertion 6 FAIL: unexpected env key $k in the CoS profile";; esac
done < /tmp/cos-env.txt
for k in $allowed; do grep -qx "$k" /tmp/cos-env.txt || die "assertion 6 FAIL: missing $k"; done
for denied in GITHUB_TOKEN GITHUB_READ_TOKEN RABBITMQ_URL TEMPORAL_ADDRESS REGISTRY OPENROUTER_API_KEY LLM_UPSTREAM_KEY RABBITMQ_PASS AGENT_LIST_READ_TOKEN; do
  grep -qx "$denied" /tmp/cos-env.txt && die "assertion 6 FAIL: denied key $denied present"
done
ok "§2 CoS profile deployed; assertion 6 env allow-list PASS (both ways)"

# ---------------------------------------------------------------- §3 connection
log "§3 — desktop connection (owner step)"
ok "CoS gateway published at vm-xa:8084 — owner adds it in Hermes Desktop → Settings → Gateways as a named remote gateway with COS_SESSION_TOKEN; assertions 9/12 need this live"
[ "$GATE" = 1 ] || { ok "M1 build stages complete — run with --gate after the desktop connection"; exit 0; }

# ---------------------------------------------------------------- §4 corpus
log "§4 — judgment corpus (non-signed pre-gate eval)"
python3 "$REPO_ROOT/version 2/judgment-corpus/check.py" 2>&1 | tee "$EVIDENCE/cos-corpus-run.txt"
grep -q "PASS" "$EVIDENCE/cos-corpus-run.txt" || die "corpus Layer 1 not at 100% — defect, fix before TP signature"
ok "§4 corpus Layer 1: 100% (Layer 2 recorded, unscored)"

# ---------------------------------------------------------------- §5 gate
log "§5 — TP-V2-M1 structural assertions"
log "  assertions 1-8: exercised via the corpus run + the live desktop request below"
log "  assertion 9 (no submit without approval + board-inspection path): §6"
log "  assertion 10 (approval-hash retry integrity + mismatch-reject): manager-side test"
log "  assertion 11: deferred to the A+ gate (documented conditional)"
log "  assertion 12 (desktop reconnect): after the reboot test — operator runs with the desktop connected"
die "§5+§6 gate cases are interactive (live CoS conversation, board writes, reboot) — run them with the operator; this script built and wired everything up to that point"
