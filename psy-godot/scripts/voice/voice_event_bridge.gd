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
	GameState.state_reset.connect(_on_reset)
	if memory_system:
		memory_system.memory_loaded.connect(_on_memory_loaded)
		memory_system.memory_entered.connect(_on_memory_entered)
		memory_system.memory_collapsed.connect(_on_memory_collapsed)
		memory_system.echo_noticed.connect(_on_echo)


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
	var detail := "The listener blinked and is now in the stormy prairie at night, the figure somewhere in the grass." if to == "plains" \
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
	if _now() - _last_interaction < (system.config.interaction_throttle if system and system.config else 12.0):
		return
	_last_interaction = _now()
	var detail := "The listener touched the %s." % subject.to_lower()
	if text != "":
		detail += " (%s)" % text.left(140)
	_send("interaction", detail, {"subject": subject.left(60)})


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
	_send("memory_formed", "A new memory has formed: \"%s\". The landscape painting in the bedroom now leads into it." % world.spec.title(),
		{"title": world.spec.title()})
	if world.instability and not world.instability.level_changed.is_connected(_on_instability):
		world.instability.level_changed.connect(_on_instability.bind(world))


func _on_memory_entered(world: MemoryWorld) -> void:
	var mood := str(world.spec.data.get("mood", ""))
	_send("memory_entered", "The listener stepped through the painting into a memory: \"%s\"%s." % [world.spec.title(),
		(", which feels " + mood) if mood != "" else ""], {"title": world.spec.title(), "layout": world.spec.layout_kind()})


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
