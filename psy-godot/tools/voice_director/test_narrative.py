"""Milestone 5: the director's side of persistent narrative memory (no network
beyond 127.0.0.1, no API keys, no model calls).

    python3 -m unittest discover -s tools/voice_director -p "test_*.py"
"""

from __future__ import annotations

import json
import os
import sys
import tempfile
import threading
import time
import unittest
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / "memory_proxy"))

import voice_director as vd  # noqa: E402
from dialogue import MockDialogue, TurnRequest, build_messages  # noqa: E402
from orchestrator import Director, Limits  # noqa: E402
from personas import load_personas  # noqa: E402
from relay import MemoryRelay  # noqa: E402
from session_log import JsonFilePersistentMemory  # noqa: E402

PERSONAS = load_personas()

NARRATIVE = {
    "stage": 2, "stage_name": "echo", "awareness": 0.5, "reference_chance": 1.0,
    "shared": ["They once walked through a memory of their own, \"The Cathedral\"."],
    "patterns": ["They let the telephone ring. 3 times now."],
    "per_agent": {
        "wren": [{"id": "r1", "text": "In \"The Cathedral\" they touched the weeping saint.", "slot": "object",
                  "values": {"object": "weeping saint", "title": "the cathedral"}}],
        "the_clockmaker": [{"id": "r2", "text": "The figure reached them after 14 blinks.", "slot": "arrived",
                            "values": {"count": "14"}}],
    },
}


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


class RecordingLlm:
    """Stands in for the model: records the prompts it would have been sent."""
    name = "fake"
    model = "fake/model"

    def __init__(self):
        self.prompts = []

    def generate(self, req):
        self.prompts.append(build_messages(req)[1]["content"])
        return {"text": "A line.", "to": "player" if req.address_player else "all", "delivery": "speak",
                "end": False, "source": "llm:fake"}


def make(dialogue=None, log_dir=None, persistent=None, context=None) -> Director:
    d = Director(PERSONAS, MemoryRelay(), dialogue or MockDialogue(3), None, Limits(pacing=False),
                 log_dir=log_dir, persistent=persistent, seed=3)
    d.setup_relay()
    d.start_session(context if context is not None else {"session_count": 3, "narrative": NARRATIVE})
    return d


class NarrativeContextTest(unittest.TestCase):
    def test_personas_load_history_lines(self):
        for p in PERSONAS.values():
            self.assertTrue(p.history_lines, p.id)
            self.assertIn("memory", p.history_lines)

    def test_context_is_bounded_and_typed(self):
        d = make()
        huge = {"stage": 99, "reference_chance": 7, "awareness": "x", "shared": ["s" * 999] * 20,
                "patterns": [1, 2, 3, 4], "per_agent": {"wren": [{"id": "a", "text": "t" * 999, "values": {"k": "v" * 999}}] * 10,
                                                        "nobody": [{"id": "b", "text": "x"}], "the_tenant": "not a list"}}
        n = d.clean_narrative(huge)
        self.assertEqual(n["stage"], 9)
        self.assertEqual(n["reference_chance"], 1.0)
        self.assertEqual(n["awareness"], 0.0)
        self.assertLessEqual(len(n["shared"]), 3)
        self.assertTrue(all(len(s) <= 160 for s in n["shared"]))
        self.assertLessEqual(len(n["patterns"]), 2)
        self.assertEqual(set(n["per_agent"]), {"wren"})
        self.assertLessEqual(len(n["per_agent"]["wren"]), 4)
        self.assertLessEqual(len(n["per_agent"]["wren"][0]["text"]), 160)
        self.assertLessEqual(len(n["per_agent"]["wren"][0]["values"]["k"]), 60)
        self.assertEqual(d.clean_narrative("nope"), {})
        self.assertEqual(d.clean_narrative(None), {})

    def test_each_voice_gets_its_own_recollections(self):
        d = make()
        self.assertEqual(d.workers["wren"].recollections[0]["id"], "r1")
        self.assertEqual(d.workers["the_clockmaker"].recollections[0]["id"], "r2")
        self.assertEqual(d.workers["the_tenant"].recollections, [])
        d.start_session({"session_count": 4})
        self.assertEqual(d.workers["wren"].recollections, [], "a session without narrative clears them")

    def test_prompt_includes_recollections_only_on_reference_turns(self):
        p = PERSONAS["wren"]
        base = dict(speaker=p, roster=PERSONAS, topic={"kind": "session_started", "summary": "woke"},
                    session_context={"session_count": 3, "narrative": NARRATIVE},
                    recollections=NARRATIVE["per_agent"]["wren"])
        on = build_messages(TurnRequest(**base, reference=True))[1]["content"]
        off = build_messages(TurnRequest(**base, reference=False))[1]["content"]
        self.assertIn("Half-remembered", on)
        self.assertIn("weeping saint", on)
        self.assertIn("telephone ring", on)
        self.assertIn("Never announce", on)
        self.assertNotIn("Half-remembered", off)
        self.assertNotIn("weeping saint", off)

    def test_reference_chance_is_respected_and_costs_no_extra_calls(self):
        llm = RecordingLlm()
        d = make(llm, context={"session_count": 3, "narrative": {**NARRATIVE, "reference_chance": 0.0}})
        d.start_conversation("talk", ["wren", "the_clockmaker"], turns=4)
        pump(d, 2.0, until=lambda: not d._active_count())
        self.assertTrue(llm.prompts)
        self.assertFalse(any("Half-remembered" in p for p in llm.prompts), "chance 0: never")
        calls_without = len(llm.prompts)
        llm2 = RecordingLlm()
        d2 = make(llm2)
        d2.start_conversation("talk", ["wren", "the_clockmaker"], turns=4)
        pump(d2, 2.0, until=lambda: not d2._active_count())
        self.assertTrue(all("Half-remembered" in p for p in llm2.prompts), "chance 1: on every eligible turn")
        self.assertEqual(len(llm2.prompts), calls_without, "remembering adds no model calls")

    def test_mock_voices_speak_a_remembered_line_once(self):
        d = make()
        d.address("wren", "")
        pump(d, 1.5, until=lambda: utterances(d))
        u = utterances(d)[0]
        self.assertIn("weeping saint", u["text"].lower())
        self.assertEqual(u["to"], "player")
        req = d._turn_request(next(iter(d.conversations.values())) if d.conversations else
                              d._open_conversation({"kind": "custom", "summary": "x"}, ["wren"], 1, False), "wren")
        self.assertIsNone(d.mock.history_line(req), "each recollection is used once")


class ForgetTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.logs = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_forget_deletes_logs_and_persistent_memory(self):
        pm = JsonFilePersistentMemory(self.logs / "persistent.json")
        d = make(log_dir=self.logs, persistent=pm)
        d.submit_event({"kind": "player_said", "detail": "The listener described a lighthouse."})
        pump(d, 0.5)
        (self.logs / "persistent.json").write_text(json.dumps({"wren": ["a lighthouse"]}))
        self.assertTrue(list(self.logs.glob("*.jsonl")))
        r = d.forget()
        self.assertGreaterEqual(r["deleted_logs"], 1)
        self.assertFalse(list(self.logs.glob("*.jsonl")))
        self.assertFalse((self.logs / "persistent.json").exists())
        self.assertEqual(d.workers["wren"].recollections, [])

    def test_forget_before_purges_older_logs_at_session_start(self):
        old = self.logs / "20200101-000000-aaaa.jsonl"
        old.write_text('{"type": "event"}\n')
        os.utime(old, (time.time() - 3600, time.time() - 3600))
        d = make(log_dir=self.logs)
        d.start_session({"session_count": 1, "forget_before": time.time() - 60})
        self.assertFalse(old.exists())

    def test_http_forget(self):
        d = Director(PERSONAS, MemoryRelay(), MockDialogue(5), None, Limits(pacing=False, poll_interval=0.02),
                     log_dir=self.logs, seed=5)
        d.start()
        server = vd.make_server(d, "127.0.0.1", 0)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            url = f"http://127.0.0.1:{server.server_address[1]}"
            body = json.dumps({"session_count": 2, "narrative": NARRATIVE}).encode()
            req = urllib.request.Request(url + "/v1/session", data=body, method="POST", headers={"Content-Type": "application/json"})
            with urllib.request.urlopen(req, timeout=5) as r:
                self.assertEqual(r.status, 200)
            d.session.write("event", event={"kind": "x"})
            req = urllib.request.Request(url + "/v1/forget", data=b"{}", method="POST", headers={"Content-Type": "application/json"})
            with urllib.request.urlopen(req, timeout=5) as r:
                out = json.loads(r.read())
            self.assertTrue(out["ok"])
            self.assertFalse(list(self.logs.glob("*.jsonl")))
        finally:
            d.stop_threads()
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    unittest.main()
