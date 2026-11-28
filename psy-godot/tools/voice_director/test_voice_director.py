"""Tests for the voice director (no network beyond 127.0.0.1, no API keys).

    python3 -m unittest discover -s tools/voice_director -p "test_*.py"
"""

from __future__ import annotations

import base64
import json
import os
import re
import stat
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from types import SimpleNamespace

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / "memory_proxy"))

import memory_proxy as mp  # noqa: E402
import voice_director as vd  # noqa: E402
from dialogue import DialogueError, MockDialogue, ProxyChatClient, TurnRequest, build_messages, parse_reply  # noqa: E402
from orchestrator import Director, Limits  # noqa: E402
from personas import Persona, PersonaError, load_personas, sanitize_line, strip_tags  # noqa: E402
from relay import CH_VOICES, MemoryRelay, RelaycastRelay, RelayError  # noqa: E402
from tts import (GeminiTts, MockTts, OpenRouterAudioTts, TtsCache, TtsError, TtsProvider, TtsService,  # noqa: E402
                 pcm_from_audio, wav_bytes)

PERSONAS = load_personas()


def pump(d: Director, seconds: float = 1.5, until=None) -> None:
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        d.poll_once()
        d.tick()
        if until and until():
            d.poll_once()
            return
        time.sleep(0.01)


def utterances(d: Director) -> list:
    return [i for i in d.stream(0, 0)["items"] if i["type"] == "utterance"]


def make_director(dialogue=None, relay=None, tts=None, **limits) -> Director:
    d = Director(PERSONAS, relay or MemoryRelay(), dialogue or MockDialogue(3), tts,
                 Limits(pacing=False, **limits), seed=3)
    d.setup_relay()
    d.start_session({"session_count": 2, "known_memories": ["Cathedral"]})
    return d


# --- Personas & text ---------------------------------------------------------------

class PersonaTest(unittest.TestCase):
    def test_roster_is_distinct(self):
        self.assertGreaterEqual(len(PERSONAS), 4)
        voices = {p.tts["voice"] for p in PERSONAS.values()}
        or_voices = {p.tts["openrouter_voice"] for p in PERSONAS.values()}
        self.assertEqual(len(voices), len(PERSONAS))
        self.assertEqual(len(or_voices), len(PERSONAS))
        self.assertTrue(any(p.phone for p in PERSONAS.values()))
        for p in PERSONAS.values():
            self.assertTrue(p.allowed_tags(), p.id)
            self.assertIn("placement", p.audio)

    def test_validation(self):
        with self.assertRaises(PersonaError):
            Persona.from_dict({"id": "Bad Id", "name": "x", "persona": "x", "speech_style": "x"})
        with self.assertRaises(PersonaError):
            Persona.from_dict({"id": "ok_id", "name": "", "persona": "x", "speech_style": "x"})
        with self.assertRaises(PersonaError):
            Persona.from_dict({"id": "ok_id", "name": "n", "persona": "x", "speech_style": "x", "delivery_default": "yell"})

    def test_sanitize(self):
        tags = {"<laugh>", "<short pause>"}
        self.assertEqual(sanitize_line('Wren: "Hello <laugh> there <scream>"', tags, 200, ("Wren",)), "Hello <laugh> there")
        self.assertEqual(sanitize_line("*creaks* Listen. (softly) [pause] Now.", tags), "Listen. Now.")
        self.assertEqual(sanitize_line("**Bold**\nnext line", tags), "Bold next line")
        long = sanitize_line("word " * 100, tags, 50)
        self.assertLessEqual(len(long), 53)
        self.assertTrue(long.endswith("..."))
        self.assertEqual(sanitize_line("<laugh>", tags), "")
        self.assertEqual(sanitize_line(None, tags), "")
        self.assertEqual(strip_tags("a <short pause> b"), "a b")

    def test_no_dashes(self):
        from personas import replace_dashes
        tags = {"<breath>"}
        self.assertEqual(sanitize_line("Go ahead \u2014 describe it for me.", tags), "Go ahead, describe it for me.")
        self.assertEqual(sanitize_line("I did latch it, I did\u2014 <breath> the grass came up", tags),
                         "I did latch it, I did... <breath> the grass came up")
        self.assertEqual(sanitize_line("Wait\u2014", tags), "Wait...")
        self.assertEqual(sanitize_line("the light\u2013the weather\u2014what stood there", tags),
                         "the light, the weather, what stood there")
        self.assertEqual(replace_dashes("one -- two"), "one, two")
        self.assertEqual(replace_dashes("\u2014 and then.\u2014"), "and then.")
        self.assertEqual(replace_dashes("Stop.\u2014Listen."), "Stop. Listen.")
        self.assertEqual(replace_dashes("twenty-eight visits"), "twenty-eight visits")
        for p in PERSONAS.values():
            for lines in list(p.fallback_lines.values()) + [p.replies] + list((p.phone or {}).values()):
                for line in lines:
                    text = line["text"] if isinstance(line, dict) else line
                    self.assertNotRegex(text, "[\u2014\u2013]", p.id)


class DialogueTest(unittest.TestCase):
    def req(self, **kw) -> TurnRequest:
        return TurnRequest(speaker=PERSONAS["wren"], roster=PERSONAS, **kw)

    def test_prompt_has_rules_context_and_steering(self):
        msgs = build_messages(self.req(events=[{"summary": "The watch was wound."}], reply_to="the_clockmaker",
                                       address_player=True, session_context={"session_count": 3}))
        system, user = msgs[0]["content"], msgs[1]["content"]
        self.assertIn("Wren", system)
        self.assertIn("Never tell the real person", system)
        self.assertIn("<laugh>", system)
        self.assertIn("The watch was wound.", user)
        self.assertIn("The Clockmaker just said", user)
        self.assertIn('"to" to "player"', user)
        self.assertIn("3 times before", user)

    def test_parse_reply(self):
        r = parse_reply('{"text":"hi","to":"The Clockmaker","delivery":"whisper","end":true}', self.req())
        self.assertEqual((r["to"], r["delivery"], r["end"]), ("the_clockmaker", "whisper", True))
        r = parse_reply("just words", self.req())
        self.assertEqual((r["text"], r["to"], r["delivery"]), ("just words", "all", "whisper"))
        r = parse_reply('{"text":"x","to":"wren","delivery":"yell"}', self.req())
        self.assertEqual((r["to"], r["delivery"]), ("all", "whisper"))
        self.assertEqual(parse_reply('{"text":"x"}', self.req(address_player=True))["to"], "player")
        cut = parse_reply('{"text": "He says \\"hush\\" like the clock. <giggle> The rain", "to": "the_clo', self.req())
        self.assertEqual(cut["text"], 'He says "hush" like the clock. <giggle> The rain')
        self.assertEqual(parse_reply('{"text":', self.req())["text"], "")

    def test_mock_lines(self):
        m = MockDialogue(1)
        r = m.generate(self.req(topic={"kind": "watch_activated"}, address_player=True))
        self.assertEqual(r["to"], "player")
        self.assertTrue(r["text"])
        r = m.generate(self.req(topic={"kind": "x"}, reply_to="the_tenant",
                                transcript=[{"agent": "the_tenant", "name": "The Tenant", "to": "all", "text": "..."}]))
        self.assertNotIn("{other}", r["text"])
        op = TurnRequest(speaker=PERSONAS["the_operator"], roster=PERSONAS, phone="opening")
        self.assertIn("place", m.generate(op)["text"].lower())

    def test_proxy_client_against_real_memory_proxy_in_mock_mode(self):
        cfg = mp.Config(api_key="", mock=True, schema={})
        server = mp.make_server(cfg, "127.0.0.1", 0)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            c = ProxyChatClient(f"http://127.0.0.1:{server.server_address[1]}/v1/chat")
            self.assertTrue(c.probe()[0])
            r = c.generate(self.req(topic={"kind": "idle"}))
            self.assertEqual(r["to"], "player")
            self.assertTrue(r["source"].startswith("llm:"))
        finally:
            server.shutdown()
            server.server_close()
        with self.assertRaises(DialogueError):
            ProxyChatClient("http://127.0.0.1:9/v1/chat", timeout=1).generate(self.req())


# --- Director -----------------------------------------------------------------------

class FakeLlm:
    name = "fake"
    model = "fake/model"

    def __init__(self, fail=False):
        self.fail = fail
        self.calls = 0

    def generate(self, req):
        self.calls += 1
        if self.fail:
            raise DialogueError("boom")
        to = "player" if req.address_player else (req.reply_to or "all")
        return {"text": f"{req.speaker.name} line {self.calls} <laugh> <scream>", "to": to,
                "delivery": "whisper", "end": False, "source": "llm:fake"}


class DirectorTest(unittest.TestCase):
    def test_watch_activation_starts_multi_voice_dialogue_and_addresses_player(self):
        d = make_director()
        d.submit_event({"kind": "watch_activated"})
        pump(d, 2.0, until=lambda: not d._active_count() and utterances(d))
        us = utterances(d)
        self.assertGreaterEqual(len({u["agent"] for u in us}), 2)
        self.assertTrue(any(u["to"] == "player" for u in us))
        self.assertLessEqual(len(us), d.limits.max_turns + 1)
        self.assertTrue(all(u["topic"] == "watch_activated" for u in us))
        self.assertTrue(any(u["tier"] == "flash" for u in us))
        kinds = [r["type"] for r in d.session.tail(200)]
        self.assertIn("event", kinds)
        self.assertIn("utterance", kinds)

    def test_agents_react_to_each_other(self):
        d = make_director(FakeLlm())
        d.start_conversation("argue", ["wren", "the_clockmaker"], turns=4)
        pump(d, 2.0, until=lambda: not d._active_count())
        us = utterances(d)
        self.assertEqual(len(us), 4)
        speakers = [u["agent"] for u in us]
        self.assertTrue(all(a != b for a, b in zip(speakers, speakers[1:])))
        self.assertNotIn("<scream>", us[0]["text"])
        self.assertIn("<laugh>", us[0]["text"])
        self.assertNotIn("<laugh>", us[0]["subtitle"])

    def test_event_spam_is_bounded(self):
        d = make_director()
        for i in range(60):
            d.submit_event({"kind": "world_shift", "data": {"to": "plains"}})
        d.poll_once()
        self.assertLessEqual(d._active_count(), d.limits.max_conversations)
        pump(d, 2.0, until=lambda: not d._active_count())
        self.assertLessEqual(len(utterances(d)), d.limits.max_turns * d.limits.max_conversations + 2)
        self.assertGreater(d.suppressed, 0)

    def test_llm_failure_falls_back_and_reports(self):
        llm = FakeLlm(fail=True)
        d = make_director(llm)
        d.address("wren", "say hello")
        pump(d, 1.0, until=lambda: utterances(d))
        u = utterances(d)[0]
        self.assertEqual(u["source"], "mock")
        self.assertEqual(u["to"], "player")
        self.assertTrue(any(i["type"] == "error" and i["source"] == "llm" for i in d.stream(0, 0)["items"]))

    def test_llm_rate_and_session_caps(self):
        llm = FakeLlm()
        d = make_director(llm, llm_rpm=2)
        d.start_conversation("talk", ["wren", "the_tenant"], turns=5)
        pump(d, 2.0, until=lambda: not d._active_count())
        self.assertEqual(llm.calls, 2)
        self.assertTrue(any(u["source"].startswith("mock (model rate limit") for u in utterances(d)))
        d2 = make_director(FakeLlm(), llm_session_cap=1)
        d2.start_conversation("talk", ["wren", "the_tenant"], turns=3)
        pump(d2, 2.0, until=lambda: not d2._active_count())
        self.assertEqual(d2.primary.calls, 1)

    def test_stop_silence_and_entity_arrival(self):
        d = make_director()
        d.start_conversation("x", turns=6)
        self.assertEqual(d.stop(), 1)
        d.silence(30)
        d.submit_event({"kind": "watch_activated"})
        pump(d, 0.3)
        self.assertEqual(utterances(d), [])
        d.submit_event({"kind": "entity_arrived"})
        pump(d, 1.0, until=lambda: utterances(d))
        self.assertEqual(len(utterances(d)), 1)
        d.submit_event({"kind": "watch_activated"})
        pump(d, 0.3)
        self.assertEqual(len(utterances(d)), 1)

    def test_phone_call(self):
        d = make_director()
        d.start_conversation("background chatter", turns=6)
        c = d.call_start()
        self.assertEqual(c["agent"], "the_operator")
        self.assertIn("audio", c["line"])
        self.assertEqual(c["line"]["priority"], "phone")
        self.assertEqual(c["line"]["tier"], "flash")
        self.assertEqual(d._active_count(), 0)
        with self.assertRaises(ValueError):
            d.call_start()
        r = d.call_reply(c["call_id"], "a lighthouse")
        self.assertFalse(r["done"])
        r = d.call_reply(c["call_id"], "black rocks, fog, the lamp turning without any light, gulls that never land")
        self.assertTrue(r["done"])
        end = d.call_end(c["call_id"])
        self.assertIn("lighthouse", end["transcript"])
        with self.assertRaises(ValueError):
            d.call_reply(c["call_id"], "again")
        d.poll_once()
        self.assertTrue(any(e["kind"] == "phone_call_ended" for e in d.session.recent_events()))
        # Another game starting a session does not hang up a call in progress.
        c2 = d.call_start()
        d.start_session({})
        self.assertFalse(d.call_reply(c2["call_id"], "a field of glass under a white sky, nobody in it at all")["done"] is None)

    def test_phone_line_audio_is_started_before_the_reply(self):
        d = Director(PERSONAS, MemoryRelay(), MockDialogue(3), TtsService(FakeProvider(), TtsCache(None)),
                     Limits(pacing=False), seed=3)
        d.setup_relay()
        d.start_session({})
        c = d.call_start()
        job = d.tts.get(c["line"]["id"])
        self.assertIsNotNone(job)
        self.assertIn(c["line"]["audio"], ("pending", "ready"))
        self.assertEqual(job.model, "flash-model")
        d.poll_once()  # the relay copy must reuse the job, not synthesise twice
        self.assertEqual(d.tts.wait(c["line"]["id"], 5).status, "ready")
        self.assertEqual(len(d.tts.provider.calls), 1)

        opening = d.typed_phone_opening()["line"]
        self.assertEqual(opening["subtitle"], "What place can you picture?")
        self.assertEqual(opening["agent"], "the_operator")
        self.assertEqual(d.tts.wait(opening["id"], 5).status, "ready")
        self.assertEqual(d.call.id, c["call_id"])
        d.tts.close()

    def test_bad_events(self):
        d = make_director()
        for bad in ({"kind": "Bad Kind"}, {"kind": ""}, "nope"):
            with self.assertRaises(ValueError):
                d.submit_event(bad)
        ev = d.normalize_event({"kind": "custom", "detail": "x" * 999, "data": {"k": "v" * 999, "n": 3}})
        self.assertEqual(len(ev["detail"]), 300)
        self.assertEqual(len(ev["data"]["k"]), 200)


# --- Relaycast ----------------------------------------------------------------------

class FakeRelaycast:
    """Implements the subset of the Relaycast engine API the adapter uses."""

    def __init__(self):
        self.lock = threading.Lock()
        self.workspaces = {}      # key -> name
        self.agents = {}          # token -> name
        self.channels = {"general": []}
        self.dms = {}             # recipient -> [delivery]
        self.counter = 0
        self.posts = []
        outer = self

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def reply(self, status, data=None, error=None):
                body = json.dumps({"ok": False, "error": {"code": error}} if error else {"ok": True, "data": data}).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def auth(self):
                return (self.headers.get("Authorization") or "").removeprefix("Bearer ")

            def body(self):
                n = int(self.headers.get("Content-Length", "0"))
                return json.loads(self.rfile.read(n) or b"{}")

            def do_GET(self):
                u = urllib.parse.urlsplit(self.path)
                q = dict(urllib.parse.parse_qsl(u.query))
                tok = self.auth()
                with outer.lock:
                    if u.path == "/health":
                        return self.reply(200, {"status": "ok"})
                    m = re.match(r"^/v1/channels/([\w-]+)/messages$", u.path)
                    if m:
                        if tok not in outer.workspaces and tok not in outer.agents:
                            return self.reply(401, error="unauthorized")
                        msgs = outer.channels.get(m.group(1), [])
                        after = q.get("after")
                        if after:
                            ids = [x["id"] for x in msgs]
                            msgs = msgs[ids.index(after) + 1:] if after in ids else msgs
                        limit = int(q.get("limit", "50"))
                        return self.reply(200, msgs[-limit:] if not after else msgs[:limit])
                    if u.path == "/v1/deliveries":
                        name = outer.agents.get(tok)
                        if not name:
                            return self.reply(401, error="agent_token_required")
                        return self.reply(200, [d for d in outer.dms.get(name, []) if d["status"] != "acked"])
                return self.reply(404, error="not_found")

            def do_POST(self):
                u = urllib.parse.urlsplit(self.path)
                tok = self.auth()
                b = self.body()
                with outer.lock:
                    outer.counter += 1
                    n = outer.counter
                    if u.path == "/v1/workspaces":
                        key = f"rk_live_{n}"
                        outer.workspaces[key] = b["name"]
                        return self.reply(201, {"workspace_id": f"w{n}", "api_key": key})
                    if u.path == "/v1/agents":
                        if tok not in outer.workspaces:
                            return self.reply(401, error="unauthorized")
                        if b["name"] in outer.agents.values():
                            return self.reply(409, error="agent_already_exists")
                        t = f"at_live_{n}"
                        outer.agents[t] = b["name"]
                        return self.reply(201, {"id": f"a{n}", "name": b["name"], "token": t})
                    if u.path == "/v1/channels":
                        if b["name"] in outer.channels:
                            return self.reply(409, error="channel_exists")
                        outer.channels[b["name"]] = []
                        return self.reply(201, {"name": b["name"]})
                    m = re.match(r"^/v1/channels/([\w-]+)/(join|messages)$", u.path)
                    if m:
                        name = outer.agents.get(tok)
                        if not name:
                            return self.reply(403, error="agent_token_required")
                        if m.group(2) == "join":
                            return self.reply(200, {})
                        msg = {"id": f"msg{n:05d}", "agent_name": name, "text": b["text"],
                               "created_at": f"2026-11-03T00:00:{n:05d}"}
                        outer.channels[m.group(1)].append(msg)
                        outer.posts.append((name, m.group(1), b))
                        return self.reply(201, msg)
                    if u.path == "/v1/dm":
                        name = outer.agents.get(tok)
                        if not name:
                            return self.reply(403, error="agent_token_required")
                        msg = {"id": f"msg{n:05d}", "agent_name": name, "text": b["text"]}
                        outer.dms.setdefault(b["to"], []).append({"id": f"d{n}", "status": "queued", "message": msg})
                        outer.posts.append((name, "dm:" + b["to"], b))
                        return self.reply(201, {"conversation_id": "c1", "message": msg})
                    m = re.match(r"^/v1/deliveries/([\w-]+)/ack$", u.path)
                    if m:
                        for lst in outer.dms.values():
                            for d in lst:
                                if d["id"] == m.group(1):
                                    d["status"] = "acked"
                        return self.reply(200, {})
                return self.reply(404, error="not_found")

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_address[1]}"

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class RelaycastTest(unittest.TestCase):
    def setUp(self):
        self.fake = FakeRelaycast()
        self.tmp = tempfile.TemporaryDirectory()
        self.cred = Path(self.tmp.name) / "credentials.json"

    def tearDown(self):
        self.fake.close()
        self.tmp.cleanup()

    def test_setup_post_dm_poll_and_credentials(self):
        r = RelaycastRelay(self.fake.url, "psy-test", self.cred)
        r.setup(["a-one", "b-two"])
        self.assertEqual(stat.S_IMODE(os.stat(self.cred).st_mode), 0o600)
        creds = json.loads(self.cred.read_text())
        self.assertTrue(creds["workspace"].startswith("psy-test-"))
        self.assertEqual(set(creds["agents"]), {"a-one", "b-two"})
        self.assertNotIn(creds["api_key"], json.dumps(r.status()))
        r.post("a-one", CH_VOICES, "hello", {"kind": "x"})
        r.dm("a-one", "b-two", "psst")
        got = r.poll()
        self.assertEqual([(m.sender, m.text, bool(m.to)) for m in got], [("a-one", "hello", False), ("a-one", "psst", True)])
        self.assertEqual(r.poll(), [])
        # A second instance reuses the stored workspace and tokens.
        r2 = RelaycastRelay(self.fake.url, "psy-test", self.cred)
        r2.setup(["a-one", "b-two"])
        self.assertEqual(len(self.fake.workspaces), 1)
        with self.assertRaises(RelayError):
            r2.post("nobody", CH_VOICES, "x")

    def test_director_over_relaycast_and_degradation(self):
        relay = RelaycastRelay(self.fake.url, "psy-test", self.cred)
        d = make_director(relay=relay)
        d.submit_event({"kind": "watch_activated"})
        pump(d, 3.0, until=lambda: not d._active_count() and utterances(d))
        us = utterances(d)
        self.assertGreaterEqual(len(us), 2)
        senders = {name for name, ch, _ in self.fake.posts if ch != "psy-world"}
        self.assertGreaterEqual(len(senders), 2)
        self.assertTrue(any(name == "psy-world" for name, _, _ in self.fake.posts))
        self.assertEqual(d.health()["relay"]["mode"], "relaycast")
        self.fake.close()
        d.address("wren", "hello")
        pump(d, 1.0, until=lambda: len(utterances(d)) > len(us))
        h = d.health()
        self.assertEqual(h["relay"]["mode"], "memory")
        self.assertTrue(h["relay"]["degraded"])
        self.assertGreater(len(utterances(d)), len(us))
        self.fake = FakeRelaycast()  # for tearDown


# --- TTS ----------------------------------------------------------------------------

class FakeProvider(TtsProvider):
    name = "gemini"
    supports_streaming = True

    def __init__(self, fail=False):
        super().__init__("flash-model", "lite-model")
        self.calls = []
        self.fail = fail

    def ready(self):
        return True, "fake"

    def stream(self, req):
        self.calls.append(req)
        if self.fail:
            raise TtsError("nope")
        yield b"\x01\x00" * 100
        yield b"\x02\x00" * 100


class TtsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.tmp.cleanup()

    def utt(self, i, tier="flash", text="Hello <laugh> there", delivery="whisper"):
        return {"id": f"u{i}", "text": text, "tier": tier, "delivery": delivery}

    def test_routing_style_cache_and_budget(self):
        prov = FakeProvider()
        svc = TtsService(prov, TtsCache(Path(self.tmp.name)), rpm=3, session_char_cap=1000)
        wren = PERSONAS["wren"]
        j = svc.wait(svc.submit(self.utt(1), wren).utt_id, 5)
        self.assertEqual(j.status, "ready")
        self.assertEqual(len(j.pcm()), 400)
        req = prov.calls[0]
        self.assertEqual((req.model, req.voice), ("flash-model", "Leda"))
        self.assertIn("<laugh>", req.text)
        self.assertIn("whispering", wren.tts["style"] + "whispering")
        self.assertIn("close to the listener's ear", req.style)
        j2 = svc.submit(self.utt(2), wren)
        self.assertTrue(j2.cached)
        self.assertEqual(len(prov.calls), 1)
        svc.wait(svc.submit(self.utt(3, "lite", "other"), wren).utt_id, 5)
        self.assertEqual(prov.calls[-1].model, "lite-model")
        self.assertIn("giggling", prov.calls[-1].style)
        svc.wait(svc.submit(self.utt(4, "lite", "third"), wren).utt_id, 5)
        j5 = svc.submit(self.utt(5, "lite", "fourth"), wren)
        self.assertEqual((j5.status, j5.reason), ("none", "TTS rate limit"))
        svc.close()

    def test_errors_streaming_and_mock(self):
        svc = TtsService(FakeProvider(fail=True), TtsCache(None))
        j = svc.wait(svc.submit(self.utt(1), PERSONAS["wren"]).utt_id, 5)
        self.assertEqual(j.status, "error")
        self.assertEqual(svc.status()["errors"], 1)
        svc2 = TtsService(FakeProvider(), TtsCache(None))
        job = svc2.submit(self.utt(2), PERSONAS["wren"])
        self.assertEqual(b"".join(svc2.iter_chunks(job, 5)), b"\x01\x00" * 100 + b"\x02\x00" * 100)
        m = TtsService(MockTts(), TtsCache(None))
        self.assertEqual(m.submit(self.utt(3), PERSONAS["wren"]).status, "none")
        for s in (svc, svc2, m):
            s.close()

    def test_provider_rate_limit_pauses_tts(self):
        class Limited(FakeProvider):
            def stream(self, req):
                self.calls.append(req)
                raise TtsError("gemini: ClientError: 429 RESOURCE_EXHAUSTED. Please retry in 12.5s.")
                yield b""
        prov = Limited()
        svc = TtsService(prov, TtsCache(None), rpm=50)
        j = svc.wait(svc.submit(self.utt(1), PERSONAS["wren"]).utt_id, 5)
        self.assertEqual(j.status, "error")
        j2 = svc.submit(self.utt(2, text="another line"), PERSONAS["wren"])
        self.assertEqual(j2.status, "none")
        self.assertIn("rate limit", j2.reason)
        # A flash line tries the lite model once (separate quota); both limited -> pause.
        self.assertEqual([c.model for c in prov.calls][-1], prov.lite_model)
        self.assertLessEqual(len(prov.calls), 2)
        self.assertEqual(svc.status()["rate_limited"], 1)
        self.assertGreater(svc.status()["paused_for"], 5)
        from tts import retry_delay
        self.assertEqual(retry_delay("'retryDelay': '40s'"), 40.0)
        self.assertEqual(retry_delay("nothing here"), 30.0)
        svc.close()

    def test_hung_provider_is_abandoned_and_tiers_filter(self):
        class Hung(FakeProvider):
            def stream(self, req):
                self.calls.append(req)
                time.sleep(3)  # like an SDK sleeping on Retry-After
                yield b"\x01\x00"
        prov = Hung()
        svc = TtsService(prov, TtsCache(None), call_timeout=0.3, pause_after_timeout=30)
        t0 = time.monotonic()
        j = svc.wait(svc.submit(self.utt(1), PERSONAS["wren"]).utt_id, 5)
        self.assertLess(time.monotonic() - t0, 2.0)
        self.assertEqual(j.status, "error")
        self.assertEqual(svc.status()["timeouts"], 1)
        # One stalled request skips only that line; the next one is still tried.
        self.assertEqual(svc.status()["paused_for"], 0)
        j2 = svc.submit(self.utt(2, text="more"), PERSONAS["wren"])
        self.assertNotEqual(j2.status, "none")
        svc.wait(j2.utt_id, 5)
        # A second stall in a row pauses TTS (placeholder voices) briefly.
        self.assertGreater(svc.status()["paused_for"], 0)
        self.assertEqual(svc.submit(self.utt(5, text="again"), PERSONAS["wren"]).status, "none")
        svc.close()
        only_flash = TtsService(FakeProvider(), TtsCache(None), tiers=("flash",))
        self.assertEqual(only_flash.submit(self.utt(3, tier="lite"), PERSONAS["wren"]).status, "none")
        self.assertNotEqual(only_flash.submit(self.utt(4, tier="flash"), PERSONAS["wren"]).status, "none")
        only_flash.close()

    def test_stale_jobs_are_skipped(self):
        prov = FakeProvider()
        svc = TtsService(prov, TtsCache(None), stale_after=0.0)
        j = svc.wait(svc.submit(self.utt(1), PERSONAS["wren"]).utt_id, 5)
        self.assertEqual(j.status, "none")
        self.assertEqual(prov.calls, [])
        self.assertEqual(svc.status()["stale_skipped"], 1)
        svc.close()

    def test_wav_helpers(self):
        pcm = b"\x00\x01" * 50
        wav = wav_bytes(pcm)
        self.assertEqual(wav[:4], b"RIFF")
        self.assertEqual(pcm_from_audio(wav), pcm)
        self.assertEqual(pcm_from_audio(pcm), pcm)

    def test_gemini_adapter_with_fake_sdk_client(self):
        sent = []
        audio = base64.b64encode(wav_bytes(b"\x05\x00" * 10)).decode()

        def create(**kw):
            sent.append(kw)
            if kw.get("stream"):
                return iter([SimpleNamespace(event_type="step.start"),
                             SimpleNamespace(event_type="step.delta", delta=SimpleNamespace(type="audio", data=base64.b64encode(b"\x07\x00" * 4).decode())),
                             SimpleNamespace(event_type="step.delta", delta=SimpleNamespace(type="text", data=None))])
            return SimpleNamespace(output_audio=SimpleNamespace(data=audio))

        client = SimpleNamespace(interactions=SimpleNamespace(create=create))
        g = GeminiTts("", "gemini-3.8-flash-tts", "gemini-3.8-flash-lite-tts", client=client)
        self.assertTrue(g.ready()[0])
        svc = TtsService(g, TtsCache(None), streaming=False)
        req = svc.request_for(self.utt(1), PERSONAS["the_clockmaker"])
        self.assertEqual(g.synthesize(req), b"\x05\x00" * 10)
        kw = sent[0]
        self.assertEqual(kw["model"], "gemini-3.8-flash-tts")
        self.assertEqual(kw["generation_config"], {"speech_config": [{"voice": "Charon"}]})
        self.assertEqual(kw["response_format"]["mime_type"], "audio/l16")
        item = kw["input"][0]["content"][0]
        self.assertEqual(item["text"], "Hello <laugh> there")
        self.assertEqual(item["annotations"][0]["type"], "speech_metadata")
        self.assertEqual(b"".join(g.stream(req)), b"\x07\x00" * 4)
        self.assertTrue(sent[1]["stream"])
        svc.close()
        self.assertFalse(GeminiTts("", "a", "b").ready()[0])

    def test_openrouter_adapter_parses_sse(self):
        bodies = []

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_POST(self):
                bodies.append((json.loads(self.rfile.read(int(self.headers["Content-Length"]))), dict(self.headers)))
                chunks = [{"choices": [{"delta": {"audio": {"transcript": "Hel"}}}]},
                          {"choices": [{"delta": {"audio": {"data": base64.b64encode(b"\x09\x00" * 3).decode()}}}]},
                          {"choices": [{"delta": {"audio": {"data": base64.b64encode(b"\x0a\x00").decode()}}}]}]
                payload = "".join(f"data: {json.dumps(c)}\n\n" for c in chunks) + "data: [DONE]\n\n"
                data = payload.encode()
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

        server = ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            o = OpenRouterAudioTts("sk-secret", "openai/gpt-audio-mini", "openai/gpt-audio-mini",
                                   base_url=f"http://127.0.0.1:{server.server_address[1]}")
            svc = TtsService(o, TtsCache(None))
            req = svc.request_for(self.utt(1), PERSONAS["wren"])
            self.assertEqual(req.voice, "shimmer")
            self.assertEqual(req.text, "Hello <laugh> there")
            self.assertEqual(o.synthesize(req), b"\x09\x00" * 3 + b"\x0a\x00")
            body, headers = bodies[0]
            self.assertTrue(body["stream"])
            self.assertEqual(body["messages"][1]["content"], "Line:\nHello there")
            self.assertEqual(body["audio"], {"voice": "shimmer", "format": "pcm16"})
            self.assertIn("soft, wrong-sounding laugh", body["messages"][0]["content"])
            self.assertEqual(headers["Authorization"], "Bearer sk-secret")
            svc.close()
        finally:
            server.shutdown()
            server.server_close()
        self.assertFalse(OpenRouterAudioTts("", "m", "m").ready()[0])


# --- HTTP API -----------------------------------------------------------------------

class HttpApiTest(unittest.TestCase):
    def setUp(self):
        self.d = Director(PERSONAS, MemoryRelay(), MockDialogue(5), TtsService(MockTts(), TtsCache(None)),
                          Limits(pacing=False, poll_interval=0.02), seed=5)
        self.d.start()
        self.server = vd.make_server(self.d, "127.0.0.1", 0)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_address[1]}"

    def tearDown(self):
        self.d.stop_threads()
        self.server.shutdown()
        self.server.server_close()

    def call(self, method, path, payload=None, raw=None):
        data = raw if raw is not None else (json.dumps(payload).encode() if payload is not None else None)
        req = urllib.request.Request(self.url + path, data=data, method=method,
                                     headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                body = r.read()
                return r.status, (json.loads(body) if body else {})
        except urllib.error.HTTPError as e:
            with e:
                return e.code, json.loads(e.read() or b"{}")

    def test_full_flow(self):
        s, h = self.call("GET", "/health")
        self.assertEqual(s, 200)
        self.assertEqual(h["relay"]["mode"], "memory")
        s, r = self.call("POST", "/v1/session", {"session_count": 1})
        self.assertEqual(len(r["agents"]), len(PERSONAS))
        self.assertEqual(self.call("POST", "/v1/events", {"kind": "watch_activated"})[0], 200)
        t0 = time.monotonic()
        s, st = self.call("GET", "/v1/stream?after=0&wait=5")
        self.assertLess(time.monotonic() - t0, 4.5)
        seq, items = st["seq"], st["items"]
        deadline = time.monotonic() + 5
        while sum(1 for i in items if i["type"] == "utterance") < 2 and time.monotonic() < deadline:
            s, st = self.call("GET", f"/v1/stream?after={seq}&wait=2")
            seq = st["seq"]
            items += st["items"]
        us = [i for i in items if i["type"] == "utterance"]
        self.assertGreaterEqual(len(us), 2)
        s, _ = self.call("GET", f"/v1/audio/{us[0]['id']}")
        self.assertEqual(s, 204)
        s, c = self.call("POST", "/v1/call/start", {})
        self.assertEqual(c["agent"], "the_operator")
        s, r = self.call("POST", "/v1/call/reply", {"call_id": c["call_id"], "text": "an orchard in snow at dusk with crows in the branches and a lantern"})
        self.assertTrue(r["done"])
        s, e = self.call("POST", "/v1/call/end", {"call_id": c["call_id"]})
        self.assertIn("orchard", e["transcript"])
        self.assertTrue(h["typed_phone_opening"])
        s, opening = self.call("POST", "/v1/call/start", {"opening_only": True})
        self.assertEqual(s, 200)
        self.assertEqual(opening["line"]["agent"], "the_operator")
        self.assertIsNone(self.d.call)
        s, lg = self.call("GET", "/v1/log?n=50")
        self.assertTrue(any(rec["type"] == "call_end" for rec in lg["records"]))

    def test_streamed_audio_is_valid_http11_chunked(self):
        # Chunked framing in an HTTP/1.0 reply reached the hosted game through
        # the Cloudflare tunnel as raw bytes: the chunk sizes played as static.
        import socket
        from tts import TtsJob
        job = TtsJob("u1-abc", status="ready", chunks=[b"\x01\x00" * 300, b"\x02\x00" * 7])
        with self.d.tts._lock:
            self.d.tts.jobs["u1-abc"] = job
        s = socket.create_connection(self.server.server_address, timeout=5)
        s.sendall(b"GET /v1/audio/u1-abc?stream=1 HTTP/1.1\r\nHost: x\r\n\r\n")
        raw = b""
        while chunk := s.recv(65536):
            raw += chunk  # the server closes the connection after the stream
        s.close()
        head, _, body = raw.partition(b"\r\n\r\n")
        self.assertTrue(head.startswith(b"HTTP/1.1 200"), head[:40])
        self.assertIn(b"transfer-encoding: chunked", head.lower())
        pcm, rest = b"", body
        while True:
            size, _, rest = rest.partition(b"\r\n")
            n = int(size, 16)
            if n == 0:
                break
            pcm, rest = pcm + rest[:n], rest[n + 2:]
        self.assertEqual(pcm, job.pcm())

    def test_errors(self):
        self.assertEqual(self.call("POST", "/v1/events", {"kind": "NOT OK"})[0], 400)
        self.assertEqual(self.call("POST", "/v1/events", raw=b"{nope")[0], 400)
        self.assertEqual(self.call("POST", "/v1/events", raw=b"x" * (vd.MAX_BODY + 1))[0], 413)
        self.assertEqual(self.call("POST", "/v1/address", {"agent": "nobody"})[0], 400)
        self.assertEqual(self.call("POST", "/v1/call/reply", {"call_id": "x", "text": "y"})[0], 400)
        self.assertEqual(self.call("GET", "/v1/nothing")[0], 404)
        self.assertEqual(self.call("GET", "/v1/audio/../../etc")[0], 404)


if __name__ == "__main__":
    unittest.main()
