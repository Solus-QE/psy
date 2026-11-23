class_name MemoryAssetCatalog
extends RefCounted
## Loads curated 3D .glb assets from res://data/asset_catalog.json, normalizes
## pivot/grounding/scale/forward-axis to match MemoryObject conventions (origin at
## base center, front facing -Z, 1 unit = 1 meter), converts materials to the
## perception/instability shader (memory_asset*.gdshader), and attaches lighting
## and collision bounds.

const CATALOG_PATH := "res://data/asset_catalog.json"

const SHADER_OPAQUE := preload("res://shaders/world/memory_asset.gdshader")
const SHADER_OPAQUE_2SIDED := preload("res://shaders/world/memory_asset_opaque_2sided.gdshader")
const SHADER_CUTOUT := preload("res://shaders/world/memory_asset_cutout.gdshader")
const SHADER_GLASS := preload("res://shaders/world/memory_asset_glass.gdshader")

## Friendly synonyms & fallback mappings from common LLM/prompt nouns -> catalog IDs.
const ASSET_ALIASES := {
	"tv": "crt_tv",
	"television": "crt_tv",
	"couch": "sofa",
	"bed": "bed_double",
	"table": "dining_table",
	"desk": "study_desk",
	"chair": "chair_wooden",
	"computer": "crt_monitor",
	"monitor": "crt_monitor",
	"pc": "desktop_pc",
	"phone": "cell_phone",
	"telephone": "cell_phone",
	"lamp": "street_lamp",
	"streetlamp": "street_lamp",
	"car": "sedan_car",
	"truck": "pickup_truck",
	"train": "commuter_train",
	"subway": "subway_car",
	"boat": "rowboat",
	"tree": "oak_tree",
	"pine": "pine_tree",
	"rock": "boulder",
	"stone": "rock_small",
	"crate": "wooden_crate",
	"box": "cardboard_box",
	"barrel": "metal_barrel",
	"arcade": "arcade_cabinet",
	"fridge": "fridge",
	"refrigerator": "fridge",
	"sink": "kitchen_sink",
	"stove": "kitchen_stove",
	"oven": "kitchen_stove",
	"cabinet": "kitchen_counter",
	"toilet": "toilet",
	"bathtub": "bathtub",
	"sink_bathroom": "bathroom_sink",
	"bookshelf": "bookshelf_tall",
	"bookcase": "open_bookcase",
	"bench": "park_bench",
	"pew": "wooden_pew",
	"altar": "stone_altar",
	"grave": "gravestone",
	"headstone": "gravestone",
	"tombstone": "gravestone_ornate",
	"fence": "iron_fence",
	"clock": "wall_clock",
	"painting": "framed_painting",
	"book": "closed_book",
	"mug": "coffee_mug",
	"cup": "coffee_cup",
	"bottle": "glass_bottle",
	"cake": "birthday_cake",
	"pills": "pill_bottle",
	"medicine": "medicine_bottle",
	"radio": "walkie_talkie",
	"flashlight": "flashlight",
	"candle": "candle",
	"candles": "candle_cluster",
	"lantern": "oil_lantern",
	"rug": "rug_vintage",
	"carpet": "rug_vintage",
	"plant": "potted_plant",
	"bear": "teddy_bear",
	"plush": "teddy_bear",
	"trash": "dumpster_closed",
	"dumpster": "dumpster_closed",
}

## Upgrades generic MemorySchema built-in kinds -> rich .glb catalog IDs
## when an entry does not specify a custom prefab or explicit asset.
const BUILTIN_UPGRADES := {
	"pew": "wooden_pew",
	"altar": "stone_altar",
	"bench": "park_bench",
	"table": "dining_table",
	"desk": "study_desk",
	"sofa": "sofa",
	"lamp_post": "street_lamp",
	"lantern": "oil_lantern",
	"gravestone": "gravestone",
	"crate": "wooden_crate",
	"barrel": "metal_barrel",
	"boat": "rowboat",
	"potted_plant": "potted_plant",
	"bar_stool": "stool_wooden",
	"display_case": "display_cabinet",
	"shelf": "bookshelf_tall",
	"counter": "kitchen_bar",
	"tree_pine": "pine_tree",
	"tree_leafy": "oak_tree",
	"rock": "rock_small",
}

static var _loaded: bool = false
static var _catalog: Dictionary = {}
static var _scene_cache: Dictionary = {}
static var _mat_cache: Dictionary = {}


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	if not FileAccess.file_exists(CATALOG_PATH):
		push_warning("MemoryAssetCatalog: missing %s" % CATALOG_PATH)
		return
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		push_warning("MemoryAssetCatalog: invalid JSON in %s" % CATALOG_PATH)
		return
	for item: Variant in (parsed as Dictionary).get("assets", []):
		if item is Dictionary and item.has("id"):
			_catalog[str((item as Dictionary).id)] = item


static func resolve_id(raw_id: String) -> String:
	_ensure_loaded()
	if raw_id == "":
		return ""
	var norm := raw_id.strip_edges().to_lower().replace(" ", "_").replace("-", "_")
	if _catalog.has(norm):
		return norm
	if ASSET_ALIASES.has(norm) and _catalog.has(ASSET_ALIASES[norm]):
		return str(ASSET_ALIASES[norm])
	# Trim simple plural 's'
	if norm.ends_with("s") and norm.length() > 3:
		var singular := norm.left(-1)
		if _catalog.has(singular):
			return singular
		if ASSET_ALIASES.has(singular) and _catalog.has(ASSET_ALIASES[singular]):
			return str(ASSET_ALIASES[singular])
	return ""


static func has_asset(raw_id: String) -> bool:
	return resolve_id(raw_id) != ""


static func get_entry(id: String) -> Dictionary:
	var r := resolve_id(id)
	return _catalog.get(r, {}) if r != "" else {}


static func upgrade_id_for_kind(kind: String, entry: Dictionary) -> String:
	var explicit := str(entry.get("asset", ""))
	if explicit != "":
		var r := resolve_id(explicit)
		if r != "":
			return r
	if BUILTIN_UPGRADES.has(kind):
		var target := str(BUILTIN_UPGRADES[kind])
		if _catalog.has(target):
			return target
	return ""


static func dims(id: String) -> Array:
	var meta := get_entry(id)
	if meta.is_empty():
		return [0.5, 1.0, -1.0]
	return [float(meta.footprint), float(meta.height), float(meta.get("surface_top", -1.0))]


static func build(raw_id: String, o: Node3D, entry: Dictionary) -> Dictionary:
	var id := resolve_id(raw_id)
	if id == "":
		return {}
	var meta: Dictionary = _catalog[id]
	var res_path := str(meta.path)
	if not _scene_cache.has(res_path):
		_scene_cache[res_path] = ResourceLoader.load(res_path) as PackedScene
	var ps: PackedScene = _scene_cache[res_path]
	if ps == null:
		return {}
	var inst := ps.instantiate() as Node3D
	if inst == null:
		return {}

	var entry_scale := clampf(float(entry.get("scale", 1.0)), 0.35, 2.5)
	var holder := Node3D.new()
	holder.name = "AssetHolder"
	holder.scale = Vector3.ONE * entry_scale
	o.add_child(holder)

	var pivot := Node3D.new()
	pivot.name = "AssetPivot"
	var off: Array = meta.offset
	pivot.position = Vector3(float(off[0]), float(off[1]), float(off[2]))
	pivot.rotation_degrees.y = float(meta.yaw_deg)
	pivot.scale = Vector3.ONE * float(meta.scale)
	holder.add_child(pivot)
	pivot.add_child(inst)

	var tint := str(entry.get("color", ""))
	var alpha_mode := str(meta.get("alpha_mode", "opaque"))
	var emissive_mode := str(meta.get("emissive", "none"))
	_convert_materials(inst, tint, alpha_mode, emissive_mode)

	var fp := clampf(float(meta.footprint) * entry_scale, 0.08, 6.5)
	var ht := clampf(float(meta.height) * entry_scale, 0.02, 16.0)
	var st := float(meta.get("surface_top", -1.0))
	var out_st := (st * entry_scale) if st >= 0.0 else -1.0

	var anchor := str(meta.get("anchor", "floor"))
	var sz: Array = meta.size
	var box_sz := Vector3(float(sz[0]), float(sz[1]), float(sz[2])) * entry_scale
	var needs_col := (
		anchor == "floor"
		and not bool(entry.get("_no_collide", false))
		and box_sz.y >= 0.28
		and fp >= 0.22
		and inst.find_children("*", "CollisionObject3D", true, false).is_empty()
	)

	var res := {
		"id": id,
		"desc": str(meta.get("desc", id.replace("_", " "))),
		"footprint": fp,
		"height": ht,
		"surface_top": out_st,
		"collider_size": box_sz if needs_col else Vector3.ZERO,
	}
	if meta.has("light"):
		var lcfg: Dictionary = meta.light
		var lp: Array = lcfg.get("pos", [0.0, maxf(0.2, ht * 0.8), 0.0])
		res["light_pos"] = Vector3(float(lp[0]), float(lp[1]), float(lp[2])) * entry_scale
		res["light_cfg"] = [
			Color.from_string(str(lcfg.get("color", "#ffd490")), Color(1.0, 0.82, 0.56)),
			float(lcfg.get("energy", 1.4)),
			float(lcfg.get("range", 8.0)),
			0.12 if "candle" in id or "campfire" in id else 0.05,
		]
	return res


static func _convert_materials(root: Node, tint: String, alpha_mode: String, emissive_mode: String) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh:
				for si in mi.mesh.get_surface_count():
					var orig := mi.get_active_material(si)
					mi.set_surface_override_material(si, _shader_mat_for(orig, tint, alpha_mode, emissive_mode))
		for c in n.get_children():
			stack.append(c)


static func _tex_has_cutout_alpha(tex: Texture2D) -> bool:
	if tex == null:
		return false
	var img := tex.get_image()
	if img == null:
		return false
	var w := img.get_width()
	var h := img.get_height()
	if w <= 0 or h <= 0:
		return false
	var step_x := maxi(1, w / 16)
	var step_y := maxi(1, h / 16)
	for py in range(0, h, step_y):
		for px in range(0, w, step_x):
			if img.get_pixel(px, py).a < 0.85:
				return true
	return false


static func _shader_mat_for(orig: Material, tint: String, alpha_mode: String, emissive_mode: String) -> ShaderMaterial:
	var key := "%d|%s|%s|%s" % [orig.get_instance_id() if orig else 0, tint, alpha_mode, emissive_mode]
	if _mat_cache.has(key):
		return _mat_cache[key]

	var bmat := orig as BaseMaterial3D
	var col := bmat.albedo_color if bmat else Color(0.85, 0.82, 0.78)
	if tint != "" and tint.is_valid_html_color():
		col = col.lerp(col * Color(tint), 0.5)
	var tex: Texture2D = bmat.albedo_texture if bmat else null
	var rough := clampf(bmat.roughness if bmat else 0.78, 0.05, 1.0)
	var metal := clampf(bmat.metallic if bmat else 0.0, 0.0, 1.0)
	var mname := (orig.resource_name if orig else "").to_lower()
	var has_mat_alpha := bmat != null and (
		bmat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
		or col.a < 0.96
	)

	var is_glass := has_mat_alpha and (
		alpha_mode == "blend_glass"
		or "glass" in mname
		or "window" in mname
		or (tex == null and col.a < 0.88)
	)
	var is_cutout := not is_glass and (
		(alpha_mode == "cutout" and (has_mat_alpha or _tex_has_cutout_alpha(tex)))
		or _tex_has_cutout_alpha(tex)
		or (bmat != null and bmat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED)
	)
	var is_2sided := not is_glass and not is_cutout and bmat != null and bmat.cull_mode == BaseMaterial3D.CULL_DISABLED

	var sh: Shader = SHADER_GLASS if is_glass else (SHADER_CUTOUT if is_cutout else (SHADER_OPAQUE_2SIDED if is_2sided else SHADER_OPAQUE))
	var sm := ShaderMaterial.new()
	sm.shader = sh
	sm.set_shader_parameter("albedo_color", col)
	sm.set_shader_parameter("has_albedo_tex", 1.0 if tex != null else 0.0)
	if tex != null:
		sm.set_shader_parameter("albedo_tex", tex)
	sm.set_shader_parameter("roughness_val", rough)
	sm.set_shader_parameter("metallic_val", metal)

	if emissive_mode == "preserve" and bmat and (bmat.emission_enabled or bmat.emission_texture != null):
		sm.set_shader_parameter("emission_color", bmat.emission if bmat.emission != Color(0, 0, 0) else Color(1, 0.92, 0.76))
		sm.set_shader_parameter("emission_energy", clampf(bmat.emission_energy_multiplier, 0.35, 2.2))
		if bmat.emission_texture != null:
			sm.set_shader_parameter("has_emission_tex", 1.0)
			sm.set_shader_parameter("emission_tex", bmat.emission_texture)

	_mat_cache[key] = sm
	return sm
