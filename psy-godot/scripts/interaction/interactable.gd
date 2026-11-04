class_name Interactable
extends Area3D
## Component for anything the player can use with E. Add a CollisionShape3D
## child (or call add_box_shape()). The InteractionRay finds it on layer 3.
##
## Default behaviour narrates `message` (or `altered_message` once the watch
## has been wound). Connect to `interacted` for custom behaviour.

signal interacted(by: Node)

const LAYER := 1 << 2

@export var prompt: String = "Examine"
@export_multiline var message: String = ""
@export_multiline var altered_message: String = ""
@export var enabled: bool = true


func _init() -> void:
	collision_layer = LAYER
	collision_mask = 0
	monitoring = false
	monitorable = true


func add_box_shape(size: Vector3, offset: Vector3 = Vector3.ZERO) -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = offset
	add_child(cs)


func get_prompt() -> String:
	return prompt if enabled else ""


func interact(by: Node) -> void:
	if not enabled:
		return
	interacted.emit(by)
	if PerceptionDirector.current and is_inside_tree():
		PerceptionDirector.current.focus_at(global_position)
	var text := altered_message if (GameState.watch_active and altered_message != "") else message
	if text != "":
		GameState.narrate(text)
	GameState.notify_interaction(subject_name(), text)


## What the player touched, for listeners such as the AI voices.
func subject_name() -> String:
	var p := get_parent()
	var n := String(p.name) if p and p.name != &"Generated" else String(name)
	if p and p.get_parent() and (n == "Generated" or n == "Interactable"):
		n = String(p.get_parent().name)
	return n.capitalize() if n != "Interactable" else prompt
