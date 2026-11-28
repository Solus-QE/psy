class_name MemoryZoneRoutes
extends RefCounted
## Aligns doorways on both sides of a shared wall before a generated memory is built.

const OPPOSITE := {"north": "south", "south": "north", "west": "east", "east": "west"}
const MAX_PORTALS := 4
const WALL_MARGIN := 0.35
# The zone floor slabs extend 0.28 m beyond each wall and overlap across this gap.
const MAX_GAP := 0.5
const MAX_WALL_OVERLAP := 0.6
const MIN_WIDTH := 1.15


static func prepare(spec: Dictionary) -> String:
	var zones: Array = spec.layout.zones
	if zones.size() < 2:
		return ""
	var by_id := {}
	var doors := {}
	for zone: Dictionary in zones:
		by_id[zone.id] = zone
		doors[zone.id] = []
	if zones.size() == 2:
		_snap_two_rooms(zones[0], zones[1])

	for zone: Dictionary in zones:
		for requested: Dictionary in zone.portals:
			if requested.style == "window" or not by_id.has(requested.to_zone):
				continue
			_connect(zone, by_id[requested.to_zone], requested.wall, requested, doors)

	var reached := _reachable(zones[0].id, doors)
	while reached.size() < zones.size():
		if not _extend_route(zones, reached, doors):
			var missing := PackedStringArray()
			for zone: Dictionary in zones:
				if not reached.has(zone.id):
					missing.append(zone.name if zone.name != "" else zone.id)
			return "No walkable link from the entrance to %s." % ", ".join(missing)
		reached = _reachable(zones[0].id, doors)

	for zone: Dictionary in zones:
		var aligned: Array = doors[zone.id]
		for portal: Dictionary in zone.portals:
			if portal.style == "window" and aligned.size() < MAX_PORTALS:
				aligned.append(portal)
		zone.portals = aligned
	_keep_spawn_and_props_inside(spec, zones)
	return ""


## Models often offset a doorway by half a metre even when they declare a
## shared wall. With only two rooms we can move the second without breaking a
## connection to a third. Keep its dimensions and zone-local furnishings.
static func _snap_two_rooms(entry: Dictionary, room: Dictionary) -> void:
	var wall := ""
	for portal: Dictionary in entry.portals:
		if portal.to_zone == room.id and portal.style != "window":
			wall = portal.wall
			break
	if wall == "":
		for portal: Dictionary in room.portals:
			if portal.to_zone == entry.id and portal.style != "window":
				wall = OPPOSITE[portal.wall]
				break
	if wall == "":
		return
	var a := MemorySpec.vec3(entry.center)
	var b := MemorySpec.vec3(room.center)
	var ah := MemorySpec.vec3(entry.size) * 0.5
	var bh := MemorySpec.vec3(room.size) * 0.5
	var axis := 2 if wall in ["north", "south"] else 0
	var span := 2 - axis
	var direction := -1.0 if wall in ["north", "west"] else 1.0
	var gap := direction * (b[axis] - a[axis]) - ah[axis] - bh[axis]
	var shared := minf(a[span] + ah[span], b[span] + bh[span]) - maxf(a[span] - ah[span], b[span] - bh[span])
	if absf(b.y - a.y) <= 0.01 and shared >= MIN_WIDTH + 2.0 * WALL_MARGIN \
			and gap >= -MAX_WALL_OVERLAP and gap < -0.05:
		room.center[axis] = b[axis] - direction * gap


static func _keep_spawn_and_props_inside(spec: Dictionary, zones: Array) -> void:
	if MemorySpec.has_vec(spec.spawn.position) and _zone_at(zones, spec.spawn.position, 0.55).is_empty():
		spec.spawn.position = []
	for entry: Dictionary in spec.objects:
		if entry.zone != "" or entry.anchor != "floor":
			continue
		var zone: Dictionary = zones[0]
		if entry.placement == "explicit" and MemorySpec.has_vec(entry.position):
			var containing := _zone_at(zones, entry.position, 0.15)
			if containing.is_empty():
				entry.placement = "scatter"
				entry.position = []
			else:
				zone = containing
				entry.position[0] -= zone.center[0]
				entry.position[2] -= zone.center[2]
		entry.zone = zone.id


static func _zone_at(zones: Array, position: Array, margin: float) -> Dictionary:
	for zone: Dictionary in zones:
		if absf(float(position[0]) - float(zone.center[0])) <= float(zone.size[0]) * 0.5 - margin \
				and absf(float(position[2]) - float(zone.center[2])) <= float(zone.size[2]) * 0.5 - margin:
			return zone
	return {}


static func _connect(a: Dictionary, b: Dictionary, wall: String, requested: Dictionary, doors: Dictionary) -> bool:
	var from_doors: Array = doors[a.id]
	var to_doors: Array = doors[b.id]
	if from_doors.size() >= MAX_PORTALS or to_doors.size() >= MAX_PORTALS:
		return false
	if from_doors.any(func(door: Dictionary) -> bool: return door.to_zone == b.id):
		return false
	var from := MemorySpec.vec3(a.center)
	var to := MemorySpec.vec3(b.center)
	if absf(to.y - from.y) > 0.01:
		return false
	var from_half := MemorySpec.vec3(a.size) * 0.5
	var to_half := MemorySpec.vec3(b.size) * 0.5
	var wall_axis := 2 if wall in ["north", "south"] else 0
	var span_axis := 0 if wall_axis == 2 else 2
	var outward := -1.0 if wall in ["north", "west"] else 1.0
	var gap := outward * (to[wall_axis] - from[wall_axis]) - from_half[wall_axis] - to_half[wall_axis]
	if gap < -0.05 or gap > MAX_GAP:
		return false
	var low := maxf(from[span_axis] - from_half[span_axis], to[span_axis] - to_half[span_axis]) + WALL_MARGIN
	var high := minf(from[span_axis] + from_half[span_axis], to[span_axis] + to_half[span_axis]) - WALL_MARGIN
	if high - low < MIN_WIDTH:
		return false
	var width := clampf(float(requested.get("width", 2.2)), MIN_WIDTH, high - low)
	var target_offset := from[span_axis] + float(requested.offset) if requested.has("offset") else (low + high) * 0.5
	var midpoint := clampf(target_offset, low + width * 0.5, high - width * 0.5)
	var max_height := minf(from_half.y * 2.0, to_half.y * 2.0) - 0.25
	var height := clampf(float(requested.get("height", 2.6)), 2.05, max_height)
	var style := str(requested.get("style", "doorway"))
	from_doors.append({"to_zone": b.id, "wall": wall, "offset": midpoint - from[span_axis],
		"width": width, "height": height, "style": style})
	to_doors.append({"to_zone": a.id, "wall": OPPOSITE[wall], "offset": midpoint - to[span_axis],
		"width": width, "height": height, "style": style})
	return true


static func _reachable(start: String, doors: Dictionary) -> Dictionary:
	var reached := {start: true}
	var pending: Array[String] = [start]
	while not pending.is_empty():
		var here: String = pending.pop_back()
		for passage: Dictionary in doors[here]:
			var other: String = passage.to_zone
			if not reached.has(other):
				reached[other] = true
				pending.append(other)
	return reached


static func _extend_route(zones: Array, reached: Dictionary, doors: Dictionary) -> bool:
	for a: Dictionary in zones:
		if not reached.has(a.id):
			continue
		for b: Dictionary in zones:
			if reached.has(b.id):
				continue
			for wall: String in OPPOSITE:
				if _connect(a, b, wall, {}, doors):
					return true
	return false
