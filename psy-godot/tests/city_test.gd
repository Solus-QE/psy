extends Node
## Milestone 8: the Imagined City. The desk city swallows you; its districts are
## your past memories; you control it only by watching it.
##   godot --headless --path . -- --city-test
##   godot --path . -- --city-test --screenshots=/abs/dir     (needs a GPU/display)
## Uses its own history store (user://city_test.json). Exits 0 on success, 1 on failure.

const STORE := "user://city_test.json"
const PLACES := [
	"A rain-lashed diner at 2 AM, a long counter, red booths and a buzzing neon sign.",
	"A small stone chapel with candles, wooden pews and a statue by the altar.",
	"A dusty attic with a rocking chair, old trunks and a round window.",
	"A quiet wooden pier over black water at dusk, lanterns and a moored rowboat.",
	"An empty tiled subway platform at midnight, turnstiles and flickering lamps.",
]

var _main: Node
var _failures: PackedStringArray = []
var _completed: Dictionary = {}
var _player: Player
var _bc: BlinkController
var _seq: CityEngulfSequence
var _shots_dir: String = ""
var _shot_index: int = 0
var _records: Array[String] = []


func _ready() -> void:
	_main = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="):
			_shots_dir = arg.trim_prefix("--screenshots=")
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
	await get_tree().create_timer(seconds).timeout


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
	var img := get_viewport().get_texture().get_image()
	_shot_index += 1
	img.save_png("%s/%02d_%s.png" % [_shots_dir, _shot_index, label])


func _look_at(target: Vector3) -> void:
	var d := target - _player.get_eye_position()
	_player.set_look(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))


func _blink() -> void:
	while not _bc.can_blink():
		await get_tree().process_frame
	_bc.request_blink()
	await _bc.blink_finished


func _run() -> void:
	print("[CityTest] start")
	_player = _main.player
	_player.look_enabled = false
	_bc = _main.blink_controller
	_seq = _main.city_engulf
	MemoryStore.open_store(STORE, true)
	await _wait_until(func() -> bool: return GameState.phase != GameState.Phase.AWAKENING, 15.0)
	print("-- the plan is the desk city")
	_step_plan()
	print("-- no memories, no city")
	await _step_refused()
	print("-- memories become districts")
	_seed_memories()
	await _step_engulf()
	print("-- attention")
	await _step_attention()
	print("-- neglect")
	await _step_crumble()
	print("-- the blink loop")
	await _step_blinks()
	print("-- back to the desk, and again")
	await _step_exit_and_return()
	print("-- the ending still comes")
	await _step_ending()
	_finish()


func _finish() -> void:
	for section in ["plan", "refused", "engulf", "attention", "crumble", "blinks", "exit", "ending"]:
		_check(_completed.has(section), "section '%s' ran to completion" % section)
	MemoryStore.shutdown()
	MemoryStore.delete_files(STORE)
	if _failures.is_empty():
		print("[CityTest] PASSED")
		get_tree().quit(0)
	else:
		print("[CityTest] FAILED (%d): %s" % [_failures.size(), "; ".join(_failures)])
		get_tree().quit(1)


# --- Steps -------------------------------------------------------------------------------

func _step_plan() -> void:
	var room: GameWorld = _main.world_manager.get_world(GameState.WORLD_ROOM)
	var mini := room.find_children("*", "MiniatureCity", true, false)[0] as MiniatureCity
	var plan := CityPlan.generate(mini.seed_value, mini.studs_x, mini.studs_z)
	var inst: Array = plan.instances
	var built: Array = mini._buildings
	_check(inst.size() == built.size(), "the plan has every building of the desk city (%d / %d)" % [inst.size(), built.size()])
	var same := inst.size() == built.size()
	for i in mini(inst.size(), built.size()):
		var h := float(built[i].get_instance_shader_parameter(&"building_height"))
		var c: Color = built[i].get_instance_shader_parameter(&"brick_color")
		same = same and is_equal_approx(h, float(inst[i].height)) and c.is_equal_approx(inst[i].color)
	_check(same, "same order, heights and colours: it is the same city")
	var kinds := {}
	for b: Dictionary in plan.blocks:
		kinds[b.kind] = int(kinds.get(b.kind, 0)) + 1
	_check(int(kinds.get("tower", 0)) == 1 and (plan.blocks as Array).size() == 12, "4 x 3 blocks around one clock tower (%s)" % str(kinds))
	_completed["plan"] = true


func _step_refused() -> void:
	GameState.activate_watch()
	await _wait(0.7)
	if _shots_dir != "":
		await _wait(3.0)
		print("       fps in the bedroom: %d" % Engine.get_frames_per_second())
	_check(_seq.memory_count() == 0 and not _seq.can_engulf(), "with no memories the city doesn't take you")
	_check(_seq._city_it != null and _seq._city_it.prompt != CityEngulfSequence.PROMPT, "and the desk city doesn't offer it (%s)" % (_seq._city_it.prompt if _seq._city_it else "?"))
	_completed["refused"] = true


func _seed_memories() -> void:
	for i in PLACES.size():
		var spec := MemorySpecValidator.validate(HeuristicMemoryGenerator.build_spec(PLACES[i])).spec
		spec["title"] = ["The Diner", "The Chapel", "The Attic", "The Pier", "The Platform"][i]
		_records.append(MemoryStore.simulate_playthrough(spec, "quit", i == 1))
	# The chapel mattered most: touched again and again.
	for k in 4:
		MemoryStore.narrative("memory_interaction", {"memory_record": _records[1], "title": "The Chapel",
			"kind": "statue", "label": "statue", "action": "inspect", "uses": 1})
	# The voices shaped the diner.
	MemoryStore.history.update_data(_records[0], {"authored": [
		{"agent": "wren", "name": "Wren", "color": "#c9a8ff", "label": "the stool that spins", "kind": "bar_stool",
			"line": "There has to be a stool that spins.", "entry_index": 0}]})


func _step_engulf() -> void:
	await _wait(0.7)
	_check(_seq.memory_count() == PLACES.size(), "five past memories (%d)" % _seq.memory_count())
	_check(_seq.can_engulf(), "with the watch wound and memories, the city can take you")
	_check(_seq._city_it.prompt == CityEngulfSequence.PROMPT, "the desk city offers: %s" % _seq._city_it.prompt)
	var ranked := ImaginedCityBuilder.ranked_memories(MemoryStore.history)
	_check(str(ranked[0].record.id) == _records[1], "the most touched memory ranks first (%s)" % str(ranked[0].record.data.title))
	var ok: bool = await _seq.engulf()
	_check(ok and _seq.is_in_city(), "lean closer: you wake inside the city")
	_check(GameState.room_side_world() == ImaginedCityWorld.ID, "the city takes the bedroom's place in the blink loop")
	var w := _seq.world
	_check(w != null and w.is_inside_tree(), "the Imagined City is the active world")
	if w == null:
		return
	var mem := w.memory_districts()
	_check(mem.size() == PLACES.size(), "a district for each memory (%d)" % mem.size())
	var titles := mem.map(func(d: CityDistrict) -> String: return d.title)
	_check("The Chapel" in titles and "The Diner" in titles, "named after them (%s)" % ", ".join(titles))
	var tower := w.tower.global_position
	var nearest: CityDistrict = mem[0]
	for d in mem:
		if d.center.distance_to(tower) < nearest.center.distance_to(tower):
			nearest = d
	_check(nearest.title == "The Chapel", "the most salient memory stands nearest the tower (%s)" % nearest.title)
	var diner := w.district_for(_records[0])
	_check(diner != null and "wren" in diner.authors and diner.sign.text.contains("Wren"), "a district the voices shaped says so")
	var marked := false
	for o in (diner.objects if diner else []):
		marked = marked or o.get_node_or_null("AuthorMark") != null
	_check(marked, "and Wren's addition stands in its plaza, marked")
	_check(w.districts.size() == 11, "the other blocks are anonymous streets (%d blocks)" % w.districts.size())
	var half := Vector2(ImaginedCityBuilder.STUDS) * ImaginedCityBuilder.STUD * 0.5
	var p := _player.global_position
	_check(absf(p.x) < half.x and absf(p.z) < half.y and p.distance_to(w.spawn.origin) < 3.0, "you stand in its streets at full size (%s, spawn %s)" % [p, w.spawn.origin])
	print("       build: %d ms, %d blocks" % [w.build_ms, w.districts.size()])
	_look_at(tower + Vector3(0, 30, 0))
	await _wait(0.5)
	await _shot("city_tower")
	await _wait(3.0)
	print("       fps in the city: %d" % Engine.get_frames_per_second())
	# The diner's plaza: Wren's stool, its sign.
	if diner:
		var toward := (tower - diner.center)
		toward.y = 0.0
		_player.global_position = diner.center + toward.normalized() * (diner.half_size.x + 3.0) + Vector3(0, 0.05, 0)
		_look_at(diner.center + Vector3(0, 2.0, 0))
		await _wait(1.0)
		await _shot("district_diner")
		_player.global_position = w.spawn.origin
	_completed["engulf"] = true


func _step_attention() -> void:
	var w := _seq.world
	var att := w.attention
	att.rework_min = 0.4
	att.rework_max = 0.8
	var mem := w.memory_districts()
	var watched: CityDistrict = mem[0]
	_player.global_position = w.spawn.origin
	_look_at(watched.center + Vector3(0, 5, 0))
	await _wait(0.2)
	_check(att.is_seen(watched), "looking at \"%s\"" % watched.title)
	var before := watched.reworks
	await _wait(3.0)
	_check(watched.reworks == before, "what you watch holds still (%d reworks)" % (watched.reworks - before))
	# Look at the sky: nothing is watched.
	_player.set_look(0.0, 1.45)
	var others := mem.filter(func(d: CityDistrict) -> bool: return d != watched)
	var sig := {}
	for d: CityDistrict in mem:
		sig[d] = d.signature()
	await _wait(3.0)
	var changed := 0
	for d: CityDistrict in mem:
		if d.reworks > 0 and not is_equal_approx(d.signature(), float(sig[d])):
			changed += 1
	_check(changed >= 3, "what you don't watch, the voices rework (%d districts changed)" % changed)
	_check(att.reworks > 0 and not others.is_empty(), "the reworks were attributed to voices (%s)" % watched.last_voice)
	# Watching it again settles it.
	var off := func(d: CityDistrict) -> float:
		var s := 0.0
		for mi: MeshInstance3D in d.growth:
			s += absf(float(d.growth[mi][0]) - 1.0)
		return s
	var target: CityDistrict = mem[1]
	var drift: float = off.call(target)
	_look_at(target.center + Vector3(0, 5, 0))
	var stab := target.stability
	await _wait(2.0)
	_check(target.stability > stab and (drift == 0.0 or off.call(target) < drift), "watching it again settles it (stability %.2f -> %.2f)" % [stab, target.stability])
	_completed["attention"] = true


func _step_crumble() -> void:
	var w := _seq.world
	var att := w.attention
	var victim := w.district_for(_records[4])
	for d in w.memory_districts():
		d.stability = 1.0 # only the victim is neglected enough
	att.crumble_after = 1.0
	att.crumble_gap = 0.0
	victim.stability = 0.1
	victim.unseen = 0.0
	_player.set_look(0.0, 1.45)
	var crumbled := await _wait_until(func() -> bool: return victim.crumbled, 6.0)
	att.crumble_after = 1e9
	_check(crumbled, "neglected long enough, \"%s\" crumbles" % victim.title)
	await _wait(DistrictAttention.CRUMBLE_TIME + 0.5)
	var hidden := true
	for mi in victim.buildings:
		hidden = hidden and not mi.visible
	_check(hidden and victim.body.collision_layer == 0, "it dissolves away completely")
	var rec := MemoryStore.history.get_record(_records[4])
	_check(int(rec.data.get("crumbled", 0)) == 1, "the history remembers it was let go")
	_check(not MemoryStore.history.of_kind("district_crumbled").is_empty(), "as a narrative event")
	# It comes back less: half the weight in later memories, a lower place in the city.
	var fr := [{"type": "object", "label": "x", "salience": 0.5}]
	var kept := ContaminationPlanner.rank([{"id": "a", "data": {"title": "a", "fragments": fr}}], {})
	var lost := ContaminationPlanner.rank([{"id": "a", "data": {"title": "a", "fragments": fr, "crumbled": 1}}], {})
	_check(is_equal_approx(float(lost[0].score), float(kept[0].score) * 0.5), "a crumbled memory returns half as often")
	var ranked := ImaginedCityBuilder.ranked_memories(MemoryStore.history)
	_check(str(ranked[-1].record.id) == _records[4], "and ranks last in the city (%s)" % str(ranked.map(func(m: Dictionary) -> String: return "%s %.2f" % [m.record.data.title, m.salience])))
	att.crumble_after = 1e9
	_completed["crumble"] = true


func _step_blinks() -> void:
	var dist := GameState.entity_distance
	await _blink()
	_check(GameState.current_world == GameState.WORLD_PLAINS and GameState.entity_distance < dist, "blink: city -> plains, the figure comes closer")
	await _blink()
	_check(GameState.current_world == ImaginedCityWorld.ID, "blink: plains -> the city")
	_completed["blinks"] = true


func _step_exit_and_return() -> void:
	var w := _seq.world
	var left := [false] # mutated, not reassigned: lambdas capture by value
	_seq.left_city.connect(func() -> void: left[0] = true, CONNECT_ONE_SHOT)
	w.tower_door.interact(_player)
	await _wait_until(func() -> bool: return left[0], 12.0)
	_check(GameState.current_world == GameState.WORLD_ROOM and GameState.room_side_world() == GameState.WORLD_ROOM,
		"the tower door leads back to the desk")
	_check(not _main.world_manager.has_world(ImaginedCityWorld.ID) and _seq.world == null, "and the city is put away")
	await _wait(0.7)
	_check(_seq.can_engulf(), "it can take you again")
	_seq.instant = true
	var ok: bool = await _seq.engulf()
	_check(ok and _seq.world != null and _seq.world.district_for(_records[4]) != null and not _seq.world.district_for(_records[4]).crumbled,
		"rebuilt from the history: the forgotten street is back, further out")
	_completed["exit"] = true


func _step_ending() -> void:
	GameState.debug_force_ending()
	await _wait(0.5)
	_check(GameState.current_world == GameState.WORLD_PLAINS, "the ending still takes you to the plains")
	_check(not _seq.can_engulf(), "and the city can't take you during it")
	_completed["ending"] = true
