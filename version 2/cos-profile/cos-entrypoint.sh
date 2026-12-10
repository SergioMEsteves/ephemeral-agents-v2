#!/usr/bin/env bash
# CoS entrypoint — persistent-profile variant of the executor hydration
# contract (M1 §4): the FIRST persistent consumer. Boots, hydrates
# (roster persona — already checked out at /work/roster, llm-wiki,
# Hindsight pointers), self-reports, then starts the Hermes gateway with
# the CoS AGENTS.md loaded. Reboot-safe: restart: unless-stopped in the
# compose; the board state lives in /state (bind mount, D12).
set -u
export PATH="/root/.local/bin:$PATH"   # the installer puts the hermes CLI here

TASK_ID="cos-resident-$(date -u +%Y%m%d)"
START_MS="$(date +%s%3N)"

echo "{\"event\":\"boot\",\"task_id\":\"$TASK_ID\"}"

# 1. hydration — roster persona is bind-mounted (read-only); llm-wiki + hindsight per the executor contract
LLM_WIKI="${LLM_WIKI_DIR:-/work/llm-wiki}"
git config --global credential.helper store   # /root/.git-credentials (mounted, read-only)
mkdir -p "$LLM_WIKI"
git -C "$LLM_WIKI" fetch --depth 1 origin main 2>/dev/null || git clone --depth 1 "${LLM_WIKI_REPO_URL:-https://github.com/arvisdev/llm-wiki}" "$LLM_WIKI" 2>/dev/null || echo "{\"event\":\"wiki-degrade\",\"reason\":\"clone unavailable — graceful\"}"

# hindsight pointer write (CoS write class) — one boot pointer
if [ -n "${HINDSIGHT_URL:-}" ] && [ -n "${HINDSIGHT_WRITE_TOKEN:-}" ]; then
  curl -sf --max-time 10 -XPOST "$HINDSIGHT_URL/memory/write" \
    -H "content-type: application/json" -H "Authorization: Bearer $HINDSIGHT_WRITE_TOKEN" \
    -d "{\"task_id\":\"$TASK_ID\",\"scope\":\"cos-boot\",\"body\":{\"summary\":\"CoS profile booted\"}}" >/dev/null 2>&1 || true
fi

BOOT_MS=$(( $(date +%s%3N) - START_MS ))
echo "{\"event\":\"self-report\",\"task_id\":\"$TASK_ID\",\"boot_ms\":$BOOT_MS,\"sources\":{\"agent_repo\":true,\"llm-wiki\":\"$([ -d "$LLM_WIKI/.git" ] && echo true || echo degraded)\",\"hindsight\":\"$([ -n "${HINDSIGHT_URL:-}" ] && echo true || echo false)\"}}"

# 2. the resident backend — `hermes serve --host 0.0.0.0` (the desktop's
# remote-connection server; public binds REQUIRE an auth provider —
# HERMES_DASHBOARD_SESSION_TOKEN is the bundled session-token provider that
# authorizes the Desktop's remote-gateway 'Session token' field).
# --skip-build: the container has no web-UI build step; serve the existing dist.
hermes profile list 2>/dev/null | grep -q "cos " || hermes profile create cos --description "Chief of Staff — proposes, owner disposes" >/dev/null
cp /profile/AGENTS.md "${HERMES_HOME:-/root/.hermes}/profiles/cos/AGENTS.md"   # the CoS prompt IS the profile; HERMES_HOME=/state keeps the board durable (D12)
hermes profile use cos >/dev/null                            # sticky default profile

# Estate D-38: make the CoS rules and estate map actually load. Hermes reads
# AGENTS.md only from the session cwd (here `/`), so the copy above never reached
# the prompt. SOUL.md in the profile home always loads, so assemble it:
# estate rules (AGENTS.md) + deployment map (ESTATE.md) + roster persona.
P="${HERMES_HOME:-/root/.hermes}/profiles/cos"
R=/work/roster/bus-org/chief-of-staff
{
  cat /profile/AGENTS.md; printf '\n\n'
  [ -f /profile/ESTATE.md ] && { cat /profile/ESTATE.md; printf '\n\n'; }
  printf '# Persona (roster bus-org/chief-of-staff)\n\n'
  printf '_Style and values only. Where the roster mentions platform parts (RAG VM, event-bus topics, git commits, spooler), the deployment map above wins._\n\n'
  for f in SOUL.md PERSONA.md; do [ -f "$R/$f" ] && { sed '1{/^# /d}' "$R/$f"; printf '\n'; }; done
} > "$P/SOUL.md.new" && mv "$P/SOUL.md.new" "$P/SOUL.md"
# estate skills (ea-estate, ea-dispatch, ado-read) — reinstalled from the image-mounted profile every boot
if [ -d /profile/skills ]; then
  mkdir -p "$P/skills/ea" && rm -rf "$P/skills/ea/"* && cp -r /profile/skills/. "$P/skills/ea/"
  ln -sf "$P/skills/ea/ea-dispatch/scripts/ea_dispatch.py" /root/.local/bin/ea-dispatch
  ln -sf "$P/skills/ea/ado-read/scripts/ado_read.py" /root/.local/bin/ado-read
  chmod 755 "$P/skills/ea/"*/scripts/*.py
fi
# no Hermes subagents (delegation = gateway packages), no unattended jobs, no device control
hermes -p cos config set agent.disabled_toolsets "[delegation, computer_use, mobile_device, cronjob, image_gen, tts, connections]" >/dev/null
hermes -p cos config set context_file_max_chars 40000 >/dev/null
# Estate D-32: the CoS talks ONLY to the llm-proxy (MODEL_API_BASE, OpenAI-compatible
# /v1) with its CoS-class token; the proxy signs upstream with the provider key, so
# the CoS never holds a provider key (M1 §5). Both the cos profile and the default
# profile (what `serve` binds as its base) get the same route.
CMODEL="${MODEL_DEFAULT:-claude-sonnet-5}"   # D-38: owner chose sonnet as the CoS default
for prof in cos default; do
  hermes -p "$prof" config set model.provider custom >/dev/null
  hermes -p "$prof" config set model.base_url "${MODEL_API_BASE%/}/v1" >/dev/null
  hermes -p "$prof" config set model.default "$CMODEL" >/dev/null
  hermes -p "$prof" config set model.api_key "${MODEL_API_TOKEN:-unset}" >/dev/null
done

exec hermes serve --host 0.0.0.0 --port 8080 --skip-build
