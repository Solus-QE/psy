# psy-godot — architecture (Milestones 1–3B)

Godot 4.7 · Forward+ · GDScript · no third-party assets or plugins. Everything
visible (geometry, materials, sky, audio) is procedural.

## Run

- **Play:** open the project, press **F5** (main scene `scenes/main.tscn`).
- **Smoke test (logic):** `godot --headless --path . -- --smoke-test`
- **Smoke test (render + screenshots):** `godot --path . -- --smoke-test --screenshots=/abs/dir`
- **Memory system test:** `godot --headless --path . -- --memory-test` (add `--screenshots=/abs/dir` in a window)
- **Memory generator in-game:** F6 (debug builds). Full guide: [`docs/MEMORY_SYSTEM.md`](MEMORY_SYSTEM.md)
- **Voice system test:** `godot --headless --path . -- --voice-test` (add `--voice-url=http://127.0.0.1:8766` to use the voice director)
- **AI voices in-game:** F7 (debug builds). Full guide: [`docs/VOICE_SYSTEM.md`](VOICE_SYSTEM.md)
- **Telephone test:** `godot --headless --path . -- --phone-test` (add `--voice-url=` with `voice_director.py --phone sim`). Real phone calls: [`docs/PHONE_SYSTEM.md`](PHONE_SYSTEM.md)

## Controls

| Input | Action |
|---|---|
| WASD / arrows | move · Shift sprint · Space jump |
| Mouse | look (click the window to capture) |
| E | interact (prompt shown under the crosshair) |
| Q | raise / lower the wristwatch; **E while raised winds it** |
| Left mouse | blink |
| Esc | pause menu (releases the mouse) |
| R | restart (in the ending) |
| E / X (phone ringing) | answer / let it ring |
| F3 / F4 / F6 / F7 / F8 | dev only: debug overlay · wind watch instantly · memory generator panel · voice panel · force ending |

## Layers

```
GameState (autoload)  ── pure state + rules, signals only, never touches nodes
   │  phase, current_world, watch_active, blink_count, entity_distance,
   │  perception_target, storm_progress, narration
   ▼
┌────────────────────┬───────────────────────┬──────────────────────┐
│ WorldManager       │ PerceptionDirector    │ UI (HUD, overlays)   │
│ swaps GameWorlds   │ state → psy_* global  │ listens to signals   │
│ on world_changed   │ shader uniforms + FX  │                      │
└────────────────────┴───────────────────────┴──────────────────────┘
```

- `scripts/autoload/game_state.gd` holds the rules: blink resolution,
  entity approach, the ending trigger and the perception ramp. Tunables are in
  `config/game_config.tres` (a `GameConfig` resource).
- `scripts/core/world_manager.gd` keeps every world instanced but only the
  active one in the tree, so worlds share coordinates without overlapping
  physics, lights or environments. It saves the player's position per world.
- `scripts/fx/perception_director.gd` is the only bridge from state to
  visuals. It publishes these global shader uniforms (declared in
  `project.godot`): `psy_intensity`, `psy_onset`, `psy_ending`,
  `psy_breath_phase`, `psy_entity`. The plains `StormController` publishes
  `psy_wind`, `psy_storm` and `psy_lightning`. Every world and post shader
  includes `shaders/include/psy_common.gdshaderinc`, so one value drives the
  whole room, city, sky and screen.

## Blink flow

`BlinkController` handles LMB: the eyelids close (`BlinkOverlay`), then
`GameState.commit_blink()` runs. That increments the counts, moves the entity
closer, advances the storm and either toggles the world or enters the ending.
`WorldManager` swaps worlds while the screen is black, then the eyes open.
Before the watch is wound, blinks are cosmetic
(`require_watch_for_world_shift`). In the ending, blinks still play but always
reopen onto the plains, with the entity in front of you.

## Extension points

| Want to add | Where |
|---|---|
| New psychedelic shader | Add a `BackBufferCopy` and a `PostEffect` (ColorRect) to `scenes/fx/perception_fx.tscn`, then read the `psy_*` globals in the shader. For non-screen effects, add any node with `update_effect(director, delta)` to the `perception_effect` group. |
| Object/world deformation | Include `psy_common.gdshaderinc` and use `psy_breathe_model()` or the globals. |
| AI voice character | Add `data/voices/<id>.json` (persona, relationships, interests, TTS voice/style, placement, fallback lines). Both the voice director and the game load it. See `docs/VOICE_SYSTEM.md`. |
| Voice backend | Subclass `VoiceBackend` (`scripts/voice/backends/`). `VoiceSystem` (`Integrations/VoiceAgents`, still a `VoiceAgentRegistry`) switches between `DirectorVoiceBackend` and `OfflineVoiceBackend`. |
| TTS provider / relay transport | `TtsProvider` in `tools/voice_director/tts.py` (Gemini, OpenRouter, mock). `RelayBus` in `tools/voice_director/relay.py` (Relaycast, memory). |
| Real phone calls | Implemented in 3B: `InGameTelephonyBridge` offers a consent screen, `RemotePhoneLine` follows the call, and the director's `PhoneService` (`tools/voice_director/phone.py`) places it through a provider: `BluetoothProvider` (a spare phone paired over Bluetooth; what 3B uses, `phone_bluetooth.py`), `SimProvider`, or `TwilioProvider` (outside 3B, untested live; public routes in `phone_gateway.py`). Another telephony service is another provider. See `docs/PHONE_SYSTEM.md`. |
| Voice memory across restarts | `PersistentMemory` in `tools/voice_director/session_log.py`, plus the `MemoryStore` `voice/*` namespaces. |
| Memories from descriptions | `MemorySystem.load_spec(json)` validates (`MemorySpecValidator` against `MemorySchema`), builds (`MemoryWorldBuilder`) and registers a `MemoryWorld`; the landscape painting becomes its entrance. Text → JSON comes from a `MemoryGenerator` (`HeuristicMemoryGenerator` offline, `LlmMemoryGenerator` via `tools/memory_proxy`). See `docs/MEMORY_SYSTEM.md`. |
| New memory object / behaviour / instability effect | `MemoryObjectLibrary` + `MemorySchema.OBJECT_KINDS`; `MemoryBehavior.create()`; subclass `MemoryInstabilityEffect` and add it in `MemoryWorldBuilder._build_instability()`. |
| Persistence | `MemoryStore` (autoload) keeps `user://memories.json` across sessions: session count, events, per-agent namespaces (`remember/recall`) and generated specs. |

## AI voices (Milestone 3A)

```
GameState / MemorySystem signals ─▶ VoiceEventBridge ─▶ VoiceSystem ─▶ backend
  DirectorVoiceBackend ─HTTP─▶ tools/voice_director ─▶ AgentRelay (Relaycast) · memory proxy /v1/chat · TTS
  OfflineVoiceBackend  (scripted fallback, no network)
lines ─▶ VoiceStage (3D placement, voice buses, overlap) + VoiceSubtitles
phone ─▶ InGameTelephonyBridge ─▶ PhoneMemoryHandoff ─▶ MemoryGenerator ─▶ MemorySystem (M2)
  real phone (3B) ─▶ consent ─▶ RemotePhoneLine ─HTTP─▶ director PhoneService ─▶ ConversationRelay logic ─▶ Bluetooth phone │ simulator │ (Twilio)
```

Voices are independent agents in the voice director. Each one is registered in AgentRelay with its own token, and they talk over the relay. The game only sends events and plays the lines back. It holds no credentials and runs without any backend. The voices never change game state. `GameState.player_interacted` is the only new signal, and it is emitted by `Interactable`.

## Generated memories (Milestone 2)

```
description ─▶ MemoryGenerator (Heuristic | LLM → local proxy) ─▶ untrusted JSON
JSON ─▶ MemorySpecValidator (MemorySchema) ─▶ MemorySpec | errors
MemorySpec ─▶ MemoryWorldBuilder ─▶ MemoryWorld (a GameWorld) + manifest
MemorySystem ─▶ WorldManager.register_world · painting portal · GameState room-side slot
```

- While a memory is active it occupies the *room side* of the blink loop
  (`GameState.room_side_world()` = `world_cycle[0]`): memory ⇄ plains, with the
  memory's state preserved. Collapse restores the room. The ending lockout is unchanged.
- `MemoryInstability` lives inside the memory world, so it only advances while
  the player is in it, and publishes the `psy_memory_instability` global uniform.

## Files

```
config/game_config.tres          tunables
scenes/main.tscn                 composition root
scenes/player/player.tscn        controller, camera, ray, wristwatch
scenes/worlds/*.tscn             victorian_room, plains (props = @tool builders)
scenes/fx/perception_fx.tscn     post-processing stack
scenes/ui/*.tscn                 hud, blink overlay, pause, ending, debug
scripts/autoload/                GameState, Controls (input map), MemoryStore
scripts/core/                    GameWorld, WorldManager, BlinkController, main, GameConfig
scripts/player/                  Player, InteractionRay, Wristwatch
scripts/interaction/             Interactable component
scripts/fx/                      PerceptionDirector, PostEffect, FovPulse, CameraShake
scripts/world/room/              room shell + furniture builders, VictorianRoom
scripts/world/city/              MiniatureCity
scripts/world/plains/            terrain, grass streaming, forest, storm, entity, PlainsWorld
scripts/util/                    ProcGeo, MeshBuilder, MatLib (materials), ProcAudio (synth sounds)
scripts/integrations/            VoiceAgent, VoiceAgentRegistry, TelephonyBridge (+ Null) interfaces
scripts/voice/                   VoiceSystem, personas, utterances, config, event bridge, session log
scripts/voice/backends/          VoiceBackend, DirectorVoiceBackend, OfflineVoiceBackend
scripts/voice/audio/             VoiceStage, VoiceBuses, VoiceSynth (placeholder), streamer, SoundLibrary
scripts/voice/phone/             InGameTelephonyBridge, RemotePhoneLine (3B), PhoneMemoryHandoff, PhoneInputSource (+ text, mic stub)
data/voices/                     voice personas (shared with the director)
config/voice_config.tres         voice tunables
scripts/memory/                  schema, validator, spec, MemorySystem
scripts/memory/generation/       MemoryGenerator, HeuristicMemoryGenerator, LlmMemoryGenerator
scripts/memory/build/            world builder + layout, objects, placement, lighting, weather, materials
scripts/memory/runtime/          MemoryWorld, MemoryObject, MemoryInteractable, weather helpers
scripts/memory/behaviors/        watch_player, sway, bob, flicker, slow_turn
scripts/memory/instability/      MemoryInstability, profile, effects/
config/memory_instability_default.tres   instability tunables
data/memories/examples/          example scene specifications
schemas/memory_scene.schema.json JSON Schema (generated from MemorySchema)
tools/                           export_memory_schema.gd, memory_proxy/ (LLM proxy + /v1/chat + tests),
                                 voice_director/ (agents, relay, TTS, HTTP API + tests, start_relay.sh,
                                 phone.py + phone_gateway.py: real telephone calls, 3B)
shaders/include|world|post|ui    shared include, surfaces, post FX, eyelids
tests/smoke_test.gd              scripted playthrough + assertions + screenshots
tests/memory_test.gd             memory system: validation, fuzzing, exploration, blink loop, instability
tests/voice_test.gd              voices: watch -> dialogue -> world event -> direct address -> phone -> memory
tests/phone_test.gd              telephone: mock call, consent, real-phone flow (simulator), failures, blackout
```
