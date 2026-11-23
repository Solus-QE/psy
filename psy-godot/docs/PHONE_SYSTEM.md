# Real telephone calls (Milestone 3B)

When the in-game telephone rings, the Operator can call the player's **real phone** instead. The player answers, describes an imagined place out loud, and hangs up. The screen goes black, the description becomes a memory, and the player wakes in the bedroom with the painting leading into it.

In 3B the call is placed by **a spare phone paired with the computer over Bluetooth**. This has been confirmed on live calls. A Twilio version also exists but is **not part of 3B** and has never been tried on a live call. It is described in the [appendix](#appendix-twilio-not-part-of-3b).

Everything here is optional and opt-in. Without it, the phone call happens inside the game, typed (the 3A call in [`VOICE_SYSTEM.md`](VOICE_SYSTEM.md#phone-call)).

**Setting it up:** follow the step-by-step guide in the main README, [section 14](../../README.md#14-optional-the-operator-calls-your-real-phone). This file explains how it works.

---

## What the player sees

1. **The phone rings.** Same trigger as the in-game call: once per session, after 3 world shifts with the watch wound, when no memory is loaded and the figure is not almost there. F7 → Phone → Ring also works.
2. **They answer (E).** If the director has a phone ready, a **consent screen** opens:
   - It explains what happens: one call, now, at most 3 minutes. The number is not saved. Their phone plan's normal charges for incoming calls may apply. They can cancel at any time.
   - They type their number (with `+` and country code) and tick *This is my own phone, and I agree to receive this one call now*.
   - **Call my phone** asks once more: **Call +1••••••0100 now?** → **Yes, call me** or **Back**.
   - **Answer here instead** switches to the in-game call. **Not now** (or Esc) closes the screen, which also closes itself after 120 s.
3. **The call.** Their phone rings. The Operator's first line is prepared while it rings, so she speaks as soon as they pick up. She asks for an imagined place, or a half-remembered one. They answer naturally. She reacts, unsettlingly, to one detail they gave (a short answer gets one follow-up question), then closes in character and hangs up.
4. **On screen** a call panel shows the status (*Dialling… / Your phone is ringing / On the line: listening / the caller is speaking*), captions for both sides, and **Cancel call** / **Hang up** (Esc). The player can't move during the call, but the game isn't paused.
5. **Blackout.** If the call ended with a description, the eyes close (*The receiver goes dead in your hand. Everything goes dark.*). They stay shut for about 3 s (close, a short hold, open); they don't wait for the memory. They open in the bedroom: *Somewhere in the bedroom, paint is still wet.* If the memory isn't ready yet, the game says *Beyond the canvas, shapes are gathering...* and it forms behind the painting a little later: with an LLM build that can take a minute or more, and the voices also add to it first (the Voice Council, [`VOICE_COUNCIL.md`](VOICE_COUNCIL.md)). No blink is counted, so the world doesn't shift and the figure doesn't move. The painting then leads into the new memory.
6. **If something goes wrong** (no answer, busy, a dropped line, the director stopping), the panel says what happened and offers **Answer here instead** or **Close**. Nothing is generated and nothing crashes.

---

## How a Bluetooth call works

The computer acts as the spare phone's **hands-free unit**, the way a car kit does. It tells the phone to dial, plays the Operator's voice into the call, and listens to the player's answers. No account, tunnel or extra API key is needed.

```
Godot game                    voice director (127.0.0.1:8766)                   spare phone
──────────                    ───────────────────────────────                   ───────────
consent screen ──request──▶   PhoneService: consent, limits, call state
               ◀──token────
"Yes, call me" ──confirm──▶   BluetoothProvider ──Dial──────────────────────▶   calls the player
                                 │                                               over its own line
RemotePhoneLine ◀─status──       ├─ Operator's lines: Gemini TTS ─▶ pw-play ──▶  into the call
  captions, states               └─ player's answers: ◀── pw-record ◀──────────  out of the call
                                      VAD ─▶ Gemini transcription ─▶ Operator replies
completed ─▶ transcript ─▶ memory generator ─▶ blackout ─▶ painting armed
```

**Placing and ending the call.** The director controls the phone through PipeWire's Bluetooth telephony service (`org.pipewire.Telephony` on the user session bus, driven with `busctl`). It asks the phone to dial, follows the call's state (`dialing → alerting → active`), and hangs up when the conversation ends. It never dials if the phone is already on a call, and it only ever hangs up the call it placed.

**Her voice.** Each of the Operator's lines is voiced by Gemini, levelled to a steady loudness (`PHONE_LEVEL_DB`, with a limiter so it never distorts) and played into the call with `pw-play`. Faint line hiss plays while her next line is being voiced. When the call connects, the director turns the call's outgoing Bluetooth volume up to `PHONE_BT_SINK_VOLUME` (100%).

**Hearing the player.** `pw-record` reads the call audio. A simple voice detector finds where each answer starts and ends (an answer ends after `PHONE_VAD_END_SILENCE`, 1.3 s, of quiet). Gemini transcribes it with the same `GEMINI_API_KEY`. The calls are **one voice at a time**: the Operator is never interrupted, and the director only listens while she is silent.

**Keeping the room off the line.** Because the computer is a hands-free unit, PipeWire connects the call to the computer's own microphone and speakers, just as a car kit would. Room noise would then go down the line under the Operator's voice, and the player's voice would come out of the computer's speakers. So when the call connects, and every 1.5 s after, the director cuts every connection to the call except its own `pw-play` and `pw-record` (which it tags `psy.phone`). The director log says what it cut: `kept this computer's audio off the call: cut …`. `PHONE_BT_ISOLATE=0` turns this off.

**If she says nothing.** The call waits up to `PHONE_GEMINI_WAIT` (20 s) for her voice. A phone line gives Gemini's flash model 8 s, then retries on Flash-Lite, which has a separate quota. If both are stalled or out of quota, the call ends with "the caller's voice is unavailable".

**Cost:** the spare line's own minutes (nothing on a trial line), plus Gemini for her voice and for the transcription, about a cent per call.

**Confirmed on live calls (3 November 2026):** an iPhone dials over Bluetooth, the call audio reaches the computer both ways, the Operator is heard clearly on the player's phone, and the answers are transcribed. The voice detector's threshold (`PHONE_VAD_THRESHOLD_DB`) may need tuning for a noisy line.

---

## The conversation

- **Same character.** The phone dialogue is the same Operator as the in-game call (`Director.call_start`, `call_reply`, `call_end`): the same persona file, the same LLM path (the memory proxy's `/v1/chat`), recent game events, session context and safety rules. On a real line her prompt also tells her she is on a crackling telephone, to keep sentences short, never to ask for real details about the listener, and to react to one specific thing they said.
- **Same voice.** Gemini voices her lines with the persona's own voice and style (Erinome).
- **Silence.** After 20 s of silence she asks once whether the listener is still there. After 40 s she closes with what she has, or says goodbye with no memory. She also closes in character 15 s before the call's time limit.
- **The other voices.** While the line is open, the other voices stay quiet. Each answer is posted to AgentRelay (`#psy-world`, as a `player_said` event), and the Operator's lines go to `#psy-voices` under her own token. A `phone_call_ended` event follows the call, and the other voices react afterwards.

---

## How the game follows the call

| State | Meaning |
|---|---|
| `dialing` | confirmed, being placed |
| `ringing` | the player's phone is ringing |
| `answered` | picked up; the conversation is starting |
| `speaking` / `listening` | the Operator is talking / waiting for the player |
| `completed` | ended with a description; `transcript` and `result_id` are ready |
| `failed`, `canceled`, `no_answer`, `busy` | ended with no result |

- Every state change is pushed to the game on the director's existing long-poll stream. `RemotePhoneLine` also checks `GET /v1/phone/<id>` every 2 s, so a missed update never strands the game. Three failed checks in a row end the call locally as failed.
- A call belongs to the game **session** that requested it. Requests from an old session are refused, and updates for other sessions are ignored.
- **The memory is made exactly once.** The result comes with a random `result_id`. The game records the ids it has used (in `MemoryStore`, `voice/system/consumed_phone_results`), ignores a repeat, and then acknowledges it (`POST /v1/phone/ack`).

---

## Consent, privacy and limits

- **Consent for every call.** A call takes two explicit steps: a request, which returns a one-time token valid for 90 s, and a confirmation. Each token works once.
- **The number is never kept.** The player types it for one call. It goes only to the local director and is held in memory for that call alone. It is erased when the call ends, masked everywhere else (`+1••••••0100`), never written to logs and never reused. The game clears the field whenever the consent screen closes.
- **Limits.** One call at a time, at least `PHONE_MIN_INTERVAL` (300 s) between calls, at most `PHONE_MAX_CALLS_PER_HOUR` (3), at most `PHONE_MAX_CALL_SECONDS` (180 s) per call. It stops ringing after `PHONE_RING_TIMEOUT` (20 s), before most carriers' voicemail answers.
- **Allowlists.** `PHONE_ALLOWED_NUMBERS` limits who can be called. Set it to your own number. `PHONE_ALLOWED_COUNTRY_CODES` limits countries.
- **Nothing is exposed.** Over Bluetooth, nothing listens on the network beyond the director on `127.0.0.1`. The game never sees a full number or call id.
- **No recording.** The call audio is never saved. Only the transcript of the answers is kept, as the memory and as context for the voices.
- **Remembered across launches (Milestone 5).** The description is stored once per call in the narrative history (`phone_description`), after numbers and e-mail addresses are scrubbed from it. Esc → *Forget everything that happened here...* erases it, together with the director's session logs (`POST /v1/forget`). Consent is not part of the history: every real call asks again, and a remembered player is never called because of their history. See [`NARRATIVE_SYSTEM.md`](NARRATIVE_SYSTEM.md).

---

## Settings

All in `tools/voice_director/.env`, all optional except the provider.

| Setting | Default | What it does |
|---|---|---|
| `VOICE_PHONE_PROVIDER` | `none` | `bluetooth` for real calls, `sim` for the simulator. Same as `--phone`. |
| `PHONE_ALLOWED_NUMBERS` | | Comma-separated numbers the game may call. Set it to your own. |
| `PHONE_ALLOWED_COUNTRY_CODES` | | e.g. `1` |
| `PHONE_MIN_INTERVAL` | 300 | Seconds between calls |
| `PHONE_MAX_CALLS_PER_HOUR` | 3 | |
| `PHONE_MAX_CALL_SECONDS` | 180 | |
| `PHONE_RING_TIMEOUT` | 20 | Seconds before it stops ringing |
| `PHONE_GEMINI_WAIT` | 20 | Seconds to wait for her voice before giving up |
| `PHONE_LEVEL_DB` | −16 | How loud her voice is on the line (−8 is the loudest) |
| `PHONE_BT_SINK_VOLUME` | 1.0 | Outgoing Bluetooth call volume set when the call connects (0 leaves it alone) |
| `PHONE_BT_ISOLATE` | 1 | Keep the computer's microphone and speakers off the call |
| `PHONE_BT_DEVICE` | | Which phone, if several are paired (its Bluetooth address) |
| `PHONE_BT_SINK` / `PHONE_BT_SOURCE` | | PipeWire node names, if the call audio isn't found automatically. `--check` lists them during a call. |
| `PHONE_STT_MODEL` | `gemini-flash-latest` | Model that transcribes the answers |
| `PHONE_VAD_THRESHOLD_DB` | −42 | How loud speech must be to count as an answer |
| `PHONE_VAD_END_SILENCE` | 1.3 | Seconds of quiet that end an answer |
| `PHONE_SIM_SCENARIO` | `ok` | Simulator only: `no_answer`, `busy`, `drop_mid_call`, `ws_error`, `tts_fail` |

**Read-only check** (dials nothing): `python3 tools/voice_director/phone_bluetooth.py --check` shows whether a phone is connected and, during a call, which audio nodes it uses.

---

## Tests

| What | Command |
|---|---|
| Phone service, simulator and Bluetooth calls (with fake D-Bus and audio) | `python3 -m unittest discover -s tools/voice_director -p "test_*.py"` |
| The game, offline: mock call, consent, blackout, memory, hang-up | `godot --headless --path . -- --phone-test` |
| The game against the simulated phone | `PHONE_SIM_TIME_SCALE=0.1 python3 tools/voice_director/voice_director.py --mock --phone sim --port 8796 --env-file /dev/null`, then `godot --headless --path . -- --phone-test --voice-url=http://127.0.0.1:8796` |

The simulator (`--phone sim`) runs the whole flow with no phone and no network: consent, call states, captions, and a "(simulated phone) say…" box in the call panel that stands in for speaking.

---

## Appendix: Twilio (not part of 3B)

A `TwilioProvider` places the call through Twilio's ConversationRelay instead of a paired phone. It is implemented and tested against fakes, but it has **never been tried on a live call** and is not part of Milestone 3B. It costs money (roughly $0.25 for a 3-minute call in the US) and needs a public tunnel.

**How it differs from Bluetooth**

- Twilio dials the call and connects it back to the computer over a WebSocket. Twilio needs to reach the computer, so a small **phone gateway** listens on `127.0.0.1:8767` and serves only `/twilio/*`, and a tunnel (`cloudflared` or `ngrok`) exposes that one port. **Never tunnel the director's port (8766).**
- Twilio transcribes the answers (Deepgram by default), and the player can interrupt the Operator.
- Her lines are sent as 8 kHz WAV files from short-lived URLs (valid 120 s, at most 3 fetches).
- `PHONE_TTS_FALLBACK=relay` can speak a line Gemini hasn't voiced within `PHONE_TTS_DEADLINE` (3.5 s) with Twilio's own voice (`en-US-Chirp3-HD-Erinome`). `PHONE_TTS=relay` uses that voice for every line.

```
Godot ─▶ director :8766 ─▶ TwilioProvider ─ calls.create(<Connect><ConversationRelay>) ─▶ Twilio ─▶ player's phone
                            phone gateway :8767 ◀── tunnel ◀── Twilio: status / action webhooks,
                                                                 ConversationRelay WebSocket, audio fetches
```

**Security.** The Twilio credentials stay in `tools/voice_director/.env`; the game never sees them. Every webhook and the WebSocket handshake must carry a valid `X-Twilio-Signature`, checked against `PHONE_PUBLIC_URL` + path. Each call has a random path token, the relay `setup` must carry the matching token and `callSid`, and only one relay connection per call is accepted. No answering-machine detection or recording is used.

**Setup**

1. Sign up at <https://www.twilio.com/try-twilio>. A trial account can only call **verified** numbers, which is fine for your own phone. Trial calls start with a short notice and ask you to press a key.
2. Copy the **Account SID** (starts with `AC`) and **Auth Token** from the console front page.
3. Get a number to call from: the trial number, or a voice-capable number you buy (this costs monthly).
4. Trial accounts: verify your own phone under Phone Numbers → Manage → Verified Caller IDs.
5. Under Voice → Settings → Privacy & Security, accept the **Predictive and Generative AI/ML Features Addendum**.
6. Under Voice → Settings → Geo permissions, allow your phone's country.
7. Start a tunnel to the gateway. Quick tunnels get a new address on each run, so update `PHONE_PUBLIC_URL` and restart the director each time.
   ```sh
   cloudflared tunnel --url http://127.0.0.1:8767      # or: ngrok http 8767
   ```
8. Add to `tools/voice_director/.env`:
   ```ini
   VOICE_PHONE_PROVIDER=twilio
   TWILIO_ACCOUNT_SID=AC...
   TWILIO_AUTH_TOKEN=...
   TWILIO_FROM_NUMBER=+1...                # your Twilio number
   PHONE_PUBLIC_URL=https://<tunnel host>  # no trailing slash
   PHONE_ALLOWED_NUMBERS=+1...             # your own phone
   ```
9. Install the SDK and run:
   ```sh
   uv pip install --python tools/voice_director/.venv/bin/python -r tools/voice_director/requirements-phone.txt
   tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py --relay relaycast --tts gemini --phone twilio
   # look for "phone: twilio ready" and "phone gateway on http://127.0.0.1:8767"
   ```

Twilio-only settings: `PHONE_PUBLIC_URL`, `PHONE_GATEWAY_PORT` (8767), `PHONE_TTS` (`gemini`), `PHONE_TTS_FALLBACK` (`none`), `PHONE_TTS_DEADLINE` (3.5), `PHONE_LANGUAGE` (`en-US`), `PHONE_TRANSCRIPTION_PROVIDER` (`Deepgram`), `PHONE_SPEECH_MODEL`. Its ring timeout defaults to 25 s.

**Tests.** With the Twilio SDK installed in the venv, `tools/voice_director/.venv/bin/python -m unittest discover -s tools/voice_director -p "test_*.py"` also covers the Twilio REST calls (fake client), signed webhooks and the WebSocket. The system `python3` skips those 4 tests.

**Still unknown without a live call:** Twilio's real `setup` payload and signatures, recognition quality, which audio formats `play` accepts, Gemini's actual delay on the line, and the trial-account notice.
