class_name PerceptionFamilies
extends RefCounted
## Plain-language names and legend colours of the perception effect families
## (PerceptionProfile.FAMILIES), read from data/perception_lexicon.json.
## The same file drives the offline interpreter and the proxy's mock mode.

const LEXICON_PATH := "res://data/perception_lexicon.json"
## Families that only render inside the bedroom (room shaders).
const ROOM_ONLY := ["breathe", "pattern", "scale", "space", "city"]

static var _lexicon: Dictionary = {}


static func lexicon() -> Dictionary:
	if _lexicon.is_empty():
		var f := FileAccess.open(LEXICON_PATH, FileAccess.READ)
		if f:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				_lexicon = parsed
		if _lexicon.is_empty():
			push_warning("PerceptionFamilies: %s missing or invalid" % LEXICON_PATH)
			_lexicon = {"families": {}}
	return _lexicon


static func all() -> Array:
	return PerceptionProfile.FAMILIES


static func _entry(family: String) -> Dictionary:
	var fams: Dictionary = lexicon().get("families", {})
	var e: Variant = fams.get(family, {})
	return e if e is Dictionary else {}


static func label(family: String) -> String:
	return str(_entry(family).get("label", family.capitalize()))


static func color(family: String) -> Color:
	return Color.from_string(str(_entry(family).get("color", "#cccccc")), Color(0.8, 0.8, 0.8))


static func explains(family: String) -> String:
	return str(_entry(family).get("explains", ""))


static func keywords(family: String) -> Array:
	var k: Variant = _entry(family).get("keywords", [])
	return k if k is Array else []


static func is_family(family: String) -> bool:
	return family in PerceptionProfile.FAMILIES
