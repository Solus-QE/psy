extends Node
## Automated playthrough used for validation.
##   godot --headless --path . -- --smoke-test
##   godot --path . -- --smoke-test --screenshots=/abs/dir   (needs a GPU/display)
## Drives the real game: waits for waking, checks pre-watch blinks are
## cosmetic, winds the watch, blinks until the entity arrives, verifies the
## ending locks the player in the plains. Exits 0 on success, 1 on failure.

var _main: Node
var _shots_dir: String = ""
var _failures: PackedStringArray = []
var _shot_index: int = 0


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


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ok   ", what)
	else:
		print("  FAIL ", what)
		_failures.append(what)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _press_key(keycode: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	get_viewport().push_input(event)


func _shot(label: String) -> void:
	if _shots_dir == "":
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	_shot_index += 1
	var path := "%s/%02d_%s.png" % [_shots_dir, _shot_index, label]
	img.save_png(path)
	print("  shot ", path)


func _capture() -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.resize(96, 54, Image.INTERPOLATE_BILINEAR)
	return img


## Mean absolute luminance difference between two downscaled frames (0..1).
func _frame_diff(a: Image, b: Image) -> float:
	var total := 0.0
	for y in a.get_height():
		for x in a.get_width():
			total += absf(a.get_pixel(x, y).get_luminance() - b.get_pixel(x, y).get_luminance())
	return total / (a.get_width() * a.get_height())


func _blink() -> bool:
	var bc: BlinkController = _main.blink_controller
	while not bc.can_blink():
		await get_tree().process_frame
	bc.request_blink()
	await bc.blink_finished
	return true


func _look_at(player: Player, target: Vector3) -> void:
	var eye := player.get_eye_position()
	var d := target - eye
	var yaw := atan2(-d.x, -d.z)
	var pitch := atan2(d.y, Vector2(d.x, d.z).length())
	player.set_look(yaw, pitch)


func _test_main_menu(player: Player) -> void:
	var menu := preload("res://scenes/main_menu.tscn").instantiate() as MainMenu
	menu.force_full_menu = true
	add_child(menu)
	await get_tree().process_frame
	_check(menu.state == MainMenu.State.INTRO, "title menu starts in the intro sequence")
	_check(menu._pre_layer != null and menu._pre_layer.visible, "pre-title sequence layer (headphones / studio ident / overture) is active")
	_check(menu._cesure_mat != null and menu._cesure_mat.get_shader_parameter(&"logo_tex") != null, "studio ident shader loaded with logo texture")
	_check(menu._overture_mat != null, "game overture shader (watch & prairie figure) initialized")
	menu._skip_intro()
	await get_tree().process_frame
	_check(menu.state == MainMenu.State.MENU, "skipping intro enters interactive title menu")
	_check(menu._items.size() == 4 and menu._items[0].button.text == "Wake" and menu._items[1].button.text == "Studio",
			"title menu has Wake / Studio / Settings / Quit items")
	menu._open_settings()
	await _wait(0.6)
	_check(menu.state == MainMenu.State.SETTINGS and menu._settings_view.visible, "title menu opens Settings panel")
	var saved_music: float = float(AudioSettings.get_value("music"))
	AudioSettings.set_value("music", 0.45)
	_check(is_equal_approx(float(AudioSettings.get_value("music")), 0.45), "AudioSettings music bus volume updates")
	AudioSettings.set_value("music", saved_music)
	menu._close_settings()
	await _wait(0.6)
	_check(menu.state == MainMenu.State.MENU, "title menu closes Settings panel back to menu")
	menu.queue_free()
	await get_tree().process_frame
	ShaderGlobals.publish(&"psy_room_active", 1.0)
	MemoryStore.awaiting_wake = false
	var cam := player.get_node_or_null("Head/Camera3D") as Camera3D
	if cam:
		cam.make_current()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _test_lucid_and_telephone(player: Player) -> void:
	var active_world: Node = _main.world_manager.active
	var phone_prop: Node = active_world.find_child("DeskTelephone", true, false) if active_world else null
	_check(phone_prop != null, "rotary DeskTelephone prop is mounted in the Victorian room")
	var lucid: LucidImagineOverlay = _main.lucid_overlay
	_press_key(KEY_G)
	_check(not lucid.is_open(), "G is locked before the first story memory")
	GameState.lucid_imagine_mode = true
	_press_key(KEY_G)
	_check(lucid.is_open() and not player.movement_enabled, "G opens Studio and holds the player")
	if not lucid.is_open():
		GameState.lucid_imagine_mode = false
		return

	lucid._prompt_edit.text = "A late-night neon diner on the highway with espresso bar and booths"
	lucid._auto_enter.button_pressed = true
	var done_flag := {"ok": false}
	lucid.manifested.connect(func(ok: bool, _info: Dictionary) -> void: done_flag.ok = ok, CONNECT_ONE_SHOT)
	lucid._generate_btn.pressed.emit()
	_press_key(KEY_ESCAPE)
	_check(not lucid.is_open() and player.movement_enabled, "Esc closes Studio and restores movement while generating")
	_press_key(KEY_G)
	GameState.lucid_imagine_mode = false

	var t := 0.0
	while lucid._busy and t < 8.0:
		await get_tree().process_frame
		t += get_process_delta_time()
	_check(done_flag.ok and _main.memory_system.is_portal_armed(), "the diner forms behind the painting")
	_check(lucid.is_open() and GameState.current_world == GameState.WORLD_ROOM,
			"completion leaves a reopened Studio open without entering the memory")
	if lucid.is_open():
		_press_key(KEY_ESCAPE)
	_check(_main.memory_system.enter(true), "entering lucid-imagined diner memory")
	await _wait(0.3)
	_check(_main.hud._memory_badge.visible and _main.hud._memory_badge.text.contains("Memory Core"),
			"HUD displays memory title and Core objective inside memory")
	_main.memory_system.leave()
	await _wait(1.6)
	_check(GameState.current_world == GameState.WORLD_ROOM, "returned cleanly from lucid memory before story test")


func _run() -> void:
	print("[SmokeTest] start")
	var cfg := GameState.config
	var player: Player = _main.player
	# Ignore the real mouse so the scripted camera angles stay put.
	player.look_enabled = false

	var studio_mode := GameState.lucid_imagine_mode
	GameState.lucid_imagine_mode = true
	_press_key(KEY_G)
	_check(not _main.lucid_overlay.is_open(), "G cannot open Studio during wake-up")
	_main.lucid_overlay.close()
	GameState.lucid_imagine_mode = studio_mode

	while GameState.phase == GameState.Phase.AWAKENING:
		await get_tree().process_frame
	await _test_main_menu(player)
	_check(GameState.current_world == GameState.WORLD_ROOM, "starts in the Victorian room")
	_check(player.is_on_floor() or player.global_position.y < 0.5, "player stands on the room floor")
	await _shot("room_wake")

	# Walk forward a bit to prove movement + collision works.
	var start := player.global_position
	Input.action_press(&"move_forward")
	await _wait(1.0)
	Input.action_release(&"move_forward")
	_check(player.global_position.distance_to(start) > 0.5, "WASD movement moves the player")

	# Pre-watch blink is cosmetic.
	await _blink()
	_check(GameState.current_world == GameState.WORLD_ROOM, "blink before the watch does not shift worlds")
	_check(is_equal_approx(GameState.entity_distance, cfg.entity_start_distance), "entity distance unchanged before the watch")

	await _test_lucid_and_telephone(player)

	# Look at the city and wind the watch.
	player.teleport(Vector3(0.95, 0.05, -1.35))
	_look_at(player, Vector3(0.92, 0.9, -2.14))
	await _wait(0.3)
	await _shot("city_before")
	var base_a := await _capture()
	await _wait(PerceptionDirector.BREATH_PERIOD * 0.5)
	var base_b := await _capture()
	player.wristwatch.set_raised(true)
	await _wait(0.6)
	_check(player.wristwatch.can_wind(), "raised watch can be wound")
	await _shot("watch_raised")
	player.wristwatch.wind()
	await player.wristwatch.wound
	_check(GameState.watch_active and GameState.phase == GameState.Phase.ALTERED, "winding the watch starts the altered phase")
	player.wristwatch.set_raised(false)
	await _wait(7.0)
	var director: PerceptionDirector = _main.director
	_check(director.onset > 0.9, "city breathing onset ramps up (onset=%.2f)" % director.onset)
	_check(director.intensity > 0.05, "distortion intensity ramps up (intensity=%.2f)" % director.intensity)
	await _shot("city_breathing")
	var city_a := await _capture()
	# Half a breath later the buildings should be visibly in another pose.
	await _wait(PerceptionDirector.BREATH_PERIOD * 0.5)
	var city_b := await _capture()
	await _shot("city_breathing_b")
	if city_a and base_a:
		var still := _frame_diff(base_a, base_b)
		var breathing := _frame_diff(city_a, city_b)
		print("       frame diff: still city %.4f, breathing city %.4f" % [still, breathing])
		_check(breathing > still * 2.0 and breathing > 0.002, "city visibly moves after the watch")
	player.teleport(Vector3(-0.6, 0.05, 0.6))
	_look_at(player, Vector3(1.2, 1.2, -2.3))
	await _wait(0.5)
	await _shot("room_altered")

	# Blink repeatedly until the entity arrives.
	var expected_shifts := ceili((cfg.entity_start_distance - cfg.entity_arrival_distance) / cfg.entity_approach_per_blink)
	var last_distance := GameState.entity_distance
	var shifts := 0
	var mid_shot_taken := false
	while not GameState.is_ending() and shifts < expected_shifts + 3:
		if shifts == expected_shifts - 1:
			_main.hud.show_hint("G  imagine a place of your own", 9.0, 6.0)
		var world_before := GameState.current_world
		await _blink()
		shifts += 1
		_check(GameState.entity_distance < last_distance, "blink %d: entity closer (%.1f m)" % [shifts, GameState.entity_distance])
		last_distance = GameState.entity_distance
		if not GameState.is_ending():
			_check(GameState.current_world != world_before, "blink %d: world shifted to %s" % [shifts, GameState.current_world])
		if shifts == 1:
			_check(GameState.current_world == GameState.WORLD_PLAINS, "first shift lands in the plains")
			await _wait(1.5)
			var plains: Node = _main.world_manager.active
			_check(plains.grass.chunk_count() > 0, "grass chunks streamed in")
			var sb: PlainsSwitchboard = plains.get("switchboard") as PlainsSwitchboard
			_check(sb != null, "PlainsSwitchboard built on PlainsWorld")
			if sb:
				var pole_count := 0
				var relic_count := 0
				for ch in sb.get_children():
					if ch.name.begins_with("Pole_"):
						pole_count += 1
					elif ch.name.begins_with("Relic_"):
						relic_count += 1
				_check(pole_count == 9, "switchboard built 9 telegraph poles (%d)" % pole_count)
				_check(relic_count == 3, "switchboard built 3 voice relics (%d)" % relic_count)
				_check(sb.find_child("SwitchboardBooth", false, false) != null, "SwitchboardBooth present on the prairie")
			await _shot("plains_first")
		elif GameState.current_world == GameState.WORLD_PLAINS and not mid_shot_taken and GameState.entity_distance < cfg.entity_start_distance * 0.5:
			mid_shot_taken = true
			await _wait(0.8)
			await _shot("plains_entity_mid")
		else:
			await _wait(0.15)
	_check(GameState.is_ending(), "entity arrival triggers the ending")
	_check(shifts == expected_shifts, "ending after %d shifting blinks (expected %d)" % [shifts, expected_shifts])
	_check(GameState.current_world == GameState.WORLD_PLAINS, "ending confines the player to the plains")
	await _wait(3.0)
	await _shot("ending")
	await _blink()
	_check(GameState.current_world == GameState.WORLD_PLAINS, "blinking in the ending no longer escapes")
	await _wait(4.5)
	_check(is_zero_approx(_main.hud._hint.modulate.a), "a pending Studio hint stays hidden in the ending")
	await _shot("ending_late")
	_check(MemoryStore.events_of_kind("entity_arrived").size() > 0, "MemoryStore recorded the arrival")
	_check(GameState.ending_outcome == &"caught", "late entity arrival resolves caught outcome (got %s)" % GameState.ending_outcome)
	var overlay: EndingOverlay = null
	for ch in _main.get_children():
		if ch is EndingOverlay:
			overlay = ch as EndingOverlay
			break
	_check(overlay != null, "EndingOverlay mounted in Main")
	if overlay:
		_check(overlay._title.text == "NO DIAL TONE", "caught ending shows NO DIAL TONE (got %s)" % overlay._title.text)

	# Verify Three-Act Switchboard progression + switchboard_broken card cleanly.
	GameState.reset()
	for voice_id: String in ["the_clockmaker", "the_tenant", "wren"]:
		_check(GameState.attune_plains_relic(voice_id), "attune plains relic %s" % voice_id)
	_check(not GameState.attune_plains_relic("wren"), "duplicate relic attune returns false")
	_check(GameState.plains_relics_attuned.size() == 3, "3 plains relics attuned")
	GameState.notify_interaction("memory_core", "Brass Counter Bell")
	_check(GameState.memory_cores_recovered.size() == 1, "memory_core notification records recovered core")
	GameState.resolve_ending(&"switchboard_broken")
	_check(GameState.ending_outcome == &"switchboard_broken", "resolve_ending sets switchboard_broken")
	_check(MemoryStore.events_of_kind("ending_resolved").size() >= 2, "MemoryStore recorded ending_resolved events")
	await _wait(1.5)
	if overlay:
		_check(overlay._title.text == "THE LINE IS CUT", "switchboard_broken shows THE LINE IS CUT (got %s)" % overlay._title.text)

	if _failures.is_empty():
		print("[SmokeTest] PASSED")
		get_tree().quit(0)
	else:
		print("[SmokeTest] FAILED: ", ", ".join(_failures))
		get_tree().quit(1)
