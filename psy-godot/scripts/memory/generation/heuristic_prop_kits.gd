class_name HeuristicPropKits
extends RefCounted
## Library of sculpted multi-part Schema-v2 prefabs for the offline prompt decomposer.
## Uses -Z front orientation, wedge/ramp/ring/foliage/slats shapes, procedural
## signage/art, and prompt color extraction.


static func p(shape: String, pos: Array, size: Array, mat: String, col: String = "",
		extras: Dictionary = {}) -> Dictionary:
	var out := {"shape": shape, "pos": pos, "size": size, "material": mat}
	if col != "":
		out["color"] = col
	for k in extras:
		out[k] = extras[k]
	return out


## Matches prompt text against rich sculpted prop kits and appends custom prefabs + object entries.
## Returns the array of matched kit IDs so callers know what concrete concepts were placed.
static func collect_props(text: String, zone_id: String, prefabs: Array, objects: Array,
		is_interior: bool, color_map: Dictionary, quoted_text: String, has_ceiling: bool,
		allow_vehicles: bool = true) -> Array[String]:
	var matched: Array[String] = []
	var seen_ids := {}
	for pf_v: Variant in prefabs:
		if pf_v is Dictionary:
			seen_ids[str((pf_v as Dictionary).get("id", ""))] = true
	var existing_assets := {}
	var has_ceiling_fixture := false
	for ov: Variant in objects:
		if ov is Dictionary:
			var od := ov as Dictionary
			var aid := str(od.get("asset", ""))
			if aid != "":
				existing_assets[aid] = true
			if str(od.get("anchor", "")) == "ceiling":
				has_ceiling_fixture = true

	var specs := _catalog()
	for sp: Dictionary in specs:
		var kid := str(sp.id)
		var words: Array = sp.words
		if not _has_any(text, words):
			continue
		if bool(sp.get("ceiling_only", false)) and not has_ceiling:
			continue
		if not allow_vehicles and kid in ["retro_car", "train_coach"]:
			continue
		var asset_id := _pick_kit_asset(sp, text, quoted_text)
		if asset_id != "" and existing_assets.has(asset_id):
			continue
		if kid == "fluorescent_bar" and has_ceiling_fixture:
			continue
		if kid == "custom_sign" and not existing_assets.is_empty() and quoted_text == "" and not text.contains("sign") and not text.contains("marquee") and not text.contains("billboard"):
			continue
		matched.append(kid)
		var custom_col: String = str(color_map.get(kid, ""))
		var pf_id := kid if custom_col == "" else (kid + "_" + custom_col.trim_prefix("#").left(4))
		if not seen_ids.has(pf_id):
			var built: Dictionary = (sp.build as Callable).call(pf_id, custom_col, quoted_text, text)
			if not built.is_empty():
				prefabs.append(built)
				seen_ids[pf_id] = true
		if prefabs.size() >= MemorySchema.MAX_PREFABS:
			break
		var entry: Dictionary = {
			"kind": "custom",
			"prefab": pf_id,
			"name": str(sp.get("label", kid.replace("_", " "))),
			"count": mini(int(sp.get("count", 1)), 12),
			"placement": str(sp.get("placement", "scatter")),
			"anchor": str(sp.get("anchor", "floor")),
			"interaction": sp.get("interaction", {"type": "inspect"}),
		}
		if asset_id != "":
			entry["asset"] = asset_id
			existing_assets[asset_id] = true
		if custom_col != "":
			entry["color"] = custom_col
		if zone_id != "":
			entry["zone"] = zone_id
		if sp.has("wall"):
			entry["wall"] = sp.wall
		if sp.has("y_offset"):
			entry["y_offset"] = float(sp.y_offset)
		if sp.has("behaviors"):
			entry["behaviors"] = sp.behaviors
		if not is_interior and entry.anchor == "wall":
			entry["anchor"] = "floor"
			entry["placement"] = "scatter"
			entry.erase("wall")
			entry.erase("y_offset")
		objects.append(entry)
	return matched


static func _pick_kit_asset(sp: Dictionary, text: String, quoted_text: String) -> String:
	var aid := str(sp.get("asset", ""))
	if aid == "":
		return ""
	var kid := str(sp.get("id", ""))
	if kid == "train_coach" and quoted_text != "":
		return ""
	if kid == "retro_car":
		if text.contains("taxi") or text.contains("cab"):
			return "taxi_cab"
		if text.contains("ambulance"):
			return "ambulance"
		if text.contains("police") or text.contains("cop"):
			return "police_car"
		if text.contains("pickup") or text.contains("truck"):
			return "pickup_truck"
		if text.contains("suv"):
			return "suv_car"
	elif kid == "bunk_bed":
		if text.contains("hospital") or text.contains("infirmary") or text.contains("ward") or text.contains("stretcher"):
			return "bed_cot"
	return aid


static func _has_any(text: String, words: Array) -> bool:
	for w: String in words:
		var pat := " " + w + " "
		if text.contains(pat) or text.contains(" " + w + "s ") or text.contains(" " + w + "es ") or text.contains(" " + w):
			return true
	return false


static func _catalog() -> Array[Dictionary]:
	return [
		{
			"id": "retro_car", "label": "parked sedan", "count": 1, "placement": "center", "asset": "sedan_car",
			"words": ["car", "sedan", "coupe", "vehicle", "automobile", "taxi", "cab", "convertible"],
			"interaction": {"type": "inspect", "message": "Cold hood metal ticks faintly beneath the salt and rust."},
			"build": Callable(HeuristicPropKits, "_build_car"),
		},
		{
			"id": "train_coach", "label": "rail carriage", "count": 1, "placement": "center", "asset": "commuter_train",
			"words": ["train", "locomotive", "tram", "streetcar", "trolley", "railcar", "carriage", "boxcar"],
			"interaction": {"type": "inspect", "message": "The destination blind still rolls slowly behind cracked glass."},
			"build": Callable(HeuristicPropKits, "_build_train"),
		},
		{
			"id": "ramen_stall", "label": "food stall counter", "count": 1, "placement": "along_walls",
			"words": ["ramen", "noodle", "stall", "kiosk", "shop", "bakery", "stand", "storefront", "sushi", "market"],
			"interaction": {"type": "inspect", "message": "Heat radiates softly beneath the cloth awning; bowls sit stacked for the next shift."},
			"build": Callable(HeuristicPropKits, "_build_stall"),
		},
		{
			"id": "vending_machine", "label": "vending machine", "count": 2, "placement": "along_walls", "asset": "vending_machine",
			"words": ["vending", "soda machine", "drink machine", "snack machine", "dispenser"],
			"interaction": {"type": "toggle_light", "message": "Neon frost hums over rows of unlabeled cans."},
			"build": Callable(HeuristicPropKits, "_build_vending"),
		},
		{
			"id": "payphone_booth", "label": "telephone booth", "count": 1, "placement": "along_walls",
			"words": ["payphone", "phone booth", "telephone booth", "rotary phone", "telephone", "phone"],
			"interaction": {"type": "sound", "sound": "tick", "message": "You lift the cold bakelite receiver; someone breathes quietly on the line."},
			"build": Callable(HeuristicPropKits, "_build_payphone"),
		},
		{
			"id": "gas_pump", "label": "gasoline pump", "count": 2, "placement": "rows",
			"words": ["gas", "petrol", "fuel", "pump", "gasoline"],
			"interaction": {"type": "inspect", "message": "Analog price drums stopped mid-spin decades ago."},
			"build": Callable(HeuristicPropKits, "_build_gas_pump"),
		},
		{
			"id": "torii_gate", "label": "vermilion torii gate", "count": 1, "placement": "path",
			"words": ["torii", "shrine", "pagoda"],
			"interaction": {"type": "inspect", "message": "Lacquer flakes off the lintel, revealing silvered cedar underneath."},
			"build": Callable(HeuristicPropKits, "_build_torii"),
		},
		{
			"id": "cherry_blossom", "label": "cherry blossom tree", "count": 5, "placement": "scatter",
			"words": ["cherry blossom", "sakura", "blossom", "peach tree"],
			"behaviors": ["sway"],
			"interaction": {"type": "inspect", "message": "Pale pink petals cling silently to rough dark bark."},
			"build": Callable(HeuristicPropKits, "_build_cherry"),
		},
		{
			"id": "palm_tree", "label": "palm tree", "count": 5, "placement": "scatter", "asset": "palm_tree",
			"words": ["palm", "coconut", "tropical"],
			"behaviors": ["sway"],
			"build": Callable(HeuristicPropKits, "_build_palm"),
		},
		{
			"id": "cactus", "label": "saguaro cactus", "count": 6, "placement": "scatter", "asset": "cactus",
			"words": ["cactus", "cacti", "saguaro", "succulent"],
			"build": Callable(HeuristicPropKits, "_build_cactus"),
		},
		{
			"id": "red_lantern", "label": "paper lantern", "count": 6, "placement": "path",
			"words": ["paper lantern", "red lantern", "chochin", "lantern"],
			"behaviors": ["sway", "flicker"],
			"interaction": {"type": "toggle_light"},
			"build": Callable(HeuristicPropKits, "_build_red_lantern"),
		},
		{
			"id": "jellyfish", "label": "luminous jellyfish", "count": 6, "placement": "scatter",
			"words": ["jellyfish", "medusa", "squid", "octopus", "manta"],
			"behaviors": ["bob", "sway"],
			"interaction": {"type": "toggle_light", "message": "A bioluminescent pulse travels slowly down the bell."},
			"build": Callable(HeuristicPropKits, "_build_jellyfish"),
		},
		{
			"id": "coral_cluster", "label": "branching coral reef", "count": 7, "placement": "scatter",
			"words": ["coral", "reef", "kelp", "anemone", "seaweed", "underwater", "sunken", "aquarium"],
			"build": Callable(HeuristicPropKits, "_build_coral"),
		},
		{
			"id": "treasure_chest", "label": "sunken treasure chest", "count": 1, "placement": "center",
			"words": ["treasure", "chest", "pirate", "loot", "coins"],
			"interaction": {"type": "open", "message": "Brass hinges groan open; stamped gold catches the stray gleam."},
			"build": Callable(HeuristicPropKits, "_build_chest"),
		},
		{
			"id": "sailboat", "label": "rigged sailboat", "count": 1, "placement": "scatter", "asset": "sailboat",
			"words": ["sailboat", "yacht", "ship", "galleon", "schooner", "vessel", "ferry"],
			"behaviors": ["bob"],
			"interaction": {"type": "inspect", "message": "Canvas stays taut against a wind you cannot feel on your face."},
			"build": Callable(HeuristicPropKits, "_build_sailboat"),
		},
		{
			"id": "grand_piano", "label": "grand piano", "count": 1, "placement": "center",
			"words": ["piano", "harpsichord", "organ", "keyboard"],
			"interaction": {"type": "sound", "sound": "breath", "message": "One damped chord reverberates long after you pull your hand back."},
			"build": Callable(HeuristicPropKits, "_build_piano"),
		},
		{
			"id": "fireplace", "label": "stone hearth", "count": 1, "placement": "along_walls",
			"words": ["fireplace", "hearth", "chimney"],
			"interaction": {"type": "toggle_light", "sound": "fire", "message": "Coals pulse low beneath charred oak logs."},
			"build": Callable(HeuristicPropKits, "_build_fireplace"),
		},
		{
			"id": "campfire", "label": "stone campfire", "count": 1, "placement": "center", "asset": "campfire",
			"words": ["campfire", "bonfire", "firepit"],
			"interaction": {"type": "toggle_light", "sound": "fire"},
			"build": Callable(HeuristicPropKits, "_build_campfire"),
		},
		{
			"id": "arcade_cabinet", "label": "arcade cabinet", "count": 4, "placement": "rows", "asset": "arcade_cabinet",
			"words": ["arcade", "pinball", "cabinet", "joystick"],
			"interaction": {"type": "toggle_light", "message": "The attract-mode demo resets every fifteen seconds."},
			"build": Callable(HeuristicPropKits, "_build_arcade_cab"),
		},
		{
			"id": "crt_tv", "label": "vintage television", "count": 2, "placement": "scatter", "asset": "crt_tv",
			"words": ["tv", "television", "crt", "broadcast", "static"],
			"interaction": {"type": "toggle_light", "message": "Snow and cyan scanlines trace a face that never finishes turning."},
			"build": Callable(HeuristicPropKits, "_build_tv"),
		},
		{
			"id": "basketball_hoop", "label": "basketball hoop", "count": 1, "placement": "along_walls",
			"words": ["basketball", "hoop", "backboard", "court"],
			"interaction": {"type": "inspect", "message": "Chain net rings faintly as if a ball just cleared the rim."},
			"build": Callable(HeuristicPropKits, "_build_hoop"),
		},
		{
			"id": "motorcycle", "label": "parked motorbike", "count": 1, "placement": "scatter",
			"words": ["motorcycle", "motorbike", "bicycle", "bike", "scooter", "vespa"],
			"interaction": {"type": "inspect", "message": "Chrome exhaust pipes cool down with sharp metallic pings."},
			"build": Callable(HeuristicPropKits, "_build_bike"),
		},
		{
			"id": "crystal_cluster", "label": "glowing crystal cluster", "count": 5, "placement": "scatter",
			"words": ["crystal", "crystals", "gem", "quartz", "prism", "shard", "amethyst"],
			"interaction": {"type": "toggle_light"},
			"build": Callable(HeuristicPropKits, "_build_crystals"),
		},
		{
			"id": "lab_console", "label": "server and lab console", "count": 3, "placement": "rows",
			"words": ["server", "mainframe", "lab", "laboratory", "console", "control room", "bunker", "reactor", "experiment"],
			"interaction": {"type": "toggle_light", "sound": "tick"},
			"build": Callable(HeuristicPropKits, "_build_lab_console"),
		},
		{
			"id": "telescope", "label": "brass telescope", "count": 1, "placement": "center",
			"words": ["telescope", "observatory", "spyglass", "astronomy"],
			"behaviors": ["slow_turn"],
			"interaction": {"type": "inspect", "message": "The eyepiece is trained on a constellation missing from every star chart."},
			"build": Callable(HeuristicPropKits, "_build_telescope"),
		},
		{
			"id": "windmill_tower", "label": "turning windmill", "count": 1, "placement": "center",
			"words": ["windmill", "turbine", "lighthouse"],
			"interaction": {"type": "inspect"},
			"build": Callable(HeuristicPropKits, "_build_windmill"),
		},
		{
			"id": "bunk_bed", "label": "iron frame bed", "count": 2, "placement": "along_walls", "asset": "bed_bunk",
			"words": ["hospital", "infirmary", "ward", "dorm", "barracks", "cot", "stretcher", "bunk"],
			"interaction": {"type": "inspect", "message": "Creased linen holds the outline of someone who waited until morning."},
			"build": Callable(HeuristicPropKits, "_build_bunk"),
		},
		{
			"id": "fluorescent_bar", "label": "overhead fluorescent fixture", "count": 4, "placement": "rows", "asset": "fluorescent_lamp",
			"anchor": "ceiling", "ceiling_only": true, "y_offset": 0.08,
			"words": ["fluorescent", "strip light", "ceiling light", "office", "hallway", "parking", "garage", "subway", "warehouse", "mall"],
			"behaviors": ["flicker"],
			"interaction": {"type": "toggle_light"},
			"build": Callable(HeuristicPropKits, "_build_fluorescent"),
		},
		{
			"id": "custom_sign", "label": "illuminated sign", "count": 1, "placement": "along_walls",
			"anchor": "wall", "wall": "north", "y_offset": 2.35,
			"words": ["sign", "billboard", "marquee", "neon", "banner", "motel", "cinema", "theater", "hotel"],
			"interaction": {"type": "toggle_light"},
			"build": Callable(HeuristicPropKits, "_build_custom_sign"),
		},
		{
			"id": "framed_poster", "label": "framed gallery work", "count": 3, "placement": "along_walls",
			"anchor": "wall", "wall": "west", "y_offset": 1.65,
			"words": ["painting", "portrait", "poster", "gallery", "mural", "museum", "frame", "exhibit"],
			"interaction": {"type": "inspect"},
			"build": Callable(HeuristicPropKits, "_build_poster"),
		},
	]


# --- Individual Sculpted Multi-Part Prefab Builders (-Z Front) ---------------------

static func _build_car(pf_id: String, col: String, _q: String, text: String) -> Dictionary:
	var body_col := col if col != "" else ("#a62e2b" if text.contains("red") else "#3d5e7a")
	var rusty := text.contains("rust") or text.contains("abandoned") or text.contains("wreck")
	var body_mat := "rust" if rusty else "painted_wood"
	return {
		"id": pf_id, "name": "Sedan", "footprint": 2.2, "height": 1.55,
		"parts": [
			p("box", [0.0, 0.44, 0.0], [1.78, 0.54, 4.15], body_mat, body_col),
			p("wedge", [0.0, 0.86, -1.20], [1.66, 0.34, 1.05], "glass_dark", "#243440"),
			p("wedge", [0.0, 0.88, 1.02], [1.62, 0.38, 0.85], body_mat, body_col, {"rot": [0, 180, 0]}),
			p("box", [0.0, 0.92, 0.02], [1.56, 0.54, 1.48], body_mat, body_col),
			p("pane", [0.0, 0.96, 0.02], [1.60, 0.38, 1.24], "glass_dark"),
			p("slats", [0.0, 0.44, -2.09], [1.22, 0.24, 0.04], "chrome"),
			p("box", [0.0, 0.26, -2.12], [1.82, 0.14, 0.12], "chrome"),
			p("box", [0.0, 0.26, 2.12], [1.82, 0.14, 0.12], "chrome"),
			p("cylinder", [-0.88, 0.32, -1.25], [0.64, 0.24, 0.64], "asphalt", "#141416", {"rot": [0, 0, 90]}),
			p("cylinder", [0.88, 0.32, -1.25], [0.64, 0.24, 0.64], "asphalt", "#141416", {"rot": [0, 0, 90]}),
			p("cylinder", [-0.88, 0.32, 1.25], [0.64, 0.24, 0.64], "asphalt", "#141416", {"rot": [0, 0, 90]}),
			p("cylinder", [0.88, 0.32, 1.25], [0.64, 0.24, 0.64], "asphalt", "#141416", {"rot": [0, 0, 90]}),
			p("sphere", [-0.62, 0.48, -2.09], [0.22, 0.22, 0.10], "neon", "#ffe5a0", {"emission_color": "#ffdd88", "emission_energy": 2.2, "is_light": true}),
			p("sphere", [0.62, 0.48, -2.09], [0.22, 0.22, 0.10], "neon", "#ffe5a0", {"emission_color": "#ffdd88", "emission_energy": 2.2}),
			p("box", [-0.64, 0.52, 2.09], [0.28, 0.12, 0.06], "neon", "#e03030", {"emission_color": "#d82020", "emission_energy": 1.4}),
			p("box", [0.64, 0.52, 2.09], [0.28, 0.12, 0.06], "neon", "#e03030", {"emission_color": "#d82020", "emission_energy": 1.4}),
		],
	}


static func _build_train(pf_id: String, col: String, q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#b8c4cc"
	var label := q if q != "" else "MOUNTAIN EXPRESS — CAR 03"
	return {
		"id": pf_id, "name": "Rail Carriage", "footprint": 2.8, "height": 3.1, "openable": false,
		"parts": [
			p("box", [0.0, 0.32, 0.0], [2.4, 0.32, 10.2], "rust", "#26262a"),
			p("box", [0.0, 1.65, 0.0], [2.48, 2.35, 10.0], "chrome", c),
			p("wedge", [0.0, 1.55, -5.4], [2.44, 2.1, 0.85], "chrome", c),
			p("box", [0.0, 1.38, 0.0], [2.52, 0.24, 10.04], "painted_wood", "#2c5480"),
			p("cylinder", [0.0, 2.82, 0.0], [2.36, 10.0, 2.36], "metal", "#3c4248", {"rot": [90, 0, 0]}),
			p("pane", [-1.25, 1.72, -2.5], [0.05, 0.86, 1.8], "glass_dark"),
			p("pane", [-1.25, 1.72, 0.0], [0.05, 0.86, 1.8], "glass_dark"),
			p("pane", [-1.25, 1.72, 2.5], [0.05, 0.86, 1.8], "glass_dark"),
			p("pane", [1.25, 1.72, -2.5], [0.05, 0.86, 1.8], "glass_dark"),
			p("pane", [1.25, 1.72, 2.5], [0.05, 0.86, 1.8], "glass_dark"),
			p("sphere", [0.0, 2.32, -5.42], [0.36, 0.36, 0.14], "neon", "#ffe5a5", {"emission_color": "#ffd980", "emission_energy": 2.4, "is_light": true}),
			p("sign_text", [-1.27, 2.42, 0.0], [2.6, 0.34, 0.05], "dark_wood", "#ffd480", {"rot": [0, 90, 0], "text": label.left(40), "emission_color": "#ffbb55", "emission_energy": 1.6, "is_light": true}),
			p("cylinder", [-0.92, 0.32, -3.6], [0.64, 0.16, 0.64], "metal", "", {"rot": [0, 0, 90]}),
			p("cylinder", [0.92, 0.32, -3.6], [0.64, 0.16, 0.64], "metal", "", {"rot": [0, 0, 90]}),
			p("cylinder", [-0.92, 0.32, 3.6], [0.64, 0.16, 0.64], "metal", "", {"rot": [0, 0, 90]}),
			p("cylinder", [0.92, 0.32, 3.6], [0.64, 0.16, 0.64], "metal", "", {"rot": [0, 0, 90]}),
		],
	}


static func _build_stall(pf_id: String, col: String, q: String, text: String) -> Dictionary:
	var c := col if col != "" else "#c8382c"
	var label := q if q != "" else ("YATAI RAMEN — OPEN" if text.contains("ramen") else "NIGHT MARKET")
	return {
		"id": pf_id, "name": "Street Stall", "footprint": 1.8, "height": 2.75,
		"parts": [
			p("box", [0.0, 0.48, 0.0], [2.8, 0.96, 1.35], "wood", "#4c3220"),
			p("box", [0.0, 0.99, -0.1], [2.95, 0.08, 1.45], "wood", "#6e4a2e"),
			p("cylinder", [-1.32, 1.32, -0.58], [0.09, 2.55, 0.09], "dark_wood"),
			p("cylinder", [1.32, 1.32, -0.58], [0.09, 2.55, 0.09], "dark_wood"),
			p("cylinder", [-1.32, 1.32, 0.58], [0.09, 2.55, 0.09], "dark_wood"),
			p("cylinder", [1.32, 1.32, 0.58], [0.09, 2.55, 0.09], "dark_wood"),
			p("wedge", [0.0, 2.48, -0.05], [3.15, 0.42, 1.85], "striped_fabric", c),
			p("cylinder", [0.0, 1.15, 0.05], [0.56, 0.34, 0.56], "copper"),
			p("cylinder", [-0.65, 1.10, -0.35], [0.22, 0.12, 0.22], "ceramic", "#f0e8da"),
			p("cylinder", [0.65, 1.10, -0.35], [0.22, 0.12, 0.22], "ceramic", "#f0e8da"),
			p("sphere", [-0.95, 2.02, -0.68], [0.30, 0.38, 0.30], "neon", "#ff5238", {"emission_color": "#ff6a42", "emission_energy": 2.0, "is_light": true, "animate": "sway"}),
			p("sphere", [0.95, 2.02, -0.68], [0.30, 0.38, 0.30], "neon", "#ff5238", {"emission_color": "#ff6a42", "emission_energy": 2.0, "animate": "sway"}),
			p("sign_text", [0.0, 2.05, -0.65], [1.55, 0.38, 0.06], "dark_wood", "#ffe4aa", {"text": label, "emission_color": "#ffd27d", "emission_energy": 1.6, "is_light": true}),
		],
	}


static func _build_vending(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#2b4d6e"
	return {
		"id": pf_id, "name": "Lit Vending Machine", "footprint": 0.65, "height": 1.95,
		"parts": [
			p("box", [0.0, 0.96, 0.0], [1.05, 1.92, 0.78], "metal", c),
			p("art_canvas", [0.0, 1.24, -0.40], [0.78, 0.96, 0.04], "chrome", "#6ad8ff", {"art": "grid", "pattern_color": "#ffe296", "emission_energy": 1.9, "is_light": true}),
			p("box", [0.0, 0.42, -0.39], [0.76, 0.28, 0.05], "metal", "#16181d"),
			p("box", [0.38, 0.96, -0.41], [0.12, 0.42, 0.04], "brass"),
			p("sign_text", [0.0, 1.80, -0.40], [0.88, 0.20, 0.04], "neon", "#ffffff", {"text": "DRINKS 24H", "emission_color": "#6ce6ff", "emission_energy": 2.0}),
		],
	}


static func _build_payphone(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#8f2222"
	return {
		"id": pf_id, "name": "Telephone Booth", "footprint": 0.75, "height": 2.25,
		"parts": [
			p("box", [0.0, 0.05, 0.0], [1.05, 0.10, 1.05], "concrete"),
			p("box", [-0.46, 1.05, -0.46], [0.08, 2.0, 0.08], "metal", c),
			p("box", [0.46, 1.05, -0.46], [0.08, 2.0, 0.08], "metal", c),
			p("box", [-0.46, 1.05, 0.46], [0.08, 2.0, 0.08], "metal", c),
			p("box", [0.46, 1.05, 0.46], [0.08, 2.0, 0.08], "metal", c),
			p("pane", [0.0, 1.10, 0.46], [0.84, 1.85, 0.03], "glass_dark"),
			p("pane", [-0.46, 1.10, 0.0], [0.03, 1.85, 0.84], "glass_dark"),
			p("pane", [0.46, 1.10, 0.0], [0.03, 1.85, 0.84], "glass_dark"),
			p("box", [0.0, 2.12, 0.0], [1.14, 0.18, 1.14], "metal", c),
			p("box", [0.0, 1.28, 0.25], [0.34, 0.46, 0.22], "chrome"),
			p("box", [0.0, 1.28, 0.10], [0.10, 0.34, 0.10], "metal", "#121216"),
			p("sphere", [0.0, 1.92, 0.0], [0.22, 0.18, 0.22], "neon", "#ffe5a0", {"emission_color": "#ffd27a", "emission_energy": 2.0, "is_light": true}),
			p("sign_text", [0.0, 2.12, -0.58], [0.92, 0.18, 0.04], "neon", "#ffd88a", {"text": "TELEPHONE", "emission_color": "#ffcc70", "emission_energy": 1.6}),
		],
	}


static func _build_gas_pump(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#b82c26"
	return {
		"id": pf_id, "name": "Gasoline Pump", "footprint": 0.55, "height": 2.05,
		"parts": [
			p("box", [0.0, 0.72, 0.0], [0.76, 1.44, 0.52], "metal", c),
			p("box", [0.0, 1.54, 0.0], [0.80, 0.22, 0.56], "chrome"),
			p("sign_text", [0.0, 1.18, -0.27], [0.56, 0.24, 0.03], "neon", "#e8ffca", {"text": "01.49 / GAL", "emission_color": "#c8ff9a", "emission_energy": 1.5}),
			p("sphere", [0.0, 1.86, 0.0], [0.38, 0.38, 0.18], "neon", "#fff0be", {"emission_color": "#ffdd88", "emission_energy": 2.0, "is_light": true}),
			p("tube", [0.46, 0.92, 0.0], [0.06, 0.92, 0.06], "metal", "#141416", {"rot": [0, 0, 14]}),
		],
	}


static func _build_torii(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#b8241e"
	return {
		"id": pf_id, "name": "Torii Shrine Gate", "footprint": 2.6, "height": 3.8,
		"parts": [
			p("cylinder", [-1.45, 0.22, 0.0], [0.56, 0.44, 0.56], "stone", "#202024"),
			p("cylinder", [1.45, 0.22, 0.0], [0.56, 0.44, 0.56], "stone", "#202024"),
			p("cylinder", [-1.45, 1.95, 0.0], [0.36, 3.25, 0.36], "painted_wood", c),
			p("cylinder", [1.45, 1.95, 0.0], [0.36, 3.25, 0.36], "painted_wood", c),
			p("box", [0.0, 2.85, 0.0], [3.95, 0.24, 0.24], "painted_wood", c),
			p("box", [0.0, 3.58, 0.0], [4.65, 0.30, 0.42], "painted_wood", c),
			p("wedge", [-2.15, 3.74, 0.0], [0.65, 0.20, 0.44], "metal", "#1b1c20", {"rot": [0, -90, 0]}),
			p("wedge", [2.15, 3.74, 0.0], [0.65, 0.20, 0.44], "metal", "#1b1c20", {"rot": [0, 90, 0]}),
			p("box", [0.0, 3.22, 0.0], [0.38, 0.54, 0.16], "dark_wood"),
		],
	}


static func _build_cherry(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var petal := col if col != "" else "#f6b0ca"
	return {
		"id": pf_id, "name": "Cherry Blossom Tree", "footprint": 1.6, "height": 5.2,
		"parts": [
			p("cylinder", [0.0, 0.45, 0.0], [0.52, 0.90, 0.36], "dark_wood", "#3c2a24"),
			p("cylinder", [0.0, 1.65, 0.0], [0.36, 2.1, 0.26], "dark_wood", "#3c2a24", {"rot": [5, 0, -6]}),
			p("cylinder", [-0.55, 2.65, 0.25], [0.18, 1.35, 0.10], "dark_wood", "#3c2a24", {"rot": [12, 0, 32]}),
			p("cylinder", [0.58, 2.72, -0.22], [0.18, 1.35, 0.10], "dark_wood", "#3c2a24", {"rot": [-10, 0, -34]}),
			p("foliage", [0.0, 3.85, 0.0], [3.2, 1.8, 3.2], "foliage", petal, {"animate": "sway"}),
			p("foliage", [-1.1, 3.35, 0.45], [2.2, 1.4, 2.2], "foliage", petal),
			p("foliage", [1.05, 3.45, -0.4], [2.3, 1.5, 2.3], "foliage", petal),
		],
	}


static func _build_palm(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var leaf := col if col != "" else "#3d7a2b"
	return {
		"id": pf_id, "name": "Palm Tree", "footprint": 1.4, "height": 5.6,
		"parts": [
			p("cylinder", [0.0, 0.9, 0.0], [0.38, 1.8, 0.30], "wood", "#6c523c", {"rot": [4, 0, 0]}),
			p("cylinder", [0.05, 2.5, 0.12], [0.30, 1.8, 0.24], "wood", "#6c523c", {"rot": [9, 0, -4]}),
			p("cylinder", [0.14, 4.0, 0.32], [0.24, 1.6, 0.18], "wood", "#6c523c", {"rot": [14, 0, -7]}),
			p("foliage", [0.22, 4.85, 0.46], [3.6, 1.3, 3.6], "foliage", leaf, {"animate": "sway"}),
			p("sphere", [0.18, 4.58, 0.36], [0.22, 0.22, 0.22], "dark_wood", "#4a2c16"),
		],
	}


static func _build_cactus(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var g := col if col != "" else "#3b6e32"
	return {
		"id": pf_id, "name": "Saguaro Cactus", "footprint": 0.65, "height": 2.9,
		"parts": [
			p("capsule", [0.0, 1.45, 0.0], [0.36, 2.9, 0.36], "foliage", g),
			p("box", [-0.26, 1.35, 0.0], [0.35, 0.20, 0.20], "foliage", g),
			p("capsule", [-0.42, 1.75, 0.0], [0.24, 0.95, 0.24], "foliage", g),
			p("box", [0.24, 1.65, 0.0], [0.32, 0.18, 0.18], "foliage", g),
			p("capsule", [0.38, 2.02, 0.0], [0.22, 0.85, 0.22], "foliage", g),
		],
	}


static func _build_red_lantern(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var glow := col if col != "" else "#ff4c2e"
	return {
		"id": pf_id, "name": "Paper Lantern", "footprint": 0.45, "height": 2.4,
		"parts": [
			p("cylinder", [0.0, 1.05, 0.0], [0.07, 2.1, 0.07], "dark_wood"),
			p("box", [0.0, 2.08, -0.28], [0.07, 0.07, 0.65], "dark_wood"),
			p("sphere", [0.0, 1.68, -0.56], [0.36, 0.52, 0.36], "neon", glow, {"emission_color": glow, "emission_energy": 2.1, "is_light": true, "animate": "sway"}),
			p("cylinder", [0.0, 1.94, -0.56], [0.22, 0.06, 0.22], "metal"),
			p("cylinder", [0.0, 1.42, -0.56], [0.22, 0.06, 0.22], "metal"),
		],
	}


static func _build_jellyfish(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var glow := col if col != "" else "#48d8ff"
	return {
		"id": pf_id, "name": "Bioluminescent Jellyfish", "footprint": 0.8, "height": 2.6,
		"parts": [
			p("sphere", [0.0, 2.15, 0.0], [0.85, 0.56, 0.85], "neon", glow, {"emission_color": glow, "emission_energy": 1.9, "is_light": true, "animate": "hover"}),
			p("sphere", [0.0, 2.02, 0.0], [0.55, 0.34, 0.55], "neon", "#e878ff", {"emission_color": "#ff88f2", "emission_energy": 2.2}),
			p("tube", [-0.22, 1.38, -0.15], [0.05, 1.3, 0.05], "neon", glow, {"rot": [6, 0, -5], "emission_color": glow, "emission_energy": 1.1, "animate": "sway"}),
			p("tube", [0.20, 1.34, 0.14], [0.05, 1.4, 0.05], "neon", glow, {"rot": [-6, 0, 5], "emission_color": glow, "emission_energy": 1.1, "animate": "sway"}),
			p("tube", [0.02, 1.25, -0.24], [0.04, 1.5, 0.04], "neon", "#d890ff", {"rot": [-4, 0, -4], "emission_color": "#c878ff", "emission_energy": 1.1}),
			p("tube", [-0.14, 1.28, 0.22], [0.04, 1.45, 0.04], "neon", "#d890ff", {"rot": [5, 0, 4], "emission_color": "#c878ff", "emission_energy": 1.1}),
		],
	}


static func _build_coral(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#e86452"
	return {
		"id": pf_id, "name": "Branching Coral", "footprint": 0.85, "height": 1.4,
		"parts": [
			p("cylinder", [0.0, 0.18, 0.0], [0.56, 0.36, 0.42], "stone"),
			p("cylinder", [-0.18, 0.58, -0.10], [0.18, 0.72, 0.12], "terracotta", c, {"rot": [12, 0, 18]}),
			p("cylinder", [0.20, 0.66, 0.12], [0.16, 0.86, 0.10], "terracotta", c, {"rot": [-14, 0, -16]}),
			p("cylinder", [0.04, 0.62, -0.24], [0.14, 0.75, 0.08], "neon", "#f6a270", {"rot": [18, 0, -5], "emission_color": "#f28858", "emission_energy": 0.6}),
			p("foliage", [0.0, 0.92, 0.0], [1.1, 0.65, 1.1], "foliage", c),
		],
	}


static func _build_chest(pf_id: String, _col: String, _q: String, _text: String) -> Dictionary:
	return {
		"id": pf_id, "name": "Treasure Chest", "footprint": 0.85, "height": 0.95, "openable": true,
		"parts": [
			p("box", [0.0, 0.28, 0.0], [1.15, 0.56, 0.74], "dark_wood"),
			p("box", [-0.48, 0.28, 0.0], [0.07, 0.58, 0.78], "brass"),
			p("box", [0.48, 0.28, 0.0], [0.07, 0.58, 0.78], "brass"),
			p("cylinder", [0.0, 0.58, 0.0], [0.74, 1.15, 0.74], "dark_wood", "", {"rot": [0, 0, 90]}),
			p("box", [0.0, 0.54, -0.39], [0.18, 0.20, 0.05], "gold"),
			p("sphere", [0.0, 0.56, 0.0], [0.55, 0.22, 0.42], "gold", "#ffd24a", {"emission_color": "#ffbb24", "emission_energy": 1.1, "is_light": true}),
		],
	}


static func _build_sailboat(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#ece8de"
	return {
		"id": pf_id, "name": "Rigged Sailboat", "footprint": 2.4, "height": 4.8,
		"parts": [
			p("box", [0.0, 0.36, 0.0], [1.55, 0.68, 3.6], "wood", "#5e3e28"),
			p("wedge", [0.0, 0.40, -2.25], [1.52, 0.76, 0.95], "wood", "#5e3e28", {"rot": [0, 180, 0]}),
			p("cylinder", [0.0, 2.55, -0.15], [0.11, 4.4, 0.09], "wood", "#7c5838"),
			p("box", [0.0, 1.05, 0.72], [0.08, 0.08, 1.85], "wood", "#7c5838"),
			p("wedge", [0.04, 2.55, 0.65], [0.06, 2.85, 1.75], "paper", c, {"rot": [0, 0, 0]}),
			p("wedge", [-0.04, 2.35, -1.05], [0.05, 2.5, 1.45], "paper", c, {"rot": [0, 180, 0]}),
			p("sphere", [0.0, 1.15, -1.75], [0.16, 0.16, 0.16], "neon", "#ffe298", {"emission_color": "#ffcf6a", "emission_energy": 1.8, "is_light": true}),
		],
	}


static func _build_piano(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#161110"
	return {
		"id": pf_id, "name": "Grand Piano", "footprint": 1.4, "height": 1.35,
		"parts": [
			p("box", [0.0, 0.74, 0.12], [1.52, 0.26, 1.55], "dark_wood", c),
			p("box", [0.0, 0.68, -0.78], [1.46, 0.14, 0.42], "dark_wood", c),
			p("box", [0.0, 0.76, -0.78], [1.26, 0.04, 0.24], "paper", "#f8f4e8"),
			p("slats", [0.0, 0.79, -0.74], [1.20, 0.04, 0.14], "metal", "#121216"),
			p("wedge", [0.0, 1.06, 0.15], [1.48, 0.42, 1.45], "dark_wood", c, {"rot": [0, 0, 0]}),
			p("cylinder", [-0.66, 0.34, -0.72], [0.10, 0.68, 0.08], "dark_wood", c),
			p("cylinder", [0.66, 0.34, -0.72], [0.10, 0.68, 0.08], "dark_wood", c),
			p("cylinder", [0.0, 0.34, 0.72], [0.11, 0.68, 0.09], "dark_wood", c),
		],
	}


static func _build_fireplace(pf_id: String, _col: String, _q: String, _text: String) -> Dictionary:
	return {
		"id": pf_id, "name": "Brick Fireplace", "footprint": 1.2, "height": 2.4,
		"parts": [
			p("box", [0.0, 0.08, 0.0], [2.2, 0.16, 1.15], "stone"),
			p("box", [-0.72, 0.72, 0.0], [0.56, 1.18, 0.85], "brick"),
			p("box", [0.72, 0.72, 0.0], [0.56, 1.18, 0.85], "brick"),
			p("box", [0.0, 0.72, 0.32], [0.92, 1.18, 0.22], "brick"),
			p("box", [0.0, 1.38, 0.0], [2.16, 0.18, 0.98], "dark_wood"),
			p("box", [0.0, 1.98, 0.12], [1.35, 1.1, 0.62], "brick"),
			p("cylinder", [-0.14, 0.28, -0.05], [0.16, 0.62, 0.16], "dark_wood", "", {"rot": [0, 25, 90]}),
			p("cone", [0.0, 0.44, -0.05], [0.42, 0.48, 0.42], "neon", "#ff7c24", {"emission_color": "#ff6a18", "emission_energy": 2.6, "is_light": true, "animate": "flicker"}),
		],
	}


static func _build_campfire(pf_id: String, _col: String, _q: String, _text: String) -> Dictionary:
	return {
		"id": pf_id, "name": "Campfire Ring", "footprint": 0.9, "height": 0.7,
		"parts": [
			p("sphere", [0.0, 0.08, -0.45], [0.24, 0.18, 0.22], "stone"),
			p("sphere", [0.40, 0.08, -0.22], [0.24, 0.18, 0.22], "stone"),
			p("sphere", [0.40, 0.08, 0.24], [0.24, 0.18, 0.22], "stone"),
			p("sphere", [0.0, 0.08, 0.46], [0.24, 0.18, 0.22], "stone"),
			p("sphere", [-0.40, 0.08, 0.24], [0.24, 0.18, 0.22], "stone"),
			p("sphere", [-0.40, 0.08, -0.22], [0.24, 0.18, 0.22], "stone"),
			p("cylinder", [0.0, 0.12, 0.0], [0.12, 0.72, 0.12], "dark_wood", "", {"rot": [0, 35, 82]}),
			p("cylinder", [0.0, 0.14, 0.0], [0.12, 0.72, 0.12], "dark_wood", "", {"rot": [0, -40, 82]}),
			p("cone", [0.0, 0.42, 0.0], [0.36, 0.62, 0.36], "neon", "#ff8c28", {"emission_color": "#ff7018", "emission_energy": 2.8, "is_light": true, "animate": "flicker"}),
		],
	}


static func _build_arcade_cab(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#1d1a34"
	return {
		"id": pf_id, "name": "Arcade Cabinet", "footprint": 0.65, "height": 1.88,
		"parts": [
			p("box", [0.0, 0.86, 0.06], [0.76, 1.72, 0.68], "dark_wood", c),
			p("wedge", [0.0, 0.94, -0.36], [0.74, 0.18, 0.28], "metal", "#252438"),
			p("art_canvas", [0.0, 1.28, -0.31], [0.58, 0.48, 0.03], "circuit", "#3cf2ff", {"rot": [12, 0, 0], "art": "circuit_screen", "pattern_color": "#ff48b0", "emission_energy": 2.2, "is_light": true}),
			p("sign_text", [0.0, 1.66, -0.30], [0.68, 0.22, 0.04], "neon", "#ff5ec8", {"text": "INSERT COIN", "emission_color": "#ff48b0", "emission_energy": 2.4}),
		],
	}


static func _build_tv(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#5c3d26"
	return {
		"id": pf_id, "name": "Vintage CRT Television", "footprint": 0.6, "height": 1.25,
		"parts": [
			p("box", [0.0, 0.35, 0.0], [0.85, 0.70, 0.55], "dark_wood"),
			p("box", [0.0, 0.98, 0.0], [0.76, 0.56, 0.48], "wood", c),
			p("art_canvas", [-0.06, 0.98, -0.25], [0.52, 0.40, 0.03], "metal", "#3cd0ff", {"art": "circuit_screen", "pattern_color": "#e8f8ff", "emission_energy": 1.9, "is_light": true}),
			p("cylinder", [0.28, 1.06, -0.25], [0.07, 0.04, 0.07], "chrome", "", {"rot": [90, 0, 0]}),
			p("cylinder", [-0.14, 1.46, 0.0], [0.02, 0.46, 0.02], "chrome", "", {"rot": [0, 0, 28]}),
			p("cylinder", [0.14, 1.46, 0.0], [0.02, 0.46, 0.02], "chrome", "", {"rot": [0, 0, -28]}),
		],
	}


static func _build_hoop(pf_id: String, _col: String, _q: String, _text: String) -> Dictionary:
	return {
		"id": pf_id, "name": "Basketball Hoop", "footprint": 0.9, "height": 3.45,
		"parts": [
			p("cylinder", [0.0, 1.65, 0.4], [0.16, 3.3, 0.16], "metal"),
			p("box", [0.0, 3.05, 0.05], [0.14, 0.14, 0.75], "metal"),
			p("box", [0.0, 3.10, -0.35], [1.65, 1.05, 0.06], "painted_wood", "#eceee8"),
			p("ring", [0.0, 2.75, -0.62], [0.52, 0.52, 0.05], "painted_wood", "#e05020", {"rot": [90, 0, 0]}),
			p("slats", [0.0, 2.52, -0.62], [0.42, 0.42, 0.42], "paper", "#f0eee8"),
		],
	}


static func _build_bike(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#a82424"
	return {
		"id": pf_id, "name": "Motorbike", "footprint": 1.15, "height": 1.15,
		"parts": [
			p("ring", [0.0, 0.36, -0.74], [0.72, 0.72, 0.14], "asphalt", "#18181c", {"rot": [0, 90, 0]}),
			p("ring", [0.0, 0.36, 0.74], [0.72, 0.72, 0.14], "asphalt", "#18181c", {"rot": [0, 90, 0]}),
			p("box", [0.0, 0.62, 0.02], [0.34, 0.36, 1.15], "metal", "#222428"),
			p("capsule", [0.0, 0.86, -0.18], [0.34, 0.68, 0.34], "painted_wood", c, {"rot": [78, 0, 0]}),
			p("cylinder", [0.0, 0.74, -0.56], [0.07, 0.85, 0.07], "chrome", "", {"rot": [26, 0, 0]}),
			p("cylinder", [0.0, 1.06, -0.44], [0.04, 0.74, 0.04], "chrome", "", {"rot": [0, 0, 90]}),
			p("sphere", [0.0, 0.90, -0.66], [0.22, 0.22, 0.16], "neon", "#ffe8ac", {"emission_color": "#ffd884", "emission_energy": 2.0, "is_light": true}),
		],
	}


static func _build_crystals(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var glow := col if col != "" else "#58d8ff"
	return {
		"id": pf_id, "name": "Crystal Spire Cluster", "footprint": 0.9, "height": 2.1,
		"parts": [
			p("prism", [0.0, 1.05, 0.0], [0.58, 2.1, 0.58], "neon", glow, {"emission_color": glow, "emission_energy": 1.8, "is_light": true}),
			p("prism", [-0.36, 0.68, -0.22], [0.42, 1.36, 0.42], "neon", glow, {"rot": [12, 24, 18], "emission_color": glow, "emission_energy": 1.3}),
			p("prism", [0.34, 0.58, 0.26], [0.38, 1.18, 0.38], "neon", glow, {"rot": [-15, -30, -16], "emission_color": glow, "emission_energy": 1.3}),
		],
	}


static func _build_lab_console(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#2e4052"
	return {
		"id": pf_id, "name": "Control Console", "footprint": 1.1, "height": 1.85,
		"parts": [
			p("box", [0.0, 0.46, 0.0], [1.6, 0.92, 0.85], "metal", c),
			p("box", [0.0, 0.95, -0.10], [1.64, 0.08, 0.92], "concrete"),
			p("box", [-0.35, 1.35, 0.16], [0.85, 0.72, 0.42], "metal", "#1c222a"),
			p("art_canvas", [-0.35, 1.38, -0.06], [0.72, 0.52, 0.03], "circuit", "#38f2b8", {"art": "circuit_screen", "pattern_color": "#ff9e44", "emission_energy": 2.0, "is_light": true}),
			p("cylinder", [0.48, 1.14, -0.12], [0.16, 0.30, 0.16], "glass_dark", "#6ce4ff", {"emission_color": "#4ad0ff", "emission_energy": 1.2}),
		],
	}


static func _build_telescope(pf_id: String, _col: String, _q: String, _text: String) -> Dictionary:
	return {
		"id": pf_id, "name": "Brass Observatory Telescope", "footprint": 0.95, "height": 2.15,
		"parts": [
			p("cylinder", [-0.38, 0.65, -0.25], [0.08, 1.35, 0.06], "dark_wood", "", {"rot": [18, 0, -16]}),
			p("cylinder", [0.38, 0.65, -0.25], [0.08, 1.35, 0.06], "dark_wood", "", {"rot": [18, 0, 16]}),
			p("cylinder", [0.0, 0.65, 0.42], [0.08, 1.35, 0.06], "dark_wood", "", {"rot": [-22, 0, 0]}),
			p("cylinder", [0.0, 1.48, 0.0], [0.22, 1.75, 0.26], "brass", "", {"rot": [56, 0, 0]}),
			p("cylinder", [0.0, 1.98, -0.58], [0.30, 0.22, 0.30], "brass", "", {"rot": [56, 0, 0]}),
		],
	}


static func _build_windmill(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#d8d0c0"
	return {
		"id": pf_id, "name": "Turning Windmill", "footprint": 2.2, "height": 6.4,
		"parts": [
			p("cylinder", [0.0, 2.4, 0.0], [2.6, 4.8, 1.4], "stone", c),
			p("cone", [0.0, 5.4, 0.0], [1.75, 1.35, 0.0], "dark_wood"),
			p("slats", [0.0, 4.6, -1.05], [3.8, 0.55, 0.06], "paper", "#f0e8d8", {"animate": "spin"}),
			p("slats", [0.0, 4.6, -1.05], [0.55, 3.8, 0.06], "paper", "#f0e8d8", {"animate": "spin"}),
		],
	}


static func _build_bunk(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#d8dee6"
	return {
		"id": pf_id, "name": "Iron Frame Bed", "footprint": 1.15, "height": 1.05,
		"parts": [
			p("box", [0.0, 0.32, 0.0], [1.05, 0.08, 2.05], "metal"),
			p("slats", [0.0, 0.56, 0.98], [1.02, 0.72, 0.06], "metal"),
			p("slats", [0.0, 0.44, -0.98], [1.02, 0.48, 0.06], "metal"),
			p("box", [0.0, 0.45, 0.0], [0.96, 0.20, 1.92], "fabric", c),
			p("box", [0.0, 0.60, 0.68], [0.68, 0.12, 0.36], "paper", "#eef2f4"),
		],
	}


static func _build_fluorescent(pf_id: String, col: String, _q: String, _text: String) -> Dictionary:
	var g := col if col != "" else "#d8f2ff"
	return {
		"id": pf_id, "name": "Fluorescent Tube Light", "footprint": 0.45, "height": 0.18,
		"parts": [
			p("box", [0.0, 0.04, 0.0], [0.30, 0.08, 1.8], "metal", "#40464e"),
			p("cylinder", [-0.07, -0.02, 0.0], [0.05, 1.72, 0.05], "neon", g, {"rot": [90, 0, 0], "emission_color": g, "emission_energy": 2.4, "is_light": true, "animate": "flicker"}),
			p("cylinder", [0.07, -0.02, 0.0], [0.05, 1.72, 0.05], "neon", g, {"rot": [90, 0, 0], "emission_color": g, "emission_energy": 2.4}),
		],
	}


static func _build_custom_sign(pf_id: String, col: String, q: String, _text: String) -> Dictionary:
	var c := col if col != "" else "#ff689c"
	var label := q if q != "" else "VACANCY — OPEN"
	return {
		"id": pf_id, "name": "Illuminated Sign", "footprint": 0.65, "height": 0.75,
		"parts": [
			p("sign_text", [0.0, 0.0, 0.0], [2.4, 0.70, 0.08], "metal", c, {"text": label, "emission_color": c, "emission_energy": 2.3, "is_light": true}),
		],
	}


static func _build_poster(pf_id: String, col: String, q: String, text: String) -> Dictionary:
	var c := col if col != "" else "#2b4264"
	var art_kind := "text_poster"
	if text.contains("botanical") or text.contains("flower") or text.contains("plant"):
		art_kind = "botanical"
	elif text.contains("city") or text.contains("skyline") or text.contains("tokyo") or text.contains("street"):
		art_kind = "cityscape"
	elif text.contains("star") or text.contains("moon") or text.contains("space") or text.contains("cosmo"):
		art_kind = "constellation"
	elif text.contains("portrait") or text.contains("face"):
		art_kind = "portrait_silhouette"
	return {
		"id": pf_id, "name": "Framed Artwork", "footprint": 0.55, "height": 1.1,
		"parts": [
			p("art_canvas", [0.0, 0.0, 0.0], [1.05, 1.35, 0.06], "dark_wood", c, {"art": art_kind, "pattern_color": "#e8c882", "text": q}),
		],
	}
