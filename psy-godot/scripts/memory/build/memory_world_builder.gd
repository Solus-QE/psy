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
		blueprint: RoomBlueprint = null) -> MemoryWorld:
	if spec == null:
		push_error("MemoryWorldBuilder: no specification.")
		return null
	var t0 := Time.get_ticks_usec()
	var world := MemoryWorld.new()
	world.name = "Memory_%s" % id
	world.world_id = id
	world.spec = spec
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
	_build_objects(ctx)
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
	if ctx.interior:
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


static func _build_objects(ctx: MemoryBuildContext) -> void:
	var root := ProcGeo.node(ctx.world, "Objects")
	var entries: Array = ctx.d.objects
	var counts: Dictionary = ctx.manifest.object_counts
	for i in entries.size():
		var e: Dictionary = entries[i]
		var kind: String = e.kind
		if not MemoryObjectLibrary.has_kind(kind):
			ctx.note("objects[%d]: no builder for '%s'" % [i, kind])
			continue
		var victorian := kind in MemorySchema.VICTORIAN_PROP_KINDS
		var sc: float = 1.0 if victorian else float(e.scale)
		var footprint: float = MemoryObjectLibrary.dims(kind)[0] * sc
		var spots := MemoryPlacement.resolve(e, ctx, footprint)
		for j in spots.size():
			var spot: Vector3 = spots[j]
			var o := MemoryObject.new()
			o.name = "%s_%d_%d" % [kind, i, j]
			o.entry_index = i
			o.display_name = e.name if e.name != "" else kind.replace("_", " ")
			MemoryObjectLibrary.build(kind, o, ctx, e)
			var y := ctx.surface_height(spot.x, spot.y)
			if e.placement == "explicit":
				y += float(e.position[1])
			elif kind == "boat" and ctx.layout_kind == "shore" and spot.y < ctx.shore_z:
				y = ctx.water_level - 0.12
			o.position = Vector3(spot.x, y, spot.y)
			o.rotation.y = spot.z + deg_to_rad(float(e.rotation_y))
			o.anchored = o.anchored or bool(e.anchored)
			root.add_child(o)
			_add_object_lights(ctx, o)
			_add_interaction(ctx, o, e)
			_add_behaviors(ctx, o, e)
			ctx.world.objects.append(o)
			counts[kind] = int(counts.get(kind, 0)) + 1
			ctx.count("objects_total")


static func _add_object_lights(ctx: MemoryBuildContext, o: MemoryObject) -> void:
	if o.light_points.is_empty():
		return
	var pr: Array = MemoryObjectLibrary.LIGHT_PRESETS.get(o.kind, MemoryObjectLibrary.LIGHT_PRESETS.candle)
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
