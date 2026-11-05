class_name NarrativeProgression
extends Resource
## Configurable progression across playthroughs (config/narrative_progression.tres).
##
##   score = playthroughs_weight * completed playthroughs
##         + memories_weight     * memories formed
##         + echoes_weight       * echoes the player noticed
##
## The highest stage whose min_score <= score applies. Counters come from
## NarrativeHistory and survive record pruning. Two separate pressures are
## also tracked (NarrativeHistory.pressures): accumulated memories and the
## entity's reach. No ending consumes them yet; both stay available.

const PATH := "res://config/narrative_progression.tres"

@export var stages: Array[NarrativeStage] = []
@export var playthroughs_weight: float = 1.0
@export var memories_weight: float = 0.5
@export var echoes_weight: float = 0.25
## A playthrough shorter than this (seconds) without a memory or the watch
## wound does not count as completed (an accidental launch).
@export var min_playthrough_seconds: float = 20.0


static func load_default() -> NarrativeProgression:
	var p := load(PATH) as NarrativeProgression if ResourceLoader.exists(PATH) else null
	if p == null or p.stages.is_empty():
		p = NarrativeProgression.defaults()
	p.stages.sort_custom(func(a: NarrativeStage, b: NarrativeStage) -> bool: return a.min_score < b.min_score)
	return p


## Built-in copy of the shipped configuration (used when the .tres is missing).
static func defaults() -> NarrativeProgression:
	var p := NarrativeProgression.new()
	p.stages = [
		NarrativeStage.make("first", "First night", 0.0),
		NarrativeStage.make("residue", "Residue", 1.0, {"memory_fragment_chance": 1.0, "max_object_fragments": 1,
			"voice_recall_items": 1, "voice_reference_chance": 0.15}),
		NarrativeStage.make("echo", "Echo", 3.0, {"memory_fragment_chance": 1.0, "max_object_fragments": 2,
			"name_source_chance": 0.25, "room_trace_chance": 0.3, "max_room_traces": 1,
			"room_trace_types": PackedStringArray(["painting", "text", "object"]),
			"voice_recall_items": 2, "voice_reference_chance": 0.25, "patterns_enabled": true}),
		NarrativeStage.make("bleed", "Bleed", 6.0, {"memory_fragment_chance": 1.0, "max_object_fragments": 3,
			"max_fragment_count": 2, "architecture_fragments": true, "sound_fragment": true, "name_source_chance": 0.5,
			"room_trace_chance": 0.5, "max_room_traces": 2,
			"room_trace_types": PackedStringArray(["painting", "text", "object", "sound"]),
			"voice_recall_items": 3, "voice_reference_chance": 0.35, "patterns_enabled": true}),
		NarrativeStage.make("saturation", "Saturation", 10.0, {"memory_fragment_chance": 1.0, "max_object_fragments": 4,
			"max_fragment_count": 2, "architecture_fragments": true, "sound_fragment": true, "weather_fragment": true,
			"name_source_chance": 0.75, "room_trace_chance": 0.75, "max_room_traces": 3,
			"room_trace_types": PackedStringArray(["painting", "text", "object", "sound"]),
			"voice_recall_items": 3, "voice_reference_chance": 0.5, "patterns_enabled": true}),
	]
	return p


func score(counters: Dictionary) -> float:
	return playthroughs_weight * float(counters.get("playthroughs_completed", 0)) \
			+ memories_weight * float(counters.get("memories_formed", 0)) \
			+ echoes_weight * float(counters.get("echoes_noticed", 0))


func index_for(p_score: float) -> int:
	var idx := 0
	for i in stages.size():
		if p_score >= stages[i].min_score:
			idx = i
	return idx


func stage(i: int) -> NarrativeStage:
	if stages.is_empty():
		return NarrativeStage.new()
	return stages[clampi(i, 0, stages.size() - 1)]
