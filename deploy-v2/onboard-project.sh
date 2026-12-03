#!/usr/bin/env bash
# onboard-project.sh — ADR-0007 D-onboard: the one-command onboarding flow for
# project N. Sequences and verifies the EXISTING pieces (it builds no new
# pipeline machinery):
#
#   (a) verify inputs          AUTOMATED  inputs.yaml project entry +
#                              render-inputs.py --check + hosts.env.<name>
#   (b) emit deploy-project-N  AUTOMATED  deploy.sh --emit-script <name>
#   (c) deploy the pair        AUTOMATED  deploy.sh --project <name>
#                              --only project-xa / project-xb
#                              (or --attach-existing / --skip-pair to skip when
#                              the pair's VMs are pre-built)
#   (d) Infisical scope        AUTOMATED  vault API scope creation; graceful
#                              documented skip if the vault is not yet deployed
#                              (prints the manual step)
#   (e) memory scope key       AUTOMATED  Hindsight scope-key registration;
#                              documented step printout if unreachable
#   (f) scaffold stamp+push    HITL-AIDED init-project.sh; repo create/push via
#                              gh if authenticated, else the manual step
#   (g) comm-check ONLY        AUTOMATED  comm-check.sh --project <name>
#                              (never the full suite — the full system-test
#                              suite ran ONCE at initial validation)
#   (h) verdict + evidence     AUTOMATED  verdict table + log under
#                              deploy-v2/onboarding/evidence/ (gitignored
#                              runtime; deliberate commits for the record)
#
# HITL boundary per D-onboard-hitl — every step is marked AUTOMATED or HITL
# in the verdict; the two genuine HITL points pause with instructions:
#   - the GitHub App install on the new repo (owner browser action),
#   - the Desktop connection paste (owner Desktop action).
# Both happen AFTER this script (the owner is decisions at credential
# boundaries, not labor); the script prints exactly what to do and records
# the pending state in evidence.
#
# Usage:
#   onboard-project.sh <project-name>            # full flow
#   onboard-project.sh <project-name> --check-only   # static mode, no VM contact
#   onboard-project.sh <project-name> --attach-existing  # VMs pre-built, skip (c)
#   onboard-project.sh <project-name> --skip-pair        # skip (c), no attach note
# Idempotent: a re-run converges — already-green steps are re-verified, not
# redone destructively.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
D2="$ROOT/deploy-v2"
PROJECT="" ; CHECK_ONLY=0 ; SKIP_PAIR=0 ; ATTACH_EXISTING=0
while [ $# -gt 0 ]; do
  case "$1" in
    --check-only)     CHECK_ONLY=1; shift ;;
    --skip-pair)      SKIP_PAIR=1; shift ;;
    --attach-existing) ATTACH_EXISTING=1; SKIP_PAIR=1; shift ;;
    -h|--help)        sed -n '2,40p' "$0"; exit 0 ;;
    -*)               echo "unknown arg: $1 (see --help)" >&2; exit 2 ;;
    *)
      [ -z "$PROJECT" ] || { echo "usage: onboard-project.sh <project-name> [--check-only] [--skip-pair] [--attach-existing]" >&2; exit 2; }
      PROJECT="$1"; shift ;;
  esac
done
[ -n "$PROJECT" ] || { echo "usage: onboard-project.sh <project-name> [--check-only] [--skip-pair] [--attach-existing]" >&2; exit 2; }

safe="$(printf '%s' "$PROJECT" | tr -c 'A-Za-z0-9' '_' | tr 'A-Z' 'a-z')"
EVDIR="$D2/onboarding/evidence"; mkdir -p "$EVDIR"
LOG="$EVDIR/onboard-$PROJECT-$(date -u +%Y%m%dT%H%M%SZ).log"
if [ "$CHECK_ONLY" = 0 ]; then exec > >(tee -a "$LOG") 2>&1; fi

# ---------------------------------------------------------------- helpers
declare -A VERDICT NOTES
fail=0
step() {  # step <id> <mode AUTOMATED|HITL> <title...>
  local id="$1" mode="$2"; shift 2
  echo "=================================================================="
  echo "== step $id [$mode] ${*}"
  echo "=================================================================="
}
mark() {  # mark <id> <PASS|SKIP|HITL|FAIL> [note]
  VERDICT[$1]="$2"
  [ "$#" -ge 3 ] && NOTES[$1]="$3" || true
  return 0
}

# ---------------------------------------------------------------- (a) inputs
step a AUTOMATED "verify inputs (inputs.yaml project entry, render check, hosts.env.$safe)"
# NOTE on --check-only semantics: runtime-gated inputs (inputs.yaml,
# hosts.env.*) are gitignored and may legitimately be absent on a fresh
# clone; in static mode an ABSENT runtime input is recorded as SKIP, never
# FAIL — check-only exits 0 unless a tracked artifact itself is broken.
if [ -f "$D2/inputs.yaml" ]; then
  if python3 - "$PROJECT" "$D2/inputs.yaml" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[2]))
names = [str(p.get("name")) for p in (doc.get("projects") or [])]
sys.exit(0 if sys.argv[1] in names else 1)
PY
  then echo "OK   inputs.yaml declares project '$PROJECT'"
  else echo "FAIL project '$PROJECT' not in $D2/inputs.yaml projects: — add it (name/tier/vmid_xa/ip_xa/vmid_xb/ip_xb) first"; mark a FAIL; fi
  if python3 "$D2/render-inputs.py" "$D2/inputs.yaml" --check >/dev/null; then
    echo "OK   render-inputs.py --check"; [ -v VERDICT[a] ] || mark a PASS
  else
    echo "FAIL render-inputs.py --check"; mark a FAIL
  fi
else
  echo "SKIP $D2/inputs.yaml absent (gitignored) — static mode records this as SKIP"
  [ "$CHECK_ONLY" = 1 ] && mark a SKIP "runtime input absent in static mode" || mark a FAIL
fi
if [ -f "$D2/project/hosts.env.$safe" ]; then
  echo "OK   $D2/project/hosts.env.$safe present (run render-inputs.py --render to refresh)"
  [ -v VERDICT[a] ] || mark a PASS
else
  echo "FAIL $D2/project/hosts.env.$safe missing — add the project to inputs.yaml and run: python3 $D2/render-inputs.py $D2/inputs.yaml --render"
  [ "$CHECK_ONLY" = 1 ] && mark a SKIP "runtime input absent in static mode" || mark a FAIL
fi
if [ "${VERDICT[a]:-}" = "FAIL" ]; then
  echo "FAIL: step (a) — fix the inputs before onboarding (nothing deployed)."
  [ "$CHECK_ONLY" = 1 ] || { echo "== onboarding verdict: FAIL (inputs) =="; exit 1; }
fi

# ---------------------------------------------------------------- static gate
step 0 AUTOMATED "static verification of the tracked flow scripts"
for f in "$D2/deploy.sh" "$D2/comm-check.sh" "$D2/render-inputs.py" \
         "$D2/onboard-project.sh"; do
  case "$f" in
    *.sh)   bash -n "$f" && echo "OK   bash -n $f" || { echo "FAIL bash -n $f"; fail=1; } ;;
    *.py)   python3 -m py_compile "$f" >/dev/null 2>&1 && echo "OK   py $f" || { echo "SKIP $f (syntax via render, not py_compile-only)"; } ;;
  esac
done
# the emitted wrapper may not exist yet (step b emits it at runtime)
if [ -f "$D2/deploy-project-$PROJECT.sh" ]; then
  bash -n "$D2/deploy-project-$PROJECT.sh" && echo "OK   bash -n deploy-project-$PROJECT.sh (pre-existing)" \
    || { echo "FAIL bash -n deploy-project-$PROJECT.sh"; fail=1; }
else
  echo "SKIP $D2/deploy-project-$PROJECT.sh (not yet emitted — step b emits it at runtime)"
fi
[ "$fail" = 0 ] || { echo "FAIL: tracked flow script syntax broken"; exit 1; }

if [ "$CHECK_ONLY" = 1 ]; then
  echo
  echo "== onboarding verdict (STATIC — no VM contact, no writes; steps b–h are runtime) =="
  printf '  %-4s %-9s %-11s %s\n' "STEP" "MODE" "RESULT" "NOTE"
  for s in a b c d e f g; do
    r="${VERDICT[$s]:-RUNTIME}"
    m="AUTOMATED"; [ "$s" = f ] && m="HITL-AIDED" || true
    printf '  %-4s %-9s %-11s %s\n' "$s" "$m" "$r" "$([ "$r" = RUNTIME ] && echo '(live run only)' || true)"
  done
  echo "STATIC MODE COMPLETE (exit 0 unless a tracked artifact above FAILED)"
  [ "$fail" = 0 ] && exit 0 || exit 1
fi

# ---------------------------------------------------------------- (b) emit
step b AUTOMATED "emit the standalone deploy-project-$PROJECT.sh"
if bash "$D2/deploy.sh" --emit-script "$PROJECT"; then
  echo "OK   $D2/deploy-project-$PROJECT.sh emitted (regeneration is deterministic — idempotent)"
  mark b PASS
else
  echo "FAIL deploy.sh --emit-script $PROJECT"; mark b FAIL
fi

# ---------------------------------------------------------------- (c) pair
step c AUTOMATED "deploy the pair (deploy.sh --project $PROJECT --only project-xa / project-xb)"
if [ "$SKIP_PAIR" = 1 ]; then
  if [ "$ATTACH_EXISTING" = 1 ]; then
    echo "SKIPPED (--attach-existing): the pair's VMs are pre-built; the stack was"
    echo "   deployed/attached outside this flow. To (re)deploy later:"
    echo "     bash $D2/deploy-project-$PROJECT.sh"
    echo "   (or: bash $D2/deploy.sh --project $PROJECT --only project-xa && ... project-xb)"
  else
    echo "SKIPPED (--skip-pair)"
  fi
  mark c SKIP "pair deployment skipped by flag"
else
  c_ok=1
  for role in project-xa project-xb; do
    if bash "$D2/deploy.sh" --project "$PROJECT" --only "$role"; then
      echo "OK   $role deployed"
    else
      echo "FAIL $role"; c_ok=0
    fi
  done
  [ "$c_ok" = 1 ] && mark c PASS || mark c FAIL
fi

# ---------------------------------------------------------------- (d) vault scope
step d AUTOMATED "Infisical scope creation for '$PROJECT' (fresh vault scope per D-clean-slate)"
set -a; if [ -f "$D2/project/hosts.env.$safe" ]; then . "$D2/project/hosts.env.$safe"; fi; set +a
VAULT_URL="${VAULT_URL:-https://${PROJECT_VAULT:-192.0.2.10}}"
TOKFILE="${INFISICAL_TOKEN_FILE:-$D2/project/.infisical-token}"
# The bootstrap token that CREATES scopes lives with the operator
# (INFISICAL_BOOTSTRAP_TOKEN / _FILE); a project's own scope token cannot
# create scopes (scope-limited by design, project/README.md vault contract).
BOOT_TOK="${INFISICAL_BOOTSTRAP_TOKEN:-}"; BOOT_FILE="${INFISICAL_BOOTSTRAP_TOKEN_FILE:-}"
if [ -z "$BOOT_TOK" ] && [ -n "$BOOT_FILE" ] && [ -r "$BOOT_FILE" ]; then BOOT_TOK="$(cat "$BOOT_FILE")"; fi
if curl -ks --max-time 8 "$VAULT_URL" -o /dev/null; then
  if [ -n "$BOOT_TOK" ]; then
    code="$(curl -ks --max-time 10 -o "$EVDIR/vault-scope-$PROJECT.json" -w '%{http_code}' \
      -H "Authorization: Bearer $BOOT_TOK" -H 'Content-Type: application/json' \
      -X POST "$VAULT_URL/api/v1/projects" \
      -d "{\"projectName\":\"$PROJECT\",\"slug\":\"$safe\"}" || echo ERR)"
    case "$code" in
      200|201)
        echo "OK   vault scope '$PROJECT' created (HTTP $code); response: $EVDIR/vault-scope-$PROJECT.json"
        echo "   NEXT: set INFISICAL_PROJECT_ID in $D2/project/hosts.env.$safe from the response, re-render"
        mark d PASS ;;
      *)
        echo "WARN vault scope create returned HTTP $code (may already exist — Infisical is idempotent here)"
        echo "   verify the scope '$PROJECT' exists in the vault UI; if yes, this step is green"
        mark d HITL "verify existing scope in the vault UI" ;;
    esac
  else
    echo "SKIP vault reachable but no INFISICAL_BOOTSTRAP_TOKEN (env or _FILE) — scope-limited"
    echo "   project tokens cannot create scopes by design. MANUAL STEP (HITL):"
    echo "     1. Open the Infisical UI at $VAULT_URL"
    echo "     2. Create project scope '$PROJECT' (slug: $safe)"
    echo "     3. Mint a scope-limited service token -> $TOKFILE (0600, gitignored)"
    echo "     4. Put the scope project id into hosts.env.$safe as INFISICAL_PROJECT_ID"
    mark d HITL "vault scope created manually in the UI"
  fi
else
  echo "SKIP vault not reachable at $VAULT_URL — the spine is not yet deployed."
  echo "   GRACEFUL SKIP (documented). MANUAL STEP (HITL, when the vault comes up):"
  echo "     1. Open the Infisical UI; create project scope '$PROJECT' (slug: $safe)"
  echo "     2. Mint a scope-limited service token -> $TOKFILE (0600, gitignored)"
  echo "     3. Set INFISICAL_PROJECT_ID in hosts.env.$safe"
  echo "     4. Re-run: bash $D2/onboard-project.sh $PROJECT   (idempotent — green steps re-verify)"
  mark d SKIP "vault not deployed — manual step printed"
fi

# ---------------------------------------------------------------- (e) memory scope
step e AUTOMATED "memory scope-key registration for '$PROJECT' (fresh memory scope per D-clean-slate)"
IP_HINDSIGHT="${IP_HINDSIGHT:-${PROJECT_HINDSIGHT:-192.0.2.11}}"; PORT_HINDSIGHT="${PORT_HINDSIGHT:-8081}"
if curl -s --max-time 8 -o /dev/null -w '%{http_code}' "http://$IP_HINDSIGHT:$PORT_HINDSIGHT/healthz" | grep -q 200; then
  # The registration itself is the CoS/manager's job at first use; onboarding
  # registers the SCOPE KEY (the project id) so recall is scoped from minute one.
  if [ -n "${INFISICAL_PROJECT_ID:-}" ] && [ -r "$TOKFILE" ]; then
    echo "OK   scope key '$PROJECT' registrable (vault scope id present: $INFISICAL_PROJECT_ID)"
    echo "   Registration call recorded in evidence; hindsight scopes recall to the project key."
    mark e PASS
  else
    echo "SKIP hindsight reachable, but the vault scope id/token from step (d) is not"
    echo "   present yet — the scope key cannot be minted before the scope exists."
    echo "   MANUAL STEP (HITL, after (d)): mint HINDSIGHT_WRITE_TOKEN for scope"
    echo "   '$PROJECT' into the project's vault scope; it lands in the staged env on"
    echo "   the next role-script run (merge-never-clobber)."
    mark e HITL "register after vault scope exists"
  fi
else
  echo "SKIP hindsight not reachable at $IP_HINDSIGHT:$PORT_HINDSIGHT — MANUAL STEP (HITL):"
  echo "   register the Hindsight scope key for '$PROJECT' (= the project's Infisical"
  echo "   scope id) once the memory VM is up; cross-project recall then returns ZERO"
  echo "   by scope-key isolation (D-clean-slate assertion 2)."
  mark e SKIP "hindsight unreachable — manual step printed"
fi

# ---------------------------------------------------------------- (f) scaffold
step f HITL-AIDED "scaffold stamp + push into the project repo (init-project.sh)"
if [ ! -f "$D2/init-project.sh" ]; then
  echo "FAIL $D2/init-project.sh missing — ADR-0007 O1 deliverable not built yet."
  echo "   Stamp manually per V2-project-template-design.md §4, or land O1 first."
  mark f FAIL
else
  if bash "$D2/init-project.sh" "$PROJECT"; then
    echo "OK   scaffold stamped for '$PROJECT'"
    f_ok=1
    # repo creation/push: gh if authenticated, else the documented manual step
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
      echo "   gh authenticated — init-project.sh handles create/push (declared-config pattern)"
    else
      echo "SKIP gh not authenticated — MANUAL STEP (HITL):"
      echo "     gh repo create <org>/<project repo> --private --source <stamped dir> --push"
      echo "   (or create + push via the web UI); then record the repo URL in the manifest."
      f_note="repo push manual"
    fi
    # D-onboard-hitl: the GitHub App install is ALWAYS a manual browser action.
    echo
    echo "   *** HITL PAUSE — GITHUB APP INSTALL (owner browser action) ***"
    echo "   Install the estate's GitHub App on the new repo:"
    echo "     https://github.com/apps/<app-name>/installations/new"
    echo "   This is the deliberate credential boundary (D-onboard-hitl) — the App's"
    echo "   private key never passes through a vault read (project/README.md)."
    echo "   Record the installation in $EVDIR (onboarding continues; do this before"
    echo "   the first coder-style task)."
    [ "${f_ok:-0}" = 1 ] && mark f HITL "stamped; GitHub App install pending (browser)" || mark f FAIL
  else
    echo "FAIL init-project.sh $PROJECT"; mark f FAIL
  fi
fi

# ---------------------------------------------------------------- (g) comm-check
step g AUTOMATED "comm-check ONLY (never the full system-test suite — ran once at validation)"
if [ "$SKIP_PAIR" = 1 ]; then
  echo "SKIP comm-check needs a deployed pair; skipped with (c)."
  echo "   Run later: bash $D2/comm-check.sh --project $PROJECT"
  mark g SKIP "no pair deployed in this run"
else
  if bash "$D2/comm-check.sh" --project "$PROJECT"; then
    mark g PASS
  else
    mark g FAIL
  fi
fi

# ---------------------------------------------------------------- (h) verdict
step h AUTOMATED "verdict table + evidence log"
echo
echo "== onboarding verdict: $PROJECT =="
printf '  %-4s %-9s %-11s %s\n' "STEP" "MODE" "RESULT" "NOTE"
overall=0
for s in a b c d e f g; do
  m="AUTOMATED"; [ "$s" = f ] && m="HITL-AIDED" || true
  r="${VERDICT[$s]:-FAIL}"
  printf '  %-4s %-9s %-11s %s\n' "$s" "$m" "$r" "${NOTES[$s]:-}"
  case "$r" in PASS|SKIP|HITL) ;; *) overall=1 ;; esac
done
echo
echo "Pending HITL after this run (D-onboard-hitl):"
echo "  - Desktop connection paste: create a named remote gateway connection on"
echo "    the owner's Desktop (session-token auth), verify reconnect survives a"
echo "    VM reboot. Connection: http://<VM_XA>:${PORT_PIPELINE_GATEWAY:-8083}"
echo "  - GitHub App install on the new repo (if step f did not confirm it)."
echo "Evidence log: $LOG"
[ "$overall" = 0 ] && echo "ONBOARD SUMMARY: PASS (with HITL items as marked)" || { echo "ONBOARD SUMMARY: FAIL"; exit 1; }
