"""Text-to-speech for voice lines.

    TtsService ─ cache (disk, LRU) ─ budget (req/min, chars/session) ─ workers
        └ provider: GeminiTts (google-genai SDK) | OpenRouterAudioTts | MockTts

Every utterance is submitted as soon as it exists (eager synthesis), so audio
is usually ready by the time the game asks for it. Providers yield raw PCM
(16-bit signed little-endian, mono, 24 kHz); the HTTP layer wraps it in a WAV
header or streams it as audio/l16. Important lines (spoken to the player,
phone calls, the opening line of a foreground conversation) use the Flash
model; background chatter uses Flash-Lite. Ambient sound effects are never
generated here: the game uses sound assets for those.

API keys live only in this process's environment.
"""

from __future__ import annotations

import base64
import hashlib
import json
import logging
import os
import re
import struct
import threading
import time
import urllib.error
import urllib.request
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path

from personas import Persona, TAG_RE, strip_tags

log = logging.getLogger("voice_director.tts")

SAMPLE_RATE = 24000
DELIVERY_STYLE = {
    "speak": "",
    "whisper": "whispered, breathy, very close to the listener's ear",
    "mumble": "mumbled half under the breath, words slurring together, barely articulated",
    "breathy": "slow and breathy, with audible breaths between phrases",
    "murmur": "a faint, indistinct murmur from somewhere else in the room",
}
TAG_HINTS = {"<laugh>": "with a soft, wrong-sounding laugh", "<giggle>": "with a small giggle",
             "<sigh>": "with a sigh", "<breath>": "with an audible breath", "<cough>": "with a dry cough",
             "<long pause>": "leaving a long pause", "<short pause>": "with a brief pause"}


class TtsError(Exception):
    pass


@dataclass
class TtsRequest:
    text: str            # may contain vocal tags (Gemini) - stripped for other providers
    voice: str
    style: str
    model: str
    tier: str            # "flash" | "lite"

    def cache_key(self, provider: str) -> str:
        raw = json.dumps([provider, self.model, self.voice, self.style, self.text], ensure_ascii=False)
        return hashlib.sha256(raw.encode()).hexdigest()[:40]


def pcm_from_audio(data: bytes) -> bytes:
    """Accept raw l16 or a RIFF/WAV payload; return raw PCM."""
    if data[:4] != b"RIFF" or data[8:12] != b"WAVE":
        return data
    i = 12
    while i + 8 <= len(data):
        cid, size = data[i:i + 4], struct.unpack("<I", data[i + 4:i + 8])[0]
        if cid == b"data":
            return data[i + 8:i + 8 + size]
        i += 8 + size + (size & 1)
    raise TtsError("WAV payload has no data chunk")


def wav_bytes(pcm: bytes, rate: int = SAMPLE_RATE) -> bytes:
    header = b"RIFF" + struct.pack("<I", 36 + len(pcm)) + b"WAVE"
    header += b"fmt " + struct.pack("<IHHIIHH", 16, 1, 1, rate, rate * 2, 2, 16)
    header += b"data" + struct.pack("<I", len(pcm))
    return header + pcm


def is_rate_limit(message: str) -> bool:
    m = message.lower()
    return "429" in m or "resource_exhausted" in m or "too many requests" in m or "rate limit" in m


def retry_delay(message: str, default: float = 30.0) -> float:
    """Seconds to wait, from 'retry in 12s' / 'retryDelay': '12s' when present."""
    m = re.search(r"retry(?:[ _-]?delay)?['\"]?\s*[:=]?\s*(?:in\s*)?['\"]?(\d+(?:\.\d+)?)\s*s", message, re.IGNORECASE)
    return min(300.0, max(5.0, float(m.group(1)))) if m else default


# --- Providers ----------------------------------------------------------------------

class TtsProvider:
    name = "none"
    supports_streaming = False

    def __init__(self, flash_model: str = "", lite_model: str = ""):
        self.flash_model = flash_model
        self.lite_model = lite_model or flash_model

    def ready(self) -> tuple[bool, str]:
        return False, "no provider"

    def model_for(self, tier: str) -> str:
        return self.lite_model if tier == "lite" else self.flash_model

    def voice_for(self, persona: Persona) -> str:
        return str(persona.tts.get("voice", ""))

    def synthesize(self, req: TtsRequest) -> bytes:
        raise TtsError("not implemented")

    def stream(self, req: TtsRequest):
        yield self.synthesize(req)


class MockTts(TtsProvider):
    name = "mock"

    def ready(self):
        return False, "mock (the game plays placeholder audio)"


class GeminiTts(TtsProvider):
    """Gemini native speech generation through the official google-genai SDK
    (client.interactions.create). Style goes in speech_metadata; vocal tags
    such as <laugh> or <short pause> stay inline in the text."""

    name = "gemini"
    supports_streaming = True

    def __init__(self, api_key: str, flash_model: str, lite_model: str, timeout: float = 30.0, client=None):
        super().__init__(flash_model, lite_model)
        self.api_key = api_key
        self.timeout = timeout
        self._client = client
        self._import_error = ""

    def client(self):
        if self._client is None:
            try:
                from google import genai  # type: ignore
            except ImportError as e:
                self._import_error = f"google-genai is not installed ({e}); see tools/voice_director/requirements-tts.txt"
                raise TtsError(self._import_error) from None
            # One attempt and a hard timeout: the SDK's own retries can hold a
            # worker for minutes on a 429, starving every later line. Rate
            # limits are handled by TtsService (pause + placeholder voices).
            try:
                from google.genai import types  # type: ignore
                opts = types.HttpOptions(timeout=int(self.timeout * 1000),
                                         retry_options=types.HttpRetryOptions(attempts=1))
                self._client = genai.Client(api_key=self.api_key, http_options=opts)
            except (AttributeError, TypeError):
                self._client = genai.Client(api_key=self.api_key)
        return self._client

    def ready(self):
        if not self.api_key and self._client is None:
            return False, "GEMINI_API_KEY is not set"
        try:
            self.client()
        except TtsError as e:
            return False, str(e)
        return True, f"{self.flash_model} / {self.lite_model}"

    def _args(self, req: TtsRequest) -> dict:
        text_item = {"type": "text", "text": req.text}
        if req.style:
            text_item["annotations"] = [{"type": "speech_metadata", "style": req.style}]
        return {
            "model": req.model,
            "input": [{"type": "user_input", "content": [text_item]}],
            "response_format": {"type": "audio", "mime_type": "audio/l16", "sample_rate": SAMPLE_RATE},
            "generation_config": {"speech_config": [{"voice": req.voice}]},
        }

    @staticmethod
    def _decode(data) -> bytes:
        if isinstance(data, (bytes, bytearray)):
            return bytes(data)
        if isinstance(data, str):
            return base64.b64decode(data)
        raise TtsError("audio payload missing")

    def synthesize(self, req):
        try:
            interaction = self.client().interactions.create(**self._args(req))
        except TtsError:
            raise
        except Exception as e:  # noqa: BLE001 - SDK raises its own types; never leak the key
            raise TtsError(self._scrub(f"gemini: {type(e).__name__}: {e}")) from None
        audio = getattr(interaction, "output_audio", None)
        return pcm_from_audio(self._decode(getattr(audio, "data", None)))

    def stream(self, req):
        try:
            events = self.client().interactions.create(stream=True, **self._args(req))
            got = False
            for event in events:
                if getattr(event, "event_type", "") != "step.delta":
                    continue
                delta = getattr(event, "delta", None)
                if getattr(delta, "type", "") == "audio" and getattr(delta, "data", None):
                    got = True
                    yield pcm_from_audio(self._decode(delta.data))
            if not got:
                raise TtsError("gemini stream returned no audio")
        except TtsError:
            raise
        except Exception as e:  # noqa: BLE001
            raise TtsError(self._scrub(f"gemini stream: {type(e).__name__}: {e}")) from None

    def _scrub(self, s: str) -> str:
        return s.replace(self.api_key, "[redacted]")[:400] if self.api_key else s[:400]


class OpenRouterAudioTts(TtsProvider):
    """Speech through OpenRouter's audio-output chat models (openai/gpt-audio-mini
    by default). OpenRouter requires streaming for audio output; chunks arrive
    as base64 pcm16 in choices[].delta.audio.data. Vocal tags are not supported
    by these models, so they become delivery hints in the instructions."""

    name = "openrouter"
    supports_streaming = True

    def __init__(self, api_key: str, flash_model: str, lite_model: str,
                 base_url: str = "https://openrouter.ai/api/v1", timeout: float = 45.0):
        super().__init__(flash_model, lite_model)
        self.api_key = api_key
        self.base_url = base_url.rstrip("/")
        self.timeout = timeout

    def ready(self):
        if not self.api_key:
            return False, "OPENROUTER_API_KEY is not set"
        return True, f"{self.flash_model} / {self.lite_model}"

    def voice_for(self, persona):
        return str(persona.tts.get("openrouter_voice") or "alloy")

    def _body(self, req: TtsRequest) -> dict:
        hints = [TAG_HINTS[t.group(0).lower()] for t in TAG_RE.finditer(req.text) if t.group(0).lower() in TAG_HINTS]
        style = ", ".join([s for s in [req.style] + hints if s])
        text = strip_tags(req.text)
        return {
            "model": req.model,
            "modalities": ["text", "audio"],
            "audio": {"voice": req.voice, "format": "pcm16"},
            "stream": True,
            "max_tokens": 600,
            "messages": [
                {"role": "system", "content": "You are a voice actor recording lines for a horror radio drama. "
                 "Read the line you are given aloud exactly, word for word. Add nothing, answer nothing, "
                 f"do not greet. Performance: {style or 'natural'}."},
                {"role": "user", "content": f"Line:\n{text}"},
            ],
        }

    def stream(self, req):
        data = json.dumps(self._body(req)).encode()
        r = urllib.request.Request(f"{self.base_url}/chat/completions", data=data, method="POST")
        r.add_header("Content-Type", "application/json")
        r.add_header("Authorization", f"Bearer {self.api_key}")
        r.add_header("X-Title", "psy-godot voice director")
        got = False
        try:
            with urllib.request.urlopen(r, timeout=self.timeout) as resp:
                for raw in resp:
                    line = raw.decode("utf-8", "replace").strip()
                    if not line.startswith("data:"):
                        continue
                    payload = line[5:].strip()
                    if payload == "[DONE]":
                        break
                    try:
                        chunk = json.loads(payload)
                    except ValueError:
                        continue
                    if chunk.get("error"):
                        raise TtsError(f"openrouter: {str(chunk['error'])[:200]}")
                    for choice in chunk.get("choices", []):
                        audio = (choice.get("delta") or {}).get("audio") or {}
                        if audio.get("data"):
                            got = True
                            yield base64.b64decode(audio["data"])
        except urllib.error.HTTPError as e:
            with e:
                detail = e.read(500).decode("utf-8", "replace")
            raise TtsError(f"openrouter HTTP {e.code}: {detail.replace(self.api_key, '[redacted]')[:300]}") from None
        except (urllib.error.URLError, OSError, TimeoutError) as e:
            raise TtsError(f"openrouter unreachable: {getattr(e, 'reason', e)}") from None
        if not got:
            raise TtsError("openrouter returned no audio")

    def synthesize(self, req):
        return b"".join(self.stream(req))


# --- Cache --------------------------------------------------------------------------

class TtsCache:
    def __init__(self, directory: Path | None, max_bytes: int = 200 * 1024 * 1024):
        self.dir = Path(directory) if directory else None
        self.max_bytes = max_bytes
        self._lock = threading.Lock()
        self.hits = 0
        if self.dir:
            self.dir.mkdir(parents=True, exist_ok=True)

    def get(self, key: str) -> bytes | None:
        if not self.dir:
            return None
        p = self.dir / f"{key}.pcm"
        try:
            data = p.read_bytes()
            os.utime(p)
            self.hits += 1
            return data
        except OSError:
            return None

    def put(self, key: str, pcm: bytes) -> None:
        if not self.dir or not pcm:
            return
        with self._lock:
            tmp = self.dir / f"{key}.tmp"
            tmp.write_bytes(pcm)
            os.replace(tmp, self.dir / f"{key}.pcm")
            self._prune()

    def _prune(self) -> None:
        files = sorted(self.dir.glob("*.pcm"), key=lambda f: f.stat().st_mtime)
        total = sum(f.stat().st_size for f in files)
        while files and total > self.max_bytes:
            f = files.pop(0)
            total -= f.stat().st_size
            f.unlink(missing_ok=True)


# --- Service ------------------------------------------------------------------------

@dataclass
class TtsJob:
    utt_id: str
    status: str = "pending"      # pending | running | ready | none | error
    reason: str = ""
    model: str = ""
    cached: bool = False
    chunks: list = field(default_factory=list)
    cond: threading.Condition = field(default_factory=threading.Condition)
    created: float = field(default_factory=time.monotonic)

    def finish(self, status: str, reason: str = "") -> None:
        with self.cond:
            self.status = status
            self.reason = reason
            self.cond.notify_all()

    def done(self) -> bool:
        return self.status in ("ready", "none", "error")

    def pcm(self) -> bytes:
        return b"".join(self.chunks)


class TtsService:
    def __init__(self, provider: TtsProvider, cache: TtsCache, rpm: int = 20, session_char_cap: int = 20000,
                 workers: int = 2, streaming: bool = True, stale_after: float = 20.0,
                 call_timeout: float = 25.0, tiers: tuple = ("flash", "lite"), pause_after_timeout: float = 60.0):
        # Hard deadline per request. Provider SDKs may sleep for a server's
        # Retry-After inside the call (google-genai does on 429), which would
        # pin a worker; past the deadline the request is abandoned and treated
        # as a rate limit.
        self.call_timeout = call_timeout
        self.pause_after_timeout = pause_after_timeout
        self.timeouts = 0
        # Which line tiers get real speech ("flash" = to the player / phone /
        # opening lines, "lite" = background and voice-to-voice). With a small
        # quota, ("flash",) keeps TTS for what matters; the rest are placeholders.
        self.tiers = tuple(tiers)
        # A line still queued after this long has already been played as a
        # placeholder by the game; synthesising it would only waste quota.
        self.stale_after = stale_after
        self.stale_skipped = 0
        self.provider = provider
        self.cache = cache
        self.rpm = max(1, rpm)
        self.session_char_cap = session_char_cap
        self.streaming = streaming and provider.supports_streaming
        self.jobs: OrderedDict[str, TtsJob] = OrderedDict()
        self.chars_used = 0
        self.requests = 0
        self.errors = 0
        self.last_error = ""
        self._times: list[float] = []
        self.paused_until = 0.0
        self.rate_limited = 0
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=max(1, workers), thread_name_prefix="tts")
        ok, why = provider.ready()
        self.ok, self.why = ok, why

    def request_for(self, utt: dict, persona: Persona) -> TtsRequest:
        tier = utt.get("tier", "lite")
        base = persona.tts.get("lite_style" if tier == "lite" else "style", "") or persona.tts.get("style", "")
        delivery = DELIVERY_STYLE.get(utt.get("delivery", ""), "")
        style = "; ".join(s for s in (base, delivery) if s)
        # Tags stay in: Gemini performs them, other providers turn them into hints.
        return TtsRequest(text=utt["text"], voice=self.provider.voice_for(persona), style=style,
                          model=self.provider.model_for(tier), tier=tier)

    def _budget_ok(self, chars: int) -> tuple[bool, str]:
        now = time.monotonic()
        with self._lock:
            if now < self.paused_until:
                return False, f"TTS provider rate limit, retrying in {int(self.paused_until - now)}s"
            self._times = [t for t in self._times if now - t < 60]
            if len(self._times) >= self.rpm:
                return False, "TTS rate limit"
            if self.chars_used + chars > self.session_char_cap:
                return False, "TTS session character cap"
            self._times.append(now)
            self.chars_used += chars
            self.requests += 1
            return True, ""

    def submit(self, utt: dict, persona: Persona) -> TtsJob:
        job = TtsJob(utt["id"])
        with self._lock:
            self.jobs[job.utt_id] = job
            while len(self.jobs) > 300:
                self.jobs.popitem(last=False)
        if not self.ok:
            job.finish("none", self.why)
            return job
        if utt.get("tier", "lite") not in self.tiers:
            job.finish("none", f"tier {utt.get('tier')} not voiced (VOICE_TTS_TIERS)")
            return job
        req = self.request_for(utt, persona)
        job.model = req.model
        key = req.cache_key(self.provider.name)
        cached = self.cache.get(key)
        if cached:
            job.chunks.append(cached)
            job.cached = True
            job.finish("ready")
            return job
        ok, why = self._budget_ok(len(req.text))
        if not ok:
            job.finish("none", why)
            return job
        self._pool.submit(self._run, job, req, key)
        return job

    def _run(self, job: TtsJob, req: TtsRequest, key: str) -> None:
        if time.monotonic() - job.created > self.stale_after:
            self.stale_skipped += 1
            job.finish("none", "stale (waited too long in the TTS queue)")
            return
        if time.monotonic() < self.paused_until:
            job.finish("none", "TTS provider rate limit")
            return
        job.status = "running"
        outcome: dict = {}

        def work() -> None:
            try:
                source = self.provider.stream(req) if self.streaming else iter([self.provider.synthesize(req)])
                for chunk in source:
                    if outcome.get("abandoned"):
                        return
                    if chunk:
                        with job.cond:
                            job.chunks.append(chunk)
                            job.cond.notify_all()
                outcome["ok"] = True
            except Exception as e:  # noqa: BLE001
                outcome["error"] = e

        worker = threading.Thread(target=work, name=f"tts-{job.utt_id}", daemon=True)
        worker.start()
        worker.join(self.call_timeout)
        if worker.is_alive():
            outcome["abandoned"] = True
            self.errors += 1
            self.timeouts += 1
            self.rate_limited += 1
            self.paused_until = time.monotonic() + self.pause_after_timeout
            self.last_error = (f"TTS request took over {self.call_timeout:.0f}s (provider rate limit / Retry-After); "
                               f"pausing TTS for {self.pause_after_timeout:.0f}s")
            log.warning("tts timeout for %s: %s", job.utt_id, self.last_error)
            job.finish("error", self.last_error)
            return
        try:
            if "error" in outcome:
                raise outcome["error"]
            pcm = job.pcm()
            if len(pcm) < 2:
                raise TtsError("empty audio")
            self.cache.put(key, pcm)
            job.finish("ready")
        except Exception as e:  # noqa: BLE001
            self.errors += 1
            self.last_error = str(e)[:300]
            if is_rate_limit(self.last_error):
                # The provider said slow down: placeholder voices until the window passes.
                self.rate_limited += 1
                self.paused_until = time.monotonic() + retry_delay(self.last_error)
            log.warning("tts failed for %s: %s", job.utt_id, self.last_error)
            job.finish("error", self.last_error)

    def get(self, utt_id: str) -> TtsJob | None:
        with self._lock:
            return self.jobs.get(utt_id)

    def wait(self, utt_id: str, timeout: float) -> TtsJob | None:
        job = self.get(utt_id)
        if job is None:
            return None
        deadline = time.monotonic() + timeout
        with job.cond:
            while not job.done():
                left = deadline - time.monotonic()
                if left <= 0:
                    break
                job.cond.wait(left)
        return job

    def iter_chunks(self, job: TtsJob, timeout: float):
        """Yield PCM chunks as they are produced, until the job ends."""
        i = 0
        deadline = time.monotonic() + timeout
        while True:
            with job.cond:
                while i >= len(job.chunks) and not job.done():
                    left = deadline - time.monotonic()
                    if left <= 0:
                        return
                    job.cond.wait(min(left, 0.5))
                new = job.chunks[i:]
                i = len(job.chunks)
                finished = job.done()
            for c in new:
                yield c
            if finished and i >= len(job.chunks):
                return

    def status(self) -> dict:
        return {"provider": self.provider.name, "ready": self.ok, "detail": self.why,
                "flash_model": self.provider.flash_model, "lite_model": self.provider.lite_model,
                "streaming": self.streaming, "requests": self.requests, "chars_used": self.chars_used,
                "char_cap": self.session_char_cap, "rpm": self.rpm, "cache_hits": self.cache.hits,
                "errors": self.errors, "last_error": self.last_error, "rate_limited": self.rate_limited, "stale_skipped": self.stale_skipped, "timeouts": self.timeouts,
                "tiers": list(self.tiers),
                "paused_for": max(0, int(self.paused_until - time.monotonic()))}

    def reset_session(self) -> None:
        with self._lock:
            self.chars_used = 0

    def close(self) -> None:
        self._pool.shutdown(wait=False, cancel_futures=True)
