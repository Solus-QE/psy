class_name MemoryWorld
extends GameWorld
## A generated, explorable memory. Built by MemoryWorldBuilder from a
## validated MemorySpec; registered with WorldManager like the room and the
## plains. Keeps its state (objects, instability, the player's position via
## WorldManager) while the player is elsewhere.

const OPENING_QUIET_SECONDS := 8.0
const LIGHT_PHASE_SECONDS := 18.0
const LIGHT_TRANSITION_SECONDS := 4.0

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
var night_amount: float = 0.0
var cycling_glass: ShaderMaterial
var day_glass_energy: float = 0.0
var _cycle_time: float = 0.0
var _day_sky_top: Color
var _day_horizon: Color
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
	if spec.data.lighting.day_night_cycle:
		var sky := env.sky.sky_material as ProceduralSkyMaterial
		_day_sky_top = sky.sky_top_color
		_day_horizon = sky.sky_horizon_color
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
	if spec.data.lighting.day_night_cycle:
		_advance_day_night(delta)
	if is_opening_quiet():
		_opening_grace -= delta
		return
	for o in _active_objects:
		for b in o.behaviors:
			b.tick(o, delta, self)
		o.apply_transform()


func _advance_day_night(delta: float) -> void:
	var phase_length := LIGHT_PHASE_SECONDS + LIGHT_TRANSITION_SECONDS
	_cycle_time = fposmod(_cycle_time + delta, 2.0 * phase_length)
	var t := fposmod(_cycle_time, phase_length)
	var amount := smoothstep(LIGHT_PHASE_SECONDS, phase_length, t)
	if _cycle_time >= phase_length:
		amount = 1.0 - amount
	if is_equal_approx(amount, night_amount):
		return
	night_amount = amount
	var night: Array = MemoryLightingBuilder.TIMES.night
	var sky := env.sky.sky_material as ProceduralSkyMaterial
	sky.sky_top_color = _day_sky_top.lerp(night[3], amount)
	sky.sky_horizon_color = _day_horizon.lerp(night[4], amount)
	sky.ground_horizon_color = sky.sky_horizon_color.darkened(0.3)
	sky.ground_bottom_color = sky.sky_top_color.darkened(0.6)
	if cycling_glass:
		cycling_glass.set_shader_parameter("emission_energy", day_glass_energy * lerpf(1.0, 0.125, amount))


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
