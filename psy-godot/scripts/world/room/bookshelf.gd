@tool
class_name Bookshelf
extends ProcProp
## Open bookcase filled with procedurally generated books (one merged mesh).
## Local front faces +Z.

@export var seed_value: int = 1887

const W := 1.0
const H := 2.0
const D := 0.32


func _build(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"mahogany")
	var wood_y := MatLib.get_mat(&"mahogany_y")
	for sx: float in [-1.0, 1.0]:
		ProcGeo.box(r, Vector3(0.03, H, D), Vector3(sx * (W * 0.5 - 0.015), H * 0.5, 0), wood_y)
	ProcGeo.box(r, Vector3(W, H, 0.02), Vector3(0, H * 0.5, -D * 0.5 + 0.01), wood_y)
	ProcGeo.box(r, Vector3(W + 0.06, 0.05, D + 0.03), Vector3(0, H + 0.025, 0.01), wood)
	var shelves := [0.08, 0.5, 0.92, 1.34, 1.72]
	for y: float in shelves:
		ProcGeo.box(r, Vector3(W - 0.06, 0.025, D - 0.02), Vector3(0, y, 0), wood)

	var mb := MeshBuilder.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var palette := [Color(0.25, 0.04, 0.03), Color(0.04, 0.1, 0.06), Color(0.05, 0.06, 0.14),
			Color(0.2, 0.14, 0.06), Color(0.08, 0.05, 0.04), Color(0.3, 0.22, 0.12), Color(0.12, 0.02, 0.08)]
	for i in shelves.size() - 1:
		var y0: float = shelves[i] + 0.0125
		var x := -W * 0.5 + 0.04
		while x < W * 0.5 - 0.08:
			var bw := rng.randf_range(0.02, 0.05)
			var bh := rng.randf_range(0.2, 0.36)
			var bd := rng.randf_range(0.18, 0.25)
			if rng.randf() < 0.06:
				x += rng.randf_range(0.05, 0.12)
				continue
			var c: Color = palette[rng.randi() % palette.size()] * rng.randf_range(0.7, 1.2)
			c.a = 1.0
			mb.add_box(Vector3(x, y0, D * 0.5 - 0.03 - bd), Vector3(x + bw, y0 + bh, D * 0.5 - 0.03), c)
			x += bw + 0.002
	var mi := MeshInstance3D.new()
	mi.mesh = mb.build()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.75
	mi.material_override = mat
	r.add_child(mi)
	if is_runtime():
		ProcGeo.static_box(r, Vector3(W, H, D), Vector3(0, H * 0.5, 0))
	add_interactable(r, Vector3(0.9, 1.6, 0.1), Vector3(0, 1.0, D * 0.5 + 0.03), "Read a spine",
			"Every title is your name, spelled slightly wrong.",
			"The books are breathing. The pages rise and fall.")
