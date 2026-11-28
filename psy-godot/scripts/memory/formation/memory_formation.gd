class_name MemoryFormation
extends RefCounted
## A description becomes a memory, with the Voice Council (Milestone 7):
##
##   1. the voices are asked to add to it (VoiceSystem.start_council), at once
##   2. meanwhile the description is generated: the LLM proxy if it answers,
##      else the offline heuristic (Milestone 2, unchanged)
##   3. the council is given time to finish: until COUNCIL_MAX seconds after it
##      started, and never less than COUNCIL_GRACE after the generator returned
##      (a slow LLM build usually outlasts the council anyway)
##   4. MemorySystem.load_spec(raw, origin + {council}) validates, merges the
##      voices' additions (CouncilMerger) and builds it
##
## Shared by the telephone hand-off and the Lucid Memory studio. With the
## voices off (or no VoiceSystem) it is exactly the Milestone 2 pipeline.

const COUNCIL_GRACE := 10.0
const COUNCIL_MAX := 30.0

## Coroutine. -> {ok, source, title, world_id, errors, description, council: {done, contributions, struck}}
## `on_status` (optional) gets short progress texts.
static func form(host: Node, memory_system: MemorySystem, text: String, origin: Dictionary = {},
		prefer_llm: bool = true, voice_system: VoiceSystem = null, on_status: Callable = Callable(),
		llm_timeout: float = 0.0) -> Dictionary:
	if memory_system == null or host == null or not host.is_inside_tree():
		return {"ok": false, "error": "no memory system", "errors": PackedStringArray(), "description": text}
	var council_id := ""
	var started := Time.get_ticks_msec() / 1000.0
	if voice_system != null and bool(origin.get("council_enabled", true)):
		council_id = voice_system.start_council(text)
	var gens: Array[MemoryGenerator] = []
	if prefer_llm and (llm_timeout > 0.0 or await proxy_alive(host)):
		# A first memory has one HTTP deadline; telephone memories use a smaller scene request.
		var llm := LlmMemoryGenerator.new()
		if llm_timeout > 0.0:
			llm.timeout_seconds = llm_timeout
		llm.compact = bool(origin.get("opening", false)) or origin.get("medium") == "telephone"
		gens.append(llm)
	gens.append(HeuristicMemoryGenerator.new())
	var errors := PackedStringArray()
	var council := {"done": true, "contributions": [], "struck": []}
	var asked_council := false
	for gen in gens:
		if on_status.is_valid():
			on_status.call("Composing the place..." if gen is LlmMemoryGenerator else "Composing it offline...")
		var r: Dictionary = await gen.generate(text, host)
		if not r.ok:
			errors.append("%s: %s" % [gen.name(), r.error])
			continue
		if gen is LlmMemoryGenerator and r.raw is Dictionary:
			if HeuristicMemoryGenerator.missing_place(r.raw, text):
				errors.append("LLM proxy: scene omitted the requested interior.")
				continue
			HeuristicMemoryGenerator.preserve_prompt_details(r.raw, text)
		if council_id != "" and not asked_council:
			asked_council = true
			if on_status.is_valid() and not voice_system.council.is_done(council_id):
				on_status.call("The voices are adding to it...")
			var left := maxf(COUNCIL_GRACE, COUNCIL_MAX - (Time.get_ticks_msec() / 1000.0 - started))
			council = await voice_system.council_result(council_id, left)
		var o := origin.duplicate()
		o.erase("council_enabled")
		o["source"] = str(r.source)
		o["council"] = council
		o["check_room_routes"] = true
		var res := memory_system.load_spec(r.raw, o)
		if res.ok:
			return {"ok": true, "source": r.source, "title": memory_system.current.spec.title() if memory_system.current else "",
				"world_id": String(memory_system.current.world_id) if memory_system.current else "", "errors": errors,
				"description": text, "council": council, "authored": memory_system.current_authored.duplicate()}
		errors.append("%s: %s" % [gen.name(), "; ".join(res.errors.slice(0, 3))])
	return {"ok": false, "error": " | ".join(errors), "errors": errors, "description": text, "council": council}


## GET /health on the memory proxy, 2.5 s. Coroutine.
static func proxy_alive(host: Node) -> bool:
	var url := LlmMemoryGenerator.default_url()
	var health := url.substr(0, url.find("/v1/")) + "/health" if url.find("/v1/") != -1 else url
	var http := HTTPRequest.new()
	http.timeout = 2.5
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	host.add_child(http)
	if http.request(health, ServiceEndpoints.auth_headers()) != OK:
		http.queue_free()
		return false
	var reply: Array = await http.request_completed
	http.queue_free()
	return int(reply[0]) == HTTPRequest.RESULT_SUCCESS and int(reply[1]) == 200
