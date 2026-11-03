@tool
class_name Wardrobe
extends ProcProp
## Tall mahogany wardrobe. Local front faces +Z.

func _build(r: Node3D) -> void:
	var wood_y := MatLib.get_mat(&"mahogany_y")
	var wood := MatLib.get_mat(&"mahogany")
	var brass := MatLib.get_mat(&"brass")
	ProcGeo.box(r, Vector3(1.24, 0.1, 0.62), Vector3(0, 0.05, 0), wood)
	ProcGeo.box(r, Vector3(1.2, 2.05, 0.58), Vector3(0, 1.1, 0), wood_y)
	ProcGeo.box(r, Vector3(1.32, 0.1, 0.66), Vector3(0, 2.17, 0.01), wood)
	ProcGeo.box(r, Vector3(1.26, 0.05, 0.63), Vector3(0, 2.24, 0.0), wood)
	for sx: float in [-1.0, 1.0]:
		var x := sx * 0.295
		ProcGeo.box(r, Vector3(0.57, 1.85, 0.02), Vector3(x, 1.1, 0.3), wood_y)
		ProcGeo.box(r, Vector3(0.43, 0.9, 0.012), Vector3(x, 1.45, 0.315), wood_y)
		ProcGeo.box(r, Vector3(0.43, 0.45, 0.012), Vector3(x, 0.55, 0.315), wood_y)
		ProcGeo.box(r, Vector3(0.015, 0.1, 0.02), Vector3(sx * 0.03, 1.15, 0.325), brass)
	ProcGeo.box(r, Vector3(0.01, 1.85, 0.025), Vector3(0, 1.1, 0.305), MatLib.get_mat(&"black"))
	if is_runtime():
		ProcGeo.static_box(r, Vector3(1.32, 2.3, 0.66), Vector3(0, 1.15, 0))
	add_interactable(r, Vector3(1.0, 1.6, 0.2), Vector3(0, 1.2, 0.35), "Open the wardrobe",
			"Empty, except for a coat that smells of rain and cut grass.",
			"The coat is soaked through. Grass seeds fill the pockets.")
