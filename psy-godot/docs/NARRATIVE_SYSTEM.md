# Persistent narrative memory and cross-playthrough contamination (Milestone 5)

Each launch looks like a fresh start: you wake up in the bedroom, the watch is unwound and the figure is back at the edge of the field. The game keeps a record of what happened before anyway. The voices remember it in their own ways. Things from earlier memories turn up inside new ones. Later on, small traces of them reach the bedroom.

The history is local: one JSON file under `user://`. It needs no service, and the game runs the same with or without the voice director.

```
game signals ─▶ MemoryStore (autoload) ─▶ NarrativeHistory (records, counters) ─▶ user://memories.json
                     │                                      │
                     │ stage (NarrativeProgression)          ├─▶ ContaminationPlanner ─▶ MemorySystem.load_spec (new memories)
                     │                                      ├─▶ RoomContamination      (the bedroom)
                     │                                      └─▶ NarrativeRecall ─▶ VoiceSystem.session_context()
                     │                                                               ├─▶ director: prompts (rare), mock lines
                     ▼                                                               └─▶ OfflineVoiceBackend: history_lines
              erase_narrative() ─▶ files deleted, director POST /v1/forget
```

## How to test it

### Automated (offline, free)

```sh
godot --headless --path . -- --narrative-test    # ~1 min: every mechanism, error and edge case
tests/restart_e2e.sh                               # ~3 min: the game is really closed and restarted between phases
tests/run_all.sh m5                                # everything, every milestone, with a summary
```

`restart_e2e.sh` runs the voice director in `--mock` mode with scripted lines, no TTS, no LLM and `--env-file /dev/null`, so no keys are loaded. It also runs the game with `--store=user://restart_e2e.json`, so your own history is not touched. The phases are:

1. **first:** first launch, no history. A phone call through the director, the description becomes a memory, the player steps through the painting and touches a statue, then quits.
2. **second:** restart. The visible game starts over: no blinks, room, painting unarmed, figure at its start, room untouched. The history is intact. A voice references the earlier night. A different description forms a different memory, which contains the statue from the first. Blinking, the entity, decay and the voices all still work.
3. **third:** another restart. Nothing is duplicated, and progression advances.
4. **hammer → after_kill:** the game is killed with `SIGKILL` while writing. On the next launch the store loads and the killed playthrough is closed as `interrupted`.
5. The director's `POST /v1/forget` deletes its logs.

`E2E_NO_DIRECTOR=1 tests/restart_e2e.sh` runs the same phases with the offline voices.

### By hand

1. Press F5. Wind the watch (Q, then E) and form a memory: answer the telephone, or use F6 → Generate → Build. Step into the painting, touch something, then quit (Esc → Quit).
2. Start again. The bedroom looks as it always did. Press **F10** (debug builds): the *Records* and *Memories* tabs show everything from before.
3. Form another memory. Unless this is the first night, it carries at least one object from the earlier memory, usually the one you touched. Inspect it after winding the watch.
4. To see later stages without many nights:
   - Use F10 → *Stage* (or `--narrative-stage=3`), or *Simulate 5*.
   - *Room traces*: *Re-roll*, or force one type (*Object*, *Painting*, *Sound*, *Text*).
   - *Voice references → Always* (or `--narrative-reference=1`) makes the voices let it show on every eligible line.
5. Esc → **Forget everything that happened here...**, pressed twice, erases it all. F10 is then empty.

## The store (`MemoryStore`, `NarrativeSchema`)

`user://memories.json`, schema v2:

- `sessions`, `events`, `namespaces`: the Milestone 1–4 API, unchanged (`record_event`, `remember/recall`, `events_of_kind`, `add_generated_memory`).
- `narrative.records`: the history, oldest first.
- `narrative.keys`: idempotency keys mapped to record ids.
- `narrative.counters`: playthroughs completed, memories formed, echoes noticed, entity arrivals, sessions. Progression reads these, and they survive pruning.
- `meta`: the open playthrough, when the history was erased, and the last session id.

A **record** looks like `{id, schema: 1, kind, t, session_id, session, playthrough, key?, salience, data}`. The kinds are:

| kind | written by | data |
|---|---|---|
| `session_started`, `playthrough_started` / `playthrough_ended` | MemoryStore | stage, score / outcome (`quit`, `restarted`, `entity_arrived`, `interrupted`), blinks, shifts, closest approach, duration, whether it counted |
| `phone_description` | the telephone's single delivery path | scrubbed text (≤600 chars), medium, voice, call ref |
| `phone_decision` | NarrativeRecorder | answered, let_ring, real_phone |
| `memory_formed` | MemorySystem | title, layout, source, link to the description, the **final spec** (what was built), the **base spec** (before contamination, only if something was injected), what was injected, and the extracted **fragments** |
| `memory_entered`, `memory_collapsed`, `memory_deteriorated` | MemorySystem / NarrativeRecorder | peak instability, decay bands 30/60/85 % |
| `memory_interaction`, `echo_noticed` | MemorySystem | object label, kind, action, where an echo came from |
| `voice_line` | VoiceSystem | lines a voice spoke *to the player* (≤200 chars), not phone lines |
| `watch_wound`, `entity_encounter`, `room_trace`, `store_recovered` | MemoryStore / RoomContamination | |

### Reliability

- **Writes** are debounced (0.5 s). Critical records (memories, descriptions, playthrough boundaries, echoes) are written at once. Every write goes to `memories.json.tmp`, which is then renamed over the store. The store is also written when the window closes and on exit.
- **Backup:** after every good load the store is copied to `memories.bak.json`.
- **Recovery:** an unreadable store is kept as `memories.corrupt-<time>.json`. The game then loads the backup, or else an interrupted write's `.tmp`, or else a fresh store, and records `store_recovered`. A store written by a newer version is left alone and never overwritten.
- **Validation:** each record is checked on its own (kind whitelist, types, size limits: 4 KB, or 160 KB for memories). A bad record is dropped without losing the rest.
- **Migration:** a v1 store (Milestones 1–4) is copied to `memories.v1.json`, then converted. Its generated specs become `memory_formed` records with fragments, and earlier phone answers become scrubbed `phone_description` records. v1 could not tell real playthroughs from test runs, so progression restarts at *residue* at most.
- **Idempotency:** a real-phone result delivered twice, a retried request or the same spec loaded twice in one playthrough returns the existing record. The keys are `call:<ref>`, `mem:ref:<ref>`, `mem:<spec hash>:<playthrough>`, `echo:<memory>:<object>` and `end:<playthrough>`. Keys outlive pruned records, so a late duplicate is still recognised.
- **Caps:** 600 records, with per-kind caps for chatty kinds. Memories, descriptions, echoes and outcomes are kept first. Only the 40 newest memories keep full specs; older ones keep their title and fragments.
- **Tests:** test runs never use your store.
  - The Milestone 1–4 suites use `memories_test.json`, wiped at the start of every run, with narrative effects off so they stay deterministic. Before this milestone, the phone and perception tests wrote to the real store.
  - `--narrative-test` uses its own files.
  - `--store=user://<file>` picks any file.

**Reconstruction:** `MemorySystem.load_record(id)` rebuilds a memory from its stored final spec. The seed is part of the spec, so the result is the same place, echoes included. A rebuild is recorded as `memory_formed` with `reconstructed_from` and is not counted as a new memory.

## Progression (`config/narrative_progression.tres`)

`score = 1.0 × playthroughs completed + 0.5 × memories formed + 0.25 × echoes noticed`. A playthrough counts as completed if it lasted at least 20 s, or formed a memory, or the watch was wound. The stage is fixed when a playthrough starts.

| stage | from score | new memories | bedroom | voices (reference chance per line) |
|---|---|---|---|---|
| first | 0 | nothing | nothing | nothing |
| residue | 1 | always 1 object fragment | nothing | 1 recollection each, 15 % |
| echo | 3 | 1–2 objects; inspected after the watch is wound, one in four names the memory it came from | 30 %: 1 trace (painting, text, object) | 2 each, 25 %, notices repeated behaviour |
| bleed | 6 | 1–3 objects ×1–2; stained glass; a silent memory gets an old sound | 50 %: up to 2 (+ sound) | 3 each, 35 % |
| saturation | 10 | 1–4 objects; also weather | 75 %: up to 3 | 3 each, 50 % |

Every value lives in the `.tres` file, one `NarrativeStage` per stage. Blinking, the entity's approach and memory decay are not changed by any stage.

**No ending yet.** `NarrativeHistory.pressures()` tracks two separate quantities: *memory* (accumulated memories and echoes) and *entity* (arrivals and closest approach). They are shown in F10, but nothing acts on them yet, so either can drive a later ending: memories overwhelming reality, or the figure reaching you.

## Contamination of new memories (`FragmentExtractor`, `ContaminationPlanner`)

When a memory forms, its validated spec is reduced to **fragments** and stored with its record:

- object entries: kind, name, material, colour, scale, behaviours, words;
- stained glass and column material;
- the ambient sound and the weather;
- the sky colours, used by the bedroom painting.

Salience favours what is distinctive: a named object, one with its own words, one that watches or sways, a single placed piece, a recognisable kind (statue, mirror, swing, well...). Masses of trees or pews score low.

`MemorySystem.load_spec` then works in this order:

1. **validate**;
2. **plan contamination** from memories of *other* playthroughs. Fragments are ranked by salience, plus a bonus for what the player touched (`memory_interaction`, `echo_noticed`), weighted by recency, so the past that returns is the past you engaged with;
3. append the chosen fragments as ordinary object entries. Placement is `path` for the first, so you pass it, and `scatter` after that. Each keeps its name, material, behaviours and message. After the watch is wound its `altered_message` reads as familiar ("You have stood in front of this before.", "It was in \"…\". You left it there.");
4. **re-validate** the result with `MemorySpecValidator`. If that fails, the original spec is built unchanged. The builder only ever sees a normal spec.
5. **build**. The injected objects are tagged with `echo` metadata. Touching one records `echo_noticed` and sends the voices an ordinary `interaction` event carrying `echo_of`, once per object.

All budgets (48 entries, 300 instances, lights) are respected. Toggle it with F10 → *Contaminate* / *Force on next memory*, or `MemorySystem.contamination_enabled` / `force_contamination`.

## The bedroom (`RoomContamination`)

A child of `VictorianRoom`, rolled once per playthrough. The roll is seeded by the playthrough id, so a reloaded room agrees with the old one. Each trace is recorded once. At *first* and *residue* the room is exactly as it was.

| trace | what you see | reuses |
|---|---|---|
| object | a small object from an earlier memory (a figurine-sized statue, a candle, a lantern, a crate...) on the mantel, the nightstand or a bare stretch of floor. It can be examined. | `MemoryObjectLibrary` + the memory's own material and colour |
| painting | the landscape's sky drifts toward an earlier memory's sky, and a pale statue, spire or bare tree stands on its horizon | `painting.gdshader` (`echo_*` uniforms; 0 means unchanged), a per-canvas material copy |
| sound | an earlier memory's ambience (rain, fire, drone, ticking...) is heard once, faintly, through the window or the door. Only after the watch is wound or a minute in the room. | `ProcAudio`, the Ambience bus |
| text | the portrait or the bookshelf describes something from an earlier memory | the existing `Interactable` messages (restored afterwards) |

Room traces are not part of `RoomBlueprint`, so they never merge into memories.

## The voices (`NarrativeRecall`)

At session start `VoiceSystem.session_context()` sends `narrative` with:

- `stage`, `awareness` and `reference_chance`;
- `shared`: a few facts every voice knows;
- `patterns`: repeated behaviour, from *echo* on. Examples: "They let the telephone ring. 3 times now.", "Every place they describe has walls around it.", "The figure has reached them 2 times.";
- `per_agent`: a **small** selection for each voice, from 1 to 3 items of at most 160 characters.

`known_memories` and `previous_answers` are still sent as before.

The selection works like this:

- Each record is scored per voice by salience, the persona's interest in the matching event kind, recency, and a stable per-voice, per-session rotation.
- A record offered to that voice in a recent session is down-weighted (`voice/<id>/offered`).
- So the history is one consistent set of records, but who remembers what differs. A voice remembers its own earlier lines to the player and nobody else's.

What each backend does with it:

- **Director (LLM):** a voice is shown its recollections only on a fraction of turns (`reference_chance`, tripled for the first line after waking), on ordinary topics, never on phone calls. The prompt tells it to let at most one colour the line, obliquely and in its own way, and never to announce that it remembers. This adds a few prompt lines and **no model calls**; the rate, session and concurrency caps are unchanged. The director type-checks and bounds the whole block (`Director.clean_narrative`).
- **Director mock and offline voices:** each persona has `history_lines` in `data/voices/<id>.json`, grouped by slot (`memory`, `object`, `echo`, `said`, `own_line`, `arrived`, `left`, `count`) with `{title}`, `{object}`, `{said}` and `{count}` placeholders. Each recollection is used once. Offline, at most 3 such lines play per session.

## Privacy and erasing

- Before anything is stored, descriptions are scrubbed of telephone numbers, e-mail addresses and long digit runs (`TextUtil.scrub_private`). Real phone numbers, masked numbers, recordings, tokens and credentials are never written to the history.
- **Esc → Forget everything that happened here...** takes two presses and opens no system dialog. It calls `MemoryStore.erase_narrative()`, which:
  - deletes every record, description, memory spec, legacy event and `voice/*` namespace, plus the backup, `.tmp`, `v1` and quarantined copies;
  - keeps settings (`settings.cfg`) and the opaque ids of real-phone results already consumed, which stop an old result from being delivered again;
  - turns the current playthrough into a first night.
- The director's logs (`tools/voice_director/.sessions/*.jsonl`, and `persistent.json` if enabled) also contain descriptions.
  - If the director is connected, the game calls `POST /v1/forget`, which deletes them.
  - If not, the next session carries `forget_before` and the director purges older logs then.
- **Telephone consent is separate.** Every real call still asks for consent on its own screen, and erasing the history does not change that. A remembered player is never called because of their history: the auto-call rule reads only the current playthrough, and a test checks this.

## Developer panel (F10, debug builds)

- **Header:** session and playthrough ids, stage (and any override), score, counters, pressures, records, store path and where it loaded from, room traces, the current memory's echoes, patterns.
- **Controls:**
  - stage override;
  - voice reference chance (from stage / never / half / always);
  - *Simulate 1 / 5 playthroughs*: synthetic records, tagged `synthetic`;
  - room traces: re-roll or force a type;
  - contamination on/off, or force it on the next memory;
  - *Export JSON* (`user://narrative_export.json`) and *Erase history*, which takes two presses.
- **Tabs:**
  - *Records*: filterable, with JSON for each record.
  - *Memories*: fragments, injected, spec, and *Rebuild selected*.
  - *Voices*: what was sent this session, and a preview of what a new session would offer each voice.
  - *Contamination*: a forced preview on the orchard example, and the ranked fragments.

Command line: `--narrative-stage=N`, `--narrative-reference=0..1`, `--store=user://<file>`.

## Optional synchronisation (Terse or anything else)

Nothing in this repository refers to Terse, and the brief gave no concrete need it would serve, so no adapter was built.

The game is the single source of truth. The director gets only a bounded per-session view, and the telephone backend already reports through the director, which the game polls. Nothing else needs to be shared between Godot, AgentRelay and the telephone backend today.

If synchronisation across machines is ever wanted:

- **Seam:** `NarrativeHistory.export()` together with `MemoryStore.flush()`.
- **What makes it straightforward:** records have unique ids, schema versions and idempotency keys.
- **What it must not change:** the game has to keep working, and keep remembering, with no external service.

## Files

```
scripts/autoload/memory_store.gd            store v2: atomic writes, recovery, migration, sessions/playthroughs, erase, façade
scripts/narrative/narrative_schema.gd       store + record schema, validation, v1 -> v2
scripts/narrative/narrative_history.gd      records, idempotency, caps, queries, patterns, pressures
scripts/narrative/narrative_stage.gd        one progression stage (Resource)
scripts/narrative/narrative_progression.gd  stages + score (config/narrative_progression.tres)
scripts/narrative/fragment_extractor.gd     spec -> fragments
scripts/narrative/contamination_planner.gd  fragments -> a contaminated, re-validated spec
scripts/narrative/room_contamination.gd     bedroom traces
scripts/narrative/narrative_recall.gd       per-voice recollections
scripts/narrative/narrative_recorder.gd     phone decisions, decay bands
scripts/ui/narrative_dev_panel.gd           F10
tests/narrative_test.gd                     --narrative-test
tests/restart_e2e.gd + restart_e2e.sh       real restarts, mock director
tools/voice_director/test_narrative.py      director side
```
