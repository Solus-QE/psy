class_name RoomContamination
extends Node3D
## Traces of earlier playthroughs in the Victorian room (Milestone 5).
##
## Rolled once per playthrough, from the history and the progression stage
## (NarrativeStage.room_trace_chance / max_room_traces / room_trace_types).
## Early stages leave the room exactly as it was; later ones are still sparse:
##
##   object    a small object from an earlier memory, rebuilt with
##             MemoryObjectLibrary, set somewhere it does not belong (the
##             mantel, the nightstand, a bare stretch of floor)
##   painting  the landscape's sky drifts toward an earlier memory's sky, and a
##             pale shape (a statue, a spire, a bare tree) stands on its horizon
##   sound     an earlier memory's ambient sound, heard once, faintly, through
##             the window or the door (only after the watch is wound or a
##             minute in the room)
##   text      the portrait or the bookshelf says something it should not know
##
## Fragments are chosen like ContaminationPlanner's: what the player saw and
## touched comes back first. The roll is seeded by the playthrough, so the old
## and the reloaded room agree, and each trace is recorded once (room_trace).

const SURFACE_ANCHORS := [
	{"id": "nightstand", "pos": Vector3(-0.68, 0.635, 2.22), "yaw": 160.0},
	{"id": "mantel_left", "pos": Vector3(-2.68, 1.17, -1.18), "yaw": 90.0},
	{"id": "mantel_right", "pos": Vector3(-2.68, 1.17, -0.02), "yaw": 100.0},
]
const FLOOR_ANCHORS := [
	{"id": "under_painting", "pos": Vector3(-0.35, 0.0, -2.18), "yaw": 15.0},
	{"id": "by_the_clock", "pos": Vector3(-0.1, 0.0, 2.2), "yaw": 190.0},
	{"id": "by_the_wardrobe", "pos": Vector3(2.68, 0.0, 0.15), "yaw": -90.0},
]
## kind -> [anchor type, node scale]
const PORTABLE := {
	"candle": ["surface", 1.0], "lantern": ["surface", 0.7], "statue": ["surface", 0.16], "candelabra": ["surface", 0.45],
	"rock": ["surface", 0.25], "crate": ["floor", 0.55], "barrel": ["floor", 0.55], "gravestone": ["floor", 0.45],
	"mirror": ["floor", 0.75], "broken_pillar": ["floor", 0.35], "bench": ["floor", 0.5], "fountain": ["floor", 0.2],
	"well": ["floor", 0.22], "tree_bare": ["floor", 0.18], "boat": ["floor", 0.22], "door": ["floor", 0.6],
}
const SOUND_POINTS := [Vector3(1.2, 1.6, -2.4), Vector3(2.9, 1.2, 1.2)]
const SOUND_AFTER := 60.0

var traces: Array[Dictionary] = []
var stage: NarrativeStage
var _rng := RandomNumberGenerator.new()
var _nodes: Array[Node] = []
var _restore: Array = [] # [Interactable, message, altered_message]
var _painting: Painting
var _sound: Dictionary = {}
var _in_room: float = 0.0


func _ready() -> void:
	name = "RoomContamination"
	MemoryStore.playthrough_started.connect(_on_playthrough_started)
	MemoryStore.narrative_erased.connect(clear)
	roll.call_deferred()


func _on_playthrough_started(_id: String, _s: NarrativeStage) -> void:
	roll.call_deferred()


func room() -> Node3D:
	return get_parent() as Node3D


## Clear and roll the traces for the current playthrough.
func roll() -> void:
	clear()
	stage = MemoryStore.current_stage()
	if not MemoryStore.effects_enabled() or stage == null or stage.room_trace_chance <= 0.0 or stage.max_room_traces <= 0:
		return
	var candidates := _candidates()
	if candidates.is_empty():
		return
	_rng.seed = hash(MemoryStore.playthrough_id + "|room")
	if _rng.randf() >= stage.room_trace_chance:
		return
	var types := Array(stage.room_trace_types)
	if types.is_empty():
		types = ["painting", "text"]
	_shuffle(types)
	var n := _rng.randi_range(1, stage.max_room_traces)
	for t: String in types:
		if traces.size() >= n:
			break
		apply(t, candidates)


## Dev: force one trace type now, regardless of the stage. Returns the trace or {}.
func force(type: String) -> Dictionary:
	stage = MemoryStore.current_stage()
	var candidates := _candidates()
	if candidates.is_empty():
		return {}
	if _rng.seed == 0:
		_rng.seed = hash(MemoryStore.playthrough_id + "|room")
	return apply(type, candidates)


func apply(type: String, candidates: Array) -> Dictionary:
	var trace := {}
	match type:
		"object": trace = _object_trace(candidates)
		"painting": trace = _painting_trace(candidates)
		"sound": trace = _sound_trace(candidates)
		"text": trace = _text_trace(candidates)
	if trace.is_empty():
		return {}
	trace["type"] = type
	traces.append(trace)
	MemoryStore.narrative("room_trace", {"type": type, "label": str(trace.get("label", "")),
		"title": str(trace.get("title", "")), "source_record": str(trace.get("record_id", "")),
		"anchor": str(trace.get("anchor", ""))}, "trace:%s:%s" % [MemoryStore.playthrough_id, type])
	return trace


func clear() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.queue_free()
	_nodes.clear()
	for r: Array in _restore:
		var it: Interactable = r[0]
		if is_instance_valid(it):
			it.message = r[1]
			it.altered_message = r[2]
	_restore.clear()
	if _painting and is_instance_valid(_painting):
		_painting.set_echo(Color.BLACK, Color.BLACK, 0.0, 0)
	_painting = null
	_sound = {}
	_in_room = 0.0
	traces.clear()


func has_type(type: String) -> bool:
	return traces.any(func(t: Dictionary) -> bool: return t.type == type)


func _candidates() -> Array:
	var past := MemoryStore.history.past_memories(MemoryStore.playthrough_id)
	return ContaminationPlanner.rank(past, MemoryStore.history.touches())


# --- object ------------------------------------------------------------------------------

func _object_trace(candidates: Array) -> Dictionary:
	for c: Dictionary in candidates:
		var f: Dictionary = c.fragment
		if f.type != "object" or not PORTABLE.has(str(f.payload.get("kind", ""))):
			continue
		var kind: String = f.payload.kind
		var info: Array = PORTABLE[kind]
		var anchors: Array = SURFACE_ANCHORS if info[0] == "surface" else FLOOR_ANCHORS
		var a: Dictionary = anchors[_rng.randi() % anchors.size()]
		var o := build_object(f.payload, float(info[1]), str(c.title))
		if o == null:
			continue
		o.position = a.pos
		o.rotation.y = deg_to_rad(float(a.yaw) + _rng.randf_range(-12.0, 12.0))
		add_child(o)
		_nodes.append(o)
		return {"label": f.label, "title": c.title, "record_id": f.record_id, "kind": kind, "anchor": a.id, "node": o}
	return {}


## A memory object rebuilt for the room (not yet in the tree): the same
## builder, material and colour as in the memory it came from, at `scale`.
static func build_object(payload: Dictionary, scale: float, title: String) -> Node3D:
	var res := MemorySpecValidator.validate({"schema_version": 1, "title": "trace", "seed": 7,
		"layout": {"kind": "room"}, "objects": [ContaminationPlanner.entry_from_fragment(payload, 1, "center", "")]})
	if not res.ok or (res.spec.objects as Array).is_empty():
		return null
	var spec := MemorySpec.from_result(res)
	var ctx := MemoryBuildContext.new(spec)
	ctx.world = MemoryWorld.new() # builders may read it; never added to the tree
	var entry: Dictionary = res.spec.objects[0]
	var o := MemoryObject.new()
	o.kind = entry.kind
	o.display_name = FragmentExtractor.label_for(payload)
	o.name = "Echo_" + o.display_name.to_pascal_case().validate_node_name()
	var ok := MemoryObjectLibrary.build(entry.kind, o, ctx, entry)
	ctx.world.free()
	if not ok:
		o.free()
		return null
	o.scale = Vector3.ONE * scale
	for p in o.light_points:
		var l := FlickerLight.new()
		l.light_color = Color(1.0, 0.72, 0.45)
		l.base_energy = 0.35
		l.light_energy = 0.35
		l.omni_range = 1.6 / maxf(scale, 0.2)
		l.flicker_amount = 0.3
		l.position = p
		o.add_child(l)
	var it := Interactable.new()
	it.name = "Interactable"
	it.prompt = "Look at the %s" % o.display_name
	var msg := str((payload.get("interaction", {}) as Dictionary).get("message", "")) if payload.get("interaction") is Dictionary else ""
	it.message = "It was not here before. You are almost sure it was not here before."
	it.altered_message = ("It came back from \"%s\" with you. " % title.left(60) if title != "" else "") + \
			(msg if msg != "" else "It is exactly as you left it.")
	var h := maxf(o.height, 0.4)
	it.add_box_shape(Vector3(maxf(o.footprint * 2.2, 0.4), h * 1.1, maxf(o.footprint * 2.2, 0.4)), Vector3(0, h * 0.5, 0))
	o.add_child(it)
	o.capture_base()
	return o


# --- painting ----------------------------------------------------------------------------

func _painting_trace(candidates: Array) -> Dictionary:
	var p := _find_painting(Painting.Kind.LANDSCAPE)
	if p == null:
		return {}
	for c: Dictionary in candidates:
		var f: Dictionary = c.fragment
		if f.type != "sky":
			continue
		var low := MemorySpec.col(f.payload.get("horizon"), Color(0.32, 0.31, 0.24))
		var high := MemorySpec.col(f.payload.get("top"), Color(0.07, 0.08, 0.09))
		var mark := _mark_for(str(f.record_id), candidates)
		var amount := 0.22 if stage == null or stage.max_room_traces < 2 else 0.32
		p.set_echo(low, high, amount, mark)
		_painting = p
		return {"label": ["sky", "statue", "spire", "tree"][mark], "title": c.title, "record_id": f.record_id, "anchor": "landscape"}
	return {}


func _mark_for(record_id: String, candidates: Array) -> int:
	var rec := MemoryStore.history.get_record(record_id)
	for c: Dictionary in candidates:
		var f: Dictionary = c.fragment
		if f.record_id != record_id or f.type != "object":
			continue
		var k := str(f.payload.get("kind", ""))
		if k in ["statue", "gravestone"]:
			return 1
		if k.begins_with("tree"):
			return 3
	return 2 if MemorySchema.is_interior(str((rec.get("data", {}) as Dictionary).get("layout", ""))) else 0


func _find_painting(kind: Painting.Kind) -> Painting:
	var r := room()
	if r == null:
		return null
	for c in r.get_children():
		if c is Painting and (c as Painting).kind == kind:
			return c
	return null


# --- text --------------------------------------------------------------------------------

func _text_trace(candidates: Array) -> Dictionary:
	var c: Dictionary = {}
	for x: Dictionary in candidates:
		if x.fragment.type == "object":
			c = x
			break
	if c.is_empty():
		return {}
	var label: String = c.fragment.label
	var title := str(c.title).left(60)
	var use_portrait := _rng.randf() < 0.5
	var target: Node = _find_painting(Painting.Kind.PORTRAIT) if use_portrait else _find_class("Bookshelf")
	if target == null:
		target = _find_class("Bookshelf") if use_portrait else _find_painting(Painting.Kind.PORTRAIT)
		use_portrait = not use_portrait
	if target == null:
		return {}
	var its := target.find_children("*", "Interactable", true, false)
	if its.is_empty():
		return {}
	var it := its[0] as Interactable
	_restore.append([it, it.message, it.altered_message])
	if use_portrait:
		it.message = "A portrait. The face has been scraped away. Where it was, someone has begun to paint a %s, very small, as if far away." % label
		it.altered_message = "The %s in the portrait is closer than it was. It has been painted over, and it came back through." % label
	else:
		it.message = "Old books. One spine, newer than the rest, reads \"%s\"." % title
		it.altered_message = "Every spine reads \"%s\" now. Inside, the pages describe a %s you remember touching." % [title, label]
	return {"label": label, "title": title, "record_id": c.fragment.record_id, "anchor": "portrait" if use_portrait else "bookshelf"}


func _find_class(class_id: String) -> Node:
	var r := room()
	if r == null:
		return null
	for c in r.get_children():
		var s := c.get_script() as Script
		if s and String(s.get_global_name()) == class_id:
			return c
	return null


# --- sound -------------------------------------------------------------------------------

func _sound_trace(candidates: Array) -> Dictionary:
	for c: Dictionary in candidates:
		var f: Dictionary = c.fragment
		if f.type != "sound" or not MemoryInteractable.SOUND_IDS.has(str(f.payload.get("sound", ""))):
			continue
		var p := AudioStreamPlayer3D.new()
		p.name = "EchoSound"
		p.stream = ProcAudio.get_stream(MemoryInteractable.SOUND_IDS[f.payload.sound])
		p.bus = AmbienceBuses.AMBIENCE
		p.unit_size = 2.5
		p.volume_db = -60.0
		p.position = SOUND_POINTS[_rng.randi() % SOUND_POINTS.size()]
		add_child(p)
		_nodes.append(p)
		_sound = {"player": p, "played": false}
		return {"label": f.label, "title": c.title, "record_id": f.record_id, "anchor": "window" if p.position.z < 0 else "door"}
	return {}


func _process(delta: float) -> void:
	if _sound.is_empty() or bool(_sound.played) or not is_inside_tree():
		return
	_in_room += delta
	if not (GameState.watch_active or _in_room >= SOUND_AFTER) or GameState.is_ending():
		return
	play_sound_trace()


## Play the sound trace once: a few seconds, faint, then gone.
func play_sound_trace() -> bool:
	if _sound.is_empty() or bool(_sound.played):
		return false
	_sound.played = true
	var p: AudioStreamPlayer3D = _sound.player
	if not is_instance_valid(p):
		return false
	p.play()
	var tw := create_tween()
	tw.tween_property(p, "volume_db", -18.0, 3.0)
	tw.tween_interval(_rng.randf_range(4.0, 7.0))
	tw.tween_property(p, "volume_db", -60.0, 4.0)
	tw.tween_callback(p.stop)
	return true


func _shuffle(a: Array) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var t: Variant = a[i]
		a[i] = a[j]
		a[j] = t
