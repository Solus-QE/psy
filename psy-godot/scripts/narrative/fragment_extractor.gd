class_name FragmentExtractor
extends RefCounted
## Validated memory specification -> reusable fragments, stored with the
## memory's record so they survive even after its full spec is pruned.
##
## Fragment: {id, record_id, type, label, salience, payload}
##   object        payload = a trimmed object entry (kind, name, material,
##                 colour, scale, behaviours, interaction): rebuilt as real
##                 3D objects by ContaminationPlanner / RoomContamination
##   architecture  payload = {"windows": {...}} or {"columns": {...}}
##   sound         payload = {"sound", "volume"}
##   weather       payload = {"kind", "intensity"}
##   sky           payload = {"top", "horizon"} (for the room's painting)
##
## Salience favours what is distinctive and personal: a named object, one
## with its own words, one that moves or watches, a single placed piece.
## Masses of trees or pews are poor fragments. The player's own interactions
## raise it further at selection time (ContaminationPlanner.touch_boost).

const MAX_OBJECT_FRAGMENTS := 6
## Distinctive kinds: recognisable when they turn up somewhere else.
const SIGNATURE_KINDS := ["statue", "mirror", "fountain", "swing", "boat", "well", "door", "altar",
	"grandfather_clock", "lamp_post", "candelabra", "chandelier", "gravestone", "bonfire", "lantern"]
## Kinds that need a ceiling or water to make sense.
const NOT_PORTABLE := ["chandelier"]


static func extract(spec: Dictionary, record_id: String) -> Array:
	var out: Array = []
	if spec.is_empty():
		return out
	var objects: Array = spec.get("objects", []) if spec.get("objects") is Array else []
	var objs: Array = []
	for i in objects.size():
		var e: Variant = objects[i]
		if not (e is Dictionary and e.get("kind") is String and e.kind in MemorySchema.OBJECT_KINDS):
			continue
		if e.kind in NOT_PORTABLE:
			continue
		var f := object_fragment(e, "%s#o%d" % [record_id, i], record_id)
		objs.append(f)
	objs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.salience > b.salience)
	out.append_array(objs.slice(0, MAX_OBJECT_FRAGMENTS))
	var arch: Dictionary = spec.get("architecture", {}) if spec.get("architecture") is Dictionary else {}
	var win: Dictionary = arch.get("windows", {}) if arch.get("windows") is Dictionary else {}
	if bool(win.get("stained", false)) and MemorySpec.has_col(win.get("glow_color")):
		out.append({"id": record_id + "#win", "record_id": record_id, "type": "architecture",
			"label": "stained glass", "salience": 0.5,
			"payload": {"windows": {"stained": true, "glow_color": win.glow_color, "style": str(win.get("style", "arched"))}}})
	var cols: Dictionary = arch.get("columns", {}) if arch.get("columns") is Dictionary else {}
	if int(cols.get("rows", 0)) > 0 and str(cols.get("material", "default")) != "default":
		out.append({"id": record_id + "#col", "record_id": record_id, "type": "architecture",
			"label": "%s columns" % str(cols.material).replace("_", " "), "salience": 0.3,
			"payload": {"columns": {"material": cols.material}}})
	var atmo: Dictionary = spec.get("atmosphere", {}) if spec.get("atmosphere") is Dictionary else {}
	var sound := str(atmo.get("sound", "none"))
	if sound in MemorySchema.SOUNDS and sound != "none":
		out.append({"id": record_id + "#snd", "record_id": record_id, "type": "sound", "label": sound,
			"salience": 0.4, "payload": {"sound": sound, "volume": clampf(float(atmo.get("sound_volume", 0.5)), 0.0, 1.0)}})
	var weather: Dictionary = spec.get("weather", {}) if spec.get("weather") is Dictionary else {}
	var wk := str(weather.get("kind", "none"))
	if wk in MemorySchema.WEATHER and wk != "none":
		out.append({"id": record_id + "#wx", "record_id": record_id, "type": "weather", "label": wk,
			"salience": 0.35, "payload": {"kind": wk, "intensity": clampf(float(weather.get("intensity", 0.5)), 0.0, 1.0)}})
	var lighting: Dictionary = spec.get("lighting", {}) if spec.get("lighting") is Dictionary else {}
	if MemorySpec.has_col(lighting.get("sky_top_color")) or MemorySpec.has_col(lighting.get("sky_horizon_color")):
		out.append({"id": record_id + "#sky", "record_id": record_id, "type": "sky", "label": "sky",
			"salience": 0.3, "payload": {"top": str(lighting.get("sky_top_color", "")), "horizon": str(lighting.get("sky_horizon_color", ""))}})
	return out


static func object_fragment(e: Dictionary, id: String, record_id: String) -> Dictionary:
	var kind: String = e.kind
	var name := str(e.get("name", "")).strip_edges()
	var it: Dictionary = e.get("interaction", {}) if e.get("interaction") is Dictionary else {}
	var behaviors: Array = e.get("behaviors", []) if e.get("behaviors") is Array else []
	var count := int(e.get("count", 1))
	var s := 0.2
	if name != "":
		s += 0.25
	if str(it.get("message", "")) != "":
		s += 0.15
	s += 0.08 * mini(behaviors.size(), 2)
	if bool(e.get("anchored", false)) or str(e.get("placement", "")) in ["explicit", "center"]:
		s += 0.1
	if kind in SIGNATURE_KINDS:
		s += 0.15
	if count > 8:
		s -= 0.2
	var payload := {
		"kind": kind,
		"name": name.left(48),
		"material": str(e.get("material", "default")),
		"color": str(e.get("color", "")),
		"scale": clampf(float(e.get("scale", 1.0)), 0.2, 4.0),
		"behaviors": behaviors.duplicate(),
		"interaction": {
			"type": str(it.get("type", "inspect")),
			"prompt": str(it.get("prompt", "")).left(48),
			"message": str(it.get("message", "")).left(300),
			"sound": str(it.get("sound", "none")),
		},
	}
	return {"id": id, "record_id": record_id, "type": "object", "label": label_for(payload),
		"salience": clampf(s, 0.05, 1.0), "payload": payload}


static func label_for(payload: Dictionary) -> String:
	var n := str(payload.get("name", ""))
	return n if n != "" else str(payload.get("kind", "thing")).replace("_", " ")
