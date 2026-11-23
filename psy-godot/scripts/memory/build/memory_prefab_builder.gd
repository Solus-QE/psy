class_name MemoryPrefabBuilder
extends RefCounted
## Compiles multi-part compositional prefabs from pure JSON into a MemoryObject.
## Supports primitives, arches, stairs, tubes, glass panes, 3D Label3D signs,
## procedural ImageTexture canvases, animations, light emitters and tight colliders.

const COLLIDE_MIN_EXTENT := 0.24


static func build(prefab: Dictionary, o: MemoryObject, ctx: MemoryBuildContext,
		entry: Dictionary) -> void:
	var s := float(entry.get("scale", 1.0))
	var tint := str(entry.get("color", ""))
	var parts: Array = prefab.get("parts", [])
	var openable := bool(prefab.get("openable", false))
	var base_root: Node3D = o
	if openable:
		var pivot := Node3D.new()
		pivot.name = "OpenPivot"
		o.add_child(pivot)
		o.open_pivot = pivot
		o.open_axis = Vector3.UP
		o.open_angle_deg = -88.0
		base_root = pivot

	var min_p := Vector3(INF, INF, INF)
	var max_p := Vector3(-INF, -INF, -INF)
	var best_surface_top := -1.0
	var best_surface_area := 0.0
	var anims: Array[Dictionary] = []

	for pt_v: Variant in parts:
		if not pt_v is Dictionary:
			continue
		var pt: Dictionary = pt_v
		var shape := str(pt.get("shape", "box"))
		var pos := MemorySpec.vec3(pt.get("pos"), Vector3(0, 0.5, 0)) * s
		var rot := MemorySpec.vec3(pt.get("rot"), Vector3.ZERO)
		var size := MemorySpec.vec3(pt.get("size"), Vector3(0.5, 0.5, 0.5)) * s
		var mat := MemoryMaterials.part_mat(pt, tint)
		var holder: Node3D = base_root
		var anim_kind := str(pt.get("animate", "none"))
		if anim_kind != "none":
			var pivot := Node3D.new()
			pivot.position = pos
			pivot.rotation_degrees = rot
			base_root.add_child(pivot)
			holder = pivot
			anims.append({"node": pivot, "kind": anim_kind, "base_pos": pos, "base_rot": pivot.rotation})
			pos = Vector3.ZERO
			rot = Vector3.ZERO

		var node := _build_part(shape, holder, pos, rot, size, pt, mat, ctx)
		if bool(pt.get("is_light", false)) or float(pt.get("emission_energy", 0.0)) >= 0.9 or str(pt.get("material", "")) == "neon":
			var world_p: Vector3 = (holder.position + pos) if holder != base_root else pos
			if shape == "sign_text":
				world_p.z -= 0.45 * s
			o.light_points.append(world_p)
			if node:
				o.light_meshes.append(node)

		var abs_p := (holder.position + pos) if holder != base_root else pos
		var half := size * 0.5
		min_p = Vector3(minf(min_p.x, abs_p.x - half.x), minf(min_p.y, abs_p.y - half.y), minf(min_p.z, abs_p.z - half.z))
		max_p = Vector3(maxf(max_p.x, abs_p.x + half.x), maxf(max_p.y, abs_p.y + half.y), maxf(max_p.z, abs_p.z + half.z))
		if shape in ["box", "cylinder"] and absf(rot.x) < 12.0 and absf(rot.z) < 12.0 and size.x >= 0.25 and size.z >= 0.25:
			var part_top := abs_p.y + half.y
			var horiz_area := size.x * size.z
			if part_top >= 0.22 and horiz_area >= best_surface_area * 0.85:
				best_surface_area = maxf(best_surface_area, horiz_area)
				best_surface_top = part_top

		if (shape == "wedge" or shape == "ramp") and node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			var body := StaticBody3D.new()
			body.position = pos
			body.rotation_degrees = rot
			var cs := CollisionShape3D.new()
			cs.shape = (node as MeshInstance3D).mesh.create_convex_shape()
			body.add_child(cs)
			holder.add_child(body)
		elif _should_collide(shape, size):
			ctx.collider_box(holder, size, pos, rot)

	var decl_fp := float(prefab.get("footprint", 0.6)) * s
	var decl_h := float(prefab.get("height", 1.2)) * s
	if min_p.x < INF:
		var span := max_p - min_p
		var geom_fp := maxf(span.x, span.z) * 0.5
		o.footprint = clampf(maxf(decl_fp, geom_fp), 0.15, 6.0)
		o.height = clampf(maxf(decl_h, max_p.y), 0.15, 14.0)
		if best_surface_top > 0.0:
			o.surface_top = clampf(best_surface_top, 0.2, o.height)
	else:
		o.footprint = decl_fp
		o.height = decl_h

	if not anims.is_empty():
		o.behaviors.append(PartAnimBehavior.new(anims, ctx.rng.randf_range(0.0, TAU)))


static func _should_collide(shape: String, size: Vector3) -> bool:
	if shape in ["sign_text", "art_canvas", "tube", "stairs", "arch", "foliage", "ring"]:
		return false
	return maxf(maxf(size.x, size.y), size.z) >= COLLIDE_MIN_EXTENT


static func _build_part(shape: String, parent: Node3D, pos: Vector3, rot: Vector3,
		size: Vector3, pt: Dictionary, mat: Material, ctx: MemoryBuildContext) -> Node3D:
	match shape:
		"cylinder":
			return ProcGeo.cylinder(parent, size.x * 0.5, size.y, pos, mat, rot, 14, size.z * 0.5)
		"cone":
			return ProcGeo.cylinder(parent, size.x * 0.5, size.y, pos, mat, rot, 14, 0.0)
		"sphere":
			return ProcGeo.sphere(parent, 0.5, pos, mat, size, 14)
		"capsule":
			var mi := MeshInstance3D.new()
			var m := CapsuleMesh.new()
			m.radius = maxf(0.02, minf(size.x, size.z) * 0.5)
			m.height = maxf(m.radius * 2.0 + 0.02, size.y)
			mi.mesh = m
			mi.material_override = mat
			mi.position = pos
			mi.rotation_degrees = rot
			parent.add_child(mi)
			return mi
		"prism":
			return ProcGeo.cylinder(parent, maxf(size.x, size.z) * 0.5, size.y, pos, mat, rot + Vector3(0, 45, 0), 3, 0.0)
		"torus":
			var mi := MeshInstance3D.new()
			var m := TorusMesh.new()
			var major := maxf(0.06, maxf(size.x, size.z) * 0.5)
			var minor := maxf(0.02, minf(size.y * 0.5, major * 0.45))
			m.outer_radius = major
			m.inner_radius = maxf(0.01, major - minor)
			mi.mesh = m
			mi.material_override = mat
			mi.position = pos
			mi.rotation_degrees = rot
			parent.add_child(mi)
			return mi
		"arch":
			return _build_arch(parent, pos, rot, size, mat, ctx)
		"tube":
			return ProcGeo.cylinder(parent, minf(size.x, size.z) * 0.5, size.y, pos, mat, rot, 10, minf(size.x, size.z) * 0.5)
		"stairs":
			return _build_stairs(parent, pos, rot, size, mat, ctx)
		"pane":
			var pmat := StandardMaterial3D.new()
			var col := MemorySpec.col(str(pt.get("color", "")), Color(0.75, 0.85, 0.92))
			pmat.albedo_color = Color(col.r, col.g, col.b, 0.32)
			pmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			pmat.roughness = 0.08
			pmat.metallic = 0.25
			return ProcGeo.box(parent, Vector3(size.x, size.y, clampf(size.z, 0.02, 0.08)), pos, pmat, rot)
		"sign_text":
			var txt := str(pt.get("text", "")).strip_edges()
			if txt == "":
				txt = str(pt.get("name", "SIGN"))
			return MemoryProceduralArt.add_sign_text(parent, txt, pos, rot, size, pt)
		"art_canvas":
			var art := str(pt.get("art", "horizon"))
			if art == "none":
				art = "horizon"
			return MemoryProceduralArt.add_art_canvas(parent, art, pos, rot, size, pt)
		"wedge", "ramp":
			return _build_wedge(parent, pos, rot, size, mat)
		"ring":
			return _build_ring(parent, pos, rot, size, mat)
		"foliage":
			return _build_foliage(parent, pos, rot, size, mat, ctx)
		"slats":
			return _build_slats(parent, pos, rot, size, mat)
	return ProcGeo.box(parent, size, pos, mat, rot)


static func _build_wedge(parent: Node3D, pos: Vector3, rot: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	## Right-triangular prism sloping up from -Z (low) to +Z (high).
	var hx := size.x * 0.5
	var hy := size.y * 0.5
	var hz := size.z * 0.5
	var fl := Vector3(-hx, -hy, -hz)
	var fr := Vector3(hx, -hy, -hz)
	var bl := Vector3(-hx, -hy, hz)
	var br := Vector3(hx, -hy, hz)
	var tl := Vector3(-hx, hy, hz)
	var tr := Vector3(hx, hy, hz)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var add_tri := func(a: Vector3, b: Vector3, c: Vector3) -> void:
		st.add_vertex(a)
		st.add_vertex(b)
		st.add_vertex(c)
	# Bottom
	add_tri.call(fl, bl, br)
	add_tri.call(fl, br, fr)
	# Back (+Z vertical face)
	add_tri.call(bl, tl, tr)
	add_tri.call(bl, tr, br)
	# Slope (front-bottom to back-top)
	add_tri.call(fl, fr, tr)
	add_tri.call(fl, tr, tl)
	# Left (-X) & Right (+X) triangles
	add_tri.call(fl, tl, bl)
	add_tri.call(fr, br, tr)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot
	parent.add_child(mi)
	return mi


static func _build_ring(parent: Node3D, pos: Vector3, rot: Vector3, size: Vector3, mat: Material) -> Node3D:
	## Upright beveled hoop / porthole / wheel facing -Z (in XY plane).
	var n := ProcGeo.node(parent, "Ring", pos, rot)
	var r_outer := maxf(0.08, maxf(size.x, size.y) * 0.5)
	var rim := clampf(minf(size.x, size.y) * 0.16, 0.02, r_outer * 0.35)
	var r_mid := r_outer - rim * 0.5
	var depth := clampf(size.z, 0.02, 1.5)
	var segs := 14
	for i in segs:
		var a := TAU * (float(i) + 0.5) / segs
		var chord := TAU * r_mid / segs + rim * 0.25
		var p := Vector3(cos(a) * r_mid, sin(a) * r_mid, 0.0)
		ProcGeo.box(n, Vector3(rim, chord, depth), p, mat, Vector3(0.0, 0.0, rad_to_deg(a)))
	return n


static func _build_foliage(parent: Node3D, pos: Vector3, rot: Vector3, size: Vector3, mat: Material,
		ctx: MemoryBuildContext) -> Node3D:
	## Layered organic cluster of tilted leaf blades and sub-boughs.
	var n := ProcGeo.node(parent, "Foliage", pos, rot)
	var count := clampi(int(round(maxf(size.x, size.z) * 10.0)), 9, 18)
	var r_xz := maxf(0.12, maxf(size.x, size.z) * 0.44)
	var h := maxf(0.12, size.y * 0.45)
	for i in count:
		var a := TAU * float(i) / float(count) + ctx.rng.randf_range(-0.25, 0.25)
		var ring := 0.25 + 0.75 * sqrt(float(i % 5 + 1) / 5.0)
		var off := Vector3(cos(a) * r_xz * ring * 0.72, ctx.rng.randf_range(-h * 0.35, h * 0.55), sin(a) * r_xz * ring * 0.72)
		var leaf_w := clampf(r_xz * ctx.rng.randf_range(0.32, 0.55), 0.10, 0.95)
		var leaf_l := clampf(r_xz * ctx.rng.randf_range(0.55, 0.90), 0.16, 1.35)
		var tilt := Vector3(ctx.rng.randf_range(-34.0, 34.0), rad_to_deg(-a), ctx.rng.randf_range(-34.0, 34.0))
		ProcGeo.box(n, Vector3(leaf_w, 0.03, leaf_l), off, mat, tilt)
	return n


static func _build_slats(parent: Node3D, pos: Vector3, rot: Vector3, size: Vector3, mat: Material) -> Node3D:
	## Evenly spaced vertical slats/pickets/bars with top & bottom tie rails.
	var n := ProcGeo.node(parent, "Slats", pos, rot)
	var count := clampi(int(round(size.x / 0.18)), 3, 12)
	var bar_w := clampf(size.x / (float(count) * 2.4), 0.025, 0.14)
	var span := maxf(0.05, size.x - bar_w)
	for i in count:
		var x := lerpf(-span * 0.5, span * 0.5, float(i) / float(count - 1))
		ProcGeo.box(n, Vector3(bar_w, size.y, size.z), Vector3(x, 0.0, 0.0), mat)
	if size.y >= 0.28:
		var rail_h := clampf(size.y * 0.08, 0.03, 0.10)
		for sy: float in [-size.y * 0.42, size.y * 0.42]:
			ProcGeo.box(n, Vector3(size.x, rail_h, size.z * 0.85), Vector3(0.0, sy, 0.0), mat)
	return n


static func _build_arch(parent: Node3D, pos: Vector3, rot: Vector3, size: Vector3, mat: Material,
		ctx: MemoryBuildContext) -> Node3D:
	var n := ProcGeo.node(parent, "Arch", pos, rot)
	var post_w := clampf(size.x * 0.16, 0.12, 0.45)
	var span_r := maxf(0.25, size.x * 0.5 - post_w * 0.5)
	var spring_h := maxf(0.4, size.y - span_r)
	for side: float in [-1.0, 1.0]:
		var p_pos := Vector3(side * span_r, spring_h * 0.5 - size.y * 0.5, 0)
		var p_sz := Vector3(post_w, spring_h, size.z)
		ProcGeo.box(n, p_sz, p_pos, mat)
		ctx.collider_box(n, p_sz, p_pos)
	var segs := 9
	for i in segs:
		var a0 := PI * float(i) / segs
		var a1 := PI * float(i + 1) / segs
		var am := (a0 + a1) * 0.5
		var seg_len := span_r * PI / segs + 0.06
		var ax := -cos(am) * span_r
		var ay := (spring_h - size.y * 0.5) + sin(am) * span_r
		ProcGeo.box(n, Vector3(seg_len, post_w, size.z), Vector3(ax, ay, 0), mat, Vector3(0, 0, rad_to_deg(PI * 0.5 - am)))
	return n


static func _build_stairs(parent: Node3D, pos: Vector3, rot: Vector3, size: Vector3, mat: Material,
		ctx: MemoryBuildContext) -> Node3D:
	var n := ProcGeo.node(parent, "Stairs", pos, rot)
	var steps := clampi(int(round(size.y * 4.5)), 4, 18)
	var step_h := size.y / steps
	var step_d := size.z / steps
	for i in steps:
		var cur_h := step_h * float(i + 1)
		var cz := (size.z * 0.5) - step_d * (float(i) + 0.5)
		var s_sz := Vector3(size.x, cur_h, step_d)
		var s_pos := Vector3(0, (cur_h - size.y) * 0.5, cz)
		ProcGeo.box(n, s_sz, s_pos, mat)
		ctx.collider_box(n, s_sz, s_pos)
	return n


class PartAnimBehavior extends MemoryBehavior:
	var _anims: Array[Dictionary] = []
	var _t: float = 0.0

	func _init(anims: Array[Dictionary], phase: float) -> void:
		_anims = anims
		_t = phase

	func tick(_o: MemoryObject, delta: float, _world: MemoryWorld) -> void:
		_t += delta
		var sc := PerceptionSettings.motion_scale()
		for a in _anims:
			var n: Node3D = a.node
			if not is_instance_valid(n):
				continue
			var bp: Vector3 = a.base_pos
			var br: Vector3 = a.base_rot
			match String(a.kind):
				"spin":
					n.rotation.y = br.y + _t * 1.1 * sc
				"sway":
					n.rotation.z = br.z + sin(_t * 1.6) * 0.08 * sc
				"pendulum":
					n.rotation.x = br.x + sin(_t * 2.1) * 0.22 * sc
				"hover":
					n.position.y = bp.y + sin(_t * 1.8) * 0.12 * sc
				"flicker":
					var pulse := 0.8 + 0.2 * sin(_t * 13.0) * sin(_t * 7.3)
					n.scale = Vector3.ONE * clampf(pulse, 0.72, 1.05)
