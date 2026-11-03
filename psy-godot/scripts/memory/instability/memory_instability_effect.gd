class_name MemoryInstabilityEffect
extends Node
## Base class for one visual/audio consequence of memory instability.
## Override effect_id(), setup() and apply(). `weight` comes from the
## instability profile's effect_weights[effect_id()].

var weight: float = 1.0
var world: MemoryWorld


func effect_id() -> String:
	return "effect"


func setup(p_world: MemoryWorld) -> void:
	world = p_world


## `level` is the raw instability (0..1); use strength(level) for the weighted value.
func apply(_level: float, _delta: float) -> void:
	pass


## Called when the memory leaves the tree (player blinked away or collapse).
func suspend() -> void:
	pass


func strength(level: float) -> float:
	return clampf(level * weight, 0.0, 1.0)
