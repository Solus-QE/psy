class_name DistrictAttention
extends Node
## Attention is the only control in the Imagined City (Milestone 8).
##
##   watched     a memory district holds still and settles: its stability
##               rises, its buildings ease back to their true heights and its
##               objects drift home. You can see your attention working.
##   unwatched   stability drains; every few seconds one of the voices reworks
##               it (buildings change height, objects move) and says so.
##   neglected   unwatched for `crumble_after` seconds with low stability, it
##               crumbles (dissolves) and stays gone. That memory is marked in
##               the history and comes back less often in later memories
##               (ContaminationPlanner) and with a lower place in the city.
##
## Only runs while the city is the active world (worlds out of the tree don't
## process), so neglect only builds up while you are here.

const SEEN_COS := 0.55
const SEEN_DISTANCE := 150.0
const SETTLE_RATE := 0.15
const DRIFT_RATE := 0.6
const STABILITY_GAIN := 0.3
const STABILITY_DRAIN := 0.02
const CRUMBLE_STABILITY := 0.35
const CRUMBLE_TIME := 4.0
const EVENT_GAP := 15.0

var world: ImaginedCityWorld
## Tunables (tests shorten them).
var crumble_after: float = 60.0
var crumble_gap: float = 90.0
var rework_min: float = 4.0
var rework_max: float = 10.0

var reworks: int = 0
var crumbles: int = 0
var _rng := RandomNumberGenerator.new()
var _last_crumble: float = -1e9
var _last_event: float = -1e9


func _ready() -> void:
	_rng.randomize()


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func is_seen(d: CityDistrict) -> bool:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	return ViewUtil.is_seen(cam, d.center + Vector3(0, 5.0, 0), SEEN_COS, SEEN_DISTANCE)


func _process(delta: float) -> void:
	if world == null:
		return
	for d in world.districts:
		if not d.is_memory:
			continue
		if d.crumbled:
			_dissolve(d, delta)
			continue
		if is_seen(d):
			d.unseen = 0.0
			d.stability = minf(1.0, d.stability + delta * STABILITY_GAIN)
			_settle(d, delta)
		else:
			d.unseen += delta
			d.stability = maxf(0.0, d.stability - delta * STABILITY_DRAIN)
			_drift(d, delta)
			d.rework_in -= delta
			if d.rework_in <= 0.0 and d.unseen > 1.5:
				rework(d)
			if d.unseen >= crumble_after and d.stability < CRUMBLE_STABILITY and _now() - _last_crumble >= crumble_gap:
				crumble(d)


## Watching brings it back toward what it was.
func _settle(d: CityDistrict, delta: float) -> void:
	for mi: MeshInstance3D in d.growth:
		var g: Array = d.growth[mi]
		g[1] = 1.0
		if not is_equal_approx(g[0], 1.0):
			g[0] = move_toward(g[0], 1.0, delta * SETTLE_RATE)
			mi.set_instance_shader_parameter(&"growth", g[0])
	for o: Node3D in d.objects:
		if is_instance_valid(o):
			var home: Vector3 = d.object_home.get(o, o.position)
			o.position = o.position.move_toward(home, delta * 0.25)


## Unwatched, it moves toward whatever the voices made of it.
func _drift(d: CityDistrict, delta: float) -> void:
	for mi: MeshInstance3D in d.growth:
		var g: Array = d.growth[mi]
		if not is_equal_approx(g[0], g[1]):
			g[0] = move_toward(g[0], g[1], delta * DRIFT_RATE)
			mi.set_instance_shader_parameter(&"growth", g[0])


## A voice reworks the district. Public for tests and the dev panel.
func rework(d: CityDistrict) -> String:
	d.rework_in = _rng.randf_range(rework_min, rework_max)
	if d.buildings.is_empty() and d.objects.is_empty():
		return ""
	for k in _rng.randi_range(1, mini(3, maxi(1, d.buildings.size()))):
		if d.buildings.is_empty():
			break
		var mi := d.buildings[_rng.randi() % d.buildings.size()]
		d.set_growth_target(mi, _rng.randf_range(0.55, 1.55))
	for o: Node3D in d.objects:
		if is_instance_valid(o) and _rng.randf() < 0.5:
			var home: Vector3 = d.object_home.get(o, o.position)
			var off := Vector3(_rng.randf_range(-1.6, 1.6), 0.0, _rng.randf_range(-1.6, 1.6))
			o.position = home + off
			o.rotation.y += _rng.randf_range(-0.8, 0.8)
	var voice := _pick_voice(d)
	d.reworks += 1
	d.last_voice = voice
	reworks += 1
	world.district_reworked.emit(d, voice)
	if _now() - _last_event >= EVENT_GAP:
		_last_event = _now()
		var who := _voice_name(voice)
		world._tell("district_reworked", "While the listener looked away, %s rearranged the district of \"%s\", one of their memories." % [who, d.title],
			{"voice": voice, "title": d.title}, 0.55)
	return voice


## The district is gone for this visit, and the memory is marked as neglected.
func crumble(d: CityDistrict) -> void:
	if d.crumbled:
		return
	d.crumbled = true
	_last_crumble = _now()
	crumbles += 1
	if d.body:
		d.body.collision_layer = 0
	world.district_crumbled.emit(d)
	if d.record_id != "" and MemoryStore.history:
		var r := MemoryStore.history.get_record(d.record_id)
		var n := int((r.get("data", {}) as Dictionary).get("crumbled", 0)) + 1
		MemoryStore.history.update_data(d.record_id, {"crumbled": n})
		MemoryStore.narrative("district_crumbled", {"memory_record": d.record_id, "title": d.title, "times": n},
			"", -1.0, true)
	world._tell("district_crumbled", "The listener stopped looking at \"%s\" and it crumbled away. They are forgetting it." % d.title,
		{"title": d.title}, 0.75)


func _dissolve(d: CityDistrict, delta: float) -> void:
	if d.dissolve >= 1.0:
		return
	d.dissolve = minf(1.0, d.dissolve + delta / CRUMBLE_TIME)
	for mi in d.buildings:
		mi.set_instance_shader_parameter(&"dissolve", d.dissolve)
	for o: Node3D in d.objects:
		if is_instance_valid(o):
			o.scale = Vector3.ONE * maxf(0.001, 1.0 - d.dissolve)
			if d.dissolve >= 1.0:
				o.visible = false
	if d.sign:
		d.sign.modulate.a = 1.0 - d.dissolve
	if d.light:
		d.light.light_energy = 2.6 * (1.0 - d.dissolve)
	if d.dissolve >= 1.0:
		for mi in d.buildings:
			mi.visible = false


func _pick_voice(d: CityDistrict) -> String:
	if not d.authors.is_empty() and _rng.randf() < 0.5:
		return str(d.authors[_rng.randi() % d.authors.size()])
	var vs := world.voice_system
	if vs == null or vs.personas.is_empty():
		return ""
	var total := 0.0
	for p: VoicePersona in vs.personas.values():
		total += p.interest("district_reworked")
	var pick := _rng.randf() * total
	for p: VoicePersona in vs.personas.values():
		pick -= p.interest("district_reworked")
		if pick <= 0.0:
			return String(p.id)
	return String(vs.personas.keys()[0])


func _voice_name(voice: String) -> String:
	var vs := world.voice_system
	if vs and vs.personas.has(StringName(voice)):
		var n: String = (vs.personas[StringName(voice)] as VoicePersona).display_name
		return "the " + n.substr(4) if n.begins_with("The ") else n
	return "something"
