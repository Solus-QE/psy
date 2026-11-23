class_name HeuristicPerceptionInterpreter
extends PerceptionInterpreter
## Offline: reads a description with the keyword table in
## data/perception_lexicon.json. The memory proxy's --mock mode implements the
## same rules (tools/memory_proxy/memory_proxy.py, mock_perception), so both
## read a sentence the same way.
##
## Rules, per keyword match, looking at the 3 words before it (not across
## punctuation, so "less colour, more breathing" reads as two clauses):
##   base strength (0.7), +0.1 for each further match of the same family
##   a negation ("not", "no", ...)        -> the family is 0, unless the same
##                                           family is also mentioned positively
##   an intensifier ("very", "so", ...)   -> x1.3
##   a diminisher ("slightly", "a bit")   -> x0.5
##   "more ..." / "less ..." (the closer one wins)
##       with a previous reading: +0.25 (at least the base strength) / x0.5;
##       without one: 0.85 / 0.25
## Families the description doesn't mention keep their previous level.

const WINDOW := 3


func name() -> String:
	return "offline reading"


func interpret(text: String, previous: Dictionary, _host: Node) -> Dictionary:
	var desc := text.strip_edges().left(PerceptionReading.MAX_DESCRIPTION)
	if desc == "":
		return _fail("The description is empty.")
	return {"ok": true, "raw": read(desc, previous), "error": "", "source": name()}


## Pure: description -> raw reading ({families, phrases, summary}).
static func read(desc: String, previous: Dictionary = {}) -> Dictionary:
	var lex := PerceptionFamilies.lexicon()
	var words := _tokenize(desc)
	var prev: Dictionary = previous.get("families", {}) if previous.get("families") is Dictionary else {}
	var refining := not prev.is_empty()
	var base := float(lex.get("base_strength", 0.7))
	var bonus := float(lex.get("repeat_bonus", 0.1))
	var f_int := float(lex.get("intensifier_factor", 1.3))
	var f_dim := float(lex.get("diminisher_factor", 0.5))

	var families := {}
	for f: String in PerceptionProfile.FAMILIES:
		families[f] = clampf(float(prev.get(f, 0.0)), 0.0, 1.0)
	var phrases: Array = []
	var hits := {}     # family -> plain match count
	var level := {}    # family -> strongest plain match
	var forced := {}   # family -> [reason, value] from a negation / more / less

	for f: String in PerceptionProfile.FAMILIES:
		for kw: Variant in PerceptionFamilies.keywords(f):
			var pieces := str(kw).to_lower().split(" ", false)
			for i in words.size():
				if not _match_at(words, i, pieces):
					continue
				var end_word: Dictionary = words[i + pieces.size() - 1]
				var lo := _window_start(words, i)
				var window: Array = []
				for k in range(lo, i):
					window.append(str(words[k].w))
				var mods := _read_modifiers(lex, window)
				var first := i
				for key: String in mods:
					first = mini(first, lo + int(mods[key]))
				var span_start: int = int(words[first].start)
				var phrase := desc.substr(span_start, int(end_word.end) - span_start)
				var change := ""
				if mods.has("increase") or mods.has("decrease"):
					change = "increase" if int(mods.get("increase", -1)) > int(mods.get("decrease", -1)) else "decrease"
				var strength := base
				if mods.has("negations"):
					strength = 0.0
					if not forced.has(f):
						forced[f] = ["negated", 0.0]
				elif change == "decrease":
					strength = (float(families[f]) * 0.5) if refining else 0.25
					forced[f] = ["changed", strength]
				elif change == "increase":
					strength = minf(1.0, maxf(base, float(families[f]) + 0.25)) if refining else 0.85
					forced[f] = ["changed", strength]
				else:
					if mods.has("intensifiers"):
						strength *= f_int
					if mods.has("diminishers"):
						strength *= f_dim
					strength = clampf(strength, 0.0, 1.0)
					hits[f] = int(hits.get(f, 0)) + 1
					level[f] = maxf(float(level.get(f, 0.0)), strength)
				phrases.append({"text": phrase, "family": f, "strength": snappedf(strength, 0.01), "start": span_start})

	for f: String in level:
		var v := clampf(float(level[f]) + bonus * (int(hits[f]) - 1), 0.0, 1.0)
		families[f] = maxf(float(families[f]), v) if refining else v
	for f: String in forced:
		if forced[f][0] == "negated" and level.has(f):
			continue # "not blurry, but doubled": the positive mention wins
		families[f] = clampf(float(forced[f][1]), 0.0, 1.0)
	for f: String in families:
		families[f] = snappedf(float(families[f]), 0.01)
	# Overlapping keywords ("far" inside "far away"): keep the longest span per start.
	phrases.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (a.text as String).length() > (b.text as String).length())
	var kept: Array = []
	var covered: Array = [] # [start, end, family]
	for p: Dictionary in phrases:
		var s := int(p.start)
		var e := s + (p.text as String).length()
		var dup := false
		for c: Array in covered:
			if c[2] == p.family and s < int(c[1]) and e > int(c[0]):
				dup = true
				break
		if not dup:
			covered.append([s, e, p.family])
			kept.append(p)
	return {"families": families, "phrases": kept, "summary": PerceptionReading.summarize(families)}


const CLAUSE_BREAKS := ",.;:!?()\n"


## Lowercase words with their character spans, and whether punctuation comes
## right before them (brk). Apostrophes stay inside words.
static func _tokenize(text: String) -> Array:
	var out: Array = []
	var lower := text.to_lower().replace("’", "'")
	var i := 0
	var n := lower.length()
	var brk := false
	while i < n:
		var c := lower.unicode_at(i)
		if _is_word_char(c):
			var s := i
			while i < n and (_is_word_char(lower.unicode_at(i)) or lower[i] == "'"):
				i += 1
			out.append({"w": lower.substr(s, i - s).trim_suffix("'"), "start": s, "end": i, "brk": brk})
			brk = false
		else:
			if CLAUSE_BREAKS.contains(lower[i]):
				brk = true
			i += 1
	return out


## First index of the window before word i: up to WINDOW words, not across a clause break.
static func _window_start(words: Array, i: int) -> int:
	var lo := i
	while lo > 0 and i - lo < WINDOW and not bool(words[lo].brk):
		lo -= 1
	return lo


static func _is_word_char(c: int) -> bool:
	return (c >= 97 and c <= 122) or (c >= 48 and c <= 57)


static func _match_at(words: Array, i: int, pieces: PackedStringArray) -> bool:
	if i + pieces.size() > words.size():
		return false
	for k in pieces.size():
		var p := pieces[k]
		var w := str(words[i + k].w)
		if p.ends_with("*"):
			if not w.begins_with(p.trim_suffix("*")):
				return false
		elif w != p:
			return false
	return true


## {kind: position in window} for each modifier kind found (rightmost occurrence).
static func _read_modifiers(lex: Dictionary, window: Array) -> Dictionary:
	var found := {}
	for key: String in ["negations", "intensifiers", "diminishers", "increase", "decrease"]:
		var list: Variant = lex.get(key, [])
		if not list is Array:
			continue
		for m: Variant in list:
			var pieces := str(m).split(" ", false)
			var s := window.size() - pieces.size()
			while s >= 0:
				var ok := true
				for k in pieces.size():
					if window[s + k] != pieces[k]:
						ok = false
						break
				if ok:
					found[key] = maxi(int(found.get(key, -1)), s)
					break
				s -= 1
	return found
