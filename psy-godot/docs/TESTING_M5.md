# Milestone 5: baseline and regression results

All automated runs are offline: no network beyond 127.0.0.1, no API keys loaded, no telephone calls, no charges. `tests/run_all.sh <label>` runs every suite and writes `tests/results/<label>/` (gitignored), with logs, extracted errors and warnings, and `summary.txt`.

## Baseline (before any Milestone 5 change)

Branch `milestone-5` was cut from `main` at `e412795` ("phase 4 complete"). The working tree was clean. Godot 4.7.2 (Arch), Python 3.

| suite | result | notes |
|---|---|---|
| headless import | PASS | no errors |
| `--smoke-test` (M1) | PASS, 35 checks | |
| `--memory-test` (M2) | PASS, 146 checks | |
| `--voice-test` (M3A) | PASS, 52 checks | offline voices |
| `--phone-test` (M3B) | PASS, 24 checks | offline mock call |
| `--perception-test` (M4) | PASS, 99 checks | |
| memory proxy (Python) | PASS, 17 tests | |
| voice director (Python) | PASS, 83 tests (4 skipped) | |

**Pre-existing issues, recorded separately (not caused by this milestone):**

1. Every Godot suite ends with `WARNING: N ObjectDB instances were leaked at exit` (10–31 instances). This is unchanged by Milestone 5.
2. `--phone-test` and `--perception-test` wrote to the player's **real** store (`user://memories.json`); only the smoke, memory and voice suites used `memories_test.json`. One baseline run added two sessions and two generated memories to the real save. The real save was backed up before the baseline and restored after it. **Fixed in M5:** every test flag now uses a test store.
3. `memories_test.json` had grown to 1.2 MB, because generated specs were never bounded. **Fixed in M5:** caps are in place, and the legacy suites start from a fresh test store.
4. `MemorySystem.can_enter()` does not include the blink cooldown that follows the phone call's blackout. Pressing E on the painting during that second does nothing (`enter()` returns false). **Not changed:** this is outside the scope of this milestone, and the new E2E waits for `can_blink()`.
5. The director's `.sessions/*.jsonl` logs keep phone transcripts indefinitely. **Addressed in M5:** `POST /v1/forget` and `forget_before` delete them when the player erases their history. They are still not rotated otherwise.
6. `--memory-test` intermittently logs `ERROR: Lambda capture at index 0 was freed` right after a memory collapse. The test still passes. The unmodified `main` hits it in 3 of 4 runs, so it is pre-existing. It showed up in one Milestone 5 run and was left as is.

What the baseline already covered: world transitions and blinking, entity proximity and the ending lockout, memory generation and validation (including fuzzing), deterioration and state preservation, voice event dispatch, phone call states with mocks (including the simulated real phone), and the MemoryStore arrival record.

## After Milestone 5 (`tests/run_all.sh m5`)

| suite | baseline | M5 | notes |
|---|---|---|---|
| headless import | PASS | PASS | |
| `--smoke-test` | 35 | 35, PASS | |
| `--memory-test` | 146 | 146, PASS | the pre-existing intermittent lambda error (6) appeared once |
| `--voice-test` | 52 | 52, PASS | |
| `--phone-test` | 24 | 24, PASS | now on the test store |
| `--perception-test` | 99 | 99, PASS | now on the test store |
| `--narrative-test` (new) | n/a | 116, PASS | warnings are expected: the test deliberately corrupts stores and sends bad records |
| `tests/restart_e2e.sh` (new) | n/a | PASS | 6 separate launches plus a SIGKILL, mock director |
| memory proxy (Python) | 17 | 17, PASS | |
| voice director (Python) | 83 | 92, PASS | +9 in `test_narrative.py` |

**No regressions.** Every Milestone 1–4 suite has the same check count and passes. The real player store (`user://memories.json`) was byte-identical before and after every run.

### What is mocked and what is live

| | verified how |
|---|---|
| Store, recovery, migration, caps, idempotency, erase | real files in `user://`, real process restarts, a real SIGKILL during writes |
| Contamination | the real generator (offline heuristic), validator and builder; the echo objects are real nodes in the built memory |
| Room traces | real nodes and materials in the real room; screenshots reviewed from a windowed run (`--narrative-test --screenshots=<dir>`) |
| Phone → description → memory | the real in-game call path and hand-off. In the E2E the caller is the director in `--mock` mode; in the narrative test, the offline backend |
| AgentRelay voices | the director's real HTTP API, scheduler and prompt construction, with **scripted (mock) dialogue** and the in-memory relay. Prompt content is checked with a recording stand-in for the LLM |
| `/v1/forget`, `forget_before` | the real director over HTTP, with a temporary log directory |
| **Not exercised (live)** | the LLM (`/v1/chat` via the memory proxy), TTS, the self-hosted Relaycast engine, Bluetooth or Twilio calls. These would cost money or place a real call, and none of their code changed beyond the session context they receive. The real-phone path is covered by the existing `--phone-test` against the simulator. |
