class_name PauseMenu
extends CanvasLayer
## Esc pauses the game, releases the mouse and offers resume/restart/quit.

var _panel: Control


func _ready() -> void:
	layer = 80
	process_mode = Node.PROCESS_MODE_ALWAYS
	_panel = Control.new()
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.visible = false
	add_child(_panel)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.7)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(dim)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	box.offset_left = -240
	box.offset_right = 240
	box.offset_top = -290
	box.offset_bottom = 290
	box.add_theme_constant_override(&"separation", 14)
	_panel.add_child(box)
	var title := UiStyle.label("Paused", 44)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	for entry: Array in [["Resume", resume], ["Restart", restart], ["Quit", quit]]:
		var b := Button.new()
		b.text = entry[0]
		b.add_theme_font_override(&"font", UiStyle.serif())
		b.add_theme_font_size_override(&"font_size", 24)
		b.custom_minimum_size = Vector2(0, 44)
		b.pressed.connect(entry[1])
		box.add_child(b)
	box.add_child(_audio_section())
	var help := UiStyle.label("WASD move · Shift sprint · Space jump · E interact\nQ watch · Left mouse blink · F3 debug", 16, Color(0.7, 0.68, 0.62))
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(help)


const SLIDERS := [["Master", "master"], ["Ambience & effects", "ambience"], ["Voices", "voices"], ["Telephone", "phone"]]
var _sliders: Dictionary = {}
var _duck_box: CheckBox


func _audio_section() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 6)
	var title := UiStyle.label("Audio", 24)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override(&"h_separation", 12)
	box.add_child(grid)
	for entry: Array in SLIDERS:
		var key: String = entry[1]
		grid.add_child(UiStyle.label(entry[0], 18, Color(0.85, 0.82, 0.76)))
		var slider := HSlider.new()
		slider.min_value = 0.0
		slider.max_value = AudioSettings.RANGES[key]
		slider.step = 0.05
		slider.custom_minimum_size = Vector2(220, 24)
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.value = float(AudioSettings.get_value(key))
		var readout := UiStyle.label("", 16, Color(0.7, 0.68, 0.62))
		readout.custom_minimum_size = Vector2(52, 0)
		readout.text = "%d%%" % roundi(slider.value * 100.0)
		slider.value_changed.connect(func(v: float) -> void:
			readout.text = "%d%%" % roundi(v * 100.0)
			AudioSettings.set_value(key, v))
		grid.add_child(slider)
		grid.add_child(readout)
		_sliders[key] = slider
	_duck_box = CheckBox.new()
	_duck_box.text = "Lower ambience while voices speak"
	_duck_box.button_pressed = bool(AudioSettings.get_value("duck_ambience"))
	_duck_box.toggled.connect(func(on: bool) -> void: AudioSettings.set_value("duck_ambience", on))
	box.add_child(_duck_box)
	var reset := Button.new()
	reset.text = "Reset audio"
	reset.pressed.connect(func() -> void:
		AudioSettings.reset()
		for k: String in _sliders:
			_sliders[k].value = float(AudioSettings.get_value(k))
		_duck_box.button_pressed = bool(AudioSettings.get_value("duck_ambience")))
	box.add_child(reset)
	return box


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause"):
		if get_tree().paused:
			resume()
		else:
			pause()
		get_viewport().set_input_as_handled()


func pause() -> void:
	get_tree().paused = true
	_panel.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func resume() -> void:
	get_tree().paused = false
	_panel.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func restart() -> void:
	get_tree().paused = false
	GameState.reset()
	get_tree().reload_current_scene()


func quit() -> void:
	get_tree().quit()
