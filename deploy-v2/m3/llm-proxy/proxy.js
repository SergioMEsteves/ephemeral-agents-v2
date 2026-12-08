// llm-proxy v3: normalizes claude-code gateway traffic for openrouter
// - answers /api/hello health pings (200 {})
// - injects provider pinning so the anthropic-compat translation is deterministic
// - SANITIZE: deletes the non-standard `is_error` field from tool_result content
//   blocks (OpenRouter 422 "no such field: 'is_error'"); recursive over messages
// - forwards everything else to LLM_UPSTREAM (default https://openrouter.ai)
// - LLM_UPSTREAM_KEY (optional): the proxy signs upstream calls itself, so
//   clients (CoS) never hold the provider key (M1 §5); else client x-api-key passes through
// - provider pinning is OpenRouter-only (other routers reject the field)
const http = require('http');
const https = require('https');
const UPSTREAM = (process.env.LLM_UPSTREAM || 'https://openrouter.ai').replace(/\/$/, '');
const UPKEY = process.env.LLM_UPSTREAM_KEY || '';
const IS_OR = /openrouter\.ai/.test(UPSTREAM);

function sanitize(obj) {
  if (Array.isArray(obj)) { obj.forEach(sanitize); return obj; }
  if (obj && typeof obj === 'object') {
    if (obj.type === 'tool_result' && 'is_error' in obj) delete obj.is_error;
    Object.values(obj).forEach(sanitize);
  }
  return obj;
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
      if (IS_OR && j.model && !j.provider) j.provider = { order: ['friendli'], allow_fallbacks: false };
      if (Array.isArray(j.messages)) sanitize(j.messages);
      out = Buffer.from(JSON.stringify(j));
    } catch (e) {}
    const up = https.request(UPSTREAM + req.url, {
      method: req.method,
      // D-31: only forward headers the client actually sent — OpenAI-style
      // clients (the CoS) send no anthropic-version, and an undefined header
      // value throws ERR_HTTP_INVALID_HEADER_VALUE and kills the process.
      headers: Object.fromEntries(Object.entries({ 'content-type': 'application/json', 'x-api-key': UPKEY || req.headers['x-api-key'], 'authorization': UPKEY ? undefined : req.headers['authorization'], 'anthropic-version': req.headers['anthropic-version'], 'accept': req.headers['accept'] }).filter(([, v]) => v !== undefined))
    }, ur => {
      res.writeHead(ur.statusCode, { 'content-type': ur.headers['content-type'] || 'application/json' });
      ur.pipe(res);
    });
    up.on('error', e => reply(502, JSON.stringify({error: String(e).slice(0,200)})));
    up.end(out);
  });
});
H.listen(9999, () => console.log('llm-proxy v3 up (sanitize) upstream=' + UPSTREAM + (UPKEY ? ' (server-side key)' : '')));
