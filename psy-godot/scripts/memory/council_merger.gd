class_name CouncilMerger
extends RefCounted
## The Voice Council's additions become real objects in a forming memory.
##
##   merge(validated spec, contributions) -> {
##     spec      the spec with one object entry per accepted contribution,
##               re-validated (or the original, unchanged, if that fails)
##     authored  [{agent, name, color, label, kind, entry_index, line, contribution_id}]
##     reason    why nothing was added ("" when something was)
##   }
##
## Modelled on ContaminationPlanner: the schema does not change; who added
## what is a side list keyed by entry_index, and MemorySystem tags the built
## objects with it (meta "author"). A contribution that names something from
## the description ("near") is placed around it when that object exists.

const PROMPT_MAX := 48


static func merge(spec: Dictionary, contributions: Array) -> Dictionary:
	var result := {"spec": spec, "authored": [], "reason": ""}
	if contributions.is_empty():
		result.reason = "no contributions"
		return result
	if spec.is_empty() or not spec.get("objects") is Array:
		result.reason = "no specification"
		return result
	var with_anchors := _build(spec, contributions, true)
	var res := MemorySpecValidator.validate(with_anchors.spec)
	if not res.ok:
		with_anchors = _build(spec, contributions, false)
		res = MemorySpecValidator.validate(with_anchors.spec)
	if not res.ok or (with_anchors.authored as Array).is_empty():
		result.reason = "the council's additions did not validate" if not res.ok else "nothing usable"
		return result
	var final_objects: Array = res.spec.objects
	var authored: Array = []
	for a: Dictionary in with_anchors.authored:
		var idx := int(a.entry_index)
		if idx >= 0 and idx < final_objects.size() and str(final_objects[idx].kind) == str(a.kind):
			authored.append(a)
	result.spec = res.spec
	result.authored = authored
	return result


static func _build(spec: Dictionary, contributions: Array, anchors: bool) -> Dictionary:
	var out: Dictionary = spec.duplicate(true)
	var objects: Array = out.objects
	var instances := 0
	for o: Dictionary in objects:
		instances += int(o.get("count", 1))
	var authored: Array = []
	var used_agents := {}
	for c: Variant in contributions:
		if not c is Dictionary:
			continue
		var obj := OfflineCouncil.clean_object(c.get("object"))
		var agent := str(c.get("agent", ""))
		var line := str(c.get("line", "")).strip_edges().left(OfflineCouncil.MAX_LINE)
		if obj.is_empty() or agent == "" or used_agents.has(agent):
			continue
		if objects.size() >= MemorySchema.MAX_OBJECT_ENTRIES or instances + 1 > MemorySchema.MAX_TOTAL_INSTANCES:
			break
		var who := str(c.get("name", agent))
		var short := who.substr(4) if who.to_lower().begins_with("the ") else who
		var verb := "Open" if obj.kind in MemorySchema.OPENABLE_KINDS else "Look closer"
		var message := str(obj.message) if str(obj.message) != "" else line
		var entry := {
			"kind": obj.kind,
			"name": obj.name,
			"count": 1,
			"placement": "scatter",
			"scale": 1.0,
			"interaction": {
				"type": "open" if obj.kind in MemorySchema.OPENABLE_KINDS else "inspect",
				"prompt": ("%s · left by %s" % [verb, short]).left(PROMPT_MAX),
				"message": message.left(300),
				"altered_message": ("%s left this here. \"%s\"" % [who, line]).left(300),
				"sound": "none",
			},
		}
		if anchors and str(obj.near) != "":
			var target := _find(objects, str(obj.near))
			if target >= 0:
				var t: Dictionary = objects[target]
				if str(t.get("id", "")) == "":
					t["id"] = "council_anchor_%d" % target
				entry["anchor"] = "around_object"
				entry["target_id"] = t.id
		objects.append(entry)
		instances += 1
		used_agents[agent] = true
		authored.append({"agent": agent, "name": who, "color": str(c.get("color", "")), "label": obj.name,
			"kind": obj.kind, "entry_index": objects.size() - 1, "line": line, "contribution_id": str(c.get("id", ""))})
	return {"spec": out, "authored": authored}


## The object a contribution wants to stand beside: by name, then by kind.
static func _find(objects: Array, near: String) -> int:
	var n := near.to_lower().strip_edges()
	if n == "":
		return -1
	for i in objects.size():
		var nm := str(objects[i].get("name", "")).to_lower()
		if nm != "" and (nm.contains(n) or n.contains(nm)):
			return i
	var as_kind := n.replace(" ", "_")
	for i in objects.size():
		var k := str(objects[i].get("kind", ""))
		if k == as_kind or n.contains(k.replace("_", " ")):
			return i
	return -1
