@tool
class_name Fireplace
extends ProcProp
## Chimney breast, stone surround, mantel with a small ticking clock, and a
## flickering fire. Local: back against the wall at z = 0, front faces +Z.


func _init() -> void:
	perceived_scale_weight = 0.0 # architecture: its size never wavers

func _build(r: Node3D) -> void:
	var stone := MatLib.get_mat(&"stone")
	var soot := MatLib.get_mat(&"soot")
	var wood := MatLib.get_mat(&"mahogany")
	var iron := MatLib.get_mat(&"iron")
	var brass := MatLib.get_mat(&"brass")
	# chimney breast (wallpapered, full height)
	ProcGeo.box(r, Vector3(2.0, 3.4, 0.25), Vector3(0, 1.7, 0.125), MatLib.get_mat(&"wallpaper"))
	# surround
	for sx: float in [-1.0, 1.0]:
		ProcGeo.box(r, Vector3(0.36, 1.1, 0.2), Vector3(sx * 0.7, 0.55, 0.35), stone)
	ProcGeo.box(r, Vector3(1.76, 0.22, 0.2), Vector3(0, 1.0, 0.35), stone)
	ProcGeo.box(r, Vector3(2.0, 0.06, 0.34), Vector3(0, 1.14, 0.37), wood)
	ProcGeo.box(r, Vector3(1.9, 0.04, 0.3), Vector3(0, 1.1, 0.36), wood)
	# firebox
	ProcGeo.box(r, Vector3(1.04, 0.9, 0.04), Vector3(0, 0.45, 0.27), soot)
	for sx: float in [-1.0, 1.0]:
		ProcGeo.box(r, Vector3(0.04, 0.9, 0.2), Vector3(sx * 0.5, 0.45, 0.35), soot)
	ProcGeo.box(r, Vector3(1.04, 0.04, 0.2), Vector3(0, 0.88, 0.35), soot)
	# grate, coals, flames
	ProcGeo.box(r, Vector3(0.62, 0.03, 0.2), Vector3(0, 0.12, 0.38), iron)
	for i in 6:
		ProcGeo.cylinder(r, 0.008, 0.22, Vector3(-0.25 + i * 0.1, 0.22, 0.47), iron, Vector3.ZERO, 6)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 14:
		var p := Vector3(rng.randf_range(-0.26, 0.26), 0.15 + rng.randf() * 0.05, 0.33 + rng.randf() * 0.12)
		ProcGeo.sphere(r, rng.randf_range(0.025, 0.045), p, MatLib.get_mat(&"ember"), Vector3(1, 0.6, 1), 8)
	for i in 4:
		var fp := Vector3(-0.18 + i * 0.12, 0.27, 0.4)
		ProcGeo.sphere(r, 0.05, fp, MatLib.get_mat(&"flame"), Vector3(0.8, 2.4, 0.6), 10)
	# hearth
	ProcGeo.box(r, Vector3(2.0, 0.04, 0.55), Vector3(0, 0.02, 0.6), stone)
	# fire light
	var fire := add_light(r, Vector3(0, 0.45, 0.65), Color(1.0, 0.45, 0.16), 2.2, 6.5, true, 0.4, 7.0)
	fire.jitter = 0.03
	# mantel ornaments: small clock, candlesticks
	ProcGeo.box(r, Vector3(0.2, 0.22, 0.1), Vector3(0.55, 1.28, 0.38), MatLib.get_mat(&"ebony"))
	ProcGeo.cylinder(r, 0.06, 0.008, Vector3(0.55, 1.29, 0.432), MatLib.get_mat(&"clock_face"), Vector3(90, 0, 0), 20)
	ProcGeo.box(r, Vector3(0.003, 0.045, 0.002), Vector3(0.55, 1.305, 0.437), MatLib.get_mat(&"black"), Vector3(0, 0, -40))
	for x: float in [-0.75, -0.35]:
		ProcGeo.cylinder(r, 0.04, 0.02, Vector3(x, 1.18, 0.37), brass, Vector3.ZERO, 12)
		ProcGeo.cylinder(r, 0.012, 0.22, Vector3(x, 1.29, 0.37), brass, Vector3.ZERO, 10)
		ProcGeo.cylinder(r, 0.011, 0.1, Vector3(x, 1.45, 0.37), MatLib.get_mat(&"wax"), Vector3.ZERO, 10)
	if is_runtime():
		ProcGeo.static_box(r, Vector3(2.0, 1.2, 0.6), Vector3(0, 0.6, 0.3))
		ProcGeo.static_box(r, Vector3(2.0, 3.4, 0.25), Vector3(0, 1.7, 0.125))
		var ticker := ClockTicker.new()
		ticker.drives_perception = false
		ticker.name = "MantelClock"
		ticker.interval = 0.93
		ticker.base_pitch = 1.35
		ticker.position = Vector3(0.55, 1.28, 0.4)
		r.add_child(ticker)
		ticker.volume_db = -14.0
		var crackle := AudioStreamPlayer3D.new()
		crackle.stream = ProcAudio.get_stream(&"fire")
		crackle.position = Vector3(0, 0.3, 0.5)
		crackle.volume_db = -12.0
		crackle.unit_size = 2.0
		crackle.autoplay = true
		r.add_child(crackle)
	add_interactable(r, Vector3(1.0, 0.7, 0.4), Vector3(0, 0.4, 0.6), "Warm your hands",
			"The fire gives off no heat at all.",
			"The flames lean toward you, as if they're listening.")
