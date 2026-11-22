extends Node
## Main scene: wires the world manager, player, perception director and UI,
## runs the waking sequence and handles mouse capture + dev shortcuts.

@onready var world_manager: WorldManager = $WorldManager
@onready var player: Player = $Player
@onready var director: PerceptionDirector = $PerceptionDirector
@onready var blink_controller: BlinkController = $BlinkController
@onready var blink_overlay: BlinkOverlay = $BlinkOverlay
@onready var hud: Hud = $HUD
@onready var memory_system: MemorySystem = $MemorySystem
var lucid_overlay: LucidImagineOverlay
var _automated_test: bool = false


func _ready() -> void:
	world_manager.setup(player)
	player.prompt_changed.connect(hud.set_prompt)
	capture_mouse()
	lucid_overlay = LucidImagineOverlay.new()
	lucid_overlay.name = "LucidImagineOverlay"
	lucid_overlay.memory_system = memory_system
	lucid_overlay.player = player
	add_child(lucid_overlay)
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
			_automated_test = true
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
	var dur := 0.85 if GameState.lucid_imagine_mode else GameState.config.wake_up_duration
	await blink_overlay.wake_sequence(dur)
	player.movement_enabled = true
	GameState.finish_waking()
	hud.refresh_memory_badge()
	if GameState.lucid_imagine_mode and not _automated_test and lucid_overlay:
		lucid_overlay.open()


func capture_mouse() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED \
			and not get_tree().paused and not (lucid_overlay and lucid_overlay.is_open()):
		capture_mouse()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_G \
			and not get_tree().paused and not GameState.is_ending() and lucid_overlay:
		var phone_ui := get_node_or_null("PhoneCallUI") as PhoneCallUI
		if phone_ui == null or phone_ui.mode == PhoneCallUI.Mode.HIDDEN:
			if lucid_overlay.is_open():
				lucid_overlay.close()
			else:
				lucid_overlay.open()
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
