class_name MemoryWorldBuilder
extends RefCounted
## EXTENSION POINT: MemorySpec -> explorable GameWorld.
##
## Placeholder builder: a flat ground plane with fog, light and primitive
## landmarks. Register the result with WorldManager.register_world() and add
## its id to GameState.world_cycle (or call GameState.request_world()).

static func build(spec: MemorySpec, id: StringName = &"memory") -> GameWorld:
	var world := GameWorld.new()
	world.name = "Memory_%s" % id
	world.world_id = id
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = spec.sky_color
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = spec.sky_color.lightened(0.3)
	env.fog_enabled = true
	env.fog_light_color = spec.sky_color
	env.fog_density = spec.fog_density
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	world.add_environment(env)
	var light := DirectionalLight3D.new()
	light.light_color = spec.light_color
	light.light_energy = spec.light_energy
	light.basis = Basis.looking_at(Vector3(0.3, -1, -0.4), Vector3.UP)
	world.add_child(light)
	var ground_mat := MatLib.surface(spec.ground_color, 0.95, 0.0, 0.3, 0.0, 0.5)
	ProcGeo.box_minmax(world, Vector3(-200, -1, -200), Vector3(200, 0, 200), ground_mat, true)
	var mat := MatLib.surface(spec.ground_color.darkened(0.5), 0.8)
	for l: Dictionary in spec.landmarks:
		var s: float = l.get("scale", 1.0)
		var p: Vector3 = l.get("position", Vector3.ZERO)
		match l.get("kind", "stone"):
			"tower": ProcGeo.box_minmax(world, p + Vector3(-1.5, 0, -1.5) * s, p + Vector3(1.5, 14, 1.5) * s, mat, true)
			"house": ProcGeo.box_minmax(world, p + Vector3(-3, 0, -3) * s, p + Vector3(3, 4, 3) * s, mat, true)
			"tree": ProcGeo.cylinder(world, 1.5 * s, 6.0 * s, p + Vector3(0, 3.0 * s, 0), mat, Vector3.ZERO, 8, 0.0)
			_: ProcGeo.sphere(world, 1.0 * s, p + Vector3(0, 0.5 * s, 0), mat)
	return world
