class_name PostFxEffect
extends MemoryInstabilityEffect
## Full-screen unravelling (ghosting, slice tearing, colour bleed, grain) plus
## the memory's mood/atmosphere tint. Owned by the memory world, so it exists
## only while the player is inside; the Milestone 1 perception stack is untouched.

const SHADER := preload("res://shaders/post/memory_unravel.gdshader")

var _layer: CanvasLayer
var _rect: ColorRect
var _mat: ShaderMaterial
var _tint: Color = Color.WHITE


func effect_id() -> String:
	return "post"


func setup(p_world: MemoryWorld) -> void:
	super.setup(p_world)
	_tint = world.screen_tint()
	_layer = CanvasLayer.new()
	_layer.name = "MemoryPostFX"
	_layer.layer = 2
	add_child(_layer)
	var copy := BackBufferCopy.new()
	copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	_layer.add_child(copy)
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.set_shader_parameter(&"tint", _tint)
	_rect.material = _mat
	_layer.add_child(_rect)


func apply(level: float, _delta: float) -> void:
	var s := strength(level)
	var inst := world.instability
	var blur := clampf(inst.channel("blur") * weight, 0.0, 1.0) * PerceptionSettings.distortion_scale()
	var merge := clampf(inst.channel("merge_light"), 0.0, 1.0)
	_mat.set_shader_parameter(&"level", s)
	_mat.set_shader_parameter(&"blur", blur)
	_mat.set_shader_parameter(&"merge", merge)
	_rect.visible = s > 0.002 or blur > 0.002 or merge > 0.002 or not _tint.is_equal_approx(Color.WHITE)
