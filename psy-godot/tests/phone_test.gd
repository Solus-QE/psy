extends Node
## Milestone 3B: the telephone, end to end.
##   godot --headless --path . -- --phone-test
##       offline: no real telephone, so the in-game (mock) call is used. Ring,
##       answer, type a description, blackout, memory, painting armed; plus
##       let-it-ring and hang-up paths, and number validation.
##   godot --headless --path . -- --phone-test --voice-url=http://127.0.0.1:8796
##       against `voice_director.py --mock --phone sim` (PHONE_SIM_TIME_SCALE=0.1):
##       the real-telephone path through the director's ConversationRelay
##       simulator. Consent screen, confirmation, call states, the "spoken"
##       description, exactly-once memory, failures (dropped line, no answer),
##       cancel while ringing, "answer here instead".
## Add --memory-llm to send descriptions through the LLM memory proxy.
## Exits 0 on success, 1 on failure.

const ANSWER := "A lighthouse on black rocks at night. Fog rolls in off the sea, the lamp turns without any light, and gulls circle the tower but never land."
const SPOKEN_ANSWER := "A railway platform in the rain with a bench and a sign that says LAST RAIN."
const NUMBER := "+1 555 010 0777"

var _main: Node
var _vs: VoiceSystem
var _phone: InGameTelephonyBridge
var _handoff: PhoneMemoryHandoff
var _ms: MemorySystem
var _player: Player
var _failures: PackedStringArray = []
var _director_mode: bool = false
var _memory_results: Array = []
var _states: PackedStringArray = []


func _ready() -> void:
	_main = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--voice-url="):
			_director_mode = true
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


func _idle_and_free() -> bool:
	return _phone.state == InGameTelephonyBridge.State.IDLE and _player.movement_enabled


func _run() -> void:
	print("[PhoneTest] start (%s)" % ("director + simulated telephone" if _director_mode else "offline, mock call"))
	_vs = _main.get_node("Integrations/VoiceAgents")
	_phone = _main.get_node("Integrations/Telephony")
	_handoff = _main.get_node("Integrations/PhoneMemoryHandoff")
	_ms = _main.get_node("MemorySystem")
	_player = _main.player
	_player.look_enabled = false
	_handoff.prefer_llm = "--memory-llm" in OS.get_cmdline_user_args()
	_handoff.completed.connect(func(ok: bool, info: Dictionary) -> void: _memory_results.append([ok, info]))
	_phone.remote_state.connect(func(st: String, _d: String) -> void: _states.append(st))
	await _wait_until(func() -> bool: return GameState.phase != GameState.Phase.AWAKENING, 15.0)
	await _wait(0.5)

	_number_validation()
	if _director_mode:
		await _director_tests()
	else:
		await _offline_tests()

	print("[PhoneTest] %s" % ("PASS" if _failures.is_empty() else "FAIL (%d): %s" % [_failures.size(), "; ".join(_failures)]))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _number_validation() -> void:
	print("[PhoneTest] number validation (client side; the director checks again)")
	_check(RemotePhoneLine.is_valid_number("+1 (555) 010-0777"), "a formatted E.164 number is accepted")
	_check(RemotePhoneLine.normalize_number("0044 20 7946 0000") == "+442079460000", "00 prefix becomes +")
	for bad in ["5550100777", "+0123456789", "+1555", "call me", ""]:
		_check(not RemotePhoneLine.is_valid_number(bad), "rejected: '%s'" % bad)


# --- Offline: the in-game (mock) call ----------------------------------------------------

func _offline_tests() -> void:
	_check(_vs.backend == _vs.offline, "offline voices (no director)")
	var caps: Dictionary = await _vs.backend.phone_capabilities()
	_check(not bool(caps.get("ready", true)), "no real telephone without the director")
	var req: Dictionary = await _vs.backend.phone_request("+15550100777")
	_check(not bool(req.get("ok", true)), "the offline backend cannot place calls")

	await _opening_call()

	print("[PhoneTest] let it ring")
	_check(_phone.ring(), "the phone rings")
	await _wait(0.3)
	_phone.ignore()
	_check(_phone.state == InGameTelephonyBridge.State.IDLE, "letting it ring ends the call")

	print("[PhoneTest] hang up mid-call: nothing is generated")
	var before := _memory_results.size()
	_check(_phone.ring(), "the phone rings again")
	_phone.answer()
	_check(_phone.ui.mode != PhoneCallUI.Mode.CONSENT, "no consent screen when real calls are unavailable")
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, 30.0)
	_phone.hang_up()
	await _wait_until(_idle_and_free, 10.0)
	_check(_idle_and_free(), "hanging up frees the player")
	await _wait(1.0)
	_check(_memory_results.size() == before and not _ms.has_memory(), "no memory from an unanswered call")

	print("[PhoneTest] full mock call -> blackout -> memory behind the painting")
	await _mock_call_to_memory()


func _opening_call() -> void:
	print("[PhoneTest] opening call and first visit through the painting")
	_check(_phone.dial_from_room(), "the handset works before winding the watch")
	_check(_phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER and _phone.ui.input.editable,
		"the first call accepts a description immediately")
	_phone.hang_up()
	_check(_idle_and_free() and not _ms.has_memory(), "hanging up the opening call returns control")

	var blinks: BlinkController = _main.blink_controller
	var saved_test_mode := _vs.test_mode
	_vs.test_mode = ""
	GameState.activate_watch()
	blinks.request_blink()
	await blinks.blink_finished
	await _wait(1.0)
	_check(GameState.current_world == GameState.WORLD_PLAINS and not _phone.is_busy(),
		"the bedroom telephone stays quiet in the prairie")
	blinks.request_blink()
	await blinks.blink_finished
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.RINGING, 3.0)
	_vs.test_mode = saved_test_mode
	_check(GameState.current_world == GameState.WORLD_ROOM and _phone.state == InGameTelephonyBridge.State.RINGING,
		"the telephone rings on the first return to the bedroom")
	_phone.answer()

	var prefer_llm := _handoff.prefer_llm
	_handoff.prefer_llm = false
	_phone.submit_text('A rain-soaked train platform at midnight with a red bench and a sign that reads "LAST TRAIN".')
	_handoff.prefer_llm = prefer_llm
	_check(_idle_and_free() and _phone.ui.mode == PhoneCallUI.Mode.HIDDEN,
		"submitting the first description immediately frees the player")
	await _wait_until(_ms.has_memory, 8.0)
	if not _check(_ms.has_memory() and _ms.is_portal_armed(), "the first description arms the painting"):
		return
	var world := _ms.current
	_check(world.opening_memory and _ms.current_authored.is_empty(), "the first memory has room to speak for itself")
	var spawn := world.spawn_transform
	var found_detail := world.objects_of_kind("bench").any(func(bench: MemoryObject) -> bool:
		var offset := bench.position - spawn.origin
		return offset.length() < 7.0 and offset.dot(-spawn.basis.z) > 0.0)
	_check(found_detail, "a prompt detail is visible from near the entrance")
	_check(_ms.enter(true), "the opening memory is enterable through the painting")
	_check(not _main.hud._memory_badge.visible, "the first visit begins without the objective badge")
	var frame := world.entry_frame.get_node("Interactable") as MemoryInteractable
	_check(frame.get_prompt() == "Return through the painting", "the entry painting offers a way back")
	frame.interact(_player)
	await _wait_until(func() -> bool: return GameState.current_world == GameState.WORLD_ROOM \
		and not blinks.busy and not _ms.has_memory(), 10.0)
	_check(GameState.current_world == GameState.WORLD_ROOM and not _ms.has_memory(),
		"the painting returns the player to the bedroom")


func _mock_call_to_memory() -> void:
	var room := GameState.current_world
	var blackouts := _phone.blackout_count
	var before := _memory_results.size()
	_check(_phone.ring(), "the phone rings")
	_phone.answer()
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, 30.0)
	_check(_phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, "the caller asks and waits (in-game call)")
	_phone.submit_text(ANSWER)
	await _wait_until(func() -> bool: return _main.blink_overlay.closure > 0.9, 30.0)
	_check(_main.blink_overlay.closure > 0.9, "the eyes close after the call (blackout)")
	var lucid: LucidImagineOverlay = _main.lucid_overlay
	var imagine_key := InputEventKey.new()
	imagine_key.keycode = KEY_G
	imagine_key.pressed = true
	if not _handoff.prefer_llm:
		_check(_main.imagine_unlocked(), "the first memory unlocks Studio during the blackout")
		get_viewport().push_input(imagine_key)
		_check(not lucid.is_open(), "G waits for the phone blackout to release the controls")
		lucid.close()
	await _wait_until(func() -> bool: return _memory_results.size() > before and _idle_and_free(), 60.0)
	_check(_memory_results.size() == before + 1 and bool(_memory_results[-1][0]), "the description became a memory")
	_check(_phone.blackout_count == blackouts + 1, "one blackout")
	_check(_main.blink_overlay.closure < 0.05, "the eyes open again")
	_check(GameState.current_world == room, "still in the same world (no blink was resolved)")
	_check(_ms.has_memory() and _ms.is_portal_armed() and not _ms.is_inside(),
		"the memory waits behind the painting (not entered)")
	get_viewport().push_input(imagine_key)
	_check(lucid.is_open(), "G opens Studio after the blackout")
	lucid.close()
	_check(_player.movement_enabled, "closing Studio leaves the player free")


# --- Director + simulated telephone ------------------------------------------------------

func _director_tests() -> void:
	await _wait_until(func() -> bool: return _vs.backend == _vs.director, 30.0)
	if not _check(_vs.backend == _vs.director, "connected to the voice director"):
		return
	await _phone.refresh_remote_caps()
	_check(bool(_phone.remote_caps.get("ready", false)), "the director offers real telephone calls (%s)" % _phone.remote_caps.get("reason", ""))
	if not _check(bool(_phone.remote_caps.get("simulated", false)), "it is the simulator (no real call is placed)"):
		return
	_check(not JSON.stringify(_phone.remote_caps).contains("TWILIO"), "no credentials in what the game receives")

	print("[PhoneTest] consent screen: decline")
	_check(_phone.dial_from_room(), "the first bedroom call offers the real phone")
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.CONSENT, 10.0)
	_check(_phone.ui.mode == PhoneCallUI.Mode.CONSENT, "answering opens the consent screen")
	_check(_phone.ui.number_input.text == "", "the number field starts empty (nothing remembered)")
	_check(not _player.movement_enabled, "the player is held while deciding")
	_phone.decline_real_call()
	await _wait_until(_idle_and_free, 5.0)
	_check(_idle_and_free(), "Not now: no call, the player is free")

	_check(_phone.dial_from_room(), "the first call can be picked up again")
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.CONSENT, 10.0)
	_phone.answer_here()
	_check(_phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER and _phone.ui.input.editable,
		"Answer here offers the brief typed opening")
	_phone.hang_up()

	print("[PhoneTest] consent: invalid number, then the real-phone call -> memory")
	await _ring_to_consent(true)
	_phone.ui.number_input.text = "12345"
	await _phone._on_consent_number("12345")
	_check(_phone.state == InGameTelephonyBridge.State.CONSENT and _phone._pending_request.is_empty(),
		"an invalid number is refused before anything is dialled")
	_states.clear()
	var room := GameState.current_world
	var blackouts := _phone.blackout_count
	var before := _memory_results.size()
	var delivered := []
	_phone.delivered.connect(func(t: String, ref: String) -> void: delivered.append([t, ref]))
	var r: Dictionary = await _phone.consent_and_call(NUMBER)
	_check(bool(r.get("ok", false)), "confirmed: the call is placed (%s)" % r.get("error", ""))
	_check(_phone.state == InGameTelephonyBridge.State.REMOTE and _phone.ui.mode == PhoneCallUI.Mode.REMOTE,
		"the call panel follows the real phone")
	_check(str(r.get("masked_number", "")).contains("•") and not JSON.stringify(r).contains("5550100777"),
		"only a masked number comes back")
	await _wait_until(func() -> bool: return _phone.remote.state == "listening", 30.0)
	_check(_phone.remote.state == "listening", "the caller spoke and is listening")
	_phone._sim_say(SPOKEN_ANSWER)
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.REVIEW, 30.0)
	if not _check(_phone.ui.mode == PhoneCallUI.Mode.REVIEW, "the real call offers a transcript review"):
		return
	_check(_phone.ui.transcript_edit.text.contains("LAST RAIN") and delivered.is_empty() and not _ms.has_memory(),
		"the unconfirmed transcript does not start a memory")
	_phone.ui.transcript_edit.text = _phone.ui.transcript_edit.text.replace("LAST RAIN", "LAST TRAIN")
	_phone.ui._use_transcript.pressed.emit()
	await _wait_until(func() -> bool: return delivered.size() > 0, 30.0)
	_check(delivered.size() == 1 and str(delivered[0][0]).contains("LAST TRAIN"), "the corrected description reached the game")
	_check(_idle_and_free() and _phone.ui.mode == PhoneCallUI.Mode.HIDDEN,
		"finishing the first real call restores control while the painting forms")
	for st in ["dialing", "ringing", "answered", "speaking", "listening", "completed"]:
		_check(st in _states, "call state seen: %s" % st)
	await _wait_until(func() -> bool: return _memory_results.size() > before and _idle_and_free(), 60.0)
	_check(_memory_results.size() == before + 1 and bool(_memory_results[-1][0]),
		"it became a validated memory (%s)" % str(_memory_results[-1][1].get("error", "")) if _memory_results.size() > before else "it became a memory")
	_check(_phone.blackout_count == blackouts and _ms.current != null and _ms.current.opening_memory,
		"the first speech-driven memory uses the quiet arrival")
	if not _handoff.prefer_llm and _ms.current:
		_check(JSON.stringify(_ms.current.spec.data.get("prefabs", [])).contains("LAST TRAIN"),
			"offline generation preserves spoken sign text without quotation marks")
	_check(GameState.current_world == room and _ms.is_portal_armed() and not _ms.is_inside(),
		"back in the bedroom; the memory waits behind the painting")
	var consumed: Array = MemoryStore.recall("voice/system", InGameTelephonyBridge.CONSUMED_KEY, [])
	_check(delivered.size() == 1 and str(delivered[0][1]) in consumed, "the result is recorded as consumed")
	_check(not _phone._deliver(ANSWER, str(delivered[0][1]) if delivered.size() > 0 else "x", true),
		"a duplicate of the same result is ignored")
	var snap: Dictionary = await _vs.director.phone_status(_phone.remote.phone_call_id)
	_check(bool(snap.get("delivered", false)), "the director knows the result was taken (ack)")
	await _wait(1.0)
	_check(_memory_results.size() == before + 1, "exactly one memory")

	print("[PhoneTest] discard a completed call at review")
	before = _memory_results.size()
	await _ring_to_consent()
	r = await _phone.consent_and_call(NUMBER)
	_check(bool(r.get("ok", false)), "call placed for discard check")
	await _wait_until(func() -> bool: return _phone.remote.state == "listening", 30.0)
	_phone._sim_say(SPOKEN_ANSWER)
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.REVIEW, 30.0)
	_check(_phone.state == InGameTelephonyBridge.State.REVIEW, "the later call also offers review")
	_phone.hang_up()
	_check(_idle_and_free() and _memory_results.size() == before and delivered.size() == 1,
		"discard releases the player without generating a memory")

	print("[PhoneTest] a dropped line: no memory, no crash, the player can leave")
	_phone.sim_scenario = "drop_mid_call"
	before = _memory_results.size()
	await _ring_to_consent()
	r = await _phone.consent_and_call(NUMBER)
	_check(bool(r.get("ok", false)), "call placed")
	await _wait_until(func() -> bool: return not _phone.remote.is_active(), 30.0)
	_check(_phone.remote.state == "failed", "the call ended as failed (%s)" % _phone.remote.detail)
	_check(_phone.state == InGameTelephonyBridge.State.REMOTE and _phone.ui._alt.visible,
		"the panel offers to answer here instead")
	_phone.hang_up() # "Close"
	await _wait_until(_idle_and_free, 5.0)
	_check(_idle_and_free(), "Close frees the player")
	_check(_memory_results.size() == before, "no memory from a dropped line")

	print("[PhoneTest] no answer -> answer here instead (the mock call)")
	_phone.sim_scenario = "no_answer"
	await _ring_to_consent()
	r = await _phone.consent_and_call(NUMBER)
	await _wait_until(func() -> bool: return not _phone.remote.is_active(), 30.0)
	_check(_phone.remote.state == "no_answer", "nobody answered")
	_phone.answer_here()
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, 30.0)
	_check(_phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, "the call continues in the game")
	_phone.hang_up()
	await _wait_until(_idle_and_free, 10.0)
	_check(_idle_and_free(), "hung up")

	print("[PhoneTest] cancel while the phone is ringing")
	_phone.sim_scenario = "ok"
	await _ring_to_consent()
	r = await _phone.consent_and_call(NUMBER)
	await _wait_until(func() -> bool: return _phone.remote.state == "ringing", 20.0)
	_check(_phone.remote.state == "ringing", "the player's phone is ringing")
	_phone.hang_up() # "Cancel call"
	await _wait_until(_idle_and_free, 10.0)
	_check(_phone.remote.state == "canceled" and _idle_and_free(), "canceled; the player is free")


func _ring_to_consent(opening: bool = false) -> void:
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.IDLE, 10.0)
	_phone.ring(&"", opening)
	await _wait(0.3)
	_phone.answer()
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.CONSENT, 10.0)
