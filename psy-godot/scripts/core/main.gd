extends Node
## Main scene: wires the world manager, player, perception director and UI,
## runs the waking sequence and handles mouse capture + dev shortcuts.

@onready var world_manager: WorldManager = $WorldManager
@onready var player: Player = $Player
@onready var director: PerceptionDirector = $PerceptionDirector
@onready var blink_controller: BlinkController = $BlinkController
@onready var blink_overlay: BlinkOverlay = $BlinkOverlay
@onready var hud: Hud = $HUD


func _ready() -> void:
	world_manager.setup(player)
	player.prompt_changed.connect(hud.set_prompt)
	capture_mouse()
	var args := OS.get_cmdline_user_args()
	var e2e := false
	for a in args:
		if a.begins_with("--restart-e2e="):
			e2e = true
	for flag: String in ["--smoke-test", "--memory-test", "--voice-test", "--phone-test", "--perception-test",
			"--narrative-test"]:
		if flag in args or (flag == "--narrative-test" and e2e):
			# Automated runs ignore the player's saved comfort/tuning settings.
			PerceptionSettings.use_defaults(false)
	if "--smoke-test" in args:
		var test: Node = load("res://tests/smoke_test.gd").new()
		test.name = "SmokeTest"
		add_child(test)
	elif "--memory-test" in args:
		var mtest: Node = load("res://tests/memory_test.gd").new()
		mtest.name = "MemoryTest"
		add_child(mtest)
	elif "--voice-test" in args:
		var vtest: Node = load("res://tests/voice_test.gd").new()
		vtest.name = "VoiceTest"
		add_child(vtest)
	elif "--phone-test" in args:
		var ptest: Node = load("res://tests/phone_test.gd").new()
		ptest.name = "PhoneTest"
		add_child(ptest)
	elif "--perception-test" in args:
		var pertest: Node = load("res://tests/perception_test.gd").new()
		pertest.name = "PerceptionTest"
		add_child(pertest)
	elif "--narrative-test" in args:
		var ntest: Node = load("res://tests/narrative_test.gd").new()
		ntest.name = "NarrativeTest"
		add_child(ntest)
	elif e2e:
		var etest: Node = load("res://tests/restart_e2e.gd").new()
		etest.name = "RestartE2E"
		add_child(etest)
	_wake_up()


func _wake_up() -> void:
	player.movement_enabled = false
	await blink_overlay.wake_sequence(GameState.config.wake_up_duration)
	player.movement_enabled = true
	GameState.finish_waking()


func capture_mouse() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED \
			and not get_tree().paused:
		capture_mouse()
		get_viewport().set_input_as_handled()
		return
	if not OS.is_debug_build():
		return
	if event.is_action_pressed(&"debug_activate_watch"):
		if GameState.phase == GameState.Phase.AWAKENING:
			GameState.finish_waking()
		GameState.activate_watch()
	elif event.is_action_pressed(&"debug_force_ending"):
		GameState.debug_force_ending()
