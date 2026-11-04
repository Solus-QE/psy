class_name PerceptionProfile
extends Resource
## Designer tunables for how the room's perception effects escalate.
## Edit res://config/perception_profile.tres.
##
## Each effect family fades in over its own range of the smoothed perception
## intensity (0..1), so after the watch is wound the room changes in layers
## instead of all at once: breathing first, then colour, then aberration,
## patterns, perceived size, trails and finally spatial perception.
## The resulting weights are published as psy_fx_<family> global uniforms.

const FAMILIES := ["breathe", "color", "chroma", "pattern", "scale", "trails", "space", "city"]

## family -> Vector2(onset, full) on perception intensity.
@export var ranges: Dictionary = {
	"breathe": Vector2(0.02, 0.25),
	"color": Vector2(0.08, 0.4),
	"chroma": Vector2(0.12, 0.5),
	"pattern": Vector2(0.15, 0.55),
	"scale": Vector2(0.22, 0.6),
	"trails": Vector2(0.3, 0.7),
	"space": Vector2(0.35, 0.75),
	"city": Vector2(0.0, 0.4),
}
## Weight each family reaches in the ending (the ending drives intensity to 1).
@export_range(0.0, 2.0) var ending_boost: float = 1.0

@export_group("Event pulses")
## psy_event added by a world-shifting blink (the room inhales when you arrive).
@export var pulse_blink: float = 0.55
## Irregular clock ticks after the watch (temporal hitches).
@export var pulse_clock: float = 0.12
## Every ring of the telephone.
@export var pulse_phone: float = 0.3
## Interacting with something.
@export var pulse_interact: float = 0.25
## A memory folding shut back into the room.
@export var pulse_collapse: float = 0.9
## Per-second decay of the event pulse.
@export var pulse_decay: float = 0.6
## Seconds the interacted object stays "perceived larger" (psy_focus).
@export var focus_seconds: float = 6.0


func weight(family: String, intensity: float) -> float:
	var r: Vector2 = ranges.get(family, Vector2(0.0, 1.0))
	return smoothstep(r.x, maxf(r.y, r.x + 0.001), intensity)
