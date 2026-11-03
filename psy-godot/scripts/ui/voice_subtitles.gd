class_name VoiceSubtitles
extends CanvasLayer
## Subtitles for the voices: up to four stacked lines above the narration,
## each in its speaker's colour. Whispers are italic, background murmurs small
## and dim, lines spoken to the player brighter. Separate from
## GameState.narration, which stays the game's own voice.

const MAX_LINES := 4

var config: VoiceConfig
var _box: VBoxContainer
var _lines: Array[Dictionary] = [] # {label, until}
var shown: int = 0
var last_text: String = ""


func _ready() -> void:
	layer = 11
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_box = VBoxContainer.new()
	_box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_box.offset_left = -520
	_box.offset_right = 520
	_box.offset_top = -330
	_box.offset_bottom = -180
	_box.alignment = BoxContainer.ALIGNMENT_END
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override(&"separation", 4)
	root.add_child(_box)


func show_line(u: VoiceUtterance, duration: float) -> void:
	if config and not config.subtitles_enabled:
		return
	if u.is_background() and config and not config.subtitle_background_lines:
		return
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_override(&"normal_font", UiStyle.serif())
	label.add_theme_font_override(&"italics_font", UiStyle.serif())
	label.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.9))
	label.add_theme_constant_override(&"outline_size", 4)
	var size := 15 if u.is_background() else (22 if u.is_to_player() else 19)
	label.add_theme_font_size_override(&"normal_font_size", size)
	label.add_theme_font_size_override(&"italics_font_size", size)
	label.text = format(u)
	label.modulate.a = 0.0
	_box.add_child(label)
	var alpha := 0.55 if u.is_background() else 1.0
	var tw := label.create_tween()
	tw.tween_property(label, "modulate:a", alpha, 0.35)
	_lines.append({"label": label, "until": Time.get_ticks_msec() + int(maxf(duration, 2.0) * 1000.0) + 600})
	while _lines.size() > MAX_LINES:
		_retire(_lines.pop_front())
	shown += 1
	last_text = u.subtitle


static func format(u: VoiceUtterance) -> String:
	var who := "[color=#%s]%s[/color]" % [u.color.lightened(0.15).to_html(false), _esc(u.speaker_name)]
	if u.is_background():
		who += " [color=#8a8a8a](murmuring)[/color]"
	elif u.to != "all" and u.to != "player" and u.to_name != "":
		who += " [color=#8a8a8a]to %s[/color]" % _esc(u.to_name)
	var body := _esc(u.subtitle)
	if u.delivery in ["whisper", "breathy", "murmur", "mumble"]:
		body = "[i]%s[/i]" % body
	if u.is_to_player():
		body = "[color=#f4ead8]%s[/color]" % body
	else:
		body = "[color=#cfc6b8]%s[/color]" % body
	return "[center]%s: %s[/center]" % [who, body]


static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	for l in _lines.duplicate():
		if now > int(l.until):
			_lines.erase(l)
			_retire(l)


func _retire(l: Dictionary) -> void:
	var label: RichTextLabel = l.label
	if not is_instance_valid(label):
		return
	var tw := label.create_tween()
	tw.tween_property(label, "modulate:a", 0.0, 0.8)
	tw.tween_callback(label.queue_free)


func clear() -> void:
	for l in _lines:
		if is_instance_valid(l.label):
			l.label.queue_free()
	_lines.clear()
