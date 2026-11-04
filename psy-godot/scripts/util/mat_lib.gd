@tool
class_name MatLib
extends RefCounted
## Cached procedural materials shared by props. All world materials use
## shaders that read the global perception uniforms, so the whole room can
## breathe without any script touching individual materials.

const SURFACE := preload("res://shaders/world/psy_surface.gdshader")
const WOOD := preload("res://shaders/world/wood.gdshader")
const FLOOR := preload("res://shaders/world/floorboards.gdshader")
const WALLPAPER := preload("res://shaders/world/wallpaper.gdshader")
const RUG := preload("res://shaders/world/rug.gdshader")
const PAINTING := preload("res://shaders/world/painting.gdshader")
const NIGHT := preload("res://shaders/world/night_window.gdshader")
const FLAME := preload("res://shaders/world/flame.gdshader")
const GLASS := preload("res://shaders/world/glass.gdshader")

static var _cache: Dictionary = {}


static func get_mat(id: StringName) -> Material:
	if not _cache.has(id):
		_cache[id] = _create(id)
	return _cache[id]


static func clear_cache() -> void:
	_cache.clear()


static func surface(color: Color, rough: float, metal: float = 0.0, noise: float = 0.25,
		breathe: float = 0.025, noise_scale: float = 6.0) -> ShaderMaterial:
	return shader_mat(SURFACE, {
		"albedo": color, "roughness": rough, "metallic": metal,
		"noise_amount": noise, "breathe_amount": breathe, "noise_scale": noise_scale,
	})


## psy_surface multiplied by the mesh's vertex colours (MeshBuilder meshes).
static func vertex_colored(rough: float, noise: float = 0.1) -> ShaderMaterial:
	var m := surface(Color.WHITE, rough, 0.0, noise, 0.0)
	m.set_shader_parameter("use_vertex_color", 1.0)
	return m


static func wood(dark: Color, light: Color, axis: int = 0, rough: float = 0.5) -> ShaderMaterial:
	return shader_mat(WOOD, {"color_dark": dark, "color_light": light, "grain_axis": axis, "roughness_base": rough})


static func shader_mat(shader: Shader, params: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	for k: String in params:
		m.set_shader_parameter(k, params[k])
	return m


static func _create(id: StringName) -> Material:
	match id:
		&"mahogany": return wood(Color(0.07, 0.025, 0.015), Color(0.24, 0.09, 0.04), 0, 0.4)
		&"mahogany_y": return wood(Color(0.07, 0.025, 0.015), Color(0.24, 0.09, 0.04), 1, 0.4)
		&"mahogany_z": return wood(Color(0.07, 0.025, 0.015), Color(0.24, 0.09, 0.04), 2, 0.4)
		&"oak": return wood(Color(0.12, 0.07, 0.03), Color(0.34, 0.21, 0.1), 0, 0.55)
		&"oak_y": return wood(Color(0.12, 0.07, 0.03), Color(0.34, 0.21, 0.1), 1, 0.55)
		&"oak_z": return wood(Color(0.12, 0.07, 0.03), Color(0.34, 0.21, 0.1), 2, 0.55)
		&"ebony": return wood(Color(0.02, 0.015, 0.012), Color(0.07, 0.05, 0.04), 1, 0.35)
		&"floor": return shader_mat(FLOOR, {})
		&"wallpaper": return shader_mat(WALLPAPER, {})
		&"rug": return shader_mat(RUG, {})
		&"plaster": return surface(Color(0.42, 0.38, 0.32), 0.95, 0.0, 0.35, 0.015, 2.0)
		&"stone": return surface(Color(0.3, 0.29, 0.27), 0.9, 0.0, 0.45, 0.015, 9.0)
		&"soot": return surface(Color(0.02, 0.018, 0.016), 1.0, 0.0, 0.3, 0.0)
		&"brass": return surface(Color(0.72, 0.52, 0.22), 0.32, 0.95, 0.2, 0.02)
		&"gold": return surface(Color(0.85, 0.65, 0.3), 0.22, 1.0, 0.1, 0.0)
		&"iron": return surface(Color(0.08, 0.08, 0.08), 0.6, 0.8, 0.3, 0.01)
		&"velvet_red": return surface(Color(0.3, 0.03, 0.04), 0.95, 0.0, 0.3, 0.03, 14.0)
		&"velvet_green": return surface(Color(0.05, 0.14, 0.08), 0.95, 0.0, 0.3, 0.03, 14.0)
		&"linen": return surface(Color(0.62, 0.58, 0.5), 0.9, 0.0, 0.2, 0.03, 10.0)
		&"paper": return surface(Color(0.7, 0.65, 0.52), 0.85, 0.0, 0.2, 0.0, 30.0)
		&"clock_face": return surface(Color(0.8, 0.74, 0.6), 0.6, 0.0, 0.15, 0.0, 20.0)
		&"black": return surface(Color(0.015, 0.015, 0.015), 0.5, 0.0, 0.1, 0.0)
		&"wax": return surface(Color(0.85, 0.8, 0.65), 0.5, 0.0, 0.1, 0.0)
		&"leather": return surface(Color(0.08, 0.04, 0.025), 0.55, 0.0, 0.4, 0.0, 20.0)
		&"skin": return surface(Color(0.55, 0.4, 0.32), 0.6, 0.0, 0.15, 0.0, 30.0)
		&"wool": return surface(Color(0.05, 0.05, 0.07), 0.95, 0.0, 0.35, 0.0, 40.0)
		&"lume":
			var lume := surface(Color(0.6, 0.75, 0.55), 0.4, 0.0, 0.0, 0.0)
			lume.set_shader_parameter("emission_color", Color(0.5, 0.9, 0.5))
			lume.set_shader_parameter("emission_energy", 0.6)
			return lume
		&"glass": return shader_mat(GLASS, {})
		&"plaster_ceiling":
			var pc := surface(Color(0.42, 0.38, 0.32), 0.95, 0.0, 0.35, 0.015, 2.0)
			pc.set_shader_parameter("pattern_emerge", 1.0)
			return pc
		&"night": return shader_mat(NIGHT, {})
		&"flame": return shader_mat(FLAME, {})
		&"ember": return shader_mat(FLAME, {"color": Color(1.0, 0.3, 0.05), "energy": 2.0, "flicker_speed": 3.0})
		&"lamp_glow": return shader_mat(FLAME, {"color": Color(1.0, 0.7, 0.35), "energy": 1.6, "flicker_speed": 2.0})
		&"painting_landscape": return shader_mat(PAINTING, {"mode": 0})
		&"painting_portrait": return shader_mat(PAINTING, {"mode": 1})
		&"door_glow":
			var d := StandardMaterial3D.new()
			d.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			d.albedo_color = Color(1.0, 0.85, 0.6)
			return d
	push_warning("MatLib: unknown material '%s'" % id)
	return surface(Color.MAGENTA, 0.5)


## Deterministic palette of book-cover materials.
static func book(index: int) -> Material:
	var key := StringName("book_%d" % (index % 7))
	if not _cache.has(key):
		var colors := [Color(0.25, 0.04, 0.03), Color(0.04, 0.1, 0.06), Color(0.05, 0.06, 0.14),
				Color(0.2, 0.14, 0.06), Color(0.08, 0.05, 0.04), Color(0.3, 0.22, 0.12), Color(0.12, 0.02, 0.08)]
		_cache[key] = surface(colors[index % 7], 0.7, 0.0, 0.3, 0.03, 20.0)
	return _cache[key]
