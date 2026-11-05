class_name VictorianRoom
extends GameWorld
## The bedroom world: environment, ambience (breathing, drone, whispers) and
## narration hooks. Geometry lives in the ProcProp children of the scene.
##
## While the room is in the tree it publishes psy_room_active = 1, which turns
## on the room's world-space warp field in every room shader
## (psy_room.gdshaderinc). Props reused inside memories therefore never warp
## around the bedroom's centre.

## Your own breath: close, not positional, always faintly there.
var _breath: AudioStreamPlayer
var _drone: AudioStreamPlayer
## Someone else's: positioned, moving between hiding places (after the watch).
var _other_breath: BreathWanderer
var whispers: WhisperField
## Traces of earlier playthroughs (Milestone 5): rare, rolled per playthrough.
var contamination: RoomContamination


func _ready() -> void:
	add_environment(_make_environment())
	_breath = _make_player(&"breath", -30.0)
	_drone = _make_player(&"drone", -60.0)
	_other_breath = BreathWanderer.new()
	_other_breath.name = "OtherBreath"
	add_child(_other_breath)
	whispers = WhisperField.new()
	whispers.name = "Whispers"
	add_child(whispers)
	contamination = RoomContamination.new()
	add_child(contamination)


func _enter_tree() -> void:
	ShaderGlobals.publish(&"psy_room_active", 1.0)


func _exit_tree() -> void:
	ShaderGlobals.publish(&"psy_room_active", 0.0)


func on_enter(p: Player) -> void:
	super.on_enter(p)
	_other_breath.listener = p
	whispers.listener = p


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
	# Your own breathing is always faintly present; it grows once perception
	# shifts, but the other breath (positioned) is what carries the room now.
	var target_breath := -30.0
	var target_drone := -60.0
	if GameState.watch_active:
		target_breath = lerpf(-22.0, -14.0, GameState.perception_target)
		target_drone = lerpf(-26.0, -14.0, GameState.perception_target)
	_breath.volume_db = move_toward(_breath.volume_db, target_breath, delta * 4.0)
	_drone.volume_db = move_toward(_drone.volume_db, target_drone, delta * 6.0)
	_drone.pitch_scale = 1.0 - 0.04 * sin(Time.get_ticks_msec() / 1000.0 * 0.21) * GameState.perception_target
	var d := PerceptionDirector.current
	whispers.density = smoothstep(0.18, 0.7, d.intensity) if (d and GameState.watch_active) else 0.0
