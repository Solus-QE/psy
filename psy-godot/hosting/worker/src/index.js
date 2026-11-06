// psy — secret.cesure.xyz (Cloudflare Worker)
//
//   /                    downloads page            } behind Cloudflare Access (invited emails);
//   /downloads/<file>    desktop builds            } the Worker also verifies the Access JWT itself,
//   /link?c=CODE         "connect your game" page  } so a misconfigured Access app still fails closed
//   /dapi/link?c=CODE    the game collects its token (Access-bypassed; the code is the secret)
//   /dapi/voice/*        the desktop game's API    } Access-bypassed; our own signed per-player token,
//   /dapi/memory/*                                 } allowlisted endpoints only, forwarded to the home
//                                                    PC through the tunnel with an Access service token
//
// No API key ever passes through here: the keys stay on the home PC.

import ALLOW from "../../allowlist.json";
import { TOKEN_DAYS, allowed, b64u, signToken, verifyToken } from "./lib.js";

const LINK_TTL = 300;
const enc = new TextEncoder();

// --- small helpers ---------------------------------------------------------------------

const SECURITY_HEADERS = {
  "X-Robots-Tag": "noindex, nofollow, noarchive",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
  "X-Frame-Options": "DENY",
};

function respond(body, status = 200, headers = {}) {
  return new Response(body, { status, headers: { ...SECURITY_HEADERS, ...headers } });
}

function json(obj, status = 200) {
  return respond(JSON.stringify(obj), status, { "Content-Type": "application/json", "Cache-Control": "no-store" });
}

function html(body, status = 200) {
  return respond(body, status, {
    "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store",
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'",
  });
}

function esc(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

// --- Cloudflare Access JWT (browser routes) ----------------------------------------------

let certCache = { at: 0, keys: [] };

async function accessKeys(team) {
  if (Date.now() - certCache.at < 3600_000 && certCache.keys.length) return certCache.keys;
  const r = await fetch(`https://${team}/cdn-cgi/access/certs`);
  const d = await r.json();
  certCache = { at: Date.now(), keys: d.keys || [] };
  return certCache.keys;
}

// The signed-in player's email, or null. Fails closed when Access is not configured.
async function accessEmail(request, env) {
  const host = new URL(request.url).hostname;
  if (env.DEV_EMAIL && (host === "127.0.0.1" || host === "localhost")) return env.DEV_EMAIL; // `wrangler dev` only
  const jwt = request.headers.get("Cf-Access-Jwt-Assertion");
  if (!jwt || !env.ACCESS_AUD || !env.ACCESS_TEAM) return null;
  const [h, p, s] = jwt.split(".");
  if (!h || !p || !s) return null;
  let header, claims;
  try {
    header = JSON.parse(new TextDecoder().decode(b64u.dec(h)));
    claims = JSON.parse(new TextDecoder().decode(b64u.dec(p)));
  } catch {
    return null;
  }
  const jwk = (await accessKeys(env.ACCESS_TEAM)).find((k) => k.kid === header.kid);
  if (!jwk || header.alg !== "RS256") return null;
  const key = await crypto.subtle.importKey("jwk", jwk, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
  const valid = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, b64u.dec(s), enc.encode(`${h}.${p}`));
  const aud = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  if (!valid || !aud.includes(env.ACCESS_AUD) || (claims.exp || 0) * 1000 < Date.now()) return null;
  return typeof claims.email === "string" ? claims.email : null;
}

// --- soft per-player rate limit (per isolate) --------------------------------------------

const hits = new Map();
function rateLimited(key, perMinute) {
  const now = Date.now();
  const h = hits.get(key) || { t: now, n: 0 };
  if (now - h.t > 60_000) { h.t = now; h.n = 0; }
  h.n += 1;
  hits.set(key, h);
  if (hits.size > 5000) hits.clear();
  return h.n > perMinute;
}

// --- pages -------------------------------------------------------------------------------

const STYLE = `body{background:#0b0a0d;color:#d8d2c4;font:17px/1.6 Georgia,serif;max-width:640px;margin:10vh auto;padding:0 16px}
a{color:#e0b46a}h1{font-weight:normal;letter-spacing:.08em}small{color:#8a8478}
button{font:inherit;background:#2a2230;color:#eee;border:1px solid #6a5a78;padding:.5em 1.4em;cursor:pointer}
li{margin:.4em 0}code{color:#c9a8ff}`;

function page(title, body) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="robots" content="noindex,nofollow">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title><style>${STYLE}</style></head>
<body>${body}</body></html>`;
}

// The builds are the Worker's own static files (no R2): each zip is split into
// parts of at most 20 MiB (the static-file limit is 25 MiB) and listed in
// downloads/manifest.json. run_worker_first keeps them unreachable except
// through the routes below.
async function asset(env, path) {
  const r = await env.ASSETS.fetch(new Request("https://assets.local/" + path));
  return r.ok ? r : null;
}

async function manifest(env) {
  const r = await asset(env, "downloads/manifest.json");
  if (!r) return null;
  try { return await r.json(); } catch { return null; }
}

// One download from its parts, streamed in order (the runtime copies the bytes;
// FixedLengthStream keeps the real size, so browsers show progress).
function joinParts(env, parts, bytes) {
  const { readable, writable } = new FixedLengthStream(bytes);
  (async () => {
    try {
      for (const part of parts) {
        const r = await asset(env, "downloads/" + part);
        if (!r || !r.body) throw new Error("missing part " + part);
        await r.body.pipeTo(writable, { preventClose: true });
      }
      await writable.close();
    } catch (e) {
      await writable.abort(e);
    }
  })();
  return readable;
}

async function downloadsPage(env, email) {
  const m = await manifest(env);
  const files = (m && Array.isArray(m.files) ? m.files : []).map((f) =>
    `<li><a href="/downloads/${encodeURIComponent(f.name)}">${esc(f.label || f.name)}</a> <small>${esc(f.size_mb || "")} MB</small></li>`).join("");
  return page("psy", `<h1>psy</h1>
<p>Signed in as <code>${esc(email)}</code>.</p>
${m ? `<p><small>Version ${esc(m.version)} · ${esc(m.date)}</small></p><ul>${files}</ul>` : "<p>No build has been uploaded yet.</p>"}
<p><small>Unzip and run. To hear the voices, open the game, press Esc and choose <em>Connect to the voices</em>.
Without a connection (or when they are resting) the game plays with its own, quieter voices.</small></p>
<p><small><strong>macOS:</strong> the app is not notarized by Apple, so the first launch is refused. Open it once, then go to
System Settings → Privacy &amp; Security and click <em>Open Anyway</em> next to “psy”. After that it opens normally.</small></p>`);
}

function linkPage(email, code, done) {
  if (done) {
    return page("Connected", `<h1>Connected</h1><p>Your game is now connected as <code>${esc(email)}</code>. You can close this tab and return to it.</p>`);
  }
  return page("Connect your game", `<h1>Connect your game</h1>
<p>Your copy of the game asked to connect to the voices as <code>${esc(email)}</code>.</p>
<p><small>Only continue if you just pressed <em>Connect</em> in the game yourself. The connection lasts ${TOKEN_DAYS} days.</small></p>
<form method="post" action="/link"><input type="hidden" name="c" value="${esc(code)}"><button type="submit">Allow</button></form>`);
}

// --- routing -----------------------------------------------------------------------------

const CODE_RE = /^[a-f0-9]{24}$/;

async function proxy(request, env, service, path, url) {
  const origin = service === "voice" ? env.ORIGIN_VOICE : env.ORIGIN_MEMORY;
  if (!origin) return json({ ok: false, error: "service not configured" }, 503);
  const headers = new Headers();
  for (const k of ["Content-Type", "X-Psy-Client", "Accept"]) {
    const v = request.headers.get(k);
    if (v) headers.set(k, v.slice(0, 200));
  }
  if (env.ORIGIN_CLIENT_ID && env.ORIGIN_CLIENT_SECRET) {
    headers.set("CF-Access-Client-Id", env.ORIGIN_CLIENT_ID);
    headers.set("CF-Access-Client-Secret", env.ORIGIN_CLIENT_SECRET);
  }
  const body = request.method === "POST" ? await request.arrayBuffer() : undefined;
  if (body && body.byteLength > 512 * 1024) return json({ ok: false, error: "body too large" }, 413);
  let r;
  try {
    r = await fetch(origin.replace(/\/$/, "") + path + url.search, { method: request.method, headers, body, redirect: "manual" });
  } catch {
    return json({ ok: false, error: "the voices are resting (service offline)" }, 502);
  }
  if (r.status >= 300 && r.status < 400) {
    // The origin's Access app redirected to a login page: the service token is wrong or missing.
    return json({ ok: false, error: "origin rejected the Worker (check the service token)" }, 502);
  }
  const out = new Headers({ ...SECURITY_HEADERS, "Cache-Control": "no-store" });
  for (const k of ["Content-Type", "Content-Length"]) {
    const v = r.headers.get(k);
    if (v) out.set(k, v);
  }
  return new Response(r.body, { status: r.status, headers: out });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    if (path === "/robots.txt") return respond("User-agent: *\nDisallow: /\n", 200, { "Content-Type": "text/plain" });

    // Desktop game (Access-bypassed): our own token.
    if (path === "/dapi/link") {
      const code = url.searchParams.get("c") || "";
      if (!CODE_RE.test(code)) return json({ ok: false, error: "bad code" }, 400);
      if (rateLimited("link:" + (request.headers.get("CF-Connecting-IP") || ""), 60)) return json({ ok: false, error: "slow down" }, 429);
      const v = await env.LINKS.get("link:" + code);
      if (!v) return json({ ok: false, pending: true }, 202);
      await env.LINKS.delete("link:" + code);
      return json({ ok: true, ...JSON.parse(v) });
    }
    const dm = path.match(/^\/dapi\/(voice|memory)(\/.*)$/);
    if (dm) {
      const auth = request.headers.get("Authorization") || "";
      const who = await verifyToken(env.LINK_SECRET, auth.startsWith("Bearer ") ? auth.slice(7) : "");
      if (!who) return json({ ok: false, error: "not connected (pause menu: Connect)" }, 401);
      if (await env.LINKS.get("revoked:" + who.email.toLowerCase(), { cacheTtl: 60 })) {
        return json({ ok: false, error: "this connection was revoked" }, 401);
      }
      if (rateLimited("u:" + who.email, 600)) return json({ ok: false, error: "too many requests" }, 429);
      if (!allowed(ALLOW, dm[1], request.method, dm[2])) return json({ ok: false, error: "not available" }, 404);
      return proxy(request, env, dm[1], dm[2], url);
    }

    // Everything else: invited players only.
    const email = await accessEmail(request, env);
    if (!email) return respond("Not found.", 404, { "Content-Type": "text/plain" });

    if (path === "/" && request.method === "GET") return html(await downloadsPage(env, email));
    if (path.startsWith("/downloads/") && request.method === "GET") {
      const name = decodeURIComponent(path.slice("/downloads/".length));
      const m = await manifest(env);
      const f = (m && Array.isArray(m.files) ? m.files : []).find((x) => x.name === name);
      if (!f || !Array.isArray(f.parts) || !f.parts.length) return respond("Not found.", 404);
      return respond(joinParts(env, f.parts, f.bytes), 200, {
        "Content-Type": "application/zip", "Content-Length": String(f.bytes),
        "Content-Disposition": `attachment; filename="${name}"`, "Cache-Control": "private, max-age=300",
      });
    }
    if (path === "/link") {
      if (request.method === "GET") {
        const code = url.searchParams.get("c") || "";
        if (!CODE_RE.test(code)) return html(page("Connect", "<p>This link is incomplete. Press <em>Connect</em> in the game again.</p>"), 400);
        return html(linkPage(email, code, false));
      }
      if (request.method === "POST") {
        const form = await request.formData();
        const code = String(form.get("c") || "");
        if (!CODE_RE.test(code)) return html(page("Connect", "<p>This link is incomplete.</p>"), 400);
        if (!env.LINK_SECRET) return html(page("Connect", "<p>The site is not fully set up yet (LINK_SECRET).</p>"), 503);
        const token = await signToken(env.LINK_SECRET, email);
        await env.LINKS.put("link:" + code, JSON.stringify({ token, email }), { expirationTtl: LINK_TTL });
        return html(linkPage(email, code, true));
      }
    }
    return respond("Not found.", 404, { "Content-Type": "text/plain" });
  },
};
