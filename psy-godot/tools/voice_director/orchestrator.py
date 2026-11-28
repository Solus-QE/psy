"""The voice director: independent voice agents talking over a relay.

    game event ──POST /v1/events──▶ Director.submit_event
        └─ relay.post(psy-world, #psy-world)            the game is an agent too
    relay poller ─▶ world event ─▶ every AgentWorker scores its interest
        └─ responders ─▶ Conversation (turn budget, fg/bg) ─▶ scheduler
    scheduler ─▶ turn: dialogue (LLM via memory proxy | mock) ─▶ sanitize
        └─ relay.post(agent, #psy-voices) or relay.dm(agent ─▶ agent)
    relay poller ─▶ utterance ─▶ stream for the game + TTS (eager) + agents observe
        └─ next speaker: whoever was addressed / named, else by relationship

Everything is event-driven: with no events there are no model calls. Limits:
concurrent model calls, requests per minute, calls per session, conversations
(one foreground + one background), turns per conversation, line length.
When a limit is hit or the model fails, the mock generator speaks instead, so
the voices never go silent because of the backend.
"""

from __future__ import annotations

import itertools
import logging
import random
import re
import sys
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path

from dialogue import DialogueError, MockDialogue, TurnRequest
from personas import Persona, sanitize_line, strip_tags
from relay import CH_VOICES, CH_WORLD, WORLD_AGENT, MemoryRelay, RelayBus, RelayError, RelayMessage
from session_log import PersistentMemory, SessionLog

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "memory_proxy"))
from memory_proxy import DailyBudget  # noqa: E402

log = logging.getLogger("voice_director")

REAL_PHONE_LINES = {
    "opening": "Operator. Picture a place and describe it to me. Tell me one thing I'd see there.",
    "follow_up": "I have the place. What's one detail you'd recognize if you saw it again?",
    "closing": "Check what I wrote down. Then find the painting in the bedroom.",
    "silence": "Still there? Tell me what you see in that place.",
    "goodbye": "The line's gone quiet. Pick up the handset in the bedroom if you want to try again.",
}
TYPED_PHONE_OPENING = "What place can you picture?"

KIND_RE = re.compile(r"^[a-z][a-z0-9_]{1,31}$")
IMPORTANCE = {
    "session_started": 0.5, "watch_activated": 1.0, "world_shift": 0.4, "memory_formed": 0.8,
    "memory_entered": 0.9, "memory_left": 0.8, "memory_deteriorating": 0.7, "entity_approach": 0.7,
    "entity_arrived": 1.0, "interaction": 0.3, "idle": 0.25, "player_said": 0.8, "phone_call_ended": 0.6,
    "custom": 0.6, "perception_described": 0.7,
    "city_entered": 0.85, "district_reworked": 0.55, "district_crumbled": 0.75, "city_left": 0.4,
}
DEFAULT_SUMMARY = {
    "session_started": "The listener woke up in the Victorian bedroom.",
    "watch_activated": "The listener wound the old wristwatch. Its hands now run backwards and the voices became audible.",
    "world_shift": "The listener blinked and the world changed.",
    "memory_formed": "A new memory has formed; the landscape painting in the bedroom now leads into it.",
    "memory_entered": "The listener stepped into a memory through the painting.",
    "memory_left": "The memory the listener was in has closed.",
    "memory_deteriorating": "The memory the listener is in is coming apart.",
    "entity_approach": "The tall figure in the field came closer.",
    "entity_arrived": "The figure has reached the listener.",
    "interaction": "The listener touched something.",
    "idle": "The listener has been standing quietly for a while.",
    "player_said": "The listener spoke.",
    "perception_described": "The listener described what they see, and the bedroom now looks that way.",
    "city_entered": "The listener was swallowed by the little city on the desk; its districts are their memories.",
    "district_reworked": "While the listener looked away, one of the city's districts changed.",
    "district_crumbled": "A district the listener stopped looking at crumbled away: they are forgetting that memory.",
    "city_left": "The listener left the city of their memories.",
}


@dataclass
class Limits:
    max_concurrent_llm: int = 2
    max_conversations: int = 2
    max_turns: int = 6
    llm_rpm: int = 20
    llm_session_cap: int = 300
    max_line_chars: int = 200
    max_words: int = 32
    max_responders: int = 2
    player_address_gap: float = 45.0
    agent_cooldown: float = 3.0
    pacing: bool = True
    turn_gap: float = 1.0
    chars_per_second: float = 15.0
    poll_interval: float = 0.3
    # Hosting: one game at a time holds the voices (0 = no lease), and daily
    # ceilings that survive restarts (0 = unlimited).
    lease_seconds: float = 0.0
    llm_daily_cap: int = 0
    tts_daily_chars: int = 0


@dataclass
class Conversation:
    id: str
    topic: dict
    participants: list
    turns_left: int
    background: bool
    importance: float
    address_player: bool = False
    addressed_player: bool = False
    transcript: list = field(default_factory=list)
    last_speaker: str = ""
    preferred_next: str = ""
    pending: bool = False
    next_due: float = 0.0
    ended: bool = False
    end_reason: str = ""
    player_text: str = ""
    turns_taken: int = 0

    def summary(self) -> dict:
        return {"id": self.id, "topic": self.topic.get("kind", ""), "participants": list(self.participants),
                "turns_left": self.turns_left, "background": self.background, "ended": self.ended,
                "end_reason": self.end_reason}


@dataclass
class CallSession:
    id: str
    agent: str
    started: float = field(default_factory=time.monotonic)
    answers: list = field(default_factory=list)
    lines: list = field(default_factory=list)
    done: bool = False
    medium: str = "game"          # "game" (typed in the game) | "telephone" (a real phone, M3B)


class AgentWorker:
    """One voice. Decides for itself whether an event or a line is worth answering."""

    def __init__(self, persona: Persona, relay_name: str):
        self.persona = persona
        self.relay_name = relay_name
        self.cooldown_until = 0.0
        self.lines = 0
        self.persistent = ""
        self.recollections: list = []

    def score(self, kind: str, rng: random.Random, now: float) -> float:
        s = self.persona.interest(kind) * (0.6 + 0.8 * rng.random())
        if now < self.cooldown_until:
            s *= 0.4
        return s

    def is_named_in(self, text: str) -> bool:
        name = self.persona.name.lower().removeprefix("the ").strip()
        return bool(name) and re.search(r"\b" + re.escape(name) + r"\b", text.lower()) is not None


class Director:
    def __init__(self, personas: dict[str, Persona], relay: RelayBus, dialogue, tts=None,
                 limits: Limits | None = None, log_dir: Path | None = None,
                 persistent: PersistentMemory | None = None, seed: int | None = None, mock: MockDialogue | None = None,
                 state_dir: Path | None = None):
        self.personas = personas
        self.relay = relay
        self.primary = dialogue
        self.mock = mock or MockDialogue(seed)
        self.tts = tts
        self.limits = limits or Limits()
        self.log_dir = log_dir
        self.persistent = persistent or PersistentMemory()
        self.rng = random.Random(seed)
        self.workers = {pid: AgentWorker(p, pid.replace("_", "-")) for pid, p in personas.items()}
        self._by_relay = {w.relay_name: pid for pid, w in self.workers.items()}
        self.lock = threading.RLock()
        self.cond = threading.Condition(self.lock)
        self.stream_items: list[dict] = []
        self._seq = itertools.count(1)
        self.seq = 0
        self.conversations: dict[str, Conversation] = {}
        self.silence_until = 0.0
        self.call: CallSession | None = None
        self.session_context: dict = {}
        self.session = SessionLog(log_dir, self._new_session_id())
        self.llm_calls = 0
        self.llm_errors = 0
        self.llm_fail_streak = 0
        self.llm_paused_until = 0.0
        self.llm_last_error = ""
        self._llm_times: list[float] = []
        self.suppressed = 0
        self.last_player_address = -1e9
        self.relay_degraded = ""
        self._relay_fail_streak = 0
        self._posted: dict[str, dict] = {}
        self._pool = ThreadPoolExecutor(max_workers=max(1, self.limits.max_concurrent_llm), thread_name_prefix="turn")
        self._stop = threading.Event()
        self._threads: list[threading.Thread] = []
        self._utt_counter = itertools.count(1)
        self._conv_counter = itertools.count(1)
        self._forgotten_at = 0.0
        self.budget = DailyBudget(Path(state_dir) / "usage.json" if state_dir else None,
                                  {"llm": self.limits.llm_daily_cap, "tts_chars": self.limits.tts_daily_chars})
        if tts is not None and self.limits.tts_daily_chars > 0:
            tts.daily = self.budget
        self._lease_owner: str | None = None
        self._lease_seen = 0.0
        # Milestone 7: the voice councils (council.py), by id.
        self.councils: dict = {}

    # --- Lifecycle --------------------------------------------------------------------
    def _new_session_id(self) -> str:
        return time.strftime("%Y%m%d-%H%M%S") + "-" + uuid.uuid4().hex[:4]

    def setup_relay(self) -> None:
        names = [WORLD_AGENT] + [w.relay_name for w in self.workers.values()]
        try:
            self.relay.setup(names)
        except RelayError as e:
            if isinstance(self.relay, MemoryRelay):
                raise
            self._degrade_relay(f"setup failed: {e}")

    def start(self) -> None:
        self.setup_relay()
        for target, name in ((self._poll_loop, "relay-poll"), (self._schedule_loop, "scheduler")):
            t = threading.Thread(target=target, name=name, daemon=True)
            t.start()
            self._threads.append(t)

    def stop_threads(self) -> None:
        self._stop.set()
        for w in self.workers:
            self.persistent.save(w, self.session)
        self._pool.shutdown(wait=False, cancel_futures=True)

    def now(self) -> float:
        return time.monotonic()

    # --- Relay ------------------------------------------------------------------------
    def _degrade_relay(self, reason: str) -> None:
        log.warning("relay degraded to in-memory bus: %s", reason)
        self.relay_degraded = reason
        self._report_error("relay", f"AgentRelay unavailable, using the in-memory bus ({reason})")
        fallback = MemoryRelay()
        fallback.setup([WORLD_AGENT] + [w.relay_name for w in self.workers.values()])
        self.relay = fallback

    def _relay_send(self, sender: str, text: str, data: dict, channel: str = CH_VOICES, to: str = "") -> None:
        for attempt in range(2):
            try:
                mid = self.relay.dm(sender, to, text, data) if to else self.relay.post(sender, channel, text, data)
                self._relay_fail_streak = 0
                if mid:
                    with self.lock:
                        self._posted[mid] = data
                        if len(self._posted) > 2000:
                            for k in list(self._posted)[:1000]:
                                self._posted.pop(k, None)
                else:
                    # The relay accepted it but gave no id; deliver locally so nothing is lost.
                    self._dispatch(RelayMessage(f"local-{uuid.uuid4().hex[:8]}", sender, text, channel, to, data))
                return
            except RelayError as e:
                self._relay_fail_streak += 1
                if attempt == 0 and not isinstance(self.relay, MemoryRelay):
                    self._degrade_relay(str(e))
                    continue
                self._report_error("relay", str(e))
                return

    def _poll_loop(self) -> None:
        while not self._stop.is_set():
            if self.poll_once() < 0:
                time.sleep(min(5.0, 0.5 * 2 ** self._relay_fail_streak))
                continue
            self._stop.wait(self.limits.poll_interval)

    def poll_once(self) -> int:
        """Pump the relay once. Returns the number of messages, or -1 on error."""
        try:
            msgs = self.relay.poll()
            self._relay_fail_streak = 0
        except RelayError as e:
            self._relay_fail_streak += 1
            if self._relay_fail_streak >= 3 and not isinstance(self.relay, MemoryRelay):
                self._degrade_relay(str(e))
            return -1
        for m in msgs:
            try:
                self._dispatch(m)
            except Exception:  # noqa: BLE001 - one bad message must not stop the bus
                log.exception("dispatch failed")
        return len(msgs)

    def _dispatch(self, m: RelayMessage) -> None:
        data = m.data if m.data.get("kind") else self._posted.get(m.id, {})
        kind = data.get("kind", "")
        if kind == "world_event":
            self._on_world_event(data.get("event", {}))
        elif kind == "utterance":
            self._on_utterance(data.get("utterance", {}), m)
        elif kind in ("contribution", "strike"):
            # The Voice Council: the line is heard like any other, and the game
            # gets the proposal itself as a "council" stream item.
            self._on_utterance(data.get("utterance", {}), m)
            payload = data.get(kind) if isinstance(data.get(kind), dict) else {}
            self._push({"type": "council", "event": kind, "council_id": str(data.get("council_id", "")),
                        kind: payload, "relay_id": m.id, "via": "dm" if m.to else (m.channel or "relay")})
        elif kind == "strike_notice":
            self.session.write("strike_notice", council_id=data.get("council_id", ""), sender=m.sender, to=m.to)
        elif m.sender in self._by_relay and m.text:
            # A line posted to the relay from outside (another tool, a human
            # typing as that agent): the game hears it too.
            pid = self._by_relay[m.sender]
            utt = self._make_utterance(pid, {"text": m.text, "to": "all", "delivery": self.personas[pid].delivery_default,
                                             "source": "relay"}, None, "fg")
            self._on_utterance(utt, m)

    # --- Events -----------------------------------------------------------------------
    def normalize_event(self, ev: dict) -> dict:
        if not isinstance(ev, dict):
            raise ValueError("event must be an object")
        kind = str(ev.get("kind", "")).strip().lower()
        if not KIND_RE.match(kind):
            raise ValueError("event 'kind' must match [a-z][a-z0-9_]{1,31}")
        detail = str(ev.get("detail", "") or "").strip()[:300]
        data = ev.get("data", {})
        if not isinstance(data, dict):
            data = {}
        data = {str(k)[:32]: (v if isinstance(v, (int, float, bool)) else str(v)[:200])
                for k, v in list(data.items())[:16]}
        try:
            importance = float(ev.get("importance", IMPORTANCE.get(kind, 0.5)))
        except (TypeError, ValueError):
            importance = IMPORTANCE.get(kind, 0.5)
        return {"id": f"e{uuid.uuid4().hex[:8]}", "kind": kind, "detail": detail, "data": data,
                "importance": max(0.0, min(1.0, importance)),
                "summary": detail or DEFAULT_SUMMARY.get(kind, kind.replace("_", " ")), "t": time.time()}

    def submit_event(self, ev: dict) -> dict:
        event = self.normalize_event(ev)
        self._relay_send(WORLD_AGENT, event["summary"], {"kind": "world_event", "event": event}, channel=CH_WORLD)
        return event

    def _on_world_event(self, event: dict) -> None:
        if not event.get("kind"):
            return
        self.session.write("event", event=event)
        kind, importance, now = event["kind"], float(event.get("importance", 0.5)), self.now()
        with self.lock:
            if kind == "entity_arrived":
                self._end_all("entity_arrived")
                best = max(self.workers.values(), key=lambda w: w.persona.interest(kind))
                self._open_conversation(event, [best.persona.id], 1, False, importance, address=False)
                self.silence_until = now + 20.0
                return
            if self.call is not None or now < self.silence_until:
                self.suppressed += 1
                return
            scored = sorted(((w.score(kind, self.rng, now), pid) for pid, w in self.workers.items()), reverse=True)
            responders = [pid for s, pid in scored if s >= 0.35][: self.limits.max_responders]
            if not responders and importance >= 0.7:
                responders = [scored[0][1]]
            if not responders:
                return
            background = importance < 0.5
            fg = self._active(background=False)
            bg = self._active(background=True)
            if not background and fg is not None:
                if importance >= fg.importance:
                    self._end(fg, "preempted")
                elif bg is None:
                    background = True
                else:
                    self.suppressed += 1
                    return
            if background:
                bg = self._active(background=True)
                if bg is not None:
                    if importance > bg.importance:
                        self._end(bg, "replaced")
                    else:
                        self.suppressed += 1
                        return
            if self._active_count() >= self.limits.max_conversations:
                self.suppressed += 1
                return
            turns = len(responders) + round(importance * 3) + self.rng.randint(0, 1)
            turns = max(1, min(self.limits.max_turns, turns))
            address = (importance >= 0.7 and now - self.last_player_address > self.limits.player_address_gap) \
                or kind == "player_said" or self.rng.random() < 0.2
            conv = self._open_conversation(event, responders, turns, background, importance, address)
            if kind == "player_said":
                conv.player_text = str(event.get("data", {}).get("text", event.get("detail", "")))[:400]

    # --- Conversations ----------------------------------------------------------------
    def _active(self, background: bool) -> Conversation | None:
        for c in self.conversations.values():
            if not c.ended and c.background == background:
                return c
        return None

    def _active_count(self) -> int:
        return sum(1 for c in self.conversations.values() if not c.ended)

    def _open_conversation(self, topic: dict, participants: list, turns: int, background: bool,
                           importance: float, address: bool) -> Conversation:
        cid = f"c{next(self._conv_counter)}"
        delay = 0.0 if not self.limits.pacing else self.rng.uniform(0.4, 1.4)
        conv = Conversation(cid, topic, list(participants), turns, background, importance, address_player=address,
                            next_due=self.now() + delay)
        self.conversations[cid] = conv
        while len(self.conversations) > 40:
            oldest = next(iter(self.conversations))
            if not self.conversations[oldest].ended:
                break
            self.conversations.pop(oldest)
        self.session.write("conversation_start", conversation=conv.summary())
        self._push({"type": "conversation", "event": "start", **conv.summary()})
        return conv

    def _end(self, conv: Conversation, reason: str) -> None:
        if conv.ended:
            return
        conv.ended = True
        conv.end_reason = reason
        self.session.write("conversation_end", conversation=conv.summary())
        self._push({"type": "conversation", "event": "end", **conv.summary()})

    def _end_all(self, reason: str) -> int:
        n = 0
        for c in list(self.conversations.values()):
            if not c.ended:
                self._end(c, reason)
                n += 1
        return n

    def start_conversation(self, topic: str = "", participants: list | None = None, turns: int | None = None,
                           background: bool = False) -> dict:
        participants = [p for p in (participants or []) if p in self.workers]
        if not participants:
            participants = self.rng.sample(list(self.workers), k=min(2, len(self.workers)))
        event = {"id": f"e{uuid.uuid4().hex[:8]}", "kind": "custom", "detail": topic[:300], "data": {},
                 "importance": 0.6, "summary": topic[:300] or "The voices start talking among themselves."}
        with self.lock:
            existing = self._active(background)
            if existing:
                self._end(existing, "replaced")
            if self._active_count() >= self.limits.max_conversations:
                raise ValueError("too many conversations; stop one first")
            t = max(1, min(self.limits.max_turns, int(turns or 4)))
            conv = self._open_conversation(event, participants, t, background, 0.6, address=False)
            self.silence_until = 0.0
        return conv.summary()

    def address(self, agent: str, prompt: str = "") -> dict:
        if agent not in self.workers:
            raise ValueError(f"unknown agent {agent}")
        event = {"id": f"e{uuid.uuid4().hex[:8]}", "kind": "custom", "detail": prompt[:300], "data": {},
                 "importance": 0.8, "summary": prompt[:300] or "Something about the listener needs saying."}
        with self.lock:
            fg = self._active(False)
            if fg:
                self._end(fg, "preempted")
            conv = self._open_conversation(event, [agent], 1, False, 0.8, address=True)
            self.silence_until = 0.0
        return conv.summary()

    def stop(self, conversation_id: str = "") -> int:
        with self.lock:
            if conversation_id:
                c = self.conversations.get(conversation_id)
                if c and not c.ended:
                    self._end(c, "stopped")
                    return 1
                return 0
            return self._end_all("stopped")

    def silence(self, seconds: float) -> None:
        with self.lock:
            self.silence_until = self.now() + max(0.0, min(600.0, seconds))
            self._end_all("silence")

    # --- Scheduler --------------------------------------------------------------------
    def _schedule_loop(self) -> None:
        while not self._stop.is_set():
            self.tick()
            self._stop.wait(0.1)

    def tick(self) -> int:
        """Start every due turn. Returns how many were started."""
        started = 0
        now = self.now()
        with self.lock:
            for conv in list(self.conversations.values()):
                if conv.ended or conv.pending or conv.next_due > now:
                    continue
                if conv.turns_left <= 0:
                    self._end(conv, "budget")
                    continue
                speaker = self._next_speaker(conv)
                if speaker is None:
                    self._end(conv, "no speaker")
                    continue
                req = self._turn_request(conv, speaker)
                conv.pending = True
                self._pool.submit(self._run_turn, conv, speaker, req)
                started += 1
        return started

    def _next_speaker(self, conv: Conversation) -> str | None:
        if not conv.transcript:
            return conv.participants[0] if conv.participants else None
        last = conv.last_speaker
        if conv.preferred_next and conv.preferred_next != last and conv.preferred_next in self.workers:
            return conv.preferred_next
        last_to = conv.transcript[-1].get("to", "")
        if last_to in self.workers and last_to != last:
            return last_to
        candidates = [p for p in conv.participants if p != last]
        if not candidates:
            candidates = [p for p in self.workers if p != last]
        if not candidates:
            return None
        weights = []
        for p in candidates:
            per = self.personas[p]
            weights.append(0.4 + abs(per.affinity(last)) + 0.5 * per.interest(conv.topic.get("kind", "")))
        return self.rng.choices(candidates, weights=weights, k=1)[0]

    def _turn_request(self, conv: Conversation, speaker: str) -> TurnRequest:
        first = not conv.transcript
        address = conv.address_player and not conv.addressed_player and (
            conv.turns_left == 1 or (first and conv.importance >= 0.9) or len(conv.participants) == 1)
        w = self.workers[speaker]
        return TurnRequest(
            speaker=self.personas[speaker], roster=self.personas, events=self.session.recent_events(8),
            transcript=list(conv.transcript), background=self.session.recent_lines(4, exclude_conversation=conv.id),
            topic=conv.topic, reply_to=conv.last_speaker if not first else "", address_player=address,
            closing=conv.turns_left == 1 and not first, player_text=conv.player_text,
            session_context=self.session_context, persistent=w.persistent, max_words=self.limits.max_words,
            recollections=w.recollections, reference=self._may_reference(w, conv, first))

    # Event kinds on which a voice may let something from an earlier playthrough show.
    REFERENCE_TOPICS = ("session_started", "watch_activated", "memory_formed", "memory_entered", "interaction",
                        "idle", "player_said", "custom")

    def _may_reference(self, w: "AgentWorker", conv: Conversation, first: bool) -> bool:
        """Milestone 5: whether this turn is shown the voice's recollections.
        Rare by design (the stage's reference chance per turn, higher on waking),
        no extra model calls: the recollections only add a few prompt lines."""
        nar = self.session_context.get("narrative") or {}
        if not w.recollections and not nar.get("patterns"):
            return False
        kind = conv.topic.get("kind", "")
        if kind not in self.REFERENCE_TOPICS:
            return False
        chance = float(nar.get("reference_chance", 0.0) or 0.0)
        if kind == "session_started" and first:
            chance = min(1.0, chance * 3.0)
        return self.rng.random() < chance

    def _llm_allowed(self) -> tuple[bool, str]:
        if isinstance(self.primary, MockDialogue):
            return False, "mock"
        now = self.now()
        with self.lock:
            if now < self.llm_paused_until:
                return False, "model paused after errors"
            if self.llm_calls >= self.limits.llm_session_cap:
                return False, "session model-call cap reached"
            self._llm_times = [t for t in self._llm_times if now - t < 60]
            if len(self._llm_times) >= self.limits.llm_rpm:
                return False, "model rate limit"
            if not self.budget.allow("llm"):
                return False, "daily model-call cap reached"
            self._llm_times.append(now)
            self.llm_calls += 1
            return True, ""

    def generate_line(self, req: TurnRequest) -> dict:
        ok, why = self._llm_allowed()
        out = None
        if ok:
            try:
                out = self.primary.generate(req)
                self.llm_fail_streak = 0
            except DialogueError as e:
                with self.lock:
                    self.llm_errors += 1
                    self.llm_fail_streak += 1
                    self.llm_last_error = str(e)[:300]
                    if self.llm_fail_streak >= 3:
                        self.llm_paused_until = self.now() + 60.0
                self._report_error("llm", str(e))
        p = req.speaker
        cap = self.limits.max_line_chars * (2 if req.phone else 1)
        if out is not None:
            out["text"] = sanitize_line(out.get("text", ""), p.allowed_tags(), cap, (p.name,))
            if out["text"].lstrip().startswith("{"):
                out["text"] = ""
        if out is None or not out.get("text"):
            out = self.mock.generate(req)
            out["text"] = sanitize_line(out["text"], p.allowed_tags(), cap, (p.name,)) or "..."
            if not ok and why not in ("mock", ""):
                out["source"] = f"mock ({why})"
        return out

    def _run_turn(self, conv: Conversation, speaker: str, req: TurnRequest) -> None:
        try:
            line = self.generate_line(req)
        except Exception as e:  # noqa: BLE001
            log.exception("turn failed")
            self._report_error("director", f"turn failed: {type(e).__name__}")
            line = {"text": "...", "to": "all", "delivery": "murmur", "end": True, "source": "error"}
        with self.lock:
            conv.pending = False
            if conv.ended:
                return  # stopped while the model was thinking: discard the line
            tier = "flash" if (line["to"] == "player" or (not conv.transcript and not conv.background)) else "lite"
            utt = self._make_utterance(speaker, line, conv, "bg" if conv.background else "fg", tier=tier)
            conv.turns_left -= 1
            conv.turns_taken += 1
            conv.last_speaker = speaker
            conv.preferred_next = ""
            conv.transcript.append({"agent": speaker, "name": utt["name"], "to": utt["to"], "text": utt["subtitle"]})
            if utt["to"] == "player":
                conv.addressed_player = True
                self.last_player_address = self.now()
            for pid, w in self.workers.items():
                if pid != speaker and pid not in conv.participants and w.is_named_in(utt["subtitle"]) \
                        and len(conv.participants) < 3:
                    conv.participants.append(pid)
                    conv.preferred_next = pid
                    conv.turns_left = max(conv.turns_left, 1)
            w = self.workers[speaker]
            w.cooldown_until = self.now() + self.limits.agent_cooldown
            w.lines += 1
            gap = 0.0
            if self.limits.pacing:
                gap = self.limits.turn_gap + len(utt["subtitle"]) / self.limits.chars_per_second * (0.5 if conv.background else 0.8)
            conv.next_due = self.now() + gap
            finished = (line.get("end") and conv.turns_taken >= 2) or conv.turns_left <= 0
            if finished:
                conv.pending = True  # no further turns while the last line is delivered
        # A whisper meant for another voice is an aside: a direct message.
        aside = utt["to"] in self.workers and utt["delivery"] == "whisper"
        self._relay_send(self.workers[speaker].relay_name, utt["subtitle"], {"kind": "utterance", "utterance": utt},
                         to=self.workers[utt["to"]].relay_name if aside else "")
        if finished:
            with self.lock:
                conv.pending = False
                self._end(conv, "finished")

    def _make_utterance(self, speaker: str, line: dict, conv: Conversation | None, priority: str,
                        tier: str = "lite") -> dict:
        p = self.personas[speaker]
        text = line.get("text", "")
        return {
            "id": f"u{next(self._utt_counter)}-{uuid.uuid4().hex[:6]}",
            "agent": speaker, "name": p.name, "color": p.color,
            "text": text, "subtitle": strip_tags(text),
            "to": line.get("to", "all"), "to_name": self.personas[line["to"]].name if line.get("to") in self.personas else line.get("to", "all"),
            "delivery": line.get("delivery", p.delivery_default),
            "conversation_id": conv.id if conv else "", "event_id": conv.topic.get("id", "") if conv else "",
            "topic": conv.topic.get("kind", "") if conv else "",
            "priority": priority, "tier": tier, "source": line.get("source", "?"), "t": time.time(),
        }

    def _on_utterance(self, utt: dict, m: RelayMessage) -> None:
        if not utt.get("id") or utt.get("agent") not in self.personas:
            return
        utt = dict(utt)
        utt["relay_id"] = m.id
        utt["via"] = "dm" if m.to else (m.channel or "relay")
        if self.tts is not None:
            job = self.tts.get(utt["id"]) or self.tts.submit(utt, self.personas[utt["agent"]])
            utt["audio"] = job.status if job.status != "running" else "pending"
            utt["tts_model"] = job.model
        else:
            utt["audio"] = "none"
        self.session.write("utterance", utterance=utt)
        self._push({"type": "utterance", **utt})

    # --- The Voice Council (Milestone 7) ----------------------------------------------
    def convene_council(self, council_id: str, description: str) -> dict:
        import council
        return council.start(self, council_id, description)

    # --- Phone calls ------------------------------------------------------------------
    def _caller(self, agent: str = "") -> str:
        if agent in self.workers:
            return agent
        with_phone = [pid for pid, p in self.personas.items() if p.phone]
        if with_phone:
            return with_phone[0]
        return max(self.personas, key=lambda pid: self.personas[pid].interest("phone_call"))

    def _phone_line(self, call: CallSession, stage: str, player_text: str = "") -> dict:
        if call.medium == "telephone":
            line = {"text": REAL_PHONE_LINES[stage], "delivery": "speak", "source": "phone script"}
        else:
            req = TurnRequest(speaker=self.personas[call.agent], roster=self.personas, events=self.session.recent_events(6),
                              topic={"kind": "phone_call", "summary": "A telephone call to the listener."},
                              phone=stage, player_text=player_text, session_context=self.session_context,
                              persistent=self.workers[call.agent].persistent, max_words=60)
            line = self.generate_line(req)
        line["to"] = "player"
        utt = self._make_utterance(call.agent, line, None, "phone", tier="flash")
        utt["call_id"] = call.id
        utt["phone_stage"] = stage
        utt["medium"] = call.medium
        self._queue_phone_audio(utt, reserved=call.medium == "telephone")
        call.lines.append(utt["subtitle"])
        self._relay_send(self.workers[call.agent].relay_name, utt["subtitle"], {"kind": "utterance", "utterance": utt})
        return utt

    def _queue_phone_audio(self, utt: dict, *, reserved: bool = False) -> None:
        # Start the voice now: the game asks for this line's audio as soon as the
        # call request returns, before the relay has delivered the line.
        if self.tts is not None:
            job = self.tts.submit(utt, self.personas[utt["agent"]], reserved=reserved)
            utt["audio"] = job.status if job.status != "running" else "pending"
            utt["tts_model"] = job.model
        else:
            utt["audio"] = "none"

    def typed_phone_opening(self, agent: str = "") -> dict:
        """Voice the first typed prompt without opening a director call session."""
        speaker = self._caller(agent)
        line = {"text": TYPED_PHONE_OPENING, "to": "player", "delivery": "speak", "source": "phone script"}
        utt = self._make_utterance(speaker, line, None, "phone", tier="flash")
        self._queue_phone_audio(utt)
        return {"line": utt}

    def call_start(self, agent: str = "", medium: str = "game") -> dict:
        with self.lock:
            if self.call is not None and not self.call.done and time.monotonic() - self.call.started < 180:
                raise ValueError("a call is already in progress")
            self._end_all("phone call")
            self.call = CallSession(f"call-{uuid.uuid4().hex[:8]}", self._caller(agent),
                                    medium="telephone" if medium == "telephone" else "game")
            call = self.call
        self.session.write("call_start", call_id=call.id, agent=call.agent, medium=call.medium)
        utt = self._phone_line(call, "opening")
        return {"call_id": call.id, "agent": call.agent, "line": utt}

    def call_reply(self, call_id: str, text: str) -> dict:
        call = self._get_call(call_id)
        text = re.sub(r"\s+", " ", str(text or "")).strip()[:1500]
        if not text:
            raise ValueError("the reply is empty")
        call.answers.append(text)
        self.session.write("call_answer", call_id=call.id, text=text)
        stage = "follow_up" if len(call.answers) == 1 and len(text.split()) < 12 else "closing"
        utt = self._phone_line(call, stage, " / ".join(call.answers))
        if stage == "closing":
            call.done = True
        return {"call_id": call.id, "line": utt, "done": call.done}

    def call_line(self, call_id: str, stage: str) -> dict:
        """An extra caller line outside the question/answer cycle (a real phone
        call: "are you still there?", closing when time runs out, goodbye on a
        dead line). `closing` with answers closes the call normally."""
        if stage not in ("silence", "goodbye", "closing"):
            raise ValueError("unknown call line stage")
        call = self._get_call(call_id)
        utt = self._phone_line(call, stage, " / ".join(call.answers))
        if stage in ("closing", "goodbye"):
            call.done = True
        return {"call_id": call.id, "line": utt, "done": call.done}

    def call_end(self, call_id: str) -> dict:
        call = self._get_call(call_id)
        transcript = "\n".join(call.answers)
        with self.lock:
            self.call = None
        self.session.write("call_end", call_id=call.id, agent=call.agent, answers=call.answers, lines=call.lines)
        if call.answers:
            where = "on their own telephone" if call.medium == "telephone" else "on the telephone"
            self.submit_event({"kind": "phone_call_ended", "detail": f"The listener described a place {where}: "
                               + transcript[:200], "importance": 0.6})
        return {"call_id": call.id, "agent": call.agent, "transcript": transcript, "answers": call.answers}

    def _get_call(self, call_id: str) -> CallSession:
        with self.lock:
            if self.call is None or self.call.id != call_id:
                raise ValueError("no such call in progress")
            return self.call

    # --- Session / stream / status ----------------------------------------------------
    def start_session(self, context: dict | None = None) -> dict:
        ctx = context if isinstance(context, dict) else {}
        clean = {
            "session_count": int(ctx.get("session_count", 0) or 0),
            "known_memories": [str(x)[:120] for x in (ctx.get("known_memories") or [])[:6]],
            "previous_answers": [str(x)[:300] for x in (ctx.get("previous_answers") or [])[:3]],
            "narrative": self.clean_narrative(ctx.get("narrative")),
        }
        forget_before = ctx.get("forget_before")
        erase = isinstance(forget_before, (int, float)) and not isinstance(forget_before, bool) \
            and float(forget_before) > self._forgotten_at
        with self.lock:
            self._end_all("new session")
            if erase:
                # The player erased their history while the director was not
                # reachable: drop what was logged before, and do not carry the
                # previous session into persistent memory.
                self.session.path = None
                self.purge_logs(float(forget_before))
                self._forgotten_at = float(forget_before)
            else:
                for w in self.workers:
                    self.persistent.save(w, self.session)
            self.session = SessionLog(self.log_dir, self._new_session_id())
            self.session_context = clean
            self.silence_until = 0.0
            self.llm_calls = 0
            self.suppressed = 0
            self.last_player_address = -1e9
            per_agent = clean["narrative"].get("per_agent", {})
            for w in self.workers.values():
                w.persistent = self.persistent.load(w.persona.id)
                w.recollections = per_agent.get(w.persona.id, [])
                w.lines = 0
        if self.tts is not None:
            self.tts.reset_session()
        self.session.write("session_start", context=clean)
        return {"session_id": self.session.session_id,
                "agents": [{**p.summary(), "relay_name": self.workers[pid].relay_name} for pid, p in self.personas.items()]}

    def clean_narrative(self, raw) -> dict:
        """Bound and type-check the game's narrative context (Milestone 5). The
        game chooses what each voice remembers; the director only enforces
        limits, so a malformed or oversized context can never bloat a prompt."""
        if not isinstance(raw, dict):
            return {}

        def num(v, lo, hi, default=0.0):
            return min(hi, max(lo, float(v))) if isinstance(v, (int, float)) and not isinstance(v, bool) else default

        def texts(v, n):
            return [str(x).replace("\n", " ")[:160] for x in (v if isinstance(v, list) else [])[:n] if str(x).strip()]

        per_agent = {}
        if isinstance(raw.get("per_agent"), dict):
            for aid, items in raw["per_agent"].items():
                if aid not in self.personas or not isinstance(items, list):
                    continue
                out = []
                for it in items[:4]:
                    if not isinstance(it, dict) or not str(it.get("text", "")).strip():
                        continue
                    vals = it.get("values") if isinstance(it.get("values"), dict) else {}
                    out.append({"id": str(it.get("id", ""))[:64], "text": str(it["text"]).replace("\n", " ")[:160],
                                "slot": str(it.get("slot", ""))[:16],
                                "values": {str(k)[:12]: str(v)[:60] for k, v in list(vals.items())[:4]}})
                per_agent[aid] = out
        return {"stage": int(num(raw.get("stage"), 0, 9)), "stage_name": str(raw.get("stage_name", ""))[:24],
                "awareness": num(raw.get("awareness"), 0.0, 1.0), "reference_chance": num(raw.get("reference_chance"), 0.0, 1.0),
                "shared": texts(raw.get("shared"), 3), "patterns": texts(raw.get("patterns"), 2), "per_agent": per_agent}

    def purge_logs(self, before: float = float("inf")) -> int:
        """Delete session logs (they contain the player's descriptions) written
        before `before` (unix time; default: all), and the persistent store."""
        n = 0
        if self.log_dir:
            for f in Path(self.log_dir).glob("*.jsonl"):
                try:
                    if f.stat().st_mtime < before:
                        f.unlink()
                        n += 1
                except OSError:
                    pass
        try:
            if before == float("inf") or not hasattr(self.persistent, "path") \
                    or Path(self.persistent.path).stat().st_mtime < before:
                self.persistent.forget()
        except OSError:
            pass
        return n

    def forget(self) -> dict:
        """POST /v1/forget: the player erased their narrative history."""
        with self.lock:
            self._end_all("forget")
            self.session.path = None  # stop writing the current file before it is deleted
            n = self.purge_logs()
            self._forgotten_at = time.time()
            self.session = SessionLog(self.log_dir, self._new_session_id())
            self.session_context = {}
            for w in self.workers.values():
                w.persistent = ""
                w.recollections = []
        return {"deleted_logs": n}

    def lease(self, client: str, claim: bool = False) -> bool:
        """Hosting: only one game at a time holds the voices. The holder is the
        client that last started a session; it keeps the lease while it polls
        (any request renews it) and loses it after `lease_seconds` of silence.
        Another client can take it (claim=True, /v1/session) only once it is
        free. With lease_seconds 0 every client is allowed (local play)."""
        if self.limits.lease_seconds <= 0:
            return True
        now = time.monotonic()
        with self.lock:
            free = self._lease_owner is None or now - self._lease_seen > self.limits.lease_seconds
            if self._lease_owner == client and not free:
                self._lease_seen = now
                return True
            if free and claim:
                self._lease_owner = client
                self._lease_seen = now
                return True
            return False

    def _push(self, item: dict) -> None:
        with self.cond:
            self.seq = next(self._seq)
            item["seq"] = self.seq
            self.stream_items.append(item)
            del self.stream_items[:-500]
            self.cond.notify_all()

    def _report_error(self, source: str, message: str) -> None:
        self.session.write("error", source=source, message=message[:300])
        self._push({"type": "error", "source": source, "message": message[:300], "t": time.time()})

    def stream(self, after: int, wait: float) -> dict:
        deadline = self.now() + max(0.0, min(wait, 25.0))
        with self.cond:
            while self.seq <= after:
                left = deadline - self.now()
                if left <= 0:
                    break
                self.cond.wait(left)
            items = [i for i in self.stream_items if i["seq"] > after]
            return {"seq": self.seq, "items": items}

    def audio_status(self, utt_id: str) -> str:
        if self.tts is None:
            return "none"
        job = self.tts.get(utt_id)
        return job.status if job else "unknown"

    def health(self) -> dict:
        with self.lock:
            convs = [c.summary() for c in self.conversations.values() if not c.ended]
            llm_name = getattr(self.primary, "name", "?")
            return {
                "ok": True,
                "session_id": self.session.session_id,
                "agents": [p.summary() for p in self.personas.values()],
                "llm": {"mode": llm_name, "model": getattr(self.primary, "model", "mock"), "calls": self.llm_calls,
                        "cap": self.limits.llm_session_cap, "rpm": self.limits.llm_rpm, "errors": self.llm_errors,
                        "paused": self.now() < self.llm_paused_until, "last_error": self.llm_last_error},
                "relay": {**self.relay.status(), "degraded": self.relay_degraded},
                "tts": self.tts.status() if self.tts else {"provider": "none", "ready": False},
                "conversations": convs,
                "call": self.call.id if self.call else "",
                "typed_phone_opening": True,
                "silenced": self.now() < self.silence_until,
                "suppressed_events": self.suppressed,
                "limits": {"max_conversations": self.limits.max_conversations, "max_turns": self.limits.max_turns,
                           "max_concurrent_llm": self.limits.max_concurrent_llm,
                           "max_line_chars": self.limits.max_line_chars},
                "seq": self.seq,
            }
