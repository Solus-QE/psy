class_name RoomBlueprint
extends RefCounted
## A record of the real Victorian room's furniture: for every ProcProp in the
## room, its script, its transform in room space and its exported properties.
## Fragments are re-instantiated from it with script.new() plus the copied
## properties, so a memory is invaded by the room's own, current props: the
## same clock, the same city, the same portrait, not lookalikes.
##
## The architecture (RoomShell) and the landscape painting (the way into the
## memory) are not part of the blueprint; RoomMergeEffect rebuilds the rug and
## the locked door itself.

## Room-space position of the landscape painting (it maps onto the entry frame).
var portal_position := Vector3(-1.5, 1.75, -2.5)
var entries: Array[Dictionary] = [] # {class, script, transform, props, name}


static func capture(room: Node3D) -> RoomBlueprint:
	var bp := RoomBlueprint.new()
	if room == null:
		return bp
	for child in room.get_children():
		var prop := child as ProcProp
		if prop == null or prop is RoomShell:
			continue
		if prop is Painting and (prop as Painting).kind == Painting.Kind.LANDSCAPE:
			bp.portal_position = prop.position
			continue
		var props := {}
		for info: Dictionary in prop.get_property_list():
			var usage: int = info.usage
			if usage & PROPERTY_USAGE_SCRIPT_VARIABLE and usage & PROPERTY_USAGE_STORAGE:
				var key: String = info.name
				if key == "scale_with":
					continue
				props[key] = prop.get(key)
		bp.entries.append({"class": _class_of(prop), "script": prop.get_script(), "transform": prop.transform,
			"props": props, "name": String(prop.name)})
	return bp


static func _class_of(n: Node) -> String:
	var s := n.get_script() as Script
	return String(s.get_global_name()) if s else n.get_class()


func find(class_id: String) -> Dictionary:
	for e in entries:
		if e.class == class_id:
			return e
	return {}


## A new, independent copy of a blueprint entry (not yet in the tree).
func instantiate(entry: Dictionary) -> Node3D:
	var script: Script = entry.script
	if script == null:
		return null
	var n := script.new() as Node3D
	if n == null:
		return null
	for key: String in entry.props:
		n.set(key, entry.props[key])
	n.name = "Merged" + String(entry.name)
	return n
