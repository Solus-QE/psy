class_name VoiceCouncil
extends RefCounted
## The game's record of each Voice Council (Milestone 7): what every voice
## proposed for a forming memory, what was struck, and whether it is done.
## Fed by the backends' council_event items (director or offline).
##
##   open(id)           a council is starting
##   on_item(item)      a contribution / strike / done arrived
##   accepted(id)       what goes into the memory: the final list once done,
##                      otherwise everything heard so far minus what was struck

const MAX_SESSIONS := 12

var sessions: Dictionary = {} # id -> {contributions, struck, done, members, final, started}
var _counter: int = 0


func new_id() -> String:
	_counter += 1
	return "gc%d-%d" % [Time.get_unix_time_from_system() as int % 1000000, _counter]


func open(id: String) -> void:
	if sessions.has(id):
		return
	sessions[id] = {"contributions": [], "struck": [], "done": false, "members": [], "final": [],
		"started": Time.get_ticks_msec() / 1000.0}
	while sessions.size() > MAX_SESSIONS:
		sessions.erase(sessions.keys()[0])


func on_item(item: Dictionary) -> void:
	var id := str(item.get("council_id", ""))
	if id == "":
		return
	open(id)
	var s: Dictionary = sessions[id]
	match str(item.get("event", "")):
		"contribution":
			if item.get("contribution") is Dictionary:
				(s.contributions as Array).append(item.contribution)
		"strike":
			if item.get("strike") is Dictionary:
				(s.struck as Array).append(item.strike)
		"done":
			s.done = true
			s.final = item.get("contributions", []) if item.get("contributions") is Array else []
			if item.get("struck") is Array:
				s.struck = item.struck
			if item.get("members") is Array:
				s.members = item.members


func is_done(id: String) -> bool:
	return bool(sessions.get(id, {}).get("done", false))


func accepted(id: String) -> Array:
	var s: Dictionary = sessions.get(id, {})
	if s.is_empty():
		return []
	if bool(s.done):
		return (s.final as Array).duplicate(true)
	var struck := {}
	for x: Dictionary in s.struck:
		struck[str(x.get("target", ""))] = true
	return (s.contributions as Array).filter(func(c: Dictionary) -> bool: return not struck.has(str(c.get("id", "")))).duplicate(true)


func struck(id: String) -> Array:
	return (sessions.get(id, {}).get("struck", []) as Array).duplicate(true)
