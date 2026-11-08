class_name UiStyle
extends RefCounted
## Shared fonts/label styling for the HUD and menus.

## Warm bone (text), dim bone (idle menu items) and ember (accents).
const BONE := Color(0.93, 0.89, 0.81)
const BONE_DIM := Color(0.6, 0.56, 0.5)
const EMBER := Color(0.86, 0.47, 0.27)

static var _serif: SystemFont
static var _serif_italic: SystemFont
static var _theme: Theme


static func clear_cache() -> void:
	_serif = null
	_serif_italic = null
	_theme = null


static func serif() -> SystemFont:
	if _serif == null:
		_serif = SystemFont.new()
		_serif.font_names = PackedStringArray(["Georgia", "Times New Roman", "Liberation Serif", "DejaVu Serif", "serif"])
	return _serif


static func serif_italic() -> SystemFont:
	if _serif_italic == null:
		_serif_italic = SystemFont.new()
		_serif_italic.font_names = serif().font_names
		_serif_italic.font_italic = true
	return _serif_italic


static func label(text: String, size: int, color: Color = Color(0.92, 0.88, 0.8)) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override(&"font", serif())
	l.add_theme_font_size_override(&"font_size", size)
	l.add_theme_color_override(&"font_color", color)
	l.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override(&"outline_size", maxi(2, size / 6))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## Theme for the menus (title screen, pause menu): dark glass buttons with a
## hairline border, thin ember sliders, small square check boxes.
static func menu_theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = serif()
	t.default_font_size = 18
	var text := Color(0.84, 0.8, 0.72)
	var bright := Color(1.0, 0.95, 0.87)
	t.set_stylebox(&"normal", &"Button", _box(Color(0.05, 0.035, 0.035, 0.6), Color(0.9, 0.82, 0.68, 0.16)))
	t.set_stylebox(&"hover", &"Button", _box(Color(0.12, 0.07, 0.055, 0.75), Color(EMBER, 0.55)))
	t.set_stylebox(&"pressed", &"Button", _box(Color(0.2, 0.09, 0.06, 0.85), Color(EMBER, 0.85)))
	t.set_stylebox(&"hover_pressed", &"Button", _box(Color(0.2, 0.09, 0.06, 0.85), Color(EMBER, 0.85)))
	t.set_stylebox(&"disabled", &"Button", _box(Color(0.03, 0.03, 0.03, 0.4), Color(1, 1, 1, 0.06)))
	t.set_stylebox(&"focus", &"Button", _box(Color(0, 0, 0, 0), Color(bright, 0.35), false))
	for c: StringName in [&"font_color", &"font_disabled_color"]:
		t.set_color(c, &"Button", text if c == &"font_color" else Color(text, 0.4))
	for c: StringName in [&"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color", &"font_focus_color"]:
		t.set_color(c, &"Button", bright)
	t.set_color(&"font_outline_color", &"Button", Color(0, 0, 0, 0.8))
	t.set_constant(&"outline_size", &"Button", 2)
	# Check boxes: no box of their own, a faint wash on hover.
	var empty := StyleBoxEmpty.new()
	empty.set_content_margin_all(4)
	var wash := _box(Color(1, 0.9, 0.75, 0.05), Color(0, 0, 0, 0), false)
	wash.set_content_margin_all(4)
	for s: StringName in [&"normal", &"pressed", &"disabled", &"focus"]:
		t.set_stylebox(s, &"CheckBox", empty)
	t.set_stylebox(&"hover", &"CheckBox", wash)
	t.set_stylebox(&"hover_pressed", &"CheckBox", wash)
	t.set_color(&"font_color", &"CheckBox", text)
	t.set_color(&"font_pressed_color", &"CheckBox", text)
	t.set_color(&"font_hover_color", &"CheckBox", bright)
	t.set_color(&"font_hover_pressed_color", &"CheckBox", bright)
	t.set_color(&"font_focus_color", &"CheckBox", bright)
	t.set_icon(&"unchecked", &"CheckBox", _check_icon(false))
	t.set_icon(&"checked", &"CheckBox", _check_icon(true))
	t.set_constant(&"h_separation", &"CheckBox", 10)
	# Sliders: a hairline track, ember fill, a small round grabber.
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 0.95, 0.85, 0.14)
	track.content_margin_top = 1
	track.content_margin_bottom = 1
	track.set_corner_radius_all(1)
	var fill := track.duplicate() as StyleBoxFlat
	fill.bg_color = Color(EMBER, 0.75)
	var fill_hi := track.duplicate() as StyleBoxFlat
	fill_hi.bg_color = EMBER.lightened(0.15)
	t.set_stylebox(&"slider", &"HSlider", track)
	t.set_stylebox(&"grabber_area", &"HSlider", fill)
	t.set_stylebox(&"grabber_area_highlight", &"HSlider", fill_hi)
	t.set_icon(&"grabber", &"HSlider", _dot(14, Color(0.92, 0.86, 0.76)))
	t.set_icon(&"grabber_highlight", &"HSlider", _dot(14, bright))
	t.set_icon(&"grabber_disabled", &"HSlider", _dot(14, Color(0.5, 0.5, 0.5)))
	# Tooltips.
	var tip := _box(Color(0.04, 0.03, 0.03, 0.95), Color(0.9, 0.82, 0.68, 0.25))
	tip.set_content_margin_all(10)
	t.set_stylebox(&"panel", &"TooltipPanel", tip)
	t.set_color(&"font_color", &"TooltipLabel", text)
	t.set_font_size(&"font_size", &"TooltipLabel", 15)
	_theme = t
	return t


## The dark glass panel behind the title screen's settings.
static func glass_panel() -> StyleBoxFlat:
	var s := _box(Color(0.025, 0.018, 0.02, 0.84), Color(0.9, 0.82, 0.68, 0.14))
	s.set_content_margin_all(32)
	s.shadow_color = Color(0, 0, 0, 0.5)
	s.shadow_size = 24
	return s


static func _box(bg: Color, border: Color, center: bool = true) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.draw_center = center
	s.border_color = border
	s.set_border_width_all(1)
	s.set_corner_radius_all(2)
	s.content_margin_left = 14
	s.content_margin_right = 14
	s.content_margin_top = 6
	s.content_margin_bottom = 6
	s.anti_aliasing = true
	return s


static func _dot(size: int, color: Color) -> ImageTexture:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var r := size * 0.5
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5 - r, y + 0.5 - r).length()
			var a := clampf(r - 2.0 - d + 0.5, 0.0, 1.0)
			var ring := clampf(r - d + 0.5, 0.0, 1.0) * 0.35
			img.set_pixel(x, y, Color(color, maxf(a, ring)))
	return ImageTexture.create_from_image(img)


static func _check_icon(checked: bool) -> ImageTexture:
	var n := 16
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var edge := x == 1 or y == 1 or x == n - 2 or y == n - 2
			var inside := x > 1 and y > 1 and x < n - 2 and y < n - 2
			var c := Color(0, 0, 0, 0)
			if edge and x >= 1 and y >= 1 and x <= n - 2 and y <= n - 2:
				c = Color(0.9, 0.84, 0.74, 0.7)
			elif inside:
				c = Color(0, 0, 0, 0.35)
				if checked and x > 3 and y > 3 and x < n - 4 and y < n - 4:
					c = EMBER
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)
