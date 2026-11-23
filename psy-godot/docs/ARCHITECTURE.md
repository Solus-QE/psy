# psy-godot — architecture (Milestones 1–5)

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
- **Perception / deterioration / merging test (M4):** `godot --headless --path . -- --perception-test` (add `--screenshots=/abs/dir` in a window). Full guide: [`docs/PERCEPTION_SYSTEM.md`](PERCEPTION_SYSTEM.md)
- **Perception tuning in-game:** F9 (debug builds). Visual comfort options: Esc menu.
- **Narrative memory test (M5):** `godot --headless --path . -- --narrative-test`; real restarts: `tests/restart_e2e.sh`; everything: `tests/run_all.sh [label]`. Full guide: [`docs/NARRATIVE_SYSTEM.md`](NARRATIVE_SYSTEM.md)
- **Hosting (invite-only downloads + your AI through Cloudflare):** [`docs/HOSTING.md`](HOSTING.md). Exported builds: `export_presets.cfg` (Linux, Windows); publish with `tools/hosting/deploy.sh`.
- **Narrative history in-game:** F10 (debug builds). Erase it: Esc → *Forget everything that happened here...*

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
| F3 / F4 / F6 / F7 / F8 / F9 / F10 | dev only: debug overlay · wind watch instantly · memory generator panel · voice panel · force ending · perception tuning panel · narrative memory panel |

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
- Milestone 4 adds staged effect families (`psy_fx_*`, from
  `config/perception_profile.tres`), event pulses (`psy_event`, `psy_focus`),
  comfort scales (`psy_motion_scale`, `psy_distortion_scale`,
  `psy_flash_safe`, owned by the `PerceptionSettings` autoload), the room's
  world-space warp field (`psy_room.gdshaderinc`, gated by `psy_room_active`)
  and memory channels (`psy_memory_blur/_deform/_merge/_persistence`,
  `psy_merge_origin`). All writes go through `ShaderGlobals.publish()`, which
  keeps a CPU copy for tests and tools. See [`PERCEPTION_SYSTEM.md`](PERCEPTION_SYSTEM.md).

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
| Real phone calls | `InGameTelephonyBridge` shows the consent screen and `RemotePhoneLine` follows the call. The director's `PhoneService` (`tools/voice_director/phone.py`) places it through a provider: `BluetoothProvider` (`phone_bluetooth.py`, used in 3B), `SimProvider`, or `TwilioProvider` (not part of 3B). A new telephony service is a new provider. See `docs/PHONE_SYSTEM.md`. |
| Voice memory across restarts | `PersistentMemory` in `tools/voice_director/session_log.py`, plus the `MemoryStore` `voice/*` namespaces. |
| Memories from descriptions | `MemorySystem.load_spec(json)` validates (`MemorySpecValidator` against `MemorySchema`), builds (`MemoryWorldBuilder`) and registers a `MemoryWorld`; the landscape painting becomes its entrance. Text → JSON comes from a `MemoryGenerator` (`HeuristicMemoryGenerator` offline, `LlmMemoryGenerator` via `tools/memory_proxy`). See `docs/MEMORY_SYSTEM.md`. |
| New memory object / behaviour / instability effect | `MemoryObjectLibrary` + `MemorySchema.OBJECT_KINDS`; `MemoryBehavior.create()`; subclass `MemoryInstabilityEffect` and add it in `MemoryWorldBuilder._build_instability()`. |
| Persistence | `MemoryStore` (autoload) keeps `user://memories.json` (schema v2, `NarrativeSchema`) across sessions: the legacy events and per-agent namespaces (`remember/recall`), and the narrative history (`NarrativeHistory`). Record something with `MemoryStore.narrative(kind, data, key)`: add the kind to `NarrativeSchema.KINDS`, and pass a key if the event can arrive twice. Writes are atomic, with a backup and recovery. |
| Cross-playthrough effects | Progression stages: `config/narrative_progression.tres`. A new fragment type: `FragmentExtractor.extract` + `ContaminationPlanner.plan`. A new bedroom trace: `RoomContamination.apply`. What a voice may remember: `NarrativeRecall.candidates` (+ a slot in each persona's `history_lines`). See `docs/NARRATIVE_SYSTEM.md`. |
| Staged perception effect | Add a family to `PerceptionProfile.FAMILIES` + its range in `config/perception_profile.tres`, a `psy_fx_<family>` global in `project.godot`, then read it in a shader (room surfaces: `psy_room.gdshaderinc`). |
| Memory deterioration stage / channel | Edit the `stages` table in `config/memory_instability_default.tres` (`MemoryDecayStage` keyframes); add a channel to `MemoryInstabilityProfile.CHANNELS` and read it with `instability.channel(id)` in an effect. |
| Room fragment in memories | Any ProcProp in the Victorian room is captured by `RoomBlueprint`; give it a threshold in `RoomMergeEffect.ORDER` (and a line in `MESSAGES`). |
| Ambient sound | ProcAudio (cached synth) or `SoundLibrary` assets; route through the `AmbienceBuses` buses. Never TTS. |

## AI voices (Milestone 3A)

```
GameState / MemorySystem signals ─▶ VoiceEventBridge ─▶ VoiceSystem ─▶ backend
  DirectorVoiceBackend ─HTTP─▶ tools/voice_director ─▶ AgentRelay (Relaycast) · memory proxy /v1/chat · TTS
  OfflineVoiceBackend  (scripted fallback, no network)
lines ─▶ VoiceStage (3D placement, voice buses, overlap) + VoiceSubtitles
phone ─▶ InGameTelephonyBridge ─▶ PhoneMemoryHandoff ─▶ MemoryGenerator ─▶ MemorySystem (M2)
  real phone (3B) ─▶ consent ─▶ RemotePhoneLine ─HTTP─▶ director PhoneService ─▶ Bluetooth phone │ simulator
```

Voices are independent agents in the voice director. Each one is registered in AgentRelay with its own token, and they talk over the relay. The game only sends events and plays the lines back. It holds no credentials and runs without any backend. The voices never change game state. `GameState.player_interacted` is the only new signal, and it is emitted by `Interactable`.

## Persistent narrative memory (Milestone 5)

```
GameState · MemorySystem · telephone · voices ─▶ MemoryStore.narrative() ─▶ NarrativeHistory ─▶ user://memories.json
MemoryStore.current_stage() (NarrativeProgression, fixed per playthrough)
  ├─▶ MemorySystem.load_spec: validate ─▶ ContaminationPlanner (fragments of other playthroughs) ─▶ re-validate ─▶ build
  ├─▶ VictorianRoom/RoomContamination: rare traces (object, painting, sound, text)
  └─▶ VoiceSystem.session_context().narrative (NarrativeRecall, per voice) ─▶ director prompts (rare) │ offline/mock history_lines
Esc → Forget ─▶ MemoryStore.erase_narrative() ─▶ director POST /v1/forget
```

The visible game restarts on every launch, and GameState is never restored from the history. Only memories, voices and the bedroom read it. Nothing reads it to change blinking, the entity or decay.

## Perception Studio, Voice Council, Imagined City (Milestones 6-8)

```
G -> Show what you saw ─▶ PerceptionStudio ─▶ interpreter (proxy /v1/perception | offline lexicon)
                         ─▶ PerceptionReading.sanitize ─▶ PerceptionDirector.override (before comfort) ─▶ PerceptionLegend
description (phone | G) ─▶ MemoryFormation: VoiceSystem.start_council ‖ MemoryGenerator
                         ─▶ MemorySystem.load_spec(origin.council) ─▶ ContaminationPlanner ─▶ CouncilMerger ─▶ build ─▶ AuthorMark
desk city ─▶ CityEngulfSequence ─▶ ImaginedCityBuilder(CityPlan, history) ─▶ ImaginedCityWorld (room side of the blink loop)
                                    └─ DistrictAttention: watched settles · unwatched reworked · neglected crumbles ─▶ history
```

Details: [`PERCEPTION_STUDIO.md`](PERCEPTION_STUDIO.md), [`VOICE_COUNCIL.md`](VOICE_COUNCIL.md), [`IMAGINED_CITY.md`](IMAGINED_CITY.md).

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
scripts/world/city/              MiniatureCity; CityPlan, ImaginedCityBuilder/World, CityDistrict, DistrictAttention, CityEngulfSequence (M8)
scripts/perception/              PerceptionStudio, interpreters (LLM, heuristic), PerceptionReading, PerceptionFamilies (M6)
scripts/voice/council/           VoiceCouncil, OfflineCouncil (M7)
scripts/memory/formation/        MemoryFormation: generator + Voice Council -> load_spec (M7)
data/perception_lexicon.json     words -> perception effects (shared with the memory proxy's mock mode)
scripts/world/plains/            terrain, grass streaming, forest, storm, entity, PlainsWorld
scripts/util/                    ProcGeo, MeshBuilder, MatLib (materials), ProcAudio (synth sounds), ViewUtil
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
                                 phone.py + phone_bluetooth.py: real telephone calls, 3B)
shaders/include|world|post|ui    shared include, surfaces, post FX, eyelids
tests/smoke_test.gd              scripted playthrough + assertions + screenshots
tests/memory_test.gd             memory system: validation, fuzzing, exploration, blink loop, instability
tests/voice_test.gd              voices: watch -> dialogue -> world event -> direct address -> phone -> memory
tests/phone_test.gd              telephone: mock call, consent, real-phone flow (simulator), failures, blackout
tests/perception_test.gd         M4: staged room effects, phone -> memory, deterioration stages, room merge, blink loop, comfort

Milestone 5
scripts/autoload/memory_store.gd          store v2: atomic writes, backup/recovery, migration, sessions, playthroughs, erase
scripts/narrative/                        schema, history, progression + stage, fragment extractor, contamination planner,
                                          room contamination, recall (voices), recorder (phone decisions, decay bands)
config/narrative_progression.tres         progression stages
scripts/ui/narrative_dev_panel.gd         F10
tests/narrative_test.gd                   M5: store, recovery, migration, contamination, room traces, recall, erase
tests/restart_e2e.gd + .sh                M5: real restarts against the mock director
tests/run_all.sh                          every suite, with a summary (tests/results/<label>/)
tools/voice_director/test_narrative.py    director: narrative context, prompts, mock lines, /v1/forget

Milestone 4
scripts/autoload/perception_settings.gd   visual comfort + dev tuning (user://settings.cfg)
scripts/util/shader_globals.gd            global uniform writes with a CPU copy
scripts/fx/perception_profile.gd          staged family ranges (config/perception_profile.tres)
scripts/fx/afterimage_effect.gd|_fx.gd    motion trails / persistence (CompositorEffect + shaders/compute/afterimage.glsl)
scripts/fx/whisper_field.gd               procedural whispers + voice echoes (no TTS)
scripts/audio/                            AmbienceBuses, SoundscapeDirector (world-change crossfades)
scripts/world/room/breath_wanderer.gd     someone else's positioned breathing
scripts/memory/instability/memory_decay_stage.gd + effects/object_fade, memory_shift, room_merge
scripts/memory/merge/room_blueprint.gd    the real room's props, re-instantiated inside memories
scripts/ui/perception_dev_panel.gd        F9
shaders/include/psy_room|psy_victorian    room warp field / materialize; shared Victorian patterns
```
