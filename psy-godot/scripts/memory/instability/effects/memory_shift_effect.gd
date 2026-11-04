class_name MemoryShiftEffect
extends MemoryInstabilityEffect
## Familiar objects turn up where they should not be.
##
## Familiarity is earned: seconds an object spends near the centre of your
## view while close, plus every time you use it. With the "relocate" channel,
## a familiar object that is out of sight is moved somewhere unexpected:
## right behind you, in the path you are walking, or standing a few metres
## away, turned to face you. Never within 2 m of you, never where you are
## looking, always inside the memory and on its ground. The move rewrites the
## object's base position, so it persists across blinks.

const FAMILIAR_SECONDS := 2.5
const VIEW_COS := 0.9
const MIN_DISTANCE := 2.0

var familiarity: Dictionary = {} # MemoryObject -> seconds of attention
var relocations: Array[Dictionary] = [] # {object, from, to, kind}
var _rng := RandomNumberGenerator.new()
var _next: float = 6.0
var _moved: Dictionary = {} # MemoryObject -> times moved


func effect_id() -> String:
	return "shift"


func setup(p_world: MemoryWorld) -> void:
	super.setup(p_world)
	_rng.seed = (int(world.spec.data.seed) if world.spec else 0) + 4447
	for it in world.interactables():
		if it.target:
			it.interacted.connect(func(_by: Node) -> void: notice(it.target, 2.0))


## Adds attention to an object (also used by interaction).
func notice(o: MemoryObject, seconds: float) -> void:
	if o:
		familiarity[o] = float(familiarity.get(o, 0.0)) + seconds


func apply(_level: float, delta: float) -> void:
	var cam := world.get_viewport().get_camera_3d() if world.is_inside_tree() else null
	if cam == null or world.player == null or delta <= 0.0:
		return
	_track(cam, delta)
	var relocate := clampf(world.instability.channel("relocate") * weight, 0.0, 1.0)
	if relocate <= 0.02:
		return
	_next -= delta
	if _next > 0.0:
		return
	_next = lerpf(30.0, 7.0, relocate) * _rng.randf_range(0.7, 1.3)
	_relocate_one(cam)


func _track(cam: Camera3D, delta: float) -> void:
	var fwd := -cam.global_transform.basis.z
	for o in world.objects:
		if o.picked_up or not o.visible:
			continue
		var to := o.focus_point() - cam.global_position
		if to.length() < 9.0 and to.normalized().dot(fwd) > VIEW_COS:
			familiarity[o] = float(familiarity.get(o, 0.0)) + delta


func is_familiar(o: MemoryObject) -> bool:
	return float(familiarity.get(o, 0.0)) >= FAMILIAR_SECONDS


func _relocate_one(cam: Camera3D) -> bool:
	var candidates: Array[MemoryObject] = []
	var fade := world.instability.effect_of(ObjectFadeEffect) as ObjectFadeEffect
	for o: MemoryObject in familiarity:
		if not is_instance_valid(o) or o.picked_up or not o.visible or not is_familiar(o):
			continue
		if o.footprint > 2.2 or int(_moved.get(o, 0)) >= 2 or _seen(cam, o.focus_point()):
			continue
		if fade and fade.claimed.has(o):
			continue
		candidates.append(o)
	if candidates.is_empty():
		return false
	var o := candidates[_rng.randi() % candidates.size()]
	var p := world.player
	var fwd := p.get_look_forward()
	var kinds := ["behind", "path", "facing"]
	for attempt in 10:
		var kind: String = kinds[_rng.randi() % kinds.size()]
		var spot: Vector3
		match kind:
			"behind":
				spot = p.global_position - fwd * _rng.randf_range(2.2, 3.5) + fwd.cross(Vector3.UP) * _rng.randf_range(-1.0, 1.0)
			"path":
				# Where you are about to walk, but only once you look away from it.
				spot = p.global_position + fwd.rotated(Vector3.UP, _rng.randf_range(1.3, 1.9) * (1.0 if _rng.randf() < 0.5 else -1.0)) * _rng.randf_range(2.5, 4.5)
			_:
				spot = p.global_position + fwd.rotated(Vector3.UP, _rng.randf_range(2.2, 4.1)) * _rng.randf_range(3.0, 6.0)
		spot.y = 0.0
		if not _valid(spot, cam, o):
			continue
		var from := o.base_position
		spot.y = world.ground_height_at(spot.x, spot.z)
		o.base_position = spot
		var to_player := p.global_position - spot
		o.base_yaw = atan2(to_player.x, to_player.z) if kind != "path" else o.base_yaw + _rng.randf_range(-0.6, 0.6)
		o.apply_transform()
		_moved[o] = int(_moved.get(o, 0)) + 1
		relocations.append({"object": o, "from": from, "to": spot, "kind": kind})
		return true
	return false


func _valid(spot: Vector3, cam: Camera3D, o: MemoryObject) -> bool:
	var p := world.player.global_position
	if Vector2(spot.x - p.x, spot.z - p.z).length() < MIN_DISTANCE:
		return false
	if not world.is_walkable(spot.x, spot.z, o.footprint + 0.8):
		return false
	if world.entry_frame and Vector2(spot.x, spot.z).distance_to(Vector2(world.entry_frame.position.x, world.entry_frame.position.z)) < 1.5:
		return false
	spot.y = world.ground_height_at(spot.x, spot.z)
	if _seen(cam, spot + Vector3.UP * o.height * 0.5):
		return false
	# Not on top of another object.
	for other in world.objects:
		if other != o and other.visible and Vector2(other.position.x - spot.x, other.position.z - spot.z).length() < (other.footprint + o.footprint) * 0.8:
			return false
	return true


func _seen(cam: Camera3D, point: Vector3) -> bool:
	var to := (point - cam.global_position).normalized()
	return to.dot(-cam.global_transform.basis.z) > 0.35
