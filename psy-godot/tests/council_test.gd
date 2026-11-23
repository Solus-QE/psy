extends Node
## Milestone 7: the Voice Council. When a memory forms, each voice adds its own
## reading of it; one may strike another's; the additions are built, marked in
## the voice's colour, remembered, announced, and answer when touched.
##   godot --headless --path . -- --council-test
##   godot --headless --path . -- --council-test --voice-url=http://127.0.0.1:8766   (a running director, --mock)
## Exits 0 on success, 1 on failure.

const DINER := "A rain-lashed diner at 2 AM along an empty highway, a long counter, red booths, a checkerboard floor and a buzzing neon sign."

var _main: Node
var _failures: PackedStringArray = []
var _ms: MemorySystem
var _voices: VoiceSystem
var _handoff: PhoneMemoryHandoff
var _heard: Array[VoiceUtterance] = []
var _narrations: PackedStringArray = []
var _completed: Dictionary = {}
var _with_director: bool = false
var _shots_dir: String = ""


func _ready() -> void:
	_main = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--voice-url="):
			_with_director = true
		if arg.begins_with("--screenshots="):
			_shots_dir = arg.trim_prefix("--screenshots=")
	if DisplayServer.get_name() == "headless":
		_shots_dir = ""
	GameState.narration.connect(func(text: String, _d: float) -> void: _narrations.append(text))
	_run.call_deferred()


func _check(cond: bool, what: String) -> bool:
	print("  %s %s" % ["ok  " if cond else "FAIL", what])
	if not cond:
		_failures.append(what)
	return cond


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _wait_until(cond: Callable, limit: float) -> bool:
	var t := 0.0
	while not cond.call() and t < limit:
		await get_tree().process_frame
		t += get_process_delta_time()
	return cond.call()


func _run() -> void:
	print("[CouncilTest] start (%s)" % ("voice director" if _with_director else "offline voices"))
	_ms = _main.get_node("MemorySystem")
	_voices = _main.get_node("Integrations/VoiceAgents")
	_handoff = _main.get_node("Integrations/PhoneMemoryHandoff")
	_handoff.prefer_llm = false
	_voices.offline.council_pace = 0.05
	_voices.utterance_received.connect(func(u: VoiceUtterance) -> void: _heard.append(u))
	_main.player.look_enabled = false
	await _wait_until(func() -> bool: return GameState.phase != GameState.Phase.AWAKENING, 15.0)
	if _with_director:
		await _wait_until(func() -> bool: return _voices.backend_name() == "director", 10.0)
		_check(_voices.backend_name() == "director", "connected to the voice director")

	print("-- the offline council")
	_step_offline_rules()
	print("-- merging additions into a memory")
	_step_merger()
	print("-- without the council")
	await _step_disabled()
	print("-- a memory forms; the voices add to it")
	await _step_council_flow()
	print("-- inside it")
	await _step_inside()
	_finish()


func _finish() -> void:
	for section in ["offline", "merger", "disabled", "flow", "inside"]:
		_check(_completed.has(section), "section '%s' ran to completion" % section)
	OfflineCouncil.strike_chance_override = -1.0
	if _failures.is_empty():
		print("[CouncilTest] PASSED")
		get_tree().quit(0)
	else:
		print("[CouncilTest] FAILED (%d): %s" % [_failures.size(), "; ".join(_failures)])
		get_tree().quit(1)


# --- Rules ---------------------------------------------------------------------------------

func _step_offline_rules() -> void:
	var a := OfflineCouncil.plan(_voices.personas, "t1", DINER)
	var b := OfflineCouncil.plan(_voices.personas, "t1", DINER)
	_check(JSON.stringify(a) == JSON.stringify(b), "the offline council is deterministic")
	_check((a.members as Array).size() >= 2 and (a.members as Array).size() <= OfflineCouncil.MAX_MEMBERS, "2 to 4 voices sit on it (%d)" % (a.members as Array).size())
	var kinds := {}
	var valid := true
	for c: Dictionary in a.contributions:
		valid = valid and str(c.object.kind) in OfflineCouncil.kinds() and str(c.line) != "" and _voices.personas.has(StringName(str(c.agent)))
		kinds[c.object.kind] = true
	_check(valid and (a.contributions as Array).size() >= 2, "every voice proposes one valid object with a line")
	_check(kinds.size() == (a.contributions as Array).size(), "no two voices leave the same kind")
	var wren := (a.contributions as Array).filter(func(c: Dictionary) -> bool: return c.agent == "wren")
	_check(wren.is_empty() or wren[0].object.kind == "bar_stool", "the description's words steer the choice (a diner: Wren's spinning stool)")
	OfflineCouncil.strike_chance_override = 1.0
	var s := OfflineCouncil.plan(_voices.personas, "t2", DINER)
	OfflineCouncil.strike_chance_override = -1.0
	_check(not s.strike.is_empty() and OfflineCouncil.affinity(_voices.personas[StringName(str(s.strike.agent))], StringName(str(s.strike.target_agent))) < OfflineCouncil.STRIKE_AFFINITY,
		"a strike comes from the voice least fond of the contributor")
	_check(OfflineCouncil.clean_object({"kind": "custom"}).is_empty() and OfflineCouncil.clean_object({"kind": "Bar Stool"}).kind == "bar_stool",
		"proposals are cleaned (no custom/asset kinds)")
	_completed["offline"] = true


func _step_merger() -> void:
	var spec := MemorySpecValidator.validate(HeuristicMemoryGenerator.build_spec(DINER)).spec
	var n := (spec.objects as Array).size()
	var contributions := [
		{"id": "m-wren", "agent": "wren", "name": "Wren", "color": "#c9a8ff", "line": "A stool that spins.",
			"object": {"kind": "bar_stool", "name": "the stool that spins", "message": "Still turning.", "near": "counter"}},
		{"id": "m-bad", "agent": "the_tenant", "name": "The Tenant", "line": "A spaceship.", "object": {"kind": "spaceship"}},
		{"id": "m-op", "agent": "the_operator", "name": "The Operator", "color": "#9ec8e8", "line": "A directory.",
			"object": {"kind": "sign_board", "name": "a directory", "message": "Every name is yours."}},
	]
	var m := CouncilMerger.merge(spec, contributions)
	var authored: Array = m.authored
	_check(authored.size() == 2, "valid additions are merged, an unknown kind is dropped (%d)" % authored.size())
	_check((m.spec.objects as Array).size() == n + 2, "two object entries were added to the memory")
	var ok_idx := true
	for au: Dictionary in authored:
		var e: Dictionary = m.spec.objects[int(au.entry_index)]
		ok_idx = ok_idx and str(e.kind) == str(au.kind) and str(e.interaction.prompt).contains("left by")
	_check(ok_idx, "each addition is tracked by entry and its prompt names the voice")
	var stool: Dictionary = m.spec.objects[int(authored[0].entry_index)]
	_check(str(stool.get("anchor", "floor")) in ["around_object", "floor"], "a 'near' wish anchors when it can (%s)" % str(stool.get("anchor", "floor")))
	_check(CouncilMerger.merge(spec, []).authored.is_empty(), "no contributions, no change")
	_completed["merger"] = true


# --- The flow ------------------------------------------------------------------------------

func _submit(text: String) -> Dictionary:
	var result := {}
	var cb := func(ok: bool, info: Dictionary) -> void:
		result.merge(info, true) # mutate: a lambda can't reassign the outer variable
		result["ok"] = ok
	_handoff.completed.connect(cb, CONNECT_ONE_SHOT)
	_handoff.submit(text, {"medium": "test"})
	await _wait_until(func() -> bool: return not result.is_empty(), 60.0)
	return result


func _step_disabled() -> void:
	_handoff.council_enabled = false
	var r := await _submit("A small stone chapel with candles and a statue.")
	_check(bool(r.get("ok", false)) and _ms.current_authored.is_empty(), "with the council off, the memory is exactly the description")
	_handoff.council_enabled = true
	var id := _voices.start_council("A quiet attic.")
	var slow := _voices.offline.council_pace
	var t0 := Time.get_ticks_msec()
	var early: Dictionary = await _voices.council_result(id, 0.2)
	_check((Time.get_ticks_msec() - t0) < 2000, "waiting for a council is bounded")
	_voices.offline.council_pace = slow
	await _voices.council_result(id, 10.0)
	_check(_voices.council.is_done(id) or _with_director, "the council always ends with 'done'")
	var res := _ms.load_spec(HeuristicMemoryGenerator.build_spec("A quiet attic."), {"council": {"contributions": [], "struck": []}})
	_check(res.ok and _ms.current_authored.is_empty(), "an empty council still forms the memory")
	_completed["disabled"] = true


func _step_council_flow() -> void:
	OfflineCouncil.strike_chance_override = 1.0
	_heard.clear()
	var r := await _submit(DINER)
	_check(bool(r.get("ok", false)), "the diner became a memory (%s)" % str(r.get("title", r.get("error", ""))))
	var council: Dictionary = r.get("council", {})
	_check(bool(council.get("done", false)), "the council finished before the memory was built")
	var authored: Array = _ms.current_authored
	_check(authored.size() >= 1 and authored.size() <= 4, "the voices added %d object(s)" % authored.size())
	var forming := _heard.filter(func(u: VoiceUtterance) -> bool: return u.topic == "memory_forming")
	_check(forming.size() >= authored.size(), "every addition was said aloud (%d lines)" % forming.size())
	var struck: Array = council.get("struck", [])
	if not _with_director:
		_check(struck.size() == 1, "one voice struck another's addition")
	for st: Dictionary in struck:
		var gone := authored.filter(func(a: Dictionary) -> bool: return a.contribution_id == st.target).is_empty()
		_check(gone, "the struck %s is not in the memory" % str(st.get("object", "")))
	var marked := _ms.authored_objects()
	_check(marked.size() == authored.size(), "every addition was built and tagged (%d)" % marked.size())
	var lit := true
	for o in marked:
		lit = lit and o.get_node_or_null("AuthorMark") != null
	_check(lit, "each carries a mark in its voice's colour")
	var right_names := true
	for o in marked:
		var au: Dictionary = o.get_meta(&"author")
		var who := str(au.get("name", "")).trim_prefix("The ")
		var mark := o.get_node_or_null("AuthorMark") as AuthorMark
		for it in _ms.current.interactables():
			if it.target == o:
				right_names = right_names and it.get_prompt().ends_with(who)
		right_names = right_names and mark != null and mark.color.is_equal_approx(Color.from_string(str(au.get("color", "")), Color.BLACK))
	_check(right_names, "each object names, and is lit in the colour of, its own voice")
	var rec := MemoryStore.history.get_record(_ms.current_record_id)
	_check((rec.get("data", {}).get("authored", []) as Array).size() == authored.size(), "the history remembers who added what")
	_completed["flow"] = true


func _step_inside() -> void:
	_narrations.clear()
	_check(_ms.enter(true), "step into the memory")
	await _wait_until(func() -> bool:
		for n in _narrations:
			if n.contains(" left "):
				return true
		return false, 6.0)
	var told := ""
	for n in _narrations:
		if n.contains(" left "):
			told = n
	_check(told != "", "on entering, who added what is narrated: %s" % told.left(120))
	var marked := _ms.authored_objects()
	if marked.is_empty():
		_check(false, "an authored object to touch")
		return
	var o: MemoryObject = marked[0]
	var author: Dictionary = o.get_meta(&"author")
	if _shots_dir != "":
		DirAccess.make_dir_recursive_absolute(_shots_dir)
		var p: Player = _main.player
		var flat := p.global_position - o.global_position
		flat.y = 0.0
		p.global_position = o.global_position + (flat.normalized() if flat.length() > 0.1 else Vector3.BACK) * 2.6
		var d := o.global_position + Vector3(0, 0.6, 0) - p.get_eye_position()
		p.set_look(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))
		await _wait(1.2)
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(_shots_dir.path_join("council_authored.png"))
	var it: MemoryInteractable = null
	for x in _ms.current.interactables():
		if x.target == o:
			it = x
	_check(it != null and it.get_prompt().contains("left by"), "its prompt names who left it (%s)" % (it.get_prompt() if it else "none"))
	_heard.clear()
	var used := []
	_ms.author_used.connect(func(_w: MemoryWorld, _o: MemoryObject, a: Dictionary) -> void: used.append(a), CONNECT_ONE_SHOT)
	if it:
		it.interacted.emit(_main.player)
	_check(not used.is_empty() and str(used[0].agent) == str(author.agent), "touching it is noticed")
	var answered := await _wait_until(func() -> bool:
		return not _heard.filter(func(u: VoiceUtterance) -> bool: return String(u.agent) == str(author.agent)).is_empty(), 8.0)
	_check(answered, "and %s answers" % str(author.get("name", author.agent)))
	_completed["inside"] = true
