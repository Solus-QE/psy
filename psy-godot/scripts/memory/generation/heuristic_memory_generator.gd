class_name HeuristicMemoryGenerator
extends MemoryGenerator
## Offline deterministic prompt-to-3D decomposer and Schema v2 synthesizer.
## Combines structured multi-zone templates, 30+ sculpted HeuristicPropKits
## prefabs, color-noun binding, quoted signage extraction, and atmospheric tuning
## so arbitrary prompts build recognizable 3D places without requiring network access.

## [keywords, layout, style, roof, terrain]
const PLACES := [
	[["cathedral", "church", "chapel", "abbey", "temple", "nave", "monastery"], "hall", "gothic", "vaulted", "flat"],
	[["library", "ballroom", "museum", "theatre", "theater", "great hall", "manor", "parlor"], "hall", "victorian", "flat", "flat"],
	[["cave", "cavern", "grotto", "mine"], "cave", "natural", "none", "flat"],
	[["tunnel", "corridor", "hallway", "passage"], "corridor", "industrial", "flat", "flat"],
	[["bedroom", "kitchen", "living room", "nursery", "attic", "apartment", "cabin", "house", "room", "classroom", "studio"], "room", "victorian", "flat", "flat"],
	[["beach", "shore", "ocean", "sea", "lake", "pier", "harbor", "harbour", "coast", "dock", "boardwalk"], "shore", "natural", "none", "flat"],
	[["courtyard", "cemetery", "graveyard", "cloister", "plaza", "square", "garden", "rooftop"], "courtyard", "gothic", "none", "flat"],
	[["desert", "dune", "dunes", "canyon"], "field", "natural", "none", "dunes"],
	[["hill", "hills", "mountain", "valley", "orchard"], "field", "natural", "none", "hills"],
	[["forest", "woods", "meadow", "field", "prairie", "plain", "plains", "farm", "park"], "field", "natural", "none", "flat"],
]

## [keywords, kind, count, placement, behaviours, interaction type]
const OBJECTS := [
	[["statue", "sculpture", "angel", "effigy"], "statue", 8, "ring", [], "inspect"],
	[["pew"], "pew", 12, "rows", [], "inspect"],
	[["candle", "candlelight"], "candle", 8, "along_walls", ["flicker"], "toggle_light"],
	[["altar", "shrine"], "altar", 1, "far_end", [], "inspect"],
	[["grave", "tomb", "headstone", "cemetery", "graveyard"], "gravestone", 16, "rows", [], "inspect"],
	[["lantern"], "lantern", 6, "path", [], "toggle_light"],
	[["streetlight", "street lamp", "lamp post", "lamppost"], "lamp_post", 5, "path", [], "toggle_light"],
	[["boat", "rowboat"], "boat", 2, "scatter", ["bob"], "inspect"],
	[["well"], "well", 1, "center", [], "sound"],
	[["swing"], "swing", 1, "scatter", ["sway"], "inspect"],
	[["bench"], "bench", 3, "scatter", [], "inspect"],
	[["crate", "box"], "crate", 4, "scatter", [], "open"],
	[["barrel"], "barrel", 4, "scatter", [], "inspect"],
	[["mirror"], "mirror", 1, "far_end", [], "inspect"],
	[["door"], "door", 1, "center", [], "open"],
	[["fountain"], "fountain", 1, "center", [], "sound"],
	[["rock", "boulder", "stones"], "rock", 10, "scatter", [], "inspect"],
	[["fence"], "fence", 10, "along_walls", [], "inspect"],
	[["clock"], "grandfather_clock", 1, "scatter", [], "inspect"],
	[["bed"], "bed", 1, "scatter", [], "inspect"],
	[["chair"], "chair", 3, "scatter", [], "inspect"],
	[["table", "dinner", "supper"], "table", 1, "center", [], "inspect"],
	[["bookshelf", "books", "bookcase"], "bookshelf", 4, "along_walls", [], "inspect"],
	[["wardrobe"], "wardrobe", 1, "along_walls", [], "inspect"],
	[["bonfire", "campfire", "fire"], "bonfire", 1, "center", [], "inspect"],
	[["chandelier"], "chandelier", 1, "center", ["sway"], "toggle_light"],
	[["rubble", "debris", "collapsed"], "rubble", 5, "scatter", [], "inspect"],
	[["pillar", "column"], "broken_pillar", 3, "scatter", [], "inspect"],
	[["sofa", "couch"], "sofa", 2, "along_walls", [], "inspect"],
	[["desk"], "desk", 1, "scatter", [], "inspect"],
]

const COLOR_HEX := {
	"red": "#b82c28", "crimson": "#9e1c24", "scarlet": "#c82626", "vermilion": "#c8321e",
	"rust": "#944422", "rusted": "#944422", "rusty": "#944422", "orange": "#d86e22",
	"amber": "#d88a28", "gold": "#d8a832", "golden": "#d8a832", "yellow": "#dec23c",
	"green": "#2e6c3a", "emerald": "#207a48", "mossy": "#3d5824", "jade": "#28785c",
	"blue": "#2b5e9e", "cobalt": "#224a8c", "navy": "#1c2e54", "cyan": "#36c8e8",
	"teal": "#228888", "turquoise": "#2cb8b0", "pink": "#eb8eb8", "rose": "#d86488",
	"coral": "#e86852", "purple": "#7a3ea8", "violet": "#6a3498", "magenta": "#d83c9e",
	"white": "#e4e6ea", "ivory": "#ece6d8", "silver": "#bcc4cc", "chrome": "#c8d0d8",
	"black": "#1c1e24", "obsidian": "#181820", "dark": "#262830", "neon": "#ff54a4",
}

static var _regex_cache: Dictionary = {}


func name() -> String:
	return "offline heuristic"


func generate(description: String, host: Node) -> Dictionary:
	if host and host.is_inside_tree():
		await host.get_tree().process_frame
	return {"ok": true, "raw": build_spec(description), "error": "", "source": name()}


static func build_spec(description: String) -> Dictionary:
	var clean_desc := description.strip_edges()
	var text := " " + clean_desc.to_lower().replace(",", " ").replace(".", " ").replace(";", " ") + " "
	var quoted_text := _extract_quoted(clean_desc)
	var color_map := _extract_colors(clean_desc.to_lower())

	var ruined := _has(text, ["abandoned", "ruin", "ruined", "collapsed", "broken", "crumbling", "derelict",
			"through the ceiling", "through the roof", "fell through"])
	var underwater := _has(text, ["underwater", "sunken", "submerged", "deep sea", "atlantis", "ocean floor"])
	var flooded := underwater or _has(text, ["flooded", "puddle", "puddles", "standing water", "ankle deep", "wet floor"])

	var weather := _detect_weather(text)
	var tod_info := _detect_tod(text)
	var explicit_tod := str(tod_info.explicit)
	var explicit_weather := "" if weather == "none" else weather
	var mood_info := _detect_mood(text, ruined)
	var mood := str(mood_info.mood)
	var explicit_mood := str(mood_info.explicit)

	var title := clean_desc.get_slice(".", 0).strip_edges()
	if title.length() > 60:
		title = title.left(57).strip_edges() + "..."
	if title == "":
		title = "An empty memory"

	# 1. Focused rich archetypes (diner, subway, greenhouse, kitchen, arcade, observatory), enriched with any extra prompt nouns.
	var arch_spec := HeuristicMemoryArchetypes.match_archetype(text, explicit_tod, explicit_weather, explicit_mood)
	if not arch_spec.is_empty():
		arch_spec["schema_version"] = MemorySchema.VERSION
		arch_spec["title"] = title
		arch_spec["source_description"] = clean_desc.left(1200)
		arch_spec["seed"] = 0
		_enrich_archetype(arch_spec, text, color_map, quoted_text, underwater, flooded)
		return arch_spec

	# 2. Check legacy sacred interior/shore landmarks vs bespoke Schema-v2 multi-zone environments.
	var is_cathedral := _has(text, ["cathedral", "church", "chapel", "abbey", "temple", "monastery"])
	var is_shore := _has(text, ["beach", "shore", "ocean", "sea", "lake", "pier", "harbor", "harbour", "coast", "dock", "boardwalk"]) and not underwater
	var place := _pick_place(text)
	var layout: String = place[0]
	var style: String = place[1]
	var roof: String = place[2]
	var terrain: String = place[3]
	var tod: String = str(tod_info.tod)
	if tod == "" or explicit_tod == "":
		tod = "void" if layout == "cave" else ("night" if _has(text, ["neon", "ramen", "garage", "subway", "fluorescent"]) else "dusk")

	var prefabs: Array = []
	var objects: Array = []
	var zones: Array = []
	var lights: Array = []
	var interior := MemorySchema.is_interior(layout)
	var holes := 0.0
	if interior and ruined and layout != "cave":
		roof = "broken"
		holes = 0.4

	var use_street := (not is_cathedral and not is_shore and _has(text, ["alley", "street", "station", "platform", "ramen", "market", "shrine", "torii", "plaza", "town", "village", "neighborhood"]))
	var use_garage := (not is_cathedral and not is_shore and not use_street and _has(text, ["garage", "parking", "warehouse", "bunker", "laboratory", "lab", "hospital", "basement", "factory", "reactor", "mall", "corridor", "tunnel"]))
	var use_parlor := (not is_cathedral and not is_shore and not use_street and not use_garage and _has(text, ["room", "parlor", "living room", "bedroom", "attic", "library", "museum", "gallery", "manor", "cabin", "house", "bar", "theater", "cinema", "motel", "hotel", "classroom", "studio"]))

	var primary_zone := ""
	var has_ceiling := interior and roof != "none" and roof != "open"

	if use_street:
		layout = "courtyard"
		interior = false
		has_ceiling = false
		style = "modern" if _has(text, ["neon", "tokyo", "vending", "street", "city"]) else "rustic"
		var snow_ground := weather == "snow" or _has(text, ["snow", "snowy", "mountain", "winter"])
		var g_mat := "snow" if snow_ground else ("cobblestone" if _has(text, ["old", "paris", "shrine", "lantern", "village"]) else "asphalt")
		var w_mat := "painted_wood" if _has(text, ["shrine", "wood", "station", "mountain", "ramen"]) else "brick"
		primary_zone = "main_street"
		zones = [
			{
				"id": "main_street", "name": "Station Promenade" if _has(text, ["station", "train"]) else "Street Front",
				"center": [0.0, 0.0, 0.0], "size": [14.0, 3.2, 18.0], "open_sky": true,
				"floor_material": g_mat, "wall_material": w_mat, "ceiling_material": "wood",
				"roof_kind": "open", "windows_per_wall": 0, "grass_density": 0.45 if _has(text, ["mountain", "blossom", "park", "shrine", "tree", "sakura"]) else 0.0,
				"water_patch": [0.0, 1.5, 4.5, 3.5] if (flooded or weather == "rain") else [0.0, 0.0, 0.0, 0.0],
				"portals": [{"to_zone": "waiting_pavilion", "wall": "north", "offset": 0.0, "width": 3.4, "height": 2.6, "style": "arch"}],
			},
			{
				"id": "waiting_pavilion", "name": "Covered Shelter",
				"center": [0.0, 0.0, -13.0], "size": [10.0, 3.8, 8.0], "open_sky": false,
				"floor_material": "concrete" if _has(text, ["station", "modern"]) else "wood",
				"wall_material": w_mat, "ceiling_material": "wood",
				"roof_kind": "gabled", "windows_per_wall": 2,
				"portals": [],
			},
		]
		lights.append({"kind": "lamp", "position": [-2.8, 3.2, 1.0], "color": "#ffd28a", "energy": 2.2, "range": 14.0, "flicker": 0.06})
		lights.append({"kind": "glow", "position": [2.4, 2.8, -5.0], "color": "#ff6a42" if _has(text, ["lantern", "ramen", "red"]) else "#6ad8ff", "energy": 2.0, "range": 13.0, "flicker": 0.08})
		if not _has(text, ["bench"]):
			objects.append({"kind": "bench", "zone": "waiting_pavilion", "count": 2, "placement": "along_walls"})
		if not _has(text, ["lamp"]):
			objects.append({"kind": "lamp_post", "zone": "main_street", "count": 2, "placement": "path", "interaction": {"type": "toggle_light"}})
	elif use_garage:
		layout = "hall"
		interior = true
		has_ceiling = true
		style = "industrial"
		primary_zone = "main_bay"
		var g_floor := "tile" if _has(text, ["hospital", "lab", "laboratory", "mall"]) else "concrete"
		var g_wall := "concrete" if _has(text, ["parking", "garage", "bunker"]) else ("tile" if _has(text, ["hospital", "lab"]) else "brick")
		zones = [
			{
				"id": "main_bay", "name": "Lower Deck",
				"center": [0.0, 0.0, 0.0], "size": [15.0, 4.0, 16.0], "open_sky": false,
				"floor_material": g_floor, "wall_material": g_wall, "ceiling_material": "concrete",
				"roof_kind": "broken" if ruined else "flat", "windows_per_wall": 0 if _has(text, ["underground", "bunker", "basement", "garage"]) else 1,
				"water_patch": [0.5, -1.5, 8.5, 7.5] if flooded else [0.0, 0.0, 0.0, 0.0],
				"portals": [{"to_zone": "service_bay", "wall": "north", "offset": 0.0, "width": 3.4, "height": 2.8, "style": "doorway"}],
			},
			{
				"id": "service_bay", "name": "Far Ramp Bay",
				"center": [0.0, 0.0, -13.0], "size": [10.0, 4.0, 10.0], "open_sky": false,
				"floor_material": g_floor, "wall_material": g_wall, "ceiling_material": "concrete",
				"roof_kind": "flat", "windows_per_wall": 0,
				"portals": [],
			},
		]
		lights.append({"kind": "lamp", "position": [0.0, 3.6, 1.5], "color": "#cfeaff", "energy": 2.4, "range": 15.0, "flicker": 0.35})
		lights.append({"kind": "lamp", "position": [0.0, 3.6, -9.5], "color": "#d8f0ff", "energy": 2.0, "range": 14.0, "flicker": 0.25})
	elif use_parlor:
		layout = "room"
		interior = true
		has_ceiling = true
		style = "modern" if _has(text, ["modern", "gallery", "museum", "studio", "neon"]) else "victorian"
		primary_zone = "main_room"
		var f_mat := "carpet" if _has(text, ["hotel", "motel", "theater", "cinema"]) else ("marble" if _has(text, ["museum", "gallery"]) else "victorian_floor")
		var w_mat := "plaster" if style == "modern" else "victorian_wallpaper"
		zones = [
			{
				"id": "main_room", "name": title.left(32),
				"center": [0.0, 0.0, 0.0], "size": [10.0, 3.8, 12.0], "open_sky": false,
				"floor_material": f_mat, "wall_material": w_mat, "ceiling_material": "plaster",
				"roof_kind": "broken" if ruined else "flat", "windows_per_wall": 2,
				"water_patch": [0.0, 0.0, 3.2, 2.8] if flooded else [0.0, 0.0, 0.0, 0.0],
				"portals": [{"to_zone": "side_alcove", "wall": "north", "offset": 0.0, "width": 2.6, "height": 2.7, "style": "arch"}],
			},
			{
				"id": "side_alcove", "name": "Inner Alcove",
				"center": [0.0, 0.0, -9.5], "size": [7.5, 3.6, 7.0], "open_sky": false,
				"floor_material": "victorian_rug" if style == "victorian" else f_mat, "wall_material": w_mat, "ceiling_material": "plaster",
				"roof_kind": "flat", "windows_per_wall": 1,
				"portals": [],
			},
		]
		lights.append({"kind": "lamp", "position": [0.0, 3.2, -1.0], "color": "#ffd296", "energy": 2.1, "range": 12.0, "flicker": 0.05})
		lights.append({"kind": "candle", "position": [0.0, 2.2, -8.5], "color": "#ffc67e", "energy": 1.7, "range": 9.0, "flicker": 0.12})

	# 3. Collect rich compositional v2 prefabs matching user's prompt.
	var kit_ids := HeuristicPropKits.collect_props(text, primary_zone, prefabs, objects, interior or not zones.is_empty(), color_map, quoted_text, has_ceiling or (layout == "hall"))

	# Add custom prompt-quoted signage if user put text in quotes and didn't trigger "sign".
	if quoted_text != "" and not "custom_sign" in kit_ids:
		var sign_pf := HeuristicPropKits._build_custom_sign("quoted_sign", "", quoted_text, text)
		prefabs.append(sign_pf)
		var se := {"kind": "custom", "prefab": "quoted_sign", "name": quoted_text, "count": 1, "interaction": {"type": "toggle_light"}}
		if interior or not zones.is_empty():
			se["anchor"] = "wall"
			se["wall"] = "north"
			se["y_offset"] = 2.35
			if primary_zone != "":
				se["zone"] = primary_zone
		else:
			se["placement"] = "center"
		objects.append(se)

	# 4. Collect classic OBJECTS for keywords not already covered by kit_ids.
	var watching := _has(text, ["watch", "stare", "staring", "follow", "eyes", "looked at me", "turned"])
	var size: Array = MemorySchema.default_size(layout)
	for o: Array in OBJECTS:
		if not _has(text, o[0]):
			continue
		var kind: String = o[1]
		if kind == "bonfire" and ("campfire" in kit_ids or "fireplace" in kit_ids):
			continue
		if kind == "lantern" and "red_lantern" in kit_ids:
			continue
		var placement: String = o[3]
		var entry := {"kind": kind, "count": o[2], "placement": placement, "behaviors": (o[4] as Array).duplicate(),
				"interaction": {"type": o[5]}}
		if primary_zone != "" and kind != "statue":
			entry["zone"] = primary_zone
		if placement == "far_end":
			entry.placement = "explicit"
			entry.position = [0.0, 0.0, -size[2] * 0.5 + 4.0] if primary_zone == "" else [0.0, 0.0, -4.5]
		if placement == "ring" and not layout in ["hall", "courtyard", "field", "cave"]:
			entry.placement = "scatter"
		if kind == "statue" and watching:
			entry.behaviors.append("watch_player")
			entry.name = "watcher"
			entry.interaction = {"type": "inspect",
				"message": "Its head is turned toward the place you were standing a moment ago.",
				"altered_message": "It is closer than it was. You did not hear it move."}
		if kind == "pew" and not interior:
			entry.placement = "scatter"
		objects.append(entry)

	# 5. Landmark and nature enrichment (preserving test expectations + adding missing world texture).
	var kinds := objects.map(func(o: Dictionary) -> String: return str(o.get("kind", "")))
	if layout == "hall" and style == "gothic":
		if not "pew" in kinds:
			objects.append({"kind": "pew", "count": 12, "placement": "rows"})
		if not "altar" in kinds and not "treasure_chest" in kit_ids:
			objects.append({"kind": "altar", "placement": "explicit", "position": [0.0, 0.0, -size[2] * 0.5 + 4.0]})
		if not "candle" in kinds and not underwater:
			objects.append({"kind": "candle", "count": 6, "placement": "along_walls", "behaviors": ["flicker"], "interaction": {"type": "toggle_light"}})
	if _has(text, ["tree", "trees", "forest", "woods", "orchard"]) and not "cherry_blossom" in kit_ids and not "palm_tree" in kit_ids:
		var tree := "tree_leafy"
		if weather == "snow" or _has(text, ["dead", "bare", "winter", "orchard", "leafless"]):
			tree = "tree_bare"
		elif _has(text, ["pine", "fir", "forest", "spruce", "mountain"]):
			tree = "tree_pine"
		var many := _has(text, ["forest", "woods"])
		var te := {"kind": tree, "count": 26 if many else 12, "placement": "rows" if _has(text, ["orchard"]) else "scatter",
				"behaviors": ["sway"]}
		if primary_zone != "":
			te["zone"] = primary_zone
			te["count"] = 6
		objects.append(te)
	if layout == "shore" and not "boat" in kinds and not "sailboat" in kit_ids:
		objects.append({"kind": "boat", "count": 1, "placement": "scatter", "behaviors": ["bob"]})

	# Ensure even abstract prompts have concrete sculptural anchors + wall artwork instead of bare crates.
	if objects.is_empty():
		objects.append({"kind": "bench", "count": 2, "placement": "scatter"})
		objects.append({"kind": "lantern", "count": 3, "placement": "path", "interaction": {"type": "toggle_light"}})
		var fallback_art := HeuristicPropKits._build_poster("memory_poster", "#2b3e5a", title, text)
		prefabs.append(fallback_art)
		objects.append({"kind": "custom", "prefab": "memory_poster", "name": title, "count": 1,
				"anchor": "wall" if (interior or not zones.is_empty()) else "floor",
				"wall": "north", "y_offset": 1.65, "zone": primary_zone, "interaction": {"type": "inspect"}})
	elif objects.size() <= 2 and (interior or not zones.is_empty()):
		objects.append({"kind": "table", "zone": primary_zone, "count": 1, "placement": "scatter"})

	# Guarantee one focal hero memory_core.
	var has_core := false
	for obj_d: Dictionary in objects:
		if bool(obj_d.get("memory_core", false)):
			has_core = true
			break
	if not has_core and not objects.is_empty():
		var hero_idx := 0
		for oi in objects.size():
			if str((objects[oi] as Dictionary).get("kind", "")) == "custom" and str((objects[oi] as Dictionary).get("anchor", "floor")) == "floor":
				hero_idx = oi
				break
		(objects[hero_idx] as Dictionary)["memory_core"] = true

	var columns := {"rows": 2 if (layout == "hall" and style == "gothic") or (_has(text, ["column", "pillar"]) and interior) else 0}
	var windows := {"per_side": 0}
	if layout == "hall" and zones.is_empty():
		windows = {"per_side": 5, "style": "arched", "stained": style == "gothic"}
	elif layout in ["room", "corridor"] and zones.is_empty():
		windows = {"per_side": 1 if layout == "room" else 3, "style": "square"}

	var ground_mat := "default"
	if weather == "snow" and layout in ["field", "courtyard", "shore"]:
		ground_mat = "snow"
	elif underwater:
		ground_mat = "sand"
	elif _has(text, ["desert", "dune", "dunes", "sand"]):
		ground_mat = "sand"
	elif _has(text, ["asphalt", "street", "road", "parking"]):
		ground_mat = "asphalt"

	var layout_dict: Dictionary = {"kind": layout, "terrain": terrain, "ground_material": ground_mat}
	if not zones.is_empty():
		layout_dict["zones"] = zones

	var lighting_dict: Dictionary = {"time_of_day": tod, "lights": lights}
	var atmo_dict: Dictionary = {
		"fog_density": 0.06 if _has(text, ["fog", "mist", "haze", "smoke"]) else 0.02,
		"sound": "drone" if mood == "dread" else ("rain" if weather in ["rain", "storm", "drizzle"] else "none"),
	}
	if underwater:
		lighting_dict["ambient_color"] = "#1b6a84"
		lighting_dict["ambient_energy"] = 0.72
		lighting_dict["sky_top_color"] = "#072638"
		lighting_dict["sky_horizon_color"] = "#124d66"
		lighting_dict["sun_color"] = "#4ad2e8"
		lighting_dict["sun_energy"] = 0.85
		atmo_dict["fog_color"] = "#0e4358"
		atmo_dict["fog_density"] = 0.045
		atmo_dict["tint"] = "#8de8f6"
		windows["glow_color"] = "#28a8c8"

	var spec: Dictionary = {
		"schema_version": MemorySchema.VERSION,
		"title": title,
		"source_description": clean_desc.left(1200),
		"seed": 0,
		"mood": mood,
		"layout": layout_dict,
		"architecture": {"style": style, "roof": {"kind": roof, "holes": holes}, "columns": columns, "windows": windows},
		"lighting": lighting_dict,
		"weather": {"kind": weather, "intensity": 0.65 if weather != "none" else 0.0, "through_roof": true},
		"atmosphere": atmo_dict,
		"objects": objects,
	}
	if not prefabs.is_empty():
		spec["prefabs"] = prefabs
	return spec


static func _enrich_archetype(spec: Dictionary, text: String, color_map: Dictionary,
		quoted_text: String, underwater: bool, flooded: bool) -> void:
	var prefabs: Array = spec.get("prefabs", [])
	var objects: Array = spec.get("objects", [])
	var zones: Array = (spec.get("layout", {}) as Dictionary).get("zones", [])
	var primary_zone := str((zones[0] as Dictionary).get("id", "")) if not zones.is_empty() else ""
	var is_open := bool((zones[0] as Dictionary).get("open_sky", false)) if not zones.is_empty() else false
	var primary_floor := str((zones[0] as Dictionary).get("floor_material", "default")) if not zones.is_empty() else "default"
	var primary_allow_veh := is_open or (primary_floor in ["asphalt", "concrete", "cobblestone", "gravel", "sand", "dirt", "snow"])
	if _has(text, ["parking", "garage"]) and zones.size() == 1 and not is_open:
		var z0 := zones[0] as Dictionary
		var z0_pos := MemorySpec.vec3(z0.get("center"), Vector3.ZERO)
		var z0_sz := MemorySpec.vec3(z0.get("size"), Vector3(12, 4, 14))
		var g_z := z0_pos.z - z0_sz.z * 0.5 - 6.0
		var portals0: Array = z0.get("portals", [])
		portals0.append({"to_zone": "parking_bay", "wall": "north", "offset": 0.0, "width": 3.4, "height": 2.8, "style": "doorway"})
		z0["portals"] = portals0
		zones.append({
			"id": "parking_bay", "name": "Parking Garage Bay",
			"center": [z0_pos.x, 0.0, g_z], "size": [12.0, 4.0, 12.0], "open_sky": false,
			"floor_material": "asphalt", "wall_material": "concrete", "ceiling_material": "concrete",
			"roof_kind": "flat", "windows_per_wall": 0,
			"water_patch": [0.0, 0.5, 6.0, 4.5] if flooded else [0.0, 0.0, 0.0, 0.0],
			"portals": [{"to_zone": "neon_hall" if z0.get("id", "") == "neon_hall" else str(z0.get("id", "")), "wall": "south", "offset": 0.0, "width": 3.4, "height": 2.8, "style": "doorway"}],
		})
		var lt: Dictionary = spec.get("lighting", {})
		var lights_arr: Array = lt.get("lights", [])
		lights_arr.append({"kind": "lamp", "position": [0.0, 3.5, g_z], "color": "#cfeaff", "energy": 2.3, "range": 14.0, "flicker": 0.25})
		lt["lights"] = lights_arr
		spec["lighting"] = lt
		objects.append({"kind": "asset", "asset": "fluorescent_lamp", "zone": "parking_bay", "anchor": "ceiling", "count": 2})
		objects.append({"kind": "asset", "asset": "oil_barrel", "zone": "parking_bay", "placement": "corner", "count": 2})
		HeuristicPropKits.collect_props(text, "parking_bay", prefabs, objects, true, color_map, quoted_text, true, true)
	else:
		HeuristicPropKits.collect_props(text, primary_zone, prefabs, objects, not is_open, color_map, quoted_text, not is_open, primary_allow_veh)
	if flooded and not zones.is_empty():
		(zones[0] as Dictionary)["water_patch"] = [0.0, -1.0, 4.5, 4.0]
	if underwater:
		var atmo: Dictionary = spec.get("atmosphere", {})
		atmo["tint"] = "#8de8f6"
		atmo["fog_color"] = "#0e4358"
		spec["atmosphere"] = atmo
	spec["prefabs"] = prefabs
	spec["objects"] = objects


static func _pick_place(text: String) -> Array:
	for p: Array in PLACES:
		if _has(text, p[0]):
			return [p[1], p[2], p[3], p[4]]
	return ["field", "natural", "none", "flat"]


static func _detect_weather(text: String) -> String:
	if _has(text, ["storm", "thunder", "lightning"]):
		return "storm"
	if _has(text, ["rain", "raining", "rainfall", "downpour", "wet"]):
		return "rain"
	if _has(text, ["drizzle"]):
		return "drizzle"
	if _has(text, ["snow", "snowy", "snowing", "blizzard", "winter", "frost", "frozen"]):
		return "snow"
	if _has(text, ["ash", "embers", "burning", "smoke"]):
		return "ash"
	if _has(text, ["autumn", "leaves", "leaf"]):
		return "leaves"
	if _has(text, ["dust", "dusty"]):
		return "dust"
	return "none"


static func _detect_tod(text: String) -> Dictionary:
	if _has(text, ["night", "midnight", "moon", "stars", "dark"]):
		return {"tod": "night", "explicit": "night"}
	if _has(text, ["dawn", "sunrise", "morning"]):
		return {"tod": "dawn", "explicit": "dawn"}
	if _has(text, ["noon", "sunlit", "sunny", "afternoon", "bright", "summer", "daylight"]):
		return {"tod": "day", "explicit": "day"}
	if _has(text, ["dusk", "sunset", "evening", "twilight"]):
		return {"tod": "dusk", "explicit": "dusk"}
	return {"tod": "", "explicit": ""}


static func _detect_mood(text: String, ruined: bool) -> Dictionary:
	if _has(text, ["watch", "stare", "staring", "follow", "eyes", "someone", "something"]):
		return {"mood": "dread", "explicit": "dread"}
	if _has(text, ["childhood", "grandmother", "grandfather", "mother", "father", "home", "remember when"]):
		return {"mood": "nostalgic", "explicit": "nostalgic"}
	if ruined or _has(text, ["empty", "alone", "lonely", "lost"]):
		return {"mood": "melancholy", "explicit": "melancholy"}
	if _has(text, ["peace", "quiet", "calm", "gentle"]):
		return {"mood": "serene", "explicit": "serene"}
	return {"mood": "uneasy", "explicit": ""}


static func _extract_quoted(raw: String) -> String:
	for sep: String in ["\"", "'"]:
		var i0 := raw.find(sep)
		if i0 >= 0:
			var i1 := raw.find(sep, i0 + 1)
			if i1 > i0 + 1:
				return raw.substr(i0 + 1, i1 - i0 - 1).strip_edges().left(48)
	return ""


static func _extract_colors(text: String) -> Dictionary:
	var out: Dictionary = {}
	var tokens := text.strip_edges().split(" ", false)
	var specs := HeuristicPropKits._catalog()
	for idx in tokens.size():
		var tok := tokens[idx].trim_suffix(",").trim_suffix(".").trim_suffix(";")
		if not COLOR_HEX.has(tok):
			continue
		var hex := str(COLOR_HEX[tok])
		var claimed := false
		# Look up to 2 tokens ahead within the same comma clause ("rusted red car" -> retro_car: #b82c28).
		for off in range(1, 3):
			if idx + off >= tokens.size():
				break
			var raw_nxt := tokens[idx + off]
			var clean_nxt := raw_nxt.trim_suffix(",").trim_suffix(".").trim_suffix(";")
			var nxt := " " + clean_nxt + " "
			for sp: Dictionary in specs:
				for w: String in sp.words:
					if nxt.contains(" " + w) or (" " + w + " ").contains(nxt):
						out[str(sp.id)] = hex
						claimed = true
						break
				if claimed:
					break
			if claimed or raw_nxt.ends_with(",") or raw_nxt.ends_with(".") or raw_nxt.ends_with(";"):
				break
	return out


static func clear_cache() -> void:
	_regex_cache.clear()


## Whole-word match allowing simple inflections (rain, rains, raining, rained).
static func _has(text: String, words: Array) -> bool:
	for w: String in words:
		if not _regex_cache.has(w):
			var re := RegEx.new()
			re.compile("\\b" + w.strip_edges() + "(s|es|ing|ed)?\\b")
			_regex_cache[w] = re
		if (_regex_cache[w] as RegEx).search(text) != null:
			return true
	return false
