class_name MemorySystem
extends Node
## Owns the currently loaded generated memory and connects it to the game.
##
##   load_spec(json or dict)  validate -> build -> register with WorldManager
##                            -> the landscape painting becomes a way in
##   enter()                  slow blink into the memory; it replaces the room
##                            on the room side of the blink loop
##   (blinking)               memory <-> plains, state preserved, entity advances
##   collapse                 instability maxed (or leave()): slow blink back to
##                            the Victorian room, room side restored, memory freed
##
## Memories cannot be entered while waking or in the ending; the ending's
## plains lockout is GameState's and is unchanged.

signal memory_loaded(world: MemoryWorld)
signal memory_load_failed(result: MemoryValidationResult)
signal memory_entered(world: MemoryWorld)
signal memory_collapsed(world_id: StringName, reason: String)
## The player used an object inside the memory (Milestone 5: narrative history).
signal object_interacted(world: MemoryWorld, object: MemoryObject, action: String)
## The object came from an earlier playthrough's memory (contamination).
signal echo_noticed(world: MemoryWorld, object: MemoryObject, echo: Dictionary)
## Milestone 7: the player used an object a voice added (the Voice Council).
signal author_used(world: MemoryWorld, object: MemoryObject, author: Dictionary)

const GROUP := &"memory_system"
const PORTAL_GROUP := &"memory_portal"
const EXAMPLES_DIR := "res://data/memories/examples"
const PORTAL_PROMPT := "Step into the painting"
const ZoneRoutes := preload("res://scripts/memory/build/memory_zone_routes.gd")

@export var world_manager: WorldManager
@export var blink_controller: BlinkController

## Optional instability profile used for newly built memories (tests, tuning).
var profile_override: MemoryInstabilityProfile
var current: MemoryWorld
var has_formed_memory: bool = false
var last_result: MemoryValidationResult
var _counter: int = 0
var _portals: Dictionary = {} # Interactable -> [prompt, message, altered_message]
var _glows: Array[Node] = []
var _pending_collapse: String = ""
## Milestone 5: carry fragments of earlier playthroughs' memories into new
## ones (ContaminationPlanner via MemoryStore). Off = build exactly the spec.
var contamination_enabled: bool = true
## Dev / tests: contaminate the next memory regardless of the stage's chance.
var force_contamination: bool = false
## Narrative record of the current memory, and what was injected into it.
var current_record_id: String = ""
var current_injected: Array = []
## Milestone 7: what the voices added to the current memory, and what they struck.
## [{agent, name, color, label, kind, entry_index, line, contribution_id}]
var current_authored: Array = []
var current_struck: Array = []
var last_council: Dictionary = {}
var _announced: Dictionary = {}
var last_contamination: Dictionary = {}
var _used: Dictionary = {} # MemoryObject -> uses
var _peak: float = 0.0


func _ready() -> void:
	add_to_group(GROUP)


# --- Loading ------------------------------------------------------------------------

## Validate and build a memory from JSON text or a Dictionary. On success the
## previous memory (if the player is not inside it) is discarded.
## `origin` describes where it came from for the narrative history:
## {source, ref (phone call), description_record, reconstruct (record id)}.
func load_spec(raw: Variant, origin: Dictionary = {}) -> MemoryValidationResult:
	var res := MemorySpecValidator.validate(raw)
	last_result = res
	if res.ok and is_inside():
		res.ok = false
		res.error("Leave the current memory before forming another.")
	if res.ok and GameState.is_ending():
		res.ok = false
		res.error("No memory can form now.")
	if res.ok and bool(origin.get("check_room_routes", false)):
		var route_error := ZoneRoutes.prepare(res.spec)
		if route_error != "":
			res.ok = false
			res.error(route_error)
	if not res.ok:
		memory_load_failed.emit(res)
		return res
	var base: Dictionary = res.spec
	var opening := bool(origin.get("opening", false))
	var plan := {"spec": base, "injected": [], "reason": "disabled"}
	if contamination_enabled and not opening and str(origin.get("reconstruct", "")) == "":
		plan = MemoryStore.plan_contamination(base, force_contamination)
		force_contamination = false
	last_contamination = plan
	# Milestone 7: the Voice Council's additions, as real objects.
	var council_in: Dictionary = origin.get("council", {}) if origin.get("council") is Dictionary else {}
	var authored: Array = []
	var struck: Array = council_in.get("struck", []) if council_in.get("struck") is Array else []
	last_council = {}
	if council_in.get("contributions") is Array and not (council_in.contributions as Array).is_empty():
		last_council = CouncilMerger.merge(plan.spec, council_in.contributions)
		plan.spec = last_council.spec
		authored = last_council.authored
	res.spec = plan.spec
	var spec := MemorySpec.from_result(res)
	_counter += 1
	var id := StringName("memory_%d" % _counter)
	var room := world_manager.get_world(GameState.WORLD_ROOM) if world_manager else null
	var world := MemoryWorldBuilder.build(spec, id, profile_override, RoomBlueprint.capture(room),
		str(origin.get("opening_description", "")))
	if world == null:
		res.ok = false
		res.error("The scene builder could not construct this memory.")
		memory_load_failed.emit(res)
		return res
	_discard_current("replaced")
	current = world
	has_formed_memory = true
	current_injected = plan.injected
	current_authored = authored
	current_struck = struck
	_tag_echoes(world, plan.injected)
	_tag_authors(world, authored)
	world_manager.register_world(world)
	world.instability.collapse_requested.connect(func() -> void: request_collapse("collapsed"))
	world.instability.level_changed.connect(func(level: float) -> void: _peak = maxf(_peak, level))
	_watch_interactions(world)
	_arm_portals()
	var extra := {}
	if not authored.is_empty() or not struck.is_empty():
		extra = {"authored": authored, "struck": struck.map(func(s: Dictionary) -> Dictionary:
			return {"agent": str(s.get("agent", "")), "target_agent": str(s.get("target_agent", "")), "object": str(s.get("object", ""))})}
	var record_origin := origin.duplicate()
	record_origin.erase("council")
	record_origin.erase("opening_description")
	record_origin.erase("check_room_routes")
	current_record_id = MemoryStore.record_memory_formed(base, spec.to_dict(), plan.injected, record_origin, String(id), extra)
	MemoryStore.record_event("memory_loaded", {"id": String(id), "title": spec.title()})
	memory_loaded.emit(world)
	return res


func load_example(file_name: String) -> MemoryValidationResult:
	var path := EXAMPLES_DIR.path_join(file_name.get_file())
	if not FileAccess.file_exists(path):
		var res := MemoryValidationResult.new()
		res.error("Example not found: %s" % path)
		last_result = res
		memory_load_failed.emit(res)
		return res
	return load_spec(FileAccess.get_file_as_string(path))


static func list_examples() -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(EXAMPLES_DIR):
		if f.ends_with(".json"):
			out.append(f)
	return out


## Rebuild a memory from the history (its stored, already contaminated spec).
func load_record(record_id: String) -> MemoryValidationResult:
	var r := MemoryStore.history.get_record(record_id)
	var spec: Variant = (r.get("data", {}) as Dictionary).get("spec") if not r.is_empty() else null
	if not spec is Dictionary:
		var res := MemoryValidationResult.new()
		res.error("No stored specification for %s." % record_id)
		last_result = res
		memory_load_failed.emit(res)
		return res
	var result := load_spec(spec, {"source": "reconstructed", "reconstruct": record_id})
	if result.ok and current:
		current_injected = (r.data.get("injected", []) as Array).duplicate(true)
		_tag_echoes(current, current_injected)
		current_authored = (r.data.get("authored", []) as Array).duplicate(true) if r.data.get("authored") is Array else []
		_tag_authors(current, current_authored)
	return result


# --- Narrative (Milestone 5) -----------------------------------------------------------

func _tag_echoes(world: MemoryWorld, injected: Array) -> void:
	var by_entry := {}
	for inj: Dictionary in injected:
		if int(inj.get("entry_index", -1)) >= 0:
			by_entry[int(inj.entry_index)] = inj
	var n := 0
	for o in world.objects:
		if by_entry.has(o.entry_index):
			o.set_meta(&"echo", by_entry[o.entry_index])
			n += 1
	world.manifest["echo_objects"] = n
	world.manifest["echo_fragments"] = injected.map(func(i: Dictionary) -> String: return "%s:%s" % [i.type, i.label])


## Milestone 7: mark the objects the voices added (meta "author") and give each
## a small light in its voice's colour.
func _tag_authors(world: MemoryWorld, authored: Array) -> void:
	var by_entry := {}
	for a: Dictionary in authored:
		if int(a.get("entry_index", -1)) >= 0:
			by_entry[int(a.entry_index)] = a
	var n := 0
	for o in world.objects:
		if by_entry.has(o.entry_index) and not o.has_meta(&"author"):
			o.set_meta(&"author", by_entry[o.entry_index])
			o.add_child(AuthorMark.create(by_entry[o.entry_index], o.height))
			n += 1
	world.manifest["authored_objects"] = n


func authored_objects(world: MemoryWorld = null) -> Array[MemoryObject]:
	var w := world if world else current
	var out: Array[MemoryObject] = []
	if w:
		for o in w.objects:
			if o.has_meta(&"author"):
				out.append(o)
	return out


## "Wren left a swing. The Clockmaker left a measured candle. The Tenant struck out the Operator's directory."
static func council_summary(authored: Array, struck: Array) -> String:
	var parts: PackedStringArray = []
	for a: Dictionary in authored:
		parts.append("%s left %s." % [str(a.get("name", a.get("agent", ""))), str(a.get("label", "something"))])
	for st: Dictionary in struck:
		var who := str(st.get("name", st.get("agent", "")))
		var thing := str(st.get("object", "something"))
		for article in ["a ", "an ", "the "]:
			thing = thing.trim_prefix(article)
		var owner := str(st.get("target_agent", "")).replace("_", " ").capitalize()
		if owner.begins_with("The "):
			owner = "the " + owner.substr(4)
		parts.append("%s struck out %s's %s." % [who, owner, thing] if owner != "" else "%s struck out %s." % [who, thing])
	return " ".join(parts)


func echo_objects(world: MemoryWorld = null) -> Array[MemoryObject]:
	var w := world if world else current
	var out: Array[MemoryObject] = []
	if w:
		for o in w.objects:
			if o.has_meta(&"echo"):
				out.append(o)
	return out


func _watch_interactions(world: MemoryWorld) -> void:
	for it in world.interactables():
		if world.opening_memory and it.target == world.entry_frame:
			it.prompt = "Return through the painting"
			it.message = ""
			it.altered_message = ""
			it.interacted.connect(_on_opening_return)
			continue
		if it.target != null and not it.interacted.is_connected(_on_object_used):
			it.interacted.connect(_on_object_used.bind(world, it))


func _on_opening_return(_by: Node) -> void:
	if is_inside():
		leave()


func _on_object_used(_by: Node, world: MemoryWorld, it: MemoryInteractable) -> void:
	var o := it.target
	# The frame you came in through is not part of the memory.
	if o == null or world != current or o.kind == "entry_frame":
		return
	var uses := int(_used.get(o, 0)) + 1
	_used[o] = uses
	object_interacted.emit(world, o, it.action)
	var label := o.display_name
	var echo: Dictionary = o.get_meta(&"echo") if o.has_meta(&"echo") else {}
	var author: Dictionary = o.get_meta(&"author") if o.has_meta(&"author") else {}
	if not author.is_empty() and uses == 1:
		author_used.emit(world, o, author)
	if uses == 1 or it.action == "pick_up":
		MemoryStore.narrative("memory_interaction", {"memory_record": current_record_id, "title": world.spec.title(),
			"kind": o.kind, "label": label, "action": it.action, "uses": 1,
			"echo_of": str(echo.get("title", "")), "added_by": str(author.get("agent", ""))}, "",
			0.7 if not echo.is_empty() else -1.0)
	if not echo.is_empty() and uses == 1:
		MemoryStore.history.bump("echoes_noticed")
		MemoryStore.narrative("echo_noticed", {"memory_record": current_record_id, "title": world.spec.title(),
			"label": label, "kind": o.kind, "source_record": str(echo.get("record_id", "")),
			"source_title": str(echo.get("title", ""))}, "echo:%s:%s" % [current_record_id, label], -1.0, true)
		echo_noticed.emit(world, o, echo)


# --- State --------------------------------------------------------------------------

func has_memory() -> bool:
	return current != null


func is_inside() -> bool:
	return current != null and GameState.current_world == current.world_id


func current_level() -> float:
	return current.instability_level() if current else 0.0


func can_enter() -> bool:
	return current != null and not is_inside() and _pending_collapse == "" \
			and GameState.phase != GameState.Phase.AWAKENING and not GameState.is_ending() \
			and blink_controller != null and not blink_controller.busy


# --- Transitions --------------------------------------------------------------------

## Step into the loaded memory. `instant` skips the eye-close (tests/dev).
func enter(instant: bool = false) -> bool:
	if not can_enter():
		return false
	if instant:
		_do_enter()
		return true
	var ts := PerceptionSettings.transition_scale()
	return blink_controller.request_transition(_do_enter, 0.7 * ts, 0.45 * ts, 1.3 * ts)


func _do_enter() -> void:
	if current == null or GameState.is_ending():
		return
	GameState.set_room_side_world(current.world_id)
	GameState.request_world(current.world_id)
	MemoryStore.record_event("memory_entered", {"id": String(current.world_id), "title": current.spec.title()})
	MemoryStore.narrative("memory_entered", {"memory_record": current_record_id, "title": current.spec.title()})
	memory_entered.emit(current)
	if not current.opening_memory:
		GameState.narrate(current.spec.title(), 3.0)
	if not current_authored.is_empty() and not _announced.has(current.world_id):
		_announced[current.world_id] = true
		var text := council_summary(current_authored, current_struck)
		get_tree().create_timer(3.4).timeout.connect(func() -> void: GameState.narrate(text, 7.0))


## Ask for the memory to end. Performed with a slow blink if the player is
## inside it (as soon as no other blink is running), immediately otherwise.
func request_collapse(reason: String = "collapsed") -> void:
	if current != null and _pending_collapse == "":
		_pending_collapse = reason


## Dev: abandon the current memory and restore the Victorian room.
func leave() -> void:
	request_collapse("abandoned")


func _process(_delta: float) -> void:
	if _pending_collapse == "" or current == null:
		return
	var reason := _pending_collapse
	if not is_inside():
		_pending_collapse = ""
		_do_collapse(reason)
	elif blink_controller.request_transition(_do_collapse.bind(reason), 1.2 * PerceptionSettings.transition_scale(),
			0.9 * PerceptionSettings.transition_scale(), 1.8 * PerceptionSettings.transition_scale()):
		_pending_collapse = ""


func _do_collapse(reason: String) -> void:
	if current == null:
		return
	var was_inside := is_inside()
	GameState.set_room_side_world(GameState.WORLD_ROOM)
	if was_inside:
		GameState.request_world(GameState.WORLD_ROOM)
	_discard_current(reason)
	if was_inside and reason == "collapsed":
		GameState.narrate("The memory folds shut behind your eyes.", 3.5)


func _discard_current(reason: String) -> void:
	if current == null:
		return
	var id := current.world_id
	if GameState.room_side_world() == id:
		GameState.set_room_side_world(GameState.WORLD_ROOM)
	_disarm_portals()
	if not world_manager.unregister_world(id):
		push_warning("MemorySystem: memory '%s' is still active; it will be freed later." % id)
	current = null
	MemoryStore.record_event("memory_collapsed", {"id": String(id), "reason": reason})
	MemoryStore.narrative("memory_collapsed", {"memory_record": current_record_id, "reason": reason,
		"peak": snappedf(_peak, 0.01)}, "", 0.6 if reason == "collapsed" else 0.3)
	current_record_id = ""
	current_injected = []
	_used.clear()
	_peak = 0.0
	memory_collapsed.emit(id, reason)


# --- The painting -------------------------------------------------------------------

func portals() -> Array[Interactable]:
	var out: Array[Interactable] = []
	var room := world_manager.get_world(GameState.WORLD_ROOM) if world_manager else null
	if room == null:
		return out
	for n in room.find_children("*", "Interactable", true, false):
		if n.is_in_group(PORTAL_GROUP):
			out.append(n as Interactable)
	return out


func is_portal_armed() -> bool:
	return not _portals.is_empty()


func _arm_portals() -> void:
	if is_portal_armed():
		return
	for p in portals():
		_portals[p] = [p.prompt, p.message, p.altered_message]
		p.prompt = PORTAL_PROMPT
		p.message = ""
		p.altered_message = ""
		p.interacted.connect(_on_portal_used)
		var glow := FlickerLight.new()
		glow.name = "MemoryGlow"
		glow.light_color = Color(0.85, 0.9, 1.0)
		glow.base_energy = 0.5
		glow.light_energy = 0.5
		glow.omni_range = 2.2
		glow.flicker_amount = 0.35
		glow.flicker_speed = 1.2
		glow.position = Vector3(0, 0, 0.45)
		p.add_child(glow)
		_glows.append(glow)


func _disarm_portals() -> void:
	for p: Interactable in _portals:
		if not is_instance_valid(p):
			continue
		var b: Array = _portals[p]
		p.prompt = b[0]
		p.message = b[1]
		p.altered_message = b[2]
		if p.interacted.is_connected(_on_portal_used):
			p.interacted.disconnect(_on_portal_used)
	_portals.clear()
	for g in _glows:
		if is_instance_valid(g):
			g.queue_free()
	_glows.clear()


func _on_portal_used(_by: Node) -> void:
	enter()
