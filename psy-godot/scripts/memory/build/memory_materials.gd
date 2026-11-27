class_name MemoryMaterials
extends RefCounted
## Whitelisted material names -> cached materials for generated memories.
## Most use memory_surface.gdshader (procedural pattern + instability
## response). victorian_* names reuse the Victorian room's own materials so
## fragments of the room can appear inside memories.

const SHADER := preload("res://shaders/world/memory_surface.gdshader")

const PATTERNS_BY_NAME := {
	"plain": 0, "blocks": 1, "planks": 2, "tiles": 3, "organic": 4,
	"water": 5, "snow": 6, "stained_glass": 7, "circuit": 8,
	"stripes": 9, "terrazzo": 10, "velvet": 11, "checkered": 12,
}

## name: [albedo, roughness, metallic, noise, noise_scale, pattern, pattern_scale, pattern_color]
const DEFS := {
	"stone": [Color(0.36, 0.35, 0.33), 0.92, 0.0, 0.4, 3.0, 1, 0.55, Color(0.16, 0.15, 0.14)],
	"marble": [Color(0.78, 0.76, 0.72), 0.35, 0.0, 0.18, 1.5, 0, 1.0, Color(0.5, 0.5, 0.5)],
	"brick": [Color(0.42, 0.2, 0.14), 0.9, 0.0, 0.3, 4.0, 1, 1.4, Color(0.3, 0.28, 0.25)],
	"plaster": [Color(0.55, 0.52, 0.46), 0.95, 0.0, 0.3, 1.5, 0, 1.0, Color(0.3, 0.3, 0.3)],
	"wood": [Color(0.34, 0.22, 0.12), 0.7, 0.0, 0.3, 6.0, 2, 1.0, Color(0.1, 0.06, 0.03)],
	"dark_wood": [Color(0.12, 0.07, 0.04), 0.6, 0.0, 0.3, 6.0, 2, 1.0, Color(0.03, 0.02, 0.01)],
	"painted_wood": [Color(0.76, 0.73, 0.66), 0.56, 0.0, 0.14, 5.0, 2, 1.2, Color(0.52, 0.49, 0.43)],
	"metal": [Color(0.12, 0.12, 0.13), 0.45, 0.85, 0.25, 8.0, 0, 1.0, Color(0, 0, 0)],
	"rust": [Color(0.32, 0.15, 0.07), 0.85, 0.4, 0.5, 5.0, 4, 1.0, Color(0.15, 0.08, 0.04)],
	"concrete": [Color(0.42, 0.42, 0.4), 0.95, 0.0, 0.35, 2.0, 0, 1.0, Color(0, 0, 0)],
	"cobblestone": [Color(0.32, 0.31, 0.30), 0.82, 0.0, 0.38, 3.5, 1, 1.1, Color(0.14, 0.13, 0.12)],
	"tile": [Color(0.62, 0.6, 0.55), 0.4, 0.0, 0.15, 3.0, 3, 1.0, Color(0.2, 0.2, 0.18)],
	"tile_checkered": [Color(0.84, 0.82, 0.78), 0.32, 0.0, 0.08, 2.0, 12, 1.0, Color(0.11, 0.11, 0.12)],
	"terracotta": [Color(0.62, 0.29, 0.16), 0.85, 0.0, 0.25, 3.0, 4, 1.0, Color(0.44, 0.19, 0.10)],
	"ceramic": [Color(0.88, 0.87, 0.84), 0.16, 0.0, 0.06, 2.0, 0, 1.0, Color(0.7, 0.7, 0.68)],
	"brass": [Color(0.76, 0.57, 0.24), 0.28, 0.92, 0.1, 5.0, 0, 1.0, Color(0, 0, 0)],
	"copper": [Color(0.72, 0.38, 0.22), 0.32, 0.90, 0.16, 5.0, 4, 1.0, Color(0.28, 0.44, 0.36)],
	"chrome": [Color(0.74, 0.77, 0.81), 0.14, 0.96, 0.06, 6.0, 0, 1.0, Color(0, 0, 0)],
	"neon": [Color(0.95, 0.42, 0.78), 0.25, 0.0, 0.0, 1.0, 0, 1.0, Color(0.95, 0.42, 0.78)],
	"carpet": [Color(0.26, 0.18, 0.20), 0.94, 0.0, 0.28, 12.0, 11, 1.2, Color(0.38, 0.24, 0.26)],
	"leather": [Color(0.24, 0.13, 0.08), 0.52, 0.0, 0.26, 9.0, 4, 1.4, Color(0.14, 0.07, 0.04)],
	"paper": [Color(0.85, 0.79, 0.67), 0.94, 0.0, 0.18, 8.0, 0, 1.0, Color(0.65, 0.58, 0.48)],
	"foliage": [Color(0.15, 0.29, 0.11), 0.88, 0.0, 0.35, 3.5, 4, 1.2, Color(0.24, 0.39, 0.15)],
	"asphalt": [Color(0.13, 0.13, 0.15), 0.86, 0.0, 0.45, 7.0, 10, 1.6, Color(0.24, 0.24, 0.26)],
	"terrazzo": [Color(0.68, 0.65, 0.6), 0.42, 0.0, 0.18, 2.5, 10, 1.2, Color(0.35, 0.28, 0.25)],
	"circuit": [Color(0.08, 0.11, 0.14), 0.35, 0.45, 0.12, 4.0, 8, 1.0, Color(0.18, 0.75, 0.85)],
	"velvet": [Color(0.36, 0.07, 0.11), 0.92, 0.0, 0.2, 12.0, 11, 1.0, Color(0.55, 0.14, 0.18)],
	"striped_fabric": [Color(0.75, 0.22, 0.18), 0.9, 0.0, 0.2, 10.0, 9, 1.0, Color(0.92, 0.89, 0.82)],
	"grass": [Color(0.17, 0.22, 0.09), 0.95, 0.0, 0.35, 0.6, 4, 1.0, Color(0.26, 0.24, 0.1)],
	"dirt": [Color(0.2, 0.15, 0.1), 0.98, 0.0, 0.35, 1.2, 4, 1.0, Color(0.13, 0.1, 0.07)],
	"mud": [Color(0.12, 0.09, 0.06), 0.4, 0.0, 0.3, 1.0, 4, 1.0, Color(0.07, 0.05, 0.04)],
	"sand": [Color(0.62, 0.55, 0.4), 0.98, 0.0, 0.2, 2.0, 4, 1.0, Color(0.52, 0.45, 0.32)],
	"snow": [Color(0.82, 0.85, 0.9), 0.75, 0.0, 0.12, 0.8, 6, 1.0, Color(0.7, 0.75, 0.82)],
	"ice": [Color(0.55, 0.68, 0.78), 0.08, 0.0, 0.2, 1.5, 0, 1.0, Color(0, 0, 0)],
	"water": [Color(0.03, 0.05, 0.07), 0.04, 0.0, 0.1, 1.0, 5, 1.0, Color(0, 0, 0)],
	"moss": [Color(0.12, 0.18, 0.07), 0.95, 0.0, 0.45, 3.0, 4, 1.0, Color(0.2, 0.26, 0.1)],
	"fabric": [Color(0.32, 0.05, 0.06), 0.95, 0.0, 0.3, 14.0, 0, 1.0, Color(0, 0, 0)],
	"bone": [Color(0.72, 0.68, 0.58), 0.6, 0.0, 0.25, 6.0, 0, 1.0, Color(0, 0, 0)],
	"wax": [Color(0.85, 0.8, 0.65), 0.5, 0.0, 0.1, 1.0, 0, 1.0, Color(0, 0, 0)],
	"glass_dark": [Color(0.04, 0.05, 0.06), 0.03, 0.7, 0.05, 2.0, 0, 1.0, Color(0, 0, 0)],
	"gold": [Color(0.8, 0.6, 0.28), 0.25, 1.0, 0.1, 6.0, 0, 1.0, Color(0, 0, 0)],
}
const VICTORIAN := {
	"victorian_wallpaper": &"wallpaper",
	"victorian_floor": &"floor",
	"victorian_mahogany": &"mahogany_y",
	"victorian_rug": &"rug",
}

static var _cache: Dictionary = {}


## `name` is a whitelisted MemorySchema material ("default" -> `fallback`).
## `tint` is an optional "#rrggbb" that multiplies the albedo.
static func get_mat(name: String, fallback: String = "stone", tint: String = "") -> Material:
	var n := fallback if (name == "default" or name == "") else name
	if n == "victorian_wallpaper" and MemorySpec.has_col(tint):
		n = "plaster"
	if VICTORIAN.has(n):
		return MatLib.get_mat(VICTORIAN[n])
	if not DEFS.has(n):
		n = "stone"
	var key := n + tint
	if not _cache.has(key):
		var d: Array = DEFS[n]
		var albedo: Color = d[0]
		if MemorySpec.has_col(tint):
			albedo = albedo * 0.35 + MemorySpec.col(tint) * 0.65
		_cache[key] = MatLib.shader_mat(SHADER, {
			"albedo": albedo, "roughness": d[1], "metallic": d[2], "noise_amount": d[3],
			"noise_scale": d[4], "pattern": d[5], "pattern_scale": d[6], "pattern_color": d[7],
		})
	return _cache[key]


## Emissive surfaces (flames, glowing glass, lamp lenses).
static func glow(color: Color, energy: float = 2.0, stained: bool = false) -> Material:
	var key := "glow_%s_%.2f_%s" % [color.to_html(false), energy, stained]
	if not _cache.has(key):
		_cache[key] = MatLib.shader_mat(SHADER, {
			"albedo": color, "roughness": 0.4, "noise_amount": 0.0, "pattern": 7 if stained else 0,
			"pattern_scale": 1.0, "emission_color": color, "emission_energy": energy, "breathe_amount": 0.0,
		})
	return _cache[key]


## Custom surface material for compositional prefab parts.
## Uses `memory_surface.gdshader` so parts still respond to instability decay.
static func part_mat(part: Dictionary, tint_hex: String = "") -> Material:
	var mat_name: String = str(part.get("material", "default"))
	var pat_name: String = str(part.get("pattern", ""))
	var col_hex: String = str(part.get("color", ""))
	var pat_col_hex: String = str(part.get("pattern_color", ""))
	var emit_hex: String = str(part.get("emission_color", ""))
	var emit_e := float(part.get("emission_energy", 0.0))
	var rough_ovr := float(part.get("roughness", -1.0))
	var metal_ovr := float(part.get("metallic", -1.0))
	if mat_name == "neon" and emit_e <= 0.001:
		emit_e = 2.4
	if pat_name == "" and col_hex == "" and pat_col_hex == "" and emit_hex == "" and emit_e <= 0.0 and rough_ovr < 0.0 and metal_ovr < 0.0:
		return get_mat(mat_name, "wood", tint_hex)
	var base_name := "stone" if (mat_name == "default" or mat_name == "") else mat_name
	if VICTORIAN.has(base_name) and col_hex == "" and emit_e <= 0.0 and pat_name == "":
		return MatLib.get_mat(VICTORIAN[base_name])
	var d: Array = DEFS.get(base_name, DEFS.stone)
	var albedo: Color = d[0]
	if MemorySpec.has_col(col_hex):
		albedo = MemorySpec.col(col_hex)
	elif MemorySpec.has_col(tint_hex):
		albedo = albedo * 0.35 + MemorySpec.col(tint_hex) * 0.65
	var rough: float = rough_ovr if rough_ovr >= 0.0 else float(d[1])
	var metal: float = metal_ovr if metal_ovr >= 0.0 else float(d[2])
	var pat_idx: int = int(PATTERNS_BY_NAME.get(pat_name, d[5])) if pat_name != "" else int(d[5])
	var pat_col: Color = MemorySpec.col(pat_col_hex, d[7] if d[7] != Color(0, 0, 0) else albedo.darkened(0.35))
	var emit_col: Color = MemorySpec.col(emit_hex, albedo) if emit_e > 0.0 else Color.BLACK
	var key := "p|%s|%s|%s|%s|%d|%s|%.2f|%.2f|%.2f" % [
		base_name, albedo.to_html(false), tint_hex, pat_col.to_html(false), pat_idx,
		emit_col.to_html(false), emit_e, rough, metal,
	]
	if not _cache.has(key):
		_cache[key] = MatLib.shader_mat(SHADER, {
			"albedo": albedo, "roughness": rough, "metallic": metal,
			"noise_amount": float(d[3]), "noise_scale": float(d[4]),
			"pattern": pat_idx, "pattern_scale": float(d[6]), "pattern_color": pat_col,
			"emission_color": emit_col, "emission_energy": emit_e,
			"breathe_amount": 0.004 if emit_e <= 0.5 else 0.0,
		})
	return _cache[key]


## Unlit near-black used for voids (well shafts, doorways into nothing).
static func void_mat() -> Material:
	if not _cache.has("void"):
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(0.0, 0.0, 0.0)
		_cache["void"] = m
	return _cache["void"]


static func clear_cache() -> void:
	_cache.clear()
