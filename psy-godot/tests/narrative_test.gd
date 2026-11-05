extends Node
## Automated validation of Milestone 5: persistent narrative memory and
## cross-playthrough contamination.
##   godot --headless --path . -- --narrative-test
## Runs offline (no director, no network, no API charges) against its own
## store files (user://narrative_test*.json). Covers: first launch, record
## structure and idempotency, privacy scrubbing, the phone -> description ->
## memory link, restarts, corrupted / truncated / interrupted / future-version
## stores, per-record validation, v1 migration, caps, fragment extraction and
## contamination planning (determinism, budgets, re-validation, empty and
## invalid specs), a contaminated memory with a real echo object, rebuilding
## from history, room traces per stage, per-voice recall and offline history
## lines, an unreachable director, auto-call independence, playthrough
## outcomes and erasing the history.
## Exits 0 on success, 1 on failure.

const STORE := "user://narrative_test.json"
const SAMPLE := "I remember wandering through an abandoned cathedral while rain fell through the ceiling and statues watched me."

var _main: Node
var _failures: PackedStringArray = []
var _completed: Dictionary = {}
var _ms: MemorySystem
var _vs: VoiceSystem
var _phone: InGameTelephonyBridge
var _handoff: PhoneMemoryHandoff
var _player: Player
var _room: VictorianRoom
var _rc: RoomContamination
var _memory_results: Array = []
## `--screenshots=<abs dir>` (windowed runs): pictures of the echo object and the room traces.
var _shots_dir: String = ""
var _shot_index: int = 0

const SECTIONS := ["first_launch", "records", "privacy", "phone_memory", "restart", "corruption", "record_validation",
	"migration", "caps", "planner", "contaminated_build", "reconstruct", "room_traces", "recall", "offline_lines",
	"backend_unavailable", "auto_call", "playthroughs", "erase"]


func _ready() -> void:
	_main = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="):
			_shots_dir = arg.trim_prefix("--screenshots=")
	if DisplayServer.get_name() == "headless":
		_shots_dir = ""
	if _shots_dir != "":
		DirAccess.make_dir_recursive_absolute(_shots_dir)
	_run.call_deferred()


func _shot(label: String) -> void:
	if _shots_dir == "":
		return
	await _wait_until(func() -> bool: return not _main.blink_controller.busy and _main.blink_overlay.closure < 0.05, 8.0)
	await _wait(0.6)
	await RenderingServer.frame_post_draw
	_shot_index += 1
	var path := "%s/%02d_%s.png" % [_shots_dir, _shot_index, label]
	get_viewport().get_texture().get_image().save_png(path)
	print("  shot ", path)


## Stand `dist` metres from `target` (on the floor) and look at it.
func _view(target: Vector3, from_dir: Vector3, dist: float = 1.6, eye_drop: float = 0.0) -> void:
	var flat := Vector3(from_dir.x, 0, from_dir.z).normalized()
	var pos := target + flat * dist
	_player.teleport(Vector3(pos.x, 0.05, pos.z))
	await get_tree().physics_frame
	var d := target - _player.get_eye_position() - Vector3(0, eye_drop, 0)
	_player.set_look(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))


func _check(cond: bool, what: String) -> bool:
	print("  %s %s" % ["ok  " if cond else "FAIL", what])
	if not cond:
		_failures.append(what)
	return cond


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true).timeout


func _wait_until(cond: Callable, limit: float) -> bool:
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _abs(p: String) -> String:
	return ProjectSettings.globalize_path(p)


func _write(p: String, text: String) -> void:
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _example(file: String) -> Dictionary:
	var res := MemorySpecValidator.validate(FileAccess.get_file_as_string(MemorySystem.EXAMPLES_DIR.path_join(file)))
	return res.spec if res.ok else {}


func _kinds(kind: String) -> int:
	return MemoryStore.history.of_kind(kind).size()


func _run() -> void:
	print("[NarrativeTest] start")
	_ms = _main.get_node("MemorySystem")
	_vs = _main.get_node("Integrations/VoiceAgents")
	_phone = _main.get_node("Integrations/Telephony")
	_handoff = _main.get_node("Integrations/PhoneMemoryHandoff")
	_player = _main.player
	_player.look_enabled = false
	_room = _main.world_manager.get_world(GameState.WORLD_ROOM) as VictorianRoom
	_rc = _room.contamination
	_handoff.prefer_llm = false
	_handoff.completed.connect(func(ok: bool, info: Dictionary) -> void: _memory_results.append([ok, info]))
	await _wait_until(func() -> bool: return GameState.phase != GameState.Phase.AWAKENING, 15.0)

	print("-- first launch"); await _test_first_launch()
	print("-- records and idempotency"); _test_records()
	print("-- privacy"); _test_privacy()
	print("-- phone -> description -> memory"); await _test_phone_memory()
	print("-- restart"); _test_restart()
	print("-- corrupted stores"); _test_corruption()
	print("-- record validation"); _test_record_validation()
	print("-- v1 migration"); _test_migration()
	print("-- caps"); _test_caps()
	print("-- fragments and planning"); _test_planner()
	print("-- contaminated memory"); await _test_contaminated_build()
	print("-- reconstruction"); await _test_reconstruct()
	print("-- room traces"); await _test_room_traces()
	print("-- voice recall"); _test_recall()
	print("-- offline remembered lines"); await _test_offline_lines()
	print("-- director unavailable"); await _test_backend_unavailable()
	print("-- auto-call independence"); await _test_auto_call()
	print("-- playthrough outcomes"); _test_playthroughs()
	print("-- erase"); await _test_erase()

	for s: String in SECTIONS:
		if not _completed.has(s):
			_failures.append("section did not complete: " + s)
	MemoryStore.shutdown()
	MemoryStore.delete_files(STORE)
	print("[NarrativeTest] %s" % ("PASS" if _failures.is_empty() else "FAIL (%d): %s" % [_failures.size(), "; ".join(_failures)]))
	get_tree().quit(0 if _failures.is_empty() else 1)


# --- First launch ----------------------------------------------------------------------

func _test_first_launch() -> void:
	MemoryStore.open_store(STORE, true)
	MemoryStore.set_stage_override(-1)
	_check(MemoryStore.loaded_from == "fresh" and MemoryStore.session_count() == 1, "a first launch starts a fresh store (session 1)")
	_check(MemoryStore.stage_index() == 0 and MemoryStore.current_stage().id == "first", "stage 0 (first night)")
	_check(_kinds("session_started") == 1 and _kinds("playthrough_started") == 1 and MemoryStore.history.memories().is_empty(),
		"only the session and playthrough are recorded")
	var plan := MemoryStore.plan_contamination(_example("snowbound_orchard_dusk.json"))
	_check((plan.injected as Array).is_empty(), "no contamination without history (%s)" % plan.reason)
	_rc.roll()
	_check(_rc.traces.is_empty(), "the room is untouched on a first night")
	var nar: Dictionary = _vs.session_context().narrative
	var any := false
	for aid: String in nar.per_agent:
		any = any or not (nar.per_agent[aid] as Array).is_empty()
	_check(not any and (nar.shared as Array).is_empty(), "the voices remember nothing")
	_check(FileAccess.file_exists(STORE), "the store is written immediately")
	_completed["first_launch"] = true


# --- Records ------------------------------------------------------------------------------

func _test_records() -> void:
	var a := MemoryStore.narrative("phone_decision", {"decision": "answered"}, "test:dup")
	var b := MemoryStore.narrative("phone_decision", {"decision": "answered"}, "test:dup")
	_check(a != "" and a == b, "the same key returns the same record (no duplicate)")
	_check(MemoryStore.history.of_kind("phone_decision").filter(func(r: Dictionary) -> bool: return r.get("key") == "test:dup").size() == 1,
		"one record for a retried event")
	var r := MemoryStore.history.get_record(a)
	_check(r.schema == NarrativeSchema.RECORD_VERSION and r.session_id == MemoryStore.session_id and r.playthrough == MemoryStore.playthrough_id \
		and float(r.t) > 1.0e9 and r.id.length() > 8, "records carry id, schema, time, session and playthrough")
	var c := MemoryStore.narrative("phone_decision", {"decision": "let_ring"})
	_check(c != a, "ids are unique")
	_check(MemoryStore.narrative("not_a_kind", {}) == "", "unknown kinds are rejected")
	var big := "x".repeat(NarrativeSchema.MAX_DATA_BYTES + 10)
	_check(MemoryStore.narrative("voice_line", {"text": big}) == "", "oversized records are rejected")
	var spec := _example("cathedral_rain.json")
	var before := MemoryStore.history.counter("memories_formed")
	var m1 := MemoryStore.record_memory_formed(spec, spec, [], {"source": "test", "ref": "call-xyz"})
	var m2 := MemoryStore.record_memory_formed(spec, spec, [], {"source": "test", "ref": "call-xyz"})
	_check(m1 != "" and m1 == m2 and MemoryStore.history.counter("memories_formed") == before + 1,
		"a memory delivered twice (same call) is recorded once")
	var frags: Array = MemoryStore.history.get_record(m1).data.fragments
	_check(not frags.is_empty() and frags.all(func(f: Dictionary) -> bool: return f.record_id == m1), "fragments are extracted and point at their memory")
	_completed["records"] = true


func _test_privacy() -> void:
	var s := TextUtil.scrub_private("Call me on +1 (555) 010-0777 or 07700 900123, or write to me@example.com. House 123456. It was 1999.")
	_check(not s.contains("555") and not s.contains("07700") and not s.contains("@") and not s.contains("123456"), "numbers and addresses are scrubbed: %s" % s)
	_check(s.contains("1999"), "ordinary short numbers stay")
	_completed["privacy"] = true


# --- Phone -> description -> memory ------------------------------------------------------

func _test_phone_memory() -> void:
	var before := _memory_results.size()
	var text := SAMPLE + " My number is +44 20 7946 0000."
	_check(_phone._deliver(text, "nt-call-1", false), "a description is delivered")
	await _wait_until(func() -> bool: return _memory_results.size() > before and _phone.state == InGameTelephonyBridge.State.IDLE \
		and _player.movement_enabled, 60.0)
	_check(_memory_results.size() == before + 1 and bool(_memory_results[-1][0]), "it became a memory")
	var desc: Array = MemoryStore.history.of_kind("phone_description")
	_check(desc.size() == 1 and not str(desc[0].data.text).contains("7946") and str(desc[0].data.text).contains("cathedral"),
		"the description is stored once, scrubbed")
	var mem: Dictionary = MemoryStore.history.memories()[-1]
	_check(mem.data.description_record == desc[0].id and str(mem.data.source) != "", "the memory links to its description (source %s)" % mem.data.source)
	_check(not _phone._deliver(text, "nt-call-1", false), "the same call is not delivered twice")
	_check(MemoryStore.history.of_kind("phone_description").size() == 1, "and not recorded twice")
	_ms.leave()
	await _wait_until(func() -> bool: return not _ms.has_memory(), 10.0)
	_check(_kinds("memory_collapsed") >= 1, "the memory's end is recorded")
	_completed["phone_memory"] = true


# --- Restart -------------------------------------------------------------------------------

func _test_restart() -> void:
	var n := MemoryStore.history.size()
	var pid := MemoryStore.playthrough_id
	var sid := MemoryStore.session_id
	MemoryStore.simulate_restart()
	_check(MemoryStore.loaded_from == "store" and MemoryStore.session_count() == 2, "after a restart the store loads (session 2)")
	_check(MemoryStore.session_id != sid and MemoryStore.playthrough_id != pid, "new session and playthrough ids")
	var ended := MemoryStore.history.of_kind("playthrough_ended").filter(func(r: Dictionary) -> bool: return r.playthrough == pid)
	_check(ended.size() == 1 and ended[0].data.outcome == "quit", "the previous playthrough ended as quit")
	_check(MemoryStore.history.size() >= n + 3, "records are retained across the restart")
	_check(FileAccess.file_exists(STORE.get_basename() + ".bak.json"), "a backup was taken after a good load")
	_check(MemoryStore.stage_index() >= 1, "progression advanced (stage %s, score %.1f)" % [MemoryStore.current_stage().id, MemoryStore.progress_score()])
	# Several consecutive restarts.
	for i in 3:
		MemoryStore.simulate_restart()
	_check(MemoryStore.session_count() == 5 and MemoryStore.history.memories().size() == 2, "five sessions, the same two memories")
	_completed["restart"] = true


# --- Corruption --------------------------------------------------------------------------

## The application closes, `between` damages the files on disk, the
## application starts again.
func _relaunch(between: Callable) -> void:
	MemoryStore.shutdown()
	between.call()
	MemoryStore.load_store()
	MemoryStore.begin_session()


func _test_corruption() -> void:
	var n := MemoryStore.history.memories().size()
	MemoryStore.shutdown()
	var good := FileAccess.get_file_as_string(STORE)
	MemoryStore.load_store()
	MemoryStore.begin_session()
	# 1. Garbage in the store, a good backup.
	_relaunch(func() -> void: _write(STORE, "{ this is not json"))
	_check(MemoryStore.loaded_from == "backup" and MemoryStore.history.memories().size() == n, "garbage store -> recovered from the backup")
	_check(_kinds("store_recovered") >= 1, "the recovery is recorded")
	var quarantined := Array(DirAccess.get_files_at(STORE.get_base_dir())).filter(func(f: String) -> bool: return f.begins_with("narrative_test.corrupt-"))
	_check(not quarantined.is_empty(), "the unreadable file was kept aside")
	# 2. Truncated store, no backup, an interrupted write left a complete .tmp.
	_relaunch(func() -> void:
		_write(STORE + ".tmp", FileAccess.get_file_as_string(STORE))
		_write(STORE, good.left(good.length() / 2))
		DirAccess.remove_absolute(_abs(STORE.get_basename() + ".bak.json")))
	_check(MemoryStore.loaded_from == "tmp" and MemoryStore.history.memories().size() == n, "truncated store, no backup -> the interrupted write's .tmp")
	# 3. Not an object at all, nothing to fall back on.
	MemoryStore.shutdown()
	var keep := FileAccess.get_file_as_string(STORE)
	_relaunch(func() -> void:
		_write(STORE, "[1, 2, 3]")
		DirAccess.remove_absolute(_abs(STORE.get_basename() + ".bak.json"))
		DirAccess.remove_absolute(_abs(STORE + ".tmp")))
	_check(MemoryStore.loaded_from == "fresh_after_error" and MemoryStore.history.memories().is_empty(), "no usable copy -> a fresh store, the game still starts")
	# 4. A store from a newer version is never overwritten.
	var future := '{"version": 99, "sessions": 3, "secret": "keep me"}'
	_relaunch(func() -> void: _write(STORE, future))
	MemoryStore.narrative("phone_decision", {"decision": "answered"}, "", -1.0, true)
	_check(FileAccess.get_file_as_string(STORE) == future, "a newer version's store is left untouched")
	# Back to the good history.
	_relaunch(func() -> void: _write(STORE, keep))
	_check(MemoryStore.history.memories().size() == n and MemoryStore.loaded_from == "store", "the good store loads again")
	_completed["corruption"] = true


func _test_record_validation() -> void:
	var notes: Array = []
	var good := {"id": "a-1", "kind": "phone_decision", "t": 1.0, "data": {"decision": "answered"}}
	var store := {"version": 2, "sessions": 1, "narrative": {"records": [good,
		{"id": "a-2", "kind": "made_up", "data": {}}, {"kind": "phone_decision", "data": {}}, "not a record",
		{"id": "a-3", "kind": "voice_line", "data": "not a dict"}, good], "keys": {"k": "a-1", "dangling": "zz"},
		"counters": {"memories_formed": 3, "bad": "x"}}, "namespaces": {"voice/x": {"a": 1}, "bad": 3}}
	var out := NarrativeSchema.migrate(store, notes)
	var recs: Array = out.narrative.records
	_check(recs.size() == 1 and recs[0].id == "a-1", "invalid and duplicate records are dropped one by one")
	_check(out.narrative.keys.has("k") and not out.narrative.keys.has("dangling"), "keys pointing nowhere are dropped")
	_check(int(out.narrative.counters.memories_formed) == 3 and not out.narrative.counters.has("bad"), "counters are type-checked")
	_check(out.namespaces.has("voice/x") and not out.namespaces.has("bad"), "namespaces are type-checked")
	_check(NarrativeSchema.migrate({"version": 7}, notes).is_empty() and NarrativeSchema.migrate("x", notes).is_empty(),
		"unknown versions and non-objects are refused")
	_completed["record_validation"] = true


# --- Migration -------------------------------------------------------------------------

func _test_migration() -> void:
	var p := "user://narrative_test_v1.json"
	MemoryStore.delete_files(p)
	var v1 := {"version": 1, "sessions": 95, "events": [{"kind": "memory_loaded", "session": 3, "time": 1.7e9,
		"payload": {"title": "The Cathedral Where It Rained Inside"}}, {"kind": "entity_arrived", "session": 4, "time": 1.7e9, "payload": {}}],
		"namespaces": {"voice/system": {"previous_answers": ["A lighthouse; call me on 555 010 0777."], "consumed_phone_results": ["pc-1"]}},
		"generated_memories": [_example("cathedral_rain.json"), _example("snowbound_orchard_dusk.json")]}
	_write(p, JSON.stringify(v1))
	MemoryStore.open_store(p)
	_check(int(MemoryStore.data.version) == 2 and MemoryStore.history.memories().size() == 2, "a v1 store migrates (2 memories)")
	_check(FileAccess.file_exists(p.get_basename() + ".v1.json"), "the original v1 file is kept")
	var d: Array = MemoryStore.history.of_kind("phone_description")
	_check(d.size() == 1 and not str(d[0].data.text).contains("0777"), "earlier phone answers become scrubbed descriptions")
	_check(not (MemoryStore.history.memories()[0].data.fragments as Array).is_empty(), "migrated memories have fragments")
	_check(MemoryStore.stage_index() <= 1, "progression restarts conservatively after migration (stage %s)" % MemoryStore.current_stage().id)
	_check(MemoryStore.session_count() == 96, "the session count carries over")
	MemoryStore.open_store(STORE)
	MemoryStore.delete_files(p)
	_completed["migration"] = true


# --- Caps -------------------------------------------------------------------------------

func _test_caps() -> void:
	var h := NarrativeHistory.new({})
	h.session_id = "s-cap"
	for i in 200:
		h.add("voice_line", {"agent": "wren", "text": "line %d" % i})
	_check(h.of_kind("voice_line").size() == int(NarrativeSchema.KIND_CAPS.voice_line), "voice lines are capped per kind")
	for i in 700:
		h.add("memory_entered" if i % 2 == 0 else "echo_noticed", {"title": "m%d" % i})
	_check(h.size() <= NarrativeSchema.MAX_RECORDS, "the total is capped (%d)" % h.size())
	var spec := _example("cathedral_rain.json")
	for i in NarrativeSchema.MAX_FULL_SPECS + 5:
		h.add("memory_formed", {"title": "m%d" % i, "spec": spec, "fragments": []})
	var full := h.memories().filter(func(r: Dictionary) -> bool: return (r.data as Dictionary).has("spec"))
	_check(full.size() == NarrativeSchema.MAX_FULL_SPECS and bool(h.memories()[0].data.get("spec_pruned", false)),
		"only the newest %d memories keep their full spec" % NarrativeSchema.MAX_FULL_SPECS)
	_completed["caps"] = true


# --- Fragments and planning --------------------------------------------------------------

func _test_planner() -> void:
	var cathedral := _example("cathedral_rain.json")
	var frags := FragmentExtractor.extract(cathedral, "rec-c")
	var objs := frags.filter(func(f: Dictionary) -> bool: return f.type == "object")
	_check(not objs.is_empty() and objs[0].label == "weeping saint", "the named, watching statue is the most distinctive fragment (%s)" % (objs[0].label if not objs.is_empty() else "-"))
	_check(frags.any(func(f: Dictionary) -> bool: return f.type == "architecture") and frags.any(func(f: Dictionary) -> bool: return f.type == "sound") \
		and frags.any(func(f: Dictionary) -> bool: return f.type == "weather"), "architecture, sound and weather fragments too")
	_check(FragmentExtractor.extract({}, "x").is_empty(), "an empty spec has no fragments")

	var h := NarrativeHistory.new({})
	h.session_id = "s-old"
	h.playthrough = "p-old"
	h.add("memory_formed", {"title": "The Cathedral Where It Rained Inside", "layout": "hall", "fragments": frags, "spec": cathedral})
	var orchard := _example("snowbound_orchard_dusk.json")
	var stage := MemoryStore.progression.stage(3)
	var a := ContaminationPlanner.plan(orchard, h, stage, "p-new")
	var b := ContaminationPlanner.plan(orchard, h, stage, "p-new")
	_check(not (a.injected as Array).is_empty(), "fragments are injected (%s)" % JSON.stringify((a.injected as Array).map(func(i: Dictionary) -> String: return i.label)))
	_check(JSON.stringify(a.injected) == JSON.stringify(b.injected), "planning is deterministic")
	_check(MemorySpecValidator.validate(a.spec).ok, "the contaminated spec validates")
	var labels := (a.injected as Array).map(func(i: Dictionary) -> String: return i.label)
	_check("weeping saint" in labels, "the statue comes back first")
	_check((ContaminationPlanner.plan(orchard, h, stage, "p-old").injected as Array).is_empty(), "nothing from the same playthrough")
	_check((ContaminationPlanner.plan({}, h, stage, "p-new").injected as Array).is_empty(), "an empty spec is left alone")
	_check((ContaminationPlanner.plan(orchard, h, MemoryStore.progression.stage(0), "p-new").injected as Array).is_empty(), "stage 0 carries nothing")
	# Touching an object makes it come back before a more salient one.
	var h2 := NarrativeHistory.new({})
	h2.playthrough = "p-old"
	var rid := h2.add("memory_formed", {"title": "Cathedral", "layout": "hall", "fragments": FragmentExtractor.extract(cathedral, "will-fix")})
	h2.update_data(rid, {"fragments": FragmentExtractor.extract(cathedral, rid)})
	h2.add("memory_interaction", {"memory_record": rid, "label": "candle", "kind": "candle", "uses": 3})
	var t := ContaminationPlanner.plan(orchard, h2, MemoryStore.progression.stage(1), "p-new")
	_check(not (t.injected as Array).is_empty() and t.injected[0].label == "candle", "what the player touched comes back first (%s)" % (t.injected[0].label if not (t.injected as Array).is_empty() else "-"))
	# Budgets: a spec already at the entry limit gets no new objects, and stays valid.
	var full := orchard.duplicate(true)
	while (full.objects as Array).size() < MemorySchema.MAX_OBJECT_ENTRIES:
		full.objects.append({"kind": "rock", "count": 1})
	var fres := MemorySpecValidator.validate(full)
	var fp := ContaminationPlanner.plan(fres.spec, h, stage, "p-new")
	_check((fp.injected as Array).filter(func(i: Dictionary) -> bool: return i.type == "object").is_empty() and MemorySpecValidator.validate(fp.spec).ok,
		"the object budget is respected")
	# Invalid specs fail gracefully and record nothing.
	var n := MemoryStore.history.memories().size()
	var bad1 := _ms.load_spec("{ nope")
	var bad2 := _ms.load_spec("")
	_check(not bad1.ok and not bad2.ok, "malformed and empty specs are refused")
	_check(MemoryStore.history.memories().size() == n, "a refused spec leaves no memory record")
	_completed["planner"] = true


# --- A contaminated memory --------------------------------------------------------------

var _echo_record: String = ""


func _test_contaminated_build() -> void:
	MemoryStore.simulate_playthrough(_example("cathedral_rain.json"))
	MemoryStore.set_stage_override(1)
	var res := _ms.load_example("snowbound_orchard_dusk.json")
	_check(res.ok, "a new memory forms")
	var echoes := _ms.echo_objects()
	_check(not echoes.is_empty() and int(_ms.current.manifest.get("echo_objects", 0)) == echoes.size(),
		"it contains %d object(s) from an earlier playthrough (%s)" % [echoes.size(), ", ".join(PackedStringArray(echoes.map(func(o: MemoryObject) -> String: return o.display_name)))])
	if echoes.is_empty():
		_completed["contaminated_build"] = true
		return
	var o: MemoryObject = echoes[0]
	_check(o.get_meta(&"echo").title == "The Cathedral Where It Rained Inside", "the echo knows where it came from")
	_check(_ms.current.is_walkable(o.position.x, o.position.z, 0.0) and o.get_child_count() > 1, "it is a real, placed 3D object")
	var rec := MemoryStore.history.get_record(_ms.current_record_id)
	_check(not (rec.data.injected as Array).is_empty() and rec.data.has("base_spec"), "the record keeps the base spec and what was injected")
	_echo_record = _ms.current_record_id
	await _wait_until(_ms.can_enter, 10.0)
	_check(_ms.enter(true), "entered (phase %s, busy %s, inside %s)" % [GameState.phase, _main.blink_controller.busy, _ms.is_inside()])
	await _wait(0.4)
	if _shots_dir != "":
		await _view(o.global_position + Vector3(0, o.height * 0.5, 0), Vector3(0.3, 0, 1), 3.2)
		await _shot("echo_in_orchard")
	var it: MemoryInteractable = null
	for c in o.get_children():
		if c is MemoryInteractable:
			it = c
	var echoes_before := MemoryStore.history.counter("echoes_noticed")
	var events_before := _vs.session_log.of_kind("event").size()
	if _check(it != null, "the echo can be interacted with"):
		it.interact(_player)
		it.interact(_player)
	_check(MemoryStore.history.counter("echoes_noticed") == echoes_before + 1 and _kinds("echo_noticed") >= 1, "noticing it is recorded once")
	var sent := _vs.session_log.of_kind("event").slice(events_before).filter(func(e: Dictionary) -> bool:
		return e.data.get("kind") == "interaction" and str((e.data.get("data", {}) as Dictionary).get("echo_of", "")) != "")
	_check(sent.size() == 1, "the voices hear about it (one interaction event with echo_of)")
	_ms.leave()
	await _wait_until(func() -> bool: return not _ms.has_memory() and GameState.current_world == GameState.WORLD_ROOM, 15.0)
	_check(GameState.current_world == GameState.WORLD_ROOM, "back in the room")
	_completed["contaminated_build"] = true


func _test_reconstruct() -> void:
	var formed := MemoryStore.history.counter("memories_formed")
	var res := _ms.load_record(_echo_record) if _echo_record != "" else MemoryValidationResult.new()
	_check(res.ok and _ms.current != null and _ms.current_record_id != _echo_record, "a stored memory is rebuilt from its spec (new reconstruction record)")
	_check(not _ms.echo_objects().is_empty(), "with its echoes")
	_check(MemoryStore.history.counter("memories_formed") == formed, "rebuilding does not count as a new memory")
	_ms.leave()
	await _wait_until(func() -> bool: return not _ms.has_memory(), 10.0)
	_check(not _ms.load_record("nope").ok, "an unknown record fails gracefully")
	_completed["reconstruct"] = true


# --- Room traces ------------------------------------------------------------------------

func _test_room_traces() -> void:
	MemoryStore.set_stage_override(0)
	_rc.roll()
	_check(_rc.traces.is_empty(), "stage 0: the room shows nothing")
	MemoryStore.set_stage_override(1)
	_rc.roll()
	_check(_rc.traces.is_empty(), "stage 1: still nothing in the room")
	var portrait_msg := ""
	for c in _room.get_children():
		if c is Painting and (c as Painting).kind == Painting.Kind.PORTRAIT:
			portrait_msg = (c.find_children("*", "Interactable", true, false)[0] as Interactable).message
	var obj := _rc.force("object")
	_check(not obj.is_empty() and is_instance_valid(obj.get("node")) and (obj.node as Node).is_inside_tree(), "object trace: %s on the %s" % [obj.get("label", "-"), obj.get("anchor", "-")])
	if not obj.is_empty():
		var n: Node3D = obj.node
		_check(n.find_children("*", "Interactable", true, false).size() == 1 and n.global_position.y < 1.4, "it is small, placed and can be examined")
	if not obj.is_empty() and _shots_dir != "":
		var n2: Node3D = obj.node
		# From inside the room, toward the trace.
		await _view(n2.global_position, Vector3(-n2.global_position.x, 0, -n2.global_position.z), 1.2)
		await _shot("room_object_trace")
	var paint := _rc.force("painting")
	var landscape: Painting = null
	for c in _room.get_children():
		if c is Painting and (c as Painting).kind == Painting.Kind.LANDSCAPE:
			landscape = c
	_check(not paint.is_empty() and landscape.has_echo(), "painting trace: the landscape changes (%s)" % paint.get("label", "-"))
	if _shots_dir != "":
		await _view(landscape.global_position, Vector3(0.25, 0, 1), 1.1)
		await _shot("room_painting_trace")
		landscape.set_echo(Color.BLACK, Color.BLACK, 0.0, 0)
		await _shot("room_painting_untouched")
		_rc.force("painting")
	var text := _rc.force("text")
	_check(not text.is_empty(), "text trace on the %s" % text.get("anchor", "-"))
	var snd := _rc.force("sound")
	_check(not snd.is_empty() and _rc.play_sound_trace(), "sound trace plays once (%s)" % snd.get("label", "-"))
	_check(not _rc.play_sound_trace(), "and only once")
	_check(_kinds("room_trace") >= 4, "traces are recorded")
	_rc.clear()
	var restored := ""
	for c in _room.get_children():
		if c is Painting and (c as Painting).kind == Painting.Kind.PORTRAIT:
			restored = (c.find_children("*", "Interactable", true, false)[0] as Interactable).message
	_check(restored == portrait_msg and not landscape.has_echo(), "clearing restores the room")
	MemoryStore.set_stage_override(4)
	var max_seen := 0
	for i in 6:
		MemoryStore.start_playthrough()
		_rc.roll()
		max_seen = maxi(max_seen, _rc.traces.size())
	_check(max_seen <= MemoryStore.progression.stage(4).max_room_traces and max_seen >= 1, "later stages: at most %d traces (%d seen)" % [MemoryStore.progression.stage(4).max_room_traces, max_seen])
	_rc.clear()
	MemoryStore.set_stage_override(-1)
	_completed["room_traces"] = true


# --- Voices -----------------------------------------------------------------------------

func _test_recall() -> void:
	MemoryStore.narrative("voice_line", {"agent": "wren", "text": "You came back. I knew you would."})
	MemoryStore.simulate_restart()
	MemoryStore.set_stage_override(3)
	var nar := NarrativeRecall.build(MemoryStore.history, MemoryStore.current_stage(), _vs.personas, MemoryStore.session_id)
	var per: Dictionary = nar.per_agent
	_check(per.size() == _vs.personas.size(), "every voice gets a selection")
	var ok := true
	var sets := {}
	for aid: String in per:
		var items: Array = per[aid]
		ok = ok and items.size() <= MemoryStore.current_stage().voice_recall_items and not items.is_empty()
		for i: Dictionary in items:
			ok = ok and str(i.text).length() <= NarrativeRecall.MAX_TEXT
			if i.slot == "own_line" and aid != "wren":
				ok = false
		sets[JSON.stringify(items.map(func(i: Dictionary) -> String: return i.id))] = true
	_check(ok, "small, bounded selections; a voice only remembers its own lines")
	_check(sets.size() > 1, "different voices remember different things (%d distinct selections)" % sets.size())
	var all_text := JSON.stringify(nar)
	_check(all_text.contains("Cathedral") or all_text.contains("cathedral"), "the cathedral is remembered")
	var ctx := _vs.session_context()
	_check(ctx.has("narrative") and ctx.has("forget_before") and (ctx.known_memories as Array).size() >= 1, "the session context carries it")
	var offered: Array = MemoryStore.recall("voice/wren", "offered", [])
	_check(not offered.is_empty(), "what each voice was offered is remembered (to vary it next time)")
	_completed["recall"] = true


func _test_offline_lines() -> void:
	MemoryStore.reference_override = 1.0
	var ctx := _vs.session_context()
	_vs.offline.start_session(ctx)
	_vs.silence(0.0)
	var heard: Array = []
	var cb := func(u: VoiceUtterance) -> void: heard.append(u.subtitle)
	_vs.utterance_received.connect(cb)
	_vs.offline.send_event("session_started", "The listener has woken up.", {}, 0.9)
	await _wait_until(func() -> bool: return _vs.offline.history_lines_spoken > 0, 12.0)
	await _wait(0.3)
	_vs.utterance_received.disconnect(cb)
	var lh: Dictionary = _vs.offline.last_history
	_check(_vs.offline.history_lines_spoken > 0 and str(lh.get("text", "")) in heard, "an offline voice lets the past show: %s" % lh.get("text", "-"))
	var rec := MemoryStore.history.get_record(str(lh.get("recollection", "")))
	var grounded := false
	for v: Variant in (lh.get("values", {}) as Dictionary).values():
		grounded = grounded or (str(v) != "" and str(lh.text).contains(str(v)) and JSON.stringify(rec).contains(str(v)))
	# own_line lines ("I told you before...") quote nothing: the record is what grounds them.
	grounded = grounded or (lh.slot == "own_line" and rec.get("kind") == "voice_line")
	_check(not rec.is_empty() and grounded and lh.slot != "trace", "the line is grounded in a real record (%s, %s)" % [rec.get("kind", "-"), lh.get("slot", "-")])
	_check(_vs.offline.history_lines_spoken <= OfflineVoiceBackend.MAX_HISTORY_LINES, "rarely")
	MemoryStore.reference_override = -1.0
	_vs.stop_all()
	_completed["offline_lines"] = true


func _test_backend_unavailable() -> void:
	var ok: bool = await _vs.connect_director("http://127.0.0.1:9")
	_check(not ok and _vs.backend == _vs.offline, "an unreachable director leaves the offline voices in charge")
	_check(not (_vs.session_context().narrative.per_agent as Dictionary).is_empty(), "history is still used offline")
	_vs.allow_director = false
	_completed["backend_unavailable"] = true


func _test_auto_call() -> void:
	# Lots of history must not make the phone ring by itself.
	for i in 3:
		MemoryStore.simulate_playthrough(_example("cathedral_rain.json"))
	var mode := _vs.test_mode
	_vs.test_mode = ""
	_vs.auto_call_done = false
	var ready_now := _vs.auto_call_ready()
	_vs.test_mode = mode
	_check(not ready_now, "auto-call depends only on this playthrough (phase %s, %d shifts), not on history" % [GameState.phase, GameState.world_shift_count])
	MemoryStore.simulate_restart()
	await _wait(2.0)
	_check(_phone.state == InGameTelephonyBridge.State.IDLE, "a remembered player is not called on restart")
	_completed["auto_call"] = true


func _test_playthroughs() -> void:
	var pid := MemoryStore.playthrough_id
	GameState.reset()
	var e := MemoryStore.history.of_kind("playthrough_ended").filter(func(r: Dictionary) -> bool: return r.playthrough == pid)
	_check(e.size() == 1 and e[0].data.outcome == "restarted" and MemoryStore.playthrough_id != pid, "a restart ends the playthrough (restarted)")
	var pid2 := MemoryStore.playthrough_id
	GameState.entity_arrived.emit()
	GameState.reset()
	e = MemoryStore.history.of_kind("playthrough_ended").filter(func(r: Dictionary) -> bool: return r.playthrough == pid2)
	_check(e.size() == 1 and e[0].data.outcome == "entity_arrived", "the entity's arrival is the outcome")
	# A playthrough left open (crash) is closed as interrupted on the next launch.
	var pid3 := MemoryStore.playthrough_id
	MemoryStore.flush()
	MemoryStore.load_store()
	MemoryStore.begin_session()
	e = MemoryStore.history.of_kind("playthrough_ended").filter(func(r: Dictionary) -> bool: return r.playthrough == pid3)
	_check(e.size() == 1 and e[0].data.outcome == "interrupted", "a crashed playthrough is closed as interrupted")
	GameState.finish_waking()
	_completed["playthroughs"] = true


func _test_erase() -> void:
	_write(STORE.get_basename() + ".corrupt-1.json", "x")
	var consumed := ["pc-keep"]
	MemoryStore.remember("voice/system", InGameTelephonyBridge.CONSUMED_KEY, consumed)
	MemoryStore.set_stage_override(3)
	_rc.force("painting")
	MemoryStore.erase_narrative()
	await get_tree().process_frame
	_check(MemoryStore.history.memories().is_empty() and _kinds("phone_description") == 0 and _kinds("voice_line") == 0,
		"memories, descriptions and voice lines are gone")
	_check(MemoryStore.session_count() == 1 and MemoryStore.stage_index() == 0, "it is a first night again")
	_check(MemoryStore.recall("voice/wren", "offered") == null and (MemoryStore.recall("voice/system", "previous_answers", []) as Array).is_empty(),
		"voice namespaces are cleared")
	_check(MemoryStore.recall("voice/system", InGameTelephonyBridge.CONSUMED_KEY, []) == consumed, "consumed real-phone ids are kept (no re-delivery)")
	var leftovers := Array(DirAccess.get_files_at(STORE.get_base_dir())).filter(func(f: String) -> bool:
		return f.begins_with("narrative_test.") and f != "narrative_test.json")
	_check(leftovers.is_empty(), "backups and quarantined copies are deleted (%s)" % ", ".join(PackedStringArray(leftovers)))
	var disk: Variant = JSON.parse_string(FileAccess.get_file_as_string(STORE))
	_check(disk is Dictionary and (disk.narrative.records as Array).size() <= 2 and not FileAccess.get_file_as_string(STORE).contains("cathedral"),
		"the file on disk no longer contains any of it")
	_check(_rc.traces.is_empty(), "room traces are cleared")
	_check(_vs.session_context().forget_before > 0.0, "the director will be told to forget")
	_check(AudioSettings.get_value("master") != null, "settings are untouched")
	_completed["erase"] = true
