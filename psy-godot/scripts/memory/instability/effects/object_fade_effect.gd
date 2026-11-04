class_name ObjectFadeEffect
extends MemoryInstabilityEffect
## Objects lose their hold on the memory.
##
##   translucency  every object has a seeded fragility; once the channel passes
##                 it the object grows translucent, wavering slowly. Looking
##                 straight at it brings it back for as long as you keep looking:
##                 attention restores the memory, the periphery forgets.
##   detail_loss   small, decorative objects vanish for good, one at a time and
##                 only while out of view (their collision goes with them). The
##                 loss is permanent: it survives blinking to the plains and back.
##
## The entry frame, anchored structure and anything the room merge has claimed
## are left alone (RoomMergeEffect handles those).

const VIEW_COS := 0.94 # ~20° cone counts as "looking at it"
const SMALL_FOOTPRINT := 0.75
const SMALL_HEIGHT := 1.6

var vanished: Array[MemoryObject] = []
var _fragility: Dictionary = {} # MemoryObject -> 0..1
var _alpha: Dictionary = {} # MemoryObject -> current visibility 0..1
var _meshes: Dictionary = {} # MemoryObject -> Array[GeometryInstance3D]
var _small: Array[MemoryObject] = []
var _rng := RandomNumberGenerator.new()
var _vanish_in: float = 4.0
var _time: float = 0.0
## Objects RoomMergeEffect has displaced (they fade completely).
var claimed: Dictionary = {}


func effect_id() -> String:
	return "fade"


func setup(p_world: MemoryWorld) -> void:
	super.setup(p_world)
	_rng.seed = int(world.spec.data.seed) + 911 if world.spec else 911
	for o in world.objects:
		if o.anchored and o.behaviors.is_empty() and o.footprint > 2.0:
			continue
		_fragility[o] = _rng.randf_range(0.05, 1.0)
		_alpha[o] = 1.0
		_meshes[o] = o.find_children("*", "GeometryInstance3D", true, false)
		if o.footprint <= SMALL_FOOTPRINT and o.height <= SMALL_HEIGHT and not o.is_light_source():
			_small.append(o)
	_small.shuffle()


func apply(_level: float, delta: float) -> void:
	_time += delta
	var inst := world.instability
	var trans := clampf(inst.channel("translucency") * weight, 0.0, 1.0)
	var loss := clampf(inst.channel("detail_loss") * weight, 0.0, 1.0)
	var cam := world.get_viewport().get_camera_3d() if world.is_inside_tree() else null
	for o: MemoryObject in _fragility:
		if not is_instance_valid(o) or o.picked_up or vanished.has(o):
			continue
		var target := 1.0
		if claimed.has(o):
			target = 0.0
		elif trans > float(_fragility[o]):
			var depth := clampf((trans - float(_fragility[o])) * 2.5, 0.0, 1.0)
			var waver := 0.5 + 0.5 * sin(_time * 0.4 + float(_fragility[o]) * 20.0)
			target = 1.0 - depth * lerpf(0.55, 0.85, waver)
			if cam and _looked_at(cam, o):
				target = maxf(target, 0.92)
		var a := move_toward(float(_alpha[o]), target, delta * (0.8 if target > float(_alpha[o]) else 0.3))
		if not is_equal_approx(a, float(_alpha[o])):
			_alpha[o] = a
			_set_alpha(o, a)
		if claimed.has(o) and a <= 0.01 and o.visible:
			_remove(o)
	_detail_loss(delta, loss, cam)


func visibility(o: MemoryObject) -> float:
	return float(_alpha.get(o, 1.0))


func _detail_loss(delta: float, loss: float, cam: Camera3D) -> void:
	if loss <= 0.01 or _small.is_empty():
		return
	var allowed := int(floor(loss * _small.size() * 0.8))
	if vanished.size() >= allowed:
		return
	_vanish_in -= delta
	if _vanish_in > 0.0:
		return
	_vanish_in = _rng.randf_range(1.5, 4.0)
	for o in _small:
		if vanished.has(o) or not is_instance_valid(o) or o.picked_up or claimed.has(o):
			continue
		if cam and _in_view(cam, o.focus_point()):
			continue
		_remove(o)
		vanished.append(o)
		return


func _remove(o: MemoryObject) -> void:
	o.visible = false
	for body in o.find_children("*", "CollisionObject3D", true, false):
		var co := body as CollisionObject3D
		co.collision_layer = 0
		co.collision_mask = 0
	for l in o.lights:
		l.visible = false


func _set_alpha(o: MemoryObject, a: float) -> void:
	for m: GeometryInstance3D in _meshes.get(o, []):
		if is_instance_valid(m):
			m.transparency = 1.0 - a
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if a > 0.95 \
					else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _looked_at(cam: Camera3D, o: MemoryObject) -> bool:
	var to := (o.focus_point() - cam.global_position)
	return to.length() < 25.0 and to.normalized().dot(-cam.global_transform.basis.z) > VIEW_COS


func _in_view(cam: Camera3D, p: Vector3) -> bool:
	var to := (p - cam.global_position).normalized()
	return to.dot(-cam.global_transform.basis.z) > 0.45
