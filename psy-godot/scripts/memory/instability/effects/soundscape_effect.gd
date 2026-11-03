class_name SoundscapeEffect
extends MemoryInstabilityEffect
## The soundscape detunes and a low drone rises underneath it.

var _drone: AudioStreamPlayer
var _time: float = 0.0
var _base_db: Dictionary = {}


func effect_id() -> String:
	return "audio"


func setup(p_world: MemoryWorld) -> void:
	super.setup(p_world)
	_drone = AudioStreamPlayer.new()
	_drone.stream = ProcAudio.get_stream(&"drone")
	_drone.volume_db = -60.0
	_drone.autoplay = true
	add_child(_drone)
	for a in world.ambient_players:
		_base_db[a] = a.volume_db


func apply(level: float, delta: float) -> void:
	_time += delta
	var s := strength(level)
	_drone.volume_db = lerpf(-60.0, -12.0, sqrt(s))
	_drone.pitch_scale = 1.0 - 0.2 * s
	for a: AudioStreamPlayer in _base_db:
		if is_instance_valid(a):
			a.pitch_scale = maxf(0.3, 1.0 - 0.22 * s + sin(_time * 0.7) * 0.04 * s)
			a.volume_db = float(_base_db[a]) - 6.0 * s
