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
# O1: Hermes runs this profile's terminal with HOME=$HERMES_HOME/profiles/cos/home,
# so the global config above is invisible to the CoS's own git calls. Point
# that home's gitconfig at the same mounted read-only credential (no copy).
_cos_home="${HERMES_HOME:-/root/.hermes}/profiles/cos/home"
mkdir -p "$_cos_home"
git config --file "$_cos_home/.gitconfig" credential.helper "store --file /root/.git-credentials"
mkdir -p "$LLM_WIKI"
git -C "$LLM_WIKI" fetch --depth 1 origin main 2>/dev/null || git clone --depth 1 https://github.com/arvisdev/llm-wiki.git "$LLM_WIKI" 2>/dev/null || echo "{\"event\":\"wiki-degrade\",\"reason\":\"clone unavailable — graceful\"}"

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
# Model + provider follow the estate's model inputs (inputs.yaml model.* ->
# MODEL_DEFAULT / MODEL_ACCESS_MODE / MODEL_UPSTREAM_URL, the same values the
# llm-proxy reads) instead of a hardcoded OpenRouter GLM (F17, R31). Unset =
# the previous behaviour: openrouter + z-ai/glm-5.3-flash.
COS_MODEL="${MODEL_DEFAULT:-z-ai/glm-5.3-flash}"
set_model() {   # $1 = profile
  hermes -p "$1" config set model.default "$COS_MODEL" >/dev/null
  case "${MODEL_ACCESS_MODE:-openrouter}" in
    openrouter)
      hermes -p "$1" config set model.provider openrouter >/dev/null ;;
    anthropic|openai-compatible)
      # custom endpoint: Hermes' `custom` provider; key from PROVIDER_API_KEY
      # (staged below), wire format from the access mode.
      local api_mode=chat_completions
      [ "$MODEL_ACCESS_MODE" = anthropic ] && api_mode=anthropic_messages
      hermes -p "$1" config set model.provider custom >/dev/null
      hermes -p "$1" config set model.base_url "${MODEL_UPSTREAM_URL:?MODEL_UPSTREAM_URL required for MODEL_ACCESS_MODE=$MODEL_ACCESS_MODE}" >/dev/null
      hermes -p "$1" config set model.api_mode "$api_mode" >/dev/null
      hermes -p "$1" config set model.key_env PROVIDER_API_KEY >/dev/null ;;
    *) echo "{\"event\":\"model-config\",\"error\":\"unknown MODEL_ACCESS_MODE ${MODEL_ACCESS_MODE}\"}" ;;
  esac
}
set_model cos
# D12: the work board is the native Hermes kanban, which is off by default;
# the profile-wide opt-in turns it on (F20, R33).
hermes -p cos config set toolsets '["kanban"]' >/dev/null
# the default profile (what `serve` binds as its base) gets the same model.
set_model default
# key staging: the CLI resolves provider keys from env files (profile .env and
# $HERMES_HOME/.env), NOT the process env — mirror the compose-staged
# OPENROUTER_API_KEY into both, or chat sessions fail with
# ProviderNotConfiguredError even though `serve` itself works.
stage_key() {
  if ! grep -q '^OPENROUTER_API_KEY=' "$1" 2>/dev/null && [ -n "${OPENROUTER_API_KEY:-}" ]; then
    printf 'OPENROUTER_API_KEY=%s\n' "$OPENROUTER_API_KEY" >> "$1"
  fi
  # same mirror for the provider-agnostic name the custom provider reads (F17)
  if ! grep -q '^PROVIDER_API_KEY=' "$1" 2>/dev/null && [ -n "${PROVIDER_API_KEY:-}" ]; then
    printf 'PROVIDER_API_KEY=%s\n' "$PROVIDER_API_KEY" >> "$1"
  fi
}
stage_key /root/.hermes/.env
stage_key /root/.hermes/profiles/cos/.env
# HERMES_HOME=/state (D12) moved the live homes: stage there too, or the key
# never reaches the profile that serves chats (F17, R31).
if [ "${HERMES_HOME:-/root/.hermes}" != /root/.hermes ]; then
  stage_key "$HERMES_HOME/.env"
  stage_key "$HERMES_HOME/profiles/cos/.env"
fi

exec hermes serve --host 0.0.0.0 --port 8080 --skip-build
