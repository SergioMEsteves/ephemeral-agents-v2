// llm-proxy v4: provider-agnostic gateway normalizer for claude-code traffic.
//
// The proxy is PROVIDER-AGNOSTIC: which upstream it talks to, and how it
// signs requests, is configuration (env at container runtime) — OpenRouter
// is one configuration choice among many, never a hardcode.
//
// Modes (LLM_PROXY_MODE):
//   openrouter         — OpenRouter-style: Authorization: Bearer <key> plus
//                        optional HTTP-Referer / X-Title attribution headers.
//                        Default upstream https://openrouter.ai.
//   openai-compatible  — plain Authorization: Bearer <key>, arbitrary base
//                        URL (LLM_UPSTREAM_URL required). Covers OpenAI,
//                        Groq, Together, local vLLM/Ollama, etc.
//   anthropic          — x-api-key + anthropic-version headers.
//                        Default upstream https://api.anthropic.com.
//
// THE API KEY NEVER LIVES IN THIS REPO. It arrives per-request in the
// client's x-api-key header (staged onto the container via env/vault at
// runtime by the install scripts) and is re-expressed in whichever header
// shape the configured mode requires.
//
// Unchanged behaviors:
// - answers /api/hello health pings (200 {})
// - injects OpenRouter provider pinning so the anthropic-compat translation
//   is deterministic (openrouter mode only — other providers have no
//   `provider` routing field and reject it)
// - SANITIZE: deletes the non-standard `is_error` field from tool_result
//   content blocks (upstream 422 "no such field: 'is_error'"); recursive
//   over messages
// - forwards everything else to the configured upstream
const http = require('http');
const https = require('https');

const MODE = (process.env.LLM_PROXY_MODE || 'openrouter').toLowerCase();
const DEFAULT_UPSTREAM = { openrouter: 'https://openrouter.ai', anthropic: 'https://api.anthropic.com' };
const UPSTREAM = (process.env.LLM_UPSTREAM_URL || DEFAULT_UPSTREAM[MODE] || '').replace(/\/+$/, '');
if (!UPSTREAM) {
  console.error(`llm-proxy: LLM_UPSTREAM_URL required for mode '${MODE}'`);
  process.exit(1);
}
if (!['openrouter', 'openai-compatible', 'anthropic'].includes(MODE)) {
  console.error(`llm-proxy: unknown LLM_PROXY_MODE '${MODE}' (openrouter | openai-compatible | anthropic)`);
  process.exit(1);
}

function sanitize(obj) {
  if (Array.isArray(obj)) { obj.forEach(sanitize); return obj; }
  if (obj && typeof obj === 'object') {
    if (obj.type === 'tool_result' && 'is_error' in obj) delete obj.is_error;
    Object.values(obj).forEach(sanitize);
  }
  return obj;
}

// Headers the claude-code client sends on every request; the proxy re-shapes
// them for the configured upstream. The key itself is never stored or logged.
function upstreamHeaders(req) {
  const key = req.headers['x-api-key'];
  const h = { 'content-type': 'application/json' };
  if (MODE === 'anthropic') {
    if (key) h['x-api-key'] = key;
    h['anthropic-version'] = req.headers['anthropic-version'] || '2023-06-01';
  } else {
    // openrouter + openai-compatible: plain bearer
    if (key) h['authorization'] = `Bearer ${key}`;
    if (MODE === 'openrouter') {
      if (process.env.LLM_PROXY_REFERER) h['http-referer'] = process.env.LLM_PROXY_REFERER;
      if (process.env.LLM_PROXY_TITLE) h['x-title'] = process.env.LLM_PROXY_TITLE;
      if (req.headers['anthropic-version']) h['anthropic-version'] = req.headers['anthropic-version'];
    }
  }
  if (req.headers['accept']) h['accept'] = req.headers['accept'];
  return h;
}

const H = http.createServer((req, res) => {
  let chunks = [];
  req.on('data', c => chunks.push(c));
  req.on('end', () => {
    const body = Buffer.concat(chunks);
    const reply = (code, text) => { try { res.writeHead(code, {'content-type':'application/json'}); res.end(text); } catch(_) {} };
    if (req.url.includes('/hello')) return reply(200, '{}');
    let out = body;
    try {
      const j = JSON.parse(body.toString());
      if (MODE === 'openrouter' && j.model && !j.provider) j.provider = { order: ['friendli'], allow_fallbacks: false };
      if (Array.isArray(j.messages)) sanitize(j.messages);
      out = Buffer.from(JSON.stringify(j));
    } catch (e) {}
    const up = https.request(UPSTREAM + req.url, {
      method: req.method,
      headers: upstreamHeaders(req)
    }, ur => {
      res.writeHead(ur.statusCode, { 'content-type': ur.headers['content-type'] || 'application/json' });
      ur.pipe(res);
    });
    up.on('error', e => reply(502, JSON.stringify({error: String(e).slice(0,200)})));
    up.end(out);
  });
});
H.listen(9999, () => console.log(`llm-proxy v4 up (mode=${MODE} upstream=${UPSTREAM})`));
