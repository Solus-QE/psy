"""Breeze TTS 2 (BreezeBlue, open weights), run locally as the voices' TTS or
as a fallback when Gemini is rate limited or failing.

The model runs in its own process, the official streaming server from
github.com/breezeblue-ai/breeze-tts (see start_breeze.sh):

    python -m breeze_infer.api BreezeBlue/breeze-tts-2 --host 127.0.0.1 --port 7860

This module only talks to its documented HTTP API:
    GET  /v1/model            checkpoint and limits (used as the health check)
    POST /v1/audio/speech     multipart: text, instruction, cfg_scale, seed,
                              ref_audio + ref_text (voice clone / direction)
                              -> streaming mono 24 kHz s16le PCM (the same as Gemini)
    one request at a time: a request made while another is running gets 409

Each persona's voice is designed from a description (persona tts.breeze.instruction,
else tts.style) with a fixed seed. With anchoring on (the default), that designed
voice is rendered once and saved, and every later line clones it, steered by the
line's delivery (Voice Direction). The voice then stays the same from line to line.
Vocal tags: Gemini's <laugh> / <sigh> / <cough> become Breeze's (laugh) / (sigh) / (cough);
pauses become punctuation.

Licence: the code is Apache 2.0; the weights and self-hosted outputs are for
research and non-commercial use only (BreezeBlue Research and Non-Commercial License).
"""

from __future__ import annotations

import hashlib
import json
import logging
import re
import secrets
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

from personas import Persona, TAG_RE
from tts import SAMPLE_RATE, TtsError, TtsProvider, TtsRequest, wav_bytes

log = logging.getLogger("voice_director.tts.breeze")

# Gemini vocal tags -> Breeze inline events (English uses parentheses).
EVENTS = {"laugh": "(laugh)", "giggle": "(laugh)", "sigh": "(sigh)", "cough": "(cough)",
          "clears throat": "(clears throat)", "breath": "(sigh)"}
PAUSES = {"short pause": ",", "long pause": "..."}
ANCHOR_TEXT = ("I have been waiting a long time for you to come back. Sit down, and listen carefully, "
               "because I will only say this once.")


def breeze_text(text: str) -> str:
    def sub(m: re.Match) -> str:
        tag = re.sub(r"\s+", " ", m.group(1).strip().lower())
        if tag in PAUSES:
            return PAUSES[tag] + " "
        return f" {EVENTS[tag]} " if tag in EVENTS else " "
    t = TAG_RE.sub(sub, text)
    t = re.sub(r"\s+([,.!?])", r"\1", t)
    t = re.sub(r",\s*([,.!?])", r"\1", t)
    t = re.sub(r"\s{2,}", " ", t).strip()
    return t.lstrip(",. ") or "..."


def multipart(fields: dict, files: dict) -> tuple[bytes, str]:
    boundary = "psy" + secrets.token_hex(12)
    out = bytearray()
    for k, v in fields.items():
        out += (f"--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"\r\n\r\n{v}\r\n").encode()
    for k, (name, data, ctype) in files.items():
        out += (f"--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"; filename=\"{name}\"\r\n"
                f"Content-Type: {ctype}\r\n\r\n").encode()
        out += data + b"\r\n"
    out += f"--{boundary}--\r\n".encode()
    return bytes(out), f"multipart/form-data; boundary={boundary}"


class BreezeTts(TtsProvider):
    name = "breeze"
    supports_streaming = True

    def __init__(self, url: str = "http://127.0.0.1:7860", timeout: float = 90.0, cfg_scale: float = 4.0,
                 anchor: bool = True, voices_dir: Path | None = None, anchor_dir: Path | None = None,
                 busy_wait: float = 30.0, opener=None):
        super().__init__("breeze-tts-2", "breeze-tts-2")
        self.url = url.rstrip("/")
        self.timeout = timeout
        self.cfg_scale = cfg_scale
        self.anchor = anchor
        self.voices_dir = voices_dir    # data/voices: persona-supplied reference clips
        self.anchor_dir = anchor_dir    # .cache: the designed voices, rendered once
        self.busy_wait = busy_wait
        self.open = opener or urllib.request.urlopen
        self.voices: dict[str, dict] = {}
        self._ready = (0.0, (False, ""))
        self._anchor_lock = threading.Lock()
        self.digest = ""

    # --- provider ---------------------------------------------------------------------
    def ready(self) -> tuple[bool, str]:
        now = time.monotonic()
        if now - self._ready[0] < 10.0:
            return self._ready[1]
        try:
            with self.open(urllib.request.Request(self.url + "/v1/model"), timeout=3) as r:
                info = json.loads(r.read() or b"{}")
            self.digest = str(info.get("model_digest", ""))[:12]
            result = (True, f"Breeze TTS 2 at {self.url}")
        except (OSError, ValueError) as e:
            result = (False, f"Breeze TTS server not reachable at {self.url} ({type(e).__name__}); "
                             "start it with tools/voice_director/start_breeze.sh")
        self._ready = (now, result)
        return result

    def voice_for(self, persona: Persona) -> str:
        cfg = dict(persona.tts.get("breeze") or {})
        cfg.setdefault("instruction", persona.tts.get("style", "") or "A clear, calm voice.")
        cfg.setdefault("seed", int(hashlib.sha256(persona.id.encode()).hexdigest()[:6], 16) % 100000)
        self.voices[persona.id] = cfg
        return persona.id

    def synthesize(self, req: TtsRequest) -> bytes:
        return b"".join(self.stream(req))

    def stream(self, req: TtsRequest):
        cfg = self.voices.get(req.voice) or {"instruction": req.style or "A clear, calm voice.", "seed": 1}
        ref = self._reference(req.voice, cfg)
        fields = {"text": breeze_text(req.text), "cfg_scale": f"{self.cfg_scale:g}", "seed": str(cfg["seed"])}
        files = {}
        if ref is not None:
            # Voice Direction: the anchored voice, steered by this line's delivery.
            wav, ref_text = ref
            files["ref_audio"] = ("reference.wav", wav, "audio/wav")
            fields["ref_text"] = ref_text
            if req.style:
                fields["instruction"] = req.style
        else:
            fields["instruction"] = "; ".join(s for s in (cfg["instruction"], req.style) if s)
        yield from self._speech(fields, files)

    # --- HTTP ---------------------------------------------------------------------------
    def _speech(self, fields: dict, files: dict):
        body, ctype = multipart(fields, files)
        deadline = time.monotonic() + self.busy_wait
        while True:
            req = urllib.request.Request(self.url + "/v1/audio/speech", data=body, method="POST",
                                         headers={"Content-Type": ctype})
            try:
                resp = self.open(req, timeout=self.timeout)
            except urllib.error.HTTPError as e:
                if e.code == 409 and time.monotonic() < deadline:
                    time.sleep(0.4)  # single-concurrency server: another line is being spoken
                    continue
                detail = e.read()[:200].decode("utf-8", "replace") if hasattr(e, "read") else ""
                raise TtsError(f"Breeze TTS HTTP {e.code}: {detail}") from None
            except OSError as e:
                raise TtsError(f"Breeze TTS unreachable: {e}") from None
            break
        rest = b""
        with resp:
            while True:
                chunk = resp.read(9600)
                if not chunk:
                    break
                chunk = rest + chunk
                cut = len(chunk) // 2 * 2
                rest = chunk[cut:]
                if cut:
                    yield chunk[:cut]

    # --- consistent voices --------------------------------------------------------------
    def _reference(self, voice: str, cfg: dict) -> tuple[bytes, str] | None:
        """(wav, transcript) to clone: the persona's own reference, or the anchor."""
        if cfg.get("ref_audio") and cfg.get("ref_text") and self.voices_dir is not None:
            p = (self.voices_dir / str(cfg["ref_audio"])).resolve()
            if p.is_file() and self.voices_dir.resolve() in p.parents:
                return p.read_bytes(), str(cfg["ref_text"])
            log.warning("breeze: reference audio %s not found; designing the voice instead", cfg["ref_audio"])
        if not self.anchor or self.anchor_dir is None:
            return None
        key = hashlib.sha256(json.dumps([cfg["instruction"], cfg["seed"], self.cfg_scale]).encode()).hexdigest()[:12]
        path = self.anchor_dir / f"{voice}-{key}.wav"
        if path.is_file():
            return path.read_bytes(), ANCHOR_TEXT
        with self._anchor_lock:
            if path.is_file():
                return path.read_bytes(), ANCHOR_TEXT
            log.info("breeze: designing the voice of %s (once)", voice)
            pcm = b"".join(self._speech({"text": ANCHOR_TEXT, "instruction": cfg["instruction"],
                                         "cfg_scale": f"{self.cfg_scale:g}", "seed": str(cfg["seed"])}, {}))
            if len(pcm) < SAMPLE_RATE:  # under half a second: not a usable reference
                raise TtsError("Breeze TTS returned too little audio for the voice reference")
            wav = wav_bytes(pcm, SAMPLE_RATE)
            path.parent.mkdir(parents=True, exist_ok=True)
            tmp = path.with_suffix(".tmp")
            tmp.write_bytes(wav)
            tmp.replace(path)
            return wav, ANCHOR_TEXT
