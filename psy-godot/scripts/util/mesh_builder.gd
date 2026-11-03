@tool
class_name MeshBuilder
extends RefCounted
## Accumulates boxes and cylinders into a single ArrayMesh with per-vertex
## colours. Used for merged procedural meshes (city buildings, grass, trees).

var _verts := PackedVector3Array()
var _normals := PackedVector3Array()
var _colors := PackedColorArray()
var _uvs := PackedVector2Array()
var _indices := PackedInt32Array()


func add_quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, color: Color) -> void:
	var base := _verts.size()
	_verts.append_array([a, b, c, d])
	_normals.append_array([n, n, n, n])
	_colors.append_array([color, color, color, color])
	_uvs.append_array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	# Godot uses clockwise winding for front faces.
	_indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])


func add_box(from: Vector3, to: Vector3, color: Color, skip_bottom: bool = true) -> void:
	var x0 := from.x; var y0 := from.y; var z0 := from.z
	var x1 := to.x; var y1 := to.y; var z1 := to.z
	# +Y
	add_quad(Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(x0, y1, z1), Vector3.UP, color)
	if not skip_bottom:
		add_quad(Vector3(x0, y0, z1), Vector3(x1, y0, z1), Vector3(x1, y0, z0), Vector3(x0, y0, z0), Vector3.DOWN, color)
	# +Z
	add_quad(Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3.BACK, color)
	# -Z
	add_quad(Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3.FORWARD, color)
	# +X
	add_quad(Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3.RIGHT, color)
	# -X
	add_quad(Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x0, y0, z1), Vector3(x0, y0, z0), Vector3.LEFT, color)


## Vertical cylinder standing on `base`. top_radius < 0 means same as radius.
func add_cylinder(base: Vector3, radius: float, height: float, color: Color, sides: int = 10,
		top_radius: float = -1.0, cap: bool = true) -> void:
	var tr := radius if top_radius < 0.0 else top_radius
	var top := base + Vector3(0, height, 0)
	var slope := (radius - tr) / maxf(height, 0.0001)
	for i in sides:
		var a0 := TAU * float(i) / sides
		var a1 := TAU * float(i + 1) / sides
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var n0 := (d0 + Vector3(0, slope, 0)).normalized()
		var n1 := (d1 + Vector3(0, slope, 0)).normalized()
		var vbase := _verts.size()
		_verts.append_array([top + d0 * tr, top + d1 * tr, base + d1 * radius, base + d0 * radius])
		_normals.append_array([n0, n1, n1, n0])
		_colors.append_array([color, color, color, color])
		_uvs.append_array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
		_indices.append_array([vbase, vbase + 2, vbase + 1, vbase, vbase + 3, vbase + 2])
		if cap and tr > 0.0:
			var cb := _verts.size()
			_verts.append_array([top, top + d0 * tr, top + d1 * tr])
			_normals.append_array([Vector3.UP, Vector3.UP, Vector3.UP])
			_colors.append_array([color, color, color])
			_uvs.append_array([Vector2(0.5, 0.5), Vector2(0, 0), Vector2(1, 0)])
			_indices.append_array([cb, cb + 1, cb + 2])


func vertex_count() -> int:
	return _verts.size()


func build(mesh: ArrayMesh = null) -> ArrayMesh:
	var out := mesh if mesh else ArrayMesh.new()
	if _verts.is_empty():
		return out
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _verts
	arrays[Mesh.ARRAY_NORMAL] = _normals
	arrays[Mesh.ARRAY_COLOR] = _colors
	arrays[Mesh.ARRAY_TEX_UV] = _uvs
	arrays[Mesh.ARRAY_INDEX] = _indices
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out
