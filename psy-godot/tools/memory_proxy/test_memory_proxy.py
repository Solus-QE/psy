"""Tests for memory_proxy.py against a fake OpenAI-compatible upstream.

    python3 -m unittest discover -s tools/memory_proxy -p "test_*.py"
"""

from __future__ import annotations

import json
import sys
import threading
import unittest
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import memory_proxy as mp  # noqa: E402

SECRET = "sk-test-SECRET-should-never-leak"
SPEC = {"schema_version": 1, "title": "Test", "layout": {"kind": "hall"}, "objects": [{"kind": "statue", "count": 3}]}


class FakeUpstream:
    """Replies to /chat/completions with queued (status, body) pairs and records requests."""

    def __init__(self):
        self.replies: list[tuple[int, dict | str]] = []
        self.requests: list[dict] = []
        self.headers: list[dict] = []
        outer = self

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                outer.requests.append(body)
                outer.headers.append(dict(self.headers))
                status, reply = outer.replies.pop(0) if outer.replies else (500, {"error": "no reply queued"})
                data = (reply if isinstance(reply, str) else json.dumps(reply)).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_address[1]}"

    def chat(self, content: str, model: str = "fake/model") -> tuple[int, dict]:
        return 200, {"model": model, "choices": [{"message": {"role": "assistant", "content": content}}]}

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class ProxyTest(unittest.TestCase):
    def setUp(self):
        self.up = FakeUpstream()
        self.cfg = mp.Config(base_url=self.up.url, api_key=SECRET, model="fake/model", timeout=5,
                             schema=mp.load_schema())
        self.proxy = mp.make_server(self.cfg, "127.0.0.1", 0)
        threading.Thread(target=self.proxy.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.proxy.server_address[1]}"

    def tearDown(self):
        self.proxy.shutdown()
        self.proxy.server_close()
        self.up.close()

    def post(self, payload, raw: bytes | None = None) -> tuple[int, dict, str]:
        data = raw if raw is not None else json.dumps(payload).encode()
        req = urllib.request.Request(self.url + "/v1/memory", data=data, method="POST",
                                     headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                text = r.read().decode()
                return r.status, json.loads(text), text
        except urllib.error.HTTPError as e:
            with e:
                text = e.read().decode()
            return e.code, json.loads(text), text

    def test_success_uses_schema_and_key(self):
        self.cfg.response_format = "json_schema"
        self.up.replies.append(self.up.chat(json.dumps(SPEC)))
        status, body, text = self.post({"description": "a cathedral with statues"})
        self.assertEqual(status, 200)
        self.assertTrue(body["ok"])
        self.assertEqual(body["spec"]["title"], "Test")
        self.assertEqual(body["spec"]["source_description"], "a cathedral with statues")
        sent = self.up.requests[0]
        self.assertEqual(sent["response_format"]["type"], "json_schema")
        self.assertIn("objects", sent["response_format"]["json_schema"]["schema"]["properties"])
        self.assertEqual(self.up.headers[0]["Authorization"], f"Bearer {SECRET}")
        self.assertNotIn(SECRET, text)

    def test_default_is_json_object_with_schema_in_prompt(self):
        self.up.replies.append(self.up.chat(json.dumps(SPEC)))
        self.assertEqual(self.post({"description": "x"})[0], 200)
        sent = self.up.requests[0]
        self.assertEqual(sent["response_format"], {"type": "json_object"})
        system = sent["messages"][0]["content"]
        self.assertIn("JSON Schema:", system)
        self.assertIn('"objects"', system)
        self.assertIn("Example (cathedral_rain.json)", system)

    def test_json_object_unsupported_falls_back_to_no_format(self):
        self.up.replies.append((400, {"error": {"message": "response_format json_object is not supported"}}))
        self.up.replies.append(self.up.chat(json.dumps(SPEC)))
        self.assertEqual(self.post({"description": "x"})[0], 200)
        self.assertNotIn("response_format", self.up.requests[1])

    def test_fenced_json_is_extracted(self):
        self.up.replies.append(self.up.chat("Here you go:\n```json\n" + json.dumps(SPEC) + "\n```"))
        status, body, _ = self.post({"description": "x"})
        self.assertEqual(status, 200)
        self.assertEqual(body["spec"]["layout"]["kind"], "hall")

    def test_invalid_json_gets_one_correction_round(self):
        self.up.replies.append(self.up.chat("{ not json"))
        self.up.replies.append(self.up.chat(json.dumps(SPEC)))
        status, body, _ = self.post({"description": "x"})
        self.assertEqual(status, 200)
        self.assertEqual(len(self.up.requests), 2)
        self.assertIn("not a single valid JSON object", self.up.requests[1]["messages"][-1]["content"])

    def test_twice_invalid_json_fails_cleanly(self):
        self.up.replies += [self.up.chat("nope"), self.up.chat("still nope")]
        status, body, _ = self.post({"description": "x"})
        self.assertEqual(status, 502)
        self.assertFalse(body["ok"])

    def test_json_schema_unsupported_falls_back_to_json_object(self):
        self.cfg.response_format = "json_schema"
        self.up.replies.append((400, {"error": {"message": "response_format json_schema is not supported"}}))
        self.up.replies.append(self.up.chat(json.dumps(SPEC)))
        status, body, _ = self.post({"description": "x"})
        self.assertEqual(status, 200)
        self.assertEqual(self.up.requests[1]["response_format"], {"type": "json_object"})

    def test_upstream_error_never_leaks_key(self):
        self.up.replies.append((401, {"error": f"bad key {SECRET}"}))
        status, body, text = self.post({"description": "x"})
        self.assertEqual(status, 502)
        self.assertFalse(body["ok"])
        self.assertNotIn(SECRET, text)
        self.assertIn("[redacted]", body["error"])

    def test_bad_requests(self):
        self.assertEqual(self.post({"description": ""})[0], 400)
        self.assertEqual(self.post({"nope": 1})[0], 400)
        self.assertEqual(self.post(None, raw=b"{not json")[0], 400)
        self.assertEqual(self.post({"description": "x" * (mp.MAX_REQUEST_BYTES + 10)})[0], 413)
        self.assertEqual(len(self.up.requests), 0)

    def test_oversized_spec_rejected(self):
        big = dict(SPEC, title="t", padding="x" * (mp.MAX_SPEC_BYTES + 1))
        self.up.replies.append(self.up.chat(json.dumps(big)))
        self.assertEqual(self.post({"description": "x"})[0], 502)

    def test_mock_mode_and_health(self):
        self.cfg.mock = True
        status, body, _ = self.post({"description": "an abandoned cathedral in the rain"})
        self.assertEqual(status, 200)
        self.assertEqual(body["model"], "mock:cathedral_rain.json")
        self.assertEqual(len(self.up.requests), 0)
        with urllib.request.urlopen(self.url + "/health", timeout=5) as r:
            self.assertTrue(json.loads(r.read())["mock"])

    def chat(self, payload) -> tuple[int, dict, str]:
        req = urllib.request.Request(self.url + "/v1/chat", data=json.dumps(payload).encode(), method="POST",
                                     headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                text = r.read().decode()
                return r.status, json.loads(text), text
        except urllib.error.HTTPError as e:
            with e:
                text = e.read().decode()
            return e.code, json.loads(text), text

    def test_chat_uses_voice_model_and_caps_tokens(self):
        self.cfg.chat_model = "fake/voice"
        self.up.replies.append(self.up.chat('{"text":"hello"}', model="fake/voice"))
        status, body, text = self.chat({"messages": [{"role": "system", "content": "s"}, {"role": "user", "content": "u"}],
                                        "max_tokens": 9999, "json": True})
        self.assertEqual(status, 200)
        self.assertEqual(body["content"], '{"text":"hello"}')
        sent = self.up.requests[0]
        self.assertEqual(sent["model"], "fake/voice")
        self.assertEqual(sent["max_tokens"], mp.MAX_CHAT_TOKENS)
        self.assertEqual(sent["response_format"], {"type": "json_object"})
        self.assertNotIn(SECRET, text)

    def test_chat_defaults_to_memory_model_and_rejects_bad_input(self):
        self.up.replies.append(self.up.chat("plain line"))
        status, body, _ = self.chat({"messages": [{"role": "user", "content": "u"}]})
        self.assertEqual(status, 200)
        self.assertEqual(self.up.requests[0]["model"], "fake/model")
        self.assertNotIn("response_format", self.up.requests[0])
        self.assertEqual(self.chat({"messages": []})[0], 400)
        self.assertEqual(self.chat({"messages": [{"role": "tool", "content": "x"}]})[0], 400)
        self.assertEqual(self.chat({"messages": [{"role": "user", "content": "x" * (mp.MAX_CHAT_CHARS + 1)}]})[0], 400)
        self.assertEqual(len(self.up.requests), 1)

    def test_chat_rate_limit_and_mock(self):
        limiter = mp.RateLimiter(2)
        self.assertTrue(limiter.allow(0.0))
        self.assertTrue(limiter.allow(1.0))
        self.assertFalse(limiter.allow(2.0))
        self.assertTrue(limiter.allow(61.0))
        self.cfg.mock = True
        status, body, _ = self.chat({"messages": [{"role": "user", "content": "u"}]})
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body["content"])["to"], "player")
        self.assertEqual(len(self.up.requests), 0)

    def test_chat_does_not_touch_memory_route(self):
        self.up.replies.append(self.up.chat(json.dumps(SPEC)))
        status, body, _ = self.post({"description": "a cathedral"})
        self.assertEqual(status, 200)
        self.assertEqual(self.up.requests[0]["max_tokens"], 8000)

    def test_extract_json_helper(self):
        self.assertEqual(mp.extract_json('{"a": 1}')[0], {"a": 1})
        self.assertEqual(mp.extract_json('text {"a": 1} text')[0], {"a": 1})
        self.assertIsNone(mp.extract_json("[1, 2]")[0])
        self.assertIsNone(mp.extract_json("")[0])

    def test_default_model_and_two_stage_env(self):
        self.assertEqual(mp.DEFAULT_MODEL, "google/gemini-2.5-flash")
        self.assertTrue(mp.Config.from_env().two_stage)

    def test_compact_memory_uses_single_scene_request(self):
        self.cfg.two_stage = True
        self.up.replies.append(self.up.chat(json.dumps(SPEC)))
        status, body, _ = self.post({"description": "A school with a wall clock", "compact": True})
        self.assertEqual(status, 200)
        self.assertEqual(body["spec"]["source_description"], "A school with a wall clock")
        self.assertEqual(len(self.up.requests), 1)
        self.assertIn("Prioritize the requested place", self.up.requests[0]["messages"][-1]["content"])

    def test_v2_mock_diner_spec(self):
        self.cfg.mock = True
        status, body, _ = self.post({"description": "A rainy neon diner at midnight with coffee"})
        self.assertEqual(status, 200)
        self.assertEqual(body["model"], "mock:v2_diner")
        self.assertEqual(body["spec"]["schema_version"], 2)
        self.assertGreaterEqual(len(body["spec"]["layout"]["zones"]), 2)
        self.assertGreaterEqual(len(body["spec"]["prefabs"]), 1)

    def test_two_stage_spatial_plan_then_v2_build(self):
        self.cfg.two_stage = True
        plan = {
            "title": "Greenhouse Neon",
            "mood": "melancholy",
            "zones": [{"id": "atrium", "name": "Glasshouse", "center": [0, 0, 0], "size": [10, 4, 10]}],
            "custom_prefabs": [{"id": "plan_sign", "name": "botanical plaque"}],
            "narrative_core": "rusted watering can on cedar table",
        }
        v2_spec = {
            "schema_version": 2,
            "title": "Greenhouse Neon",
            "layout": {"kind": "room", "size": [12, 4, 12],
                       "zones": [{"id": "atrium", "name": "Glasshouse", "center": [0, 0, 0], "size": [10, 4, 10]}]},
            "prefabs": [{"id": "plan_sign", "name": "botanical plaque",
                         "parts": [{"shape": "sign_text", "text": "FERN HOUSE", "pos": [0, 1, 0], "size": [1.2, 0.3, 0.08]}]}],
            "objects": [
                {"id": "bench_a", "kind": "table", "zone": "atrium", "placement": "center"},
                {"kind": "custom", "prefab": "plan_sign", "zone": "atrium", "anchor": "wall", "wall": "north", "memory_core": True},
            ],
        }
        self.up.replies.append(self.up.chat(json.dumps(plan)))
        self.up.replies.append(self.up.chat(json.dumps(v2_spec)))
        status, body, _ = self.post({"description": "A wet greenhouse with a botanical sign"})
        self.assertEqual(status, 200)
        self.assertEqual(len(self.up.requests), 2)
        self.assertIn("Approved Spatial Director blueprint", self.up.requests[1]["messages"][-1]["content"])
        self.assertEqual(body["spec"]["schema_version"], 2)
        self.assertEqual(mp.audit_spec_v2(body["spec"]), [])

    def test_v2_audit_triggers_targeted_repair_and_passes(self):
        self.cfg.two_stage = True
        plan = {"title": "Broken Archive"}
        defective = {
            "schema_version": 2,
            "title": "Broken Archive",
            "layout": {"kind": "room", "size": [12, 4, 12], "zones": [
                {"id": "hall_a", "center": [0, 0, 0], "size": [8, 4, 8],
                 "portals": [{"to_zone": "missing_zone", "wall": "north"}]}
            ]},
            "prefabs": [{"id": "desk_set", "parts": []}],
            "objects": [{"kind": "custom", "prefab": "typo_prefab", "zone": "hall_a"}],
        }
        repaired = {
            "schema_version": 2,
            "title": "Fixed Archive",
            "layout": {"kind": "room", "size": [12, 4, 12], "zones": [
                {"id": "hall_a", "center": [0, 0, 0], "size": [8, 4, 8], "portals": []}
            ]},
            "prefabs": [{"id": "desk_set", "parts": [{"shape": "box", "pos": [0, 0.4, 0], "size": [1.0, 0.8, 0.6]}]}],
            "objects": [{"kind": "custom", "prefab": "desk_set", "zone": "hall_a", "memory_core": True}],
        }
        self.up.replies += [self.up.chat(json.dumps(plan)), self.up.chat(json.dumps(defective)), self.up.chat(json.dumps(repaired))]
        status, body, _ = self.post({"description": "An archive study with a wooden desk"})
        self.assertEqual(status, 200)
        self.assertEqual(len(self.up.requests), 3)
        repair_prompt = self.up.requests[2]["messages"][-1]["content"]
        self.assertIn("missing_zone", repair_prompt)
        self.assertIn("typo_prefab", repair_prompt)
        self.assertIn("memory_core", repair_prompt)
        self.assertEqual(body["spec"]["title"], "Fixed Archive")
        self.assertEqual(mp.audit_spec_v2(body["spec"]), [])

    def test_v2_worse_repair_keeps_the_original_scene(self):
        self.cfg.two_stage = True
        original = {
            "schema_version": 2, "title": "Archive", "layout": {"kind": "room"},
            "objects": [{"kind": "table", "name": "the red desk"}],
        }
        self.up.replies += [
            self.up.chat("{}"), self.up.chat(json.dumps(original)), self.up.chat('{"title": "Broken repair"}'),
        ]
        status, body, _ = self.post({"description": "An archive with a red desk"})
        self.assertEqual(status, 200)
        self.assertEqual(len(self.up.requests), 3)
        self.assertEqual(body["spec"]["objects"][0]["name"], "the red desk")

    def test_v2_audit_catches_portal_gap_and_unplaced_stage1_prefab(self):
        plan = {
            "title": "Mountain Train",
            "zones": [{"id": "platform"}, {"id": "waiting_room"}],
            "custom_prefabs": [{"id": "train"}, {"id": "sakura"}, {"id": "vending"}],
        }
        gapped = {
            "schema_version": 2,
            "layout": {
                "kind": "courtyard",
                "zones": [
                    {"id": "platform", "center": [0, 0, 0], "size": [10, 4, 8],
                     "portals": [{"to_zone": "waiting_room", "wall": "north"}]},
                    {"id": "waiting_room", "center": [0, 0, -20], "size": [8, 4, 8], "portals": []},
                ],
            },
            "prefabs": [{"id": "lonely_box", "parts": [{"shape": "box", "pos": [0, 0.5, 0], "size": [1, 1, 1]}]}],
            "objects": [{"kind": "bench", "zone": "platform", "memory_core": True}],
        }
        issues = mp.audit_spec_v2(gapped, plan)
        joined = " | ".join(issues)
        self.assertIn("gap", joined)
        self.assertIn("disconnected from the entrance", joined)
        self.assertIn("lonely_box", joined)
        self.assertIn("only have 1 simple part", joined)
        self.assertIn("Stage-1 planned 3 custom prefabs", joined)
        for ex in mp.V2_INLINE_EXAMPLES:
            self.assertEqual(mp.audit_spec_v2(ex), [])
            for obj in ex.get("objects", []):
                if obj.get("kind") == "asset":
                    self.assertIn(obj["asset"], mp.CATALOG_BY_ID)

    def test_v2_audit_checks_geometry_even_without_declared_portals(self):
        a = {"id": "foyer", "center": [0, 0, 0], "size": [8, 4, 8]}
        b = {"id": "hall", "center": [8.2, 0, 2], "size": [8, 4, 8]}
        spec = {"layout": {"kind": "room", "zones": [a, b]}, "objects": [{"kind": "bench"}]}
        self.assertEqual(mp.audit_spec_v2(spec), [])
        b["center"] = [8.2, 0.4, 2]
        self.assertTrue(any("disconnected" in issue for issue in mp.audit_spec_v2(spec)))
        b["center"] = [8.2, 0, 7.5]
        self.assertTrue(any("disconnected" in issue for issue in mp.audit_spec_v2(spec)))

    def test_catalog_palette_injected_into_prompts(self):
        self.assertGreaterEqual(len(mp.CATALOG_BY_ID), 200)
        prompt = mp.system_prompt(self.cfg)
        self.assertIn("3D Asset Catalog", prompt)
        self.assertIn("crt_tv", prompt)
        self.assertIn("framed_painting[wall]", prompt)

        self.cfg.two_stage = True
        plan = {"title": "Late Diner", "zones": [{"id": "room_a"}]}
        spec = {
            "schema_version": 2,
            "layout": {"kind": "room", "zones": [{"id": "room_a", "center": [0, 0, 0], "size": [8, 3, 8]}]},
            "objects": [{"kind": "asset", "asset": "sofa", "zone": "room_a", "memory_core": True}],
        }
        self.up.replies += [self.up.chat(json.dumps(plan)), self.up.chat(json.dumps(spec))]
        status, _, _ = self.post({"description": "Late diner room with a sofa"})
        self.assertEqual(status, 200)
        self.assertIn("3D Asset Catalog", self.up.requests[0]["messages"][0]["content"])

    def test_v2_asset_audit_and_sanitize(self):
        plan = {
            "title": "Living Room",
            "planned_assets": ["sofa", "coffee_table", "crt_tv", "coffee_mug"],
        }
        bad_spec = {
            "schema_version": 2,
            "layout": {"kind": "room", "zones": [{"id": "living", "center": [0, 0, 0], "size": [8, 3, 8]}]},
            "objects": [
                {"kind": "asset", "asset": "nonexistent_couch", "zone": "living"},
                {"kind": "asset", "zone": "living", "memory_core": True},
            ],
        }
        joined = " | ".join(mp.audit_spec_v2(bad_spec, plan))
        self.assertIn("nonexistent_couch", joined)
        self.assertIn("missing required 'asset'", joined)
        self.assertIn("Stage-1 planned 4 catalog assets", joined)

        san = mp._sanitize_spec_v2({
            "schema_version": 2,
            "layout": {"kind": "room", "zones": [{"id": "living"}]},
            "objects": [
                {"kind": "asset", "asset": "couch", "zone": "living"},
                {"kind": "asset", "asset": "wall_clock", "anchor": "floor", "zone": "living"},
                {"kind": "asset", "asset": "pendant_lamp", "anchor": "floor", "zone": "living"},
                {"kind": "asset", "asset": "totally_fake_model", "zone": "living"},
            ],
        }, "test room")
        self.assertEqual(len(san["objects"]), 3)
        self.assertEqual(san["objects"][0]["asset"], "sofa")
        self.assertEqual(san["objects"][1]["anchor"], "wall")
        self.assertEqual(san["objects"][2]["anchor"], "ceiling")


class EnvFileTest(unittest.TestCase):
    def test_parsing_and_precedence(self):
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / ".env"
            f.write_text('# comment\n\nexport OPENROUTER_API_KEY="sk-abc"\nMEMORY_LLM_MODEL=a/b # note\n'
                         "MEMORY_LLM_REFERER='x y'\nnot a line\nMEMORY_LLM_TIMEOUT=30\n")
            env = {"MEMORY_LLM_TIMEOUT": "99"}
            loaded = mp.load_env_file(f, env)
            self.assertEqual(env["OPENROUTER_API_KEY"], "sk-abc")
            self.assertEqual(env["MEMORY_LLM_MODEL"], "a/b")
            self.assertEqual(env["MEMORY_LLM_REFERER"], "x y")
            self.assertEqual(env["MEMORY_LLM_TIMEOUT"], "99")  # real env wins
            self.assertNotIn("MEMORY_LLM_TIMEOUT", loaded)
            self.assertEqual(mp.load_env_file(Path(d) / "missing", env), [])


READING = {
    "families": {"breathe": 0.8, "space": 1.7, "bogus": 1.0, "color": "0.3"},
    "phrases": [
        {"text": "walls were breathing", "family": "breathe", "strength": 0.8},
        {"text": "far side", "family": "space", "strength": 0.9},
        {"text": "words nobody wrote", "family": "pattern", "strength": 1.0},
        {"text": "far side", "family": "not_a_family"},
    ],
    "summary": "The walls breathe and the room recedes.",
}
DESCRIPTION = "The walls were breathing and the far side of the room kept sliding away."


class PerceptionProxyTest(unittest.TestCase):
    """POST /v1/perception (the Perception Studio)."""

    def setUp(self):
        self.up = FakeUpstream()
        self.cfg = mp.Config(base_url=self.up.url, api_key=SECRET, model="fake/model", timeout=5,
                             schema=mp.load_schema(), chat_model="fake/voice")
        self.proxy = mp.make_server(self.cfg, "127.0.0.1", 0)
        threading.Thread(target=self.proxy.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.proxy.server_address[1]}"

    def tearDown(self):
        self.proxy.shutdown()
        self.proxy.server_close()
        self.up.close()

    def post(self, payload, raw: bytes | None = None) -> tuple[int, dict, str]:
        data = raw if raw is not None else json.dumps(payload).encode()
        req = urllib.request.Request(self.url + "/v1/perception", data=data, method="POST",
                                     headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                text = r.read().decode()
                return r.status, json.loads(text), text
        except urllib.error.HTTPError as e:
            with e:
                text = e.read().decode()
            return e.code, json.loads(text), text

    def test_reading_is_clamped_and_phrases_checked(self):
        self.up.replies.append(self.up.chat(json.dumps(READING), model="fake/voice"))
        status, body, text = self.post({"description": DESCRIPTION})
        self.assertEqual(status, 200, body)
        r = body["reading"]
        self.assertEqual(set(r["families"]), set(mp.PERCEPTION_FAMILIES))
        self.assertEqual(r["families"]["space"], 1.0)
        self.assertEqual(r["families"]["color"], 0.3)
        self.assertNotIn("bogus", r["families"])
        texts = [(p["text"], p["family"]) for p in r["phrases"]]
        self.assertEqual(texts, [("walls were breathing", "breathe"), ("far side", "space")])
        self.assertEqual(r["phrases"][0]["start"], DESCRIPTION.find("walls"))
        self.assertEqual(r["summary"], READING["summary"])
        sent = self.up.requests[0]
        self.assertEqual(sent["model"], "fake/voice")
        self.assertLessEqual(sent["max_tokens"], 1000)
        self.assertIn("breathe", sent["messages"][0]["content"])
        self.assertIn(DESCRIPTION, sent["messages"][1]["content"])
        self.assertNotIn(SECRET, text)

    def test_json_schema_mode_sends_the_perception_schema(self):
        self.cfg.response_format = "json_schema"
        self.up.replies.append(self.up.chat(json.dumps(READING)))
        self.assertEqual(self.post({"description": DESCRIPTION})[0], 200)
        fmt = self.up.requests[0]["response_format"]["json_schema"]
        self.assertEqual(fmt["name"], "perception_reading")
        self.assertIn("families", fmt["schema"]["properties"])

    def test_refinement_sends_the_previous_reading(self):
        self.up.replies.append(self.up.chat(json.dumps(READING)))
        prev = {"families": {"color": 0.8, "breathe": 0.4}, "description": "very colourful"}
        self.assertEqual(self.post({"description": "less colour, more breathing", "previous": prev})[0], 200)
        user = self.up.requests[0]["messages"][1]["content"]
        self.assertIn("Previous reading", user)
        self.assertIn('"color": 0.8', user)
        self.assertEqual(self.post({"description": "x", "previous": [1]})[0], 400)

    def test_fenced_and_corrected_json(self):
        self.up.replies.append(self.up.chat("Sure:\n```json\n" + json.dumps(READING) + "\n```"))
        self.assertEqual(self.post({"description": DESCRIPTION})[0], 200)
        self.up.replies.append(self.up.chat("no json here"))
        self.up.replies.append(self.up.chat(json.dumps(READING)))
        self.assertEqual(self.post({"description": DESCRIPTION})[0], 200)
        self.up.replies.append(self.up.chat("still nothing"))
        self.up.replies.append(self.up.chat("nothing again"))
        self.assertEqual(self.post({"description": DESCRIPTION})[0], 502)

    def test_errors_never_leak_the_key(self):
        self.up.replies.append((401, {"error": f"bad key {SECRET}"}))
        status, body, text = self.post({"description": DESCRIPTION})
        self.assertEqual(status, 502)
        self.assertNotIn(SECRET, text)

    def test_bad_requests_and_daily_cap(self):
        self.assertEqual(self.post({"description": ""})[0], 400)
        self.assertEqual(self.post(None, raw=b"{nope")[0], 400)
        self.assertEqual(self.post({"description": "x" * (mp.MAX_REQUEST_BYTES + 10)})[0], 413)
        self.assertEqual(len(self.up.requests), 0)
        self.proxy.RequestHandlerClass.budget.caps["perception"] = 1
        self.up.replies.append(self.up.chat(json.dumps(READING)))
        self.assertEqual(self.post({"description": DESCRIPTION})[0], 200)
        self.assertEqual(self.post({"description": DESCRIPTION})[0], 429)
        self.assertEqual(len(self.up.requests), 1)

    def test_mock_reads_with_the_shared_lexicon(self):
        self.cfg.mock = True
        status, body, _ = self.post({"description": DESCRIPTION})
        self.assertEqual(status, 200)
        self.assertEqual(body["model"], "mock:lexicon")
        fams = body["reading"]["families"]
        self.assertGreater(fams["breathe"], 0.5)
        self.assertGreater(fams["space"], 0.5)
        self.assertEqual(fams["color"], 0.0)
        self.assertEqual(len(self.up.requests), 0)

    def test_mock_modifiers(self):
        r, _ = mp.mock_perception("Everything was very colourful but not blurry, and slightly doubled")
        self.assertAlmostEqual(r["families"]["color"], 0.91)
        self.assertAlmostEqual(r["families"]["chroma"], 0.35)  # the positive mention beats "not blurry"
        self.assertEqual(mp.mock_perception("the walls were not breathing")[0]["families"]["breathe"], 0.0)
        r, _ = mp.mock_perception("less colour, more breathing", {"families": {"color": 0.8, "breathe": 0.5, "space": 0.6}})
        self.assertAlmostEqual(r["families"]["color"], 0.4)
        self.assertAlmostEqual(r["families"]["breathe"], 0.75)
        self.assertAlmostEqual(r["families"]["space"], 0.6)  # not mentioned: kept

    def test_sanitize_reading_helper(self):
        r = mp.sanitize_reading({"families": {"breathe": float("nan"), "scale": -2}, "phrases": "nope"}, "x")
        self.assertEqual(r["families"]["breathe"], 0.0)
        self.assertEqual(r["families"]["scale"], 0.0)
        self.assertEqual(r["phrases"], [])
        self.assertTrue(r["summary"].startswith("Nothing recognisable"))
        self.assertLessEqual(len(mp.sanitize_reading({"summary": "y" * 999}, "x")["summary"]), mp.MAX_PERCEPTION_SUMMARY)


if __name__ == "__main__":
    unittest.main()
