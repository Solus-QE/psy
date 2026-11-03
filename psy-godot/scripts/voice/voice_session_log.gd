class_name VoiceSessionLog
extends RefCounted
## In-session structured log of everything the voice system did: world events
## sent, lines heard (who, to whom, delivery, source, audio), conversations,
## calls and errors. The F7 panel and tests read it. Persistent memory across
## restarts is the director's PersistentMemory + MemoryStore "voice/*"
## namespaces; export() is the hook for a later milestone.

signal added(entry: Dictionary)

const MAX_ENTRIES := 400

var entries: Array[Dictionary] = []
var counts: Dictionary = {}


func add(kind: String, text: String, data: Dictionary = {}) -> Dictionary:
	var e := {"t": Time.get_ticks_msec() / 1000.0, "kind": kind, "text": text, "data": data}
	entries.append(e)
	counts[kind] = int(counts.get(kind, 0)) + 1
	if entries.size() > MAX_ENTRIES:
		entries.pop_front()
	added.emit(e)
	return e


func of_kind(kind: String) -> Array[Dictionary]:
	return entries.filter(func(e: Dictionary) -> bool: return e.kind == kind)


func export() -> Array:
	return entries.map(func(e: Dictionary) -> Dictionary: return e.duplicate(true))
