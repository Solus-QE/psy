class_name InGameTelephonyBridge
extends TelephonyBridge
## The telephone. A voice rings; the player answers ([E]) and is asked to
## describe an imagined place. Two ways to take the call:
##
##   in the game  (Milestone 3A, also the mock mode) the caller's lines play on
##                the in-game phone and the player types the answer.
##   real phone   (Milestone 3B) when the voice director can place calls
##                (Twilio ConversationRelay, or its simulator), answering opens
##                a consent screen: the player may enter their own number and
##                agree to ONE call, confirm it, and the same voice rings their
##                actual phone. The director runs the conversation; this node
##                follows it through RemotePhoneLine. Nothing is stored.
##
## The first bedroom call offers the real phone when it is ready, with a brief
## typed exchange as the in-game option. All descriptions go through PhoneMemoryHandoff.

signal ringing(agent: StringName)
signal answered
signal missed
signal line_spoken(u: VoiceUtterance)
signal memory_result(ok: bool, info: Dictionary)
## Real telephone: the call moved to `state` (dialing, ringing, answered,
## speaking, listening, completed, failed, canceled, no_answer, busy).
signal remote_state(state: String, detail: String)
## A description was handed to the memory system (`ref` = call id).
signal delivered(transcript: String, ref: String)
signal blackout_finished

enum State { IDLE, RINGING, CONNECTING, WAITING_FOR_PLAYER, CALLER_SPEAKING, CLOSING, CONSENT, REMOTE, REVIEW }

const CONSUMED_KEY := "consumed_phone_results"
const OPENING_QUESTION := "What place can you picture?"

@export var voice_system: VoiceSystem
@export var ui: PhoneCallUI
@export var handoff: PhoneMemoryHandoff
@export var player: Player
@export var blink_controller: BlinkController

var state: State = State.IDLE
var agent: StringName = &""
var call_id: String = ""
var input_source: PhoneInputSource
var transcript_parts: PackedStringArray = []
var calls_completed: int = 0
var remote: RemotePhoneLine
## Capabilities of the director's real telephone, refreshed when the phone rings.
var remote_caps: Dictionary = {}
## Tests: the simulator scenario to request (ok, no_answer, drop_mid_call, ...).
var sim_scenario: String = ""
var blackout_count: int = 0
var last_remote_state: String = ""
var last_consent_error: String = ""
var _ring: AudioStreamPlayer
var _hiss: AudioStreamPlayer
var _opening_voice: AudioStreamPlayer
var _opening_streamer: VoiceAudioStreamer
var _opening_call: bool = false
var _ring_started: int = 0
var _consent_started: int = 0
var _done_after_line: bool = false
var _held: bool = false
var _prev_move: bool = true
var _prev_look: bool = true
var _pending_request: Dictionary = {}
var _review_result_id: String = ""
var _delivered_refs: Dictionary = {}
var _caps_pending: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ring = AudioStreamPlayer.new()
	_ring.stream = SoundLibrary.get_stream(&"phone_ring")
	_ring.volume_db = -6.0
	add_child(_ring)
	_hiss = AudioStreamPlayer.new()
	_hiss.stream = SoundLibrary.get_stream(&"line_hiss")
	_hiss.bus = VoiceBuses.PHONE
	_hiss.volume_db = -14.0
	add_child(_hiss)
	_opening_voice = AudioStreamPlayer.new()
	_opening_voice.bus = VoiceBuses.PHONE
	add_child(_opening_voice)
	var text_input := TextPhoneInput.new()
	text_input.ui = ui
	add_child(text_input)
	input_source = text_input
	input_source.final_text.connect(_on_player_text)
	remote = RemotePhoneLine.new()
	remote.name = "RemotePhoneLine"
	add_child(remote)
	remote.state_changed.connect(_on_remote_state)
	remote.caller_line.connect(func(speaker: String, color: Color, text: String) -> void:
		if ui and state == State.REMOTE:
			ui.add_caller_line(speaker, color, text)
		if voice_system:
			voice_system.session_log.add("call", "%s (phone): %s" % [speaker, text.left(200)]))
	remote.player_line.connect(func(text: String) -> void:
		if ui and state == State.REMOTE:
			ui.add_player_line(text)
		if voice_system:
			voice_system.session_log.add("call", "Player (phone): %s" % text.left(200)))
	remote.finished.connect(_on_remote_finished)
	if ui:
		ui.answered.connect(answer)
		ui.ignored.connect(ignore)
		ui.hung_up.connect(hang_up)
		ui.consent_number.connect(_on_consent_number)
		ui.consent_confirmed.connect(_on_consent_confirmed)
		ui.consent_back.connect(func() -> void: _pending_request = {})
		ui.consent_declined.connect(decline_real_call)
		ui.answer_here.connect(answer_here)
		ui.transcript_confirmed.connect(_confirm_transcript)
		ui.submitted.connect(func(text: String) -> void:
			if state == State.REMOTE and remote.simulated:
				_sim_say(text))
	if handoff:
		handoff.completed.connect(_on_memory_result)


func is_available() -> bool:
	return voice_system != null and ui != null


func is_busy() -> bool:
	return state != State.IDLE


## True when answering will offer to ring the player's real phone.
func real_phone_ready() -> bool:
	return voice_system != null and voice_system.config.real_phone_enabled and bool(remote_caps.get("ready", false)) \
			and voice_system.backend == voice_system.director


## Ring the in-game phone. `number` is never used here: a real number is only
## ever typed by the player on the consent screen.
func place_call(_number: String, p_agent: VoiceAgent = null) -> bool:
	return ring(p_agent.agent_id if p_agent else &"")


func ring(p_agent: StringName = &"", opening: bool = false) -> bool:
	if state != State.IDLE or voice_system == null or GameState.is_ending():
		return false
	if opening and handoff and handoff.busy:
		return false
	_opening_call = opening and handoff != null and handoff.memory_system != null \
			and not handoff.memory_system.has_formed_memory
	agent = p_agent if p_agent != &"" else voice_system.caller_id()
	state = State.RINGING
	_ring_started = Time.get_ticks_msec()
	_ring.play()
	var persona: VoicePersona = voice_system.personas.get(agent)
	if ui:
		ui.show_ringing(persona.display_name if persona else "Unknown caller", _opening_call)
	MemoryStore.record_event("phone_ringing", {"agent": String(agent)})
	ringing.emit(agent)
	refresh_remote_caps()
	return true


func refresh_remote_caps() -> void:
	if _caps_pending or voice_system == null:
		return
	if voice_system.backend != voice_system.director or not voice_system.config.real_phone_enabled:
		remote_caps = {}
		return
	_caps_pending = true
	remote_caps = await voice_system.director.phone_capabilities()
	_caps_pending = false


func _process(_delta: float) -> void:
	if state == State.RINGING:
		var limit := voice_system.config.ring_timeout if voice_system and voice_system.config else 25.0
		if (_opening_call and GameState.current_world != GameState.WORLD_ROOM) \
				or (Time.get_ticks_msec() - _ring_started) / 1000.0 > limit:
			_ring.stop()
			_reset()
			missed.emit()
	elif state == State.CONSENT and _pending_request.is_empty():
		var limit := voice_system.config.consent_timeout if voice_system and voice_system.config else 120.0
		if (Time.get_ticks_msec() - _consent_started) / 1000.0 > limit:
			decline_real_call()


func answer() -> void:
	if state != State.RINGING:
		return
	_ring.stop()
	refresh_remote_caps()
	if _caps_pending:
		state = State.CONNECTING
		while _caps_pending and state == State.CONNECTING:
			await get_tree().process_frame
		if state != State.CONNECTING:
			return
	if real_phone_ready():
		state = State.CONSENT
		_consent_started = Time.get_ticks_msec()
		_pending_request = {}
		_set_player_free(false)
		var persona: VoicePersona = voice_system.personas.get(agent)
		if ui:
			ui.show_consent(persona.display_name if persona else "The caller", {
				"max_call_seconds": remote_caps.get("limits", {}).get("max_call_seconds", 180),
				"simulated": remote_caps.get("simulated", false)})
		answered.emit()
		return
	answered.emit()
	_answer_here()


func _answer_opening_call() -> void:
	state = State.WAITING_FOR_PLAYER
	call_id = "opening-%s-%d" % [MemoryStore.playthrough_id, Time.get_ticks_msec()]
	_set_player_free(false)
	if ui:
		ui.show_opening_call(OPENING_QUESTION)
	input_source.start()
	_play_opening_voice(call_id, agent)
	call_started.emit("in-game")


func _play_opening_voice(ref: String, caller: StringName) -> void:
	if not voice_system.config.enabled or voice_system.muted.has(caller):
		return
	var audio := {}
	if voice_system.backend == voice_system.director:
		audio = await voice_system.director.typed_phone_opening(caller)
	var streamer := audio.get("streamer") as VoiceAudioStreamer
	if call_id != ref or not voice_system.config.enabled or voice_system.muted.has(caller):
		if is_instance_valid(streamer):
			streamer.queue_free()
		return
	var persona: VoicePersona = voice_system.personas.get(caller)
	_opening_voice.stream = audio.get("stream")
	if _opening_voice.stream == null:
		_opening_voice.stream = VoiceSynth.generate(OPENING_QUESTION, persona.synth if persona else {})
	_opening_voice.play()
	if is_instance_valid(streamer):
		_opening_streamer = streamer
		streamer.attach(_opening_voice)
		streamer.finished.connect(_stop_opening_voice, CONNECT_ONE_SHOT)


func _stop_opening_voice() -> void:
	_opening_voice.stop()
	if is_instance_valid(_opening_streamer):
		_opening_streamer.queue_free()
	_opening_streamer = null


func _finish_opening_call(text: String = "") -> void:
	var ref := call_id
	input_source.stop()
	_stop_opening_voice()
	if ui:
		ui.hide_all()
	_reset()
	_set_player_free(true)
	call_ended.emit(text)
	_deliver(text, ref, false, true)


## The in-game call (Milestone 3A; also what "Answer here instead" does).
func _answer_in_game() -> void:
	state = State.CONNECTING
	transcript_parts.clear()
	_set_player_free(false)
	var persona: VoicePersona = voice_system.personas.get(agent)
	if ui:
		ui.show_connected(persona.display_name if persona else "Unknown")
		ui.set_status("Connecting...")
	_hiss.play()
	call_started.emit("in-game")
	var r: Dictionary = await voice_system.call_start(agent)
	if state != State.CONNECTING:
		return
	if not r.ok:
		if ui:
			ui.set_status("The line is dead. (%s)" % str(r.error).left(80))
		await get_tree().create_timer(1.5, true).timeout
		_finish(false)
		return
	call_id = r.call_id
	agent = r.agent if r.get("agent", &"") != &"" else agent
	_caller_says(r.line, false)


func ignore() -> void:
	if state != State.RINGING:
		return
	_ring.stop()
	_reset()
	voice_system.post_event("custom", "The listener let the telephone ring out.", {}, 0.5)
	missed.emit()


func hang_up() -> void:
	if state == State.WAITING_FOR_PLAYER and _opening_call:
		_finish_opening_call()
		return
	match state:
		State.IDLE, State.RINGING:
			return
		State.CONSENT:
			decline_real_call()
		State.REVIEW:
			_finish_transcript_review("")
		State.REMOTE:
			if remote.is_active():
				if ui:
					ui.set_status("Hanging up...")
				remote.cancel()
			else:
				_close_remote() # after a failure: "Close"
		_:
			_finish(true)


# --- Real telephone (Milestone 3B) ---------------------------------------------------

## Consent screen: "Not now" / Esc / timeout. No call is made.
func decline_real_call() -> void:
	if state != State.CONSENT:
		return
	_pending_request = {}
	if ui:
		ui.hide_all()
	_reset()
	_set_player_free(true)
	voice_system.post_event("custom", "The listener would not take the call.", {}, 0.5)
	missed.emit()


## Consent screen or a failed real call: take the call in the game instead.
func answer_here() -> void:
	if state != State.CONSENT and not (state == State.REMOTE and not remote.is_active()):
		return
	_pending_request = {}
	if ui:
		ui.hide_all()
	_answer_here()


func _answer_here() -> void:
	if _opening_call:
		_answer_opening_call()
	else:
		_answer_in_game()


func _on_consent_number(number: String) -> void:
	if state != State.CONSENT:
		return
	last_consent_error = ""
	remote.backend = voice_system.director
	var r: Dictionary = await remote.request(number, sim_scenario)
	if state != State.CONSENT:
		return
	if not r.ok:
		last_consent_error = _friendly_error(r)
		if ui:
			ui.consent_error(last_consent_error)
		return
	_pending_request = r
	if ui:
		ui.show_consent_confirm(str(r.get("masked_number", "")))


## Tests and the dev panel: the whole consent in one go.
func consent_and_call(number: String) -> Dictionary:
	if state != State.CONSENT:
		return {"ok": false, "error": "not on the consent screen"}
	await _on_consent_number(number)
	if _pending_request.is_empty():
		return {"ok": false, "error": "request refused: " + last_consent_error}
	return await _on_consent_confirmed()


func _on_consent_confirmed() -> Dictionary:
	if state != State.CONSENT or _pending_request.is_empty():
		return {"ok": false, "error": "nothing to confirm"}
	var req := _pending_request
	_pending_request = {}
	remote.poll_interval = voice_system.config.phone_status_poll
	remote.simulated = bool(remote_caps.get("simulated", false))
	var r: Dictionary = await remote.confirm(req)
	if state != State.CONSENT:
		if r.ok:
			remote.cancel() # the consent screen was closed while the call was being placed
		return r
	if not r.ok:
		if ui:
			ui.consent_error(_friendly_error(r))
		return r
	state = State.REMOTE
	last_remote_state = remote.state
	MemoryStore.record_event("phone_real_call", {"agent": String(agent), "simulated": remote.simulated})
	voice_system.session_log.add("call", "Real phone call %s placed to %s%s" % [remote.phone_call_id, remote.masked_number,
		" (simulated)" if remote.simulated else ""])
	var persona: VoicePersona = voice_system.personas.get(agent)
	if ui:
		ui.show_remote(persona.display_name if persona else "The caller", remote.simulated)
		ui.set_status(remote.status_text())
	call_started.emit("telephone")
	return r


func _friendly_error(r: Dictionary) -> String:
	var e := str(r.get("error", "something went wrong"))
	match str(r.get("code", "")):
		"stale_session":
			return "The voices lost track of this game. Wait a moment and try again, or answer here."
		"unreachable", "unavailable":
			return "The telephone line is not available right now (%s). You can answer here instead." % e.left(80)
	return e.left(160)


func _on_remote_state(st: String, detail: String) -> void:
	last_remote_state = st
	remote_state.emit(st, detail)
	if state != State.REMOTE or ui == null:
		return
	ui.set_status(remote.status_text())
	if st in ["answered", "speaking", "listening"]:
		ui.set_remote_connected()


func _on_remote_finished(st: String, detail: String, transcript: String, result_id: String) -> void:
	voice_system.session_log.add("call", "Real phone call %s: %s (%s)" % [remote.phone_call_id, st, detail])
	if state != State.REMOTE:
		return
	if st == "completed" and transcript.strip_edges() != "":
		state = State.REVIEW
		_review_result_id = result_id
		if ui:
			ui.show_transcript_review(transcript)
		else:
			_finish_transcript_review(transcript)
		return
	call_ended.emit("")
	if st == "canceled":
		_close_remote()
		return
	var why: String = remote.status_text()
	if detail != "":
		why += " (%s)" % detail.left(100)
	if ui:
		ui.show_remote_failed(why + "\nYou can take the call here instead.")


func _confirm_transcript(text: String) -> void:
	if not text.strip_edges().is_empty():
		_finish_transcript_review(text)


func _finish_transcript_review(text: String) -> void:
	if state != State.REVIEW:
		return
	var opening := _opening_call
	var result_id := _review_result_id
	var ref := "%s/%s" % [remote.phone_call_id, result_id]
	_close_remote(opening or text.is_empty())
	if text.is_empty():
		call_ended.emit("")
	elif not _deliver(text, ref, true, opening) and not opening:
		_set_player_free(true)
	remote.ack(result_id)


func _close_remote(free_player: bool = true) -> void:
	if ui:
		ui.hide_all()
	_reset()
	if free_player:
		_set_player_free(true)


func _sim_say(text: String) -> void:
	if ui:
		ui.add_player_line(text)
		ui.set_input_enabled(false)
	var r: Dictionary = await remote.sim_say(text)
	if ui and state == State.REMOTE:
		ui.set_input_enabled(true)
		if not r.ok:
			ui.set_status("(simulated phone) %s" % str(r.get("error", "")).left(80))


# --- In-game call (Milestone 3A) -----------------------------------------------------

func _caller_says(u: VoiceUtterance, closing: bool) -> void:
	state = State.CALLER_SPEAKING
	_done_after_line = closing
	if ui:
		ui.add_caller_line(u.speaker_name, u.color, u.subtitle)
		ui.set_status("")
	line_spoken.emit(u)
	voice_system.play_phone_line(u, _on_caller_line_done)


func _on_caller_line_done() -> void:
	if state != State.CALLER_SPEAKING:
		return
	if _done_after_line:
		state = State.CLOSING
		await get_tree().create_timer(0.8, true).timeout
		_finish(true)
		return
	state = State.WAITING_FOR_PLAYER
	if ui:
		ui.set_status("Type your answer and press Enter.")
	input_source.start()


func _on_player_text(text: String) -> void:
	if state != State.WAITING_FOR_PLAYER:
		return
	if _opening_call:
		var description := text.strip_edges()
		if description != "":
			transcript_received.emit(description, true)
			_finish_opening_call(description)
		return
	input_source.stop()
	transcript_parts.append(text)
	transcript_received.emit(text, true)
	if ui:
		ui.add_player_line(text)
		ui.set_status("...")
	state = State.CONNECTING
	var r: Dictionary = await voice_system.call_reply(call_id, text)
	if not r.ok:
		if ui:
			ui.set_status("The line crackles. (%s)" % str(r.error).left(80))
		_finish(true)
		return
	_caller_says(r.line, bool(r.done))


## Answer the call programmatically (tests, dev panel).
func submit_text(text: String) -> void:
	_on_player_text(text)


func _finish(deliver: bool) -> void:
	var cid := call_id
	var transcript := "\n".join(transcript_parts)
	if cid != "":
		var r: Dictionary = await voice_system.call_end(cid)
		if r.ok and str(r.get("transcript", "")) != "":
			transcript = str(r.transcript)
	_hiss.stop()
	if ui:
		ui.hide_all()
	_reset()
	call_ended.emit(transcript)
	if not (deliver and transcript.strip_edges() != "" and _deliver(transcript, cid, false)):
		_set_player_free(true)


# --- Delivery -----------------------------------------------------------------------------

## The one way a description becomes a memory. `ref` identifies the call; a ref
## that has been delivered before (this run, or a real-phone result already
## consumed in an earlier run) is ignored. Returns true if it was handed over.
func _deliver(transcript: String, ref: String, from_real_phone: bool, opening: bool = false) -> bool:
	var text := transcript.strip_edges()
	if text == "":
		return false
	if ref != "":
		var consumed: Array = MemoryStore.recall("voice/system", CONSUMED_KEY, [])
		if _delivered_refs.has(ref) or ref in consumed:
			voice_system.session_log.add("call", "Ignored a duplicate description (%s)" % ref)
			return false
		_delivered_refs[ref] = true
		if from_real_phone:
			consumed.append(ref)
			MemoryStore.remember("voice/system", CONSUMED_KEY, consumed.slice(-20))
	if from_real_phone:
		call_ended.emit(text) # the in-game path emitted it in _finish()
	calls_completed += 1
	var medium := "telephone" if from_real_phone else "game"
	MemoryStore.record_event("phone_call_completed", {"agent": String(agent), "chars": text.length(),
		"medium": medium})
	# Narrative history: the description (scrubbed of numbers and addresses),
	# once per call even if the result is delivered again.
	var key := ("call:" + ref) if ref != "" else ("call:%d:%s" % [hash(text), MemoryStore.playthrough_id])
	var record_id := MemoryStore.narrative("phone_description", {"text": TextUtil.scrub_private(text).left(NarrativeSchema.MAX_TEXT),
		"medium": medium, "agent": String(agent), "ref": ref}, key, -1.0, true)
	voice_system.remember_answer(text)
	delivered.emit(text, ref)
	if handoff:
		handoff.submit(text, {"ref": ref, "description_record": record_id, "medium": medium, "opening": opening})
	if not opening:
		_blackout(from_real_phone)
	return true


## The line goes dead and the eyes close; they stay shut while the memory is
## written (capped), then open in the bedroom. No world shift, no entity step.
func _blackout(from_real_phone: bool) -> void:
	var max_hold := voice_system.config.blackout_max_hold if voice_system else 8.0
	var visual_hold := minf(max_hold, 1.5)
	var started_ms := Time.get_ticks_msec()
	var started := false
	if blink_controller and not GameState.is_ending():
		for i in 40: # a blink in progress finishes first
			if blink_controller.can_blink():
				break
			await get_tree().create_timer(0.1, true).timeout
		started = blink_controller.request_blackout(func() -> bool:
			return handoff == null or not handoff.busy or (Time.get_ticks_msec() - started_ms) >= 900,
			visual_hold, 0.85, 1.15, func() -> void:
				GameState.narrate("The receiver goes dead in your hand. Everything goes dark." if from_real_phone
					else "The line goes dead. Everything goes dark.", 3.0))
	if started:
		await blink_controller.transition_finished
		blackout_count += 1
	if handoff and handoff.busy:
		GameState.narrate("The receiver goes dead. Beyond the canvas, shapes are gathering...", 4.0)
	_set_player_free(true)
	blackout_finished.emit()


## Triggered by the bedroom's physical rotary telephone prop to answer or dial anytime.
func dial_from_room() -> bool:
	if state == State.RINGING:
		answer()
		return true
	if state != State.IDLE or voice_system == null or GameState.is_ending():
		return false
	var opening := not GameState.lucid_imagine_mode and handoff != null \
		and handoff.memory_system != null and not handoff.memory_system.has_formed_memory
	if opening and (GameState.phase == GameState.Phase.AWAKENING or (player != null and not player.movement_enabled)):
		return false
	if ring(&"", opening):
		answer()
		return true
	return false


func _reset() -> void:
	state = State.IDLE
	call_id = ""
	_opening_call = false
	_review_result_id = ""
	if ui and ui.mode == PhoneCallUI.Mode.RINGING:
		ui.hide_all()


func _set_player_free(free: bool) -> void:
	if player:
		if not free and not _held:
			_held = true
			_prev_move = player.movement_enabled
			_prev_look = player.look_enabled
			player.movement_enabled = false
			player.look_enabled = false
		elif free and _held:
			_held = false
			player.movement_enabled = _prev_move
			player.look_enabled = _prev_look
	if free:
		if not get_tree().paused:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _on_memory_result(ok: bool, info: Dictionary) -> void:
	var opening := bool(info.get("opening", false))
	if ok:
		var chime := AudioStreamPlayer.new()
		chime.stream = ProcAudio.get_stream(&"tick")
		chime.pitch_scale = 0.65
		chime.volume_db = -14.0
		chime.finished.connect(chime.queue_free)
		add_child(chime)
		chime.play()
		var title := str(info.get("title", "")).strip_edges()
		if opening:
			GameState.narrate("The paint is still wet.", 3.0)
		elif title != "":
			GameState.narrate("Somewhere in the bedroom, wet paint settles into \"%s\"." % title, 4.5)
		else:
			GameState.narrate("Somewhere in the bedroom, paint is still wet.", 4.0)
	elif opening and not GameState.is_ending():
		GameState.narrate("The line went quiet. Try the handset again.", 4.0)
	memory_result.emit(ok, info)
