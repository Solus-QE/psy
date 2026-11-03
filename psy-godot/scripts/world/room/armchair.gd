@tool
class_name Armchair
extends ProcProp
## Upholstered wing armchair. Local: the sitter faces +Z.

func _build(r: Node3D) -> void:
	var velvet := MatLib.get_mat(&"velvet_red")
	var wood_y := MatLib.get_mat(&"mahogany_y")
	ProcGeo.box(r, Vector3(0.8, 0.22, 0.75), Vector3(0, 0.3, 0), velvet)
	ProcGeo.box(r, Vector3(0.62, 0.1, 0.62), Vector3(0, 0.46, 0.04), velvet)
	ProcGeo.box(r, Vector3(0.8, 0.85, 0.16), Vector3(0, 0.78, -0.31), velvet, Vector3(-8, 0, 0))
	for sx: float in [-1.0, 1.0]:
		ProcGeo.box(r, Vector3(0.13, 0.3, 0.7), Vector3(sx * 0.335, 0.55, 0.02), velvet)
		ProcGeo.box(r, Vector3(0.1, 0.5, 0.25), Vector3(sx * 0.36, 1.0, -0.22), velvet, Vector3(0, sx * 12.0, 0))
		for sz: float in [-1.0, 1.0]:
			ProcGeo.cylinder(r, 0.025, 0.2, Vector3(sx * 0.33, 0.1, sz * 0.3), wood_y, Vector3.ZERO, 8, 0.018)
	if is_runtime():
		ProcGeo.static_box(r, Vector3(0.82, 1.1, 0.8), Vector3(0, 0.55, 0))
	add_interactable(r, Vector3(0.6, 0.4, 0.6), Vector3(0, 0.65, 0.05), "Sit",
			"The cushion is dented, as if someone just stood up.",
			"The cushion rises slowly, as if someone is sitting back down.")
