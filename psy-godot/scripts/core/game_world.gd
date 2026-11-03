class_name GameWorld
extends Node3D
## Base class for every explorable world (room, plains, and later AI-generated
## memories). A world owns its geometry, lighting and WorldEnvironment. The
## WorldManager keeps all worlds instanced and only the active one in the tree.

@export var world_id: StringName = &""
## Optional Marker3D used for the first entry. Override get_spawn_transform()
## for computed spawns (e.g. terrain height).
@export var spawn_point: Marker3D
## When true, the player is turned to the spawn's facing on the first entry
## (worlds without a saved position). Generated memories use this.
@export var orient_on_first_entry: bool = false

var player: Player


func get_spawn_transform() -> Transform3D:
	if spawn_point:
		return spawn_point.global_transform if spawn_point.is_inside_tree() else spawn_point.transform
	return Transform3D.IDENTITY


## Called after the world is added to the tree and the player placed in it.
func on_enter(p: Player) -> void:
	player = p


## Called right before the world is removed from the tree.
func on_exit() -> void:
	pass


## Lets worlds constrain where the player may stand (called every physics frame).
func constrain_player(_p: Player) -> void:
	pass


## Helper for subclasses: adds a WorldEnvironment built in code.
func add_environment(env: Environment) -> WorldEnvironment:
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)
	return we
