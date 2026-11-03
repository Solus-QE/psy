class_name PlainsTerrain
extends Node3D
## Procedural rolling prairie. One height function drives the visual mesh,
## the collision heightmap, grass placement, forest placement and the entity.

@export var noise_seed: int = 77
@export var amplitude: float = 3.2
@export var detail_amplitude: float = 0.35
## Visual mesh extent (metres, square) and cell size.
@export var visual_size: float = 820.0
@export var visual_cell: float = 3.2
## Collision covers [-collision_half, collision_half] at 1 m spacing.
@export var collision_half: int = 160

const TERRAIN_SHADER := preload("res://shaders/world/terrain.gdshader")

var _large := FastNoiseLite.new()
var _detail := FastNoiseLite.new()
var _grid := PackedFloat32Array()
var _grid_w: int = 0


func _ready() -> void:
	_large.seed = noise_seed
	_large.frequency = 0.0045
	_large.fractal_octaves = 3
	_detail.seed = noise_seed + 1
	_detail.frequency = 0.035
	_detail.fractal_octaves = 2
	_build_collision()
	_build_visual()


## Exact height from the noise functions (works anywhere).
func get_height(x: float, z: float) -> float:
	var h := _large.get_noise_2d(x, z) * amplitude + _detail.get_noise_2d(x, z) * detail_amplitude
	# keep the area around the spawn gentle
	var d := sqrt(x * x + z * z)
	return h * (0.35 + 0.65 * smoothstep(0.0, 45.0, d))


## Fast bilinear lookup in the cached 1 m grid; falls back to get_height().
func sample_height(x: float, z: float) -> float:
	var gx := x + collision_half
	var gz := z + collision_half
	if gx < 0.0 or gz < 0.0 or gx >= _grid_w - 1 or gz >= _grid_w - 1:
		return get_height(x, z)
	var ix := int(gx)
	var iz := int(gz)
	var fx := gx - ix
	var fz := gz - iz
	var i := iz * _grid_w + ix
	var a := lerpf(_grid[i], _grid[i + 1], fx)
	var b := lerpf(_grid[i + _grid_w], _grid[i + _grid_w + 1], fx)
	return lerpf(a, b, fz)


func _build_collision() -> void:
	_grid_w = collision_half * 2 + 1
	_grid.resize(_grid_w * _grid_w)
	for iz in _grid_w:
		for ix in _grid_w:
			_grid[iz * _grid_w + ix] = get_height(ix - collision_half, iz - collision_half)
	var shape := HeightMapShape3D.new()
	shape.map_width = _grid_w
	shape.map_depth = _grid_w
	shape.map_data = _grid
	var body := StaticBody3D.new()
	body.name = "Collision"
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)


func _build_visual() -> void:
	var n := int(visual_size / visual_cell) + 1
	var half := visual_size * 0.5
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	for j in n:
		for i in n:
			var x := -half + i * visual_cell
			var z := -half + j * visual_cell
			heights[j * n + i] = sample_height(x, z)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	verts.resize(n * n)
	normals.resize(n * n)
	uvs.resize(n * n)
	for j in n:
		for i in n:
			var idx := j * n + i
			var x := -half + i * visual_cell
			var z := -half + j * visual_cell
			verts[idx] = Vector3(x, heights[idx], z)
			var hl := heights[j * n + maxi(i - 1, 0)]
			var hr := heights[j * n + mini(i + 1, n - 1)]
			var hd := heights[maxi(j - 1, 0) * n + i]
			var hu := heights[mini(j + 1, n - 1) * n + i]
			normals[idx] = Vector3(hl - hr, 2.0 * visual_cell, hd - hu).normalized()
			uvs[idx] = Vector2(float(i) / (n - 1), float(j) / (n - 1))
	var indices := PackedInt32Array()
	indices.resize((n - 1) * (n - 1) * 6)
	var k := 0
	for j in n - 1:
		for i in n - 1:
			var v00 := j * n + i
			var v10 := v00 + 1
			var v01 := v00 + n
			var v11 := v01 + 1
			indices[k] = v00; indices[k + 1] = v10; indices[k + 2] = v11
			indices[k + 3] = v00; indices[k + 4] = v11; indices[k + 5] = v01
			k += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.name = "Ground"
	mi.mesh = mesh
	var mat := ShaderMaterial.new()
	mat.shader = TERRAIN_SHADER
	mi.material_override = mat
	add_child(mi)
