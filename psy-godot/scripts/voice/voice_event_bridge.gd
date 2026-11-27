class_name VoiceEventBridge
extends Node
## Translates game signals into voice events. Read-only: it listens to
## GameState and MemorySystem and never changes game state. Noisy sources are
## throttled or reduced to threshold crossings so the voices (and the LLM
## budget) only react to things that matter.

var system: VoiceSystem
var memory_system: MemorySystem
var events_sent: int = 0
var _last_shift: float = -1e9
var _last_interaction: float = -1e9
var _last_activity: float = 0.0
var _idle_sent: int = 0
var _entity_band: int = 0
var _instability_band: int = 0
var _seen_plains: bool = false

const ENTITY_BANDS := [0.25, 0.5, 0.75, 0.9]
const INSTABILITY_BANDS := [0.3, 0.6, 0.85]


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_last_activity = _now()
	GameState.phase_changed.connect(_on_phase)
	GameState.watch_activated.connect(func() -> void:
		_send("watch_activated", "The listener wound the old wristwatch. Its hands now run backwards, and for the first time they can hear the voices."))
	GameState.world_changed.connect(_on_world_changed)
	GameState.entity_distance_changed.connect(_on_entity_distance)
	GameState.entity_arrived.connect(func() -> void: _send("entity_arrived", "The tall figure from the field is standing right in front of the listener."))
	GameState.player_interacted.connect(_on_interaction)
	GameState.relic_attuned.connect(_on_relic_attuned)
	GameState.ending_resolved.connect(_on_ending_resolved)
	GameState.state_reset.connect(_on_reset)
	if memory_system:
		memory_system.memory_loaded.connect(_on_memory_loaded)
		memory_system.memory_entered.connect(_on_memory_entered)
		memory_system.memory_collapsed.connect(_on_memory_collapsed)
		memory_system.echo_noticed.connect(_on_echo)
		memory_system.author_used.connect(_on_author_used)


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func note_activity() -> void:
	_last_activity = _now()


func _send(kind: String, detail: String, data: Dictionary = {}, importance: float = -1.0) -> void:
	if system == null:
		return
	events_sent += 1
	note_activity()
	system.post_event(kind, detail, data, importance)


func _on_reset() -> void:
	_entity_band = 0
	_instability_band = 0
	_idle_sent = 0
	_seen_plains = false


func _on_phase(phase: GameState.Phase) -> void:
	if phase == GameState.Phase.NORMAL:
		_send("session_started", "The listener has woken up in the Victorian bedroom. It is night.",
				{"session": MemoryStore.session_count()})


func _world_label(id: StringName) -> String:
	if id == GameState.WORLD_ROOM:
		return "room"
	if id == GameState.WORLD_PLAINS:
		return "plains"
	return "memory"


func _on_world_changed(world_id: StringName, previous: StringName) -> void:
	var to := _world_label(world_id)
	var from := _world_label(previous)
	if to == "memory" or (from == "memory" and to == "room"):
		return # memory_entered / memory_left cover these
	var first_plains := to == "plains" and not _seen_plains
	if to == "plains":
		_seen_plains = true
	if not first_plains and _now() - _last_shift < (system.config.world_shift_throttle if system and system.config else 20.0):
		return
	_last_shift = _now()
	var detail := "The listener blinked into the Switchboard Prairie at night; telephone poles and humming cables cross toward a lit booth while the Operator waits in the distance." if to == "plains" \
			else "The listener blinked back into the %s." % ("Victorian bedroom" if to == "room" else "memory")
	_send("world_shift", detail, {"from": from, "to": to, "blink_count": GameState.blink_count}, 0.6 if first_plains else -1.0)


func _on_entity_distance(_distance: float) -> void:
	var p := GameState.entity_proximity()
	var band := 0
	for i in ENTITY_BANDS.size():
		if p >= ENTITY_BANDS[i]:
			band = i + 1
	if band <= _entity_band:
		return
	_entity_band = band
	_send("entity_approach", "The figure in the field is closer: %d blinks from the listener." % GameState.blinks_remaining(),
		{"entity_distance": roundi(GameState.entity_distance), "blinks_remaining": GameState.blinks_remaining(),
			"proximity": snappedf(p, 0.01)}, 0.55 + 0.1 * band)


func _on_interaction(subject: String, text: String) -> void:
	var important := subject == "memory_core" or subject.begins_with("switchboard_")
	if not important and _now() - _last_interaction < (system.config.interaction_throttle if system and system.config else 12.0):
		return
	_last_interaction = _now()
	var detail := "The listener recovered the memory core: %s." % text.left(120) if subject == "memory_core" \
		else "The listener touched the %s." % subject.to_lower()
	if subject != "memory_core" and text != "":
		detail += " (%s)" % text.left(140)
	_send("interaction", detail, {"subject": subject.left(60)}, 0.78 if important else -1.0)


func _on_relic_attuned(agent_id: String, count: int) -> void:
	_last_interaction = _now()
	_send("interaction",
		"The listener attuned a crossed telephone relic in the Switchboard Prairie belonging to %s (%d of 3 voices reached)." % [agent_id, count],
		{"subject": "plains_relic", "agent_id": agent_id.left(40), "relic_count": count}, 0.72)


func _on_ending_resolved(outcome: StringName) -> void:
	var summary := "The switchboard confrontation ended: %s." % String(outcome)
	match outcome:
		&"switchboard_broken":
			summary = "The listener severed the master trunk cables at the prairie switchboard, cutting every trapped line free."
		&"escaped":
			summary = "The listener unhooked the receiver line at the prairie booth and broke free of the switchboard."
		&"submitted":
			summary = "The listener answered the main prairie line and surrendered their place onto the switchboard."
		&"caught":
			summary = "The Switchboard Operator reached the listener in the grass before the line could be cut."
	_send("custom", summary, {
		"outcome": String(outcome),
		"relics_attuned": GameState.plains_relics_attuned.size(),
		"cores_recovered": GameState.memory_cores_recovered.size(),
	}, 0.95)


## Milestone 5: the player touched something that came from an earlier
## playthrough's memory. Sent as an ordinary interaction (so the voices react
## in their own way), once per object, ahead of the interaction throttle.
func _on_echo(world: MemoryWorld, object: MemoryObject, echo: Dictionary) -> void:
	_last_interaction = _now()
	_send("interaction", "The listener touched the %s in \"%s\". It was in an earlier memory of theirs, \"%s\", and has followed them here." % [
		object.display_name.to_lower(), world.spec.title(), str(echo.get("title", ""))],
		{"subject": object.display_name.left(60), "echo_of": str(echo.get("title", "")).left(80)}, 0.65)


func _on_memory_loaded(world: MemoryWorld) -> void:
	_instability_band = 0
	if world.instability and not world.instability.level_changed.is_connected(_on_instability):
		world.instability.level_changed.connect(_on_instability.bind(world))
	if world.opening_memory:
		return
	# What it holds, so the voices can talk about it now rather than only once
	# the listener steps inside (Milestone 7), and what they added themselves.
	var summary: Dictionary = world.semantic_summary() if world.has_method("semantic_summary") else {}
	var objs: Array[String] = []
	for o: Variant in summary.get("notable_objects", []):
		if objs.size() < 6 and str(o).strip_edges() != "":
			objs.append(str(o).strip_edges())
	var added: Array[String] = []
	for a: Dictionary in memory_system.current_authored if memory_system else []:
		added.append("%s (%s)" % [str(a.get("label", "")), str(a.get("name", ""))])
	var mood := str(world.spec.data.get("mood", ""))
	var detail := "A new memory has formed: \"%s\"%s. The landscape painting in the bedroom now leads into it." % [
		world.spec.title(), (", " + mood) if mood != "" else ""]
	if not objs.is_empty():
		detail += " It holds: %s." % ", ".join(objs)
	if not added.is_empty():
		detail += " The voices added: %s." % ", ".join(added)
	_send("memory_formed", detail.left(300), {"title": world.spec.title(), "mood": mood,
		"notable_objects": ", ".join(objs).left(200), "added": ", ".join(added).left(200)})


## The listener touched something a voice added: that voice answers.
func _on_author_used(_world: MemoryWorld, _object: MemoryObject, author: Dictionary) -> void:
	if system == null:
		return
	note_activity()
	system.author_reaction(StringName(str(author.get("agent", ""))), str(author.get("label", "")), str(author.get("line", "")))


func _on_memory_entered(world: MemoryWorld) -> void:
	if world.opening_memory:
		note_activity()
		system.silence(MemoryWorld.OPENING_QUIET_SECONDS)
		if system.subtitles:
			system.subtitles.clear()
		await get_tree().create_timer(MemoryWorld.OPENING_QUIET_SECONDS, false).timeout
		if not is_instance_valid(world) or GameState.current_world != world.world_id:
			return
	var summary: Dictionary = world.semantic_summary() if world.has_method("semantic_summary") else {}
	var mood := str(summary.get("mood", world.spec.data.get("mood", "")))
	var zone_names: Array[String] = []
	var zones_raw: Variant = summary.get("zones", [])
	if zones_raw is Array:
		for z: Variant in zones_raw:
			var zs := str(z).strip_edges()
			if zs != "" and zone_names.size() < 4:
				zone_names.append(zs)
	var obj_names: Array[String] = []
	var objs_raw: Variant = summary.get("notable_objects", [])
	if objs_raw is Array:
		for o: Variant in objs_raw:
			var os := str(o).strip_edges()
			if os != "" and obj_names.size() < 6:
				obj_names.append(os)
	var core_name := str(summary.get("memory_core", world.memory_core_name))
	var parts: Array[String] = ["The listener stepped through the painting into a memory: \"%s\"%s." % [
		world.spec.title(), (", which feels " + mood) if mood != "" else ""]]
	if not zone_names.is_empty():
		parts.append("Areas visible inside: %s." % ", ".join(zone_names))
	if not obj_names.is_empty():
		parts.append("Notable details: %s." % ", ".join(obj_names))
	if core_name != "":
		parts.append("At its center sits the core object: %s." % core_name)
	_send("memory_entered", " ".join(parts), {
		"title": world.spec.title(),
		"layout": world.spec.layout_kind(),
		"mood": mood,
		"zones": zone_names,
		"notable_objects": obj_names,
		"memory_core": core_name,
	}, 0.72)


func _on_memory_collapsed(_id: StringName, reason: String) -> void:
	_send("memory_left", "The memory closed (%s) and the listener is back in the bedroom." % reason, {"reason": reason})


func _on_instability(level: float, world: MemoryWorld) -> void:
	var band := 0
	for i in INSTABILITY_BANDS.size():
		if level >= INSTABILITY_BANDS[i]:
			band = i + 1
	if band <= _instability_band:
		return
	_instability_band = band
	var stage := world.instability.stage_name() if world.instability else ""
	var merging := world.instability != null and world.instability.channel("merge") > 0.2
	var detail := "The memory \"%s\" is coming apart (%d%%, %s)." % [world.spec.title(), roundi(level * 100.0), stage.to_lower()]
	if merging:
		detail += " The listener's bedroom is appearing inside it: furniture, wallpaper, the clock."
	_send("memory_deteriorating", detail,
		{"level": snappedf(level, 0.01), "title": world.spec.title(), "stage": stage, "room_merging": merging}, 0.5 + 0.12 * band)


func _process(_delta: float) -> void:
	if system == null or system.config == null:
		return
	if not GameState.watch_active or GameState.is_ending() or get_tree().paused or system.is_on_phone():
		note_activity()
		return
	if _idle_sent < system.config.max_idle_events and _now() - _last_activity > system.config.idle_after:
		_idle_sent += 1
		_send("idle", "The listener has been standing still and quiet for a while.")
