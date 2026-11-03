class_name MemoryInstability
extends Node
## Tracks how unstable the current memory is and drives every instability
## effect. Lives under its MemoryWorld, so it only ticks while that world is
## in the tree: the decay pauses in the plains, in the room and while the game
## is paused, and resumes exactly where it left off.
##
## To add an effect: subclass MemoryInstabilityEffect and add_effect() it
## (MemoryWorldBuilder adds the default set).

signal level_changed(level: float)
signal collapse_requested

const DEFAULT_PROFILE := "res://config/memory_instability_default.tres"
const GLOBAL_UNIFORM := &"psy_memory_instability"

var profile: MemoryInstabilityProfile
## Multiplier on elapsed time (spec instability.rate).
var rate: float = 1.0
var collapse_enabled: bool = true
var time_inside: float = 0.0
var level: float = 0.0
var world: MemoryWorld
var _at_max_for: float = 0.0
var _collapse_sent: bool = false


func setup(p_world: MemoryWorld, spec_block: Dictionary, p_profile: MemoryInstabilityProfile = null) -> void:
	world = p_world
	if p_profile == null:
		p_profile = load(DEFAULT_PROFILE) as MemoryInstabilityProfile
	profile = p_profile.duplicate() if p_profile else MemoryInstabilityProfile.new()
	rate = float(spec_block.get("rate", 1.0))
	profile.max_level = minf(profile.max_level, float(spec_block.get("max_level", 1.0)))
	collapse_enabled = profile.collapse_enabled and bool(spec_block.get("collapse", true))


func add_effect(effect: MemoryInstabilityEffect) -> void:
	effect.weight = profile.weight(effect.effect_id()) if profile else 1.0
	add_child(effect)
	effect.setup(world)


func effects() -> Array[MemoryInstabilityEffect]:
	var out: Array[MemoryInstabilityEffect] = []
	for c in get_children():
		if c is MemoryInstabilityEffect:
			out.append(c)
	return out


func _process(delta: float) -> void:
	advance(delta)


## Advance the decay by `delta` real seconds (scaled by rate).
func advance(delta: float) -> void:
	time_inside += delta * rate
	var previous := level
	level = profile.level_at(time_inside)
	if not is_equal_approx(previous, level):
		level_changed.emit(level)
	for e in effects():
		e.apply(level, delta)
	if collapse_enabled and not _collapse_sent and level >= profile.max_level - 0.0005:
		_at_max_for += delta
		if _at_max_for >= profile.collapse_hold_seconds:
			_collapse_sent = true
			collapse_requested.emit()


## Development/testing: jump straight to a level (0..max_level).
func set_level(target: float) -> void:
	time_inside = profile.time_for(target)
	_at_max_for = 0.0
	advance(0.0)


func is_collapsing() -> bool:
	return _collapse_sent


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(GLOBAL_UNIFORM, 0.0)
	for e in effects():
		e.suspend()
