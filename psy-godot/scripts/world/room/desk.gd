@tool
class_name WritingDesk
extends ProcProp
## Writing desk with an oil lamp and papers. The miniature city sits on it
## as a separate node. Local front faces +Z; top surface at TOP_Y.

const TOP_Y := 0.78

func _build(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"mahogany")
	var wood_y := MatLib.get_mat(&"mahogany_y")
	var brass := MatLib.get_mat(&"brass")
	ProcGeo.box(r, Vector3(1.4, 0.04, 0.7), Vector3(0, TOP_Y - 0.02, 0), wood)
	ProcGeo.box(r, Vector3(1.3, 0.1, 0.62), Vector3(0, TOP_Y - 0.09, 0), wood)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			ProcGeo.cylinder(r, 0.032, 0.68, Vector3(sx * 0.63, 0.34, sz * 0.28), wood_y, Vector3.ZERO, 10, 0.022)
		ProcGeo.box(r, Vector3(0.36, 0.07, 0.01), Vector3(sx * 0.35, TOP_Y - 0.09, 0.315), wood)
		ProcGeo.sphere(r, 0.012, Vector3(sx * 0.35, TOP_Y - 0.09, 0.325), brass)
	# back gallery shelf
	ProcGeo.box(r, Vector3(1.4, 0.22, 0.03), Vector3(0, TOP_Y + 0.11, -0.335), wood)
	ProcGeo.box(r, Vector3(1.4, 0.02, 0.12), Vector3(0, TOP_Y + 0.22, -0.29), wood)
	# oil lamp (right side)
	var lp := Vector3(0.52, TOP_Y, -0.12)
	ProcGeo.cylinder(r, 0.07, 0.03, lp + Vector3(0, 0.015, 0), brass, Vector3.ZERO, 16, 0.05)
	ProcGeo.cylinder(r, 0.018, 0.16, lp + Vector3(0, 0.11, 0), brass, Vector3.ZERO, 10)
	ProcGeo.sphere(r, 0.065, lp + Vector3(0, 0.22, 0), MatLib.get_mat(&"glass"), Vector3(1, 0.8, 1))
	ProcGeo.sphere(r, 0.02, lp + Vector3(0, 0.3, 0), MatLib.get_mat(&"lamp_glow"), Vector3(1, 1.6, 1), 10)
	ProcGeo.cylinder(r, 0.035, 0.2, lp + Vector3(0, 0.38, 0), MatLib.get_mat(&"glass"), Vector3.ZERO, 16, 0.028)
	var lamp := add_light(r, lp + Vector3(0, 0.32, 0), Color(1.0, 0.66, 0.36), 1.5, 4.5, true, 0.06, 3.0)
	lamp.shadow_bias = 0.05
	# papers, ink, quill
	var paper := MatLib.get_mat(&"paper")
	ProcGeo.box(r, Vector3(0.21, 0.002, 0.29), Vector3(0.2, TOP_Y + 0.001, 0.16), paper, Vector3(0, 8, 0))
	ProcGeo.box(r, Vector3(0.21, 0.002, 0.29), Vector3(0.25, TOP_Y + 0.003, 0.14), paper, Vector3(0, -15, 0))
	ProcGeo.cylinder(r, 0.025, 0.05, Vector3(0.36, TOP_Y + 0.025, -0.2), MatLib.get_mat(&"black"), Vector3.ZERO, 10)
	ProcGeo.box(r, Vector3(0.006, 0.006, 0.22), Vector3(0.33, TOP_Y + 0.01, 0.0), MatLib.get_mat(&"linen"), Vector3(0, 30, 10))
	if is_runtime():
		ProcGeo.static_box(r, Vector3(1.4, TOP_Y, 0.7), Vector3(0, TOP_Y * 0.5, 0))
	add_interactable(r, Vector3(0.3, 0.3, 0.3), Vector3(0.25, TOP_Y + 0.1, 0.14), "Read the letter",
			"In your handwriting: \"Wind the watch. Don't look at the plains.\"",
			"The letter is blank. It was always blank.")
