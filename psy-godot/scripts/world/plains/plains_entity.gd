class_name PlainsEntity
extends Node3D
## The figure on the horizon — the Switchboard Operator ("The Caller").
## It only ever advances across the prairie while the player's eyes are closed.
## During the ending confrontation it stands before the player and slowly closes
## the final metres unless the switchboard itself was already resolved.

@export var figure_height: float = 3.3

var _eyes: Array[MeshInstance3D] = []
var _eye_mat: StandardMaterial3D
var _jack_mat: StandardMaterial3D
var _head: Node3D
var _hum: AudioStreamPlayer3D
var _buzz: AudioStreamPlayer3D
var _t: float = 0.0
var _creep_target: Node3D


func _ready() -> void:
	_build()


func _build() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/world/entity.gdshader")
	var cable_mat := StandardMaterial3D.new()
	cable_mat.albedo_color = Color(0.06, 0.055, 0.065)
	cable_mat.roughness = 0.72
	cable_mat.metallic = 0.15
	var brass_mat := StandardMaterial3D.new()
	brass_mat.albedo_color = Color(0.58, 0.44, 0.2)
	brass_mat.metallic = 0.85
	brass_mat.roughness = 0.32
	_jack_mat = StandardMaterial3D.new()
	_jack_mat.albedo_color = Color(0.85, 0.55, 0.25)
	_jack_mat.emission_enabled = true
	_jack_mat.emission = Color(0.95, 0.42, 0.18)
	_jack_mat.emission_energy_multiplier = 0.65

	var k := figure_height / 3.3
	for sx: float in [-1.0, 1.0]:
		ProcGeo.cylinder(self, 0.07 * k, 1.7 * k, Vector3(sx * 0.13, 0.85, 0) * k, mat, Vector3(0, 0, sx * 2.0), 8, 0.045 * k)
		ProcGeo.cylinder(self, 0.055 * k, 1.6 * k, Vector3(sx * 0.36, 1.75, 0.02) * k, mat, Vector3(0, 0, sx * 6.0), 8, 0.03 * k)
		# Draping switchboard trunk cables hanging from shoulders to prairie soil.
		ProcGeo.cylinder(self, 0.015 * k, 1.45 * k, Vector3(sx * 0.34, 1.85, -0.06) * k, cable_mat, Vector3(11.0, 0, sx * 9.0), 6, 0.011 * k)
		ProcGeo.cylinder(self, 0.012 * k, 1.25 * k, Vector3(sx * 0.25, 0.65, -0.14) * k, cable_mat, Vector3(-16.0, 0, sx * 5.0), 6, 0.009 * k)
	ProcGeo.cylinder(self, 0.17 * k, 1.05 * k, Vector3(0, 2.15, 0) * k, mat, Vector3.ZERO, 10, 0.25 * k)
	ProcGeo.sphere(self, 0.25 * k, Vector3(0, 2.62, 0) * k, mat, Vector3(1.4, 0.45, 0.8), 10)
	# Brass switchboard harness plate and glowing trunk patch-jack on chest.
	ProcGeo.box(self, Vector3(0.24, 0.28, 0.05) * k, Vector3(0, 2.25, -0.14) * k, cable_mat)
	ProcGeo.cylinder(self, 0.024 * k, 0.05 * k, Vector3(-0.04, 2.28, -0.175) * k, brass_mat, Vector3(90, 0, 0), 8)
	ProcGeo.sphere(self, 0.016 * k, Vector3(-0.04, 2.28, -0.2) * k, _jack_mat, Vector3.ONE, 8)
	ProcGeo.cylinder(self, 0.016 * k, 0.045 * k, Vector3(0.05, 2.21, -0.17) * k, brass_mat, Vector3(90, 0, 0), 8)

	_head = ProcGeo.node(self, "Head", Vector3(0, 2.95, -0.04) * k, Vector3(0, 0, 8))
	ProcGeo.sphere(_head, 0.13 * k, Vector3.ZERO, mat, Vector3(0.85, 1.35, 0.9), 12)
	# Operator brass earpiece + cord dropping to chest jack.
	ProcGeo.cylinder(_head, 0.038 * k, 0.028 * k, Vector3(-0.12, 0.01, -0.01) * k, brass_mat, Vector3(0, 0, 90), 8)
	ProcGeo.cylinder(_head, 0.009 * k, 0.62 * k, Vector3(-0.105, -0.31, -0.05) * k, cable_mat, Vector3(10, 0, -6), 6)

	_eye_mat = StandardMaterial3D.new()
	_eye_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_eye_mat.albedo_color = Color(1.0, 0.85, 0.8)
	_eye_mat.emission_enabled = true
	_eye_mat.emission = Color(1.0, 0.3, 0.2)
	for sx: float in [-1.0, 1.0]:
		_eyes.append(ProcGeo.sphere(_head, 0.012 * k, Vector3(sx * 0.04, 0.03, -0.105) * k, _eye_mat, Vector3.ONE, 6))
	_hum = AudioStreamPlayer3D.new()
	_hum.stream = ProcAudio.get_stream(&"drone")
	_hum.position = Vector3(0, 2.0, 0)
	_hum.unit_size = 6.0
	_hum.max_distance = 200.0
	_hum.volume_db = -10.0
	_hum.pitch_scale = 0.5
	_hum.autoplay = true
	add_child(_hum)

	_buzz = AudioStreamPlayer3D.new()
	_buzz.stream = ProcAudio.get_stream(&"tick")
	_buzz.position = Vector3(0, 2.25, -0.15)
	_buzz.unit_size = 4.0
	_buzz.max_distance = 120.0
	_buzz.volume_db = -18.0
	_buzz.pitch_scale = 0.42
	_buzz.autoplay = true
	add_child(_buzz)


## Place the entity `distance` metres from the player, inside the forward cone.
func place_relative(player_pos: Vector3, forward: Vector3, distance: float,
		terrain: PlainsTerrain, seed_value: int, cone: float = 0.5) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value * 7919 + 13
	var dir := forward.rotated(Vector3.UP, rng.randf_range(-cone, cone))
	var pos := player_pos + dir * distance
	pos.y = terrain.get_height(pos.x, pos.z) - 0.05
	global_position = pos
	_face(player_pos)
	_update_presence(distance)


func begin_creep(target: Node3D) -> void:
	_creep_target = target


func _face(p: Vector3) -> void:
	var flat := Vector3(p.x, global_position.y, p.z)
	if flat.distance_to(global_position) > 0.05:
		look_at(flat, Vector3.UP)


func _update_presence(distance: float) -> void:
	var near := clampf(1.0 - distance / 150.0, 0.0, 1.0)
	_eye_mat.emission_energy_multiplier = lerpf(0.5, 6.0, near * near)
	if _jack_mat:
		_jack_mat.emission_energy_multiplier = lerpf(0.5, 3.6, near * near)
	_hum.pitch_scale = lerpf(0.45, 0.8, near)
	if _buzz:
		_buzz.pitch_scale = lerpf(0.36, 0.78, near)
		_buzz.volume_db = lerpf(-22.0, -9.0, near)


func _process(delta: float) -> void:
	_t += delta
	if _jack_mat and not GameState.ending_outcome in [&"switchboard_broken", &"escaped"]:
		_jack_mat.emission_energy_multiplier = maxf(0.3, _jack_mat.emission_energy_multiplier + sin(_t * 7.5) * 0.015)
	if _head:
		_head.rotation.z = deg_to_rad(8.0) + sin(_t * 0.7) * 0.03 + (sin(_t * 23.0) * 0.08 if GameState.is_ending() else 0.0)
	if _creep_target and GameState.is_ending():
		if GameState.ending_outcome in [&"switchboard_broken", &"escaped"]:
			_eye_mat.emission_energy_multiplier = maxf(0.05, _eye_mat.emission_energy_multiplier - delta * 2.0)
			if _jack_mat:
				_jack_mat.emission_energy_multiplier = maxf(0.0, _jack_mat.emission_energy_multiplier - delta * 2.5)
			return
		var tp := _creep_target.global_position
		var flat := Vector3(tp.x, global_position.y, tp.z)
		var d := global_position.distance_to(flat)
		if d > 1.6:
			var creep_speed := 0.42 if d < 12.0 else 0.25
			global_position = global_position.move_toward(flat, delta * creep_speed)
		_face(tp)
		_update_presence(d)
		if GameState.ending_outcome == &"" and (d <= 2.1 or GameState.time_in_ending >= 4.2):
			GameState.resolve_ending(&"caught")
