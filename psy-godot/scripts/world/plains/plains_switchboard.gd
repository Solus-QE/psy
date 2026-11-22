class_name PlainsSwitchboard
extends Node3D
## Switchboard Prairie landmarks: a weathered utility pole line stretching
## through the storm grass toward an illuminated Switchboard Booth, three
## interactive Voice Relics anchored along the wires, and the finale confrontation.

const POLE_ZS := [24.0, 12.0, 0.0, -12.0, -24.0, -36.0, -48.0, -60.0, -68.0]
const POLE_X := 2.8
const BOOTH_POS := Vector2(0.0, -68.0)

const RELIC_DEFS := [
	{
		"agent": "the_clockmaker",
		"xz": Vector2(-3.6, -18.0),
		"prompt": "Examine the Brass Chronometer",
		"color": Color(0.95, 0.76, 0.36),
		"sound": &"tick",
		"pitch": 0.85,
		"line": "Inside the flooded brass case, a gear still clicks: 'Seven minutes past. The Switchboard took my house when I ran out of blinks.'",
	},
	{
		"agent": "the_tenant",
		"xz": Vector2(4.4, -36.0),
		"prompt": "Listen to the Payphone Receiver",
		"color": Color(0.55, 0.88, 0.72),
		"sound": &"drone",
		"pitch": 1.15,
		"line": "Wet static bleeds from the cracked plastic: 'I described my own parlor on the phone because he asked so politely... now he wears my coat in the tall grass.'",
	},
	{
		"agent": "wren",
		"xz": Vector2(-3.8, -54.0),
		"prompt": "Wind the Paper-Crowned Music Box",
		"color": Color(0.78, 0.62, 1.0),
		"sound": &"tick",
		"pitch": 1.35,
		"line": "A warped tin melody sighs into the wind: 'Don't sit behind his switchboard! Pull the origin pin—the thing you kept from inside your own memory!'",
	},
]

var terrain: PlainsTerrain
var _relic_lights: Dictionary = {}
var _relic_meshes: Dictionary = {}
var _booth_cut_it: Interactable
var _booth_join_it: Interactable
var _booth_light: OmniLight3D


func build(p_terrain: PlainsTerrain) -> void:
	terrain = p_terrain
	if terrain == null:
		return
	_build_pole_line()
	for def: Dictionary in RELIC_DEFS:
		_build_relic(def)
	_build_booth()
	GameState.relic_attuned.connect(_on_state_updated)
	GameState.memory_core_collected.connect(_on_state_updated_core)
	GameState.state_reset.connect(_refresh_booth_prompts)
	_refresh_booth_prompts()


func _pole_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.16, 0.13, 0.11)
	m.roughness = 0.92
	return m


func _wire_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.08, 0.08, 0.09)
	m.roughness = 0.65
	m.metallic = 0.4
	return m


func _insulator_mat(glow: Color = Color.BLACK, emit: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.62, 0.72, 0.75)
	m.roughness = 0.25
	if emit > 0.0:
		m.emission_enabled = true
		m.emission = glow
		m.emission_energy_multiplier = emit
	return m


func _build_pole_line() -> void:
	var wood := _pole_mat()
	var wire_m := _wire_mat()
	var ceramic := _insulator_mat()
	var pole_h := 6.8
	var tips: Array[Vector3] = []

	for i in POLE_ZS.size():
		var z := float(POLE_ZS[i])
		var x := POLE_X if i < POLE_ZS.size() - 1 else BOOTH_POS.x + 1.4
		var gy := terrain.get_height(x, z)
		var base := Vector3(x, gy - 0.1, z)
		var pole := Node3D.new()
		pole.name = "Pole_%d" % i
		pole.position = base
		add_child(pole)
		ProcGeo.cylinder(pole, 0.14, pole_h, Vector3(0, pole_h * 0.5, 0), wood, Vector3.ZERO, 8, 0.10)
		ProcGeo.box(pole, Vector3(1.6, 0.12, 0.12), Vector3(0, pole_h - 0.5, 0), wood)
		for sx: float in [-0.62, 0.0, 0.62]:
			ProcGeo.cylinder(pole, 0.04, 0.11, Vector3(sx, pole_h - 0.39, 0), ceramic, Vector3.ZERO, 6)
		tips.append(base + Vector3(0, pole_h - 0.34, 0))
		if i in [2, 5, 8]:
			var beacon := _insulator_mat(Color(1.0, 0.48, 0.24), 2.2)
			ProcGeo.sphere(pole, 0.06, Vector3(0, pole_h + 0.05, 0), beacon, Vector3.ONE, 8)
		ProcGeo.static_box(pole, Vector3(0.32, pole_h, 0.32), Vector3(0, pole_h * 0.5, 0))

	# Catenary copper wires between consecutive pole crossarms
	for i in tips.size() - 1:
		var a := tips[i]
		var b := tips[i + 1]
		for offset_x: float in [-0.62, 0.62]:
			var p0 := a + Vector3(offset_x, 0, 0)
			var p1 := b + Vector3(offset_x, 0, 0)
			_add_catenary_span(p0, p1, 0.75, wire_m)


func _add_catenary_span(p0: Vector3, p1: Vector3, sag: float, mat: Material) -> void:
	var segs := 4
	for s in segs:
		var t0 := float(s) / segs
		var t1 := float(s + 1) / segs
		var a := p0.lerp(p1, t0) - Vector3(0, sin(t0 * PI) * sag, 0)
		var b := p0.lerp(p1, t1) - Vector3(0, sin(t1 * PI) * sag, 0)
		var mid := (a + b) * 0.5
		var span := a.distance_to(b)
		var holder := Node3D.new()
		holder.position = mid
		var dir := (b - a).normalized()
		if dir.length_squared() > 0.001:
			holder.transform.basis = Basis.looking_at(dir, Vector3.UP)
		add_child(holder)
		ProcGeo.cylinder(holder, 0.014, span + 0.02, Vector3.ZERO, mat, Vector3(90, 0, 0), 5)


func _build_relic(def: Dictionary) -> void:
	var agent: String = str(def.agent)
	var xz: Vector2 = def.xz
	var gy := terrain.get_height(xz.x, xz.y)
	var root := Node3D.new()
	root.name = "Relic_" + agent
	root.position = Vector3(xz.x, gy - 0.05, xz.y)
	add_child(root)

	var post_mat := _pole_mat()
	var brass := MatLib.get_mat(&"brass")
	var dark := MatLib.get_mat(&"black")
	var col: Color = def.color
	var glow_mat := _insulator_mat(col, 2.0)

	# Post + distinct silhouette per voice
	ProcGeo.cylinder(root, 0.08, 1.05, Vector3(0, 0.52, 0), post_mat, Vector3.ZERO, 8)
	ProcGeo.box(root, Vector3(0.42, 0.06, 0.42), Vector3(0, 1.06, 0), brass)
	var marker: MeshInstance3D
	match agent:
		"the_clockmaker":
			ProcGeo.cylinder(root, 0.16, 0.05, Vector3(0, 1.24, 0), brass, Vector3(90, 0, 0), 18)
			marker = ProcGeo.sphere(root, 0.08, Vector3(0, 1.24, 0.04), glow_mat, Vector3.ONE, 10)
		"the_tenant":
			ProcGeo.box(root, Vector3(0.22, 0.28, 0.14), Vector3(0, 1.22, 0), dark)
			ProcGeo.cylinder(root, 0.025, 0.28, Vector3(0, 1.38, 0.05), dark, Vector3(0, 0, 75), 8)
			marker = ProcGeo.sphere(root, 0.06, Vector3(0, 1.26, 0.09), glow_mat, Vector3.ONE, 10)
		_:
			ProcGeo.box(root, Vector3(0.24, 0.16, 0.24), Vector3(0, 1.16, 0), brass)
			ProcGeo.cylinder(root, 0.11, 0.16, Vector3(0, 1.32, 0), glow_mat, Vector3.ZERO, 6, 0.005)
			marker = ProcGeo.sphere(root, 0.05, Vector3(0, 1.44, 0), glow_mat, Vector3.ONE, 10)

	var light := OmniLight3D.new()
	light.position = Vector3(0, 1.45, 0.15)
	light.light_color = col
	light.light_energy = 1.6
	light.omni_range = 8.0
	root.add_child(light)
	_relic_lights[agent] = light
	_relic_meshes[agent] = marker

	ProcGeo.static_box(root, Vector3(0.46, 1.45, 0.46), Vector3(0, 0.72, 0))
	var it := Interactable.new()
	it.name = "Relic_" + agent + "_Interact"
	it.position = Vector3(0, 1.0, 0)
	it.prompt = str(def.prompt)
	it.message = str(def.line)
	it.add_box_shape(Vector3(1.1, 1.9, 1.1))
	root.add_child(it)

	it.interacted.connect(func(_by: Node) -> void:
		var sfx := AudioStreamPlayer.new()
		sfx.stream = ProcAudio.get_stream(def.sound)
		sfx.pitch_scale = float(def.pitch)
		sfx.volume_db = -10.0
		sfx.finished.connect(sfx.queue_free)
		root.add_child(sfx)
		sfx.play()
		var newly_attuned := GameState.attune_plains_relic(agent)
		if newly_attuned:
			MemoryStore.record_event("plains_relic_attuned", {"agent": agent, "count": GameState.plains_relics_attuned.size()})
			light.light_energy = 3.2
			GameState.notify_interaction("plains_relic_%s" % agent, str(def.line))
		_refresh_booth_prompts())


func _build_booth() -> void:
	var gy := terrain.get_height(BOOTH_POS.x, BOOTH_POS.y)
	var root := Node3D.new()
	root.name = "SwitchboardBooth"
	root.position = Vector3(BOOTH_POS.x, gy - 0.08, BOOTH_POS.y)
	add_child(root)

	var wood := _pole_mat()
	var dark_metal := _wire_mat()
	var brass := MatLib.get_mat(&"brass")
	var glass := MatLib.get_mat(&"glass")

	# Booth floor, back/side walls, peaked roof, open south entry (+Z)
	ProcGeo.box(root, Vector3(2.2, 0.14, 2.2), Vector3(0, 0.07, 0), wood)
	ProcGeo.box(root, Vector3(2.1, 2.8, 0.14), Vector3(0, 1.4, -0.98), wood)
	for sx: float in [-1.0, 1.0]:
		ProcGeo.box(root, Vector3(0.14, 2.8, 2.0), Vector3(sx * 0.98, 1.4, 0), wood)
		ProcGeo.box(root, Vector3(0.04, 1.5, 1.3), Vector3(sx * 0.96, 1.55, 0), glass)
	ProcGeo.box(root, Vector3(2.4, 0.18, 2.4), Vector3(0, 2.86, 0), wood)
	ProcGeo.cylinder(root, 1.6, 0.75, Vector3(0, 3.28, 0), wood, Vector3(0, 45, 0), 4, 0.01)

	# Switchboard patch console inside north wall (-Z)
	ProcGeo.box(root, Vector3(1.5, 1.45, 0.45), Vector3(0, 0.82, -0.62), dark_metal)
	for px in range(-5, 6):
		var glow := _insulator_mat(Color(1.0, 0.42, 0.25) if abs(px) % 2 == 0 else Color(0.65, 0.92, 1.0), 1.8)
		ProcGeo.sphere(root, 0.025, Vector3(px * 0.11, 1.25, -0.38), glow, Vector3.ONE, 6)
	# Heavy main trunk cable running out the back into the prairie
	ProcGeo.cylinder(root, 0.06, 2.8, Vector3(-0.35, 1.4, -0.32), dark_metal, Vector3(20, 0, 0), 8)
	# Hanging brass operator handset on right console
	ProcGeo.cylinder(root, 0.03, 0.28, Vector3(0.45, 1.15, -0.36), brass, Vector3(0, 0, 15), 8)

	_booth_light = OmniLight3D.new()
	_booth_light.position = Vector3(0, 2.45, 0.2)
	_booth_light.light_color = Color(1.0, 0.76, 0.48)
	_booth_light.light_energy = 2.6
	_booth_light.omni_range = 16.0
	root.add_child(_booth_light)

	ProcGeo.static_box(root, Vector3(2.1, 2.8, 0.2), Vector3(0, 1.4, -0.95))
	ProcGeo.static_box(root, Vector3(0.2, 2.8, 2.0), Vector3(-0.98, 1.4, 0))
	ProcGeo.static_box(root, Vector3(0.2, 2.8, 2.0), Vector3(0.98, 1.4, 0))
	ProcGeo.static_box(root, Vector3(1.5, 1.3, 0.5), Vector3(0, 0.75, -0.62))

	# Interactable 1 (Left): Sever Trunk / Break Switchboard
	_booth_cut_it = Interactable.new()
	_booth_cut_it.name = "SwitchboardTrunk_Interact"
	_booth_cut_it.position = Vector3(-0.42, 1.2, -0.35)
	_booth_cut_it.prompt = "Inspect the Switchboard Trunk"
	_booth_cut_it.add_box_shape(Vector3(0.75, 1.4, 0.85))
	root.add_child(_booth_cut_it)
	_booth_cut_it.interacted.connect(_on_cut_interacted)

	# Interactable 2 (Right): Take the Operator's Seat
	_booth_join_it = Interactable.new()
	_booth_join_it.name = "SwitchboardReceiver_Interact"
	_booth_join_it.position = Vector3(0.45, 1.2, -0.35)
	_booth_join_it.prompt = "Lift the Main Receiver"
	_booth_join_it.add_box_shape(Vector3(0.7, 1.4, 0.85))
	root.add_child(_booth_join_it)
	_booth_join_it.interacted.connect(_on_join_interacted)


func _on_state_updated(_agent: String, _total: int) -> void:
	_refresh_booth_prompts()


func _on_state_updated_core(_label: String, _total: int) -> void:
	_refresh_booth_prompts()


func _refresh_booth_prompts() -> void:
	if _booth_cut_it == null or _booth_join_it == null:
		return
	var relics := GameState.plains_relics_attuned.size()
	var cores := GameState.memory_cores_recovered.size()
	if relics >= 3 and cores >= 1:
		_booth_cut_it.prompt = "Pull the Origin Pin & Break the Switchboard"
	elif relics >= 2 or cores >= 1:
		_booth_cut_it.prompt = "Sever the Trunk Line"
	else:
		_booth_cut_it.prompt = "Inspect the Switchboard Trunk"
	_booth_join_it.prompt = "Answer the Main Line" if GameState.watch_active else "Listen to the Dead Receiver"


func _on_cut_interacted(_by: Node) -> void:
	if GameState.ending_outcome != &"":
		return
	var relics := GameState.plains_relics_attuned.size()
	var cores := GameState.memory_cores_recovered.size()
	if relics >= 3 and cores >= 1:
		GameState.narrate("You drive your recovered Memory Core into the origin jack and wrench the board apart!", 5.0)
		GameState.resolve_ending(&"switchboard_broken")
	elif relics >= 2 or cores >= 1:
		GameState.narrate("Copper cables whip apart in blinding sparks!", 4.5)
		GameState.resolve_ending(&"escaped")
	else:
		GameState.narrate("The trunk buzzes under heavy brass locks. Attune at least 2 voices along the poles—or reclaim a Memory Core from inside your memory.", 5.0)


func _on_join_interacted(_by: Node) -> void:
	if GameState.ending_outcome != &"":
		return
	if not GameState.watch_active:
		GameState.narrate("Only open prairie wind sighs from the earpiece.", 3.5)
		return
	GameState.narrate("You put the brass headset on. Every room in the house dials through your chest.", 5.0)
	GameState.resolve_ending(&"submitted")
