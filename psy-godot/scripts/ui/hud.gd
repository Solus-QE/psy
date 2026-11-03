class_name Hud
extends CanvasLayer
## Crosshair, interaction prompt, narration subtitles and control hints.

var _prompt: Label
var _narration: Label
var _hint: Label
var _crosshair: ColorRect
var _narration_tween: Tween
var _hint_tween: Tween


func _ready() -> void:
	layer = 10
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_crosshair = ColorRect.new()
	_crosshair.color = Color(0.9, 0.85, 0.75, 0.55)
	_crosshair.size = Vector2(4, 4)
	_crosshair.set_anchors_preset(Control.PRESET_CENTER)
	_crosshair.position = -_crosshair.size * 0.5
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_crosshair)

	_prompt = UiStyle.label("", 22)
	_prompt.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.offset_left = -300
	_prompt.offset_right = 300
	_prompt.offset_top = 40
	_prompt.offset_bottom = 70
	root.add_child(_prompt)

	_narration = UiStyle.label("", 26, Color(0.95, 0.9, 0.82))
	_narration.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_narration.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_narration.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_narration.offset_left = -480
	_narration.offset_right = 480
	_narration.offset_top = -170
	_narration.offset_bottom = -90
	_narration.modulate.a = 0.0
	root.add_child(_narration)

	_hint = UiStyle.label("", 18, Color(0.75, 0.72, 0.66))
	_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_hint.offset_left = 24
	_hint.offset_right = 900
	_hint.offset_top = -60
	_hint.offset_bottom = -24
	_hint.modulate.a = 0.0
	root.add_child(_hint)

	GameState.narration.connect(show_narration)
	GameState.phase_changed.connect(_on_phase_changed)


func set_prompt(text: String) -> void:
	_prompt.text = text


func show_narration(text: String, duration: float = 4.0) -> void:
	_narration.text = text
	if _narration_tween:
		_narration_tween.kill()
	_narration_tween = create_tween()
	_narration_tween.tween_property(_narration, "modulate:a", 1.0, 0.4)
	_narration_tween.tween_interval(duration)
	_narration_tween.tween_property(_narration, "modulate:a", 0.0, 1.2)


func show_hint(text: String, duration: float = 8.0, delay: float = 0.0) -> void:
	if _hint_tween:
		_hint_tween.kill()
	_hint_tween = create_tween()
	_hint_tween.tween_interval(delay)
	_hint_tween.tween_callback(func() -> void: _hint.text = text)
	_hint_tween.tween_property(_hint, "modulate:a", 1.0, 0.6)
	_hint_tween.tween_interval(duration)
	_hint_tween.tween_property(_hint, "modulate:a", 0.0, 1.5)


func _on_phase_changed(phase: GameState.Phase) -> void:
	match phase:
		GameState.Phase.NORMAL:
			show_hint("WASD move  ·  Mouse look  ·  E interact  ·  Q check your watch  ·  Esc pause", 10.0, 0.5)
		GameState.Phase.ALTERED:
			show_hint("Left mouse — blink", 10.0, 5.0)
		GameState.Phase.ENDING:
			_crosshair.visible = false
			_hint.modulate.a = 0.0
