class_name OfflineCouncil
extends RefCounted
## The Voice Council without the voice director: the same rules as
## tools/voice_director/council.py's scripted path, from each persona's
## "council" pools (data/voices/*.json). Deterministic for a given council id
## and description.
##
##   members        up to 4 voices, by interest in "memory_forming"
##   contributions  one object + one line each, preferring offers whose
##                  keywords appear in the description, never the same kind twice
##   strike         the voice least fond of a contributor (affinity < -0.15)
##                  may strike that contribution (chance 0.75)

const MAX_MEMBERS := 4
const MAX_NAME := 48
const MAX_MESSAGE := 300
const MAX_LINE := 200
const STRIKE_AFFINITY := -0.15
const STRIKE_CHANCE := 0.75
const FORBIDDEN_KINDS := ["custom", "asset"]

## Tests: force (1) or forbid (0) the strike; -1 uses STRIKE_CHANCE.
static var strike_chance_override: float = -1.0


static func kinds() -> Array:
	return MemorySchema.OBJECT_KINDS.filter(func(k: String) -> bool: return not k in FORBIDDEN_KINDS)


## A proposed object, cleaned; {} if it can't be used.
static func clean_object(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var kind := str(raw.get("kind", "")).strip_edges().to_lower().replace(" ", "_").replace("-", "_")
	if not kind in kinds():
		return {}
	var name := " ".join(str(raw.get("name", "")).split(" ", false)).left(MAX_NAME)
	if name == "":
		name = kind.replace("_", " ")
	return {
		"kind": kind,
		"name": name,
		"message": " ".join(str(raw.get("message", "")).split(" ", false)).left(MAX_MESSAGE),
		"near": " ".join(str(raw.get("near", "")).split(" ", false)).left(MAX_NAME),
	}


static func short_name(p: VoicePersona) -> String:
	var n := p.display_name
	return n.substr(4) if n.to_lower().begins_with("the ") else n


static func affinity(p: VoicePersona, other: StringName) -> float:
	var rel: Variant = p.relationships.get(String(other), {})
	return float((rel as Dictionary).get("affinity", 0.0)) if rel is Dictionary else 0.0


## -> {"members": [StringName], "contributions": [Dictionary], "strike": Dictionary ({} if none)}
static func plan(personas: Dictionary, council_id: String, description: String) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s|%s" % [council_id, description])
	var scored: Array = []
	for p: VoicePersona in personas.values():
		scored.append([p.interest("memory_forming") * (0.7 + 0.6 * rng.randf()), p.id])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var members: Array = []
	for s: Array in scored.slice(0, maxi(2, mini(MAX_MEMBERS, scored.size()))):
		members.append(s[1])

	var words := {}
	for w: String in description.to_lower().split(" ", false):
		var clean := ""
		for ch in w:
			if ch >= "a" and ch <= "z":
				clean += ch
		if clean != "":
			words[clean] = true
	var contributions: Array = []
	var taken := {}
	for pid: StringName in members:
		var p: VoicePersona = personas[pid]
		var c := _contribution(p, council_id, words, taken, rng)
		if not c.is_empty():
			contributions.append(c)
			taken[c.object.kind] = true

	var strike := {}
	var chance := strike_chance_override if strike_chance_override >= 0.0 else STRIKE_CHANCE
	if contributions.size() >= 2:
		var best: Array = []
		for c: Dictionary in contributions:
			for pid: StringName in members:
				if String(pid) == str(c.agent):
					continue
				var aff := affinity(personas[pid], StringName(str(c.agent)))
				if aff < STRIKE_AFFINITY and (best.is_empty() or aff < float(best[0])):
					best = [aff, pid, c]
		if not best.is_empty() and rng.randf() < chance:
			var p: VoicePersona = personas[best[1]]
			var c: Dictionary = best[2]
			var owner: VoicePersona = personas[StringName(str(c.agent))]
			var pool: Array = p.council.get("strike_lines", []) if p.council.get("strike_lines") is Array else []
			var template := str(pool[rng.randi() % pool.size()]) if not pool.is_empty() else "No. Not the {object}. Take it out."
			var line := template.format({"object": c.object.name, "owner": short_name(owner)}).left(MAX_LINE)
			strike = {"agent": String(p.id), "name": p.display_name, "color": "#" + p.color.to_html(false),
				"target": c.id, "target_agent": c.agent, "object": c.object.name, "line": line, "source": "offline"}
	return {"members": members, "contributions": contributions, "strike": strike}


static func _contribution(p: VoicePersona, council_id: String, words: Dictionary, taken: Dictionary,
		rng: RandomNumberGenerator) -> Dictionary:
	var offers: Array = p.council.get("offers", []) if p.council.get("offers") is Array else []
	var matched: Array = []
	var generic: Array = []
	for off: Variant in offers:
		if not off is Dictionary:
			continue
		var kw: Array = off.get("keywords", []) if off.get("keywords") is Array else []
		if kw.is_empty():
			generic.append(off)
		else:
			for k: Variant in kw:
				if words.has(str(k).to_lower()):
					matched.append(off)
					break
	for pool: Array in [matched, generic]:
		var usable := pool.filter(func(o: Dictionary) -> bool:
			return o.get("object") is Dictionary and not taken.has(str(o.object.get("kind", ""))))
		# A seeded shuffle.
		for i in range(usable.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var t: Variant = usable[i]
			usable[i] = usable[j]
			usable[j] = t
		for off: Dictionary in usable:
			var obj := clean_object(off.object)
			var line := str(off.get("line", "")).strip_edges().left(MAX_LINE)
			if not obj.is_empty() and line != "":
				return {"id": "%s-%s" % [council_id, p.id], "agent": String(p.id), "name": p.display_name,
					"color": "#" + p.color.to_html(false), "line": line, "object": obj, "source": "offline"}
	return {}
