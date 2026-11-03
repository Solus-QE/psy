# psy-godot — Milestone 1 architecture

Godot 4.7 · Forward+ · GDScript · no third-party assets or plugins. Everything
visible (geometry, materials, sky, audio) is procedural.

## Run

- **Play:** open the project, press **F5** (main scene `scenes/main.tscn`).
- **Smoke test (logic):** `godot --headless --path . -- --smoke-test`
- **Smoke test (render + screenshots):** `godot --path . -- --smoke-test --screenshots=/abs/dir`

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
| F3 / F4 / F8 | dev only: debug overlay · wind watch instantly · force ending |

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
| AI voice agents | Subclass `VoiceAgent` (`scripts/integrations/voice_agent.gd`), override `receive()`, call `speak()`, and register it with the `Integrations/VoiceAgents` node (`VoiceAgentRegistry`). Speech goes out through `GameState.narration`. |
| Real phone calls | Subclass `TelephonyBridge` and replace the `Integrations/Telephony` node (`NullTelephonyBridge`). Feed `call_ended(transcript)` into the generator below. |
| Memories from descriptions | `MemoryGenerator.generate(text) -> MemorySpec` (LLM goes here; currently a keyword heuristic), then `MemoryWorldBuilder.build(spec) -> GameWorld`, then `WorldManager.register_world()` and add its id to `GameState.world_cycle`. |
| Persistence | `MemoryStore` (autoload) keeps `user://memories.json` across sessions: session count, events, per-agent namespaces (`remember/recall`) and generated specs. |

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
scripts/integrations/            voice, telephony and memory-generation interfaces (stubs)
shaders/include|world|post|ui    shared include, surfaces, post FX, eyelids
tests/smoke_test.gd              scripted playthrough + assertions + screenshots
```
