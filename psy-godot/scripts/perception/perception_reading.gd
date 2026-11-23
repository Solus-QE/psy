class_name PerceptionReading
extends RefCounted
## Validates a perception reading: what a description of an experience means
## for each effect family. Whatever produced it (the LLM through the proxy, or
## the offline interpreter), the result is untrusted until it passes here.
##
##   {
##     "families": {family: 0..1, ...}     every known family, missing = 0
##     "phrases":  [{text, family, strength, start}]
##                 text is a real substring of the description (else dropped),
##                 start is its position (for highlighting), sorted by start
##     "summary":  <= 200 characters
##   }

const MAX_PHRASES := 12
const MAX_PHRASE_CHARS := 80
const MAX_SUMMARY := 200
const MAX_DESCRIPTION := 1200


static func sanitize(raw: Variant, description: String) -> Dictionary:
	var src: Dictionary = raw if raw is Dictionary else {}
	var fams_in: Dictionary = src.get("families", {}) if src.get("families") is Dictionary else {}
	var families := {}
	for f: String in PerceptionProfile.FAMILIES:
		families[f] = _unit(fams_in.get(f, 0.0))
	var phrases: Array = []
	var used := {}
	var list: Variant = src.get("phrases", [])
	if list is Array:
		for p: Variant in list:
			if phrases.size() >= MAX_PHRASES:
				break
			if not p is Dictionary:
				continue
			var text := str(p.get("text", "")).strip_edges().left(MAX_PHRASE_CHARS)
			var fam := str(p.get("family", ""))
			if text == "" or not PerceptionFamilies.is_family(fam):
				continue
			var start := int(p.get("start", -1)) if (p.get("start") is int or p.get("start") is float) else -1
			if start < 0 or description.substr(start, text.length()).to_lower() != text.to_lower():
				start = description.findn(text)
			if start < 0:
				continue # invented: not in what the player wrote
			var key := "%s|%d" % [fam, start]
			if used.has(key):
				continue
			used[key] = true
			phrases.append({
				"text": description.substr(start, text.length()),
				"family": fam,
				"strength": _unit(p.get("strength", families[fam])),
				"start": start,
			})
	phrases.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.start) < int(b.start))
	var summary := str(src.get("summary", "")).strip_edges().replace("\n", " ").left(MAX_SUMMARY)
	if summary == "":
		summary = summarize(families)
	return {"families": families, "phrases": phrases, "summary": summary}


static func _unit(v: Variant) -> float:
	if v is float or v is int:
		var x := float(v)
		return 0.0 if is_nan(x) else clampf(x, 0.0, 1.0)
	if v is String and (v as String).is_valid_float():
		return clampf((v as String).to_float(), 0.0, 1.0)
	return 0.0


## "Breathing surfaces (strong), distances stretching (moderate)."
static func summarize(families: Dictionary) -> String:
	var ranked: Array = []
	for f: String in families:
		if float(families[f]) >= 0.15:
			ranked.append(f)
	if ranked.is_empty():
		return "Nothing recognisable yet. Try describing what moved, changed size, colour or distance."
	ranked.sort_custom(func(a: String, b: String) -> bool: return float(families[a]) > float(families[b]))
	var parts: PackedStringArray = []
	for f: String in ranked.slice(0, 3):
		var v := float(families[f])
		var word := "strong" if v >= 0.75 else ("moderate" if v >= 0.4 else "faint")
		parts.append("%s (%s)" % [PerceptionFamilies.label(f).to_lower(), word])
	var s := ", ".join(parts)
	return s.left(1).to_upper() + s.substr(1) + "."


## The strongest families, for events and legends.
static func top(families: Dictionary, n: int = 3, min_level: float = 0.15) -> Array:
	var ranked: Array = []
	for f: String in families:
		if float(families[f]) >= min_level:
			ranked.append(f)
	ranked.sort_custom(func(a: String, b: String) -> bool: return float(families[a]) > float(families[b]))
	return ranked.slice(0, n)
