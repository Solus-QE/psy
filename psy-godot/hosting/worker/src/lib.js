// Pure helpers for the Worker (no bindings), unit-tested with `node --test`.

export const TOKEN_DAYS = 30;
const enc = new TextEncoder();

export const b64u = {
  enc: (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, ""),
  dec: (s) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4)), (c) => c.charCodeAt(0)),
};

export function allowed(ALLOW, service, method, path) {
  const rules = ((ALLOW || {})[service] || {})[method] || [];
  return rules.some((r) => new RegExp(r).test(path));
}

// --- player tokens (desktop) -------------------------------------------------------------

async function hmacKey(secret) {
  return crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]);
}

export async function signToken(secret, email, now = Date.now()) {
  const payload = b64u.enc(enc.encode(JSON.stringify({ e: email, x: Math.floor(now / 1000) + TOKEN_DAYS * 86400, i: Math.floor(now / 1000) })));
  const sig = await crypto.subtle.sign("HMAC", await hmacKey(secret), enc.encode(payload));
  return `${payload}.${b64u.enc(sig)}`;
}

export async function verifyToken(secret, token, now = Date.now()) {
  if (!secret || typeof token !== "string" || token.length > 600) return null;
  const [payload, sig] = token.split(".");
  if (!payload || !sig) return null;
  let ok = false;
  try {
    ok = await crypto.subtle.verify("HMAC", await hmacKey(secret), b64u.dec(sig), enc.encode(payload));
  } catch {
    return null;
  }
  if (!ok) return null;
  let p;
  try {
    p = JSON.parse(new TextDecoder().decode(b64u.dec(payload)));
  } catch {
    return null;
  }
  if (typeof p.e !== "string" || typeof p.x !== "number" || p.x * 1000 < now) return null;
  return { email: p.e, issued: p.i || 0, expires: p.x };
}
