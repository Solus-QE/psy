extends Node
## Milestone 3A demonstration + validation of the AI voice system.
##   godot --headless --path . -- --voice-test                       (offline voices)
##   godot --headless --path . -- --voice-test --voice-url=http://127.0.0.1:8766
##                                                       (voice director: relay + LLM/mock + TTS/placeholder)
##   add --screenshots=/abs/dir in a window for pictures of subtitles, phone and F7 panel
##   add --memory-llm to let the phone answer go through the LLM memory proxy
## Walks the required demo:
##   1. the player winds the watch  2. several voices talk  3. they react to a
##   game-world event  4. one speaks directly to the player  5. the phone rings
##   and the player answers in text  6. the answer becomes a memory (M2 pipeline)
## plus limits, controls, muting, offline fallback. Exits 0 on success, 1 on failure.

var _main: Node
var _vs: VoiceSystem
var _phone: InGameTelephonyBridge
var _handoff: PhoneMemoryHandoff
var _ms: MemorySystem
var _failures: PackedStringArray = []
var _lines: Array[VoiceUtterance] = []
var _shots_dir: String = ""
var _shot_index: int = 0
var _director_mode: bool = false
var _memory_llm: bool = false

const ANSWER := "A lighthouse on black rocks at night. Fog rolls in off the sea, the lamp turns without any light, and gulls circle the tower but never land. There is a rusted door at the bottom that is always open."


func _ready() -> void:
	_main = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="):
			_shots_dir = arg.trim_prefix("--screenshots=")
		elif arg.begins_with("--voice-url="):
			_director_mode = true
		elif arg == "--memory-llm":
			_memory_llm = true
	if DisplayServer.get_name() == "headless":
		_shots_dir = ""
	if _shots_dir != "":
		DirAccess.make_dir_recursive_absolute(_shots_dir)
	_run.call_deferred()


func _check(cond: bool, what: String) -> bool:
	print("  %s %s" % ["ok  " if cond else "FAIL", what])
	if not cond:
		_failures.append(what)
	return cond


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true).timeout


func _wait_until(cond: Callable, limit: float) -> bool:
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _shot(label: String) -> void:
	if _shots_dir == "":
		return
	await RenderingServer.frame_post_draw
	_shot_index += 1
	var path := "%s/%02d_%s.png" % [_shots_dir, _shot_index, label]
	get_viewport().get_texture().get_image().save_png(path)
	print("  shot ", path)


func _lines_since(i: int) -> Array[VoiceUtterance]:
	return _lines.slice(i)


func _print_lines(from: int) -> void:
	for u in _lines_since(from):
		print("       %-15s -> %-15s [%s, %s, %s] %s" % [u.speaker_name, u.to_name if u.to != "all" else "all",
			u.delivery, u.priority, u.source, u.subtitle.left(90)])


func _quiet() -> void:
	_vs.stop_all()
	await _wait(0.5)


func _run() -> void:
	print("[VoiceTest] start (%s)" % ("director" if _director_mode else "offline"))
	_vs = _main.get_node("Integrations/VoiceAgents")
	_phone = _main.get_node("Integrations/Telephony")
	_handoff = _main.get_node("Integrations/PhoneMemoryHandoff")
	_ms = _main.get_node("MemorySystem")
	_handoff.prefer_llm = _memory_llm
	# This test covers the in-game (typed) call; tests/phone_test.gd covers the real telephone.
	_vs.config.real_phone_enabled = false
	var player: Player = _main.player
	player.look_enabled = false
	_vs.utterance_received.connect(func(u: VoiceUtterance) -> void: _lines.append(u))

	_check(_vs.personas.size() >= 4, "at least four voice personas loaded (%d)" % _vs.personas.size())
	var ids := {}
	for p: VoicePersona in _vs.personas.values():
		ids[p.tts_voice] = true
	_check(ids.size() == _vs.personas.size(), "every voice has its own TTS voice")
	for bus: String in ["Voices", "VoiceWhisper", "VoiceDistort", "VoiceBackground", "VoiceMuffled", "VoicePhone"]:
		_check(AudioServer.get_bus_index(bus) != -1, "audio bus %s exists" % bus)
	var tenant: VoicePersona = _vs.personas.get(&"the_tenant")
	if tenant and _vs.stage:
		var fg := VoiceUtterance.from_dict({"id": "t1", "agent": "the_tenant", "text": "x", "subtitle": "x", "priority": "fg", "delivery": "mumble"})
		var bg := VoiceUtterance.from_dict({"id": "t2", "agent": "the_tenant", "text": "x", "subtitle": "x", "priority": "bg", "delivery": "mumble"})
		_check(_vs.stage._bus_for(fg, tenant) == VoiceBuses.MUFFLED, "the Tenant's foreground lines use the un-ducked muffled bus (audible)")
		_check(_vs.stage._bus_for(bg, tenant) == &"VoiceBackground", "the Tenant's background lines stay on the ducked background bus")
	_check(_vs.get_agent(&"wren") != null, "VoiceAgentRegistry API still works (get_agent)")
	_check(TextUtil.replace_dashes("Go ahead — describe it.") == "Go ahead, describe it.", "mid-sentence dash becomes a comma")
	_check(TextUtil.replace_dashes("I did— <breath> the grass") == "I did... <breath> the grass", "trailing dash becomes an ellipsis")
	_check(TextUtil.replace_dashes("twenty-eight") == "twenty-eight", "hyphens are left alone")
	var dash_line := VoiceUtterance.from_dict({"id": "x", "agent": "wren", "text": "Wait—", "subtitle": "Wait—"})
	_check(dash_line.subtitle == "Wait..." and not dash_line.text.contains("—"), "voice lines from any source lose their dashes")

	if _director_mode:
		await _wait_until(func() -> bool: return _vs.backend_name() == "director", 10.0)
		_check(_vs.backend_name() == "director", "connected to the voice director at %s" % _vs.director_url)
		var h: Dictionary = _vs.director.health
		print("       relay=%s llm=%s(%s) tts=%s ready=%s" % [h.get("relay", {}).get("mode"), h.get("llm", {}).get("mode"),
			h.get("llm", {}).get("model"), h.get("tts", {}).get("provider"), h.get("tts", {}).get("ready")])
	else:
		_check(_vs.backend_name() == "offline", "offline backend in tests without --voice-url")

	await _wait_until(func() -> bool: return GameState.phase == GameState.Phase.NORMAL, 10.0)
	await _wait(1.0)
	await _quiet()

	# 1-2. The watch: several voices start talking.
	print("[VoiceTest] 1-2. wind the watch")
	var mark := _lines.size()
	GameState.activate_watch()
	await _wait_until(func() -> bool:
		var agents := {}
		for u in _lines_since(mark):
			agents[u.agent] = true
		return agents.size() >= 2, 25.0)
	_print_lines(mark)
	var agents := {}
	for u in _lines_since(mark):
		agents[u.agent] = true
	_check(agents.size() >= 2, "watch activation: %d different voices spoke" % agents.size())
	_check(_vs.session_log.of_kind("event").any(func(e: Dictionary) -> bool: return e.data.get("kind") == "watch_activated"),
		"watch_activated event reached the voice system")
	await _wait_until(func() -> bool: return _vs.subtitles.shown > 0 and _vs.stage.lines_played > 0, 15.0)
	_check(_vs.stage.lines_played > 0, "lines were played as audio (%d)" % _vs.stage.lines_played)
	_check(_vs.subtitles.shown > 0, "subtitles shown (%d): \"%s\"" % [_vs.subtitles.shown, _vs.subtitles.last_text.left(60)])
	await _shot("watch_voices")

	# 3. A game-world event: blink into the plains (the real BlinkController).
	print("[VoiceTest] 3. world event: blink into the plains")
	await _quiet()
	mark = _lines.size()
	var bc: BlinkController = _main.blink_controller
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await _wait_until(func() -> bool: return bc.can_blink(), 5.0)
	bc.request_blink()
	await bc.blink_finished
	_check(GameState.current_world == GameState.WORLD_PLAINS, "blinked into the plains")
	await _wait_until(func() -> bool: return _lines_since(mark).any(func(u: VoiceUtterance) -> bool: return u.topic == "world_shift"), 25.0)
	_print_lines(mark)
	_check(_lines_since(mark).any(func(u: VoiceUtterance) -> bool: return u.topic == "world_shift"), "voices reacted to the world shift")

	# 4. A voice speaks directly to the player.
	print("[VoiceTest] 4. address the player")
	await _quiet()
	mark = _lines.size()
	_vs.address_player(&"wren", "The listener just arrived in the field. Tell them something only you know.")
	await _wait_until(func() -> bool: return _lines_since(mark).any(func(u: VoiceUtterance) -> bool: return u.is_to_player()), 25.0)
	_print_lines(mark)
	var direct := _lines_since(mark).filter(func(u: VoiceUtterance) -> bool: return u.is_to_player())
	_check(not direct.is_empty() and direct[0].agent == &"wren", "Wren spoke directly to the player")
	_check(_lines.any(func(u: VoiceUtterance) -> bool: return u.is_to_player()), "at least one line was addressed to the player")
	await _shot("direct_address")

	# Agent-to-agent conversation with chosen participants, then stop it.
	print("[VoiceTest] agent-to-agent dialogue + termination")
	await _quiet()
	mark = _lines.size()
	_vs.start_conversation("Argue about who wound the watch first.", [&"the_clockmaker", &"wren"], 4)
	await _wait_until(func() -> bool: return _lines_since(mark).size() >= 2, 25.0)
	_print_lines(mark)
	var convo := _lines_since(mark)
	_check(convo.size() >= 2 and convo[0].agent != convo[1].agent, "two voices traded lines")
	# Scripted lines always answer the previous voice; a live LLM may turn to the player instead.
	var scripted := convo.all(func(u: VoiceUtterance) -> bool: return not u.source.begins_with("llm:"))
	_check(convo.any(func(u: VoiceUtterance) -> bool: return u.to in ["the_clockmaker", "wren", "the_tenant", "the_operator"]) or not scripted,
		"a voice addressed another voice (or the LLM chose to address the player)")
	_vs.stop_all()
	await _wait(1.0)
	var after_stop := _lines.size()
	await _wait(4.0)
	_check(_lines.size() - after_stop <= 1, "stop_all ends the conversation (%d late lines)" % (_lines.size() - after_stop))

	# Muting.
	_vs.set_muted(&"the_tenant", true)
	_check(_vs.muted.has(&"the_tenant"), "a voice can be muted")
	_vs.set_muted(&"the_tenant", false)

	# Limits: a burst of events must not become a burst of lines.
	print("[VoiceTest] limits: 40 events in one frame")
	mark = _lines.size()
	for i in 40:
		_vs.post_event("interaction", "The listener touched object %d." % i)
	await _wait(6.0)
	var burst := _lines_since(mark).size()
	_check(burst <= 12, "event burst produced a bounded number of lines (%d)" % burst)
	_check(_vs.stage.max_concurrent_seen <= 1 + 1 + _vs.config.max_background + 1,
		"overlap stayed bounded (max %d playing at once)" % _vs.stage.max_concurrent_seen)
	await _quiet()

	# 5-6. The phone: answer in text, the description becomes a memory.
	print("[VoiceTest] 5-6. phone call -> memory")
	if _ms.has_memory():
		_ms.leave()
		await _wait(3.0)
	_check(not _ms.has_memory(), "no memory loaded before the call")
	_check(_phone.ring(), "the phone rings")
	_check(_phone.ui.mode == PhoneCallUI.Mode.RINGING, "incoming-call card shown")
	await _shot("phone_ringing")
	await _wait(0.5)
	_phone.answer()
	_check(not player.movement_enabled, "player stops while on the phone")
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, 40.0)
	_check(_phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, "the caller asked a question and waits for the answer")
	await _shot("phone_connected")
	var memory_done := [false, {}]
	_handoff.completed.connect(func(ok: bool, info: Dictionary) -> void:
		memory_done[0] = true
		memory_done[1] = info
		memory_done.append(ok), CONNECT_ONE_SHOT)
	_phone.submit_text(ANSWER)
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.IDLE, 60.0)
	_check(_phone.state == InGameTelephonyBridge.State.IDLE, "the call ended")
	# M3B: the eyes close after the call (blackout while the memory is written).
	await _wait_until(func() -> bool: return player.movement_enabled, 20.0)
	_check(player.movement_enabled, "player can move again after the call (after the blackout)")
	_check(_phone.blackout_count >= 1, "the call ended in a blackout")
	await _wait_until(func() -> bool: return memory_done[0], 90.0)
	var info: Dictionary = memory_done[1]
	print("       memory: ", info.get("title", ""), " via ", info.get("source", ""), " ", info.get("error", ""))
	_check(memory_done.size() > 2 and memory_done[2], "the phone description became a memory through the M2 pipeline")
	_check(_ms.has_memory() and _ms.is_portal_armed(), "the memory is loaded and the painting is armed")
	if _ms.has_memory():
		_check(_ms.current.spec.data.get("source_description", "") != "", "the spec carries the player's description")
	_check(MemoryStore.events_of_kind("phone_call_completed").size() > 0, "phone_call_completed recorded in MemoryStore")
	_check(_vs.session_log.of_kind("event").any(func(e: Dictionary) -> bool: return e.data.get("kind") == "memory_formed"),
		"voices were told a memory formed")

	# Enter it: the voices react to the memory.
	if _ms.has_memory():
		await _quiet()
		mark = _lines.size()
		_ms.enter(true)
		await _wait(0.5)
		_check(_ms.is_inside(), "entered the phone-born memory")
		await _wait_until(func() -> bool: return _lines_since(mark).any(func(u: VoiceUtterance) -> bool: return u.topic == "memory_entered"), 25.0)
		_print_lines(mark)
		_check(_lines_since(mark).any(func(u: VoiceUtterance) -> bool: return u.topic == "memory_entered"), "voices reacted to entering the memory")
		await _shot("inside_memory")

	# Audio settings: ambience has its own bus and the sliders drive the buses.
	var amb := AudioServer.get_bus_index(&"Ambience")
	_check(amb != -1, "Ambience bus exists")
	var on_amb := get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool:
		return (n is AudioStreamPlayer or n is AudioStreamPlayer3D) and n.get("bus") == &"Ambience").size()
	var on_master := get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool:
		return (n is AudioStreamPlayer or n is AudioStreamPlayer3D) and n.get("bus") == &"Master").size()
	_check(on_amb > 0 and on_master == 0, "ambient players routed to Ambience (%d), none left on Master" % on_amb)
	var saved_amb: float = AudioSettings.get_value("ambience")
	AudioSettings.set_value("ambience", 0.25)
	_check(absf(AudioServer.get_bus_volume_db(amb) - linear_to_db(0.25)) < 8.0, "ambience slider lowers the Ambience bus")
	AudioSettings.set_value("ambience", saved_amb)
	var pause_menu: PauseMenu = _main.get_node_or_null("PauseMenu")
	if pause_menu:
		pause_menu.pause()
		await _wait(0.3)
		await _shot("pause_audio_settings")
		pause_menu.resume()

	# The developer panel.
	var panel: VoiceDevPanel = _main.get_node_or_null("VoiceDevPanel")
	if _check(panel != null, "voice dev panel present (debug build)"):
		panel.open()
		await _wait(0.6)
		await _shot("voice_dev_panel")
		panel.close()

	# Fallback: an unreachable director never breaks the game.
	print("[VoiceTest] fallback")
	if _director_mode:
		var url := _vs.director_url
		_vs._on_director_lost("simulated outage")
		_check(_vs.backend_name() == "offline", "losing the director switches to offline voices")
		mark = _lines.size()
		_vs.address_player(&"the_tenant", "")
		await _wait_until(func() -> bool: return _lines_since(mark).size() > 0, 10.0)
		_check(_lines_since(mark).size() > 0, "offline voices still speak")
		_check(await _vs.connect_director(url), "reconnected to the director")
	else:
		_check(not await _vs.connect_director("http://127.0.0.1:9"), "unreachable director is rejected")
		_check(_vs.backend_name() == "offline", "still on offline voices")
	_check(_vs.session_log.entries.size() > 0, "session log recorded %d entries" % _vs.session_log.entries.size())

	_finish()


func _finish() -> void:
	var errors := _vs.session_log.of_kind("error")
	print("[VoiceTest] %d lines heard, %d log entries, %d errors logged" % [_lines.size(), _vs.session_log.entries.size(), errors.size()])
	for e in errors.slice(0, 8):
		print("       error: ", e.text)
	if _failures.is_empty():
		print("[VoiceTest] PASS")
		get_tree().quit(0)
	else:
		print("[VoiceTest] FAIL (%d): %s" % [_failures.size(), ", ".join(_failures)])
		get_tree().quit(1)
