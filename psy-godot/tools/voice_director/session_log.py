"""Structured record of one play session, plus the persistent-memory extension point.

Every world event, utterance, conversation boundary, phone call and error is
appended as one JSON object per line to .sessions/<session_id>.jsonl and kept
in bounded in-memory windows that the director uses to build agent context.
"""

from __future__ import annotations

import json
import threading
import time
from collections import deque
from pathlib import Path


class SessionLog:
    def __init__(self, directory: Path | None, session_id: str):
        self.session_id = session_id
        self.path = Path(directory) / f"{session_id}.jsonl" if directory else None
        self.events: deque = deque(maxlen=60)
        self.utterances: deque = deque(maxlen=200)
        self.records: deque = deque(maxlen=400)
        self._lock = threading.Lock()
        if self.path:
            self.path.parent.mkdir(parents=True, exist_ok=True)

    def write(self, rtype: str, **payload) -> dict:
        rec = {"type": rtype, "t": round(time.time(), 3), **payload}
        with self._lock:
            self.records.append(rec)
            if rtype == "event":
                self.events.append(payload.get("event", {}))
            elif rtype == "utterance":
                self.utterances.append(payload.get("utterance", {}))
            if self.path:
                try:
                    with open(self.path, "a", encoding="utf-8") as f:
                        f.write(json.dumps(rec, ensure_ascii=False) + "\n")
                except OSError:
                    self.path = None  # read-only disk: keep going in memory
        return rec

    def recent_events(self, n: int = 8) -> list:
        with self._lock:
            return list(self.events)[-n:]

    def recent_lines(self, n: int = 6, exclude_conversation: str = "") -> list:
        with self._lock:
            return [u for u in list(self.utterances) if u.get("conversation_id") != exclude_conversation][-n:]

    def tail(self, n: int = 100) -> list:
        with self._lock:
            return list(self.records)[-n:]


class PersistentMemory:
    """EXTENSION POINT (later milestone): what an agent remembers across game
    restarts. load() is called at session start for each agent and its text is
    added to that agent's prompt; save() receives the finished session's log."""

    name = "none"

    def load(self, agent_id: str) -> str:
        return ""

    def save(self, agent_id: str, log: SessionLog) -> None:
        pass

    def forget(self) -> None:
        """The player erased their history (Milestone 5): delete everything kept."""
        pass


class JsonFilePersistentMemory(PersistentMemory):
    """Minimal file-backed implementation: keeps the last few lines each agent
    spoke directly to the player. A stand-in until summarisation exists."""

    name = "json"

    def __init__(self, path: Path, keep: int = 4):
        self.path = Path(path)
        self.keep = keep
        self._lock = threading.Lock()

    def _read(self) -> dict:
        try:
            with open(self.path, encoding="utf-8") as f:
                d = json.load(f)
            return d if isinstance(d, dict) else {}
        except (OSError, ValueError):
            return {}

    def forget(self):
        with self._lock:
            try:
                self.path.unlink()
            except FileNotFoundError:
                pass

    def load(self, agent_id):
        lines = self._read().get(agent_id, [])
        return ("Last time you told them: " + " / ".join(lines)) if lines else ""

    def save(self, agent_id, log):
        said = [u["text"] for u in log.utterances if u.get("agent") == agent_id and u.get("to") == "player"]
        if not said:
            return
        with self._lock:
            d = self._read()
            d[agent_id] = (d.get(agent_id, []) + said)[-self.keep:]
            self.path.parent.mkdir(parents=True, exist_ok=True)
            with open(self.path, "w", encoding="utf-8") as f:
                json.dump(d, f, indent=1, ensure_ascii=False)
