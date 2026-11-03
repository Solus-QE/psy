class_name SwayBehavior
extends MemoryBehavior
## Swings the object's pivot (swing seat, chandelier, tree crown) or, if it
## has none, rocks the whole object slightly.


func _tick(obj: MemoryObject, _delta: float, _world: MemoryWorld) -> void:
	if obj.pivot:
		var amp := 0.32 if obj.kind == "swing" else (0.06 if obj.kind.begins_with("tree") else 0.12)
		obj.pivot.rotation.x = sin(time * 1.9 + phase) * amp
		obj.pivot.rotation.z = sin(time * 0.7 + phase * 2.0) * amp * 0.25
	else:
		obj.rotation.z = sin(time * 1.3 + phase) * 0.04
