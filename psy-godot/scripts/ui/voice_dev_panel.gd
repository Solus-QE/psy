class_name VoiceDevPanel
extends CanvasLayer
## Developer interface for the AI voices (F7, debug builds only). Does not
## pause the game: the voices keep talking while you watch the log. Frees the
## mouse and stops the player while open.
##
##   Voices  backend / relay / LLM / TTS status, trigger events (no game state
##           changes), conversations, address the player, mute per voice
##   Log     every line (speaker -> addressee, delivery, source, audio) + events
##   Errors  connection, model, relay and audio problems
##   Phone   ring, run a scripted call, send a description straight to the
##           memory pipeline, enter the resulting memory

@export var voice_system: VoiceSystem
@export var telephony: InGameTelephonyBridge
@export var handoff: PhoneMemoryHandoff
@export var memory_system: MemorySystem
@export var player: Player

const EVENTS := [
	["Watch wound", "watch_activated", "The listener wound the old wristwatch; its hands now run backwards."],
	["World shift", "world_shift", "The listener blinked and is now in the stormy prairie at night."],
	["Memory formed", "memory_formed", "A new memory has formed: \"Lighthouse in Fog\"."],
	["Enter memory", "memory_entered", "The listener stepped through the painting into a memory: \"Lighthouse in Fog\"."],
	["Leave memory", "memory_left", "The memory closed and the listener is back in the bedroom."],
	["Deteriorate 60%", "memory_deteriorating", "The memory is coming apart (60%)."],
	["Entity near", "entity_approach", "The figure in the field is closer: 2 blinks from the listener."],
	["Entity arrived", "entity_arrived", "The figure is standing right in front of the listener."],
	["Interaction", "interaction", "The listener touched the grandfather clock."],
	["Idle", "idle", "The listener has been standing quietly for a while."],
]
const SAMPLE_ANSWER := "A lighthouse on black rocks at night. Fog rolls in from the sea, the lamp turns without any light, and gulls circle but never land."

var _root: Control
var _status: Label
var _log: RichTextLabel
var _errors: RichTextLabel
var _phone_log: RichTextLabel
var _custom_kind: LineEdit
var _custom_detail: LineEdit
var _topic: LineEdit
var _agent_pick: OptionButton
var _prompt: LineEdit
var _url: LineEdit
var _answer: TextEdit
var _participants: Dictionary = {} # id -> CheckBox
var _mutes: Dictionary = {}
var _prev_mouse: Input.MouseMode = Input.MOUSE_MODE_CAPTURED
var _prev_move: bool = true
var _prev_look: bool = true
var _auto_answer: bool = false


func _ready() -> void:
	layer = 86
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not OS.is_debug_build():
		queue_free()
		return
	_build_ui()
	visible = false
	if voice_system:
		voice_system.session_log.added.connect(_on_log)
	if telephony:
		telephony.line_spoken.connect(func(u: VoiceUtterance) -> void:
			_phone("[color=#%s]%s:[/color] %s" % [u.color.to_html(false), u.speaker_name, _esc(u.subtitle)])
			if _auto_answer and telephony.state != InGameTelephonyBridge.State.IDLE:
				_auto_reply())
		telephony.call_ended.connect(func(t: String) -> void: _phone("Call ended. Transcript: [i]%s[/i]" % _esc(t.left(300))))
		telephony.missed.connect(func() -> void: _phone("Missed / ignored call."))
		telephony.remote_state.connect(func(st: String, detail: String) -> void:
			_phone("Real telephone: [b]%s[/b] %s" % [st, _esc(detail.left(120))]))
	if handoff:
		handoff.started.connect(func(d: String) -> void: _phone("Generating a memory from: [i]%s[/i]" % _esc(d.left(160))))
		handoff.completed.connect(func(ok: bool, info: Dictionary) -> void:
			if ok:
				_phone("[color=#90ff90]Memory built: %s (%s). The painting is armed.[/color]" % [_esc(str(info.title)), _esc(str(info.source))])
			else:
				_phone("[color=#ff8080]Memory failed: %s[/color]" % _esc(str(info.get("error", "")).left(300))))


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(&"debug_voice_panel"):
		if visible:
			close()
		else:
			open()
		get_viewport().set_input_as_handled()


func open() -> void:
	if get_tree().paused:
		return
	visible = true
	_prev_mouse = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if player:
		_prev_move = player.movement_enabled
		_prev_look = player.look_enabled
		player.movement_enabled = false
		player.look_enabled = false


func close() -> void:
	visible = false
	if player:
		player.movement_enabled = _prev_move
		player.look_enabled = _prev_look
	if telephony == null or not telephony.is_busy():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(_delta: float) -> void:
	if visible and _status and voice_system:
		_status.text = _status_text()


func _status_text() -> String:
	var s := voice_system.status()
	var lines := PackedStringArray()
	lines.append("Backend: %s   ·   lines heard %d   ·   playing %d, queued %d" % [s.backend, s.lines_heard, s.stage_active, s.stage_queued])
	if s.backend == "director":
		var h: Dictionary = voice_system.director.health
		var relay: Dictionary = h.get("relay", {})
		var llm: Dictionary = h.get("llm", {})
		var tts: Dictionary = h.get("tts", {})
		lines.append("Relay: %s %s%s" % [relay.get("mode", "?"), relay.get("workspace", ""),
			("  DEGRADED: " + str(relay.degraded).left(60)) if str(relay.get("degraded", "")) != "" else ""])
		lines.append("LLM: %s (%s)  calls %s/%s  errors %s" % [llm.get("mode", "?"), llm.get("model", "?"), llm.get("calls", 0), llm.get("cap", 0), llm.get("errors", 0)])
		lines.append("TTS: %s %s  %s" % [tts.get("provider", "?"), "ready" if tts.get("ready", false) else "(placeholder audio)",
			"%s/%s chars" % [tts.get("chars_used", 0), tts.get("char_cap", 0)] if tts.get("ready", false) else str(tts.get("detail", "")).left(60)])
	else:
		lines.append("Director %s: %s" % [voice_system.director_url, "disabled in tests" if not voice_system.allow_director else "not connected (retrying)"])
	if telephony:
		lines.append("Phone: %s   ·   auto-call %s" % [InGameTelephonyBridge.State.keys()[telephony.state],
			"done" if voice_system.auto_call_done else ("ready" if voice_system.auto_call_ready() else "waiting")])
		var ph: Dictionary = voice_system.director.health.get("phone", {}) if s.backend == "director" else {}
		lines.append("Real telephone: %s%s%s" % [ph.get("provider", "none"),
			(" ready, voice " + str(ph.get("tts", ""))) if ph.get("ready", false) else (" (not ready: %s)" % str(ph.get("reason", "")).left(70) if ph.get("provider", "none") != "none" else ""),
			("   ·   call " + telephony.remote.state) if telephony.state == InGameTelephonyBridge.State.REMOTE else ""])
	return "\n".join(lines)


# --- Log ------------------------------------------------------------------------------

func _on_log(e: Dictionary) -> void:
	var t := "[color=#777777]%6.1f[/color] " % float(e.t)
	match str(e.kind):
		"utterance":
			var d: Dictionary = e.data
			var persona: VoicePersona = voice_system.personas.get(StringName(str(d.get("agent", ""))))
			var col := persona.color.to_html(false) if persona else "ffffff"
			_log.append_text("%s[color=#%s]%s[/color]  [color=#999999](%s, %s, %s, %s)[/color]\n" % [t, col, _esc(str(e.text)),
				d.get("delivery", ""), d.get("priority", ""), d.get("source", ""), d.get("conversation", "")])
		"event":
			_log.append_text("%s[color=#e0c070]EVENT %s[/color]\n" % [t, _esc(str(e.text))])
		"error":
			_log.append_text("%s[color=#ff8080]%s[/color]\n" % [t, _esc(str(e.text))])
			_errors.append_text("%s%s\n" % [t, _esc(str(e.text))])
		_:
			_log.append_text("%s[color=#a0c0ff]%s[/color]\n" % [t, _esc(str(e.text))])


func _phone(bbcode: String) -> void:
	if _phone_log:
		_phone_log.append_text(bbcode + "\n")


static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")


# --- Phone actions --------------------------------------------------------------------

func _ring() -> void:
	if telephony == null:
		return
	_auto_answer = false
	if not telephony.ring(_selected_agent() if _agent_pick.selected > 0 else &""):
		_phone("[color=#ff8080]Cannot ring now (busy or ending).[/color]")
	else:
		_phone("Ringing... press E in game (close this panel) or use Answer.")


func _scripted_call() -> void:
	if telephony == null or telephony.is_busy():
		_phone("[color=#ff8080]A call is already in progress.[/color]")
		return
	_auto_answer = true
	_phone("Scripted call: ring, answer, reply with the text below.")
	telephony.ring()
	await get_tree().create_timer(0.8, true).timeout
	telephony.answer()


func _auto_reply() -> void:
	await get_tree().process_frame
	while telephony.state == InGameTelephonyBridge.State.CALLER_SPEAKING:
		await get_tree().process_frame
	if telephony.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER:
		var text := _answer.text.strip_edges()
		_auto_answer = false
		telephony.submit_text(text if text != "" else SAMPLE_ANSWER)


func _direct_to_memory() -> void:
	if handoff == null:
		return
	var text := _answer.text.strip_edges()
	handoff.submit(text if text != "" else SAMPLE_ANSWER)


func _enter_memory() -> void:
	if memory_system and memory_system.has_memory():
		close()
		await get_tree().process_frame
		if not memory_system.enter():
			GameState.narrate("(dev) The memory cannot be entered right now.", 2.0)
	else:
		_phone("[color=#ff8080]No memory loaded.[/color]")


func _selected_agent() -> StringName:
	return StringName(_agent_pick.get_item_metadata(_agent_pick.selected)) if _agent_pick.selected >= 0 else &""


# --- UI -------------------------------------------------------------------------------

func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	panel.offset_left = 12
	panel.offset_top = 12
	panel.offset_bottom = -12
	panel.offset_right = 700
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.055, 0.07, 0.94)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(12)
	panel.add_theme_stylebox_override(&"panel", sb)
	_root.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 6)
	panel.add_child(box)
	box.add_child(UiStyle.label("Voices  ·  F7 to close", 22))
	_status = Label.new()
	_status.add_theme_font_size_override(&"font_size", 12)
	_status.add_theme_color_override(&"font_color", Color(0.65, 0.9, 0.7))
	box.add_child(_status)
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(tabs)
	tabs.add_child(_voices_tab())
	_log = _text_area("Log")
	tabs.add_child(_log)
	_errors = _text_area("Errors")
	tabs.add_child(_errors)
	tabs.add_child(_phone_tab())


func _voices_tab() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Voices"
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 6)
	scroll.add_child(box)

	box.add_child(_caption("Send a world event to the voices (does not change the game)"))
	var grid := GridContainer.new()
	grid.columns = 4
	box.add_child(grid)
	for ev: Array in EVENTS:
		var kind: String = ev[1]
		var detail: String = ev[2]
		_button(grid, ev[0], func() -> void: voice_system.post_event(kind, detail))
	var custom := HBoxContainer.new()
	box.add_child(custom)
	_custom_kind = _line(custom, "custom", 110)
	_custom_detail = _line(custom, "What happened, in a sentence", 0)
	_button(custom, "Send", func() -> void:
		voice_system.post_event(_custom_kind.text.strip_edges().to_lower().replace(" ", "_"), _custom_detail.text.strip_edges()))

	box.add_child(_caption("Conversations"))
	var conv := HBoxContainer.new()
	box.add_child(conv)
	_topic = _line(conv, "Topic, e.g. who wound the watch first", 0)
	_button(conv, "Start", func() -> void:
		var parts: Array = _participants.keys().filter(func(id: StringName) -> bool: return _participants[id].button_pressed)
		voice_system.start_conversation(_topic.text.strip_edges(), parts, 4, false))
	_button(conv, "Background", func() -> void:
		voice_system.start_conversation(_topic.text.strip_edges(), [], 4, true))
	var ctl := HBoxContainer.new()
	box.add_child(ctl)
	_button(ctl, "Stop all", func() -> void: voice_system.stop_all())
	_button(ctl, "Silence 30s", func() -> void: voice_system.silence(30.0))
	_url = _line(ctl, "director URL", 0)
	_url.text = voice_system.director_url if voice_system else ""
	_button(ctl, "Reconnect", func() -> void: voice_system.connect_director(_url.text.strip_edges()))
	_button(ctl, "Offline", func() -> void: voice_system.disconnect_director())

	box.add_child(_caption("Address the player"))
	var addr := HBoxContainer.new()
	box.add_child(addr)
	_agent_pick = OptionButton.new()
	_agent_pick.add_item("(auto)")
	_agent_pick.set_item_metadata(0, "")
	addr.add_child(_agent_pick)
	_prompt = _line(addr, "What should they say to you about?", 0)
	_button(addr, "Speak to me", func() -> void:
		var id := _selected_agent()
		if id == &"":
			id = voice_system.personas.keys().pick_random()
		voice_system.address_player(id, _prompt.text.strip_edges()))

	box.add_child(_caption("Voices (participants · mute)"))
	if voice_system:
		for p: VoicePersona in voice_system.personas.values():
			_agent_pick.add_item(p.display_name)
			_agent_pick.set_item_metadata(_agent_pick.item_count - 1, String(p.id))
			var row := HBoxContainer.new()
			box.add_child(row)
			var swatch := ColorRect.new()
			swatch.color = p.color
			swatch.custom_minimum_size = Vector2(14, 14)
			row.add_child(swatch)
			var cb := CheckBox.new()
			cb.text = "%s  (%s, %s, voice %s)" % [p.display_name, p.placement, p.bus, p.tts_voice]
			cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(cb)
			_participants[p.id] = cb
			var mute := CheckBox.new()
			mute.text = "mute"
			var pid := p.id
			mute.toggled.connect(func(on: bool) -> void: voice_system.set_muted(pid, on))
			row.add_child(mute)
			_mutes[p.id] = mute
	return scroll


func _phone_tab() -> Control:
	var box := VBoxContainer.new()
	box.name = "Phone"
	box.add_theme_constant_override(&"separation", 6)
	box.add_child(_caption("Player's answer (used by the scripted call and the direct test)"))
	_answer = TextEdit.new()
	_answer.text = SAMPLE_ANSWER
	_answer.custom_minimum_size = Vector2(0, 70)
	_answer.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	box.add_child(_answer)
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Ring now", _ring)
	_button(row, "Answer", func() -> void:
		if telephony:
			telephony.answer())
	_button(row, "Scripted call", _scripted_call)
	_button(row, "Hang up", func() -> void:
		if telephony:
			telephony.hang_up())
	var row2 := HBoxContainer.new()
	box.add_child(row2)
	_button(row2, "Description -> memory", _direct_to_memory)
	_button(row2, "Enter memory", _enter_memory)
	_button(row2, "Reset auto-call", func() -> void: voice_system.auto_call_done = false)
	_button(row2, "Check real telephone", func() -> void:
		if telephony:
			await telephony.refresh_remote_caps()
			_phone("Real telephone: %s" % _esc(JSON.stringify(telephony.remote_caps).left(300))))
	_phone_log = RichTextLabel.new()
	_phone_log.bbcode_enabled = true
	_phone_log.scroll_following = true
	_phone_log.selection_enabled = true
	_phone_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_phone_log.add_theme_font_size_override(&"normal_font_size", 12)
	box.add_child(_phone_log)
	return box


func _text_area(title: String) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.name = title
	r.bbcode_enabled = true
	r.scroll_following = true
	r.selection_enabled = true
	r.add_theme_font_size_override(&"normal_font_size", 12)
	return r


func _caption(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override(&"font_size", 13)
	l.add_theme_color_override(&"font_color", Color(0.75, 0.72, 0.66))
	return l


func _line(parent: Control, placeholder: String, width: float) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	if width > 0:
		e.custom_minimum_size = Vector2(width, 0)
	else:
		e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(e)
	return e


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	parent.add_child(b)
	return b
