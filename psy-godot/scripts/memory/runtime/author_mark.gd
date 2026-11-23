class_name AuthorMark
extends Node3D
## Milestone 7: marks an object one of the voices added to a memory (the Voice
## Council). A small mote of light in that voice's colour floats above it, the
## same colour as the voice's subtitles, so you can see who shaped what.
## The glow swells slowly (one cycle every 4 s): far below the flash limit.

const PERIOD := 4.0
const ENERGY := 0.8
const RANGE := 2.6

var author: Dictionary = {}
var color: Color = Color.WHITE
var _light: OmniLight3D
var _mote: MeshInstance3D
var _t: float = 0.0
var _base_y: float = 0.0


static func create(p_author: Dictionary, object_height: float) -> AuthorMark:
	var m := AuthorMark.new()
	m.name = "AuthorMark"
	m.author = p_author
	m.color = Color.from_string(str(p_author.get("color", "")), Color(0.85, 0.8, 0.7))
	m._base_y = clampf(object_height, 0.2, 4.0) + 0.35
	m.position = Vector3(0.0, m._base_y, 0.0)
	return m


func _ready() -> void:
	_t = randf() * PERIOD
	_light = OmniLight3D.new()
	_light.light_color = color
	_light.light_energy = ENERGY
	_light.omni_range = RANGE
	_light.shadow_enabled = false
	add_child(_light)
	_mote = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.06
	sphere.height = 0.12
	sphere.radial_segments = 10
	sphere.rings = 6
	_mote.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 2.0
	_mote.material_override = mat
	_mote.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mote)


func _process(delta: float) -> void:
	_t += delta
	var s := 0.5 + 0.5 * sin(_t * TAU / PERIOD)
	if _light:
		_light.light_energy = ENERGY * (0.6 + 0.4 * s)
	position.y = _base_y + 0.05 * sin(_t * TAU / (PERIOD * 1.3))
