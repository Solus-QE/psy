class_name EndingOverlay
extends CanvasLayer
## Placeholder ending card once the entity has arrived. R restarts the run
## (GameState resets; MemoryStore keeps what happened).

var _title: Label
var _sub: Label


func _ready() -> void:
	layer = 60
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_title = UiStyle.label("YOU CANNOT WAKE UP", 54, Color(0.85, 0.15, 0.12))
	_title.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.offset_left = -600
	_title.offset_right = 600
	_title.offset_top = -60
	_title.offset_bottom = 10
	_title.modulate.a = 0.0
	root.add_child(_title)
	_sub = UiStyle.label("[R] begin again", 20, Color(0.7, 0.6, 0.55))
	_sub.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub.offset_left = -300
	_sub.offset_right = 300
	_sub.offset_top = 30
	_sub.offset_bottom = 60
	_sub.modulate.a = 0.0
	root.add_child(_sub)
	GameState.entity_arrived.connect(_on_entity_arrived)


func _on_entity_arrived() -> void:
	var tw := create_tween()
	tw.tween_interval(4.0)
	tw.tween_property(_title, "modulate:a", 1.0, 3.0)
	tw.tween_property(_sub, "modulate:a", 1.0, 1.5)


func _unhandled_input(event: InputEvent) -> void:
	if GameState.is_ending() and event.is_action_pressed(&"restart"):
		get_viewport().set_input_as_handled()
		GameState.reset()
		get_tree().reload_current_scene()
