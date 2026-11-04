@tool
class_name ProcGeo
extends RefCounted
## Small helpers for building placeholder geometry out of primitives.
## Everything returns the created node so callers can tweak it further.


static func box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material,
		rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = size
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


## Gives a BoxMesh / PlaneMesh about `per_metre` subdivisions per metre (capped),
## so vertex fields (breathing walls, sagging memory architecture) can bend it.
static func subdivide(mi: MeshInstance3D, per_metre: float, cap: int = 24) -> MeshInstance3D:
	if mi == null:
		return mi
	if mi.mesh is BoxMesh:
		var b := mi.mesh as BoxMesh
		b.subdivide_width = clampi(int(b.size.x * per_metre), 0, cap)
		b.subdivide_height = clampi(int(b.size.y * per_metre), 0, cap)
		b.subdivide_depth = clampi(int(b.size.z * per_metre), 0, cap)
	elif mi.mesh is PlaneMesh:
		var p := mi.mesh as PlaneMesh
		p.subdivide_width = clampi(int(p.size.x * per_metre), 0, cap)
		p.subdivide_depth = clampi(int(p.size.y * per_metre), 0, cap)
	return mi


## Box from world-axis-aligned min/max corners (in parent space).
static func box_minmax(parent: Node3D, from: Vector3, to: Vector3, mat: Material,
		collide: bool = false) -> MeshInstance3D:
	var size := (to - from).abs()
	var center := (from + to) * 0.5
	var mi := box(parent, size, center, mat)
	if collide:
		static_box(parent, size, center)
	return mi


static func cylinder(parent: Node3D, radius: float, height: float, pos: Vector3, mat: Material,
		rot_deg: Vector3 = Vector3.ZERO, sides: int = 16, top_radius: float = -1.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.bottom_radius = radius
	m.top_radius = radius if top_radius < 0.0 else top_radius
	m.height = height
	m.radial_segments = sides
	m.rings = 1
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


static func sphere(parent: Node3D, radius: float, pos: Vector3, mat: Material,
		scale_v: Vector3 = Vector3.ONE, segments: int = 16) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = segments
	m.rings = maxi(4, segments / 2)
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	mi.scale = scale_v
	parent.add_child(mi)
	return mi


static func plane(parent: Node3D, size: Vector2, pos: Vector3, mat: Material,
		rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := PlaneMesh.new()
	m.size = size
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


## Vertical quad facing +Z with UVs 0..1 (for paintings, backdrops).
static func quad(parent: Node3D, size: Vector2, pos: Vector3, mat: Material,
		rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := QuadMesh.new()
	m.size = size
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


static func static_box(parent: Node3D, size: Vector3, pos: Vector3,
		rot_deg: Vector3 = Vector3.ZERO) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
	body.rotation_degrees = rot_deg
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	parent.add_child(body)
	return body


static func node(parent: Node3D, node_name: String, pos: Vector3 = Vector3.ZERO,
		rot_deg: Vector3 = Vector3.ZERO) -> Node3D:
	var n := Node3D.new()
	n.name = node_name
	n.position = pos
	n.rotation_degrees = rot_deg
	parent.add_child(n)
	return n
