# Perception, deterioration and merging (Milestone 4)

Reality comes apart in layers. After the watch is wound, the Victorian room changes one effect family at a time. A generated memory decays through named stages. As it decays, the bedroom re-forms inside it until the two places overlap. All of this runs on one set of global shader uniforms, plus a few runtime audio buses. The blink and entity rules are untouched.

```
GameState ──▶ PerceptionDirector ──▶ psy_fx_<family>, psy_event, psy_focus ─▶ room shaders, post FX, city
   ▲              ▲  (PerceptionProfile: staged ranges)      AfterimageFx ─▶ AfterimageEffect (compute)
   │              └── PerceptionSettings (comfort + dev) ─▶ psy_motion_scale, psy_distortion_scale, psy_flash_safe
MemoryInstability (inside the MemoryWorld)
   level ─▶ MemoryDecayStage keyframes ─▶ channels ─▶ effects
     blur/deform/persistence ─▶ SurfaceShaderEffect ─▶ psy_memory_blur, psy_memory_deform
     translucency/detail_loss ─▶ ObjectFadeEffect
     relocate               ─▶ MemoryShiftEffect
     audio_fragment         ─▶ SoundscapeEffect ─▶ MemoryAmbience bus
     merge/merge_light/merge_audio ─▶ RoomMergeEffect ─▶ psy_memory_merge, psy_merge_origin, RoomBleed bus
SoundscapeDirector ─▶ Ambience transition filter + Afterimage bus (every world change)
```

## How to test it

### Automated

```sh
godot --headless --path . -- --perception-test                       # the whole Milestone 4 sequence (~2.5 min)
godot --path . -- --perception-test --screenshots=/abs/dir           # same, rendered, with screenshots + FPS
godot --headless --path . -- --smoke-test                            # Milestone 1 regression
godot --headless --path . -- --memory-test                           # Milestone 2 regression
godot --headless --path . -- --voice-test                            # Milestone 3A regression
godot --headless --path . -- --phone-test                            # Milestone 3B regression
```

`tests/perception_test.gd` plays the real game, in this order:

1. **Explore the room.** You can walk, and no effect is active yet.
2. **Wind the watch.**
3. **The effects arrive in stages.**
   - Breathing begins first, while spatial distortion is still off, and nothing starts at full strength.
   - Intensity keeps creeping up without any blinks.
   - At a high level every family is active, and the trails effect runs on the GPU.
   - The city holds still while you look at it, and changes its skyline while you look away.
   - The clock's time slips.
   - Whispers play.
   - Someone else's breathing is positioned in the room.
   - The room's sound lingers as an afterimage when you blink to the plains, and the room inhales when you come back.
4. **The phone call.**
   - The phone rings, and the room flinches.
   - You answer and type a description.
   - Your eyes close, and the description becomes a memory, built offline.
   - The room's furniture is recorded for the merge.
5. **Enter through the painting** with the crosshair and E.
6. **Deterioration.**
   - The memory starts lucid, with nothing slipping yet.
   - It then passes through Lucid → Fading → Slipping → Merging, and no channel ever decreases.
   - Textures blur and architecture deforms.
   - Objects turn translucent.
   - An object you studied turns up somewhere else, never closer than 2 m to you.
   - Small details vanish while out of view.
   - The memory's sound muffles.
7. **The merge.**
   - Fragments of the room form in their designed order.
   - The grandfather clock materialises completely, becomes solid, and ticks through the RoomBleed bus.
   - The crosshair finds the clock and pressing E answers as *your* clock.
   - The wallpaper front spreads through the architecture.
   - The light turns toward the room's, and the room is heard more clearly.
8. **Blink to the plains.**
   - The entity advances.
   - Every `psy_memory_*` uniform is 0.
   - The level, the channels, the fragments and the moved objects are all frozen.
9. **Blink back.** You return to the same memory, with every fragment and moved object exactly where it was. Decay resumes from where it stopped.
10. **The memory folds back into the room.** The memory is freed, and room → plains → room still works, with the entity advancing.

The test also checks the comfort settings:

- Reduced motion damps the motion families.
- Reduced distortion damps colour splitting.
- An effect intensity of 0 turns every family off.
- Limit flashes turns a lightning strike into a 0.3 s swell. Without it, the original strobe returns.

### By hand

1. Run the game (F5). Walk around the bedroom: nothing is wrong yet.
2. Press **Q**, then **E**, to wind the watch (**F4** does it instantly in a debug build).
   - Over the next minutes the walls begin to breathe as one membrane, and the city on the desk starts to breathe and lean toward you.
   - Colours lose their anchor, and the edges of the image split.
   - The damask folds into a turning kaleidoscope, and the furniture swells and shrinks.
   - Bright things leave trails, and the far side of the room recedes.
   - The clock starts to stall, stutter and tick backwards.
   - Whispers come from behind you, and someone breathes behind the corridor door, in the wardrobe, under the bed.
   - Look away from the city and back: its skyline is different.
   - **F9** opens the perception panel. *Force perception* jumps straight to any level.
3. **Blink** (left mouse). The room inhales when you return, and the old soundscape fades as an echo.
4. **The phone.** Wait for it to ring, or use the F7 voice panel. Press **E** to answer, then describe a place, for example: *"a courtyard garden at dusk, drizzle on the stones, crates and barrels by a well, lanterns along the path"*. Your eyes close while the memory is written.
5. Press **E** on the glowing landscape painting.
6. **Explore.** The memory is lucid for the first 40 s. Then, about 4 minutes in total:
   - **Fading** (12 %): surfaces lose clarity, and the room's sounds come faintly through the walls.
   - **Slipping** (35 %):
     - Objects grow translucent unless you look straight at them.
     - Small things vanish when you are not looking.
     - Something you looked at for a while turns up behind you.
     - Ceilings sag and walls bow.
     - The sound stutters and echoes.
     - Your rug appears on the ground.
   - **Merging** (60 %):
     - The bedroom reassembles around the frame you came through: clock, armchair, portrait, nightstand, wardrobe, bookshelf, bed, desk with the city, fireplace, window, and the locked door, standing alone.
     - The memory's walls turn to damask and wainscot, and its floor to floorboards.
     - The light becomes the room's lamp-light.
     - Everything you can touch answers as yours.
   - **Unravelling** (85 %): holes open in what is left of the memory, and then it folds back into the bedroom.

   **F3** shows the stage and channels. The F9 panel jumps to any stage and can force the merge.
7. **Blink** to the plains and back as often as you like. The memory waits for you exactly as it was, and every blink still brings the figure closer.
8. **Esc → Visual comfort** has the effect intensity slider and the reduced motion, reduced distortion and limit flashes options. Limit flashes is on by default.

## The room (`PerceptionDirector`, `PerceptionProfile`)

`config/perception_profile.tres` gives every effect family an onset → full range on the smoothed perception intensity:

| Family | Onset → full | What it drives |
|---|---|---|
| breathe | 0.02 → 0.25 | The room field breathes as a membrane, and props breathe |
| color | 0.08 → 0.4 | Hue drift, split toning and warm bloom (`vignette_grade`) |
| chroma | 0.12 → 0.5 | Radial, then rotational, colour split |
| pattern | 0.15 → 0.55 | The damask kaleidoscope and moiré, flowing floor grain, the rug spiral, lattices in the plaster |
| scale | 0.22 → 0.6 | Perceived size: props swell, shrink and stretch about their feet |
| trails | 0.3 → 0.7 | Afterimages and visual persistence (a compositor effect) |
| space | 0.35 → 0.75 | Teleopsia (the far side recedes), a dolly-zoom FOV, the ceiling lifts |
| city | 0.0 → 0.4 (× onset) | The living miniature city |

The ramp itself:

- The watch onset still ramps intensity to 0.35 over 18 s.
- After that, `perception_creep_per_second` (0.0015) adds up to `perception_creep_max` (0.25), so the room keeps escalating even if you never blink.
- Each world-shifting blink still adds `perception_per_blink`.

**Room shaders.** `shaders/include/psy_room.gdshaderinc` is applied in **world space**.

- **Watertight surfaces.** Every room surface (walls, wood, plaster, rug, glass, flames, paintings, the window, the city) follows the same continuous field. The walls stay watertight and the wainscot stays on them. The walls and ceiling are subdivided so they can bend.
- **Perceived size.** `ProcProp` gives its meshes the `psy_anchor` instance uniform: the prop's feet plus a seed. The whole prop scales coherently. Architecture sets `perceived_scale_weight = 0`. The city shares the desk's anchor (`scale_with`).
- **Collisions.** Everything within reach stays where its collider is. Teleopsia only displaces geometry beyond about 1.3 m.
- **Leak gate.** `psy_room_active` is 1 only while the room is the active world. That keeps the warp out of memories, which reuse the room's props.

**Events.** `PerceptionDirector.pulse()` drives `psy_event`, which every room shader and post pass reacts to. It is triggered by:

- arriving in a world after a blink
- an irregular clock tick
- each ring of the telephone
- interacting with something (`focus_at()` also makes that object loom larger)
- a memory folding shut

**The city** (`miniature_city.gd`, `brick_city.gdshader`, `city_lights.gdshader`):

- Buildings lean toward the camera.
- Windows facing you light up.
- Light rolls outward from the tower with the breath.
- The tower clock runs backwards in lurches.
- Tiny headlights crawl the roads, surging on the inhale.
- A murmur of tiny voices is heard up close.
- While unobserved, per-building `growth` and the tower's rotation change.

**Sound in the room:**

- `BreathWanderer` is someone else's breathing, synced to the shared rhythm. It moves between hiding places only while both spots are unseen.
- `ClockTicker` adds stretch, stutter, reverse and stall distortions, and the pendulum freezes during a stall.
- `WhisperField` plays whispers.

## Memories (`MemoryInstability`, `MemoryDecayStage`)

`config/memory_instability_default.tres`:

- grace 40 s, ramp 200 s, exponent 1.6
- collapse 6 s after the maximum
- the stage table

Each stage is a keyframe of channel values at a level. Channels ease (smoothstep) between keyframes, and a channel a stage leaves out holds its value.

| Stage | Starts at | Main channels |
|---|---|---|
| Lucid | 0 | Nothing |
| Fading | 0.12 | blur 0.05, merge_audio 0.05 |
| Slipping | 0.35 | blur .4, translucency .15, deform .12, detail_loss .1, relocate .25, audio_fragment .3, persistence .15, merge .05 |
| Merging | 0.6 | blur .65, translucency .55, deform .45, detail_loss .5, relocate .7, audio .6, merge .45, merge_light .4, merge_audio .65 |
| Unravelling | 0.85 → 1 | Everything toward 1; the old dissolve opens holes |

**API.**

- `level`, `set_level()`, collapse and the voice bands are unchanged.
- New: `channel(id)`, `stage_index`, `stage_id()`, `stage_name()`, `set_stage(i)`, `merge_override`, the signal `stage_changed`, and the static `active_channels`.
- Decay only advances while the memory is in the tree, scaled by `PerceptionSettings.memory_decay_speed()`.
- `_exit_tree()` resets every `psy_memory_*` global.

| Effect | Does |
|---|---|
| `SurfaceShaderEffect` | Publishes `psy_memory_instability`, `_blur`, `_deform`, `_persistence`. `memory_surface.gdshader` smudges and averages its patterns, softens their edges, and dulls them. It also bends architecture in a world-space field, more high up and far away. Layout meshes are subdivided and flagged with `memory_architecture`. |
| `PostFxEffect` | `memory_unravel`, plus peripheral forgetting (blur toward the edges) and a grade that turns to the room's |
| `ObjectFadeEffect` | Seeded fragility drives translucency, and looking directly at an object restores it. Small details vanish for good while out of view, losing their collision too. |
| `MemoryShiftEffect` | Familiarity comes from attention and interaction. A familiar object, while unseen, moves behind you, into your path, or a few metres away facing you. It never comes within 2 m of you, and the move rewrites `base_position`. |
| `SoundscapeEffect` | The `MemoryAmbience` bus (low-pass, echo, chorus, lo-fi) follows blur and fragmentation. Loops stutter (seek-back) and drop out softly. Whispers, and from Slipping on, echoes of voice lines already heard. |
| `RoomMergeEffect` | See below |
| existing | Light (now flash-safe and warming to the lamp colour), fog, drift, and room_bleed ghosts, which stop once merge > 0.5 |

## The merge (`RoomMergeEffect`, `RoomBlueprint`)

**Reusable objects.**

- `MemorySystem.load_spec()` captures a `RoomBlueprint` of the real room: each ProcProp's script, transform and exported properties.
- Fragments are re-instantiated from the blueprint (`script.new()` plus the properties), so they are the room's own clock, city and portrait.
- The rug and the corridor door are rebuilt from the room's materials.

**Procedural placement.**

- The bedroom is mapped into the memory so that its landscape painting coincides with the memory's entry frame, turned 180°. The room's real layout therefore reassembles around the place where you came in.
- Fragments are kept inside the bounds.
- A painting or window with no wall nearby gets two mahogany posts to stand on.
- Memory objects in a fragment's footprint fade out and lose their collision.

**Order and timing.**

- Merge thresholds: rug 0.05, clock 0.1, armchair 0.2, portrait 0.3, nightstand 0.4, wardrobe 0.5, bookshelf 0.55, bed 0.6, desk 0.7 (with the city and chair after it), fireplace 0.8, window 0.85, door 0.9.
- Each fragment is built lazily, one per frame, 0.08 ahead of its threshold, hidden. Its sounds can already be heard.
- A fragment begins forming once every earlier fragment has begun. It prefers to start at the edge of vision (it waits at most 3 s while you stare) and never while you stand where it goes.
- It materialises over 5 s × the transition setting, with `psy_materialize`: a noise front with an ember rim.
- Its collision returns at 60 %.

**Interaction.** The fragment's Interactable speaks of where it is now ("Your clock. It keeps the bedroom's time in here…"). The ClockTicker, the fire and the props' lights keep working: lights lose their shadows, with at most 4 extra.

**Shader transition.** In `memory_surface`, `psy_memory_merge` and `psy_merge_origin` drive a front that spreads from the anchor and repaints architecture as the bedroom:

- walls become damask over a mahogany wainscot, with a picture rail
- floors become floorboards
- ceilings become plaster

The patterns are the room's own code (`psy_victorian.gdshaderinc`). The parts of the memory that have been given over to the room no longer dissolve.

**Light (`merge_light`).**

- Ambient colour and energy, exposure, volumetric albedo, fog colour and saturation all move toward the room's.
- The sun sets.
- The far haze clears to a bedroom's distance.
- A warm room light swells over the place where the room re-forms.

**Sound (`merge_audio`).**

- The room's clock, fire, drone and someone breathing behind the door play on the `RoomBleed` bus. Its low-pass opens from 350 Hz to 16 kHz: first through walls, then simply here.
- At the same time the memory's own sound recedes and fragments.

## Sound across worlds

| Piece | File |
|---|---|
| Runtime buses: Ambience (+ transition low-pass/amplify), MemoryAmbience, RoomBleed, AmbienceWhisper, Afterimage | `scripts/audio/ambience_buses.gd` |
| World transitions | `scripts/audio/soundscape_director.gd` |
| Whispers | `scripts/fx/whisper_field.gd` |
| Plains: thunder positioned in the strike direction, distant rolls even early, wind gusts from changing directions, grass rustle with the wind | `scripts/world/plains/storm_controller.gd` |
| New ProcAudio sounds: `whisper_a/b/c`, `tick_rev`, `city_murmur`, `wind_gust`, `thunder_far`, `grass_rustle`, `inhale` | `scripts/util/proc_audio.gd` |

**World transitions.** The outgoing world's loops keep playing on the Afterimage bus and fade (`GameWorld.soundscape_streams()`). The Ambience bus is muffled and dipped, then opens over about 1.3 s. A slow inhale plays on entering or leaving a memory.

**No ambient sound uses TTS.**

- Whispers are ProcAudio formant noise, or the voice system's own offline `VoiceSynth` in its "whisper" delivery, which is cached.
- Voice echoes reuse decoded lines from `VoiceStage.recent_streams`.

## Comfort, accessibility and tuning

`PerceptionSettings` (autoload) is saved in `user://settings.cfg`.

**Player settings** (Esc → Visual comfort):

| Setting | Effect |
|---|---|
| Effect intensity (0–150 %) | Multiplies every family |
| Reduced motion | Motion ×0.25: room field, prop scale, teleopsia, FOV/shake, warp, trails, city, memory deformation |
| Reduced distortion | Image ×0.3: colour, chroma, patterns, tearing, ghosting, memory blur |
| Limit flashes (**on by default**) | No luminance change faster than about 3 Hz: lightning swells over ≥ 0.25 s at about half its peak, the ending's inversion is a slow 0.3 Hz partial wash, tearing re-randomises at most 3×/s, memory light dropouts become ≥ 0.3 s dips, stormy memories swell instead of strobing |

**Development** (F9, debug builds):

- force perception
- per-family weights
- memory decay speed (×0–10)
- transition duration (×0.25–4: memory blinks, fragment forming, soundscape crossfades)
- jump to a decay stage
- force the merge
- event pulse
- reset

The F3 overlay shows the family weights, the stage, the channels and the fragment count.

**Designer files:**

- `config/perception_profile.tres`
- `config/memory_instability_default.tres`
- `config/game_config.tres` (creep)

All tests call `PerceptionSettings.use_defaults(false)`, so a player's saved settings never change test results.

## Performance

- **Shared uniforms and instance parameters.** Everything is driven by global uniforms and per-instance shader parameters. There are no per-frame material duplicates.
- **Vertex work.** The room field adds one `inverse(mat3)` per vertex in room shaders. The room has tens of thousands of vertices.
- **Trails.** One compute dispatch per frame, only while trails are above 0.01.
- **Merge.** Fragments are built lazily, one per frame, and only for memories that reach the merge. The city build is the largest single step.
- **Measured** on an RTX 4060 Laptop at 1280×720: the altered room ran at about 140 fps, and a memory in full merge at about 115–135 fps. `--perception-test` prints both figures.
