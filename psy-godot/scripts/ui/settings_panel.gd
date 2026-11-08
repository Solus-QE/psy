class_name SettingsPanel
extends VBoxContainer
## The player's settings, shared by the pause menu and the title screen:
## audio levels (AudioSettings), visual comfort (effect intensity, reduced
## motion, reduced distortion, limit flashes; PerceptionSettings), "forget
## everything" and, in the downloaded game, the link to the hosted voices.

const SLIDERS := [["Master", "master"], ["Music", "music"], ["Ambience & effects", "ambience"], ["Voices", "voices"],
	["Telephone", "phone"]]
const FORGET_TEXT := "Forget everything that happened here..."

var _sliders: Dictionary = {}
var _duck_box: CheckBox
var _intensity: HSlider
var _intensity_readout: Label
var _comfort: Dictionary = {}
var _forget: Button
var _forget_armed: int = 0
var _link: DesktopLink
var _link_label: Label
var _link_button: Button


func _ready() -> void:
	add_theme_constant_override(&"separation", 14)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override(&"separation", 36)
	columns.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(columns)
	columns.add_child(_audio_section())
	columns.add_child(_visual_section())
	_forget = Button.new()
	_forget.text = FORGET_TEXT
	_forget.add_theme_font_size_override(&"font_size", 15)
	_forget.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_forget.tooltip_text = "Erase everything the game remembers between launches: earlier nights, what you described on the telephone and the memories made from it. Settings are kept."
	_forget.pressed.connect(_on_forget)
	add_child(_forget)
	if ServiceEndpoints.is_desktop_release():
		add_child(_link_section())


## Disarm "forget everything" (each time the panel is shown again).
func reset_transient() -> void:
	if _forget:
		_forget_armed = 0
		_forget.text = FORGET_TEXT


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
		slider.value_changed.connect(_on_audio_slider.bind(key, readout))
		grid.add_child(slider)
		grid.add_child(readout)
		_sliders[key] = slider
	_duck_box = CheckBox.new()
	_duck_box.text = "Lower ambience while voices speak"
	_duck_box.button_pressed = bool(AudioSettings.get_value("duck_ambience"))
	_duck_box.toggled.connect(_on_duck_toggled)
	box.add_child(_duck_box)
	var reset := Button.new()
	reset.text = "Reset audio"
	reset.pressed.connect(_on_reset_audio)
	box.add_child(reset)
	return box


func _on_audio_slider(v: float, key: String, readout: Label) -> void:
	readout.text = "%d%%" % roundi(v * 100.0)
	AudioSettings.set_value(key, v)


func _on_duck_toggled(on: bool) -> void:
	AudioSettings.set_value("duck_ambience", on)


func _on_reset_audio() -> void:
	AudioSettings.reset()
	for k: String in _sliders:
		_sliders[k].value = float(AudioSettings.get_value(k))
	_duck_box.button_pressed = bool(AudioSettings.get_value("duck_ambience"))


func _visual_section() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 6)
	box.custom_minimum_size = Vector2(380, 0)
	var title := UiStyle.label("Visual comfort", 24)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 12)
	box.add_child(row)
	row.add_child(UiStyle.label("Effect intensity", 18, Color(0.85, 0.82, 0.76)))
	_intensity = HSlider.new()
	_intensity.min_value = 0.0
	_intensity.max_value = PerceptionSettings.RANGES.effect_intensity[1]
	_intensity.step = 0.05
	_intensity.custom_minimum_size = Vector2(160, 24)
	_intensity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_intensity.value = float(PerceptionSettings.get_value("effect_intensity"))
	_intensity_readout = UiStyle.label("%d%%" % roundi(_intensity.value * 100.0), 16, Color(0.7, 0.68, 0.62))
	_intensity_readout.custom_minimum_size = Vector2(52, 0)
	_intensity.value_changed.connect(_on_intensity_changed)
	row.add_child(_intensity)
	row.add_child(_intensity_readout)
	for entry: Array in [["reduced_motion", "Reduced motion (less warping, sway and trails)"],
			["reduced_distortion", "Reduced distortion (less colour split and tearing)"],
			["limit_flashes", "Limit flashes (no rapid flicker, lightning softened)"]]:
		var key: String = entry[0]
		var cb := CheckBox.new()
		cb.text = entry[1]
		cb.button_pressed = bool(PerceptionSettings.get_value(key))
		cb.toggled.connect(_on_comfort_toggled.bind(key))
		box.add_child(cb)
		_comfort[key] = cb
	var reset := Button.new()
	reset.text = "Reset visual comfort"
	reset.pressed.connect(_on_reset_visual)
	box.add_child(reset)
	return box


func _on_intensity_changed(v: float) -> void:
	_intensity_readout.text = "%d%%" % roundi(v * 100.0)
	PerceptionSettings.set_value("effect_intensity", v)


func _on_comfort_toggled(on: bool, key: String) -> void:
	PerceptionSettings.set_value(key, on)


func _on_reset_visual() -> void:
	PerceptionSettings.reset_player()
	_intensity.value = float(PerceptionSettings.get_value("effect_intensity"))
	for k: String in _comfort:
		_comfort[k].button_pressed = bool(PerceptionSettings.get_value(k))


## Downloaded game only: connect to the hosted voices (secret.cesure.xyz).
func _link_section() -> Control:
	_link = DesktopLink.new()
	_link.name = "DesktopLink"
	add_child(_link)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override(&"separation", 12)
	_link_label = UiStyle.label(_link.status_text(), 15, Color(0.7, 0.68, 0.62))
	row.add_child(_link_label)
	_link_button = Button.new()
	_link_button.add_theme_font_size_override(&"font_size", 15)
	_link_button.pressed.connect(_on_link_pressed)
	row.add_child(_link_button)
	_link.status_changed.connect(_on_link_status)
	_refresh_link_button()
	return row


func _on_link_status(text: String) -> void:
	_link_label.text = text
	_refresh_link_button()


func _refresh_link_button() -> void:
	_link_button.text = "Cancel" if _link.busy else ("Disconnect" if _link.is_linked() else "Connect to the voices")
	_link_button.tooltip_text = "Opens your browser to sign in. The game never sees a password or an API key."


func _on_link_pressed() -> void:
	if _link.busy:
		_link.cancel()
	elif _link.is_linked():
		_link.disconnect_link()
	else:
		_link.start()
	_refresh_link_button()


## Two presses (no system dialog): erase the persistent narrative history.
## Telephone consent is separate (asked for every real call) and unaffected.
func _on_forget() -> void:
	if Time.get_ticks_msec() > _forget_armed:
		_forget_armed = Time.get_ticks_msec() + 5000
		_forget.text = "Press again to forget every earlier night, description and memory. This cannot be undone."
		return
	_forget_armed = 0
	MemoryStore.erase_narrative()
	_forget.text = "Forgotten. Settings were kept."
