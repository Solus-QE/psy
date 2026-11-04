class_name CameraShake
extends Node
## Noise-driven camera shake/roll for the ending (and a hint of unease before).
## Scaled by the player's motion comfort setting.

@export var ending_offset: float = 0.018
@export var ending_roll: float = 0.04
@export var altered_roll: float = 0.012

var _noise := FastNoiseLite.new()
var _t: float = 0.0


func _ready() -> void:
	add_to_group(PerceptionDirector.GROUP)
	_noise.frequency = 0.8


func update_effect(d: PerceptionDirector, delta: float) -> void:
	var motion := PerceptionSettings.motion_scale()
	_t += delta * (8.0 + d.ending * 20.0)
	var o := d.ending * ending_offset * motion
	var roll := sin(d.breath_phase * 0.5) * d.intensity * altered_roll + _noise.get_noise_1d(_t + 300.0) * d.ending * ending_roll
	roll += sin(d.breath_phase * 2.0) * d.event * 0.006
	d.add_shake(Vector3(_noise.get_noise_1d(_t) * o, _noise.get_noise_1d(_t + 100.0) * o, roll * motion))
