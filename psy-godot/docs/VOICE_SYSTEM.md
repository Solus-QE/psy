# AI voices (Milestone 3A)

Disembodied voices talk to each other and to the player, react to what happens in the game, and sometimes ring the player on a telephone. What the player describes on that phone becomes a generated memory (Milestone 2 pipeline, unchanged).

Every external piece is optional. With nothing running, the game still has voices: scripted lines, placeholder audio and subtitles.

```
Godot (no credentials)                             local sidecars, 127.0.0.1 only
──────────────────────                             ──────────────────────────────────────────────
GameState / MemorySystem signals
  └ VoiceEventBridge ─ post_event ─┐
VoiceSystem ── DirectorVoiceBackend ┼─HTTP─▶ tools/voice_director  :8766
  │             (long poll, audio)  │           Director: agents, conversations, limits, session log
  │          └─ OfflineVoiceBackend │           ├─▶ AgentRelay / Relaycast :8787  (or in-memory bus)
  │             (fallback, scripted)│           ├─▶ tools/memory_proxy :8765 POST /v1/chat ─▶ OpenRouter
  │                                 │           └─▶ TTS: Gemini (google-genai) │ OpenRouter gpt-audio │ none
  ├─ VoiceStage    3D placement, buses (whisper/distort/background/phone), overlap, ducking
  │   └ audio: TTS WAV │ streamed l16 │ VoiceSynth placeholder
  ├─ VoiceSubtitles
  └─ InGameTelephonyBridge ─ PhoneCallUI ─ TextPhoneInput  │  RemotePhoneLine (M3B real phone)
        └ transcript ─▶ PhoneMemoryHandoff ─▶ MemoryGenerator ─▶ MemorySystem.load_spec  (M2)
```

Milestone 3B (the Operator calling the player's real phone, through a spare phone paired over Bluetooth, with consent, limits and a simulator) is documented in [`PHONE_SYSTEM.md`](PHONE_SYSTEM.md).

## The voices

Four personas live in `data/voices/*.json`. The director and the game both read these files.

| Voice | Character | Placement / bus | Gemini voice | OpenRouter voice |
|---|---|---|---|---|
| **The Clockmaker** | Exacting, counts blinks and paces, lives in the grandfather clock | inside the clock (distant in the plains) · pitched-down, distorted | Charon | ash |
| **Wren** | Child who whispers at your ear, too familiar, laughs at the wrong moments | left ear · whisper | Leda | shimmer |
| **The Tenant** | Paranoid former occupant, mumbles about the figure in the field | behind you · background | Algenib | echo |
| **The Operator** | Calm switchboard operator; she makes the phone calls | circling · whisper / phone line | Erinome | coral |

Each persona sets its personality, speech style, its relationships to the other voices (affinity and a note), how interested it is in each event kind, its TTS voice and styles, which vocal tags it may use, its audio placement, pitch, volume and bus, the parameters of its placeholder voice, and its fallback lines. To add a voice, add a JSON file in the same format.

## How a conversation happens

1. A game signal reaches `VoiceEventBridge`, which throttles it and sends an event such as `watch_activated` with a one-sentence description.
2. The director posts the event to relay channel `#psy-world` as agent `psy-world`.
3. The relay poller delivers it. Every voice scores its interest (interest × randomness, lower while it is on cooldown). Up to two responders open a **conversation**. A conversation has 1–6 turns and is either foreground or background.
4. On each turn, the speaker's line is written by the LLM. The prompt contains the persona, the safety rules, recent events, the conversation so far, and steering such as "reply to Wren" or "speak directly to the listener". The reply is JSON `{text, to, delivery, end}`. The director then sanitises it: one line, ≤ 200 characters, whitelisted vocal tags only.
5. The line is posted to `#psy-voices` under **that voice's own relay token**. A whisper meant for another voice is sent as a relay **DM** instead.
6. The poller reads it back, puts it on the game's stream, starts TTS right away, and lets the other voices react. The next speaker is the voice that was addressed or named. Otherwise the director picks by relationship.
7. The game's long poll receives the line, fetches its audio (or synthesises a placeholder), places it in 3D and shows the subtitle.

Ways to start and stop conversations: events, `start_conversation(topic, participants)`, `address_player(agent)`, `stop_all()`, `silence(seconds)`. A phone call ends every other conversation. `entity_arrived` produces one last line, followed by 20 s of silence.

### Limits (director, all configurable)

| Limit | Default |
|---|---|
| Concurrent LLM calls | 2 (`VOICE_MAX_CONCURRENT_LLM`) |
| LLM requests per minute | 20 (`VOICE_LLM_RPM`) |
| LLM calls per session | 300 (`VOICE_LLM_SESSION_CAP`) |
| Max tokens per line | 180 (`VOICE_MAX_TOKENS`; phone 200) |
| Line length | 200 chars (`VOICE_MAX_LINE_CHARS`) |
| Conversations | 1 foreground + 1 background |
| Turns per conversation | 6 (`VOICE_MAX_TURNS`) |
| TTS requests per minute / characters per session | 10 / 20 000; a provider 429 pauses TTS (placeholder voices) for the retry delay it gives |
| Memory proxy `/v1/chat` | 40/min (`VOICE_CHAT_RPM`), ≤ 200 tokens |

When a limit is hit, or the model errors 3 times in a row (a 60 s pause follows), the scripted mock lines take over, so the voices never go silent. Nothing calls the model unless an event happens. Idle events are capped at 6 per session and sent only after 75 s of quiet while the watch is active.

Game side: events are throttled (world shifts 20 s, interactions 12 s). The entity's approach and a memory's decay are reported only when they cross thresholds. The stage plays 1 foreground voice, plus one more that may overlap the last 30 % of the current line, and 2 quiet background voices that are ducked while anything else speaks. Its queue holds 8 lines.

## Audio

- **Buses** are created at runtime by `VoiceBuses`. The project has no bus layout file, so nothing else changes. `Voices` has a compressor. Its children are `VoiceDirect`, `VoiceWhisper` (high-pass, chorus, close reverb), `VoiceDistort` (pitched down, overdrive, long reverb; the drive and reverb grow with the perception intensity), `VoiceBackground` (low-pass, distant reverb, ducked) and `VoiceMuffled` (lighter low-pass and reverb, never ducked). Background lines use `VoiceBackground`. Foreground lines of a voice whose bus is `background` (the Tenant) use `VoiceMuffled`: on the ducked bus they turned themselves down and could not be heard. `VoicePhone` is a 320–3300 Hz band-pass with clipping.
- **Placement** comes from `audio.placement`: `ear_left`/`ear_right`, `behind`, `orbit`, `distant`, `anchor:<ScriptClass>` (for example the `GrandfatherClock` node in the current world), or `phone`. Positions follow the listener every frame.
- **TTS audio** is 24 kHz mono PCM. With streaming on, the game reads chunked `audio/l16` with `HTTPClient` into an `AudioStreamGenerator`, so a line starts before synthesis has finished. Otherwise it fetches a WAV file. If no audio arrives within 7 s, or there is no TTS at all, `VoiceSynth` renders a **placeholder voice**: syllable-timed formant buzz and breath noise in the persona's pitch, breathiness and pace. It is not intelligible, but each voice stays recognisable.
- **Non-speech sounds** never use TTS. These are the phone ring and line hiss now, and later thunder, footsteps and breathing. `SoundLibrary` uses `res://assets/audio/sfx/<id>.ogg|wav|mp3` when the file exists and falls back to `ProcAudio` synthesis otherwise. No third-party assets are bundled yet.

### TTS providers (`VOICE_TTS_PROVIDER`)

| Provider | How | Tiers | Notes |
|---|---|---|---|
| `gemini` | Official `google-genai` SDK, `client.interactions.create` (unary, or `stream=True` with `step.delta` audio). Style in `speech_metadata`, voice in `speech_config`. | `gemini-3.8-flash-tts` for lines to the player, phone lines and the first foreground line. `gemini-3.8-flash-lite-tts` for background and agent-to-agent lines. | Vocal tags stay inline (`<laugh>`, `<giggle>`, `<sigh>`, `<breath>`, `<cough>`, `<short pause>`, `<long pause>`). Needs `GEMINI_API_KEY` and the SDK in `tools/voice_director/.venv`. |
| `openrouter` | `/chat/completions` with `modalities: ["text","audio"]`, streaming `pcm16`. | `openai/gpt-audio-mini` for both tiers (configurable) | Reuses `OPENROUTER_API_KEY`. OpenRouter has no Gemini TTS models. Tags become performance hints. |
| `breeze` | Local **Breeze TTS 2** (BreezeBlue, open weights) through its official streaming server. The director sends `POST /v1/audio/speech` and gets 24 kHz PCM back. | One model for both tiers | Free and local, with no rate limits beyond your GPU. Needs an NVIDIA GPU with about 7.7 GiB free. English and Chinese only. Weights are for **non-commercial use only**. |
| `mock` | No audio. The game plays placeholders. | | Default. |

### Local voices: Breeze TTS 2 (as the provider, or as a fallback)

`VOICE_TTS_FALLBACK=breeze` (or `--tts-fallback breeze`) keeps Gemini as the voice and hands a line to Breeze in these cases:
- Gemini is rate limited (429) or paused;
- `VOICE_TTS_RPM` or the session character cap is used up;
- a Gemini request fails or stalls before any audio was sent;
- a line's tier is not in `VOICE_TTS_TIERS`.

`VOICE_TTS_FALLBACK_TIERS` (`flash,lite`) limits which lines the fallback voices. `--tts breeze` uses Breeze for every line. Fallback lines are cached like any other.

How the voices stay consistent:
- **Designed voice.** Each persona's voice is designed from `tts.breeze.instruction` in `data/voices/*.json` (falling back to `tts.style`), with a fixed seed.
- **Anchor clip.** The first time a voice is used, Breeze renders it once into `tools/voice_director/.cache/breeze_voices/`. Every later line clones that clip and is steered by the line's delivery, using Breeze's "voice direction". Delete the file to redesign the voice. `BREEZE_VOICE_ANCHOR=0` designs each line separately instead.
- **Your own clip.** To use a recording you own, set `tts.breeze.ref_audio` (a WAV path under `data/voices/`) and `tts.breeze.ref_text` (its exact transcript).
- **Vocal tags.** `<laugh>`/`<giggle>`, `<sigh>`/`<breath>` and `<cough>` become `(laugh)`, `(sigh)` and `(cough)`. Pauses become punctuation.

Setup is one time, about 10 GB of downloads (PyTorch + weights), in its own folder and venv, never the director's:

```sh
git clone https://github.com/breezeblue-ai/breeze-tts.git ~/breeze-tts
cd ~/breeze-tts
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python -r requirements.txt
tools/voice_director/start_breeze.sh        # from psy-godot; first start downloads BreezeBlue/breeze-tts-2
# then: voice_director.py --tts gemini --tts-fallback breeze   (or --tts breeze)
```

The server binds to `127.0.0.1:7860` (`BREEZE_TTS_URL`) and serves one request at a time. The director queues fallback lines one by one and retries when the server answers 409 (busy).

**GPU memory:** eager inference needs about 7.7 GiB. On an 8 GB laptop GPU that only fits if nothing else is using it. Run Godot on the integrated GPU with `--gpu-index N`. `godot --verbose` lists the devices and their index numbers. An Intel iGPU shows up there only once its Vulkan driver is installed (`vulkan-intel` on Arch). Start the editor that way, and add the same flag to the game's run arguments. If the server runs out of memory, use the fallback only for important lines (`VOICE_TTS_FALLBACK_TIERS=flash`), or run it on another machine and point `BREEZE_TTS_URL` there.

**Flash → Flash-Lite.** The two Gemini models have separate quotas. When the flash model stalls (over `VOICE_TTS_TIMEOUT`, or 8 s for a phone line) or returns 429, the line is retried on Flash-Lite. Flash lines then use Flash-Lite for 120 s (`/health` → `tts.flash_downgraded_for`). TTS pauses only when Flash-Lite fails too. A stalled request that answers late is discarded and never mixed into the retried line.

Audio is cached on disk (`tools/voice_director/.cache/tts`, keyed by provider, model, voice, style and text, LRU capped at 200 MB). A repeated line never calls the API twice.

## Phone call

`InGameTelephonyBridge` replaces `NullTelephonyBridge` on `Integrations/Telephony`. This section is the in-game call (3A), which is also the mock mode. When the director can place real calls, answering opens a consent screen first ([`PHONE_SYSTEM.md`](PHONE_SYSTEM.md)).

1. **It rings.** This happens once per session (`auto_call_*` in `config/voice_config.tres`), when all of these hold: the watch is active, the player has made at least 3 world shifts, no memory is loaded, and the entity is not almost there. You can also ring it from F7, or call `telephony.ring()`. **E** answers. **X** lets it ring out (25 s).
2. While the call is up, the player stops and the mouse is freed. The game is not paused. The caller (the Operator) asks the player to describe an imagined place.
3. The player types an answer. A short answer gets one follow-up question. Then the caller closes and the call ends.
4. `call_ended(transcript)` → `PhoneMemoryHandoff` → `LlmMemoryGenerator` if the memory proxy answers, otherwise `HeuristicMemoryGenerator` → `MemorySystem.load_spec`. The painting is armed, the voices get a `memory_formed` event, and `MemoryStore` records `phone_call_completed`. The answer is also remembered in the `voice/system` namespace and used as context in later sessions.
5. (3B) The eyes close while the memory is written (`BlinkController.request_blackout`, at most `blackout_max_hold` s) and open in the bedroom. No blink is resolved. The memory is entered later through the painting.

Extension points: `PhoneInputSource` (`TextPhoneInput`; `MicrophonePhoneInput` is a stub), and the real telephone (`RemotePhoneLine` + the director's `PhoneService`).

## Game-world events

| Event | Source | Notes |
|---|---|---|
| `session_started` | waking finishes | |
| `watch_activated` | `GameState.watch_activated` | importance 1.0 |
| `world_shift` | `GameState.world_changed` | throttled 20 s; the first time in the plains is important |
| `memory_formed` / `memory_entered` / `memory_left` | `MemorySystem` signals | title and mood |
| `memory_deteriorating` | instability crosses 30 / 60 / 85 % | |
| `entity_approach` | proximity crosses 25 / 50 / 75 / 90 % | blinks remaining |
| `entity_arrived` | `GameState.entity_arrived` | final line, then silence |
| `interaction` | new `GameState.player_interacted` (emitted by `Interactable`) | throttled 12 s |
| `idle` | 75 s of quiet with the watch active | at most 6 per session |
| `player_said`, `phone_call_ended`, `custom` | phone, `VoiceAgent.receive()`, F7 | |

The voices only speak. They cannot move the player, change physics or write `GameState`. The only game action they can lead to is a phone call, and Godot's own rules decide whether it happens.

## Memory (conversation history)

**Milestone 5:** the voices now remember earlier playthroughs. At session start the game sends each voice a small selection of earlier events (`narrative.per_agent`, chosen by `NarrativeRecall`). Voices are shown it only on a fraction of turns, and it adds no model calls. The director has a new `POST /v1/forget` endpoint and accepts `forget_before` in `/v1/session`. Personas have a new `history_lines` key for the mock and offline voices. See [`NARRATIVE_SYSTEM.md`](NARRATIVE_SYSTEM.md#the-voices-narrativerecall).

- **Director:** `SessionLog` writes JSONL to `tools/voice_director/.sessions/<id>.jsonl` (events, utterances, conversation start and end, calls, errors) and keeps rolling windows: the last 8 events and the conversation transcript go into each prompt. `PersistentMemory` is the extension point for memory across restarts. The default `NullPersistentMemory` keeps nothing. `VOICE_PERSISTENT_MEMORY=json` enables a minimal file stand-in.
- **Game:** `VoiceSessionLog` (in-session, feeds F7 and tests). At session start, the director receives `MemoryStore`-derived context: session count, titles of earlier memories, and earlier phone answers. The voice system writes only `record_event(...)` and the `voice/*` namespaces, and never touches generated memories.

## Running it

```sh
# 1. (optional) the LLM: restart the memory proxy so it has /v1/chat
python3 tools/memory_proxy/memory_proxy.py            # key via env or tools/memory_proxy/.env

# 2. (optional) AgentRelay: the existing self-hosted engine, own DB
tools/voice_director/start_relay.sh                   # 127.0.0.1:8787, DB in tools/voice_director/.relay/

# 3. the voice director
python3 tools/voice_director/voice_director.py --mock                       # nothing external
python3 tools/voice_director/voice_director.py --relay relaycast            # + AgentRelay, LLM via proxy
python3 tools/voice_director/voice_director.py --relay relaycast --tts openrouter
tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py --relay relaycast --tts gemini

# 4. the game (F5). It finds the director on its own and retries every 20 s.
```

One director serves one game at a time. A second game instance (say, the editor's F5 run while a test is running) starts a new session and resets the first one's conversations. Phone calls in progress survive this.

Gemini SDK, installed into a local venv only:

```sh
uv venv tools/voice_director/.venv
uv pip install --python tools/voice_director/.venv/bin/python -r tools/voice_director/requirements-tts.txt
```

### Environment variables

| Where | Variable | Default |
|---|---|---|
| game | `PSY_VOICE_DIRECTOR_URL` | `http://127.0.0.1:8766` (also `--voice-url=` or `config/voice_config.tres`) |
| memory proxy | `VOICE_LLM_MODEL` | the memory model (`MEMORY_LLM_MODEL`) |
| memory proxy | `VOICE_CHAT_RPM` | 40 |
| director | `VOICE_LLM_URL` | `http://127.0.0.1:8765/v1/chat` |
| director | `VOICE_RELAY_MODE` / `RELAY_BASE_URL` / `RELAY_WORKSPACE` | `memory` / `http://127.0.0.1:8787` / `psy-voices` |
| relay script | `RELAYCAST_HOME`, `RELAY_PORT`, `RELAY_DB` | `~/relaycast`, 8787, `.relay/psy.db` |
| director | `VOICE_TTS_PROVIDER` | `mock` |
| director | `GEMINI_API_KEY` (or `GOOGLE_API_KEY`), `VOICE_TTS_MODEL`, `VOICE_TTS_LITE_MODEL` | `gemini-3.8-flash-tts`, `gemini-3.8-flash-lite-tts` |
| director | `OPENROUTER_API_KEY`, `VOICE_TTS_OPENROUTER_MODEL`, `VOICE_TTS_OPENROUTER_LITE_MODEL` | `openai/gpt-audio-mini` |
| director | `VOICE_TTS_STREAM`, `VOICE_TTS_RPM`, `VOICE_TTS_SESSION_CHARS`, `VOICE_TTS_TIERS`, `VOICE_TTS_TIMEOUT` | 1, 10, 20000, `flash,lite` (use `flash` with a small quota), 25 |
| director | `VOICE_LLM_RPM`, `VOICE_LLM_SESSION_CAP`, `VOICE_MAX_TOKENS`, `VOICE_MAX_CONCURRENT_LLM`, `VOICE_MAX_TURNS`, `VOICE_MAX_LINE_CHARS` | 20, 300, 180, 2, 6, 200 (phone 400) |
| director | `VOICE_PERSISTENT_MEMORY` | `none` (`json`) |
| director | `VOICE_PHONE_PROVIDER`, `PHONE_*` | `none`; see [`PHONE_SYSTEM.md`](PHONE_SYSTEM.md#settings) |

The director reads `tools/voice_director/.env`, then `tools/memory_proxy/.env`. Real environment variables win. Both `.env` files are gitignored, and so are `.relay/` (relay DB plus a 0600 credentials file), `.cache/`, `.sessions/` and `.venv/`. **The game never holds a key or a relay token.**

## Testing

| What | Command |
|---|---|
| Director unit tests (fake Relaycast, fake TTS, HTTP API) | `python3 -m unittest discover -s tools/voice_director -p "test_*.py"` |
| Proxy tests (including `/v1/chat`) | `python3 -m unittest discover -s tools/memory_proxy -p "test_*.py"` |
| Demo, offline voices | `godot --headless --path . -- --voice-test` |
| Telephone (3B), offline and against the simulator | `godot --headless --path . -- --phone-test [--voice-url=…]`, see [`PHONE_SYSTEM.md`](PHONE_SYSTEM.md) |
| Demo against a director | `godot --headless --path . -- --voice-test --voice-url=http://127.0.0.1:8766` |
| With screenshots | `godot --path . -- --voice-test --screenshots=/abs/dir` |

The demo walks through the milestone: wind the watch → several voices talk → they react to a blink into the plains → Wren speaks to the player → two voices argue, then are stopped → a 40-event burst stays bounded → the phone rings and is answered in text → the description becomes a memory and the painting is armed → entering it gets a reaction → the F7 panel → fallback. `--memory-llm` sends the phone answer through the LLM memory proxy instead of the offline generator.

**F7 (debug builds)** opens the voice panel. It does not pause the game. It shows the backend, relay, LLM and TTS status and budgets. It can trigger any event (only the voices hear it; game state does not change), start, stop or silence conversations, make a chosen voice speak to you, and mute voices. It has a colour-coded log (speaker → addressee, delivery, source, conversation), an errors tab, and phone tools: ring, a scripted call, description → memory, and entering the memory.

The existing `--smoke-test` and `--memory-test` run with offline voices and no auto-call.
