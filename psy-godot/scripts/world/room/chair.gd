@tool
class_name DeskChair
extends ProcProp
## Balloon-back chair. Local: the sitter faces +Z.

func _build(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"oak")
	var wood_y := MatLib.get_mat(&"oak_y")
	ProcGeo.box(r, Vector3(0.44, 0.05, 0.42), Vector3(0, 0.45, 0), wood)
	ProcGeo.box(r, Vector3(0.4, 0.05, 0.38), Vector3(0, 0.49, 0.01), MatLib.get_mat(&"velvet_green"))
	for sx: float in [-1.0, 1.0]:
		ProcGeo.cylinder(r, 0.02, 0.45, Vector3(sx * 0.19, 0.225, 0.18), wood_y, Vector3.ZERO, 8, 0.016)
		ProcGeo.cylinder(r, 0.02, 0.98, Vector3(sx * 0.18, 0.49, -0.19), wood_y, Vector3(-6, 0, 0), 8, 0.016)
	ProcGeo.box(r, Vector3(0.42, 0.09, 0.03), Vector3(0, 0.95, -0.24), wood)
	ProcGeo.box(r, Vector3(0.3, 0.035, 0.025), Vector3(0, 0.72, -0.215), wood)
	if is_runtime():
		ProcGeo.static_box(r, Vector3(0.45, 0.5, 0.45), Vector3(0, 0.25, 0))
