class_name ImaginedCityWorld
extends GameWorld
## The Imagined City (Milestone 8): the desk city at full size, built from the
## listener's past memories (ImaginedCityBuilder). Entered from the desk
## (CityEngulfSequence); it takes the bedroom's place in the blink loop, so
## blinking still goes to the plains and the figure keeps coming. The clock
## tower's door leads back to the desk.
##
## Attention is the only control (DistrictAttention): what you watch holds
## still and settles; what you don't, the voices rework; a memory district left
## unwatched long enough crumbles, and that memory comes back less often.

signal exit_requested
signal district_reworked(d: CityDistrict, voice: String)
signal district_crumbled(d: CityDistrict)

const ID: StringName = &"city"

var plan: Dictionary = {}
var districts: Array[CityDistrict] = []
var building_material: ShaderMaterial
var tower: Node3D
var tower_door: Interactable
var spawn: Transform3D = Transform3D.IDENTITY
var voice_system: VoiceSystem
var attention: DistrictAttention
## Memories that did not get a block (more than the city has room for).
var outskirts: int = 0
var build_ms: int = 0
var visits: int = 0


func _init() -> void:
	world_id = ID
	name = "ImaginedCity"
	orient_on_first_entry = true


func _ready() -> void:
	if attention == null:
		attention = DistrictAttention.new()
		attention.name = "Attention"
		attention.world = self
		add_child(attention)
	if tower_door and not tower_door.interacted.is_connected(_on_door):
		tower_door.interacted.connect(_on_door)
	if get_node_or_null("Murmur") == null:
		# The murmur of very small voices from the desk, now all around you.
		var m := AudioStreamPlayer.new()
		m.name = "Murmur"
		m.stream = ProcAudio.get_stream(&"city_murmur")
		m.volume_db = -16.0
		m.bus = AmbienceBuses.AMBIENCE
		m.autoplay = true
		add_child(m)


func _on_door(_by: Node) -> void:
	exit_requested.emit()


func get_spawn_transform() -> Transform3D:
	return spawn


func memory_districts() -> Array[CityDistrict]:
	var out: Array[CityDistrict] = []
	for d in districts:
		if d.is_memory:
			out.append(d)
	return out


func district_for(record_id: String) -> CityDistrict:
	for d in districts:
		if d.record_id == record_id:
			return d
	return null


func on_enter(p: Player) -> void:
	super.on_enter(p)
	visits += 1
	if visits == 1:
		p.set_look(spawn.basis.get_euler().y, 0.3) # look up at the tower
	var titles: Array = memory_districts().map(func(d: CityDistrict) -> String: return "\"%s\"" % d.title)
	_tell("city_entered", "The listener has been swallowed by the little city on the desk and stands in its streets. Its districts are their own memories: %s." % (
		", ".join(titles.slice(0, 6)) if not titles.is_empty() else "none yet"), {"districts": titles.size()}, 0.85)


func on_exit() -> void:
	_tell("city_left", "The listener left the city of their memories.", {}, 0.4)


func constrain_player(p: Player) -> void:
	var half := Vector2(ImaginedCityBuilder.STUDS) * ImaginedCityBuilder.STUD * 0.5 + Vector2(6.0, 6.0)
	var pos := p.global_position
	var c := Vector3(clampf(pos.x, -half.x, half.x), pos.y, clampf(pos.z, -half.y, half.y))
	if not c.is_equal_approx(pos):
		p.global_position = c
	if pos.y < -5.0:
		p.teleport(spawn.origin)


func _tell(kind: String, detail: String, data: Dictionary = {}, importance: float = -1.0) -> void:
	if voice_system:
		voice_system.post_event(kind, detail.left(300), data, importance)
