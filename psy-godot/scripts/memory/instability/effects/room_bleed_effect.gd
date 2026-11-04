class_name RoomBleedEffect
extends MemoryInstabilityEffect
## Foundation for the memory merging with the Victorian room: once the memory
## is unstable, fragments of the room (its furniture, a panel of its
## wallpaper) flicker into being at the edge of the player's vision and are
## gone when looked at directly. Ghosts never collide or interact.

const THRESHOLD := 0.4
const POOL := 4

var _ghosts: Array[Node3D] = []
var _meshes: Dictionary = {} # Node3D -> Array[GeometryInstance3D]
var _life: Dictionary = {} # Node3D -> remaining seconds
var _rng := RandomNumberGenerator.new()
var _cooldown: float = 0.0


func effect_id() -> String:
	return "room_bleed"


func apply(level: float, delta: float) -> void:
	var s := strength(level)
	if s < THRESHOLD and _ghosts.is_empty():
		return
	if _ghosts.is_empty():
		_build_pool()
	var cam := world.get_viewport().get_camera_3d() if world.is_inside_tree() else null
	for g in _ghosts:
		if not g.visible:
			continue
		_life[g] = float(_life[g]) - delta
		var looked_at := cam != null and _view_angle(cam, g.global_position + Vector3.UP) < 0.35
		var fade := clampf(float(_life[g]), 0.0, 1.0)
		_set_alpha(g, fade * (0.3 if looked_at else 0.6))
		if float(_life[g]) <= 0.0 or looked_at:
			_life[g] = minf(float(_life[g]), 0.15)
			if float(_life[g]) <= 0.0:
				g.visible = false
	_cooldown -= delta
	# Once the room has really begun to arrive, its ghosts give way to it.
	var merging := world.instability != null and world.instability.channel("merge") > 0.5
	if s >= THRESHOLD and not merging and _cooldown <= 0.0 and cam != null and world.player != null:
		_cooldown = lerpf(9.0, 1.5, (s - THRESHOLD) / (1.0 - THRESHOLD)) * _rng.randf_range(0.6, 1.3)
		_spawn(cam)


func suspend() -> void:
	for g in _ghosts:
		g.visible = false


func _build_pool() -> void:
	_rng.seed = 1887
	var makers: Array[Callable] = [
		func() -> Node3D: return GrandfatherClock.new(),
		func() -> Node3D: return Armchair.new(),
		func() -> Node3D: return DeskChair.new(),
		func() -> Node3D:
			var n := Node3D.new()
			ProcGeo.box(n, Vector3(2.6, 2.8, 0.05), Vector3(0, 1.4, 0), MatLib.get_mat(&"wallpaper"))
			ProcGeo.box(n, Vector3(2.6, 0.85, 0.07), Vector3(0, 0.42, 0.01), MatLib.get_mat(&"mahogany"))
			return n,
	]
	for i in POOL:
		var g: Node3D = makers[i % makers.size()].call()
		g.name = "RoomGhost%d" % i
		g.visible = false
		add_child(g)
		for co in g.find_children("*", "CollisionObject3D", true, false):
			co.queue_free()
		var meshes: Array = g.find_children("*", "GeometryInstance3D", true, false)
		for m: GeometryInstance3D in meshes:
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_meshes[g] = meshes
		_life[g] = 0.0
		_ghosts.append(g)


func _spawn(cam: Camera3D) -> void:
	var free: Array[Node3D] = []
	for g in _ghosts:
		if not g.visible:
			free.append(g)
	if free.is_empty():
		return
	var g := free[_rng.randi() % free.size()]
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var side := 1.0 if _rng.randf() < 0.5 else -1.0
	var dir := fwd.rotated(Vector3.UP, side * _rng.randf_range(0.75, 1.05))
	var p := world.player.global_position + dir * _rng.randf_range(4.0, 9.0)
	p.x = clampf(p.x, -world.bounds_half.x + 1.0, world.bounds_half.x - 1.0)
	p.z = clampf(p.z, -world.bounds_half.y + 1.0, world.bounds_half.y - 1.0)
	p.y = world.ground_height_at(p.x, p.z)
	g.global_position = p
	var to_player := world.player.global_position - p
	g.rotation.y = atan2(to_player.x, to_player.z)
	g.visible = true
	_life[g] = _rng.randf_range(1.2, 3.0)
	_set_alpha(g, 0.0)


func _set_alpha(g: Node3D, alpha: float) -> void:
	for m: GeometryInstance3D in _meshes.get(g, []):
		if is_instance_valid(m):
			m.transparency = 1.0 - alpha


func _view_angle(cam: Camera3D, p: Vector3) -> float:
	var to := (p - cam.global_position).normalized()
	return acos(clampf(to.dot(-cam.global_transform.basis.z), -1.0, 1.0))
