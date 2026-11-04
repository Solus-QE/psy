class_name StormController
extends Node3D
## Weather for the plains: wind, darkening, lightning flashes with delayed
## thunder and rain that starts once the storm has built up. Reads
## GameState.storm_progress and writes the psy_wind / psy_storm /
## psy_lightning global shader uniforms.
##
## Milestone 4 soundscape: thunder is positioned far off in the direction of
## the strike, and a low, distant roll is heard even before the storm arrives;
## gusts rise and fall around you from changing directions, and the grass hisses
## with the wind. With "limit flashes" (default) lightning swells over 0.25 s
## and never flickers.

## Storm front direction (lightning originates from this side).
@export var storm_direction: Vector3 = Vector3(-1.0, 0.0, 0.25)
@export var rain_threshold: float = 0.4

var env: Environment
var sun: DirectionalLight3D
var lightning_light: DirectionalLight3D
var sky_material: ShaderMaterial
var player: Node3D

var storm: float = 0.0
var flash: float = 0.0
var _time: float = 0.0
var _next_strike: float = 6.0
var _rng := RandomNumberGenerator.new()
var _rain: GPUParticles3D
var _wind_audio: AudioStreamPlayer
var _rain_audio: AudioStreamPlayer
var _thunder_audio: AudioStreamPlayer3D
var _far_thunder: AudioStreamPlayer3D
var _gust: AudioStreamPlayer3D
var _grass: AudioStreamPlayer
var _next_gust: float = 3.0
var _next_far: float = 9.0
## Last lightning attack time in seconds (tests check the flash-safe swell).
var last_attack: float = 0.0


func setup(p_env: Environment, p_sun: DirectionalLight3D, p_lightning: DirectionalLight3D, p_sky: ShaderMaterial) -> void:
	env = p_env
	sun = p_sun
	lightning_light = p_lightning
	sky_material = p_sky


func _ready() -> void:
	_rng.randomize()
	_wind_audio = _audio(&"wind", -14.0, true)
	_rain_audio = _audio(&"rain", -60.0, true)
	_thunder_audio = _audio_3d(&"thunder", 0.0)
	_far_thunder = _audio_3d(&"thunder_far", -4.0)
	_gust = _audio_3d(&"wind_gust", -10.0)
	_gust.unit_size = 25.0
	_grass = _audio(&"grass_rustle", -40.0, true)
	_rain = _make_rain()
	add_child(_rain)


func _audio(id: StringName, db: float, autoplay: bool) -> AudioStreamPlayer:
	var a := AudioStreamPlayer.new()
	a.stream = ProcAudio.get_stream(id)
	a.volume_db = db
	a.autoplay = autoplay
	add_child(a)
	return a


func _audio_3d(id: StringName, db: float) -> AudioStreamPlayer3D:
	var a := AudioStreamPlayer3D.new()
	a.stream = ProcAudio.get_stream(id)
	a.volume_db = db
	a.unit_size = 400.0
	a.max_distance = 2000.0
	a.attenuation_model = AudioStreamPlayer3D.ATTENUATION_LOGARITHMIC
	a.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	add_child(a)
	return a


## A point `dist` metres from the player toward `dir` (horizontal), raised a little.
func _around_player(dir: Vector3, dist: float) -> Vector3:
	var base := player.global_position if player else Vector3.ZERO
	var flat := Vector3(dir.x, 0.0, dir.z).normalized()
	return base + flat * dist + Vector3(0, dist * 0.08, 0)


func _exit_tree() -> void:
	ShaderGlobals.publish(&"psy_lightning", 0.0)


func _process(delta: float) -> void:
	_time += delta
	storm = move_toward(storm, GameState.storm_progress, delta * 0.08)
	var wind := 0.35 + storm * 1.0 + 0.15 * sin(_time * 0.31) + 0.1 * sin(_time * 1.7)
	ShaderGlobals.publish(&"psy_wind", wind)
	ShaderGlobals.publish(&"psy_storm", storm)

	_next_strike -= delta
	if _next_strike <= 0.0:
		_strike()
		_next_strike = lerpf(14.0, 3.0, storm) * _rng.randf_range(0.6, 1.4)
	flash = maxf(0.0, flash - delta * (2.0 if PerceptionSettings.limit_flashes() else 5.0))
	ShaderGlobals.publish(&"psy_lightning", flash)

	if env:
		env.fog_density = lerpf(0.0055, 0.011, storm)
		env.fog_light_color = Color(0.27, 0.29, 0.29).lerp(Color(0.15, 0.16, 0.17), storm) + Color(0.4, 0.42, 0.5) * flash * 0.6
		env.ambient_light_energy = lerpf(0.7, 0.4, storm) + flash * 1.5
	if sun:
		sun.light_energy = lerpf(0.5, 0.18, storm)
	if lightning_light:
		lightning_light.light_energy = flash * lerpf(1.5, 5.0, storm)

	if player and _rain:
		_rain.global_position = player.global_position + Vector3(0, 14.0, 0)
		var rain_amount := clampf((storm - rain_threshold) / (1.0 - rain_threshold), 0.0, 1.0)
		_rain.emitting = rain_amount > 0.01
		_rain.amount_ratio = rain_amount
		_rain_audio.volume_db = lerpf(-60.0, -8.0, sqrt(rain_amount))
	_wind_audio.volume_db = lerpf(-16.0, -4.0, clampf(wind / 1.5, 0.0, 1.0))
	_grass.volume_db = lerpf(-30.0, -14.0, clampf(wind / 1.4, 0.0, 1.0))
	_grass.pitch_scale = 0.9 + 0.15 * clampf(wind, 0.0, 1.5)
	_update_ambient_layers(delta, wind)


## Gusts from changing directions and a distant roll of thunder, even early on.
func _update_ambient_layers(delta: float, wind: float) -> void:
	if player == null:
		return
	_next_gust -= delta
	if _next_gust <= 0.0:
		_next_gust = lerpf(9.0, 3.5, storm) * _rng.randf_range(0.6, 1.4)
		var a := _rng.randf() * TAU
		_gust.global_position = _around_player(Vector3(cos(a), 0, sin(a)), 14.0)
		_gust.volume_db = lerpf(-14.0, -3.0, clampf(wind / 1.5, 0.0, 1.0))
		_gust.pitch_scale = _rng.randf_range(0.85, 1.15)
		_gust.play()
	_next_far -= delta
	if _next_far <= 0.0:
		_next_far = lerpf(16.0, 30.0, storm) * _rng.randf_range(0.7, 1.3)
		var base := atan2(storm_direction.z, storm_direction.x) + _rng.randf_range(-1.0, 1.0)
		_far_thunder.global_position = _around_player(Vector3(cos(base), 0, sin(base)), 900.0)
		_far_thunder.volume_db = lerpf(-2.0, -10.0, storm)
		_far_thunder.pitch_scale = _rng.randf_range(0.7, 0.95)
		_far_thunder.play()


func _strike() -> void:
	var base := atan2(storm_direction.z, storm_direction.x)
	var a := base + _rng.randf_range(-0.7, 0.7)
	var elev := _rng.randf_range(0.12, 0.45)
	var dir := Vector3(cos(a) * cos(elev), sin(elev), sin(a) * cos(elev)).normalized()
	if sky_material:
		sky_material.set_shader_parameter(&"flash_dir", dir)
	if lightning_light:
		lightning_light.basis = Basis.looking_at(-dir, Vector3.UP)
	var tw := create_tween()
	var strength := lerpf(0.35, 1.0, storm) * _rng.randf_range(0.7, 1.0)
	if PerceptionSettings.limit_flashes():
		# One soft swell, capped, never faster than ~3 Hz.
		last_attack = 0.3
		strength *= 0.55
		tw.tween_property(self, "flash", strength, last_attack).set_trans(Tween.TRANS_SINE)
	else:
		# double/triple flicker
		last_attack = 0.03
		tw.tween_property(self, "flash", strength, 0.03)
		tw.tween_property(self, "flash", strength * 0.2, 0.08)
		tw.tween_property(self, "flash", strength * 0.9, 0.04)
		if _rng.randf() < 0.5:
			tw.tween_property(self, "flash", 0.1, 0.1)
			tw.tween_property(self, "flash", strength * 0.6, 0.03)
	var delay := lerpf(5.0, 0.6, storm) + _rng.randf_range(0.0, 1.5)
	var volume := lerpf(-12.0, 4.0, storm)
	# Thunder rolls in from where the lightning was, further away the earlier it is.
	var where := _around_player(dir, lerpf(1600.0, 250.0, storm))
	get_tree().create_timer(delay).timeout.connect(func() -> void:
		if is_inside_tree():
			_thunder_audio.global_position = where
			_thunder_audio.volume_db = volume
			_thunder_audio.pitch_scale = _rng.randf_range(0.8, 1.1)
			_thunder_audio.play())


func _make_rain() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "Rain"
	p.amount = 5000
	p.lifetime = 1.1
	p.local_coords = false
	p.emitting = false
	p.visibility_aabb = AABB(Vector3(-30, -30, -30), Vector3(60, 45, 60))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(28, 1, 28)
	pm.direction = Vector3(0.25, -1, 0.05)
	pm.spread = 4.0
	pm.initial_velocity_min = 18.0
	pm.initial_velocity_max = 22.0
	pm.gravity = Vector3(0, -9.8, 0)
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.012, 0.4)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.6, 0.65, 0.72, 0.28)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	quad.material = mat
	p.draw_pass_1 = quad
	return p
