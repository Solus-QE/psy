#!/usr/bin/env python3
"""Voice director for psy-godot: autonomous AI voices over AgentRelay.

The game posts world events here and plays back what the voices say. The
voices are independent agents (data/voices/*.json) that talk to each other
through a relay (a self-hosted AgentRelay/Relaycast engine, or an in-memory
bus), write their lines with a cheap LLM through the existing memory proxy
(POST /v1/chat, which keeps the OpenRouter key) and are voiced by a TTS
provider (Gemini native, OpenRouter gpt-audio, or none). Every external piece
is optional; without them the voices speak scripted lines and the game plays
placeholder audio with subtitles.

    python3 tools/voice_director/voice_director.py --mock          # nothing external
    python3 tools/voice_director/voice_director.py                 # settings from env / .env
    tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py --tts gemini

Endpoints (127.0.0.1:8766 by default; JSON unless noted):
    GET  /health                     modes, models, budgets, relay and TTS status
    POST /v1/session                 {session_count, known_memories, previous_answers, narrative, forget_before} -> roster
    POST /v1/forget                  delete session logs and persistent memory (player erased their history)
    POST /v1/events                  {kind, detail, data, importance}
    GET  /v1/stream?after=N&wait=S   long poll: {seq, items:[utterance|error|conversation|phone|council]}
    POST /v1/conversations           {topic, participants, turns, background}
    POST /v1/stop                    {conversation_id?}       POST /v1/silence {seconds}
    POST /v1/address                 {agent, prompt}
    POST /v1/call/start|reply|end    {agent} | {call_id, text} | {call_id}
    POST /v1/council                 {council_id, description} -> the voices each add to a forming memory;
                                     results arrive on the stream as {type: "council", event:
                                     contribution|strike|done} (council.py)
    GET  /v1/phone                   real-phone capabilities (provider, ready, limits; never credentials)
    POST /v1/phone/request           {number, session_id} -> {request_id, masked_number, confirm_token}
    POST /v1/phone/confirm           {request_id, confirm_token, session_id} -> the call is placed
    POST /v1/phone/cancel|ack        {phone_call_id, session_id[, result_id]}
    POST /v1/phone/sim_say           {phone_call_id, text, session_id}   (simulated phone only)
    GET  /v1/phone/<id>?session_id=  call state, and the transcript once it is complete
    GET  /v1/audio/<utterance id>    audio/wav, 204 if there is no audio (placeholder)
    GET  /v1/audio/<id>?stream=1     chunked audio/l16 (24 kHz mono) as it is synthesised
    GET  /v1/log?n=100               structured session log tail

The game never sees an API key or relay token. Standard library only, except
the optional google-genai SDK for --tts gemini.
"""

from __future__ import annotations

import argparse
import faulthandler
import json
import logging
import os
import re
import signal
import sys
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / "memory_proxy"))

from dialogue import MockDialogue, ProxyChatClient  # noqa: E402
from memory_proxy import _is_loopback, load_env_file  # noqa: E402
from orchestrator import Director, Limits  # noqa: E402
from phone import PhoneError, PhoneService, PhoneSettings  # noqa: E402
from personas import VOICES_DIR, load_personas  # noqa: E402
from relay import MemoryRelay, RelaycastRelay, RelayError  # noqa: E402
from session_log import JsonFilePersistentMemory, PersistentMemory  # noqa: E402
from tts import GeminiTts, MockTts, OpenRouterAudioTts, TtsCache, TtsService, wav_bytes  # noqa: E402

log = logging.getLogger("voice_director")

MAX_BODY = 16 * 1024
AUDIO_WAIT = 25.0
AUDIO_ID = re.compile(r"^/v1/audio/([A-Za-z0-9_-]{1,64})(?:\.wav|\.pcm)?$")
PHONE_ID = re.compile(r"^/v1/phone/(pc-[0-9a-f]{10})$")

DEFAULTS = {
    "VOICE_LLM_URL": "http://127.0.0.1:8765/v1/chat",
    "VOICE_RELAY_MODE": "memory",
    "RELAY_BASE_URL": "http://127.0.0.1:8787",
    "RELAY_WORKSPACE": "psy-voices",
    "VOICE_TTS_PROVIDER": "mock",
    "VOICE_TTS_MODEL": "gemini-3.8-flash-tts",
    "VOICE_TTS_LITE_MODEL": "gemini-3.8-flash-lite-tts",
    "VOICE_TTS_OPENROUTER_MODEL": "openai/gpt-audio-mini",
    "VOICE_TTS_OPENROUTER_LITE_MODEL": "openai/gpt-audio-mini",
    "VOICE_TTS_STREAM": "1",
    "VOICE_TTS_RPM": "10",
    "VOICE_TTS_SESSION_CHARS": "20000",
    "VOICE_TTS_TIERS": "flash,lite",
    "VOICE_TTS_TIMEOUT": "25",
    "VOICE_TTS_FALLBACK": "none",
    "VOICE_TTS_FALLBACK_TIERS": "flash,lite",
    "BREEZE_TTS_URL": "http://127.0.0.1:7860",
    "BREEZE_CFG_SCALE": "4",
    "BREEZE_TTS_TIMEOUT": "90",
    "BREEZE_VOICE_ANCHOR": "1",
    "VOICE_LLM_RPM": "20",
    "VOICE_LLM_SESSION_CAP": "300",
    "VOICE_MAX_TOKENS": "180",
    "VOICE_MAX_CONCURRENT_LLM": "2",
    "VOICE_MAX_TURNS": "6",
    "VOICE_MAX_LINE_CHARS": "200",
    "VOICE_PERSISTENT_MEMORY": "none",
    "VOICE_LEASE_SECONDS": "0",
    "VOICE_DAILY_LLM_CAP": "0",
    "VOICE_DAILY_TTS_CHARS": "0",
}


def env(name: str) -> str:
    return os.environ.get(name, DEFAULTS.get(name, ""))


def env_int(name: str) -> int:
    try:
        return int(env(name))
    except ValueError:
        return int(DEFAULTS[name])


def build_director(args) -> Director:
    personas = load_personas(Path(args.voices))
    limits = Limits(
        max_concurrent_llm=env_int("VOICE_MAX_CONCURRENT_LLM"), max_turns=env_int("VOICE_MAX_TURNS"),
        llm_rpm=env_int("VOICE_LLM_RPM"), llm_session_cap=env_int("VOICE_LLM_SESSION_CAP"),
        max_line_chars=env_int("VOICE_MAX_LINE_CHARS"),
        lease_seconds=float(env_int("VOICE_LEASE_SECONDS")), llm_daily_cap=env_int("VOICE_DAILY_LLM_CAP"),
        tts_daily_chars=env_int("VOICE_DAILY_TTS_CHARS"),
    )
    # Relay
    relay_mode = "memory" if args.mock else (args.relay or env("VOICE_RELAY_MODE"))
    if relay_mode == "relaycast":
        relay = RelaycastRelay(env("RELAY_BASE_URL"), env("RELAY_WORKSPACE"), HERE / ".relay" / "credentials.json")
    else:
        relay = MemoryRelay()
    # Dialogue
    llm_mode = "mock" if args.mock else (args.llm or ("proxy" if env("VOICE_LLM_URL") else "mock"))
    dialogue = MockDialogue()
    if llm_mode == "proxy":
        client = ProxyChatClient(env("VOICE_LLM_URL"), max_tokens=env_int("VOICE_MAX_TOKENS"))
        ok, detail = client.probe()
        if ok:
            dialogue = client
            log.info("dialogue: memory proxy %s (model %s)", client.url, detail)
        else:
            log.warning("dialogue: %s -> scripted mock lines (restart with the proxy running to use the LLM)", detail)
            dialogue = client  # keep it: the director falls back per line and retries after errors
    # TTS
    tts_mode = "mock" if args.mock else (args.tts or env("VOICE_TTS_PROVIDER"))
    stream = env("VOICE_TTS_STREAM") not in ("0", "false", "no")
    if tts_mode == "gemini":
        provider = GeminiTts(os.environ.get("GEMINI_API_KEY") or os.environ.get("GOOGLE_API_KEY", ""),
                             env("VOICE_TTS_MODEL"), env("VOICE_TTS_LITE_MODEL"))
    elif tts_mode == "openrouter":
        provider = OpenRouterAudioTts(os.environ.get("OPENROUTER_API_KEY", ""), env("VOICE_TTS_OPENROUTER_MODEL"),
                                      env("VOICE_TTS_OPENROUTER_LITE_MODEL"))
    elif tts_mode == "breeze":
        provider = build_breeze()
    else:
        provider = MockTts()
    fb_mode = "none" if args.mock else (args.tts_fallback or env("VOICE_TTS_FALLBACK")).strip().lower()
    fallback = build_breeze() if fb_mode == "breeze" and tts_mode != "breeze" else None

    def tier_list(name: str) -> tuple:
        return tuple(t.strip() for t in env(name).split(",") if t.strip() in ("flash", "lite")) or ("flash", "lite")
    # A local model has no per-request cost: it runs as fast as the GPU allows.
    rpm = 1000 if tts_mode == "breeze" else env_int("VOICE_TTS_RPM")
    timeout = float(env("BREEZE_TTS_TIMEOUT")) if tts_mode == "breeze" else float(env_int("VOICE_TTS_TIMEOUT"))
    tts = TtsService(provider, TtsCache(HERE / ".cache" / "tts"), rpm=rpm,
                     session_char_cap=10 ** 9 if tts_mode == "breeze" else env_int("VOICE_TTS_SESSION_CHARS"),
                     streaming=stream, tiers=tier_list("VOICE_TTS_TIERS"), call_timeout=timeout,
                     workers=1 if tts_mode == "breeze" else 2, fallback=fallback,
                     fallback_tiers=tier_list("VOICE_TTS_FALLBACK_TIERS"),
                     fallback_timeout=float(env("BREEZE_TTS_TIMEOUT")))
    if fallback is not None:
        ok, why = fallback.ready()
        log.info("tts fallback: breeze %s", "ready" if ok else f"not reachable yet ({why}); checked again per line")
    if not tts.ok:
        log.info("tts: %s -> no audio (the game plays placeholder voices)", tts.why)
    log_dir = Path(args.log_dir) if getattr(args, "log_dir", None) else HERE / ".sessions"
    persistent: PersistentMemory = PersistentMemory()
    if env("VOICE_PERSISTENT_MEMORY") == "json":
        persistent = JsonFilePersistentMemory(log_dir / "persistent.json")
    state_dir = Path(args.state_dir) if getattr(args, "state_dir", None) else HERE / ".state"
    return Director(personas, relay, dialogue, tts, limits, log_dir=log_dir, persistent=persistent,
                    seed=args.seed, state_dir=state_dir)


def build_breeze():
    from tts_breeze import BreezeTts
    return BreezeTts(env("BREEZE_TTS_URL"), timeout=float(env("BREEZE_TTS_TIMEOUT")),
                     cfg_scale=float(env("BREEZE_CFG_SCALE")), anchor=env("BREEZE_VOICE_ANCHOR") not in ("0", "false", "no"),
                     voices_dir=VOICES_DIR, anchor_dir=HERE / ".cache" / "breeze_voices")


def build_phone(args, director: Director) -> PhoneService | None:
    settings = PhoneSettings.from_env(lambda name, default: os.environ.get(name, default))
    if args.phone:
        settings.provider = args.phone
    if settings.provider == "sim" and args.phone == "sim" and "PHONE_MIN_INTERVAL" not in os.environ:
        settings.min_interval, settings.max_per_hour = 0.0, 30
    if settings.provider == "bluetooth" and "PHONE_RING_TIMEOUT" not in os.environ:
        settings.ring_timeout = 20  # hang up before the carrier's voicemail answers
    if settings.provider == "none":
        return None
    service = PhoneService(director, settings)
    ok, why = service.ready()
    log.info("phone: %s %s%s", settings.provider, "ready" if ok else "NOT ready:", "" if ok else " " + why)
    return service


def start_gateway(service: PhoneService | None):
    """The public Twilio routes, only when real calls are configured."""
    if service is None or service.settings.provider != "twilio":
        return None
    ok, why = service.provider.ready()
    if not ok:
        log.warning("phone gateway not started: %s", why)
        return None
    from phone_gateway import PhoneGateway  # aiohttp comes with the twilio SDK
    gw = PhoneGateway(service, service.provider, service.settings.gateway_host, service.settings.gateway_port)
    gw.start()
    log.info("phone gateway on http://%s:%d (tunnel this port only; public URL %s)", gw.host, gw.port,
             service.settings.public_url)
    return gw


class Handler(BaseHTTPRequestHandler):
    server_version = "psy-voice-director/1"
    director: Director
    phone: PhoneService | None = None

    def _phone_caps(self) -> dict:
        if self.phone is None:
            return {"provider": "none", "ready": False, "reason": "real telephone calls are not configured",
                    "tts": "", "fallback": "", "simulated": False, "limits": {}, "active": ""}
        return self.phone.capabilities()

    def _require_phone(self) -> PhoneService:
        if self.phone is None:
            raise PhoneError("real telephone calls are not configured", 503, "unavailable")
        return self.phone

    def log_message(self, fmt, *args):
        if "/v1/stream" not in (args[0] if args else ""):
            log.debug("%s %s", self.address_string(), fmt % args)

    def _send(self, status: int, payload: dict) -> None:
        data = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _body(self) -> dict | None:
        try:
            n = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            n = -1
        if n < 0 or n > MAX_BODY:
            self._send(413, {"ok": False, "error": f"body must be at most {MAX_BODY} bytes"})
            return None
        try:
            v = json.loads(self.rfile.read(n) or b"{}")
        except (ValueError, UnicodeDecodeError):
            self._send(400, {"ok": False, "error": "body is not JSON"})
            return None
        if not isinstance(v, dict):
            self._send(400, {"ok": False, "error": "body must be an object"})
            return None
        return v

    # Game endpoints guarded by the hosting lease (one game at a time). /health,
    # audio (random ids) and the phone are not.
    LEASED = ("/v1/session", "/v1/events", "/v1/stream", "/v1/conversations", "/v1/stop", "/v1/silence",
              "/v1/address", "/v1/call/start", "/v1/call/reply", "/v1/call/end", "/v1/forget", "/v1/council")

    def _leased(self, path: str) -> bool:
        """False (and a 409 sent) if another game holds the voices."""
        if path not in self.LEASED:
            return True
        client = str(self.headers.get("X-Psy-Client", ""))[:64]
        if self.director.lease(client, claim=path == "/v1/session"):
            return True
        self._send(409, {"ok": False, "error": "the voices are with another listener", "code": "busy"})
        return False

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        q = dict(urllib.parse.parse_qsl(url.query))
        d = self.director
        if not self._leased(url.path.rstrip("/")):
            return
        try:
            if url.path == "/health":
                self._send(200, {**d.health(), "phone": self.phone.health() if self.phone else
                                 {"provider": "none", "ready": False}})
            elif url.path == "/v1/phone":
                self._send(200, {"ok": True, **self._phone_caps()})
            elif PHONE_ID.match(url.path):
                try:
                    self._send(200, {"ok": True, **self._require_phone().get(PHONE_ID.match(url.path).group(1),
                                                                              q.get("session_id", ""))})
                except PhoneError as e:
                    self._send(e.status, {"ok": False, "error": str(e), "code": e.code})
            elif url.path == "/v1/stream":
                after = int(q.get("after", "0") or 0)
                wait = float(q.get("wait", "0") or 0)
                self._send(200, {"ok": True, **d.stream(after, wait)})
                d.lease(str(self.headers.get("X-Psy-Client", ""))[:64])  # renew after the long poll
            elif url.path == "/v1/log":
                self._send(200, {"ok": True, "session_id": d.session.session_id,
                                 "records": d.session.tail(min(400, int(q.get("n", "100") or 100)))})
            elif AUDIO_ID.match(url.path):
                self._audio(AUDIO_ID.match(url.path).group(1), q.get("stream") in ("1", "true"))
            else:
                self._send(404, {"ok": False, "error": "not found"})
        except ValueError as e:
            self._send(400, {"ok": False, "error": str(e)[:200]})

    def _audio(self, utt_id: str, stream: bool) -> None:
        tts = self.director.tts
        job = tts.get(utt_id) if tts else None
        deadline = time.monotonic() + 3.0
        while tts and job is None and time.monotonic() < deadline:
            # The line may still be on its way through the relay.
            time.sleep(0.1)
            job = tts.get(utt_id)
        if job is None or job.status == "none":
            self.send_response(204)
            self.send_header("X-Audio-Reason", (job.reason if job else "unknown utterance")[:120])
            self.end_headers()
            return
        if stream and job.status in ("pending", "running", "ready"):
            # Chunked framing only exists in HTTP/1.1. Sent in an HTTP/1.0
            # reply, proxies (the Cloudflare tunnel) pass the chunk-size lines
            # through as audio: static. One connection per stream, so the
            # other endpoints keep their HTTP/1.0 behaviour.
            self.protocol_version = "HTTP/1.1"
            self.close_connection = True
            self.send_response(200)
            self.send_header("Content-Type", "audio/l16; rate=24000; channels=1")
            self.send_header("Transfer-Encoding", "chunked")
            self.send_header("Connection", "close")
            self.end_headers()
            try:
                for chunk in tts.iter_chunks(job, AUDIO_WAIT):
                    self.wfile.write(f"{len(chunk):X}\r\n".encode() + chunk + b"\r\n")
                    self.wfile.flush()
                self.wfile.write(b"0\r\n\r\n")
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        job = tts.wait(utt_id, AUDIO_WAIT)
        if job is None or job.status != "ready":
            self.send_response(204)
            self.send_header("X-Audio-Reason", ((job.reason if job else "") or "not ready")[:120])
            self.end_headers()
            return
        data = wav_bytes(job.pcm())
        self.send_response(200)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Audio-Model", job.model[:80])
        self.send_header("X-Audio-Cached", "1" if job.cached else "0")
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        path = urllib.parse.urlsplit(self.path).path.rstrip("/")
        if not self._leased(path):
            return
        body = self._body()
        if body is None:
            return
        d = self.director
        try:
            if path == "/v1/session":
                self._send(200, {"ok": True, **d.start_session(body)})
            elif path == "/v1/events":
                ev = d.submit_event(body)
                self._send(200, {"ok": True, "event_id": ev["id"]})
            elif path == "/v1/conversations":
                conv = d.start_conversation(str(body.get("topic", "")), body.get("participants") or None,
                                            body.get("turns"), bool(body.get("background", False)))
                self._send(200, {"ok": True, "conversation": conv})
            elif path == "/v1/stop":
                self._send(200, {"ok": True, "stopped": d.stop(str(body.get("conversation_id", "")))})
            elif path == "/v1/silence":
                d.silence(float(body.get("seconds", 30)))
                self._send(200, {"ok": True})
            elif path == "/v1/address":
                self._send(200, {"ok": True, "conversation": d.address(str(body.get("agent", "")),
                                                                       str(body.get("prompt", "")))})
            elif path == "/v1/call/start":
                agent = str(body.get("agent", ""))
                result = d.typed_phone_opening(agent) if body.get("opening_only") is True else d.call_start(agent)
                self._send(200, {"ok": True, **result})
            elif path == "/v1/call/reply":
                self._send(200, {"ok": True, **d.call_reply(str(body.get("call_id", "")), str(body.get("text", "")))})
            elif path == "/v1/call/end":
                self._send(200, {"ok": True, **d.call_end(str(body.get("call_id", "")))})
            elif path == "/v1/forget":
                self._send(200, {"ok": True, **d.forget()})
            elif path == "/v1/council":
                self._send(200, {"ok": True, **d.convene_council(str(body.get("council_id", "")),
                                                                 str(body.get("description", "")))})
            elif path.startswith("/v1/phone/"):
                self._phone_post(path, body)
            else:
                self._send(404, {"ok": False, "error": "not found"})
        except PhoneError as e:
            self._send(e.status, {"ok": False, "error": str(e), "code": e.code})
        except (ValueError, TypeError) as e:
            self._send(400, {"ok": False, "error": str(e)[:200]})
        except Exception as e:  # noqa: BLE001 - never leak tracebacks
            log.exception("request failed")
            self._send(500, {"ok": False, "error": f"internal error: {type(e).__name__}"})


    def _phone_post(self, path: str, body: dict) -> None:
        ph = self._require_phone()
        sid = str(body.get("session_id", ""))
        pcid = str(body.get("phone_call_id", ""))
        if path == "/v1/phone/request":
            r = ph.request(str(body.get("number", "")), sid, str(body.get("sim_scenario", "")))
        elif path == "/v1/phone/confirm":
            r = ph.confirm(str(body.get("request_id", "")), str(body.get("confirm_token", "")), sid)
        elif path == "/v1/phone/cancel":
            r = ph.cancel(pcid, sid)
        elif path == "/v1/phone/ack":
            r = ph.ack(pcid, str(body.get("result_id", "")), sid)
        elif path == "/v1/phone/sim_say":
            r = ph.sim_say(pcid, str(body.get("text", "")), sid)
        else:
            self._send(404, {"ok": False, "error": "not found"})
            return
        self._send(200, {"ok": True, **r})


def make_server(director: Director, host: str = "127.0.0.1", port: int = 8766,
                phone: PhoneService | None = None) -> ThreadingHTTPServer:
    handler = type("BoundHandler", (Handler,), {"director": director, "phone": phone})
    server = ThreadingHTTPServer((host, port), handler)
    server.daemon_threads = True
    return server


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8766)
    p.add_argument("--mock", action="store_true", help="in-memory relay, scripted lines, no TTS")
    p.add_argument("--relay", choices=("memory", "relaycast"), help="override VOICE_RELAY_MODE")
    p.add_argument("--llm", choices=("proxy", "mock"), help="dialogue via the memory proxy or scripted")
    p.add_argument("--tts", choices=("gemini", "openrouter", "breeze", "mock"),
                   help="override VOICE_TTS_PROVIDER (breeze = local Breeze TTS 2 server, start_breeze.sh)")
    p.add_argument("--tts-fallback", choices=("none", "breeze"),
                   help="override VOICE_TTS_FALLBACK: voice lines locally when the TTS provider is rate limited or fails")
    p.add_argument("--phone", choices=("none", "sim", "twilio", "bluetooth"),
                   help="real telephone calls: none, sim (simulated, no network), twilio, or bluetooth "
                        "(a phone paired with this computer places the call) (override VOICE_PHONE_PROVIDER)")
    p.add_argument("--voices", default=str(VOICES_DIR), help="persona directory")
    p.add_argument("--seed", type=int, default=None)
    p.add_argument("--log-dir", default=None, help="session logs directory (default tools/voice_director/.sessions)")
    p.add_argument("--state-dir", default=None, help="daily usage counters (default tools/voice_director/.state)")
    p.add_argument("--env-file", type=Path, action="append",
                   help="KEY=VALUE files (default: tools/voice_director/.env, then tools/memory_proxy/.env)")
    p.add_argument("-v", "--verbose", action="store_true")
    args = p.parse_args(argv)
    if hasattr(signal, "SIGUSR1"):
        faulthandler.register(signal.SIGUSR1)  # kill -USR1 <pid>: dump all thread stacks to stderr
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO,
                        format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    for f in args.env_file or [HERE / ".env", HERE.parent / "memory_proxy" / ".env"]:
        loaded = load_env_file(Path(f))
        if loaded:
            log.info("loaded %s from %s", ", ".join(loaded), f)
    try:
        director = build_director(args)
        director.start()
    except (RelayError, ValueError) as e:
        print(f"voice director: {e}", file=sys.stderr)
        return 2
    director.start_session({})
    if not _is_loopback(args.host):
        log.warning("binding to %s exposes the director beyond this machine", args.host)
    phone = build_phone(args, director)
    try:
        gateway = start_gateway(phone)
    except (OSError, RuntimeError) as e:
        print(f"voice director: phone gateway: {e}", file=sys.stderr)
        return 2
    server = make_server(director, args.host, args.port, phone)
    h = director.health()
    log.info("voice director on http://%s:%d  relay=%s%s  llm=%s  tts=%s (%s)", args.host, args.port,
             h["relay"]["mode"], f" [{h['relay'].get('workspace', '')}]" if h["relay"].get("workspace") else "",
             h["llm"]["mode"], h["tts"]["provider"], "ready" if h["tts"]["ready"] else h["tts"].get("detail", ""))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        if phone is not None:
            phone.close()
        if gateway is not None:
            gateway.stop()
        director.stop_threads()
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
