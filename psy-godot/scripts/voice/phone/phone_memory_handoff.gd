class_name PhoneMemoryHandoff
extends Node
## What the player described on the phone becomes a memory (MemoryFormation):
##   the voices add to it (the Voice Council, Milestone 7) while
##   MemoryGenerator (LLM proxy if it answers, else the offline heuristic)
##   composes it -> MemorySystem.load_spec (validation, build, painting armed).
## If the player is inside a memory, the hand-off waits until they leave.

signal started(description: String)
signal completed(ok: bool, info: Dictionary)

@export var memory_system: MemorySystem
## Tests can force the offline generator.
var prefer_llm: bool = true
## The voices add to the memory (Milestone 7). Off: the Milestone 2 pipeline exactly.
var council_enabled: bool = true
## Found as ../VoiceAgents when not set.
var voice_system: VoiceSystem
var busy: bool = false
var last_result: Dictionary = {}
var _queued: String = ""
var _queued_origin: Dictionary = {}

const OPENING_BUILD_TIMEOUT := 4.0
const SPOKEN_OPENING_BUILD_TIMEOUT := 25.0


## `origin` is passed to MemorySystem.load_spec for the narrative history
## ({ref: call id, description_record: record id, medium}).
func submit(description: String, origin: Dictionary = {}) -> void:
	var text := description.strip_edges()
	if text == "":
		completed.emit(false, {"error": "empty description"})
		return
	if busy or (memory_system and memory_system.is_inside()):
		_queued = text
		_queued_origin = origin
		return
	busy = true
	started.emit(text)
	var info := await _generate_and_load(text, origin)
	if bool(origin.get("opening", false)):
		info["opening"] = true
	busy = false
	last_result = info
	completed.emit(bool(info.ok), info)


func _process(_delta: float) -> void:
	if _queued != "" and not busy and memory_system and not memory_system.is_inside():
		var t := _queued
		var o := _queued_origin
		_queued = ""
		_queued_origin = {}
		submit(t, o)


func _generate_and_load(text: String, origin: Dictionary = {}) -> Dictionary:
	if memory_system == null:
		return {"ok": false, "error": "no memory system"}
	if voice_system == null:
		voice_system = get_node_or_null("../VoiceAgents") as VoiceSystem
	if bool(origin.get("opening", false)):
		var opening_origin := origin.duplicate()
		opening_origin["opening_description"] = text
		var deadline := SPOKEN_OPENING_BUILD_TIMEOUT if origin.get("medium") == "telephone" else OPENING_BUILD_TIMEOUT
		return await MemoryFormation.form(self, memory_system, text, opening_origin, prefer_llm, null,
			Callable(), deadline)
	return await MemoryFormation.form(self, memory_system, text, origin, prefer_llm,
		voice_system if council_enabled else null)
