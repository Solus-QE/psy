class_name WorldManager
extends Node3D
## Owns every GameWorld instance and swaps the active one in response to
## GameState.world_changed. Worlds share coordinate space; only the active one
## is in the tree, so physics, lights and environments never overlap.

signal world_entered(world: GameWorld)
## Emitted right before the active world leaves the tree (its sounds are
## still playing: SoundscapeDirector captures them for the crossfade).
signal world_exiting(world: GameWorld)

@export var world_scenes: Array[PackedScene] = []

var player: Player
var active: GameWorld
var _worlds: Dictionary = {} # StringName -> GameWorld
var _saved_positions: Dictionary = {} # StringName -> Vector3


func setup(p: Player) -> void:
	player = p
	for scene in world_scenes:
		var w := scene.instantiate() as GameWorld
		if w == null:
			push_error("WorldManager: scene %s does not have a GameWorld root." % scene.resource_path)
			continue
		register_world(w)
	GameState.world_changed.connect(_on_world_changed)
	_activate(GameState.current_world, true)


## Extension point: register additional worlds at runtime (e.g. a memory
## built by MemoryWorldBuilder). Remember to add its id to GameState.world_cycle
## or call GameState.request_world() to visit it.
func register_world(w: GameWorld) -> void:
	if w.world_id == &"":
		push_error("WorldManager: world %s has no world_id." % w.name)
		return
	_worlds[w.world_id] = w


## Removes a runtime world (e.g. a collapsed memory) and frees it. The active
## world cannot be unregistered; switch away from it first.
func unregister_world(id: StringName) -> bool:
	var w: GameWorld = _worlds.get(id)
	if w == null:
		return false
	if w == active:
		push_error("WorldManager: cannot unregister the active world '%s'." % id)
		return false
	_worlds.erase(id)
	_saved_positions.erase(id)
	if w.is_inside_tree():
		w.get_parent().remove_child(w)
	w.queue_free()
	return true


func has_world(id: StringName) -> bool:
	return _worlds.has(id)


func get_world(id: StringName) -> GameWorld:
	return _worlds.get(id)


func _physics_process(_delta: float) -> void:
	if active and player:
		active.constrain_player(player)


func _on_world_changed(id: StringName, _previous: StringName) -> void:
	_activate(id, false)


func _activate(id: StringName, initial: bool) -> void:
	if active and active.world_id == id:
		return
	var w: GameWorld = _worlds.get(id)
	if w == null:
		push_error("WorldManager: unknown world '%s'." % id)
		return
	if active:
		_saved_positions[active.world_id] = player.global_position
		world_exiting.emit(active)
		active.on_exit()
		remove_child(active)
	active = w
	add_child(w)
	if _saved_positions.has(id):
		player.teleport(_saved_positions[id])
	else:
		var t := w.get_spawn_transform()
		player.teleport(t.origin)
		if initial or w.orient_on_first_entry:
			player.set_look(t.basis.get_euler().y, 0.0)
	w.on_enter(player)
	world_entered.emit(w)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		# Worlds that are not in the tree are not freed with us.
		for w: GameWorld in _worlds.values():
			if is_instance_valid(w) and not w.is_inside_tree():
				w.free()
