class_name MemorySystem
extends Node
## Owns the currently loaded generated memory and connects it to the game.
##
##   load_spec(json or dict)  validate -> build -> register with WorldManager
##                            -> the landscape painting becomes a way in
##   enter()                  slow blink into the memory; it replaces the room
##                            on the room side of the blink loop
##   (blinking)               memory <-> plains, state preserved, entity advances
##   collapse                 instability maxed (or leave()): slow blink back to
##                            the Victorian room, room side restored, memory freed
##
## Memories cannot be entered while waking or in the ending; the ending's
## plains lockout is GameState's and is unchanged.

signal memory_loaded(world: MemoryWorld)
signal memory_load_failed(result: MemoryValidationResult)
signal memory_entered(world: MemoryWorld)
signal memory_collapsed(world_id: StringName, reason: String)

const GROUP := &"memory_system"
const PORTAL_GROUP := &"memory_portal"
const EXAMPLES_DIR := "res://data/memories/examples"
const PORTAL_PROMPT := "Step into the painting"

@export var world_manager: WorldManager
@export var blink_controller: BlinkController

## Optional instability profile used for newly built memories (tests, tuning).
var profile_override: MemoryInstabilityProfile
var current: MemoryWorld
var last_result: MemoryValidationResult
var _counter: int = 0
var _portals: Dictionary = {} # Interactable -> [prompt, message, altered_message]
var _glows: Array[Node] = []
var _pending_collapse: String = ""


func _ready() -> void:
	add_to_group(GROUP)


# --- Loading ------------------------------------------------------------------------

## Validate and build a memory from JSON text or a Dictionary. On success the
## previous memory (if the player is not inside it) is discarded.
func load_spec(raw: Variant) -> MemoryValidationResult:
	var res := MemorySpecValidator.validate(raw)
	last_result = res
	if res.ok and is_inside():
		res.ok = false
		res.error("Leave the current memory before forming another.")
	if res.ok and GameState.is_ending():
		res.ok = false
		res.error("No memory can form now.")
	if not res.ok:
		memory_load_failed.emit(res)
		return res
	var spec := MemorySpec.from_result(res)
	_counter += 1
	var id := StringName("memory_%d" % _counter)
	var room := world_manager.get_world(GameState.WORLD_ROOM) if world_manager else null
	var world := MemoryWorldBuilder.build(spec, id, profile_override, RoomBlueprint.capture(room))
	if world == null:
		res.ok = false
		res.error("The scene builder could not construct this memory.")
		memory_load_failed.emit(res)
		return res
	_discard_current("replaced")
	current = world
	world_manager.register_world(world)
	world.instability.collapse_requested.connect(func() -> void: request_collapse("collapsed"))
	_arm_portals()
	MemoryStore.add_generated_memory(spec.to_dict())
	MemoryStore.record_event("memory_loaded", {"id": String(id), "title": spec.title()})
	memory_loaded.emit(world)
	return res


func load_example(file_name: String) -> MemoryValidationResult:
	var path := EXAMPLES_DIR.path_join(file_name.get_file())
	if not FileAccess.file_exists(path):
		var res := MemoryValidationResult.new()
		res.error("Example not found: %s" % path)
		last_result = res
		memory_load_failed.emit(res)
		return res
	return load_spec(FileAccess.get_file_as_string(path))


static func list_examples() -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(EXAMPLES_DIR):
		if f.ends_with(".json"):
			out.append(f)
	return out


# --- State --------------------------------------------------------------------------

func has_memory() -> bool:
	return current != null


func is_inside() -> bool:
	return current != null and GameState.current_world == current.world_id


func current_level() -> float:
	return current.instability_level() if current else 0.0


func can_enter() -> bool:
	return current != null and not is_inside() and _pending_collapse == "" \
			and GameState.phase != GameState.Phase.AWAKENING and not GameState.is_ending() \
			and blink_controller != null and not blink_controller.busy


# --- Transitions --------------------------------------------------------------------

## Step into the loaded memory. `instant` skips the eye-close (tests/dev).
func enter(instant: bool = false) -> bool:
	if not can_enter():
		return false
	if instant:
		_do_enter()
		return true
	var ts := PerceptionSettings.transition_scale()
	return blink_controller.request_transition(_do_enter, 0.7 * ts, 0.45 * ts, 1.3 * ts)


func _do_enter() -> void:
	if current == null or GameState.is_ending():
		return
	GameState.set_room_side_world(current.world_id)
	GameState.request_world(current.world_id)
	MemoryStore.record_event("memory_entered", {"id": String(current.world_id), "title": current.spec.title()})
	memory_entered.emit(current)
	GameState.narrate(current.spec.title(), 3.0)


## Ask for the memory to end. Performed with a slow blink if the player is
## inside it (as soon as no other blink is running), immediately otherwise.
func request_collapse(reason: String = "collapsed") -> void:
	if current != null and _pending_collapse == "":
		_pending_collapse = reason


## Dev: abandon the current memory and restore the Victorian room.
func leave() -> void:
	request_collapse("abandoned")


func _process(_delta: float) -> void:
	if _pending_collapse == "" or current == null:
		return
	var reason := _pending_collapse
	if not is_inside():
		_pending_collapse = ""
		_do_collapse(reason)
	elif blink_controller.request_transition(_do_collapse.bind(reason), 1.2 * PerceptionSettings.transition_scale(),
			0.9 * PerceptionSettings.transition_scale(), 1.8 * PerceptionSettings.transition_scale()):
		_pending_collapse = ""


func _do_collapse(reason: String) -> void:
	if current == null:
		return
	var was_inside := is_inside()
	GameState.set_room_side_world(GameState.WORLD_ROOM)
	if was_inside:
		GameState.request_world(GameState.WORLD_ROOM)
	_discard_current(reason)
	if was_inside and reason == "collapsed":
		GameState.narrate("The memory folds shut behind your eyes.", 3.5)


func _discard_current(reason: String) -> void:
	if current == null:
		return
	var id := current.world_id
	if GameState.room_side_world() == id:
		GameState.set_room_side_world(GameState.WORLD_ROOM)
	_disarm_portals()
	if not world_manager.unregister_world(id):
		push_warning("MemorySystem: memory '%s' is still active; it will be freed later." % id)
	current = null
	MemoryStore.record_event("memory_collapsed", {"id": String(id), "reason": reason})
	memory_collapsed.emit(id, reason)


# --- The painting -------------------------------------------------------------------

func portals() -> Array[Interactable]:
	var out: Array[Interactable] = []
	var room := world_manager.get_world(GameState.WORLD_ROOM) if world_manager else null
	if room == null:
		return out
	for n in room.find_children("*", "Interactable", true, false):
		if n.is_in_group(PORTAL_GROUP):
			out.append(n as Interactable)
	return out


func is_portal_armed() -> bool:
	return not _portals.is_empty()


func _arm_portals() -> void:
	if is_portal_armed():
		return
	for p in portals():
		_portals[p] = [p.prompt, p.message, p.altered_message]
		p.prompt = PORTAL_PROMPT
		p.message = ""
		p.altered_message = ""
		p.interacted.connect(_on_portal_used)
		var glow := FlickerLight.new()
		glow.name = "MemoryGlow"
		glow.light_color = Color(0.85, 0.9, 1.0)
		glow.base_energy = 0.5
		glow.light_energy = 0.5
		glow.omni_range = 2.2
		glow.flicker_amount = 0.35
		glow.flicker_speed = 1.2
		glow.position = Vector3(0, 0, 0.45)
		p.add_child(glow)
		_glows.append(glow)


func _disarm_portals() -> void:
	for p: Interactable in _portals:
		if not is_instance_valid(p):
			continue
		var b: Array = _portals[p]
		p.prompt = b[0]
		p.message = b[1]
		p.altered_message = b[2]
		if p.interacted.is_connected(_on_portal_used):
			p.interacted.disconnect(_on_portal_used)
	_portals.clear()
	for g in _glows:
		if is_instance_valid(g):
			g.queue_free()
	_glows.clear()


func _on_portal_used(_by: Node) -> void:
	enter()
