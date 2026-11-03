class_name BlinkOverlay
extends CanvasLayer
## Eyelid overlay (blink.gdshader). Also plays the waking sequence.

const SHADER := preload("res://shaders/ui/blink.gdshader")

var closure: float = 0.0
var _rect: ColorRect
var _mat: ShaderMaterial
var _tween: Tween


func _ready() -> void:
	layer = 50
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_rect.material = _mat
	add_child(_rect)
	set_closure(closure)


func set_closure(v: float) -> void:
	closure = clampf(v, 0.0, 1.0)
	if _mat:
		_mat.set_shader_parameter(&"closure", closure)
	if _rect:
		_rect.visible = closure > 0.001


func close(duration: float) -> void:
	await _animate(1.0, duration, Tween.EASE_IN)


func open(duration: float) -> void:
	await _animate(0.0, duration, Tween.EASE_OUT)


func _animate(target: float, duration: float, ease_type: Tween.EaseType) -> void:
	if _tween:
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(ease_type)
	_tween.tween_method(set_closure, closure, target, maxf(duration, 0.01))
	await _tween.finished


## Heavy, fluttering first opening of the eyes.
func wake_sequence(duration: float) -> void:
	set_closure(1.0)
	var d := maxf(duration, 0.5)
	if _tween:
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_SINE)
	_tween.tween_interval(d * 0.15)
	_tween.tween_method(set_closure, 1.0, 0.55, d * 0.25)
	_tween.tween_method(set_closure, 0.55, 0.9, d * 0.15)
	_tween.tween_method(set_closure, 0.9, 0.3, d * 0.2)
	_tween.tween_method(set_closure, 0.3, 0.6, d * 0.1)
	_tween.tween_method(set_closure, 0.6, 0.0, d * 0.15)
	await _tween.finished
