class_name PostEffect
extends ColorRect
## A full-screen post-processing pass (canvas_item shader using
## hint_screen_texture). Put a BackBufferCopy (Viewport mode) before each
## PostEffect so passes stack. Shaders read the global psy_* uniforms directly;
## this node only hides itself when it would have no visible effect.

enum Driver { ALWAYS, INTENSITY, ENDING, INTENSITY_OR_ENDING }

@export var shader: Shader
@export var driver: Driver = Driver.INTENSITY_OR_ENDING
@export var threshold: float = 0.002


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if shader:
		var m := ShaderMaterial.new()
		m.shader = shader
		material = m
	add_to_group(PerceptionDirector.GROUP)
	visible = driver == Driver.ALWAYS


func update_effect(d: PerceptionDirector, _delta: float) -> void:
	var v := 1.0
	match driver:
		Driver.INTENSITY:
			v = d.intensity
		Driver.ENDING:
			v = d.ending
		Driver.INTENSITY_OR_ENDING:
			v = maxf(d.intensity, d.ending)
	visible = v > threshold
