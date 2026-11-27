# The Perception Studio: words become what you see (Milestone 6)

Describe what you saw or felt, and the bedroom shows it. A legend on screen marks which of your words drove which effect, so someone watching can understand the experience, not just look at it.

Open it with **G** → **Show what you saw** (the second tab of the Lucid Memory studio). Pick a preset or type something like *"the walls were breathing and the far side of the room kept sliding away"*, then **Show me**.

| Control | Does |
|---|---|
| **Show me** | A new reading of what you typed |
| **Refine** | Changes the current reading: *"less colour, more breathing"* changes only what it names |
| **Adjust effects** | Expand to find one slider per effect |
| **Hold Tab** | Compare: the room as it really is, while held |
| **Back to normal** | Fades the room back over 3 s |

It shows a description, not a diagnosis, and makes no medical claim.

```
text ─▶ PerceptionStudio.describe()
          ├─▶ LlmPerceptionInterpreter ─HTTP─▶ memory proxy POST /v1/perception ─▶ LLM   (if the proxy answers)
          └─▶ HeuristicPerceptionInterpreter (data/perception_lexicon.json)               (offline, and fallback)
        ─▶ PerceptionReading.sanitize()   untrusted until it passes
        ─▶ PerceptionDirector.override    blended in before the comfort settings
        ─▶ PerceptionLegend               the words, coloured by effect
        ─▶ VoiceSystem.post_event("perception_described")   the voices react
```

## The effects

The studio drives the same eight effect families the game uses after the watch is wound (`PerceptionProfile.FAMILIES`). Their names, colours and explanations live in `data/perception_lexicon.json`.

| Family | Shown as | What it does in the room |
|---|---|---|
| `breathe` | Breathing surfaces | Walls, floor and objects swell and subside |
| `color` | Colour drift | Hues drift and saturate |
| `chroma` | Colour fringes | Edges split into coloured fringes, doubled |
| `pattern` | Geometric patterns | Kaleidoscopic, repeating geometry on surfaces |
| `scale` | Things changing size | Objects swell or shrink about their feet |
| `trails` | Trails and afterimages | Movement leaves afterimages |
| `space` | Distances stretching | The far side recedes; the ceiling lifts |
| `city` | The living city | The desk city leans, glows and murmurs |

Breathing, patterns, size, distance and the city only render in the bedroom. Elsewhere the legend says so: only colour, fringes and trails show.

## Reading a description

A reading is `{families: {family: 0..1}, phrases: [{text, family, strength, start}], summary}`.

**With the memory proxy** (`POST /v1/perception`), the model gets each family in plain language and returns levels, the exact phrases that justify them, and a one-line summary. It uses `VOICE_LLM_MODEL` (default `MEMORY_LLM_MODEL`), at most 700 tokens, with its own rate limiter and an optional daily cap (`MEMORY_DAILY_PERCEPTION_CAP`).

**Offline**, `HeuristicPerceptionInterpreter` reads the keyword table in `data/perception_lexicon.json`. The proxy's `--mock` mode implements the same rules, so both read a sentence the same way.

- A keyword ending in `*` matches any word starting with it (`breath*` matches "breathing").
- Each match is worth 0.7, plus 0.1 for each further match of the same family.
- The three words before a match can change it (not across punctuation, so *"less colour, more breathing"* reads as two clauses):
  - a negation (*not*, *no*, *wasn't*...) sets it to 0, unless the same family is also mentioned without one (*"not blurry, but slightly doubled"*)
  - an intensifier (*very*, *so*...) multiplies it by 1.3; a diminisher (*slightly*, *a bit*...) by 0.5
  - *more* / *less* (the closer one wins): when refining, +0.25 (at least 0.7) or half; otherwise 0.85 or 0.25
- When refining, families the text doesn't mention keep their level.

**Validation** (`PerceptionReading.sanitize`, and `sanitize_reading` in the proxy): only known families, values clamped to 0..1 (NaN is 0), at most 12 phrases, each one a real substring of the description (anything invented is dropped), summary at most 200 characters.

## Showing it

`PerceptionOverride` (owned by `PerceptionDirector`) is never saved: nothing touches `PerceptionSettings` or `settings.cfg`.

- Each family blends toward the described level by `blend`, after the game's own staging and **before** the comfort settings. Reduced motion, reduced distortion and the effect-intensity slider still apply, and flash limiting is untouched.
- The published `psy_intensity` blends toward a hint (0.35 × the strongest family), and `psy_onset` toward the city level, so the shaders that read them directly agree.
- Timing: fades in over 4 s; a refined reading glides over 1.5 s per family; compare swings in 0.6 s; release fades out over 3 s. A described state never lasts more than 10 minutes, and the ending always releases it.
- The game's own state keeps running underneath (`game_intensity`) and returns when the override is released.
- Tool pulses go through `pulse_limited()` (at most one every 2 s).

## Tests

```sh
godot --headless --path . -- --perception-test                                          # step 1b
python3 -m unittest tools/memory_proxy/test_memory_proxy.py -k Perception               # the endpoint
```

The perception test checks:
- the offline reading, negation and refinement
- that untrusted readings are clamped
- that the room shows exactly what was described and nothing else
- the legend
- the voice event
- that reduced motion still damps it, that compare and release work, and that no setting was changed
