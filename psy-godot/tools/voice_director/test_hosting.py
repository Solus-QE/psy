"""Hosting safeguards: one game at a time holds the voices (lease), and daily
ceilings on model calls, TTS characters and memory generation that survive
restarts. No network beyond 127.0.0.1, no API keys.

    python3 -m unittest discover -s tools/voice_director -p "test_*.py"
"""

from __future__ import annotations

import json
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / "memory_proxy"))

import memory_proxy as mp  # noqa: E402
import voice_director as vd  # noqa: E402
from dialogue import MockDialogue  # noqa: E402
from memory_proxy import DailyBudget  # noqa: E402
from orchestrator import Director, Limits  # noqa: E402
from personas import load_personas  # noqa: E402
from relay import MemoryRelay  # noqa: E402
from tts import MockTts, TtsCache, TtsService  # noqa: E402

PERSONAS = load_personas()


class FakeLlm:
    name = "fake"
    model = "fake/model"

    def __init__(self):
        self.calls = 0

    def generate(self, req):
        self.calls += 1
        return {"text": "A line.", "to": "all", "delivery": "speak", "end": False, "source": "llm:fake"}


def http(url, method="GET", body=None, client=""):
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Content-Type": "application/json"}
    if client:
        headers["X-Psy-Client"] = client
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        with e:
            return e.code, json.loads(e.read() or b"{}")


class DailyBudgetTest(unittest.TestCase):
    def test_cap_persists_and_resets_daily(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "usage.json"
            b = DailyBudget(path, {"llm": 3})
            self.assertTrue(all(b.allow("llm") for _ in range(3)))
            self.assertFalse(b.allow("llm"))
            self.assertTrue(b.allow("other"), "keys without a cap are unlimited")
            b2 = DailyBudget(path, {"llm": 3})
            self.assertFalse(b2.allow("llm"), "the count survives a restart")
            b2._day = "2000-01-01"  # a new day
            self.assertTrue(b2.allow("llm"))
            self.assertFalse(DailyBudget(None, {"x": 1}).allow("x", 2), "an amount over the cap is refused")


class LeaseTest(unittest.TestCase):
    def test_one_client_at_a_time(self):
        d = Director(PERSONAS, MemoryRelay(), MockDialogue(1), None, Limits(pacing=False, lease_seconds=60), seed=1)
        self.assertTrue(d.lease("a", claim=True))
        self.assertFalse(d.lease("b", claim=True), "another game cannot take the voices")
        self.assertFalse(d.lease("b"))
        self.assertTrue(d.lease("a"), "the holder keeps them while it polls")
        d._lease_seen -= 61
        self.assertFalse(d.lease("a"), "silence for longer than the lease releases them")
        self.assertTrue(d.lease("b", claim=True), "and the next game can take them")

    def test_no_lease_for_local_play(self):
        d = Director(PERSONAS, MemoryRelay(), MockDialogue(1), None, Limits(pacing=False), seed=1)
        self.assertTrue(d.lease("a", claim=True) and d.lease("b", claim=True))

    def test_http_busy(self):
        d = Director(PERSONAS, MemoryRelay(), MockDialogue(5), None,
                     Limits(pacing=False, poll_interval=0.02, lease_seconds=60), seed=5)
        d.start()
        server = vd.make_server(d, "127.0.0.1", 0)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        url = f"http://127.0.0.1:{server.server_address[1]}"
        try:
            self.assertEqual(http(url + "/v1/session", "POST", {"session_count": 1}, "game-a")[0], 200)
            s, r = http(url + "/v1/session", "POST", {"session_count": 1}, "game-b")
            self.assertEqual((s, r.get("code")), (409, "busy"))
            self.assertEqual(http(url + "/v1/events", "POST", {"kind": "idle"}, "game-b")[0], 409)
            self.assertEqual(http(url + "/v1/stream?after=0&wait=0", client="game-b")[0], 409)
            self.assertEqual(http(url + "/v1/events", "POST", {"kind": "idle"}, "game-a")[0], 200)
            self.assertEqual(http(url + "/v1/stream?after=0&wait=0", client="game-a")[0], 200)
            self.assertEqual(http(url + "/health", client="game-b")[0], 200, "health is always open")
        finally:
            d.stop_threads()
            server.shutdown()
            server.server_close()


class DailyCapsTest(unittest.TestCase):
    def test_model_calls_stop_at_the_daily_cap(self):
        with tempfile.TemporaryDirectory() as tmp:
            llm = FakeLlm()
            d = Director(PERSONAS, MemoryRelay(), llm, None, Limits(pacing=False, llm_daily_cap=2), seed=2, state_dir=Path(tmp))
            d.setup_relay()
            d.start_session({"session_count": 1})
            d.start_conversation("talk", ["wren", "the_clockmaker"], turns=4)
            end = time.monotonic() + 3
            while d._active_count() and time.monotonic() < end:
                d.poll_once()
                d.tick()
                time.sleep(0.01)
            self.assertEqual(llm.calls, 2)
            sources = [i["source"] for i in d.stream(0, 0)["items"] if i["type"] == "utterance"]
            self.assertTrue(any("daily model-call cap" in s for s in sources), sources)
            self.assertTrue((Path(tmp) / "usage.json").exists())

    def test_tts_daily_characters(self):
        t = TtsService(MockTts(), TtsCache(None))
        t.daily = DailyBudget(None, {"tts_chars": 50})
        self.assertTrue(t._budget_ok(40)[0])
        ok, why = t._budget_ok(40)
        self.assertFalse(ok)
        self.assertIn("daily", why)

    def test_memory_proxy_daily_cap(self):
        cfg = mp.Config(mock=False, daily_memory_cap=1)
        orig = mp.generate_spec
        mp.generate_spec = lambda c, desc, *, compact=False: (
            {"schema_version": 1, "title": "t", "layout": {"kind": "room"}, "objects": []},
            "fake",
        )
        server = mp.make_server(cfg, "127.0.0.1", 0)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        url = f"http://127.0.0.1:{server.server_address[1]}/v1/memory"
        try:
            self.assertEqual(http(url, "POST", {"description": "a room"})[0], 200)
            s, r = http(url, "POST", {"description": "another room"})
            self.assertEqual(s, 429)
            self.assertIn("daily", r["error"])
        finally:
            mp.generate_spec = orig
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    unittest.main()
