class_name ContaminationPlanner
extends RefCounted
## Cross-playthrough memory contamination: carry fragments of earlier
## memories into a newly formed one, as real objects in its world.
##
##   plan(validated spec, history, stage, playthrough) -> {
##     spec      the contaminated spec, re-validated (or the original),
##     injected  [{fragment_id, record_id, title, label, type, entry_index, familiar}],
##     reason    why nothing was injected ("" when something was)
##   }
##
## Only memories from *other* playthroughs contribute. Candidates are ranked by
## their own salience, by how much the player engaged with them (touch_boost)
## and by recency, so what returns is what the player saw and touched, not
## something random. Injected objects keep their name, material, colour,
## behaviours and words; inspected after the watch is wound they read as
## familiar. The result goes through MemorySpecValidator again, so the
## builder only ever sees a normal, valid specification; if validation fails
## the original is used unchanged.

const TOUCH_BOOST := 0.35
const RECENCY_DECAY := 0.8
const FAMILIAR := [
	"You have stood in front of this before.",
	"It was somewhere else, last time.",
	"It followed you here. It always does.",
	"Warm, as if someone set it down a moment ago. Someone set it down a moment ago.",
	"You know the weight of it without lifting it.",
]
const FAMILIAR_NAMED := [
	"It was in \"%s\". You left it there.",
	"The last time you saw it was in \"%s\". It has not forgotten you either.",
]


static func plan(spec: Dictionary, history: NarrativeHistory, stage: NarrativeStage, playthrough: String,
		forced: bool = false) -> Dictionary:
	var result := {"spec": spec, "injected": [], "reason": ""}
	if spec.is_empty() or not spec.get("objects") is Array:
		result.reason = "no specification"
		return result
	if history == null or stage == null:
		result.reason = "no history"
		return result
	if stage.max_object_fragments <= 0 and not stage.architecture_fragments and not stage.sound_fragment:
		result.reason = "stage %s carries nothing" % stage.id
		return result
	var past := history.past_memories(playthrough)
	if past.is_empty():
		result.reason = "no earlier memories"
		return result
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d|%s|%s" % [int(spec.get("seed", 0)), playthrough, str(spec.get("title", ""))])
	if not forced and rng.randf() > stage.memory_fragment_chance:
		result.reason = "chance"
		return result

	var touches := history.touches()
	var candidates := rank(past, touches)
	var out: Dictionary = spec.duplicate(true)
	var objects: Array = out.objects
	var instances := 0
	for o: Dictionary in objects:
		instances += int(o.get("count", 1))
	var injected: Array = []
	var used_labels := {}
	# Labels already present in the new memory are not "fragments" of anything.
	for o: Dictionary in objects:
		used_labels[FragmentExtractor.label_for(o)] = true

	var wanted := rng.randi_range(1, maxi(1, stage.max_object_fragments)) if stage.max_object_fragments > 0 else 0
	for c: Dictionary in candidates:
		if injected.size() >= wanted:
			break
		var f: Dictionary = c.fragment
		if f.type != "object" or used_labels.has(f.label):
			continue
		if objects.size() >= MemorySchema.MAX_OBJECT_ENTRIES:
			break
		var count := rng.randi_range(1, maxi(1, stage.max_fragment_count))
		if instances + count > MemorySchema.MAX_TOTAL_INSTANCES:
			break
		var familiar: String = FAMILIAR[rng.randi() % FAMILIAR.size()]
		if rng.randf() < stage.name_source_chance:
			familiar = FAMILIAR_NAMED[rng.randi() % FAMILIAR_NAMED.size()] % str(c.title).left(60)
		var entry := entry_from_fragment(f.payload, count, "path" if injected.is_empty() else "scatter", familiar)
		objects.append(entry)
		instances += count
		used_labels[f.label] = true
		injected.append({"fragment_id": f.id, "record_id": f.record_id, "title": c.title, "label": f.label,
			"type": "object", "kind": f.payload.kind, "entry_index": objects.size() - 1, "familiar": familiar})

	if stage.architecture_fragments and MemorySchema.is_interior(str(out.layout.kind)):
		var win: Dictionary = out.architecture.windows
		if int(win.get("per_side", 0)) > 0 and not bool(win.get("stained", false)):
			for c: Dictionary in candidates:
				var f: Dictionary = c.fragment
				if f.type == "architecture" and (f.payload as Dictionary).has("windows"):
					win["stained"] = true
					win["glow_color"] = f.payload.windows.glow_color
					injected.append({"fragment_id": f.id, "record_id": f.record_id, "title": c.title, "label": f.label,
						"type": "architecture", "entry_index": -1})
					break
	if stage.sound_fragment and str(out.atmosphere.get("sound", "none")) == "none":
		for c: Dictionary in candidates:
			var f: Dictionary = c.fragment
			if f.type == "sound":
				out.atmosphere["sound"] = f.payload.sound
				out.atmosphere["sound_volume"] = clampf(float(f.payload.volume) * 0.6, 0.1, 0.6)
				injected.append({"fragment_id": f.id, "record_id": f.record_id, "title": c.title, "label": f.label,
					"type": "sound", "entry_index": -1})
				break
	if stage.weather_fragment and str(out.weather.get("kind", "none")) == "none":
		for c: Dictionary in candidates:
			var f: Dictionary = c.fragment
			if f.type == "weather":
				out.weather["kind"] = f.payload.kind
				out.weather["intensity"] = clampf(float(f.payload.intensity) * 0.5, 0.1, 0.6)
				injected.append({"fragment_id": f.id, "record_id": f.record_id, "title": c.title, "label": f.label,
					"type": "weather", "entry_index": -1})
				break

	if injected.is_empty():
		result.reason = "no usable fragments"
		return result
	var res := MemorySpecValidator.validate(out)
	if not res.ok:
		result.reason = "contaminated spec failed validation: %s" % "; ".join(res.errors.slice(0, 2))
		return result
	# The validator may drop entries it cannot use; re-check the indices.
	var final_objects: Array = res.spec.objects
	for inj: Dictionary in injected:
		var idx: int = inj.entry_index
		if idx >= 0 and (idx >= final_objects.size() or final_objects[idx].kind != inj.kind):
			inj.entry_index = -1
	result.spec = res.spec
	result.injected = injected
	return result


## Every fragment of the given memories (newest first), scored. -> [{fragment, title, score}]
static func rank(past: Array, touches: Dictionary) -> Array:
	var out: Array = []
	var age := 0
	for r: Dictionary in past:
		var title := str(r.data.get("title", ""))
		var recency := pow(RECENCY_DECAY, age)
		age += 1
		# Milestone 8: a memory left to crumble in the Imagined City comes back less.
		recency *= pow(0.5, int(r.data.get("crumbled", 0)))
		for f: Variant in r.data.get("fragments", []):
			if not f is Dictionary or not (f as Dictionary).has("type"):
				continue
			var t := int(touches.get("%s|%s" % [r.id, str(f.get("label", ""))], 0))
			var s := float(f.get("salience", 0.3)) + TOUCH_BOOST * mini(t, 2)
			out.append({"fragment": f, "title": title, "score": s * recency, "touched": t})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.score > b.score)
	return out


## A schema-shaped object entry from an object fragment's payload.
static func entry_from_fragment(p: Dictionary, count: int, placement: String, familiar: String) -> Dictionary:
	var it: Dictionary = p.get("interaction", {}) if p.get("interaction") is Dictionary else {}
	var kind := str(p.get("kind", "rock"))
	var action := str(it.get("type", "inspect"))
	if action == "none":
		action = "inspect"
	var e := {
		"kind": kind,
		"name": str(p.get("name", "")),
		"count": count,
		"placement": placement,
		"material": str(p.get("material", "default")),
		"scale": float(p.get("scale", 1.0)),
		"behaviors": (p.get("behaviors", []) as Array).duplicate() if p.get("behaviors") is Array else [],
		"interaction": {
			"type": action,
			"prompt": str(it.get("prompt", "")),
			"message": str(it.get("message", "")),
			"altered_message": familiar,
			"sound": str(it.get("sound", "none")),
		},
	}
	if MemorySpec.has_col(p.get("color")):
		e["color"] = p.color
	return e
