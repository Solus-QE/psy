class_name BreathWanderer
extends AudioStreamPlayer3D
## Someone else's breathing, positioned in the room. After the watch is wound
## it rises out of silence and, only while neither its current spot nor its
## next one is in view, moves between hiding places: behind the locked
## corridor door, inside the wardrobe, under the bed, right behind you. It
## breathes in the room's shared rhythm (PerceptionDirector.breath_phase).

## Local hiding places (room space). "behind" is computed from the listener.
const SPOTS := [Vector3(5.85, 1.3, 1.2), Vector3(2.62, 1.25, -1.25), Vector3(-1.9, 0.25, 1.45),
		Vector3(-2.7, 1.1, -0.6)]
const VIEW_COS := 0.35 # spots within ~70° of the view direction count as seen

var listener: Node3D
var current_spot: int = -1
var moves: int = 0
var _rng := RandomNumberGenerator.new()
var _next_move: float = 14.0
var _fade: float = 1.0
var _moving_to: int = -1


func _ready() -> void:
	_rng.randomize()
	stream = ProcAudio.get_stream(&"breath")
	unit_size = 1.6
	max_distance = 14.0
	volume_db = -80.0
	attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	_go_to(0)


func _process(delta: float) -> void:
	if listener == null or not is_instance_valid(listener):
		return
	var target_db := -80.0
	if GameState.watch_active:
		target_db = lerpf(-20.0, -7.0, clampf(GameState.perception_target / 0.6, 0.0, 1.0))
	if _moving_to >= 0:
		_fade = move_toward(_fade, 0.0, delta * 1.2)
		if _fade <= 0.0:
			_go_to(_moving_to)
			_moving_to = -1
	else:
		_fade = move_toward(_fade, 1.0, delta * 0.5)
	volume_db = target_db + linear_to_db(maxf(_fade, 0.001))
	if not playing and target_db > -79.0:
		_play_in_phase()
	_next_move -= delta
	if _next_move <= 0.0 and GameState.watch_active and _moving_to < 0:
		_next_move = _rng.randf_range(12.0, 26.0) * lerpf(1.0, 0.5, GameState.perception_target)
		var to := _rng.randi_range(0, SPOTS.size())
		if to != current_spot and not _seen(global_position) and not _seen(_spot_position(to)):
			_moving_to = to


## World position of spot `i`; the last index means "behind the listener".
func _spot_position(i: int) -> Vector3:
	if i >= SPOTS.size():
		var fwd: Vector3 = listener.get_look_forward() if listener.has_method(&"get_look_forward") else Vector3.FORWARD
		return listener.global_position - fwd * 1.1 + Vector3(0, 1.45, 0)
	var parent := get_parent() as Node3D
	return parent.to_global(SPOTS[i]) if parent else SPOTS[i]


func _seen(p: Vector3) -> bool:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return false
	var to := (p - cam.global_position).normalized()
	return to.dot(-cam.global_transform.basis.z) > VIEW_COS


func _go_to(i: int) -> void:
	current_spot = i
	if listener:
		global_position = _spot_position(i)
	else:
		position = SPOTS[mini(i, SPOTS.size() - 1)]
	moves += 1
	if playing:
		_play_in_phase()


## Start the loop where the shared breathing rhythm currently is.
func _play_in_phase() -> void:
	var d := PerceptionDirector.current
	var phase := d.breath_phase if d else 0.0
	var length := stream.get_length() if stream else 5.0
	play(fposmod(phase / TAU * PerceptionDirector.BREATH_PERIOD, length))
