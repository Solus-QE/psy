extends Node
## Persistent memory across sessions (autoload "MemoryStore").
##
## Milestone 1 scope: a small JSON store in user:// that survives restarts.
## It records sessions and key events now, and exposes namespaced key/value
## memory that future VoiceAgents and generated memories will use. Gameplay
## does not read from it yet.
##
## Schema v1:
## {
##   "version": 1,
##   "sessions": int,
##   "events": [ {kind, session, time, payload} ],
##   "namespaces": { "<agent or system>": { key: value } },
##   "generated_memories": [ MemorySpec.to_dict() ]
## }

const SAVE_PATH := "user://memories.json"
const TEST_SAVE_PATH := "user://memories_test.json"
const SCHEMA_VERSION := 1
const MAX_EVENTS := 256

var data: Dictionary = {}
var _path: String = SAVE_PATH


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if "--smoke-test" in args or "--memory-test" in args or "--voice-test" in args:
		_path = TEST_SAVE_PATH
	load_store()
	data["sessions"] = int(data.get("sessions", 0)) + 1
	record_event("session_started")
	GameState.watch_activated.connect(func() -> void: record_event("watch_activated"))
	GameState.entity_arrived.connect(func() -> void:
		record_event("entity_arrived", {"blinks": GameState.blink_count}))


func session_count() -> int:
	return int(data.get("sessions", 0))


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
	save_store()


func events_of_kind(kind: String) -> Array:
	return (data.get("events", []) as Array).filter(func(e: Dictionary) -> bool: return e.get("kind") == kind)


## Namespaced memory: each AI voice agent gets its own namespace.
func remember(space_name: String, key: String, value: Variant) -> void:
	var spaces: Dictionary = data.get("namespaces", {})
	var space: Dictionary = spaces.get(space_name, {})
	space[key] = value
	spaces[space_name] = space
	data["namespaces"] = spaces
	save_store()


func recall(space_name: String, key: String, default: Variant = null) -> Variant:
	var spaces: Dictionary = data.get("namespaces", {})
	var space: Dictionary = spaces.get(space_name, {})
	return space.get(key, default)


func add_generated_memory(spec: Dictionary) -> void:
	var list: Array = data.get("generated_memories", [])
	list.append(spec)
	data["generated_memories"] = list
	save_store()


func load_store() -> void:
	data = _empty()
	if not FileAccess.file_exists(_path):
		return
	var text := FileAccess.get_file_as_string(_path)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary and int(parsed.get("version", 0)) == SCHEMA_VERSION:
		data.merge(parsed, true)
	else:
		push_warning("MemoryStore: unreadable or outdated store at %s, starting fresh." % _path)


func save_store() -> void:
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f == null:
		push_warning("MemoryStore: cannot write %s (%s)" % [_path, FileAccess.get_open_error()])
		return
	f.store_string(JSON.stringify(data, "\t"))


func _empty() -> Dictionary:
	return {
		"version": SCHEMA_VERSION,
		"sessions": 0,
		"events": [],
		"namespaces": {},
		"generated_memories": [],
	}
