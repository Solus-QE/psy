class_name MemoryInstabilityProfile
extends Resource
## Designer tunables for how a memory decays while the player is inside it.
## The default lives in res://config/memory_instability_default.tres; a spec's
## "instability" block scales it (rate, collapse, max_level).

## Seconds inside the memory before anything starts to slip.
@export var grace_seconds: float = 20.0
## Seconds (after the grace period) to go from stable to fully unstable.
@export var ramp_seconds: float = 150.0
## Shape of the ramp: >1 starts slow and accelerates.
@export var curve_exponent: float = 1.6
## Ceiling of the level (0..1).
@export_range(0.0, 1.0) var max_level: float = 1.0
## Collapse the memory (return to the room) once it has been at max_level for collapse_hold_seconds.
@export var collapse_enabled: bool = true
@export var collapse_hold_seconds: float = 6.0
## Per-effect strength multipliers, keyed by effect id
## (surface, post, lights, fog, drift, audio, room_bleed). Missing keys = 1.
@export var effect_weights: Dictionary = {
	"surface": 1.0, "post": 1.0, "lights": 1.0, "fog": 1.0, "drift": 1.0, "audio": 1.0, "room_bleed": 1.0,
}


func weight(effect_id: String) -> float:
	return float(effect_weights.get(effect_id, 1.0))


## Level (0..max_level) after `t` effective seconds inside the memory.
func level_at(t: float) -> float:
	var x := clampf((t - grace_seconds) / maxf(ramp_seconds, 0.01), 0.0, 1.0)
	return pow(x, maxf(curve_exponent, 0.01)) * max_level


## Effective seconds needed to reach `level` (inverse of level_at).
func time_for(level: float) -> float:
	var x := pow(clampf(level / maxf(max_level, 0.001), 0.0, 1.0), 1.0 / maxf(curve_exponent, 0.01))
	return grace_seconds + x * ramp_seconds
