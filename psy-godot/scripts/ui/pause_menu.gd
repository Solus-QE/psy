class_name PauseMenu
extends CanvasLayer
## Esc pauses the game, releases the mouse and offers resume/restart/title
## screen/quit, audio levels and visual comfort (effect intensity, reduced
## motion, reduced distortion, limit flashes; PerceptionSettings). The settings
## themselves live in SettingsPanel, shared with the title screen.

var _panel: Control
var _settings: SettingsPanel


func _ready() -> void:
	layer = 80
	process_mode = Node.PROCESS_MODE_ALWAYS
	_panel = Control.new()
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.theme = UiStyle.menu_theme()
	_panel.visible = false
	add_child(_panel)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.7)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(dim)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	box.offset_left = -470
	box.offset_right = 470
	box.offset_top = -320
	box.offset_bottom = 320
	box.add_theme_constant_override(&"separation", 14)
	_panel.add_child(box)
	var title := UiStyle.label("Paused", 44)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	for entry: Array in [["Resume", resume], ["Restart", restart], ["Title screen", to_title], ["Quit", quit]]:
		var b := Button.new()
		b.text = entry[0]
		b.add_theme_font_override(&"font", UiStyle.serif())
		b.add_theme_font_size_override(&"font_size", 24)
		b.custom_minimum_size = Vector2(480, 44)
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		b.pressed.connect(entry[1])
		box.add_child(b)
	_settings = SettingsPanel.new()
	box.add_child(_settings)
	var help := UiStyle.label("WASD move · Shift sprint · Space jump · E interact\nQ watch · Left mouse blink · F3 debug · F9 perception tuning · F10 narrative", 16, Color(0.7, 0.68, 0.62))
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(help)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause"):
		if get_tree().paused:
			resume()
		else:
			pause()
		get_viewport().set_input_as_handled()


func pause() -> void:
	_settings.reset_transient()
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


## Back to the title screen (MainMenu). Like Restart, the playthrough ends here.
func to_title() -> void:
	get_tree().paused = false
	GameState.reset()
	get_tree().change_scene_to_file(MainMenu.SCENE)


func quit() -> void:
	get_tree().quit()
