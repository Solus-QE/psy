class_name DistantForest
extends Node3D
## A ring of dark conifers on the horizon (one MultiMesh). Gaps in the ring
## come from noise so the treeline reads as separate stands of forest.

@export var terrain: PlainsTerrain
@export var inner_radius: float = 220.0
@export var outer_radius: float = 340.0
@export var tree_count: int = 1800
@export var seed_value: int = 1912


func _ready() -> void:
	var mesh := _build_tree_mesh()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var gaps := FastNoiseLite.new()
	gaps.seed = seed_value
	gaps.frequency = 1.2
	var transforms: Array[Transform3D] = []
	var attempts := 0
	while transforms.size() < tree_count and attempts < tree_count * 4:
		attempts += 1
		var a := rng.randf() * TAU
		var r := lerpf(inner_radius, outer_radius, pow(rng.randf(), 0.7))
		if gaps.get_noise_1d(a * 3.0) < -0.15:
			continue
		var x := cos(a) * r
		var z := sin(a) * r
		var s := rng.randf_range(0.8, 1.7)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.9, 1.3), s))
		transforms.append(Transform3D(basis, Vector3(x, terrain.get_height(x, z) - 0.3, z)))
	# a few lone trees closer in, to give depth
	for i in 14:
		var a := rng.randf() * TAU
		var r := rng.randf_range(110.0, 190.0)
		var x := cos(a) * r
		var z := sin(a) * r
		var s := rng.randf_range(0.9, 1.4)
		transforms.append(Transform3D(Basis.from_scale(Vector3.ONE * s), Vector3(x, terrain.get_height(x, z) - 0.2, z)))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.95
	mmi.material_override = mat
	add_child(mmi)


func _build_tree_mesh() -> ArrayMesh:
	var mb := MeshBuilder.new()
	var trunk := Color(0.06, 0.045, 0.03)
	var needles := Color(0.035, 0.06, 0.04)
	mb.add_cylinder(Vector3.ZERO, 0.35, 3.0, trunk, 6)
	mb.add_cylinder(Vector3(0, 2.0, 0), 3.2, 5.0, needles, 8, 0.6, false)
	mb.add_cylinder(Vector3(0, 5.0, 0), 2.5, 4.5, needles * 1.1, 8, 0.4, false)
	mb.add_cylinder(Vector3(0, 8.0, 0), 1.7, 5.0, needles * 1.2, 7, 0.0, false)
	return mb.build()
