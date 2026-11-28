"""Real telephone calls (Milestone 3B): a voice rings the player's own phone.

    game ──POST /v1/phone/request {number}──▶ PhoneService     (127.0.0.1 only)
         ◀─ {request_id, masked_number, confirm_token}
    game ──POST /v1/phone/confirm──▶ one call is placed (the player said yes twice)
    provider: Twilio Programmable Voice + ConversationRelay │ sim (no network)
         Twilio ─▶ wss /twilio/relay/<token> ─▶ RelaySession (ConversationRelay protocol)
               setup ─▶ opening line ─▶ play (Gemini audio) │ text (relay TTS fallback)
               prompt (the player's speech, transcribed by Twilio) ─▶ Director.call_reply
               ─▶ reply ─▶ … ─▶ closing ─▶ end
    state items {"type":"phone", …} go out on the director's long-poll stream;
    the transcript is held for the game session that asked for the call and is
    handed over once (ack), so a memory is generated exactly once.

The dialogue is the existing phone call (Director.call_start / call_reply /
call_end, the same persona, LLM and AgentRelay posting). Every answer is also
posted to AgentRelay as a player_said world event.

Safety: a call is placed only after an explicit two-step confirmation with a
fresh number each time. Numbers live in memory for the length of one call and
are masked everywhere else. One call at a time, a minimum gap between calls,
an hourly cap, a ring timeout, a hard duration limit (Twilio time_limit plus
our own watchdog), and at most three caller lines plus one "are you there".
"""

from __future__ import annotations

import array
import hmac
import json
import logging
import math
import queue
import random
import re
import secrets
import threading
import time
import uuid
from dataclasses import dataclass, field

from personas import strip_tags
from tts import wav_bytes

log = logging.getLogger("voice_director.phone")

E164 = re.compile(r"^\+[1-9]\d{7,14}$")
DIGITS = re.compile(r"\+?\d[\d\s().-]{6,}\d")
ACTIVE = ("dialing", "ringing", "answered", "speaking", "listening")
TERMINAL = ("completed", "failed", "canceled", "no_answer", "busy")
PROVIDERS = ("none", "sim", "twilio", "bluetooth")
SIM_SCENARIOS = ("ok", "no_answer", "busy", "drop_mid_call", "ws_error", "tts_fail")
# What people say when they pick up, or to check the line: not a description.
GREETING = re.compile(r"^(hello|hallo|hi|hey|yes|yeah|yep|ok|okay|uh+|um+|hm+|who is this|who's this|what|sorry|"
                      r"hello who is this|can you hear me|i can hear you|hello hello)[\s?.!,]*$", re.IGNORECASE)
# A machine answered instead of the listener: carrier voicemail, or a screening
# assistant (Pixel Call Screen asks unknown callers who they are).
VOICEMAIL = re.compile(r"voice ?mail|leave (me |us )?a message|after the (tone|beep)|not available|"
                       r"unavailable|mailbox|screening service|call ?screen|state your name|"
                       r"say your name|reason for (your )?call(ing)?|record your (name|message)", re.IGNORECASE)
PHONE_RATE = 8000


class PhoneError(ValueError):
    def __init__(self, message: str, status: int = 400, code: str = "bad_request"):
        super().__init__(message)
        self.status = status
        self.code = code


def normalize_number(raw: str) -> str:
    n = re.sub(r"[\s().-]", "", str(raw or ""))
    if n.startswith("00"):
        n = "+" + n[2:]
    return n


def mask_number(n: str) -> str:
    if len(n) < 6:
        return "•" * len(n)
    return n[:2] + "•" * (len(n) - 6) + n[-4:]


def scrub(text: object) -> str:
    """Error text that may reach logs or the game: never a phone number."""
    return DIGITS.sub("[number]", str(text))[:240]


# --- Settings ---------------------------------------------------------------------------

@dataclass
class PhoneSettings:
    provider: str = "none"                 # none | sim | twilio | bluetooth
    tts: str = "gemini"                    # gemini (play Gemini audio) | relay (ConversationRelay speaks text)
    fallback: str = "none"                 # none | relay: when Gemini is late, ConversationRelay speaks the line
    tts_deadline: float = 3.5              # with fallback=relay: seconds before switching to relay text
    gemini_wait: float = 20.0              # with fallback=none: seconds Gemini gets (flash, then lite, then one retry)
    max_call_seconds: int = 180
    ring_timeout: int = 25
    min_interval: float = 300.0
    max_per_hour: int = 3
    consent_ttl: float = 90.0
    silence_reprompt: float = 20.0
    silence_close: float = 40.0
    allowed_numbers: tuple = ()
    allowed_country_codes: tuple = ()
    public_url: str = ""
    account_sid: str = ""
    auth_token: str = ""
    from_number: str = ""
    language: str = "en-US"
    transcription_provider: str = "Deepgram"
    speech_model: str = ""
    gateway_host: str = "127.0.0.1"
    gateway_port: int = 8767
    sim_time_scale: float = 1.0
    sim_scenario: str = "ok"
    sim_answer: str = ""
    # Bluetooth (a phone paired with this computer places the call)
    bt_device: str = ""                    # the phone's Bluetooth address, if several are paired
    bt_sink: str = ""                      # PipeWire node overrides for the call audio
    bt_source: str = ""
    level_db: float = -16.0                # loudness of the caller's speech on the line (RMS dBFS)
    bt_sink_volume: float = 1.0            # set the call's outgoing Bluetooth audio to this (0 = leave it)
    bt_isolate: bool = True                # keep this computer's mic and speakers out of the call
    stt_model: str = "gemini-flash-latest"  # Gemini model that transcribes the answers
    vad_threshold_db: float = -42.0
    vad_end_silence: float = 1.3

    @staticmethod
    def from_env(get) -> "PhoneSettings":
        """`get(name, default)` reads the environment."""
        def f(name, default):
            try:
                return float(get(name, str(default)))
            except ValueError:
                return float(default)

        def csv(name):
            return tuple(x.strip() for x in str(get(name, "")).split(",") if x.strip())

        provider = str(get("VOICE_PHONE_PROVIDER", "none")).strip().lower() or "none"
        sim = provider == "sim"
        return PhoneSettings(
            provider=provider if provider in PROVIDERS else "none",
            tts=str(get("PHONE_TTS", "gemini")).strip().lower(),
            fallback=str(get("PHONE_TTS_FALLBACK", "none")).strip().lower(),
            tts_deadline=f("PHONE_TTS_DEADLINE", 3.5),
            gemini_wait=f("PHONE_GEMINI_WAIT", 20.0),
            max_call_seconds=int(f("PHONE_MAX_CALL_SECONDS", 180)),
            # Over Bluetooth the phone's own carrier would send a long ring to
            # voicemail, so the call gives up a little sooner.
            ring_timeout=int(f("PHONE_RING_TIMEOUT", 20 if provider == "bluetooth" else 25)),
            # The simulator places no real calls, so its default limits are loose.
            min_interval=f("PHONE_MIN_INTERVAL", 0 if sim else 300),
            max_per_hour=int(f("PHONE_MAX_CALLS_PER_HOUR", 30 if sim else 3)),
            allowed_numbers=tuple(normalize_number(n) for n in csv("PHONE_ALLOWED_NUMBERS")),
            allowed_country_codes=tuple(c.lstrip("+") for c in csv("PHONE_ALLOWED_COUNTRY_CODES")),
            public_url=str(get("PHONE_PUBLIC_URL", "")).strip().rstrip("/"),
            account_sid=str(get("TWILIO_ACCOUNT_SID", "")).strip(),
            auth_token=str(get("TWILIO_AUTH_TOKEN", "")).strip(),
            from_number=normalize_number(get("TWILIO_FROM_NUMBER", "")),
            language=str(get("PHONE_LANGUAGE", "en-US")).strip() or "en-US",
            transcription_provider=str(get("PHONE_TRANSCRIPTION_PROVIDER", "Deepgram")).strip() or "Deepgram",
            speech_model=str(get("PHONE_SPEECH_MODEL", "")).strip(),
            gateway_port=int(f("PHONE_GATEWAY_PORT", 8767)),
            sim_time_scale=f("PHONE_SIM_TIME_SCALE", 1.0),
            sim_scenario=str(get("PHONE_SIM_SCENARIO", "ok")).strip().lower(),
            sim_answer=str(get("PHONE_SIM_ANSWER", "")).strip(),
            bt_device=str(get("PHONE_BT_DEVICE", "")).strip(),
            bt_sink=str(get("PHONE_BT_SINK", "")).strip(),
            bt_source=str(get("PHONE_BT_SOURCE", "")).strip(),
            bt_sink_volume=f("PHONE_BT_SINK_VOLUME", 1.0),
            bt_isolate=str(get("PHONE_BT_ISOLATE", "1")).strip().lower() not in ("0", "false", "no", "off"),
            level_db=max(-30.0, min(-8.0, f("PHONE_LEVEL_DB", -16.0))),
            stt_model=str(get("PHONE_STT_MODEL", "gemini-flash-latest")).strip() or "gemini-flash-latest",
            vad_threshold_db=f("PHONE_VAD_THRESHOLD_DB", -42.0),
            vad_end_silence=f("PHONE_VAD_END_SILENCE", 1.3),
        )

    def limits(self) -> dict:
        return {"max_call_seconds": self.max_call_seconds, "ring_timeout": self.ring_timeout,
                "min_interval": self.min_interval, "max_per_hour": self.max_per_hour,
                "consent_ttl": self.consent_ttl}


# --- Audio for the telephone ------------------------------------------------------------

def _fir(taps: int, cutoff: float) -> list[float]:
    """Windowed-sinc low-pass (cutoff as a fraction of the input rate)."""
    m = (taps - 1) / 2
    h = []
    for i in range(taps):
        x = i - m
        s = 2 * cutoff if x == 0 else math.sin(2 * math.pi * cutoff * x) / (math.pi * x)
        h.append(s * (0.54 - 0.46 * math.cos(2 * math.pi * i / (taps - 1))))
    g = sum(h)
    return [v / g for v in h]


_DECIMATE = _fir(15, 3400.0 / 24000.0)


def _soft_limit(v: float, ceiling: float, knee: float) -> float:
    """Linear up to `knee`, then rounds smoothly into `ceiling` (never clips)."""
    a = abs(v)
    if a <= knee:
        return v
    out = knee + (ceiling - knee) * math.tanh((a - knee) / (ceiling - knee))
    return out if v > 0 else -out


def phone_wav(pcm24: bytes, target_db: float = -16.0, max_gain_db: float = 18.0) -> bytes:
    """24 kHz mono s16le TTS audio -> 8 kHz mono 16-bit PCM WAV for the phone line.

    Telephone audio is loud and even. Gemini voices are quiet, and soft ones
    like the Operator's are quieter still. So each line is: low-passed and
    decimated to 8 kHz, high-passed at ~200 Hz (rumble only wastes headroom),
    gain-adjusted so its speech (not its peaks) sits at `target_db` RMS (at
    most +`max_gain_db`), and soft-limited below full scale."""
    src = array.array("h")
    src.frombytes(pcm24[: len(pcm24) // 2 * 2])
    n = len(src)
    taps = _DECIMATE
    half = len(taps) // 2
    out = []
    for c in range(0, n, 3):
        acc = 0.0
        for k, t in enumerate(taps):
            j = c + k - half
            if 0 <= j < n:
                acc += src[j] * t
        out.append(acc / 32768.0)
    # One-pole high-pass, ~200 Hz at 8 kHz.
    a = 1.0 / (1.0 + 2 * math.pi * 200.0 / PHONE_RATE)
    prev_x = prev_y = 0.0
    for i, x in enumerate(out):
        prev_y = a * (prev_y + x - prev_x)
        prev_x = x
        out[i] = prev_y
    # Loudness of the speech itself: RMS over 20 ms frames above the noise floor.
    frame = PHONE_RATE // 50
    energies = [sum(v * v for v in out[i:i + frame]) / frame for i in range(0, max(0, len(out) - frame + 1), frame)]
    voiced = [e for e in energies if e > 10 ** (-50 / 10)]
    gain = 1.0
    if voiced:
        rms = math.sqrt(sum(voiced) / len(voiced))
        gain = min(10 ** (max_gain_db / 20), 10 ** (target_db / 20) / max(rms, 1e-9))
    ceiling, knee = 10 ** (-1 / 20), 10 ** (-6 / 20)
    pcm8 = array.array("h", (int(_soft_limit(v * gain, ceiling, knee) * 32767) for v in out))
    return wav_bytes(pcm8.tobytes(), PHONE_RATE)


def line_hiss(seconds: float = 2.0, level: float = 0.012, seed: int = 7) -> bytes:
    """Faint telephone-line static, played while a reply is being voiced."""
    rng = random.Random(seed)
    n = int(PHONE_RATE * seconds)
    prev = 0.0
    out = array.array("h")
    for i in range(n):
        prev = prev * 0.6 + rng.uniform(-1, 1) * 0.4
        crackle = rng.uniform(-6, 6) if rng.random() < 0.002 else 0.0
        fade = min(1.0, i / 400, (n - i) / 400)
        out.append(int(max(-1, min(1, prev * level * 3 + crackle * level)) * 32767 * fade))
    return wav_bytes(out.tobytes(), PHONE_RATE)


# --- Records ----------------------------------------------------------------------------

@dataclass
class PendingRequest:
    id: str
    number: str
    masked: str
    token: str
    session_id: str
    expires: float
    sim_scenario: str = ""


@dataclass
class PhoneCall:
    id: str
    session_id: str
    agent: str
    number: str
    masked: str
    token: str
    created: float = field(default_factory=time.monotonic)
    state: str = "dialing"
    detail: str = ""
    call_sid: str = ""
    director_call_id: str = ""
    opening: dict | None = None
    opening_error: str = ""
    opening_ready: threading.Event = field(default_factory=threading.Event)
    answers: list = field(default_factory=list)
    lines: list = field(default_factory=list)
    result_id: str = ""
    transcript: str = ""
    delivered: bool = False
    finishing: bool = False
    answered_at: float = 0.0
    ended_at: float = 0.0
    scenario: str = "ok"
    relay: "RelaySession | None" = None
    history: list = field(default_factory=list)

    def snapshot(self) -> dict:
        """What the game may see: never the number, the call SID or the token."""
        return {"phone_call_id": self.id, "session_id": self.session_id, "agent": self.agent,
                "masked_number": self.masked, "state": self.state, "detail": self.detail,
                "answers": len(self.answers), "has_result": bool(self.result_id) and not self.delivered,
                "result_id": self.result_id if self.state == "completed" else "",
                "transcript": self.transcript if self.state == "completed" else "",
                "delivered": self.delivered, "history": [h[1] for h in self.history][-20:]}


# --- Service ----------------------------------------------------------------------------

class PhoneService:
    def __init__(self, director, settings: PhoneSettings, provider=None):
        self.director = director
        self.settings = settings
        self.provider = provider if provider is not None else make_provider(settings)
        if hasattr(self.provider, "attach"):
            self.provider.attach(self)
        self.lock = threading.RLock()
        self.pending: dict[str, PendingRequest] = {}
        self.calls: dict[str, PhoneCall] = {}
        self.by_token: dict[str, PhoneCall] = {}
        self.active: PhoneCall | None = None
        self.dial_times: list[float] = []
        self.audio: dict[str, list] = {}  # id -> [wav, expires, fetches_left, call token]
        self.hiss = line_hiss()

    # --- capabilities ---------------------------------------------------------------
    def tts_ready(self) -> tuple[bool, str]:
        tts = self.director.tts
        if tts is None:
            return False, "no TTS service"
        return (True, "") if tts.ok else (False, tts.why)

    def tts_mode(self) -> str:
        """gemini: play Gemini audio; relay: ConversationRelay speaks the text."""
        if self.settings.tts != "gemini":
            return "relay"
        ok, _ = self.tts_ready()
        if not ok and self.settings.provider == "sim":
            return "relay"  # the simulator has no speaker; text is enough to test the flow
        return "gemini" if ok else "unavailable"

    def ready(self) -> tuple[bool, str]:
        if self.settings.provider == "none" or self.provider is None:
            return False, "real telephone calls are not configured (VOICE_PHONE_PROVIDER=none)"
        ok, why = self.provider.ready()
        if not ok:
            return False, why
        if self.tts_mode() == "unavailable" and self.settings.fallback != "relay":
            return False, f"PHONE_TTS=gemini but Gemini TTS is not ready ({self.tts_ready()[1]}); " \
                          "start the director with --tts gemini, or set PHONE_TTS=relay / PHONE_TTS_FALLBACK=relay"
        return True, why

    def capabilities(self) -> dict:
        ok, why = self.ready()
        with self.lock:
            active = self.active.snapshot() if self.active else None
            recent = sum(1 for t in self.dial_times if time.monotonic() - t < 3600)
        return {"provider": self.settings.provider, "ready": ok, "reason": "" if ok else why,
                "tts": self.tts_mode(), "fallback": self.settings.fallback, "simulated": self.settings.provider == "sim",
                "limits": self.settings.limits(), "calls_last_hour": recent,
                "active": active["state"] if active else "", "active_id": active["phone_call_id"] if active else ""}

    # --- consent ----------------------------------------------------------------------
    def _check_session(self, session_id: str) -> None:
        if not session_id or session_id != self.director.session.session_id:
            raise PhoneError("this game session is not the director's current session; reconnect and try again",
                             409, "stale_session")

    def _check_limits(self) -> None:
        now = time.monotonic()
        with self.lock:
            if self.active is not None and self.active.state not in TERMINAL:
                raise PhoneError("a call is already in progress", 409, "busy")
            self.dial_times = [t for t in self.dial_times if now - t < 3600]
            if self.settings.max_per_hour > 0 and len(self.dial_times) >= self.settings.max_per_hour:  # 0: no hourly cap
                raise PhoneError(f"at most {self.settings.max_per_hour} calls per hour", 429, "rate_limited")
            if self.dial_times and now - self.dial_times[-1] < self.settings.min_interval:
                wait = int(self.settings.min_interval - (now - self.dial_times[-1])) + 1
                raise PhoneError(f"please wait {wait} s before another call", 429, "too_soon")

    def request(self, number: str, session_id: str, sim_scenario: str = "") -> dict:
        ok, why = self.ready()
        if not ok:
            raise PhoneError(why, 503, "unavailable")
        self._check_session(session_id)
        n = normalize_number(number)
        if not E164.match(n):
            raise PhoneError("enter the number in international format, e.g. +15551234567", 400, "invalid_number")
        s = self.settings
        if s.allowed_numbers and n not in s.allowed_numbers:
            raise PhoneError("this number is not on the allowed list (PHONE_ALLOWED_NUMBERS)", 403, "not_allowed")
        if s.allowed_country_codes and not any(n[1:].startswith(c) for c in s.allowed_country_codes):
            raise PhoneError("calls to this country are not enabled (PHONE_ALLOWED_COUNTRY_CODES)", 403, "not_allowed")
        if n == s.from_number:
            raise PhoneError("that is the game's own calling number", 400, "invalid_number")
        self._check_limits()
        now = time.monotonic()
        with self.lock:
            for k in [k for k, p in self.pending.items() if p.expires < now]:
                del self.pending[k]
            if len(self.pending) >= 4:
                raise PhoneError("too many unconfirmed requests", 429, "rate_limited")
            pr = PendingRequest(f"pr-{secrets.token_hex(6)}", n, mask_number(n), secrets.token_urlsafe(18),
                                session_id, now + s.consent_ttl,
                                sim_scenario if sim_scenario in SIM_SCENARIOS else "")
            self.pending[pr.id] = pr
        return {"request_id": pr.id, "masked_number": pr.masked, "confirm_token": pr.token,
                "expires_in": int(s.consent_ttl), "max_call_seconds": s.max_call_seconds}

    def confirm(self, request_id: str, confirm_token: str, session_id: str) -> dict:
        with self.lock:
            pr = self.pending.pop(str(request_id), None)  # single use, whatever happens next
        if pr is None or pr.expires < time.monotonic():
            raise PhoneError("unknown or expired call request; ask again", 400, "expired")
        if not hmac.compare_digest(str(confirm_token), pr.token):
            raise PhoneError("confirmation failed", 400, "bad_token")
        if pr.session_id != session_id:
            raise PhoneError("the request belongs to another game session", 409, "stale_session")
        call = PhoneCall(f"pc-{uuid.uuid4().hex[:10]}", session_id, self.director._caller(""), pr.number, pr.masked,
                         secrets.token_urlsafe(24),
                         scenario=pr.sim_scenario or (self.settings.sim_scenario if self.settings.provider == "sim" else "ok"))
        with self.lock:
            self._check_limits()
            self.active = call
            self.calls[call.id] = call
            self.by_token[call.token] = call
            self.dial_times.append(time.monotonic())
            for old in list(self.calls)[:-20]:
                gone = self.calls.pop(old)
                self.by_token.pop(gone.token, None)
        self._event(call, "dialing", f"calling {call.masked}")
        self.director.session.write("phone_call", phone_call_id=call.id, state="dialing", number=call.masked,
                                    provider=self.settings.provider)
        threading.Thread(target=self._place, args=(call,), name=f"phone-{call.id}", daemon=True).start()
        return call.snapshot()

    # --- placing the call ---------------------------------------------------------------
    def _place(self, call: PhoneCall) -> None:
        threading.Thread(target=self._prepare_opening, args=(call,), name=f"phone-open-{call.id}", daemon=True).start()
        try:
            sid = self.provider.dial(self, call)
            with self.lock:
                call.call_sid = sid
        except Exception as e:  # noqa: BLE001 - provider errors must not escape
            log.warning("phone: dial failed: %s", scrub(e))
            self._finish(call, "failed", f"the call could not be placed ({scrub(e)})")

    def _prepare_opening(self, call: PhoneCall) -> None:
        """The opening line (and its Gemini audio) is made while the phone rings."""
        try:
            r = self.director.call_start(call.agent, medium="telephone")
            call.director_call_id = r["call_id"]
            call.agent = r["agent"]
            call.opening = r["line"]
        except Exception as e:  # noqa: BLE001
            call.opening_error = scrub(e)
            log.warning("phone: opening failed: %s", call.opening_error)
        finally:
            call.opening_ready.set()
        if call.state in TERMINAL and call.director_call_id:
            self._end_director_call(call)  # canceled while the line was being written

    # --- game commands ------------------------------------------------------------------
    def _get(self, phone_call_id: str, session_id: str) -> PhoneCall:
        with self.lock:
            call = self.calls.get(str(phone_call_id))
        if call is None:
            raise PhoneError("no such call", 404, "not_found")
        if call.session_id != session_id:
            raise PhoneError("this call belongs to another game session", 403, "wrong_session")
        return call

    def get(self, phone_call_id: str, session_id: str) -> dict:
        return self._get(phone_call_id, session_id).snapshot()

    def cancel(self, phone_call_id: str, session_id: str) -> dict:
        call = self._get(phone_call_id, session_id)
        if call.state in TERMINAL:
            return call.snapshot()
        before_answer = call.state in ("dialing", "ringing")
        if call.relay is not None:
            call.relay.end_by_game()
        try:
            self.provider.hangup(call, before_answer)
        except Exception as e:  # noqa: BLE001
            log.warning("phone: hang-up failed: %s", scrub(e))
        self._finish(call, "canceled", "the call was canceled")
        return call.snapshot()

    def ack(self, phone_call_id: str, result_id: str, session_id: str) -> dict:
        call = self._get(phone_call_id, session_id)
        with self.lock:
            if call.state != "completed" or not call.result_id or not hmac.compare_digest(str(result_id), call.result_id):
                raise PhoneError("no such result", 400, "bad_result")
            first = not call.delivered
            call.delivered = True
        if first:
            self.director.session.write("phone_result_delivered", phone_call_id=call.id, result_id=call.result_id)
        return {"phone_call_id": call.id, "first": first}

    def sim_say(self, phone_call_id: str, text: str, session_id: str) -> dict:
        if self.settings.provider != "sim":
            raise PhoneError("only the simulated phone takes typed speech", 400, "not_sim")
        call = self._get(phone_call_id, session_id)
        text = re.sub(r"\s+", " ", str(text or "")).strip()[:1200]
        if not text:
            raise PhoneError("say something", 400, "empty")
        if not self.provider.say(call, text):
            raise PhoneError("the simulated line is not open", 409, "not_connected")
        return {"phone_call_id": call.id}

    # --- provider events ----------------------------------------------------------------
    def call_by_token(self, token: str) -> PhoneCall | None:
        with self.lock:
            return self.by_token.get(str(token))

    def on_status(self, token: str, params: dict) -> bool:
        call = self.call_by_token(token)
        if call is None:
            return False
        status = str(params.get("CallStatus", "")).lower()
        if params.get("CallSid") and call.call_sid and params["CallSid"] != call.call_sid:
            log.warning("phone: status for an unexpected CallSid ignored")
            return True
        if status == "ringing" and call.state == "dialing":
            self._event(call, "ringing", "the phone is ringing")
        elif status == "in-progress" and call.state in ("dialing", "ringing"):
            self._event(call, "answered", "picked up")
        elif status == "busy":
            self._finish(call, "busy", "the line was busy")
        elif status == "no-answer":
            self._finish(call, "no_answer", "nobody answered")
        elif status == "failed":
            self._finish(call, "failed", "the call could not be connected")
        elif status == "canceled":
            self._finish(call, "canceled", "the call was canceled")
        elif status == "completed":
            self._line_closed(call, "the call ended")
        return True

    def on_action(self, token: str, params: dict) -> bool:
        call = self.call_by_token(token)
        if call is None:
            return False
        if str(params.get("SessionStatus", "")).lower() == "failed":
            code = re.sub(r"[^0-9A-Za-z]", "", str(params.get("ErrorCode", "")))[:10]
            self._finish(call, "failed", f"ConversationRelay failed{(' (error ' + code + ')') if code else ''}")
        else:
            self._line_closed(call, "the call ended")
        return True

    def open_session(self, token: str, transport, time_scale: float = 1.0) -> "RelaySession | None":
        call = self.call_by_token(token)
        if call is None or call.state in TERMINAL:
            return None
        with self.lock:
            if call.relay is not None:
                return None  # one ConversationRelay connection per call
            call.relay = RelaySession(self, call, transport, time_scale)
        return call.relay

    # --- audio --------------------------------------------------------------------------
    def register_audio(self, call: PhoneCall, wav: bytes) -> str:
        aid = secrets.token_urlsafe(18)
        now = time.monotonic()
        with self.lock:
            for k in [k for k, v in self.audio.items() if v[1] < now]:
                del self.audio[k]
            # Short-lived and fetched a few times at most: Twilio may retry a media
            # fetch. Media requests are not documented as signed, so the URL itself
            # (call token + random id) is the credential.
            self.audio[aid] = [wav, now + 120.0, 3, call.token]
        return self.provider.audio_url(call, aid)

    def take_audio(self, token: str, aid: str) -> bytes | None:
        with self.lock:
            v = self.audio.get(str(aid))
            if v is None or v[1] < time.monotonic() or not hmac.compare_digest(v[3], str(token)):
                return None
            v[2] -= 1
            if v[2] <= 0:
                del self.audio[aid]
            return v[0]

    # --- state ----------------------------------------------------------------------------
    def _event(self, call: PhoneCall, state: str, detail: str = "", **extra) -> None:
        with self.lock:
            if call.state in TERMINAL:
                return
            if state == "answered" and not call.answered_at:
                call.answered_at = time.monotonic()
            call.state = state
            call.detail = detail
            call.history.append((time.time(), state))
        self._push(call, **extra)

    def _push(self, call: PhoneCall, **extra) -> None:
        self.director._push({"type": "phone", **call.snapshot(), **extra, "t": time.time()})

    def post_player_said(self, call: PhoneCall, text: str) -> None:
        """Each answer goes onto AgentRelay (#psy-world) as it arrives."""
        try:
            self.director.submit_event({"kind": "player_said",
                                        "detail": f'On their own telephone, the listener said: "{text[:240]}"',
                                        "data": {"medium": "telephone", "phone_call_id": call.id},
                                        "importance": 0.8})
        except Exception as e:  # noqa: BLE001
            log.warning("phone: relay post failed: %s", scrub(e))

    def _line_closed(self, call: PhoneCall, why: str) -> None:
        if call.state in TERMINAL:
            return
        if call.answers:
            self._finish(call, "completed", why)
        elif call.state in ("dialing", "ringing"):
            self._finish(call, "no_answer", "the call ended before it was answered")
        else:
            self._finish(call, "failed", "the line went dead before a description was given")

    def _end_director_call(self, call: PhoneCall) -> str:
        if not call.director_call_id:
            return ""
        cid, call.director_call_id = call.director_call_id, ""
        try:
            return str(self.director.call_end(cid).get("transcript", ""))
        except ValueError:
            return ""

    def _finish(self, call: PhoneCall, state: str, detail: str = "") -> None:
        with self.lock:
            if call.state in TERMINAL or call.finishing:
                return
            call.finishing = True
        transcript = self._end_director_call(call) or "\n".join(call.answers)
        if state == "completed" and not transcript.strip():
            state, detail = "failed", "no description was given"
        with self.lock:
            if state == "completed":
                call.transcript = transcript.strip()
                call.result_id = f"res-{secrets.token_hex(8)}"
            call.number = ""  # the number is not kept once the call is over
            call.state = state
            call.detail = detail
            call.ended_at = time.monotonic()
            call.history.append((time.time(), state))
            if self.active is call:
                self.active = None
            relay = call.relay
        if relay is not None:
            relay.stop()
        self.director.session.write("phone_call", phone_call_id=call.id, state=state, detail=detail,
                                    number=call.masked, answers=len(call.answers), lines=len(call.lines))
        log.info("phone: %s %s (%s)", call.id, state, detail)
        self._push(call)

    def health(self) -> dict:
        c = self.capabilities()
        return {k: c[k] for k in ("provider", "ready", "reason", "tts", "fallback", "active", "calls_last_hour", "limits")}

    def close(self) -> None:
        with self.lock:
            call = self.active
        if call is not None:
            try:
                self.provider.hangup(call, call.state in ("dialing", "ringing"))
            except Exception:  # noqa: BLE001
                pass
            self._finish(call, "failed", "the voice director shut down")


# --- ConversationRelay session ----------------------------------------------------------

class RelaySession:
    """One ConversationRelay WebSocket session. Messages from Twilio are fed in
    (feed), handled in order on this session's own thread; replies go out
    through `transport.send(dict)` (thread-safe)."""

    def __init__(self, service: PhoneService, call: PhoneCall, transport, time_scale: float = 1.0):
        self.service = service
        self.director = service.director
        self.settings = service.settings
        self.call = call
        self.transport = transport
        self.scale = max(0.01, time_scale)
        self.inbox: queue.Queue = queue.Queue()
        self.stopped = False
        self.started = False
        self.speaking_until = 0.0
        self.listen_since = 0.0
        self.reprompted = False
        self.closing_at = 0.0
        self.close_state = ""
        self.errors = 0
        self.sent: list[dict] = []
        threading.Thread(target=self._loop, name=f"relay-{call.id}", daemon=True).start()

    # --- inputs -----------------------------------------------------------------------
    def feed(self, msg: dict) -> None:
        if isinstance(msg, dict):
            self.inbox.put(("msg", msg))

    def transport_closed(self) -> None:
        self.inbox.put(("closed", None))

    def end_by_game(self) -> None:
        self._send({"type": "end", "handoffData": json.dumps({"phone_call_id": self.call.id, "reason": "canceled"})})
        self.stop()

    def stop(self) -> None:
        self.stopped = True
        self.inbox.put(("stop", None))

    # --- loop -------------------------------------------------------------------------
    def _loop(self) -> None:
        while not self.stopped:
            try:
                kind, msg = self.inbox.get(timeout=0.1)
            except queue.Empty:
                kind, msg = "tick", None
            try:
                if kind == "msg":
                    self._on_message(msg)
                elif kind == "closed":
                    self.service._line_closed(self.call, "the line went dead" if not self.call.answers else "hung up")
                    return
                elif kind == "stop":
                    return
                self._tick()
            except Exception as e:  # noqa: BLE001 - a bad message must not leave the call hanging
                log.exception("phone: relay session error")
                self._fail(f"internal error ({type(e).__name__})")
                return

    def _now(self) -> float:
        return time.monotonic()

    def _send(self, msg: dict) -> None:
        self.sent.append(msg)
        try:
            self.transport.send(msg)
        except Exception as e:  # noqa: BLE001
            log.warning("phone: send failed: %s", scrub(e))

    def _fail(self, why: str) -> None:
        self._send({"type": "end", "handoffData": json.dumps({"phone_call_id": self.call.id, "reason": "failed"})})
        self.service._finish(self.call, "failed", why)
        try:
            self.transport.close()
        except Exception:  # noqa: BLE001
            pass

    def _on_message(self, msg: dict) -> None:
        t = str(msg.get("type", ""))
        if t == "setup":
            self._on_setup(msg)
        elif not self.started:
            return  # nothing is accepted before a valid setup
        elif t == "prompt":
            self._on_prompt(msg)
        elif t == "interrupt":
            log.info("phone: the listener spoke over the caller")
        elif t == "dtmf":
            log.info("phone: key pressed")
        elif t == "error":
            self.errors += 1
            desc = scrub(msg.get("description", ""))[:160]
            log.warning("phone: ConversationRelay error: %s", desc)
            self.service._push(self.call, notice=f"line error: {desc}")

    def _on_setup(self, msg: dict) -> None:
        if self.started:
            return
        params = msg.get("customParameters") if isinstance(msg.get("customParameters"), dict) else {}
        token_ok = hmac.compare_digest(str(params.get("token", "")), self.call.token)
        sid_ok = not self.call.call_sid or str(msg.get("callSid", "")) == self.call.call_sid
        if not (token_ok and sid_ok):
            log.warning("phone: setup did not match the call; closing")
            self._fail("an unexpected connection was refused")
            return
        self.started = True
        if self.call.state in ("dialing", "ringing"):
            self.service._event(self.call, "answered", "picked up")
        if not self.call.opening_ready.wait(25.0) or self.call.opening is None:
            self._fail(f"the caller could not be connected ({self.call.opening_error or 'no opening line'})")
            return
        if not self._speak(self.call.opening):
            self._voice_failed()

    def _on_prompt(self, msg: dict) -> None:
        if msg.get("last") is False or self.closing_at:
            return
        text = re.sub(r"\s+", " ", str(msg.get("voicePrompt", ""))).strip()[:1500]
        if not text or not self.call.director_call_id:
            return
        if not self.call.answers and VOICEMAIL.search(text):
            log.info("phone: voicemail or call screening answered; hanging up")
            self.service._push(self.call, player_text=text)
            self._send({"type": "end", "handoffData": json.dumps({"phone_call_id": self.call.id,
                                                                  "reason": "voicemail"})})
            self.service._finish(self.call, "no_answer", "voicemail or call screening answered instead "
                                                          "(save the calling number as a contact)")
            try:
                self.transport.close()
            except Exception:  # noqa: BLE001
                pass
            return
        if self._now() < self.speaking_until and len(text.split()) <= 3:
            log.info("phone: short words over the caller ignored")
            return
        if GREETING.match(text):
            # "Hello?" on picking up: ask again (once), do not file it as the place.
            self.service._push(self.call, player_text=text)
            if not self.reprompted:
                self.reprompted = True
                self._extra_line("silence")
            return
        self.call.answers.append(text)
        self.service._event(self.call, "listening", "the listener spoke", player_text=text)
        self.service.post_player_said(self.call, text)
        try:
            r = self.director.call_reply(self.call.director_call_id, text)
        except ValueError as e:
            self._fail(f"the call was lost ({scrub(e)})")
            return
        if not self._speak(r["line"]):
            self._voice_failed()
            return
        if r.get("done"):
            self._close_after_speaking("completed")

    def _voice_failed(self) -> None:
        if self.call.answers:
            # The description is already in: keep it, end politely without a voice.
            self._close_after_speaking("completed", now=True)
        else:
            self._fail("the caller's voice is unavailable (Gemini TTS did not answer)")

    def _close_after_speaking(self, state: str, now: bool = False) -> None:
        self.close_state = state
        self.closing_at = self._now() if now else self.speaking_until + 0.8 * self.scale

    def _tick(self) -> None:
        if not self.started or self.call.state in TERMINAL:
            return
        now = self._now()
        if self.closing_at:
            if now >= self.closing_at:
                result = {"phone_call_id": self.call.id, "reason": self.close_state}
                self._send({"type": "end", "handoffData": json.dumps(result)})
                if self.close_state == "completed" and self.call.answers:
                    self.service._finish(self.call, "completed", "the caller hung up")
                else:
                    self.service._finish(self.call, "failed", "no description was given")
                try:
                    self.transport.close()
                except Exception:  # noqa: BLE001
                    pass
                self.stopped = True
            return
        if self.call.state == "speaking" and now >= self.speaking_until:
            self.listen_since = now
            self.service._event(self.call, "listening", "waiting for the listener")
        # The hard limit is Twilio's time_limit; this closes the call in character first.
        if self.call.answered_at and now - self.call.answered_at > (self.settings.max_call_seconds - 15) * self.scale:
            self._extra_line("closing" if self.call.answers else "goodbye")
            return
        if self.call.state != "listening":
            return
        idle = now - self.listen_since
        if idle > self.settings.silence_close * self.scale:
            self._extra_line("closing" if self.call.answers else "goodbye")
        elif idle > self.settings.silence_reprompt * self.scale and not self.reprompted:
            self.reprompted = True
            self._extra_line("silence")

    def _extra_line(self, stage: str) -> None:
        try:
            r = self.director.call_line(self.call.director_call_id, stage)
        except ValueError as e:
            self._fail(f"the call was lost ({scrub(e)})")
            return
        if not self._speak(r["line"]):
            self._voice_failed()
            return
        if stage != "silence":
            self._close_after_speaking("completed" if stage == "closing" else "failed")

    # --- speaking -----------------------------------------------------------------------
    def _speak(self, utt: dict) -> bool:
        text = str(utt.get("text", ""))
        # The opening is not cut off by a "hello?" on picking up; later lines can be.
        interruptible = utt.get("phone_stage") != "opening"
        plain = strip_tags(text).strip() or "..."
        self.call.lines.append(plain)
        self.service._event(self.call, "speaking", "the caller is speaking",
                            line={"name": utt.get("name", ""), "color": utt.get("color", ""), "text": plain,
                                  "stage": utt.get("phone_stage", "")})
        mode = self.service.tts_mode()
        duration = 0.0
        if mode == "gemini":
            pcm = self._gemini_audio(utt)
            if pcm:
                url = self.service.register_audio(self.call, phone_wav(pcm, self.settings.level_db))
                self._send({"type": "play", "source": url, "interruptible": interruptible, "preemptible": False})
                duration = len(pcm) / 48000.0
            elif self.settings.fallback == "relay":
                mode = "relay"
            else:
                return False
        if mode != "gemini":
            self._send({"type": "text", "token": plain, "last": True, "interruptible": interruptible})
            duration = len(plain) / 14.0 + 0.8
        self.speaking_until = self._now() + duration * self.scale
        return True

    def _gemini_audio(self, utt: dict) -> bytes:
        if self.call.scenario == "tts_fail":
            return b""
        tts = self.director.tts
        persona = self.director.personas.get(utt.get("agent", ""))
        if tts is None or persona is None:
            return b""
        fallback = self.settings.fallback == "relay"
        window = self.settings.tts_deadline if fallback else self.settings.gemini_wait
        if getattr(tts, "fallback", None) is not None or getattr(tts.provider, "name", "") == "breeze":
            window = max(window, 30.0)  # a local voice may be slower than Gemini; the line hiss covers it
        deadline = self._now() + window * min(1.0, self.scale * 4)
        job = tts.get(utt["id"]) or tts.submit(utt, persona, reserved=True)
        hissed = retried = False
        while True:
            job = tts.wait(job.utt_id, 0.6 if not hissed else 0.25) or job
            if job.status == "ready":
                return job.pcm()
            if self._now() >= deadline:
                return b""
            if job.status in ("none", "error"):
                if retried:
                    return b""
                retried = True
                job = tts.submit(utt, persona, reserved=True)
            if not hissed:
                hissed = True
                url = self.service.register_audio(self.call, self.service.hiss)
                self._send({"type": "play", "source": url, "loop": 4, "preemptible": True, "interruptible": True})


# --- Providers --------------------------------------------------------------------------

def make_provider(settings: PhoneSettings):
    if settings.provider == "twilio":
        return TwilioProvider(settings)
    if settings.provider == "sim":
        return SimProvider(settings)
    if settings.provider == "bluetooth":
        from phone_bluetooth import BluetoothProvider
        return BluetoothProvider(settings)
    return None


class TwilioProvider:
    """Twilio Programmable Voice (REST: calls.create / calls(sid).update) with
    ConversationRelay TwiML, through the official twilio SDK."""

    name = "twilio"
    SID_RE = re.compile(r"^AC[0-9a-fA-F]{32}$")

    def __init__(self, settings: PhoneSettings, client=None):
        self.settings = settings
        self._client = client

    def ready(self) -> tuple[bool, str]:
        s = self.settings
        try:
            import twilio  # noqa: F401  # type: ignore
        except ImportError:
            return False, "the twilio SDK is not installed (see tools/voice_director/requirements-phone.txt)"
        if not self.SID_RE.match(s.account_sid):
            return False, "TWILIO_ACCOUNT_SID is missing or malformed (it starts with AC)"
        if not s.auth_token:
            return False, "TWILIO_AUTH_TOKEN is not set"
        if not E164.match(s.from_number):
            return False, "TWILIO_FROM_NUMBER must be your Twilio number in +E.164 format"
        if not s.public_url.startswith("https://"):
            return False, "PHONE_PUBLIC_URL must be the https:// address of your tunnel to the phone gateway"
        return True, "twilio"

    def client(self):
        if self._client is None:
            from twilio.rest import Client  # type: ignore
            self._client = Client(self.settings.account_sid, self.settings.auth_token)
        return self._client

    def validator(self):
        from twilio.request_validator import RequestValidator  # type: ignore
        return RequestValidator(self.settings.auth_token)

    @property
    def base(self) -> str:
        return self.settings.public_url.rstrip("/")

    @property
    def ws_base(self) -> str:
        return "wss://" + self.base.split("://", 1)[1]

    def status_url(self, call: PhoneCall) -> str:
        return f"{self.base}/twilio/status/{call.token}"

    def action_url(self, call: PhoneCall) -> str:
        return f"{self.base}/twilio/action/{call.token}"

    def relay_url(self, call: PhoneCall) -> str:
        return f"{self.ws_base}/twilio/relay/{call.token}"

    def audio_url(self, call: PhoneCall, aid: str) -> str:
        return f"{self.base}/twilio/audio/{call.token}/{aid}.wav"

    def twiml(self, call: PhoneCall, persona=None) -> str:
        from twilio.twiml.voice_response import Connect, VoiceResponse  # type: ignore
        s = self.settings
        tel = (persona.tts.get("telephone") if persona is not None else None) or {}
        response = VoiceResponse()
        connect = Connect(action=self.action_url(call))
        attrs = {"url": self.relay_url(call), "language": tel.get("language") or s.language,
                 "transcription_provider": s.transcription_provider, "interruptible": "any"}
        if s.speech_model:
            attrs["speech_model"] = s.speech_model
        # The relay's own voice speaks only `text` messages (the fallback); the
        # caller's normal lines are Gemini audio sent as `play`.
        if tel.get("provider") and tel.get("voice"):
            attrs["tts_provider"] = tel["provider"]
            attrs["voice"] = tel["voice"]
        relay = connect.conversation_relay(**attrs)
        relay.parameter(name="token", value=call.token)
        relay.parameter(name="phone_call_id", value=call.id)
        response.append(connect)
        return str(response)

    def dial(self, service: PhoneService, call: PhoneCall) -> str:
        s = self.settings
        created = self.client().calls.create(
            to=call.number, from_=s.from_number,
            twiml=self.twiml(call, service.director.personas.get(call.agent)),
            status_callback=self.status_url(call),
            status_callback_event=["initiated", "ringing", "answered", "completed"],
            status_callback_method="POST",
            timeout=s.ring_timeout, time_limit=s.max_call_seconds)
        return str(created.sid)

    def hangup(self, call: PhoneCall, before_answer: bool) -> None:
        if not call.call_sid:
            return
        calls = self.client().calls(call.call_sid)
        try:
            calls.update(status="canceled" if before_answer else "completed")
        except Exception:  # noqa: BLE001 - "canceled" only works while queued/ringing
            calls.update(status="completed")

    def say(self, call, text) -> bool:
        return False


class SimTransport:
    """The simulated Twilio side of a ConversationRelay WebSocket."""

    def __init__(self, provider: "SimProvider", call: PhoneCall):
        self.provider = provider
        self.call = call
        self.received: list[dict] = []
        self.audio_bytes = 0
        self.closed = False
        self.cond = threading.Condition()

    def send(self, msg: dict) -> None:
        json.dumps(msg)  # what goes over a real socket must serialise
        with self.cond:
            if msg.get("type") == "play":
                # Fetch the audio like Twilio would, through the same one-time URL.
                aid = str(msg.get("source", "")).rsplit("/", 1)[-1].removesuffix(".wav")
                data = self.provider.service.take_audio(self.call.token, aid) if self.provider.service else None
                msg = {**msg, "_fetched": len(data or b"")}
                self.audio_bytes += len(data or b"")
            self.received.append(msg)
            self.cond.notify_all()

    def close(self, code: int = 1000) -> None:
        with self.cond:
            self.closed = True
            self.cond.notify_all()

    def wait_for(self, pred, timeout: float) -> bool:
        deadline = time.monotonic() + timeout
        with self.cond:
            while not pred():
                left = deadline - time.monotonic()
                if left <= 0:
                    return False
                self.cond.wait(left)
            return True


class SimProvider:
    """No network, no credentials: plays Twilio's part locally. It "dials",
    rings, answers, opens a ConversationRelay session and speaks the protocol
    (setup / prompt / error / close). The player's words come from the game
    (sim_say) or PHONE_SIM_ANSWER. Scenarios: ok, no_answer, busy,
    drop_mid_call, ws_error, tts_fail."""

    name = "sim"

    def __init__(self, settings: PhoneSettings):
        self.settings = settings
        self.service: PhoneService | None = None
        self.transports: dict[str, SimTransport] = {}

    def ready(self) -> tuple[bool, str]:
        return True, "simulated telephone (no real calls)"

    def audio_url(self, call: PhoneCall, aid: str) -> str:
        return f"sim://twilio/audio/{call.token}/{aid}.wav"

    def dial(self, service: PhoneService, call: PhoneCall) -> str:
        self.service = service
        sid = "SIM" + uuid.uuid4().hex[:29]
        call.call_sid = sid
        threading.Thread(target=self._run, args=(service, call, sid), name=f"sim-{call.id}", daemon=True).start()
        return sid

    def _sleep(self, seconds: float) -> None:
        time.sleep(seconds * self.settings.sim_time_scale)

    def _run(self, service: PhoneService, call: PhoneCall, sid: str) -> None:
        self._sleep(0.4)
        if call.state in TERMINAL:
            return
        service.on_status(call.token, {"CallStatus": "ringing", "CallSid": sid})
        self._sleep(1.6)
        if call.state in TERMINAL:
            return
        if call.scenario == "no_answer":
            service.on_status(call.token, {"CallStatus": "no-answer", "CallSid": sid})
            return
        if call.scenario == "busy":
            service.on_status(call.token, {"CallStatus": "busy", "CallSid": sid})
            return
        service.on_status(call.token, {"CallStatus": "in-progress", "CallSid": sid})
        transport = SimTransport(self, call)
        self.transports[call.id] = transport
        session = service.open_session(call.token, transport, time_scale=self.settings.sim_time_scale)
        if session is None:
            return
        session.feed({"type": "setup", "sessionId": "VX" + uuid.uuid4().hex[:30], "callSid": sid,
                      "direction": "outbound-api", "from": "(sim)", "to": "(sim)",
                      "customParameters": {"token": call.token, "phone_call_id": call.id}})
        def first_line() -> bool:
            return any(m.get("type") == "text" or (m.get("type") == "play" and not m.get("preemptible"))
                       for m in transport.received)
        if call.scenario in ("drop_mid_call", "ws_error"):
            transport.wait_for(first_line, 30)
            if call.scenario == "ws_error":
                session.feed({"type": "error", "description": "simulated ConversationRelay error"})
                self._sleep(0.3)
            session.transport_closed()
            service.on_status(call.token, {"CallStatus": "completed", "CallSid": sid})
            return
        if self.settings.sim_answer:
            if transport.wait_for(first_line, 30):
                self._sleep(0.5)
                self.say(call, self.settings.sim_answer)
        # Twilio closes the socket after an `end`, then reports the call completed.
        transport.wait_for(lambda: transport.closed or call.state in TERMINAL
                           or any(m.get("type") == "end" for m in transport.received),
                           self.settings.max_call_seconds + 30)
        if call.state not in TERMINAL:
            session.transport_closed()
        service.on_action(call.token, {"SessionStatus": "ended", "CallSid": sid})
        service.on_status(call.token, {"CallStatus": "completed", "CallSid": sid})

    def say(self, call: PhoneCall, text: str) -> bool:
        transport = self.transports.get(call.id)
        if transport is None or call.relay is None or call.state in TERMINAL:
            return False
        call.relay.feed({"type": "prompt", "voicePrompt": text, "lang": self.settings.language, "last": True})
        return True

    def hangup(self, call: PhoneCall, before_answer: bool) -> None:
        t = self.transports.get(call.id)
        if t is not None:
            t.close()
