class_name PhoneCallUI
extends CanvasLayer
## Provisional telephone: an incoming-call card while ringing ([E] answer,
## [X] let it ring), then a call panel with the caller's words and a text box
## for the player's description. The mic button is a placeholder for the
## future microphone input. Does not pause the game.

signal answered
signal ignored
signal submitted(text: String)
signal hung_up

enum Mode { HIDDEN, RINGING, CONNECTED }

var mode: Mode = Mode.HIDDEN
var input: LineEdit
var _ring_card: PanelContainer
var _ring_label: Label
var _call_panel: PanelContainer
var _dim: ColorRect
var _caller_label: Label
var _log: RichTextLabel
var _send: Button
var _hang: Button
var _status: Label


func _ready() -> void:
	layer = 60
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	_set_mode(Mode.HIDDEN)


func show_ringing(caller: String) -> void:
	_ring_label.text = "The telephone is ringing.\n%s\n[E] Answer    [X] Let it ring" % caller
	_set_mode(Mode.RINGING)


func show_connected(caller: String) -> void:
	_caller_label.text = "On the line: %s" % caller
	_log.text = ""
	input.text = ""
	set_input_enabled(false)
	_set_mode(Mode.CONNECTED)


func hide_all() -> void:
	_set_mode(Mode.HIDDEN)


func add_caller_line(speaker: String, color: Color, text: String) -> void:
	_log.append_text("[color=#%s]%s:[/color] %s\n" % [color.to_html(false), speaker, text.replace("[", "[lb]")])


func add_player_line(text: String) -> void:
	_log.append_text("[color=#9a9a9a]You:[/color] [i]%s[/i]\n" % text.replace("[", "[lb]"))


func set_status(text: String) -> void:
	_status.text = text


func set_input_enabled(on: bool) -> void:
	input.editable = on
	_send.disabled = not on
	if on and mode == Mode.CONNECTED:
		input.grab_focus()


func _set_mode(m: Mode) -> void:
	mode = m
	_ring_card.visible = m == Mode.RINGING
	_call_panel.visible = m == Mode.CONNECTED
	_dim.visible = m == Mode.CONNECTED


func _input(event: InputEvent) -> void:
	if mode != Mode.RINGING or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key := (event as InputEventKey).physical_keycode
	if key == KEY_E:
		answered.emit()
		get_viewport().set_input_as_handled()
	elif key == KEY_X:
		ignored.emit()
		get_viewport().set_input_as_handled()


func _submit(_t: String = "") -> void:
	var text := input.text.strip_edges()
	if text == "" or not input.editable:
		return
	input.text = ""
	submitted.emit(text)


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_dim = ColorRect.new()
	_dim.color = Color(0, 0, 0, 0.35)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_dim)

	_ring_card = _panel(Color(0.07, 0.06, 0.06, 0.88))
	_ring_card.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_ring_card.offset_left = -400
	_ring_card.offset_right = -24
	_ring_card.offset_top = 24
	_ring_card.offset_bottom = 130
	_ring_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_ring_card)
	_ring_label = UiStyle.label("", 18)
	_ring_card.add_child(_ring_label)

	_call_panel = _panel(Color(0.05, 0.05, 0.06, 0.95))
	_call_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_call_panel.offset_left = -330
	_call_panel.offset_right = 330
	_call_panel.offset_top = -210
	_call_panel.offset_bottom = 210
	root.add_child(_call_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 8)
	_call_panel.add_child(box)
	_caller_label = UiStyle.label("", 22)
	box.add_child(_caller_label)
	_log = RichTextLabel.new()
	_log.bbcode_enabled = true
	_log.scroll_following = true
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log.add_theme_font_override(&"normal_font", UiStyle.serif())
	_log.add_theme_font_override(&"italics_font", UiStyle.serif())
	_log.add_theme_font_size_override(&"normal_font_size", 17)
	_log.add_theme_font_size_override(&"italics_font_size", 17)
	box.add_child(_log)
	var row := HBoxContainer.new()
	box.add_child(row)
	input = LineEdit.new()
	input.placeholder_text = "Describe it..."
	input.max_length = 1200
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.text_submitted.connect(_submit)
	row.add_child(input)
	_send = Button.new()
	_send.text = "Say it"
	_send.pressed.connect(_submit)
	row.add_child(_send)
	var mic := Button.new()
	mic.text = "Mic"
	mic.disabled = true
	mic.tooltip_text = "Microphone input is not available yet (PhoneInputSource extension point)."
	row.add_child(mic)
	var bottom := HBoxContainer.new()
	box.add_child(bottom)
	_status = Label.new()
	_status.add_theme_font_size_override(&"font_size", 13)
	_status.add_theme_color_override(&"font_color", Color(0.65, 0.65, 0.6))
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(_status)
	_hang = Button.new()
	_hang.text = "Hang up"
	_hang.pressed.connect(func() -> void: hung_up.emit())
	bottom.add_child(_hang)


static func _panel(color: Color) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(16)
	sb.border_color = Color(0.4, 0.33, 0.25, 0.6)
	sb.set_border_width_all(1)
	p.add_theme_stylebox_override(&"panel", sb)
	return p
