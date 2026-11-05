class_name NarrativeHistory
extends RefCounted
## The persistent narrative: structured records of what happened across every
## playthrough. Lives inside MemoryStore.data.narrative (one JSON file, one
## owner); MemoryStore saves it. Pure logic, no nodes, so it is unit-testable.
##
## add() is idempotent on `key`: a retried backend request or a real-phone
## result delivered twice returns the existing record instead of a duplicate.
## Counters (playthroughs completed, memories formed...) are kept apart from
## the records so progression survives pruning.

## The underlying dictionary {records, keys, counters} (shared with MemoryStore.data).
var d: Dictionary
var session_id: String = ""
var session: int = 0
var playthrough: String = ""
var _seq: int = 0


func _init(p_d: Dictionary = {}) -> void:
	d = p_d
	if not d.get("records") is Array:
		d["records"] = []
	if not d.get("keys") is Dictionary:
		d["keys"] = {}
	if not d.get("counters") is Dictionary:
		d["counters"] = {}


func records() -> Array:
	return d.records


func size() -> int:
	return (d.records as Array).size()


# --- Writing --------------------------------------------------------------------------

## Append a record. Returns its id, or the existing id if `key` was seen before,
## or "" if the record is invalid.
func add(kind: String, data: Dictionary = {}, key: String = "", salience: float = -1.0) -> String:
	if key != "" and (d.keys as Dictionary).has(key):
		return d.keys[key]
	if not NarrativeSchema.KINDS.has(kind):
		push_warning("NarrativeHistory: unknown record kind '%s'." % kind)
		return ""
	_seq += 1
	var rec := {
		"id": "%s-%04d-%s" % [session_id.right(12) if session_id != "" else "x", _seq, _hex(4)],
		"schema": NarrativeSchema.RECORD_VERSION,
		"kind": kind,
		"t": Time.get_unix_time_from_system(),
		"session_id": session_id,
		"session": session,
		"playthrough": playthrough,
		"salience": NarrativeSchema.KINDS[kind] if salience < 0.0 else clampf(salience, 0.0, 1.0),
		"data": data,
	}
	if key != "":
		rec["key"] = key
	var clean := NarrativeSchema.validate_record(rec)
	if clean.is_empty():
		push_warning("NarrativeHistory: rejected an oversized or malformed '%s' record." % kind)
		return ""
	(d.records as Array).append(clean)
	if key != "":
		d.keys[key] = clean.id
	_prune(kind)
	return clean.id


func has_key(key: String) -> bool:
	return (d.keys as Dictionary).has(key)


func get_record(id: String) -> Dictionary:
	for r: Dictionary in d.records:
		if r.id == id:
			return r
	return {}


## Merge fields into an existing record's data (e.g. a memory's peak decay).
func update_data(id: String, fields: Dictionary) -> bool:
	var r := get_record(id)
	if r.is_empty():
		return false
	(r.data as Dictionary).merge(fields, true)
	return true


func bump(counter: String, by: int = 1) -> int:
	var c: Dictionary = d.counters
	c[counter] = int(c.get(counter, 0)) + by
	return c[counter]


func counter(counter_name: String) -> int:
	return int((d.counters as Dictionary).get(counter_name, 0))


func counters() -> Dictionary:
	return d.counters


func _prune(kind: String) -> void:
	var recs: Array = d.records
	var cap: int = NarrativeSchema.KIND_CAPS.get(kind, 0)
	if cap > 0:
		var n := 0
		for r: Dictionary in recs:
			if r.kind == kind:
				n += 1
		var i := 0
		while n > cap and i < recs.size():
			if recs[i].kind == kind:
				recs.remove_at(i)
				n -= 1
			else:
				i += 1
	var j := 0
	while recs.size() > NarrativeSchema.MAX_RECORDS and j < recs.size():
		if not recs[j].kind in NarrativeSchema.KEEP_KINDS:
			recs.remove_at(j)
		else:
			j += 1
	while recs.size() > NarrativeSchema.MAX_RECORDS:
		recs.remove_at(0)
	if kind == "memory_formed":
		var full := 0
		for k in range(recs.size() - 1, -1, -1):
			var r: Dictionary = recs[k]
			if r.kind != "memory_formed" or not (r.data as Dictionary).has("spec"):
				continue
			full += 1
			if full > NarrativeSchema.MAX_FULL_SPECS:
				r.data.erase("spec")
				r.data.erase("base_spec")
				r.data["spec_pruned"] = true
	# Keys of pruned records are kept (up to MAX_KEYS): a duplicate delivery of
	# an old event must still be recognised after the record itself is gone.
	if (d.keys as Dictionary).size() > NarrativeSchema.MAX_KEYS:
		var live := {}
		for r: Dictionary in recs:
			live[r.id] = true
		for k: String in (d.keys as Dictionary).keys():
			if not live.has(d.keys[k]):
				d.keys.erase(k)


static func _hex(n: int) -> String:
	var s := ""
	for i in n:
		s += "0123456789abcdef"[randi() % 16]
	return s


# --- Reading --------------------------------------------------------------------------

func of_kind(kind: String) -> Array:
	return (d.records as Array).filter(func(r: Dictionary) -> bool: return r.kind == kind)


func memories() -> Array:
	return of_kind("memory_formed")


## Memory records formed in another playthrough than `exclude_playthrough`, newest first.
func past_memories(exclude_playthrough: String) -> Array:
	var out := memories().filter(func(r: Dictionary) -> bool:
		return r.playthrough != exclude_playthrough and not (r.data.get("fragments", []) as Array).is_empty())
	out.reverse()
	return out


func recent(n: int = 20, kind: String = "") -> Array:
	var src: Array = d.records if kind == "" else of_kind(kind)
	return src.slice(maxi(0, src.size() - n))


func for_session(sid: String) -> Array:
	return (d.records as Array).filter(func(r: Dictionary) -> bool: return r.session_id == sid)


func before_session(sid: String) -> Array:
	return (d.records as Array).filter(func(r: Dictionary) -> bool: return r.session_id != sid)


## How often the player touched each object of a memory: "<record_id>|<label>" -> count.
func touches() -> Dictionary:
	var out := {}
	for r: Dictionary in of_kind("memory_interaction"):
		var k := "%s|%s" % [str(r.data.get("memory_record", "")), str(r.data.get("label", ""))]
		out[k] = int(out.get(k, 0)) + int(r.data.get("uses", 1))
	for r: Dictionary in of_kind("echo_noticed"):
		var k := "%s|%s" % [str(r.data.get("source_record", "")), str(r.data.get("label", ""))]
		out[k] = int(out.get(k, 0)) + 1
	return out


## Repeated behaviour across playthroughs: [{id, text, count}] (most telling first).
func patterns() -> Array:
	var out: Array = []
	var let_ring := 0
	var answered := 0
	for r: Dictionary in of_kind("phone_decision"):
		match str(r.data.get("decision", "")):
			"let_ring": let_ring += 1
			"answered", "real_phone": answered += 1
	if let_ring >= 2 and let_ring > answered:
		out.append({"id": "lets_phone_ring", "count": let_ring, "text": "They let the telephone ring. %d times now." % let_ring})
	elif answered >= 3:
		out.append({"id": "always_answers", "count": answered, "text": "They always answer the telephone."})
	var layouts := {}
	var interiors := 0
	var mems := memories()
	for r: Dictionary in mems:
		var l := str(r.data.get("layout", ""))
		layouts[l] = int(layouts.get(l, 0)) + 1
		if MemorySchema.is_interior(l):
			interiors += 1
	if mems.size() >= 3:
		if interiors * 10 >= mems.size() * 8:
			out.append({"id": "describes_interiors", "count": interiors, "text": "Every place they describe has walls around it."})
		elif interiors * 10 <= mems.size() * 2:
			out.append({"id": "describes_open_places", "count": mems.size() - interiors, "text": "Every place they describe is open to the sky."})
	var taken := 0
	var kinds := {}
	for r: Dictionary in of_kind("memory_interaction"):
		if r.data.get("action") == "pick_up":
			taken += 1
		var k := str(r.data.get("kind", ""))
		kinds[k] = int(kinds.get(k, 0)) + 1
	if taken >= 2:
		out.append({"id": "takes_things", "count": taken, "text": "They take things that are not theirs."})
	var best := ""
	for k: String in kinds:
		if best == "" or kinds[k] > kinds[best]:
			best = k
	if best != "" and int(kinds[best]) >= 3:
		out.append({"id": "reaches_for_" + best, "count": kinds[best], "text": "They always reach for the %s." % best.replace("_", " ")})
	var arrivals := counter("entity_arrivals")
	if arrivals >= 2:
		out.append({"id": "reached_by_figure", "count": arrivals, "text": "The figure has reached them %d times." % arrivals})
	var quits := 0
	for r: Dictionary in of_kind("playthrough_ended"):
		if r.data.get("outcome") in ["quit", "interrupted"]:
			quits += 1
	if quits >= 3:
		out.append({"id": "leaves_early", "count": quits, "text": "They leave before the figure arrives. They always come back."})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.count) > int(b.count))
	return out


## Two separate pressures (0..1), kept for a later ending: what accumulates in
## memory, and how far the figure has come.
func pressures() -> Dictionary:
	var closest := 0.0
	for r: Dictionary in of_kind("playthrough_ended"):
		closest = maxf(closest, float(r.data.get("closest", 0.0)))
	return {
		"memory": clampf((counter("memories_formed") + 0.5 * counter("echoes_noticed")) / 12.0, 0.0, 1.0),
		"entity": clampf(counter("entity_arrivals") / 5.0 + 0.3 * closest, 0.0, 1.0),
	}


func export() -> Dictionary:
	return d.duplicate(true)
