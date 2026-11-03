"""Message transport between voice agents.

RelayBus is what the director talks to. Two implementations:

- MemoryRelay: in-process bus (mock mode / fallback). Same semantics.
- RelaycastRelay: a self-hosted AgentRelay (Relaycast engine) over its HTTP
  API, standard library only. Every voice is a registered Relaycast agent with
  its own token; lines are posted under that token, asides go as DMs, and the
  director reads everything back by polling (the engine's WebSocket is only a
  wake-up signal in the official SDK; polling is authoritative).

Credentials (workspace key + agent tokens) cannot be fetched again from the
engine, so they are persisted on first registration in a 0600 file that is
gitignored and never logged or sent to the game.
"""

from __future__ import annotations

import json
import logging
import os
import secrets
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from dataclasses import dataclass, field
from pathlib import Path

log = logging.getLogger("voice_director.relay")

WORLD_AGENT = "psy-world"
CH_WORLD = "psy-world"
CH_VOICES = "psy-voices"
CHANNELS = (CH_WORLD, CH_VOICES)
MAX_TEXT = 2000


class RelayError(Exception):
    def __init__(self, message: str, status: int = 0, retry_after: float = 0.0):
        super().__init__(message)
        self.status = status
        self.retry_after = retry_after


@dataclass
class RelayMessage:
    id: str
    sender: str
    text: str
    channel: str = ""          # channel name, or "" for a DM
    to: str = ""               # DM recipient
    data: dict = field(default_factory=dict)
    created_at: str = ""


class RelayBus:
    name = "relay"

    def setup(self, agent_names: list[str], channels: tuple = CHANNELS) -> None:
        raise NotImplementedError

    def post(self, agent: str, channel: str, text: str, data: dict | None = None) -> str:
        raise NotImplementedError

    def dm(self, agent: str, to: str, text: str, data: dict | None = None) -> str:
        raise NotImplementedError

    def poll(self) -> list[RelayMessage]:
        raise NotImplementedError

    def status(self) -> dict:
        return {"mode": self.name}

    def close(self) -> None:
        pass


class MemoryRelay(RelayBus):
    """In-process relay with the same contract as RelaycastRelay."""

    name = "memory"

    def __init__(self):
        self._lock = threading.Lock()
        self._queue: list[RelayMessage] = []
        self._agents: set[str] = set()
        self._counter = 0
        self.history: list[RelayMessage] = []

    def setup(self, agent_names, channels=CHANNELS):
        with self._lock:
            self._agents.update(agent_names)

    def _add(self, msg: RelayMessage) -> str:
        with self._lock:
            if msg.sender not in self._agents:
                raise RelayError(f"unknown agent {msg.sender}")
            self._counter += 1
            msg.id = f"m{self._counter}"
            msg.created_at = time.strftime("%Y-%m-%dT%H:%M:%S")
            self._queue.append(msg)
            self.history.append(msg)
            del self.history[:-500]
            return msg.id

    def post(self, agent, channel, text, data=None):
        return self._add(RelayMessage("", agent, text[:MAX_TEXT], channel=channel, data=dict(data or {})))

    def dm(self, agent, to, text, data=None):
        return self._add(RelayMessage("", agent, text[:MAX_TEXT], to=to, data=dict(data or {})))

    def poll(self):
        with self._lock:
            out, self._queue = self._queue, []
            return out

    def status(self):
        return {"mode": self.name, "agents": len(self._agents), "messages": len(self.history)}


class RelaycastRelay(RelayBus):
    name = "relaycast"

    def __init__(self, base_url: str, workspace: str, cred_path: Path, timeout: float = 5.0):
        if not (base_url.startswith("http://") or base_url.startswith("https://")):
            raise RelayError("RELAY_BASE_URL must start with http:// or https://")
        self.base_url = base_url.rstrip("/")
        self.workspace_base = workspace
        self.cred_path = Path(cred_path)
        self.timeout = timeout
        self.creds: dict = {}
        self._cursors: dict[str, str] = {}
        self._seen: list[str] = []
        self._seen_set: set[str] = set()
        self._lock = threading.Lock()
        self.failures = 0
        self.last_error = ""
        self.posted = 0
        self.received = 0

    # --- HTTP -------------------------------------------------------------------------
    def _request(self, method: str, path: str, token: str | None = None, body: dict | None = None,
                 query: dict | None = None, idempotent: bool = True):
        url = self.base_url + path
        if query:
            url += "?" + urllib.parse.urlencode({k: v for k, v in query.items() if v not in (None, "")})
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(url, data=data, method=method)
        req.add_header("Accept", "application/json")
        if data is not None:
            req.add_header("Content-Type", "application/json")
            if idempotent:
                req.add_header("Idempotency-Key", str(uuid.uuid4()))
        if token:
            req.add_header("Authorization", f"Bearer {token}")
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as r:
                raw = r.read(1024 * 1024)
        except urllib.error.HTTPError as e:
            with e:
                detail = e.read(2000).decode("utf-8", "replace")
            retry = float(e.headers.get("Retry-After", "0") or 0) if e.headers else 0.0
            code = ""
            try:
                code = json.loads(detail).get("error", {}).get("code", "")
            except (ValueError, AttributeError):
                pass
            raise RelayError(f"{method} {path}: HTTP {e.code} {code}".strip(), e.code, retry) from None
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            raise RelayError(f"{method} {path}: unreachable ({getattr(e, 'reason', e)})") from None
        try:
            env = json.loads(raw or b"{}")
        except ValueError:
            raise RelayError(f"{method} {path}: non-JSON reply") from None
        if isinstance(env, dict) and env.get("ok") is False:
            err = env.get("error") or {}
            raise RelayError(f"{method} {path}: {err.get('code', 'error')}")
        return env.get("data") if isinstance(env, dict) and "data" in env else env

    # --- Credentials ------------------------------------------------------------------
    def _load_creds(self) -> None:
        try:
            with open(self.cred_path, encoding="utf-8") as f:
                c = json.load(f)
        except (OSError, ValueError):
            c = {}
        if c.get("base_url") == self.base_url and c.get("workspace_base") == self.workspace_base:
            self.creds = c
        else:
            self.creds = {}

    def _save_creds(self) -> None:
        self.cred_path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.cred_path.with_suffix(".tmp")
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(self.creds, f, indent=1)
        os.replace(tmp, self.cred_path)
        os.chmod(self.cred_path, 0o600)

    def _token(self, agent: str) -> str:
        a = self.creds.get("agents", {}).get(agent)
        if not a:
            raise RelayError(f"agent {agent} is not registered")
        return a["token"]

    # --- RelayBus ---------------------------------------------------------------------
    def setup(self, agent_names, channels=CHANNELS):
        self._request("GET", "/health")
        self._load_creds()
        if not self.creds.get("api_key"):
            # A fresh, uniquely named workspace: its key is only returned once.
            name = f"{self.workspace_base}-{secrets.token_hex(3)}"
            # The engine rejects anonymous idempotent creates unless configured for them.
            ws = self._request("POST", "/v1/workspaces", body={"name": name}, idempotent=False)
            self.creds = {"base_url": self.base_url, "workspace_base": self.workspace_base, "workspace": name,
                          "workspace_id": ws.get("workspace_id", ""), "api_key": ws["api_key"], "agents": {}}
            self._save_creds()
            log.info("created relay workspace %s", name)
        key = self.creds["api_key"]
        agents = self.creds.setdefault("agents", {})
        for name in agent_names:
            if name in agents:
                continue
            try:
                a = self._request("POST", "/v1/agents", token=key,
                                  body={"name": name, "type": "agent", "metadata": {"game": "psy-godot"}})
            except RelayError as e:
                if e.status == 409:
                    raise RelayError(f"agent {name} exists but its token was lost; delete {self.cred_path.name} "
                                     "to start a new workspace") from None
                raise
            agents[name] = {"id": a.get("id", ""), "token": a["token"]}
            self._save_creds()
        for ch in channels:
            try:
                self._request("POST", "/v1/channels", token=key, body={"name": ch, "topic": "psy-godot voices"})
            except RelayError as e:
                if e.status not in (409,):
                    raise
            for name in agent_names:
                try:
                    self._request("POST", f"/v1/channels/{ch}/join", token=self._token(name), body={})
                except RelayError as e:
                    if e.status not in (409,):
                        raise
            # Start reading after whatever is already there.
            latest = self._request("GET", f"/v1/channels/{ch}/messages", token=key, query={"limit": 1})
            items = latest if isinstance(latest, list) else (latest or {}).get("messages", [])
            if items:
                self._cursors[ch] = str(items[-1].get("id", ""))
        self.failures = 0

    def post(self, agent, channel, text, data=None):
        res = self._request("POST", f"/v1/channels/{channel}/messages", token=self._token(agent),
                            body={"text": text[:MAX_TEXT], "data": data or {}})
        self.posted += 1
        mid = str((res or {}).get("id", "")) if isinstance(res, dict) else ""
        return mid

    def dm(self, agent, to, text, data=None):
        res = self._request("POST", "/v1/dm", token=self._token(agent),
                            body={"to": to, "text": text[:MAX_TEXT], "data": data or {}})
        self.posted += 1
        msg = (res or {}).get("message", {}) if isinstance(res, dict) else {}
        return str(msg.get("id", ""))

    def _remember(self, mid: str) -> bool:
        if not mid or mid in self._seen_set:
            return False
        self._seen.append(mid)
        self._seen_set.add(mid)
        if len(self._seen) > 4000:
            for old in self._seen[:2000]:
                self._seen_set.discard(old)
            del self._seen[:2000]
        return True

    def poll(self):
        out: list[RelayMessage] = []
        key = self.creds.get("api_key", "")
        with self._lock:
            for ch in CHANNELS:
                items = self._request("GET", f"/v1/channels/{ch}/messages", token=key,
                                      query={"after": self._cursors.get(ch, ""), "limit": 50})
                items = items if isinstance(items, list) else (items or {}).get("messages", [])
                items = sorted(items, key=lambda m: str(m.get("created_at", "")))
                for m in items:
                    mid = str(m.get("id", ""))
                    self._cursors[ch] = mid or self._cursors.get(ch, "")
                    if self._remember(mid):
                        out.append(_normalize(m, channel=ch))
            # Direct messages arrive in each recipient's durable delivery queue.
            for name, a in self.creds.get("agents", {}).items():
                items = self._request("GET", "/v1/deliveries", token=a["token"], query={"limit": 50})
                items = items if isinstance(items, list) else (items or {}).get("items", (items or {}).get("deliveries", []))
                for d in items or []:
                    msg = d.get("message") or {}
                    if d.get("status") in ("acked",):
                        continue
                    try:
                        self._request("POST", f"/v1/deliveries/{d.get('id')}/ack", token=a["token"], body={})
                    except RelayError:
                        pass
                    if msg.get("channel_name") in CHANNELS:
                        continue  # channel traffic is read from the channels above
                    if self._remember(str(msg.get("id", ""))):
                        out.append(_normalize(msg, to=name))
        self.received += len(out)
        return out

    def status(self):
        return {"mode": self.name, "base_url": self.base_url, "workspace": self.creds.get("workspace", ""),
                "agents": len(self.creds.get("agents", {})), "posted": self.posted, "received": self.received,
                "failures": self.failures, "last_error": self.last_error}


def _normalize(m: dict, channel: str = "", to: str = "") -> RelayMessage:
    data = m.get("data") or m.get("metadata") or {}
    if not isinstance(data, dict):
        data = {}
    return RelayMessage(
        id=str(m.get("id", "")),
        sender=str(m.get("agent_name") or m.get("from") or m.get("sender") or ""),
        text=str(m.get("text", "")),
        channel=channel or str(m.get("channel_name", "") or ""),
        to=to,
        data=data,
        created_at=str(m.get("created_at", "")),
    )
