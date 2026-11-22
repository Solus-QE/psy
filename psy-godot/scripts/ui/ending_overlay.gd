class_name EndingOverlay
extends CanvasLayer
## Switchboard ending cards triggered by Three-Act confrontation outcomes
## (`switchboard_broken`, `escaped`, `submitted`, `caught`). [R] restarts the run.

const OUTCOME_COPY := {
	&"switchboard_broken": {
		"title": "THE LINE IS CUT",
		"epitaph": "The trunk goes silent across the prairie. Every voice you carried steps back into daylight.",
		"color": Color(0.95, 0.78, 0.42),
	},
	&"escaped": {
		"title": "OUT OF SERVICE",
		"epitaph": "You unhooked your line before the operator closed the last mile, leaving the switchboard behind.",
		"color": Color(0.68, 0.85, 0.96),
	},
	&"submitted": {
		"title": "LINE HELD",
		"epitaph": "You lifted the receiver and stayed on hold. Another lamp lights on the prairie switchboard.",
		"color": Color(0.78, 0.68, 0.86),
	},
	&"caught": {
		"title": "NO DIAL TONE",
		"epitaph": "The operator patched your breath into the trunk line. Somewhere behind glass, another watch winds backwards.",
		"color": Color(0.85, 0.16, 0.14),
	},
}

var _scrim: ColorRect
var _title: Label
var _epitaph: Label
var _sub: Label
var _tween: Tween
var _revealed: bool = false


func _ready() -> void:
	layer = 60
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_scrim = ColorRect.new()
	_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scrim.color = Color(0.02, 0.02, 0.03, 0.0)
	root.add_child(_scrim)

	_title = UiStyle.label("NO DIAL TONE", 52, Color(0.85, 0.16, 0.14))
	_title.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.offset_left = -600
	_title.offset_right = 600
	_title.offset_top = -90
	_title.offset_bottom = -20
	_title.modulate.a = 0.0
	root.add_child(_title)

	_epitaph = UiStyle.label("", 19, Color(0.84, 0.80, 0.75))
	_epitaph.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_epitaph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_epitaph.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_epitaph.offset_left = -460
	_epitaph.offset_right = 460
	_epitaph.offset_top = -8
	_epitaph.offset_bottom = 68
	_epitaph.modulate.a = 0.0
	root.add_child(_epitaph)

	_sub = UiStyle.label("[R] begin again", 18, Color(0.68, 0.62, 0.56))
	_sub.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub.offset_left = -300
	_sub.offset_right = 300
	_sub.offset_top = 86
	_sub.offset_bottom = 116
	_sub.modulate.a = 0.0
	root.add_child(_sub)

	GameState.entity_arrived.connect(_on_entity_arrived)
	GameState.ending_resolved.connect(_on_ending_resolved)
	GameState.state_reset.connect(_reset_visuals)


func _on_entity_arrived() -> void:
	if _revealed:
		return
	var outcome := GameState.ending_outcome if GameState.ending_outcome != &"" else &"caught"
	_reveal(outcome, 4.0)


func _on_ending_resolved(outcome: StringName) -> void:
	_reveal(outcome, 1.2)


func _reveal(outcome: StringName, delay_sec: float) -> void:
	var copy: Dictionary = OUTCOME_COPY.get(outcome, OUTCOME_COPY[&"caught"])
	_title.text = str(copy["title"])
	_title.add_theme_color_override(&"font_color", copy["color"])
	_epitaph.text = str(copy["epitaph"])
	_revealed = true
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_interval(delay_sec)
	_tween.tween_property(_scrim, "color:a", 0.72, 2.2)
	_tween.parallel().tween_property(_title, "modulate:a", 1.0, 2.4)
	_tween.tween_property(_epitaph, "modulate:a", 1.0, 1.8)
	_tween.tween_property(_sub, "modulate:a", 1.0, 1.2)


func _reset_visuals() -> void:
	_revealed = false
	if _tween and _tween.is_valid():
		_tween.kill()
	_scrim.color.a = 0.0
	_title.modulate.a = 0.0
	_epitaph.modulate.a = 0.0
	_sub.modulate.a = 0.0


func _unhandled_input(event: InputEvent) -> void:
	if GameState.is_ending() and event.is_action_pressed(&"restart"):
		get_viewport().set_input_as_handled()
		GameState.reset()
		get_tree().reload_current_scene()
