class_name MemoryLightingBuilder
extends RefCounted
## Environment (sky, fog, grading) and lights (sun/moon, point lights, shafts)
## for a memory. Presets come from time_of_day and mood; explicit spec values
## override them.

## time_of_day: [sun elevation deg, sun colour, sun energy, sky top, sky horizon, ambient]
const TIMES := {
	"dawn": [9.0, Color(1.0, 0.72, 0.58), 0.75, Color(0.32, 0.38, 0.55), Color(0.92, 0.62, 0.48), Color(0.42, 0.38, 0.45)],
	"day": [52.0, Color(1.0, 0.96, 0.9), 1.25, Color(0.3, 0.45, 0.72), Color(0.72, 0.76, 0.8), Color(0.52, 0.55, 0.6)],
	"dusk": [7.0, Color(1.0, 0.52, 0.3), 0.8, Color(0.13, 0.11, 0.24), Color(0.86, 0.44, 0.26), Color(0.33, 0.27, 0.32)],
	"night": [38.0, Color(0.52, 0.62, 0.88), 0.3, Color(0.01, 0.012, 0.03), Color(0.07, 0.08, 0.12), Color(0.18, 0.2, 0.3)],
	"void": [60.0, Color(0.0, 0.0, 0.0), 0.0, Color(0.0, 0.0, 0.0), Color(0.01, 0.01, 0.012), Color(0.08, 0.08, 0.09)],
}
## mood: [saturation multiplier, contrast multiplier, ambient multiplier, tint]
const MOODS := {
	"calm": [1.0, 1.0, 1.05, Color(1, 1, 1)],
	"melancholy": [0.75, 1.0, 0.9, Color(0.9, 0.95, 1.05)],
	"uneasy": [0.88, 1.04, 0.9, Color(1, 1, 1)],
	"dread": [0.7, 1.1, 0.7, Color(0.95, 0.97, 1.0)],
	"nostalgic": [0.82, 0.96, 1.0, Color(1.08, 1.0, 0.88)],
	"serene": [1.0, 0.98, 1.1, Color(1, 1, 1)],
	"feverish": [1.25, 1.12, 1.0, Color(1.08, 0.96, 0.92)],
}
const POINT_PRESETS := {
	"candle": [Color(1.0, 0.68, 0.38), 1.0, 0.35],
	"lamp": [Color(1.0, 0.82, 0.58), 2.0, 0.05],
	"fire": [Color(1.0, 0.5, 0.2), 3.0, 0.45],
	"glow": [Color(0.6, 0.7, 1.0), 1.5, 0.0],
	"shaft": [Color(0.9, 0.9, 1.0), 6.0, 0.0],
}


## Floors that keep a generated memory readable however dark the spec asks for.
const MIN_AMBIENT_LUMINANCE := 0.05
const MAX_EXTERIOR_FOG := 0.06


static func build_environment(ctx: MemoryBuildContext) -> Environment:
	var lt: Dictionary = ctx.d.lighting
	var at: Dictionary = ctx.d.atmosphere
	var p: Array = TIMES.day if lt.day_night_cycle else TIMES.get(lt.time_of_day, TIMES.dusk)
	var m: Array = MOODS.get(ctx.d.mood, MOODS.uneasy)
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = MemorySpec.col(lt.sky_top_color, p[3])
	sky_mat.sky_horizon_color = MemorySpec.col(lt.sky_horizon_color, p[4])
	sky_mat.ground_horizon_color = sky_mat.sky_horizon_color.darkened(0.3)
	sky_mat.ground_bottom_color = sky_mat.sky_top_color.darkened(0.6)
	sky_mat.sun_angle_max = 8.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = MemorySpec.col(lt.ambient_color, p[5])
	env.ambient_light_energy = float(lt.ambient_energy) * float(m[2])
	# Readability floor: a spec may ask for darkness, but never for a black screen.
	var amb_lum := env.ambient_light_color.get_luminance() * env.ambient_light_energy
	if amb_lum < MIN_AMBIENT_LUMINANCE:
		env.ambient_light_energy = MIN_AMBIENT_LUMINANCE / maxf(env.ambient_light_color.get_luminance(), 0.05)
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.05
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 0.9
	var fog_color := MemorySpec.col(at.fog_color, sky_mat.sky_horizon_color.darkened(0.25 if lt.time_of_day != "night" else 0.0))
	var density: float = at.fog_density
	env.ssao_enabled = true
	env.ssao_radius = 1.2 if ctx.interior else 1.05
	env.ssao_intensity = 1.4 if ctx.interior else 1.15
	if ctx.interior:
		env.volumetric_fog_enabled = true
		env.volumetric_fog_density = clampf(density, 0.004, 0.12)
		env.volumetric_fog_albedo = fog_color.lightened(0.4)
		env.volumetric_fog_anisotropy = 0.55
		env.volumetric_fog_length = clampf(maxf(ctx.size.x, ctx.size.z) * 0.8, 16.0, 64.0)
	# Distance fog everywhere keeps the edges of the memory soft.
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = fog_color
	env.fog_density = clampf(density * 0.6, 0.004, 0.2) if ctx.interior else clampf(density, 0.012, MAX_EXTERIOR_FOG)
	env.fog_sky_affect = 0.6
	env.adjustment_enabled = true
	env.adjustment_saturation = float(at.saturation) * float(m[0])
	env.adjustment_contrast = float(at.contrast) * float(m[1])
	ctx.world.mood_tint = m[3]
	return env


static func build_lights(ctx: MemoryBuildContext) -> void:
	var lt: Dictionary = ctx.d.lighting
	var p: Array = TIMES.day if lt.day_night_cycle else TIMES.get(lt.time_of_day, TIMES.dusk)
	var root := ProcGeo.node(ctx.world, "Lights")
	# Sun or moon. It comes from the far end so the player first sees the memory backlit.
	var sun_energy: float = lt.sun_energy if float(lt.sun_energy) >= 0.0 and not lt.day_night_cycle else float(p[2])
	if sun_energy > 0.0:
		var sun := DirectionalLight3D.new()
		sun.name = "Sun"
		var elev := deg_to_rad(float(p[0]))
		var az := deg_to_rad(20.0)
		var from := Vector3(sin(az) * cos(elev), sin(elev), -cos(az) * cos(elev))
		sun.basis = Basis.looking_at(-from, Vector3.UP)
		sun.light_color = MemorySpec.col(lt.sun_color, p[1])
		sun.light_energy = sun_energy
		sun.shadow_enabled = true
		sun.directional_shadow_max_distance = 85.0
		sun.light_volumetric_fog_energy = 1.6
		root.add_child(sun)
		ctx.world.sun = sun
		ctx.world.lights.append(sun)
	var lights: Array = lt.lights
	ctx.manifest.lights_requested = lights.size()
	for i in lights.size():
		var l: Dictionary = lights[i]
		if ctx.light_budget <= 0:
			ctx.note("light %d skipped: light budget exhausted" % i)
			break
		var pos: Vector3
		if MemorySpec.has_vec(l.position):
			pos = MemorySpec.vec3(l.position)
			pos.x = clampf(pos.x, -ctx.half.x + 0.3, ctx.half.x - 0.3)
			pos.z = clampf(pos.z, -ctx.half.y + 0.3, ctx.half.y - 0.3)
			pos.y += ctx.surface_height(pos.x, pos.z)
		else:
			var t := (float(i) + 0.5) / lights.size()
			var x := (-1.0 if i % 2 == 0 else 1.0) * ctx.half.x * 0.6
			var z := lerpf(ctx.half.y - 4.0, -ctx.half.y + 3.0, t)
			pos = Vector3(x, ctx.surface_height(x, z) + 2.2, z)
		if l.kind == "shaft":
			var top := ctx.ceiling + 2.0 if ctx.interior else 18.0
			add_shaft(ctx, root, Vector3(pos.x, top, pos.z), MemorySpec.col(l.color, POINT_PRESETS.shaft[0]),
					l.energy if float(l.energy) >= 0.0 else POINT_PRESETS.shaft[1])
		else:
			var pr: Array = POINT_PRESETS.get(l.kind, POINT_PRESETS.candle)
			var light := add_point(ctx, root, pos, MemorySpec.col(l.color, pr[0]),
					l.energy if float(l.energy) >= 0.0 else pr[1], l.range, l.flicker)
			if light and l.kind != "glow":
				ProcGeo.sphere(root, 0.04, pos, MatLib.get_mat(&"flame"), Vector3(1, 2.0, 1), 8)
	# Light pouring through the broken roof.
	if ctx.interior and not ctx.roof_holes.is_empty() and ctx.world.sun:
		var shafts := 0
		var holes := ctx.roof_holes.duplicate()
		holes.shuffle()
		for h: Vector3 in holes:
			if shafts >= 2 or ctx.light_budget <= 0:
				break
			add_shaft(ctx, root, h + Vector3(0, 1.0, 0), ctx.world.sun.light_color, 2.0 + 6.0 * ctx.world.sun.light_energy)
			shafts += 1


## A flickering point light (counts against the light budget). Returns null when over budget.
static func add_point(ctx: MemoryBuildContext, parent: Node3D, pos: Vector3, color: Color, energy: float,
		light_range: float, flicker: float) -> FlickerLight:
	if ctx.light_budget <= 0:
		return null
	ctx.light_budget -= 1
	var l := FlickerLight.new()
	l.position = pos
	l.light_color = color
	l.base_energy = energy
	l.light_energy = energy
	l.omni_range = light_range
	l.omni_attenuation = 1.3
	l.flicker_amount = flicker
	l.flicker_speed = 7.0
	l.light_volumetric_fog_energy = 0.8
	if ctx.shadow_budget > 0:
		ctx.shadow_budget -= 1
		l.shadow_enabled = true
		ctx.count("shadow_lights")
	parent.add_child(l)
	ctx.world.lights.append(l)
	ctx.count("lights")
	return l


static func add_shaft(ctx: MemoryBuildContext, parent: Node3D, pos: Vector3, color: Color, energy: float) -> SpotLight3D:
	if ctx.light_budget <= 0:
		return null
	ctx.light_budget -= 1
	var s := SpotLight3D.new()
	s.position = pos
	s.basis = Basis.looking_at(Vector3.DOWN + Vector3(0.05, 0, 0.02), Vector3.FORWARD)
	s.light_color = color
	s.light_energy = energy
	s.spot_range = pos.y + 4.0
	s.spot_angle = 16.0
	s.spot_angle_attenuation = 0.7
	s.light_volumetric_fog_energy = 3.0
	parent.add_child(s)
	ctx.world.lights.append(s)
	ctx.count("lights")
	return s
