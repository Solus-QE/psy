class_name MemoryWeatherFollower
extends Node3D
## Keeps outdoor precipitation emitters centred above the player.

var height: float = 14.0


func _process(_delta: float) -> void:
	var world := get_parent().get_parent() as MemoryWorld
	if world and world.player:
		global_position = world.player.global_position + Vector3(0, height, 0)
