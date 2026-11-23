class_name ImaginedCityBuilder
extends RefCounted
## Builds the Imagined City (Milestone 8): the desk city's own plan (CityPlan,
## same seed) at 150x scale, one stud = 1.2 m, one brick = 1.44 m, with a
## district for each of the listener's past memories.
##
##   the centre block    the clock tower (its door is the way back)
##   memory districts    the most salient memories take the blocks nearest the
##                       tower: their buildings in the memory's mood, taller
##                       the more the memory has mattered; the largest lot is
##                       a plaza holding the memory's own objects (what the
##                       voices added first, with their marks); its title on a
##                       sign; a light in its mood's colour
##   other blocks        anonymous, darker, lower streets
##
## Salience: 1 + 0.5 per touch + 0.4 per later memory it seeped into
## (contamination) + 0.3 per voice addition - 0.6 per time it crumbled here.

const SCALE := 150.0
const STUD := MiniatureCity.PITCH * SCALE # 1.2 m
const BRICK_M := MiniatureCity.BRICK * SCALE # 1.44 m
const SEED := 1891
const STUDS := Vector2i(80, 60)
const SHADER := preload("res://shaders/world/imagined_city.gdshader")
const MAX_PLAZA_OBJECTS := 5
const MAX_DISTRICT_LIGHTS := 12

const MOOD_COLORS := {
	"calm": Color(0.55, 0.68, 0.85),
	"melancholy": Color(0.45, 0.5, 0.62),
	"uneasy": Color(0.6, 0.7, 0.45),
	"dread": Color(0.62, 0.2, 0.18),
	"nostalgic": Color(0.92, 0.66, 0.38),
	"serene": Color(0.55, 0.82, 0.78),
	"feverish": Color(0.9, 0.38, 0.6),
}


## Stud coordinates -> world position (the city is centred on the origin).
static func stud_to_world(sx: float, sz: float) -> Vector3:
	return Vector3((sx - STUDS.x * 0.5) * STUD, 0.0, (sz - STUDS.y * 0.5) * STUD)


static func rect_center(r: Rect2i) -> Vector3:
	return stud_to_world(r.position.x + r.size.x * 0.5, r.position.y + r.size.y * 0.5)


static func mood_color(mood: String) -> Color:
	return MOOD_COLORS.get(mood, Color(0.7, 0.62, 0.5))


## Past memories worth a district, most salient first: [{record, salience}].
static func ranked_memories(history: NarrativeHistory) -> Array:
	if history == null:
		return []
	var touches := history.touches()
	var touch_by_record := {}
	for k: String in touches:
		var rid := k.get_slice("|", 0)
		touch_by_record[rid] = int(touch_by_record.get(rid, 0)) + int(touches[k])
	var all := history.memories()
	var seeped := {}
	for r: Dictionary in all:
		for inj: Variant in r.data.get("injected", []):
			if inj is Dictionary:
				var src := str(inj.get("record_id", ""))
				seeped[src] = int(seeped.get(src, 0)) + 1
	var out: Array = []
	var titles := {}
	for r: Dictionary in all:
		var d: Dictionary = r.data
		if str(d.get("reconstructed_from", "")) != "":
			continue
		var title := str(d.get("title", "")).strip_edges()
		if title == "" or titles.has(title):
			continue
		titles[title] = true
		var s := 1.0 + 0.5 * int(touch_by_record.get(r.id, 0)) + 0.4 * int(seeped.get(r.id, 0)) \
			+ 0.3 * (d.get("authored", []) as Array).size() - 0.6 * int(d.get("crumbled", 0))
		out.append({"record": r, "salience": maxf(0.1, s)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.salience > b.salience if not is_equal_approx(a.salience, b.salience) else str(a.record.id) > str(b.record.id))
	return out


static func build(world: ImaginedCityWorld, history: NarrativeHistory) -> void:
	var t0 := Time.get_ticks_msec()
	var plan := CityPlan.generate(SEED, STUDS.x, STUDS.y)
	world.plan = plan
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	world.building_material = mat
	_environment(world)
	_ground(world, plan)

	var blocks: Array = plan.blocks
	var tower_block := -1
	for i in blocks.size():
		if blocks[i].kind == "tower":
			tower_block = i
	var tower_center := rect_center(blocks[tower_block].rect)
	var order: Array = []
	for i in blocks.size():
		if i != tower_block:
			order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool:
		return rect_center(blocks[a].rect).distance_to(tower_center) < rect_center(blocks[b].rect).distance_to(tower_center))

	_tower(world, plan, tower_block)
	var memories := ranked_memories(history)
	var lights := 0
	for k in order.size():
		var bi: int = order[k]
		var d := CityDistrict.new()
		d.block = bi
		d.center = rect_center(blocks[bi].rect)
		d.half_size = Vector2(blocks[bi].rect.size) * STUD * 0.5
		d.root = Node3D.new()
		d.root.name = "District%d" % bi
		world.add_child(d.root)
		if k < memories.size():
			var m: Dictionary = memories[k]
			_memory_district(world, plan, d, m.record, float(m.salience), lights < MAX_DISTRICT_LIGHTS)
			lights += 1
		else:
			_plain_district(world, plan, d)
		world.districts.append(d)
	world.outskirts = maxi(0, memories.size() - order.size())
	world.build_ms = Time.get_ticks_msec() - t0


# --- Pieces -------------------------------------------------------------------------------

static func _environment(world: ImaginedCityWorld) -> void:
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.07, 0.06, 0.14)
	sky_mat.sky_horizon_color = Color(0.48, 0.3, 0.26)
	sky_mat.ground_horizon_color = Color(0.22, 0.15, 0.14)
	sky_mat.ground_bottom_color = Color(0.04, 0.035, 0.05)
	sky_mat.sun_angle_max = 6.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.42, 0.36, 0.46)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.1
	env.glow_enabled = true
	env.glow_intensity = 0.7
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 0.85
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.3, 0.22, 0.28)
	env.fog_density = 0.014
	env.fog_sky_affect = 0.5
	env.adjustment_enabled = true
	env.adjustment_saturation = 0.9
	world.add_environment(env)
	var moon := DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_color = Color(0.72, 0.7, 0.95)
	moon.light_energy = 0.45
	moon.shadow_enabled = true
	moon.directional_shadow_max_distance = 90.0
	moon.basis = Basis.looking_at(Vector3(-0.4, -0.75, -0.5).normalized(), Vector3.UP)
	world.add_child(moon)


static func _ground(world: ImaginedCityWorld, plan: Dictionary) -> void:
	var half := Vector2(STUDS) * STUD * 0.5
	var margin := 40.0
	var mb := MeshBuilder.new()
	mb.add_box(Vector3(-half.x - margin, -0.2, -half.y - margin), Vector3(half.x + margin, 0.0, half.y + margin), Color(0.11, 0.11, 0.12))
	for b: Dictionary in plan.blocks:
		var r: Rect2i = b.rect
		var a := stud_to_world(r.position.x - 0.5, r.position.y - 0.5)
		var c := stud_to_world(r.end.x + 0.5, r.end.y + 0.5)
		mb.add_box(Vector3(a.x, 0.0, a.z), Vector3(c.x, 0.04, c.z), Color(0.3, 0.29, 0.28))
	# Lane markings along the roads between blocks.
	var cells: Vector2i = plan.cells
	for i in range(1, cells.x):
		var x := stud_to_world(i * CityPlan.CELL, 0).x
		for z in range(-int(half.y), int(half.y), 6):
			mb.add_box(Vector3(x - 0.08, 0.0, z), Vector3(x + 0.08, 0.02, z + 3.0), Color(0.75, 0.62, 0.2))
	for j in range(1, cells.y):
		var z := stud_to_world(0, j * CityPlan.CELL).z
		for x in range(-int(half.x), int(half.x), 6):
			mb.add_box(Vector3(x, 0.0, z - 0.08), Vector3(x + 3.0, 0.02, z + 0.08), Color(0.75, 0.62, 0.2))
	var mi := MeshInstance3D.new()
	mi.name = "Ground"
	mi.mesh = mb.build()
	mi.material_override = MatLib.vertex_colored(0.9)
	world.add_child(mi)
	var body := StaticBody3D.new()
	body.name = "GroundBody"
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(half.x * 2.0 + margin * 2.0, 1.0, half.y * 2.0 + margin * 2.0)
	cs.shape = shape
	cs.position = Vector3(0, -0.5, 0)
	body.add_child(cs)
	world.add_child(body)


static func _building_mesh(inst: Dictionary, height_factor: float) -> Array:
	var r: Rect2i = inst.rect
	var hw := r.size.x * STUD * 0.5
	var hd := r.size.y * STUD * 0.5
	var height := maxf(3.0, int(inst.bricks) * BRICK_M * height_factor)
	var mb := MeshBuilder.new()
	var c := Color.WHITE
	var top_hw := hw
	var top_hd := hd
	if bool(inst.get("tiered", false)):
		var h1 := maxf(2.0, int(inst.tier_bricks) * BRICK_M * height_factor)
		mb.add_box(Vector3(-hw, 0, -hd), Vector3(hw, h1, hd), c)
		top_hw = hw - STUD
		top_hd = hd - STUD
		mb.add_box(Vector3(-top_hw, h1, -top_hd), Vector3(top_hw, height, top_hd), c)
	else:
		mb.add_box(Vector3(-hw, 0, -hd), Vector3(hw, height, hd), c)
	mb.add_box(Vector3(-top_hw - 0.15, height, -top_hd - 0.15), Vector3(top_hw + 0.15, height + 0.45, top_hd + 0.15), c)
	if bool(inst.get("chimney", false)):
		mb.add_box(Vector3(top_hw * 0.3, height + 0.45, -top_hd * 0.5), Vector3(top_hw * 0.3 + 1.0, height + 3.2, -top_hd * 0.5 + 1.0), c)
	return [mb.build(), height + 0.45, Vector3(hw * 2.0, height, hd * 2.0)]


static func _add_building(world: ImaginedCityWorld, d: CityDistrict, inst: Dictionary, color: Color, height_factor: float,
		seed_i: int) -> MeshInstance3D:
	var built := _building_mesh(inst, height_factor)
	var mi := MeshInstance3D.new()
	mi.mesh = built[0]
	mi.material_override = world.building_material
	mi.position = rect_center(inst.rect)
	d.root.add_child(mi)
	mi.set_instance_shader_parameter(&"building_color", color)
	mi.set_instance_shader_parameter(&"building_height", float(built[1]))
	mi.set_instance_shader_parameter(&"phase_offset", fposmod(seed_i * 0.37, TAU))
	mi.set_instance_shader_parameter(&"window_seed", float(seed_i % 97))
	mi.set_instance_shader_parameter(&"growth", 1.0)
	mi.set_instance_shader_parameter(&"dissolve", 0.0)
	mi.set_instance_shader_parameter(&"tint", Color(d.author_color.r, d.author_color.g, d.author_color.b, 0.6 if d.author_color.a > 0.0 else 0.0))
	d.buildings.append(mi)
	d.growth[mi] = [1.0, 1.0]
	if d.body == null:
		d.body = StaticBody3D.new()
		d.body.name = "Body"
		d.root.add_child(d.body)
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = built[2]
	cs.shape = shape
	cs.position = mi.position + Vector3(0, (built[2] as Vector3).y * 0.5, 0)
	d.body.add_child(cs)
	return mi


static func _tower(world: ImaginedCityWorld, plan: Dictionary, bi: int) -> void:
	var block: Dictionary = plan.blocks[bi]
	var r: Rect2i = block.tower
	var hw := r.size.x * STUD * 0.5
	var height := CityPlan.TOWER_BRICKS * BRICK_M
	var mb := MeshBuilder.new()
	mb.add_box(Vector3(-hw, 0, -hw), Vector3(hw, height, hw), Color.WHITE)
	mb.add_box(Vector3(-hw - 0.2, height, -hw - 0.2), Vector3(hw + 0.2, height + 0.5, hw + 0.2), Color.WHITE)
	mb.add_cylinder(Vector3(0, height + 0.5, 0), hw * 0.95, CityPlan.SPIRE_BRICKS * BRICK_M, Color.WHITE, 4, 0.0)
	var root := Node3D.new()
	root.name = "ClockTower"
	root.position = rect_center(r)
	world.add_child(root)
	var mi := MeshInstance3D.new()
	mi.mesh = mb.build()
	mi.material_override = world.building_material
	root.add_child(mi)
	mi.set_instance_shader_parameter(&"building_color", Color(0.52, 0.44, 0.32))
	mi.set_instance_shader_parameter(&"building_height", height + CityPlan.SPIRE_BRICKS * BRICK_M)
	mi.set_instance_shader_parameter(&"phase_offset", 1.3)
	mi.set_instance_shader_parameter(&"window_seed", 11.0)
	world.tower = root
	# Four clock faces, steadily lit.
	var face_mat := StandardMaterial3D.new()
	face_mat.albedo_color = Color(0.92, 0.88, 0.78)
	face_mat.emission_enabled = true
	face_mat.emission = Color(1.0, 0.86, 0.6)
	face_mat.emission_energy_multiplier = 1.4
	var fy := height - BRICK_M * 4.0
	for side: Vector3 in [Vector3(0, 0, 1), Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(-1, 0, 0)]:
		var face := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = STUD * 1.6
		cyl.bottom_radius = STUD * 1.6
		cyl.height = 0.2
		face.mesh = cyl
		face.material_override = face_mat
		face.position = side * (hw + 0.1) + Vector3(0, fy, 0)
		face.basis = Basis(Vector3.RIGHT, PI * 0.5) if side.z != 0.0 else Basis(Vector3.FORWARD, PI * 0.5)
		root.add_child(face)
	var top_light := OmniLight3D.new()
	top_light.light_color = Color(1.0, 0.8, 0.55)
	top_light.light_energy = 3.0
	top_light.omni_range = 26.0
	top_light.position = Vector3(0, fy, hw + 3.0)
	root.add_child(top_light)
	# Collision, and the door: the way back to the desk.
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(hw * 2.0, height, hw * 2.0)
	cs.shape = shape
	cs.position = Vector3(0, height * 0.5, 0)
	body.add_child(cs)
	root.add_child(body)
	var door := MeshInstance3D.new()
	var door_mesh := BoxMesh.new()
	door_mesh.size = Vector3(1.8, 3.0, 0.2)
	door.mesh = door_mesh
	var door_mat := StandardMaterial3D.new()
	door_mat.albedo_color = Color(0.14, 0.08, 0.05)
	door_mat.emission_enabled = true
	door_mat.emission = Color(1.0, 0.7, 0.4)
	door_mat.emission_energy_multiplier = 0.15
	door.material_override = door_mat
	door.position = Vector3(0, 1.5, hw + 0.1)
	root.add_child(door)
	var it := Interactable.new()
	it.name = "TowerDoor"
	it.prompt = "Climb the stairs"
	it.message = ""
	it.add_box_shape(Vector3(2.4, 3.2, 1.2))
	it.position = Vector3(0, 1.6, hw + 0.5)
	root.add_child(it)
	world.tower_door = it
	# The tower block's two low buildings.
	var d := CityDistrict.new()
	d.block = bi
	d.root = Node3D.new()
	d.root.name = "TowerBlock"
	world.add_child(d.root)
	for idx: int in block.buildings:
		var inst: Dictionary = plan.instances[idx]
		_add_building(world, d, inst, (inst.color as Color).darkened(0.15), 1.0, idx)
	# You wake in the road just south of the tower block, facing the tower.
	var road := stud_to_world(r.position.x + r.size.x * 0.5, (block.rect as Rect2i).end.y + CityPlan.ROAD * 0.5)
	world.spawn = Transform3D(Basis.IDENTITY, road + Vector3(0, 0.1, 0))


static func _plain_district(world: ImaginedCityWorld, plan: Dictionary, d: CityDistrict) -> void:
	d.is_memory = false
	for idx: int in plan.blocks[d.block].buildings:
		var inst: Dictionary = plan.instances[idx]
		var c: Color = (inst.color as Color).darkened(0.35)
		c.s *= 0.5
		_add_building(world, d, inst, c, 0.7, idx)


static func _memory_district(world: ImaginedCityWorld, plan: Dictionary, d: CityDistrict, record: Dictionary,
		salience: float, with_light: bool) -> void:
	var data: Dictionary = record.data
	d.is_memory = true
	d.record_id = str(record.id)
	d.title = str(data.get("title", "")).left(60)
	d.mood = str(data.get("mood", ""))
	d.salience = salience
	var authored: Array = data.get("authored", []) if data.get("authored") is Array else []
	for a: Variant in authored:
		if a is Dictionary and str(a.get("agent", "")) != "" and not str(a.agent) in d.authors:
			d.authors.append(str(a.agent))
			if d.author_color.a <= 0.0:
				d.author_color = Color.from_string(str(a.get("color", "")), Color(0, 0, 0, 0))
	var block: Dictionary = plan.blocks[d.block]
	# The plaza: the largest lot (a park block is all plaza).
	var plaza: Rect2i = block.rect
	if block.kind == "lots":
		for lot: Rect2i in block.lots:
			if lot.get_area() > plaza.get_area() or plaza == block.rect:
				plaza = lot
	var mood_c := mood_color(d.mood)
	var hf := clampf(0.7 + 0.22 * salience, 0.7, 1.9)
	if block.kind == "lots":
		for idx: int in block.buildings:
			var inst: Dictionary = plan.instances[idx]
			if (inst.rect as Rect2i).intersects(plaza):
				continue
			_add_building(world, d, inst, (inst.color as Color).lerp(mood_c, 0.55), hf, idx)
	# Plaza floor.
	var plaza_floor := MeshInstance3D.new()
	var fm := BoxMesh.new()
	fm.size = Vector3(plaza.size.x * STUD - 0.6, 0.06, plaza.size.y * STUD - 0.6)
	plaza_floor.mesh = fm
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.42, 0.4, 0.38).lerp(mood_c, 0.15)
	floor_mat.roughness = 0.95
	plaza_floor.material_override = floor_mat
	plaza_floor.position = rect_center(plaza) + Vector3(0, 0.05, 0)
	d.root.add_child(plaza_floor)
	var pc := rect_center(plaza)
	var radius := minf(plaza.size.x, plaza.size.y) * STUD * 0.32
	# Its objects: what the voices added first, then what it was remembered for.
	var payloads: Array = []
	for a: Variant in authored:
		if a is Dictionary and payloads.size() < MAX_PLAZA_OBJECTS:
			payloads.append([{"kind": str(a.get("kind", "")), "name": str(a.get("label", ""))}, a])
	for f: Variant in data.get("fragments", []):
		if payloads.size() >= MAX_PLAZA_OBJECTS:
			break
		if f is Dictionary and str(f.get("type", "")) == "object" and f.get("payload") is Dictionary:
			payloads.append([f.payload, {}])
	for i in payloads.size():
		var p: Array = payloads[i]
		var o := RoomContamination.build_object(p[0], 1.0, d.title)
		if o == null:
			continue
		var ang := TAU * float(i) / maxf(1.0, payloads.size()) + 0.4
		o.position = pc + Vector3(cos(ang), 0.06, sin(ang)) * radius
		o.rotation.y = -ang + PI * 0.5
		if o is MemoryObject:
			(o as MemoryObject).capture_base()
		var it := o.get_node_or_null("Interactable") as Interactable
		var author: Dictionary = p[1]
		if it:
			it.prompt = "Look at the %s" % str(p[0].get("name", p[0].get("kind", "thing"))).left(30)
			it.message = "From \"%s\"." % d.title
			it.altered_message = ("%s left this in \"%s\". \"%s\"" % [str(author.get("name", "")), d.title, str(author.get("line", ""))]) \
				if not author.is_empty() else "It is from \"%s\". You remember it, mostly." % d.title
		if not author.is_empty():
			o.add_child(AuthorMark.create(author, (o as MemoryObject).height if o is MemoryObject else 1.0))
		d.root.add_child(o)
		d.objects.append(o)
		d.object_home[o] = o.position
	# Its name.
	var post := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(0.18, 3.0, 0.18)
	post.mesh = pm
	post.position = pc + Vector3(0, 1.5, 0)
	d.root.add_child(post)
	var label := Label3D.new()
	label.text = d.title + ("\n" + "shaped by " + ", ".join(d.authors.map(func(x: String) -> String: return x.replace("the_", "the ").capitalize())) if not d.authors.is_empty() else "")
	label.font_size = 72
	label.pixel_size = 0.009
	label.outline_size = 14
	label.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	label.modulate = Color(0.95, 0.92, 0.85).lerp(mood_c, 0.35)
	label.position = pc + Vector3(0, 3.6, 0)
	label.no_depth_test = false
	d.root.add_child(label)
	d.sign = label
	if with_light:
		var l := OmniLight3D.new()
		l.light_color = mood_c.lightened(0.2)
		l.light_energy = 2.6
		l.omni_range = 18.0
		l.position = pc + Vector3(0, 7.0, 0)
		d.root.add_child(l)
		d.light = l
