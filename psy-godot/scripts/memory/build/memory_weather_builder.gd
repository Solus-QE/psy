class_name MemoryWeatherBuilder
extends RefCounted
## Precipitation and airborne particles plus the ambient sound bed.
## Outdoors one emitter follows the player; indoors precipitation only falls
## through roof holes (and leaves puddles beneath them).

## kind: [amount at intensity 1, lifetime, speed min, speed max, gravity, quad size, colour, billboard_y_only, sound]
const KINDS := {
	"rain": [3500, 1.1, 16.0, 20.0, -9.8, Vector2(0.012, 0.4), Color(0.62, 0.66, 0.74, 0.3), true, "rain"],
	"drizzle": [1400, 1.6, 7.0, 9.0, -6.0, Vector2(0.008, 0.25), Color(0.6, 0.65, 0.72, 0.22), true, "rain"],
	"storm": [5500, 1.0, 20.0, 24.0, -9.8, Vector2(0.014, 0.45), Color(0.6, 0.64, 0.72, 0.32), true, "rain"],
	"snow": [2600, 8.0, 0.4, 0.9, -0.5, Vector2(0.05, 0.05), Color(0.95, 0.96, 1.0, 0.85), false, "wind"],
	"ash": [1800, 9.0, 0.2, 0.5, -0.25, Vector2(0.04, 0.04), Color(0.22, 0.21, 0.2, 0.9), false, "wind"],
	"dust": [700, 9.0, 0.05, 0.15, 0.0, Vector2(0.015, 0.015), Color(0.95, 0.9, 0.8, 0.5), false, "none"],
	"leaves": [320, 8.0, 0.5, 1.2, -0.9, Vector2(0.09, 0.07), Color(0.55, 0.3, 0.12, 1.0), false, "wind"],
}
const SOUNDS := {"rain": &"rain", "wind": &"wind", "fire": &"fire", "drone": &"drone", "breath": &"breath", "tick": &"tick"}


static func build(ctx: MemoryBuildContext) -> void:
	var w: Dictionary = ctx.d.weather
	var kind: String = w.kind
	var root := ProcGeo.node(ctx.world, "Weather")
	if KINDS.has(kind):
		var k: Array = KINDS[kind]
		var intensity: float = maxf(0.05, float(w.intensity))
		var emitted_any := false
		if not ctx.interior:
			var e := _emitter(k, intensity, Vector3(26, 1, 26))
			var follow := MemoryWeatherFollower.new()
			follow.name = "Follow"
			follow.height = 14.0 if k[4] < -5.0 else 9.0
			follow.add_child(e)
			root.add_child(follow)
			ctx.count("weather_emitters")
			emitted_any = true
		else:
			for zid: String in ctx.zone_map:
				var zinfo: Dictionary = ctx.zone_map[zid]
				var zraw: Dictionary = zinfo.get("raw", {})
				if not bool(zraw.get("open_sky", false)) and str(zraw.get("roof_kind", "")) != "open":
					continue
				var zc: Vector3 = zinfo.center
				var zs: Vector3 = zinfo.size
				var zscale := clampf((zs.x * zs.z) / 260.0, 0.28, 0.95)
				var top_y := zc.y + (9.0 if k[4] < -5.0 else 7.0)
				var e := _emitter(k, intensity * zscale, Vector3(zs.x + 1.5, 0.4, zs.z + 1.5))
				e.position = Vector3(zc.x, top_y, zc.z)
				e.lifetime = maxf(e.lifetime, (top_y + 1.0) / maxf(k[2], 0.3))
				root.add_child(e)
				ctx.count("weather_emitters")
				emitted_any = true
			if w.through_roof and not ctx.roof_holes.is_empty():
				var holes := ctx.roof_holes.duplicate()
				holes.shuffle()
				var used := mini(holes.size(), 12)
				for i in used:
					var h: Vector3 = holes[i]
					var e := _emitter(k, intensity * 0.12, Vector3(ctx.roof_cell * 0.45, 0.2, ctx.roof_cell * 0.45))
					e.position = h
					e.lifetime = maxf(e.lifetime, (h.y + 1.0) / maxf(k[2], 0.3))
					root.add_child(e)
					ctx.count("weather_emitters")
					emitted_any = true
					if kind in ["rain", "drizzle", "storm"] and ctx.is_inside(h.x, h.z, 0.5):
						var puddle := ProcGeo.cylinder(root, ctx.roof_cell * 0.35, 0.01, Vector3(h.x, 0.006, h.z), MemoryMaterials.get_mat("water"), Vector3.ZERO, 18)
						puddle.scale = Vector3(1.0, 1.0, ctx.rng.randf_range(0.6, 1.0))
		if not emitted_any:
			ctx.note("weather '%s' is outside; heard but not seen" % kind)
		if kind == "dust" and ctx.interior:
			var motes := _emitter(k, intensity, Vector3(ctx.half.x * 0.8, ctx.size.y * 0.3, ctx.half.y * 0.8))
			motes.position = Vector3(0, ctx.size.y * 0.35, 0)
			root.add_child(motes)
			ctx.count("weather_emitters")
		var snd: String = k[8]
		if snd != "none":
			var db := lerpf(-26.0, -8.0, intensity) - (8.0 if not emitted_any else 0.0)
			_ambient(ctx, root, SOUNDS[snd], db)
		if kind == "storm":
			var flasher := MemoryStormFlasher.new()
			flasher.name = "Storm"
			root.add_child(flasher)
	# The ambient loop the spec asked for.
	var at: Dictionary = ctx.d.atmosphere
	if SOUNDS.has(at.sound):
		_ambient(ctx, root, SOUNDS[at.sound], linear_to_db(maxf(0.001, float(at.sound_volume))) - 6.0)


static func _emitter(k: Array, intensity: float, extents: Vector3) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = maxi(8, int(k[0] * intensity))
	p.lifetime = k[1]
	p.local_coords = false
	p.preprocess = minf(k[1], 4.0)
	p.visibility_aabb = AABB(Vector3(-40, -40, -40), Vector3(80, 60, 80))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = extents
	pm.direction = Vector3(0.08, -1, 0.03)
	pm.spread = 6.0 if k[4] < -5.0 else 35.0
	pm.initial_velocity_min = k[2]
	pm.initial_velocity_max = k[3]
	pm.gravity = Vector3(0, k[4], 0)
	if k[4] > -5.0:
		pm.turbulence_enabled = true
		pm.turbulence_noise_strength = 0.6
		pm.turbulence_noise_scale = 3.0
		pm.angular_velocity_min = -90.0
		pm.angular_velocity_max = 90.0
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = k[5]
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if k[4] < -5.0 else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = k[6]
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y if k[7] else BaseMaterial3D.BILLBOARD_PARTICLES
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	p.draw_pass_1 = quad
	return p


static func _ambient(ctx: MemoryBuildContext, root: Node3D, id: StringName, db: float) -> void:
	var a := AudioStreamPlayer.new()
	a.stream = ProcAudio.get_stream(id)
	a.volume_db = db
	a.autoplay = true
	root.add_child(a)
	ctx.world.ambient_players.append(a)
