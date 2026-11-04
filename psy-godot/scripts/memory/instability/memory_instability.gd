class_name MemoryInstability
extends Node
## Tracks how unstable the current memory is and drives every instability
## effect. Lives under its MemoryWorld, so it only ticks while that world is
## in the tree: the decay pauses in the plains, in the room and while the game
## is paused, and resumes exactly where it left off.
##
## Milestone 4: the level runs through named stages (Lucid, Fading, Slipping,
## Merging, Unravelling; MemoryInstabilityProfile.stages). Each stage is a
## keyframe of deterioration *channels* (blur, translucency, deform,
## detail_loss, relocate, audio_fragment, persistence, merge, merge_light,
## merge_audio), so effects follow a designed progression rather than
## random noise. Effects read channel(id); the level keeps its old meaning.
##
## To add an effect: subclass MemoryInstabilityEffect and add_effect() it
## (MemoryWorldBuilder adds the default set).

signal level_changed(level: float)
signal stage_changed(index: int, stage: MemoryDecayStage)
signal collapse_requested

const DEFAULT_PROFILE := "res://config/memory_instability_default.tres"
const GLOBAL_UNIFORM := &"psy_memory_instability"
## Every memory-only global uniform; all are 0 whenever no memory is active.
const MEMORY_GLOBALS := [&"psy_memory_instability", &"psy_memory_blur", &"psy_memory_deform",
		&"psy_memory_merge", &"psy_memory_persistence"]

## Channels of the memory the player is in right now (empty elsewhere). For
## systems outside the memory (AfterimageFx, the debug overlay).
static var active_channels: Dictionary = {}

var profile: MemoryInstabilityProfile
## Multiplier on elapsed time (spec instability.rate).
var rate: float = 1.0
var collapse_enabled: bool = true
var time_inside: float = 0.0
var level: float = 0.0
var stage_index: int = 0
var channels: Dictionary = {}
## Dev/test: when >= 0, the merge channels are forced to this value.
var merge_override: float = -1.0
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
	channels = profile.channels_at(0.0)
	stage_index = profile.stage_index_at(0.0)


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


func effect_of(script_type: Variant) -> MemoryInstabilityEffect:
	for e in effects():
		if is_instance_of(e, script_type):
			return e
	return null


func channel(id: String) -> float:
	return float(channels.get(id, 0.0))


func stage() -> MemoryDecayStage:
	var list := profile.stage_list()
	return list[clampi(stage_index, 0, list.size() - 1)]


func stage_id() -> String:
	return stage().id


func stage_name() -> String:
	return stage().display_name


func _process(delta: float) -> void:
	advance(delta * PerceptionSettings.memory_decay_speed())


## Advance the decay by `delta` real seconds (scaled by rate).
func advance(delta: float) -> void:
	time_inside += delta * rate
	var previous := level
	level = profile.level_at(time_inside)
	if not is_equal_approx(previous, level):
		level_changed.emit(level)
	channels = profile.channels_at(level)
	if merge_override >= 0.0:
		for c: String in ["merge", "merge_light", "merge_audio"]:
			channels[c] = maxf(float(channels[c]), merge_override)
	if is_inside_tree():
		active_channels = channels
	var idx := profile.stage_index_at(level)
	if idx != stage_index:
		stage_index = idx
		stage_changed.emit(idx, stage())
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


## Development: jump to the start of stage `index` (plus a little).
func set_stage(index: int) -> void:
	var list := profile.stage_list()
	index = clampi(index, 0, list.size() - 1)
	set_level(minf(list[index].start_level + 0.01, profile.max_level))


func is_collapsing() -> bool:
	return _collapse_sent


func _exit_tree() -> void:
	for g: StringName in MEMORY_GLOBALS:
		ShaderGlobals.publish(g, 0.0)
	ShaderGlobals.publish(&"psy_merge_origin", Vector4.ZERO)
	active_channels = {}
	for e in effects():
		e.suspend()
