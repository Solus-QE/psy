class_name MemoryWorldBuilder
extends RefCounted
## MemorySpec -> explorable MemoryWorld (a GameWorld).
##
## Orchestrates the modular builders in order: environment, layout, entry
## frame, lights, objects, weather/ambience, instability. Pure data in, nodes
## out: nothing in the spec is executed. The result is not yet in the tree;
## register it with WorldManager.register_world() (MemorySystem does this).

## Interaction volumes for objects whose footprint circle is a poor fit: [w, h, d].
const INTERACT_EXTENTS := {
	"pew": [2.8, 1.0, 0.75], "fence": [3.2, 1.2, 0.45], "boat": [1.4, 0.9, 3.1], "bench": [1.9, 1.0, 0.65],
	"table": [1.75, 0.95, 1.05], "altar": [2.5, 1.4, 1.3], "swing": [2.8, 2.8, 1.4], "door": [1.5, 2.5, 0.5],
	"mirror": [1.05, 2.0, 0.55], "gravestone": [0.8, 1.1, 0.45],
}


static func build(spec: MemorySpec, id: StringName, profile: MemoryInstabilityProfile = null,
		blueprint: RoomBlueprint = null, opening_description: String = "") -> MemoryWorld:
	if spec == null:
		push_error("MemoryWorldBuilder: no specification.")
		return null
	var t0 := Time.get_ticks_usec()
	var world := MemoryWorld.new()
	world.name = "Memory_%s" % id
	world.world_id = id
	world.spec = spec
	world.opening_memory = not opening_description.is_empty()
	world.room_blueprint = blueprint
	var ctx := MemoryBuildContext.new(spec)
	ctx.world = world
	world.bounds_half = ctx.half
	if ctx.layout_kind == "shore":
		ctx.shore_z = -ctx.half.y * 0.15
		ctx.water_level = -0.35

	var s := ctx.spawn_position_xz()
	ctx.reserve(s.x, s.y, ctx.spawn_clearance())
	world.env = MemoryLightingBuilder.build_environment(ctx)
	world.add_environment(world.env)
	MemoryLayoutBuilder.build(ctx)
	var spawn_y := ctx.surface_height(s.x, s.y) + 0.05
	var yaw := deg_to_rad(float(spec.data.spawn.facing_deg))
	world.spawn_transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(s.x, spawn_y, s.y))
	_build_entry_frame(ctx)
	MemoryLightingBuilder.build_lights(ctx)
	_build_objects(ctx, opening_description)
	MemoryWeatherBuilder.build(ctx)
	_build_instability(ctx, profile)

	ctx.manifest["id"] = String(id)
	ctx.manifest["title"] = spec.title()
	ctx.manifest["interactables"] = world.interactables().size()
	ctx.manifest["build_ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	world.manifest = ctx.manifest
	world.finalize(ctx, -15.0 if ctx.interior else -25.0)
	return world


static func _build_entry_frame(ctx: MemoryBuildContext) -> void:
	var o := MemoryObject.new()
	o.name = "EntryFrame"
	o.kind = "entry_frame"
	o.anchored = true
	o.height = 2.4
	var s := ctx.spawn_position_xz()
	var w := 1.4
	var h := 1.0
	var fw := 0.09
	var gold := MatLib.get_mat(&"gold")
	if not ctx.zone_map.is_empty():
		var first_key := String(ctx.zone_map.keys()[0])
		var zi: Dictionary = ctx.zone_map[first_key]
		var zc: Vector3 = zi.center
		var zh: Vector2 = zi.half
		if not bool(zi.open_sky):
			o.position = Vector3(s.x, zc.y, zc.z + zh.y - 0.03)
		else:
			o.position = Vector3(s.x, zc.y, s.y + 1.6)
			ProcGeo.box(o, Vector3(0.08, 1.75, 0.08), Vector3(-0.5, 0.875, 0.25), MatLib.get_mat(&"oak"), Vector3(-12, 0, 0))
			ProcGeo.box(o, Vector3(0.08, 1.75, 0.08), Vector3(0.5, 0.875, 0.25), MatLib.get_mat(&"oak"), Vector3(-12, 0, 0))
			ctx.collider_box(o, Vector3(1.2, 2.4, 0.5), Vector3(0, 1.2, 0.1))
	elif ctx.interior:
		o.position = Vector3(s.x, 0, ctx.half.y - 0.03)
	else:
		o.position = Vector3(s.x, ctx.ground_height(s.x, s.y + 1.6), s.y + 1.6)
		ProcGeo.box(o, Vector3(0.08, 1.75, 0.08), Vector3(-0.5, 0.875, 0.25), MatLib.get_mat(&"oak"), Vector3(-12, 0, 0))
		ProcGeo.box(o, Vector3(0.08, 1.75, 0.08), Vector3(0.5, 0.875, 0.25), MatLib.get_mat(&"oak"), Vector3(-12, 0, 0))
		ctx.collider_box(o, Vector3(1.2, 2.4, 0.5), Vector3(0, 1.2, 0.1))
	var cy := 1.75
	ProcGeo.box(o, Vector3(w, h, 0.03), Vector3(0, cy, 0.0), MatLib.get_mat(&"soot"))
	ProcGeo.box(o, Vector3(w + fw * 2.0, fw, 0.06), Vector3(0, cy + h * 0.5 + fw * 0.5, -0.02), gold)
	ProcGeo.box(o, Vector3(w + fw * 2.0, fw, 0.06), Vector3(0, cy - h * 0.5 - fw * 0.5, -0.02), gold)
	ProcGeo.box(o, Vector3(fw, h, 0.06), Vector3(w * 0.5 + fw * 0.5, cy, -0.02), gold)
	ProcGeo.box(o, Vector3(fw, h, 0.06), Vector3(-w * 0.5 - fw * 0.5, cy, -0.02), gold)
	ProcGeo.quad(o, Vector2(w, h), Vector3(0, cy, -0.02), MatLib.get_mat(&"painting_landscape"), Vector3(0, 180, 0))
	var it := MemoryInteractable.new()
	it.name = "Interactable"
	it.action = "inspect"
	it.target = o
	it.prompt = "Look into the frame"
	it.message = "The painting you stepped through. Under the varnish the bedroom is still there, waiting for you to blink."
	it.altered_message = "Something in the painting has turned to watch the room."
	it.position = Vector3(0, cy, -0.1)
	it.add_box_shape(Vector3(w + 0.3, h + 0.3, 0.25))
	o.add_child(it)
	ctx.world.add_child(o)
	ctx.world.entry_frame = o
	ctx.reserve(o.position.x, o.position.z, 0.9)


static func _build_objects(ctx: MemoryBuildContext, opening_description: String) -> void:
	var root := ProcGeo.node(ctx.world, "Objects")
	var entries: Array = ctx.d.objects
	var counts: Dictionary = ctx.manifest.object_counts
	# Pass 1: floor/wall/ceiling base structures; Pass 2: anchored on/around/hanging.
	var pass_indices: Array[int] = []
	for i in entries.size():
		if not (str((entries[i] as Dictionary).get("anchor", "floor")) in ["on_object", "around_object", "hanging"]):
			pass_indices.append(i)
	for i in entries.size():
		if str((entries[i] as Dictionary).get("anchor", "floor")) in ["on_object", "around_object", "hanging"]:
			pass_indices.append(i)

	var detail_index := _opening_detail_index(ctx, entries, opening_description)
	if detail_index >= 0:
		pass_indices.erase(detail_index)
		pass_indices.push_front(detail_index)

	for i in pass_indices:
		var e: Dictionary = entries[i]
		var kind: String = e.kind
		if not MemoryObjectLibrary.has_kind(kind):
			ctx.note("objects[%d]: no builder for '%s'" % [i, kind])
			continue
		var footprint: float = MemoryObjectLibrary.entry_footprint(e, ctx)
		var spots: Array[Dictionary] = []
		if i == detail_index:
			var spot := MemoryPlacement.opening_spot(e, ctx, footprint)
			if not spot.is_empty():
				spots.append(spot)
		if spots.is_empty():
			spots = MemoryPlacement.resolve_spots(e, ctx, footprint)
		elif int(e.count) > 1:
			var entry := e.duplicate()
			entry.count = int(e.count) - 1
			spots.append_array(MemoryPlacement.resolve_spots(entry, ctx, footprint))
		var obj_id := str(e.get("id", ""))
		for j in spots.size():
			var spot: Dictionary = spots[j]
			var o := MemoryObject.new()
			o.name = "%s_%d_%d" % [kind, i, j]
			o.entry_index = i
			o.object_id = obj_id
			var dname := str(e.name)
			if dname == "" and kind == "custom":
				var pid := str(e.get("prefab", ""))
				if ctx.prefab_map.has(pid):
					dname = str((ctx.prefab_map[pid] as Dictionary).get("name", ""))
				if dname == "" and pid != "":
					dname = pid.replace("_", " ")
			if dname == "" and str(e.get("asset", "")) != "":
				dname = str(e.get("asset", "")).replace("_", " ")
			if dname == "":
				dname = kind.replace("_", " ")
			o.display_name = dname
			o.is_memory_core = bool(e.get("memory_core", false))
			MemoryObjectLibrary.build(kind, o, ctx, e)
			var sx := float(spot.x)
			var sz := float(spot.z)
			var zid := str(spot.get("zone_id", ""))
			var y: float = float(spot.y) if bool(spot.get("has_y", false)) else ctx.surface_height(sx, sz, zid)
			if not bool(spot.get("has_y", false)):
				if e.placement == "explicit":
					y += float(e.position[1])
				elif kind == "boat" and ctx.layout_kind == "shore" and sz < ctx.shore_z:
					y = ctx.water_level - 0.12
				else:
					y += float(e.get("y_offset", 0.0))
			o.position = Vector3(sx, y, sz)
			var base_yaw := float(spot.yaw)
			if e.has("facing_deg") and absf(float(e.facing_deg)) > 0.01 and str(e.anchor) == "wall":
				base_yaw += deg_to_rad(float(e.facing_deg))
			o.rotation.y = base_yaw + deg_to_rad(float(e.rotation_y))
			o.anchored = o.anchored or bool(e.anchored) or bool(o.is_memory_core) or str(e.get("anchor", "floor")) != "floor"
			if o.is_memory_core:
				_decorate_memory_core(ctx, o)
			root.add_child(o)
			_add_object_lights(ctx, o)
			_add_interaction(ctx, o, e)
			_add_behaviors(ctx, o, e)
			ctx.world.objects.append(o)
			if obj_id != "":
				if not ctx.placed_by_id.has(obj_id):
					ctx.placed_by_id[obj_id] = []
				(ctx.placed_by_id[obj_id] as Array).append(o)
			var track_key := str(e.get("prefab", "")) if kind == "custom" and str(e.get("prefab", "")) != "" else kind
			counts[track_key] = int(counts.get(track_key, 0)) + 1
			if kind == "custom":
				ctx.count("custom_objects")
			ctx.count("objects_total")


## Reserve room for one object named in the description, when the layout allows it.
static func _opening_detail_index(ctx: MemoryBuildContext, entries: Array, description: String) -> int:
	if description.is_empty():
		return -1
	var words := RegEx.create_from_string("[\\p{L}\\p{N}]+")
	var normalized := " " + " ".join(words.search_all(description.to_lower()).map(
		func(m: RegExMatch) -> String: return m.get_string())) + " "
	var spawn := ctx.spawn_position_xz()
	var spawn_zone := str(ctx.zone_at(spawn.x, spawn.y).get("id", ""))
	var best := -1
	var best_length := 0
	for i in entries.size():
		var e: Dictionary = entries[i]
		if e.anchor != "floor" or e.placement == "explicit" or (e.zone != "" and e.zone != spawn_zone):
			continue
		if not MemoryObjectLibrary.has_kind(e.kind) or MemoryObjectLibrary.entry_footprint(e, ctx) > 1.25:
			continue
		for label: String in [str(e.name), str(e.kind).replace("_", " ")]:
			var name := label.to_lower().strip_edges()
			if name.length() > best_length and normalized.contains(" " + name + " "):
				best_length = name.length()
				best = i
	return best


static func _decorate_memory_core(ctx: MemoryBuildContext, o: MemoryObject) -> void:
	ctx.world.memory_core_name = o.display_name
	var glow_h := clampf(o.height * 0.65, 0.25, 1.4)
	if o.light_points.is_empty():
		o.light_points.append(Vector3(0, glow_h + 0.18, 0))
		if not o.has_meta("asset_light"):
			o.set_meta("asset_light", [Color(0.98, 0.86, 0.62), 0.75, 3.8, 0.04])


static func _add_object_lights(ctx: MemoryBuildContext, o: MemoryObject) -> void:
	if o.light_points.is_empty():
		return
	var pr: Array = o.get_meta("asset_light") if o.has_meta("asset_light") else MemoryObjectLibrary.LIGHT_PRESETS.get(o.kind, MemoryObjectLibrary.LIGHT_PRESETS.candle)
	for p in o.light_points:
		var parent: Node3D = o
		var local := p
		if o.pivot and o.kind == "chandelier":
			parent = o.pivot
			local = p - o.pivot.position
		var l := MemoryLightingBuilder.add_point(ctx, parent, local, pr[0], pr[1], pr[2], pr[3])
		if l == null:
			ctx.count("lights_over_budget")
			return
		o.lights.append(l)


static func _add_interaction(ctx: MemoryBuildContext, o: MemoryObject, e: Dictionary) -> void:
	var spec_it: Dictionary = e.interaction
	var action: String = spec_it.type
	if action == "none":
		return
	var it := MemoryInteractable.new()
	it.name = "Interactable"
	it.action = action
	it.target = o
	it.sound_id = spec_it.sound
	it.custom_prompt = spec_it.prompt
	it.readable_text = str(spec_it.get("readable_text", ""))
	it.is_memory_core = o.is_memory_core
	it.prompt = "Examine the %s" % o.display_name
	var msg: String = spec_it.message
	if msg == "" and action in ["inspect", "pick_up", "sound"]:
		msg = MemoryObjectLibrary.default_message(o.kind)
	it.message = msg
	it.altered_message = spec_it.altered_message
	var ext: Array = INTERACT_EXTENTS.get(o.kind, [])
	var size: Vector3
	if ext.is_empty():
		var wd := o.footprint * 2.2 + 0.2
		size = Vector3(wd, o.height * 1.05 + 0.15, wd)
	else:
		var sc: float = float(e.scale) if not o.kind in MemorySchema.VICTORIAN_PROP_KINDS else 1.0
		size = Vector3(ext[0], ext[1], ext[2]) * sc
	var cy := size.y * 0.5
	if o.kind == "chandelier" and not o.light_points.is_empty():
		cy = o.light_points[0].y
		size = Vector3(2.0, 1.4, 2.0)
	it.position = Vector3(0, cy, 0)
	it.add_box_shape(size)
	o.add_child(it)


static func _add_behaviors(ctx: MemoryBuildContext, o: MemoryObject, e: Dictionary) -> void:
	var counts: Dictionary = ctx.manifest.behaviors
	for id: String in e.behaviors:
		var b := MemoryBehavior.create(id, ctx.rng)
		if b:
			o.behaviors.append(b)
			counts[id] = int(counts.get(id, 0)) + 1


static func _build_instability(ctx: MemoryBuildContext, profile: MemoryInstabilityProfile) -> void:
	var inst := MemoryInstability.new()
	inst.name = "Instability"
	ctx.world.add_child(inst)
	ctx.world.instability = inst
	inst.setup(ctx.world, ctx.d.instability, profile)
	# Order matters: FogEffect writes the environment before RoomMergeEffect
	# blends it toward the room; ObjectFadeEffect exists before the merge and
	# the shift effect look it up.
	for effect: MemoryInstabilityEffect in [SurfaceShaderEffect.new(), PostFxEffect.new(), LightEffect.new(),
			FogEffect.new(), ObjectDriftEffect.new(), SoundscapeEffect.new(), RoomBleedEffect.new(),
			ObjectFadeEffect.new(), MemoryShiftEffect.new(), RoomMergeEffect.new()]:
		inst.add_effect(effect)
