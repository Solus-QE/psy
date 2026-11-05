class_name NarrativeStage
extends Resource
## One stage of cross-playthrough progression (config/narrative_progression.tres).
## The stage is chosen once per playthrough from the accumulated history
## (NarrativeProgression.score) and controls how strongly the past leaks into
## the present: fragments of earlier memories inside new ones, traces in the
## Victorian room, and how often the voices let what they remember show.
##
## Nothing here changes blinking, the entity or memory deterioration.

@export var id: String = ""
@export var display_name: String = ""
## Minimum progression score (NarrativeProgression.score) for this stage.
@export var min_score: float = 0.0

@export_group("Memories")
## Chance that a newly formed memory carries fragments of earlier ones.
@export_range(0.0, 1.0) var memory_fragment_chance: float = 0.0
## Most object fragments injected into one new memory.
@export_range(0, 8) var max_object_fragments: int = 0
## Instances per injected object (1..n).
@export_range(1, 4) var max_fragment_count: int = 1
## Borrow window glass / column material from an earlier memory.
@export var architecture_fragments: bool = false
## Borrow an earlier memory's ambient sound when the new one is silent.
@export var sound_fragment: bool = false
## Borrow an earlier memory's weather when the new one has none.
@export var weather_fragment: bool = false
## Chance that an injected object names the memory it came from when inspected
## after the watch is wound (otherwise the line only says it is familiar).
@export_range(0.0, 1.0) var name_source_chance: float = 0.0

@export_group("Room")
## Chance per playthrough that the Victorian room shows any trace at all.
@export_range(0.0, 1.0) var room_trace_chance: float = 0.0
@export_range(0, 4) var max_room_traces: int = 0
## Trace types allowed at this stage: object, painting, sound, text.
@export var room_trace_types: PackedStringArray = PackedStringArray()

@export_group("Voices")
## Recollections offered to each voice per session.
@export_range(0, 6) var voice_recall_items: int = 0
## Chance per spoken turn that a voice is shown its recollections.
@export_range(0.0, 1.0) var voice_reference_chance: float = 0.0
## Voices may notice repeated behaviour (always lets the phone ring...).
@export var patterns_enabled: bool = false


static func make(p_id: String, p_name: String, p_min: float, values: Dictionary = {}) -> NarrativeStage:
	var s := NarrativeStage.new()
	s.id = p_id
	s.display_name = p_name
	s.min_score = p_min
	for k: String in values:
		s.set(k, values[k])
	return s


func to_dict() -> Dictionary:
	var out := {}
	for info: Dictionary in get_property_list():
		if int(info.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			var v: Variant = get(info.name)
			out[info.name] = Array(v) if v is PackedStringArray else v
	return out
