@tool
class_name FlickerLight
extends OmniLight3D
## Omni light with noise-driven flicker (fire, candles, lamps). After the
## watch is wound the flame also swells with the shared breathing rhythm.

@export var base_energy: float = 1.0
@export var flicker_amount: float = 0.3
@export var flicker_speed: float = 8.0
@export var jitter: float = 0.01

var _t: float = 0.0
var _noise := FastNoiseLite.new()
var _origin: Vector3


func _ready() -> void:
	_origin = position
	_noise.seed = int(get_instance_id() % 10000)
	_noise.frequency = 0.6
	_t = randf() * 100.0
	set_process(not Engine.is_editor_hint() and (flicker_amount > 0.0 or jitter > 0.0))


func _process(delta: float) -> void:
	_t += delta * flicker_speed
	var n := _noise.get_noise_1d(_t)
	var breath := 1.0
	if GameState.watch_active:
		breath = 1.0 + 0.15 * sin(Time.get_ticks_msec() / 1000.0 * TAU / 5.0)
	light_energy = maxf(0.0, base_energy * (1.0 + n * flicker_amount) * breath)
	position = _origin + Vector3(_noise.get_noise_1d(_t + 50.0), _noise.get_noise_1d(_t + 100.0), 0.0) * jitter
