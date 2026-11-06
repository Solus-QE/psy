#!/usr/bin/env python3
"""Local LLM proxy for psy-godot's memory generator.

The game POSTs a natural-language description of an imagined memory to this
proxy; the proxy asks an LLM (any OpenAI-compatible chat-completions API,
OpenRouter by default) for a scene specification constrained by
schemas/memory_scene.schema.json and returns it as JSON.

Why a proxy: API keys must never live in the game client. The key is read
from this process's environment only and is never logged or echoed back.
The game re-validates everything it receives (MemorySpecValidator), so this
proxy is a convenience, not a trust boundary.

    cp tools/memory_proxy/.env.example tools/memory_proxy/.env   # gitignored
    # put OPENROUTER_API_KEY=... (and optionally MEMORY_LLM_MODEL=...) in it
    python3 tools/memory_proxy/memory_proxy.py

    # or use real environment variables, which take precedence over .env:
    export OPENROUTER_API_KEY=...
    export MEMORY_LLM_MODEL=<model id from openrouter.ai/models>   # default: openrouter/auto
    python3 tools/memory_proxy/memory_proxy.py --mock     # no key, returns example specs

Endpoints:
    POST /v1/memory   {"description": "..."} -> {"ok": true, "spec": {...}, "model": "..."}
    POST /v1/chat     {"messages": [...], "max_tokens": n, "json": bool}
                      -> {"ok": true, "content": "...", "model": "..."}
                      Short, capped chat completions for the voice director
                      (tools/voice_director). Model: VOICE_LLM_MODEL, default
                      MEMORY_LLM_MODEL. Never changes memory generation.
    GET  /health      -> {"ok": true, "mock": bool, "model": "...", "chat_model": "..."}

Standard library only.
"""

from __future__ import annotations

import argparse
import ipaddress
import json
import logging
import os
import re
import sys
import threading
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PATH = ROOT / "schemas" / "memory_scene.schema.json"
EXAMPLES_DIR = ROOT / "data" / "memories" / "examples"

DEFAULT_BASE_URL = "https://openrouter.ai/api/v1"
DEFAULT_MODEL = "openrouter/auto"
MAX_REQUEST_BYTES = 16 * 1024
MAX_DESCRIPTION = 4000
MAX_SPEC_BYTES = 64 * 1024
MAX_UPSTREAM_BYTES = 512 * 1024
# /v1/chat (voice dialogue): small, cheap, bounded.
MAX_CHAT_MESSAGES = 16
MAX_CHAT_CHARS = 16000
MAX_CHAT_TOKENS = 200
DEFAULT_CHAT_RPM = 40

log = logging.getLogger("memory_proxy")

SYSTEM_PROMPT = """\
You design explorable 3D scenes for a psychological horror game. The player \
describes an imagined memory; you convert it into ONE JSON object that follows \
the JSON Schema below (schema_version 1). The game builds the scene \
procedurally from your JSON. It is data, never code.

Output only the JSON object: no prose, no markdown fences. Use only field names \
and enum values that appear in the schema.

Fill in EVERY top-level block, chosen to match the memory: title, \
source_description (the player's exact words), mood, layout (always with kind \
and size), architecture (interiors), lighting (always time_of_day), weather, \
atmosphere (fog, tint, ambient sound) and objects. Defaults are generic; a \
block you leave out will not match the memory.

How to read a description:
- Pick layout.kind first. hall = big interior (church, ballroom, warehouse); \
room = ordinary room (kitchen, bedroom, office, classroom); corridor = long \
narrow passage (hallway, tunnel); cave; field = open land; courtyard = walled \
outdoor space; shore = beach, lake, sea or pier (the game builds the water and \
a pier itself). Size is [width, wall height, depth] in metres; a kitchen is \
about [5, 2.7, 6], a narrow corridor [3, 3, 30].
- Shore geometry (W = width, D = depth): the shoreline is at z = -0.075*D; \
land is +z of it, water -z. The game builds a 2.4 m wide pier along \
x = 0.125*W from z = shoreline+4 out to z = shoreline-18. Things "on" or "at \
the end of" the pier need explicit positions on it (they stand on the deck); \
anything else with z beyond the shoreline stands in the water.
- The layout builds floor, walls, roof, windows, columns, terrain and water \
from the layout and architecture blocks. Never add objects for those.
- Time words set lighting.time_of_day: morning/sunrise -> dawn, noon/afternoon \
-> day, evening/sunset -> dusk, night/midnight -> night. Fluorescent or \
electric lighting indoors: add lamp lights in lighting.lights.
- Fog, mist or haze -> atmosphere.fog_density 0.04-0.06 outdoors, 0.05-0.1 \
indoors (0.02 is clear). Rain, \
snow, storm, ash or dust -> weather.kind. Rain or snow falling through a \
ceiling -> architecture.roof.kind "broken" with holes 0.3-0.5 and \
weather.through_roof true.
- Keep it readable: the game adds its own darkness. ambient_energy 0.35 or \
more, a moon (sun_energy 0.25-0.4) at night, and light sources near what \
matters. atmosphere.tint is a colour cast close to white (e.g. "#c8d2ff"), \
never a dark colour.
- Use atmosphere.sound for an ambient loop that fits (rain, wind, fire, drone, \
breath, tick).
- Things that watch, stare or follow -> behaviors ["watch_player"]. Flickering \
lights -> behaviors ["flicker"]. Swaying or moving on its own -> ["sway"].

Objects:
- One entry per distinct kind of thing. For several of the same thing use \
"count" (e.g. {"kind": "pew", "count": 12, "placement": "rows"}); never repeat \
identical entries.
- Prefer placement modes (rows, ring, along_walls, path, center, scatter). For \
a specific spot use "placement": "explicit" with "position" [x, height above \
floor, z] in metres from the layout centre: -z is the far end the player first \
looks toward, +z is behind the player's start. rotation_y is in DEGREES.
- If something has no fitting kind, use a kind of similar shape and size and a \
descriptive "name" (a stove -> wardrobe, a counter -> table, a gurney -> bed, \
a wheelchair -> chair). Use "statue" only for human or creature figures. \
Small items with no fitting kind (cups, a kettle, bread) are better left out \
and mentioned in the interaction message of a nearby object.
- Small spaces fill up fast: a kitchen-sized room holds about 6-10 pieces of \
furniture and a 3 m corridor needs a clear walkway. Keep explicit positions \
at least 1.2 m apart and 0.8 m from walls, inside the layout size.
- Give the memorable objects an interaction: second person, one or two short \
sentences, quietly unsettling and specific to this memory. toggle_light only \
for candle, candelabra, chandelier, lantern, lamp_post, bonfire; open only for \
door, crate.
- Budgets: at most 48 object entries, 300 instances in total, 12 lights.

The two example memories below show the expected level of detail and how \
the blocks fit together. Do not reuse their content.
"""


class ProxyError(Exception):
    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status = status
        self.message = message


@dataclass
class Config:
    base_url: str = DEFAULT_BASE_URL
    api_key: str = ""
    model: str = DEFAULT_MODEL
    timeout: float = 120.0
    mock: bool = False
    referer: str = ""
    response_format: str = "json_object"
    schema: dict = field(default_factory=dict)
    chat_model: str = ""
    chat_rpm: int = DEFAULT_CHAT_RPM
    # Hosting: daily ceilings (0 = unlimited), counted in state_dir/usage.json.
    daily_memory_cap: int = 0
    daily_chat_cap: int = 0
    state_dir: str = ""

    @staticmethod
    def from_env(mock: bool = False, model: str | None = None) -> "Config":
        return Config(
            base_url=os.environ.get("MEMORY_LLM_BASE_URL", DEFAULT_BASE_URL).rstrip("/"),
            api_key=os.environ.get("OPENROUTER_API_KEY") or os.environ.get("MEMORY_LLM_API_KEY", ""),
            model=model or os.environ.get("MEMORY_LLM_MODEL", DEFAULT_MODEL),
            timeout=float(os.environ.get("MEMORY_LLM_TIMEOUT", "120")),
            mock=mock,
            referer=os.environ.get("MEMORY_LLM_REFERER", ""),
            response_format=_response_format(os.environ.get("MEMORY_LLM_RESPONSE_FORMAT", "json_object")),
            schema=load_schema(),
            chat_model=os.environ.get("VOICE_LLM_MODEL", ""),
            chat_rpm=int(os.environ.get("VOICE_CHAT_RPM", str(DEFAULT_CHAT_RPM)) or DEFAULT_CHAT_RPM),
            daily_memory_cap=int(os.environ.get("MEMORY_DAILY_CAP", "0") or 0),
            daily_chat_cap=int(os.environ.get("MEMORY_DAILY_CHAT_CAP", "0") or 0),
            state_dir=os.environ.get("MEMORY_STATE_DIR", ""),
        )

    def dialogue_model(self) -> str:
        return self.chat_model or self.model

    def scrub(self, text: str) -> str:
        """Remove the API key from any text that might be logged or returned."""
        if self.api_key:
            text = text.replace(self.api_key, "[redacted]")
        return text


RESPONSE_FORMATS = ("json_object", "json_schema", "none")


def _response_format(value: str) -> str:
    v = value.strip().lower()
    if v not in RESPONSE_FORMATS:
        log.warning("MEMORY_LLM_RESPONSE_FORMAT=%r is not one of %s; using json_object", value, ", ".join(RESPONSE_FORMATS))
        return "json_object"
    return v


DEFAULT_ENV_FILE = Path(__file__).resolve().parent / ".env"


def load_env_file(path: Path, environ: dict | None = None) -> list[str]:
    """Load KEY=VALUE lines from a .env file into the environment.

    Variables already set in the real environment win. Supports comments,
    blank lines, an optional "export " prefix and single/double quotes.
    Returns the names that were set (never the values).
    """
    env = os.environ if environ is None else environ
    loaded: list[str] = []
    if not path.is_file():
        return loaded
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[7:].lstrip()
        key, sep, value = line.partition("=")
        key = key.strip()
        if not sep or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
            continue
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        elif " #" in value:
            value = value.split(" #", 1)[0].rstrip()
        if key not in env:
            env[key] = value
            loaded.append(key)
    return loaded


def load_schema() -> dict:
    with open(SCHEMA_PATH, encoding="utf-8") as f:
        return json.load(f)


# --- JSON extraction ---------------------------------------------------------------

_FENCE = re.compile(r"```(?:json)?\s*(.*?)```", re.DOTALL | re.IGNORECASE)


def extract_json(text: str) -> tuple[dict | None, str]:
    """Return (object, "") or (None, reason). Tolerates code fences and prose."""
    if not isinstance(text, str) or not text.strip():
        return None, "empty response"
    candidates = [text.strip()]
    candidates += [m.group(1).strip() for m in _FENCE.finditer(text)]
    a, b = text.find("{"), text.rfind("}")
    if a != -1 and b > a:
        candidates.append(text[a : b + 1])
    last_error = "no JSON object found"
    for c in candidates:
        try:
            value = json.loads(c)
        except json.JSONDecodeError as e:
            last_error = f"{e.msg} at line {e.lineno} column {e.colno}"
            continue
        if isinstance(value, dict):
            return value, ""
        last_error = "the top-level value is not an object"
    return None, last_error


# --- Upstream call ------------------------------------------------------------------

def _post(cfg: Config, body: dict) -> dict:
    data = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(f"{cfg.base_url}/chat/completions", data=data, method="POST")
    req.add_header("Content-Type", "application/json")
    req.add_header("Authorization", f"Bearer {cfg.api_key}")
    req.add_header("X-Title", "psy-godot memory proxy")
    if cfg.referer:
        req.add_header("HTTP-Referer", cfg.referer)
    try:
        with urllib.request.urlopen(req, timeout=cfg.timeout) as resp:
            raw = resp.read(MAX_UPSTREAM_BYTES + 1)
    except urllib.error.HTTPError as e:
        with e:
            detail = e.read(4000).decode("utf-8", "replace")
        raise ProxyError(e.code, cfg.scrub(f"upstream HTTP {e.code}: {detail[:600]}")) from None
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise ProxyError(502, cfg.scrub(f"upstream unreachable: {e}")) from None
    if len(raw) > MAX_UPSTREAM_BYTES:
        raise ProxyError(502, "upstream response too large")
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        raise ProxyError(502, "upstream returned non-JSON") from None


def _content(resp: dict) -> str:
    try:
        content = resp["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError):
        raise ProxyError(502, "upstream response has no message content") from None
    if isinstance(content, list):  # some providers return content parts
        content = "".join(p.get("text", "") for p in content if isinstance(p, dict))
    return content or ""


PROMPT_EXAMPLES = ("cathedral_rain.json", "snowbound_orchard_dusk.json")


def system_prompt(cfg: Config) -> str:
    """Instructions + the schema + worked examples.

    The schema goes in the prompt text as well as in response_format: some
    providers accept response_format but never show the schema to the model.
    """
    parts = [SYSTEM_PROMPT, "JSON Schema:\n" + json.dumps(cfg.schema, separators=(",", ":"))]
    for name in PROMPT_EXAMPLES:
        try:
            with open(EXAMPLES_DIR / name, encoding="utf-8") as f:
                ex = json.load(f)
        except (OSError, ValueError):
            continue
        parts.append(f"Example ({name}):\n" + json.dumps(ex, separators=(",", ":")))
    return "\n\n".join(parts)


def generate_spec(cfg: Config, description: str) -> tuple[dict, str]:
    """Ask the LLM for a specification. Returns (spec, model)."""
    messages = [
        {"role": "system", "content": system_prompt(cfg)},
        {"role": "user", "content": "The player's memory, in their own words:\n\n" + description},
    ]
    body = {
        "model": cfg.model,
        "messages": messages,
        "temperature": 0.7,
        "max_tokens": 8000,
    }
    # Most specific format first; drop to looser ones if the model rejects it.
    # json_object is the default: with some providers json_schema-constrained
    # decoding returns valid but badly under-filled scenes, and the schema is
    # in the prompt anyway (the game re-validates everything).
    chain = {"json_schema": ["json_schema", "json_object", "none"],
             "json_object": ["json_object", "none"], "none": ["none"]}[cfg.response_format]
    for i, mode in enumerate(chain):
        if mode == "json_schema":
            body["response_format"] = {"type": "json_schema",
                                       "json_schema": {"name": "memory_scene", "strict": False, "schema": cfg.schema}}
        elif mode == "json_object":
            body["response_format"] = {"type": "json_object"}
        else:
            body.pop("response_format", None)
        try:
            resp = _post(cfg, body)
            break
        except ProxyError as e:
            rejected = e.status == 400 and any(w in e.message for w in ("response_format", "json_schema", "json_object", "schema"))
            if not rejected or i == len(chain) - 1:
                raise
            log.info("model rejected %s output; retrying with %s", mode, chain[i + 1])
    model = str(resp.get("model") or cfg.model)
    content = _content(resp)
    spec, err = extract_json(content)
    if spec is None:
        log.info("model output was not valid JSON (%s); asking once for a correction", err)
        body["messages"] = body["messages"] + [
            {"role": "assistant", "content": content[:20000]},
            {"role": "user", "content": f"That was not a single valid JSON object ({err}). Reply with only the corrected JSON object."},
        ]
        resp = _post(cfg, body)
        spec, err = extract_json(_content(resp))
        if spec is None:
            raise ProxyError(502, f"model did not return a JSON object: {err}")
    if len(json.dumps(spec)) > MAX_SPEC_BYTES:
        raise ProxyError(502, "model returned an oversized specification")
    spec.setdefault("schema_version", 1)
    spec.setdefault("source_description", description[:1200])
    return spec, model


def mock_spec(description: str) -> tuple[dict, str]:
    """Offline stand-in: returns an example spec chosen by keyword."""
    text = description.lower()
    name = "cathedral_rain.json" if any(w in text for w in ("cathedral", "church", "chapel", "statue", "rain")) \
        else "snowbound_orchard_dusk.json"
    with open(EXAMPLES_DIR / name, encoding="utf-8") as f:
        spec = json.load(f)
    spec["source_description"] = description[:1200]
    return spec, f"mock:{name}"


# --- Daily budget (hosting) ---------------------------------------------------------

class DailyBudget:
    """Usage per local calendar day, kept in a small JSON file so a cap survives
    restarts. Shared by the memory proxy and the voice director. A cap of 0
    means unlimited; without a path the count lives in memory only."""

    def __init__(self, path: "Path | str | None", caps: dict):
        self.path = Path(path) if path else None
        self.caps = {k: int(v) for k, v in caps.items()}
        self._lock = threading.Lock()
        self._day = ""
        self._used: dict = {}
        self._load()

    @staticmethod
    def today() -> str:
        return time.strftime("%Y-%m-%d")

    def _load(self) -> None:
        self._day, self._used = self.today(), {}
        if self.path and self.path.exists():
            try:
                d = json.loads(self.path.read_text(encoding="utf-8"))
                if isinstance(d, dict) and d.get("day") == self._day and isinstance(d.get("used"), dict):
                    self._used = {str(k): int(v) for k, v in d["used"].items() if isinstance(v, (int, float))}
            except (OSError, ValueError):
                pass

    def _save(self) -> None:
        if not self.path:
            return
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(json.dumps({"day": self._day, "used": self._used}), encoding="utf-8")
            os.replace(tmp, self.path)
        except OSError:
            pass

    def allow(self, key: str, amount: int = 1) -> bool:
        """Count `amount` against today's cap for `key`; False (and nothing
        counted) if it would go over."""
        with self._lock:
            if self._day != self.today():
                self._day, self._used = self.today(), {}
            cap = self.caps.get(key, 0)
            used = self._used.get(key, 0)
            if cap > 0 and used + amount > cap:
                return False
            self._used[key] = used + amount
            self._save()
            return True

    def status(self) -> dict:
        with self._lock:
            return {"day": self._day, "used": dict(self._used), "caps": dict(self.caps)}


# --- Voice dialogue (/v1/chat) ------------------------------------------------------

class RateLimiter:
    """Sliding one-minute window. Thread-safe."""

    def __init__(self, per_minute: int):
        self.per_minute = max(1, per_minute)
        self._times: list[float] = []
        self._lock = threading.Lock()

    def allow(self, now: float | None = None) -> bool:
        now = time.monotonic() if now is None else now
        with self._lock:
            self._times = [t for t in self._times if now - t < 60.0]
            if len(self._times) >= self.per_minute:
                return False
            self._times.append(now)
            return True


MOCK_CHAT_LINE = {"text": "You were not supposed to hear this part.", "to": "player",
                  "delivery": "whisper", "end": False}


def validate_chat_request(req) -> tuple[list[dict] | None, str]:
    """Return (messages, "") or (None, reason)."""
    if not isinstance(req, dict):
        return None, "body must be an object"
    messages = req.get("messages")
    if not isinstance(messages, list) or not messages:
        return None, "'messages' must be a non-empty list"
    if len(messages) > MAX_CHAT_MESSAGES:
        return None, f"at most {MAX_CHAT_MESSAGES} messages"
    out, total = [], 0
    for m in messages:
        if not isinstance(m, dict) or m.get("role") not in ("system", "user", "assistant") \
                or not isinstance(m.get("content"), str):
            return None, "each message needs a role (system/user/assistant) and string content"
        total += len(m["content"])
        out.append({"role": m["role"], "content": m["content"]})
    if total > MAX_CHAT_CHARS:
        return None, f"messages exceed {MAX_CHAT_CHARS} characters"
    return out, ""


def chat_completion(cfg: Config, messages: list[dict], max_tokens: int, temperature: float,
                    want_json: bool) -> tuple[str, str]:
    """One short completion for a voice line. Returns (content, model)."""
    body = {
        "model": cfg.dialogue_model(),
        "messages": messages,
        "temperature": min(max(temperature, 0.0), 1.5),
        "max_tokens": min(max(int(max_tokens), 16), MAX_CHAT_TOKENS),
    }
    if want_json:
        body["response_format"] = {"type": "json_object"}
    try:
        resp = _post(cfg, body)
    except ProxyError as e:
        rejected = e.status == 400 and any(w in e.message for w in ("response_format", "json_object"))
        if not (want_json and rejected):
            raise
        body.pop("response_format", None)
        resp = _post(cfg, body)
    return _content(resp), str(resp.get("model") or cfg.dialogue_model())


# --- HTTP server --------------------------------------------------------------------

class Handler(BaseHTTPRequestHandler):
    server_version = "psy-memory-proxy/1"
    cfg: Config  # set on the subclass created by make_server()
    chat_limiter: "RateLimiter"
    budget: "DailyBudget"

    def log_message(self, fmt: str, *args) -> None:  # never log bodies or headers
        log.info("%s %s", self.address_string(), fmt % args)

    def _send(self, status: int, payload: dict) -> None:
        data = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        if self.path.rstrip("/") == "/health":
            self._send(200, {"ok": True, "mock": self.cfg.mock, "model": self.cfg.model,
                             "chat_model": self.cfg.dialogue_model()})
        else:
            self._send(404, {"ok": False, "error": "not found"})

    def _read_json(self, limit: int) -> tuple[bool, object]:
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = -1
        if length < 0 or length > limit:
            self._send(413, {"ok": False, "error": f"request body must be at most {limit} bytes"})
            return False, None
        try:
            return True, json.loads(self.rfile.read(length) or b"null")
        except (json.JSONDecodeError, UnicodeDecodeError):
            self._send(400, {"ok": False, "error": "body is not JSON"})
            return False, None

    def do_POST(self) -> None:
        path = self.path.rstrip("/")
        if path == "/v1/chat":
            self._chat()
            return
        if path != "/v1/memory":
            self._send(404, {"ok": False, "error": "not found"})
            return
        ok, req = self._read_json(MAX_REQUEST_BYTES)
        if not ok:
            return
        description = req.get("description") if isinstance(req, dict) else None
        if not isinstance(description, str) or not description.strip():
            self._send(400, {"ok": False, "error": "'description' must be a non-empty string"})
            return
        description = description.strip()[:MAX_DESCRIPTION]
        if not self.cfg.mock and not self.budget.allow("memory"):
            self._send(429, {"ok": False, "error": "daily memory limit reached; the game uses its offline generator"})
            return
        try:
            spec, model = mock_spec(description) if self.cfg.mock else generate_spec(self.cfg, description)
        except ProxyError as e:
            log.warning("generation failed: %s", self.cfg.scrub(e.message))
            self._send(502 if e.status >= 400 else e.status, {"ok": False, "error": self.cfg.scrub(e.message)})
            return
        except Exception as e:  # noqa: BLE001 - never leak a traceback to the client
            log.exception("unexpected error")
            self._send(500, {"ok": False, "error": self.cfg.scrub(f"internal error: {type(e).__name__}")})
            return
        self._send(200, {"ok": True, "spec": spec, "model": model})

    def _chat(self) -> None:
        ok, req = self._read_json(MAX_CHAT_CHARS * 2 + 4096)
        if not ok:
            return
        messages, err = validate_chat_request(req)
        if messages is None:
            self._send(400, {"ok": False, "error": err})
            return
        if self.cfg.mock:
            self._send(200, {"ok": True, "content": json.dumps(MOCK_CHAT_LINE), "model": "mock"})
            return
        if not self.chat_limiter.allow():
            self._send(429, {"ok": False, "error": "chat rate limit reached; try again shortly"})
            return
        if not self.budget.allow("chat"):
            self._send(429, {"ok": False, "error": "daily chat limit reached"})
            return
        try:
            max_tokens = int(req.get("max_tokens", 120))
            temperature = float(req.get("temperature", 0.9))
        except (TypeError, ValueError):
            self._send(400, {"ok": False, "error": "max_tokens/temperature must be numbers"})
            return
        try:
            content, model = chat_completion(self.cfg, messages, max_tokens, temperature, bool(req.get("json", False)))
        except ProxyError as e:
            log.warning("chat failed: %s", self.cfg.scrub(e.message))
            self._send(502, {"ok": False, "error": self.cfg.scrub(e.message)})
            return
        except Exception as e:  # noqa: BLE001
            log.exception("unexpected chat error")
            self._send(500, {"ok": False, "error": self.cfg.scrub(f"internal error: {type(e).__name__}")})
            return
        self._send(200, {"ok": True, "content": content[:4000], "model": model})


def make_server(cfg: Config, host: str = "127.0.0.1", port: int = 8765) -> ThreadingHTTPServer:
    usage = Path(cfg.state_dir) / "usage.json" if cfg.state_dir else None
    budget = DailyBudget(usage, {"memory": cfg.daily_memory_cap, "chat": cfg.daily_chat_cap})
    handler = type("BoundHandler", (Handler,), {"cfg": cfg, "chat_limiter": RateLimiter(cfg.chat_rpm), "budget": budget})
    return ThreadingHTTPServer((host, port), handler)


def _is_loopback(host: str) -> bool:
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return host == "localhost"


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8765)
    p.add_argument("--model", default=None, help="override MEMORY_LLM_MODEL")
    p.add_argument("--mock", action="store_true", help="no LLM; return example specs")
    p.add_argument("--env-file", type=Path, default=DEFAULT_ENV_FILE,
                   help="KEY=VALUE file to load (default: tools/memory_proxy/.env); real env vars win")
    args = p.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    loaded = load_env_file(args.env_file)
    if loaded:
        log.info("loaded %s from %s", ", ".join(loaded), args.env_file)
    cfg = Config.from_env(mock=args.mock, model=args.model)
    if not cfg.mock and not cfg.api_key:
        print("No API key: put OPENROUTER_API_KEY=... in tools/memory_proxy/.env (or export it), or run with --mock.", file=sys.stderr)
        return 2
    if not _is_loopback(args.host):
        log.warning("binding to %s exposes the proxy (and your API quota) beyond this machine", args.host)
    server = make_server(cfg, args.host, args.port)
    log.info("memory proxy on http://%s:%d/v1/memory  (%s)", args.host, args.port,
             "mock" if cfg.mock else f"model {cfg.model} via {cfg.base_url}")
    log.info("voice chat on http://%s:%d/v1/chat  (model %s, %d/min)", args.host, args.port,
             cfg.dialogue_model(), cfg.chat_rpm)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
