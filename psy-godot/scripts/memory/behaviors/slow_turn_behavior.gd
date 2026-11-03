class_name SlowTurnBehavior
extends MemoryBehavior
## Rotates the object slowly around its vertical axis.


func _tick(obj: MemoryObject, delta: float, _world: MemoryWorld) -> void:
	obj.yaw_offset = wrapf(obj.yaw_offset + delta * 0.18, -PI, PI)
