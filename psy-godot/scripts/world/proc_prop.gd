@tool
class_name ProcProp
extends Node3D
## Base class for procedurally built props. Geometry is generated in _ready()
## (also in the editor, so scenes preview correctly) under a "Generated" child
## that is never saved. Gameplay-only pieces (interactables, audio) are only
## created at runtime.

var _gen: Node3D


func _ready() -> void:
	rebuild()


func rebuild() -> void:
	if _gen and is_instance_valid(_gen):
		_gen.free()
	_gen = Node3D.new()
	_gen.name = "Generated"
	add_child(_gen)
	_build(_gen)


## Override in subclasses.
func _build(_root: Node3D) -> void:
	pass


func is_runtime() -> bool:
	return not Engine.is_editor_hint()


func add_interactable(root: Node3D, size: Vector3, pos: Vector3, prompt: String,
		message: String, altered: String = "") -> Interactable:
	if not is_runtime():
		return null
	var it := Interactable.new()
	it.name = "Interactable"
	it.prompt = prompt
	it.message = message
	it.altered_message = altered
	it.position = pos
	it.add_box_shape(size)
	root.add_child(it)
	return it


func add_light(root: Node3D, pos: Vector3, color: Color, energy: float, light_range: float,
		shadows: bool, flicker: float = 0.0, flicker_speed: float = 8.0) -> OmniLight3D:
	var l := FlickerLight.new()
	l.position = pos
	l.light_color = color
	l.base_energy = energy
	l.light_energy = energy
	l.omni_range = light_range
	l.omni_attenuation = 1.2
	l.shadow_enabled = shadows
	l.flicker_amount = flicker
	l.flicker_speed = flicker_speed
	l.light_volumetric_fog_energy = 0.6
	root.add_child(l)
	return l
