@tool
class_name ProcProp
extends Node3D
## Base class for procedurally built props. Geometry is generated in _ready()
## (also in the editor, so scenes preview correctly) under a "Generated" child
## that is never saved. Gameplay-only pieces (interactables, audio) are only
## created at runtime.
##
## Perceived size (Milestone 4): every generated mesh gets the psy_anchor
## instance uniform (this prop's feet + a seed), so room shaders can swell,
## shrink and stretch the whole prop coherently (psy_room.gdshaderinc).

## 0 = architecture: never changes perceived size (walls, window, fireplace).
@export var perceived_scale_weight: float = 1.0
## Share another prop's anchor (e.g. the city sitting on the desk scales with the desk).
@export var scale_with: NodePath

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
	if is_inside_tree():
		refresh_anchor()


## Re-publish psy_anchor after the prop moved (e.g. placed inside a memory).
func refresh_anchor() -> void:
	if _gen == null or not is_instance_valid(_gen):
		return
	var src: Node3D = self
	if not scale_with.is_empty():
		var other := get_node_or_null(scale_with) as Node3D
		if other:
			src = other
	var w := -1.0
	var weight: Variant = src.get("perceived_scale_weight")
	if weight == null or float(weight) > 0.0:
		w = fposmod(float(String(src.name).hash()) * 0.0000173, 1.0)
	var o := src.global_position if src.is_inside_tree() else src.position
	var anchor := Vector4(o.x, o.y, o.z, w)
	for gi in _gen.find_children("*", "GeometryInstance3D", true, false):
		(gi as GeometryInstance3D).set_instance_shader_parameter(&"psy_anchor", anchor)


## Sets psy_materialize (0..1) on every generated mesh. Meshes whose material
## is not a room shader fall back to geometry transparency.
func set_materialize(amount: float) -> void:
	if _gen == null or not is_instance_valid(_gen):
		return
	for gi in _gen.find_children("*", "GeometryInstance3D", true, false):
		var g := gi as GeometryInstance3D
		g.set_instance_shader_parameter(&"psy_materialize", amount)
		if not (g.material_override is ShaderMaterial):
			g.transparency = 1.0 - amount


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
