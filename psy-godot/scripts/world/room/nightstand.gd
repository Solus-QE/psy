@tool
class_name Nightstand
extends ProcProp
## Bedside table with a lit candle. Local front faces +Z.

func _build(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"mahogany")
	var wood_y := MatLib.get_mat(&"mahogany_y")
	ProcGeo.box(r, Vector3(0.48, 0.03, 0.42), Vector3(0, 0.62, 0), wood)
	ProcGeo.box(r, Vector3(0.42, 0.42, 0.36), Vector3(0, 0.38, 0), wood)
	ProcGeo.box(r, Vector3(0.38, 0.12, 0.01), Vector3(0, 0.5, 0.185), wood)
	ProcGeo.sphere(r, 0.015, Vector3(0, 0.5, 0.2), MatLib.get_mat(&"brass"))
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			ProcGeo.cylinder(r, 0.02, 0.17, Vector3(sx * 0.19, 0.085, sz * 0.15), wood_y, Vector3.ZERO, 8, 0.015)
	# candle
	ProcGeo.cylinder(r, 0.05, 0.015, Vector3(0.08, 0.643, -0.02), MatLib.get_mat(&"brass"), Vector3.ZERO, 16)
	ProcGeo.cylinder(r, 0.014, 0.14, Vector3(0.08, 0.72, -0.02), MatLib.get_mat(&"wax"), Vector3.ZERO, 12)
	ProcGeo.sphere(r, 0.009, Vector3(0.08, 0.81, -0.02), MatLib.get_mat(&"flame"), Vector3(1, 2.2, 1), 8)
	add_light(r, Vector3(0.08, 0.84, -0.02), Color(1.0, 0.62, 0.3), 0.7, 3.0, false, 0.35, 10.0)
	# a closed book
	ProcGeo.box(r, Vector3(0.16, 0.03, 0.22), Vector3(-0.1, 0.65, 0.02), MatLib.book(3), Vector3(0, 12, 0))
	if is_runtime():
		ProcGeo.static_box(r, Vector3(0.48, 0.64, 0.42), Vector3(0, 0.32, 0))
	add_interactable(r, Vector3(0.3, 0.25, 0.3), Vector3(0, 0.75, 0), "Look at the candle",
			"It has burned down further than the hour would suggest.",
			"The flame leans away from you. Toward the window.")
