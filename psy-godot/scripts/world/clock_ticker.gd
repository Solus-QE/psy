@tool
class_name ClockTicker
extends AudioStreamPlayer3D
## Plays alternating tick/tock sounds at an interval. After the watch is
## wound the rhythm becomes irregular. Exposes swing() for pendulums.

signal ticked(count: int)

@export var interval: float = 1.0
@export var base_pitch: float = 1.0
@export var irregular_after_watch: bool = true

var _t: float = 0.0
var _last: float = 0.0
var _next: float = 0.0
var _count: int = 0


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


func _tick() -> void:
	stream = ProcAudio.get_stream(&"tick" if _count % 2 == 0 else &"tock")
	pitch_scale = base_pitch * randf_range(0.97, 1.03)
	play()
	_count += 1
	var iv := interval
	if irregular_after_watch and GameState.watch_active:
		iv *= randf_range(0.55, 1.7)
	_last = _t
	_next = _t + iv
	ticked.emit(_count)


## -1..1 pendulum position: reaches an extreme exactly on each tick.
func swing() -> float:
	var span := maxf(_next - _last, 0.001)
	var frac := clampf((_t - _last) / span, 0.0, 1.0)
	return cos(PI * (_count + frac))
