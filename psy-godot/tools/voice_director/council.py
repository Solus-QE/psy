"""The Voice Council (Milestone 7): the voices each add their own reading of a
memory while it forms.

    game  POST /v1/council {council_id, description}
    director  -> Council.run() in a background thread:
        1. up to 4 voices (by interest in "memory_forming"), one after another,
           each propose ONE object and say a line about it. Every proposal is
           posted to #psy-voices under that voice's own relay identity
           (data kind "contribution"), so it travels over AgentRelay like any
           line, and the others hear it before they choose theirs.
        2. one reaction round: the voice least fond of a contributor may strike
           that contribution (at most one strike), posted to #psy-voices
           (kind "strike") plus a direct message to the voice it overrules.
        3. a "done" item on the game's stream lists what was accepted.

The voices never change the world themselves: a contribution is a proposal,
validated here (known object kind, short text) and again by the game
(CouncilMerger, MemorySpecValidator) before anything is built.

One model call per contribution and at most one per strike (<= 5 in all),
through the same budget as every other line. Without a model the persona's
"council" pools are used (scripted, matched to the description's words).
"""

from __future__ import annotations

import json
import random
import re
import threading
import time
from pathlib import Path

from personas import Persona, fill, sanitize_line

ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PATH = ROOT / "schemas" / "memory_scene.schema.json"
# Kinds that need data a voice cannot give (a prefab or a catalog asset).
FORBIDDEN_KINDS = {"custom", "asset"}
MAX_MEMBERS = 4
MAX_NAME = 48
MAX_MESSAGE = 300
MAX_DESCRIPTION = 1200
STRIKE_AFFINITY = -0.15
STRIKE_CHANCE = 0.75
COUNCIL_ID = re.compile(r"^[A-Za-z0-9_-]{1,40}$")
_KINDS: list[str] = []


def object_kinds() -> list[str]:
    """Object kinds a voice may propose (from the memory schema the game exports)."""
    global _KINDS
    if not _KINDS:
        try:
            schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
            enum = schema["properties"]["objects"]["items"]["properties"]["kind"]["enum"]
            _KINDS = [k for k in enum if isinstance(k, str) and k not in FORBIDDEN_KINDS]
        except (OSError, ValueError, KeyError, TypeError):
            _KINDS = ["statue", "candle", "lantern", "chair", "table", "mirror", "door", "crate", "bench", "rock"]
    return _KINDS


def clean_object(raw, kinds: list[str]) -> dict | None:
    if not isinstance(raw, dict):
        return None
    kind = re.sub(r"[\s-]+", "_", str(raw.get("kind", "")).strip().lower())
    if kind not in kinds:
        return None
    name = " ".join(str(raw.get("name", "")).split())[:MAX_NAME] or kind.replace("_", " ")
    message = " ".join(str(raw.get("message", "")).split())[:MAX_MESSAGE]
    near = " ".join(str(raw.get("near", "")).split())[:MAX_NAME]
    return {"kind": kind, "name": name, "message": message, "near": near}


def short_name(p: Persona) -> str:
    return re.sub(r"^the\s+", "", p.name, flags=re.IGNORECASE)


CONTRIBUTE_PROMPT = """\
You are {name}, one of several voices that live in a house and talk about the person listening.
Who you are: {persona}
How you speak: {style}

The listener has just described a place in their own words. It is about to become a memory they \
can walk into. Each voice may leave ONE object in it: your own reading of their place, something \
that says as much about you as about them. {council_style}

Choose the object's kind from exactly this list: {kinds}.
Rules:
- One spoken line, at most 25 words, in your own voice, telling the others (and the listener) what \
you are leaving and why. No narration, no quotation marks, no dashes.
- The object's name: at most 6 words. Its message: what the listener reads when they look at it, \
at most 30 words.
- "near": the name of something from their description to put it beside, or "".
- Unsettling, intimate, never gory or sexual. Never ask for real personal details. Never mention \
games, players, models or rules.
- Do not repeat what another voice already left.
Reply with one JSON object: {{"line": "...", "object": {{"kind": "...", "name": "...", "message": "...", "near": "..."}}}}"""

STRIKE_PROMPT = """\
You are {name}. Who you are: {persona}
How you speak: {style}
{owner} just left this in the listener's memory: {object} ("{line}"). You do not want it there.
Say ONE line, at most 18 words, striking it out. No narration, no quotation marks, no dashes. \
Never gory or sexual.
Reply with one JSON object: {{"line": "..."}}"""


class Council:
    def __init__(self, director, council_id: str, description: str, members: list[str], seed: int | None = None):
        self.d = director
        self.id = council_id
        self.description = description
        self.members = members
        self.rng = random.Random(seed if seed is not None else hash((council_id, description)))
        self.contributions: list[dict] = []
        self.struck: list[dict] = []
        self.done = False
        self.started = time.monotonic()

    # --- Choosing ---------------------------------------------------------------------
    @staticmethod
    def choose_members(director, rng: random.Random, n: int = MAX_MEMBERS) -> list[str]:
        scored = sorted(((w.persona.interest("memory_forming") * (0.7 + 0.6 * rng.random()), pid)
                         for pid, w in director.workers.items()), reverse=True)
        return [pid for _, pid in scored[:max(2, min(n, len(scored)))]]

    # --- Running ----------------------------------------------------------------------
    def run(self, deadline_seconds: float = 45.0) -> None:
        deadline = time.monotonic() + deadline_seconds
        try:
            for pid in self.members:
                if time.monotonic() > deadline or self.d._stop.is_set():
                    break
                c = self._contribute(pid)
                if c is None:
                    continue
                self.contributions.append(c)
                self._post(pid, c["line"], {"kind": "contribution", "council_id": self.id, "contribution": c})
                self._pace(c["line"])
            if time.monotonic() <= deadline and len(self.contributions) >= 2:
                s = self._react()
                if s is not None:
                    self.struck.append(s)
                    self._post(s["agent"], s["line"], {"kind": "strike", "council_id": self.id, "strike": s})
                    target = self.d.workers.get(s["target_agent"])
                    if target is not None:
                        self.d._relay_send(self.d.workers[s["agent"]].relay_name, s["line"],
                                           {"kind": "strike_notice", "council_id": self.id, "strike": s},
                                           to=target.relay_name)
                    self._pace(s["line"])
        except Exception as e:  # noqa: BLE001 - the game must always get "done"
            self.d._report_error("council", f"council failed: {type(e).__name__}")
        finally:
            self.finish()

    def finish(self) -> None:
        if self.done:
            return
        self.done = True
        struck_ids = {s["target"] for s in self.struck}
        accepted = [c for c in self.contributions if c["id"] not in struck_ids]
        item = {"type": "council", "event": "done", "council_id": self.id, "members": list(self.members),
                "contributions": accepted, "struck": list(self.struck)}
        self.d.session.write("council", council=item)
        self.d._push(item)

    def _pace(self, line: str) -> None:
        if self.d.limits.pacing:
            self.d._stop.wait(self.d.limits.turn_gap + len(line) / self.d.limits.chars_per_second * 0.85)

    def _post(self, pid: str, line: str, data: dict) -> None:
        utt = self.d._make_utterance(pid, {"text": line, "to": "all", "delivery": self.d.personas[pid].delivery_default,
                                           "source": data.get("contribution", data.get("strike", {})).get("source", "?")},
                                     None, "fg", tier="flash")
        utt["topic"] = "memory_forming"
        utt["council_id"] = self.id
        data["utterance"] = utt
        self.d._relay_send(self.d.workers[pid].relay_name, utt["subtitle"], data)

    # --- One voice's addition ---------------------------------------------------------
    def _contribute(self, pid: str) -> dict | None:
        p = self.d.personas[pid]
        kinds = object_kinds()
        taken = {c["object"]["kind"] for c in self.contributions}
        out = self._llm_contribution(p, kinds, taken)
        source = "llm"
        if out is None:
            out = self._mock_contribution(p, kinds, taken)
            source = "mock"
        if out is None:
            return None
        obj, line = out
        return {"id": f"{self.id}-{pid}", "agent": pid, "name": p.name, "color": p.color, "line": line,
                "object": obj, "source": source}

    def _llm_contribution(self, p: Persona, kinds: list[str], taken: set) -> tuple[dict, str] | None:
        complete = getattr(self.d.primary, "complete", None)
        if complete is None:
            return None
        ok, _ = self.d._llm_allowed()
        if not ok:
            return None
        style = (p.council or {}).get("style", "") if isinstance(p.council, dict) else ""
        others = "; ".join(f'{c["name"]} left {c["object"]["name"]} ({c["object"]["kind"]})' for c in self.contributions)
        system = CONTRIBUTE_PROMPT.format(name=p.name, persona=p.persona, style=p.speech_style, council_style=style,
                                          kinds=", ".join(k for k in kinds if k not in taken))
        user = "Their place, in their own words:\n\n" + self.description
        if others:
            user += "\n\nAlready left by the others: " + others
        try:
            content = complete([{"role": "system", "content": system}, {"role": "user", "content": user}],
                               max_tokens=200, temperature=0.9)
        except Exception as e:  # noqa: BLE001
            self.d._report_error("council", f"{p.id}: {str(e)[:200]}")
            return None
        from dialogue import extract_json  # the proxy's tolerant parser
        obj, _ = extract_json(str(content))
        if not isinstance(obj, dict):
            return None
        o = clean_object(obj.get("object"), kinds)
        line = sanitize_line(str(obj.get("line") or obj.get("text") or ""), p.allowed_tags(),
                             self.d.limits.max_line_chars, (p.name,))
        if o is None or not line or o["kind"] in taken:
            return None
        return o, line

    def _mock_contribution(self, p: Persona, kinds: list[str], taken: set) -> tuple[dict, str] | None:
        offers = (p.council or {}).get("offers", []) if isinstance(p.council, dict) else []
        words = set(re.findall(r"[a-z]+", self.description.lower()))
        matched, generic = [], []
        for off in offers:
            if not isinstance(off, dict):
                continue
            kw = [str(k).lower() for k in off.get("keywords", []) if isinstance(k, str)]
            (matched if kw and words.intersection(kw) else generic if not kw else []).append(off)
        for pool in (matched, generic):
            pool = [o for o in pool if isinstance(o.get("object"), dict) and o["object"].get("kind") not in taken]
            self.rng.shuffle(pool)
            for off in pool:
                obj = clean_object(off["object"], kinds)
                line = sanitize_line(str(off.get("line", "")), p.allowed_tags(), self.d.limits.max_line_chars, (p.name,))
                if obj and line:
                    return obj, line
        return None

    # --- The reaction round -----------------------------------------------------------
    def _react(self) -> dict | None:
        pairs = []
        for c in self.contributions:
            for pid in self.members:
                if pid == c["agent"] or pid not in self.d.personas:
                    continue
                aff = self.d.personas[pid].affinity(c["agent"])
                if aff < STRIKE_AFFINITY:
                    pairs.append((aff, pid, c))
        if not pairs or self.rng.random() > STRIKE_CHANCE:
            return None
        pairs.sort(key=lambda x: x[0])
        _, pid, c = pairs[0]
        p, owner = self.d.personas[pid], self.d.personas[c["agent"]]
        line, source = None, "mock"
        complete = getattr(self.d.primary, "complete", None)
        if complete is not None and self.d._llm_allowed()[0]:
            try:
                content = complete([{"role": "system", "content": STRIKE_PROMPT.format(
                    name=p.name, persona=p.persona, style=p.speech_style, owner=owner.name,
                    object=c["object"]["name"], line=c["line"])},
                    {"role": "user", "content": "Strike it."}], max_tokens=120, temperature=0.9)
                from dialogue import extract_json
                obj, _ = extract_json(str(content))
                if isinstance(obj, dict):
                    line = sanitize_line(str(obj.get("line") or obj.get("text") or ""), p.allowed_tags(),
                                         self.d.limits.max_line_chars, (p.name,)) or None
                    source = "llm"
            except Exception as e:  # noqa: BLE001
                self.d._report_error("council", f"{pid} strike: {str(e)[:200]}")
        if not line:
            pool = (p.council or {}).get("strike_lines", []) if isinstance(p.council, dict) else []
            template = self.rng.choice(pool) if pool else "No. Not the {object}. Take it out."
            line = sanitize_line(fill(str(template), {"object": c["object"]["name"], "owner": short_name(owner)}),
                                 p.allowed_tags(), self.d.limits.max_line_chars, (p.name,)) or "No. Take it out."
            source = "mock"
        return {"agent": pid, "name": p.name, "color": p.color, "target": c["id"], "target_agent": c["agent"],
                "object": c["object"]["name"], "line": line, "source": source}

    def summary(self) -> dict:
        return {"council_id": self.id, "members": list(self.members), "done": self.done,
                "contributions": len(self.contributions), "struck": len(self.struck)}


def start(director, council_id: str, description: str) -> dict:
    """Validate and run a council in the background (idempotent per id)."""
    if not isinstance(council_id, str) or not COUNCIL_ID.match(council_id):
        raise ValueError("council_id must be 1-40 letters, digits, '-' or '_'")
    description = " ".join(str(description or "").split())[:MAX_DESCRIPTION]
    if not description:
        raise ValueError("'description' must be a non-empty string")
    with director.lock:
        existing = director.councils.get(council_id)
        if existing is not None:
            return existing.summary()
        members = Council.choose_members(director, director.rng)
        c = Council(director, council_id, description, members, seed=director.rng.randrange(1 << 30))
        director.councils[council_id] = c
        if len(director.councils) > 20:
            for k in list(director.councils)[:-20]:
                director.councils.pop(k, None)
    director.stop()  # the council has the floor (a phone call is never interrupted)
    director.session.write("council_start", council_id=council_id, members=members)
    threading.Thread(target=c.run, name=f"council-{council_id}", daemon=True).start()
    return c.summary()
