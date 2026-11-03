class_name MemoryBuildContext
extends RefCounted
## Shared state for one MemoryWorldBuilder run: the spec, seeded RNG, the
## world being built, ground height, reserved floor space, budgets and the
## manifest that records what was actually constructed.

var spec: MemorySpec
var d: Dictionary
var world: MemoryWorld
var rng := RandomNumberGenerator.new()

var layout_kind: String
var interior: bool
var size: Vector3
var half: Vector2 # half extents on x/z
var wall_thickness: float = 0.5
## Height of the roof spring line / ceiling for interiors.
var ceiling: float = 0.0
## World-space centres of missing roof tiles (precipitation and light shafts).
var roof_holes: Array[Vector3] = []
var roof_cell: float = 4.0
## Shore layouts: water surface height and the shoreline z (land is z > shore_z).
var water_level: float = -INF
var shore_z: float = INF
## Pier deck footprint (x, z) and height; objects placed on it stand on the deck.
var pier: Rect2 = Rect2()
var pier_top: float = 0.0
## x positions of colonnades (keep pews out of them).
var column_xs: Array[float] = []

var light_budget: int = MemorySchema.MAX_LIGHTS
var shadow_budget: int = 2
var manifest: Dictionary = {}

var _noise := FastNoiseLite.new()
## Occupied floor circles: Vector3(x, z, radius).
var _occupied: Array[Vector3] = []


func _init(p_spec: MemorySpec) -> void:
	spec = p_spec
	d = p_spec.data
	rng.seed = int(d.seed)
	layout_kind = d.layout.kind
	interior = MemorySchema.is_interior(layout_kind)
	size = MemorySpec.vec3(d.layout.size, Vector3(30, 10, 30))
	half = Vector2(size.x, size.z) * 0.5
	ceiling = size.y
	_noise.seed = int(d.seed) % 100000
	_noise.frequency = 0.035
	_noise.fractal_octaves = 3
	manifest = {
		"layout": layout_kind, "interior": interior, "size": [size.x, size.y, size.z],
		"terrain": d.layout.terrain, "roof": d.architecture.roof.kind, "roof_tiles": 0, "roof_holes": 0,
		"columns": 0, "windows": 0, "object_counts": {}, "objects_total": 0,
		"objects_requested": p_spec.total_instances(), "placement_skipped": 0,
		"interactables": 0, "behaviors": {}, "lights": 0, "lights_requested": 0, "shadow_lights": 0,
		"weather": d.weather.kind, "weather_emitters": 0, "colliders": 0, "has_water": false,
		"time_of_day": d.lighting.time_of_day, "notes": [],
	}


## Ground height at a point. Interiors are flat at 0.
func ground_height(x: float, z: float) -> float:
	if interior:
		return 0.0
	var h := _terrain_raw(x, z)
	# Flatten a pad around the spawn so the player never starts on a slope.
	var spawn := spawn_position_xz()
	var pad := 1.0 - smoothstep(3.0, 9.0, Vector2(x, z).distance_to(spawn))
	if pad > 0.0:
		h = lerpf(h, _terrain_raw(spawn.x, spawn.y), pad)
	return h


func _terrain_raw(x: float, z: float) -> float:
	var h := 0.0
	match String(d.layout.terrain):
		"hills":
			h = _noise.get_noise_2d(x, z) * 4.5 + _noise.get_noise_2d(x * 3.1, z * 3.1) * 0.4
		"dunes":
			h = (sin(x * 0.11 + _noise.get_noise_2d(x, z) * 3.0) * 0.5 + 0.5) * 2.4 + _noise.get_noise_2d(x * 2.0, z * 2.0) * 0.4
		_:
			h = _noise.get_noise_2d(x * 2.0, z * 2.0) * 0.12
	if layout_kind == "shore" and z < shore_z + 4.0:
		h = lerpf(h, -1.0, smoothstep(shore_z + 4.0, shore_z - 10.0, z))
	return h


var _spawn_xz_cache: Variant = null


## Radius kept clear around the spawn; shrinks in small rooms.
func spawn_clearance() -> float:
	return clampf(minf(half.x, half.y) * 0.35, 0.8, 2.2)


## Height things stand on: the terrain, or the pier deck where there is one.
func surface_height(x: float, z: float) -> float:
	var h := ground_height(x, z)
	if pier.size != Vector2.ZERO and pier.has_point(Vector2(x, z)):
		return maxf(h, pier_top)
	return h


func spawn_position_xz() -> Vector2:
	if _spawn_xz_cache == null:
		var p: Variant = d.spawn.position
		if MemorySpec.has_vec(p):
			_spawn_xz_cache = Vector2(clampf(p[0], -half.x + 1.5, half.x - 1.5), clampf(p[2], -half.y + 1.5, half.y - 1.5))
		else:
			# Small rooms: stand nearer the back wall so the middle stays usable.
			var back := clampf(half.y * 0.35, 1.2, 2.6) if interior else 5.0
			_spawn_xz_cache = Vector2(0.0, half.y - back)
	return _spawn_xz_cache


func is_inside(x: float, z: float, margin: float = 0.0) -> bool:
	return absf(x) <= half.x - margin and absf(z) <= half.y - margin


func is_land(x: float, z: float) -> bool:
	return layout_kind != "shore" or z > shore_z + 1.0


func reserve(x: float, z: float, radius: float) -> void:
	_occupied.append(Vector3(x, z, radius))


func is_free(x: float, z: float, radius: float) -> bool:
	for c in _occupied:
		var dx := x - c.x
		var dz := z - c.y
		var rr := radius + c.z
		if dx * dx + dz * dz < rr * rr:
			return false
	return true


func note(text: String) -> void:
	(manifest.notes as Array).append(text)


func count(key: String, n: int = 1) -> void:
	manifest[key] = int(manifest.get(key, 0)) + n


## Adds a static collision box (in `parent` space) and counts it.
func collider_box(parent: Node3D, box_size: Vector3, pos: Vector3, rot_deg: Vector3 = Vector3.ZERO) -> StaticBody3D:
	count("colliders")
	return ProcGeo.static_box(parent, box_size, pos, rot_deg)


func collider_cylinder(parent: Node3D, radius: float, h: float, pos: Vector3) -> StaticBody3D:
	count("colliders")
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = h
	cs.shape = shape
	body.add_child(cs)
	parent.add_child(body)
	return body


## Box mesh from min/max corners with optional collision.
func box(parent: Node3D, from: Vector3, to: Vector3, mat: Material, collide: bool = true) -> MeshInstance3D:
	var mi := ProcGeo.box_minmax(parent, from, to, mat, false)
	if collide:
		collider_box(parent, (to - from).abs(), (from + to) * 0.5)
	return mi
