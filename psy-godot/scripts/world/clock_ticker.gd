@tool
class_name ClockTicker
extends AudioStreamPlayer3D
## Plays alternating tick/tock sounds at an interval. After the watch is
## wound the rhythm becomes irregular, and with rising perception time itself
## starts to slip (Milestone 4 temporal distortions):
##   stretch  a long, slow tick with the pitch sagging
##   stutter  three ticks crowded together
##   reverse  a tick played backwards
##   stall    silence while the pendulum hangs at the top of its swing
## Every distortion nudges the PerceptionDirector (a pulse and a hitch in the
## shared breathing rhythm). Exposes swing() for pendulums.

signal ticked(count: int)
signal distorted(kind: String)

@export var interval: float = 1.0
@export var base_pitch: float = 1.0
@export var irregular_after_watch: bool = true
## Clocks that only decorate (the mantel clock) do not pulse the room.
@export var drives_perception: bool = true

var distortions: int = 0
var _t: float = 0.0
var _last: float = 0.0
var _next: float = 0.0
var _count: int = 0
var _stall_until: float = -1.0
var _stutter_left: int = 0


func _ready() -> void:
	if Engine.is_editor_hint():
		set_process(false)
		return
	unit_size = 2.5
	volume_db = -8.0
	max_distance = 25.0
	_next = interval * randf()


func _process(delta: float) -> void:
	_t += delta
	if _t >= _next:
		_tick()


## 0..1: how loose time has become here.
func temporal_distortion() -> float:
	if not GameState.watch_active:
		return 0.0
	var d := PerceptionDirector.current
	var i := d.intensity if d else GameState.perception_target
	return smoothstep(0.08, 0.6, i)


func _tick() -> void:
	var td := temporal_distortion()
	var kind := ""
	var iv := interval
	var pitch := base_pitch * randf_range(0.97, 1.03)
	var id: StringName = &"tick" if _count % 2 == 0 else &"tock"
	if _stutter_left > 0:
		_stutter_left -= 1
		iv = interval * 0.18
	elif td > 0.0 and randf() < td * 0.35:
		kind = ["stretch", "stutter", "reverse", "stall"][randi() % 4]
		match kind:
			"stretch":
				iv = interval * randf_range(2.0, 3.2)
				pitch *= 0.78
			"stutter":
				_stutter_left = 2
				iv = interval * 0.18
			"reverse":
				id = &"tick_rev"
			"stall":
				iv = interval * randf_range(2.5, 4.5)
				_stall_until = _t + iv
	elif irregular_after_watch and GameState.watch_active:
		iv *= randf_range(0.55, 1.7)
	stream = ProcAudio.get_stream(id)
	pitch_scale = pitch
	if kind != "stall":
		play()
	_count += 1
	_last = _t
	_next = _t + iv
	ticked.emit(_count)
	if kind != "":
		distortions += 1
		distorted.emit(kind)
		var d := PerceptionDirector.current
		if d and drives_perception:
			d.pulse(d.profile.pulse_clock * (2.0 if kind == "stall" else 1.0))
			d.hitch(0.35 if kind == "stall" or kind == "stretch" else 0.15)


## -1..1 pendulum position: reaches an extreme exactly on each tick. During a
## stall it hangs at the extreme it reached.
func swing() -> float:
	if _t < _stall_until:
		return cos(PI * _count)
	var span := maxf(_next - _last, 0.001)
	var frac := clampf((_t - _last) / span, 0.0, 1.0)
	return cos(PI * (_count + frac))
