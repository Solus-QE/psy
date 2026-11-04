class_name FovPulse
extends Node
## Field of view breathes with the shared rhythm; widens violently in the ending.
## With the "space" family (Milestone 4) the view slowly narrows like a dolly
## zoom while the room's far side recedes (teleopsia in psy_room.gdshaderinc),
## and every event pulse draws the view in for a moment. Scaled by the
## player's motion comfort setting.

@export var pulse_degrees: float = 5.0
@export var ending_pulse_degrees: float = 14.0
@export var ending_widen_degrees: float = 12.0
## Narrowing at full spatial distortion.
@export var dolly_degrees: float = 9.0
@export var event_degrees: float = 4.0


func _ready() -> void:
	add_to_group(PerceptionDirector.GROUP)


func update_effect(d: PerceptionDirector, _delta: float) -> void:
	var motion := PerceptionSettings.motion_scale()
	var amp := (d.intensity * pulse_degrees + d.ending * ending_pulse_degrees) * motion
	var dolly := -d.fx("space") * dolly_degrees * (0.75 + 0.25 * sin(Time.get_ticks_msec() / 1000.0 * 0.11))
	d.add_fov(d.breath() * amp + d.ending * ending_widen_degrees * motion + dolly - d.event * event_degrees * motion)
