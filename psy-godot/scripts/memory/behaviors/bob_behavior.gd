class_name BobBehavior
extends MemoryBehavior
## Floats the object gently up and down, as if it is not quite resting on anything.


func _tick(obj: MemoryObject, _delta: float, _world: MemoryWorld) -> void:
	obj.pos_offset.y = 0.12 + sin(time * 1.1 + phase) * 0.12
