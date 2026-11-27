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
var perception_studio: PerceptionStudio
var perception_legend: PerceptionLegend
var city_engulf: CityEngulfSequence
var _automated_test: bool = false
var _imagine_earned: bool = false
var _opening_memory: StringName


func _ready() -> void:
	world_manager.setup(player)
	player.prompt_changed.connect(hud.set_prompt)
	memory_system.memory_loaded.connect(_on_memory_loaded)
	memory_system.memory_collapsed.connect(_on_memory_collapsed)
	capture_mouse()
	perception_studio = PerceptionStudio.new()
	perception_studio.name = "PerceptionStudio"
	perception_studio.director = director
	perception_studio.voice_system = get_node_or_null("Integrations/VoiceAgents") as VoiceSystem
	add_child(perception_studio)
	lucid_overlay = LucidImagineOverlay.new()
	lucid_overlay.name = "LucidImagineOverlay"
	lucid_overlay.memory_system = memory_system
	lucid_overlay.player = player
	lucid_overlay.studio = perception_studio
	add_child(lucid_overlay)
	perception_legend = PerceptionLegend.new()
	perception_legend.name = "PerceptionLegend"
	perception_legend.studio = perception_studio
	perception_legend.director = director
	perception_legend.is_blocked = func() -> bool: return lucid_overlay.is_open() or get_tree().paused
	add_child(perception_legend)
	city_engulf = CityEngulfSequence.new()
	city_engulf.name = "CityEngulf"
	city_engulf.world_manager = world_manager
	city_engulf.player = player
	city_engulf.director = director
	city_engulf.blink_controller = blink_controller
	city_engulf.memory_system = memory_system
	city_engulf.voice_system = get_node_or_null("Integrations/VoiceAgents") as VoiceSystem
	add_child(city_engulf)
	var args := OS.get_cmdline_user_args()
	var e2e := false
	for a in args:
		if a.begins_with("--restart-e2e="):
			e2e = true
	for flag: String in ["--smoke-test", "--memory-test", "--voice-test", "--phone-test", "--perception-test",
			"--narrative-test", "--council-test", "--city-test"]:
		if flag in args or (flag == "--narrative-test" and e2e):
			# Automated runs ignore the player's saved comfort/tuning settings.
			PerceptionSettings.use_defaults(false)
			_automated_test = true
	if _automated_test and not "--council-test" in args:
		# The earlier milestones' suites check exact memory contents: no Voice Council there.
		var handoff := get_node_or_null("Integrations/PhoneMemoryHandoff") as PhoneMemoryHandoff
		if handoff:
			handoff.council_enabled = false
		lucid_overlay.council_enabled = false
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
	elif "--city-test" in args:
		var citytest: Node = load("res://tests/city_test.gd").new()
		citytest.name = "CityTest"
		add_child(citytest)
	elif "--council-test" in args:
		var ctest: Node = load("res://tests/council_test.gd").new()
		ctest.name = "CouncilTest"
		add_child(ctest)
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


## Studio mode starts with access to the overlay. In the story it unlocks
## when the first memory forms, usually after the phone call.
func imagine_unlocked() -> bool:
	return GameState.lucid_imagine_mode or _imagine_earned


func _on_memory_loaded(world: MemoryWorld) -> void:
	if _imagine_earned:
		return
	_imagine_earned = true
	if not GameState.lucid_imagine_mode and not _automated_test:
		if world.opening_memory:
			_opening_memory = world.world_id
		else:
			hud.show_hint("G  imagine a place of your own", 9.0, 6.0)


func _on_memory_collapsed(world_id: StringName, _reason: String) -> void:
	if world_id == _opening_memory and GameState.current_world == GameState.WORLD_ROOM:
		_opening_memory = &""
		var hint := "G  imagine a place of your own" if GameState.watch_active else "Q  check your watch"
		hud.show_hint(hint, 9.0, 2.0)


func capture_mouse() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED \
			and not get_tree().paused and not (lucid_overlay and lucid_overlay.is_open()):
		capture_mouse()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_G \
			and not get_tree().paused and not GameState.is_ending() and lucid_overlay and imagine_unlocked():
		var phone_ui := get_node_or_null("PhoneCallUI") as PhoneCallUI
		if phone_ui == null or phone_ui.mode == PhoneCallUI.Mode.HIDDEN:
			if lucid_overlay.is_open():
				lucid_overlay.close()
			elif GameState.phase != GameState.Phase.AWAKENING and not blink_controller.busy \
					and player.movement_enabled:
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
