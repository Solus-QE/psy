"""Tests for the Voice Council (council.py): no network beyond 127.0.0.1.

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

import council  # noqa: E402
import voice_director as vd  # noqa: E402
from dialogue import DialogueError, MockDialogue  # noqa: E402
from orchestrator import Director, Limits  # noqa: E402
from relay import MemoryRelay, RelaycastRelay  # noqa: E402
from test_voice_director import PERSONAS, FakeLlm, FakeRelaycast, make_director  # noqa: E402

DINER = "A rain-lashed diner at 2 AM, a long counter, red booths and a buzzing neon sign."


class CouncilLlm(FakeLlm):
    """A model that also answers raw completions (the council's proposals)."""

    def __init__(self, replies=None, fail=False):
        super().__init__(fail)
        self.replies = list(replies or [])
        self.prompts: list = []

    def complete(self, messages, max_tokens=200, temperature=0.9):
        self.calls += 1
        self.prompts.append(messages)
        if self.fail:
            raise DialogueError("boom")
        if self.replies:
            r = self.replies.pop(0)
            return r if isinstance(r, str) else json.dumps(r)
        return json.dumps({"line": "I leave a lantern by the door.",
                           "object": {"kind": "lantern", "name": "a lantern", "message": "Still warm.", "near": "counter"}})


def council_items(d: Director, event: str = "") -> list:
    return [i for i in d.stream(0, 0)["items"] if i["type"] == "council" and (not event or i["event"] == event)]


def run_council(d: Director, cid: str = "c1", description: str = DINER, seconds: float = 10.0) -> dict:
    d.convene_council(cid, description)
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        d.poll_once()
        done = [i for i in council_items(d, "done") if i["council_id"] == cid]
        if done:
            d.poll_once()
            return done[0]
        time.sleep(0.02)
    raise AssertionError("council never finished")


class CouncilTest(unittest.TestCase):
    def setUp(self):
        self._chance = council.STRIKE_CHANCE

    def tearDown(self):
        council.STRIKE_CHANCE = self._chance

    def test_scripted_council_over_the_relay(self):
        d = make_director()
        done = run_council(d)
        accepted = done["contributions"]
        self.assertGreaterEqual(len(done["members"]), 2)
        self.assertGreaterEqual(len(accepted) + len(done["struck"]), 2)
        kinds = council.object_kinds()
        for c in accepted:
            self.assertIn(c["agent"], PERSONAS)
            self.assertIn(c["object"]["kind"], kinds)
            self.assertNotIn(c["object"]["kind"], council.FORBIDDEN_KINDS)
            self.assertTrue(c["line"])
            self.assertLessEqual(len(c["object"]["name"]), council.MAX_NAME)
        self.assertEqual(len({c["object"]["kind"] for c in accepted}), len(accepted), "no two voices leave the same kind")
        # The description's words steer the scripted choices: a diner gets Wren's spinning stool.
        wren = [c for c in accepted if c["agent"] == "wren"]
        if wren:
            self.assertEqual(wren[0]["object"]["kind"], "bar_stool")
        # Every proposal travelled over the relay under the voice's own identity.
        posted = [m for m in d.relay.history if m.data.get("kind") == "contribution"]
        self.assertGreaterEqual(len(posted), len(accepted))
        for m in posted:
            self.assertEqual(m.sender, d.workers[m.data["contribution"]["agent"]].relay_name)
            self.assertEqual(m.channel, "psy-voices")
        # ... and was heard as a line, and reached the game as a council item.
        heard = [u for u in d.stream(0, 0)["items"] if u["type"] == "utterance" and u.get("topic") == "memory_forming"]
        self.assertGreaterEqual(len(heard), len(posted))
        self.assertEqual(len(council_items(d, "contribution")), len(posted))

    def test_a_strike_removes_the_contribution_and_dms_its_owner(self):
        council.STRIKE_CHANCE = 1.0
        d = make_director()
        done = run_council(d, "c-strike")
        self.assertEqual(len(done["struck"]), 1)
        s = done["struck"][0]
        self.assertLess(PERSONAS[s["agent"]].affinity(s["target_agent"]), council.STRIKE_AFFINITY)
        self.assertNotIn(s["target"], [c["id"] for c in done["contributions"]])
        self.assertTrue(s["line"])
        dms = [m for m in d.relay.history if m.to and m.data.get("kind") == "strike_notice"]
        self.assertEqual(len(dms), 1)
        self.assertEqual(dms[0].to, d.workers[s["target_agent"]].relay_name)
        self.assertEqual(len(council_items(d, "strike")), 1)

    def test_model_proposals_are_validated(self):
        llm = CouncilLlm(replies=[
            {"line": "A spaceship. Obviously.", "object": {"kind": "spaceship", "name": "x"}},  # unknown kind
            {"line": "", "object": {"kind": "mirror", "name": "a mirror"}},                      # no line
            "not json at all",
        ])
        d = make_director(dialogue=llm)
        council.STRIKE_CHANCE = 0.0
        done = run_council(d, "c-llm")
        self.assertGreaterEqual(len(done["contributions"]), 2)
        sources = [c["source"] for c in done["contributions"]]
        self.assertIn("mock", sources, "a rejected proposal falls back to the voice's scripted one")
        self.assertIn("llm", sources)
        for c in done["contributions"]:
            self.assertNotEqual(c["object"]["kind"], "spaceship")
        self.assertLessEqual(llm.calls, council.MAX_MEMBERS + 1)
        system = llm.prompts[0][0]["content"]
        self.assertIn("lantern", system)
        self.assertNotIn("custom,", system)
        self.assertIn(DINER, llm.prompts[0][1]["content"])

    def test_budget_exhausted_still_finishes(self):
        llm = CouncilLlm()
        d = make_director(dialogue=llm, llm_session_cap=0)
        done = run_council(d, "c-budget")
        self.assertEqual(llm.calls, 0)
        self.assertTrue(all(c["source"] == "mock" for c in done["contributions"]))

    def test_failing_model_still_finishes(self):
        d = make_director(dialogue=CouncilLlm(fail=True))
        done = run_council(d, "c-fail")
        self.assertGreaterEqual(len(done["contributions"]), 1)

    def test_validation_and_idempotence(self):
        d = make_director()
        with self.assertRaises(ValueError):
            d.convene_council("bad id!", DINER)
        with self.assertRaises(ValueError):
            d.convene_council("ok", "   ")
        a = d.convene_council("same", DINER)
        b = d.convene_council("same", DINER)
        self.assertEqual(a["members"], b["members"])
        run_council(d, "same")
        self.assertEqual(len([i for i in council_items(d, "done") if i["council_id"] == "same"]), 1)

    def test_clean_object(self):
        kinds = council.object_kinds()
        self.assertIsNone(council.clean_object({"kind": "custom"}, kinds))
        self.assertIsNone(council.clean_object("lamp", kinds))
        o = council.clean_object({"kind": "Bar Stool", "name": "x" * 99, "message": "  a \n b  "}, kinds)
        self.assertEqual(o["kind"], "bar_stool")
        self.assertEqual(len(o["name"]), council.MAX_NAME)
        self.assertEqual(o["message"], "a b")


class CouncilRelaycastTest(unittest.TestCase):
    def test_council_over_relaycast(self):
        fake = FakeRelaycast()
        tmp = tempfile.TemporaryDirectory()
        try:
            relay = RelaycastRelay(fake.url, "psy-test", Path(tmp.name) / "credentials.json")
            d = make_director(relay=relay)
            done = run_council(d, "c-rc")
            self.assertGreaterEqual(len(done["contributions"]), 1)
            senders = {name for name, ch, _ in fake.posts if ch == "psy-voices"}
            self.assertTrue({d.workers[c["agent"]].relay_name for c in done["contributions"]} <= senders)
            self.assertEqual(d.health()["relay"]["mode"], "relaycast")
        finally:
            fake.close()
            tmp.cleanup()


class CouncilHttpTest(unittest.TestCase):
    def setUp(self):
        self.d = Director(PERSONAS, MemoryRelay(), MockDialogue(5), None, Limits(pacing=False, poll_interval=0.02), seed=5)
        self.d.start()
        self.server = vd.make_server(self.d, "127.0.0.1", 0)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_address[1]}"

    def tearDown(self):
        self.d.stop_threads()
        self.server.shutdown()
        self.server.server_close()

    def call(self, method, path, payload=None):
        req = urllib.request.Request(self.url + path, data=json.dumps(payload).encode() if payload is not None else None,
                                     method=method, headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                return r.status, json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            with e:
                return e.code, json.loads(e.read() or b"{}")

    def test_council_endpoint(self):
        s, r = self.call("POST", "/v1/council", {"council_id": "h1", "description": DINER})
        self.assertEqual(s, 200, r)
        self.assertEqual(r["council_id"], "h1")
        seq, done = 0, None
        deadline = time.monotonic() + 10
        while done is None and time.monotonic() < deadline:
            s, st = self.call("GET", f"/v1/stream?after={seq}&wait=2")
            seq = st["seq"]
            done = next((i for i in st["items"] if i["type"] == "council" and i["event"] == "done"), None)
        self.assertIsNotNone(done)
        self.assertEqual(self.call("POST", "/v1/council", {"council_id": "x y", "description": DINER})[0], 400)
        self.assertEqual(self.call("POST", "/v1/council", {"council_id": "h2"})[0], 400)


if __name__ == "__main__":
    unittest.main()
