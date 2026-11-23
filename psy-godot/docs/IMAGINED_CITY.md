# The Imagined City: the desk city swallows you (Milestone 8)

The toy city on the bedroom desk is built from everything you have imagined. Once the watch is wound and at least one memory exists (this night or an earlier one), the desk city offers **Lean closer**. You lean in over the desk, the view narrows and the little buildings lean toward you, your eyes close, and you wake in its streets at full size.

Every block around the clock tower is one of your past memories. You don't govern it: **attention is the only control.**
- A district you look at holds still and settles back into what it was.
- A district you look away from gets reworked by the voices, and they tell you so.
- A district left unwatched long enough crumbles. That memory then comes back less often.

The city takes the bedroom's place in the blink loop: blinking still goes to the plains, and the figure keeps coming. The clock tower's door (**Climb the stairs**) brings you back to the desk.

## The same city

`CityPlan.generate(seed, 80, 60)` is the desk city as data. It replays `MiniatureCity._build`'s random sequence call for call, without building anything. `tests/city_test.gd` checks that every building matches the miniature's, in the same order with the same height and colour. **If `MiniatureCity._build` changes how it uses random numbers, change `CityPlan.generate` the same way.**

`ImaginedCityBuilder` builds the plan at 150× scale: one stud is 1.2 m, one brick 1.44 m. The city is 96 × 72 m: 4 × 3 blocks of 19.2 m, with 4.8 m roads. The clock tower is 58 m plus its spire.

## Districts

`ImaginedCityBuilder.ranked_memories(history)` lists the past memories (not reconstructions, one per title) by salience:

```
salience = 1 + 0.5 x touches + 0.4 x later memories it seeped into (contamination)
             + 0.3 x voice additions (Voice Council) - 0.6 x times it crumbled here
```

The most salient memories take the blocks nearest the tower. In a memory district:
- **Buildings** keep the plan's footprints, coloured toward the memory's mood, and taller the more it mattered (× 0.7 to 1.9).
- **The largest lot is a plaza** (a park block is all plaza) holding up to 5 of the memory's objects: what the voices added first (with their `AuthorMark`), then the objects it was remembered for (its fragments). They are built with `RoomContamination.build_object` at full scale.
- **A sign** shows its title, and who shaped it.
- **A light** in its mood's colour hangs over the plaza (at most 12 such lights).

Blocks without a memory are anonymous, darker, lower streets. Memories beyond the 11 blocks are counted as outskirts and not built.

`shaders/world/imagined_city.gdshader` is one material for every building:
- breathing and leaning toward you in metres, scaled by `psy_fx_city` (with a small floor) and `psy_motion_scale`
- a steady window grid that never flashes
- per-building `growth`, `dissolve` and `tint` (the shaping voice's colour)

## Attention (`DistrictAttention`)

It only runs while the city is the active world, so neglect only builds up while you are there. "Watched" means inside a cone around the view direction (cos > 0.55, within 150 m; `ViewUtil.is_seen`).

| State | Effect |
|---|---|
| Watched | Stability rises (+0.3/s). Buildings ease back to their true height (0.15/s) and moved objects drift home. |
| Unwatched | Stability drains (-0.02/s). Every 4 to 10 s a voice reworks the district: 1 to 3 buildings get a new height (0.55 to 1.55×, eased while you aren't looking) and objects move up to 1.6 m. It is attributed to a voice: one that shaped the district half the time, otherwise by interest in `district_reworked`. A `district_reworked` voice event follows, at most every 15 s. |
| Neglected | Unwatched for `crumble_after` (60 s) with stability below 0.35, and at most one crumble every 90 s: the district dissolves over 4 s, its collision goes, and it stays gone for this visit. |

When a district crumbles:
- The memory's record gets `crumbled: n`, and a `district_crumbled` narrative record is written.
- `ContaminationPlanner.rank` weights that memory's fragments by 0.5^n, so it seeps into new memories less often.
- It ranks lower the next time the city is built.
- The voices hear `district_crumbled`.

## The engulf (`CityEngulfSequence`)

- **Allowed when:** the watch is wound, it isn't the ending or the wake-up, you are in the bedroom and not inside a memory, and there is at least one memory. The desk city's prompt is then *Lean closer*; otherwise it behaves as before.
- **Lean-in (3.2 s):** movement freezes, you are moved 0.55 m from the city and turned toward it, and the view narrows by 34° (through `update_effect`, so the comfort settings apply).
- **Transition:** a long blink (close 1.6 s, hold 1.4 s, open 2.6 s, × the transition-speed setting). While the eyes are closed the city is rebuilt from the history (about 30 ms), registered, and put on the room side of the blink loop.
- **The way back:** the tower door, with a shorter blink. The room side is restored, the city is unregistered and freed, and you are back in front of the desk.
- **Voice events:** `city_entered` (with the district titles) and `city_left`.

## Tests

```sh
godot --headless --path . -- --city-test
godot --path . -- --city-test --screenshots=/abs/dir
```

The test uses its own history store (`user://city_test.json`) and checks:
- that the plan matches the desk city
- refusal with no memories
- districts, names, the order by salience, and the voices' marks
- the spawn point
- that watched districts hold still while unwatched ones are reworked, and watching settles them
- a crumble, its history record and the contamination penalty
- the blink loop, the way back and a rebuild
- that the ending still forces the plains
