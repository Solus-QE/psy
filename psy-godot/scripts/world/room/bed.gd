@tool
class_name FourPosterBed
extends ProcProp
## Four-poster bed. Local frame: headboard at -Z, foot at +Z, origin on floor.

func _build(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"mahogany_z")
	var wood_x := MatLib.get_mat(&"mahogany")
	var wood_y := MatLib.get_mat(&"mahogany_y")
	var linen := MatLib.get_mat(&"linen")
	var velvet := MatLib.get_mat(&"velvet_red")
	ProcGeo.box(r, Vector3(1.5, 0.3, 2.1), Vector3(0, 0.35, 0), wood)
	ProcGeo.box(r, Vector3(1.4, 0.2, 2.0), Vector3(0, 0.6, 0), linen)
	ProcGeo.box(r, Vector3(1.48, 0.05, 1.35), Vector3(0, 0.725, 0.33), velvet)
	ProcGeo.box(r, Vector3(1.44, 0.03, 0.25), Vector3(0, 0.715, -0.38), linen)
	for sx: float in [-1.0, 1.0]:
		ProcGeo.box(r, Vector3(0.02, 0.38, 1.35), Vector3(sx * 0.745, 0.55, 0.33), velvet)
		ProcGeo.box(r, Vector3(0.55, 0.12, 0.34), Vector3(sx * 0.34, 0.77, -0.78), linen, Vector3(-8, 0, 0))
	# posts, rails, canopy
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var p := Vector3(sx * 0.72, 0, sz * 1.02)
			ProcGeo.cylinder(r, 0.05, 0.12, p + Vector3(0, 0.06, 0), wood_y, Vector3.ZERO, 8)
			ProcGeo.cylinder(r, 0.038, 2.1, p + Vector3(0, 1.17, 0), wood_y, Vector3.ZERO, 10, 0.03)
			ProcGeo.sphere(r, 0.05, p + Vector3(0, 2.26, 0), wood_y)
	for sz: float in [-1.0, 1.0]:
		ProcGeo.box(r, Vector3(1.5, 0.1, 0.06), Vector3(0, 2.15, sz * 1.02), wood_x)
	for sx: float in [-1.0, 1.0]:
		ProcGeo.box(r, Vector3(0.06, 0.1, 2.1), Vector3(sx * 0.72, 2.15, 0), wood)
	ProcGeo.box(r, Vector3(1.5, 0.02, 2.1), Vector3(0, 2.2, 0), velvet)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			ProcGeo.box(r, Vector3(0.05, 1.7, 0.28), Vector3(sx * 0.77, 1.3, sz * 0.86), velvet, Vector3(0, 0, sx * 1.5))
	# head- and footboard
	ProcGeo.box(r, Vector3(1.44, 0.95, 0.06), Vector3(0, 0.98, -1.02), wood_x)
	ProcGeo.box(r, Vector3(1.2, 0.5, 0.02), Vector3(0, 1.05, -0.985), wood_x)
	ProcGeo.box(r, Vector3(1.44, 0.4, 0.05), Vector3(0, 0.62, 1.02), wood_x)
	if is_runtime():
		ProcGeo.static_box(r, Vector3(1.6, 0.85, 2.2), Vector3(0, 0.425, 0))
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				ProcGeo.static_box(r, Vector3(0.1, 2.3, 0.1), Vector3(sx * 0.72, 1.15, sz * 1.02))
	add_interactable(r, Vector3(1.4, 0.4, 1.9), Vector3(0, 0.85, 0), "Lie down",
			"You aren't tired. You only just woke up. Didn't you?",
			"The sheets are still warm, in the shape of someone much taller than you.")
