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
	if not ctx.zone_map.is_empty():
		_build_zones(ctx, r)
	elif ctx.layout_kind == "cave":
		_build_cave(ctx, r)
	elif ctx.interior:
		_build_interior(ctx, r)
	else:
		_build_exterior(ctx, r)
	_prepare_for_decay(r)
	if (not ctx.zone_map.is_empty() and _has_open_zone(ctx)) or (not ctx.interior and ctx.layout_kind != "cave"):
		_build_horizon(ctx, r)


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
	var wall_mat := MemoryMaterials.get_mat(arch.wall_material, style_material(ctx, 0), arch.wall_color)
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
	var cut_dicts: Array = []
	for o: Array in openings:
		cut_dicts.append({"u0": float(o[0]), "u1": float(o[1]), "y0": float(o[2]), "y1": float(o[3])})
	ctx.single_wall_cuts["west"] = cut_dicts
	ctx.single_wall_cuts["east"] = cut_dicts
	# Far end: one large window in halls with windows (a rose window, roughly).
	var far_opening: Array = []
	if ctx.layout_kind == "hall" and not openings.is_empty():
		var s := minf(ctx.size.x * 0.3, h * 0.35)
		far_opening = [-s * 0.5, s * 0.5, h * 0.42, h * 0.42 + s]
		ctx.single_wall_cuts["north"] = [{"u0": float(far_opening[0]), "u1": float(far_opening[1]), "y0": float(far_opening[2]), "y1": float(far_opening[3])}]
	_cross_wall(ctx, r, -hz - t, -hz, wall_mat, glass, far_opening)
	_cross_wall(ctx, r, hz, hz + t, wall_mat, glass, [])
	_add_room_trim(ctx, r, Vector3.ZERO, hx, hz, h, t, true, wall_mat)

	_build_columns(ctx, r, wall_mat)
	_build_roof(ctx, r)


static func _glass_material(ctx: MemoryBuildContext) -> Material:
	var win: Dictionary = ctx.d.architecture.windows
	var tod: String = "day" if ctx.d.lighting.day_night_cycle else ctx.d.lighting.time_of_day
	var bright := {"dawn": 1.2, "day": 2.0, "dusk": 1.0, "night": 0.25, "void": 0.08}.get(tod, 1.0) as float
	var color := MemorySpec.col(win.glow_color, Color(0.55, 0.25, 0.65)) if win.stained else Color(0.55, 0.6, 0.68)
	var energy := (1.6 if win.stained else 0.6) * bright
	var glass := MemoryMaterials.glow(color, energy, win.stained)
	if ctx.d.lighting.day_night_cycle:
		glass = glass.duplicate() as ShaderMaterial
		ctx.world.cycling_glass = glass
		ctx.world.day_glass_energy = energy
	return glass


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
		_window_trim(r, center, size, false, t)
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
	_window_trim(r, center, size, true, absf(z1 - z0))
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


# --- Multi-zone connected architecture (Schema v2) -----------------------------------

static func _build_zones(ctx: MemoryBuildContext, r: Node3D) -> void:
	var t := 0.28
	ctx.wall_thickness = t
	var glass := _glass_material(ctx)
	var reciprocal := _collect_reciprocal_portals(ctx)
	var zones_raw: Array = (ctx.d.layout as Dictionary).get("zones", [])
	# If any zone is open sky, add subtle perimeter ground plane underneath so horizon reads cleanly.
	var any_open := false
	for z: Dictionary in zones_raw:
		if bool(z.get("open_sky", false)) or str(z.get("roof_kind", "")) == "open":
			any_open = true
			break
	if any_open:
		var gmat := MemoryMaterials.get_mat(ctx.d.layout.ground_material, "grass")
		ProcGeo.plane(r, Vector2(ctx.size.x + 240.0, ctx.size.z + 240.0), Vector3(0, -0.36, 0), gmat)

	for zi in zones_raw.size():
		var z: Dictionary = zones_raw[zi]
		var zid := str(z.get("id", ""))
		var zc := MemorySpec.vec3(z.get("center"), Vector3.ZERO)
		var zs := MemorySpec.vec3(z.get("size"), Vector3(10, 4, 10))
		var hx := zs.x * 0.5
		var hz := zs.z * 0.5
		var h := zs.y
		var floor_mat := MemoryMaterials.get_mat(str(z.get("floor_material", "default")),
				ctx.d.architecture.floor_material if ctx.d.architecture.floor_material != "default" else style_material(ctx, 1))
		var wall_color := str(z.get("wall_color", ""))
		if wall_color == "":
			wall_color = ctx.d.architecture.wall_color
		var wall_mat := MemoryMaterials.get_mat(str(z.get("wall_material", "default")),
				ctx.d.architecture.wall_material if ctx.d.architecture.wall_material != "default" else style_material(ctx, 0), wall_color)
		var ceil_mat := MemoryMaterials.get_mat(str(z.get("ceiling_material", "default")), style_material(ctx, 2))
		var zr := ProcGeo.node(r, "Zone_%s" % zid)

		# Floor slab
		ctx.box(zr, Vector3(zc.x - hx - t, zc.y - 0.35, zc.z - hz - t), Vector3(zc.x + hx + t, zc.y, zc.z + hz + t), floor_mat)

		# Optional water basin inside the zone (stone fountain curb in gardens/halls, flush puddle on modern/asphalt floors)
		var wp: Array = z.get("water_patch", [0.0, 0.0, 0.0, 0.0])
		if wp.size() == 4 and float(wp[2]) > 0.25 and float(wp[3]) > 0.25:
			var px := zc.x + float(wp[0])
			var pz := zc.z + float(wp[1])
			var pw := minf(float(wp[2]), zs.x - 1.0)
			var pd := minf(float(wp[3]), zs.z - 1.0)
			var use_curb := str(z.get("floor_material", "default")) in ["stone", "cobblestone", "moss", "marble", "terrazzo"]
			if use_curb:
				var curb := MemoryMaterials.get_mat("stone")
				ProcGeo.box(zr, Vector3(pw + 0.24, 0.14, 0.12), Vector3(px, zc.y + 0.07, pz - pd * 0.5 - 0.06), curb)
				ProcGeo.box(zr, Vector3(pw + 0.24, 0.14, 0.12), Vector3(px, zc.y + 0.07, pz + pd * 0.5 + 0.06), curb)
				ProcGeo.box(zr, Vector3(0.12, 0.14, pd), Vector3(px - pw * 0.5 - 0.06, zc.y + 0.07, pz), curb)
				ProcGeo.box(zr, Vector3(0.12, 0.14, pd), Vector3(px + pw * 0.5 + 0.06, zc.y + 0.07, pz), curb)
			ProcGeo.plane(zr, Vector2(pw, pd), Vector3(px, zc.y + (0.05 if use_curb else 0.015), pz), MemoryMaterials.get_mat("water"))
			ctx.manifest.has_water = true

		# Optional interior/courtyard grass tufts
		var gd := float(z.get("grass_density", 0.0))
		if gd > 0.05:
			_zone_grass(ctx, zr, zc, hx, hz, gd)

		# Walls with portals + windows
		var is_open := bool(z.get("open_sky", false))
		var wall_h := minf(h, 2.6) if is_open else h
		var win_n := int(z.get("windows_per_wall", 1)) if not is_open else 0
		var zone_cuts: Dictionary = {}
		for wside: String in MemorySchema.ZONE_WALLS:
			var span := zs.x if (wside == "north" or wside == "south") else zs.z
			var cuts: Array = []
			for pt: Dictionary in z.get("portals", []):
				if str(pt.get("wall", "")) == wside:
					cuts.append(_clamp_cut(float(pt.get("offset", 0.0)), float(pt.get("width", 2.2)), float(pt.get("height", 2.6)), span, wall_h, str(pt.get("style", "doorway"))))
			for rcut: Dictionary in reciprocal.get(zid + "|" + wside, []):
				cuts.append(_clamp_cut(float(rcut.offset), float(rcut.width), float(rcut.height), span, wall_h, str(rcut.style)))
			if cuts.is_empty() and win_n > 0 and span >= 4.0 and wall_h >= 2.6:
				# Keep southern back wall behind player spawn solid on the first zone
				if not (zi == 0 and wside == "south"):
					var wn := mini(win_n, int(floor(span / 3.5)))
					for wi in wn:
						var off := -span * 0.5 + span * (float(wi) + 0.5) / wn
						cuts.append({"u0": off - 0.75, "u1": off + 0.75, "y0": 1.0, "y1": minf(wall_h - 0.45, 2.55), "style": "window"})
			cuts = _merge_cuts(cuts, span)
			zone_cuts[wside] = cuts
			# Keep courtyard exterior sides without portals as low parapet walls (1.15m) so trees, sky,
			# and distant horizon silhouettes remain visible while full-height colliders still bound the player.
			var has_portal := false
			for c: Dictionary in cuts:
				if str(c.get("style", "")) != "window":
					has_portal = true
					break
			var side_h := wall_h if (not is_open or has_portal) else minf(wall_h, 1.15)
			_build_zone_wall(ctx, zr, zc, hx, hz, side_h, t, wside, cuts, wall_mat, glass)
			if is_open and side_h < h:
				var horiz := (wside == "north" or wside == "south")
				var fixed := (zc.z - hz - t * 0.5) if wside == "north" else (zc.z + hz + t * 0.5) if wside == "south" else (zc.x - hx - t * 0.5) if wside == "west" else (zc.x + hx + t * 0.5)
				var extra_h := (h + 1.0) - side_h
				var cpos := Vector3(zc.x, zc.y + side_h + extra_h * 0.5, fixed) if horiz else Vector3(fixed, zc.y + side_h + extra_h * 0.5, zc.z)
				ctx.collider_box(zr, Vector3((hx + t) * 2.0, extra_h, t) if horiz else Vector3(t, extra_h, (hz + t) * 2.0), cpos)
		if ctx.zone_map.has(zid):
			(ctx.zone_map[zid] as Dictionary)["wall_cuts"] = zone_cuts
		_add_room_trim(ctx, zr, zc, hx, hz, wall_h, t, not is_open, wall_mat)

		# Roof / Ceiling
		var rkind := str(z.get("roof_kind", "open" if is_open else "flat"))
		if is_open or rkind == "open":
			continue
		if rkind == "flat" and minf(zs.x, zs.z) >= 5.0:
			_add_ceiling_beams(zr, zc, hx, hz, h, t)
		_build_zone_roof(ctx, zr, zc, hx, hz, h, t, rkind, ceil_mat, wall_mat)
		ctx.count("zone_built")


static func _collect_reciprocal_portals(ctx: MemoryBuildContext) -> Dictionary:
	var out: Dictionary = {}
	var opp := {"north": "south", "south": "north", "east": "west", "west": "east"}
	for zid: String in ctx.zone_map:
		var zinfo: Dictionary = ctx.zone_map[zid]
		var zc: Vector3 = zinfo.center
		var zh: Vector2 = zinfo.half
		for pt: Dictionary in (zinfo.raw as Dictionary).get("portals", []):
			var tz := str(pt.get("to_zone", ""))
			if not ctx.zone_map.has(tz):
				continue
			var target: Dictionary = ctx.zone_map[tz]
			var tc: Vector3 = target.center
			var th: Vector2 = target.half
			var wside := str(pt.get("wall", "north"))
			var rev: String = opp.get(wside, "south")
			var dist := 999.0
			var mapped_off := 0.0
			if wside == "north" or wside == "south":
				var p_world_x := zc.x + float(pt.get("offset", 0.0))
				var p_world_z := zc.z + (-zh.y if wside == "north" else zh.y)
				var t_wall_z := tc.z + (th.y if rev == "south" else -th.y)
				dist = absf(p_world_z - t_wall_z)
				mapped_off = p_world_x - tc.x
			else:
				var p_world_z := zc.z + float(pt.get("offset", 0.0))
				var p_world_x := zc.x + (-zh.x if wside == "west" else zh.x)
				var t_wall_x := tc.x + (th.x if rev == "west" else -th.x)
				dist = absf(p_world_x - t_wall_x)
				mapped_off = p_world_z - tc.z
			if dist <= 1.6:
				var k := tz + "|" + rev
				if not out.has(k):
					out[k] = []
				(out[k] as Array).append({
					"offset": mapped_off,
					"width": float(pt.get("width", 2.2)),
					"height": float(pt.get("height", 2.6)),
					"style": str(pt.get("style", "doorway")),
				})
	return out


static func _clamp_cut(offset: float, width: float, height: float, span: float, wall_h: float, style: String) -> Dictionary:
	var half_span := span * 0.5 - 0.35
	var u0 := clampf(offset - width * 0.5, -half_span, half_span - 0.6)
	var u1 := clampf(offset + width * 0.5, u0 + 0.6, half_span)
	var y0 := 0.95 if style == "window" else 0.0
	var y1 := clampf(height, y0 + 0.8, wall_h - 0.25)
	return {"u0": u0, "u1": u1, "y0": y0, "y1": y1, "style": style}


static func _merge_cuts(cuts: Array, span: float) -> Array:
	if cuts.size() <= 1:
		return cuts
	cuts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.u0) < float(b.u0))
	var out: Array = [cuts[0]]
	for i in range(1, cuts.size()):
		var cur: Dictionary = cuts[i]
		var prev: Dictionary = out[-1]
		if float(cur.u0) <= float(prev.u1) + 0.05:
			prev.u1 = clampf(maxf(float(prev.u1), float(cur.u1)), -span * 0.5 + 0.3, span * 0.5 - 0.3)
			prev.y1 = maxf(float(prev.y1), float(cur.y1))
			prev.y0 = minf(float(prev.y0), float(cur.y0))
			if str(cur.style) != "window":
				prev.style = cur.style
		else:
			out.append(cur)
	return out


static func _build_zone_wall(ctx: MemoryBuildContext, zr: Node3D, zc: Vector3, hx: float, hz: float,
		h: float, t: float, wside: String, cuts: Array, wall_mat: Material, glass: Material) -> void:
	var horiz := (wside == "north" or wside == "south")
	var span := hx if horiz else hz
	var u := -span - t
	var fixed := (zc.z - hz - t * 0.5) if wside == "north" else (zc.z + hz + t * 0.5) if wside == "south" else (zc.x - hx - t * 0.5) if wside == "west" else (zc.x + hx + t * 0.5)
	for cut: Dictionary in cuts:
		var u0 := float(cut.u0)
		var u1 := float(cut.u1)
		var y0 := float(cut.y0)
		var y1 := float(cut.y1)
		if u0 > u + 0.01:
			_wall_segment(ctx, zr, horiz, zc, fixed, t, u, u0, 0.0, h, wall_mat)
		if y0 > 0.05:
			_wall_segment(ctx, zr, horiz, zc, fixed, t, u0, u1, 0.0, y0, wall_mat)
		if h - y1 > 0.05:
			_wall_segment(ctx, zr, horiz, zc, fixed, t, u0, u1, y1, h, wall_mat)
		if str(cut.style) == "window":
			var wsz := Vector2(u1 - u0, y1 - y0)
			var wpos := Vector3(zc.x + (u0 + u1) * 0.5, zc.y + (y0 + y1) * 0.5, fixed) if horiz else Vector3(fixed, zc.y + (y0 + y1) * 0.5, zc.z + (u0 + u1) * 0.5)
			var rot := Vector3.ZERO if horiz else Vector3(0, 90.0, 0)
			ProcGeo.box(zr, Vector3(wsz.x, wsz.y, 0.03), wpos, glass, rot)
			_window_trim(zr, wpos, wsz, horiz, t)
			ctx.collider_box(zr, Vector3(wsz.x, wsz.y, t) if horiz else Vector3(t, wsz.y, wsz.x), wpos)
			ctx.count("windows")
		elif str(cut.style) in ["doorway", "arch"]:
			_portal_trim(zr, zc, fixed, t, horiz, u0, u1, y1, str(cut.style) == "arch")
		u = u1
	if span + t > u + 0.01:
		_wall_segment(ctx, zr, horiz, zc, fixed, t, u, span + t, 0.0, h, wall_mat)


static func _wall_segment(ctx: MemoryBuildContext, zr: Node3D, horiz: bool, zc: Vector3, fixed: float, t: float,
		u0: float, u1: float, y0: float, y1: float, mat: Material) -> void:
	if horiz:
		ctx.box(zr, Vector3(zc.x + u0, zc.y + y0, fixed - t * 0.5), Vector3(zc.x + u1, zc.y + y1, fixed + t * 0.5), mat)
	else:
		ctx.box(zr, Vector3(fixed - t * 0.5, zc.y + y0, zc.z + u0), Vector3(fixed + t * 0.5, zc.y + y1, zc.z + u1), mat)


static func _build_zone_roof(ctx: MemoryBuildContext, zr: Node3D, zc: Vector3, hx: float, hz: float, h: float,
		t: float, rkind: String, mat: Material, wall_mat: Material) -> void:
	if rkind == "skylight":
		var bw := clampf(hx * 0.32, 0.6, 2.2)
		var bd := clampf(hz * 0.32, 0.6, 2.2)
		ctx.box(zr, Vector3(zc.x - hx - t, zc.y + h, zc.z - hz - t), Vector3(zc.x + hx + t, zc.y + h + 0.35, zc.z - hz + bd), mat)
		ctx.box(zr, Vector3(zc.x - hx - t, zc.y + h, zc.z + hz - bd), Vector3(zc.x + hx + t, zc.y + h + 0.35, zc.z + hz + t), mat)
		ctx.box(zr, Vector3(zc.x - hx - t, zc.y + h, zc.z - hz + bd), Vector3(zc.x - hx + bw, zc.y + h + 0.35, zc.z + hz - bd), mat)
		ctx.box(zr, Vector3(zc.x + hx - bw, zc.y + h, zc.z - hz + bd), Vector3(zc.x + hx + t, zc.y + h + 0.35, zc.z + hz - bd), mat)
		# Slim mullions over the sky aperture
		var bar := MemoryMaterials.get_mat("metal")
		for ix: float in [-0.25, 0.25]:
			ProcGeo.box(zr, Vector3(0.08, 0.14, 2.0 * (hz - bd)), Vector3(zc.x + ix * hx, zc.y + h + 0.12, zc.z), bar)
		ctx.roof_holes.append(Vector3(zc.x, zc.y + h, zc.z))
		ctx.manifest.roof_holes = ctx.roof_holes.size()
		return
	if rkind == "gabled" or rkind == "vaulted" or rkind == "broken":
		var rise := clampf(hx * 0.45, 0.8, 3.8)
		var segs := 8
		var holes := 0.25 if rkind == "broken" else 0.0
		for i in segs:
			var x0 := lerpf(-hx, hx, float(i) / segs)
			var x1 := lerpf(-hx, hx, float(i + 1) / segs)
			var y0 := h + rise * (1.0 - absf(x0) / hx if rkind == "gabled" or rkind == "broken" else sin(PI * float(i) / segs))
			var y1 := h + rise * (1.0 - absf(x1) / hx if rkind == "gabled" or rkind == "broken" else sin(PI * float(i + 1) / segs))
			var mid_x := zc.x + (x0 + x1) * 0.5
			var mid_y := zc.y + (y0 + y1) * 0.5
			var top_y := (y0 + y1) * 0.5 + 0.08
			if top_y > h + 0.04:
				for ez: float in [zc.z - hz - t * 0.5, zc.z + hz + t * 0.5]:
					_wall_segment(ctx, zr, true, zc, ez, t, x0 - 0.02, x1 + 0.02, h, top_y, wall_mat)
			if holes > 0.0 and i > 1 and i < segs - 2 and ctx.rng.randf() < holes:
				ctx.roof_holes.append(Vector3(mid_x, mid_y, zc.z))
				continue
			var seg_len := Vector2(x1 - x0, y1 - y0).length() + 0.08
			var ang := rad_to_deg(atan2(y1 - y0, x1 - x0))
			ProcGeo.box(zr, Vector3(seg_len, 0.32, 2.0 * (hz + t)), Vector3(mid_x, mid_y + 0.14, zc.z), mat, Vector3(0, 0, ang))
		ctx.manifest.roof_holes = ctx.roof_holes.size()
		return
	ctx.box(zr, Vector3(zc.x - hx - t, zc.y + h, zc.z - hz - t), Vector3(zc.x + hx + t, zc.y + h + 0.35, zc.z + hz + t), mat)


static func _zone_grass(ctx: MemoryBuildContext, zr: Node3D, zc: Vector3, hx: float, hz: float, density: float) -> void:
	var count := clampi(int(hx * hz * 6.5 * density), 32, 420)
	var mesh := _grass_tuft_mesh()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
	for i in count:
		var px := zc.x + ctx.rng.randf_range(-hx + 0.6, hx - 0.6)
		var pz := zc.z + ctx.rng.randf_range(-hz + 0.6, hz - 0.6)
		var h_sc := ctx.rng.randf_range(0.65, 1.55)
		var w_sc := ctx.rng.randf_range(0.85, 1.35)
		var basis := Basis(Vector3.UP, ctx.rng.randf_range(0.0, TAU)).rotated(Vector3.RIGHT, ctx.rng.randf_range(-0.14, 0.14)).scaled(Vector3(w_sc, h_sc, w_sc))
		mm.set_instance_transform(i, Transform3D(basis, Vector3(px, zc.y, pz)))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = MemoryMaterials.get_mat("foliage")
	zr.add_child(mmi)


static func _grass_tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ang_deg: float in [0.0, 62.0]:
		var a := deg_to_rad(ang_deg)
		var dx := cos(a) * 0.09
		var dz := sin(a) * 0.09
		var lx := -sin(a) * 0.025
		var lz := cos(a) * 0.025
		var p0 := Vector3(-dx, 0.0, -dz)
		var p1 := Vector3(dx, 0.0, dz)
		var top := Vector3(lx, 0.34, lz)
		st.add_vertex(p0)
		st.add_vertex(p1)
		st.add_vertex(top)
		st.add_vertex(p1)
		st.add_vertex(p0)
		st.add_vertex(top)
	st.generate_normals()
	return st.commit()


static func _window_trim(parent: Node3D, center: Vector3, wsz: Vector2, horiz: bool, wall_t: float) -> void:
	var trim := MemoryMaterials.get_mat("dark_wood")
	var frame_d := wall_t + 0.06
	# Sill + lintel
	var sill_sz := Vector3(wsz.x + 0.18, 0.07, frame_d + 0.08) if horiz else Vector3(frame_d + 0.08, 0.07, wsz.x + 0.18)
	ProcGeo.box(parent, sill_sz, center - Vector3(0.0, wsz.y * 0.5, 0.0), trim)
	ProcGeo.box(parent, sill_sz * Vector3(1.0, 0.85, 0.9), center + Vector3(0.0, wsz.y * 0.5, 0.0), trim)
	# Center vertical mullion
	var m_sz := Vector3(0.05, wsz.y, 0.05) if horiz else Vector3(0.05, wsz.y, 0.05)
	ProcGeo.box(parent, m_sz, center, trim)


static func _portal_trim(parent: Node3D, zc: Vector3, fixed: float, t: float, horiz: bool,
		u0: float, u1: float, y1: float, arched: bool) -> void:
	var trim := MemoryMaterials.get_mat("dark_wood" if not arched else "stone")
	var depth := t + 0.06
	for su: float in [u0 + 0.05, u1 - 0.05]:
		var jp := Vector3(zc.x + su, zc.y + y1 * 0.5, fixed) if horiz else Vector3(fixed, zc.y + y1 * 0.5, zc.z + su)
		ProcGeo.box(parent, Vector3(0.10, y1, depth) if horiz else Vector3(depth, y1, 0.10), jp, trim)
	var span_w := (u1 - u0) + 0.18
	var lp := Vector3(zc.x + (u0 + u1) * 0.5, zc.y + y1 + 0.06, fixed) if horiz else Vector3(fixed, zc.y + y1 + 0.06, zc.z + (u0 + u1) * 0.5)
	ProcGeo.box(parent, Vector3(span_w, 0.12, depth) if horiz else Vector3(depth, 0.12, span_w), lp, trim)
	if arched:
		for sgn: float in [-1.0, 1.0]:
			var su := u0 + 0.14 if sgn < 0.0 else u1 - 0.14
			var spos := Vector3(zc.x + su, zc.y + y1 - 0.14, fixed) if horiz else Vector3(fixed, zc.y + y1 - 0.14, zc.z + su)
			ProcGeo.box(parent, Vector3(0.28, 0.28, t + 0.04) if horiz else Vector3(t + 0.04, 0.28, 0.28), spos, trim)


static func _add_room_trim(ctx: MemoryBuildContext, parent: Node3D, zc: Vector3, hx: float, hz: float,
		h: float, _t: float, with_crown: bool, _wall_mat: Material) -> void:
	var trim_name := "dark_wood" if str(ctx.d.architecture.style) in ["victorian", "rustic", "gothic"] else "concrete"
	var trim := MemoryMaterials.get_mat(trim_name)
	var base_y := zc.y + 0.055
	var crown_y := zc.y + h - 0.055
	var rim_w := 0.045
	# Perimeter baseboards along inner wall edges (kept thin & low to never block doorways noticeably).
	ProcGeo.box(parent, Vector3(hx * 2.0, 0.11, rim_w), Vector3(zc.x, base_y, zc.z - hz + rim_w * 0.4), trim)
	ProcGeo.box(parent, Vector3(hx * 2.0, 0.11, rim_w), Vector3(zc.x, base_y, zc.z + hz - rim_w * 0.4), trim)
	ProcGeo.box(parent, Vector3(rim_w, 0.11, hz * 2.0), Vector3(zc.x - hx + rim_w * 0.4, base_y, zc.z), trim)
	ProcGeo.box(parent, Vector3(rim_w, 0.11, hz * 2.0), Vector3(zc.x + hx - rim_w * 0.4, base_y, zc.z), trim)
	if with_crown and h >= 2.8:
		ProcGeo.box(parent, Vector3(hx * 2.0, 0.10, 0.07), Vector3(zc.x, crown_y, zc.z - hz + 0.03), trim)
		ProcGeo.box(parent, Vector3(hx * 2.0, 0.10, 0.07), Vector3(zc.x, crown_y, zc.z + hz - 0.03), trim)
		ProcGeo.box(parent, Vector3(0.07, 0.10, hz * 2.0), Vector3(zc.x - hx + 0.03, crown_y, zc.z), trim)
		ProcGeo.box(parent, Vector3(0.07, 0.10, hz * 2.0), Vector3(zc.x + hx - 0.03, crown_y, zc.z), trim)


static func _add_ceiling_beams(parent: Node3D, zc: Vector3, hx: float, hz: float, h: float, t: float) -> void:
	var beam := MemoryMaterials.get_mat("dark_wood")
	var n := clampi(int(round(hz * 2.0 / 3.6)), 2, 5)
	for i in n:
		var z := zc.z - hz * 0.72 + (hz * 1.44) * float(i) / maxf(1.0, float(n - 1))
		ProcGeo.box(parent, Vector3(hx * 2.0 + t * 0.4, 0.22, 0.18), Vector3(zc.x, zc.y + h - 0.11, z), beam)


static func _has_open_zone(ctx: MemoryBuildContext) -> bool:
	for zid: String in ctx.zone_map:
		var raw: Dictionary = (ctx.zone_map[zid] as Dictionary).get("raw", {})
		if bool(raw.get("open_sky", false)) or str(raw.get("roof_kind", "")) == "open":
			return true
	return false


static func _build_horizon(ctx: MemoryBuildContext, r: Node3D) -> void:
	var hz := ProcGeo.node(r, "Horizon")
	var lt: Dictionary = ctx.d.lighting
	var tod: String = str(lt.get("time_of_day", "dusk"))
	var sky_col := MemorySpec.col(lt.sky_horizon_color, Color(0.28, 0.30, 0.36))
	var ridge_mat := StandardMaterial3D.new()
	ridge_mat.albedo_color = sky_col.darkened(0.68 if tod != "night" else 0.78)
	ridge_mat.roughness = 0.95
	var style: String = str(ctx.d.architecture.style)
	var is_city := style in ["modern", "industrial"]
	var n_segs := 32 if is_city else 28
	var win_mat := StandardMaterial3D.new()
	win_mat.albedo_color = Color(1.0, 0.85, 0.55)
	win_mat.emission_enabled = true
	win_mat.emission = Color(1.0, 0.82, 0.48)
	win_mat.emission_energy_multiplier = 1.4 if tod in ["night", "dusk"] else 0.2
	for i in n_segs:
		var a := TAU * float(i) / float(n_segs)
		# Keep sea/water direction clear on shore layouts (-Z horizon gets faint islands on flanks only).
		if ctx.layout_kind == "shore" and sin(a) < -0.55:
			continue
		var rad := 125.0 + float((i * 19) % 24)
		var bx := cos(a) * rad
		var bz := sin(a) * rad
		if is_city:
			var w := 12.0 + float((i * 7) % 10)
			var bh := 18.0 + float((i * 13) % 34)
			ProcGeo.box(hz, Vector3(w, bh, w), Vector3(bx, bh * 0.42 - 2.0, bz), ridge_mat, Vector3(0.0, -rad_to_deg(a), 0.0))
			if tod in ["night", "dusk"] and i % 2 == 0:
				ProcGeo.box(hz, Vector3(w * 0.55, bh * 0.14, w + 0.4), Vector3(bx, bh * 0.52, bz), win_mat, Vector3(0.0, -rad_to_deg(a), 0.0))
		else:
			var rw := 26.0 + float((i * 11) % 18)
			var rh := 11.0 + float((i * 17) % 18)
			ProcGeo.cylinder(hz, rw, rh * 2.0, Vector3(bx, rh * 0.38 - 4.0, bz), ridge_mat, Vector3(0.0, rad_to_deg(a), 0.0), 5, rw * 0.12)
	# Mid-ground perimeter framing just beyond the playable bounds so exteriors never look bare.
	var mid_n := 14 if is_city else 18
	var mid_base := maxf(ctx.half.x, ctx.half.y) + (9.0 if not is_city else 11.0)
	var city_ids: PackedStringArray = ["brick_building", "industrial_building"]
	var tree_ids: PackedStringArray = ["pine_tree", "gothic_pine", "dead_pine"] if tod in ["night", "dusk", "void"] else ["pine_tree", "oak_tree", "gothic_pine"]
	if ctx.d.weather.kind == "snow":
		tree_ids = ["snow_pine", "pine_tree"]
	for mi in mid_n:
		var a := TAU * float(mi) / float(mid_n) + float((mi * 17) % 10) * 0.04
		if ctx.layout_kind == "shore" and sin(a) < -0.35:
			continue
		var mrad := mid_base + float((mi * 13) % 14)
		var mx := cos(a) * mrad
		var mz := sin(a) * mrad
		if ctx.is_inside(mx, mz, -2.5):
			continue
		if ctx.layout_kind == "shore" and mz < ctx.shore_z + 3.0:
			continue
		var my := ctx.ground_height(mx, mz) - 0.15
		var pick_id: String = city_ids[mi % city_ids.size()] if is_city else tree_ids[mi % tree_ids.size()]
		var sc := ctx.rng.randf_range(0.95, 1.35)
		var prop := MemoryObject.new()
		prop.name = "HorizonProp_%d" % mi
		var ainfo := MemoryAssetCatalog.build(pick_id, prop, {"scale": sc, "_no_collide": true})
		if not ainfo.is_empty():
			prop.position = Vector3(mx, my, mz)
			prop.rotation.y = (-a - PI * 0.5) if is_city else ctx.rng.randf_range(-PI, PI)
			hz.add_child(prop)
		else:
			prop.free()

	# Starfield + Moon disc during night, dusk, or void skies.
	if tod in ["night", "dusk", "void"]:
		var moon_mat := StandardMaterial3D.new()
		moon_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		moon_mat.albedo_color = Color(0.95, 0.94, 0.88)
		ProcGeo.sphere(hz, 4.8, Vector3(26.0, 62.0, -135.0), moon_mat, Vector3(1.0, 1.0, 0.18), 16)
		var star_mesh := BoxMesh.new()
		star_mesh.size = Vector3(0.28, 0.28, 0.28)
		var star_mm := MultiMesh.new()
		star_mm.transform_format = MultiMesh.TRANSFORM_3D
		star_mm.mesh = star_mesh
		star_mm.instance_count = 72
		for si in 72:
			var sa := ctx.rng.randf_range(0.0, TAU)
			var se := ctx.rng.randf_range(0.24, 1.15)
			var sr := 130.0
			var sp := Vector3(cos(sa) * cos(se) * sr, sin(se) * sr, sin(sa) * cos(se) * sr)
			star_mm.set_instance_transform(si, Transform3D(Basis.IDENTITY, sp))
		var star_mmi := MultiMeshInstance3D.new()
		star_mmi.multimesh = star_mm
		var star_mat := StandardMaterial3D.new()
		star_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		star_mat.albedo_color = Color(0.92, 0.94, 1.0, 0.85)
		star_mmi.material_override = star_mat
		hz.add_child(star_mmi)
