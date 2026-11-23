class_name PerceptionLegend
extends CanvasLayer
## While a described perception is shown: the words, each phrase coloured by
## the effect it drove, a bar per effect, and how to compare. This is what lets
## someone else understand what the room is showing them.
##
## Hold Tab (action perception_compare) to see the room as it is.

const ACTION := &"perception_compare"

var studio: PerceptionStudio
var director: PerceptionDirector
## Return true while something else owns the screen (the studio panel).
var is_blocked: Callable = func() -> bool: return false

var _root: Control
var _title: Label
var _words: RichTextLabel
var _summary: Label
var _bars: Dictionary = {} # family -> [row, ProgressBar, Label]
var _hint: Label
var _note: Label
var _comparing: bool = false


func _ready() -> void:
	layer = 18
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	_root.visible = false
	if studio:
		studio.reading_changed.connect(_on_reading)


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = UiStyle.menu_theme()
	add_child(_root)

	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.anchor_left = 0.0
	panel.anchor_top = 0.0
	panel.offset_left = 24
	panel.offset_top = 24
	panel.custom_minimum_size = Vector2(430, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.042, 0.055, 0.72)
	style.border_color = Color(0.76, 0.56, 0.34, 0.45)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(16)
	panel.add_theme_stylebox_override(&"panel", style)
	_root.add_child(panel)

	var v := VBoxContainer.new()
	v.add_theme_constant_override(&"separation", 8)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(v)

	_title = UiStyle.label("WHAT YOU SAW", 14, UiStyle.EMBER)
	v.add_child(_title)

	_words = RichTextLabel.new()
	_words.bbcode_enabled = true
	_words.fit_content = true
	_words.scroll_active = false
	_words.custom_minimum_size = Vector2(398, 0)
	_words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_words.add_theme_font_override(&"normal_font", UiStyle.serif_italic())
	_words.add_theme_font_size_override(&"normal_font_size", 18)
	_words.add_theme_color_override(&"default_color", UiStyle.BONE)
	v.add_child(_words)

	_summary = UiStyle.label("", 13, UiStyle.BONE_DIM)
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.custom_minimum_size = Vector2(398, 0)
	v.add_child(_summary)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", 10)
	grid.add_theme_constant_override(&"v_separation", 3)
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(grid)
	for f: String in PerceptionFamilies.all():
		var name_lbl := UiStyle.label(PerceptionFamilies.label(f), 13, PerceptionFamilies.color(f))
		name_lbl.custom_minimum_size = Vector2(170, 0)
		grid.add_child(name_lbl)
		var bar := ProgressBar.new()
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(210, 10)
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var fill := StyleBoxFlat.new()
		fill.bg_color = PerceptionFamilies.color(f)
		fill.set_corner_radius_all(3)
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(1, 1, 1, 0.07)
		bg.set_corner_radius_all(3)
		bar.add_theme_stylebox_override(&"fill", fill)
		bar.add_theme_stylebox_override(&"background", bg)
		grid.add_child(bar)
		_bars[f] = [name_lbl, bar]

	_note = UiStyle.label("", 12, UiStyle.BONE_DIM)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(398, 0)
	v.add_child(_note)

	_hint = UiStyle.label("Hold Tab to see the room as it is   ·   G to refine", 12, UiStyle.BONE_DIM)
	v.add_child(_hint)


func _on_reading(r: Dictionary) -> void:
	if r.is_empty():
		_root.visible = false
		return
	_words.text = phrase_bbcode(str(r.get("text", "")), r.get("phrases", []))
	var src := str(r.get("source", ""))
	_summary.text = "%s   [%s%s]" % [str(r.get("summary", "")), src, ", adjusted by hand" if bool(r.get("adjusted", false)) else ""]
	_refresh_bars()
	_root.visible = true


## The description with each phrase coloured by its family (BBCode-escaped).
static func phrase_bbcode(text: String, phrases: Array) -> String:
	var out := ""
	var pos := 0
	for p: Variant in phrases:
		if not p is Dictionary:
			continue
		var s := int(p.get("start", -1))
		var t := str(p.get("text", ""))
		if s < pos or s < 0 or t == "" or s + t.length() > text.length():
			continue # overlaps the previous phrase, or bad
		out += _esc(text.substr(pos, s - pos))
		var hex := PerceptionFamilies.color(str(p.get("family", ""))).to_html(false)
		out += "[color=#%s][u]%s[/u][/color]" % [hex, _esc(text.substr(s, t.length()))]
		pos = s + t.length()
	out += _esc(text.substr(pos))
	return out


static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")


func _refresh_bars() -> void:
	if studio == null or studio.reading.is_empty():
		return
	var fams: Dictionary = studio.reading.get("families", {})
	for f: String in _bars:
		var v := float(fams.get(f, 0.0))
		(_bars[f][1] as ProgressBar).value = v
		(_bars[f][0] as Label).modulate.a = 1.0 if v > 0.02 else 0.38


func _process(_delta: float) -> void:
	if studio == null or not _root:
		return
	var showing := studio.is_active()
	var blocked: bool = is_blocked.call()
	_root.visible = showing and not blocked
	var want := showing and not blocked and not get_tree().paused and Input.is_action_pressed(ACTION)
	if want != _comparing:
		_comparing = want
		studio.compare(want)
		_title.text = "THE ROOM AS IT IS" if want else "WHAT YOU SAW"
	if showing:
		_refresh_bars()
		_note.text = "" if GameState.current_world == GameState.WORLD_ROOM \
			else "Outside the bedroom only colour, fringes and trails can show."
