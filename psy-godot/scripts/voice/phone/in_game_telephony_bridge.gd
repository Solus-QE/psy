class_name InGameTelephonyBridge
extends TelephonyBridge
## Provisional phone: a voice "calls" the player inside the game. It rings,
## the player answers, the caller asks them to describe an imagined place,
## they type an answer, the caller closes, and the transcript becomes a
## memory (PhoneMemoryHandoff). No real telephone is involved.
##
## A real bridge (Twilio etc.) is another TelephonyBridge subclass: it would
## emit the same call_started / transcript_received / call_ended signals and
## use a PhoneInputSource fed by speech-to-text.

signal ringing(agent: StringName)
signal answered
signal missed
signal line_spoken(u: VoiceUtterance)
signal memory_result(ok: bool, info: Dictionary)

enum State { IDLE, RINGING, CONNECTING, WAITING_FOR_PLAYER, CALLER_SPEAKING, CLOSING }

@export var voice_system: VoiceSystem
@export var ui: PhoneCallUI
@export var handoff: PhoneMemoryHandoff
@export var player: Player

var state: State = State.IDLE
var agent: StringName = &""
var call_id: String = ""
var input_source: PhoneInputSource
var transcript_parts: PackedStringArray = []
var calls_completed: int = 0
var _ring: AudioStreamPlayer
var _hiss: AudioStreamPlayer
var _ring_started: int = 0
var _done_after_line: bool = false
var _held: bool = false
var _prev_move: bool = true
var _prev_look: bool = true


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
	var text_input := TextPhoneInput.new()
	text_input.ui = ui
	add_child(text_input)
	input_source = text_input
	input_source.final_text.connect(_on_player_text)
	if ui:
		ui.answered.connect(answer)
		ui.ignored.connect(ignore)
		ui.hung_up.connect(hang_up)
	if handoff:
		handoff.completed.connect(_on_memory_result)


func is_available() -> bool:
	return voice_system != null and ui != null


func is_busy() -> bool:
	return state != State.IDLE


## Ring the in-game phone. `number` is unused until real telephony exists.
func place_call(_number: String, p_agent: VoiceAgent = null) -> bool:
	return ring(p_agent.agent_id if p_agent else &"")


func ring(p_agent: StringName = &"") -> bool:
	if state != State.IDLE or voice_system == null or GameState.is_ending():
		return false
	agent = p_agent if p_agent != &"" else voice_system.caller_id()
	state = State.RINGING
	_ring_started = Time.get_ticks_msec()
	_ring.play()
	var persona: VoicePersona = voice_system.personas.get(agent)
	if ui:
		ui.show_ringing(persona.display_name if persona else "Unknown caller")
	MemoryStore.record_event("phone_ringing", {"agent": String(agent)})
	ringing.emit(agent)
	return true


func _process(_delta: float) -> void:
	if state == State.RINGING:
		var limit := voice_system.config.ring_timeout if voice_system and voice_system.config else 25.0
		if (Time.get_ticks_msec() - _ring_started) / 1000.0 > limit:
			_ring.stop()
			_reset()
			missed.emit()


func answer() -> void:
	if state != State.RINGING:
		return
	_ring.stop()
	state = State.CONNECTING
	transcript_parts.clear()
	_set_player_free(false)
	var persona: VoicePersona = voice_system.personas.get(agent)
	if ui:
		ui.show_connected(persona.display_name if persona else "Unknown")
		ui.set_status("Connecting...")
	_hiss.play()
	answered.emit()
	call_started.emit("in-game")
	var r: Dictionary = await voice_system.call_start(agent)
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
	if state == State.IDLE or state == State.RINGING:
		return
	_finish(true)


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
	_set_player_free(true)
	call_ended.emit(transcript)
	if deliver and transcript.strip_edges() != "":
		calls_completed += 1
		MemoryStore.record_event("phone_call_completed", {"agent": String(agent), "chars": transcript.length()})
		voice_system.remember_answer(transcript)
		if handoff:
			handoff.submit(transcript)


func _reset() -> void:
	state = State.IDLE
	call_id = ""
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
	if ok:
		GameState.narrate("Somewhere in the bedroom, paint is still wet.", 4.0)
	memory_result.emit(ok, info)
