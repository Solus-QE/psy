@tool
class_name AfterimageEffect
extends CompositorEffect
## Motion trails and visual persistence as a compositor effect on the player's
## camera: it runs after the 3D scene is drawn and before any canvas layer, so
## the HUD, subtitles and post stack never smear. Driven by AfterimageFx.
## Needs a RenderingDevice (Forward+ / Mobile); inert in headless runs.

const SHADER_PATH := "res://shaders/compute/afterimage.glsl"

## Per-frame history retention (0..0.97). Set from the main thread.
var persistence: float = 0.0
## 0..1 visibility of the history.
var strength: float = 0.0
## Set true to drop the history on the next frame.
var reset_next: bool = true

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _history: RID
var _history_size := Vector2i.ZERO


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	_rd = RenderingServer.get_rendering_device()
	if _rd:
		RenderingServer.call_on_render_thread(_init_compute)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		if _history.is_valid():
			_rd.free_rid(_history)
		if _shader.is_valid():
			_rd.free_rid(_shader) # frees the pipeline with it


func is_supported() -> bool:
	return _rd != null and _pipeline.is_valid()


func _init_compute() -> void:
	var file := load(SHADER_PATH) as RDShaderFile
	if file == null:
		push_warning("AfterimageEffect: %s could not be loaded." % SHADER_PATH)
		return
	var spirv := file.get_spirv()
	if spirv == null or spirv.compile_error_compute != "":
		push_warning("AfterimageEffect: compute shader error: %s" % (spirv.compile_error_compute if spirv else "none"))
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	if _shader.is_valid():
		_pipeline = _rd.compute_pipeline_create(_shader)


func _ensure_history(size: Vector2i) -> void:
	if _history.is_valid() and _history_size == size:
		return
	if _history.is_valid():
		_rd.free_rid(_history)
	var fmt := RDTextureFormat.new()
	fmt.width = size.x
	fmt.height = size.y
	fmt.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	_history = _rd.texture_create(fmt, RDTextureView.new())
	_history_size = size
	reset_next = true


func _render_callback(_type: int, render_data: RenderData) -> void:
	if _rd == null or not _pipeline.is_valid() or strength <= 0.001:
		reset_next = true
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var size := buffers.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	_ensure_history(size)
	var groups := Vector3i(ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
	var push := PackedFloat32Array([size.x, size.y, clampf(persistence, 0.0, 0.97), clampf(strength, 0.0, 1.0),
			1.0 if reset_next else 0.0, 0.0, 0.0, 0.0]).to_byte_array()
	reset_next = false
	for view in buffers.get_view_count():
		var color := buffers.get_color_layer(view)
		var u_color := RDUniform.new()
		u_color.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u_color.binding = 0
		u_color.add_id(color)
		var u_hist := RDUniform.new()
		u_hist.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u_hist.binding = 1
		u_hist.add_id(_history)
		var uniform_set := UniformSetCacheRD.get_cache(_shader, 0, [u_color, u_hist])
		var list := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(list, _pipeline)
		_rd.compute_list_bind_uniform_set(list, uniform_set, 0)
		_rd.compute_list_set_push_constant(list, push, push.size())
		_rd.compute_list_dispatch(list, groups.x, groups.y, groups.z)
		_rd.compute_list_end()
