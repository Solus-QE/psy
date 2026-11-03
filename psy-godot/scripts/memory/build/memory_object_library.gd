class_name MemoryObjectLibrary
extends RefCounted
## Procedural constructors for every whitelisted MemorySchema.OBJECT_KINDS
## entry. Each builds geometry + collision under a MemoryObject whose local
## origin sits on the ground and whose front faces -Z. Dimensions are scaled
## directly (never via node scale) so collision shapes stay well-formed.
## The Victorian kinds instance the Milestone 1 room props as they are.

const DEFAULT_MATERIAL := {
	"statue": "marble", "pew": "dark_wood", "altar": "stone", "column": "stone",
	"broken_pillar": "stone", "candle": "metal", "candelabra": "metal", "chandelier": "metal",
	"lantern": "metal", "lamp_post": "metal", "bonfire": "wood", "tree_bare": "dark_wood",
	"tree_leafy": "wood", "tree_pine": "dark_wood", "rock": "stone", "bench": "wood",
	"table": "wood", "well": "stone", "fence": "wood", "gravestone": "stone", "crate": "wood",
	"barrel": "wood", "swing": "wood", "boat": "wood", "rubble": "stone", "fountain": "stone",
	"door": "dark_wood", "mirror": "dark_wood",
}

## Footprint radius and height at scale 1 (used for placement and interaction volumes).
const DIMENSIONS := {
	"statue": [0.55, 2.4], "pew": [1.4, 1.0], "altar": [1.3, 1.2], "column": [0.6, 6.0],
	"broken_pillar": [0.9, 2.5], "candle": [0.25, 1.4], "candelabra": [0.35, 1.7],
	"chandelier": [0.9, 1.2], "lantern": [0.25, 0.6], "lamp_post": [0.3, 3.4], "bonfire": [0.8, 1.0],
	"tree_bare": [0.9, 5.5], "tree_leafy": [1.6, 6.0], "tree_pine": [1.4, 7.0], "rock": [0.8, 0.9],
	"bench": [0.9, 0.9], "table": [0.9, 0.8], "well": [1.1, 2.6], "fence": [1.5, 1.1],
	"gravestone": [0.45, 1.0], "crate": [0.55, 0.9], "barrel": [0.4, 0.95], "swing": [1.3, 2.7],
	"boat": [1.7, 0.7], "rubble": [1.1, 0.5], "fountain": [1.7, 2.0], "door": [0.8, 2.4],
	"mirror": [0.5, 1.9],
	"chair": [0.4, 1.0], "bed": [1.3, 2.2], "armchair": [0.6, 1.1], "bookshelf": [0.8, 2.2],
	"wardrobe": [0.8, 2.3], "grandfather_clock": [0.4, 2.2],
}

const DEFAULT_MESSAGES := {
	"statue": "A robed figure in pale stone. Its face has been worn smooth by hands.",
	"pew": "The wood is polished where someone sat every day.",
	"altar": "Cold stone. Wax has run down the front and set like tears.",
	"broken_pillar": "It broke a long time ago. The edges are still sharp.",
	"candle": "A tall candle on an iron stand.",
	"candelabra": "Five arms of black iron. One candle is shorter than the others.",
	"chandelier": "It turns very slightly, though there is no wind.",
	"lantern": "A tin lantern. The glass is fogged from the inside.",
	"lamp_post": "A lamp post, alone, lighting nothing in particular.",
	"bonfire": "The fire gives light but no warmth.",
	"tree_bare": "Bare branches. Something was carved into the bark and then scratched out.",
	"tree_leafy": "The leaves move a moment after the wind does.",
	"tree_pine": "It smells of resin and of somewhere else.",
	"rock": "Just a stone. Warmer than it should be.",
	"bench": "Someone left the shape of themselves in the frost on the seat.",
	"table": "Set for a meal that nobody finished.",
	"well": "You can't see the bottom. You can hear it, though.",
	"fence": "The paint is coming off in long curls.",
	"gravestone": "The name has weathered away. The date is tomorrow's.",
	"crate": "Nailed shut. Something inside shifts its weight.",
	"barrel": "It sloshes, though it looks empty.",
	"swing": "The ropes creak in a rhythm, like breathing.",
	"boat": "A rowboat, half full of black water. The oars are missing.",
	"rubble": "Fallen masonry. Some of the pieces have fingerprints in them.",
	"fountain": "The water runs upward for a moment when you aren't looking.",
	"door": "A door standing on its own, connected to nothing.",
	"mirror": "Your reflection is a moment late.",
	"column": "Cold stone, higher than you can see.",
	"chair": "This chair is from your room.",
	"bed": "Your bed. It shouldn't be here.",
	"armchair": "The armchair from your room. The cushion is still warm.",
	"bookshelf": "Your books, all with the same blank spine.",
	"wardrobe": "Your wardrobe. It is slightly open. It is always slightly open.",
	"grandfather_clock": "The clock from your room, ticking out of time with itself.",
}

const LIGHT_PRESETS := {
	"candle": [Color(1.0, 0.68, 0.38), 0.9, 4.5, 0.35],
	"candelabra": [Color(1.0, 0.68, 0.38), 1.4, 5.5, 0.3],
	"chandelier": [Color(1.0, 0.72, 0.45), 2.4, 10.0, 0.2],
	"lantern": [Color(1.0, 0.76, 0.48), 1.3, 6.0, 0.15],
	"lamp_post": [Color(1.0, 0.8, 0.55), 2.6, 11.0, 0.06],
	"bonfire": [Color(1.0, 0.5, 0.2), 3.2, 12.0, 0.45],
}


static func has_kind(kind: String) -> bool:
	return DIMENSIONS.has(kind)


static func dims(kind: String) -> Array:
	return DIMENSIONS.get(kind, [0.5, 1.0])


static func default_message(kind: String) -> String:
	return DEFAULT_MESSAGES.get(kind, "It is exactly as you remember it, which is wrong.")


## Builds `kind` into `o`. Returns false for unknown kinds.
static func build(kind: String, o: MemoryObject, ctx: MemoryBuildContext, entry: Dictionary) -> bool:
	if not has_kind(kind):
		return false
	var victorian := kind in MemorySchema.VICTORIAN_PROP_KINDS
	var s: float = 1.0 if victorian else float(entry.get("scale", 1.0))
	var mat := MemoryMaterials.get_mat(entry.get("material", "default"), DEFAULT_MATERIAL.get(kind, "stone"), entry.get("color", ""))
	var dm := dims(kind)
	o.kind = kind
	o.footprint = dm[0] * s
	o.height = dm[1] * s
	var k := _Kit.new(o, ctx, s)
	match kind:
		"statue": _statue(k, mat)
		"pew": _pew(k, mat)
		"altar": _altar(k, mat)
		"column": _column(k, mat)
		"broken_pillar": _broken_pillar(k, mat)
		"candle": _candle(k, mat)
		"candelabra": _candelabra(k, mat)
		"chandelier": _chandelier(k, mat)
		"lantern": _lantern(k, mat)
		"lamp_post": _lamp_post(k, mat)
		"bonfire": _bonfire(k, mat)
		"tree_bare": _tree_bare(k, mat, entry)
		"tree_leafy": _tree_leafy(k, mat, entry)
		"tree_pine": _tree_pine(k, mat, entry)
		"rock": _rock(k, mat)
		"bench": _bench(k, mat)
		"table": _table(k, mat)
		"well": _well(k, mat)
		"fence": _fence(k, mat)
		"gravestone": _gravestone(k, mat)
		"crate": _crate(k, mat)
		"barrel": _barrel(k, mat)
		"swing": _swing(k, mat)
		"boat": _boat(k, mat)
		"rubble": _rubble(k, mat)
		"fountain": _fountain(k, mat)
		"door": _door(k, mat)
		"mirror": _mirror(k, mat)
		_: _victorian(k, kind)
	return true


# --- Construction kit -----------------------------------------------------------------

class _Kit:
	var o: MemoryObject
	var ctx: MemoryBuildContext
	var s: float

	func _init(p_o: MemoryObject, p_ctx: MemoryBuildContext, p_s: float) -> void:
		o = p_o
		ctx = p_ctx
		s = p_s

	func box(size: Vector3, center: Vector3, mat: Material, collide: bool = false, rot: Vector3 = Vector3.ZERO, parent: Node3D = null) -> MeshInstance3D:
		var p := parent if parent else o
		var mi := ProcGeo.box(p, size * s, center * s, mat, rot)
		if collide:
			ctx.collider_box(p, size * s, center * s, rot)
		return mi

	func cyl(r: float, h: float, center: Vector3, mat: Material, collide: bool = false, top: float = -1.0, rot: Vector3 = Vector3.ZERO, sides: int = 12, parent: Node3D = null) -> MeshInstance3D:
		var p := parent if parent else o
		var mi := ProcGeo.cylinder(p, r * s, h * s, center * s, mat, rot, sides, top * s if top >= 0.0 else -1.0)
		if collide:
			ctx.collider_cylinder(p, maxf(r, top) * s, h * s, center * s)
		return mi

	func sphere(r: float, center: Vector3, mat: Material, sc: Vector3 = Vector3.ONE, parent: Node3D = null) -> MeshInstance3D:
		var p := parent if parent else o
		return ProcGeo.sphere(p, r * s, center * s, mat, sc, 12)

	func collide_box(size: Vector3, center: Vector3, parent: Node3D = null) -> void:
		ctx.collider_box(parent if parent else o, size * s, center * s)

	func flame(pos: Vector3, size: float = 1.0, parent: Node3D = null) -> void:
		var p := parent if parent else o
		var f := ProcGeo.sphere(p, 0.03 * size * s, pos * s, MatLib.get_mat(&"flame"), Vector3(1, 2.2, 1), 8)
		o.light_meshes.append(f)

	func light_at(pos: Vector3) -> void:
		o.light_points.append(pos * s)

	func pivot(pos: Vector3) -> Node3D:
		var n := Node3D.new()
		n.name = "Pivot"
		n.position = pos * s
		o.add_child(n)
		return n


# --- Kinds ------------------------------------------------------------------------------

static func _statue(k: _Kit, mat: Material) -> void:
	var plinth := MemoryMaterials.get_mat("stone")
	k.box(Vector3(0.9, 0.6, 0.9), Vector3(0, 0.3, 0), plinth)
	k.cyl(0.34, 1.35, Vector3(0, 1.28, 0), mat, false, 0.2)
	k.box(Vector3(0.62, 0.2, 0.3), Vector3(0, 1.98, 0), mat)
	k.sphere(0.15, Vector3(0, 2.2, -0.02), mat, Vector3(1, 1.15, 1))
	k.sphere(0.19, Vector3(0, 2.24, 0.03), mat, Vector3(1.05, 1.1, 1.1)) # hood
	k.box(Vector3(0.1, 0.62, 0.12), Vector3(-0.2, 1.62, -0.16), mat, false, Vector3(-35, 0, 12))
	k.box(Vector3(0.1, 0.62, 0.12), Vector3(0.2, 1.62, -0.16), mat, false, Vector3(-35, 0, -12))
	k.sphere(0.08, Vector3(0, 1.42, -0.34), mat) # clasped hands
	k.collide_box(Vector3(0.9, 2.4, 0.9), Vector3(0, 1.2, 0))


static func _pew(k: _Kit, mat: Material) -> void:
	k.box(Vector3(2.6, 0.08, 0.45), Vector3(0, 0.45, 0), mat)
	k.box(Vector3(2.6, 0.62, 0.06), Vector3(0, 0.8, 0.22), mat, false, Vector3(-8, 0, 0))
	for x: float in [-1.28, 1.28]:
		k.box(Vector3(0.07, 0.95, 0.52), Vector3(x, 0.47, 0.02), mat)
	k.box(Vector3(2.5, 0.06, 0.1), Vector3(0, 0.15, -0.15), mat)
	k.collide_box(Vector3(2.7, 0.95, 0.56), Vector3(0, 0.47, 0.02))


static func _altar(k: _Kit, mat: Material) -> void:
	k.box(Vector3(2.2, 1.0, 1.0), Vector3(0, 0.5, 0), mat, true)
	k.box(Vector3(2.4, 0.1, 1.15), Vector3(0, 1.05, 0), mat)
	k.box(Vector3(1.0, 0.85, 0.02), Vector3(0, 0.62, -0.51), MemoryMaterials.get_mat("fabric"))
	var wax := MatLib.get_mat(&"wax")
	for x: float in [-0.8, 0.8]:
		k.cyl(0.04, 0.3, Vector3(x, 1.25, 0.1), wax)
		k.flame(Vector3(x, 1.43, 0.1))


static func _column(k: _Kit, mat: Material) -> void:
	var h: float = clampf(k.ctx.size.y if k.ctx.interior else 6.0, 3.0, 12.0) / k.s
	k.o.height = h * k.s
	k.box(Vector3(1.1, 0.5, 1.1), Vector3(0, 0.25, 0), mat)
	k.cyl(0.42, h - 1.0, Vector3(0, 0.5 + (h - 1.0) * 0.5, 0), mat, false)
	k.box(Vector3(1.0, 0.5, 1.0), Vector3(0, h - 0.25, 0), mat)
	k.ctx.collider_cylinder(k.o, 0.55 * k.s, h * k.s, Vector3(0, h * 0.5 * k.s, 0))


static func _broken_pillar(k: _Kit, mat: Material) -> void:
	var h := k.ctx.rng.randf_range(1.0, 2.6)
	k.o.height = h * k.s
	k.box(Vector3(1.1, 0.5, 1.1), Vector3(0, 0.25, 0), mat)
	k.cyl(0.42, h - 0.5, Vector3(0, 0.5 + (h - 0.5) * 0.5, 0), mat, false, 0.38)
	k.ctx.collider_cylinder(k.o, 0.55 * k.s, h * k.s, Vector3(0, h * 0.5 * k.s, 0))
	k.cyl(0.4, 1.8, Vector3(0.9, 0.4, 0.5), mat, false, -1.0, Vector3(0, 30, 88))
	k.collide_box(Vector3(1.9, 0.8, 0.8), Vector3(0.9, 0.4, 0.5))


static func _candle(k: _Kit, mat: Material) -> void:
	k.cyl(0.18, 0.04, Vector3(0, 0.02, 0), mat)
	k.cyl(0.025, 1.1, Vector3(0, 0.57, 0), mat)
	k.cyl(0.08, 0.04, Vector3(0, 1.13, 0), mat)
	k.cyl(0.045, 0.25, Vector3(0, 1.27, 0), MatLib.get_mat(&"wax"))
	k.flame(Vector3(0, 1.43, 0), 1.3)
	k.light_at(Vector3(0, 1.5, 0))
	k.ctx.collider_cylinder(k.o, 0.15 * k.s, 1.4 * k.s, Vector3(0, 0.7 * k.s, 0))


static func _candelabra(k: _Kit, mat: Material) -> void:
	k.cyl(0.25, 0.05, Vector3(0, 0.025, 0), mat)
	k.cyl(0.03, 1.35, Vector3(0, 0.7, 0), mat)
	k.box(Vector3(0.7, 0.03, 0.03), Vector3(0, 1.35, 0), mat)
	var wax := MatLib.get_mat(&"wax")
	for x: float in [-0.33, -0.16, 0.0, 0.16, 0.33]:
		var y := 1.4 + (0.08 if x == 0.0 else 0.0)
		k.cyl(0.03, 0.18, Vector3(x, y + 0.08, 0), wax)
		k.flame(Vector3(x, y + 0.21, 0))
	k.light_at(Vector3(0, 1.7, 0))
	k.ctx.collider_cylinder(k.o, 0.2 * k.s, 1.6 * k.s, Vector3(0, 0.8 * k.s, 0))


static func _chandelier(k: _Kit, mat: Material) -> void:
	# Hangs from the ceiling (or 5 m up outdoors); no collision.
	var top: float = (k.ctx.ceiling if k.ctx.interior else 6.0) / k.s
	var hang := clampf(top - 3.2, 2.2, 9.0)
	var p := k.pivot(Vector3(0, top, 0))
	k.o.pivot = p
	var drop := top - hang
	k.cyl(0.015, drop, Vector3(0, -drop * 0.5, 0), mat, false, -1.0, Vector3.ZERO, 6, p)
	k.cyl(0.8, 0.06, Vector3(0, -drop, 0), mat, false, -1.0, Vector3.ZERO, 16, p)
	k.cyl(0.3, 0.3, Vector3(0, -drop + 0.15, 0), mat, false, 0.05, Vector3.ZERO, 10, p)
	var wax := MatLib.get_mat(&"wax")
	for i in 8:
		var a := TAU * i / 8.0
		var c := Vector3(cos(a) * 0.75, -drop + 0.12, sin(a) * 0.75)
		k.cyl(0.03, 0.18, c, wax, false, -1.0, Vector3.ZERO, 6, p)
		k.flame(c + Vector3(0, 0.13, 0), 1.0, p)
	k.o.height = 1.0 * k.s
	k.light_at(Vector3(0, hang, 0))


static func _lantern(k: _Kit, mat: Material) -> void:
	k.box(Vector3(0.24, 0.03, 0.24), Vector3(0, 0.015, 0), mat)
	for x: float in [-0.1, 0.1]:
		for z: float in [-0.1, 0.1]:
			k.box(Vector3(0.02, 0.36, 0.02), Vector3(x, 0.2, z), mat)
	k.box(Vector3(0.26, 0.04, 0.26), Vector3(0, 0.39, 0), mat)
	k.cyl(0.1, 0.12, Vector3(0, 0.47, 0), mat, false, 0.02)
	var glow := ProcGeo.box(k.o, Vector3(0.17, 0.3, 0.17) * k.s, Vector3(0, 0.2, 0) * k.s, MatLib.get_mat(&"lamp_glow"))
	k.o.light_meshes.append(glow)
	k.light_at(Vector3(0, 0.3, 0))
	k.collide_box(Vector3(0.28, 0.55, 0.28), Vector3(0, 0.27, 0))


static func _lamp_post(k: _Kit, mat: Material) -> void:
	k.cyl(0.18, 0.3, Vector3(0, 0.15, 0), mat, false, 0.1)
	k.cyl(0.06, 3.0, Vector3(0, 1.75, 0), mat)
	k.box(Vector3(0.36, 0.05, 0.36), Vector3(0, 3.1, 0), mat)
	var glow := ProcGeo.box(k.o, Vector3(0.28, 0.34, 0.28) * k.s, Vector3(0, 3.3, 0) * k.s, MatLib.get_mat(&"lamp_glow"))
	k.o.light_meshes.append(glow)
	k.cyl(0.24, 0.16, Vector3(0, 3.55, 0), mat, false, 0.03)
	k.light_at(Vector3(0, 3.25, 0))
	k.ctx.collider_cylinder(k.o, 0.18 * k.s, 3.4 * k.s, Vector3(0, 1.7 * k.s, 0))


static func _bonfire(k: _Kit, mat: Material) -> void:
	var stone := MemoryMaterials.get_mat("stone")
	for i in 9:
		var a := TAU * i / 9.0
		k.sphere(0.16, Vector3(cos(a) * 0.65, 0.08, sin(a) * 0.65), stone, Vector3(1.2, 0.7, 1.0))
	for i in 5:
		k.cyl(0.07, 1.0, Vector3(0, 0.25, 0), mat, false, -1.0, Vector3(70, i * 72.0, 0), 7)
	var big := MatLib.get_mat(&"flame")
	for i in 4:
		var f := ProcGeo.sphere(k.o, 0.16 * k.s, Vector3(k.ctx.rng.randf_range(-0.15, 0.15), 0.45, k.ctx.rng.randf_range(-0.15, 0.15)) * k.s, big, Vector3(1, 2.6, 1), 8)
		k.o.light_meshes.append(f)
	k.light_at(Vector3(0, 0.8, 0))
	k.ctx.collider_cylinder(k.o, 0.75 * k.s, 0.4 * k.s, Vector3(0, 0.2 * k.s, 0))


static func _foliage_mat(entry: Dictionary, fallback_color: String, fallback: String = "moss") -> Material:
	var c: String = entry.get("color", "")
	return MemoryMaterials.get_mat(fallback, fallback, c if c != "" else fallback_color)


static func _tree_bare(k: _Kit, mat: Material, _entry: Dictionary) -> void:
	var h := k.ctx.rng.randf_range(4.0, 5.5)
	k.o.height = h * k.s
	k.cyl(0.24, h, Vector3(0, h * 0.5, 0), mat, false, 0.08, Vector3.ZERO, 8)
	k.ctx.collider_cylinder(k.o, 0.3 * k.s, h * k.s, Vector3(0, h * 0.5 * k.s, 0))
	var crown := k.pivot(Vector3(0, h * 0.45, 0))
	k.o.pivot = crown
	for i in 7:
		var yaw := k.ctx.rng.randf_range(0, 360)
		var tilt := k.ctx.rng.randf_range(35, 65)
		var blen := k.ctx.rng.randf_range(1.4, 2.6)
		var y := k.ctx.rng.randf_range(0.0, h * 0.5)
		var dir := Basis.from_euler(Vector3(0, deg_to_rad(yaw), 0)) * Basis.from_euler(Vector3(0, 0, deg_to_rad(-tilt))) * Vector3.UP
		k.cyl(0.07, blen, Vector3(0, y, 0) + dir * blen * 0.5, mat, false, 0.015, Vector3(0, yaw, -tilt), 5, crown)
		var tip := Vector3(0, y, 0) + dir * blen
		for j in 2:
			var yaw2 := yaw + k.ctx.rng.randf_range(-50, 50)
			var tilt2 := tilt + k.ctx.rng.randf_range(-25, 15)
			var l2 := blen * 0.5
			var d2 := Basis.from_euler(Vector3(0, deg_to_rad(yaw2), 0)) * Basis.from_euler(Vector3(0, 0, deg_to_rad(-tilt2))) * Vector3.UP
			k.cyl(0.03, l2, tip + d2 * l2 * 0.5, mat, false, 0.006, Vector3(0, yaw2, -tilt2), 4, crown)


static func _tree_leafy(k: _Kit, mat: Material, entry: Dictionary) -> void:
	var h := k.ctx.rng.randf_range(4.5, 6.0)
	k.o.height = h * k.s
	k.cyl(0.28, h * 0.6, Vector3(0, h * 0.3, 0), mat, false, 0.18, Vector3.ZERO, 8)
	k.ctx.collider_cylinder(k.o, 0.32 * k.s, h * 0.6 * k.s, Vector3(0, h * 0.3 * k.s, 0))
	var crown := k.pivot(Vector3(0, h * 0.55, 0))
	k.o.pivot = crown
	var leaves := _foliage_mat(entry, "#2f4219")
	for i in 5:
		var off := Vector3(k.ctx.rng.randf_range(-0.9, 0.9), k.ctx.rng.randf_range(0.2, 1.6), k.ctx.rng.randf_range(-0.9, 0.9))
		k.sphere(k.ctx.rng.randf_range(1.0, 1.6), off, leaves, Vector3(1, 0.8, 1), crown)


static func _tree_pine(k: _Kit, mat: Material, entry: Dictionary) -> void:
	var h := k.ctx.rng.randf_range(5.5, 7.5)
	k.o.height = h * k.s
	k.cyl(0.2, h * 0.35, Vector3(0, h * 0.175, 0), mat, false, 0.15, Vector3.ZERO, 7)
	k.ctx.collider_cylinder(k.o, 0.25 * k.s, h * 0.5 * k.s, Vector3(0, h * 0.25 * k.s, 0))
	var crown := k.pivot(Vector3(0, h * 0.25, 0))
	k.o.pivot = crown
	var needles := _foliage_mat(entry, "#1a2b1c")
	for i in 4:
		var t := float(i) / 4.0
		var r := lerpf(1.6, 0.5, t)
		var ch := h * 0.32
		k.cyl(r, ch, Vector3(0, h * (0.0 + t * 0.55) + ch * 0.5, 0), needles, false, 0.0, Vector3.ZERO, 9, crown)


static func _rock(k: _Kit, mat: Material) -> void:
	var sc := Vector3(k.ctx.rng.randf_range(0.8, 1.3), k.ctx.rng.randf_range(0.5, 0.8), k.ctx.rng.randf_range(0.8, 1.2))
	k.sphere(0.75, Vector3(0, 0.25, 0), mat, sc)
	k.sphere(0.4, Vector3(0.5, 0.15, 0.3), mat, Vector3(1.1, 0.6, 0.9))
	k.collide_box(Vector3(1.3 * sc.x, 0.9 * sc.y + 0.2, 1.3 * sc.z), Vector3(0, 0.3, 0))


static func _bench(k: _Kit, mat: Material) -> void:
	var iron := MemoryMaterials.get_mat("metal")
	k.box(Vector3(1.7, 0.05, 0.42), Vector3(0, 0.45, 0), mat)
	k.box(Vector3(1.7, 0.36, 0.04), Vector3(0, 0.72, 0.2), mat, false, Vector3(-10, 0, 0))
	for x: float in [-0.75, 0.75]:
		k.box(Vector3(0.05, 0.45, 0.4), Vector3(x, 0.22, 0), iron)
	k.collide_box(Vector3(1.75, 0.9, 0.48), Vector3(0, 0.45, 0.02))


static func _table(k: _Kit, mat: Material) -> void:
	k.box(Vector3(1.6, 0.06, 0.9), Vector3(0, 0.76, 0), mat)
	for x: float in [-0.72, 0.72]:
		for z: float in [-0.38, 0.38]:
			k.box(Vector3(0.07, 0.73, 0.07), Vector3(x, 0.365, z), mat)
	k.sphere(0.12, Vector3(0.3, 0.83, 0.1), MemoryMaterials.get_mat("bone"), Vector3(1, 0.35, 1))
	k.collide_box(Vector3(1.6, 0.8, 0.9), Vector3(0, 0.4, 0))


static func _well(k: _Kit, mat: Material) -> void:
	var wood := MemoryMaterials.get_mat("dark_wood")
	k.cyl(0.95, 0.8, Vector3(0, 0.4, 0), mat, false)
	k.cyl(0.72, 0.02, Vector3(0, 0.79, 0), MemoryMaterials.void_mat(), false, -1.0, Vector3.ZERO, 16)
	for x: float in [-0.85, 0.85]:
		k.box(Vector3(0.12, 1.9, 0.12), Vector3(x, 1.5, 0), wood)
	k.cyl(0.06, 1.8, Vector3(0, 2.1, 0), wood, false, -1.0, Vector3(0, 0, 90), 6)
	k.box(Vector3(2.1, 0.05, 0.8), Vector3(0, 2.55, -0.25), wood, false, Vector3(-30, 0, 0))
	k.box(Vector3(2.1, 0.05, 0.8), Vector3(0, 2.55, 0.25), wood, false, Vector3(30, 0, 0))
	k.ctx.collider_cylinder(k.o, 0.98 * k.s, 0.85 * k.s, Vector3(0, 0.42 * k.s, 0))


static func _fence(k: _Kit, mat: Material) -> void:
	for x: float in [-1.5, 0.0, 1.5]:
		k.box(Vector3(0.1, 1.1, 0.1), Vector3(x, 0.55, 0), mat)
	for y: float in [0.4, 0.85]:
		k.box(Vector3(3.1, 0.08, 0.04), Vector3(0, y, 0.06), mat)
	k.collide_box(Vector3(3.1, 1.1, 0.25), Vector3(0, 0.55, 0))


static func _gravestone(k: _Kit, mat: Material) -> void:
	var tilt := k.ctx.rng.randf_range(-7, 7)
	k.box(Vector3(0.7, 0.12, 0.3), Vector3(0, 0.06, 0), mat)
	k.box(Vector3(0.55, 0.7, 0.13), Vector3(0, 0.45, 0), mat, false, Vector3(tilt * 0.5, 0, tilt))
	k.cyl(0.275, 0.13, Vector3(0, 0.8, 0), mat, false, -1.0, Vector3(90, 0, tilt), 12)
	k.collide_box(Vector3(0.7, 1.0, 0.3), Vector3(0, 0.5, 0))


static func _crate(k: _Kit, mat: Material) -> void:
	k.box(Vector3(0.9, 0.78, 0.9), Vector3(0, 0.39, 0), mat, true)
	var hinge := k.pivot(Vector3(0, 0.78, 0.45))
	k.o.open_pivot = hinge
	k.o.open_axis = Vector3.RIGHT
	k.o.open_angle_deg = -105.0
	k.box(Vector3(0.94, 0.08, 0.94), Vector3(0, 0.04, -0.45), mat, false, Vector3.ZERO, hinge)
	k.box(Vector3(0.8, 0.02, 0.8), Vector3(0, 0.775, 0), MemoryMaterials.void_mat())


static func _barrel(k: _Kit, mat: Material) -> void:
	k.cyl(0.36, 0.95, Vector3(0, 0.475, 0), mat, true, 0.33)
	var iron := MemoryMaterials.get_mat("metal")
	for y: float in [0.15, 0.8]:
		k.cyl(0.37, 0.05, Vector3(0, y, 0), iron)


static func _swing(k: _Kit, mat: Material) -> void:
	for x: float in [-1.2, 1.2]:
		k.box(Vector3(0.12, 2.8, 0.12), Vector3(x, 1.35, -0.45), mat, false, Vector3(-12, 0, 0))
		k.box(Vector3(0.12, 2.8, 0.12), Vector3(x, 1.35, 0.45), mat, false, Vector3(12, 0, 0))
		k.collide_box(Vector3(0.2, 2.7, 1.2), Vector3(x, 1.35, 0))
	k.cyl(0.07, 2.6, Vector3(0, 2.68, 0), mat, false, -1.0, Vector3(0, 0, 90), 6)
	var p := k.pivot(Vector3(0, 2.66, 0))
	k.o.pivot = p
	var rope := MemoryMaterials.get_mat("fabric", "fabric", "#8a7a5c")
	for x: float in [-0.3, 0.3]:
		k.cyl(0.012, 2.1, Vector3(x, -1.05, 0), rope, false, -1.0, Vector3.ZERO, 4, p)
	k.box(Vector3(0.7, 0.05, 0.28), Vector3(0, -2.12, 0), mat, false, Vector3.ZERO, p)


static func _boat(k: _Kit, mat: Material) -> void:
	k.box(Vector3(1.0, 0.08, 2.8), Vector3(0, 0.12, 0), mat)
	k.box(Vector3(0.06, 0.5, 2.8), Vector3(-0.55, 0.35, 0), mat, false, Vector3(0, 0, -18))
	k.box(Vector3(0.06, 0.5, 2.8), Vector3(0.55, 0.35, 0), mat, false, Vector3(0, 0, 18))
	k.box(Vector3(1.2, 0.5, 0.06), Vector3(0, 0.35, 1.4), mat)
	k.box(Vector3(0.3, 0.5, 0.06), Vector3(0, 0.35, -1.45), mat)
	k.box(Vector3(1.05, 0.04, 0.3), Vector3(0, 0.42, 0.2), mat)
	k.box(Vector3(0.9, 0.02, 2.4), Vector3(0, 0.2, 0), MemoryMaterials.get_mat("water"))
	k.collide_box(Vector3(1.3, 0.6, 3.0), Vector3(0, 0.3, 0))


static func _rubble(k: _Kit, mat: Material) -> void:
	for i in k.ctx.rng.randi_range(6, 10):
		var sz := Vector3(k.ctx.rng.randf_range(0.3, 0.9), k.ctx.rng.randf_range(0.15, 0.45), k.ctx.rng.randf_range(0.3, 0.8))
		var p := Vector3(k.ctx.rng.randf_range(-0.9, 0.9), sz.y * 0.4, k.ctx.rng.randf_range(-0.9, 0.9))
		k.box(sz, p, mat, false, Vector3(k.ctx.rng.randf_range(-25, 25), k.ctx.rng.randf_range(0, 180), k.ctx.rng.randf_range(-25, 25)))
	k.collide_box(Vector3(1.8, 0.4, 1.8), Vector3(0, 0.2, 0))


static func _fountain(k: _Kit, mat: Material) -> void:
	k.cyl(1.6, 0.6, Vector3(0, 0.3, 0), mat, true)
	k.cyl(1.45, 0.02, Vector3(0, 0.5, 0), MemoryMaterials.get_mat("water"), false, -1.0, Vector3.ZERO, 20)
	k.cyl(0.2, 1.4, Vector3(0, 1.2, 0), mat)
	k.cyl(0.65, 0.18, Vector3(0, 1.95, 0), mat, false, 0.3)


static func _door(k: _Kit, mat: Material) -> void:
	var frame := MemoryMaterials.get_mat("dark_wood")
	k.box(Vector3(0.14, 2.4, 0.2), Vector3(-0.62, 1.2, 0), frame, true)
	k.box(Vector3(0.14, 2.4, 0.2), Vector3(0.62, 1.2, 0), frame, true)
	k.box(Vector3(1.38, 0.14, 0.2), Vector3(0, 2.33, 0), frame)
	var hinge := k.pivot(Vector3(-0.55, 0, 0))
	k.o.open_pivot = hinge
	k.o.open_axis = Vector3.UP
	k.o.open_angle_deg = 100.0
	k.box(Vector3(1.1, 2.24, 0.06), Vector3(0.55, 1.12, 0), mat, true, Vector3.ZERO, hinge)
	k.sphere(0.035, Vector3(1.0, 1.0, -0.06), MatLib.get_mat(&"brass"), Vector3.ONE, hinge)
	# What the door opens onto.
	k.box(Vector3(1.08, 2.2, 0.01), Vector3(0, 1.12, 0.06), MatLib.get_mat(&"door_glow"))


static func _mirror(k: _Kit, mat: Material) -> void:
	k.box(Vector3(0.9, 1.7, 0.08), Vector3(0, 1.0, 0), mat)
	k.box(Vector3(0.76, 1.56, 0.01), Vector3(0, 1.0, -0.045), MemoryMaterials.get_mat("glass_dark"))
	k.box(Vector3(0.7, 0.06, 0.45), Vector3(0, 0.03, 0.1), mat)
	k.box(Vector3(0.06, 0.6, 0.06), Vector3(0, 0.3, 0.15), mat, false, Vector3(25, 0, 0))
	k.collide_box(Vector3(0.9, 1.9, 0.4), Vector3(0, 0.95, 0.05))


## Milestone 1 props, instanced as they are. Their ProcProp builds geometry,
## collision and its own interactable when it enters the tree.
static func _victorian(k: _Kit, kind: String) -> void:
	var prop: Node3D
	match kind:
		"chair": prop = DeskChair.new()
		"bed": prop = FourPosterBed.new()
		"armchair": prop = Armchair.new()
		"bookshelf": prop = Bookshelf.new()
		"wardrobe": prop = Wardrobe.new()
		"grandfather_clock": prop = GrandfatherClock.new()
	if prop == null:
		return
	prop.name = "VictorianProp"
	k.o.add_child(prop)
	k.o.anchored = true
