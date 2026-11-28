# Generated memories (Milestone 2)

A description of an imagined memory becomes a validated JSON scene specification. That specification is built procedurally into a navigable `GameWorld`. The player steps into it through the landscape painting, and it slowly comes apart the longer they stay.

The phone and Studio preserve supported details explicitly named by the player. Before validation, both generation paths apply direct object colors and counts, corridor wall colors, doors at the corridor's end, and exact sign wording from typed or spoken descriptions. The builder uses those values for placement and materials.

When a generated memory has several zones, the game aligns door openings on both sides, connects adjacent rooms where a doorway is missing, and keeps loose props away from the thresholds. It rejects layouts with no walkable route to every room so generation can fall back before the painting opens.

If a description includes both daytime and nighttime, `lighting.day_night_cycle` lets the same place pass between them as the player explores. When the model leaves an explicitly requested interior out of the layout, the game uses its local generator. That generator can build a school with a furnished classroom and a connected corridor, and both paths preserve a requested wall clock as a wall fixture.

```
text ─▶ MemoryGenerator ──────────────▶ raw JSON (untrusted)
         ├ HeuristicMemoryGenerator     (offline keywords)
         └ LlmMemoryGenerator ─HTTP─▶ tools/memory_proxy ─▶ OpenRouter / any OpenAI-compatible API
raw JSON ─▶ MemorySpecValidator + MemorySchema ─▶ MemorySpec (normalised) | errors
MemorySpec ─▶ MemoryWorldBuilder ─▶ MemoryWorld + manifest
                ├ MemoryLightingBuilder   environment, sky, fog, sun/moon, point lights, shafts
                ├ MemoryLayoutBuilder     floors, walls+windows, roofs (holes), colonnades, caves, terrain, water
                ├ MemoryObjectLibrary     34 object kinds (6 reuse the Victorian room's props)
                ├ MemoryPlacement         rows / ring / along_walls / path / center / scatter / explicit
                ├ MemoryWeatherBuilder    rain, drizzle, storm, snow, ash, dust, leaves + ambience
                └ MemoryInstability       + 7 effects
MemorySystem: register with WorldManager · arm the painting · enter/collapse transitions
```

## How to test

### In the game (F6 developer panel, debug builds)

1. Run the project (F5) and wait for the waking sequence.
2. Press **F6**. The game pauses and the panel opens on the left.
3. Either:
   - Type a description and press **Generate (offline)**, or
   - Press **Generate (LLM proxy)** (see below), or
   - Pick an example and press **Load example**, or
   - Edit the JSON yourself and press **Build & arm painting**.

   Validation errors and warnings are listed at the bottom, followed by a manifest of what was built.
4. Close the panel (F6 or Esc). Walk to the landscape painting to the left of the window. It glows faintly, and its prompt reads **[E] Step into the painting**. Press E.
   - **Enter now** in the panel skips the walk.
5. Explore the memory:
   - WASD and the mouse move and look.
   - E interacts. Candles and lanterns light and snuff, doors and crates open, the well breathes, and most things narrate something.
   - Statues with `watch_player` turn toward you only while you aren't looking at them.
   - The painting you came through hangs behind your spawn point.
6. Watch it decay. Instability starts after 40 s and is complete about 200 s later, passing through named stages while the bedroom re-forms inside it. Then the memory collapses and you wake in the bedroom.
   - **+25%** in the panel jumps ahead.
   - **Leave memory** abandons it.
7. Blink loop: wind the watch (Q, then E, or F4 in a dev build), then blink with the left mouse button.
   - memory → plains → the same memory, with your position and its decay preserved.
   - Every blink still advances the entity.

### LLM generation (OpenRouter)

The game never holds an API key. A small local proxy holds it:

```sh
cp tools/memory_proxy/.env.example tools/memory_proxy/.env   # .env is gitignored
# edit it: OPENROUTER_API_KEY=sk-or-...  and optionally MEMORY_LLM_MODEL=<model id>
#   (default "openrouter/auto"; models with structured outputs (json_schema) work best)
python3 tools/memory_proxy/memory_proxy.py  # listens on http://127.0.0.1:8765/v1/memory
```

Real environment variables (`export OPENROUTER_API_KEY=...`) override the `.env` file, and `--env-file PATH` reads a different file. `--model ID` overrides the model for one run.

The proxy sends the schema and both example memories in the prompt, and asks for plain JSON mode (`json_object`). `MEMORY_LLM_RESPONSE_FORMAT=json_schema` turns on strict structured outputs instead. With some providers, strict mode returns valid JSON that leaves most of the scene out, so it is not the default. `none` is for models that support neither mode.

Then use **Generate (LLM proxy)** in the F6 panel.

Optional environment variables:

| Variable | Purpose |
|---|---|
| `MEMORY_LLM_BASE_URL` | Any OpenAI-compatible endpoint, e.g. a local model server |
| `MEMORY_LLM_TIMEOUT` | Upstream timeout in seconds |
| `PSY_MEMORY_PROXY_URL` | Tells the game where the proxy is |

`python3 tools/memory_proxy/memory_proxy.py --mock` runs without a key and returns the example specifications, so you can exercise the whole HTTP path offline.

How the proxy talks to the model:

- It sends the JSON Schema as `response_format: json_schema`. If the model rejects that, it falls back to `json_object`.
- It extracts JSON from fenced or chatty replies.
- It asks once for a correction if the reply isn't valid JSON.
- It caps request and response sizes.
- It binds to 127.0.0.1 by default and redacts the key from every error.

### Automated

```sh
godot --headless --path . -- --memory-test                        # memory system (≈50 s)
godot --path . -- --memory-test --screenshots=/abs/dir             # same, with screenshots (needs a GPU)
godot --headless --path . -- --memory-test --with-proxy=http://127.0.0.1:8765/v1/memory   # + live proxy round trip
godot --path . -- --memory-test --spec-dir=/abs/dir --screenshots=/abs/shots   # explore every spec / saved proxy reply in a folder
godot --headless --path . -- --smoke-test                         # Milestone 1 regression
python3 -m unittest discover -s tools/memory_proxy -p "test_*.py"  # proxy (fake upstream)
godot --headless --path . --script res://tools/export_memory_schema.gd   # regenerate the JSON Schema
```

`tests/memory_test.gd` covers:

- **Validation:** malformed JSON, the wrong root type or version, oversized input, wrong types, NaN, budget overflow, unknown or path-like kinds, 1 MB strings, plus 150 fuzzed specifications, 25 of which are built.
- **Schema drift:** the schema file must match `MemorySchema`.
- **The offline generator.**
- **The LLM client's failure modes.**
- **Both examples, entered through the painting.** For each:
  - spawn on the floor and walk
  - stopped by a wall
  - every requested object built and counted against the spec
  - weather, roof holes, windows, lights and interactables
  - an interaction through the crosshair
  - watching statues and swaying objects
- **The F6 panel.**
- **Instability:** it rises inside the memory, is frozen in the plains, resumes exactly where it left off, and collapses back to the room.
- **The blink loop:** memory ⇄ plains, with the entity advancing.
- **The ending lockout.**

Each section must run to completion, or the run fails.

## The scene specification

The authoritative definition is `scripts/memory/memory_schema.gd`. It is exported to `schemas/memory_scene.schema.json`, which documents every field and is what the LLM receives. Both examples in `data/memories/examples/` validate with zero warnings.

Top-level blocks (everything except `schema_version` is optional, and defaults are sensible):

| Block | Contents |
|---|---|
| `title`, `source_description`, `seed`, `mood` | `mood` tints light and colour: calm · melancholy · uneasy · dread · nostalgic · serene · feverish |
| `layout` | `kind` (interiors: hall · room · corridor · cave; exteriors: field · courtyard · shore), `size` [w, h, d] m, `terrain` flat · hills · dunes, `ground_material` |
| `architecture` | `style`, `wall_material`, `floor_material`, `roof` {kind none · flat · vaulted · gabled · broken, `holes` 0–0.9}, `columns` {rows, per_row}, `windows` {per_side, style, stained, glow_color} |
| `lighting` | `time_of_day` dawn · day · dusk · night · void, ambient/sun/sky colour overrides, `lights[]` {kind candle · lamp · fire · glow · shaft, position?, colour, energy, range, flicker} |
| `weather` | `kind` none · rain · drizzle · storm · snow · ash · dust · leaves, `intensity`, `through_roof` |
| `atmosphere` | fog density/colour, saturation, contrast, screen `tint`, ambient `sound` |
| `objects[]` | `kind`, `name`, `count`, `placement`, `position`, `rotation_y`, `scale`, `material`, `color`, `anchored`, `interaction` {type inspect · toggle_light · open · sound · pick_up · none, prompt, message, altered_message, sound}, `behaviors[]` watch_player · sway · bob · flicker · slow_turn |
| `instability` | `rate`, `collapse`, `max_level` |
| `spawn` | `position`, `facing_deg` |

Coordinates are metres from the layout centre, with the floor at y = 0. −z is the far end the player first faces, and +z is behind the spawn. For explicit objects, y is the height above the ground. Placement modes let a generator avoid coordinates entirely.

### Safety model

- Model output is **data only**. No field names a script, class, resource path or expression. Every kind, material, sound and behaviour is looked up in a whitelist, and anything else is dropped or replaced.
- **Fatal errors, where nothing is built:**
  - unparsable JSON
  - input over 64 KB
  - a root that isn't an object
  - a `schema_version` other than 1
- **Everything else is repaired, with a warning:**
  - numbers are clamped
  - wrong types fall back to defaults
  - aliases are mapped ("cathedral" → hall, "tombstone" → gravestone)
  - unknown keys are ignored
  - strings are truncated and stripped of control characters
- **Budgets:** at most 48 object entries, 300 instances in total and 12 dynamic lights. Shadows are capped at the sun plus 2 omni lights.
- The API key lives only in the proxy's environment.

## Instability

- `MemoryInstability` is a child of the `MemoryWorld`, so it advances only while the memory is the active world. It pauses in the plains, in the room and while the game is paused.
- Its curve is `config/memory_instability_default.tres`:
  - grace 40 s, ramp 200 s, exponent 1.6 (Milestone 4: a longer explorable stretch)
  - collapse after 6 s at the maximum
  - per-effect weights
  - the **stage table** (Milestone 4): Lucid, Fading, Slipping, Merging and Unravelling, each a keyframe of deterioration channels (blur, translucency, deform, detail_loss, relocate, audio_fragment, persistence, merge, merge_light, merge_audio)
- A spec can scale the curve with `instability.rate`, set `max_level`, or disable collapse.
- The decay speed can be multiplied at runtime (F9 panel, `PerceptionSettings`).
- Full description of the stages, the new effects and the merge with the Victorian room: [`PERCEPTION_SYSTEM.md`](PERCEPTION_SYSTEM.md).

| Effect | Does |
|---|---|
| `SurfaceShaderEffect` | Publishes `psy_memory_instability`. `memory_surface.gdshader` shears faces, drifts colour toward bleached sepia and, past 0.5, dissolves holes with glowing rims |
| `PostFxEffect` | `memory_unravel.gdshader`: slice tearing, ghost double image, chromatic bleed, grain, breathing vignette, plus the memory's mood/atmosphere tint. Lives on a CanvasLayer owned by the memory, so the Milestone 1 FX stack is untouched |
| `LightEffect` | Lights dim, sicken in colour and drop out |
| `FogEffect` | The air thickens and desaturates |
| `ObjectDriftEffect` | Unanchored objects creep and turn |
| `SoundscapeEffect` | Ambience detunes, and a drone rises |
| `RoomBleedEffect` | From 0.4, ghosts of the Victorian room (clock, armchair, chair, a wallpapered wall) flicker in at the edge of vision and vanish when looked at. They stop once the real merge is under way |
| `ObjectFadeEffect` (M4) | Objects turn translucent unless looked at directly; small details vanish for good while unseen |
| `MemoryShiftEffect` (M4) | Familiar objects are moved somewhere unexpected while out of view |
| `RoomMergeEffect` (M4) | The bedroom re-forms inside the memory: real room props (via `RoomBlueprint`) materialise around the entry frame, the architecture is repainted as damask, wainscot and floorboards, and the light and sound become the room's |

Milestone 4 also extends `SurfaceShaderEffect` (blur and deformation), `PostFxEffect` (peripheral forgetting and the room grade), `LightEffect` (flash-safe dips, warming to the lamp colour) and `SoundscapeEffect` (the MemoryAmbience bus, stutters, whispers and voice echoes).

To add an effect, subclass `MemoryInstabilityEffect` and implement `effect_id()`, `setup()`, `apply(level, delta)` and `suspend()`. Add it in `MemoryWorldBuilder._build_instability()`, and give it a weight in the profile.

## Integration with Milestone 1

- **`GameState`:** `room_side_world()` and `set_room_side_world()` swap `world_cycle[0]`, so `commit_blink()` is unchanged. `reset()` restores the default cycle.
- **`BlinkController.request_transition(action)`:** a slow blink that runs `action` with the eyes closed. It doesn't commit a blink and doesn't advance the entity.
- **`WorldManager`:** `unregister_world()` and `has_world()` were added. `GameWorld.orient_on_first_entry` turns the player to face into a memory on first entry.
- **Painting:** the landscape painting's interactable is in group `memory_portal`. `MemorySystem` rewrites its prompt while a memory is loaded and restores it afterwards.
- **`MemoryStore`:** records `memory_loaded`, `memory_entered`, `memory_collapsed` and `memory_object_taken`, and keeps every generated spec in `generated_memories`.

## Cross-playthrough contamination (Milestone 5)

Between validation and building, `MemorySystem.load_spec` asks `MemoryStore.plan_contamination()` for fragments of memories formed in earlier playthroughs: named objects, objects with their own words, things the player touched. They are appended as ordinary object entries, and the result is validated again. If that fails, the spec is built exactly as generated. The builder, the schema and the generators are unchanged. The record keeps both the generated (base) spec and the built (final) one, so `MemorySystem.load_record(id)` can rebuild it. See [`NARRATIVE_SYSTEM.md`](NARRATIVE_SYSTEM.md).

## What unrestricted natural-language generation still needs

The pipeline is complete and safe, but expressiveness is bounded by the vocabulary:

1. **A real model run and prompt iteration.** The proxy has been tested against a fake upstream and in mock mode, not against a live model, because no key was available here. Run it against two or three OpenRouter models and compare validator warnings and how well the result matches the description. Tune `SYSTEM_PROMPT` and pick a default model that supports `json_schema`.
2. **A wider vocabulary.** There are 34 object kinds, 7 layouts and fixed styles. Arbitrary memories ("my first car", "a hospital waiting room", "a fairground") need either:
   - many more kinds, or
   - a compositional primitive layer: objects described as assemblies of validated boxes, cylinders and spheres with materials, still data-only and budgeted.

   That is the main limit on "unrestricted".
3. **Layout composition.** One space per memory today. Multi-room memories need connected rooms and corridors (a graph of spaces), doors between them, and interior/exterior transitions.
4. **Semantic placement.** Relations such as "on the table", "beside the bed" or "facing the window" are needed instead of only modes and coordinates.
5. **Assets.** Everything is procedural primitives. Imported models, textures and recorded audio, chosen by tag, would raise fidelity a lot.
6. **Iterative repair.** Feed `MemoryValidationResult.warnings` back to the model for a second pass when it used unknown kinds.
7. **Latency and caching.** LLM calls take seconds. During the phone call, the description should stream into the proxy, and the memory should be pre-generated before the call ends.
8. **Telephony.** Done in Milestones 3A and 3B: a phone call's transcript goes `TelephonyBridge.call_ended(transcript)` → `LlmMemoryGenerator` → `MemorySystem.load_spec()`. See [`PHONE_SYSTEM.md`](PHONE_SYSTEM.md).
9. **A deeper merge with the room.** Done in Milestone 4 (`RoomMergeEffect`, see [`PERCEPTION_SYSTEM.md`](PERCEPTION_SYSTEM.md)). Still open: the merge running the other way, with memory residue left behind in the bedroom.
