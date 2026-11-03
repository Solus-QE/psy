class_name VictorianRoom
extends GameWorld
## The bedroom world: environment, ambience (breathing, drone) and narration
## hooks. Geometry lives in the ProcProp children of the scene.

var _breath: AudioStreamPlayer
var _drone: AudioStreamPlayer


func _ready() -> void:
	add_environment(_make_environment())
	_breath = _make_player(&"breath", -30.0)
	_drone = _make_player(&"drone", -60.0)


func _make_environment() -> Environment:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.005, 0.005, 0.008)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.22, 0.19, 0.24)
	env.ambient_light_energy = 0.3
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.1
	env.ssao_enabled = true
	env.ssao_radius = 0.8
	env.ssao_intensity = 1.6
	env.glow_enabled = true
	env.glow_intensity = 0.7
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 0.9
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.025
	env.volumetric_fog_albedo = Color(0.85, 0.8, 0.75)
	env.volumetric_fog_anisotropy = 0.5
	env.volumetric_fog_length = 14.0
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 0.92
	return env


func _make_player(sound: StringName, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = ProcAudio.get_stream(sound)
	p.volume_db = db
	p.autoplay = true
	add_child(p)
	return p


func _process(delta: float) -> void:
	# Breathing is always faintly present; it grows once perception shifts.
	var target_breath := -30.0
	var target_drone := -60.0
	if GameState.watch_active:
		target_breath = lerpf(-20.0, -9.0, GameState.perception_target)
		target_drone = lerpf(-26.0, -14.0, GameState.perception_target)
	_breath.volume_db = move_toward(_breath.volume_db, target_breath, delta * 4.0)
	_drone.volume_db = move_toward(_drone.volume_db, target_drone, delta * 6.0)
