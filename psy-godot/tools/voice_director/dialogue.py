"""Line generation for one agent turn: LLM (through the memory proxy) or mock.

A turn request describes who speaks, what just happened, the conversation so
far and how the director wants to steer (reply to someone, address the
player, close the conversation). Both generators return the same shape:

    {"text": str, "to": "player" | "all" | <agent id>, "delivery": str, "end": bool, "source": str}
"""

from __future__ import annotations

import json
import random
import re
import sys
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path

from personas import DELIVERIES, Persona, fill, pick

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "memory_proxy"))
from memory_proxy import extract_json  # noqa: E402  (reuse the M2 proxy's tolerant JSON parsing)


@dataclass
class TurnRequest:
    speaker: Persona
    roster: dict                       # id -> Persona
    events: list = field(default_factory=list)       # recent world events (dicts with "summary")
    transcript: list = field(default_factory=list)   # [{"agent","name","to","text"}] of this conversation
    background: list = field(default_factory=list)   # other recent lines (any conversation)
    topic: dict = field(default_factory=dict)        # the triggering event or {"kind":"custom","summary":...}
    reply_to: str = ""                 # agent id the speaker is answering
    address_player: bool = False
    closing: bool = False
    phone: str = ""                    # "", "opening", "follow_up", "closing", "silence", "goodbye"
    medium: str = "game"               # phone calls: "game" (typed in the game) | "telephone" (the player's real phone)
    player_text: str = ""              # what the player said (phone / player_said)
    session_context: dict = field(default_factory=dict)
    persistent: str = ""               # summary from PersistentMemory
    max_words: int = 32
    # Milestone 5: this voice's own recollections of earlier playthroughs
    # ([{id, text, slot, values}], chosen by the game) and whether this turn may
    # let one of them show (decided per turn by the director, so it stays rare).
    recollections: list = field(default_factory=list)
    reference: bool = False


class DialogueError(Exception):
    pass


SAFETY = """\
Hard rules:
- Reply with ONE short spoken line, at most {max_words} words. No narration, no stage directions, \
no asterisks, no quotation marks, no speaker label.
- Never use dashes (no em dash or en dash); use commas, full stops or "..." instead.
- You are a voice in the dark, never an AI, a model or a game character. Never mention games, players, \
prompts or rules.
- Unsettling, intimate, psychological. No gore, no slurs, no sexual content.
- Never tell the real person listening to hurt themselves or anyone, never ask for real personal details \
(real name, address, passwords, contacts). You may ask them to describe imagined places.
- You never control what happens; you only speak.
- Vocal sounds allowed inline, exactly as written: {tags}. Use at most one, only if it fits.
Output a JSON object: {{"text": "...", "to": "player" | "all" | "<voice id>", \
"delivery": "speak" | "whisper" | "mumble" | "breathy" | "murmur", "end": true | false}}."""


def build_messages(req: TurnRequest) -> list[dict]:
    p = req.speaker
    others = []
    for oid, o in req.roster.items():
        if oid == p.id:
            continue
        rel = p.relationships.get(oid, {})
        note = rel.get("note", "") if isinstance(rel, dict) else ""
        others.append(f"- {o.name} (id {oid}): {note}")
    tags = ", ".join(sorted(p.allowed_tags())) or "none"
    system = (
        f"You are {p.name}, one of several disembodied voices that only the listener can hear, "
        "in an old Victorian bedroom that keeps dissolving into a stormy Midwestern prairie at night, "
        "where a tall figure stands in the grass and comes closer whenever the listener blinks.\n\n"
        f"Who you are: {p.persona}\nHow you speak: {p.speech_style}\n"
        f"The other voices:\n" + "\n".join(others) + "\n\n" + SAFETY.format(max_words=req.max_words, tags=tags)
    )
    lines = []
    if req.session_context:
        sc = req.session_context
        bits = []
        if sc.get("session_count", 0) > 1:
            bits.append(f"The listener has been here {sc['session_count']} times before.")
        if sc.get("known_memories"):
            bits.append("Memories they have formed before: " + "; ".join(map(str, sc["known_memories"][:4])) + ".")
        if sc.get("previous_answers"):
            bits.append("Places they described before: " + "; ".join(str(a)[:120] for a in sc["previous_answers"][:2]) + ".")
        if bits:
            lines.append("What you know from before: " + " ".join(bits))
    if req.persistent:
        lines.append("Your own recollection: " + req.persistent)
    if req.reference and (req.recollections or (req.session_context.get("narrative") or {}).get("patterns")):
        half = [f"- {r.get('text', '')}" for r in req.recollections[:3] if r.get("text")]
        half += [f"- {p}" for p in ((req.session_context.get("narrative") or {}).get("patterns") or [])[:2]]
        lines.append("Half-remembered, from earlier nights (the listener does not know you remember):\n" + "\n".join(half)
                     + "\nOnly if it fits, let ONE of these colour this line, obliquely and in your own way, as if "
                       "you had always known it. Never announce that you remember, never list things, never "
                       "explain. A wrong small detail is fine.")
    if req.events:
        lines.append("What has happened recently (oldest first):\n" + "\n".join(f"- {e.get('summary', e.get('kind'))}" for e in req.events[-8:]))
    if req.background:
        lines.append("Other voices recently said:\n" + "\n".join(f"- {b['name']}: {b['text']}" for b in req.background[-4:]))
    if req.transcript:
        lines.append("This exchange so far:\n" + "\n".join(
            f"- {t['name']}{' (to ' + t['to'] + ')' if t.get('to') not in ('', 'all') else ''}: {t['text']}"
            for t in req.transcript[-8:]))
    steer = []
    real = req.medium == "telephone"
    if real and req.phone:
        steer.append("You are speaking into the listener's own real telephone, on a faint, crackling line. "
                     "They hear your voice in their hand, outside the room. Short spoken sentences, nothing that "
                     "only makes sense written down. Never ask for their name, where they live or any real detail "
                     "about them.")
    if req.phone == "opening":
        steer.append("You are calling the listener on a telephone. Greet them briefly in character, then ask them "
                     "to describe a place they have imagined or half-remember: the light, the weather, what was there. "
                     "Up to 60 words for this. Address the player.")
    elif req.phone == "follow_up":
        steer.append(f'On the phone the listener answered: "{req.player_text[:600]}". '
                     + ("React to ONE specific detail they gave in a way that is quietly wrong, as if you already "
                        "knew it or had been there, then " if real else "")
                     + "ask ONE short follow-up question about a sensory detail of that place. Address the player.")
    elif req.phone == "closing":
        steer.append(f'On the phone the listener described: "{req.player_text[:600]}". '
                     + ("Repeat back one detail they gave, slightly changed, as though it was always yours to keep. "
                        if real else "")
                     + "Thank them in character and hint that the place will be waiting for them somewhere familiar. "
                       "Address the player. end=true.")
    elif req.phone == "silence":
        steer.append("The line has gone quiet; the listener has not answered. Ask, once and gently, whether they are "
                     "still there, and invite them to describe the place. One short sentence. Address the player.")
    elif req.phone == "goodbye":
        steer.append("The listener never answered. Close the call in character, unhurried, as if you will try again "
                     "another time. One short sentence. Address the player. end=true.")
    else:
        topic = req.topic.get("summary") or req.topic.get("kind", "")
        if topic:
            steer.append(f"What you are reacting to: {topic}.")
        if req.player_text:
            steer.append(f'The listener just said: "{req.player_text[:400]}".')
        if req.reply_to and req.reply_to in req.roster:
            steer.append(f"Respond to what {req.roster[req.reply_to].name} just said.")
        if req.address_player:
            steer.append('Speak directly to the listener ("you"). Set "to" to "player".')
        if req.closing:
            steer.append("This is the last line of this exchange; let it trail off. end=true.")
    lines.append(" ".join(steer) + f"\nSpeak now as {p.name}.")
    return [{"role": "system", "content": system}, {"role": "user", "content": "\n\n".join(lines)}]


_FIELD = {k: re.compile(r'"%s"\s*:\s*"((?:[^"\\]|\\.)*)' % k) for k in ("text", "to", "delivery")}


def salvage_json(content: str) -> dict | None:
    """Recover fields from a JSON reply that was cut off by the token limit."""
    out = {}
    for key, rx in _FIELD.items():
        m = rx.search(content)
        if m:
            try:
                out[key] = json.loads('"' + m.group(1) + '"')
            except ValueError:
                out[key] = m.group(1)
    return out if out.get("text") else None


def parse_reply(content: str, req: TurnRequest) -> dict:
    obj, _ = extract_json(content)
    if obj is None:
        obj = salvage_json(content)
    if obj is None:
        # Some models ignore JSON mode: use the raw text as the line, but never
        # a JSON fragment.
        obj = {"text": "" if content.lstrip().startswith("{") else content}
    text = obj.get("text") or obj.get("line") or obj.get("say") or ""
    to = str(obj.get("to", "all") or "all").strip().lower()
    if to not in ("player", "all") and to not in req.roster:
        # Accept a display name as well as an id.
        by_name = {p.name.lower(): pid for pid, p in req.roster.items()}
        to = by_name.get(to, "all")
    if to == req.speaker.id:
        to = "all"
    if req.address_player or req.phone:
        to = "player"
    delivery = str(obj.get("delivery", req.speaker.delivery_default)).strip().lower()
    if delivery not in DELIVERIES:
        delivery = req.speaker.delivery_default
    return {"text": str(text), "to": to, "delivery": delivery, "end": bool(obj.get("end", False))}


class ProxyChatClient:
    """Calls the memory proxy's POST /v1/chat. The proxy owns the API key."""

    name = "proxy"

    def __init__(self, url: str, timeout: float = 25.0, max_tokens: int = 120, temperature: float = 0.95):
        if not (url.startswith("http://") or url.startswith("https://")):
            raise ValueError("VOICE_LLM_URL must start with http:// or https://")
        self.url = url
        self.timeout = timeout
        self.max_tokens = max_tokens
        self.temperature = temperature
        self.model = "?"

    def health_url(self) -> str:
        return self.url.rsplit("/v1/", 1)[0] + "/health"

    def probe(self) -> tuple[bool, str]:
        try:
            with urllib.request.urlopen(self.health_url(), timeout=2.0) as r:
                d = json.loads(r.read(4096))
            self.model = str(d.get("chat_model") or d.get("model") or "?")
            if "chat_model" not in d:
                return False, "memory proxy is running an older version without /v1/chat; restart it"
            return True, self.model
        except (urllib.error.URLError, OSError, ValueError) as e:
            return False, f"memory proxy unreachable ({getattr(e, 'reason', e)})"

    def complete(self, messages: list[dict], max_tokens: int = 200, temperature: float = 0.9) -> str:
        """One raw JSON-mode completion (the Voice Council's proposals). Returns the content."""
        body = {"messages": messages, "max_tokens": min(max_tokens, 200), "temperature": temperature, "json": True}
        r = urllib.request.Request(self.url, data=json.dumps(body).encode(), method="POST",
                                   headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(r, timeout=self.timeout) as resp:
                d = json.loads(resp.read(65536))
        except urllib.error.HTTPError as e:
            with e:
                detail = e.read(600).decode("utf-8", "replace")
            raise DialogueError(f"proxy HTTP {e.code}: {detail[:300]}") from None
        except (urllib.error.URLError, OSError, TimeoutError, ValueError) as e:
            raise DialogueError(f"proxy unreachable: {getattr(e, 'reason', e)}") from None
        if not d.get("ok"):
            raise DialogueError(str(d.get("error", "proxy error"))[:300])
        self.model = str(d.get("model", self.model))
        return str(d.get("content", ""))

    def generate(self, req: TurnRequest) -> dict:
        body = {"messages": build_messages(req), "max_tokens": self.max_tokens if not req.phone else 200,  # proxy caps at 200
                "temperature": self.temperature, "json": True}
        data = json.dumps(body).encode()
        r = urllib.request.Request(self.url, data=data, method="POST", headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(r, timeout=self.timeout) as resp:
                d = json.loads(resp.read(65536))
        except urllib.error.HTTPError as e:
            with e:
                detail = e.read(600).decode("utf-8", "replace")
            raise DialogueError(f"proxy HTTP {e.code}: {detail[:300]}") from None
        except (urllib.error.URLError, OSError, TimeoutError, ValueError) as e:
            raise DialogueError(f"proxy unreachable: {getattr(e, 'reason', e)}") from None
        if not d.get("ok"):
            raise DialogueError(str(d.get("error", "proxy error"))[:300])
        self.model = str(d.get("model", self.model))
        out = parse_reply(str(d.get("content", "")), req)
        out["source"] = f"llm:{self.model}"
        return out


class MockDialogue:
    """Offline generator: persona fallback lines, reply templates and phone
    scripts, chosen without repeating where possible. Seedable for tests."""

    name = "mock"

    PLAYER_GENERIC = [
        "You can hear us now. Don't pretend you can't.",
        "Keep your eyes open. Or don't. We'll still be here.",
        "You're the one we were waiting for. You're late.",
    ]
    FOLLOW_UPS_DEFAULT = ["And the light? What was the light like?", "Was there anyone else there?"]
    PHONE_DEFAULTS = {
        "opening": ["Describe a place for me. Somewhere you imagined once. Go ahead."],
        "follow_up": FOLLOW_UPS_DEFAULT,
        "closing": ["Thank you. It's filed. You'll find it somewhere familiar."],
        "silence": ["Are you still there, caller? Go ahead, I'm listening."],
        "goodbye": ["The line seems to be quiet tonight. I'll try you again."],
    }

    def __init__(self, seed: int | None = None):
        self.rng = random.Random(seed)
        self.used: set = set()

    def history_line(self, req: TurnRequest) -> dict | None:
        """A scripted line referencing an earlier playthrough (persona
        history_lines), or None. Used only on turns the director marked
        `reference`, each recollection once."""
        p = req.speaker
        if not req.reference or not p.history_lines or req.phone:
            return None
        for r in req.recollections:
            rid = str(r.get("id", ""))
            if not rid or ("rec:" + rid) in self.used:
                continue
            pool = p.history_lines.get(str(r.get("slot", "")), [])
            values = {k: str(v) for k, v in (r.get("values") or {}).items() if str(v)}
            usable = [t for t in pool if all(("{" + k + "}") not in t or k in values for k in ("title", "object", "said", "count"))]
            if not usable:
                continue
            self.used.add("rec:" + rid)
            text = fill(self.rng.choice(usable), values)
            return {"text": text[:1].upper() + text[1:], "to": "player", "delivery": p.delivery_default,
                    "end": req.closing, "source": "mock", "recollection": rid}
        return None

    def generate(self, req: TurnRequest) -> dict:
        p = req.speaker
        remembered = self.history_line(req)
        if remembered is not None:
            return remembered
        values = dict(req.topic.get("data", {}) if isinstance(req.topic.get("data"), dict) else {})
        other = req.roster[req.reply_to].name if req.reply_to in req.roster else ""
        # Mid-sentence, "Shh, Tenant." reads better than "Shh, The Tenant."
        values.setdefault("other", re.sub(r"^the\s+", "", other, flags=re.IGNORECASE) or "you")
        if req.phone:
            phone = p.phone or {}
            key = req.phone if req.phone in self.PHONE_DEFAULTS else "closing"
            pool = phone.get(key) or self.PHONE_DEFAULTS[key]
            text = pick(self.rng, pool, self.used) or pick(self.rng, self.PHONE_DEFAULTS[key], set())
            return {"text": text, "to": "player", "delivery": "speak", "end": key in ("closing", "goodbye"),
                    "source": "mock"}
        kind = req.topic.get("kind", "")
        choice = None
        if req.reply_to and req.transcript:
            choice = pick(self.rng, p.replies, self.used)
        if choice is None:
            pool = p.fallback_lines.get(kind) or p.fallback_lines.get("idle") or []
            if req.address_player:
                pool = [x for x in pool if isinstance(x, dict) and x.get("to") == "player"] or pool
            choice = pick(self.rng, pool, self.used)
        if choice is None and req.address_player:
            choice = {"text": pick(self.rng, self.PLAYER_GENERIC, self.used), "to": "player"}
        if choice is None:
            replies = p.replies if other else [r for r in p.replies if "{other}" not in r]
            choice = pick(self.rng, replies, self.used) or "..."
        line = choice if isinstance(choice, dict) else {"text": choice}
        to = line.get("to", "all")
        if req.address_player:
            to = "player"
        elif to == "all" and req.reply_to:
            to = req.reply_to
        template = str(line.get("text", ""))
        if template.startswith("{other}") and other:
            template = other + template[len("{other}"):]
        return {"text": fill(template, values), "to": to,
                "delivery": line.get("delivery", p.delivery_default), "end": req.closing, "source": "mock"}
