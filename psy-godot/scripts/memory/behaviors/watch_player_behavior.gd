class_name WatchPlayerBehavior
extends MemoryBehavior
## Turns to face the player, but only while the player is not looking at it.
## Once the memory is unstable, unseen watchers also creep a little closer.

const TURN_SPEED := 2.2
const CREEP_MAX := 1.6
const CREEP_MIN_DISTANCE := 3.0


func _tick(obj: MemoryObject, delta: float, world: MemoryWorld) -> void:
	var player := world.player
	if player == null:
		return
	var cam := player.get_viewport().get_camera_3d()
	var seen := cam != null and cam.is_position_in_frustum(obj.focus_point())
	if seen:
		return
	var to_player := player.global_position - obj.global_position
	to_player.y = 0.0
	if to_player.length() < 0.05:
		return
	var target_yaw := atan2(-to_player.x, -to_player.z)
	var current := obj.base_yaw + obj.yaw_offset
	var diff := wrapf(target_yaw - current, -PI, PI)
	obj.yaw_offset += clampf(diff, -TURN_SPEED * delta, TURN_SPEED * delta)
	var level := world.instability_level()
	if level > 0.4 and to_player.length() > CREEP_MIN_DISTANCE:
		var limit := CREEP_MAX * (level - 0.4) / 0.6
		var step := to_player.normalized() * delta * 0.5
		var next := obj.pos_offset + step
		if next.length() <= limit:
			obj.pos_offset = next
