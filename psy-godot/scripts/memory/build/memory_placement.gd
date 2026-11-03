class_name MemoryPlacement
extends RefCounted
## Turns an object entry's placement mode into concrete floor positions.
## Deterministic for a given seed. Returns Array of Vector3(x, z, yaw) where
## yaw makes the object's front (-Z) face the intended direction. Positions
## that would overlap reserved space are skipped and counted in the manifest.

const MARGIN := 1.2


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
		out.append_array(_scatter(ctx, n - out.size(), footprint, on_water))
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


static func _scatter(ctx: MemoryBuildContext, n: int, r: float, on_water: bool) -> Array[Vector3]:
	var out: Array[Vector3] = []
	# Keep off the walls, but in small rooms the full margin leaves no floor.
	var m := minf(MARGIN, minf(ctx.half.x, ctx.half.y) * 0.15)
	var ex := maxf(ctx.half.x - r - m, 0.0)
	var ez := maxf(ctx.half.y - r - m, 0.0)
	for i in n:
		for attempt in 40:
			var x := ctx.rng.randf_range(-ex, ex)
			var z := ctx.rng.randf_range(-ez, ez)
			if ctx.layout_kind == "shore" and (on_water != (z < ctx.shore_z - 2.0)):
				continue
			if _try(ctx, x, z, r):
				out.append(Vector3(x, z, ctx.rng.randf_range(-PI, PI)))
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
