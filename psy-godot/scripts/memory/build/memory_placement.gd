class_name MemoryPlacement
extends RefCounted
## Turns an object entry's placement mode into concrete floor positions.
## Deterministic for a given seed. Returns Array of Vector3(x, z, yaw) where
## yaw makes the object's front (-Z) face the intended direction. Positions
## that would overlap reserved space are skipped and counted in the manifest.

const MARGIN := 1.2


## One safe spot in the initial view, within the same zone as the player.
static func opening_spot(entry: Dictionary, ctx: MemoryBuildContext, footprint: float) -> Dictionary:
	var spawn := ctx.spawn_position_xz()
	var zone := str(ctx.zone_at(spawn.x, spawn.y).get("id", ""))
	var basis := ctx.world.spawn_transform.basis
	var forward := Vector2(-basis.z.x, -basis.z.z)
	var right := Vector2(basis.x.x, basis.x.z)
	for depth: float in [3.6, 4.8, 6.0]:
		for side: float in [-1.7, 1.7, 0.0]:
			var p := spawn + forward * depth + right * side
			if not ctx.is_inside(p.x, p.y, footprint + 0.25, zone) or not ctx.is_land(p.x, p.y):
				continue
			if not _is_portal_clear(ctx, zone, p.x, p.y, footprint) or not ctx.is_free(p.x, p.y, footprint):
				continue
			ctx.reserve(p.x, p.y, footprint)
			return {"x": p.x, "y": 0.0, "z": p.y, "yaw": _face(p, spawn),
				"has_y": false, "zone_id": zone if entry.zone == "" else str(entry.zone)}
	return {}


## Returns Array[Dictionary]: {x, y, z, yaw, has_y, zone_id} for each placed instance.
## Keeps exact legacy placement behaviour when zone == "" and anchor == "floor".
static func resolve_spots(entry: Dictionary, ctx: MemoryBuildContext, footprint: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var anchor := str(entry.get("anchor", "floor"))
	var zone_id := str(entry.get("zone", ""))
	if anchor in ["on_object", "around_object", "hanging"]:
		return _resolve_relative(entry, ctx, footprint, anchor)
	if anchor == "wall":
		return _resolve_wall(entry, ctx, footprint, zone_id)
	if anchor == "ceiling":
		return _resolve_ceiling(entry, ctx, footprint, zone_id)
	if zone_id != "" and ctx.zone_map.has(zone_id):
		var floor_spots := _resolve_in_zone(entry, ctx, footprint, ctx.zone_map[zone_id])
		for sp in floor_spots:
			out.append({"x": sp.x, "y": 0.0, "z": sp.y, "yaw": sp.z, "has_y": false, "zone_id": zone_id})
		return out
	var legacy := resolve(entry, ctx, footprint)
	for sp in legacy:
		out.append({"x": sp.x, "y": 0.0, "z": sp.y, "yaw": sp.z, "has_y": false, "zone_id": ""})
	return out


static func _resolve_in_zone(entry: Dictionary, ctx: MemoryBuildContext, footprint: float, zinfo: Dictionary) -> Array[Vector3]:
	var n := int(entry.count)
	var zc: Vector3 = zinfo.center
	var hz: Vector2 = zinfo.half
	var mode: String = entry.placement
	var out: Array[Vector3] = []
	var zid := str(zinfo.id)
	match mode:
		"explicit":
			var p := MemorySpec.vec3(entry.position)
			var cx := clampf(zc.x + p.x, zc.x - hz.x + footprint * 0.5, zc.x + hz.x - footprint * 0.5)
			var cz := clampf(zc.z + p.z, zc.z - hz.y + footprint * 0.5, zc.z + hz.y - footprint * 0.5)
			for k in n:
				var off := Vector2(0, 0) if k == 0 else Vector2(cos(TAU * k / maxf(1, n - 1)), sin(TAU * k / maxf(1, n - 1))) * (footprint * 1.4)
				var px := clampf(cx + off.x, zc.x - hz.x + 0.3, zc.x + hz.x - 0.3)
				var pz := clampf(cz + off.y, zc.z - hz.y + 0.3, zc.z + hz.y - 0.3)
				if not _is_portal_clear(ctx, zid, px, pz, footprint):
					continue
				ctx.reserve(px, pz, footprint * 0.85)
				out.append(Vector3(px, pz, 0.0))
		"center":
			if ctx.is_free(zc.x, zc.z, footprint) and ctx.is_inside(zc.x, zc.z, footprint * 0.5, zid) \
					and _is_portal_clear(ctx, zid, zc.x, zc.z, footprint):
				ctx.reserve(zc.x, zc.z, footprint)
				out.append(Vector3(zc.x, zc.z, PI))
			for ring in range(1, 5):
				if out.size() >= n:
					break
				for i in 6 * ring:
					if out.size() >= n:
						break
					var a := TAU * i / (6.0 * ring)
					var px := zc.x + cos(a) * footprint * 2.1 * ring
					var pz := zc.z + sin(a) * footprint * 2.1 * ring
					if ctx.is_inside(px, pz, footprint * 0.5, zid) and ctx.is_free(px, pz, footprint) \
							and _is_portal_clear(ctx, zid, px, pz, footprint):
						ctx.reserve(px, pz, footprint)
						out.append(Vector3(px, pz, _face(Vector2(px, pz), Vector2(zc.x, zc.z))))
		"along_walls":
			var ex := maxf(0.4, hz.x - footprint * 0.65 - 0.25)
			var ez := maxf(0.4, hz.y - footprint * 0.65 - 0.25)
			var perim := 4.0 * (ex + ez)
			var tries := maxi(n * 4, 16)
			for i in n:
				var base_u := perim * (float(i) + 0.5) / maxf(1, n)
				for step_i in tries:
					var delta := 0.0 if step_i == 0 else ((1.0 if step_i % 2 == 1 else -1.0) * float((step_i + 1) / 2) * (perim / float(tries)))
					var u := fposmod(base_u + delta, perim)
					var pt := Vector2.ZERO
					var yaw := 0.0
					if u < 2.0 * ex:
						pt = Vector2(zc.x - ex + u, zc.z - ez)
						yaw = PI
					elif u < 2.0 * ex + 2.0 * ez:
						pt = Vector2(zc.x + ex, zc.z - ez + (u - 2.0 * ex))
						yaw = PI * 0.5
					elif u < 4.0 * ex + 2.0 * ez:
						pt = Vector2(zc.x + ex - (u - 2.0 * ex - 2.0 * ez), zc.z + ez)
						yaw = 0.0
					else:
						pt = Vector2(zc.x - ex, zc.z + ez - (u - 4.0 * ex - 2.0 * ez))
						yaw = -PI * 0.5
					if _is_portal_clear(ctx, zid, pt.x, pt.y, footprint * 0.7) and ctx.is_free(pt.x, pt.y, footprint * 0.7):
						ctx.reserve(pt.x, pt.y, footprint * 0.85)
						out.append(Vector3(pt.x, pt.y, yaw))
						break
		"ring":
			var r_ring := clampf(minf(hz.x, hz.y) * 0.58, footprint * 1.4, minf(hz.x, hz.y) - footprint - 0.3)
			for i in n:
				var a := TAU * float(i) / maxf(1, n)
				var px := zc.x + cos(a) * r_ring
				var pz := zc.z + sin(a) * r_ring
				if ctx.is_inside(px, pz, footprint * 0.4, zid) and ctx.is_free(px, pz, footprint * 0.85) \
						and _is_portal_clear(ctx, zid, px, pz, footprint):
					ctx.reserve(px, pz, footprint * 0.85)
					out.append(Vector3(px, pz, _face(Vector2(px, pz), Vector2(zc.x, zc.z))))
		"rows":
			var cols := maxi(1, mini(2, int(floor(hz.x / maxf(footprint * 2.0, 1.4)))))
			var rows_n := ceili(float(n) / cols)
			var x_step := minf(2.4, (hz.x * 1.4) / maxf(1, cols))
			var z_step := minf(2.6, (hz.y * 1.4) / maxf(1, rows_n))
			var aid_l := str(entry.get("asset", "")).to_lower()
			var face_aisle := cols == 2 and not bool(zinfo.get("raw", {}).get("open_sky", false)) and not str(entry.kind) in ["pew", "gravestone", "bench"] and not ("pew" in aid_l or "gravestone" in aid_l or "bench" in aid_l)
			var idx := 0
			for r_i in rows_n:
				for c_i in cols:
					if idx >= n:
						break
					var px := zc.x + (float(c_i) - (cols - 1) * 0.5) * x_step
					var pz := zc.z - hz.y * 0.55 + float(r_i) * z_step
					var ryaw := ((-PI * 0.5) if c_i == 0 else (PI * 0.5)) if face_aisle else 0.0
					if ctx.is_inside(px, pz, footprint * 0.4, zid) and ctx.is_free(px, pz, footprint * 0.8) \
							and _is_portal_clear(ctx, zid, px, pz, footprint):
						ctx.reserve(px, pz, footprint * 0.8)
						out.append(Vector3(px, pz, ryaw))
					idx += 1
	var rem := n - out.size()
	if rem > 0:
		var m := clampf(minf(hz.x, hz.y) * 0.14, 0.3, 1.0)
		var rx := maxf(0.2, hz.x - footprint * 0.7 - m)
		var rz := maxf(0.2, hz.y - footprint * 0.7 - m)
		var keep_aligned := mode in ["along_walls", "rows", "ring"]
		var spawn_xz := ctx.spawn_position_xz()
		for _i in rem:
			for attempt in 44:
				var px := zc.x + ctx.rng.randf_range(-rx, rx)
				var pz := zc.z + ctx.rng.randf_range(-rz, rz)
				if attempt < 32 and (Vector2(px, pz).distance_to(spawn_xz) < 2.6 or (absf(px - spawn_xz.x) < 1.55 and pz < spawn_xz.y and pz > spawn_xz.y - 6.5)):
					continue
				if not _is_portal_clear(ctx, zid, px, pz, footprint):
					continue
				if ctx.is_free(px, pz, footprint if attempt < 32 else footprint * 0.65):
					ctx.reserve(px, pz, footprint)
					var fyaw := _inward_cardinal_yaw(Vector2(px, pz), Vector2(zc.x, zc.z)) if keep_aligned else ctx.rng.randf_range(-PI, PI)
					out.append(Vector3(px, pz, fyaw))
					break
	return out


static func _resolve_wall(entry: Dictionary, ctx: MemoryBuildContext, footprint: float, zone_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var n := int(entry.count)
	var zc := Vector3.ZERO
	var hz := ctx.half
	var wall_h := ctx.size.y
	if zone_id != "" and ctx.zone_map.has(zone_id):
		var zinfo: Dictionary = ctx.zone_map[zone_id]
		zc = zinfo.center
		hz = zinfo.half
		wall_h = float((zinfo.size as Vector3).y)
	var wall := str(entry.get("wall", "any"))
	if wall == "any":
		wall = ["north", "east", "west"][ctx.rng.randi() % 3]
	var y_off := float(entry.get("y_offset", 0.0))
	if absf(y_off) < 0.01:
		y_off = minf(2.45, wall_h - 0.55) if str(entry.get("asset", "")) == "shop_awning" else minf(1.65, wall_h * 0.55)
	var y := zc.y + clampf(y_off, 0.1, wall_h - 0.35)
	var span := (hz.x if (wall == "north" or wall == "south") else hz.y) - maxf(0.5, footprint)
	span = maxf(span, 0.4)
	var cuts := _wall_cuts_for(ctx, zone_id, wall, y)
	for i in n:
		var t := 0.0 if n == 1 else lerpf(-span * 0.75, span * 0.75, float(i) / (n - 1))
		if MemorySpec.has_vec(entry.position) and n == 1:
			t = clampf(float(entry.position[0]), -span, span)
		t = _avoid_wall_cuts(t, span, maxf(0.45, footprint * 1.15), cuts)
		var px := zc.x
		var pz := zc.z
		var yaw := 0.0
		match wall:
			"north":
				px = zc.x + t
				pz = zc.z - hz.y + 0.07
				yaw = PI
			"south":
				px = zc.x + t
				pz = zc.z + hz.y - 0.07
				yaw = 0.0
			"west":
				px = zc.x - hz.x + 0.07
				pz = zc.z + t
				yaw = -PI * 0.5
			"east":
				px = zc.x + hz.x - 0.07
				pz = zc.z + t
				yaw = PI * 0.5
		out.append({"x": px, "y": y, "z": pz, "yaw": yaw, "has_y": true, "zone_id": zone_id})
	return out


static func _is_portal_clear(ctx: MemoryBuildContext, zone_id: String, x: float, z: float, r: float) -> bool:
	var zc := Vector3.ZERO
	var hz := ctx.half
	if zone_id != "" and ctx.zone_map.has(zone_id):
		var zinfo: Dictionary = ctx.zone_map[zone_id]
		zc = zinfo.center
		hz = zinfo.half
	var raw_wc: Dictionary = (ctx.zone_map[zone_id] as Dictionary).get("wall_cuts", {}) if (zone_id != "" and ctx.zone_map.has(zone_id)) else ctx.single_wall_cuts
	if raw_wc.is_empty():
		return true
	var prox := r + 1.25
	var checks := [
		["north", absf(z - (zc.z - hz.y)), x - zc.x],
		["south", absf(z - (zc.z + hz.y)), x - zc.x],
		["west", absf(x - (zc.x - hz.x)), z - zc.z],
		["east", absf(x - (zc.x + hz.x)), z - zc.z],
	]
	for item: Array in checks:
		if float(item[1]) > prox:
			continue
		var u := float(item[2])
		for c: Dictionary in raw_wc.get(str(item[0]), []):
			if float(c.y0) < 0.5 and u >= float(c.u0) - r - 0.55 and u <= float(c.u1) + r + 0.55:
				return false
	return true


static func _inward_cardinal_yaw(pt: Vector2, center: Vector2) -> float:
	var d := center - pt
	if d.length_squared() < 0.04:
		return 0.0
	if absf(d.x) > absf(d.y):
		return (-PI * 0.5) if d.x > 0.0 else (PI * 0.5)
	return PI if d.y > 0.0 else 0.0


static func _wall_cuts_for(ctx: MemoryBuildContext, zone_id: String, wall: String, y: float) -> Array:
	var raw_cuts: Array = []
	if zone_id != "" and ctx.zone_map.has(zone_id):
		var wc: Dictionary = (ctx.zone_map[zone_id] as Dictionary).get("wall_cuts", {})
		raw_cuts = wc.get(wall, [])
	elif ctx.single_wall_cuts.has(wall):
		raw_cuts = ctx.single_wall_cuts.get(wall, [])
	var blocking: Array = []
	for c: Dictionary in raw_cuts:
		if y >= float(c.y0) - 0.35 and y <= float(c.y1) + 0.35:
			blocking.append([float(c.u0), float(c.u1)])
	return blocking


static func _avoid_wall_cuts(t: float, span: float, margin: float, cuts: Array) -> float:
	if cuts.is_empty():
		return t
	var blocked := false
	for iv: Array in cuts:
		if t > float(iv[0]) - margin and t < float(iv[1]) + margin:
			blocked = true
			break
	if not blocked:
		return t
	# Find closest solid point on [-span, span] outside all cuts + margin.
	var best_t := t
	var best_d := INF
	var step := 0.45
	var s := -span
	while s <= span + 0.01:
		var ok := true
		for iv: Array in cuts:
			if s > float(iv[0]) - margin and s < float(iv[1]) + margin:
				ok = false
				break
		if ok:
			var d := absf(s - t)
			if d < best_d:
				best_d = d
				best_t = s
		s += step
	return best_t


static func _resolve_ceiling(entry: Dictionary, ctx: MemoryBuildContext, _footprint: float, zone_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var n := int(entry.count)
	var zc := Vector3.ZERO
	var hz := ctx.half
	var wall_h := ctx.size.y
	if zone_id != "" and ctx.zone_map.has(zone_id):
		var zinfo: Dictionary = ctx.zone_map[zone_id]
		zc = zinfo.center
		hz = zinfo.half
		wall_h = float((zinfo.size as Vector3).y)
	var y := zc.y + wall_h - 0.15 - float(entry.get("y_offset", 0.0))
	for i in n:
		var t := 0.0 if n == 1 else lerpf(-0.55, 0.55, float(i) / (n - 1))
		var px := zc.x + (float(entry.position[0]) if (MemorySpec.has_vec(entry.position) and n == 1) else 0.0)
		var pz := zc.z + (float(entry.position[2]) if (MemorySpec.has_vec(entry.position) and n == 1) else t * hz.y)
		out.append({"x": px, "y": y, "z": pz, "yaw": 0.0, "has_y": true, "zone_id": zone_id})
	return out


static func _resolve_relative(entry: Dictionary, ctx: MemoryBuildContext, footprint: float, anchor: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var parents: Array = ctx.placed_by_id.get(str(entry.get("target_id", "")), [])
	if parents.is_empty():
		var fallback := resolve(entry, ctx, footprint)
		for sp in fallback:
			out.append({"x": sp.x, "y": 0.0, "z": sp.y, "yaw": sp.z, "has_y": false, "zone_id": str(entry.get("zone", ""))})
		return out
	var n := int(entry.count)
	var y_off := float(entry.get("y_offset", 0.0))
	for i in n:
		var p: MemoryObject = parents[i % parents.size()]
		var pp := p.position
		var slot := i / parents.size()
		var slots := ceili(float(n) / parents.size())
		match anchor:
			"on_object":
				var spread := clampf(minf(p.footprint * 0.45, maxf(0.05, p.footprint - footprint * 0.55)), 0.04, 0.52)
				var ang := p.rotation.y + TAU * float(slot) / maxf(1, slots) + 0.35
				var rad := 0.0 if slots == 1 else spread
				out.append({
					"x": pp.x + cos(ang) * rad,
					"y": pp.y + p.top_surface_y() + y_off,
					"z": pp.z + sin(ang) * rad,
					"yaw": p.rotation.y,
					"has_y": true,
					"zone_id": str(entry.get("zone", "")),
				})
			"around_object":
				var zid := str(entry.get("zone", ""))
				var base_r := p.footprint + footprint + 0.38
				var best := Vector2(pp.x + cos(p.rotation.y + TAU * float(i) / maxf(1, n)) * base_r,
						pp.z + sin(p.rotation.y + TAU * float(i) / maxf(1, n)) * base_r)
				var placed_ring := false
				var cand_count := maxi(n * 2, 12)
				for ring_step in [0.0, 0.35, -0.15]:
					var rr := maxf(p.footprint + footprint * 0.65, base_r + ring_step)
					for k in cand_count:
						var a := p.rotation.y + TAU * float(i) / maxf(1, n) + TAU * float(k) / float(cand_count)
						var px := pp.x + cos(a) * rr
						var pz := pp.z + sin(a) * rr
						if not ctx.is_inside(px, pz, footprint * 0.35, zid):
							continue
						if not _is_portal_clear(ctx, zid, px, pz, footprint * 0.45):
							continue
						if ctx.is_free(px, pz, footprint * 0.55):
							best = Vector2(px, pz)
							ctx.reserve(px, pz, footprint * 0.72)
							placed_ring = true
							break
					if placed_ring:
						break
				if not placed_ring:
					ctx.reserve(best.x, best.y, footprint * 0.65)
				out.append({
					"x": best.x,
					"y": pp.y + y_off,
					"z": best.y,
					"yaw": _face(best, Vector2(pp.x, pp.z)),
					"has_y": true,
					"zone_id": zid,
				})
			"hanging":
				out.append({
					"x": pp.x,
					"y": pp.y + p.top_surface_y() + maxf(1.3, y_off),
					"z": pp.z,
					"yaw": p.rotation.y,
					"has_y": true,
					"zone_id": str(entry.get("zone", "")),
				})
	return out


static func resolve(entry: Dictionary, ctx: MemoryBuildContext, footprint: float) -> Array[Vector3]:
	var n := int(entry.count)
	var out: Array[Vector3] = []
	var mode: String = entry.placement
	var kind: String = entry.kind
	# Boats belong on the water; everything else on land.
	var on_water: bool = kind == "boat" and ctx.layout_kind == "shore"
	match mode:
		"explicit": out = _explicit(entry, ctx, n, footprint)
		"center": out = _cluster(ctx, Vector2.ZERO, n, footprint, PI)
		"ring": out = _ring(entry, ctx, n, footprint)
		"rows": out = _rows(ctx, n, footprint, kind)
		"along_walls": out = _along_walls(ctx, n, footprint)
		"path": out = _path(ctx, n, footprint)
		_: out = _scatter(ctx, n, footprint, on_water)
	# Structured layouts can collide with columns or earlier objects: whatever
	# did not fit goes to the nearest free random spots instead.
	if out.size() < n and mode != "scatter":
		out.append_array(_scatter(ctx, n - out.size(), footprint, on_water, true))
	var skipped := n - out.size()
	if skipped > 0:
		ctx.count("placement_skipped", skipped)
	return out


## Half-width of the walkway kept clear down the middle of corridors (explicit
## positions may still use it: "a wheelchair left in the middle").
const CORRIDOR_WALKWAY := 0.45


## `hug`: the object stands against a wall, turned parallel to it, so only
## about half its footprint sticks out into the room.
static func _try(ctx: MemoryBuildContext, x: float, z: float, r: float, hug: bool = false) -> bool:
	var depth := r * (0.5 if hug else 0.8)
	if not ctx.is_inside(x, z, maxf(0.15 if hug else 0.25, depth)):
		return false
	if ctx.layout_kind == "corridor" and absf(x) - depth < CORRIDOR_WALKWAY:
		return false
	if not ctx.is_free(x, z, r):
		return false
	if not _is_portal_clear(ctx, "", x, z, r * 0.65):
		return false
	ctx.reserve(x, z, r)
	return true


## Like _try, but nudges the point outward in a small spiral when it is taken.
## Returns the position used, or null.
static func _try_near(ctx: MemoryBuildContext, x: float, z: float, r: float, hug: bool = false) -> Variant:
	if _try(ctx, x, z, r, hug):
		return Vector2(x, z)
	for ring in range(1, 4):
		var d := r * 0.8 * ring
		for i in 8:
			var a := TAU * i / 8.0 + ring * 0.3
			var px := x + cos(a) * d
			var pz := z + sin(a) * d
			if _try(ctx, px, pz, r, hug):
				return Vector2(px, pz)
	return null


static func _face(from: Vector2, to: Vector2) -> float:
	var dlt := to - from
	return atan2(-dlt.x, -dlt.y)


static func _explicit(entry: Dictionary, ctx: MemoryBuildContext, n: int, r: float) -> Array[Vector3]:
	var p := MemorySpec.vec3(entry.position)
	var c := Vector2(clampf(p.x, -ctx.half.x + r, ctx.half.x - r), clampf(p.z, -ctx.half.y + r, ctx.half.y - r))
	if n == 1:
		ctx.reserve(c.x, c.y, r)
		return [Vector3(c.x, c.y, 0.0)]
	return _cluster(ctx, c, n, r, 0.0)


static func _cluster(ctx: MemoryBuildContext, c: Vector2, n: int, r: float, yaw: float) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if _try(ctx, c.x, c.y, r):
		out.append(Vector3(c.x, c.y, yaw))
	var ring := 1
	while out.size() < n and ring < 8:
		var around := 6 * ring
		for i in around:
			if out.size() >= n:
				break
			var a := TAU * i / around + ring * 0.4
			var d := r * 2.3 * ring
			var x := c.x + cos(a) * d
			var z := c.y + sin(a) * d
			if _try(ctx, x, z, r):
				out.append(Vector3(x, z, yaw + ctx.rng.randf_range(-0.4, 0.4)))
		ring += 1
	return out


static func _scatter(ctx: MemoryBuildContext, n: int, r: float, on_water: bool, cardinal_yaw: bool = false) -> Array[Vector3]:
	var out: Array[Vector3] = []
	# Keep off the walls, but in small rooms the full margin leaves no floor.
	var m := minf(MARGIN, minf(ctx.half.x, ctx.half.y) * 0.15)
	var ex := maxf(ctx.half.x - r - m, 0.0)
	var ez := maxf(ctx.half.y - r - m, 0.0)
	var spawn_xz := ctx.spawn_position_xz()
	for i in n:
		for attempt in 40:
			var x := ctx.rng.randf_range(-ex, ex)
			var z := ctx.rng.randf_range(-ez, ez)
			if attempt < 28 and Vector2(x, z).distance_to(spawn_xz) < 2.2:
				continue
			if ctx.layout_kind == "shore" and (on_water != (z < ctx.shore_z - 2.0)):
				continue
			if _try(ctx, x, z, r):
				var syaw := _inward_cardinal_yaw(Vector2(x, z), Vector2.ZERO) if cardinal_yaw else ctx.rng.randf_range(-PI, PI)
				out.append(Vector3(x, z, syaw))
				break
	return out


static func _ring(entry: Dictionary, ctx: MemoryBuildContext, n: int, r: float) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var c := Vector2.ZERO
	if MemorySpec.has_vec(entry.position):
		var p := MemorySpec.vec3(entry.position)
		c = Vector2(p.x, p.z)
	var radius := minf(ctx.half.x, ctx.half.y) * 0.62
	radius = maxf(radius, r * n / PI)
	radius = minf(radius, minf(ctx.half.x, ctx.half.y) - r - 0.5)
	for i in n:
		var a := TAU * i / n + PI * 0.5
		var p: Variant = _try_near(ctx, c.x + cos(a) * radius, c.y + sin(a) * radius, r)
		if p != null:
			out.append(Vector3(p.x, p.y, _face(p, c)))
	return out


## Rows facing the far end (-Z): pews either side of a central aisle indoors,
## a planted grid (orchard, graves) outdoors.
static func _rows(ctx: MemoryBuildContext, n: int, r: float, kind: String) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var spacing := maxf(r * 1.2, 1.4) if kind == "pew" else maxf(r * 2.6, 2.0)
	var z_front := -ctx.half.y + ctx.half.y * 0.35
	var z_back := ctx.half.y - 5.0
	if ctx.interior:
		var aisle := 1.6
		var inner: float = aisle + r
		var cols := 2
		var rows := ceili(float(n) / cols)
		var row_step := minf(spacing, (z_back - z_front) / maxf(1, rows - 1)) if rows > 1 else spacing
		var i := 0
		for row in rows:
			for side: float in [-1.0, 1.0]:
				if i >= n:
					break
				var x := side * inner
				var z := z_front + row * row_step
				if _try(ctx, x, z, r * 0.45):
					out.append(Vector3(x, z, 0.0))
				i += 1
		return out
	var w := ctx.half.x * 2.0 - 2.0 * MARGIN - 6.0
	var dd := ctx.half.y * 2.0 - 2.0 * MARGIN - 10.0
	var cols_n := maxi(1, ceili(sqrt(n * w / maxf(dd, 1.0))))
	var rows_n := ceili(float(n) / cols_n)
	var sx := minf(w / maxf(1, cols_n - 1), spacing * 2.0) if cols_n > 1 else 0.0
	var sz := minf(dd / maxf(1, rows_n - 1), spacing * 2.0) if rows_n > 1 else 0.0
	var x0 := -sx * (cols_n - 1) * 0.5
	var z0 := -sz * (rows_n - 1) * 0.5 - 2.0
	for idx in n:
		var cx := idx % cols_n
		var cz := floori(float(idx) / cols_n)
		var x := x0 + cx * sx + ctx.rng.randf_range(-0.3, 0.3)
		var z := z0 + cz * sz + ctx.rng.randf_range(-0.3, 0.3)
		if _try(ctx, x, z, r * 0.8):
			out.append(Vector3(x, z, ctx.rng.randf_range(-0.2, 0.2)))
	return out


static func _along_walls(ctx: MemoryBuildContext, n: int, r: float) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var inset := r * 0.5 + 0.2
	var hx := ctx.half.x - inset
	var hz := ctx.half.y - inset
	var perimeter := 4.0 * (hx + hz)
	for i in n:
		var u := perimeter * (float(i) + 0.5) / n
		var p: Vector2
		var face: float
		if u < 2.0 * hx:
			p = Vector2(-hx + u, -hz)
			face = PI # facing +z, into the room
		elif u < 2.0 * hx + 2.0 * hz:
			p = Vector2(hx, -hz + (u - 2.0 * hx))
			face = PI * 0.5
		elif u < 4.0 * hx + 2.0 * hz:
			p = Vector2(hx - (u - 2.0 * hx - 2.0 * hz), hz)
			face = 0.0
		else:
			p = Vector2(-hx, hz - (u - 4.0 * hx - 2.0 * hz))
			face = -PI * 0.5
		var q: Variant = _try_near(ctx, p.x, p.y, r, true)
		if q != null:
			out.append(Vector3(q.x, q.y, face))
	return out


static func _path(ctx: MemoryBuildContext, n: int, r: float) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var spawn := ctx.spawn_position_xz()
	var far := Vector2(0.0, -ctx.half.y + 3.0)
	for i in n:
		var t := (float(i) + 1.0) / (n + 1.0)
		var p := spawn.lerp(far, t)
		var side := -1.0 if i % 2 == 0 else 1.0
		p.x += side * 2.6
		var q: Variant = _try_near(ctx, p.x, p.y, r)
		if q != null:
			out.append(Vector3(q.x, q.y, _face(q, Vector2(0.0, q.y))))
	return out
