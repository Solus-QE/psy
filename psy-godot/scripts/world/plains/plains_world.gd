class_name PlainsWorld
extends GameWorld
## The Midwestern plains: storm sky, fog, lights, and the rules for where the
## entity appears. Terrain, grass, forest, storm and entity are child nodes.

@export var boundary_radius: float = 140.0

const SKY_SHADER := preload("res://shaders/world/sky_storm.gdshader")

@onready var terrain: PlainsTerrain = $Terrain
@onready var grass: GrassField = $Grass
@onready var storm: StormController = $Storm
@onready var entity: PlainsEntity = $Entity

var env: Environment
var switchboard: PlainsSwitchboard
var _visited: bool = false


func _ready() -> void:
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = SKY_SHADER
	env = _make_environment(sky_mat)
	add_environment(env)
	switchboard = PlainsSwitchboard.new()
	switchboard.name = "Switchboard"
	add_child(switchboard)
	switchboard.build(terrain)
	var sun := DirectionalLight3D.new()
	sun.name = "StormLight"
	sun.basis = Basis.looking_at(Vector3(0.6, -0.55, -0.3), Vector3.UP)
	sun.light_color = Color(0.62, 0.66, 0.72)
	sun.light_energy = 0.5
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 60.0
	add_child(sun)
	var lightning := DirectionalLight3D.new()
	lightning.name = "Lightning"
	lightning.light_color = Color(0.75, 0.8, 1.0)
	lightning.light_energy = 0.0
	add_child(lightning)
	storm.setup(env, sun, lightning, sky_mat)
	GameState.phase_changed.connect(_on_phase_changed)
	GameState.blink_committed.connect(_on_blink_committed)


func _make_environment(sky_mat: ShaderMaterial) -> Environment:
	var e := Environment.new()
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.33, 0.36, 0.37)
	e.ambient_light_energy = 0.7
	e.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.tonemap_exposure = 1.0
	e.fog_enabled = true
	e.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	e.fog_light_color = Color(0.27, 0.29, 0.29)
	e.fog_density = 0.0055
	e.fog_sky_affect = 0.35
	e.fog_height = 1.5
	e.fog_height_density = 0.04
	e.glow_enabled = true
	e.glow_intensity = 0.5
	e.adjustment_enabled = true
	e.adjustment_saturation = 0.8
	return e


func get_spawn_transform() -> Transform3D:
	return Transform3D(Basis.IDENTITY, Vector3(0, terrain.get_height(0, 0) + 0.1, 0))


func on_enter(p: Player) -> void:
	super.on_enter(p)
	grass.target = p
	grass.prewarm(36.0)
	storm.player = p
	_place_entity()
	if not _visited:
		_visited = true
		GameState.narrate("Wind. Telephone poles stretching into the storm. Where did the room go?", 5.0)


func constrain_player(p: Player) -> void:
	var flat := Vector2(p.global_position.x, p.global_position.z)
	if flat.length() > boundary_radius:
		flat = flat.normalized() * boundary_radius
		p.global_position.x = flat.x
		p.global_position.z = flat.y
	var ground := terrain.sample_height(p.global_position.x, p.global_position.z)
	if p.global_position.y < ground - 2.0:
		p.teleport(Vector3(p.global_position.x, ground + 0.5, p.global_position.z))


func _place_entity() -> void:
	if player == null:
		return
	if GameState.is_ending():
		entity.place_relative(player.global_position, player.get_look_forward(),
				GameState.config.entity_arrival_distance, terrain, GameState.blink_count, 0.0)
		entity.begin_creep(player)
	else:
		entity.place_relative(player.global_position, player.get_look_forward(),
				GameState.entity_distance, terrain, GameState.blink_count)


func _on_phase_changed(phase: GameState.Phase) -> void:
	if phase == GameState.Phase.ENDING and is_inside_tree():
		_place_entity()


func _on_blink_committed(_count: int, _shifted: bool) -> void:
	# In the ending, every blink opens onto the entity standing right in front.
	if is_inside_tree() and GameState.is_ending():
		_place_entity()
