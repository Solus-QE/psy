class_name FogEffect
extends MemoryInstabilityEffect
## The air thickens and loses colour as the memory fades.

var _fog: float
var _vol: float
var _fog_color: Color
var _sat: float


func effect_id() -> String:
	return "fog"


func setup(p_world: MemoryWorld) -> void:
	super.setup(p_world)
	var env := world.env
	_fog = env.fog_density
	_vol = env.volumetric_fog_density
	_fog_color = env.fog_light_color
	_sat = env.adjustment_saturation


func apply(level: float, _delta: float) -> void:
	var s := strength(level)
	var env := world.env
	env.fog_density = _fog * (1.0 + 1.1 * s * s)
	env.volumetric_fog_density = _vol * (1.0 + 0.5 * s * s)
	var phase_fog := _fog_color.lerp(MemoryLightingBuilder.TIMES.night[4], world.night_amount)
	env.fog_light_color = phase_fog.lerp(Color(0.5, 0.48, 0.55), s * 0.5)
	env.adjustment_saturation = _sat * (1.0 - 0.45 * s)
