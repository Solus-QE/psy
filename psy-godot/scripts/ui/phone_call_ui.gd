class_name PhoneCallUI
extends CanvasLayer
## The telephone: an incoming-call card while ringing ([E] answer, [X] let it
## ring), then a call panel with the caller's words and a text box for the
## player's description (the in-game call, also the mock mode).
## Milestone 3B adds, when the voice director can place real calls:
##   CONSENT  explicit opt-in: the player may enter their own number and agree to
##            one call now, then confirm it once more; or answer here instead.
##            The number is never stored and the field is cleared on close.
##   REMOTE   the call is on the player's real phone: live status and captions,
##            Cancel / Hang up (Esc), and after a failure "Answer here instead".
## Does not pause the game.

signal answered
signal ignored
signal submitted(text: String)
signal hung_up
## Consent screen (real telephone)
signal consent_number(number: String)
signal consent_confirmed
signal consent_back
signal consent_declined
signal answer_here
signal transcript_confirmed(text: String)

enum Mode { HIDDEN, RINGING, CONNECTED, CONSENT, REMOTE, REVIEW }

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
var _input_row: HBoxContainer
var _alt: Button
var _review: PanelContainer
var transcript_edit: TextEdit
var _use_transcript: Button
# Consent
var _consent: PanelContainer
var _consent_title: Label
var _consent_body: Label
var number_input: LineEdit
var agree: CheckBox
var _number_hint: Label
var _consent_error: Label
var _call_me: Button
var _here: Button
var _not_now: Button
var _ask_box: VBoxContainer
var _confirm_box: VBoxContainer
var _confirm_label: Label
var confirm_button: Button
var _back: Button
var remote_simulated: bool = false
var _opening_call: bool = false


func _ready() -> void:
	layer = 60
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	_set_mode(Mode.HIDDEN)


func show_ringing(caller: String, opening: bool = false) -> void:
	_ring_label.text = "Telephone ringing\n[E] Answer    [X] Let it ring" if opening else \
		"The telephone is ringing.\n%s\n[E] Answer    [X] Let it ring" % caller
	_set_mode(Mode.RINGING)


func show_connected(caller: String) -> void:
	_layout_call(false)
	_caller_label.text = "On the line: %s" % caller
	_log.text = ""
	input.text = ""
	set_input_enabled(false)
	_set_mode(Mode.CONNECTED)


func show_opening_call(question: String) -> void:
	show_connected("")
	_layout_call(true)
	_caller_label.text = question
	input.placeholder_text = "A place, with one detail that matters"
	_status.text = ""


func hide_all() -> void:
	_set_mode(Mode.HIDDEN)


func show_transcript_review(transcript: String) -> void:
	_set_mode(Mode.REVIEW)
	transcript_edit.text = transcript
	_update_transcript_action()
	_use_transcript.grab_focus()


## Real-telephone opt-in. `info`: {"max_call_seconds", "simulated"}.
func show_consent(caller: String, info: Dictionary) -> void:
	var minutes := maxi(1, int(ceil(float(info.get("max_call_seconds", 180)) / 60.0)))
	_consent_title.text = "%s can call your phone." % caller
	_consent_body.text = ("Answer on your phone and describe a place out loud. Your words become a place you can visit.\n\n"
		+ "One call, up to %d minutes. You can hang up anytime. " % minutes
		+ "The number is used for this call only and is never saved. Standard incoming-call charges may apply.")
	if bool(info.get("simulated", false)):
		_consent_body.text += "\n\n(Simulated telephone: no real call is placed. Any valid number works.)"
	number_input.text = ""
	agree.button_pressed = false
	_consent_error.text = ""
	_ask_box.visible = true
	_confirm_box.visible = false
	_set_consent_busy(false)
	_update_consent()
	_set_mode(Mode.CONSENT)
	number_input.grab_focus()


func show_consent_confirm(masked: String) -> void:
	_confirm_label.text = "Call %s now?\nOne call, from the game's own number." % masked
	_ask_box.visible = false
	_confirm_box.visible = true
	_consent_error.text = ""
	_set_consent_busy(false)
	confirm_button.grab_focus()


func back_to_consent_number() -> void:
	_ask_box.visible = true
	_confirm_box.visible = false
	_set_consent_busy(false)
	_update_consent()


func consent_error(text: String) -> void:
	_consent_error.text = text
	_set_consent_busy(false)
	back_to_consent_number()


func _set_consent_busy(busy: bool) -> void:
	_call_me.disabled = busy or not _consent_valid()
	confirm_button.disabled = busy
	_back.disabled = busy
	number_input.editable = not busy


func _consent_valid() -> bool:
	return RemotePhoneLine.is_valid_number(number_input.text) and agree.button_pressed


func _update_consent(_v: Variant = null) -> void:
	var t := number_input.text.strip_edges()
	if t == "":
		_number_hint.text = "International format: + country code, then the number (e.g. +1 555 010 0100)."
	elif RemotePhoneLine.is_valid_number(t):
		_number_hint.text = "Looks right."
	else:
		_number_hint.text = "Start with + and the country code; digits only after that."
	_call_me.disabled = not _consent_valid()


## The call is on the player's real phone.
func show_remote(caller: String, simulated: bool) -> void:
	_layout_call(false)
	remote_simulated = simulated
	_caller_label.text = "On your telephone: %s" % caller
	_log.text = ""
	input.text = ""
	input.placeholder_text = "(simulated phone) say..."
	_set_mode(Mode.REMOTE)
	_input_row.visible = simulated
	_hang.text = "Cancel call"
	_alt.visible = false
	set_input_enabled(simulated)


func set_remote_connected() -> void:
	_hang.text = "Hang up"


## After a failed or unanswered real call: offer the in-game call, or close.
func show_remote_failed(text: String) -> void:
	set_status(text)
	_input_row.visible = false
	_hang.text = "Close"
	_alt.visible = true


func add_caller_line(speaker: String, color: Color, text: String) -> void:
	_log.append_text("[color=#%s]%s:[/color] %s\n" % [color.to_html(false), speaker, text.replace("[", "[lb]")])


func add_player_line(text: String) -> void:
	_log.append_text("[color=#9a9a9a]You:[/color] [i]%s[/i]\n" % text.replace("[", "[lb]"))


func set_status(text: String) -> void:
	_status.text = text


func set_input_enabled(on: bool) -> void:
	input.editable = on
	_send.disabled = not on
	if on and (mode == Mode.CONNECTED or mode == Mode.REMOTE):
		input.grab_focus()


func _layout_call(opening: bool) -> void:
	_opening_call = opening
	_log.visible = not opening
	_call_panel.offset_top = -72 if opening else -210
	_call_panel.offset_bottom = 72 if opening else 210


func _set_mode(m: Mode) -> void:
	mode = m
	_ring_card.visible = m == Mode.RINGING
	_call_panel.visible = m == Mode.CONNECTED or m == Mode.REMOTE
	_consent.visible = m == Mode.CONSENT
	_review.visible = m == Mode.REVIEW
	_dim.visible = m in [Mode.CONNECTED, Mode.CONSENT, Mode.REMOTE, Mode.REVIEW]
	if m != Mode.REVIEW:
		transcript_edit.clear()
	if m != Mode.REMOTE:
		_input_row.visible = true
		input.placeholder_text = "Describe it..."
		_hang.text = "Hang up"
		_alt.visible = false
	if m != Mode.CONSENT and number_input:
		number_input.text = "" # the number is never kept on screen or in memory
		agree.button_pressed = false


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key := (event as InputEventKey).physical_keycode
	if key == KEY_ESCAPE and (mode == Mode.CONSENT or mode == Mode.REMOTE or mode == Mode.REVIEW \
			or (mode == Mode.CONNECTED and _opening_call)):
		if mode == Mode.CONSENT:
			consent_declined.emit()
		else:
			hung_up.emit()
		get_viewport().set_input_as_handled()
		return
	if mode != Mode.RINGING:
		return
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
	_input_row = row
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
	var bottom := HBoxContainer.new()
	box.add_child(bottom)
	_status = Label.new()
	_status.add_theme_font_size_override(&"font_size", 13)
	_status.add_theme_color_override(&"font_color", Color(0.65, 0.65, 0.6))
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(_status)
	_alt = Button.new()
	_alt.text = "Answer here instead"
	_alt.visible = false
	_alt.pressed.connect(func() -> void: answer_here.emit())
	bottom.add_child(_alt)
	_hang = Button.new()
	_hang.text = "Hang up"
	_hang.pressed.connect(func() -> void: hung_up.emit())
	bottom.add_child(_hang)
	_build_consent(root)
	_build_transcript_review(root)


func _build_transcript_review(root: Control) -> void:
	_review = _panel(Color(0.05, 0.05, 0.06, 0.96))
	_review.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_review.offset_left = -310
	_review.offset_right = 310
	_review.offset_top = -130
	_review.offset_bottom = 130
	root.add_child(_review)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 12)
	_review.add_child(box)
	box.add_child(UiStyle.label("Is this the place you described?", 22))
	box.add_child(UiStyle.label("Correct any misheard words and add any details the call missed.", 16))
	transcript_edit = TextEdit.new()
	transcript_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	transcript_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	transcript_edit.text_changed.connect(_update_transcript_action)
	box.add_child(transcript_edit)
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override(&"separation", 8)
	box.add_child(actions)
	var discard := Button.new()
	discard.text = "Discard"
	discard.pressed.connect(func() -> void: hung_up.emit())
	actions.add_child(discard)
	_use_transcript = Button.new()
	_use_transcript.text = "Make memory"
	_use_transcript.pressed.connect(func() -> void:
		transcript_confirmed.emit(transcript_edit.text.strip_edges().left(3000)))
	actions.add_child(_use_transcript)


func _update_transcript_action() -> void:
	_use_transcript.disabled = transcript_edit.text.strip_edges().is_empty()


func _build_consent(root: Control) -> void:
	_consent = _panel(Color(0.05, 0.05, 0.06, 0.96))
	_consent.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_consent.offset_left = -340
	_consent.offset_right = 340
	_consent.offset_top = -250
	_consent.offset_bottom = 250
	root.add_child(_consent)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 10)
	_consent.add_child(box)
	_consent_title = UiStyle.label("", 22)
	_consent_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_consent_title)
	_consent_body = Label.new()
	_consent_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_consent_body.add_theme_font_size_override(&"font_size", 15)
	_consent_body.add_theme_color_override(&"font_color", Color(0.82, 0.8, 0.74))
	box.add_child(_consent_body)

	_ask_box = VBoxContainer.new()
	_ask_box.add_theme_constant_override(&"separation", 6)
	box.add_child(_ask_box)
	number_input = LineEdit.new()
	number_input.placeholder_text = "+1 555 010 0100"
	number_input.max_length = 24
	number_input.secret = false
	number_input.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_PHONE
	number_input.context_menu_enabled = false
	number_input.text_changed.connect(_update_consent)
	number_input.text_submitted.connect(func(_t: String) -> void:
		if _consent_valid():
			_request_call())
	_ask_box.add_child(number_input)
	_number_hint = Label.new()
	_number_hint.add_theme_font_size_override(&"font_size", 12)
	_number_hint.add_theme_color_override(&"font_color", Color(0.6, 0.6, 0.56))
	_ask_box.add_child(_number_hint)
	agree = CheckBox.new()
	agree.text = "This is my own phone, and I agree to receive this one call now."
	agree.toggled.connect(_update_consent)
	_ask_box.add_child(agree)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 8)
	_ask_box.add_child(row)
	_call_me = Button.new()
	_call_me.text = "Call my phone"
	_call_me.pressed.connect(_request_call)
	row.add_child(_call_me)
	_here = Button.new()
	_here.text = "Answer here instead"
	_here.pressed.connect(func() -> void: answer_here.emit())
	row.add_child(_here)
	_not_now = Button.new()
	_not_now.text = "Not now"
	_not_now.pressed.connect(func() -> void: consent_declined.emit())
	row.add_child(_not_now)

	_confirm_box = VBoxContainer.new()
	_confirm_box.add_theme_constant_override(&"separation", 8)
	_confirm_box.visible = false
	box.add_child(_confirm_box)
	_confirm_label = UiStyle.label("", 19)
	_confirm_box.add_child(_confirm_label)
	var crow := HBoxContainer.new()
	crow.add_theme_constant_override(&"separation", 8)
	_confirm_box.add_child(crow)
	confirm_button = Button.new()
	confirm_button.text = "Yes, call me"
	confirm_button.pressed.connect(func() -> void:
		_set_consent_busy(true)
		consent_confirmed.emit())
	crow.add_child(confirm_button)
	_back = Button.new()
	_back.text = "Back"
	_back.pressed.connect(func() -> void:
		back_to_consent_number()
		consent_back.emit())
	crow.add_child(_back)

	_consent_error = Label.new()
	_consent_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_consent_error.add_theme_font_size_override(&"font_size", 13)
	_consent_error.add_theme_color_override(&"font_color", Color(0.95, 0.5, 0.45))
	box.add_child(_consent_error)


func _request_call() -> void:
	if not _consent_valid():
		return
	_set_consent_busy(true)
	_call_me.disabled = true
	consent_number.emit(RemotePhoneLine.normalize_number(number_input.text))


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
