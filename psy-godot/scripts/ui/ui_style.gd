class_name UiStyle
extends RefCounted
## Shared fonts/label styling for the HUD and menus.

static var _serif: SystemFont


static func serif() -> SystemFont:
	if _serif == null:
		_serif = SystemFont.new()
		_serif.font_names = PackedStringArray(["Georgia", "Times New Roman", "Liberation Serif", "DejaVu Serif", "serif"])
	return _serif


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
