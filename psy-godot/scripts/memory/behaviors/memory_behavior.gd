class_name MemoryBehavior
extends RefCounted
## Base for ambient object behaviours. MemoryWorld ticks every behaviour of
## every object while the memory is active, then calls apply_transform().
## Behaviours only write the object's offsets (pos_offset, yaw_offset) or its
## pivot / lights, never its base transform.

var phase: float = 0.0
var time: float = 0.0


static func create(id: String, rng: RandomNumberGenerator) -> MemoryBehavior:
	var b: MemoryBehavior
	match id:
		"watch_player": b = WatchPlayerBehavior.new()
		"sway": b = SwayBehavior.new()
		"bob": b = BobBehavior.new()
		"flicker": b = FlickerBehavior.new()
		"slow_turn": b = SlowTurnBehavior.new()
		_: return null
	b.phase = rng.randf() * TAU
	return b


func tick(obj: MemoryObject, delta: float, world: MemoryWorld) -> void:
	time += delta
	_tick(obj, delta, world)


func _tick(_obj: MemoryObject, _delta: float, _world: MemoryWorld) -> void:
	pass
