# psy

A first-person psychological horror game made in Godot 4.7. You wake in a Victorian bedroom. Wind your wristwatch and every blink tears you between the bedroom and a stormy Midwestern prairie, where something in the grass comes closer each time you close your eyes.

Voices that only you can hear talk to each other, react to what you do, and sometimes ring you on a telephone. Each one is an AI agent. When the phone rings you describe an imagined place, and that description becomes a memory you can walk into.

Everything is procedural: no 3D models, textures or audio files ship with the game. The AI parts are **optional**. With no keys and no services running, the game is fully playable: the voices fall back to scripted lines with placeholder audio and subtitles, and memories come from an offline generator.

| Milestone | What it adds |
|---|---|
| 1 | Bedroom, prairie, first-person controls, psychedelic effects, blinking between worlds, the approaching figure |
| 2 | AI-generated memories: a description becomes an explorable 3D scene, entered through a painting, that slowly falls apart |
| 3A | Autonomous AI voices over AgentRelay, text-to-speech, 3D voice audio, a provisional in-game phone call that feeds memory generation |
| 3B | The Operator can ring your **real phone** through a spare phone paired with the computer over Bluetooth (opt-in per call). What you say becomes the memory behind the painting. Fully testable without a phone through a simulated telephone. A Twilio provider is included but is outside 3B and untested on a live call. |

---

## Contents

1. [Quick start (no API keys)](#1-quick-start-no-api-keys)
2. [How the pieces fit](#2-how-the-pieces-fit)
3. [Requirements](#3-requirements)
4. [API keys](#4-api-keys)
5. [Setup: Linux](#5-setup-linux)
6. [Setup: macOS](#6-setup-macos)
7. [Setup: Windows](#7-setup-windows)
8. [Optional: AgentRelay (Relaycast) for the voices](#8-optional-agentrelay-relaycast-for-the-voices)
9. [Playing](#9-playing)
10. [Configuration reference](#10-configuration-reference)
11. [Tests](#11-tests)
12. [Troubleshooting](#12-troubleshooting)
13. [Security notes](#13-security-notes)
14. [Optional: real telephone calls (a paired phone, or Twilio)](#14-optional-real-telephone-calls-a-paired-phone-or-twilio)
15. [Optional: local voices (Breeze TTS 2)](#15-optional-local-voices-breeze-tts-2)

---

## 1. Quick start (no API keys)

1. Install **Godot 4.7** (the standard build, not .NET) from <https://godotengine.org/download>.
2. Clone the repository:
   ```sh
   git clone https://github.com/Solus-QE/psy.git
   ```
3. Open Godot, choose **Import**, and select `psy/psy-godot/project.godot`.
4. Press **F5**.

That is the whole game, offline. Everything below is about the optional AI services.

---

## 2. How the pieces fit

```
Godot game (holds no API keys)
 ├─ HTTP ─▶ tools/memory_proxy      :8765   LLM proxy: memories (/v1/memory) + voice dialogue (/v1/chat)
 │                                           └─▶ OpenRouter (or any OpenAI-compatible API)
 └─ HTTP ─▶ tools/voice_director    :8766   the AI voices: agents, conversations, limits, text-to-speech
                                             ├─▶ memory proxy /v1/chat   (what the voices say)
                                             ├─▶ AgentRelay / Relaycast :8787  (how the voices talk to each other; optional)
                                             ├─▶ Gemini TTS or OpenRouter audio (how they sound; optional)
                                             └─▶ real telephone (optional): a spare phone paired over Bluetooth, or a simulator
                                                  (Twilio, outside 3B: phone gateway :8767 is the only port a tunnel exposes)
```

| Service | Needed for | Without it |
|---|---|---|
| **memory proxy** (Python, stdlib only) | LLM-written memories and voice dialogue | Offline memory generator and scripted voice lines |
| **voice director** (Python, stdlib only; the Gemini SDK is optional) | AI voices that talk to each other and react to the game | Offline scripted voices |
| **Relaycast engine** (Node.js) | Voices exchanging messages through AgentRelay | In-memory message bus, same behaviour |
| **Gemini or OpenRouter TTS** | Real spoken voices | Placeholder "murmur" voices with subtitles |
| **A spare phone paired over Bluetooth** (optional, section 14.1) | The Operator calling your real phone | The call happens inside the game (typed) |

The game finds the services by itself and retries every 20 seconds, so you can start them in any order, even while the game is running.

---

## 3. Requirements

| Tool | Version | Used for |
|---|---|---|
| Godot | **4.7** (standard) | the game |
| Python | **3.10 or newer** | memory proxy, voice director, tests |
| uv *(recommended)* or pip | any recent | installing the Gemini SDK into a local virtual environment |
| Node.js | **22 LTS** | only for the optional Relaycast engine. Its SQLite module does not build on newer Node majors. |

No system-wide Python packages are needed. The proxy and the director use only the standard library. The Gemini SDK goes into a project-local virtual environment.

---

## 4. API keys

The game never sees a key. Keys go in `.env` files read by the local services. Those files are gitignored; **never commit them**.

| Key | Get it at | Used by | What for |
|---|---|---|---|
| `OPENROUTER_API_KEY` | <https://openrouter.ai/keys> | memory proxy (and the voice director for OpenRouter TTS) | memory generation, voice dialogue, optional `gpt-audio-mini` TTS |
| `GEMINI_API_KEY` | <https://aistudio.google.com> → *Get API key* | voice director | Gemini text-to-speech (recommended voice quality) |
| `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN` *(optional)* | <https://console.twilio.com> front page | voice director | only for real phone calls through Twilio (outside 3B; the Bluetooth phone needs no key, section 14) |

> **Gemini TTS and quotas:** free-tier keys allow only a few TTS requests per minute. You will hear real voices for a few lines, then murmurs while the director waits out the limit. For continuous voices, enable billing on the key's Google Cloud project; the same key then gets the higher limits.

### Where the keys go

**`psy-godot/tools/memory_proxy/.env`**

Copy it from `.env.example` in the same folder:

```ini
OPENROUTER_API_KEY=sk-or-...
# Model for memories (default openrouter/auto). Pick one with structured outputs.
MEMORY_LLM_MODEL=deepseek/deepseek-v4.1-flash
# Optional: a cheaper/faster model just for voice dialogue (default = MEMORY_LLM_MODEL)
# VOICE_LLM_MODEL=
```

**`psy-godot/tools/voice_director/.env`**

Copy it from `.env.example` in the same folder:

```ini
VOICE_TTS_PROVIDER=gemini            # gemini | openrouter | mock
GEMINI_API_KEY=...
# With a small (free) quota, voice only the lines aimed at you:
# VOICE_TTS_TIERS=flash
```

The director also reads `tools/memory_proxy/.env`, so `OPENROUTER_API_KEY` only needs to be in one place. Real environment variables override both files.

---

## 5. Setup: Linux

```sh
# 1. Tools (pick your distro's package manager)
#    Arch:          sudo pacman -S godot python uv
#    Debian/Ubuntu: sudo apt install python3 python3-venv     (Godot: download from godotengine.org or use Flatpak)
#    Fedora:        sudo dnf install python3                   (Godot: godotengine.org or Flatpak)
#    uv (any distro): curl -LsSf https://astral.sh/uv/install.sh | sh

# 2. Code
git clone https://github.com/Solus-QE/psy.git
cd psy/psy-godot

# 3. Keys (see section 4)
cp tools/memory_proxy/.env.example   tools/memory_proxy/.env
cp tools/voice_director/.env.example tools/voice_director/.env
nano tools/memory_proxy/.env          # OPENROUTER_API_KEY=...
nano tools/voice_director/.env        # VOICE_TTS_PROVIDER=gemini, GEMINI_API_KEY=...

# 4. Gemini SDK (only for VOICE_TTS_PROVIDER=gemini), into a local venv
uv venv tools/voice_director/.venv
uv pip install --python tools/voice_director/.venv/bin/python -r tools/voice_director/requirements-tts.txt
#   without uv:
#   python3 -m venv tools/voice_director/.venv
#   tools/voice_director/.venv/bin/pip install -r tools/voice_director/requirements-tts.txt
```

**Run.** Use one terminal per service, all from `psy/psy-godot`:

```sh
# Terminal 1: LLM proxy
python3 tools/memory_proxy/memory_proxy.py

# Terminal 2 (optional): AgentRelay engine, see section 8
tools/voice_director/start_relay.sh

# Terminal 3: voice director (use the venv's Python if you want Gemini TTS)
tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py
#   add --relay relaycast if terminal 2 is running
#   without the venv:  python3 tools/voice_director/voice_director.py   (OpenRouter or mock TTS)

# The game: open psy-godot in the Godot editor and press F5, or:
godot --path .
```

---

## 6. Setup: macOS

```sh
# 1. Tools (Homebrew: https://brew.sh)
brew install --cask godot
brew install python uv
#   Node 22 for the optional relay:  brew install node@22

# 2. Code
git clone https://github.com/Solus-QE/psy.git
cd psy/psy-godot

# 3. Keys (see section 4)
cp tools/memory_proxy/.env.example   tools/memory_proxy/.env
cp tools/voice_director/.env.example tools/voice_director/.env
open -e tools/memory_proxy/.env       # opens in TextEdit; or use nano
open -e tools/voice_director/.env

# 4. Gemini SDK (optional), into a local venv
uv venv tools/voice_director/.venv
uv pip install --python tools/voice_director/.venv/bin/python -r tools/voice_director/requirements-tts.txt
```

Files whose names start with a dot are hidden in Finder; press **Cmd+Shift+.** to show them.

**Run.** This is the same as Linux. The Godot binary lives inside the app bundle:

```sh
python3 tools/memory_proxy/memory_proxy.py                                    # terminal 1
tools/voice_director/start_relay.sh                                           # terminal 2 (optional)
tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py  # terminal 3
/Applications/Godot.app/Contents/MacOS/Godot --path .                         # or open the project and press F5
```

The first time a service starts, macOS may ask whether Python may accept incoming connections. The services only listen on `127.0.0.1`, so you can choose either answer.

---

## 7. Setup: Windows

Use **PowerShell**.

```powershell
# 1. Tools
winget install GodotEngine.GodotEngine
winget install Python.Python.3.12
winget install astral-sh.uv
#   Node 22 for the optional relay:  winget install OpenJS.NodeJS.LTS
#   (or download Godot from godotengine.org; use the *_console.exe build for command-line runs)

# 2. Code
git clone https://github.com/Solus-QE/psy.git
cd psy\psy-godot

# 3. Keys (see section 4)
Copy-Item tools\memory_proxy\.env.example   tools\memory_proxy\.env
Copy-Item tools\voice_director\.env.example tools\voice_director\.env
notepad tools\memory_proxy\.env
notepad tools\voice_director\.env

# 4. Gemini SDK (optional), into a local venv
uv venv tools\voice_director\.venv
uv pip install --python tools\voice_director\.venv\Scripts\python.exe -r tools\voice_director\requirements-tts.txt
#   without uv:
#   py -3 -m venv tools\voice_director\.venv
#   tools\voice_director\.venv\Scripts\pip install -r tools\voice_director\requirements-tts.txt
```

**Run.** Use one PowerShell window per service, all from `psy\psy-godot`:

```powershell
# Window 1: LLM proxy
py -3 tools\memory_proxy\memory_proxy.py

# Window 2 (optional): AgentRelay engine (start_relay.sh is a bash script; see section 8)

# Window 3: voice director
tools\voice_director\.venv\Scripts\python.exe tools\voice_director\voice_director.py
#   add --relay relaycast if window 2 is running

# The game: open psy-godot in Godot and press F5
```

Notes for Windows:

- To set a variable for one session instead of using a `.env` file: `$env:GEMINI_API_KEY = "..."`
- Windows Defender Firewall may ask about Python or Node. All services bind to `127.0.0.1` (local only), except the Relaycast engine (see [Security notes](#13-security-notes)).
- If `py` is not found, use `python`.

---

## 8. Optional: AgentRelay (Relaycast) for the voices

[AgentRelay](https://github.com/AgentWorkforce/relay) is an open-source messaging system for AI agents. Its messaging server is the **Relaycast engine** (`@relaycast/engine`), and that engine is the only part this project uses: the voice director talks to its HTTP API directly. You don't need the `agent-relay` CLI or its SDK.

Without it, the voices use an in-memory message bus with identical behaviour. With it, every voice is a registered AgentRelay agent with its own token, lines go through relay channels (`#psy-world`, `#psy-voices`) and private asides are direct messages, so you can watch or join the conversation with other AgentRelay tools.

**Install the engine once**, in a folder outside the repo. It needs Node 22.

```sh
mkdir ~/relaycast && cd ~/relaycast          # Windows: mkdir $HOME\relaycast; cd $HOME\relaycast
npm init -y
npm install @relaycast/engine@12.3.0
```

**Start it**, using its own database so it never touches other workspaces.

Linux and macOS:

```sh
cd psy/psy-godot
tools/voice_director/start_relay.sh        # port 8787, DB in tools/voice_director/.relay/psy.db
#   engine somewhere else?  RELAYCAST_HOME=/path/to/relaycast tools/voice_director/start_relay.sh
#   a specific Node 22?      RELAYCAST_NODE=/path/to/node22/bin/node tools/voice_director/start_relay.sh
```

Windows (PowerShell, from `psy\psy-godot`):

```powershell
New-Item -ItemType Directory -Force tools\voice_director\.relay | Out-Null
node $HOME\relaycast\node_modules\@relaycast\engine\dist\bin\serve.js --db tools\voice_director\.relay\psy.db --port 8787
```

Then start the director with `--relay relaycast`, or set `VOICE_RELAY_MODE=relaycast` in its `.env`. On first start it creates a workspace (`psy-voices-xxxxxx`) and registers the agents. Their tokens are saved in `tools/voice_director/.relay/credentials.json`, which is gitignored and private. If the relay goes down mid-game, the director switches to the in-memory bus automatically and says so in the F7 panel.

---

## 9. Playing

| Input | Action |
|---|---|
| WASD / arrows · Shift · Space | move · sprint · jump |
| Mouse | look (click the window to capture the mouse) |
| E | interact |
| Q | raise/lower the wristwatch; **E while raised winds it** |
| Left mouse | blink |
| E / X while the phone rings | answer / let it ring |
| Esc | pause menu: resume, restart, quit, **audio settings** |
| F3 · F4 · F6 · F7 · F8 | dev builds: debug overlay · wind the watch instantly · memory generator · voice panel · force the ending |

- **Audio settings** (Esc): Master, Ambience & effects, Voices, Telephone, plus "lower ambience while voices speak". Saved to the Godot user folder (`settings.cfg`).
- **The phone** rings once per session, a few seconds after you have wound the watch and blinked between worlds three times, provided no memory is loaded. Answer it, describe a place, and walk into it through the landscape painting.
- **F6** generates a memory from a description you type.
- **F7** shows which voice is speaking, the service status (relay, LLM, TTS, budgets) and errors. It can trigger events, make a voice speak to you, mute voices, and test the phone and memory pipeline.

More detail: [`psy-godot/docs/ARCHITECTURE.md`](psy-godot/docs/ARCHITECTURE.md), [`docs/MEMORY_SYSTEM.md`](psy-godot/docs/MEMORY_SYSTEM.md), [`docs/VOICE_SYSTEM.md`](psy-godot/docs/VOICE_SYSTEM.md).

---

## 10. Configuration reference

**Game** (environment variable, or `--voice-url=` on the command line)

| Variable | Default |
|---|---|
| `PSY_MEMORY_PROXY_URL` | `http://127.0.0.1:8765/v1/memory` |
| `PSY_VOICE_DIRECTOR_URL` | `http://127.0.0.1:8766` |

The game's voice tunables are in `psy-godot/config/voice_config.tres`, which you can edit in the Godot inspector: event throttles, overlap, subtitles, and when the phone rings. The gameplay tunables are in `config/game_config.tres`.

**Memory proxy** (`tools/memory_proxy/.env`)

| Variable | Default | |
|---|---|---|
| `OPENROUTER_API_KEY` (or `MEMORY_LLM_API_KEY`) | | required unless `--mock` |
| `MEMORY_LLM_MODEL` | `openrouter/auto` | memories |
| `VOICE_LLM_MODEL` | `MEMORY_LLM_MODEL` | voice dialogue |
| `MEMORY_LLM_BASE_URL` | `https://openrouter.ai/api/v1` | any OpenAI-compatible API |
| `MEMORY_LLM_RESPONSE_FORMAT` | `json_object` | `json_schema` / `none` |
| `MEMORY_LLM_TIMEOUT`, `VOICE_CHAT_RPM` | 120, 40 | |

**Voice director** (`tools/voice_director/.env`; see `.env.example` for all options)

| Variable | Default | |
|---|---|---|
| `VOICE_TTS_PROVIDER` | `mock` | `gemini`, `openrouter`, `breeze` (local, section 15), `mock` |
| `GEMINI_API_KEY` | | Gemini TTS |
| `VOICE_TTS_MODEL` / `VOICE_TTS_LITE_MODEL` | `gemini-3.8-flash-tts` / `gemini-3.8-flash-lite-tts` | Flash for important lines, Flash-Lite for background |
| `VOICE_TTS_OPENROUTER_MODEL` | `openai/gpt-audio-mini` | OpenRouter TTS |
| `VOICE_TTS_TIERS` | `flash,lite` | Which lines get real speech. Every line is either **flash** (spoken to you, phone calls, a conversation's first line) or **lite** (voices talking to each other, murmurs elsewhere). `flash` saves quota: background lines play placeholder sounds, but their subtitles still show. Leaving it out, or writing `flash,lite`, voices everything. |
| `VOICE_TTS_FALLBACK` | `none` | `breeze`: voice a line locally when Gemini is rate limited or failing (section 15) |
| `VOICE_TTS_RPM`, `VOICE_TTS_SESSION_CHARS` | 10, 20000 | TTS budget |
| `VOICE_RELAY_MODE` | `memory` | `relaycast` to use AgentRelay |
| `RELAY_BASE_URL`, `RELAY_WORKSPACE` | `http://127.0.0.1:8787`, `psy-voices` | |
| `VOICE_LLM_URL` | `http://127.0.0.1:8765/v1/chat` | the memory proxy |
| `VOICE_LLM_RPM`, `VOICE_LLM_SESSION_CAP`, `VOICE_MAX_TOKENS` | 20, 300, 180 | dialogue budget |
| `VOICE_PERSISTENT_MEMORY` | `none` | `json` = voices remember lines across restarts (basic) |
| `VOICE_PHONE_PROVIDER` | `none` | `bluetooth`, `twilio` or `sim` (section 14); same as `--phone` |
| `PHONE_ALLOWED_NUMBERS` | | comma-separated numbers the game may call; set it to your own |
| `PHONE_MIN_INTERVAL`, `PHONE_MAX_CALLS_PER_HOUR` | 300, 3 | call limits |
| `PHONE_RING_TIMEOUT`, `PHONE_MAX_CALL_SECONDS` | 20 (Bluetooth) / 25, 180 | |
| `PHONE_GEMINI_WAIT` | 20 | seconds a phone line waits for its voice before the call gives up |

Useful flags: `--mock` (both services, no network), `--relay`, `--llm proxy|mock`, `--tts gemini|openrouter|breeze|mock`, `--tts-fallback none|breeze`, `--phone none|sim|twilio|bluetooth`, `--port`.

**Gemini models.** Flash and Flash-Lite have separate quotas. If the flash model stalls or is rate limited, which is what an exhausted flash quota looks like, that line and the next two minutes of flash lines use Flash-Lite instead. `curl http://127.0.0.1:8766/health` shows this as `tts.flash_downgraded_for`.

---

## 11. Tests

Run these from `psy/psy-godot`. On Windows use `py -3` and the Godot `*_console.exe`. On macOS use `/Applications/Godot.app/Contents/MacOS/Godot`.

```sh
python3 -m unittest discover -s tools/memory_proxy   -p "test_*.py"
python3 -m unittest discover -s tools/voice_director -p "test_*.py"

godot --headless --path . -- --smoke-test     # Milestone 1 playthrough
godot --headless --path . -- --memory-test    # Milestone 2 memories
godot --headless --path . -- --voice-test     # Milestone 3A: watch -> voices -> event -> phone -> memory
godot --headless --path . -- --voice-test --voice-url=http://127.0.0.1:8766   # against a running director
godot --headless --path . -- --phone-test     # Milestone 3B, offline: mock call -> blackout -> memory
# Milestone 3B against the simulated telephone (no account, no network):
PHONE_SIM_TIME_SCALE=0.1 python3 tools/voice_director/voice_director.py --mock --phone sim --port 8796 --env-file /dev/null &
godot --headless --path . -- --phone-test --voice-url=http://127.0.0.1:8796
# with the twilio SDK installed (section 14), the phone tests also cover the Twilio REST calls,
# signed webhooks and the ConversationRelay WebSocket:
tools/voice_director/.venv/bin/python -m unittest discover -s tools/voice_director -p "test_*.py"
```

Each command exits with 0 on success. Add `--screenshots=/absolute/dir` (without `--headless`) to save pictures. Windowed runs play sound.

---

## 12. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Voices only **murmur** | No real TTS. Press F7: if *Backend: offline*, the director is not running or not reachable. If *TTS: (placeholder audio)*, check `VOICE_TTS_PROVIDER`, the key, and for Gemini that you started the director with the **venv's** Python. If it worked for a few lines and then stopped, you hit the provider's rate limit (see the Gemini note in section 4, or set `VOICE_TTS_TIERS=flash`). A single stalled Gemini request (over `VOICE_TTS_TIMEOUT`) only skips that line; two in a row pause TTS for 15 s. `curl http://127.0.0.1:8766/health` shows `tts.last_error` and `paused_for`. |
| The phone never offers to ring your real phone | `curl http://127.0.0.1:8766/v1/phone`: `reason` says what is missing (provider, SDK, credentials, `PHONE_PUBLIC_URL`, Gemini TTS, no Bluetooth phone connected). |
| On a real call the Operator **says nothing**, and the call ends with "Gemini TTS did not answer" | Her voice didn't arrive in time. Gemini TTS was stalled or out of quota. With **Answer here instead** you still see her lines, with placeholder sound. The director now switches to Flash-Lite automatically. If both models are out, wait for the quota to reset. `curl http://127.0.0.1:8766/health` shows `tts.last_error`. |
| `OSError: [Errno 98] Address already in use` when starting the director | Another director is still running, possibly a leftover with no terminal. Find it with `ss -ltnp | grep 8766`, stop it with `kill <pid>`, then start again. |
| Director says `memory proxy unreachable ... scripted mock lines` | Start the memory proxy **before** the director, then restart the director. |
| `--check` shows `connected phones: 0` | Pair and connect the phone again in `bluetoothctl` (`connect <MAC>`). After a reboot you may need to reconnect. |
| The spare phone says calling is only available in an app (TextNow, Google Voice) | App-only numbers can't be dialled over Bluetooth. Use a real cellular line (section 14.1). |
| The Operator is **very quiet** on the call | First turn up your phone's volume during the call (the in-call volume is separate from media volume). Her lines are levelled to `PHONE_LEVEL_DB` (−16; try −12, louder up to −8), and the computer sets the Bluetooth call audio to `PHONE_BT_SINK_VOLUME` (100%). The director log shows the volumes on the `Bluetooth call audio:` line. |
| **Room noise** drowns out the Operator, or your own voice comes out of the computer | PipeWire connects the phone's call audio to the computer's microphone and speakers like a car kit. The director cuts those links when the call connects (log line `kept this computer's audio off the call`). Leave `PHONE_BT_ISOLATE` on. Also check the operator phone's call screen: its audio output should be the computer, not iPhone or Speaker. |
| The call goes to voicemail or call screening | Save the spare phone's number as a contact on your phone, and answer within 20 s. |
| `google-genai is not installed` | Start the director with `tools/voice_director/.venv/bin/python` (Windows: `.venv\Scripts\python.exe`), not the system Python. |
| `memory proxy is running an older version without /v1/chat` | Restart the memory proxy after updating the code. |
| Memories come from the "offline heuristic" | The memory proxy is not running, or it has no key. Check `curl http://127.0.0.1:8765/health`. |
| Relay: `workspace_create_idempotency_unavailable` or setup fails | Use the shipped director code, which does not send that header, and check that the engine runs on Node 22. The voices still work through the in-memory bus. |
| `agent ... exists but its token was lost` | Delete `tools/voice_director/.relay/credentials.json`; a new workspace is created. |
| Ambience drowns the voices | Esc → Audio: lower *Ambience & effects*, raise *Voices*, keep *Lower ambience while voices speak* on. |
| Two games at once | One director serves one game. A second game resets the first one's conversations, though phone calls survive. |
| Services on other ports | `--port N` on the service, then `PSY_VOICE_DIRECTOR_URL` / `PSY_MEMORY_PROXY_URL` for the game. |

Health checks: `curl http://127.0.0.1:8765/health` and `curl http://127.0.0.1:8766/health`. On Windows use `Invoke-RestMethod http://127.0.0.1:8766/health`. The voice director keeps a structured log of every session in `tools/voice_director/.sessions/`.

---

## 13. Security notes

- API keys live only in the local services' environment or `.env` files. They are never sent to the game, never logged, and scrubbed from error messages.
- The memory proxy and the voice director bind to `127.0.0.1` and warn if you bind them elsewhere.
- **The Relaycast engine listens on all network interfaces** (`*:8787`) and allows anyone who can reach it to create workspaces. Run it only on a trusted network, or block port 8787 in your firewall.
- Real phone calls (section 14): the number is typed by the player for one call, confirmed twice, kept in memory only for that call and masked everywhere else. Over Bluetooth nothing is exposed to the network. With Twilio (outside 3B), its webhooks and the ConversationRelay WebSocket must carry a valid Twilio signature; tunnel only the phone gateway (8767), never the director (8766).
- Runtime state is gitignored: `.env` files, `tools/voice_director/.relay/` (relay DB and agent tokens, mode 0600), `.cache/` (TTS audio), `.sessions/` (logs) and `.venv/`.
- Player data (saves, memories, audio settings) lives in Godot's user folder:
  - Linux: `~/.local/share/godot/app_userdata/psy-godot/`
  - macOS: `~/Library/Application Support/Godot/app_userdata/psy-godot/`
  - Windows: `%APPDATA%\Godot\app_userdata\psy-godot\`

---

## 14. Optional: real telephone calls (a paired phone, or Twilio)

There are three ways to place the call: **a spare phone over Bluetooth** (free, 14.1; this is what Milestone 3B uses), a **simulator** for trying the flow (14.2), or **Twilio** (paid, below; outside 3B and not yet tried on a live call).

When the in-game telephone rings and you answer, the game can offer to have the Operator call **your own phone**. You type your number, tick *This is my own phone, and I agree to receive this one call now*, and confirm once more. She calls, asks you to describe a place, reacts to what you say, and hangs up. The screen goes black, and the painting now leads into what you described. Every call needs fresh consent; the number is never saved.

**Twilio.** You need a Twilio account (Account SID + Auth Token; a free trial can call your own verified number), a Twilio number to call from, the ConversationRelay AI addendum accepted in the console, and a public tunnel (`cloudflared` or `ngrok`) to `127.0.0.1:8767`.

```sh
uv pip install --python tools/voice_director/.venv/bin/python -r tools/voice_director/requirements-phone.txt
cloudflared tunnel --url http://127.0.0.1:8767     # then put the https URL in PHONE_PUBLIC_URL
tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py --relay relaycast --tts gemini --phone twilio
```

### 14.1 Without Twilio: a spare phone over Bluetooth (free)

A spare phone with its own number places the call, and the computer acts as its hands-free unit, like a car kit. You don't need an account, a tunnel or an extra API key: the Gemini key both voices the Operator and transcribes what you say.

**What you need**
- A spare phone (e.g. an iPhone) with a **real cellular line**. The line must show under *Settings → Cellular* and make calls from the phone's normal **Phone** app.
  - Numbers that only work inside an app, such as TextNow or Google Voice, **don't work**. A Bluetooth device can't start a call in an app, and automating those apps is against their terms.
  - A free way to get a line: the **Verizon Free Trial**. It's a free eSIM for up to 30 days with talk and text, on an unlocked eSIM phone (iPhone XR or newer). Install the *My Verizon* app and tap *Start Free Trial*, with iCloud Drive turned on.
- A computer with Bluetooth, running **PipeWire 1.4 or newer** with its native Bluetooth telephony (current Arch has this). `busctl`, `pw-play`, `pw-record` and `pw-dump` must be installed.
- The voice director with Gemini TTS (`VOICE_TTS_PROVIDER=gemini` and `GEMINI_API_KEY`).

**One-time setup**
1. On the phone you will answer, **save the spare phone's number as a contact**. Otherwise call screening (e.g. Pixel Call Screen) or voicemail may answer first, and the game treats that as "no answer".
2. Pair the spare phone. On the phone, open *Settings → Bluetooth* and keep that screen open. On the computer, run `bluetoothctl` and type:
   ```
   agent on
   default-agent
   discoverable on
   scan on
   ```
   When `[NEW] Device XX:XX:XX:XX:XX:XX iPhone` appears, continue with that address:
   ```
   scan off
   pair XX:XX:XX:XX:XX:XX        # type yes, tap Pair on the phone
   trust XX:XX:XX:XX:XX:XX
   connect XX:XX:XX:XX:XX:XX
   exit
   ```
3. Check the connection. This is read-only and dials nothing: `python3 tools/voice_director/phone_bluetooth.py --check`. It should show `connected phones (audio gateways): 1`.
4. Add to `tools/voice_director/.env`:
   ```
   PHONE_ALLOWED_NUMBERS=+1XXXXXXXXXX   # your own phone: the game can call only this number
   PHONE_MIN_INTERVAL=60                # seconds between calls (default 300)
   ```

**Every time.** Start the services in this order, each in its own terminal:
```sh
python3 tools/memory_proxy/memory_proxy.py                       # or with --env-file <your file>
tools/voice_director/start_relay.sh                               # optional, AgentRelay
tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py --relay relaycast --phone bluetooth
```
The director should print `phone: bluetooth ready`. If it prints `NOT ready`, the reason follows.

**Making the call.**
1. When the in-game phone rings, answer it (E).
2. Enter your number, tick the box, click **Call my phone**, then **Yes, call me**.
3. Answer your phone and wait for the Operator to finish speaking.
4. Describe a place, then pause for about a second so she knows you've finished.

When she hangs up, the screen goes black and the painting leads into what you described.

**How the call behaves**
- One voice at a time: the Operator isn't interrupted, and the computer listens only while she is silent.
- It stops ringing after 20 s (`PHONE_RING_TIMEOUT`), before most carriers' voicemail picks up.
- If a recording or a screening assistant answers, the call ends as "no answer" and nothing becomes a memory.
- The computer hangs up only the call it placed, and it won't dial if the spare phone is already on a call.

Cost: the spare line's own minutes (nothing on a trial line), plus Gemini for her voice and for transcribing you (about a cent per call).

### 14.2 Simulated phone (no account, no phone)

To try the whole flow without an account: `python3 tools/voice_director/voice_director.py --phone sim`. The call panel then has a "(simulated phone) say..." box that stands in for speaking.

Step-by-step setup, settings, costs, the security model and what each test covers: [`psy-godot/docs/PHONE_SYSTEM.md`](psy-godot/docs/PHONE_SYSTEM.md).

---

## 15. Optional: local voices (Breeze TTS 2)

The director can also voice lines with **Breeze TTS 2**, an open-weight model that runs on your own GPU. Use it for every line (`--tts breeze`), or only when Gemini is rate limited or failing (`--tts-fallback breeze`).

It is **off by default**, for two reasons:
- **It doesn't fit next to the game on an 8 GB GPU.** The model alone needs about 7.7 GB. With the game moved to the integrated GPU, the game lags badly.
- **Non-commercial licence.** The weights and their outputs are for research and non-commercial use only.

It works on a GPU with 12 GB or more, or on another machine (point `BREEZE_TTS_URL` at it). Setup:

```sh
git clone https://github.com/breezeblue-ai/breeze-tts.git ~/breeze-tts
cd ~/breeze-tts && uv venv --python 3.12 .venv && uv pip install --python .venv/bin/python -r requirements.txt
tools/voice_director/start_breeze.sh        # from psy-godot; the first start downloads about 8 GB of weights
```

Details, voice settings and memory notes: [`psy-godot/docs/VOICE_SYSTEM.md`](psy-godot/docs/VOICE_SYSTEM.md), "Local voices: Breeze TTS 2".
