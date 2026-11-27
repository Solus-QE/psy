class_name CityEngulfSequence
extends Node
## The desk city swallows you (Milestone 8).
##
## Once the watch is wound and at least one memory exists (this night or an
## earlier one), the miniature city on the desk offers "Lean closer". Using it:
## you lean in over the desk while the view narrows (a dolly zoom) and the
## city leans toward you; your eyes close; you wake in its streets, at full
## size (ImaginedCityWorld, rebuilt from the history each time). The city takes
## the bedroom's place in the blink loop. The clock tower's door brings you
## back to the desk.

signal entered_city
signal left_city

const LEAN_TIME := 3.2
const LEAN_FOV := 34.0
const PROMPT := "Lean closer"

var world_manager: WorldManager
var player: Player
var director: PerceptionDirector
var blink_controller: BlinkController
var memory_system: MemorySystem
var voice_system: VoiceSystem
var world: ImaginedCityWorld
var busy: bool = false
## Tests: skip the lean-in animation.
var instant: bool = false

var _city: MiniatureCity
var _city_it: Interactable
var _orig: Array = []
var _progress: float = -1.0
var _from_pos: Vector3
var _to_pos: Vector3
var _from_look: Vector2
var _to_look: Vector2
var _check_in: float = 0.0


func _ready() -> void:
	add_to_group(PerceptionDirector.GROUP) # the dolly zoom goes through update_effect
	_find_city.call_deferred()


func update_effect(d: PerceptionDirector, _delta: float) -> void:
	if _progress >= 0.0:
		d.add_fov(-LEAN_FOV * ease(_progress, -2.2))


func _find_city() -> void:
	if world_manager == null:
		return
	var room := world_manager.get_world(GameState.WORLD_ROOM)
	if room == null:
		return
	var cities := room.find_children("*", "MiniatureCity", true, false)
	if cities.is_empty():
		return
	_city = cities[0]
	var its := _city.find_children("*", "Interactable", true, false)
	if its.is_empty():
		return
	_city_it = its[0]
	_orig = [_city_it.prompt, _city_it.message, _city_it.altered_message]
	if not _city_it.interacted.is_connected(_on_city_used):
		_city_it.interacted.connect(_on_city_used)


## Memories the city could be built from.
func memory_count() -> int:
	return ImaginedCityBuilder.ranked_memories(MemoryStore.history).size()


func can_engulf() -> bool:
	return not busy and GameState.watch_active and not GameState.is_ending() \
		and GameState.phase != GameState.Phase.AWAKENING and GameState.current_world == GameState.WORLD_ROOM \
			and not (memory_system and memory_system.is_inside()) \
			and not (memory_system and memory_system.current and memory_system.current.opening_memory) \
			and memory_count() >= 1


func is_in_city() -> bool:
	return GameState.current_world == ImaginedCityWorld.ID


func _process(delta: float) -> void:
	_check_in -= delta
	if _check_in <= 0.0:
		_check_in = 0.5
		if _city_it == null or not is_instance_valid(_city_it):
			_find_city()
		if _city_it and not _orig.is_empty():
			var allow := can_engulf()
			_city_it.prompt = PROMPT if allow else str(_orig[0])
			_city_it.message = "" if allow else str(_orig[1])
			_city_it.altered_message = "" if allow else str(_orig[2])
	if _progress >= 0.0 and player:
		_progress = minf(1.0, _progress + delta / LEAN_TIME)
		var e := ease(_progress, -2.2)
		player.global_position = _from_pos.lerp(_to_pos, e)
		player.set_look(lerp_angle(_from_look.x, _to_look.x, e), lerpf(_from_look.y, _to_look.y, e))


func _on_city_used(_by: Node) -> void:
	if can_engulf():
		engulf()


## Coroutine. Returns whether the player is now in the city.
func engulf() -> bool:
	if not can_engulf():
		return false
	busy = true
	var held := [player.movement_enabled, player.look_enabled]
	player.movement_enabled = false
	player.look_enabled = false
	if director:
		director.pulse_limited(0.5)
	if not instant and _city:
		var c := _city.global_position + Vector3(0, 0.1, 0)
		var flat := player.global_position - c
		flat.y = 0.0
		var dir := flat.normalized() if flat.length() > 0.05 else Vector3.BACK
		_from_pos = player.global_position
		_to_pos = Vector3(c.x, player.global_position.y, c.z) + dir * 0.55
		_from_look = Vector2(player.rotation.y, player.head.rotation.x)
		var eye := _to_pos + Vector3(0, player.get_eye_position().y - player.global_position.y, 0)
		var to := c - eye
		_to_look = Vector2(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
		_progress = 0.0
		while _progress < 1.0 and is_inside_tree():
			await get_tree().process_frame
	var ok := await _transition(_into_city, 1.6, 1.4, 2.6)
	_progress = -1.0
	player.movement_enabled = held[0]
	player.look_enabled = held[1]
	busy = false
	if ok and is_in_city():
		entered_city.emit()
		return true
	return false


## Coroutine: back to the desk.
func leave() -> bool:
	if busy or not is_in_city():
		return false
	busy = true
	var ok := await _transition(_out_of_city, 1.2, 0.8, 1.8)
	busy = false
	if ok:
		left_city.emit()
	return ok


func _transition(action: Callable, close_t: float, hold_t: float, open_t: float) -> bool:
	var ts := PerceptionSettings.transition_scale()
	var tries := 0
	while not blink_controller.request_transition(action, close_t * ts, hold_t * ts, open_t * ts):
		tries += 1
		if tries > 40 or not is_inside_tree():
			return false
		await get_tree().create_timer(0.1).timeout
	await blink_controller.transition_finished
	return true


func _into_city() -> void:
	_progress = -1.0 # the eyes are closed: the lean-in ends here
	if GameState.is_ending():
		return
	_drop_world()
	world = ImaginedCityWorld.new()
	world.voice_system = voice_system
	ImaginedCityBuilder.build(world, MemoryStore.history)
	world.exit_requested.connect(func() -> void: leave())
	world_manager.register_world(world)
	GameState.set_room_side_world(ImaginedCityWorld.ID)
	GameState.request_world(ImaginedCityWorld.ID)


func _out_of_city() -> void:
	GameState.set_room_side_world(GameState.WORLD_ROOM)
	GameState.request_world(GameState.WORLD_ROOM)
	_drop_world()


func _drop_world() -> void:
	if world == null:
		return
	if GameState.current_world != world.world_id and world_manager.has_world(world.world_id):
		world_manager.unregister_world(world.world_id)
	if not world.is_inside_tree():
		world.free()
	world = null
