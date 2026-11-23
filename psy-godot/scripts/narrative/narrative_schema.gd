class_name NarrativeSchema
extends RefCounted
## Structure of the persistent store (user://memories.json) and of the
## narrative records inside it. Everything read from disk passes through
## migrate() + validate_record(): unknown or malformed records are dropped one
## by one, never the whole history, and a file from a newer game version is
## refused rather than overwritten.
##
## Store v2:
## {
##   "version": 2,
##   "created": unix, "sessions": int,
##   "events": [ {kind, session, time, payload} ],      legacy event ring (v1 API)
##   "namespaces": { "<agent or system>": { key: value } },
##   "narrative": {
##     "records": [ record ],                           oldest first
##     "keys": { idempotency key: record id },
##     "counters": { playthroughs_completed, memories_formed, echoes_noticed,
##                   entity_arrivals, sessions_started, ... },
##   },
##   "meta": { "open_playthrough": {...} | {}, "erased_at": unix, "last_session_id": str }
## }
##
## Record (schema 1):
## { "id", "schema": 1, "kind", "t": unix, "session_id", "session": int,
##   "playthrough", "key"?, "salience": 0..1, "data": {...} }

const STORE_VERSION := 2
const RECORD_VERSION := 1
const MAX_RECORDS := 600
## Memory records beyond this many (newest first) keep their summary and
## fragments but drop the full specifications.
const MAX_FULL_SPECS := 40
const MAX_KEYS := 1200
const MAX_LEGACY_EVENTS := 256
const MAX_TEXT := 600
const MAX_DATA_BYTES := 4096
const MAX_MEMORY_BYTES := 160 * 1024

## kind -> default salience. Anything else is rejected.
const KINDS := {
	"session_started": 0.05,
	"playthrough_started": 0.05,
	"playthrough_ended": 0.5,
	"phone_description": 0.9,
	"phone_decision": 0.35,
	"memory_formed": 0.8,
	"memory_entered": 0.4,
	"memory_interaction": 0.55,
	"memory_deteriorated": 0.3,
	"memory_collapsed": 0.45,
	"voice_line": 0.3,
	"entity_encounter": 0.6,
	"watch_wound": 0.2,
	"room_trace": 0.4,
	"echo_noticed": 0.85,
	"store_recovered": 0.0,
	# Milestone 8: a memory district left to crumble in the Imagined City.
	"district_crumbled": 0.5,
}
## Per-kind caps (oldest dropped first) so chatty kinds cannot push the
## important ones out.
const KIND_CAPS := {
	"session_started": 60, "playthrough_started": 60, "voice_line": 60, "memory_deteriorated": 60,
	"phone_decision": 60, "memory_interaction": 160, "room_trace": 40, "memory_entered": 60,
	"entity_encounter": 60, "watch_wound": 40, "store_recovered": 10, "district_crumbled": 40,
}
## Kinds kept preferentially when the total cap is reached.
const KEEP_KINDS := ["memory_formed", "phone_description", "echo_noticed", "playthrough_ended"]


static func empty_store() -> Dictionary:
	return {
		"version": STORE_VERSION,
		"created": Time.get_unix_time_from_system(),
		"sessions": 0,
		"events": [],
		"namespaces": {},
		"narrative": empty_narrative(),
		"meta": {"open_playthrough": {}, "erased_at": 0.0, "last_session_id": ""},
	}


static func empty_narrative() -> Dictionary:
	return {"records": [], "keys": {}, "counters": {}}


## Parsed JSON -> a normalised v2 store, or {} if it cannot be used (not a
## dictionary, unknown or future version). `notes` collects what was fixed.
static func migrate(raw: Variant, notes: Array) -> Dictionary:
	if not raw is Dictionary:
		notes.append("not a JSON object")
		return {}
	var d: Dictionary = raw
	var v := int(d.get("version", 0)) if (d.get("version") is float or d.get("version") is int) else 0
	if v == 1:
		d = _v1_to_v2(d, notes)
		v = STORE_VERSION
	if v != STORE_VERSION:
		notes.append("unsupported store version %s" % str(d.get("version")))
		return {}
	return normalize(d, notes)


## Coerce every field of a v2 store to the expected type, dropping what does not fit.
static func normalize(d: Dictionary, notes: Array) -> Dictionary:
	var out := empty_store()
	out.created = _num(d.get("created"), out.created)
	out.sessions = maxi(0, int(_num(d.get("sessions"), 0)))
	var events: Array = []
	for e: Variant in (d.get("events") if d.get("events") is Array else []):
		if e is Dictionary and e.get("kind") is String:
			events.append(e)
	out.events = events.slice(-MAX_LEGACY_EVENTS)
	var spaces: Dictionary = {}
	if d.get("namespaces") is Dictionary:
		for k: Variant in d.namespaces:
			if k is String and d.namespaces[k] is Dictionary:
				spaces[k] = d.namespaces[k]
	out.namespaces = spaces
	var nar: Dictionary = d.get("narrative") if d.get("narrative") is Dictionary else {}
	var records: Array = []
	var ids := {}
	var dropped := 0
	for r: Variant in (nar.get("records") if nar.get("records") is Array else []):
		var clean := validate_record(r)
		if clean.is_empty() or ids.has(clean.id):
			dropped += 1
			continue
		ids[clean.id] = true
		records.append(clean)
	if dropped > 0:
		notes.append("%d invalid narrative record(s) dropped" % dropped)
	var keys := {}
	if nar.get("keys") is Dictionary:
		for k: Variant in nar.keys:
			if k is String and nar.keys[k] is String and ids.has(nar.keys[k]):
				keys[k] = nar.keys[k]
	var counters := {}
	if nar.get("counters") is Dictionary:
		for k: Variant in nar.counters:
			if k is String and (nar.counters[k] is float or nar.counters[k] is int):
				counters[k] = maxi(0, int(nar.counters[k]))
	out.narrative = {"records": records, "keys": keys, "counters": counters}
	var meta: Dictionary = d.get("meta") if d.get("meta") is Dictionary else {}
	out.meta = {
		"open_playthrough": meta.get("open_playthrough") if meta.get("open_playthrough") is Dictionary else {},
		"erased_at": _num(meta.get("erased_at"), 0.0),
		"last_session_id": str(meta.get("last_session_id", "")).left(64),
	}
	return out


## A sanitised copy of one record, or {} if it is unusable.
static func validate_record(r: Variant) -> Dictionary:
	if not r is Dictionary:
		return {}
	var kind: Variant = r.get("kind")
	var id: Variant = r.get("id")
	if not (kind is String and KINDS.has(kind)) or not (id is String) or (id as String).is_empty() or (id as String).length() > 64:
		return {}
	if not r.get("data", {}) is Dictionary:
		return {}
	var schema := int(_num(r.get("schema"), RECORD_VERSION))
	if schema < 1 or schema > RECORD_VERSION:
		return {}
	var data: Dictionary = r.get("data", {})
	var limit := MAX_MEMORY_BYTES if kind == "memory_formed" else MAX_DATA_BYTES
	if JSON.stringify(data).length() > limit:
		return {}
	var out := {
		"id": id,
		"schema": schema,
		"kind": kind,
		"t": _num(r.get("t"), 0.0),
		"session_id": str(r.get("session_id", "")).left(64),
		"session": maxi(0, int(_num(r.get("session"), 0))),
		"playthrough": str(r.get("playthrough", "")).left(64),
		"salience": clampf(_num(r.get("salience"), KINDS[kind]), 0.0, 1.0),
		"data": data,
	}
	if r.get("key") is String and (r.key as String).length() <= 200 and r.key != "":
		out["key"] = r.key
	return out


static func _num(v: Variant, fallback: float) -> float:
	return float(v) if (v is float or v is int) else fallback


# --- v1 -> v2 -----------------------------------------------------------------------

## v1 (Milestones 1–4) kept generated specs in a flat list and the last
## phone answers in the voice/system namespace. They become records so the
## history starts with what the player already did.
static func _v1_to_v2(d: Dictionary, notes: Array) -> Dictionary:
	var out := empty_store()
	out.sessions = maxi(0, int(_num(d.get("sessions"), 0)))
	out.events = (d.get("events") if d.get("events") is Array else []).slice(-MAX_LEGACY_EVENTS)
	out.namespaces = d.get("namespaces") if d.get("namespaces") is Dictionary else {}
	var records: Array = []
	var counters := {"memories_formed": 0, "entity_arrivals": 0, "playthroughs_completed": 0, "sessions_started": out.sessions}
	var loaded_times := {}
	for e: Variant in out.events:
		if e is Dictionary and e.get("kind") == "memory_loaded" and e.get("payload") is Dictionary:
			loaded_times[str(e.payload.get("title", ""))] = _num(e.get("time"), 0.0)
		elif e is Dictionary and e.get("kind") == "entity_arrived":
			counters.entity_arrivals += 1
	var n := 0
	var specs: Array = d.get("generated_memories") if d.get("generated_memories") is Array else []
	for spec: Variant in specs.slice(-MAX_FULL_SPECS):
		if not (spec is Dictionary and spec.get("title") is String and spec.get("objects") is Array):
			continue
		n += 1
		var title: String = spec.title
		records.append({
			"id": "legacy-m%03d" % n, "schema": RECORD_VERSION, "kind": "memory_formed",
			"t": loaded_times.get(title, 0.0), "session_id": "legacy", "session": 0, "playthrough": "legacy",
			"salience": KINDS.memory_formed,
			"data": {"title": title.left(80), "layout": str((spec.get("layout", {}) as Dictionary).get("kind", "")) if spec.get("layout") is Dictionary else "",
				"source": "migrated", "spec": spec, "base_spec": spec,
				"fragments": FragmentExtractor.extract(spec, "legacy-m%03d" % n), "injected": []},
		})
	var answers: Variant = (out.namespaces.get("voice/system", {}) as Dictionary).get("previous_answers", []) \
			if out.namespaces.get("voice/system") is Dictionary else []
	var a := 0
	for ans: Variant in (answers if answers is Array else []):
		if ans is String and ans.strip_edges() != "":
			a += 1
			records.append({"id": "legacy-p%03d" % a, "schema": RECORD_VERSION, "kind": "phone_description", "t": 0.0,
				"session_id": "legacy", "session": 0, "playthrough": "legacy", "salience": KINDS.phone_description,
				"data": {"text": TextUtil.scrub_private(ans).left(MAX_TEXT), "medium": "unknown", "agent": "", "ref": ""}})
	# v1 cannot tell real playthroughs from automated test runs (they shared the
	# file), so progression restarts conservatively: at most the "residue" stage.
	# The imported records still feed the voices and contamination.
	counters.playthroughs_completed = 1 if (n > 0 or out.sessions > 1) else 0
	counters.memories_formed = mini(n, 2)
	counters["migrated_memories"] = n
	out.narrative = {"records": records, "keys": {}, "counters": counters}
	notes.append("migrated v1 store: %d memories, %d descriptions" % [n, a])
	return out
