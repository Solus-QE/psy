extends Node
## Persistent memory across sessions (autoload "MemoryStore").
##
## One local JSON file in user:// (no external service) holds everything the
## game remembers between launches: the legacy event ring and per-agent
## namespaces (Milestones 1–4 API, unchanged), and since Milestone 5 the
## structured narrative history (NarrativeHistory) that the voices,
## cross-playthrough contamination and the Victorian room read from.
## Schema and migration: NarrativeSchema (v1 files are migrated in place,
## after a one-time copy to memories.v1.json).
##
## Reliability:
##   writes   debounced (WRITE_DELAY), or immediate for critical records; each
##            write goes to <file>.tmp and is renamed over the store, so an
##            interrupted write never leaves a half-written store
##   backup   after every successful load the store is copied to *.bak.json
##   recovery unreadable store -> quarantined as *.corrupt-<time>.json, then
##            the backup, then a leftover .tmp, then a fresh store; the game
##            always starts, and a store_recovered record notes what happened
##   newer    a store from a newer game version is never overwritten
##
## Sessions and playthroughs: a session is one launch of the application
## (session_id); a playthrough runs from waking until the entity's arrival is
## restarted, the game restarts or quits (playthrough_id). A playthrough still
## open at launch (crash, kill) is closed as "interrupted".
##
## Privacy: descriptions are scrubbed (TextUtil.scrub_private) before they are
## stored; numbers, recordings and credentials are never stored here.
## erase_narrative() forgets everything except settings (settings.cfg) and the
## opaque ids of real-phone results already consumed.

signal narrative_recorded(record: Dictionary)
signal narrative_erased
signal playthrough_started(playthrough_id: String, stage: NarrativeStage)

const SAVE_PATH := "user://memories.json"
const TEST_SAVE_PATH := "user://memories_test.json"
const SCHEMA_VERSION := NarrativeSchema.STORE_VERSION
const MAX_EVENTS := NarrativeSchema.MAX_LEGACY_EVENTS
const WRITE_DELAY := 0.5
## Test flags that run with a fresh store and narrative effects off, so the
## Milestone 1–4 suites stay deterministic.
const LEGACY_TEST_FLAGS := ["--smoke-test", "--memory-test", "--voice-test", "--phone-test", "--perception-test"]
## Namespace keys kept by erase_narrative(): opaque ids that stop an old
## real-phone result from being delivered (and remembered) again.
const KEEP_ON_ERASE := {"voice/system": ["consumed_phone_results"]}

var data: Dictionary = {}
var history: NarrativeHistory
var progression: NarrativeProgression
var session_id: String = ""
var playthrough_id: String = ""
## Dev / tests: force a progression stage (-1 = from history).
var stage_override: int = -1
## Dev / tests: force the voices' reference chance (-1 = from the stage).
var reference_override: float = -1.0
## False in the Milestone 1–4 test suites: history is still recorded, but no
## contamination or room traces are produced.
var narrative_effects_enabled: bool = true
## Where the last load came from: "store", "backup", "tmp", "fresh".
var loaded_from: String = ""
var load_notes: Array = []
var _path: String = SAVE_PATH
var _dirty: bool = false
var _flush_due: int = 0
var _pt: Dictionary = {}
var _stage_index: int = 0
var _connected: bool = false
var _closed: bool = false
var _readonly: bool = false
## True while the title screen is up (MainMenu): the player has not woken yet,
## so the time spent there is not part of the playthrough. Quitting from the
## title screen ends a playthrough that never really started (not meaningful);
## setting it back to false restarts the playthrough's clock at the wake.
var awaiting_wake: bool = false:
	set(v):
		if awaiting_wake and not v and not _pt.is_empty():
			_pt["started"] = Time.get_unix_time_from_system()
			data.meta["open_playthrough"] = _pt
		awaiting_wake = v


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	progression = NarrativeProgression.load_default()
	var wipe := false
	for arg in OS.get_cmdline_user_args():
		if arg in LEGACY_TEST_FLAGS:
			_path = TEST_SAVE_PATH
			wipe = true
			narrative_effects_enabled = false
		elif arg.begins_with("--") and arg.ends_with("-test"):
			_path = TEST_SAVE_PATH
		elif arg.begins_with("--store="):
			var p := arg.trim_prefix("--store=")
			if p.begins_with("user://") and not p.contains(".."):
				_path = p
		elif arg.begins_with("--narrative-stage="):
			stage_override = int(arg.trim_prefix("--narrative-stage="))
		elif arg.begins_with("--narrative-reference="):
			reference_override = clampf(float(arg.trim_prefix("--narrative-reference=")), 0.0, 1.0)
	if wipe:
		delete_files(_path)
	load_store()
	begin_session()


func _process(_delta: float) -> void:
	if _dirty and Time.get_ticks_msec() >= _flush_due:
		flush()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		shutdown()


func _exit_tree() -> void:
	shutdown()


## End the open playthrough ("quit" unless it already has an outcome) and write.
func shutdown() -> void:
	if _closed:
		return
	_closed = true
	end_playthrough(str(_pt.get("outcome", "")) if str(_pt.get("outcome", "")) != "" else "quit")
	flush()


func path() -> String:
	return _path


# --- Sessions and playthroughs ---------------------------------------------------------

func begin_session() -> void:
	_closed = false
	var open: Dictionary = data.meta.get("open_playthrough", {})
	if not open.is_empty():
		# The last launch never closed its playthrough: it crashed or was killed.
		_close_open_playthrough(open, "interrupted")
	data["sessions"] = int(data.get("sessions", 0)) + 1
	session_id = "s-%s-%s" % [Time.get_datetime_string_from_system(true).replace(":", "").replace("-", "").replace("T", "-"),
		NarrativeHistory._hex(4)]
	data.meta["last_session_id"] = session_id
	history.session_id = session_id
	history.session = session_count()
	history.bump("sessions_started")
	record_event("session_started")
	narrative("session_started", {"loaded_from": loaded_from})
	if loaded_from in ["backup", "tmp", "fresh_after_error"]:
		narrative("store_recovered", {"from": loaded_from, "notes": load_notes.slice(0, 6).map(func(n: Variant) -> String: return str(n).left(160))})
	if not _connected:
		_connected = true
		GameState.watch_activated.connect(_on_watch)
		GameState.entity_arrived.connect(_on_entity_arrived)
		GameState.entity_distance_changed.connect(func(_d: float) -> void:
			if not _pt.is_empty():
				_pt["closest"] = maxf(float(_pt.get("closest", 0.0)), GameState.entity_proximity()))
		GameState.blink_committed.connect(func(count: int, shifted: bool) -> void:
			if not _pt.is_empty():
				_pt["blinks"] = count
				_pt["shifts"] = int(_pt.get("shifts", 0)) + (1 if shifted else 0))
		GameState.state_reset.connect(_on_state_reset)
	start_playthrough()


func start_playthrough() -> void:
	playthrough_id = "p-%s" % NarrativeHistory._hex(8)
	history.playthrough = playthrough_id
	var score := progress_score()
	_stage_index = stage_override if stage_override >= 0 else progression.index_for(score)
	_stage_index = clampi(_stage_index, 0, maxi(0, progression.stages.size() - 1))
	_pt = {"id": playthrough_id, "session_id": session_id, "session": session_count(),
		"started": Time.get_unix_time_from_system(), "watch": false, "memories": 0, "closest": 0.0,
		"blinks": 0, "shifts": 0, "outcome": ""}
	data.meta["open_playthrough"] = _pt
	narrative("playthrough_started", {"stage": current_stage().id, "score": snappedf(score, 0.01)}, "", -1.0, true)
	playthrough_started.emit(playthrough_id, current_stage())


func end_playthrough(outcome: String) -> void:
	if _pt.is_empty():
		return
	var duration := 0.0 if awaiting_wake else Time.get_unix_time_from_system() - float(_pt.started)
	var meaningful := duration >= progression.min_playthrough_seconds or int(_pt.memories) > 0 or bool(_pt.watch)
	narrative("playthrough_ended", {"outcome": outcome, "blinks": int(_pt.blinks), "shifts": int(_pt.shifts),
		"closest": snappedf(float(_pt.closest), 0.01), "watch": bool(_pt.watch), "memories": int(_pt.memories),
		"duration": roundi(duration), "meaningful": meaningful, "stage": current_stage().id},
		"end:" + str(_pt.id), 0.5 if outcome != "entity_arrived" else 0.75)
	if meaningful:
		history.bump("playthroughs_completed")
	_pt = {}
	data.meta["open_playthrough"] = {}
	flush()


func _close_open_playthrough(open: Dictionary, outcome: String) -> void:
	var saved_pt := history.playthrough
	var saved_sid := history.session_id
	history.playthrough = str(open.get("id", ""))
	history.session_id = str(open.get("session_id", ""))
	var meaningful := bool(open.get("watch", false)) or int(open.get("memories", 0)) > 0
	history.add("playthrough_ended", {"outcome": outcome, "blinks": int(open.get("blinks", 0)),
		"shifts": int(open.get("shifts", 0)), "closest": float(open.get("closest", 0.0)),
		"watch": bool(open.get("watch", false)), "memories": int(open.get("memories", 0)), "meaningful": meaningful},
		"end:" + str(open.get("id", "")))
	if meaningful:
		history.bump("playthroughs_completed")
	history.playthrough = saved_pt
	history.session_id = saved_sid
	data.meta["open_playthrough"] = {}


func _on_watch() -> void:
	record_event("watch_activated")
	if not _pt.is_empty():
		_pt["watch"] = true
	var since := Time.get_unix_time_from_system() - float(_pt.get("started", Time.get_unix_time_from_system()))
	narrative("watch_wound", {"after_seconds": roundi(since)})


func _on_entity_arrived() -> void:
	record_event("entity_arrived", {"blinks": GameState.blink_count})
	history.bump("entity_arrivals")
	if not _pt.is_empty():
		_pt["outcome"] = "entity_arrived"
		_pt["closest"] = 1.0
	narrative("entity_encounter", {"event": "arrived", "blinks": GameState.blink_count}, "", 0.7, true)


func _on_state_reset() -> void:
	var outcome := str(_pt.get("outcome", ""))
	end_playthrough(outcome if outcome != "" else "restarted")
	start_playthrough()


func note_memory_in_playthrough() -> void:
	if not _pt.is_empty():
		_pt["memories"] = int(_pt.get("memories", 0)) + 1
		data.meta["open_playthrough"] = _pt


func session_count() -> int:
	return int(data.get("sessions", 0))


# --- Progression ----------------------------------------------------------------------

func progress_score() -> float:
	return progression.score(history.counters()) if history else 0.0


func stage_index() -> int:
	return _stage_index


func current_stage() -> NarrativeStage:
	return progression.stage(_stage_index)


## Dev panel: change the stage of the current playthrough (-1 = from history).
func set_stage_override(i: int) -> void:
	stage_override = i
	_stage_index = clampi(i if i >= 0 else progression.index_for(progress_score()), 0, maxi(0, progression.stages.size() - 1))


func reference_chance() -> float:
	return reference_override if reference_override >= 0.0 else current_stage().voice_reference_chance


func effects_enabled() -> bool:
	return narrative_effects_enabled


# --- Narrative records ------------------------------------------------------------------

## Record a narrative event. `key` makes it idempotent; `critical` writes now.
func narrative(kind: String, record_data: Dictionary = {}, key: String = "", salience: float = -1.0,
		critical: bool = false) -> String:
	if history == null:
		return ""
	var known := key != "" and history.has_key(key)
	var id := history.add(kind, record_data, key, salience)
	if id == "" or known:
		return id
	_mark_dirty(critical)
	narrative_recorded.emit(history.get_record(id))
	return id


## A newly formed memory: its validated specification (`base`), what was built
## (`final`, after contamination), the injected fragments and where it came
## from (`origin`: source, ref, description_record, reconstruct). Returns the
## record id; a duplicate (same phone ref, or the same spec again in this
## playthrough) returns the existing record.
## `extra` is merged into the record's data (Milestone 7: the Voice Council's
## "authored" and "struck" lists).
func record_memory_formed(base: Dictionary, final: Dictionary, injected: Array, origin: Dictionary = {},
		world_id: String = "", extra: Dictionary = {}) -> String:
	var key := ""
	if str(origin.get("reconstruct", "")) != "":
		key = "mem:rebuild:%s:%s" % [origin.reconstruct, playthrough_id]
	elif str(origin.get("ref", "")) != "":
		key = "mem:ref:%s" % origin.ref
	else:
		key = "mem:%d:%s" % [hash(JSON.stringify(base)), playthrough_id]
	if history.has_key(key):
		return history.d.keys[key]
	var rec := {
		"title": str(base.get("title", "")).left(80),
		"layout": str((base.get("layout", {}) as Dictionary).get("kind", "")) if base.get("layout") is Dictionary else "",
		"mood": str(base.get("mood", "")),
		"source": str(origin.get("source", "manual")).left(40),
		"description_record": str(origin.get("description_record", "")),
		"reconstructed_from": str(origin.get("reconstruct", "")),
		"world_id": world_id,
		"spec": final,
		"injected": injected,
		"fragments": [],
	}
	rec.merge(extra, true)
	if not injected.is_empty():
		rec["base_spec"] = base
	var id := history.add("memory_formed", rec, key)
	if id == "":
		return ""
	history.update_data(id, {"fragments": FragmentExtractor.extract(base, id)})
	if str(origin.get("reconstruct", "")) == "":
		history.bump("memories_formed")
		if str(origin.get("source", "")) != "simulated":
			note_memory_in_playthrough()
	_mark_dirty(true)
	narrative_recorded.emit(history.get_record(id))
	return id


func memory_titles(n: int = 4) -> Array:
	var out: Array = []
	for r: Dictionary in history.memories().slice(-n):
		out.append(str(r.data.get("title", "")))
	return out


func phone_descriptions(n: int = 3) -> Array:
	var out: Array = []
	for r: Dictionary in history.of_kind("phone_description").slice(-n):
		out.append(str(r.data.get("text", "")))
	return out


## Fragments of earlier playthroughs' memories for a validated spec (see ContaminationPlanner).
func plan_contamination(spec: Dictionary, forced: bool = false) -> Dictionary:
	if not forced and not narrative_effects_enabled:
		return {"spec": spec, "injected": [], "reason": "narrative effects disabled"}
	return ContaminationPlanner.plan(spec, history, current_stage(), playthrough_id, forced)


## Dev / tests: add one synthetic past playthrough in which `spec` (validated)
## was formed and its most distinctive object touched, so later progression
## stages can be tried without many complete playthroughs. Records are tagged
## synthetic. Returns the memory record id.
func simulate_playthrough(spec: Dictionary, outcome: String = "quit", touch: bool = true) -> String:
	var real := playthrough_id
	var sim := "sim-" + NarrativeHistory._hex(8)
	playthrough_id = sim
	history.playthrough = sim
	var rid := record_memory_formed(spec, spec, [], {"source": "simulated"})
	history.update_data(rid, {"synthetic": true})
	var frags: Array = history.get_record(rid).get("data", {}).get("fragments", [])
	if touch:
		for f: Dictionary in frags:
			if f.type == "object":
				narrative("memory_interaction", {"memory_record": rid, "title": str(spec.get("title", "")),
					"kind": f.payload.kind, "label": f.label, "action": "inspect", "uses": 1, "synthetic": true})
				break
	if outcome == "entity_arrived":
		history.bump("entity_arrivals")
	narrative("playthrough_ended", {"outcome": outcome, "blinks": randi_range(8, 30), "shifts": randi_range(3, 12),
		"closest": 1.0 if outcome == "entity_arrived" else randf_range(0.3, 0.8), "watch": true, "memories": 1,
		"meaningful": true, "synthetic": true}, "end:" + sim)
	history.bump("playthroughs_completed")
	playthrough_id = real
	history.playthrough = real
	_mark_dirty(true)
	return rid


# --- Legacy API (Milestones 1–4) ---------------------------------------------------------

func record_event(kind: String, payload: Dictionary = {}) -> void:
	var events: Array = data.get("events", [])
	events.append({
		"kind": kind,
		"session": session_count(),
		"time": Time.get_unix_time_from_system(),
		"payload": payload,
	})
	while events.size() > MAX_EVENTS:
		events.pop_front()
	data["events"] = events
	_mark_dirty(false)


func events_of_kind(kind: String) -> Array:
	return (data.get("events", []) as Array).filter(func(e: Dictionary) -> bool: return e.get("kind") == kind)


## Namespaced memory: each AI voice agent gets its own namespace.
func remember(space_name: String, key: String, value: Variant) -> void:
	var spaces: Dictionary = data.get("namespaces", {})
	var space: Dictionary = spaces.get(space_name, {})
	space[key] = value
	spaces[space_name] = space
	data["namespaces"] = spaces
	_mark_dirty(false)


func recall(space_name: String, key: String, default: Variant = null) -> Variant:
	var spaces: Dictionary = data.get("namespaces", {})
	var space: Dictionary = spaces.get(space_name, {})
	return space.get(key, default)


## Milestone 2 API: a generated spec with no further context.
func add_generated_memory(spec: Dictionary) -> void:
	record_memory_formed(spec, spec, [], {"source": "legacy_api"})


# --- Erase -----------------------------------------------------------------------------

## Forget the narrative: every record, description, generated memory, legacy
## event and voice namespace (except KEEP_ON_ERASE), plus backups and
## quarantined copies. Settings are not touched. The current playthrough
## continues as a first one.
func erase_narrative() -> void:
	var kept := {}
	for space: String in KEEP_ON_ERASE:
		for key: String in KEEP_ON_ERASE[space]:
			var v: Variant = recall(space, key)
			if v != null:
				if not kept.has(space):
					kept[space] = {}
				kept[space][key] = v
	var erased_at := Time.get_unix_time_from_system()
	delete_files(_path, true)
	data = NarrativeSchema.empty_store()
	data.namespaces = kept
	data.meta["erased_at"] = erased_at
	data["sessions"] = 1
	history = NarrativeHistory.new(data.narrative)
	history.session_id = session_id
	history.session = 1
	_pt = {}
	stage_override = -1
	start_playthrough()
	flush()
	narrative_erased.emit()


func erased_at() -> float:
	return float(data.meta.get("erased_at", 0.0))


# --- Files -----------------------------------------------------------------------------

func load_store() -> void:
	load_notes = []
	loaded_from = "fresh"
	data = {}
	_readonly = false
	var sources := [[_path, "store"], [_bak_path(_path), "backup"], [_path + ".tmp", "tmp"]]
	var failed := false
	for src: Array in sources:
		var p: String = src[0]
		if not FileAccess.file_exists(p):
			continue
		var text := FileAccess.get_file_as_string(p)
		# JSON.new().parse() reports a damaged file through its result instead
		# of logging an engine error: recovery is the expected path here.
		var json := JSON.new()
		var parsed: Variant = json.data if text != "" and json.parse(text) == OK else null
		var notes: Array = []
		var version := int(parsed.get("version", 0)) if parsed is Dictionary and (parsed.get("version") is float or parsed.get("version") is int) else 0
		if version > SCHEMA_VERSION and src[1] == "store":
			push_warning("MemoryStore: %s was written by a newer version (v%d); it is kept and not overwritten." % [p, version])
			_readonly = true
		var migrated := NarrativeSchema.migrate(parsed, notes)
		load_notes.append_array(notes.map(func(n: Variant) -> String: return "%s: %s" % [src[1], n]))
		if migrated.is_empty():
			failed = true
			if src[1] == "store" and not _readonly:
				_quarantine(p)
			continue
		if version == 1 and src[1] == "store":
			_copy(p, _path.get_basename() + ".v1.json")
		data = migrated
		loaded_from = src[1]
		break
	if data.is_empty():
		data = NarrativeSchema.empty_store()
		if failed:
			loaded_from = "fresh_after_error"
	if failed or loaded_from in ["backup", "tmp"]:
		push_warning("MemoryStore: store at %s was unreadable; loaded from %s (%s)." % [_path, loaded_from, "; ".join(PackedStringArray(load_notes.slice(0, 3)))])
	history = NarrativeHistory.new(data.narrative)
	if loaded_from == "store":
		_copy(_path, _bak_path(_path))
	if loaded_from != "store":
		_mark_dirty(true)


func save_store() -> void:
	_dirty = true
	flush()


## Write now if anything changed: <path>.tmp, then rename over <path>.
func flush() -> void:
	if not _dirty or _readonly:
		return
	_dirty = false
	var tmp := _path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_warning("MemoryStore: cannot write %s (%s)" % [tmp, FileAccess.get_open_error()])
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.flush()
	f.close()
	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(_path))
	if err != OK:
		push_warning("MemoryStore: cannot replace %s (%s); the new data stays in %s." % [_path, error_string(err), tmp])


func _mark_dirty(critical: bool) -> void:
	_dirty = true
	if critical:
		flush()
	elif _flush_due <= Time.get_ticks_msec():
		_flush_due = Time.get_ticks_msec() + int(WRITE_DELAY * 1000.0)


func _bak_path(p: String) -> String:
	return p.get_basename() + ".bak.json"


func _quarantine(p: String) -> void:
	var to := "%s.corrupt-%d.json" % [p.get_basename(), int(Time.get_unix_time_from_system())]
	_copy(p, to)
	load_notes.append("unreadable store kept as %s" % to.get_file())


func _copy(from: String, to: String) -> void:
	DirAccess.copy_absolute(ProjectSettings.globalize_path(from), ProjectSettings.globalize_path(to))


## Delete the store at `p` and every file derived from it (backup, tmp,
## migration copy, quarantined copies). `keep_main` leaves <p> itself (it is
## rewritten right after).
static func delete_files(p: String, keep_main: bool = false) -> void:
	var dir_path := p.get_base_dir()
	var stem := p.get_file().get_basename()
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for f in dir.get_files():
		if f == p.get_file():
			if not keep_main:
				dir.remove(f)
		elif f.begins_with(stem + ".") and (f.ends_with(".json") or f.ends_with(".tmp")):
			dir.remove(f)


## Tests: switch to another store file (optionally wiped), as on a new launch.
func open_store(p: String, wipe: bool = false) -> void:
	shutdown()
	_path = p
	if wipe:
		delete_files(p)
	load_store()
	begin_session()


## Tests: the application closes and starts again (same file).
func simulate_restart() -> void:
	shutdown()
	load_store()
	begin_session()
