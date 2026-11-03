class_name PerceptionDirector
extends Node
## The single bridge from gameplay state to perception rendering.
##
## Reads GameState, smooths it into render values, publishes them as global
## shader uniforms (psy_*) and lets every node in the "perception_effect"
## group contribute. To add a new effect, create a node with
##     func update_effect(director: PerceptionDirector, delta: float) -> void
## and add it to the "perception_effect" group (PostEffect does this for you).
## Effects can read intensity/onset/ending/breath_phase/entity and push
## camera modifiers with add_fov() / add_shake().

const GROUP := &"perception_effect"
## Shared breathing period (seconds). Audio loops and shaders follow it.
const BREATH_PERIOD := 5.0

@export var player: Player

var intensity: float = 0.0
var onset: float = 0.0
var ending: float = 0.0
var entity: float = 0.0
var breath_phase: float = 0.0

var _fov: float = 0.0
var _shake: Vector3 = Vector3.ZERO


func _ready() -> void:
	GameState.state_reset.connect(reset)
	reset()


func reset() -> void:
	intensity = 0.0
	onset = 0.0
	ending = 0.0
	entity = 0.0
	_publish()


func add_fov(degrees: float) -> void:
	_fov += degrees


func add_shake(offset: Vector3) -> void:
	_shake += offset


func breath() -> float:
	return sin(breath_phase)


func _process(delta: float) -> void:
	var rate := 0.5 if GameState.is_ending() else 0.08
	intensity = move_toward(intensity, GameState.perception_target, delta * rate)
	onset = move_toward(onset, 1.0 if GameState.watch_active else 0.0, delta / 6.0)
	ending = move_toward(ending, 1.0 if GameState.is_ending() else 0.0, delta / 3.5)
	var proximity := GameState.entity_proximity() if GameState.world_shift_count > 0 else 0.0
	entity = lerpf(entity, proximity, 1.0 - exp(-delta * 2.0))
	breath_phase = fmod(breath_phase + TAU / BREATH_PERIOD * (1.0 + ending * 1.3) * delta, TAU * 1000.0)
	_publish()

	_fov = 0.0
	_shake = Vector3.ZERO
	for e in get_tree().get_nodes_in_group(GROUP):
		if e.has_method(&"update_effect"):
			e.update_effect(self, delta)
	if player:
		player.fov_offset = _fov
		player.shake_offset = _shake


func _publish() -> void:
	RenderingServer.global_shader_parameter_set(&"psy_intensity", intensity)
	RenderingServer.global_shader_parameter_set(&"psy_onset", onset)
	RenderingServer.global_shader_parameter_set(&"psy_ending", ending)
	RenderingServer.global_shader_parameter_set(&"psy_entity", entity)
	RenderingServer.global_shader_parameter_set(&"psy_breath_phase", breath_phase)
