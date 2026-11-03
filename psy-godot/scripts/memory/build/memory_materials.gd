class_name MemoryMaterials
extends RefCounted
## Whitelisted material names -> cached materials for generated memories.
## Most use memory_surface.gdshader (procedural pattern + instability
## response). victorian_* names reuse the Victorian room's own materials so
## fragments of the room can appear inside memories.

const SHADER := preload("res://shaders/world/memory_surface.gdshader")

## name: [albedo, roughness, metallic, noise, noise_scale, pattern, pattern_scale, pattern_color]
const DEFS := {
	"stone": [Color(0.36, 0.35, 0.33), 0.92, 0.0, 0.4, 3.0, 1, 0.55, Color(0.16, 0.15, 0.14)],
	"marble": [Color(0.78, 0.76, 0.72), 0.35, 0.0, 0.18, 1.5, 0, 1.0, Color(0.5, 0.5, 0.5)],
	"brick": [Color(0.42, 0.2, 0.14), 0.9, 0.0, 0.3, 4.0, 1, 1.4, Color(0.3, 0.28, 0.25)],
	"plaster": [Color(0.55, 0.52, 0.46), 0.95, 0.0, 0.3, 1.5, 0, 1.0, Color(0.3, 0.3, 0.3)],
	"wood": [Color(0.34, 0.22, 0.12), 0.7, 0.0, 0.3, 6.0, 2, 1.0, Color(0.1, 0.06, 0.03)],
	"dark_wood": [Color(0.12, 0.07, 0.04), 0.6, 0.0, 0.3, 6.0, 2, 1.0, Color(0.03, 0.02, 0.01)],
	"metal": [Color(0.12, 0.12, 0.13), 0.45, 0.85, 0.25, 8.0, 0, 1.0, Color(0, 0, 0)],
	"rust": [Color(0.32, 0.15, 0.07), 0.85, 0.4, 0.5, 5.0, 4, 1.0, Color(0.15, 0.08, 0.04)],
	"concrete": [Color(0.42, 0.42, 0.4), 0.95, 0.0, 0.35, 2.0, 0, 1.0, Color(0, 0, 0)],
	"tile": [Color(0.62, 0.6, 0.55), 0.4, 0.0, 0.15, 3.0, 3, 1.0, Color(0.2, 0.2, 0.18)],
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
