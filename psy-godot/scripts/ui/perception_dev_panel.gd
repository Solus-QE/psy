class_name PerceptionDevPanel
extends CanvasLayer
## Developer tuning for perception, memory deterioration and transitions
## (F9, debug builds only). The game keeps running while it is open so every
## change is seen live; the mouse is released for the sliders.
##
## Values are PerceptionSettings dev overrides (saved in user://settings.cfg
## under [perception_dev]); "Reset tuning" restores the defaults. Designer
## defaults live in config/perception_profile.tres (effect staging) and
## config/memory_instability_default.tres (decay stages).

@export var director: PerceptionDirector
@export var memory_system: MemorySystem

const SLIDERS := [
	["Force perception (-1 = off)", "force_intensity", -1.0, 1.0, 0.01],
	["Memory decay speed", "memory_decay_speed", 0.0, 10.0, 0.05],
	["Transition duration ×", "transition_speed", 0.25, 4.0, 0.05],
	["Breathing", "weight_breathe", 0.0, 3.0, 0.05],
	["Colour", "weight_color", 0.0, 3.0, 0.05],
	["Chromatic aberration", "weight_chroma", 0.0, 3.0, 0.05],
	["Patterns", "weight_pattern", 0.0, 3.0, 0.05],
	["Perceived size", "weight_scale", 0.0, 3.0, 0.05],
	["Trails / persistence", "weight_trails", 0.0, 3.0, 0.05],
	["Spatial perception", "weight_space", 0.0, 3.0, 0.05],
	["Living city", "weight_city", 0.0, 3.0, 0.05],
]

var _root: Control
var _info: Label
var _sliders: Dictionary = {}
var _readouts: Dictionary = {}
var _merge: HSlider


func _ready() -> void:
	layer = 86
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not OS.is_debug_build():
		queue_free()
		return
	_build_ui()
	visible = false


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(&"debug_perception_panel"):
		if visible:
			close()
		else:
			open()
		get_viewport().set_input_as_handled()


func open() -> void:
	if get_tree().paused:
		return
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_sync()


func close() -> void:
	visible = false
	if not get_tree().paused:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(_delta: float) -> void:
	if visible and _info:
		_info.text = info_text()


func info_text() -> String:
	var lines := PackedStringArray()
	if director:
		lines.append("intensity %.2f   onset %.2f   event %.2f   ending %.2f" % [director.intensity, director.onset, director.event, director.ending])
		var fam := PackedStringArray()
		for f: String in PerceptionProfile.FAMILIES:
			fam.append("%s %.2f" % [f, director.fx(f)])
		lines.append("  ".join(fam))
	var w := memory_system.current if memory_system else null
	if w and w.instability:
		var inst := w.instability
		lines.append("memory %s  level %.2f  stage %s%s" % [w.world_id, inst.level, inst.stage_name(), "  (inside)" if memory_system.is_inside() else ""])
		var ch := PackedStringArray()
		for c: String in MemoryInstabilityProfile.CHANNELS:
			ch.append("%s %.2f" % [c, inst.channel(c)])
		lines.append("  ".join(ch))
		var merge := inst.effect_of(RoomMergeEffect) as RoomMergeEffect
		if merge:
			lines.append("room fragments: %d forming/formed of %d" % [merge.visible_count(), merge.fragments.size()])
	else:
		lines.append("no memory loaded (F6 to make one)")
	lines.append("fps %d" % Engine.get_frames_per_second())
	return "\n".join(lines)


func _sync() -> void:
	for key: String in _sliders:
		_sliders[key].set_value_no_signal(float(PerceptionSettings.get_value(key)))
		_readouts[key].text = "%.2f" % float(PerceptionSettings.get_value(key))


func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	panel.offset_left = 12
	panel.offset_top = 12
	panel.offset_bottom = -12
	panel.offset_right = 560
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.055, 0.07, 0.9)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(12)
	panel.add_theme_stylebox_override(&"panel", sb)
	_root.add_child(panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 6)
	scroll.add_child(box)
	box.add_child(UiStyle.label("Perception tuning  ·  F9 to close", 20))
	_info = Label.new()
	_info.add_theme_font_size_override(&"font_size", 12)
	_info.add_theme_color_override(&"font_color", Color(0.65, 0.9, 0.7))
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD
	_info.custom_minimum_size = Vector2(500, 0)
	box.add_child(_info)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override(&"h_separation", 8)
	box.add_child(grid)
	for row: Array in SLIDERS:
		var key: String = row[1]
		grid.add_child(_caption(row[0]))
		var s := HSlider.new()
		s.min_value = row[2]
		s.max_value = row[3]
		s.step = row[4]
		s.custom_minimum_size = Vector2(220, 22)
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var readout := _caption("")
		readout.custom_minimum_size = Vector2(44, 0)
		s.value_changed.connect(func(v: float) -> void:
			readout.text = "%.2f" % v
			PerceptionSettings.set_value(key, v))
		grid.add_child(s)
		grid.add_child(readout)
		_sliders[key] = s
		_readouts[key] = readout

	var row1 := HBoxContainer.new()
	box.add_child(row1)
	_button(row1, "Wind the watch", func() -> void:
		if GameState.phase == GameState.Phase.AWAKENING:
			GameState.finish_waking()
		GameState.activate_watch())
	_button(row1, "Event pulse", func() -> void:
		if director:
			director.pulse(0.8))
	_button(row1, "Reset tuning", func() -> void:
		PerceptionSettings.reset_dev()
		_sync())

	box.add_child(_caption("Memory deterioration: jump to stage"))
	var row2 := HBoxContainer.new()
	box.add_child(row2)
	var stages := MemoryInstabilityProfile.default_stages()
	for i in stages.size():
		if i > 0 and stages[i].id == stages[i - 1].id:
			continue
		var idx := i
		_button(row2, stages[i].display_name, func() -> void: _jump_stage(idx))
	var row3 := HBoxContainer.new()
	box.add_child(row3)
	row3.add_child(_caption("Force room merge"))
	_merge = HSlider.new()
	_merge.min_value = -0.05
	_merge.max_value = 1.0
	_merge.step = 0.01
	_merge.value = -0.05
	_merge.custom_minimum_size = Vector2(260, 22)
	_merge.value_changed.connect(func(v: float) -> void:
		var w := memory_system.current if memory_system else null
		if w and w.instability:
			w.instability.merge_override = v if v >= 0.0 else -1.0)
	row3.add_child(_merge)


func _jump_stage(index: int) -> void:
	var w := memory_system.current if memory_system else null
	if w and w.instability:
		w.instability.set_stage(index)


func _caption(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override(&"font_size", 13)
	l.add_theme_color_override(&"font_color", Color(0.75, 0.72, 0.66))
	return l


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	parent.add_child(b)
	return b
