# Real telephone calls (Milestone 3B)

At the same moment in the Victorian room where the in-game telephone rings (Milestone 3A), the Operator can instead ring the player's **actual phone**. The player answers and describes an imagined place out loud. The answer is transcribed, the description goes through the existing memory pipeline, the screen goes black, and the eyes open in the bedroom with the painting armed. The memory is entered later through the painting, as before.

Milestone 3B ships with the **Bluetooth** provider (a spare phone paired with the computer places the call), verified on live calls. The **Twilio** provider below is implemented and tested against fakes, but it is outside 3B: it has not been tried on a live call.

Everything is optional and opt-in. Without configuration the game uses the 3A in-game call, which is also the mock mode.

```
Godot (no credentials)                      voice director (127.0.0.1:8766)         phone gateway (127.0.0.1:8767)
──────────────────────                      ───────────────────────────────         ───────────────────────────────
ring ─ answer ─ consent screen              PhoneService                            the ONLY port behind a tunnel
  number + "this is my phone, call now"     ├ consent: request → one-time token      POST /twilio/status/<token>   signed
  ─POST /v1/phone/request────────────────▶  ├ limits, state machine, session bind   POST /twilio/action/<token>   signed
  ◀ masked number + confirm token           ├ Director.call_start/reply/end         GET  /twilio/relay/<token>    signed WS
  "Yes, call me"                            │   (same Operator, LLM, AgentRelay)    GET  /twilio/audio/<token>/<id>.wav
  ─POST /v1/phone/confirm────────────────▶  ├ Gemini TTS → 8 kHz WAV → `play`
RemotePhoneLine                             └ provider: bluetooth │ sim │ twilio    Twilio ──▶ tunnel ──▶ :8767
  "phone" items on the long poll  ◀───────    calls.create(twiml=<Connect><ConversationRelay …>)
  + status poll every 2 s                     ConversationRelay WebSocket: setup / prompt / interrupt / error
  completed → transcript, result id           ◀─ play | text | end
  → PhoneMemoryHandoff (once) → blackout → MemorySystem.load_spec → painting armed → ack
```

## The sequence

1. **It rings.** Same trigger as 3A: once per session, after 3 world shifts with the watch active, no memory loaded, the entity not almost there. F7 → Phone → Ring works too.
2. **Answer ([E]).** If the director reports a ready telephone (`GET /v1/phone`) and `real_phone_enabled` is on, a **consent screen** opens instead of the in-game call:
   - what will happen: one call, now, at most 3 minutes; the number is not saved; normal charges of the player's phone plan for incoming calls may apply; it can be canceled at any time;
   - a number field (validated live, `+` country code), and a checkbox: *This is my own phone, and I agree to receive this one call now*;
   - **Call my phone** → a second step, **Call +1••••••0100 now?** [Yes, call me] [Back];
   - **Answer here instead** (the in-game call) and **Not now** (or Esc; the screen also times out after 120 s).
3. **The call.** The director dials. The Operator's opening line (and its Gemini audio) is written while the phone rings, so it plays as soon as the player picks up. She asks for an imagined place or a half-remembered one. The player answers naturally; ConversationRelay transcribes it (Deepgram by default). She reacts, unsettlingly, to a detail they gave (a short answer gets one follow-up question), then closes in character and hangs up.
4. **On screen.** A call panel shows the live status (*Dialling… / Your phone is ringing / On the line: listening / the caller is speaking*), captions of both sides, and **Cancel call** / **Hang up** (Esc). The player is held still while on the phone; the game is not paused.
5. **Blackout.** When the call completes with a description, the eyes close (*The receiver goes dead in your hand. Everything goes dark.*), stay shut while the memory is generated (at most 8 s), and open in the bedroom. No blink is resolved: no world shift, no entity step. *Somewhere in the bedroom, paint is still wet.* The painting leads into the new memory.
6. **Failures.** No answer, busy, a dropped line, a relay error, the director going away: the panel says what happened and offers **Answer here instead** or **Close**. Nothing is generated, nothing crashes.

## Voice and conversation

- **Same character.** The phone dialogue is the existing 3A call (`Director.call_start/call_reply/call_end`): the same persona file, LLM path (memory proxy `/v1/chat`), recent game events, session context and safety rules. On a real line the prompt also tells her she is on a crackling telephone, to keep sentences short, never to ask for real details about the listener, and to react to one specific thing the listener said.
- **Same voice.** `PHONE_TTS=gemini` (default): each line is synthesised by Gemini with the persona's own voice and style (the Operator: Erinome), converted to 8 kHz 16-bit WAV, and sent as a ConversationRelay `play` message. Faint line static plays while a reply is being voiced.
- **Fallback (off by default).** `PHONE_TTS_FALLBACK=relay`: a line Gemini has not voiced within `PHONE_TTS_DEADLINE` (3.5 s) is spoken by ConversationRelay itself (`text` message) with the persona's `tts.telephone` voice (`Google` / `en-US-Chirp3-HD-Erinome` for the Operator). With the fallback off, Gemini gets up to 12 s per line (one retry); if it still fails, the call ends (or closes politely, keeping the description if one was given). `PHONE_TTS=relay` uses the relay voice for every line.
- **AgentRelay.** Each answer is posted to `#psy-world` as a `player_said` event as it arrives; the Operator's lines go to `#psy-voices` under her own token (as in 3A); `phone_call_ended` follows the call. While the line is open the other voices stay quiet (3A rule); they react afterwards.
- **Silence.** After 20 s of silence she asks once whether the listener is still there; after 40 s she closes with what she has, or says goodbye with no memory. She also closes in character 15 s before the duration limit.

## Synchronisation

| State | Meaning |
|---|---|
| `dialing` | the call was confirmed and is being placed |
| `ringing` | the player's phone is ringing (Twilio status callback) |
| `answered` | picked up; the ConversationRelay session is opening |
| `speaking` / `listening` | the caller is talking / waiting for the player |
| `completed` | the call ended with a description: `transcript` and `result_id` are available |
| `failed`, `canceled`, `no_answer`, `busy` | terminal, no result |

- Every change is pushed as a `{"type": "phone", …}` item on the director's existing long-poll stream. `RemotePhoneLine` also polls `GET /v1/phone/<id>` every 2 s, so a missed item never strands the game; three failed polls end the call locally as failed.
- A call belongs to the game **session** that requested it (`session_id` from `/v1/session`). Requests from an old session are refused; items and results for other sessions are ignored.
- **Exactly once.** The result is handed over with a random `result_id`. The game records consumed ids in `MemoryStore` (`voice/system/consumed_phone_results`) and ignores a repeat; then it acks (`POST /v1/phone/ack`). The director also allows one active call at a time, and each consent token works once.

## Security and consent

- **Consent per call.** The number is typed by the player on the consent screen, sent once to the local director and kept in memory for that call only: it is erased when the call ends, masked everywhere else (`+1••••••0100`), never written to session logs, never stored by the game (the field is cleared whenever the screen closes), and never reused. A call needs two explicit steps: request (returns a one-time token valid for 90 s) and confirm.
- **Limits.** One call at a time; `PHONE_MIN_INTERVAL` 300 s between calls; `PHONE_MAX_CALLS_PER_HOUR` 3; ring timeout 25 s; Twilio `time_limit` 180 s plus our own closing watchdog. Optional allowlists: `PHONE_ALLOWED_NUMBERS`, `PHONE_ALLOWED_COUNTRY_CODES`.
- **Credentials stay on the backend.** `TWILIO_ACCOUNT_SID` and `TWILIO_AUTH_TOKEN` live in `tools/voice_director/.env` (gitignored). The game only talks to `127.0.0.1:8766` and never sees a SID, token, call SID or full number (tested).
- **Webhooks are verified.** Status and action callbacks and the ConversationRelay WebSocket handshake must carry a valid `X-Twilio-Signature`, checked with the official `RequestValidator` against `PHONE_PUBLIC_URL` + path (form parameters included; for the WebSocket the exact `wss://` URL with no parameters, or its `https://` spelling). Each call has a random path token, the relay `setup` must carry the matching `<Parameter name="token">` and `callSid`, and only one relay connection per call is accepted.
- **Audio URLs.** Twilio does not document signing media fetches, so audio is served from short-lived (120 s, at most 3 fetches) random URLs under the call's token.
- **Exposure.** The public gateway listens on 127.0.0.1:8767 and serves only `/twilio/*`; the tunnel points there. The control API (8766) must never be tunnelled.
- **No billed extras.** No answering-machine detection, no recording.

## Configure Twilio

1. **Account.** Sign up at <https://www.twilio.com/try-twilio>. A trial account comes with trial credit and can call **verified** numbers only, which is fine for calling your own phone. Trial calls start with a short Twilio notice and ask you to press a key before the call continues.
2. **Credentials.** On the console front page, copy the **Account SID** (starts with `AC`) and **Auth Token**. The Auth Token is required, because webhook signatures are checked with it.
3. **A number to call from.** The trial number Twilio gives you, or a voice-capable number you buy (Phone Numbers → Buy a number). Buying a number has a monthly cost; do this yourself.
4. **Verify your own phone** (trial accounts): Phone Numbers → Manage → Verified Caller IDs → add your mobile number.
5. **Enable ConversationRelay.** Voice → Settings → Privacy & Security (legacy console: Voice → General settings): accept the **Predictive and Generative AI/ML Features Addendum** and save.
6. **Geo permissions.** Voice → Settings → Geo permissions: allow the country of your phone.
7. **A public tunnel** to the gateway (install one yourself; the game installs nothing):
   ```sh
   cloudflared tunnel --url http://127.0.0.1:8767      # prints https://<random>.trycloudflare.com
   # or: ngrok http 8767                               # prints https://<random>.ngrok-free.app
   ```
   Quick tunnels get a new address each run; update `PHONE_PUBLIC_URL` and restart the director.
8. **`tools/voice_director/.env`:**
   ```ini
   VOICE_PHONE_PROVIDER=twilio
   TWILIO_ACCOUNT_SID=AC...
   TWILIO_AUTH_TOKEN=...
   TWILIO_FROM_NUMBER=+1...                # your Twilio number
   PHONE_PUBLIC_URL=https://<tunnel host>  # no trailing slash
   PHONE_ALLOWED_NUMBERS=+1...             # your own phone, strongly recommended
   # PHONE_TTS=gemini                      # default: the in-game Gemini voice
   # PHONE_TTS_FALLBACK=relay              # optional: Chirp 3 when Gemini is late
   ```
9. **Install the SDK** into the existing venv (once):
   ```sh
   uv pip install --python tools/voice_director/.venv/bin/python -r tools/voice_director/requirements-phone.txt
   ```

**Cost of a live call (approximate, check Twilio's pricing page):** ConversationRelay is billed per minute (listed at $0.07/min) plus normal outbound voice minutes (about $0.014/min within the US), so a 3-minute call is roughly $0.25. The Gemini audio for the caller's lines adds about one or two cents.

## Without Twilio: a phone paired over Bluetooth (`--phone bluetooth`)

A spare phone with its own number places the call, and the computer acts as its hands-free unit, like a car kit. You need no account, tunnel or extra API key. Gemini voices the Operator, and the same `GEMINI_API_KEY` transcribes the answers.

```
PhoneService ── BluetoothProvider ──busctl──▶ org.pipewire.Telephony (PipeWire's HFP telephony, user bus)
                 │                              AudioGateway1.Dial(number) → Call1.State  dialing → alerting → active
                 │                              Call1.Hangup()   (only the call it placed)
                 ├─ pw-play  ──▶ the phone's HFP sink    Gemini lines (8 kHz) and line hiss
                 ├─ pw-record ◀── the phone's HFP source  → VAD → Gemini transcription → `prompt`
                 └─ RelaySession (the same ConversationRelay logic Twilio uses, run locally)
```

Setup:
1. The calling phone needs a real cellular line, listed under *Settings → Cellular*, that makes normal calls from its own Phone app. If it has several lines, set its default voice line. App-only numbers such as TextNow or Google Voice can't be dialled over Bluetooth: iOS sends a hands-free unit's dial request only to the cellular line. A free option in the US is the Verizon Free Trial eSIM (up to 30 days).
2. On the phone you will answer, **save the calling number as a contact**. Otherwise call screening (e.g. Pixel Call Screen) or voicemail may answer first. If a recording or a screening assistant answers instead of you, the call ends as "no answer" and nothing becomes a memory.
3. Pair and connect the calling phone to this computer: `bluetoothctl` → `scan on`, `pair <MAC>`, `trust <MAC>`, `connect <MAC>`. On an iPhone, allow it to share call audio and use the computer for calls.
4. Check, read-only (nothing is dialled): `python3 tools/voice_director/phone_bluetooth.py --check`. It should list one connected phone (audio gateway).
5. Run `tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py --relay relaycast --tts gemini --phone bluetooth`. Look for "phone: bluetooth ready".

Settings (all optional):
- `PHONE_BT_DEVICE`: which phone, if several are paired.
- `PHONE_BT_SINK` / `PHONE_BT_SOURCE`: PipeWire node names, if the call audio is not found automatically. `--check` lists them during a call.
- `PHONE_BT_ISOLATE` (on): as a hands-free unit the phone's call nodes are PipeWire streams, so WirePlumber links them to the computer's default microphone and speakers, like a car kit. The room would then go down the line under the Operator, and the player's voice would come out of the speakers. The director cuts every link to the call nodes except its own `pw-play` / `pw-record` (tagged `psy.phone`), when the call connects and every 1.5 s after.
- `PHONE_STT_MODEL`: default `gemini-flash-latest`.
- `PHONE_VAD_THRESHOLD_DB` (-42) and `PHONE_VAD_END_SILENCE` (1.3 s).
- `PHONE_RING_TIMEOUT`: default 20 s, so the call ends before the carrier's voicemail picks up.

Behaviour:
- **Half duplex:** the Operator isn't interrupted, and speech is only listened for while she is silent.
- **Same rules as Twilio:** the consent steps, limits, silence prompts, watchdog and exactly-once result all apply unchanged.
- **Existing calls are left alone:** if the calling phone is already on a call, nothing is dialled. The computer hangs up only the call it placed.
- **Cost:** the calling line's own minutes (free on a trial line), plus Gemini for the voice and the transcription (about a cent per call).

**If she says nothing on a live call:** the call needs her voice within `PHONE_GEMINI_WAIT` (20 s). Phone lines give the Gemini flash model 8 s, then retry on Flash-Lite, which has a separate quota. If both are stalled or out of quota, the call ends with "the caller's voice is unavailable".

Confirmed on live calls (3 November 2026): an iPhone dials over Bluetooth from PipeWire's telephony service, the call audio reaches the computer both ways, the Operator is heard on the player's phone and the answers are transcribed. Her lines are levelled to `PHONE_LEVEL_DB`, and the computer's own microphone and speakers are kept off the call (`PHONE_BT_ISOLATE`). The VAD threshold may need tuning for your line noise.

## Run

```sh
# 1. the LLM (as before)
python3 tools/memory_proxy/memory_proxy.py
# 2. (optional) AgentRelay
tools/voice_director/start_relay.sh
# 3. the tunnel (separate terminal), then set PHONE_PUBLIC_URL
cloudflared tunnel --url http://127.0.0.1:8767
# 4. the director with Gemini TTS and the telephone
tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py --relay relaycast --tts gemini --phone twilio
#    look for "phone: twilio ready" and "phone gateway on http://127.0.0.1:8767"
# 5. the game (F5)
```

**Without any account:** `python3 tools/voice_director/voice_director.py --phone sim` runs the whole real-telephone flow against a local simulator of Twilio's side: consent, call states, captions, and a "(simulated phone) say…" box in the call panel that stands in for speaking. Add `PHONE_SIM_SCENARIO=no_answer|busy|drop_mid_call|ws_error|tts_fail` to try failures.

**Testing with your own phone:** start everything as above, play until the phone rings (or F7 → Phone → Ring), answer with E, enter your number, tick the box, **Call my phone**, **Yes, call me**. Answer your phone, wait for the Operator, describe a place, and listen to her reply. When she hangs up, the screen goes black and the painting is armed. The director log shows each state; F7 shows the call log.

## Tests

| What | Command |
|---|---|
| Phone service, simulator, Twilio REST (fake client), signed webhooks and WebSocket, Bluetooth calls (fake D-Bus and audio) | `tools/voice_director/.venv/bin/python -m unittest discover -s tools/voice_director -p "test_*.py"` (system `python3` skips the 4 SDK tests) |
| Game, offline (mock call, blackout, memory, hang-up) | `godot --headless --path . -- --phone-test` |
| Game against the simulated telephone | `PHONE_SIM_TIME_SCALE=0.1 python3 tools/voice_director/voice_director.py --mock --phone sim --port 8796 --env-file /dev/null` then `godot --headless --path . -- --phone-test --voice-url=http://127.0.0.1:8796` |

Twilio (outside 3B): what only a live call can confirm is Twilio's real `setup` payload and signatures, speech recognition quality, the audio formats `play` accepts (the gateway serves 8 kHz 16-bit PCM WAV), the actual delay of Gemini on the phone, and the trial-account notice.
