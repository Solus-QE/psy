class_name MemoryObject
extends Node3D
## Root of one generated object instance. Geometry, collision, lights and the
## interactable are children. Behaviours and the instability drift write
## offsets here; apply_transform() composes them over the placed transform so
## several systems can move the same object without fighting.

var kind: String = ""
var display_name: String = ""
var object_id: String = ""
var entry_index: int = -1
var footprint: float = 0.5
var height: float = 1.0
## Top resting surface height above local y = 0 when another object sits on it (-1 -> uses height).
var surface_top: float = -1.0
## True if this object anchors the single resonant Memory Core for the run.
var is_memory_core: bool = false
## Anchored objects never drift (the entry frame, structural pieces).
var anchored: bool = false

var base_position: Vector3
var base_yaw: float = 0.0
var pos_offset: Vector3 = Vector3.ZERO
var yaw_offset: float = 0.0
var drift_offset: Vector3 = Vector3.ZERO
var drift_yaw: float = 0.0

## Optional child that sways (swing seat, chandelier, tree crown).
var pivot: Node3D
## Optional hinge for the open interaction (door leaf, crate lid).
var open_pivot: Node3D
var open_axis: Vector3 = Vector3.UP
var open_angle_deg: float = -100.0
var is_open: bool = false

## Local positions where this object can emit light (flames, lamp heads).
var light_points: Array[Vector3] = []
var lights: Array[Light3D] = []
## Emissive meshes that are hidden when the light is snuffed.
var light_meshes: Array[Node3D] = []
var lit: bool = true
var picked_up: bool = false

var behaviors: Array[MemoryBehavior] = []
var _open_tween: Tween


func capture_base() -> void:
	base_position = position
	base_yaw = rotation.y


func apply_transform() -> void:
	position = base_position + pos_offset + drift_offset
	rotation.y = base_yaw + yaw_offset + drift_yaw


func is_light_source() -> bool:
	return not light_points.is_empty()


func set_lit(on: bool) -> void:
	lit = on
	for l in lights:
		l.visible = on
	for m in light_meshes:
		if m is Label3D:
			var lbl := m as Label3D
			if not lbl.has_meta("_lit_col"):
				lbl.set_meta("_lit_col", lbl.modulate)
			lbl.visible = true
			lbl.modulate = (lbl.get_meta("_lit_col") as Color) if on else Color(0.28, 0.28, 0.32)
			lbl.shaded = not on
		else:
			m.visible = on


func toggle_open() -> void:
	if open_pivot == null:
		return
	is_open = not is_open
	if _open_tween:
		_open_tween.kill()
	_open_tween = create_tween()
	var target := open_axis * deg_to_rad(open_angle_deg if is_open else 0.0)
	_open_tween.tween_property(open_pivot, "rotation", target, 0.9).set_trans(Tween.TRANS_SINE)


func pick_up() -> void:
	picked_up = true
	visible = false
	for body in find_children("*", "CollisionObject3D", true, false):
		var co := body as CollisionObject3D
		co.collision_layer = 0
		co.collision_mask = 0
	for l in lights:
		l.visible = false


## World-space point near the top of the object (used for view checks).
func focus_point() -> Vector3:
	return global_position + Vector3.UP * height * 0.75


func top_surface_y() -> float:
	return surface_top if surface_top >= 0.0 else height
