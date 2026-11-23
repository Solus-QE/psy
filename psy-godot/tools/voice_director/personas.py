"""Voice personas (data/voices/*.json) and text helpers shared by the director.

The same JSON files are read by the game (scripts/voice/voice_persona.gd) for
subtitles, audio placement and its offline fallback lines.
"""

from __future__ import annotations

import json
import random
import re
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VOICES_DIR = ROOT / "data" / "voices"

ID_RE = re.compile(r"^[a-z][a-z0-9_]{1,31}$")
DELIVERIES = ("speak", "whisper", "mumble", "breathy", "murmur")
# Gemini's documented inline vocal tags that suit this game. A persona may
# allow a subset; anything else is stripped before display or synthesis.
KNOWN_TAGS = frozenset({
    "<breath>", "<heavy breath>", "<exhales>", "<chuckle>", "<cough>", "<cry>", "<gasp>", "<giggle>",
    "<groan>", "<hiss>", "<laugh>", "<moan>", "<pant>", "<sigh>", "<sob>", "<snicker>", "<tsk>",
    "<whimper>", "<whispering>", "<short pause>", "<long pause>", "<throat-clearing>",
})
TAG_RE = re.compile(r"<\s*([a-z][a-z \-]{0,24})\s*>", re.IGNORECASE)


class PersonaError(ValueError):
    pass


@dataclass
class Persona:
    id: str
    name: str
    color: str
    persona: str
    speech_style: str
    relationships: dict = field(default_factory=dict)
    interests: dict = field(default_factory=dict)
    delivery_default: str = "speak"
    tts: dict = field(default_factory=dict)
    audio: dict = field(default_factory=dict)
    fallback_lines: dict = field(default_factory=dict)
    replies: list = field(default_factory=list)
    phone: dict | None = None
    # Milestone 5: scripted lines that reference earlier playthroughs, by slot.
    history_lines: dict = field(default_factory=dict)
    # Milestone 7: what this voice adds to a forming memory (council.py):
    # {"style": str, "offers": [{"keywords", "object", "line"}], "strike_lines": [str]}
    council: dict = field(default_factory=dict)

    @staticmethod
    def from_dict(d: dict) -> "Persona":
        if not isinstance(d, dict):
            raise PersonaError("persona must be an object")
        pid = d.get("id")
        if not isinstance(pid, str) or not ID_RE.match(pid):
            raise PersonaError(f"invalid persona id {pid!r}")
        for key in ("name", "persona", "speech_style"):
            if not isinstance(d.get(key), str) or not d[key].strip():
                raise PersonaError(f"{pid}: '{key}' must be a non-empty string")
        delivery = d.get("delivery_default", "speak")
        if delivery not in DELIVERIES:
            raise PersonaError(f"{pid}: delivery_default must be one of {DELIVERIES}")
        interests = d.get("interests", {})
        if not isinstance(interests, dict) or not all(isinstance(v, (int, float)) for v in interests.values()):
            raise PersonaError(f"{pid}: interests must map event kinds to numbers")
        return Persona(
            id=pid, name=d["name"].strip(), color=str(d.get("color", "#ffffff")),
            persona=d["persona"].strip(), speech_style=d["speech_style"].strip(),
            relationships=dict(d.get("relationships", {})), interests={k: float(v) for k, v in interests.items()},
            delivery_default=delivery, tts=dict(d.get("tts", {})), audio=dict(d.get("audio", {})),
            fallback_lines=dict(d.get("fallback_lines", {})), replies=list(d.get("replies", [])),
            phone=d.get("phone") if isinstance(d.get("phone"), dict) else None,
            history_lines={str(k): [str(x) for x in v if isinstance(x, str)]
                           for k, v in (d.get("history_lines") or {}).items() if isinstance(v, list)}
            if isinstance(d.get("history_lines"), dict) else {},
            council=dict(d["council"]) if isinstance(d.get("council"), dict) else {},
        )

    def interest(self, kind: str) -> float:
        return max(0.0, min(1.0, float(self.interests.get(kind, 0.15))))

    def affinity(self, other_id: str) -> float:
        rel = self.relationships.get(other_id)
        return float(rel.get("affinity", 0.0)) if isinstance(rel, dict) else 0.0

    def allowed_tags(self) -> set[str]:
        tags = self.tts.get("allowed_tags", [])
        return {t.lower() for t in tags if isinstance(t, str) and t.lower() in KNOWN_TAGS}

    def summary(self) -> dict:
        return {"id": self.id, "name": self.name, "color": self.color, "delivery": self.delivery_default,
                "voice": self.tts.get("voice", ""), "openrouter_voice": self.tts.get("openrouter_voice", "")}


def load_personas(directory: Path = VOICES_DIR) -> dict[str, Persona]:
    out: dict[str, Persona] = {}
    for path in sorted(Path(directory).glob("*.json")):
        with open(path, encoding="utf-8") as f:
            p = Persona.from_dict(json.load(f))
        if p.id in out:
            raise PersonaError(f"duplicate persona id {p.id}")
        out[p.id] = p
    if not out:
        raise PersonaError(f"no personas in {directory}")
    return out


# --- Text ---------------------------------------------------------------------------

_STAGE = re.compile(r"\*[^*]{0,80}\*|\[[^\]]{0,80}\]|\((?:[^()]{0,60})\)")
_PREFIX = re.compile(r"^\s*[A-Z][\w .']{0,30}:\s+")


def strip_tags(text: str) -> str:
    """Subtitle form: vocal tags removed, whitespace tidied."""
    return re.sub(r"\s{2,}", " ", TAG_RE.sub(" ", text)).strip()


_DASH = r"(?:[\u2014\u2013\u2012\u2015]|(?<!-)--(?!-))"
_DASH_TRAIL = re.compile(r"\s*" + _DASH + r"+\s*(?=<|$)")
_DASH_MID = re.compile(r"\s*" + _DASH + r"+\s*")


def replace_dashes(text: str) -> str:
    """No em/en dashes: a dash where speech breaks off becomes an ellipsis,
    one inside a sentence becomes a comma ("Go ahead, describe it")."""
    t = re.sub(r"([.!?])\s*" + _DASH + r"+\s*", r"\1 ", text)  # "then.—" -> "then."
    t = _DASH_TRAIL.sub("... ", t)
    t = _DASH_MID.sub(", ", t)
    t = re.sub(r",\s*([,.!?;:])", r"\1", t)       # ", ." -> "."
    t = re.sub(r"\.\.\.\s*,", "...", t)
    t = re.sub(r"^\s*,\s*", "", t)
    return re.sub(r"[ \t]{2,}", " ", t).strip()


def sanitize_line(text: str, allowed_tags: set[str], max_chars: int = 200, speaker_names: tuple = ()) -> str:
    """Clean an LLM line: one line, no markdown/stage directions/name prefix,
    only whitelisted vocal tags, capped at a word boundary."""
    if not isinstance(text, str):
        return ""
    t = text.replace("\r", " ").replace("\n", " ").strip()
    t = t.strip().strip('"“”').strip()
    t = t.replace("**", "").replace("__", "").replace("`", "")
    m = _PREFIX.match(t)
    if m and (not speaker_names or any(m.group(0).strip().rstrip(":").lower() == n.lower() for n in speaker_names)):
        t = t[m.end():].strip().strip('"\u201c\u201d').strip()
    t = _STAGE.sub(" ", t)
    t = replace_dashes(t)

    def keep(match: re.Match) -> str:
        tag = "<" + re.sub(r"\s+", " ", match.group(1).strip().lower()) + ">"
        return f" {tag} " if tag in allowed_tags else " "
    t = TAG_RE.sub(keep, t)
    t = re.sub(r"\s{2,}", " ", t).strip()
    # Cap length on a word boundary, never inside a tag.
    if len(t) > max_chars:
        cut = t[:max_chars]
        if cut.rfind("<") > cut.rfind(">"):
            cut = cut[:cut.rfind("<")]
        cut = cut[: cut.rfind(" ")] if " " in cut else cut
        t = cut.rstrip(" ,;:-") + "..."
    if not strip_tags(t):
        return ""
    return t


class SafeFormat(dict):
    def __missing__(self, key):
        return "something"


def fill(template: str, values: dict) -> str:
    try:
        return template.format_map(SafeFormat(values))
    except (ValueError, IndexError):
        return template


def pick(rng: random.Random, items: list, used: set | None = None):
    if not items:
        return None
    fresh = [i for i in items if used is None or json.dumps(i, sort_keys=True) not in used]
    choice = rng.choice(fresh or items)
    if used is not None:
        used.add(json.dumps(choice, sort_keys=True))
    return choice
