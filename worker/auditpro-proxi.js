// auditpro-proxi — the Cloudflare Worker behind Jeremyaibuild (repo: auditpro). Build B6
// (= r100 + the B2 login check + B4 ENFORCE mode + B6's limits on the AI route; see the B2, B4 and
// B6 sections at the end of this file and docs/auth-design.md §7). With AUTH_MODE unset or
// "report" it behaves exactly as B2.
//
// The source of truth for this Worker is THIS FILE. It is deployed by pasting it into the
// Cloudflare dashboard editor (Workers & Pages → auditpro-proxi → Edit code). It contains
// NO secret values — only references to Cloudflare secrets/variables on `env`:
//
//   env.ANTHROPIC_KEY        existing — the Anthropic API key used by the AI proxy
//   env.SUPABASE_SECRET_KEY  new (r100) — a Supabase SECRET key (sb_secret_…). Bypasses RLS,
//                            which is why it lives here and never in a browser. Supabase
//                            refuses secret keys sent from a browser, so this is the only
//                            place it can work.
//   env.SUPABASE_URL         new (r100) — https://<project-ref>.supabase.co
//   env.ALLOWED_SLUGS        OPTIONAL — comma-separated venue folder names, e.g.
//                            "c_1775024388916". When set, uploads to any other folder are
//                            refused. When unset, any well-formed folder name is accepted.
//                            B4: applies in both modes, and in enforce mode it is checked BEFORE
//                            membership — a kill-switch no login can get past.
//   env.AUTH_MODE            OPTIONAL — a plain variable.
//                              unset or "report"  B2 exactly: check the caller's Supabase login
//                                                 and LOG the result, refusing nothing.
//                              "enforce"          B4: refuse unless the login is valid AND allowed,
//                                                 before any call to Anthropic or Storage.
//                              anything else      logged as unsupported and treated exactly like
//                                                 "report" (as in B2). Case and spelling count.
//                            ROLLBACK from enforce = set it back to "report" (or delete it).
//                            env.SUPABASE_URL is also what the login check trusts (issuer + keys).
//   env.SUPABASE_PUBLISHABLE_KEY  B4, a plain variable: the project's publishable key
//                            (sb_publishable_…; public by design, the same value as
//                            SUPABASE_CONFIG.key in index.html). Read ONLY in enforce mode, as the
//                            apikey on the two membership RPCs, whose Bearer is the CALLER's own
//                            token. Report mode never reads it.
//   env.ALLOWED_MODELS       B6, OPTIONAL, a plain variable: comma-separated Anthropic model ids the
//                            AI route accepts in enforce mode. Unset = the built-in list
//                            (claude-sonnet-4-6, what index.html sends). Report mode never reads it.
//
// ROUTES
//   OPTIONS  any path                     CORS preflight — as pre-r100, but B2 also allows the
//                                         Authorization header (r102 will send a login token).
//                                         Never checked, in either mode.
//   POST     /invoice-pdf?slug=…&ref=…    r100: store one invoice PDF and return its signed link
//   anything else                         the Anthropic proxy — unchanged from the pre-r100 Worker
//   In enforce mode every non-OPTIONS request passes the B4 gate first (the B4 section).
//
// The pre-r100 source was never in the repo. The Anthropic branch below reproduces the
// behaviour observed from the live Worker on 2026-11-17: OPTIONS → 200, empty body, the three
// CORS headers below; POST → the request's JSON forwarded to /v1/messages and the reply
// returned with HTTP 200 WHATEVER Anthropic's own status was (index.html:12172 relies on that
// "200 with an error envelope"); a GET → an uncaught exception (request.json() on no body).

const ANTHROPIC_URL     = 'https://api.anthropic.com/v1/messages';
const ANTHROPIC_VERSION = '2023-06-01';

const INVOICE_ROUTE   = '/invoice-pdf';
const BUCKET          = 'Invoices';
// The largest invoice in the bucket on 2026-11-17 was 93,858 bytes (14 objects, all PDF).
// 10 MB is ~110× that and leaves room for a multi-page phone scan. index.html carries the same
// number as INVOICE_UPLOAD_MAX_BYTES so it can refuse before sending; THIS is the enforcement.
const MAX_PDF_BYTES   = 10 * 1024 * 1024;
const SIGN_EXPIRES_IN = 315360000;          // 10 years, in seconds — the same as pre-r100
// What index.html's clientSlug() produces: lower-case letters, digits, underscore.
const SLUG_RE = /^[a-z0-9_]{1,64}$/;
// What index.html's invoiceStorageRef() produces (and attachInvoicePDF always produced).
// No dot, no slash, no backslash, no percent, no space: there is nothing to traverse WITH.
const REF_RE  = /^[A-Za-z0-9_-]{1,100}$/;

// B2 — Authorization is allowed so that r102's first request carrying a login token passes the
// browser's preflight. This is the only response that carries Access-Control-Allow-Headers: it
// is the only one a browser reads it from, so no other response needed (or got) a change.
const CORS_PREFLIGHT_HEADERS = {
  'Access-Control-Allow-Origin':  '*',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

export default {
  async fetch(request, env, ctx) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { headers: CORS_PREFLIGHT_HEADERS });
    }
    // B4 — enforce mode answers every other request through ONE gate (the B4 section). Report
    // mode is the B2 path below, untouched.
    if (authMode(env) === 'enforce') {
      return enforcedFetch(request, env);
    }
    // B2 — check who is calling and LOG it. This runs ALONGSIDE the request, never in front of
    // it: whatever it finds, and even if it fails outright, the request below is served
    // exactly as before. A preflight never carries a token (browsers do not send one), so it
    // is neither checked nor logged.
    reportAuth(request, env, ctx);
    const url = new URL(request.url);
    if (url.pathname === INVOICE_ROUTE) {
      return handleInvoicePdf(request, env, url);
    }
    return anthropicProxy(request, env);
  },
};

// ── The Anthropic proxy — UNCHANGED BEHAVIOUR. The four AI call sites in index.html
// (generateAIQuestions, genReportAIComments, processDumpFile, processInvoiceWithAI) post to
// the Worker's root and depend on exactly this: body forwarded as-is, reply always HTTP 200.
// B4 — `gate` is set in enforce mode ONLY, and is checked before anything is sent: the caller must
// be staff (ap_is_staff), and max_tokens must be within the cap. With no gate (report mode) this is
// exactly B2. After the gate, an allowed caller gets exactly what report mode would give.
// B6 — in enforce mode the body is also read within a byte cap, and the request must be what the
// app sends: an allowed model, no field but model, max_tokens and messages, one user message, and
// text within a cap (the B6 section). Report mode reads it exactly as B2 did.
async function anthropicProxy(request, env, gate) {
  if (gate) {
    const refused = await requireStaff(env, gate);
    if (refused) return refused;
  }
  let body;
  if (gate) {
    const read = await readAiBody(request, gate);
    if (read.refused) return read.refused;
    body = read.body;
    const refused = refuseMaxTokens(body, gate) || refuseAiRequest(body, env, gate);
    if (refused) return refused;
  } else {
    body = await request.json();
  }
  const response = await fetch(ANTHROPIC_URL, {
    method: 'POST',
    headers: {
      'Content-Type':      'application/json',
      'x-api-key':         env.ANTHROPIC_KEY,
      'anthropic-version': ANTHROPIC_VERSION,
    },
    body: JSON.stringify(body),
  });
  const data = await response.json();
  return new Response(JSON.stringify(data), {
    headers: { 'Content-Type': 'application/json', 'Access-Control-Allow-Origin': '*' },
  });
}

// ── r100 — the invoice PDF route. There is no user auth, so nothing the browser sends can
// be a secret. The route is therefore made NARROW rather than trusted: it accepts one thing
// (a PDF of bounded size), writes it to one place (Invoices/<slug>/<ref>.pdf, a path IT
// builds from two validated tokens), and signs only the path it has just written. The
// client never supplies a path, a bucket, a header for Supabase or an expiry.
// B4 — `gate` is set in enforce mode ONLY (see the membership check below). With no gate (report
// mode) this is exactly B2, and every check here runs unchanged in both modes.
async function handleInvoicePdf(request, env, url, gate) {
  if (request.method !== 'POST') {
    return fail(405, 'method_not_allowed', 'Use POST to upload an invoice PDF.');
  }

  const supabaseUrl = String(env.SUPABASE_URL || '').trim().replace(/\/+$/, '');
  const secret      = String(env.SUPABASE_SECRET_KEY || '').trim();
  if (!secret || !/^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(supabaseUrl)) {
    return fail(500, 'not_configured',
      'The Worker is not configured for uploads: SUPABASE_SECRET_KEY must be set, and ' +
      'SUPABASE_URL must look like https://<project>.supabase.co.');
  }

  // Exactly two query parameters, each exactly once. Anything else is refused rather than
  // ignored, so a caller can never smuggle in a second meaning.
  const params = [...url.searchParams.keys()];
  if (params.length !== 2 || url.searchParams.getAll('slug').length !== 1 ||
      url.searchParams.getAll('ref').length !== 1) {
    return fail(400, 'bad_request', 'Expected exactly ?slug=<venue>&ref=<invoice>.');
  }
  const slug = url.searchParams.get('slug');
  const ref  = url.searchParams.get('ref');
  if (!SLUG_RE.test(slug)) {
    return fail(400, 'bad_slug', 'The venue folder must be 1-64 characters of a-z, 0-9 or _.');
  }
  if (!REF_RE.test(ref)) {
    return fail(400, 'bad_ref', 'The invoice reference must be 1-100 characters of A-Z, a-z, 0-9, _ or -.');
  }
  const allowed = String(env.ALLOWED_SLUGS || '').split(',').map(s => s.trim()).filter(Boolean);
  if (allowed.length && !allowed.includes(slug)) {
    return fail(403, 'slug_not_allowed', 'Uploads are not enabled for venue folder "' + slug + '".');
  }
  // B4 — enforce mode only: may this login work at THIS venue? Asked fresh on every upload, after
  // the cheap local checks and ALLOWED_SLUGS, and before the body is read or Storage is called.
  if (gate) {
    const refused = await requireCanWork(env, gate, slug);
    if (refused) return refused;
  }

  const contentType = (request.headers.get('Content-Type') || '').split(';')[0].trim().toLowerCase();
  if (contentType !== 'application/pdf') {
    return fail(415, 'not_pdf', 'Only application/pdf is accepted.');
  }
  const declared = request.headers.get('Content-Length');
  if (declared !== null && (!/^\d+$/.test(declared) || Number(declared) > MAX_PDF_BYTES)) {
    return fail(413, 'too_large', 'The file is over the ' + mb(MAX_PDF_BYTES) + ' MB limit.');
  }
  // The declared length is a claim; the byte count is enforced while reading, so a body sent
  // without (or lying about) Content-Length is still cut off at the cap.
  const bytes = await readCapped(request.body, MAX_PDF_BYTES);
  if (bytes === null) {
    return fail(413, 'too_large', 'The file is over the ' + mb(MAX_PDF_BYTES) + ' MB limit.');
  }
  if (!bytes.length) {
    return fail(400, 'empty', 'The upload was empty.');
  }
  if (!isPdfMagic(bytes)) {
    return fail(415, 'not_pdf', 'The file does not start with %PDF- — it is not a PDF.');
  }

  const path = slug + '/' + ref + '.pdf';
  // FIX 3 — headers are BUILT, never copied. Nothing from `request.headers` reaches Supabase:
  // a forwarded browser User-Agent makes Supabase refuse the secret key with 401, and a
  // forwarded apikey/Authorization/x-upsert would let the caller choose its own credentials or
  // semantics. Authorization repeats the apikey value, which Supabase accepts for non-JWT keys.
  const auth = { 'apikey': secret, 'Authorization': 'Bearer ' + secret };

  let upload;
  try {
    upload = await fetch(supabaseUrl + '/storage/v1/object/' + BUCKET + '/' + path, {
      method:  'POST',
      headers: { ...auth, 'Content-Type': 'application/pdf', 'x-upsert': 'true' },
      body:    bytes,
    });
  } catch (e) {
    return fail(502, 'storage_unreachable', 'Supabase Storage could not be reached: ' + errText(e));
  }
  if (!upload.ok) {
    return fail(502, 'storage_rejected_upload',
      'Supabase Storage refused the upload (HTTP ' + upload.status + '): ' + await bodyText(upload),
      upload.status);
  }

  let sign;
  try {
    sign = await fetch(supabaseUrl + '/storage/v1/object/sign/' + BUCKET + '/' + path, {
      method:  'POST',
      headers: { ...auth, 'Content-Type': 'application/json' },
      body:    JSON.stringify({ expiresIn: SIGN_EXPIRES_IN }),
    });
  } catch (e) {
    return fail(502, 'storage_unreachable',
      'The PDF was stored, but Supabase Storage could not be reached to sign its link: ' + errText(e));
  }
  if (!sign.ok) {
    return fail(502, 'storage_rejected_sign',
      'The PDF was stored, but Supabase Storage refused to sign its link (HTTP ' + sign.status + '): ' +
      await bodyText(sign), sign.status);
  }
  const signed = await sign.json().catch(() => null);
  const rel    = signed && typeof signed.signedURL === 'string' ? signed.signedURL : '';
  const link   = supabaseUrl + (rel.startsWith('/storage/v1/') ? '' : '/storage/v1') + rel;
  // Only a link to the path just written is ever returned.
  if (!rel || !link.startsWith(supabaseUrl + '/storage/v1/object/sign/' + BUCKET + '/' + path + '?')) {
    return fail(502, 'bad_signed_url', 'Supabase Storage did not return a signed link for ' + BUCKET + '/' + path + '.');
  }

  return reply(200, { ok: true, path: BUCKET + '/' + path, url: link, bytes: bytes.length });
}

async function readCapped(stream, max) {
  if (!stream) return new Uint8Array(0);
  const reader = stream.getReader();
  const chunks = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > max) {
      try { await reader.cancel(); } catch (e) { /* already closed */ }
      return null;
    }
    chunks.push(value);
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) { out.set(chunk, offset); offset += chunk.byteLength; }
  return out;
}

function isPdfMagic(bytes) {
  // %PDF-
  return bytes.length >= 5 && bytes[0] === 0x25 && bytes[1] === 0x50 && bytes[2] === 0x44 &&
         bytes[3] === 0x46 && bytes[4] === 0x2d;
}

function mb(n) { return Math.round(n / 1048576); }

function errText(e) { return (e && e.message) ? e.message : String(e); }

async function bodyText(res) {
  try { return (await res.text()).slice(0, 300); } catch (e) { return '(no body)'; }
}

function fail(status, error, message, upstreamStatus) {
  const body = { ok: false, error, message };
  if (upstreamStatus) body.upstreamStatus = upstreamStatus;
  return reply(status, body);
}

function reply(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type':                'application/json',
      'Access-Control-Allow-Origin': '*',
      'Cache-Control':               'no-store',
    },
  });
}

// ═══════════════════════════════════════════════════════════════════════════════════════════
// B2 — LOGIN CHECK, REPORT ONLY (docs/auth-design.md §7)
//
// Nothing below can refuse, delay or change a request. reportAuth() starts the check, hands it
// to ctx.waitUntil and returns at once; the request is then served by the unchanged code above.
// Each checked request produces exactly ONE log line:
//
//   [auth] mode=report route=anthropic auth=missing
//   [auth] mode=report route=invoice-pdf auth=ok sub=<the user's id>
//   [auth] mode=report route=anthropic auth=invalid reason=bad_signature
//   [auth] mode=report route=anthropic auth=expired
//
// The token is NEVER logged, nor any part of it, nor anything read out of a token that has not
// passed every check: a reason is always one of the fixed words below, and sub is logged only
// from a fully verified token, after it has matched the UUID pattern.
//
// A token is "ok" only if ALL of this holds (§7):
//   - the header is "Authorization: Bearer <jwt>";
//   - its alg is ES256 and its kid is a key in the project's JWKS
//     (SUPABASE_URL + /auth/v1/.well-known/jwks.json);
//   - the signature verifies (ECDSA P-256 / SHA-256, WebCrypto, no imports);
//   - iss = SUPABASE_URL + /auth/v1; aud includes "authenticated"; role = "authenticated";
//   - exp is in the future; iat is not in the future; sub is a UUID; is_anonymous is not true.
// A signature-valid token that fails only on exp is "expired"; any other failure is "invalid".
//
// reasons: not_bearer · malformed · alg · no_kid · not_configured · jwks_unavailable ·
//          unknown_kid · bad_signature · iss · aud · role · sub · anonymous · iat · exp · internal
// ═══════════════════════════════════════════════════════════════════════════════════════════

const JWKS_PATH       = '/auth/v1/.well-known/jwks.json';
const JWKS_TTL_MS     = 10 * 60 * 1000;   // a fetched key set is trusted for 10 minutes, no longer
const JWKS_MIN_GAP_MS = 60 * 1000;        // and fetched at most once a minute, however many unknown kids arrive
const JWKS_TIMEOUT_MS = 5000;
// Supabase's and Cloudflare's clocks can differ by a second or two, so a token issued "now" must
// not read as issued in the future. exp gets NO leeway.
const IAT_LEEWAY_S    = 30;
const SUPABASE_URL_RE = /^https:\/\/[a-z0-9-]+\.supabase\.co$/;   // the rule handleInvoicePdf applies
const UUID_RE         = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const B64URL_RE       = /^[A-Za-z0-9_-]+$/;

// The key set, cached per Worker instance. A new deploy starts new instances with an empty cache.
let jwksCache = { url: '', keys: new Map(), fetchedAt: 0, triedAt: 0, inflight: null };

function reportAuth(request, env, ctx) {
  let job;
  try {
    const route = new URL(request.url).pathname === INVOICE_ROUTE ? 'invoice-pdf' : 'anthropic';
    job = checkAuth(request, env, Date.now())
      .catch(() => ({ result: 'invalid', reason: 'internal' }))
      .then((a) => console.log(authLine(env, route, a)))
      .catch(() => {});
  } catch (e) {
    return;   // the check must never be able to break the request
  }
  if (ctx && typeof ctx.waitUntil === 'function') ctx.waitUntil(job);
}

function authLine(env, route, a) {
  const requested = env.AUTH_MODE == null ? '' : String(env.AUTH_MODE).trim();
  let line = '[auth] mode=report';
  if (requested !== '' && requested !== 'report') {
    // This build only reports. Any other value is named in the log and changes nothing.
    line += ' unsupported_auth_mode=' + (requested.replace(/[^A-Za-z0-9_-]/g, '').slice(0, 20) || '?');
  }
  line += ' route=' + route + ' auth=' + a.result;
  if (a.reason) line += ' reason=' + a.reason;
  if (a.result === 'ok') line += ' sub=' + a.sub;
  return line;
}

async function checkAuth(request, env, now) {
  const header = request.headers.get('Authorization');
  if (header === null || header.trim() === '') return { result: 'missing' };
  const m = /^Bearer +(\S+)$/i.exec(header.trim());
  if (!m) return invalid('not_bearer');
  const parts = m[1].split('.');
  if (parts.length !== 3 || !parts.every((p) => B64URL_RE.test(p))) return invalid('malformed');
  const head   = jsonPart(parts[0]);
  const claims = jsonPart(parts[1]);
  if (!head || !claims) return invalid('malformed');
  // Only ES256 is ever verified, and only with ECDSA, so no other alg can be smuggled in.
  if (head.alg !== 'ES256') return invalid('alg');
  if (typeof head.kid !== 'string' || head.kid === '') return invalid('no_kid');

  const supabaseUrl = String(env.SUPABASE_URL || '').trim().replace(/\/+$/, '');
  if (!SUPABASE_URL_RE.test(supabaseUrl)) return invalid('not_configured');
  const found = await jwksKey(supabaseUrl, head.kid, now);
  if (!found.key) return invalid(found.reason);

  const sig = b64urlBytes(parts[2]);
  if (!sig || sig.length !== 64) return invalid('bad_signature');
  const signedPart = new TextEncoder().encode(parts[0] + '.' + parts[1]);
  const genuine = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, found.key, sig, signedPart);
  if (!genuine) return invalid('bad_signature');

  // Only a token the project really signed gets this far. Now check what it says.
  const nowS = now / 1000;
  if (claims.iss !== supabaseUrl + '/auth/v1') return invalid('iss');
  const aud = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  if (!aud.includes('authenticated')) return invalid('aud');
  if (claims.role !== 'authenticated') return invalid('role');
  if (typeof claims.sub !== 'string' || !UUID_RE.test(claims.sub)) return invalid('sub');
  if (claims.is_anonymous === true) return invalid('anonymous');
  if (typeof claims.iat !== 'number' || !Number.isFinite(claims.iat) || claims.iat > nowS + IAT_LEEWAY_S) {
    return invalid('iat');
  }
  if (typeof claims.exp !== 'number' || !Number.isFinite(claims.exp)) return invalid('exp');
  if (claims.exp <= nowS) return { result: 'expired' };
  // token: for B4's membership RPCs only (the caller's own token, sent back to Supabase as their
  // Bearer). It is never logged: authLine and enforceLine print result, reason and sub only.
  return { result: 'ok', sub: claims.sub.toLowerCase(), token: m[1] };
}

// → { key } or { reason: 'jwks_unavailable' | 'unknown_kid' }
async function jwksKey(supabaseUrl, kid, now) {
  const url = supabaseUrl + JWKS_PATH;
  if (jwksCache.url !== url) {
    jwksCache = { url, keys: new Map(), fetchedAt: 0, triedAt: 0, inflight: null };
  }
  const c = jwksCache;
  const fresh = () => c.fetchedAt > 0 && now - c.fetchedAt < JWKS_TTL_MS;
  if (c.inflight) {
    await c.inflight;                       // another request is already fetching: share it
  } else if (!(fresh() && c.keys.has(kid)) && (c.triedAt === 0 || now - c.triedAt >= JWKS_MIN_GAP_MS)) {
    await refreshJwks(c, now);              // stale, or an unknown kid — at most once a minute
  }
  if (!fresh()) return { reason: 'jwks_unavailable' };
  return c.keys.has(kid) ? { key: c.keys.get(kid) } : { reason: 'unknown_kid' };
}

function refreshJwks(c, now) {
  c.triedAt = now;
  const job = (async () => {
    try {
      // Headers are BUILT, never copied: nothing from the caller's request goes to Supabase.
      const res = await fetch(c.url, {
        headers: { 'Accept': 'application/json' },
        signal:  AbortSignal.timeout(JWKS_TIMEOUT_MS),
      });
      if (!res.ok) return;
      const body = await res.json();
      const keys = new Map();
      for (const k of (body && Array.isArray(body.keys)) ? body.keys : []) {
        if (!k || k.kty !== 'EC' || k.crv !== 'P-256' || typeof k.kid !== 'string' || k.kid === '') continue;
        if ((k.alg !== undefined && k.alg !== 'ES256') || (k.use !== undefined && k.use !== 'sig')) continue;
        try {
          keys.set(k.kid, await crypto.subtle.importKey('jwk', { kty: 'EC', crv: 'P-256', x: k.x, y: k.y },
            { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']));
        } catch (e) { /* a malformed key is skipped, not fatal */ }
      }
      c.keys = keys;
      c.fetchedAt = now;
    } catch (e) {
      /* unreachable, timed out or not JSON: the cache is left alone and goes stale on schedule */
    }
  })();
  c.inflight = job;
  job.then(() => { if (c.inflight === job) c.inflight = null; });
  return job;
}

function b64urlBytes(s) {
  try {
    const bin = atob(s.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((s.length + 3) % 4));
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  } catch (e) { return null; }
}

function jsonPart(s) {
  const bytes = b64urlBytes(s);
  if (!bytes) return null;
  try {
    const v = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
    return v && typeof v === 'object' && !Array.isArray(v) ? v : null;
  } catch (e) { return null; }
}

function invalid(reason) { return { result: 'invalid', reason }; }

// ═══════════════════════════════════════════════════════════════════════════════════════════
// B4 — ENFORCE (docs/auth-design.md §7). Only when AUTH_MODE is exactly "enforce".
//
// Every request except a preflight passes ONE gate, in this order, and is refused at the first
// failure. Nothing reaches Anthropic or Storage until the gate has said yes.
//
//   1. The login — checkAuth above, the SAME rules B2 logs (not a re-derivation of them):
//        missing                          → 401 auth_required
//        expired                          → 401 token_expired   r102+ renews the login and retries
//                                                              ONCE on exactly this (workerFetch)
//        invalid, any other reason        → 401 token_invalid
//      …except when the Worker could not check the login at all, which is not the token's fault:
//        jwks_unavailable, internal       → 503 auth_check_failed
//        not_configured (SUPABASE_URL)    → 500 not_configured
//   2. Membership, asked of Supabase with the CALLER's own token (apikey = SUPABASE_PUBLISHABLE_KEY):
//        AI route      ap_is_staff(), remembered per user for 5 minutes (a yes or a no; a failure
//                      is never remembered)
//        /invoice-pdf  ap_can_work(slug), asked on EVERY upload, after ALLOWED_SLUGS
//      Only a literal JSON true is yes. A literal false → 403 not_a_member. The RPC unreachable,
//      timed out, answering non-2xx, or answering anything but true/false → 503
//      membership_check_failed: fail CLOSED, and the log line says why. SUPABASE_PUBLISHABLE_KEY
//      missing or malformed → 500 not_configured, and nothing is sent.
//   3. AI route only: max_tokens must be a whole number from 1 to MAX_TOKENS_CAP. The app's
//      largest is 2000 (the two invoice readers; the others send 1000 and 1600). Missing or not a
//      whole number → 400 bad_max_tokens; over the cap → 400 max_tokens_over_cap.
//      B6: before this the body is read within a byte cap (413 too_large; 400 bad_json), and
//      after it the request must be the shape the app sends (the B6 section).
//
// After the gate, the request is served by the SAME code report mode uses, so an allowed caller
// gets byte-for-byte what report mode would give, and every /invoice-pdf check runs unchanged.
// Refusals carry the same headers as every other Worker error (JSON, ACAO *, no-store), so the
// browser can read them; a 401 also carries WWW-Authenticate. CORS is unchanged.
//
// ONE log line per request. The token, any part of it, and the key are never logged:
//   [auth] mode=enforce route=<anthropic|invoice-pdf> auth=<ok sub=<uuid>|missing|expired|invalid reason=<word>>
//          [check=<is_staff|can_work> member=<yes|no|error>[ cache=<hit|miss>][ why=<word>]]
//          status=<http status|threw>[ error=<code>]
//   why: not_configured · rpc_unreachable · rpc_timeout · rpc_http_<status> · rpc_bad_answer
// ═══════════════════════════════════════════════════════════════════════════════════════════

const MAX_TOKENS_CAP     = 4096;             // about twice the largest the app sends (2000)
const RPC_TIMEOUT_MS     = 5000;
const STAFF_CACHE_TTL_MS = 5 * 60 * 1000;    // an ap_is_staff answer is reused for 5 minutes, no longer
const STAFF_CACHE_MAX    = 500;
const PUBLISHABLE_KEY_RE = /^sb_publishable_[A-Za-z0-9_-]+$/;

// Per Worker instance, like the key set: sub → { yes, at }. A new deploy starts with it empty.
let staffCache = new Map();

// The B2 reading of AUTH_MODE, plus exactly one new value.
function authMode(env) {
  const requested = env.AUTH_MODE == null ? '' : String(env.AUTH_MODE).trim();
  return requested === 'enforce' ? 'enforce' : 'report';
}

async function enforcedFetch(request, env) {
  const url   = new URL(request.url);
  const route = url.pathname === INVOICE_ROUTE ? 'invoice-pdf' : 'anthropic';
  const log   = { route, auth: null, check: '', member: '', cache: '', why: '', status: '', error: '' };
  try {
    const res = await enforcedServe(request, env, url, route, log);
    log.status = String(res.status);
    return res;
  } finally {
    console.log(enforceLine(log));
  }
}

async function enforcedServe(request, env, url, route, log) {
  const now = Date.now();
  let a;
  try {
    a = await checkAuth(request, env, now);
  } catch (e) {
    a = { result: 'invalid', reason: 'internal' };   // as B2's reportAuth classifies a throw
  }
  log.auth = a;
  if (a.result !== 'ok') return tokenRefusal(a, log);
  const gate = { sub: a.sub, token: a.token, now, log };
  return route === 'invoice-pdf'
    ? handleInvoicePdf(request, env, url, gate)
    : anthropicProxy(request, env, gate);
}

function tokenRefusal(a, log) {
  if (a.result === 'missing') {
    return refuse(log, 401, 'auth_required', 'Sign in first: this request carries no login token.', 'Bearer');
  }
  if (a.result === 'expired') {
    return refuse(log, 401, 'token_expired', 'The sign-in has expired. Renew it and send the request again.',
      'Bearer error="invalid_token"');
  }
  if (a.reason === 'not_configured') {
    return refuse(log, 500, 'not_configured',
      'The Worker is not configured to check logins: SUPABASE_URL must look like https://<project>.supabase.co.');
  }
  if (a.reason === 'jwks_unavailable' || a.reason === 'internal') {
    return refuse(log, 503, 'auth_check_failed',
      'The Worker could not check the sign-in just now, so nothing was sent. Try again in a minute.');
  }
  return refuse(log, 401, 'token_invalid', 'The login token was not accepted.', 'Bearer error="invalid_token"');
}

// The ONE way the gate refuses: the r100 error shape (fail), plus a WWW-Authenticate on a 401.
function refuse(log, status, error, message, wwwAuthenticate) {
  log.error = error;
  const res = fail(status, error, message);
  if (wwwAuthenticate) res.headers.set('WWW-Authenticate', wwwAuthenticate);
  return res;
}

// AI route: the owner, or an auditor at any venue (design §2). → null (allowed) or a refusal.
async function requireStaff(env, gate) {
  const log = gate.log;
  log.check = 'is_staff';
  const hit = staffCache.get(gate.sub);
  let yes;
  if (hit && gate.now >= hit.at && gate.now - hit.at < STAFF_CACHE_TTL_MS) {
    log.cache = 'hit';
    yes = hit.yes;
  } else {
    log.cache = 'miss';
    const r = await membershipRpc(env, gate.token, 'ap_is_staff', {});
    if (r.why) return membershipFailure(log, r.why);
    yes = r.yes;
    staffCache.delete(gate.sub);                        // re-insert, so the oldest entry is first
    staffCache.set(gate.sub, { yes, at: gate.now });
    while (staffCache.size > STAFF_CACHE_MAX) staffCache.delete(staffCache.keys().next().value);
  }
  log.member = yes ? 'yes' : 'no';
  if (yes) return null;
  return refuse(log, 403, 'not_a_member',
    'This login is not the owner or an auditor at any venue, so it cannot use the AI features.');
}

// /invoice-pdf: may this login work at THIS venue (design §2)? Never remembered. → null or a refusal.
async function requireCanWork(env, gate, slug) {
  const log = gate.log;
  log.check = 'can_work';
  const r = await membershipRpc(env, gate.token, 'ap_can_work', { p_slug: slug });
  if (r.why) return membershipFailure(log, r.why);
  log.member = r.yes ? 'yes' : 'no';
  if (r.yes) return null;
  // slug has passed SLUG_RE by now, so it is safe to name.
  return refuse(log, 403, 'not_a_member',
    'This login cannot work at venue "' + slug + '", so it cannot store invoices there.');
}

function membershipFailure(log, why) {
  log.member = 'error';
  log.why = why;
  if (why === 'not_configured') {
    return refuse(log, 500, 'not_configured',
      'The Worker is not configured to check access: SUPABASE_PUBLISHABLE_KEY must be set to the ' +
      'project\'s publishable key (sb_publishable_…). Nothing was sent.');
  }
  return refuse(log, 503, 'membership_check_failed',
    'The Worker could not check this login\'s access just now, so nothing was sent. Try again in a minute.');
}

// Ask one B1 RPC about the CALLER. → { yes: true } | { yes: false } | { why: <word> }. Never throws.
async function membershipRpc(env, token, fn, args) {
  const supabaseUrl = String(env.SUPABASE_URL || '').trim().replace(/\/+$/, '');
  const key         = String(env.SUPABASE_PUBLISHABLE_KEY || '').trim();
  if (!SUPABASE_URL_RE.test(supabaseUrl) || !PUBLISHABLE_KEY_RE.test(key)) return { why: 'not_configured' };
  let res;
  try {
    // Headers are BUILT, never copied: nothing from the caller's request reaches Supabase except
    // the token checkAuth has just verified, so the answer is about THIS login and no other.
    res = await fetch(supabaseUrl + '/rest/v1/rpc/' + fn, {
      method:  'POST',
      headers: {
        'apikey':        key,
        'Authorization': 'Bearer ' + token,
        'Content-Type':  'application/json',
        'Accept':        'application/json',
      },
      body:   JSON.stringify(args),
      signal: AbortSignal.timeout(RPC_TIMEOUT_MS),
    });
  } catch (e) {
    return { why: e && e.name === 'TimeoutError' ? 'rpc_timeout' : 'rpc_unreachable' };
  }
  if (!res.ok) {
    if (res.body) res.body.cancel().catch(() => {});
    return { why: 'rpc_http_' + (/^\d{3}$/.test(String(res.status)) ? res.status : 'other') };
  }
  let text;
  try {
    text = await res.text();
  } catch (e) {
    return { why: e && e.name === 'TimeoutError' ? 'rpc_timeout' : 'rpc_unreachable' };
  }
  let answer;
  try { answer = JSON.parse(text); } catch (e) { return { why: 'rpc_bad_answer' }; }
  if (answer === true)  return { yes: true };
  if (answer === false) return { yes: false };
  return { why: 'rpc_bad_answer' };
}

// AI route: bound the size of an answer (and so its cost). → null (within the cap) or a refusal.
function refuseMaxTokens(body, gate) {
  const n = body && typeof body === 'object' && !Array.isArray(body) ? body.max_tokens : undefined;
  if (!Number.isInteger(n) || n < 1) {
    return refuse(gate.log, 400, 'bad_max_tokens',
      'max_tokens must be a whole number from 1 to ' + MAX_TOKENS_CAP + '.');
  }
  if (n > MAX_TOKENS_CAP) {
    return refuse(gate.log, 400, 'max_tokens_over_cap',
      'max_tokens is ' + n + '; this Worker allows at most ' + MAX_TOKENS_CAP + '.');
  }
  return null;
}

// ═══════════════════════════════════════════════════════════════════════════════════════════
// B6 — WHAT THE AI ROUTE ACCEPTS (docs/auth-design.md §7 "B6"). Enforce mode only, after the login
// and staff checks, so a caller who is not signed in, or not staff, still gets the B4 refusal first.
//
// The four AI call sites in index.html (generateAIQuestions, genReportAIComments, processDumpFile,
// processInvoiceWithAI) all send exactly { model: 'claude-sonnet-4-6', max_tokens, messages: [ONE
// user message] }, whose content is the prompt as a string, or [the invoice file (an image or
// PDF, base64), the prompt as a text block]. Anything else is refused before Anthropic is called:
//   body over MAX_AI_BODY_BYTES (Content-Length, then the bytes read)  → 413 too_large
//   not JSON                                                           → 400 bad_json
//   (then B4's max_tokens check, unchanged)
//   model not in the allowed list                                      → 400 model_not_allowed
//   a field other than model, max_tokens, messages (tools, system, …)  → 400 field_not_allowed
//   not exactly one user message of that shape                         → 400 bad_messages
//   text over MAX_AI_TEXT_CHARS, all text parts together               → 400 text_over_cap
// Why: an owner's or auditor's login could otherwise use this Worker as a general Anthropic proxy
// on the venue's credit: any model at any price, server tools billed per use (web search), long
// multi-turn histories. The Anthropic console's monthly spend limit (set by Jeremy, 18 Dec 2026)
// stays the backstop; there is no rate limit here.
//
// env.ALLOWED_MODELS  OPTIONAL, a plain variable: comma-separated model ids. When set it REPLACES
//                     the built-in list, so a model change in index.html can be matched without
//                     pasting new code here. A typo refuses every AI call (400 model_not_allowed,
//                     naming the model): fail closed, and visible.
// ═══════════════════════════════════════════════════════════════════════════════════════════

const DEFAULT_ALLOWED_MODELS = ['claude-sonnet-4-6'];   // what all four call sites send (index.html)
// The largest file the app can store is 10 MB (MAX_PDF_BYTES); as base64 that is 13.3 MiB, plus the
// prompt. Anthropic's own request limit is 32 MB.
const MAX_AI_BODY_BYTES      = 15 * 1024 * 1024;
// Every text part together. The app's prompts are a few thousand characters: the longest, the
// report commentary, lists at most 7 categories, 5 loss leaders and 12 + 12 product names.
const MAX_AI_TEXT_CHARS      = 100000;
const AI_FIELDS              = ['max_tokens', 'messages', 'model'];

function allowedModels(env) {
  const set = String(env.ALLOWED_MODELS || '').split(',').map(s => s.trim()).filter(Boolean);
  return set.length ? set : DEFAULT_ALLOWED_MODELS;
}

// → { body } or { refused }. The declared length is a claim; the byte count is enforced while
// reading, as on the upload route.
async function readAiBody(request, gate) {
  const tooLarge = () => refuse(gate.log, 413, 'too_large',
    'The request is over the ' + mb(MAX_AI_BODY_BYTES) + ' MB limit for the AI route.');
  const declared = request.headers.get('Content-Length');
  if (declared !== null && (!/^\d+$/.test(declared) || Number(declared) > MAX_AI_BODY_BYTES)) {
    return { refused: tooLarge() };
  }
  const bytes = await readCapped(request.body, MAX_AI_BODY_BYTES);
  if (bytes === null) return { refused: tooLarge() };
  try {
    return { body: JSON.parse(new TextDecoder().decode(bytes)) };
  } catch (e) {
    return { refused: refuse(gate.log, 400, 'bad_json', 'The request body is not JSON.') };
  }
}

// AI route: is this the request the app sends? → null (yes) or a refusal. body is a plain object
// here: refuseMaxTokens has already refused anything else.
function refuseAiRequest(body, env, gate) {
  const models = allowedModels(env);
  if (typeof body.model !== 'string' || !models.includes(body.model)) {
    return refuse(gate.log, 400, 'model_not_allowed',
      'The model ' + JSON.stringify(String(body.model).slice(0, 80)) + ' is not allowed here. Allowed: ' + models.join(', ') + '.');
  }
  const extra = Object.keys(body).filter(k => !AI_FIELDS.includes(k));
  if (extra.length) {
    return refuse(gate.log, 400, 'field_not_allowed',
      'This Worker accepts only model, max_tokens and messages. Not accepted: ' +
      extra.slice(0, 5).map(k => JSON.stringify(k.slice(0, 40))).join(', ') + '.');
  }
  const badMessages = () => refuse(gate.log, 400, 'bad_messages',
    'messages must be exactly one user message: the prompt as text, or one image or PDF (base64) with the prompt.');
  const isObj = v => v !== null && typeof v === 'object' && !Array.isArray(v);
  const only  = (o, keys) => Object.keys(o).length === keys.length && keys.every(k => k in o);
  const m = body.messages;
  if (!Array.isArray(m) || m.length !== 1 || !isObj(m[0]) || !only(m[0], ['role', 'content']) || m[0].role !== 'user') {
    return badMessages();
  }
  const content = m[0].content;
  let text = 0;
  if (typeof content === 'string') {
    text = content.length;
  } else if (Array.isArray(content) && content.length >= 1 && content.length <= 2) {
    let files = 0;
    for (const b of content) {
      if (isObj(b) && b.type === 'text' && only(b, ['type', 'text']) && typeof b.text === 'string') {
        text += b.text.length;
      } else if (isObj(b) && (b.type === 'image' || b.type === 'document') && only(b, ['type', 'source']) &&
                 isObj(b.source) && only(b.source, ['type', 'media_type', 'data']) && b.source.type === 'base64' &&
                 typeof b.source.media_type === 'string' && typeof b.source.data === 'string') {
        files++;
      } else {
        return badMessages();
      }
    }
    if (files > 1) return badMessages();
  } else {
    return badMessages();
  }
  if (text > MAX_AI_TEXT_CHARS) {
    return refuse(gate.log, 400, 'text_over_cap',
      'The prompt is ' + text + ' characters; this Worker allows at most ' + MAX_AI_TEXT_CHARS + '.');
  }
  return null;
}

function enforceLine(log) {
  const a = log.auth || { result: 'invalid', reason: 'internal' };
  let line = '[auth] mode=enforce route=' + log.route + ' auth=' + a.result;
  if (a.reason) line += ' reason=' + a.reason;
  if (a.result === 'ok') line += ' sub=' + a.sub;
  if (log.check) {
    line += ' check=' + log.check + ' member=' + (log.member || 'unknown');
    if (log.cache) line += ' cache=' + log.cache;
    if (log.why) line += ' why=' + log.why;
  }
  line += ' status=' + (log.status || 'threw');
  if (log.error) line += ' error=' + log.error;
  return line;
}
