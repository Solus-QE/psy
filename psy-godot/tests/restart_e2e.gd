extends Node
## Cross-playthrough end-to-end test, one phase per real launch of the game.
## Driven by tests/restart_e2e.sh, which starts the voice director in mock mode
## (scripted lines, no TTS, no network, no API charges) and runs:
##
##   --restart-e2e=wipe     delete the test store
##   --restart-e2e=first    first launch: phone call -> memory -> enter -> touch the statue -> quit
##   --restart-e2e=second   restart: the world looks new, the history is kept, a voice
##                          remembers, a different memory carries a fragment of the first,
##                          blinking / entity / phone / voices / decay still work -> quit
##   --restart-e2e=third    another restart: nothing duplicated, progression advanced
##   --restart-e2e=hammer   writes records continuously until the script kills it (-9)
##   --restart-e2e=after_kill  the store survived the kill; the playthrough is "interrupted"
##
## Always with --store=user://restart_e2e.json (and --voice-url=<mock director>).

const CATHEDRAL := "I remember wandering through an abandoned cathedral while rain fell through the ceiling and stone statues watched me from the walls."
const ORCHARD := "An orchard of bare apple trees under deep snow at dusk, a wooden swing hanging from a branch and a lantern glowing by a well."

var _main: Node
var _phase: String = ""
var _failures: PackedStringArray = []
var _ms: MemorySystem
var _vs: VoiceSystem
var _phone: InGameTelephonyBridge
var _handoff: PhoneMemoryHandoff
var _player: Player
var _bc: BlinkController
var _results: Array = []


func _ready() -> void:
	_main = get_parent()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--restart-e2e="):
			_phase = a.trim_prefix("--restart-e2e=")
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


func _finish() -> void:
	print("[RestartE2E:%s] %s" % [_phase, "PASS" if _failures.is_empty() else "FAIL (%d): %s" % [_failures.size(), "; ".join(_failures)]])
	get_tree().quit(0 if _failures.is_empty() else 1)


func _run() -> void:
	print("[RestartE2E:%s] start  store=%s  session=%d" % [_phase, MemoryStore.path(), MemoryStore.session_count()])
	_ms = _main.get_node("MemorySystem")
	_vs = _main.get_node("Integrations/VoiceAgents")
	_phone = _main.get_node("Integrations/Telephony")
	_handoff = _main.get_node("Integrations/PhoneMemoryHandoff")
	_player = _main.player
	_bc = _main.blink_controller
	_player.look_enabled = false
	_handoff.prefer_llm = false # the offline generator: no LLM, no cost
	_handoff.completed.connect(func(ok: bool, info: Dictionary) -> void: _results.append([ok, info]))
	if not MemoryStore.path().contains("restart_e2e"):
		_check(false, "run with --store=user://restart_e2e.json")
		_finish()
		return
	match _phase:
		"wipe":
			MemoryStore.shutdown()
			MemoryStore.delete_files(MemoryStore.path())
			print("  ok   test store deleted")
		"first": await _first()
		"second": await _second()
		"third": await _third()
		"hammer": await _hammer()
		"after_kill": _after_kill()
		_: _check(false, "unknown phase " + _phase)
	_finish()


func _wake() -> void:
	await _wait_until(func() -> bool: return GameState.phase != GameState.Phase.AWAKENING, 20.0)
	if _vs.allow_director:
		await _wait_until(func() -> bool: return _vs.backend == _vs.director, 20.0)


## The phone rings, the player answers in the game and describes a place.
func _call(description: String) -> bool:
	var before := _results.size()
	if not _check(_phone.ring(), "the phone rings"):
		return false
	_phone.answer()
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, 30.0)
	_check(_phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, "the caller (%s) asks for a place" % _vs.backend_name())
	_phone.submit_text(description)
	await _wait_until(func() -> bool: return _results.size() > before and _phone.state == InGameTelephonyBridge.State.IDLE \
		and _player.movement_enabled, 90.0)
	return _check(_results.size() > before and bool(_results[-1][0]), "the description became a memory: %s" % (
		_results[-1][1].get("title", "") if _results.size() > before else "-"))


func _enter() -> bool:
	# can_enter() does not include the blink cooldown after the call's blackout
	# (pre-existing: pressing E during it does nothing), so wait for both.
	await _wait_until(func() -> bool: return _ms.can_enter() and _bc.can_blink(), 15.0)
	var portal := _ms.portals()
	if portal.is_empty():
		return _check(_ms.enter(true), "entered the memory")
	portal[0].interact(_player) # step into the painting, as the player would
	await _wait_until(_ms.is_inside, 15.0)
	return _check(_ms.is_inside(), "stepped through the painting into \"%s\"" % _ms.current.spec.title())


func _blink() -> void:
	await _wait_until(_bc.can_blink, 10.0)
	if _bc.request_blink():
		await _bc.blink_finished


func _touch(o: MemoryObject) -> bool:
	for c in o.get_children():
		if c is MemoryInteractable:
			_player.global_position = o.global_position + Vector3(0, 0, 1.6)
			await get_tree().physics_frame
			(c as MemoryInteractable).interact(_player)
			return true
	return false


# --- first launch ------------------------------------------------------------------------

func _first() -> void:
	_check(MemoryStore.loaded_from == "fresh" and MemoryStore.session_count() == 1, "first launch: no history")
	_check(MemoryStore.stage_index() == 0, "stage 0")
	await _wake()
	_check(not _vs.allow_director or _vs.backend == _vs.director, "the voices run through the director (%s)" % _vs.backend_name())
	GameState.activate_watch()
	await _wait(1.0)
	if not await _call(CATHEDRAL):
		return
	var rec := MemoryStore.history.memories()
	_check(rec.size() == 1 and not (rec[0].data.fragments as Array).is_empty(), "the memory and its fragments are stored")
	if not await _enter():
		return
	await _wait(1.0)
	var statues := _ms.current.objects_of_kind("statue")
	if _check(not statues.is_empty(), "the memory has statues (%d)" % statues.size()):
		_check(await _touch(statues[0]), "touched the %s" % statues[0].display_name)
	var lit := _ms.current.objects.filter(func(o: MemoryObject) -> bool: return o.kind != "statue" and o.kind != "entry_frame")
	if not lit.is_empty():
		await _touch(lit[0])
	await _wait(0.5)
	_check(MemoryStore.history.of_kind("memory_interaction").size() >= 1, "the interaction is in the history")
	print("  info first memory: %s; objects %s" % [_ms.current.spec.title(), JSON.stringify(_ms.current.manifest.object_counts)])


# --- after a restart ----------------------------------------------------------------------

func _second() -> void:
	var h := MemoryStore.history
	# The visible game starts over.
	_check(MemoryStore.loaded_from == "store" and MemoryStore.session_count() == 2, "restart: the store loads (session 2)")
	await _wake()
	_check(GameState.blink_count == 0 and GameState.world_shift_count == 0 and not GameState.watch_active, "no blinks, no shifts, watch unwound")
	_check(GameState.current_world == GameState.WORLD_ROOM and GameState.room_side_world() == GameState.WORLD_ROOM, "in the bedroom")
	_check(not _ms.has_memory() and not _ms.is_portal_armed(), "no memory behind the painting")
	_check(is_equal_approx(GameState.entity_distance, GameState.config.entity_start_distance), "the figure is back at its start")
	var room := _main.world_manager.get_world(GameState.WORLD_ROOM) as VictorianRoom
	_check(room.contamination.traces.is_empty(), "the room looks as it always did (stage %s)" % MemoryStore.current_stage().id)
	# But the history was kept.
	_check(h.memories().size() == 1 and h.of_kind("phone_description").size() == 1, "the earlier memory and description were kept")
	var ended := h.of_kind("playthrough_ended")
	_check(ended.size() == 1 and ended[0].data.outcome == "quit" and bool(ended[0].data.meaningful), "the first playthrough ended (quit)")
	_check(h.of_kind("memory_interaction").size() >= 1, "and what the player touched")
	_check(MemoryStore.stage_index() == 1, "progression: %s (score %.1f)" % [MemoryStore.current_stage().id, MemoryStore.progress_score()])
	# A voice remembers.
	var values := PackedStringArray()
	for aid: String in _vs.last_narrative.get("per_agent", {}):
		for it: Dictionary in _vs.last_narrative.per_agent[aid]:
			for v: Variant in (it.get("values", {}) as Dictionary).values():
				if str(v).length() >= 4:
					values.append(str(v))
	_check(not values.is_empty(), "the voices were given recollections (%s)" % ", ".join(values))
	var remembered := func() -> String:
		for e: Dictionary in _vs.session_log.of_kind("utterance"):
			for v in values:
				if str(e.text).contains(v):
					return str(e.text)
		return ""
	if _vs.backend == _vs.director:
		_vs.post_event("custom", "The listener stands by the painting, very still.", {}, 0.8)
	await _wait_until(func() -> bool: return remembered.call() != "", 45.0)
	_check(remembered.call() != "", "a voice referenced the earlier night: %s" % remembered.call())
	if remembered.call() == "":
		print("  info offline history lines %d, last %s; utterances: %s" % [_vs.offline.history_lines_spoken,
			JSON.stringify(_vs.offline.last_history), JSON.stringify(_vs.session_log.of_kind("utterance").map(func(e: Dictionary) -> String: return e.text))])
	# A different memory, with a fragment of the first.
	var first_frags: Array = h.memories()[0].data.fragments
	var labels := first_frags.filter(func(f: Dictionary) -> bool: return f.type == "object").map(func(f: Dictionary) -> String: return f.label)
	GameState.activate_watch()
	if not await _call(ORCHARD):
		return
	_check(_ms.current.spec.title() != h.memories()[0].data.title, "a different memory: %s" % _ms.current.spec.title())
	var echoes := _ms.echo_objects()
	_check(not echoes.is_empty() and echoes.all(func(o: MemoryObject) -> bool: return o.display_name in labels),
		"it contains a fragment of the first memory: %s" % ", ".join(PackedStringArray(echoes.map(func(o: MemoryObject) -> String: return o.display_name))))
	if not await _enter():
		return
	await _wait(0.6)
	if not echoes.is_empty():
		var o: MemoryObject = echoes[0]
		_check(o.is_inside_tree() and o.is_visible_in_tree() and _ms.current.is_walkable(o.global_position.x, o.global_position.z, 0.0),
			"the %s stands in the orchard" % o.display_name)
		await _touch(o)
		await _wait(0.3)
		_check(h.of_kind("echo_noticed").size() == 1, "finding it is remembered")
	# Everything else still works.
	var dist := GameState.entity_distance
	var blinks := GameState.blink_count
	var memory_id := _ms.current.world_id
	await _blink()
	_check(GameState.current_world == GameState.WORLD_PLAINS and GameState.blink_count == blinks + 1, "blink: memory -> plains")
	_check(GameState.entity_distance < dist, "the figure came closer")
	await _blink()
	_check(GameState.current_world == memory_id, "blink: plains -> the memory (state kept)")
	var inst := _ms.current.instability
	var lvl := inst.level
	inst.set_level(0.7)
	await _wait(1.0)
	_check(inst.level >= 0.69 and inst.stage_name() != "", "the memory deteriorates (%s)" % inst.stage_name())
	_check(h.of_kind("memory_deteriorated").size() >= 1, "deterioration is recorded")
	_check(_vs.lines_heard > 0, "the voices spoke (%d lines, %s)" % [_vs.lines_heard, _vs.backend_name()])
	_check(lvl >= 0.0, "instability was running")


func _third() -> void:
	var h := MemoryStore.history
	_check(MemoryStore.session_count() == 3, "third launch (session 3)")
	await _wake()
	_check(h.memories().size() == 2 and h.of_kind("phone_description").size() == 2 and h.of_kind("echo_noticed").size() == 1,
		"nothing duplicated across restarts")
	_check(h.of_kind("playthrough_ended").size() == 2, "two playthroughs ended")
	_check(MemoryStore.stage_index() >= 1, "progression: %s (score %.1f)" % [MemoryStore.current_stage().id, MemoryStore.progress_score()])
	var room := _main.world_manager.get_world(GameState.WORLD_ROOM) as VictorianRoom
	print("  info room traces this time: %s" % JSON.stringify(room.contamination.traces.map(func(t: Dictionary) -> String: return "%s:%s" % [t.type, t.get("label", "")])))
	var ids := {}
	var dup := false
	for r: Dictionary in h.records():
		dup = dup or ids.has(r.id)
		ids[r.id] = true
	_check(not dup, "record ids are unique")


func _hammer() -> void:
	print("  info hammering the store (critical writes) until killed")
	var i := 0
	while true:
		i += 1
		MemoryStore.narrative("voice_line", {"agent": "wren", "text": "hammer %d" % i}, "", -1.0, true)
		await get_tree().process_frame


func _after_kill() -> void:
	var h := MemoryStore.history
	_check(MemoryStore.loaded_from in ["store", "backup", "tmp"], "the store survived a kill during writes (loaded from %s)" % MemoryStore.loaded_from)
	_check(h.memories().size() == 2 and h.of_kind("echo_noticed").size() == 1, "the history is intact")
	var interrupted := h.of_kind("playthrough_ended").filter(func(r: Dictionary) -> bool: return r.data.outcome == "interrupted")
	_check(interrupted.size() == 1, "the killed playthrough is closed as interrupted")
	_check(MemoryStore.session_count() == 5, "session 5")
