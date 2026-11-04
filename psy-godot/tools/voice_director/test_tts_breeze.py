"""Breeze TTS 2 (local) as the voices' TTS and as a fallback. No model, no
GPU: a tiny HTTP server on 127.0.0.1 speaks the documented Breeze API
(GET /v1/model, POST /v1/audio/speech multipart -> 24 kHz s16le PCM, 409 when busy).

    python3 -m unittest tools/voice_director/test_tts_breeze.py
"""

from __future__ import annotations

import struct
import sys
import tempfile
import threading
import time
import unittest
from email.parser import BytesParser
from email.policy import default as email_policy
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

from personas import load_personas  # noqa: E402
from tts import TtsCache, TtsError, TtsProvider, TtsService  # noqa: E402
from tts_breeze import BreezeTts, breeze_text, multipart  # noqa: E402

PERSONAS = load_personas()


def parse_form(headers, body: bytes) -> dict:
    msg = BytesParser(policy=email_policy).parsebytes(
        b"Content-Type: " + headers["Content-Type"].encode() + b"\r\n\r\n" + body)
    out = {}
    for part in msg.iter_parts():
        name = part.get_param("name", header="content-disposition")
        out[name] = part.get_content() if part.get_filename() is None else part.get_payload(decode=True)
    return out


class FakeBreeze:
    def __init__(self, busy_first=0, fail=False):
        self.requests: list[dict] = []
        self.busy_first = busy_first
        self.fail = fail
        outer = self

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_GET(self):
                if self.path == "/v1/model":
                    body = b'{"frame_rate": 12.5, "model_digest": "abc123", "max_new_tokens": 1500}'
                    self.send_response(200)
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                else:
                    self.send_error(404)

            def do_POST(self):
                body = self.rfile.read(int(self.headers["Content-Length"]))
                if outer.busy_first > 0:
                    outer.busy_first -= 1
                    self.send_response(409)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                if outer.fail:
                    self.send_response(500)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                outer.requests.append(parse_form(self.headers, body))
                pcm = struct.pack("<h", 3000) * 24000  # 1 s
                self.send_response(200)
                self.send_header("Content-Type", "audio/pcm")
                self.send_header("Content-Length", str(len(pcm)))
                self.end_headers()
                self.wfile.write(pcm[:1001])  # odd split: the client must keep samples whole
                self.wfile.write(pcm[1001:])

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_address[1]}"

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class FailingGemini(TtsProvider):
    name = "gemini"
    supports_streaming = True

    def __init__(self, error="429 RESOURCE_EXHAUSTED retry in 30s"):
        super().__init__("flash", "lite")
        self.error = error
        self.calls = 0

    def ready(self):
        return True, ""

    def stream(self, req):
        self.calls += 1
        raise TtsError(self.error)


def utt(i, agent="the_operator", tier="flash", text="Hello <short pause> caller. <sigh> Go ahead."):
    return {"id": f"u{i}", "agent": agent, "text": text, "tier": tier, "delivery": "speak"}


class BreezeTextTest(unittest.TestCase):
    def test_tags(self):
        self.assertEqual(breeze_text("Hello <short pause> caller. <sigh> Go ahead <giggle>."),
                         "Hello, caller. (sigh) Go ahead (laugh).")
        self.assertEqual(breeze_text("<long pause> Wait <unknown> here"), "Wait here")
        self.assertEqual(breeze_text("<breath>"), "(sigh)")

    def test_multipart_shape(self):
        body, ctype = multipart({"text": "hi"}, {"ref_audio": ("r.wav", b"RIFFxx", "audio/wav")})
        self.assertTrue(ctype.startswith("multipart/form-data; boundary="))
        self.assertIn(b'name="ref_audio"; filename="r.wav"', body)


class BreezeProviderTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fake = FakeBreeze()

    def tearDown(self):
        self.fake.close()
        self.tmp.cleanup()

    def provider(self, **kw):
        return BreezeTts(self.fake.url, anchor_dir=Path(self.tmp.name) / "anchors", **kw)

    def test_ready_and_down(self):
        self.assertTrue(self.provider().ready()[0])
        down = BreezeTts("http://127.0.0.1:9")
        ok, why = down.ready()
        self.assertFalse(ok)
        self.assertIn("start_breeze.sh", why)

    def test_designed_voice_is_anchored_once_then_cloned(self):
        b = self.provider()
        svc = TtsService(b, TtsCache(None), workers=1)
        op = PERSONAS["the_operator"]
        job = svc.submit(utt(1), op)
        self.assertEqual(svc.wait("u1", 10).status, "ready", job.reason)
        self.assertEqual(len(job.pcm()) % 2, 0)
        self.assertEqual(len(job.pcm()), 48000)
        first, second = self.fake.requests
        self.assertIn("switchboard", first["instruction"], "the anchor is designed from the persona")
        self.assertNotIn("ref_audio", first)
        self.assertEqual(second["text"], "Hello, caller. (sigh) Go ahead.")
        self.assertTrue(second["ref_audio"].startswith(b"RIFF"), "later lines clone the anchor")
        self.assertTrue(second["ref_text"])
        self.assertEqual(second["seed"], first["seed"])
        svc.submit(utt(2, text="Another line."), op)
        self.assertEqual(svc.wait("u2", 10).status, "ready")
        self.assertEqual(len(self.fake.requests), 3, "the anchor is not made again")
        self.assertEqual(len(list((Path(self.tmp.name) / "anchors").glob("*.wav"))), 1)
        svc.close()

    def test_without_anchor_designs_each_line(self):
        b = self.provider(anchor=False)
        svc = TtsService(b, TtsCache(None), workers=1)
        svc.submit(utt(1), PERSONAS["wren"])
        self.assertEqual(svc.wait("u1", 10).status, "ready")
        self.assertEqual(len(self.fake.requests), 1)
        self.assertIn("young girl", self.fake.requests[0]["instruction"])
        svc.close()

    def test_busy_server_is_retried(self):
        self.fake.busy_first = 2
        b = self.provider(anchor=False)
        self.assertEqual(len(b.synthesize(_req(b))), 48000)

    def test_server_error_raises(self):
        self.fake.fail = True
        b = self.provider(anchor=False)
        with self.assertRaises(TtsError):
            b.synthesize(_req(b))


def _req(b):
    from tts import TtsRequest
    return TtsRequest(text="hi", voice=b.voice_for(PERSONAS["the_clockmaker"]), style="", model="breeze-tts-2",
                      tier="flash")


class FallbackTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fake = FakeBreeze()
        self.breeze = BreezeTts(self.fake.url, anchor=False)

    def tearDown(self):
        self.fake.close()
        self.tmp.cleanup()

    def test_rate_limited_gemini_falls_back_to_breeze(self):
        g = FailingGemini()
        svc = TtsService(g, TtsCache(None), fallback=self.breeze)
        svc.submit(utt(1), PERSONAS["the_operator"])
        job = svc.wait("u1", 10)
        self.assertEqual(job.status, "ready", job.reason)
        self.assertEqual(job.model, "breeze-tts-2")
        self.assertGreater(svc.paused_until, time.monotonic(), "Gemini's 429 still pauses Gemini")
        # While Gemini is paused, lines go straight to the fallback.
        svc.submit(utt(2, text="Second."), PERSONAS["the_operator"])
        self.assertEqual(svc.wait("u2", 10).status, "ready")
        self.assertEqual(g.calls, 2, "flash, then lite once, then the fallback")
        self.assertEqual(svc.fallback_used, 2)
        self.assertEqual(svc.status()["fallback"], "breeze")
        svc.close()

    def test_budget_and_tiers_use_the_fallback(self):
        g = FailingGemini()
        svc = TtsService(g, TtsCache(None), rpm=1, tiers=("flash",), fallback=self.breeze)
        svc._times = [time.monotonic()]  # the minute's quota is used
        svc.submit(utt(1), PERSONAS["the_operator"])
        self.assertEqual(svc.wait("u1", 10).status, "ready")
        svc.submit(utt(2, tier="lite"), PERSONAS["wren"])
        self.assertEqual(svc.wait("u2", 10).status, "ready")
        self.assertEqual(g.calls, 0)
        svc.close()

    def test_fallback_tiers_limit_it(self):
        svc = TtsService(FailingGemini(), TtsCache(None), tiers=("flash",), fallback=self.breeze,
                         fallback_tiers=("flash",))
        svc.submit(utt(1, tier="lite"), PERSONAS["wren"])
        self.assertEqual(svc.wait("u1", 5).status, "none")
        svc.close()

    def test_fallback_down_gives_placeholder(self):
        svc = TtsService(FailingGemini(), TtsCache(None), fallback=BreezeTts("http://127.0.0.1:9"))
        svc.submit(utt(1), PERSONAS["the_operator"])
        job = svc.wait("u1", 10)
        self.assertIn(job.status, ("none", "error"))
        self.assertIn("fallback", job.reason)
        svc.close()

    def test_primary_not_ready_runs_everything_on_the_fallback(self):
        class Off(FailingGemini):
            def ready(self):
                return False, "GEMINI_API_KEY is not set"
        svc = TtsService(Off(), TtsCache(None), fallback=self.breeze)
        self.assertTrue(svc.ok)
        svc.submit(utt(1), PERSONAS["the_operator"])
        self.assertEqual(svc.wait("u1", 10).status, "ready")
        svc.close()

    def test_fallback_result_is_cached(self):
        cache = TtsCache(Path(self.tmp.name) / "c")
        svc = TtsService(FailingGemini(), cache, fallback=self.breeze)
        svc.submit(utt(1), PERSONAS["the_operator"])
        svc.wait("u1", 10)
        svc.submit({**utt(1), "id": "u1b"}, PERSONAS["the_operator"])
        job = svc.wait("u1b", 5)
        self.assertTrue(job.cached)
        self.assertEqual(len(self.fake.requests), 1)
        svc.close()


class StuckFlash(TtsProvider):
    """Flash hangs (as an exhausted Gemini flash TTS quota does); lite answers."""
    name = "gemini"
    supports_streaming = True

    def __init__(self, flash="hang"):
        super().__init__("flash-model", "lite-model")
        self.flash = flash
        self.models: list[str] = []

    def ready(self):
        return True, ""

    def stream(self, req):
        self.models.append(req.model)
        if req.model == "flash-model":
            if self.flash == "hang":
                time.sleep(3)
                yield struct.pack("<h", 999) * 10  # arrives after the retry: must be dropped
                return
            raise TtsError("429 RESOURCE_EXHAUSTED quota exceeded, retry in 30s")
        yield struct.pack("<h", 1000) * 4800


class FlashDowngradeTest(unittest.TestCase):
    def test_stalled_flash_line_is_voiced_by_lite(self):
        p = StuckFlash("hang")
        svc = TtsService(p, TtsCache(None), call_timeout=0.5)
        svc.submit(utt(1), PERSONAS["the_operator"])
        job = svc.wait("u1", 5)
        self.assertEqual(job.status, "ready", job.reason)
        self.assertEqual(job.model, "lite-model")
        self.assertGreater(svc.status()["flash_downgraded_for"], 0)
        # The next flash line goes straight to lite, without waiting on flash again.
        svc.submit(utt(2, text="Next."), PERSONAS["the_operator"])
        self.assertEqual(svc.wait("u2", 5).status, "ready")
        self.assertEqual(p.models, ["flash-model", "lite-model", "lite-model"])
        self.assertEqual(svc.paused_until, 0.0, "lite works, so TTS is not paused")
        time.sleep(3.2)  # the stalled flash request wakes up late
        self.assertEqual(job.pcm(), struct.pack("<h", 1000) * 4800, "no flash audio mixed into the lite line")
        svc.close()

    def test_rate_limited_flash_uses_lite(self):
        p = StuckFlash("429")
        svc = TtsService(p, TtsCache(None))
        svc.submit(utt(1), PERSONAS["the_operator"])
        self.assertEqual(svc.wait("u1", 5).status, "ready")
        self.assertEqual(p.models, ["flash-model", "lite-model"])
        svc.close()

    def test_phone_lines_give_up_on_flash_quickly(self):
        p = StuckFlash("hang")
        svc = TtsService(p, TtsCache(None), call_timeout=25)
        svc.reserved_flash_timeout = 0.3
        t = time.monotonic()
        svc.submit(utt(1), PERSONAS["the_operator"], reserved=True)
        self.assertEqual(svc.wait("u1", 5).status, "ready")
        self.assertLess(time.monotonic() - t, 2.5)
        svc.close()


if __name__ == "__main__":
    unittest.main()
