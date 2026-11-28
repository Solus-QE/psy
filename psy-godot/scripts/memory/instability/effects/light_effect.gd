class_name LightEffect
extends MemoryInstabilityEffect
## Lights forget how bright they were: they dim, drift toward a sickly
## colour and drop out for moments at a time. With "limit flashes" on (the
## default) a dropout is a slow dip to a third of the light over >= 0.3 s
## instead of a blink to darkness. As the bedroom merges in ("merge_light")
## every light warms toward the room's lamp colour.

var _base: Dictionary = {} # Light3D -> [energy, colour]
var _off_until: Dictionary = {} # Light3D -> time
var _time: float = 0.0
var _rng := RandomNumberGenerator.new()
var _dip: Dictionary = {} # Light3D -> current dip multiplier (flash-safe mode)
const ROOM_LAMP := Color(1.0, 0.72, 0.42)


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
		var base_energy: float = b[0]
		var base_color: Color = b[1]
		if l == world.sun:
			var night: Array = MemoryLightingBuilder.TIMES.night
			base_energy = lerpf(base_energy, night[2], world.night_amount)
			base_color = base_color.lerp(night[1], world.night_amount)
		var e := base_energy * (1.0 - 0.45 * s)
		var safe := PerceptionSettings.limit_flashes()
		if delta > 0.0 and _rng.randf() < s * s * delta * 1.5:
			_off_until[l] = _time + (_rng.randf_range(0.6, 1.4) if safe else _rng.randf_range(0.08, 0.5))
		var off := _time < float(_off_until.get(l, 0.0))
		if safe:
			# Never faster than ~3 Hz: ease down to a third and back up.
			var dip := move_toward(float(_dip.get(l, 1.0)), 0.33 if off else 1.0, delta / 0.35)
			_dip[l] = dip
			e *= dip
		elif off:
			e = 0.0
		if l is FlickerLight:
			(l as FlickerLight).base_energy = e
		else:
			l.light_energy = e
		var merge := world.instability.channel("merge_light") if world.instability else 0.0
		l.light_color = base_color.lerp(Color(0.78, 0.9, 0.72), s * 0.5 * (1.0 - merge)).lerp(ROOM_LAMP, merge * 0.7)


func suspend() -> void:
	for l: Light3D in _base:
		if is_instance_valid(l):
			var b: Array = _base[l]
			if l is FlickerLight:
				(l as FlickerLight).base_energy = b[0]
			else:
				l.light_energy = b[0]
			l.light_color = b[1]
