# The Voice Council: every voice reads your memory its own way (Milestone 7)

When a description becomes a memory (on the phone, or in the Lucid Memory studio), the voices each add something of their own to it before it is built, and one may strike another's addition. You hear them do it, over AgentRelay. Inside the memory, each addition carries a small light in its voice's colour (the colour of its subtitles), its prompt says who left it, and touching it makes that voice speak to you. On first entry the game tells you who added what.

```
description ─▶ MemoryFormation.form()
                ├─▶ VoiceSystem.start_council()   at once, in parallel
                │     director:  POST /v1/council ─▶ council.py (thread)
                │                  each voice: one proposal ─▶ #psy-voices (its own relay token)
                │                  one strike  ─▶ #psy-voices + a DM to the voice it overrules
                │                  stream items {type: "council", event: contribution | strike | done}
                │     offline:   OfflineCouncil (the same rules, scripted)
                └─▶ generator (LLM proxy, else offline heuristic)   unchanged
              ─▶ council_result (until done; at most 30 s from the start, at least 10 s after the generator)
              ─▶ MemorySystem.load_spec(raw, origin + {council})
                   ─▶ ContaminationPlanner (Milestone 5)  ─▶ CouncilMerger  ─▶ validate ─▶ build
                   ─▶ _tag_authors: meta "author" + AuthorMark ─▶ history: "authored", "struck"
```

## The council

- **Members:** up to 4 voices, by their interest in `memory_forming` (Wren 0.9, the Clockmaker 0.7, the Tenant and the Operator 0.6), with some randomness.
- **Proposals:** one each, in turn, so each voice hears the earlier ones first. A proposal is `{line, object: {kind, name, message, near}}`:
  - `kind` comes from the memory schema's object kinds, minus `custom` and `asset`; no two voices leave the same kind
  - `near` names something from the description to stand beside
  - with the model, one call per voice using a contribution prompt (persona, style, the allowed kinds, what the others left); without a model, or if the proposal is unusable, the voice's scripted `council.offers` from `data/voices/*.json`, preferring offers whose `keywords` appear in the description (a diner gets Wren's spinning stool)
- **The strike:** the voice least fond of a contributor (relationship affinity below -0.15; for example Wren and the Clockmaker) strikes that contribution with probability 0.75. At most one per council. Its line comes from the model, or from `council.strike_lines`.
- **Budget:** at most 5 model calls, through the director's usual limits (`VOICE_LLM_RPM`, session and daily caps). A council always ends with `done`, even after errors or an exhausted budget.

The voices still never touch the game's state. A contribution is a proposal. The director cleans it (known kind, short text), then the game merges it (`CouncilMerger`) and validates it again (`MemorySpecValidator`). The schema is unchanged: who added what is a side list keyed by object entry, like contamination's echoes.

## In the memory

- **Objects:** one entry per accepted contribution: `count 1`, `scatter`, or `around_object` of the thing it was meant to stand near when that exists (otherwise the validator puts it on the floor).
  - The prompt is *Look closer · left by Wren* (*Open* for doors and crates).
  - The message is the voice's own; after the watch it reads *Wren left this here. "..."*.
- **AuthorMark:** a mote and a small light in the voice's colour above the object. It swells once every 4 s, far below the flash limit.
- **Touching it** (first use): `MemorySystem.author_used` → `VoiceEventBridge` → `VoiceSystem.author_reaction`. Offline, the voice repeats its line; with the director, the voice writes a new one.
- **On first entry** the game narrates the summary: *Wren left the stool that spins. The Operator left a call box light. Wren struck out the Clockmaker's clock that keeps your time.*
- **The `memory_formed` voice event** now also lists the memory's mood, its notable objects and what the voices added, so they talk about it while it forms, not only once you enter.
- **History:** the memory record keeps `authored` and `struck`. The Imagined City ([`IMAGINED_CITY.md`](IMAGINED_CITY.md)) uses them.

## Switching it off

`PhoneMemoryHandoff.council_enabled` and `LucidImagineOverlay.council_enabled` (both true by default). The earlier milestones' test suites switch it off because they check exact memory contents. The F6 dev panel builds JSON directly, without a council.

## Director API

`POST /v1/council {council_id, description}` returns `{council_id, members, done, ...}` at once.
- `council_id` is 1 to 40 characters `[A-Za-z0-9_-]`. The call is idempotent per id.
- It is on the hosting lease list and the hosted allowlist.
- Results arrive on `/v1/stream` as `council` items.

## Tests

```sh
godot --headless --path . -- --council-test                                    # offline voices
python3 tools/voice_director/voice_director.py --mock --port 8797 --env-file /dev/null &
godot --headless --path . -- --council-test --voice-url=http://127.0.0.1:8797   # through the director
python3 -m unittest tools/voice_director/test_council.py
```
