class_name PhoneMemoryHandoff
extends Node
## What the player described on the phone becomes a memory: the transcript
## goes through the existing Milestone 2 pipeline unchanged:
##   MemoryGenerator (LLM proxy if it answers, else the offline heuristic)
##   -> MemorySystem.load_spec (validation, build, painting armed).
## If the player is inside a memory, the hand-off waits until they leave.

signal started(description: String)
signal completed(ok: bool, info: Dictionary)

@export var memory_system: MemorySystem
## Tests can force the offline generator.
var prefer_llm: bool = true
var busy: bool = false
var last_result: Dictionary = {}
var _queued: String = ""
var _queued_origin: Dictionary = {}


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
	var gens: Array[MemoryGenerator] = []
	if prefer_llm and await _proxy_alive():
		gens.append(LlmMemoryGenerator.new())
	gens.append(HeuristicMemoryGenerator.new())
	var errors := PackedStringArray()
	for gen in gens:
		var r: Dictionary = await gen.generate(text, self)
		if not r.ok:
			errors.append("%s: %s" % [gen.name(), r.error])
			continue
		var o := origin.duplicate()
		o["source"] = str(r.source)
		var res := memory_system.load_spec(r.raw, o)
		if res.ok:
			return {"ok": true, "source": r.source, "title": memory_system.current.spec.title() if memory_system.current else "",
				"world_id": String(memory_system.current.world_id) if memory_system.current else "", "errors": errors,
				"description": text}
		errors.append("%s: %s" % [gen.name(), "; ".join(res.errors.slice(0, 3))])
	return {"ok": false, "error": " | ".join(errors), "errors": errors, "description": text}


func _proxy_alive() -> bool:
	var url := LlmMemoryGenerator.default_url()
	var health := url.substr(0, url.find("/v1/")) + "/health" if url.find("/v1/") != -1 else url
	var http := HTTPRequest.new()
	http.timeout = 2.5
	add_child(http)
	if http.request(health, ServiceEndpoints.auth_headers()) != OK:
		http.queue_free()
		return false
	var reply: Array = await http.request_completed
	http.queue_free()
	return reply[0] == HTTPRequest.RESULT_SUCCESS and reply[1] == 200
