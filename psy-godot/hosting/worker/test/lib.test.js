import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { allowed, signToken, verifyToken } from "../src/lib.js";

const ALLOW = JSON.parse(readFileSync(new URL("../../allowlist.json", import.meta.url)));

test("only the game's endpoints are reachable", () => {
  assert.ok(allowed(ALLOW, "voice", "POST", "/v1/session"));
  assert.ok(allowed(ALLOW, "voice", "GET", "/v1/stream"));
  assert.ok(allowed(ALLOW, "voice", "GET", "/v1/audio/u-12_ab"));
  assert.ok(allowed(ALLOW, "memory", "POST", "/v1/memory"));
  assert.ok(allowed(ALLOW, "memory", "POST", "/v1/perception"), "the Perception Studio's AI reading");
  assert.ok(allowed(ALLOW, "voice", "POST", "/v1/council"), "the Voice Council");
  assert.ok(!allowed(ALLOW, "voice", "GET", "/v1/log"), "session logs (player descriptions) stay private");
  assert.ok(allowed(ALLOW, "voice", "POST", "/v1/phone/request"), "real calls (allowlisted numbers only)");
  assert.ok(allowed(ALLOW, "voice", "GET", "/v1/phone/pc-0123abcd45"));
  assert.ok(!allowed(ALLOW, "voice", "POST", "/v1/phone/sim_say"), "no test hooks");
  assert.ok(!allowed(ALLOW, "voice", "GET", "/v1/phone/../log"));
  assert.ok(!allowed(ALLOW, "voice", "GET", "/v1/session"), "methods matter");
  assert.ok(!allowed(ALLOW, "voice", "GET", "/v1/audio/../../etc/passwd"));
  assert.ok(!allowed(ALLOW, "memory", "POST", "/v1/chat"), "the dialogue model is only for the director");
  assert.ok(!allowed(ALLOW, "nope", "GET", "/health"));
});

test("tokens: valid, tampered, wrong secret, expired", async () => {
  const t = await signToken("s3cret", "me@example.com");
  assert.equal((await verifyToken("s3cret", t)).email, "me@example.com");
  assert.equal(await verifyToken("other", t), null);
  const [p, s] = t.split(".");
  assert.equal(await verifyToken("s3cret", p.slice(0, -2) + "AA." + s), null);
  assert.equal(await verifyToken("s3cret", t, Date.now() + 31 * 86400 * 1000), null, "expires after 30 days");
  assert.equal(await verifyToken("s3cret", "garbage"), null);
  assert.equal(await verifyToken("", t), null, "no secret configured: nobody gets in");
});
