class_name RoomMergeEffect
extends MemoryInstabilityEffect
## The Victorian room re-forming inside the memory (the "merge" channels).
##
## Placement. The bedroom is mapped into the memory so that its landscape
## painting lines up with the memory's entry frame (turned 180°): the room's
## real layout reassembles around the place where you came in. Fragments that
## would leave the memory are pulled back inside; memory objects in a
## fragment's way fade out and lose their collision (the room displaces the
## memory, ObjectFadeEffect.claimed).
##
## Order. Fragments arrive on rising "merge" thresholds: the rug, the clock
## (heard before it is seen), the armchair, the portrait, the nightstand, the
## wardrobe, the bookshelf, the bed, the desk with its city and chair, the
## fireplace, the window, and last the locked corridor door, standing alone.
## Each is built lazily, one per frame, a little before its threshold, and
## materialises over a few seconds with an ember-edged dissolve
## (psy_materialize), preferably at the edge of vision. It becomes solid once
## mostly formed and keeps its Interactable, with words for where it is now.
##
## Architecture. psy_memory_merge / psy_merge_origin drive a front in
## memory_surface.gdshader that repaints walls, floors and ceilings as the
## bedroom (damask, wainscot, floorboards, plaster).
##
## Light ("merge_light"). The memory's environment drifts toward the room's:
## its dim violet ambient, warm fog, a sun that sets, the room's grade.
##
## Sound ("merge_audio"). Room sounds play on the RoomBleed bus, whose
## low-pass opens with the merge: first the room is heard through walls, then
## it is simply here. The clock ticks, the fire crackles, someone breathes
## behind the door, the room's drone settles under everything.
##
## Everything lives under the MemoryWorld: frozen in the plains, exactly as it
## was when you blink back, freed when the memory collapses.

const FORM_SECONDS := 5.0
const BUILD_LEAD := 0.08
const SOLID_AT := 0.6
const MAX_EXTRA_LIGHTS := 4
## The room's environment (VictorianRoom._make_environment).
const ROOM_AMBIENT := Color(0.22, 0.19, 0.24)
const ROOM_AMBIENT_ENERGY := 0.3
const ROOM_FOG := Color(0.55, 0.5, 0.45)
const ROOM_FOG_ALBEDO := Color(0.85, 0.8, 0.75)
const ROOM_EXPOSURE := 1.1
const ROOM_SATURATION := 0.92

## [id, merge threshold, footprint radius, wall-hung]
const ORDER := [
	["rug", 0.05, 0.0, false],
	["GrandfatherClock", 0.1, 0.4, false],
	["Armchair", 0.2, 0.6, false],
	["Painting", 0.3, 0.3, true],
	["Nightstand", 0.4, 0.35, false],
	["Wardrobe", 0.5, 0.7, false],
	["Bookshelf", 0.55, 0.6, false],
	["FourPosterBed", 0.6, 1.2, false],
	["WritingDesk", 0.7, 0.7, false],
	["MiniatureCity", 0.7, 0.0, false],
	["DeskChair", 0.72, 0.35, false],
	["Fireplace", 0.8, 1.0, false],
	["BedroomWindow", 0.85, 0.7, true],
	["door", 0.9, 0.6, false],
]
## A fragment only begins to form once the one it rests on has formed.
const REQUIRES := {"MiniatureCity": "WritingDesk", "DeskChair": "WritingDesk"}
## Longest a fragment waits to begin at the edge of vision instead of in plain sight.
const MAX_WAIT := 3.0
## A fragment that has waited this long (e.g. you are standing where it goes)
## no longer holds back the ones after it.
const STALLED := 6.0
const MESSAGES := {
	"GrandfatherClock": "Your clock. It keeps the bedroom's time in here, and the bedroom's time is wrong.",
	"Armchair": "Your armchair. The cushion is still warm.",
	"Painting": "The scraped portrait. Its eyes are on this place now, not on you.",
	"Nightstand": "Your nightstand, with the candle you never lit.",
	"Wardrobe": "The wardrobe from your room. Something inside breathes in time with you.",
	"Bookshelf": "Your books. Every spine now carries the name of this place.",
	"FourPosterBed": "Your bed, made up, in the middle of somewhere else. The sheets are damp with this place's air.",
	"WritingDesk": "Your desk. There is a letter on it you have not written yet.",
	"MiniatureCity": "The little city came with you. One of its buildings is this place.",
	"DeskChair": "Your chair, pulled out, as if someone just stood up.",
	"Fireplace": "The fire from your room. It warms nothing here.",
	"BedroomWindow": "Through it, the bedroom's night: the moon, the rooftops. On this side, the memory.",
	"door": "The door from the end of your corridor, standing on its own. Locked. Someone is breathing on the other side.",
}

var blueprint: RoomBlueprint
## The memory point the bedroom's origin maps to, and the mapping itself.
var anchor := Vector3.ZERO
var room_to_memory := Transform3D.IDENTITY
var reach: float = 10.0
## {id, threshold, radius, wall, entry, node, state, progress, collision, wait}
## state: pending -> built (hidden) -> forming -> formed
var fragments: Array[Dictionary] = []
var merge: float = 0.0
var light_mix: float = 0.0
var audio_mix: float = 0.0

var _root: Node3D
var _drone: AudioStreamPlayer
var _breath: AudioStreamPlayer3D
## The bedroom's own light spilling into the memory where it re-forms.
var _room_light: OmniLight3D
var _base: Dictionary = {}
var _written: Dictionary = {}
var _extra_lights: int = 0
var _built_this_frame: bool = false


func effect_id() -> String:
	return "merge"


func setup(p_world: MemoryWorld) -> void:
	super.setup(p_world)
	blueprint = world.room_blueprint
	AmbienceBuses.ensure()
	_root = Node3D.new()
	_root.name = "RoomFragments"
	world.add_child(_root)
	_compute_mapping()
	for row: Array in ORDER:
		var id: String = row[0]
		if id != "rug" and id != "door" and (blueprint == null or blueprint.find(id).is_empty()):
			continue
		fragments.append({"id": id, "threshold": row[1], "radius": row[2], "wall": row[3],
			"entry": blueprint.find(id) if blueprint else {}, "node": null, "state": "pending",
			"progress": 0.0, "collision": {}, "wait": 0.0})
	var env := world.env
	_base = {
		"ambient": env.ambient_light_color, "ambient_energy": env.ambient_light_energy,
		"exposure": env.tonemap_exposure, "vol_albedo": env.volumetric_fog_albedo,
		"sun": world.sun.light_energy if world.sun else 0.0,
	}
	_drone = AudioStreamPlayer.new()
	_drone.stream = ProcAudio.get_stream(&"drone")
	_drone.bus = AmbienceBuses.ROOM_BLEED
	_drone.volume_db = -80.0
	_drone.pitch_scale = 0.96
	add_child(_drone)
	_breath = AudioStreamPlayer3D.new()
	_breath.stream = ProcAudio.get_stream(&"breath")
	_breath.bus = AmbienceBuses.ROOM_BLEED
	_breath.unit_size = 1.8
	_breath.max_distance = 18.0
	_breath.volume_db = -80.0
	_root.add_child(_breath)
	_breath.position = room_to_memory * Vector3(1.0, 1.2, 1.2)
	_room_light = OmniLight3D.new()
	_room_light.name = "RoomLight"
	_room_light.light_color = Color(1.0, 0.74, 0.46)
	_room_light.light_energy = 0.0
	_room_light.omni_range = 7.5
	_room_light.omni_attenuation = 1.3
	_room_light.shadow_enabled = false
	_room_light.light_volumetric_fog_energy = 0.6
	_root.add_child(_room_light)
	_room_light.position = anchor + Vector3(0, 2.6, 0)


func _compute_mapping() -> void:
	var portal := blueprint.portal_position if blueprint else Vector3(-1.5, 1.75, -2.5)
	var frame := world.entry_frame.position if world.entry_frame else Vector3(world.spawn_transform.origin.x, 0, 0)
	var rot := Basis(Vector3.UP, PI)
	var floor_portal := Vector3(portal.x, 0.0, portal.z)
	# p_memory = frame + R * (p_room - portal), with the room floor at the frame's ground.
	var origin := Vector3(frame.x, 0.0, frame.z) - rot * floor_portal
	room_to_memory = Transform3D(rot, origin)
	anchor = room_to_memory * Vector3.ZERO
	anchor.y = world.ground_height_at(anchor.x, anchor.z)
	reach = maxf(9.0, maxf(world.bounds_half.x, world.bounds_half.y) * 1.4)


func apply(_level: float, delta: float) -> void:
	var inst := world.instability
	merge = clampf(inst.channel("merge") * weight, 0.0, 1.0)
	light_mix = clampf(inst.channel("merge_light") * weight, 0.0, 1.0)
	audio_mix = clampf(inst.channel("merge_audio") * weight, 0.0, 1.0)
	if not world.is_inside_tree():
		return
	ShaderGlobals.publish(&"psy_memory_merge", merge)
	ShaderGlobals.publish(&"psy_merge_origin", Vector4(anchor.x, anchor.y, anchor.z, reach))
	_built_this_frame = false
	var cam := world.get_viewport().get_camera_3d() if world.is_inside_tree() else null
	for f in fragments:
		_update_fragment(f, delta, cam)
	_blend_light()
	_blend_audio()


func formed_count() -> int:
	return fragments.filter(func(f: Dictionary) -> bool: return f.state == "formed").size()


func visible_count() -> int:
	return fragments.filter(func(f: Dictionary) -> bool: return f.state == "forming" or f.state == "formed").size()


func fragment(id: String) -> Dictionary:
	for f in fragments:
		if f.id == id:
			return f
	return {}


# --- Fragments -----------------------------------------------------------------------

func _update_fragment(f: Dictionary, delta: float, cam: Camera3D) -> void:
	match f.state:
		"pending":
			if merge >= float(f.threshold) - BUILD_LEAD and not _built_this_frame and world.is_inside_tree():
				_build(f)
				_built_this_frame = true
		"built":
			if merge >= float(f.threshold):
				f.wait = float(f.wait) + delta
				# Prefer to begin at the edge of vision; never wait more than 6 s.
				var node: Node3D = f.node
				var blocked := _player_inside(f)
				var needs: String = REQUIRES.get(f.id, "")
				if needs != "" and not fragment(needs).is_empty() and fragment(needs).state != "formed":
					blocked = true
				if not _earlier_started(f):
					blocked = true
				if not blocked and (cam == null or not _centre_of_view(cam, node.global_position + Vector3.UP) or float(f.wait) > MAX_WAIT):
					f.state = "forming"
					node.visible = true
					_set_materialize(node, 0.0)
		"forming":
			f.progress = minf(1.0, float(f.progress) + delta / (FORM_SECONDS * PerceptionSettings.transition_scale()))
			_set_materialize(f.node, smoothstep(0.0, 1.0, float(f.progress)))
			if float(f.progress) >= SOLID_AT and not f.collision.is_empty() and not _player_inside(f):
				_restore_collision(f)
			if float(f.progress) >= 1.0 and f.collision.is_empty():
				f.state = "formed"
				_set_materialize(f.node, 1.0)


## Fragments begin in their designed order: every fragment with a lower
## threshold has begun forming, or is stalled.
func _earlier_started(f: Dictionary) -> bool:
	for other in fragments:
		if other == f or float(other.threshold) >= float(f.threshold):
			continue
		if other.state == "pending" or (other.state == "built" and not is_stalled(other)):
			return false
	return true


func is_stalled(f: Dictionary) -> bool:
	return f.state == "built" and float(f.wait) > STALLED


func _build(f: Dictionary) -> void:
	var node: Node3D
	match String(f.id):
		"rug":
			node = Node3D.new()
			node.name = "MergedRug"
			ProcGeo.plane(node, Vector2(3.0, 2.2), Vector3(0, 0.012, 0), MatLib.get_mat(&"rug"))
		"door":
			node = _build_door()
		_:
			node = blueprint.instantiate(f.entry) if blueprint else null
	if node == null:
		f.state = "formed"
		return
	var room_xf: Transform3D = Transform3D(Basis.IDENTITY, Vector3(0.2, 0.0, -0.2))
	if f.id == "door":
		room_xf = Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(5.2, 0.0, 1.2))
	elif not f.entry.is_empty():
		room_xf = f.entry.transform
	var xf := room_to_memory * room_xf
	var p := _keep_inside(xf.origin, float(f.radius))
	var ground := world.ground_height_at(p.x, p.z)
	p.y = ground + room_xf.origin.y
	xf.origin = p
	node.transform = xf
	node.visible = false
	_root.add_child(node)
	if f.wall and not _near_wall(p):
		_add_stand(node, room_xf.origin.y, f.id == "BedroomWindow")
	_adopt(node, f)
	f.node = node
	f.state = "built"
	_claim_space(p, float(f.radius))


## Everything a fragment brings: its audio goes to RoomBleed, its lights lose
## their shadows (and stay within budget), its collision waits until it is
## solid, and its interactable speaks of where it is now.
func _adopt(node: Node3D, f: Dictionary) -> void:
	for a in node.find_children("*", "AudioStreamPlayer3D", true, false):
		(a as AudioStreamPlayer3D).bus = AmbienceBuses.ROOM_BLEED
	for a in node.find_children("*", "AudioStreamPlayer", true, false):
		(a as AudioStreamPlayer).bus = AmbienceBuses.ROOM_BLEED
	for l in node.find_children("*", "Light3D", true, false):
		var light := l as Light3D
		light.shadow_enabled = false
		_extra_lights += 1
		if _extra_lights > MAX_EXTRA_LIGHTS:
			light.visible = false
	var collision := {}
	for c in node.find_children("*", "CollisionObject3D", true, false):
		var co := c as CollisionObject3D
		if co is Interactable:
			continue
		collision[co] = [co.collision_layer, co.collision_mask]
		co.collision_layer = 0
		co.collision_mask = 0
	f.collision = collision
	var msg: String = MESSAGES.get(f.id, "")
	for it in node.find_children("*", "Interactable", true, false):
		var i := it as Interactable
		if msg != "":
			i.message = msg
			i.altered_message = msg
		i.add_to_group(&"merged_room_interactable")
	for g in node.find_children("*", "GeometryInstance3D", true, false):
		(g as GeometryInstance3D).set_instance_shader_parameter(&"psy_materialize", 0.0)


func _restore_collision(f: Dictionary) -> void:
	for co: CollisionObject3D in f.collision:
		if is_instance_valid(co):
			co.collision_layer = f.collision[co][0]
			co.collision_mask = f.collision[co][1]
	f.collision = {}


func _player_inside(f: Dictionary) -> bool:
	if world.player == null or f.node == null:
		return false
	var p: Vector3 = (f.node as Node3D).global_position
	var radius := maxf(float(f.radius), 0.3) + 0.45
	return Vector2(p.x - world.player.global_position.x, p.z - world.player.global_position.z).length() < radius


func _centre_of_view(cam: Camera3D, p: Vector3) -> bool:
	var to := (p - cam.global_position).normalized()
	return to.dot(-cam.global_transform.basis.z) > 0.85


func _keep_inside(p: Vector3, radius: float) -> Vector3:
	var m := radius + 0.4
	p.x = clampf(p.x, -world.bounds_half.x + m, world.bounds_half.x - m)
	p.z = clampf(p.z, -world.bounds_half.y + m, world.bounds_half.y - m)
	return p


func _near_wall(p: Vector3) -> bool:
	if not MemorySchema.is_interior(world.spec.data.layout.kind if world.spec else ""):
		return false
	return absf(absf(p.x) - world.bounds_half.x) < 0.9 or absf(absf(p.z) - world.bounds_half.y) < 0.9


## A painting or window with no wall to hang on gets two mahogany posts.
## `height` is the fragment origin's height above the ground (a painting hangs
## from its centre; the window's origin is on the floor, its sill at 0.9 m).
func _add_stand(node: Node3D, height: float, window: bool) -> void:
	var mat := MatLib.get_mat(&"mahogany_y")
	var w := 0.62 if window else 0.24
	var top := 0.92 if window else -0.25
	var bottom := 0.0 if window else -height
	var length := top - bottom
	for sx: float in [-1.0, 1.0]:
		var post := ProcGeo.box(node, Vector3(0.05, length, 0.05), Vector3(sx * w, bottom + length * 0.5, -0.06), mat)
		post.name = "Stand"


## Memory objects where a fragment arrives give way (they fade and lose collision).
func _claim_space(p: Vector3, radius: float) -> void:
	if radius <= 0.0:
		return
	var fade := world.instability.effect_of(ObjectFadeEffect) as ObjectFadeEffect
	if fade == null:
		return
	for o in world.objects:
		if Vector2(o.position.x - p.x, o.position.z - p.z).length() < radius + o.footprint * 0.8:
			fade.claimed[o] = true


func _build_door() -> Node3D:
	var n := Node3D.new()
	n.name = "MergedCorridorDoor"
	var wood := MatLib.get_mat(&"mahogany_y")
	var wood_z := MatLib.get_mat(&"mahogany_z")
	# The door faces local +Z: frame, leaf, panels, knob, light leaking under it.
	ProcGeo.box(n, Vector3(1.2, 0.1, 0.18), Vector3(0, 2.25, 0), wood_z)
	ProcGeo.box(n, Vector3(0.1, 2.3, 0.18), Vector3(-0.55, 1.15, 0), wood)
	ProcGeo.box(n, Vector3(0.1, 2.3, 0.18), Vector3(0.55, 1.15, 0), wood)
	ProcGeo.box(n, Vector3(1.0, 2.05, 0.05), Vector3(0, 1.03, 0), wood)
	for x: float in [-0.25, 0.25]:
		ProcGeo.box(n, Vector3(0.3, 0.7, 0.02), Vector3(x, 1.45, 0.035), wood)
		ProcGeo.box(n, Vector3(0.3, 0.6, 0.02), Vector3(x, 0.5, 0.035), wood)
	ProcGeo.sphere(n, 0.03, Vector3(0.36, 1.0, 0.06), MatLib.get_mat(&"brass"))
	ProcGeo.box(n, Vector3(0.9, 0.012, 0.004), Vector3(0, 0.006, 0.03), MatLib.get_mat(&"door_glow"))
	var leak := FlickerLight.new()
	leak.position = Vector3(0, 0.05, 0.15)
	leak.light_color = Color(1.0, 0.8, 0.55)
	leak.base_energy = 0.35
	leak.light_energy = 0.35
	leak.omni_range = 1.6
	leak.flicker_amount = 0.15
	leak.flicker_speed = 2.0
	n.add_child(leak)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.2, 2.35, 0.2)
	cs.shape = shape
	cs.position = Vector3(0, 1.17, 0)
	body.add_child(cs)
	n.add_child(body)
	var it := Interactable.new()
	it.name = "Interactable"
	it.prompt = "Try the door"
	it.position = Vector3(0, 1.0, 0.2)
	it.add_box_shape(Vector3(1.0, 2.0, 0.3))
	n.add_child(it)
	# Someone breathing on the other side.
	_breath.reparent(n, false)
	_breath.position = Vector3(0, 1.3, -0.5)
	return n


static func set_node_materialize(node: Node3D, amount: float) -> void:
	for g in node.find_children("*", "GeometryInstance3D", true, false):
		var gi := g as GeometryInstance3D
		gi.set_instance_shader_parameter(&"psy_materialize", amount)
		if not (gi.material_override is ShaderMaterial):
			gi.transparency = 1.0 - amount


func _set_materialize(node: Node3D, amount: float) -> void:
	if node:
		set_node_materialize(node, amount)


# --- Light and sound -----------------------------------------------------------------

## Lerp a value toward the room's, from whatever wrote it this frame (another
## effect, the storm) or else from the memory's own base.
func _from(key: String, current: float, base: float) -> float:
	# Environment stores 32-bit floats: compare with a tolerance.
	if _written.has(key) and absf(current - float(_written[key])) > 0.0005:
		return current
	return base


func _blend_light() -> void:
	var m := light_mix
	var env := world.env
	if env == null:
		return
	var amb_energy: float = lerpf(_from("ambient_energy", env.ambient_light_energy, _base.ambient_energy), ROOM_AMBIENT_ENERGY, m * 0.7)
	env.ambient_light_energy = amb_energy
	_written["ambient_energy"] = amb_energy
	var ambient: Color = _base.ambient
	ambient = ambient.lerp(MemoryLightingBuilder.TIMES.night[5], world.night_amount)
	env.ambient_light_color = ambient.lerp(ROOM_AMBIENT, m)
	env.tonemap_exposure = lerpf(_base.exposure, ROOM_EXPOSURE, m)
	env.volumetric_fog_albedo = (_base.vol_albedo as Color).lerp(ROOM_FOG_ALBEDO, m)
	# FogEffect writes these every frame first; blend from what it wrote. The
	# memory's distances close in to the size of a bedroom: the far haze clears
	# where the room is, so what re-forms stays legible.
	env.fog_light_color = env.fog_light_color.lerp(ROOM_FOG, m * 0.6)
	env.fog_density = lerpf(env.fog_density, minf(env.fog_density, 0.01), m * 0.75)
	env.volumetric_fog_density = lerpf(env.volumetric_fog_density, 0.025, m * 0.6)
	_room_light.light_energy = lerpf(0.0, 1.1, smoothstep(0.0, 0.6, m)) * (0.92 + 0.08 * sin(Time.get_ticks_msec() * 0.0013))
	env.adjustment_saturation = lerpf(env.adjustment_saturation, ROOM_SATURATION, m)
	if world.sun:
		var sun_energy: float = world.sun.light_energy if world.spec.data.lighting.day_night_cycle else _base.sun
		world.sun.light_energy = lerpf(sun_energy, sun_energy * 0.15, m)


func _blend_audio() -> void:
	AmbienceBuses.set_room_presence(audio_mix)
	var on := audio_mix > 0.01
	_drone.volume_db = lerpf(-50.0, -16.0, audio_mix) if on else -80.0
	if on and not _drone.playing:
		_drone.play()
	_breath.volume_db = lerpf(-40.0, -9.0, audio_mix) if on else -80.0
	if on and not _breath.playing:
		_breath.play()


func suspend() -> void:
	AmbienceBuses.set_room_presence(0.0)
