class_name MemoryWorld
extends GameWorld
## A generated, explorable memory. Built by MemoryWorldBuilder from a
## validated MemorySpec; registered with WorldManager like the room and the
## plains. Keeps its state (objects, instability, the player's position via
## WorldManager) while the player is elsewhere.

const OPENING_QUIET_SECONDS := 8.0

var spec: MemorySpec
var opening_memory: bool = false
## What was actually built (counts per kind, lights, colliders...). Used by
## tests and the dev panel to check the world against its specification.
var manifest: Dictionary = {}
var objects: Array[MemoryObject] = []
var lights: Array[Light3D] = []
var ambient_players: Array[AudioStreamPlayer] = []
var env: Environment
var sun: DirectionalLight3D
var instability: MemoryInstability
var spawn_transform := Transform3D.IDENTITY
var bounds_half: Vector2 = Vector2(20, 20)
var mood_tint: Color = Color.WHITE
var entry_frame: MemoryObject
var memory_core_name: String = ""
var core_recovered: bool = false
## The real Victorian room's furniture, captured when the memory was formed
## (RoomMergeEffect rebuilds it inside the memory). May be null (tests, tools).
var room_blueprint: RoomBlueprint
## Kept alive for ground_height_at() (a Callable alone does not hold a RefCounted).
var _ctx: MemoryBuildContext
var _active_objects: Array[MemoryObject] = []
var _fall_limit: float = -15.0
var _opening_grace: float = OPENING_QUIET_SECONDS


func _init() -> void:
	orient_on_first_entry = true


## Called by the builder once construction is finished.
func finalize(ctx: MemoryBuildContext, fall_limit: float) -> void:
	_ctx = ctx
	_fall_limit = fall_limit
	_active_objects.clear()
	for o in objects:
		o.capture_base()
		if not o.anchored or not o.behaviors.is_empty():
			_active_objects.append(o)


func get_spawn_transform() -> Transform3D:
	return spawn_transform


func ground_height_at(x: float, z: float) -> float:
	return _ctx.surface_height(x, z) if _ctx else 0.0


## True where the player can stand: inside the bounds and not under water.
func is_walkable(x: float, z: float, margin: float = 0.5) -> bool:
	if _ctx == null:
		return absf(x) < bounds_half.x - margin and absf(z) < bounds_half.y - margin
	return _ctx.is_inside(x, z, margin) and _ctx.is_land(x, z)


func instability_level() -> float:
	return instability.level if instability else 0.0


## Mood tint multiplied by the spec's atmosphere tint (screen grade).
func screen_tint() -> Color:
	var t := mood_tint
	if spec and MemorySpec.has_col(spec.data.atmosphere.tint):
		var c := MemorySpec.col(spec.data.atmosphere.tint)
		# A tint shifts hue only: normalise so its brightest channel is 1, so a
		# near-black "#1a2430" cannot darken the whole screen.
		var peak := maxf(maxf(c.r, c.g), maxf(c.b, 0.05))
		c = Color(c.r / peak, c.g / peak, c.b / peak) / 1.4
		t = Color(t.r * lerpf(1.0, c.r * 1.4, 0.5), t.g * lerpf(1.0, c.g * 1.4, 0.5), t.b * lerpf(1.0, c.b * 1.4, 0.5))
	return t


func on_enter(p: Player) -> void:
	super.on_enter(p)


func constrain_player(p: Player) -> void:
	if p.global_position.y < _fall_limit:
		p.teleport(spawn_transform.origin)


func is_opening_quiet() -> bool:
	return opening_memory and _opening_grace > 0.0


func _process(delta: float) -> void:
	if is_opening_quiet():
		_opening_grace -= delta
		return
	for o in _active_objects:
		for b in o.behaviors:
			b.tick(o, delta, self)
		o.apply_transform()


func interactables() -> Array[MemoryInteractable]:
	var out: Array[MemoryInteractable] = []
	for n in find_children("*", "MemoryInteractable", true, false):
		out.append(n as MemoryInteractable)
	return out


## Concise semantic snapshot for AI voices so they react to what the player imagined.
func semantic_summary() -> Dictionary:
	var zones_out: Array[String] = []
	if spec and spec.data.has("layout"):
		for z: Dictionary in (spec.data.layout as Dictionary).get("zones", []):
			zones_out.append(str(z.get("name", z.get("id", ""))))
	var objs_out: Array[String] = []
	for o in objects:
		var lbl := o.display_name if o.display_name != "" else o.kind
		if lbl != "" and lbl != "entry_frame" and not lbl in objs_out:
			objs_out.append(lbl)
		if objs_out.size() >= 10:
			break
	return {
		"title": spec.title() if spec else "",
		"mood": str(spec.data.get("mood", "")) if spec else "",
		"layout": str(spec.data.layout.get("kind", "")) if spec else "",
		"zones": zones_out,
		"notable_objects": objs_out,
		"memory_core": memory_core_name,
		"core_recovered": core_recovered,
	}


func objects_of_kind(kind: String) -> Array[MemoryObject]:
	var out: Array[MemoryObject] = []
	for o in objects:
		if o.kind == kind:
			out.append(o)
	return out
