extends Node
## Automated validation of the Milestone 2 memory system.
##   godot --headless --path . -- --memory-test
##   godot --path . -- --memory-test --screenshots=/abs/dir   (needs a GPU/display)
## Covers: schema validation and graceful failure (malformed/hostile/fuzzed
## input), schema export drift, the offline generator, building and exploring
## both example memories (spawn, floor, walking, wall collision, content vs
## spec, interaction, behaviours), instability (ramp, freeze outside, collapse),
## the memory <-> plains blink loop, and the ending lockout.
## Exits 0 on success, 1 on failure.

const EXAMPLES := ["cathedral_rain.json", "snowbound_orchard_dusk.json"]
const SAMPLE := "I remember wandering through an abandoned cathedral while rain fell through the ceiling and statues watched me."

var _main: Node
var _shots_dir: String = ""
var _failures: PackedStringArray = []
var _shot_index: int = 0
var _player: Player
var _ms: MemorySystem
var _bc: BlinkController
var _last_narration: String = ""
## Each test section marks itself done on its last line; a runtime error
## aborts the section and its marker is missing, which fails the run.
var _completed: Dictionary = {}
## `--spec-dir=<dir>`: only explore every .json spec in that folder (raw specs or
## saved proxy replies {"ok", "spec"}), e.g. to check live LLM output in game.
var _spec_dir: String = ""


func _ready() -> void:
	_main = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="):
			_shots_dir = arg.trim_prefix("--screenshots=")
		elif arg.begins_with("--spec-dir="):
			_spec_dir = arg.trim_prefix("--spec-dir=")
	if DisplayServer.get_name() == "headless":
		_shots_dir = ""
	if _shots_dir != "":
		DirAccess.make_dir_recursive_absolute(_shots_dir)
	_run.call_deferred()


func _check(cond: bool, what: String) -> bool:
	if cond:
		print("  ok   ", what)
	else:
		print("  FAIL ", what)
		_failures.append(what)
	return cond


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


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


## Waits for the eye-close transition to finish (or `limit` seconds).
func _await_transition(limit: float = 8.0) -> void:
	var t := 0.0
	await get_tree().process_frame
	while (_bc.busy or t < 0.05) and t < limit:
		await get_tree().process_frame
		t += get_process_delta_time()


func _slow_profile() -> MemoryInstabilityProfile:
	var p := MemoryInstabilityProfile.new()
	p.grace_seconds = 10000.0
	return p


func _fast_profile() -> MemoryInstabilityProfile:
	var p := MemoryInstabilityProfile.new()
	p.grace_seconds = 0.5
	p.ramp_seconds = 5.0
	p.curve_exponent = 1.0
	p.collapse_hold_seconds = 1.0
	return p


func _run() -> void:
	print("[MemoryTest] start")
	_player = _main.player
	_ms = _main.get_node("MemorySystem")
	_bc = _main.blink_controller
	_player.look_enabled = false
	GameState.narration.connect(func(t: String, _d: float) -> void: _last_narration = t)
	while GameState.phase == GameState.Phase.AWAKENING:
		await get_tree().process_frame

	if _spec_dir != "":
		await _run_spec_dir()
		return
	print("-- validation")
	_test_validator()
	_test_schema_file()
	_test_fuzz()
	print("-- offline generator")
	_test_heuristic()
	print("-- prompt fidelity")
	_test_prompt_fidelity()
	print("-- connected rooms")
	await _test_connected_rooms()
	print("-- LLM client")
	await _test_llm_client()
	_ms.profile_override = _slow_profile()
	for ex: String in EXAMPLES:
		print("-- explore ", ex)
		await _test_explore(ex)
	print("-- heuristic memory, end to end")
	await _test_heuristic_world()
	print("-- dev panel")
	await _test_dev_panel()
	print("-- blink loop + instability")
	await _test_blink_loop_and_instability()
	print("-- compositional v2 (multi-zone, prefabs, anchors, core)")
	await _test_compositional_v2()
	print("-- ending lockout")
	await _test_ending_lockout()
	var sections := ["validator", "schema_file", "fuzz", "heuristic", "prompt_fidelity", "connected_rooms",
		"llm_client", "explore_" + EXAMPLES[0], "explore_" + EXAMPLES[1],
		"heuristic_world", "compositional_v2", "dev_panel", "blink_loop", "ending"]
	for sec: String in sections:
		_check(_completed.has(sec), "section '%s' ran to completion" % sec)

	_finish()


func _finish() -> void:
	if _failures.is_empty():
		print("[MemoryTest] PASSED")
		get_tree().quit(0)
	else:
		print("[MemoryTest] FAILED (%d): %s" % [_failures.size(), ", ".join(_failures)])
		get_tree().quit(1)


func _run_spec_dir() -> void:
	_ms.profile_override = _slow_profile()
	var files := Array(DirAccess.get_files_at(_spec_dir)).filter(func(f: String) -> bool: return f.ends_with(".json"))
	files.sort()
	_check(not files.is_empty(), "spec files found in %s" % _spec_dir)
	for f: String in files:
		var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(_spec_dir.path_join(f)))
		if raw is Dictionary and raw.has("spec"):
			raw = raw.spec
		print("-- explore ", f, "  (", raw.get("title", "?") if raw is Dictionary else "?", ")")
		await _test_explore(f, JSON.stringify(raw))
		_check(_completed.has("explore_" + f), "section 'explore_%s' ran to completion" % f)
	_finish()


# --- Validation ----------------------------------------------------------------------

func _example_text(file: String) -> String:
	return FileAccess.get_file_as_string(MemorySystem.EXAMPLES_DIR.path_join(file))


func _test_validator() -> void:
	for ex: String in EXAMPLES:
		var r := MemorySpecValidator.validate(_example_text(ex))
		_check(r.ok and r.warnings.is_empty(), "%s validates cleanly (%d warnings: %s)" % [ex, r.warnings.size(), " | ".join(r.warnings)])

	var bad := MemorySpecValidator.validate("{ this is not json")
	_check(not bad.ok and bad.errors[0].contains("JSON"), "malformed JSON is rejected with a parse error")
	_check(not MemorySpecValidator.validate("[1, 2, 3]").ok, "non-object root is rejected")
	_check(not MemorySpecValidator.validate({"schema_version": 7}).ok, "unsupported schema_version is rejected")
	_check(not MemorySpecValidator.validate(42).ok, "a bare number is rejected")
	var huge := "{\"title\": \"%s\"}" % "x".repeat(MemorySchema.MAX_JSON_BYTES + 10)
	_check(not MemorySpecValidator.validate(huge).ok, "oversized JSON text is rejected")

	var fenced := MemorySpecValidator.validate("Here is your memory:\n```json\n{\"schema_version\": 1, \"title\": \"x\"}\n```")
	_check(fenced.ok and fenced.warnings.size() >= 1, "JSON wrapped in prose/code fences is recovered with a warning")

	var types := MemorySpecValidator.validate({"schema_version": 1, "layout": "cathedral", "objects": "many",
		"lighting": {"ambient_energy": "bright", "lights": {"kind": "candle"}}, "weather": {"intensity": NAN},
		"mood": 5, "title": ["not", "a", "string"]})
	_check(types.ok and types.spec.layout.kind == "field" and types.spec.objects.is_empty()
			and is_equal_approx(types.spec.weather.intensity, 0.5) and types.spec.title == "Untitled memory",
			"wrong types and NaN fall back to defaults (%d warnings)" % types.warnings.size())

	var many: Array = []
	for i in MemorySchema.MAX_OBJECT_ENTRIES + 12:
		many.append({"kind": "rock", "count": 999})
	var budget := MemorySpecValidator.validate({"schema_version": 1, "objects": many})
	var total := 0
	for o: Dictionary in budget.spec.objects:
		total += int(o.count)
	_check(budget.ok and budget.spec.objects.size() == MemorySchema.MAX_OBJECT_ENTRIES and total <= MemorySchema.MAX_TOTAL_INSTANCES,
			"object budgets enforced (%d entries, %d instances)" % [budget.spec.objects.size(), total])

	var kinds := MemorySpecValidator.validate({"schema_version": 1, "layout": {"kind": "Graveyard", "size": [500, -3, 2]},
		"objects": [{"kind": "spaceship"}, {"kind": "Statues", "count": 2}, {"kind": "pine"},
			{"kind": "res://scripts/core/main.gd"}, {"kind": "statue", "material": "res://icon.svg", "script": "OS.execute()",
			"interaction": {"type": "toggle_light"}}, {"kind": "candle", "placement": "explicit"}]})
	var got: Array = kinds.spec.objects.map(func(o: Dictionary) -> String: return o.kind)
	_check(kinds.ok and got == ["statue", "tree_pine", "statue", "candle"], "unknown/path-like kinds dropped, aliases mapped (%s)" % str(got))
	_check(kinds.spec.layout.kind == "courtyard" and kinds.spec.layout.size == [120.0, 2.5, 6.0], "layout alias + size clamped")
	_check(kinds.spec.objects[2].material == "default" and kinds.spec.objects[2].interaction.type == "inspect",
			"path-like material ignored, toggle_light on a statue downgraded to inspect")
	_check(kinds.spec.objects[3].placement == "scatter", "explicit placement without a position falls back to scatter")
	var long_title := MemorySpecValidator.validate({"schema_version": 1, "title": "y".repeat(1_000_000)})
	_check(long_title.ok and long_title.spec.title.length() == 80, "1 MB string field is truncated")
	_completed["validator"] = true


func _test_schema_file() -> void:
	var path := "res://schemas/memory_scene.schema.json"
	var on_disk: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var generated: Variant = JSON.parse_string(JSON.stringify(MemorySchema.to_json_schema()))
	_check(on_disk is Dictionary and JSON.stringify(on_disk, "", true) == JSON.stringify(generated, "", true),
			"schemas/memory_scene.schema.json matches MemorySchema (regenerate with tools/export_memory_schema.gd)")
	var missing: Array = []
	for k: String in MemorySchema.OBJECT_KINDS:
		if not MemoryObjectLibrary.has_kind(k):
			missing.append(k)
	_check(missing.is_empty(), "every schema object kind has a builder %s" % str(missing))


## Random hostile structures: the validator must never crash, and anything it
## accepts must build.
	_completed["schema_file"] = true


func _test_fuzz() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var keys := ["schema_version", "layout", "kind", "size", "objects", "count", "placement", "position", "lighting",
		"lights", "weather", "atmosphere", "architecture", "roof", "holes", "interaction", "type", "behaviors",
		"color", "material", "spawn", "instability", "rate", "terrain", "windows", "per_side", "columns", "rows"]
	var accepted := 0
	var built := 0
	for i in 150:
		var d := {"schema_version": 1} if rng.randf() < 0.85 else {}
		for j in rng.randi_range(1, 10):
			d[keys[rng.randi() % keys.size()]] = _rand_value(rng, keys, 3)
		var r := MemorySpecValidator.validate(d)
		if r.ok:
			accepted += 1
			if built < 25:
				var w := MemoryWorldBuilder.build(MemorySpec.from_result(r), &"fuzz")
				if w:
					built += 1
					w.free()
	_check(accepted > 50 and built == 25, "fuzzed specs never crash validation; %d accepted, %d built" % [accepted, built])
	_completed["fuzz"] = true


func _rand_value(rng: RandomNumberGenerator, keys: Array, depth: int) -> Variant:
	var pick := rng.randi() % (8 if depth > 0 else 5)
	match pick:
		0: return rng.randf_range(-1e6, 1e6)
		1: return rng.randi_range(-5, 500)
		2: return ["hall", "cave", "shore", "statue", "rain", "#ff00ff", "pew", "rows", "", "zzz"][rng.randi() % 10]
		3: return rng.randf() < 0.5
		4: return null
		5:
			var a: Array = []
			for k in rng.randi_range(0, 6):
				a.append(_rand_value(rng, keys, depth - 1))
			return a
		_:
			var o := {}
			for k in rng.randi_range(0, 6):
				o[keys[rng.randi() % keys.size()]] = _rand_value(rng, keys, depth - 1)
			return o


func _test_heuristic() -> void:
	var raw := HeuristicMemoryGenerator.build_spec(SAMPLE)
	var r := MemorySpecValidator.validate(raw)
	_check(r.ok, "heuristic spec validates (%d warnings)" % r.warnings.size())
	var s := r.spec
	var statue: Dictionary = {}
	for o: Dictionary in s.objects:
		if o.kind == "statue":
			statue = o
	_check(s.layout.kind == "hall" and s.architecture.roof.kind == "broken" and s.architecture.roof.holes > 0.0,
			"cathedral sentence -> hall with a broken roof")
	_check(s.weather.kind == "rain" and s.weather.through_roof, "rain falling through the roof")
	_check(not statue.is_empty() and "watch_player" in statue.behaviors, "statues that watch the player")
	var snow := MemorySpecValidator.validate(HeuristicMemoryGenerator.build_spec("A frozen lake at night with a rowboat and lanterns on the pier"))
	_check(snow.ok and snow.spec.layout.kind == "shore" and snow.spec.lighting.time_of_day == "night" and snow.spec.weather.kind == "snow",
			"a different sentence gives a different memory (shore, night, snow)")

	# Rich prompt decomposer coverage: exterior station + blossoms, flooded garage + colored car, sunken coral cathedral.
	var station := MemorySpecValidator.validate(HeuristicMemoryGenerator.build_spec(
			"A snowy mountain train station with pink cherry blossoms, vending machines, and a sign reading \"LAST EXPRESS\""))
	if _check(station.ok, "snowy mountain station validates (%s)" % "; ".join(station.errors)):
		var st_pf: Array = station.spec.get("prefabs", []).map(func(x: Dictionary) -> String: return str(x.get("id", "")))
		var has_cherry := false
		for pid: String in st_pf:
			if pid.begins_with("cherry_blossom"):
				has_cherry = true
		_check("train_coach" in st_pf and "vending_machine" in st_pf and has_cherry and not station.spec.layout.zones.is_empty(),
				"station spawns multi-zone shelter, train_coach, cherry blossoms & vending machines")

	var garage := MemorySpecValidator.validate(HeuristicMemoryGenerator.build_spec(
			"A flooded underground parking garage with a rusted red car and flickering fluorescent lights"))
	if _check(garage.ok, "flooded parking garage validates"):
		var has_red_car := false
		for pf: Dictionary in garage.spec.get("prefabs", []):
			if str(pf.get("id", "")).begins_with("retro_car"):
				has_red_car = true
		var has_water := false
		for z: Dictionary in garage.spec.layout.get("zones", []):
			var wp: Array = z.get("water_patch", [0, 0, 0, 0])
			if wp.size() == 4 and float(wp[2]) > 0.5:
				has_water = true
		_check(has_red_car and has_water, "garage spawns colored retro_car prefab and flooded water_patch")

	var coral := MemorySpecValidator.validate(HeuristicMemoryGenerator.build_spec(
			"A sunken coral cathedral with glowing jellyfish and a treasure chest"))
	if _check(coral.ok, "sunken coral cathedral validates"):
		var coral_pf: Array = coral.spec.get("prefabs", []).map(func(x: Dictionary) -> String: return str(x.get("id", "")))
		_check(coral.spec.layout.kind == "hall" and "jellyfish" in coral_pf and "treasure_chest" in coral_pf,
				"sunken cathedral blends hall architecture with jellyfish and treasure chest prefabs")


func _test_prompt_fidelity() -> void:
	var description := "A red door at the end of a long blue hallway, with a single green candle."
	var result := MemorySpecValidator.validate(HeuristicMemoryGenerator.build_spec(description))
	if not _check(result.ok, "the detailed hallway validates"):
		return
	var world := MemoryWorldBuilder.build(MemorySpec.from_result(result), &"prompt_details")
	var door := world.objects_of_kind("door")
	var candles := world.objects_of_kind("candle")
	_check(door.size() == 1 and door[0].position.z < -world.bounds_half.y * 0.85, "the door is at the far end")
	_check(candles.size() == 1, "the built hallway contains exactly one candle")
	var wall_material := MemoryMaterials.get_mat("brick", "brick", "#2b5e9e")
	var door_material := MemoryMaterials.get_mat("default", MemoryObjectLibrary.DEFAULT_MATERIAL.get("door", "stone"), "#b82c28")
	var wax_material := MemoryMaterials.get_mat("wax", "wax", "#2e6c3a")
	_check(_uses_material(world.get_node("Layout"), wall_material), "the built walls use the requested blue")
	_check(not door.is_empty() and _uses_material(door[0], door_material), "the built door uses the requested red")
	_check(not candles.is_empty() and _uses_material(candles[0], wax_material), "the candle wax uses the requested green")
	world.free()

	var draft := {
		"schema_version": 2, "layout": {"kind": "corridor"},
		"objects": [{"kind": "door", "placement": "center", "color": "#ffffff"},
			{"kind": "custom", "prefab": "station_label", "anchor": "wall", "wall": "west", "y_offset": 1.6}],
		"prefabs": [{"id": "station_label", "parts": [
			{"shape": "sign_text", "size": [1.8, 0.35, 0.06], "text": "DEPARTURE"}]}],
	}
	HeuristicMemoryGenerator.preserve_prompt_details(draft, description + " A sign says LAST TRAIN.")
	var revised := MemorySpecValidator.validate(draft)
	if not _check(revised.ok, "the corrected model draft validates"):
		return
	world = MemoryWorldBuilder.build(MemorySpec.from_result(revised), &"corrected_draft")
	var labels := world.find_children("*", "Label3D", true, false)
	_check(labels.any(func(label: Node) -> bool: return (label as Label3D).text == "LAST TRAIN"),
			"spoken sign wording appears on the 3D sign")
	_check(world.objects_of_kind("candle").size() == 1 and revised.spec.architecture.wall_color == "#2b5e9e",
			"an omitted candle and wall color are recovered in the model draft")
	world.free()

	var school_prompt := "A school both during the daytime and at night, with a really big clock on the wall."
	var field_draft := {"schema_version": 2, "layout": {"kind": "field"}, "objects": [{"kind": "grandfather_clock"}]}
	_check(HeuristicMemoryGenerator.missing_place(field_draft, school_prompt),
			"an outdoor model draft cannot replace the requested school")
	_check(not HeuristicMemoryGenerator.missing_place(field_draft, "A field with a cabin in the distance"),
			"a distant building does not turn an outdoor setting into an interior")
	var room_draft := field_draft.duplicate(true)
	room_draft.layout.kind = "room"
	HeuristicMemoryGenerator.preserve_prompt_details(room_draft, school_prompt)
	_check(room_draft.objects.size() == 1 and room_draft.objects[0].get("asset") == "wall_clock"
			and room_draft.objects[0].get("anchor") == "wall", "a wrong model clock is replaced with a mounted clock")

	var school := HeuristicMemoryGenerator.build_spec(school_prompt)
	# A live model returned a corridor half a metre inside the classroom wall.
	school.layout.zones[1].center[0] -= 0.5
	var loaded := _ms.load_spec(school, {"check_room_routes": true})
	if not _check(loaded.ok, "the offline school builds and its classroom and corridor are connected"):
		return
	world = _ms.current
	_check(is_equal_approx(float(loaded.spec.layout.zones[1].center[0]), 7.1),
			"a small overlap at the shared wall is corrected before building")
	var clocks := world.objects.filter(func(o: MemoryObject) -> bool: return o.display_name == "Wall clock")
	var desks := world.objects.filter(func(o: MemoryObject) -> bool: return o.display_name == "Student desk")
	_check(desks.size() >= 8 and int(world.manifest.object_counts.get("chalkboard", 0)) == 1,
			"the classroom contains a chalkboard and rows of desks")
	_check(clocks.size() == 1 and clocks[0].anchored and clocks[0].position.y > 2.4
			and absf(clocks[0].position.z + 6.0) < 0.2 and world.objects_of_kind("grandfather_clock").is_empty(),
			"the clock is above eye level on the classroom wall")
	var day_sky := (world.env.sky.sky_material as ProceduralSkyMaterial).sky_top_color
	var daylight := world.sun.light_energy
	var phase := MemoryWorld.LIGHT_PHASE_SECONDS + MemoryWorld.LIGHT_TRANSITION_SECONDS
	world._advance_day_night(phase)
	world.instability.advance(0.0)
	_check(world.night_amount == 1.0 and world.sun.light_energy < daylight * 0.5
			and (world.env.sky.sky_material as ProceduralSkyMaterial).sky_top_color.get_luminance() < day_sky.get_luminance() * 0.25,
			"the same school switches to a dark sky and dimmer moonlight")
	world._advance_day_night(phase)
	world.instability.advance(0.0)
	_check(world.night_amount == 0.0 and is_equal_approx(world.sun.light_energy, daylight),
			"the cycle returns to daylight")
	_check(not HeuristicMemoryGenerator.build_spec("A school at daytime with a wall clock").lighting.get("day_night_cycle", false),
			"a daytime-only school stays in daylight")
	_completed["prompt_fidelity"] = true


func _uses_material(node: Node, material: Material) -> bool:
	return node.find_children("*", "MeshInstance3D", true, false).any(
		func(mesh: Node) -> bool: return (mesh as MeshInstance3D).material_override == material)


func _test_connected_rooms() -> void:
	var spec := {
		"schema_version": 2, "title": "Foyer, Hall and Gallery",
		"spawn": {"position": [30.0, 0.0, 30.0]},
		"layout": {"kind": "room", "zones": [
			{"id": "foyer", "center": [0.0, 0.0, 4.0], "size": [8.0, 4.0, 8.0],
				"portals": [{"to_zone": "hall", "wall": "north", "offset": 4.0, "width": 2.0}]},
			{"id": "hall", "center": [2.0, 0.0, -3.8], "size": [8.0, 4.0, 7.2],
				"portals": [{"to_zone": "foyer", "wall": "south", "offset": -2.0, "width": 1.0}]},
			{"id": "gallery", "center": [10.2, 0.0, -3.8], "size": [8.0, 4.0, 7.2]},
		]},
		"objects": [{"kind": "sofa", "zone": "hall", "placement": "explicit", "position": [0.65, 0.0, 3.5]}],
	}
	var origin := {"check_room_routes": true}
	var result := _ms.load_spec(spec, origin)
	if not _check(result.ok, "connected rooms build despite an omitted doorway and mismatched offsets"):
		return
	var world := _ms.current
	var normalized: Array = result.spec.layout.zones
	var north: Dictionary = normalized[0].portals[0]
	var reverse: Dictionary = normalized[1].portals[0]
	_check(is_equal_approx(float(north.offset), float(reverse.offset) + 2.0)
			and normalized[2].portals.size() == 1, "both sides share each doorway's center and the turn connects")
	_check(world.spawn_transform.origin.z > 0.0 and result.spec.spawn.position.is_empty(),
			"the off-map spawn returns to the entrance room")
	var disconnected := spec.duplicate(true)
	disconnected.layout.zones[2].center = [20.0, 0.0, 16.0]
	var rejected := _ms.load_spec(disconnected, origin)
	_check(not rejected.ok and _ms.current == world, "a disconnected candidate leaves the last playable memory intact")

	if not _check(_ms.enter(true), "enter the three-room fixture"):
		return
	_player.teleport(Vector3(float(north.offset), 0.05, 1.8))
	await _physics_frames(3)
	_look_at(Vector3(float(north.offset), _player.get_eye_position().y, -4.0))
	Input.action_press(&"move_forward")
	await _wait(1.75)
	Input.action_release(&"move_forward")
	await _physics_frames(2)
	_check(_player.global_position.z < -1.0 and _player.is_on_floor(),
			"the player walks across the aligned threshold (%s)" % str(_player.global_position))
	_player.teleport(Vector3(4.6, 0.05, -3.8))
	await _physics_frames(3)
	_look_at(Vector3(10.0, _player.get_eye_position().y, -3.8))
	Input.action_press(&"move_forward")
	await _wait(1.75)
	Input.action_release(&"move_forward")
	await _physics_frames(2)
	_check(_player.global_position.x > 6.5 and _player.is_on_floor(), "the player walks through the inferred doorway after the turn")
	_ms.leave()
	await _await_transition()
	while not _bc.can_blink():
		await get_tree().process_frame
	_completed["connected_rooms"] = true


## The game-side LLM client must fail gracefully without a proxy. With
## `--with-proxy=<url>` (e.g. the proxy in --mock mode) it also round-trips a
## real HTTP request and builds the result.
func _test_llm_client() -> void:
	var dead := LlmMemoryGenerator.new("http://127.0.0.1:9/v1/memory")
	dead.timeout_seconds = 5.0
	var r: Dictionary = await dead.generate(SAMPLE, self)
	_check(not r.ok and String(r.error).contains("unreachable"), "unreachable proxy -> clean error: %s" % String(r.error).left(70))
	var bad := LlmMemoryGenerator.new("file:///etc/passwd")
	r = await bad.generate(SAMPLE, self)
	_check(not r.ok, "non-HTTP proxy URLs are refused")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--with-proxy="):
			var live := LlmMemoryGenerator.new(arg.trim_prefix("--with-proxy="))
			r = await live.generate(SAMPLE, self)
			_check(r.ok, "proxy round trip (%s)" % (r.source if r.ok else r.error))
			if r.ok:
				var v := MemorySpecValidator.validate(r.raw)
				_check(v.ok, "proxy reply validates (%d warnings)" % v.warnings.size())
				var w := MemoryWorldBuilder.build(MemorySpec.from_result(v), &"proxy")
				_check(w != null and int(w.manifest.objects_total) > 0, "proxy reply builds a world")
				if w:
					w.free()
	_completed["llm_client"] = true


# --- Exploring a memory -------------------------------------------------------------
	_completed["heuristic"] = true


func _enter_through_painting() -> bool:
	var portals := _ms.portals()
	if not _check(not portals.is_empty() and portals[0].get_prompt() == MemorySystem.PORTAL_PROMPT, "the landscape painting offers a way in"):
		return false
	if GameState.current_world != GameState.WORLD_ROOM:
		return false
	# Stand in front of the painting and press E on it, like a player would.
	var target := portals[0].global_position
	_player.teleport(Vector3(target.x, 0.05, target.z + 1.4))
	_look_at(target)
	await _physics_frames(4)
	_check(_player.interaction_ray.current == portals[0], "the crosshair finds the painting")
	await _shot("room_painting_armed")
	_player.interaction_ray.try_interact(_player)
	await _await_transition()
	return GameState.current_world == _ms.current.world_id


func _test_explore(file: String, text: String = "") -> void:
	if text == "":
		text = _example_text(file)
	var expected := MemorySpecValidator.validate(text).spec
	var res := _ms.load_spec(text)
	if not _check(res.ok and _ms.current != null, "%s builds" % file):
		return
	var w := _ms.current
	_check(_ms.is_portal_armed(), "loading arms the painting")
	var entered: bool = await _enter_through_painting()
	_check(entered, "studying the painting enters the memory")
	_check(GameState.room_side_world() == w.world_id, "the memory replaces the room in the blink loop")
	await _wait(0.8)
	var m := w.manifest

	# Spawn and floor.
	_check(_player.is_on_floor(), "player stands on the memory's floor")
	var space := _player.get_world_3d().direct_space_state
	var down := PhysicsRayQueryParameters3D.create(_player.global_position + Vector3.UP, _player.global_position + Vector3.DOWN * 2.0)
	down.exclude = [_player.get_rid()]
	_check(not space.intersect_ray(down).is_empty(), "ground collision under the spawn")
	await _shot("%s_spawn" % file.get_basename())

	# Content corresponds to the specification.
	_check(m.layout == expected.layout.kind and m.interior == MemorySchema.is_interior(expected.layout.kind), "layout is %s" % m.layout)
	_check(int(m.placement_skipped) == 0, "every requested object was placed (skipped %d)" % m.placement_skipped)
	var kinds := {}
	for o: Dictionary in expected.objects:
		kinds[o.kind] = int(kinds.get(o.kind, 0)) + int(o.count)
	for k: String in kinds:
		var built := w.objects_of_kind(k).size()
		_check(built == kinds[k] and int(m.object_counts.get(k, 0)) == kinds[k], "%d × %s (built %d)" % [kinds[k], k, built])
	_check(m.weather == expected.weather.kind and (expected.weather.kind == "none" or int(m.weather_emitters) > 0),
			"weather '%s' has %d emitters" % [m.weather, m.weather_emitters])
	if expected.architecture.roof.kind == "broken":
		_check(int(m.roof_holes) > 0 and int(m.roof_tiles) > 0, "broken roof: %d tiles, %d holes" % [m.roof_tiles, m.roof_holes])
	if int(expected.architecture.windows.per_side) > 0 and m.interior:
		_check(int(m.windows) >= 2 * int(expected.architecture.windows.per_side), "%d windows" % m.windows)
	_check(int(m.lights) > 0 and int(m.lights) <= MemorySchema.MAX_LIGHTS, "%d lights within budget" % m.lights)
	var wanted_interactions := 0
	for o: Dictionary in expected.objects:
		if o.interaction.type != "none":
			wanted_interactions += int(o.count)
	_check(int(m.interactables) >= wanted_interactions, "%d interactables for %d interactive objects" % [m.interactables, wanted_interactions])
	_check(w.env != null and w.instability != null, "environment and instability present")

	# Walking.
	var start := _player.global_position
	_player.set_look(0.0, 0.0)
	Input.action_press(&"move_forward")
	await _wait(1.5)
	Input.action_release(&"move_forward")
	_check(_player.global_position.distance_to(start) > 1.0, "WASD walks through the memory (%.1f m)" % _player.global_position.distance_to(start))
	_check(_player.global_position.y > start.y - 3.0, "player did not fall through the floor")

	# Walls / boundary collision: run at the side wall for 3 s.
	var hx := w.bounds_half.x
	var z := w.spawn_transform.origin.z - 3.0
	_player.teleport(Vector3(hx - 2.5, w.ground_height_at(hx - 2.5, z) + 0.3, z))
	_player.set_look(-PI * 0.5, 0.0)
	await _physics_frames(3)
	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	await _wait(3.0)
	Input.action_release(&"move_forward")
	Input.action_release(&"sprint")
	_check(_player.global_position.x < hx + 0.05 and _player.global_position.x > hx - 3.5,
			"the side wall stops the player (x=%.2f, wall at %.2f)" % [_player.global_position.x, hx])
	await _shot("%s_wall" % file.get_basename())

	# Interact with an object that has a non-default interaction.
	var it: MemoryInteractable = null
	for cand in w.interactables():
		if cand.target and cand.target != w.entry_frame and cand.action in ["toggle_light", "sound", "open"]:
			it = cand
			break
	if it == null:
		for cand in w.interactables():
			if cand.target and cand.target != w.entry_frame:
				it = cand
				break
	if _check(it != null, "an interactive object exists"):
		var obj := it.target
		var center := it.global_position
		var away := (w.spawn_transform.origin - obj.global_position)
		away.y = 0.0
		away = away.normalized() if away.length() > 0.1 else Vector3.BACK
		var stand := obj.global_position + away * (obj.footprint + 0.9)
		_player.teleport(Vector3(stand.x, w.ground_height_at(stand.x, stand.z) + 0.3, stand.z))
		await _physics_frames(2)
		_look_at(center)
		await _physics_frames(4)
		var hit := _player.interaction_ray.current
		_check(hit == it, "the crosshair finds the %s (%s)" % [obj.kind, it.action])
		var lit_before := obj.lit
		var open_before := obj.is_open
		_last_narration = ""
		var uses := it.use_count
		if hit == it:
			_player.interaction_ray.try_interact(_player)
		else:
			it.interact(_player)
		_check(it.use_count == uses + 1, "pressing E uses it")
		match it.action:
			"toggle_light": _check(obj.lit != lit_before and (obj.lights.is_empty() or obj.lights[0].visible == obj.lit), "toggle_light switched the flame")
			"open": _check(obj.is_open != open_before, "open toggled")
			_: _check(_last_narration != "" or it.message == "", "interaction narrated: '%s'" % _last_narration.left(50))
		await _wait(0.5)
		await _shot("%s_interact_%s" % [file.get_basename(), obj.kind])

	# Behaviours.
	var watchers: Array[MemoryObject] = []
	var swayers: Array[MemoryObject] = []
	for o in w.objects:
		for b in o.behaviors:
			if b is WatchPlayerBehavior:
				watchers.append(o)
			elif b is SwayBehavior and o.pivot:
				swayers.append(o)
	if not watchers.is_empty():
		var o := watchers[0]
		_player.teleport(Vector3(0, 0.05, 0))
		_look_at(o.focus_point())
		await _physics_frames(2)
		var seen_yaw := o.yaw_offset
		await _wait(0.6)
		_check(is_equal_approx(seen_yaw, o.yaw_offset), "a watched statue stays still while you look at it")
		# Turn your back on it.
		_player.set_look(atan2(o.global_position.x, o.global_position.z), 0.0)
		await _wait(1.2)
		var to_player := _player.global_position - o.global_position
		var facing := o.base_yaw + o.yaw_offset
		var want := atan2(-to_player.x, -to_player.z)
		_check(absf(wrapf(want - facing, -PI, PI)) < 0.35, "the statue turned to face you while unseen (error %.2f rad)" % absf(wrapf(want - facing, -PI, PI)))
	if not swayers.is_empty():
		_check(absf(swayers[0].pivot.rotation.x) + absf(swayers[0].pivot.rotation.z) > 0.0005, "%s sways" % swayers[0].kind)

	# A wide view for the record.
	_player.teleport(w.spawn_transform.origin)
	_player.set_look(0.0, -0.05)
	await _wait(0.4)
	await _shot("%s_overview" % file.get_basename())
	w.instability.set_level(0.75)
	await _wait(0.5)
	await _shot("%s_unstable" % file.get_basename())
	w.instability.set_level(0.0)

	# Leave (dev abandon) -> room restored.
	var id := w.world_id
	_ms.leave()
	await _await_transition()
	await _physics_frames(2)
	_check(GameState.current_world == GameState.WORLD_ROOM and GameState.room_side_world() == GameState.WORLD_ROOM,
			"leaving returns to the Victorian room")
	_check(not _main.world_manager.has_world(id) and not _ms.is_portal_armed(), "the memory was released and the painting restored")
	await _wait(0.3)
	var portals := _ms.portals()
	_check(not portals.is_empty() and portals[0].get_prompt() == "Study the painting", "painting prompt restored")
	_completed["explore_" + file] = true


func _test_heuristic_world() -> void:
	var raw := HeuristicMemoryGenerator.build_spec(SAMPLE)
	var res := _ms.load_spec(raw)
	if not _check(res.ok, "heuristic cathedral builds"):
		return
	var m := _ms.current.manifest
	_check(m.layout == "hall" and int(m.roof_holes) > 0 and int(m.object_counts.get("statue", 0)) > 0
			and int(m.object_counts.get("pew", 0)) > 0 and int(m.weather_emitters) > 0,
			"generated cathedral has holes in the roof, statues, pews and rain")
	_check(_ms.enter(true), "dev 'Enter now' works")
	await _wait(0.8)
	_check(_player.is_on_floor(), "standing in the generated cathedral")
	_player.set_look(0.0, 0.15)
	await _shot("heuristic_cathedral")
	_ms.leave()
	await _await_transition()
	_completed["heuristic_world"] = true


## Drives the F6 panel the way a developer would: type, generate, build.
func _test_dev_panel() -> void:
	var panel := _main.get_node_or_null("MemoryDevPanel") as MemoryDevPanel
	if not _check(panel != null, "dev panel present (debug build)"):
		return
	panel.open()
	_check(panel.visible and get_tree().paused, "F6 panel opens and pauses the game")
	panel._desc.text = "A flooded boardwalk at night, lanterns on the pier, a rowboat drifting, fog over black water."
	await panel._generate(false)
	_check(panel._json.text.contains("\"shore\""), "offline generation fills the JSON editor")
	_check(_ms.current != null and _ms.current.manifest.layout == "shore" and _ms.is_portal_armed(),
			"panel built the memory and armed the painting")
	panel._json.text = "{ broken"
	panel._build()
	_check(_ms.current != null and _ms.last_result != null and not _ms.last_result.ok,
			"invalid JSON in the panel fails gracefully and keeps the previous memory")
	await _shot("dev_panel")
	panel.close()
	_check(not get_tree().paused, "closing the panel resumes the game")
	_check(_ms.enter(true), "entering the panel-built shore memory")
	await _wait(0.8)
	_check(_player.is_on_floor(), "standing on the shore")
	_player.set_look(0.0, -0.05)
	await _shot("shore_from_panel")
	_ms.leave()
	await _await_transition()
	await _wait(0.3)
	_completed["dev_panel"] = true


func _test_blink_loop_and_instability() -> void:
	_ms.profile_override = _fast_profile()
	var res := _ms.load_example("snowbound_orchard_dusk.json")
	if not _check(res.ok, "orchard loads with a fast-decay profile"):
		return
	var w := _ms.current
	var id := w.world_id
	_check(_ms.enter(true), "entered")
	if not GameState.watch_active:
		GameState.activate_watch()
	await _wait(0.2)
	var samples: Array[float] = []
	for i in 6:
		samples.append(w.instability.level)
		await _wait(0.4)
	var rising := true
	for i in samples.size() - 1:
		rising = rising and samples[i + 1] >= samples[i]
	_check(rising and samples[-1] > samples[0], "instability rises while inside (%.2f -> %.2f)" % [samples[0], samples[-1]])
	var surface := _surface_effect(w)
	_check(surface != null and absf(surface.published - w.instability.level) < 0.05,
			"psy_memory_instability uniform tracks the level (%.2f)" % (surface.published if surface else -1.0))

	# Blink: memory -> plains. The entity advances; the memory freezes.
	var pos_before := _player.global_position
	var entity_before := GameState.entity_distance
	await _blink()
	_check(GameState.current_world == GameState.WORLD_PLAINS, "blinking in the memory leads to the plains")
	_check(GameState.entity_distance < entity_before, "the blink advanced the entity (%.0f -> %.0f m)" % [entity_before, GameState.entity_distance])
	var frozen := w.instability.level
	var frozen_t := w.instability.time_inside
	await _wait(1.5)
	_check(is_equal_approx(frozen, w.instability.level), "instability is frozen in the plains (%.3f)" % w.instability.level)
	_check(surface != null and is_zero_approx(surface.published), "memory uniform is reset to 0 in the plains")
	await _shot("plains_from_memory")

	# Blink: plains -> the same memory, with state preserved.
	entity_before = GameState.entity_distance
	var back_at := {"t": -1.0} # lambdas capture locals by value; a Dictionary is shared
	var on_change := func(wid: StringName, _prev: StringName) -> void:
		if wid == id:
			back_at.t = Time.get_ticks_msec() / 1000.0
	GameState.world_changed.connect(on_change)
	await _blink()
	GameState.world_changed.disconnect(on_change)
	_check(back_at.t > 0.0, "world_changed fired for the memory")
	var inside_since := Time.get_ticks_msec() / 1000.0 - float(back_at.t)
	_check(GameState.current_world == id, "blinking from the plains returns to the same memory")
	_check(_player.global_position.distance_to(pos_before) < 0.6, "position inside the memory was preserved")
	var gained := w.instability.time_inside - frozen_t
	_check(w.instability.level >= frozen and gained <= inside_since + 0.1,
			"instability resumed where it left off (+%.2f s of decay for %.2f s back inside)" % [gained, inside_since])
	_check(GameState.entity_distance < entity_before, "this blink also advanced the entity")

	# Let it collapse.
	var t := 0.0
	while _ms.current != null and t < 20.0:
		await _wait(0.25)
		t += 0.25
	await _physics_frames(2)
	_check(_ms.current == null, "the memory collapsed when fully unstable (%.1f s)" % t)
	_check(GameState.current_world == GameState.WORLD_ROOM, "collapse returns the player to the Victorian room")
	_check(GameState.room_side_world() == GameState.WORLD_ROOM and not _main.world_manager.has_world(id), "room side restored, memory freed")
	_check(MemoryStore.events_of_kind("memory_collapsed").size() > 0, "MemoryStore recorded the collapse")
	await _blink()
	_check(GameState.current_world == GameState.WORLD_PLAINS, "room -> plains still works after a collapse")
	await _blink()
	_check(GameState.current_world == GameState.WORLD_ROOM, "plains -> room (the original two-world loop is back)")
	_completed["blink_loop"] = true


func _surface_effect(w: MemoryWorld) -> SurfaceShaderEffect:
	for e in w.instability.effects():
		if e is SurfaceShaderEffect:
			return e
	return null


func _test_compositional_v2() -> void:
	# 1) Upgraded v2 heuristic archetypes (diner, subway, greenhouse, kitchen, arcade, observatory)
	for prompt_text: String in [
		"A late-night neon diner along a rain-slick highway with espresso counter, booths, and glowing menu sign",
		"An abandoned underground subway station with tiled tunnel, turnstiles, and flickering signage",
		"A misted glasshouse botanical conservatory with ferns, water basin, and spiral stairs",
	]:
		var raw_archetype := HeuristicMemoryGenerator.build_spec(prompt_text)
		var v := MemorySpecValidator.validate(raw_archetype)
		_check(v.ok and v.spec.schema_version == 2 and (v.spec.layout.zones as Array).size() >= 2,
				"v2 archetype validates with >=2 zones (%s)" % str(v.spec.title))

	# 2) Full multi-zone + custom prefab + signage + procedural art + anchors + openable/toggle_light + memory_core
	var v2_spec := {
		"schema_version": 2,
		"title": "Two-Room Switchboard Study",
		"mood": "uncanny",
		"layout": {
			"kind": "room",
			"size": [20.0, 4.5, 16.0],
			"material": "wood",
			"zones": [
				{
					"id": "foyer",
					"name": "Entry Foyer",
					"center": [0.0, 0.0, 4.0],
					"size": [10.0, 4.2, 8.0],
					"floor_material": "tile_checkered",
					"wall_material": "plaster",
					"ceiling_material": "wood",
					"roof_kind": "gabled",
					"portals": [{"to_zone": "gallery", "wall": "north", "offset": 0.0, "width": 2.4, "height": 2.7, "style": "arch"}],
				},
				{
					"id": "gallery",
					"name": "Inner Archive",
					"center": [0.0, 0.0, -4.5],
					"size": [12.0, 4.5, 9.0],
					"floor_material": "terrazzo",
					"wall_material": "brick",
					"ceiling_material": "dark_wood",
					"roof_kind": "skylight",
					"grass_density": 0.2,
					"water_patch": [3.2, -1.5, 2.4, 2.2],
					"portals": [{"to_zone": "foyer", "wall": "south", "offset": 0.0, "width": 2.4, "height": 2.7, "style": "arch"}],
				},
			],
		},
		"lighting": {"time_of_day": "night", "ambient_energy": 0.4, "lights": []},
		"atmosphere": {"fog_density": 0.02, "sound": "tick"},
		"prefabs": [
			{
				"id": "neon_kiosk",
				"name": "signal kiosk",
				"footprint": 0.7,
				"height": 1.6,
				"openable": true,
				"parts": [
					{"shape": "box", "pos": [0.0, 0.45, 0.0], "size": [1.0, 0.9, 0.6], "material": "dark_wood"},
					{"shape": "sign_text", "pos": [0.0, 1.15, 0.0], "size": [1.1, 0.32, 0.08], "text": "LINE 04 ACTIVE", "material": "neon", "emission_color": "#ff8844", "emission_energy": 2.2},
					{"shape": "art_canvas", "pos": [0.0, 0.5, 0.32], "size": [0.6, 0.5, 0.06], "art": "constellation", "color": "#1a2844", "pattern_color": "#e8c070", "emission_energy": 0.8},
					{"shape": "stairs", "pos": [0.85, 0.4, 0.0], "size": [0.6, 0.8, 0.9], "material": "brass"},
					{"shape": "wedge", "pos": [0.0, 0.25, -0.4], "size": [0.8, 0.35, 0.4], "material": "painted_wood"},
					{"shape": "ring", "pos": [0.0, 1.45, -0.1], "size": [0.45, 0.45, 0.04], "material": "brass"},
					{"shape": "foliage", "pos": [-0.7, 0.5, 0.0], "size": [0.7, 0.6, 0.7], "material": "foliage"},
					{"shape": "slats", "pos": [0.0, 0.4, 0.32], "size": [0.9, 0.6, 0.05], "material": "dark_wood"},
					{"shape": "sphere", "pos": [0.0, 1.45, 0.0], "size": [0.2, 0.2, 0.2], "material": "neon", "emission_color": "#ffaa66", "emission_energy": 3.0, "is_light": true, "animate": "hover"},
				],
			},
			{
				"id": "desk_lamp",
				"name": "brass tape recorder",
				"footprint": 0.25,
				"height": 0.4,
				"parts": [
					{"shape": "box", "pos": [0.0, 0.12, 0.0], "size": [0.42, 0.24, 0.3], "material": "brass"},
					{"shape": "torus", "pos": [-0.1, 0.26, 0.0], "rot": [90.0, 0.0, 0.0], "size": [0.14, 0.14, 0.04], "material": "chrome", "animate": "spin"},
					{"shape": "cylinder", "pos": [0.12, 0.26, 0.0], "size": [0.06, 0.12, 0.06], "material": "neon", "emission_color": "#66ffd9", "emission_energy": 2.0, "is_light": true},
				],
			},
		],
		"objects": [
			{"id": "archive_desk", "kind": "desk", "zone": "gallery", "placement": "center", "anchored": true,
				"interaction": {"type": "inspect", "message": "Scratch marks circle the blotter."}},
			{"id": "core_recorder", "kind": "custom", "prefab": "desk_lamp", "name": "tape recorder", "zone": "gallery",
				"anchor": "on_object", "target_id": "archive_desk", "memory_core": true,
				"interaction": {"type": "inspect", "message": "A loop of brown magnetic tape turns.", "readable_text": "We were never on line two."}},
			{"kind": "bar_stool", "zone": "gallery", "count": 2, "anchor": "around_object", "target_id": "archive_desk"},
			{"id": "kiosk_open", "kind": "custom", "prefab": "neon_kiosk", "zone": "foyer", "placement": "along_walls", "wall": "west", "anchor": "floor",
				"interaction": {"type": "open", "message": "A drawer clicks beneath the glow."}},
			{"kind": "sign_board", "zone": "foyer", "anchor": "wall", "wall": "east",
				"interaction": {"type": "toggle_light", "message": "The hum clears for a heartbeat."}},
			{"kind": "staircase", "zone": "foyer", "placement": "explicit", "position": [-3.0, 0.0, 2.0]},
			{"kind": "potted_plant", "zone": "gallery", "count": 2, "placement": "along_walls"},
		],
	}
	var res := _ms.load_spec(v2_spec)
	if not _check(res.ok and _ms.current != null, "compositional v2 spec validates and builds (%s)" % "; ".join(res.errors)):
		return
	var w := _ms.current
	var labels := w.find_children("*", "Label3D", true, false)
	_check(not labels.is_empty() and (labels[0] as Label3D).text == "LINE 04 ACTIVE", "custom prefab rendered 3D signage (Label3D)")
	if not labels.is_empty():
		var local_front := (labels[0] as Label3D).transform.basis.z
		_check(local_front.dot(Vector3.FORWARD) > 0.9,
				"Label3D natively oriented to face -Z front (front=%s)" % [local_front])
	var tex_quads := 0
	for mi in w.find_children("*", "MeshInstance3D", true, false):
		var std := (mi as MeshInstance3D).material_override as StandardMaterial3D
		if std and std.albedo_texture != null:
			tex_quads += 1
	_check(tex_quads > 0, "custom prefab rendered procedural art_canvas texture (%d)" % tex_quads)

	var desk_obj: MemoryObject = null
	var core_obj: MemoryObject = null
	var open_obj: MemoryObject = null
	for o in w.objects:
		if o.object_id == "archive_desk":
			desk_obj = o
		elif o.object_id == "core_recorder":
			core_obj = o
		elif o.object_id == "kiosk_open":
			open_obj = o
	_check(desk_obj != null and core_obj != null and open_obj != null, "v2 object IDs tracked")
	if desk_obj and core_obj:
		var desk_top := desk_obj.position.y + desk_obj.top_surface_y()
		_check(core_obj.position.y >= desk_top - 0.15 and Vector2(core_obj.position.x - desk_obj.position.x, core_obj.position.z - desk_obj.position.z).length() < 0.8,
				"on_object anchor rests atop archive_desk (y=%.2f >= %.2f)" % [core_obj.position.y, desk_top])

	var summary := w.semantic_summary()
	_check((summary.zones as Array).size() == 2 and (summary.notable_objects as Array).size() >= 4 and str(summary.memory_core) != "",
			"semantic_summary exposes zones, objects, and memory_core")

	_check(_ms.enter(true), "entering compositional v2 world")
	await _wait(0.4)
	# Exercise memory_core interaction + readable_text + openable custom prefab
	var core_it: MemoryInteractable = null
	var open_it: MemoryInteractable = null
	for it in w.interactables():
		if it.target == core_obj:
			core_it = it
		elif it.target == open_obj:
			open_it = it
	if _check(open_it != null and open_it.action == "open", "custom openable prefab gets open interactable"):
		var before_open := open_obj.is_open
		open_it.interact(_player)
		_check(open_obj.is_open != before_open, "custom openable prefab toggled")

	var got_core_signal := {"ok": false}
	var on_pi := func(subj: String, _txt: String) -> void:
		if subj == "memory_core":
			got_core_signal.ok = true
	GameState.player_interacted.connect(on_pi)
	if _check(core_it != null and core_it.is_memory_core, "memory_core interactable wired"):
		core_it.interact(_player)
	GameState.player_interacted.disconnect(on_pi)
	_check(got_core_signal.ok and w.core_recovered and MemoryStore.events_of_kind("memory_core_recovered").size() > 0,
			"inspecting memory_core notifies GameState, marks world, and logs MemoryStore event")
	_check(MemoryStore.events_of_kind("memory_note_read").size() > 0, "readable_text logs memory_note_read")
	_ms.leave()
	await _await_transition()
	await _wait(0.3)
	_completed["compositional_v2"] = true


func _test_ending_lockout() -> void:
	_ms.profile_override = _slow_profile()
	var res := _ms.load_example("cathedral_rain.json")
	_check(res.ok and _ms.enter(true), "cathedral entered again")
	await _wait(0.4)
	var id := _ms.current.world_id
	GameState.debug_force_ending()
	await _physics_frames(2)
	_check(GameState.is_ending() and GameState.current_world == GameState.WORLD_PLAINS, "the ending pulls the player out to the plains")
	_check(not _ms.can_enter() and not _ms.enter(true), "memories cannot be entered in the ending")
	GameState.request_world(id)
	_check(GameState.current_world == GameState.WORLD_PLAINS, "request_world into a memory is refused in the ending")
	await _blink()
	_check(GameState.current_world == GameState.WORLD_PLAINS, "blinking in the ending still never escapes")
	_check(not _ms.load_spec(_example_text("cathedral_rain.json")).ok, "no new memory can form in the ending")
	await _wait(1.0)
	await _shot("ending_after_memory")
	_completed["ending"] = true

