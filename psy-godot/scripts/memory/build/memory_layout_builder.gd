class_name MemoryLayoutBuilder
extends RefCounted
## Builds the navigable shell of a memory: floor/terrain, walls with window
## openings, roofs (with holes), colonnades, caves, water and boundaries.
## Layout space: centred on the origin, floor at y = 0, -z is the far end.

const STYLE_MATERIALS := {
	"gothic": ["stone", "stone", "stone"],
	"victorian": ["victorian_wallpaper", "victorian_floor", "plaster"],
	"rustic": ["wood", "wood", "dark_wood"],
	"industrial": ["brick", "concrete", "metal"],
	"ruined": ["stone", "dirt", "stone"],
	"modern": ["concrete", "tile", "concrete"],
	"natural": ["moss", "dirt", "stone"],
}


static func build(ctx: MemoryBuildContext) -> void:
	var r := ProcGeo.node(ctx.world, "Layout")
	if ctx.layout_kind == "cave":
		_build_cave(ctx, r)
	elif ctx.interior:
		_build_interior(ctx, r)
	else:
		_build_exterior(ctx, r)
	_prepare_for_decay(r)


## Milestone 4: architecture is subdivided (about one vertex row per metre)
## so the deformation field can bend it, and flagged with the
## memory_architecture instance uniform so only walls, floors and roofs (not
## objects) take on the Victorian room's patterns as the room merges in.
static func _prepare_for_decay(r: Node3D) -> void:
	for n in r.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		ProcGeo.subdivide(mi, 1.0, 24)
		mi.set_instance_shader_parameter(&"memory_architecture", 1.0)


static func style_material(ctx: MemoryBuildContext, slot: int) -> String:
	var mats: Array = STYLE_MATERIALS.get(ctx.d.architecture.style, STYLE_MATERIALS.gothic)
	return mats[slot]


# --- Interiors ----------------------------------------------------------------------

static func _build_interior(ctx: MemoryBuildContext, r: Node3D) -> void:
	var arch: Dictionary = ctx.d.architecture
	var wall_mat := MemoryMaterials.get_mat(arch.wall_material, style_material(ctx, 0))
	var floor_mat := MemoryMaterials.get_mat(arch.floor_material, style_material(ctx, 1))
	var hx := ctx.half.x
	var hz := ctx.half.y
	var h := ctx.size.y
	var t := 0.6 if ctx.layout_kind == "hall" else 0.3
	ctx.wall_thickness = t

	ctx.box(r, Vector3(-hx - t, -0.4, -hz - t), Vector3(hx + t, 0.0, hz + t), floor_mat)

	var win: Dictionary = arch.windows
	var glass := _glass_material(ctx)
	var openings: Array = []
	if win.style != "none" and int(win.per_side) > 0:
		var n := int(win.per_side)
		var spacing := 2.0 * hz / n
		var ww := minf(spacing * 0.45, 3.0)
		if win.style == "slit":
			ww = minf(ww, 0.5)
		var y0 := clampf(h * 0.22, 0.9, 3.0)
		var y1 := minf(h - 0.5, y0 + (ww * 1.2 if win.style == "square" else maxf(ww * 2.4, (h - y0) * 0.65)))
		for i in n:
			var zc := -hz + spacing * (i + 0.5)
			# Keep the spawn end solid so the entry frame has a wall behind it.
			openings.append([zc - ww * 0.5, zc + ww * 0.5, y0, y1])
	for side: float in [-1.0, 1.0]:
		_long_wall(ctx, r, side, wall_mat, glass, openings)
	# Far end: one large window in halls with windows (a rose window, roughly).
	var far_opening: Array = []
	if ctx.layout_kind == "hall" and not openings.is_empty():
		var s := minf(ctx.size.x * 0.3, h * 0.35)
		far_opening = [-s * 0.5, s * 0.5, h * 0.42, h * 0.42 + s]
	_cross_wall(ctx, r, -hz - t, -hz, wall_mat, glass, far_opening)
	_cross_wall(ctx, r, hz, hz + t, wall_mat, glass, [])

	_build_columns(ctx, r, wall_mat)
	_build_roof(ctx, r)


static func _glass_material(ctx: MemoryBuildContext) -> Material:
	var win: Dictionary = ctx.d.architecture.windows
	var tod: String = ctx.d.lighting.time_of_day
	var bright := {"dawn": 1.2, "day": 2.0, "dusk": 1.0, "night": 0.25, "void": 0.08}.get(tod, 1.0) as float
	if win.stained:
		var c := MemorySpec.col(win.glow_color, Color(0.55, 0.25, 0.65))
		return MemoryMaterials.glow(c, 1.6 * bright, true)
	return MemoryMaterials.glow(Color(0.55, 0.6, 0.68), 0.6 * bright, false)


## Wall running along z on the given side (x = ±half), with window openings.
static func _long_wall(ctx: MemoryBuildContext, r: Node3D, side: float, mat: Material, glass: Material, openings: Array) -> void:
	var hx := ctx.half.x
	var hz := ctx.half.y
	var t := ctx.wall_thickness
	var h := ctx.size.y
	var x0 := hx if side > 0.0 else -hx - t
	var x1 := x0 + t
	var z := -hz - t
	for o: Array in openings:
		ctx.box(r, Vector3(x0, 0, z), Vector3(x1, h, o[0]), mat)
		ctx.box(r, Vector3(x0, 0, o[0]), Vector3(x1, o[2], o[1]), mat)
		ctx.box(r, Vector3(x0, o[3], o[0]), Vector3(x1, h, o[1]), mat)
		var size := Vector2(o[1] - o[0], o[3] - o[2])
		var center := Vector3((x0 + x1) * 0.5, (o[2] + o[3]) * 0.5, (o[0] + o[1]) * 0.5)
		ProcGeo.quad(r, size, center, glass, Vector3(0, -90.0 * side, 0))
		ctx.collider_box(r, Vector3(t, size.y, size.x), center)
		ctx.count("windows")
		z = o[1]
	ctx.box(r, Vector3(x0, 0, z), Vector3(x1, h, hz + t), mat)


## Wall running along x between z0 and z1, with an optional opening [x0, x1, y0, y1].
static func _cross_wall(ctx: MemoryBuildContext, r: Node3D, z0: float, z1: float, mat: Material, glass: Material, o: Array) -> void:
	var hx := ctx.half.x
	var h := ctx.size.y
	if o.is_empty():
		ctx.box(r, Vector3(-hx, 0, z0), Vector3(hx, h, z1), mat)
		return
	ctx.box(r, Vector3(-hx, 0, z0), Vector3(o[0], h, z1), mat)
	ctx.box(r, Vector3(o[1], 0, z0), Vector3(hx, h, z1), mat)
	ctx.box(r, Vector3(o[0], 0, z0), Vector3(o[1], o[2], z1), mat)
	ctx.box(r, Vector3(o[0], o[3], z0), Vector3(o[1], h, z1), mat)
	var size := Vector2(o[1] - o[0], o[3] - o[2])
	var center := Vector3((o[0] + o[1]) * 0.5, (o[2] + o[3]) * 0.5, (z0 + z1) * 0.5)
	ProcGeo.quad(r, size, center, glass)
	ctx.collider_box(r, Vector3(size.x, size.y, absf(z1 - z0)), center)
	ctx.count("windows")


static func _build_columns(ctx: MemoryBuildContext, r: Node3D, wall_mat: Material) -> void:
	var cols: Dictionary = ctx.d.architecture.columns
	var rows := int(cols.rows)
	if rows <= 0:
		return
	var mat := MemoryMaterials.get_mat(cols.material, ctx.d.architecture.wall_material if ctx.d.architecture.wall_material != "default" else style_material(ctx, 0))
	if mat == null:
		mat = wall_mat
	var w := ctx.size.x
	var xs: Array[float] = []
	match rows:
		1: xs = [0.0]
		2: xs = [-0.28 * w, 0.28 * w]
		3: xs = [-0.33 * w, 0.0, 0.33 * w]
		_: xs = [-0.36 * w, -0.14 * w, 0.14 * w, 0.36 * w]
	if ctx.layout_kind in ["corridor", "room"]:
		xs = [-(ctx.half.x - 0.7), ctx.half.x - 0.7]
	ctx.column_xs = xs
	var hz := ctx.half.y
	var per_row := int(cols.per_row)
	if per_row <= 0:
		per_row = maxi(2, int(2.0 * hz / 5.5))
	var z_from := -hz + 3.0
	var z_to := hz - 4.5
	var h := ctx.size.y if ctx.interior else minf(ctx.size.y, 8.0)
	for x in xs:
		for i in per_row:
			var z := lerpf(z_from, z_to, float(i) / maxf(1.0, per_row - 1))
			if not ctx.is_free(x, z, 0.6):
				continue
			ProcGeo.box(r, Vector3(1.1, 0.5, 1.1), Vector3(x, 0.25, z), mat)
			ProcGeo.cylinder(r, 0.42, h - 1.0, Vector3(x, 0.5 + (h - 1.0) * 0.5, z), mat, Vector3.ZERO, 14)
			ProcGeo.box(r, Vector3(1.0, 0.5, 1.0), Vector3(x, h - 0.25, z), mat)
			ctx.collider_cylinder(r, 0.55, h, Vector3(x, h * 0.5, z))
			ctx.reserve(x, z, 0.9)
			ctx.count("columns")


# --- Roofs --------------------------------------------------------------------------

## Height of the roof profile at x (for end-wall fills).
static func _profile_points(ctx: MemoryBuildContext, kind: String) -> PackedVector2Array:
	var hx := ctx.half.x
	var h := ctx.size.y
	var pts := PackedVector2Array()
	match kind:
		"vaulted", "broken":
			var rise := minf(ctx.size.x * 0.4, 10.0)
			var ns := 10
			for i in ns + 1:
				var a := PI * float(i) / ns
				pts.append(Vector2(-hx * cos(a), h + rise * sin(a)))
		"gabled":
			var rise := ctx.size.x * 0.3
			for i in 7:
				var x := lerpf(-hx, hx, float(i) / 6.0)
				pts.append(Vector2(x, h + rise * (1.0 - absf(x) / hx)))
		_:
			var nx := maxi(2, ceili(2.0 * hx / ctx.roof_cell))
			for i in nx + 1:
				pts.append(Vector2(lerpf(-hx, hx, float(i) / nx), h))
	return pts


static func _build_roof(ctx: MemoryBuildContext, r: Node3D) -> void:
	var roof: Dictionary = ctx.d.architecture.roof
	var kind: String = roof.kind
	if kind == "none":
		return
	var mat := MemoryMaterials.get_mat(roof.material, style_material(ctx, 2))
	var holes: float = roof.holes
	var hz := ctx.half.y
	var t := ctx.wall_thickness
	ctx.roof_cell = 4.0 if ctx.layout_kind == "hall" else 3.0
	var pts := _profile_points(ctx, kind)
	var nz := maxi(1, ceili(2.0 * (hz + t) / ctx.roof_cell))
	var cz := 2.0 * (hz + t) / nz
	var spawn := ctx.spawn_position_xz()
	var rr := ProcGeo.node(r, "Roof")
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var mid := (a + b) * 0.5
		var seg_len := a.distance_to(b) + 0.06
		var ang := rad_to_deg(atan2(b.y - a.y, b.x - a.x))
		var edge := i == 0 or i == pts.size() - 2
		for j in nz:
			var zc := -hz - t + cz * (j + 0.5)
			var above_spawn := absf(zc - spawn.y) < cz and absf(mid.x - spawn.x) < 3.0
			if holes > 0.0 and not edge and not above_spawn and ctx.rng.randf() < holes:
				ctx.roof_holes.append(Vector3(mid.x, mid.y, zc))
				continue
			ProcGeo.box(rr, Vector3(seg_len, 0.45, cz + 0.02), Vector3(mid.x, mid.y + 0.2, zc), mat, Vector3(0, 0, ang))
			ctx.count("roof_tiles")
	ctx.manifest.roof_holes = ctx.roof_holes.size()
	# End-wall fills above the wall line (the tympanum of a vault or gable).
	if kind != "flat":
		var strips := 14
		for k in strips:
			var x0 := lerpf(-ctx.half.x, ctx.half.x, float(k) / strips)
			var x1 := lerpf(-ctx.half.x, ctx.half.x, float(k + 1) / strips)
			var top := _profile_y(pts, (x0 + x1) * 0.5)
			if top <= ctx.size.y + 0.05:
				continue
			for zw: Array in [[-hz - t, -hz], [hz, hz + t]]:
				ProcGeo.box_minmax(rr, Vector3(x0, ctx.size.y, zw[0]), Vector3(x1, top + 0.3, zw[1]), mat)
	else:
		# Low flat ceilings get collision so jumping never clips through them.
		ctx.collider_box(rr, Vector3(ctx.size.x + 2.0 * t, 0.4, 2.0 * (hz + t)), Vector3(0, ctx.size.y + 0.2, 0))
	_build_debris(ctx, r)


static func _profile_y(pts: PackedVector2Array, x: float) -> float:
	for i in pts.size() - 1:
		if x >= pts[i].x and x <= pts[i + 1].x:
			var t := inverse_lerp(pts[i].x, pts[i + 1].x, x)
			return lerpf(pts[i].y, pts[i + 1].y, t)
	return pts[pts.size() - 1].y


## Fallen masonry under some of the roof holes (structural, not a spec object).
static func _build_debris(ctx: MemoryBuildContext, r: Node3D) -> void:
	if ctx.roof_holes.is_empty():
		return
	var mat := MemoryMaterials.get_mat(ctx.d.architecture.roof.material, style_material(ctx, 2))
	var placed := 0
	for hole in ctx.roof_holes:
		if placed >= 8 or ctx.rng.randf() > 0.45:
			continue
		if not ctx.is_inside(hole.x, hole.z, 1.5) or not ctx.is_free(hole.x, hole.z, 1.0):
			continue
		var pile := ProcGeo.node(r, "Debris")
		pile.position = Vector3(hole.x, 0, hole.z)
		for k in ctx.rng.randi_range(4, 8):
			var s := Vector3(ctx.rng.randf_range(0.3, 1.0), ctx.rng.randf_range(0.15, 0.4), ctx.rng.randf_range(0.3, 0.8))
			var p := Vector3(ctx.rng.randf_range(-0.9, 0.9), s.y * 0.4, ctx.rng.randf_range(-0.9, 0.9))
			ProcGeo.box(pile, s, p, mat, Vector3(ctx.rng.randf_range(-25, 25), ctx.rng.randf_range(0, 180), ctx.rng.randf_range(-25, 25)))
		ctx.collider_box(pile, Vector3(1.6, 0.35, 1.6), Vector3(0, 0.17, 0))
		ctx.reserve(hole.x, hole.z, 1.1)
		ctx.count("debris")
		placed += 1


# --- Caves --------------------------------------------------------------------------

static func _build_cave(ctx: MemoryBuildContext, r: Node3D) -> void:
	var rock := MemoryMaterials.get_mat(ctx.d.architecture.wall_material, "stone", "#3a3632")
	var floor_mat := MemoryMaterials.get_mat(ctx.d.architecture.floor_material, "dirt")
	var hx := ctx.half.x
	var hz := ctx.half.y
	var h := ctx.size.y
	ctx.box(r, Vector3(-hx - 4, -0.5, -hz - 4), Vector3(hx + 4, 0, hz + 4), floor_mat)
	_invisible_bounds(ctx, r, h + 4.0)
	var step := 3.2
	for side in 4:
		var length := 2.0 * (hx if side < 2 else hz)
		var n := ceili(length / step)
		for i in n + 1:
			var u := -length * 0.5 + length * float(i) / n
			for tier in 2:
				var rad := ctx.rng.randf_range(2.0, 3.4)
				var y := 1.0 if tier == 0 else h * 0.62
				var p: Vector3
				match side:
					0: p = Vector3(u, y, -hz - rad * 0.55)
					1: p = Vector3(u, y, hz + rad * 0.55)
					2: p = Vector3(-hx - rad * 0.55, y, u)
					_: p = Vector3(hx + rad * 0.55, y, u)
				var sc := Vector3(ctx.rng.randf_range(0.8, 1.2), ctx.rng.randf_range(0.8, 1.3), ctx.rng.randf_range(0.8, 1.2))
				ProcGeo.sphere(r, rad, p, rock, sc, 10)
	# Ceiling.
	var cell := 6.0
	var x := -hx
	while x <= hx + 0.1:
		var z := -hz
		while z <= hz + 0.1:
			var rad := ctx.rng.randf_range(3.5, 5.0)
			ProcGeo.sphere(r, rad, Vector3(x, h + rad * 0.25, z), rock, Vector3(1.0, 0.45, 1.0), 10)
			z += cell
		x += cell
	# Stalactites.
	for i in 14:
		var px := ctx.rng.randf_range(-hx + 1, hx - 1)
		var pz := ctx.rng.randf_range(-hz + 1, hz - 3)
		var drop := ctx.rng.randf_range(0.8, 2.6)
		ProcGeo.cylinder(r, 0.25, drop, Vector3(px, h - drop * 0.5 + 0.3, pz), rock, Vector3(180, 0, 0), 7, 0.0)
	ctx.collider_box(r, Vector3(2 * hx + 8, 0.5, 2 * hz + 8), Vector3(0, h + 0.6, 0))


# --- Exteriors ----------------------------------------------------------------------

static func _build_exterior(ctx: MemoryBuildContext, r: Node3D) -> void:
	if ctx.layout_kind == "shore":
		ctx.shore_z = -ctx.half.y * 0.15
		ctx.water_level = -0.35
	var ground_default := "grass"
	match ctx.layout_kind:
		"courtyard": ground_default = "stone"
		"shore": ground_default = "sand"
	if ctx.d.weather.kind == "snow":
		ground_default = "snow"
	var ground := MemoryMaterials.get_mat(ctx.d.layout.ground_material, ground_default)
	_terrain_mesh(ctx, r, ground)
	_terrain_collision(ctx, r)
	_invisible_bounds(ctx, r, 40.0)
	if ctx.layout_kind == "courtyard":
		_courtyard_walls(ctx, r)
	if ctx.layout_kind == "shore":
		_water(ctx, r)
		_pier(ctx, r)
	if int(ctx.d.architecture.columns.rows) > 0:
		_build_columns(ctx, r, ground)


static func _terrain_mesh(ctx: MemoryBuildContext, r: Node3D, mat: Material) -> void:
	var margin := 110.0
	var step := 3.0
	var x0 := -ctx.half.x - margin
	var z0 := -ctx.half.y - margin
	var nx := ceili((2.0 * ctx.half.x + 2.0 * margin) / step)
	var nz := ceili((2.0 * ctx.half.y + 2.0 * margin) / step)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var e := 0.75
	for iz in nz + 1:
		for ix in nx + 1:
			var x := x0 + ix * step
			var z := z0 + iz * step
			verts.append(Vector3(x, ctx.ground_height(x, z), z))
			var n := Vector3(ctx.ground_height(x - e, z) - ctx.ground_height(x + e, z), 2.0 * e,
					ctx.ground_height(x, z - e) - ctx.ground_height(x, z + e))
			normals.append(n.normalized())
			uvs.append(Vector2(x, z) * 0.1)
	for iz in nz:
		for ix in nx:
			var a := iz * (nx + 1) + ix
			var b := a + 1
			var c := a + nx + 2
			var dd := a + nx + 1
			idx.append_array([a, b, c, a, c, dd])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.name = "Terrain"
	mi.mesh = mesh
	mi.material_override = mat
	r.add_child(mi)


static func _terrain_collision(ctx: MemoryBuildContext, r: Node3D) -> void:
	var w := 2 * ceili(ctx.half.x + 6.0) + 1
	var dpt := 2 * ceili(ctx.half.y + 6.0) + 1
	var data := PackedFloat32Array()
	data.resize(w * dpt)
	for iz in dpt:
		var z := float(iz) - (dpt - 1) * 0.5
		for ix in w:
			var x := float(ix) - (w - 1) * 0.5
			data[iz * w + ix] = ctx.ground_height(x, z)
	var shape := HeightMapShape3D.new()
	shape.map_width = w
	shape.map_depth = dpt
	shape.map_data = data
	var body := StaticBody3D.new()
	body.name = "TerrainBody"
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	r.add_child(body)
	ctx.count("colliders")


static func _invisible_bounds(ctx: MemoryBuildContext, r: Node3D, h: float) -> void:
	var hx := ctx.half.x
	var hz := ctx.half.y
	var t := 1.0
	ctx.collider_box(r, Vector3(2 * hx + 4 * t, h, t), Vector3(0, h * 0.5 - 6.0, -hz - t * 0.5))
	ctx.collider_box(r, Vector3(2 * hx + 4 * t, h, t), Vector3(0, h * 0.5 - 6.0, hz + t * 0.5))
	ctx.collider_box(r, Vector3(t, h, 2 * hz + 4 * t), Vector3(-hx - t * 0.5, h * 0.5 - 6.0, 0))
	ctx.collider_box(r, Vector3(t, h, 2 * hz + 4 * t), Vector3(hx + t * 0.5, h * 0.5 - 6.0, 0))


static func _courtyard_walls(ctx: MemoryBuildContext, r: Node3D) -> void:
	var mat := MemoryMaterials.get_mat(ctx.d.architecture.wall_material, style_material(ctx, 0))
	var hx := ctx.half.x
	var hz := ctx.half.y
	var h := ctx.size.y
	var t := 0.8
	var low := -3.0
	ctx.box(r, Vector3(-hx - t, low, -hz - t), Vector3(-6.0, h, -hz), mat)
	ctx.box(r, Vector3(6.0, low, -hz - t), Vector3(hx + t, h, -hz), mat)
	ctx.box(r, Vector3(-6.0, 4.5, -hz - t), Vector3(6.0, h, -hz), mat)
	# The gate opens onto nothing.
	ProcGeo.box_minmax(r, Vector3(-6.0, low, -hz - t - 0.05), Vector3(6.0, 4.5, -hz - t), MemoryMaterials.void_mat())
	ctx.collider_box(r, Vector3(12.0, 8.0, t), Vector3(0, 1.0, -hz - t * 0.5))
	ctx.box(r, Vector3(-hx - t, low, hz), Vector3(hx + t, h, hz + t), mat)
	ctx.box(r, Vector3(-hx - t, low, -hz), Vector3(-hx, h, hz), mat)
	ctx.box(r, Vector3(hx, low, -hz), Vector3(hx + t, h, hz), mat)


static func _water(ctx: MemoryBuildContext, r: Node3D) -> void:
	var near := ctx.shore_z + 6.0
	var far := -ctx.half.y - 160.0
	var pm := PlaneMesh.new()
	pm.size = Vector2(2.0 * ctx.half.x + 320.0, near - far)
	pm.subdivide_width = 48
	pm.subdivide_depth = 48
	var mi := MeshInstance3D.new()
	mi.name = "Water"
	mi.mesh = pm
	mi.material_override = MemoryMaterials.get_mat("water")
	mi.position = Vector3(0, ctx.water_level, (near + far) * 0.5)
	r.add_child(mi)
	ctx.manifest.has_water = true


static func _pier(ctx: MemoryBuildContext, r: Node3D) -> void:
	var wood := MemoryMaterials.get_mat("wood", "wood", "#6b5a48")
	var x := ctx.half.x * 0.25
	var z_start := ctx.shore_z + 4.0
	var z_end := maxf(ctx.shore_z - 18.0, -ctx.half.y + 2.0)
	var top := maxf(ctx.ground_height(x, z_start), ctx.water_level + 0.3) + 0.04
	ctx.box(r, Vector3(x - 1.2, top - 0.15, z_end), Vector3(x + 1.2, top, z_start), wood)
	ctx.pier = Rect2(x - 1.2, z_end, 2.4, z_start - z_end)
	ctx.pier_top = top
	var z := z_start
	while z > z_end:
		for sx: float in [-1.1, 1.1]:
			ProcGeo.cylinder(r, 0.1, 2.4, Vector3(x + sx, top - 1.2, z), wood, Vector3.ZERO, 6)
		z -= 2.5
	ctx.reserve(x, (z_start + z_end) * 0.5, 0.0)
	ctx.note("pier at x=%.1f from z=%.1f to %.1f" % [x, z_start, z_end])
