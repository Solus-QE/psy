"""Tests for real telephone calls (Milestone 3B). No network beyond 127.0.0.1,
no credentials, no real calls: Twilio's REST client is a fake, and the
ConversationRelay side is either the simulator or a local WebSocket client
that signs its handshake with the official RequestValidator.

    python3 -m unittest discover -s tools/voice_director -p "test_*.py"
    tools/voice_director/.venv/bin/python -m unittest discover -s tools/voice_director -p "test_*.py"

The Twilio/gateway tests need the twilio SDK (requirements-phone.txt) and are
skipped without it.
"""

from __future__ import annotations

import asyncio
import json
import struct
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path
from types import SimpleNamespace

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / "memory_proxy"))

import phone as ph  # noqa: E402
import voice_director as vd  # noqa: E402
from dialogue import MockDialogue  # noqa: E402
from orchestrator import Director, Limits  # noqa: E402
from personas import load_personas  # noqa: E402
from relay import MemoryRelay  # noqa: E402
from tts import MockTts, TtsCache, TtsError, TtsProvider, TtsService  # noqa: E402

try:
    import aiohttp  # noqa: F401
    import twilio  # noqa: F401
    from twilio.request_validator import RequestValidator
    HAVE_TWILIO = True
except ImportError:
    HAVE_TWILIO = False

PERSONAS = load_personas()
NUMBER = "+15550100777"
ANSWER = "a lighthouse on black rocks in fog, the lamp turning with no light, gulls that never land"
FAKE_SID = "AC" + "0123456789abcdef" * 2
FAKE_TOKEN = "test-auth-token-0000"
PUBLIC = "https://psy-test.example"
TERMINAL = ph.TERMINAL


class PcmTts(TtsProvider):
    """Fake Gemini: 24 kHz audio, optionally failing or slow."""
    name = "gemini"
    supports_streaming = True

    def __init__(self, fail=False, delay=0.0):
        super().__init__("flash-model", "lite-model")
        self.fail = fail
        self.delay = delay
        self.calls = 0

    def ready(self):
        return True, "fake"

    def stream(self, req):
        self.calls += 1
        if self.delay:
            time.sleep(self.delay)
        if self.fail:
            raise TtsError("fake failure")
        yield struct.pack("<h", 8000) * 2400  # 0.1 s at 24 kHz
        yield struct.pack("<h", -8000) * 2400


def make(provider="sim", tts=None, log_dir=None, **settings):
    d = Director(PERSONAS, MemoryRelay(), MockDialogue(3), TtsService(tts or MockTts(), TtsCache(None)),
                 Limits(pacing=False, poll_interval=0.02), log_dir=log_dir, seed=3)
    d.start()
    d.start_session({})
    base = dict(provider=provider, sim_time_scale=0.03, min_interval=0, max_per_hour=50, silence_reprompt=20,
                silence_close=40)
    base.update(settings)
    s = ph.PhoneSettings(**base)
    return d, ph.PhoneService(d, s)


def wait_state(service, call_id, sid, states=TERMINAL, timeout=15.0):
    deadline = time.monotonic() + timeout
    snap = service.get(call_id, sid)
    while snap["state"] not in states and time.monotonic() < deadline:
        time.sleep(0.02)
        snap = service.get(call_id, sid)
    return snap


def place(service, d, number=NUMBER, scenario=""):
    sid = d.session.session_id
    r = service.request(number, sid, scenario)
    return sid, service.confirm(r["request_id"], r["confirm_token"], sid)


def phone_items(d):
    return [i for i in d.stream(0, 0)["items"] if i["type"] == "phone"]


# --- Helpers and validation -------------------------------------------------------------

class HelperTest(unittest.TestCase):
    def test_numbers(self):
        self.assertEqual(ph.normalize_number("+1 (555) 010-0777"), "+15550100777")
        self.assertEqual(ph.normalize_number("0044 20 7946 0000"), "+442079460000")
        self.assertTrue(ph.E164.match("+15550100777"))
        for bad in ("5550100777", "+0123456789", "+1555", "+1555abc0100", "+" + "1" * 16):
            self.assertFalse(ph.E164.match(ph.normalize_number(bad)), bad)
        self.assertEqual(ph.mask_number(NUMBER), "+1••••••0777")
        self.assertNotIn("5550100", ph.scrub("Twilio: The number +1 555 010 0777 is unverified"))

    def test_phone_wav(self):
        pcm = struct.pack("<h", 1000) * 24000  # 1 s at 24 kHz
        wav = ph.phone_wav(pcm)
        self.assertEqual(wav[:4], b"RIFF")
        rate = struct.unpack("<I", wav[24:28])[0]
        self.assertEqual(rate, 8000)
        self.assertAlmostEqual((len(wav) - 44) / 2, 8000, delta=10)
        self.assertEqual(ph.line_hiss()[:4], b"RIFF")

    def test_phone_audio_is_loud_and_never_clips(self):
        import array
        import math

        def speech_rms_db(wav):
            a = array.array("h")
            a.frombytes(wav[44:])
            return 20 * math.log10(math.sqrt(sum(x * x for x in a) / len(a)) / 32768)
        # A soft 440 Hz voice at about -25 dBFS comes out near the target level (within the +18 dB cap).
        quiet = struct.pack("<24000h", *(int(2500 * math.sin(2 * math.pi * 440 * i / 24000)) for i in range(24000)))
        self.assertAlmostEqual(speech_rms_db(ph.phone_wav(quiet, -16.0)), -16.0, delta=1.0)
        self.assertAlmostEqual(speech_rms_db(ph.phone_wav(quiet, -12.0)), -12.0, delta=1.5)
        # A loud one is limited below full scale instead of clipping.
        loud = struct.pack("<24000h", *(int(32000 * math.sin(2 * math.pi * 440 * i / 24000)) for i in range(24000)))
        out = array.array("h")
        out.frombytes(ph.phone_wav(loud, -8.0)[44:])
        self.assertLess(max(abs(x) for x in out), 32767 * 0.9)


class ConsentAndLimitsTest(unittest.TestCase):
    def setUp(self):
        self.d, self.s = make()
        self.sid = self.d.session.session_id

    def tearDown(self):
        self.d.stop_threads()

    def test_not_configured(self):
        d, s = make(provider="none")
        with self.assertRaises(ph.PhoneError) as e:
            s.request(NUMBER, d.session.session_id)
        self.assertEqual(e.exception.status, 503)
        d.stop_threads()

    def test_validation(self):
        for bad in ("12345", "not a number", "+0000000000"):
            with self.assertRaises(ph.PhoneError) as e:
                self.s.request(bad, self.sid)
            self.assertEqual(e.exception.code, "invalid_number")
        with self.assertRaises(ph.PhoneError) as e:
            self.s.request(NUMBER, "some-other-session")
        self.assertEqual(e.exception.code, "stale_session")
        self.s.settings.allowed_numbers = ("+15550100999",)
        with self.assertRaises(ph.PhoneError) as e:
            self.s.request(NUMBER, self.sid)
        self.assertEqual(e.exception.status, 403)
        self.s.settings.allowed_numbers = ()
        self.assertIn("request_id", self.s.request("+442079460000", self.sid))
        self.s.settings.allowed_country_codes = ("44",)
        with self.assertRaises(ph.PhoneError):
            self.s.request(NUMBER, self.sid)
        self.s.settings.allowed_country_codes = ("1",)
        self.assertIn("request_id", self.s.request(NUMBER, self.sid))

    def test_two_step_consent_is_single_use(self):
        r = self.s.request(NUMBER, self.sid)
        self.assertNotIn(NUMBER, json.dumps(r))
        with self.assertRaises(ph.PhoneError):
            self.s.confirm(r["request_id"], "wrong-token", self.sid)
        # The failed attempt used up the request: no retry with the right token.
        with self.assertRaises(ph.PhoneError) as e:
            self.s.confirm(r["request_id"], r["confirm_token"], self.sid)
        self.assertEqual(e.exception.code, "expired")
        self.assertIsNone(self.s.active)
        self.s.settings.consent_ttl = 0.05
        r = self.s.request(NUMBER, self.sid)
        time.sleep(0.1)
        with self.assertRaises(ph.PhoneError):
            self.s.confirm(r["request_id"], r["confirm_token"], self.sid)
        self.assertEqual(self.s.dial_times, [])  # nothing was dialled

    def test_one_call_at_a_time_and_rate_limits(self):
        sid, c = place(self.s, self.d)
        with self.assertRaises(ph.PhoneError) as e:
            self.s.request(NUMBER, sid)
        self.assertEqual(e.exception.code, "busy")
        self.s.cancel(c["phone_call_id"], sid)
        self.s.settings.min_interval = 300
        with self.assertRaises(ph.PhoneError) as e:
            self.s.request(NUMBER, sid)
        self.assertEqual(e.exception.code, "too_soon")
        self.s.settings.min_interval = 0
        self.s.settings.max_per_hour = 1
        with self.assertRaises(ph.PhoneError) as e:
            self.s.request(NUMBER, sid)
        self.assertEqual(e.exception.code, "rate_limited")
        self.s.settings.max_per_hour = 0  # no hourly cap; one call at a time still holds
        r = self.s.request(NUMBER, sid)
        self.assertTrue(r["request_id"])


# --- Simulated calls (the ConversationRelay protocol, no network) -------------------------

class SimCallTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.tmp.cleanup()

    def test_completed_call_delivers_once_and_keeps_no_number(self):
        d, s = make(log_dir=Path(self.tmp.name), sim_answer=ANSWER)
        sid, c = place(s, d)
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "completed", snap)
        self.assertIn("lighthouse", snap["transcript"])
        for st in ("dialing", "ringing", "answered", "speaking", "listening"):
            self.assertIn(st, snap["history"])
        items = phone_items(d)
        self.assertTrue(any(i.get("line") for i in items), "caller lines are on the stream")
        self.assertTrue(any(i.get("player_text") for i in items), "the player's words are on the stream")
        lines = {item["line"]["stage"]: item["line"]["text"] for item in items if item.get("line")}
        self.assertLessEqual(len(lines["opening"].split()), 20)
        self.assertIn("painting in the bedroom", lines["closing"])
        # Answers go onto AgentRelay as they arrive; the call end is announced too.
        deadline = time.monotonic() + 3
        kinds = []
        while "phone_call_ended" not in kinds and time.monotonic() < deadline:
            time.sleep(0.02)  # the relay poller delivers the events
            kinds = [e["kind"] for e in d.session.recent_events(10)]
        self.assertIn("player_said", kinds)
        self.assertIn("phone_call_ended", kinds)
        # Exactly-once hand-off.
        self.assertTrue(s.ack(c["phone_call_id"], snap["result_id"], sid)["first"])
        self.assertFalse(s.ack(c["phone_call_id"], snap["result_id"], sid)["first"])
        with self.assertRaises(ph.PhoneError):
            s.ack(c["phone_call_id"], "res-forged", sid)
        with self.assertRaises(ph.PhoneError) as e:
            s.get(c["phone_call_id"], "another-session")
        self.assertEqual(e.exception.status, 403)
        # The number is gone from memory and never reached a log, the stream or the game.
        self.assertEqual(s.calls[c["phone_call_id"]].number, "")
        self.assertNotIn("5550100777", json.dumps(d.stream(0, 0)))
        logs = "".join(p.read_text() for p in Path(self.tmp.name).glob("*.jsonl"))
        self.assertIn("phone_call", logs)
        self.assertNotIn("5550100777", logs)
        # The director's voices are free again.
        self.assertIsNone(d.call)
        d.stop_threads()

    def test_typed_speech_from_the_game(self):
        d, s = make()
        sid, c = place(s, d)
        wait_state(s, c["phone_call_id"], sid, ("listening",))  # she has finished the opening
        s.sim_say(c["phone_call_id"], "a field", sid)  # short: one follow-up question
        deadline = time.monotonic() + 5
        while len(s.calls[c["phone_call_id"]].lines) < 2 and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertEqual(s.get(c["phone_call_id"], sid)["state"] not in TERMINAL, True)
        s.sim_say(c["phone_call_id"], ANSWER, sid)
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "completed")
        self.assertIn("a field", snap["transcript"])
        self.assertIn("lighthouse", snap["transcript"])
        self.assertGreaterEqual(len(s.calls[c["phone_call_id"]].lines), 3)  # opening, follow-up, closing
        d.stop_threads()

    def test_hello_on_picking_up_is_not_the_description(self):
        d, s = make()
        sid, c = place(s, d)
        wait_state(s, c["phone_call_id"], sid, ("speaking", "listening"))
        call = s.calls[c["phone_call_id"]]
        opening = [m for m in call.relay.sent if m["type"] in ("play", "text")][0]
        self.assertFalse(opening["interruptible"], "the opening is not cut off by a hello")
        wait_state(s, c["phone_call_id"], sid, ("listening",))
        s.sim_say(c["phone_call_id"], "Hello?", sid)
        deadline = time.monotonic() + 3
        while len(call.lines) < 2 and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertEqual(call.answers, [], "a greeting is not filed as the place")
        stages = [i["line"]["stage"] for i in phone_items(d) if i.get("line")]
        self.assertEqual(stages[:2], ["opening", "silence"], "she asks again instead")
        s.sim_say(c["phone_call_id"], ANSWER, sid)
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "completed")
        self.assertNotIn("Hello", snap["transcript"])
        d.stop_threads()

    def test_failure_scenarios_never_produce_a_result(self):
        expected = {"no_answer": "no_answer", "busy": "busy", "drop_mid_call": "failed", "ws_error": "failed"}
        for scenario, state in expected.items():
            d, s = make()
            sid, c = place(s, d, scenario=scenario)
            snap = wait_state(s, c["phone_call_id"], sid)
            self.assertEqual(snap["state"], state, (scenario, snap))
            self.assertEqual(snap["result_id"], "", scenario)
            self.assertIsNone(s.active, scenario)
            self.assertIsNone(d.call, scenario)
            # A new call can be made afterwards.
            self.assertIn("request_id", s.request(NUMBER, sid))
            d.stop_threads()

    def test_cancel_while_ringing(self):
        d, s = make(sim_time_scale=0.5)
        sid, c = place(s, d)
        wait_state(s, c["phone_call_id"], sid, ("ringing",), 5)
        snap = s.cancel(c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "canceled")
        time.sleep(0.4)
        self.assertEqual(s.get(c["phone_call_id"], sid)["state"], "canceled")
        self.assertIsNone(d.call)
        d.stop_threads()

    def test_silence_reprompts_then_hangs_up_without_a_memory(self):
        d, s = make(silence_reprompt=0.6 / 0.03, silence_close=1.4 / 0.03)
        sid, c = place(s, d)
        snap = wait_state(s, c["phone_call_id"], sid, timeout=20)
        self.assertEqual(snap["state"], "failed")
        stages = [i["line"]["stage"] for i in phone_items(d) if i.get("line")]
        self.assertEqual(stages[0], "opening")
        self.assertIn("silence", stages)
        self.assertIn("goodbye", stages)
        self.assertEqual(snap["result_id"], "")
        d.stop_threads()

    def test_gemini_audio_is_played_at_8khz_through_short_lived_urls(self):
        d, s = make(tts=PcmTts(), sim_answer=ANSWER)
        self.assertEqual(s.tts_mode(), "gemini")
        sid, c = place(s, d)
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "completed")
        sent = s.calls[c["phone_call_id"]].relay.sent
        plays = [m for m in sent if m["type"] == "play" and not m.get("preemptible")]
        self.assertGreaterEqual(len(plays), 2)
        self.assertFalse(any(m["type"] == "text" for m in sent), "no relay TTS with Gemini on")
        transport = s.provider.transports[c["phone_call_id"]]
        self.assertGreater(transport.audio_bytes, 1000)
        self.assertEqual(sent[-1]["type"], "end")
        self.assertEqual(json.loads(sent[-1]["handoffData"])["phone_call_id"], c["phone_call_id"])
        d.stop_threads()

    def test_gemini_failure_without_fallback_ends_the_call(self):
        d, s = make(tts=PcmTts(fail=True))
        sid, c = place(s, d)
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "failed")
        self.assertIn("voice", snap["detail"])
        d.stop_threads()

    def test_relay_fallback_speaks_text_when_gemini_fails(self):
        d, s = make(tts=PcmTts(fail=True), fallback="relay", sim_answer=ANSWER)
        sid, c = place(s, d)
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "completed")
        texts = [m for m in s.calls[c["phone_call_id"]].relay.sent if m["type"] == "text"]
        self.assertGreaterEqual(len(texts), 2)
        self.assertFalse(any("<" in m["token"] for m in texts), "vocal tags are stripped for relay TTS")
        d.stop_threads()

    def test_setup_with_the_wrong_token_is_refused(self):
        d, s = make(sim_time_scale=0.5)
        sid, c = place(s, d)
        call = s.calls[c["phone_call_id"]]
        transport = ph.SimTransport(s.provider, call)
        session = s.open_session(call.token, transport)
        self.assertIsNone(s.open_session(call.token, transport), "one relay connection per call")
        session.feed({"type": "setup", "callSid": call.call_sid, "customParameters": {"token": "forged"}})
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "failed")
        self.assertIsNone(s.open_session("not-a-token", transport))
        d.stop_threads()


# --- Twilio -----------------------------------------------------------------------------

class FakeCalls:
    def __init__(self):
        self.created = []
        self.updates = []

    def create(self, **kw):
        self.created.append(kw)
        return SimpleNamespace(sid="CA" + "f" * 32)

    def __call__(self, sid):
        outer = self

        class One:
            def update(self, **kw):
                outer.updates.append((sid, kw))
        return One()


class FakeTwilioClient:
    def __init__(self):
        self.calls = FakeCalls()


def twilio_settings(**kw):
    base = dict(provider="twilio", account_sid=FAKE_SID, auth_token=FAKE_TOKEN, from_number="+15550109999",
                public_url=PUBLIC, min_interval=0, max_per_hour=50)
    base.update(kw)
    return ph.PhoneSettings(**base)


@unittest.skipUnless(HAVE_TWILIO, "twilio SDK not installed (requirements-phone.txt)")
class TwilioProviderTest(unittest.TestCase):
    def test_ready_checks(self):
        self.assertTrue(ph.TwilioProvider(twilio_settings()).ready()[0])
        for bad, word in ((dict(account_sid="nope"), "ACCOUNT_SID"), (dict(auth_token=""), "AUTH_TOKEN"),
                          (dict(from_number="555"), "FROM_NUMBER"), (dict(public_url="http://x"), "PUBLIC_URL")):
            ok, why = ph.TwilioProvider(twilio_settings(**bad)).ready()
            self.assertFalse(ok)
            self.assertIn(word, why)

    def test_twiml_and_call_parameters(self):
        d = Director(PERSONAS, MemoryRelay(), MockDialogue(3), TtsService(PcmTts(), TtsCache(None)),
                     Limits(pacing=False, poll_interval=0.02), seed=3)
        d.start()
        d.start_session({})
        client = FakeTwilioClient()
        s = ph.PhoneService(d, twilio_settings(), ph.TwilioProvider(twilio_settings(), client))
        sid, c = place(s, d)
        deadline = time.monotonic() + 3
        while not client.calls.created and time.monotonic() < deadline:
            time.sleep(0.02)
        kw = client.calls.created[0]
        call = s.calls[c["phone_call_id"]]
        self.assertEqual(kw["to"], NUMBER)
        self.assertEqual(kw["from_"], "+15550109999")
        self.assertEqual(kw["timeout"], 25)
        self.assertEqual(kw["time_limit"], 180)
        self.assertEqual(kw["status_callback"], f"{PUBLIC}/twilio/status/{call.token}")
        self.assertEqual(kw["status_callback_event"], ["initiated", "ringing", "answered", "completed"])
        self.assertNotIn("machine_detection", kw)  # billed extra; not used
        x = kw["twiml"]
        self.assertIn("<Connect", x)
        self.assertIn(f'action="{PUBLIC}/twilio/action/{call.token}"', x)
        self.assertIn(f'url="wss://psy-test.example/twilio/relay/{call.token}"', x)
        self.assertIn("<ConversationRelay", x)
        self.assertIn('transcriptionProvider="Deepgram"', x)
        self.assertIn('ttsProvider="Google"', x)
        self.assertIn('voice="en-US-Chirp3-HD-Erinome"', x)
        self.assertIn(f'<Parameter name="token" value="{call.token}"', x)
        # Cancel while ringing uses the documented status update.
        self.assertEqual(s.cancel(c["phone_call_id"], sid)["state"], "canceled")
        self.assertEqual(client.calls.updates[0][1], {"status": "canceled"})
        # Nothing secret in what the game can see.
        health = json.dumps({"caps": s.capabilities(), "health": s.health(), "snap": s.get(c["phone_call_id"], sid),
                             "stream": d.stream(0, 0)})
        for secret in (FAKE_TOKEN, FAKE_SID, NUMBER, call.token, "CA" + "f" * 32):
            self.assertNotIn(secret, health)
        d.stop_threads()


@unittest.skipUnless(HAVE_TWILIO, "twilio SDK not installed (requirements-phone.txt)")
class GatewayTest(unittest.TestCase):
    def setUp(self):
        from phone_gateway import PhoneGateway
        self.d = Director(PERSONAS, MemoryRelay(), MockDialogue(3), TtsService(PcmTts(), TtsCache(None)),
                          Limits(pacing=False, poll_interval=0.02), seed=3)
        self.d.start()
        self.d.start_session({})
        self.client = FakeTwilioClient()
        settings = twilio_settings()
        self.provider = ph.TwilioProvider(settings, self.client)
        self.s = ph.PhoneService(self.d, settings, self.provider)
        self.gw = PhoneGateway(self.s, self.provider, "127.0.0.1", 0)
        self.gw.start()
        self.local = f"http://127.0.0.1:{self.gw.port}"
        self.sid, c = place(self.s, self.d)
        self.call = self.s.calls[c["phone_call_id"]]
        deadline = time.monotonic() + 3
        while not self.call.call_sid and time.monotonic() < deadline:
            time.sleep(0.02)
        self.v = RequestValidator(FAKE_TOKEN)

    def tearDown(self):
        self.gw.stop()
        self.d.stop_threads()

    def post(self, path, params, signature=None):
        data = urllib.parse.urlencode(params).encode()
        headers = {"Content-Type": "application/x-www-form-urlencoded"}
        if signature is not False:
            headers["X-Twilio-Signature"] = signature or self.v.compute_signature(PUBLIC + path, params)
        req = urllib.request.Request(self.local + path, data=data, headers=headers, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=5) as r:
                return r.status, r.read()
        except urllib.error.HTTPError as e:
            with e:
                return e.code, e.read()

    def test_status_callbacks_need_a_valid_signature(self):
        path = f"/twilio/status/{self.call.token}"
        params = {"CallSid": self.call.call_sid, "CallStatus": "ringing"}
        self.assertEqual(self.post(path, params, signature=False)[0], 403)
        self.assertEqual(self.post(path, params, signature="AAAA")[0], 403)
        signed_other = self.v.compute_signature(PUBLIC + path, {**params, "CallStatus": "completed"})
        self.assertEqual(self.post(path, params, signature=signed_other)[0], 403, "tampered params")
        self.assertEqual(self.call.state, "dialing")
        self.assertEqual(self.post(path, params)[0], 204)
        self.assertEqual(self.call.state, "ringing")
        bad = "/twilio/status/" + "x" * 24
        self.assertEqual(self.post(bad, params)[0], 404)
        self.assertEqual(self.post("/v1/phone/request", {"number": NUMBER})[0], 404, "no control API in public")
        s, body = self.post(f"/twilio/action/{self.call.token}", {"CallSid": self.call.call_sid,
                                                                    "SessionStatus": "failed", "ErrorCode": "39001"})
        self.assertEqual(s, 200)
        self.assertIn(b"<Hangup/>", body)
        self.assertEqual(self.call.state, "failed")
        self.assertIn("39001", self.call.detail)

    def test_conversation_relay_websocket(self):
        import aiohttp
        path = f"/twilio/relay/{self.call.token}"
        wss = "wss://psy-test.example" + path
        self.post(f"/twilio/status/{self.call.token}", {"CallSid": self.call.call_sid, "CallStatus": "in-progress"})
        audio_ok = []

        async def run():
            async with aiohttp.ClientSession() as http:
                # Unsigned / wrongly signed handshakes are refused before the upgrade.
                for sig in (None, self.v.compute_signature(wss + "x", {}), RequestValidator("other").compute_signature(wss, {})):
                    headers = {"X-Twilio-Signature": sig} if sig else {}
                    with self.assertRaises(aiohttp.WSServerHandshakeError):
                        await http.ws_connect(self.local.replace("http", "ws") + path, headers=headers)
                ws = await http.ws_connect(self.local.replace("http", "ws") + path,
                                           headers={"X-Twilio-Signature": self.v.compute_signature(wss, {})})
                await ws.send_str(json.dumps({"type": "setup", "callSid": self.call.call_sid,
                                              "customParameters": {"token": self.call.token}}))
                got = []

                async def until(pred, timeout=8):
                    end = time.monotonic() + timeout
                    while time.monotonic() < end:
                        try:
                            m = await ws.receive(timeout=max(0.05, end - time.monotonic()))
                        except asyncio.TimeoutError:
                            break
                        if m.type != aiohttp.WSMsgType.TEXT:
                            break
                        got.append(json.loads(m.data))
                        if pred(got[-1]):
                            return got[-1]
                    return None

                first = await until(lambda m: m["type"] == "play" and not m.get("preemptible"))
                self.assertIsNotNone(first, got)
                self.assertTrue(first["source"].startswith(f"{PUBLIC}/twilio/audio/{self.call.token}/"))
                local_audio = self.local + first["source"][len(PUBLIC):]
                async with http.get(local_audio) as r:
                    body = await r.read()
                    audio_ok.append((r.status, body[:4], struct.unpack("<I", body[24:28])[0]))
                async with http.get(local_audio.replace(self.call.token, "y" * 32)) as r:
                    audio_ok.append((r.status,))
                await ws.send_str(json.dumps({"type": "prompt", "voicePrompt": ANSWER, "lang": "en-US", "last": True}))
                end = await until(lambda m: m["type"] == "end", 15)
                self.assertIsNotNone(end, got)
                await ws.close()
        asyncio.run(run())
        self.assertEqual(audio_ok[0], (200, b"RIFF", 8000))
        self.assertEqual(audio_ok[1], (404,))
        snap = wait_state(self.s, self.call.id, self.sid)
        self.assertEqual(snap["state"], "completed")
        self.assertIn("lighthouse", snap["transcript"])
        self.assertGreater(self.gw.rejected, 0)


# --- The game's HTTP API ----------------------------------------------------------------

class HttpPhoneApiTest(unittest.TestCase):
    def setUp(self):
        self.d, self.s = make(sim_answer=ANSWER)
        self.server = vd.make_server(self.d, "127.0.0.1", 0, self.s)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_address[1]}"

    def tearDown(self):
        self.d.stop_threads()
        self.server.shutdown()
        self.server.server_close()

    def call(self, method, path, payload=None):
        data = json.dumps(payload).encode() if payload is not None else None
        req = urllib.request.Request(self.url + path, data=data, method=method, headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                return r.status, json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            with e:
                return e.code, json.loads(e.read() or b"{}")

    def test_flow(self):
        s, caps = self.call("GET", "/v1/phone")
        self.assertTrue(caps["ready"])
        self.assertEqual(caps["provider"], "sim")
        s, h = self.call("GET", "/health")
        self.assertEqual(h["phone"]["provider"], "sim")
        sid = self.d.session.session_id
        self.assertEqual(self.call("POST", "/v1/phone/request", {"number": "123", "session_id": sid})[0], 400)
        self.assertEqual(self.call("POST", "/v1/phone/request", {"number": NUMBER, "session_id": "old"})[0], 409)
        s, r = self.call("POST", "/v1/phone/request", {"number": NUMBER, "session_id": sid})
        self.assertEqual(s, 200)
        s, c = self.call("POST", "/v1/phone/confirm", {"request_id": r["request_id"], "confirm_token": r["confirm_token"],
                                                       "session_id": sid})
        self.assertEqual(s, 200)
        pcid = c["phone_call_id"]
        snap = {}
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            s, snap = self.call("GET", f"/v1/phone/{pcid}?session_id={sid}")
            if snap["state"] in TERMINAL:
                break
            time.sleep(0.05)
        self.assertEqual(snap["state"], "completed")
        self.assertEqual(self.call("GET", f"/v1/phone/{pcid}?session_id=nope")[0], 403)
        s, a = self.call("POST", "/v1/phone/ack", {"phone_call_id": pcid, "result_id": snap["result_id"], "session_id": sid})
        self.assertTrue(a["first"])
        s, a = self.call("POST", "/v1/phone/ack", {"phone_call_id": pcid, "result_id": snap["result_id"], "session_id": sid})
        self.assertFalse(a["first"])
        self.assertNotIn("5550100777", json.dumps(self.call("GET", "/v1/stream?after=0&wait=0")[1]))

    def test_without_phone(self):
        server = vd.make_server(self.d, "127.0.0.1", 0, None)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        url = f"http://127.0.0.1:{server.server_address[1]}"
        with urllib.request.urlopen(url + "/v1/phone", timeout=5) as r:
            self.assertFalse(json.loads(r.read())["ready"])
        req = urllib.request.Request(url + "/v1/phone/request", data=b'{"number": "+15550100777"}', method="POST")
        with self.assertRaises(urllib.error.HTTPError) as e:
            urllib.request.urlopen(req, timeout=5)
        self.assertEqual(e.exception.code, 503)
        e.exception.close()
        server.shutdown()
        server.server_close()


# --- Bluetooth (a paired phone places the call) -------------------------------------------

import phone_bluetooth as bt  # noqa: E402

AG = "/org/pipewire/Telephony/ag0"


class FakeBus:
    """org.pipewire.Telephony as the paired phone would drive it."""

    def __init__(self, scenario="ok", gateways=True, busy=False):
        self.scenario = scenario
        self.has_gateways = gateways
        self.state: dict[str, str] = {f"{AG}/call9": "active"} if busy else {}
        self.dialled: list[str] = []
        self.hangups: list[str] = []

    def available(self):
        return True, ""

    def gateways(self):
        return [(AG, {"Name": "iPhone"})] if self.has_gateways else []

    def calls(self, ag):
        return dict(self.state)

    def dial(self, ag, number):
        self.dialled.append(number)
        path = f"{AG}/call0"
        self.state[path] = "dialing"

        def run():
            time.sleep(0.15)
            if self.state.get(path) == "dialing":
                self.state[path] = "alerting"
            time.sleep(0.25)
            if self.state.get(path) != "alerting":
                return
            if self.scenario == "declined":
                self.state.pop(path, None)
            elif self.scenario in ("ok", "voicemail", "remote_hangup"):
                self.state[path] = "active"
                if self.scenario == "remote_hangup":
                    time.sleep(0.6)
                    self.state.pop(path, None)
        threading.Thread(target=run, daemon=True).start()

    def hangup(self, path):
        self.hangups.append(path)
        if path in self.state:
            self.state[path] = "disconnected"
            threading.Timer(0.1, lambda: self.state.pop(path, None)).start()


class FakePlayer:
    def __init__(self):
        self.clips: list[tuple[int, int, bool]] = []
        self.speaking = False
        self.idle_at = 0.0

    def enqueue(self, pcm, rate, loop=1, preemptible=False):
        self.clips.append((len(pcm), rate, preemptible))

    def drain(self, timeout):
        pass

    def stop(self):
        pass


class FakeRecorder:
    def __init__(self, on_frame):
        self.on_frame = on_frame
        self.stopped = False

    def speak(self, seconds=0.8):
        loud = struct.pack("<" + "h" * bt.FRAME, *(int(8000 * ((i % 40) / 20 - 1)) for i in range(bt.FRAME)))
        for _ in range(int(seconds * 50)):
            self.on_frame(loud)
        for _ in range(90):
            self.on_frame(b"\0\0" * bt.FRAME)

    def stop(self):
        self.stopped = True


class FakeAudio:
    def __init__(self, nodes=True):
        self.nodes = nodes
        self.player_obj = FakePlayer()
        self.rec: FakeRecorder | None = None

    def find(self):
        return ("bluez_output.AA.1", "bluez_input.AA.0") if self.nodes else ("", "")

    def player(self, node):
        return self.player_obj

    def recorder(self, node, on_frame):
        self.rec = FakeRecorder(on_frame)
        return self.rec


class FakeStt:
    def __init__(self, text=ANSWER):
        self.text = text
        self.heard = 0

    def ready(self):
        return True, ""

    def transcribe(self, pcm):
        self.heard += 1
        return self.text


def make_bt(scenario="ok", stt=None, audio=None, bus=None, **settings):
    d = Director(PERSONAS, MemoryRelay(), MockDialogue(3), TtsService(PcmTts(), TtsCache(None)),
                 Limits(pacing=False, poll_interval=0.02), seed=3)
    d.start()
    d.start_session({})
    base = dict(provider="bluetooth", min_interval=0, max_per_hour=50, ring_timeout=3)
    base.update(settings)
    st = ph.PhoneSettings(**base)
    prov = bt.BluetoothProvider(st, bus=bus or FakeBus(scenario), audio=audio or FakeAudio(), transcriber=stt or FakeStt())
    bt.BluetoothProvider.POLL = 0.05
    return d, ph.PhoneService(d, st, provider=prov), prov


class BluetoothTest(unittest.TestCase):
    def test_full_call_over_the_paired_phone(self):
        d, s, prov = make_bt()
        self.assertTrue(s.ready()[0], s.ready())
        self.assertEqual(s.capabilities()["provider"], "bluetooth")
        self.assertFalse(s.capabilities()["simulated"], "a Bluetooth call is a real call")
        sid, c = place(s, d)
        snap = wait_state(s, c["phone_call_id"], sid, ("listening",) + TERMINAL)
        self.assertEqual(snap["state"], "listening", snap)
        self.assertEqual(prov.bus.dialled, [NUMBER])
        audio = prov.audio
        spoken = [x for x in audio.player_obj.clips if not x[2]]
        self.assertTrue(spoken and spoken[0][1] == 8000, "the opening went into the call as Gemini audio")
        audio.rec.speak()
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "completed", snap)
        self.assertIn("lighthouse", snap["transcript"])
        self.assertEqual(prov.transcriber.heard, 1)
        for st in ("dialing", "ringing", "answered", "speaking", "listening"):
            self.assertIn(st, snap["history"])
        deadline = time.monotonic() + 3
        while not prov.bus.hangups and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertEqual(prov.bus.hangups, [f"{AG}/call0"], "the computer hangs up its own call only")
        self.assertEqual(s.calls[c["phone_call_id"]].number, "")
        self.assertNotIn("5550100777", json.dumps(d.stream(0, 0)))
        self.assertTrue(s.ack(c["phone_call_id"], snap["result_id"], sid)["first"])
        d.stop_threads()

    def test_not_ready_without_a_connected_phone(self):
        d, s, prov = make_bt(bus=FakeBus(gateways=False))
        ok, why = s.ready()
        self.assertFalse(ok)
        self.assertIn("Bluetooth", why)
        with self.assertRaises(ph.PhoneError):
            s.request(NUMBER, d.session.session_id)
        d.stop_threads()

    def test_needs_gemini_voice(self):
        d, s, prov = make_bt(tts="relay")
        self.assertFalse(s.ready()[0])
        d.stop_threads()

    def test_relay_fallback_is_turned_off(self):
        d, s, prov = make_bt(fallback="relay")
        self.assertEqual(s.settings.fallback, "none", "there is no relay voice over Bluetooth")
        d.stop_threads()

    def test_does_not_touch_a_call_already_on_the_phone(self):
        d, s, prov = make_bt(bus=FakeBus(busy=True))
        sid, c = place(s, d)
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "failed")
        self.assertEqual(prov.bus.dialled, [])
        self.assertEqual(prov.bus.hangups, [])
        d.stop_threads()

    def test_declined_is_no_answer(self):
        d, s, prov = make_bt("declined")
        sid, c = place(s, d)
        self.assertEqual(wait_state(s, c["phone_call_id"], sid)["state"], "no_answer")
        d.stop_threads()

    def test_ring_timeout_hangs_up_before_voicemail(self):
        d, s, prov = make_bt("never", ring_timeout=1)
        sid, c = place(s, d)
        self.assertEqual(wait_state(s, c["phone_call_id"], sid)["state"], "no_answer")
        deadline = time.monotonic() + 2
        while not prov.bus.hangups and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertEqual(prov.bus.hangups, [f"{AG}/call0"])
        d.stop_threads()

    def test_voicemail_or_call_screen_is_not_a_memory(self):
        stt = FakeStt("Hi, the person you're calling is using a screening service from Google. Please say your name")
        d, s, prov = make_bt("voicemail", stt=stt)
        sid, c = place(s, d)
        wait_state(s, c["phone_call_id"], sid, ("listening",) + TERMINAL)
        prov.audio.rec.speak()
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "no_answer", snap)
        self.assertFalse(snap["result_id"])
        self.assertIn("contact", snap["detail"])
        d.stop_threads()

    def test_hang_up_by_the_listener_before_answering(self):
        d, s, prov = make_bt("remote_hangup")
        sid, c = place(s, d)
        snap = wait_state(s, c["phone_call_id"], sid)
        self.assertEqual(snap["state"], "failed")
        self.assertFalse(snap["result_id"])
        d.stop_threads()

    def test_cancel_while_ringing(self):
        d, s, prov = make_bt("never")
        sid, c = place(s, d)
        wait_state(s, c["phone_call_id"], sid, ("ringing",))
        self.assertEqual(s.cancel(c["phone_call_id"], sid)["state"], "canceled")
        deadline = time.monotonic() + 2
        while not prov.bus.hangups and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertIn(f"{AG}/call0", prov.bus.hangups)
        d.stop_threads()

    def test_no_call_audio_ends_the_call(self):
        d, s, prov = make_bt(audio=FakeAudio(nodes=False))
        bt_find_wait = time.monotonic()
        sid, c = place(s, d)
        snap = wait_state(s, c["phone_call_id"], sid, timeout=20)
        self.assertEqual(snap["state"], "failed")
        self.assertIn("audio", snap["detail"])
        self.assertLess(time.monotonic() - bt_find_wait, 15)
        d.stop_threads()


class BluetoothPartsTest(unittest.TestCase):
    def test_busctl_json_is_unwrapped(self):
        raw = {"type": "a{oa{sa{sv}}}", "data": [{
            AG: {bt.AG_IFACE: {"Name": {"type": "s", "data": "iPhone"}}},
            AG + "/call0": {bt.CALL_IFACE: {"State": {"type": "s", "data": "alerting"},
                                            "Multiparty": {"type": "b", "data": False}}}}]}
        objs = bt._unwrap(raw)[0]
        self.assertEqual(objs[AG + "/call0"][bt.CALL_IFACE]["State"], "alerting")
        bus = bt.TelephonyBus()
        bus._busctl = lambda *a: bt._unwrap(raw)
        self.assertEqual(bus.gateways(), [(AG, {"Name": "iPhone"})])
        self.assertEqual(bus.calls(AG), {AG + "/call0": "alerting"})
        with self.assertRaises(bt.BtError):
            bus.dial(AG, "555; rm -rf")

    def test_call_audio_nodes_not_media(self):
        dump = [{"type": "PipeWire:Interface:Node", "info": {"props": p}} for p in (
            {"node.name": "bluez_input.AA_BB.a2dp", "media.class": "Audio/Source", "device.api": "bluez5",
             "api.bluez5.profile": "a2dp-source"},
            {"node.name": "bluez_input.AA_BB.0", "media.class": "Audio/Source", "device.api": "bluez5",
             "api.bluez5.profile": "headset-audio-gateway"},
            {"node.name": "bluez_output.AA_BB.1", "media.class": "Audio/Sink", "device.api": "bluez5",
             "api.bluez5.profile": "headset-audio-gateway"},
            {"node.name": "alsa_output.pci", "media.class": "Audio/Sink"},
            {"node.name": "bluez_midi.server", "media.class": "Midi/Bridge"})]
        a = bt.PwAudio()
        a._dump = lambda: dump
        self.assertEqual(a.find(), ("bluez_output.AA_BB.1", "bluez_input.AA_BB.0"))
        a2 = bt.PwAudio(sink="my_sink")
        a2._dump = lambda: dump
        self.assertEqual(a2.find()[0], "my_sink")

    def test_isolate_cuts_computer_mic_and_speakers(self):
        node = lambda i, **p: {"id": i, "type": "PipeWire:Interface:Node", "info": {"props": p}}
        link = lambda i, o, n: {"id": i, "type": "PipeWire:Interface:Link",
                                "info": {"output-node-id": o, "input-node-id": n}}
        dump = [
            node(1, **{"node.name": "bluez_output.AA.1", "media.class": "Stream/Input/Audio"}),
            node(2, **{"node.name": "bluez_input.AA.0", "media.class": "Stream/Output/Audio"}),
            node(3, **{"node.name": "alsa_input.mic", "node.description": "Built-in mic"}),
            node(4, **{"node.name": "alsa_output.spk", "node.description": "Built-in speakers"}),
            node(5, **{"node.name": "pw-play", "psy.phone": True}),
            node(6, **{"node.name": "pw-record", "psy.phone": True}),
            link(10, 3, 1),  # mic -> call: cut
            link(11, 5, 1),  # our voice -> call: kept
            link(12, 2, 4),  # call -> speakers: cut
            link(13, 2, 6),  # call -> our recorder: kept
            link(14, 3, 4),  # unrelated: kept
        ]
        a = bt.PwAudio()
        a._dump = lambda: dump
        ran = []
        orig = bt.subprocess.run
        bt.subprocess.run = lambda cmd, **k: ran.append(cmd)
        try:
            cut = a.isolate("bluez_output.AA.1", "bluez_input.AA.0")
        finally:
            bt.subprocess.run = orig
        self.assertEqual(ran, [["pw-link", "-d", "10"], ["pw-link", "-d", "12"]])
        self.assertEqual(cut, ["Built-in mic", "Built-in speakers"])

    def test_vad_finds_one_answer(self):
        v = bt.Vad(end_silence=0.4)
        loud = struct.pack("<" + "h" * bt.FRAME, *([6000, -6000] * (bt.FRAME // 2)))
        quiet = b"\0\0" * bt.FRAME
        got = [v.feed(quiet) for _ in range(20)]
        got += [v.feed(loud) for _ in range(30)]
        got += [v.feed(quiet) for _ in range(30)]
        answers = [g for g in got if g]
        self.assertEqual(len(answers), 1)
        self.assertGreater(len(answers[0]), 30 * bt.FRAME * 2)
        # A click is not an answer.
        got = [v.feed(loud) for _ in range(4)] + [v.feed(quiet) for _ in range(30)]
        self.assertFalse(any(got))


if __name__ == "__main__":
    unittest.main()
