@tool
class_name BedroomWindow
extends ProcProp
## Sash window set into the north wall opening, with curtains, a night
## backdrop and the moonlight that falls on the desk. Local origin: centre of
## the opening at floor level on the interior wall face; outside is -Z.


func _init() -> void:
	perceived_scale_weight = 0.0 # architecture: its size never wavers

const HALF_W := 0.6
const Y0 := 0.9
const Y1 := 2.5


func _build(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"oak")
	var wood_y := MatLib.get_mat(&"oak_y")
	var yc := (Y0 + Y1) * 0.5
	var h := Y1 - Y0
	# jambs, head, sill
	for sx: float in [-1.0, 1.0]:
		ProcGeo.box(r, Vector3(0.06, h, 0.2), Vector3(sx * (HALF_W - 0.03), yc, -0.1), wood_y)
		ProcGeo.box(r, Vector3(0.08, h + 0.16, 0.03), Vector3(sx * (HALF_W + 0.04), yc, 0.015), wood_y)
	ProcGeo.box(r, Vector3(HALF_W * 2.0, 0.06, 0.2), Vector3(0, Y1 - 0.03, -0.1), wood)
	ProcGeo.box(r, Vector3(HALF_W * 2.0 + 0.24, 0.1, 0.03), Vector3(0, Y1 + 0.05, 0.015), wood)
	ProcGeo.box(r, Vector3(HALF_W * 2.0 + 0.16, 0.05, 0.3), Vector3(0, Y0, 0.02), wood)
	# glazing and muntins
	ProcGeo.box(r, Vector3(HALF_W * 2.0 - 0.1, h - 0.1, 0.006), Vector3(0, yc, -0.12), MatLib.get_mat(&"glass"))
	ProcGeo.box(r, Vector3(0.035, h - 0.1, 0.03), Vector3(0, yc, -0.12), wood_y)
	for i in 3:
		var y := Y0 + h * (i + 1) / 4.0
		ProcGeo.box(r, Vector3(HALF_W * 2.0 - 0.1, 0.035 if i != 1 else 0.06, 0.03), Vector3(0, y, -0.12), wood)
	# outside: night sky backdrop
	ProcGeo.quad(r, Vector2(5.0, 3.6), Vector3(0.4, yc + 0.3, -1.6), MatLib.get_mat(&"night"))
	# curtains
	var velvet := MatLib.get_mat(&"velvet_red")
	for sx: float in [-1.0, 1.0]:
		for k in 3:
			ProcGeo.box(r, Vector3(0.14, 2.55, 0.05), Vector3(sx * (HALF_W + 0.08 + k * 0.11), 1.6, 0.08 + (k % 2) * 0.03), velvet)
	ProcGeo.cylinder(r, 0.015, 2.0, Vector3(0, 2.82, 0.09), MatLib.get_mat(&"brass"), Vector3(0, 0, 90), 8)
	ProcGeo.box(r, Vector3(1.9, 0.22, 0.06), Vector3(0, 2.7, 0.13), velvet)
	# moonlight
	var moon := SpotLight3D.new()
	moon.name = "Moonlight"
	var pos := Vector3(0.45, 3.3, -2.2)
	var target := Vector3(-0.2, 0.7, 0.45)
	moon.position = pos
	moon.basis = Basis.looking_at(target - pos, Vector3.UP)
	moon.light_color = Color(0.55, 0.65, 0.95)
	moon.light_energy = 7.0
	moon.spot_range = 9.0
	moon.spot_angle = 24.0
	moon.spot_attenuation = 0.6
	moon.shadow_enabled = true
	moon.light_volumetric_fog_energy = 3.0
	r.add_child(moon)
	add_interactable(r, Vector3(1.2, 1.5, 0.2), Vector3(0, yc, 0.05), "Look outside",
			"Rooftops, and a moon too large for the sky.",
			"The rooftops are rising and falling, ever so slightly.")
