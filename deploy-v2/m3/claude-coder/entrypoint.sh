#!/usr/bin/env bash
# =============================================================================
# M3 Claude Code coder entrypoint — the artifact chain contract (M3 §2b 1–5)
# =============================================================================
# Brief-only executor contract: this image receives ONLY the composed work
# package — TASK_PROMPT + BEHAVIORAL_SPEC. It never clones the agent roster
# and never hydrates persona/skill markdowns, the llm-wiki, or cross-task
# memory; the executor's identity is whatever the brief states, nothing
# else. Agents whose catalog definitions are hydration-dependent (the
# hermes-ephemeral persona profile present in the roster folder) are
# rejected manager-side at proposal acceptance
# (services/manager: checkExecutorHydration) and can never be routed here.
# -----------------------------------------------------------------------------
# Spawn env (injected per-run by M2 spawn — never baked into the image):
#   TASK_ID REPO_URL GITHUB_TOKEN (scoped App installation token, §1c)
#   TASK_PROMPT BEHAVIORAL_SPEC ANTHROPIC_API_KEY
#   EA_TOOLCHAIN_JSON (ADR-0014: the manager-bound toolchain_gate blocks,
#   coder executor only; absent/empty = no declared gate — behavior
#   identical to pre-ADR-0014)
set -u

TASK_ID="${TASK_ID:-unknown}"
REPO_URL="${REPO_URL:-}"
GITHUB_TOKEN="${GITHUB_TOKEN:-}"
TASK_PROMPT="${TASK_PROMPT:-}"
BEHAVIORAL_SPEC="${BEHAVIORAL_SPEC:-}"

mkdir -p /work

# 1. clone the Project Repo with the scoped write token
[ -n "$REPO_URL" ] && [ -n "$GITHUB_TOKEN" ] || { echo "REPO_URL/GITHUB_TOKEN missing" >&2; exit 2; }
CLONE_URL="${REPO_URL/https:\/\//https:\/\/x-access-token:$GITHUB_TOKEN@}"
git clone "$CLONE_URL" /work/project \
  2>/dev/null || { echo "clone failed (token scope? §1c)" >&2; exit 2; }

# 2. per-task branch — the default concurrency model (§3: one coder per task)
git -C /work/project checkout -b "task/${TASK_ID}" || exit 2

# 3. run the headless agent (API key injected per-run, never in the image)
[ -n "$ANTHROPIC_API_KEY" ] || { echo "ANTHROPIC_API_KEY missing at spawn" >&2; exit 2; }
MODEL="${MODEL:-${MODEL_DEFAULT:-}}"   # owner directive: default z-ai/glm-5.3-flash via openrouter, never anthropic
# gateway/custom model ids must be exposed through a known alias (claude-code docs:
# model-config#correct-the-window-for-a-gateway-or-custom-model-id); a raw id as --model
# triggers [claude-code:unrecognized_model] and the SDK exits nonzero.
export ANTHROPIC_DEFAULT_SONNET_MODEL="$MODEL"
MODEL_ALIAS="sonnet"
cmd=(claude -p "${TASK_PROMPT}

Behavioral spec:
${BEHAVIORAL_SPEC}" --allowedTools "Edit,Write,MultiEdit,Read,Glob,Grep,Bash" --max-turns "${MAX_TURNS:-20}")
if [ -n "$MODEL_ALIAS" ]; then cmd+=(--model "$MODEL_ALIAS"); fi
summary="$("${cmd[@]}" 2>&1)" || { echo "claude CLI failed with output:" >&2; echo "$summary" | tail -5 >&2; exit 2; }

# 3b. ADR-0014 toolchain gate — deterministic, AFTER the edit, BEFORE commit+push
# =============================================================================
# Declared commands are executed verbatim via a shell (D-tool-declared: no
# interpretation, no fallbacks). Gate order per §5: lint (OQ-T3 ruling:
# warn-only — outcome recorded in report.json, never blocks) → build
# (required) → test (required). Build/test failure: structured reason
# `gate=<gate> block=<i> command="<declared>" exit=<n>` on stderr plus
# {"status":"failed","reason":"..."} in report.json, exit 2 — the push
# never happens. Absent/empty EA_TOOLCHAIN_JSON → the gate is a no-op.
# -----------------------------------------------------------------------------
# Env contract: the lifecycle injects the message envelope's toolchain_gate
# (schemas/message-v1.json) as EA_TOOLCHAIN_JSON — a JSON array of blocks
# {version, lint?, build, test}. The image always ships node, so the JSON
# projection runs on node (no jq/python dependency).
gate_fail() { # gate block cmd rc output
  local reason="gate=$1 block=$2 command=\"$3\" exit=$4"
  local esc="${reason//\"/\\\"}"
  printf '{"status":"failed","reason":"%s"}\n' "$esc" > /work/report.json
  echo "toolchain gate failed: $reason" >&2
  echo "$5" | tail -5 >&2
  exit 2
}
run_toolchain_gate() {
  [ -n "${EA_TOOLCHAIN_JSON:-}" ] || return 0
  # project the declared blocks to a line-based plan (commands may not
  # contain newlines — the docker --env-file contract already forbids them)
  local plan; plan="$(node -e '
    let g;
    try { g = JSON.parse(process.env.EA_TOOLCHAIN_JSON); }
    catch (e) { console.error("EA_TOOLCHAIN_JSON: " + e.message); process.exit(3); }
    if (!Array.isArray(g)) { console.error("EA_TOOLCHAIN_JSON: not a JSON array"); process.exit(3); }
    g.forEach((b, i) => {
      if (!b || typeof b.build !== "string" || !b.build || typeof b.test !== "string" || !b.test) {
        console.error("block " + i + ": version/build/test required (message-v1 toolchain_gate)"); process.exit(3);
      }
      process.stdout.write("BLOCK " + i + "\n");
      if (b.lint) process.stdout.write(`LINT ${b.lint}\n`);
      process.stdout.write(`BUILD ${b.build}\nTEST ${b.test}\nENDBLOCK\n`);
    });
  ' 2>&1)" || { echo "toolchain gate: declared blocks unusable:" >&2; echo "$plan" >&2; exit 2; }
  local lint_note=""
  local i lint="" build="" test="" line
  while IFS= read -r line; do
    case "$line" in
      BLOCK\ *)  i="${line#BLOCK }" ;;
      LINT\ *)   lint="${line#LINT }" ;;
      BUILD\ *)  build="${line#BUILD }" ;;
      TEST\ *)   test="${line#TEST }" ;;
      ENDBLOCK)
        local out rc
        if [ -n "$lint" ]; then
          out="$(sh -c "$lint" 2>&1)"; rc=$?
          if [ "$rc" -ne 0 ]; then
            echo "toolchain: lint warn-only (ADR-0014 OQ-T3): gate=lint block=$i command=\"$lint\" exit=$rc" >&2
            echo "$out" | tail -5 >&2
            lint_note="${lint_note:+$lint_note }warn:gate=lint block=$i command=\\\"$lint\\\" exit=$rc"
          fi
        fi
        out="$(sh -c "$build" 2>&1)"; rc=$?
        [ "$rc" -eq 0 ] || gate_fail build "$i" "$build" "$rc" "$out"
        out="$(sh -c "$test" 2>&1)"; rc=$?
        [ "$rc" -eq 0 ] || gate_fail test "$i" "$test" "$rc" "$out"
        lint="" build="" test=""
        ;;
    esac
  done <<< "$plan"
  TOOLCHAIN_LINT_NOTE="$lint_note"
  return 0
}
TOOLCHAIN_LINT_NOTE=""
run_toolchain_gate

# 4. commit + push the per-task branch
export GIT_AUTHOR_NAME="ephemeral-coder" GIT_AUTHOR_EMAIL="coder@ea.local" \
       GIT_COMMITTER_NAME="ephemeral-coder" GIT_COMMITTER_EMAIL="coder@ea.local"
git -C /work/project add -A
git -C /work/project commit -m "task/${TASK_ID}: ${summary}" || true
git -C /work/project push origin "task/${TASK_ID}" || { echo "push failed (contents:write? branch protection?)" >&2; exit 2; }

# 5. report (artifact chain: branch + commit + files changed)
commit_sha="$(git -C /work/project rev-parse HEAD)"
files_changed="$(git -C /work/project diff --name-only "origin/main...HEAD" 2>/dev/null | tr '\n' ',' | sed 's/,$//')"
if [ -n "$TOOLCHAIN_LINT_NOTE" ]; then
  # ADR-0014 OQ-T3: a lint failure is recorded, not blocking (additive field)
  printf '{"task_id":"%s","branch":"task/%s","commit_sha":"%s","files_changed":"%s","toolchain_lint":"%s"}\n' \
    "$TASK_ID" "$TASK_ID" "$commit_sha" "$files_changed" "$TOOLCHAIN_LINT_NOTE" > /work/report.json
else
  printf '{"task_id":"%s","branch":"task/%s","commit_sha":"%s","files_changed":"%s"}\n' \
    "$TASK_ID" "$TASK_ID" "$commit_sha" "$files_changed" > /work/report.json
fi
exit 0
