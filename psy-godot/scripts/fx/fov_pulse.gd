class_name FovPulse
extends Node
## Field of view breathes with the shared rhythm; widens violently in the ending.

@export var pulse_degrees: float = 5.0
@export var ending_pulse_degrees: float = 14.0
@export var ending_widen_degrees: float = 12.0


func _ready() -> void:
	add_to_group(PerceptionDirector.GROUP)


func update_effect(d: PerceptionDirector, _delta: float) -> void:
	var amp := d.intensity * pulse_degrees + d.ending * ending_pulse_degrees
	d.add_fov(d.breath() * amp + d.ending * ending_widen_degrees)
