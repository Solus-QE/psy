class_name LightEffect
extends MemoryInstabilityEffect
## Lights forget how bright they were: they dim, drift toward a sickly
## colour and drop out for moments at a time.

var _base: Dictionary = {} # Light3D -> [energy, colour]
var _off_until: Dictionary = {} # Light3D -> time
var _time: float = 0.0
var _rng := RandomNumberGenerator.new()


func effect_id() -> String:
	return "lights"


func setup(p_world: MemoryWorld) -> void:
	super.setup(p_world)
	_rng.seed = 77
	for l in world.lights:
		var e: float = (l as FlickerLight).base_energy if l is FlickerLight else l.light_energy
		_base[l] = [e, l.light_color]


func apply(level: float, delta: float) -> void:
	_time += delta
	var s := strength(level)
	for l: Light3D in _base:
		if not is_instance_valid(l):
			continue
		var b: Array = _base[l]
		var e: float = b[0] * (1.0 - 0.45 * s)
		if delta > 0.0 and _rng.randf() < s * s * delta * 1.5:
			_off_until[l] = _time + _rng.randf_range(0.08, 0.5)
		if _time < float(_off_until.get(l, 0.0)):
			e = 0.0
		if l is FlickerLight:
			(l as FlickerLight).base_energy = e
		else:
			l.light_energy = e
		l.light_color = (b[1] as Color).lerp(Color(0.78, 0.9, 0.72), s * 0.5)


func suspend() -> void:
	for l: Light3D in _base:
		if is_instance_valid(l):
			var b: Array = _base[l]
			if l is FlickerLight:
				(l as FlickerLight).base_energy = b[0]
			else:
				l.light_energy = b[0]
			l.light_color = b[1]
