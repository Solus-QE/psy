class_name ObjectDriftEffect
extends MemoryInstabilityEffect
## Unanchored objects lose their place: they creep and turn a little,
## more the less stable the memory is. Writes MemoryObject.drift_*; the world
## composes it with behaviour offsets every frame.

const MAX_OFFSET := 0.7
const MAX_YAW := 0.35

var _noise := FastNoiseLite.new()
var _time: float = 0.0


func effect_id() -> String:
	return "drift"


func setup(p_world: MemoryWorld) -> void:
	super.setup(p_world)
	_noise.seed = 4242
	_noise.frequency = 0.08


func apply(level: float, delta: float) -> void:
	_time += delta
	var s := strength(level)
	var amp := s * s
	var i := 0
	for o in world.objects:
		i += 1
		if o.anchored or o.picked_up:
			continue
		var t := _time + i * 17.3
		o.drift_offset = Vector3(_noise.get_noise_2d(t, 0.0), 0.0, _noise.get_noise_2d(0.0, t)) * MAX_OFFSET * amp * 2.0
		o.drift_yaw = _noise.get_noise_2d(t, t) * MAX_YAW * amp * 2.0
