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
    GET  /health      -> {"ok": true, "mock": bool, "model": "..."}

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

log = logging.getLogger("memory_proxy")

SYSTEM_PROMPT = """\
You design explorable 3D scenes for a psychological horror game. The player \
describes an imagined memory; you convert it into ONE JSON object that follows \
the provided JSON Schema (schema_version 1). The game builds the scene \
procedurally from your JSON. It is data, never code.

Rules:
- Output only the JSON object. No prose, no markdown fences.
- Use only the enum values listed in the schema. If something in the memory has \
no matching object kind, use the closest kind and give it a descriptive "name".
- Do not invent fields. Omit any field you do not need; defaults are sensible.
- Coordinates are metres relative to the centre of the layout, floor at y=0. \
-z is the far end the player first looks toward; +z is behind the player's \
starting point. Prefer placement modes (rows, ring, along_walls, path, center, \
scatter) over explicit positions.
- Budgets: at most 48 object entries, 300 object instances in total and 12 \
lights (light-emitting objects count as lights).
- Interiors: hall, room, corridor, cave. Exteriors: field, courtyard, shore. \
A ruined building with holes in its roof uses roof kind "broken".
- Interaction messages are what the player is told when they press E: second \
person, one or two short sentences, quietly unsettling, specific to the memory. \
Give interesting objects an interaction; toggle_light only for candle, \
candelabra, chandelier, lantern, lamp_post, bonfire; open only for door, crate.
- Use behaviours sparingly and meaningfully (e.g. watch_player for things that \
watch, sway for swings and trees).
- Put the player's original words in source_description. Give a short, evocative title.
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
    schema: dict = field(default_factory=dict)

    @staticmethod
    def from_env(mock: bool = False, model: str | None = None) -> "Config":
        return Config(
            base_url=os.environ.get("MEMORY_LLM_BASE_URL", DEFAULT_BASE_URL).rstrip("/"),
            api_key=os.environ.get("OPENROUTER_API_KEY") or os.environ.get("MEMORY_LLM_API_KEY", ""),
            model=model or os.environ.get("MEMORY_LLM_MODEL", DEFAULT_MODEL),
            timeout=float(os.environ.get("MEMORY_LLM_TIMEOUT", "120")),
            mock=mock,
            referer=os.environ.get("MEMORY_LLM_REFERER", ""),
            schema=load_schema(),
        )

    def scrub(self, text: str) -> str:
        """Remove the API key from any text that might be logged or returned."""
        if self.api_key:
            text = text.replace(self.api_key, "[redacted]")
        return text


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


def generate_spec(cfg: Config, description: str) -> tuple[dict, str]:
    """Ask the LLM for a specification. Returns (spec, model)."""
    messages = [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": "The player's memory, in their own words:\n\n" + description},
    ]
    body = {
        "model": cfg.model,
        "messages": messages,
        "temperature": 0.7,
        "max_tokens": 6000,
        "response_format": {
            "type": "json_schema",
            "json_schema": {"name": "memory_scene", "strict": False, "schema": cfg.schema},
        },
    }
    try:
        resp = _post(cfg, body)
    except ProxyError as e:
        # Not every model supports schema-constrained output; fall back to plain JSON mode.
        if e.status == 400 and ("response_format" in e.message or "json_schema" in e.message or "schema" in e.message):
            log.info("model rejected json_schema output; retrying with json_object")
            body["response_format"] = {"type": "json_object"}
            body["messages"] = messages + [{"role": "system", "content": "JSON Schema:\n" + json.dumps(cfg.schema)}]
            resp = _post(cfg, body)
        else:
            raise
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


# --- HTTP server --------------------------------------------------------------------

class Handler(BaseHTTPRequestHandler):
    server_version = "psy-memory-proxy/1"
    cfg: Config  # set on the subclass created by make_server()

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
            self._send(200, {"ok": True, "mock": self.cfg.mock, "model": self.cfg.model})
        else:
            self._send(404, {"ok": False, "error": "not found"})

    def do_POST(self) -> None:
        if self.path.rstrip("/") != "/v1/memory":
            self._send(404, {"ok": False, "error": "not found"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = -1
        if length < 0 or length > MAX_REQUEST_BYTES:
            self._send(413, {"ok": False, "error": f"request body must be at most {MAX_REQUEST_BYTES} bytes"})
            return
        try:
            req = json.loads(self.rfile.read(length) or b"null")
        except (json.JSONDecodeError, UnicodeDecodeError):
            self._send(400, {"ok": False, "error": "body is not JSON"})
            return
        description = req.get("description") if isinstance(req, dict) else None
        if not isinstance(description, str) or not description.strip():
            self._send(400, {"ok": False, "error": "'description' must be a non-empty string"})
            return
        description = description.strip()[:MAX_DESCRIPTION]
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


def make_server(cfg: Config, host: str = "127.0.0.1", port: int = 8765) -> ThreadingHTTPServer:
    handler = type("BoundHandler", (Handler,), {"cfg": cfg})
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
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
