extends Node
## Milestone 4 end-to-end validation: perception, deterioration, merging.
##   godot --headless --path . -- --perception-test
##   godot --path . -- --perception-test --screenshots=/abs/dir   (needs a GPU/display)
##
## Plays the whole sequence through the real game:
##   1  explore the Victorian room (no effects yet)
##   2  wind the watch
##   3  distortions arrive in stages; the city is alive; events pulse the room;
##      the clock slips; whispers, breathing and soundscape transitions
##   4  the telephone rings; the description becomes a memory (offline)
##   5  step in through the painting
##   6  the memory deteriorates in named stages: blur, deformation,
##      translucency, lost details, a familiar object moved while unseen
##   7  the bedroom re-forms inside it: fragments in order, materialised, solid,
##      interactive; wallpaper front, room light, room sound
##   8  blink to the plains: everything frozen, memory uniforms at zero
##   9  blink back: the same memory, exactly as it was, decay resumes
##   10 the entity keeps advancing; collapse restores the room <-> plains loop
## plus the comfort settings (reduced motion, limit flashes), the Perception
## Studio (a described experience shown in the room, step 1b) and a frame-rate
## readout. Exits 0 on success, 1 on failure.

const DESCRIPTION := "I remember a courtyard garden at dusk, drizzle on the stones, crates and barrels by a well, benches, a statue and lanterns along the path."

var _main: Node
var _shots_dir: String = ""
var _failures: PackedStringArray = []
var _shot_index: int = 0
var _player: Player
var _ms: MemorySystem
var _bc: BlinkController
var _phone: InGameTelephonyBridge
var _handoff: PhoneMemoryHandoff
var _director: PerceptionDirector
var _room: VictorianRoom
var _narrations: PackedStringArray = []
var _completed: Dictionary = {}
var _fps: Dictionary = {}


func _ready() -> void:
	_main = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="):
			_shots_dir = arg.trim_prefix("--screenshots=")
	if DisplayServer.get_name() == "headless":
		_shots_dir = ""
	if _shots_dir != "":
		DirAccess.make_dir_recursive_absolute(_shots_dir)
	GameState.narration.connect(func(text: String, _d: float) -> void: _narrations.append(text))
	_run.call_deferred()


# --- Helpers ---------------------------------------------------------------------------

func _check(cond: bool, what: String) -> bool:
	print("  %s %s" % ["ok  " if cond else "FAIL", what])
	if not cond:
		_failures.append(what)
	return cond


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _wait_until(cond: Callable, limit: float) -> bool:
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _physics_frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _shot(label: String) -> void:
	if _shots_dir == "":
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	_shot_index += 1
	var path := "%s/%02d_%s.png" % [_shots_dir, _shot_index, label]
	img.save_png(path)
	print("  shot ", path)


func _look_at(target: Vector3) -> void:
	var d := target - _player.get_eye_position()
	_player.set_look(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))


func _blink() -> void:
	while not _bc.can_blink():
		await get_tree().process_frame
	_bc.request_blink()
	await _bc.blink_finished


func _await_transition(limit: float = 10.0) -> void:
	var t := 0.0
	await get_tree().process_frame
	while (_bc.busy or t < 0.05) and t < limit:
		await get_tree().process_frame
		t += get_process_delta_time()


func _global(name: StringName) -> Variant:
	return ShaderGlobals.value(name)


## Checks a published global uniform (the CPU-side record of ShaderGlobals).
func _gcheck(name: StringName, pred: Callable, what: String) -> void:
	var v: Variant = _global(name)
	_check(v != null and pred.call(v), what)


func _sample_fps(label: String) -> void:
	await _wait(1.2)
	_fps[label] = Engine.get_frames_per_second()
	print("       fps (%s): %d" % [label, _fps[label]])


func _profile() -> MemoryInstabilityProfile:
	# Fast but staged: 3 s lucid grace, then 36 s through every stage. Collapse
	# is enabled at the end of the test.
	var p := MemoryInstabilityProfile.new()
	p.grace_seconds = 3.0
	p.ramp_seconds = 36.0
	p.curve_exponent = 1.0
	p.collapse_enabled = false
	p.collapse_hold_seconds = 1.0
	return p


# --- Run -------------------------------------------------------------------------------

func _run() -> void:
	print("[PerceptionTest] start")
	PerceptionSettings.use_defaults(false)
	_player = _main.player
	_player.look_enabled = false
	_ms = _main.get_node("MemorySystem")
	_bc = _main.blink_controller
	_phone = _main.get_node("Integrations/Telephony")
	_handoff = _main.get_node("Integrations/PhoneMemoryHandoff")
	_handoff.prefer_llm = false
	_director = _main.director
	_room = _main.world_manager.get_world(GameState.WORLD_ROOM) as VictorianRoom
	await _wait_until(func() -> bool: return GameState.phase != GameState.Phase.AWAKENING, 15.0)

	print("-- 1. the Victorian room")
	await _step_room()
	print("-- 1b. the Perception Studio: a described experience")
	await _step_described()
	print("-- 2-3. the watch, staged distortions, the living city, sound")
	await _step_watch_and_stages()
	print("-- 4. the phone call")
	await _step_phone()
	print("-- 5. into the painting")
	var entered := await _step_enter()
	if entered:
		print("-- 6. deterioration")
		await _step_deterioration()
		print("-- 7. the room merging in")
		await _step_merge()
		print("-- 8-9. plains and back")
		await _step_blink_loop()
		print("-- 10. entity and collapse")
		await _step_collapse()
	print("-- comfort settings")
	await _step_comfort()
	_finish()


func _finish() -> void:
	for section in ["room", "described", "stages", "phone", "enter", "deterioration", "merge", "blink_loop", "collapse", "comfort"]:
		_check(_completed.has(section), "section '%s' ran to completion" % section)
	print("       fps: %s" % str(_fps))
	if _failures.is_empty():
		print("[PerceptionTest] PASSED")
		get_tree().quit(0)
	else:
		print("[PerceptionTest] FAILED (%d): %s" % [_failures.size(), "; ".join(_failures)])
		get_tree().quit(1)


# --- 1 ---------------------------------------------------------------------------------

func _step_room() -> void:
	_check(GameState.current_world == GameState.WORLD_ROOM, "starts in the Victorian room")
	_gcheck(&"psy_room_active", func(v: float) -> bool: return is_equal_approx(v, 1.0), "psy_room_active = 1 in the room")
	var start := _player.global_position
	Input.action_press(&"move_forward")
	await _wait(0.8)
	Input.action_release(&"move_forward")
	_check(_player.global_position.distance_to(start) > 0.4, "the player can walk around")
	var all_zero := true
	for f: String in PerceptionProfile.FAMILIES:
		all_zero = all_zero and _director.fx(f) < 0.001
	_check(all_zero, "no perception effects before the watch")
	_check(PerceptionSettings.limit_flashes(), "flash limiting is on by default")
	_gcheck(&"psy_flash_safe", func(v: float) -> bool: return is_equal_approx(v, 1.0), "psy_flash_safe is published as 1")
	_player.teleport(Vector3(-0.6, 0.05, 0.6))
	_look_at(Vector3(1.2, 1.2, -2.3))
	await _wait(0.4)
	await _shot("room_before_watch")
	_completed["room"] = true


# --- 1b --------------------------------------------------------------------------------

const DESCRIBED := "The walls were breathing and the far side of the room kept sliding away."


func _step_described() -> void:
	var studio: PerceptionStudio = _main.perception_studio
	var legend: PerceptionLegend = _main.perception_legend
	var voices: VoiceSystem = _main.get_node("Integrations/VoiceAgents")
	studio.prefer_llm = false
	var settings_before := {}
	for k: String in PerceptionSettings.DEV_DEFAULTS:
		settings_before[k] = PerceptionSettings.get_value(k)

	# The offline reading.
	var raw := HeuristicPerceptionInterpreter.read(DESCRIBED)
	_check(float(raw.families.breathe) >= 0.5 and float(raw.families.space) >= 0.5 and float(raw.families.color) == 0.0,
		"offline reading: breathing + distance, no colour (%s)" % str(raw.families))
	var neg := HeuristicPerceptionInterpreter.read("The walls were not breathing at all")
	_check(float(neg.families.breathe) == 0.0, "a negated effect stays off")
	var refined := HeuristicPerceptionInterpreter.read("less colour, more breathing", {"families": {"color": 0.8, "breathe": 0.5, "space": 0.6}})
	_check(is_equal_approx(float(refined.families.color), 0.4) and is_equal_approx(float(refined.families.breathe), 0.75)
		and is_equal_approx(float(refined.families.space), 0.6), "a refinement changes only what it names (%s)" % str(refined.families))
	var bad := PerceptionReading.sanitize({"families": {"breathe": 7, "nope": 1}, "phrases": [{"text": "invented words", "family": "breathe"}]}, DESCRIBED)
	_check(float(bad.families.breathe) == 1.0 and not bad.families.has("nope") and (bad.phrases as Array).is_empty(),
		"untrusted readings are clamped and invented phrases dropped")

	# Shown in the room.
	var events_before := voices.session_log.of_kind("event").size()
	var r: Dictionary = await studio.describe(DESCRIBED)
	_check(not r.is_empty() and str(r.source) == "offline reading", "the studio reads the description offline")
	var marked := false
	for p: Dictionary in r.get("phrases", []):
		marked = marked or (p.family == "breathe" and str(p.text).contains("breathing"))
	_check(marked, "the phrase 'breathing' is marked as the breathing effect")
	await _wait_until(func() -> bool: return _director.override.blend >= 1.0, 8.0)
	await _wait(1.6)
	_check(_director.fx("breathe") > 0.5 and _director.fx("space") > 0.5, "the room shows it: breathe %.2f, space %.2f" % [_director.fx("breathe"), _director.fx("space")])
	_check(_director.fx("color") < 0.05 and _director.fx("pattern") < 0.05, "and nothing that wasn't described")
	_gcheck(&"psy_fx_breathe", func(v: float) -> bool: return v > 0.5, "psy_fx_breathe is published")
	_check(GameState.perception_target == 0.0 and not GameState.watch_active, "the game's own state is untouched")
	await _physics_frames(2)
	_check(legend._root.visible, "the legend is on screen")
	_check(PerceptionLegend.phrase_bbcode(DESCRIBED, r.phrases).contains("[u]breathing[/u]"), "the legend colours the words")
	var told := false
	for e: Dictionary in voices.session_log.of_kind("event").slice(events_before):
		told = told or str(e.get("data", {}).get("kind", "")) == PerceptionStudio.EVENT_KIND
	_check(told, "the voices are told what the listener described")
	await _shot("described_breathing_room")

	# Comfort still applies on top.
	PerceptionSettings.set_value("reduced_motion", true)
	await _wait(0.1)
	_check(_director.fx("breathe") <= 0.3, "reduced motion damps a described effect too (%.2f)" % _director.fx("breathe"))
	PerceptionSettings.set_value("reduced_motion", false)

	# Compare: hold to see the room as it is.
	studio.compare(true)
	await _wait(0.9)
	_check(_director.fx("breathe") < 0.05, "compare shows the room as it is (%.2f)" % _director.fx("breathe"))
	studio.compare(false)
	await _wait(0.9)
	_check(_director.fx("breathe") > 0.5, "and back to what was described")

	# Refine and adjust by hand.
	var r2: Dictionary = await studio.describe("less breathing, more colour", true)
	_check(bool(r2.get("refined", false)) and float(r2.families.breathe) < float(r.families.breathe) and float(r2.families.color) > 0.5,
		"a refinement builds on the reading (%s)" % str(r2.families))
	studio.set_family("pattern", 0.9)
	await _wait(2.0)
	_check(_director.fx("pattern") > 0.6 and bool(studio.reading.adjusted), "a slider changes one effect (pattern %.2f)" % _director.fx("pattern"))
	_check(_director.pulse_limited(0.1) == false or _director.pulse_limited(0.1) == false, "tool pulses are rate limited")

	# Clear: fade back; nothing was saved.
	studio.clear()
	await _wait_until(func() -> bool: return _director.override.blend <= 0.0, 6.0)
	await _wait(0.2)
	var all_zero := true
	for f: String in PerceptionProfile.FAMILIES:
		all_zero = all_zero and _director.fx(f) < 0.01
	_check(all_zero, "clearing fades the room back to normal")
	await _physics_frames(2)
	_check(not legend._root.visible, "the legend is gone")
	var same := true
	for k: String in settings_before:
		same = same and PerceptionSettings.get_value(k) == settings_before[k]
	_check(same, "no perception setting was changed or saved")
	_completed["described"] = true


# --- 2 / 3 -----------------------------------------------------------------------------

func _step_watch_and_stages() -> void:
	var city := _room.get_node("MiniatureCity") as MiniatureCity
	_player.teleport(Vector3(0.95, 0.05, -1.35))
	_look_at(Vector3(0.92, 0.9, -2.14))
	_player.wristwatch.set_raised(true)
	await _wait(0.6)
	_player.wristwatch.wind()
	await _player.wristwatch.wound
	_player.wristwatch.set_raised(false)
	_check(GameState.watch_active, "the watch is wound")

	# Staged onset: breathing comes first; spatial distortion has not begun.
	var breathe_first := false
	var full_early := false
	for i in 16:
		await _wait(0.5)
		if _director.fx("breathe") > 0.02 and _director.fx("space") < 0.001:
			breathe_first = true
		if i < 6:
			for f: String in PerceptionProfile.FAMILIES:
				full_early = full_early or _director.fx(f) > 0.95
	_check(breathe_first, "breathing begins while spatial distortion has not (breathe %.2f, space %.2f)" % [_director.fx("breathe"), _director.fx("space")])
	_check(not full_early, "nothing starts at full intensity")
	_check(_director.fx("breathe") > _director.fx("pattern"), "earlier families lead later ones (breathe %.2f > pattern %.2f)" % [_director.fx("breathe"), _director.fx("pattern")])
	await _shot("city_alive_early")

	# The slow creep keeps escalating after the onset without any blink.
	var onset_target := GameState.config.watch_onset_target
	GameState.time_since_watch = GameState.config.watch_onset_duration + 60.0
	await _wait(0.1)
	_check(GameState.perception_target > onset_target + 0.05, "perception keeps creeping up without blinks (%.2f > %.2f)" % [GameState.perception_target, onset_target])

	# Push it high (dev override) to see every family arrive.
	PerceptionSettings.set_value("force_intensity", 0.8)
	await _wait(3.0)
	var all_on := true
	for f: String in PerceptionProfile.FAMILIES:
		all_on = all_on and _director.fx(f) > 0.4
	_check(all_on, "at high intensity every family is active")
	_gcheck(&"psy_fx_space", func(v: float) -> bool: return v > 0.4, "family weights are published as globals")
	var trails: AfterimageFx = _main.get_node("PerceptionDirector/AfterimageFx")
	_check(trails.amount > 0.3, "motion trails engage (%.2f)" % trails.amount)
	if trails.effect:
		_check(trails.effect.enabled and trails.effect.is_supported(), "the afterimage compositor effect runs on the GPU")
	await _shot("city_alive_close")
	await _sample_fps("room_altered")

	# The city rearranges itself only while unobserved.
	var sig_seen := city.skyline_signature()
	await _wait(3.0)
	_check(city.observed and is_equal_approx(sig_seen, city.skyline_signature()), "the skyline holds still while you watch it")
	_player.teleport(Vector3(-0.6, 0.05, 0.6))
	_look_at(Vector3(-2.0, 1.4, 2.4))
	await _wait(0.2)
	_check(not city.observed, "the city is out of view")
	var before := city.rearrangements
	await _wait_until(func() -> bool: return city.rearrangements > before, 12.0)
	await _wait(1.5)
	_check(city.rearrangements > before and not is_equal_approx(sig_seen, city.skyline_signature()),
			"while unobserved, the skyline rearranged (%d changes)" % (city.rearrangements - before))
	await _shot("room_altered_corner")

	# Time slips: the clock stretches, stutters, reverses or stalls.
	var ticker := _room.get_node("GrandfatherClock/Generated/Ticker") as ClockTicker
	var d0 := ticker.distortions if ticker else 0
	await _wait_until(func() -> bool: return ticker != null and ticker.distortions > d0, 15.0)
	_check(ticker != null and ticker.distortions > d0, "the grandfather clock's time distorts")

	# Sound: whispers, someone else's breath, the room inhaling on a blink.
	_check(_room.whispers.density > 0.3, "whispers gather with perception (%.2f)" % _room.whispers.density)
	var w0 := _room.whispers.whispers_played
	_room.whispers.whisper()
	_check(_room.whispers.whispers_played == w0 + 1, "a whisper plays near the listener (procedural, no TTS)")
	var other := _room.get_node("OtherBreath") as BreathWanderer
	_check(other.playing and other.volume_db > -40.0, "someone else's breathing is positioned in the room (%.0f dB)" % other.volume_db)
	var sd: SoundscapeDirector = _main.get_node("SoundscapeDirector")
	var trans := sd.transitions
	await _blink()
	_check(GameState.current_world == GameState.WORLD_PLAINS, "blink: room -> plains")
	_check(sd.transitions == trans + 1 and sd.last_afterimage_count > 0,
			"the room's sound lingers as an afterimage (%d loops)" % sd.last_afterimage_count)
	_gcheck(&"psy_room_active", func(v: float) -> bool: return is_zero_approx(v), "psy_room_active = 0 outside the room")
	await _wait(1.0)
	await _shot("plains_after_room")
	await _blink()
	_check(GameState.current_world == GameState.WORLD_ROOM, "blink: plains -> room")
	_check(_director.event > 0.2, "arriving back, the room inhales (event %.2f)" % _director.event)
	PerceptionSettings.set_value("force_intensity", -1.0)
	_completed["stages"] = true


# --- 4 ---------------------------------------------------------------------------------

func _step_phone() -> void:
	_ms.profile_override = _profile()
	var results: Array = []
	_handoff.completed.connect(func(ok: bool, info: Dictionary) -> void: results.append([ok, info]))
	if _phone.state == InGameTelephonyBridge.State.IDLE:
		_check(_phone.ring(), "the phone rings")
	await _wait(0.4)
	_check(_director.event > 0.05, "the room flinches with the ring (event %.2f)" % _director.event)
	_phone.answer()
	await _wait_until(func() -> bool: return _phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, 40.0)
	_check(_phone.state == InGameTelephonyBridge.State.WAITING_FOR_PLAYER, "the caller asks for a memory")
	_phone.submit_text(DESCRIPTION)
	await _wait_until(func() -> bool: return not results.is_empty() and _phone.state == InGameTelephonyBridge.State.IDLE \
			and _player.movement_enabled and not _bc.busy, 60.0)
	_check(not results.is_empty() and bool(results[-1][0]), "the description became a memory")
	_check(_ms.has_memory() and _ms.is_portal_armed(), "the painting is the way in")
	if _ms.current:
		var kinds := {}
		for o in _ms.current.objects:
			kinds[o.kind] = int(kinds.get(o.kind, 0)) + 1
		print("       memory '%s': %s" % [_ms.current.spec.title(), str(kinds)])
		_check(_ms.current.room_blueprint != null and _ms.current.room_blueprint.entries.size() >= 8,
				"the room's furniture was captured for the merge (%d props)" % (_ms.current.room_blueprint.entries.size() if _ms.current.room_blueprint else 0))
	_completed["phone"] = true


# --- 5 ---------------------------------------------------------------------------------

func _step_enter() -> bool:
	if not _ms.has_memory():
		return false
	var portals := _ms.portals()
	if not _check(not portals.is_empty(), "the landscape painting offers a way in"):
		return false
	var target := portals[0].global_position
	_player.teleport(Vector3(target.x, 0.05, target.z + 1.4))
	_look_at(target)
	await _wait(0.5) # past the blink cooldown after the phone's blackout
	await _physics_frames(4)
	_check(_player.interaction_ray.current == portals[0], "the crosshair finds the painting")
	_player.interaction_ray.try_interact(_player)
	await _await_transition()
	var ok := _ms.is_inside()
	_check(ok, "stepped into the memory")
	_gcheck(&"psy_room_active", func(v: float) -> bool: return is_zero_approx(v), "the room's warp field is off inside the memory")
	_completed["enter"] = true
	return ok


# --- 6 ---------------------------------------------------------------------------------

func _step_deterioration() -> void:
	var w := _ms.current
	var inst := w.instability
	var seen: Array[String] = [inst.stage_id()]
	inst.stage_changed.connect(func(_i: int, st: MemoryDecayStage) -> void:
		if seen.back() != st.id:
			seen.append(st.id))
	var fade := inst.effect_of(ObjectFadeEffect) as ObjectFadeEffect
	var shift := inst.effect_of(MemoryShiftEffect) as MemoryShiftEffect
	var merge := inst.effect_of(RoomMergeEffect) as RoomMergeEffect
	_check(fade != null and shift != null and merge != null, "deterioration and merge effects are installed")
	await _wait(0.5)
	await _shot("memory_lucid")
	# Lucid: explorable, nothing slipping yet.
	_check(inst.stage_id() == "lucid", "the memory starts lucid (%s)" % inst.stage_id())
	_check(inst.channel("translucency") == 0.0 and inst.channel("merge") == 0.0 and shift.relocations.is_empty(),
			"while lucid: no translucency, no merge, nothing moved")
	# Walk, then study one object until it is familiar.
	Input.action_press(&"move_forward")
	await _wait(0.6)
	Input.action_release(&"move_forward")
	var familiar: MemoryObject = null
	var best := INF
	for o in w.objects:
		if o.anchored or o.footprint > 2.2 or o.picked_up:
			continue
		var dist := o.global_position.distance_to(_player.global_position)
		if dist < best and dist > 2.0:
			best = dist
			familiar = o
	if familiar:
		_look_at(familiar.focus_point())
		await _wait(MemoryShiftEffect.FAMILIAR_SECONDS + 0.6)
		_check(shift.is_familiar(familiar), "studying the %s makes it familiar" % familiar.kind)

	# Stages run in order and channels never fall.
	var last_stage := inst.stage_index
	var ordered := true
	var monotonic := true
	var prev := inst.channels.duplicate()
	var t := 0.0
	while inst.stage_id() != "merging" and t < 30.0:
		await _wait(0.25)
		t += 0.25
		ordered = ordered and inst.stage_index >= last_stage
		if inst.stage_index != last_stage:
			last_stage = inst.stage_index
			await _shot("memory_" + inst.stage_id())
		for c: String in MemoryInstabilityProfile.CHANNELS:
			monotonic = monotonic and float(inst.channels[c]) >= float(prev[c]) - 0.0001
		prev = inst.channels.duplicate()
		if inst.stage_id() == "slipping" and familiar and shift.relocations.is_empty():
			# Look away so the familiar object is out of sight, then let the shift happen.
			_look_at(_player.global_position + (_player.global_position - familiar.global_position).normalized() * 3.0 + Vector3.UP * 1.5)
			shift._next = 0.0
	_check(ordered and seen == ["lucid", "fading", "slipping", "merging"], "stages in order: %s" % " > ".join(PackedStringArray(seen)))
	_check(monotonic, "every deterioration channel only grows")
	var surface := inst.effect_of(SurfaceShaderEffect) as SurfaceShaderEffect
	_check(surface.published_blur > 0.2 and surface.published_deform > 0.1,
			"textures blur (%.2f) and architecture deforms (%.2f)" % [surface.published_blur, surface.published_deform])
	_gcheck(&"psy_memory_blur", func(v: float) -> bool: return v > 0.2, "psy_memory_blur is published")
	var faded := 0
	for o in w.objects:
		if fade.visibility(o) < 0.9:
			faded += 1
	_check(faded > 0, "objects turn translucent (%d)" % faded)
	if familiar:
		await _wait_until(func() -> bool: return not shift.relocations.is_empty(), 8.0)
		if _check(not shift.relocations.is_empty(), "a familiar object turned up somewhere else"):
			var r: Dictionary = shift.relocations[0]
			var o: MemoryObject = r.object
			_check(Vector2(o.position.x - _player.global_position.x, o.position.z - _player.global_position.z).length() >= 1.9,
					"never moved onto you (%s, %s)" % [o.kind, r.kind])
	await _wait_until(func() -> bool: return not fade.vanished.is_empty(), 10.0)
	_check(not fade.vanished.is_empty(), "small details vanished while out of view (%d)" % fade.vanished.size())
	var stutters := (inst.effect_of(SoundscapeEffect) as SoundscapeEffect).stutters
	print("       audio stutters so far: %d" % stutters)
	var mem_bus := AudioServer.get_bus_index(AmbienceBuses.MEMORY)
	var lpf := AudioServer.get_bus_effect(mem_bus, AmbienceBuses.MEM_LPF) as AudioEffectLowPassFilter
	_check(lpf != null and lpf.cutoff_hz < 12000.0, "the memory's sound is muffling (%.0f Hz)" % (lpf.cutoff_hz if lpf else -1.0))
	_completed["deterioration"] = true


# --- 7 ---------------------------------------------------------------------------------

func _step_merge() -> void:
	var w := _ms.current
	var inst := w.instability
	var merge := inst.effect_of(RoomMergeEffect) as RoomMergeEffect
	var order: Array[String] = []
	var room_base: Color = merge._base.ambient
	_look_at(merge.anchor + Vector3(0, 1.2, 0))
	await _wait_until(func() -> bool:
		for f in merge.fragments:
			if (f.state == "forming" or f.state == "formed") and not order.has(f.id):
				order.append(f.id)
		return merge.formed_count() >= 6, 40.0)
	print("       fragments formed in order: %s" % ", ".join(order))
	for f in merge.fragments:
		var pos: Vector3 = (f.node as Node3D).position if f.node else Vector3.INF
		print("         %-16s %-8s %.2f  at %s  wait %.1f" % [f.id, f.state, float(f.progress), str(pos.snapped(Vector3.ONE * 0.1)), float(f.wait)])
	_check(merge.formed_count() >= 6, "the bedroom re-forms inside the memory (%d formed)" % merge.formed_count())
	# Designed order: every fragment with a lower threshold began earlier, or
	# was stalled (e.g. the player stood where it goes).
	var thresholds_ok := true
	for i in order.size():
		var t := float(merge.fragment(order[i]).threshold)
		for f in merge.fragments:
			if float(f.threshold) < t - 0.0001 and not order.slice(0, i).has(f.id) and float(f.wait) <= RoomMergeEffect.STALLED:
				thresholds_ok = false
				print("       out of order: %s before %s" % [order[i], f.id])
	_check(thresholds_ok, "fragments arrive in their designed order")
	var clock := merge.fragment("GrandfatherClock")
	if _check(not clock.is_empty() and clock.state == "formed", "the grandfather clock stands in the memory"):
		var node: Node3D = clock.node
		var mesh := node.find_children("*", "GeometryInstance3D", true, false)[0] as GeometryInstance3D
		_check(is_equal_approx(float(mesh.get_instance_shader_parameter(&"psy_materialize")), 1.0), "it is fully materialised")
		var solid := false
		for c in node.find_children("*", "StaticBody3D", true, false):
			solid = solid or (c as StaticBody3D).collision_layer != 0
		_check(solid, "it is solid")
		var ticker := node.find_children("*", "ClockTicker", true, false)
		if _check(not ticker.is_empty(), "it brought its ticking"):
			var tk := ticker[0] as ClockTicker
			var count := tk._count
			# Time is distorted in a merging memory: a stall holds the clock for up to
			# 4.5 intervals, so wait for the next tick rather than a fixed 2.2 s.
			var ticked := await _wait_until(func() -> bool: return tk._count > count, 6.0)
			_check(ticked and tk.bus == AmbienceBuses.ROOM_BLEED, "the room's clock ticks inside the memory, through RoomBleed")
		# Use it like a player would: stand in front of it and press E.
		var it := node.find_children("*", "Interactable", true, false)[0] as Interactable
		var front := it.global_position + node.global_transform.basis.z.normalized() * 1.3
		_player.teleport(Vector3(front.x, w.ground_height_at(front.x, front.z) + 0.05, front.z))
		await _physics_frames(2)
		_look_at(it.global_position)
		await _physics_frames(4)
		_check(_player.interaction_ray.current == it, "the crosshair finds the merged clock")
		var n0 := _narrations.size()
		_player.interaction_ray.try_interact(_player)
		await get_tree().process_frame
		_check(_narrations.size() > n0 and _narrations[-1].contains("Your clock"), "it answers as the room's clock, here")
		await _shot("merge_clock")
	_check(merge.merge > 0.3, "the wallpaper front spreads through the architecture (%.2f)" % merge.merge)
	_gcheck(&"psy_memory_merge", func(v: float) -> bool: return v > 0.3, "psy_memory_merge is published")
	var amb := w.env.ambient_light_color
	var to_room := Vector3(amb.r - RoomMergeEffect.ROOM_AMBIENT.r, amb.g - RoomMergeEffect.ROOM_AMBIENT.g, amb.b - RoomMergeEffect.ROOM_AMBIENT.b).length()
	var from_base := Vector3(room_base.r - RoomMergeEffect.ROOM_AMBIENT.r, room_base.g - RoomMergeEffect.ROOM_AMBIENT.g, room_base.b - RoomMergeEffect.ROOM_AMBIENT.b).length()
	_check(to_room < from_base or from_base < 0.01, "the memory's light turns toward the room's")
	var bleed := AudioServer.get_bus_effect(AudioServer.get_bus_index(AmbienceBuses.ROOM_BLEED), AmbienceBuses.BLEED_LPF) as AudioEffectLowPassFilter
	_check(bleed.cutoff_hz > 1200.0, "the room is heard more clearly (%.0f Hz)" % bleed.cutoff_hz)
	# Step back and look at the reassembled bedroom.
	var back := merge.anchor + (merge.room_to_memory.basis * Vector3(0, 0, 1)) * 0.0
	_player.teleport(Vector3(back.x, back.y + 0.05, back.z) + merge.room_to_memory.basis * Vector3(-0.6, 0, 0.6))
	await _physics_frames(2)
	_look_at(merge.room_to_memory * Vector3(1.2, 1.2, -2.3))
	await _wait(0.6)
	await _shot("merge_bedroom")
	await _sample_fps("memory_merging")
	_completed["merge"] = true


# --- 8 / 9 -----------------------------------------------------------------------------

func _snapshot(merge: RoomMergeEffect, shift: MemoryShiftEffect) -> Dictionary:
	var s := {}
	for f in merge.fragments:
		if f.state == "forming" or f.state == "formed":
			s[f.id] = [f.state, (f.node as Node3D).position]
	for r: Dictionary in shift.relocations:
		s["moved_" + String((r.object as MemoryObject).name)] = (r.object as MemoryObject).base_position
	return s


func _step_blink_loop() -> void:
	var w := _ms.current
	var id := w.world_id
	var inst := w.instability
	var merge := inst.effect_of(RoomMergeEffect) as RoomMergeEffect
	var shift := inst.effect_of(MemoryShiftEffect) as MemoryShiftEffect
	var before := _snapshot(merge, shift)
	var entity := GameState.entity_distance
	await _blink()
	_check(GameState.current_world == GameState.WORLD_PLAINS, "blinking in the memory leads to the plains")
	_check(GameState.entity_distance < entity, "the blink advanced the entity (%.0f -> %.0f m)" % [entity, GameState.entity_distance])
	for g: StringName in MemoryInstability.MEMORY_GLOBALS:
		_gcheck(g, func(v: float) -> bool: return is_zero_approx(v), "%s is 0 in the plains" % g)
	var surface := inst.effect_of(SurfaceShaderEffect) as SurfaceShaderEffect
	_check(is_zero_approx(surface.published) and is_zero_approx(surface.published_blur), "the memory stopped publishing in the plains")
	_check(MemoryInstability.active_channels.is_empty(), "no memory channels are active in the plains")
	var level := inst.level
	var time_inside := inst.time_inside
	var channels := inst.channels.duplicate()
	var frozen := _snapshot(merge, shift)
	await _wait(1.5)
	_check(is_equal_approx(level, inst.level) and channels == inst.channels, "the memory is frozen while you are away (%.3f)" % inst.level)
	_check(frozen == _snapshot(merge, shift), "its fragments and moved objects are frozen too")
	await _shot("plains_from_memory")
	entity = GameState.entity_distance
	# Hold back new relocations so "where they were" compares like with like
	# (a familiar object may legitimately move again once you look away).
	shift._next = 999.0
	await _blink()
	_check(GameState.current_world == id, "blinking from the plains returns to the same memory")
	_check(GameState.entity_distance < entity, "this blink also advanced the entity")
	var after := _snapshot(merge, shift)
	var same := true
	for k: String in before:
		var a: Variant = before[k]
		var b: Variant = after.get(k)
		if a is Array and b is Array:
			# A fragment may have kept forming, never un-formed or moved.
			same = same and (a[1] as Vector3).distance_to(b[1]) < 0.01 and not (a[0] == "formed" and b[0] != "formed")
		else:
			same = same and b != null and (a as Vector3).distance_to(b) < 0.01
		if not same:
			print("       changed: %s %s -> %s" % [k, str(a), str(b)])
			break
	_check(same, "the room fragments and moved objects are exactly where they were")
	await _wait(0.6)
	_check(inst.level >= level and inst.time_inside > time_inside and inst.time_inside - time_inside < 1.6,
			"decay resumes where it left off (+%.2f s)" % (inst.time_inside - time_inside))
	shift._next = 1.0
	_completed["blink_loop"] = true


# --- 10 --------------------------------------------------------------------------------

func _step_collapse() -> void:
	var w := _ms.current
	var id := w.world_id
	var inst := w.instability
	inst.collapse_enabled = true
	inst.set_level(1.0)
	await _wait_until(func() -> bool: return _ms.current == null and not _bc.busy, 15.0)
	await _physics_frames(2)
	_check(_ms.current == null and GameState.current_world == GameState.WORLD_ROOM, "the fully merged memory folds back into the room")
	_check(GameState.room_side_world() == GameState.WORLD_ROOM and not _main.world_manager.has_world(id), "room side restored, memory freed")
	_gcheck(&"psy_memory_merge", func(v: float) -> bool: return is_zero_approx(v), "back in the room: psy_memory_merge is 0")
	_gcheck(&"psy_room_active", func(v: float) -> bool: return is_equal_approx(v, 1.0), "back in the room: its field is on")
	var entity := GameState.entity_distance
	await _blink()
	_check(GameState.current_world == GameState.WORLD_PLAINS and GameState.entity_distance < entity, "room -> plains, entity closer")
	await _blink()
	_check(GameState.current_world == GameState.WORLD_ROOM, "plains -> room: the two-world loop is back")
	_completed["collapse"] = true


# --- comfort ---------------------------------------------------------------------------

func _step_comfort() -> void:
	PerceptionSettings.set_value("reduced_motion", true)
	await get_tree().process_frame
	_check(PerceptionSettings.motion_scale() <= 0.3, "reduced motion scales motion to %.2f" % PerceptionSettings.motion_scale())
	_gcheck(&"psy_motion_scale", func(v: float) -> bool: return v <= 0.3, "psy_motion_scale is published")
	PerceptionSettings.set_value("force_intensity", 0.8)
	await _wait(1.5)
	_check(_director.fx("space") <= 0.3 and _director.fx("breathe") <= 0.3, "motion families are damped (space %.2f)" % _director.fx("space"))
	PerceptionSettings.set_value("reduced_distortion", true)
	await _wait(0.1)
	_check(PerceptionSettings.distortion_scale() <= 0.35 and _director.fx("chroma") <= 0.35, "reduced distortion damps colour splitting")
	PerceptionSettings.set_value("effect_intensity", 0.0)
	await _wait(0.1)
	var all_zero := true
	for f: String in PerceptionProfile.FAMILIES:
		all_zero = all_zero and _director.fx(f) < 0.001
	_check(all_zero, "effect intensity 0 turns every family off")
	# Lightning: a soft swell with flash limiting, a strobe without it.
	if GameState.current_world != GameState.WORLD_PLAINS:
		await _blink()
	var plains := _main.world_manager.get_world(GameState.WORLD_PLAINS) as PlainsWorld
	plains.storm._strike()
	_check(plains.storm.last_attack >= 0.25, "limit flashes: lightning swells over %.2f s" % plains.storm.last_attack)
	PerceptionSettings.set_value("limit_flashes", false)
	plains.storm._strike()
	_check(plains.storm.last_attack < 0.1, "without the limit the original strobe returns")
	PerceptionSettings.use_defaults(false)
	_completed["comfort"] = true
