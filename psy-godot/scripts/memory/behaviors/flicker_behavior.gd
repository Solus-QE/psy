class_name FlickerBehavior
extends MemoryBehavior
## Light sources gutter; other objects briefly blink out of existence.

var _off_until: float = 0.0
var _next: float = 0.0


func _tick(obj: MemoryObject, _delta: float, world: MemoryWorld) -> void:
	if obj.picked_up:
		return
	if obj.is_light_source():
		for l in obj.lights:
			if l is FlickerLight:
				(l as FlickerLight).flicker_amount = 0.6
		return
	if _next == 0.0:
		_next = time + 2.0 + fmod(phase * 13.0, 5.0)
	if time >= _next:
		_off_until = time + 0.08 + 0.2 * world.instability_level()
		_next = time + randf_range(2.0, 7.0) * (1.0 - 0.6 * world.instability_level())
	obj.visible = time >= _off_until
