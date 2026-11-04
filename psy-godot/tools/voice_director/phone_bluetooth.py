"""Real calls through a phone paired with this computer over Bluetooth.

The computer acts as a hands-free unit (Bluetooth HFP, like a car kit). The
paired phone, e.g. a spare iPhone with its own number, places the call on its
own line. No call service, account or public tunnel is involved.

    control  PipeWire's Bluetooth telephony service on the user session bus,
             through busctl (systemd; no Python D-Bus package is needed):
               org.pipewire.Telephony  /org/pipewire/Telephony/agN
               AudioGateway1.Dial(s)          call objects .../agN/callM
               Call1.State                    dialing | alerting | active | held |
                                              incoming | waiting | disconnected
               Call1.Hangup()
             (documented in pipewire spa/plugins/bluez5/README-Telephony.md)
    audio    the phone's HFP nodes in PipeWire:
               pw-play  → the HFP sink   (what the person on the call hears)
               pw-record ← the HFP source (the person on the call)
    speech   a small energy VAD finds each answer; Gemini transcribes it
             (GEMINI_API_KEY, the same key as the voices; no new service)

The conversation is the same RelaySession that Twilio uses. This module plays
the ConversationRelay side locally: it sends setup and prompt messages, and
handles the play and end messages it gets back. Consent, limits, dialogue,
AgentRelay posting and exactly-once results are all PhoneService's.

    python3 phone_bluetooth.py --check     read-only: is a phone connected, which audio nodes
"""

from __future__ import annotations

import array
import io
import json
import logging
import math
import os
import queue
import re
import shutil
import subprocess
import threading
import time
import uuid
import wave

from phone import TERMINAL, PhoneCall, scrub
from tts import wav_bytes

log = logging.getLogger("voice_director.phone.bt")

SERVICE = "org.pipewire.Telephony"
ROOT = "/org/pipewire/Telephony"
AG_IFACE = "org.pipewire.Telephony.AudioGateway1"
CALL_IFACE = "org.pipewire.Telephony.Call1"
DIAL_CHARS = re.compile(r"^[0-9+*#,ABCD]{1,80}$")  # what AudioGateway1.Dial accepts
MIC_RATE = 16000
FRAME = 320  # 20 ms at 16 kHz
TOOLS = ("busctl", "pw-play", "pw-record", "pw-dump")


class BtError(RuntimeError):
    pass


# --- D-Bus: PipeWire Bluetooth telephony ---------------------------------------------------

def _unwrap(v):
    """busctl --json values: a variant is {"type": sig, "data": value}."""
    if isinstance(v, dict):
        if set(v) == {"type", "data"} and isinstance(v["type"], str):
            return _unwrap(v["data"])
        return {k: _unwrap(x) for k, x in v.items()}
    if isinstance(v, list):
        return [_unwrap(x) for x in v]
    return v


class TelephonyBus:
    """org.pipewire.Telephony through `busctl --user --json=short`."""

    def __init__(self, timeout: float = 6.0):
        self.timeout = timeout

    def _busctl(self, *args) -> list:
        try:
            p = subprocess.run(["busctl", "--user", "--json=short", *args], capture_output=True, text=True,
                               timeout=self.timeout)
        except FileNotFoundError:
            raise BtError("busctl is not installed") from None
        except subprocess.TimeoutExpired:
            raise BtError("the Bluetooth telephony service did not answer") from None
        if p.returncode != 0:
            raise BtError(scrub(p.stderr.strip() or f"busctl exited {p.returncode}"))
        out = p.stdout.strip()
        if not out:
            return []
        data = _unwrap(json.loads(out))
        return data if isinstance(data, list) else [data]

    def available(self) -> tuple[bool, str]:
        try:
            self._busctl("call", "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                         "GetNameOwner", "s", SERVICE)
        except BtError:
            return False, ("PipeWire's Bluetooth telephony service (org.pipewire.Telephony) is not running; "
                           "it needs PipeWire 1.4+ with the native HFP backend")
        return True, ""

    def objects(self, path: str = ROOT) -> dict:
        r = self._busctl("call", SERVICE, path, "org.freedesktop.DBus.ObjectManager", "GetManagedObjects")
        return r[0] if r and isinstance(r[0], dict) else {}

    def gateways(self) -> list[tuple[str, dict]]:
        """Connected phones (audio gateways): [(path, properties)]."""
        return sorted((p, ifs.get(AG_IFACE) or {}) for p, ifs in self.objects().items() if AG_IFACE in ifs)

    def calls(self, ag: str) -> dict[str, str]:
        """{call path: State} for the calls on one phone."""
        found: dict[str, str] = {}
        for source in (ROOT, ag):
            try:
                objs = self.objects(source)
            except BtError:
                continue
            for p, ifs in objs.items():
                if CALL_IFACE in ifs and p.startswith(ag + "/"):
                    found[p] = str((ifs[CALL_IFACE] or {}).get("State", ""))
        return found

    def dial(self, ag: str, number: str) -> None:
        if not DIAL_CHARS.match(number):
            raise BtError("the number cannot be dialled")
        self._busctl("call", SERVICE, ag, AG_IFACE, "Dial", "s", number)

    def hangup(self, call_path: str) -> None:
        self._busctl("call", SERVICE, call_path, CALL_IFACE, "Hangup")


# --- Audio: the phone's HFP nodes in PipeWire --------------------------------------------

def _pcm_from_wav(data: bytes) -> tuple[bytes, int]:
    with wave.open(io.BytesIO(data)) as w:
        return w.readframes(w.getnframes()), w.getframerate()


OWN_PROP = "psy.phone"
OWN_PROPS = "{ psy.phone = true }"  # marks the pw-play / pw-record streams this module starts


class PwAudio:
    """Finds the paired phone's call-audio nodes and runs pw-play / pw-record."""

    def __init__(self, device: str = "", sink: str = "", source: str = ""):
        self.device = device.upper()
        self.sink_override = sink
        self.source_override = source

    @staticmethod
    def _dump() -> list:
        try:
            p = subprocess.run(["pw-dump"], capture_output=True, text=True, timeout=6)
            return json.loads(p.stdout or "[]")
        except (OSError, subprocess.TimeoutExpired, ValueError):
            return []

    def candidates(self) -> list[dict]:
        out = []
        for o in self._dump():
            if o.get("type") != "PipeWire:Interface:Node":
                continue
            props = (o.get("info") or {}).get("props") or {}
            name = str(props.get("node.name", ""))
            if props.get("device.api") != "bluez5" and not name.startswith("bluez_"):
                continue
            addr = str(props.get("api.bluez5.address", "")).upper()
            if self.device and addr and addr != self.device:
                continue
            profile = str(props.get("api.bluez5.profile", ""))
            cls = str(props.get("media.class", ""))
            if "Audio" not in cls:
                continue  # MIDI and video nodes
            out.append({"name": name, "class": cls, "profile": profile, "address": addr, "id": o.get("id"),
                        "description": str(props.get("node.description", ""))})
        return out

    @staticmethod
    def _score(n: dict) -> int:
        """Call audio, not media: HFP/HSP nodes first, A2DP never."""
        p = (n["profile"] + " " + n["name"]).lower()
        if "a2dp" in p or "bap" in p:
            return -1
        return 2 if any(k in p for k in ("hfp", "hsp", "headset", "gateway", "sco")) else 1

    def find(self) -> tuple[str, str]:
        """(sink, source) node names for the call, or ("", "")."""
        nodes = self.candidates()
        sinks = [n for n in nodes if n["class"] in ("Audio/Sink", "Stream/Input/Audio") and self._score(n) >= 0]
        sources = [n for n in nodes if n["class"] in ("Audio/Source", "Stream/Output/Audio") and self._score(n) >= 0]
        sink = self.sink_override or (max(sinks, key=self._score)["name"] if sinks else "")
        source = self.source_override or (max(sources, key=self._score)["name"] if sources else "")
        return sink, source

    def node_id(self, name: str):
        for n in self.candidates():
            if n["name"] == name:
                return n["id"]
        return None

    def volume(self, name: str) -> str:
        nid = self.node_id(name)
        if nid is None:
            return "?"
        try:
            p = subprocess.run(["wpctl", "get-volume", str(nid)], capture_output=True, text=True, timeout=4)
            return p.stdout.strip() or p.stderr.strip()
        except (OSError, subprocess.TimeoutExpired):
            return "?"

    def set_volume(self, name: str, level: float) -> None:
        nid = self.node_id(name)
        if nid is not None:
            try:
                subprocess.run(["wpctl", "set-volume", str(nid), f"{level:.2f}"], capture_output=True, timeout=4)
            except (OSError, subprocess.TimeoutExpired):
                pass

    def isolate(self, sink: str, source: str) -> list[str]:
        """Cut every link into the call except ours, and every link out of it
        except ours. In the hands-free role the phone's call nodes are
        streams, so WirePlumber connects them to this computer's default
        microphone and speakers like a car kit: the room would go down the
        line under the caller's voice, and the far end would come back out
        of the speakers into that microphone. Returns what was cut."""
        objs = self._dump()
        props = {o.get("id"): ((o.get("info") or {}).get("props") or {})
                 for o in objs if o.get("type") == "PipeWire:Interface:Node"}
        ids = {str(p.get("node.name", "")): i for i, p in props.items()}
        sink_id, source_id = ids.get(sink), ids.get(source)
        cut = []
        for o in objs:
            if o.get("type") != "PipeWire:Interface:Link":
                continue
            info = o.get("info") or {}
            out, inn = info.get("output-node-id"), info.get("input-node-id")
            if sink_id is not None and inn == sink_id:
                other = out
            elif source_id is not None and out == source_id:
                other = inn
            else:
                continue
            p = props.get(other, {})
            if str(p.get(OWN_PROP, "")).lower() in ("true", "1"):
                continue
            try:
                subprocess.run(["pw-link", "-d", str(o.get("id"))], capture_output=True, timeout=4)
            except (OSError, subprocess.TimeoutExpired):
                continue
            cut.append(str(p.get("node.description") or p.get("node.name") or other))
        return cut

    def player(self, node: str) -> "Player":
        return Player(node)

    def recorder(self, node: str, on_frame) -> "Recorder":
        return Recorder(node, on_frame)


class Player:
    """Plays queued clips into the call, one at a time. A preemptible clip
    (the line hiss while a reply is voiced) stops as soon as speech arrives."""

    def __init__(self, node: str):
        self.node = node
        self.q: queue.Queue = queue.Queue()
        self.proc: subprocess.Popen | None = None
        self.current_preemptible = False
        self.speaking = False
        self.idle_at = time.monotonic()
        self.lock = threading.Lock()
        self.stopped = False
        threading.Thread(target=self._loop, name="bt-play", daemon=True).start()

    def enqueue(self, pcm: bytes, rate: int, loop: int = 1, preemptible: bool = False) -> None:
        if not preemptible:
            self.speaking = True  # muted from now, even before the clip starts
            with self.lock:
                if self.proc is not None and self.current_preemptible:
                    self.proc.kill()
        self.q.put((pcm * max(1, loop), rate, preemptible))

    def busy(self) -> bool:
        return self.speaking or not self.q.empty()

    def drain(self, timeout: float) -> None:
        deadline = time.monotonic() + timeout
        while (self.speaking or not self.q.empty()) and time.monotonic() < deadline:
            time.sleep(0.05)

    def stop(self) -> None:
        self.stopped = True
        self.q.put(None)
        with self.lock:
            if self.proc is not None:
                self.proc.kill()

    def _loop(self) -> None:
        while not self.stopped:
            item = self.q.get()
            if item is None:
                return
            pcm, rate, preemptible = item
            if preemptible and any(not x[2] for x in list(self.q.queue) if x):
                continue  # speech is already waiting behind the hiss
            if not preemptible:
                self.speaking = True
            try:
                with self.lock:
                    self.current_preemptible = preemptible
                    self.proc = subprocess.Popen(
                        ["pw-play", "--raw", "--rate", str(rate), "--channels", "1", "--format", "s16",
                         "--media-role", "Communication", "-P", OWN_PROPS, "--target", self.node, "-"],
                        stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    proc = self.proc
                try:
                    proc.stdin.write(pcm)
                    proc.stdin.close()
                except (BrokenPipeError, OSError):
                    pass
                proc.wait(timeout=len(pcm) / (2 * rate) + 10)
            except (OSError, subprocess.TimeoutExpired) as e:
                log.warning("phone: playback failed: %s", scrub(e))
            finally:
                with self.lock:
                    self.proc = None
                if not any(not x[2] for x in list(self.q.queue) if x):
                    self.speaking = False
                    self.idle_at = time.monotonic()


class Recorder:
    """pw-record from the call's source, 16 kHz mono s16, in 20 ms frames."""

    def __init__(self, node: str, on_frame):
        self.on_frame = on_frame
        self.proc = subprocess.Popen(
            ["pw-record", "--raw", "--rate", str(MIC_RATE), "--channels", "1", "--format", "s16",
             "--media-role", "Communication", "-P", OWN_PROPS, "--target", node, "-"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        threading.Thread(target=self._loop, name="bt-record", daemon=True).start()

    def _loop(self) -> None:
        out = self.proc.stdout
        while True:
            chunk = out.read(FRAME * 2) if out else b""
            if not chunk:
                return
            try:
                self.on_frame(chunk)
            except Exception:  # noqa: BLE001
                log.exception("phone: frame handler failed")

    def stop(self) -> None:
        try:
            self.proc.kill()
        except OSError:
            pass


# --- Finding answers in the call audio ---------------------------------------------------

class Vad:
    """Energy endpointing for one speaker on a phone line: an answer starts
    with ~60 ms of speech and ends after `end_silence` s of quiet. The
    threshold adapts to the line's noise floor."""

    def __init__(self, threshold_db: float = -42.0, end_silence: float = 1.3, min_speech: float = 0.35,
                 max_utterance: float = 30.0, rate: int = MIC_RATE):
        self.threshold_db = threshold_db
        self.end_frames = int(end_silence * rate / FRAME)
        self.min_frames = int(min_speech * rate / FRAME)
        self.max_frames = int(max_utterance * rate / FRAME)
        self.preroll = int(0.3 * rate / FRAME)
        self.floor_db = -70.0
        self.reset()

    def reset(self) -> None:
        self.buf: list[bytes] = []
        self.history: list[bytes] = []
        self.in_speech = False
        self.run = 0
        self.quiet = 0
        self.voiced = 0

    @staticmethod
    def level_db(frame: bytes) -> float:
        a = array.array("h")
        a.frombytes(frame[: len(frame) // 2 * 2])
        if not a:
            return -120.0
        rms = math.sqrt(sum(x * x for x in a) / len(a))
        return 20 * math.log10(max(rms, 1.0) / 32768.0)

    def feed(self, frame: bytes) -> bytes | None:
        """Returns a finished answer (16 kHz s16 PCM) or None."""
        db = self.level_db(frame)
        if not self.in_speech:
            # The floor follows quiet quickly and noise slowly.
            self.floor_db += (db - self.floor_db) * (0.2 if db < self.floor_db else 0.01)
        speech = db > max(self.threshold_db, self.floor_db + 12.0)
        if not self.in_speech:
            self.history = (self.history + [frame])[-self.preroll:]
            self.run = self.run + 1 if speech else 0
            if self.run >= 3:
                self.in_speech = True
                self.buf = list(self.history)
                self.voiced = self.run
                self.quiet = 0
            return None
        self.buf.append(frame)
        if speech:
            self.voiced += 1
            self.quiet = 0
        else:
            self.quiet += 1
        if self.quiet >= self.end_frames or len(self.buf) >= self.max_frames:
            pcm, voiced = b"".join(self.buf), self.voiced
            self.reset()
            return pcm if voiced >= self.min_frames else None
        return None


class GeminiTranscriber:
    """Speech to text with Gemini (google-genai SDK, generate_content with an
    audio part), reusing the voices' Gemini client and key."""

    PROMPT = ("Transcribe the speech in this telephone audio exactly as spoken, in the language spoken. "
              "Reply with only the words, no labels, quotes or descriptions. "
              "If there is no intelligible speech, reply with an empty message.")
    NON_SPEECH = re.compile(r"^[\[(<].*[\])>]$|^(no (intelligible )?speech|silence|inaudible)\.?$", re.IGNORECASE)

    def __init__(self, director, model: str, api_key: str = ""):
        self.director = director
        self.model = model
        self.api_key = api_key
        self._client = None

    def _voices_client(self):
        prov = getattr(getattr(self.director, "tts", None), "provider", None)
        return prov if prov is not None and getattr(prov, "name", "") == "gemini" and hasattr(prov, "client") else None

    def ready(self) -> tuple[bool, str]:
        prov = self._voices_client()
        if prov is not None:
            return prov.ready()
        # The voices are not Gemini (e.g. local Breeze TTS): transcription still uses the Gemini key.
        if not self.api_key:
            return False, "speech recognition uses Gemini: set GEMINI_API_KEY"
        try:
            import google.genai  # noqa: F401  # type: ignore
        except ImportError:
            return False, "google-genai is not installed (requirements-tts.txt)"
        return True, ""

    def client(self):
        prov = self._voices_client()
        if prov is not None:
            return prov.client()
        if self._client is None:
            from google import genai  # type: ignore
            self._client = genai.Client(api_key=self.api_key)
        return self._client

    def transcribe(self, pcm16k: bytes) -> str:
        from google.genai import types  # type: ignore
        client = self.client()
        r = client.models.generate_content(
            model=self.model,
            contents=[types.Part.from_bytes(data=wav_bytes(pcm16k, MIC_RATE), mime_type="audio/wav"), self.PROMPT])
        text = re.sub(r"\s+", " ", str(getattr(r, "text", "") or "")).strip().strip('"')
        return "" if self.NON_SPEECH.match(text) else text


# --- The call ----------------------------------------------------------------------------

class BtTransport:
    """The local ConversationRelay peer for one Bluetooth call."""

    def __init__(self, provider: "BluetoothProvider", call: PhoneCall, player: Player):
        self.provider = provider
        self.call = call
        self.player = player
        self.ended = threading.Event()
        self.closed = False

    def send(self, msg: dict) -> None:
        t = msg.get("type")
        if t == "play":
            aid = str(msg.get("source", "")).rsplit("/", 1)[-1].removesuffix(".wav")
            service = self.provider.service
            data = service.take_audio(self.call.token, aid) if service else None
            if data:
                pcm, rate = _pcm_from_wav(data)
                self.player.enqueue(pcm, rate, int(msg.get("loop", 1) or 1), bool(msg.get("preemptible")))
        elif t == "text":
            log.warning("phone: a text line cannot be spoken over Bluetooth (PHONE_TTS must be gemini)")
        elif t == "end":
            self.ended.set()

    def close(self, code: int = 1000) -> None:
        self.closed = True
        self.ended.set()


class BtLine:
    def __init__(self, ag: str, sid: str):
        self.ag = ag
        self.sid = sid
        self.path = ""
        self.cancel = False
        self.transport: BtTransport | None = None
        self.player: Player | None = None
        self.recorder: Recorder | None = None
        self.vad: Vad | None = None
        self.sink = ""
        self.source = ""
        self.isolated_at = 0.0
        self.stt_q: queue.Queue = queue.Queue()

    def stop_audio(self) -> None:
        if self.recorder is not None:
            self.recorder.stop()
        if self.player is not None:
            self.player.stop()
        self.stt_q.put(None)


class BluetoothProvider:
    """Places the call on a phone paired over Bluetooth (see module doc)."""

    name = "bluetooth"
    POLL = 0.3

    def __init__(self, settings, bus=None, audio=None, transcriber=None):
        self.settings = settings
        if settings.fallback == "relay":
            log.warning("phone: PHONE_TTS_FALLBACK=relay has no relay voice over Bluetooth; using none")
            settings.fallback = "none"
        self.bus = bus or TelephonyBus()
        self.audio = audio or PwAudio(settings.bt_device, settings.bt_sink, settings.bt_source)
        self.transcriber = transcriber
        self.service = None
        self.lines: dict[str, BtLine] = {}
        self._ready_cache = (0.0, (False, ""))

    # --- readiness -------------------------------------------------------------------
    def ready(self) -> tuple[bool, str]:
        now = time.monotonic()
        if now - self._ready_cache[0] < 3.0:
            return self._ready_cache[1]
        r = self._ready()
        self._ready_cache = (now, r)
        return r

    def _ready(self) -> tuple[bool, str]:
        if self.settings.tts != "gemini":
            return False, "Bluetooth calls speak with Gemini: set PHONE_TTS=gemini"
        if isinstance(self.bus, TelephonyBus):
            missing = [t for t in TOOLS if shutil.which(t) is None]
            if missing:
                return False, f"missing tools: {', '.join(missing)} (PipeWire and systemd provide them)"
        ok, why = self.bus.available()
        if not ok:
            return False, why
        if self.transcriber is not None:
            ok, why = self.transcriber.ready()
            if not ok:
                return False, why
        try:
            gws = self.bus.gateways()
        except BtError as e:
            return False, f"Bluetooth telephony error: {e}"
        if not gws:
            return False, ("no phone is connected over Bluetooth as a hands-free device: "
                           "pair and connect the calling phone (bluetoothctl connect <MAC>)")
        return True, "bluetooth"

    def attach(self, service) -> None:
        """Called by PhoneService: speech recognition reuses the director's Gemini client."""
        self.service = service
        if self.transcriber is None:
            self.transcriber = GeminiTranscriber(service.director, self.settings.stt_model,
                                                 os.environ.get("GEMINI_API_KEY") or os.environ.get("GOOGLE_API_KEY", ""))

    def audio_url(self, call: PhoneCall, aid: str) -> str:
        return f"local://phone/audio/{call.token}/{aid}.wav"

    # --- dialling ----------------------------------------------------------------------
    def dial(self, service, call: PhoneCall) -> str:
        self.attach(service)
        gws = self.bus.gateways()
        if not gws:
            raise BtError("no phone is connected over Bluetooth")
        ag = gws[0][0]
        before = set(self.bus.calls(ag))
        if before:
            raise BtError("the calling phone is already on a call")
        line = BtLine(ag, "BT" + uuid.uuid4().hex[:30])
        self.lines[call.id] = line
        call.call_sid = line.sid
        self.bus.dial(ag, call.number)
        threading.Thread(target=self._run, args=(call, line), name=f"bt-{call.id}", daemon=True).start()
        return line.sid

    def _status(self, call: PhoneCall, line: BtLine, status: str) -> None:
        self.service.on_status(call.token, {"CallStatus": status, "CallSid": line.sid})

    def _hangup(self, line: BtLine) -> None:
        if line.path:
            try:
                self.bus.hangup(line.path)
            except BtError as e:
                log.warning("phone: hang-up failed: %s", e)

    def _run(self, call: PhoneCall, line: BtLine) -> None:
        s = self.settings
        started = time.monotonic()
        answered_at = 0.0
        ringing = False
        hung_up_at = 0.0
        errors = 0
        try:
            while True:
                time.sleep(self.POLL)
                now = time.monotonic()
                try:
                    calls = self.bus.calls(line.ag)
                    errors = 0
                except BtError as e:
                    errors += 1
                    if errors >= 8:
                        self._hangup(line)
                        self.service._finish(call, "failed", f"lost the Bluetooth phone ({e})")
                        return
                    continue
                if not line.path:
                    fresh = sorted(calls)
                    if fresh:
                        line.path = fresh[0]
                    elif now - started > 10:
                        self.service._finish(call, "failed", "the paired phone did not start the call")
                        return
                    else:
                        continue
                state = calls.get(line.path, "disconnected")
                if state == "disconnected" and (line.cancel or call.state in TERMINAL):
                    return
                if line.cancel or call.state in TERMINAL:
                    if not hung_up_at:
                        hung_up_at = now
                        self._hangup(line)
                    elif now - hung_up_at > 5:
                        return
                    continue
                if state == "disconnected":
                    if not answered_at:
                        # Busy, declined and unreachable look the same from here.
                        self._status(call, line, "no-answer")
                    else:
                        if call.relay is not None:
                            call.relay.transport_closed()
                        time.sleep(0.2)
                        self.service.on_action(call.token, {"SessionStatus": "ended"})
                        self._status(call, line, "completed")
                    return
                if state == "alerting" and not ringing:
                    ringing = True
                    self._status(call, line, "ringing")
                elif state == "active" and not answered_at:
                    answered_at = now
                    self._status(call, line, "in-progress")
                    if not self._open(call, line):
                        hung_up_at = now
                        self._hangup(line)
                        continue
                if not answered_at and now - started > s.ring_timeout:
                    # Hang up before the carrier's voicemail picks up.
                    hung_up_at = now
                    self._hangup(line)
                    self._status(call, line, "no-answer")
                    continue
                if answered_at and line.sink and now - line.isolated_at > 1.5:
                    self._isolate(line)
                if answered_at:
                    t = line.transport
                    over = now - answered_at > s.max_call_seconds
                    if over or (t is not None and t.ended.is_set() and not hung_up_at):
                        if t is not None and line.player is not None and not over:
                            line.player.drain(12.0)
                        hung_up_at = time.monotonic()
                        self._hangup(line)
        except Exception as e:  # noqa: BLE001 - never leave a real call up
            log.exception("phone: Bluetooth call loop failed")
            self._hangup(line)
            self.service._finish(call, "failed", f"internal error ({type(e).__name__})")
        finally:
            line.stop_audio()

    def _open(self, call: PhoneCall, line: BtLine) -> bool:
        """The call is up: find its audio, start listening, start the conversation."""
        sink = source = ""
        deadline = time.monotonic() + 8.0
        while time.monotonic() < deadline:
            sink, source = self.audio.find()
            if sink and source:
                break
            time.sleep(0.4)
        if not (sink and source):
            self.service._finish(call, "failed", "the call's audio did not reach this computer over Bluetooth "
                                                 "(set PHONE_BT_SINK / PHONE_BT_SOURCE, see --check)")
            return False
        log.info("phone: Bluetooth call audio: out=%s (%s) in=%s (%s)", sink, self._volume(sink),
                 source, self._volume(source))
        if self.settings.bt_sink_volume > 0 and hasattr(self.audio, "set_volume"):
            # The path into the phone is what the listener hears: never leave it turned down.
            self.audio.set_volume(sink, self.settings.bt_sink_volume)
            log.info("phone: call audio out set to %s", self._volume(sink))
        line.player = self.audio.player(sink)
        line.transport = BtTransport(self, call, line.player)
        session = self.service.open_session(call.token, line.transport)
        if session is None:
            return False
        line.vad = Vad(self.settings.vad_threshold_db, self.settings.vad_end_silence)
        threading.Thread(target=self._stt_loop, args=(call, line), name=f"bt-stt-{call.id}", daemon=True).start()
        line.recorder = self.audio.recorder(source, lambda f: self._on_frame(line, f))
        line.sink, line.source = sink, source
        self._isolate(line, first=True)
        session.feed({"type": "setup", "sessionId": "BT" + uuid.uuid4().hex[:30], "callSid": line.sid,
                      "direction": "outbound-api", "from": "(bluetooth)", "to": "(bluetooth)",
                      "customParameters": {"token": call.token, "phone_call_id": call.id}})
        return True

    def _isolate(self, line: BtLine, first: bool = False) -> None:
        """Keep only our own audio on the line (see PwAudio.isolate). Re-run
        during the call: WirePlumber may link the nodes again."""
        if not self.settings.bt_isolate or not hasattr(self.audio, "isolate") or not line.sink:
            return
        line.isolated_at = time.monotonic()
        cut = self.audio.isolate(line.sink, line.source)
        if cut:
            log.info("phone: kept this computer's audio off the call: cut %s", ", ".join(cut))
        elif first:
            log.info("phone: call audio is isolated (nothing else linked)")

    def _volume(self, node: str) -> str:
        return self.audio.volume(node) if hasattr(self.audio, "volume") else "?"

    def _on_frame(self, line: BtLine, frame: bytes) -> None:
        vad, player = line.vad, line.player
        if vad is None or player is None:
            return
        if player.speaking or time.monotonic() - player.idle_at < 0.35:
            vad.reset()  # one voice at a time: the caller is not interrupted
            return
        pcm = vad.feed(frame)
        if pcm:
            line.stt_q.put(pcm)

    def _stt_loop(self, call: PhoneCall, line: BtLine) -> None:
        while True:
            pcm = line.stt_q.get()
            if pcm is None or call.state in TERMINAL:
                return
            try:
                text = self.transcriber.transcribe(pcm)
            except Exception as e:  # noqa: BLE001 - one bad answer must not end the call
                log.warning("phone: transcription failed: %s", scrub(e))
                self.service._push(call, notice="could not make out that answer")
                continue
            if text and call.relay is not None and call.state not in TERMINAL:
                call.relay.feed({"type": "prompt", "voicePrompt": text, "lang": self.settings.language,
                                 "last": True})

    def hangup(self, call: PhoneCall, before_answer: bool) -> None:
        line = self.lines.get(call.id)
        if line is None:
            return
        line.cancel = True  # the poll loop hangs up as soon as it knows the call
        self._hangup(line)

    def say(self, call, text) -> bool:
        return False


# --- Read-only check -----------------------------------------------------------------------

def check(device: str = "", sink: str = "", source: str = "") -> int:
    print("Bluetooth telephone check (read-only: nothing is dialled)")
    missing = [t for t in TOOLS if shutil.which(t) is None]
    print(f"  tools: {'ok' if not missing else 'missing ' + ', '.join(missing)}")
    bus = TelephonyBus()
    ok, why = bus.available()
    print(f"  telephony service: {'ok' if ok else why}")
    gws = []
    if ok:
        try:
            gws = bus.gateways()
        except BtError as e:
            print(f"  error: {e}")
    print(f"  connected phones (audio gateways): {len(gws)}")
    for path, props in gws:
        safe = {k: v for k, v in props.items() if isinstance(v, (str, int, bool)) and not re.search(r"\d{6,}", str(v))}
        print(f"    {path} {safe}")
        try:
            print(f"      calls: {len(bus.calls(path))}")
        except BtError as e:
            print(f"      calls: error {e}")
    audio = PwAudio(device, sink, source)
    nodes = audio.candidates()
    print(f"  Bluetooth audio nodes: {len(nodes)}")
    for n in nodes:
        print(f"    {n['class']:<20} {n['name']}  profile={n['profile'] or '-'}  {n['description']}")
    s, r = audio.find()
    print(f"  call audio: out={s or '(none yet; appears during a call)'} in={r or '(none yet)'}")
    return 0 if gws else 1


if __name__ == "__main__":
    import argparse
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("--check", action="store_true", help="show what is connected (read-only)")
    args = a.parse_args()
    raise SystemExit(check(os.environ.get("PHONE_BT_DEVICE", ""), os.environ.get("PHONE_BT_SINK", ""),
                           os.environ.get("PHONE_BT_SOURCE", "")))
