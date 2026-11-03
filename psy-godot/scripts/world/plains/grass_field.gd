class_name GrassField
extends Node3D
## Streams chunks of wind-animated grass (MultiMesh) around a target node.
## Placement is deterministic per chunk, so revisiting an area looks the same.
## Distant chunks render a subset of their instances as a cheap LOD.

@export var terrain: PlainsTerrain
@export var chunk_size: float = 16.0
@export var view_radius: float = 70.0
@export var clumps_per_m2: float = 4.5
@export var chunks_per_frame: int = 2
@export var max_chunk_distance_from_origin: float = 175.0

const GRASS_SHADER := preload("res://shaders/world/grass.gdshader")

var target: Node3D
var _chunks: Dictionary = {} # Vector2i -> MultiMeshInstance3D
var _mesh: ArrayMesh
var _mat: ShaderMaterial


func _ready() -> void:
	_mesh = _build_clump_mesh()
	_mat = ShaderMaterial.new()
	_mat.shader = GRASS_SHADER


## Build every chunk within `radius` immediately (call while the eyes are closed).
func prewarm(radius: float) -> void:
	if target == null:
		return
	for key in _wanted_chunks(radius):
		if not _chunks.has(key):
			_create_chunk(key)
	_update_lod()


func chunk_count() -> int:
	return _chunks.size()


func _process(_delta: float) -> void:
	if target == null or terrain == null:
		return
	var wanted := _wanted_chunks(view_radius)
	var built := 0
	for key in wanted:
		if built >= chunks_per_frame:
			break
		if not _chunks.has(key):
			_create_chunk(key)
			built += 1
	var centre := _target_xz()
	var limit := view_radius + chunk_size * 1.5
	for key: Vector2i in _chunks.keys():
		if (_chunk_centre(key) - centre).length() > limit:
			_chunks[key].queue_free()
			_chunks.erase(key)
	_update_lod()


func _target_xz() -> Vector2:
	return Vector2(target.global_position.x, target.global_position.z)


func _chunk_centre(key: Vector2i) -> Vector2:
	return (Vector2(key) + Vector2(0.5, 0.5)) * chunk_size


func _wanted_chunks(radius: float) -> Array[Vector2i]:
	var centre := _target_xz()
	var c := Vector2i(floori(centre.x / chunk_size), floori(centre.y / chunk_size))
	var r := ceili(radius / chunk_size)
	var out: Array[Vector2i] = []
	for x in range(c.x - r, c.x + r + 1):
		for z in range(c.y - r, c.y + r + 1):
			var key := Vector2i(x, z)
			var cc := _chunk_centre(key)
			if (cc - centre).length() <= radius + chunk_size * 0.7 and cc.length() <= max_chunk_distance_from_origin:
				out.append(key)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (_chunk_centre(a) - centre).length_squared() < (_chunk_centre(b) - centre).length_squared())
	return out


func _update_lod() -> void:
	var centre := _target_xz()
	for key: Vector2i in _chunks:
		var mmi: MultiMeshInstance3D = _chunks[key]
		var d := (_chunk_centre(key) - centre).length()
		var frac := 1.0 if d < 30.0 else (0.5 if d < 50.0 else 0.25)
		mmi.multimesh.visible_instance_count = int(mmi.multimesh.instance_count * frac)


func _create_chunk(key: Vector2i) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key) ^ 0x5EED
	var count := int(chunk_size * chunk_size * clumps_per_m2)
	var origin := Vector3(key.x * chunk_size, 0.0, key.y * chunk_size)
	var buf := PackedFloat32Array()
	buf.resize(count * 12)
	for i in count:
		var lx := rng.randf() * chunk_size
		var lz := rng.randf() * chunk_size
		var wx := origin.x + lx
		var wz := origin.z + lz
		var y := terrain.sample_height(wx, wz)
		var s := rng.randf_range(0.45, 1.05)
		var a := rng.randf() * TAU
		var c := cos(a) * s
		var sn := sin(a) * s
		var o := i * 12
		# Row-major 3x4: basis rows + origin column.
		buf[o] = c; buf[o + 1] = 0.0; buf[o + 2] = sn; buf[o + 3] = lx
		buf[o + 4] = 0.0; buf[o + 5] = s; buf[o + 6] = 0.0; buf[o + 7] = y
		buf[o + 8] = -sn; buf[o + 9] = 0.0; buf[o + 10] = c; buf[o + 11] = lz
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _mesh
	mm.instance_count = count
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = _mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.position = origin
	add_child(mmi)
	_chunks[key] = mmi


## Three tapered, slightly curved blades in one clump, 1 unit tall.
func _build_clump_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var heights := [0.0, 0.3, 0.6, 0.85, 1.0]
	var widths := [0.03, 0.026, 0.018, 0.009, 0.0]
	for b in 3:
		var ang := TAU * b / 3.0 + 0.4
		var dir := Vector3(cos(ang), 0, sin(ang))
		var side := Vector3(-dir.z, 0, dir.x)
		var offset := dir * 0.04
		var lean := 0.12 + 0.08 * b
		var base_index := verts.size()
		for k in heights.size():
			var h: float = heights[k]
			var w: float = widths[k]
			var centre := offset + dir * lean * h * h + Vector3(0, h, 0)
			var n := (dir * -1.0 + Vector3(0, 0.3, 0)).normalized()
			if k < heights.size() - 1:
				verts.append(centre - side * w)
				verts.append(centre + side * w)
				normals.append(n)
				normals.append(n)
			else:
				verts.append(centre)
				normals.append(n)
		for k in heights.size() - 2:
			var i0 := base_index + k * 2
			indices.append_array([i0, i0 + 1, i0 + 2, i0 + 1, i0 + 3, i0 + 2])
		var last := base_index + (heights.size() - 2) * 2
		indices.append_array([last, last + 1, last + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
