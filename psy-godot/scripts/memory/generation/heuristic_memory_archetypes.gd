class_name HeuristicMemoryArchetypes
extends RefCounted
## Rich multi-zone compositional v2 scene blueprints for common imagined places,
## used offline by HeuristicMemoryGenerator (when no LLM proxy is available) and
## as structural reference examples of schema v2 capabilities.


static func match_archetype(text: String, tod_override: String, weather_override: String, mood_override: String) -> Dictionary:
	var street_or_out := _any(text, ["street", "alley", "ramen", "mountain", "snow", "cherry", "blossom", "desert", "beach", "ocean", "sunken", "forest", "rooftop"])
	if _any(text, ["diner", "cafe", "coffee", "restaurant", "bistro"]) and not _any(text, ["alley", "ramen", "street", "mountain"]):
		return _diner(tod_override, weather_override, mood_override)
	if _any(text, ["subway", "metro", "underground platform", "tube station"]) and not _any(text, ["mountain", "snow", "cherry", "blossom"]):
		return _subway(tod_override, weather_override, mood_override)
	if _any(text, ["greenhouse", "conservatory", "botanical", "solarium"]):
		return _greenhouse(tod_override, weather_override, mood_override)
	if _any(text, ["kitchen", "pantry"]) and not _any(text, ["grand", "cathedral", "hall"]):
		return _kitchen(tod_override, weather_override, mood_override)
	if _any(text, ["arcade", "bowling"]) and not street_or_out:
		return _arcade(tod_override, weather_override, mood_override)
	if _any(text, ["observatory", "planetarium"]) and not street_or_out:
		return _observatory(tod_override, weather_override, mood_override)
	return {}


static func _any(text: String, words: Array) -> bool:
	for w: String in words:
		if text.contains(" " + w + " ") or text.contains(" " + w):
			return true
	return false


static func _part(shape: String, pos: Array, size: Array, mat: String, col: String = "",
		extras: Dictionary = {}) -> Dictionary:
	var p := {"shape": shape, "pos": pos, "size": size, "material": mat}
	if col != "":
		p["color"] = col
	for k in extras:
		p[k] = extras[k]
	return p


static func school(tod: String, weather: String, mood: String) -> Dictionary:
	var objects: Array = [
		{"kind": "custom", "prefab": "chalkboard", "name": "Chalkboard", "zone": "classroom",
			"anchor": "wall", "wall": "north", "y_offset": 1.65},
		{"kind": "asset", "asset": "fluorescent_lamp", "zone": "classroom", "anchor": "ceiling", "count": 3},
		{"kind": "asset", "asset": "fluorescent_lamp", "zone": "school_hall", "anchor": "ceiling", "count": 2},
		{"kind": "asset", "asset": "study_desk", "name": "Teacher's desk", "zone": "classroom",
			"placement": "explicit", "position": [-3.1, 0, -3.9]},
	]
	# Keep a central aisle from the painting to the front of the class.
	for z: float in [-1.7, 0.7, 3.1]:
		for x: float in [-3.3, -1.5, 1.5, 3.3]:
			objects.append({"kind": "asset", "asset": "study_desk", "name": "Student desk", "zone": "classroom",
				"placement": "explicit", "position": [x, 0, z], "scale": 0.82})
			objects.append({"kind": "asset", "asset": "chair_simple", "zone": "classroom",
				"placement": "explicit", "position": [x, 0, z + 0.9]})
	return {
		"layout": {"kind": "room", "zones": [
			{"id": "classroom", "name": "Classroom", "center": [0, 0, 0], "size": [11, 3.8, 12],
				"floor_material": "tile", "wall_material": "plaster", "wall_color": "#c7cbb4",
				"windows_per_wall": 2, "portals": [
					{"to_zone": "school_hall", "wall": "east", "offset": -4.1, "width": 1.7, "height": 2.5}]},
			{"id": "school_hall", "name": "School corridor", "center": [7.1, 0, 0], "size": [3.2, 3.8, 12],
				"floor_material": "tile", "wall_material": "plaster", "windows_per_wall": 0},
		]},
		"architecture": {"style": "modern"},
		"lighting": {"time_of_day": tod if tod != "" else "day", "ambient_energy": 0.7},
		"weather": {"kind": weather if weather != "" else "none"},
		"mood": mood if mood != "" else "nostalgic",
		"prefabs": [{"id": "chalkboard", "footprint": 2.1, "height": 1.4, "parts": [
			_part("box", [0, 0, 0.03], [4.2, 1.4, 0.08], "dark_wood"),
			_part("box", [0, 0, 0.08], [4.05, 1.25, 0.04], "plaster", "#203e32"),
			_part("box", [0, -0.68, 0.13], [4.2, 0.06, 0.15], "oak"),
			_part("sign_text", [-0.65, 0.21, 0.12], [2.2, 0.2, 0.03], "plaster", "#c4ccba", {"text": "Date:"}),
		]}],
		"objects": objects,
	}


static func _diner(tod: String, weather: String, mood: String) -> Dictionary:
	return {
		"layout": {
			"kind": "room",
			"zones": [
				{
					"id": "dining_floor", "name": "Late-Night Diner",
					"center": [0.0, 0.0, 0.0], "size": [11.0, 3.6, 12.0],
					"floor_material": "tile_checkered", "wall_material": "plaster", "ceiling_material": "plaster",
					"roof_kind": "flat", "windows_per_wall": 2,
					"portals": [{"to_zone": "kitchen_pass", "wall": "north", "offset": 2.4, "width": 2.2, "height": 2.5, "style": "arch"}],
				},
				{
					"id": "kitchen_pass", "name": "Back Kitchen",
					"center": [2.4, 0.0, -9.0], "size": [6.5, 3.4, 6.0],
					"floor_material": "tile", "wall_material": "tile", "ceiling_material": "plaster",
					"roof_kind": "flat", "windows_per_wall": 0,
					"portals": [],
				},
			],
		},
		"prefabs": [
			{
				"id": "diner_neon", "name": "Neon Diner Sign", "footprint": 0.6, "height": 0.6,
				"parts": [
					_part("sign_text", [0, 0, 0], [2.4, 0.65, 0.08], "metal", "#ff6ea8", {
						"text": "NIGHT OWL CAFE — OPEN 24H", "emission_color": "#ff5c9e", "emission_energy": 2.4, "is_light": true,
					}),
				],
			},
			{
				"id": "jukebox", "name": "Wurlitzer Jukebox", "footprint": 0.55, "height": 1.45,
				"parts": [
					_part("box", [0, 0.55, 0], [0.85, 1.1, 0.55], "dark_wood"),
					_part("cylinder", [0, 1.1, 0], [0.85, 0.55, 0.85], "neon", "#55d8ff", {"rot": [90, 0, 0], "emission_color": "#44ccff", "emission_energy": 1.6, "is_light": true}),
					_part("art_canvas", [0, 0.72, -0.29], [0.55, 0.45, 0.03], "brass", "#ff7744", {"rot": [0, 0, 0], "art": "radial", "emission_energy": 1.2}),
				],
			},
		],
		"lighting": {
			"time_of_day": tod if tod != "" else "night",
			"ambient_energy": 0.42,
			"lights": [
				{"kind": "lamp", "position": [0.0, 2.8, -1.5], "color": "#ffcf8c", "energy": 2.2, "range": 10.0, "flicker": 0.05},
				{"kind": "glow", "position": [-3.0, 2.2, -5.0], "color": "#ff6ea8", "energy": 1.8, "range": 9.0, "flicker": 0.15},
			],
		},
		"weather": {"kind": weather if weather != "" else "rain", "intensity": 0.65, "through_roof": false},
		"mood": mood if mood != "" else "nostalgic",
		"atmosphere": {"fog_density": 0.014, "sound": "rain"},
		"objects": [
			{"kind": "asset", "asset": "kitchen_counter", "id": "main_bar", "zone": "dining_floor", "name": "diner counter", "placement": "explicit", "position": [-1.2, 0, -1.8], "interaction": {"type": "inspect", "message": "Heat lamps buzz softly above the scarred laminate counter."}},
			{"kind": "asset", "asset": "stool_wooden", "id": "stools", "zone": "dining_floor", "count": 4, "anchor": "around_object", "target_id": "main_bar", "name": "counter stool"},
			{"kind": "asset", "asset": "coffee_maker", "zone": "dining_floor", "anchor": "on_object", "target_id": "main_bar"},
			{"kind": "asset", "asset": "cash_register", "zone": "dining_floor", "anchor": "on_object", "target_id": "main_bar"},
			{"kind": "asset", "asset": "pie", "zone": "dining_floor", "anchor": "on_object", "target_id": "main_bar"},
			{"kind": "asset", "asset": "coffee_mug", "zone": "dining_floor", "count": 2, "anchor": "on_object", "target_id": "main_bar", "name": "unfinished coffee", "memory_core": true, "interaction": {"type": "inspect", "message": "Black coffee, still hot. The spoon leans toward the side someone left first."}},
			{"kind": "asset", "asset": "dining_table", "id": "booth_table", "zone": "dining_floor", "count": 2, "placement": "along_walls", "wall": "west"},
			{"kind": "asset", "asset": "sofa", "zone": "dining_floor", "count": 2, "anchor": "around_object", "target_id": "booth_table", "name": "vinyl booth", "color": "#8c1d2e"},
			{"kind": "asset", "asset": "coffee_cup", "zone": "dining_floor", "anchor": "on_object", "target_id": "booth_table", "count": 2},
			{"kind": "custom", "prefab": "diner_neon", "zone": "dining_floor", "anchor": "wall", "wall": "north", "y_offset": 2.6, "name": "neon menu sign", "interaction": {"type": "toggle_light"}},
			{"kind": "custom", "prefab": "jukebox", "zone": "dining_floor", "anchor": "wall", "wall": "west", "y_offset": 0.0, "name": "glowing jukebox", "interaction": {"type": "sound", "sound": "drone", "message": "Record B-14 turns slowly behind curved glass, clicking in a language older than words."}},
			{"kind": "asset", "asset": "fluorescent_lamp", "zone": "dining_floor", "anchor": "ceiling"},
			{"kind": "asset", "asset": "wall_clock", "zone": "dining_floor", "anchor": "wall", "wall": "east"},
			{"kind": "asset", "asset": "exit_sign", "zone": "dining_floor", "anchor": "wall", "wall": "south"},
			{"kind": "asset", "asset": "fridge", "zone": "kitchen_pass", "placement": "corner"},
			{"kind": "asset", "asset": "kitchen_stove", "zone": "kitchen_pass", "placement": "along_walls", "wall": "north"},
			{"kind": "asset", "asset": "kitchen_sink", "zone": "kitchen_pass", "placement": "along_walls", "wall": "east"},
		],
	}


static func _subway(tod: String, weather: String, mood: String) -> Dictionary:
	return {
		"layout": {
			"kind": "corridor",
			"zones": [
				{
					"id": "ticket_hall", "name": "Ticket Concourse",
					"center": [0.0, 0.0, 6.0], "size": [10.0, 3.8, 8.0],
					"floor_material": "terrazzo", "wall_material": "tile", "ceiling_material": "concrete",
					"roof_kind": "flat", "windows_per_wall": 0,
					"portals": [{"to_zone": "platform", "wall": "north", "offset": 0.0, "width": 3.4, "height": 2.9, "style": "arch"}],
				},
				{
					"id": "platform", "name": "Underground Platform",
					"center": [0.0, 0.0, -7.0], "size": [11.0, 4.2, 18.0],
					"floor_material": "concrete", "wall_material": "tile", "ceiling_material": "concrete",
					"roof_kind": "vaulted", "windows_per_wall": 0,
					"portals": [],
				},
			],
		},
		"prefabs": [
			{
				"id": "turnstile", "name": "Ticket Gate", "footprint": 0.55, "height": 1.0,
				"parts": [
					_part("box", [0, 0.5, 0], [0.22, 1.0, 1.1], "chrome"),
					_part("cylinder", [0.22, 0.72, 0], [0.05, 0.45, 0.05], "brass", "", {"rot": [0, 0, 75]}),
					_part("box", [0, 1.02, -0.45], [0.16, 0.04, 0.16], "neon", "#38d890", {"emission_color": "#38d890", "emission_energy": 1.8}),
				],
			},
		],
		"lighting": {
			"time_of_day": tod if tod != "" else "night",
			"ambient_energy": 0.36,
			"lights": [
				{"kind": "lamp", "position": [0.0, 3.2, 6.0], "color": "#d6ecff", "energy": 2.0, "range": 11.0, "flicker": 0.08},
				{"kind": "lamp", "position": [0.0, 3.6, -7.0], "color": "#b8dfff", "energy": 2.2, "range": 14.0, "flicker": 0.22},
			],
		},
		"weather": {"kind": weather if weather != "" else "dust", "intensity": 0.45, "through_roof": false},
		"mood": mood if mood != "" else "melancholy",
		"atmosphere": {"fog_density": 0.018, "sound": "drone"},
		"objects": [
			{"kind": "custom", "prefab": "turnstile", "zone": "ticket_hall", "count": 3, "placement": "rows", "name": "ticket turnstile"},
			{"kind": "asset", "asset": "vending_machine", "zone": "ticket_hall", "placement": "along_walls", "wall": "west", "name": "glowing vending machine", "interaction": {"type": "toggle_light"}},
			{"kind": "asset", "asset": "exit_sign", "zone": "ticket_hall", "anchor": "wall", "wall": "east"},
			{"kind": "asset", "asset": "fluorescent_lamp", "zone": "ticket_hall", "anchor": "ceiling"},
			{"kind": "sign_board", "zone": "platform", "anchor": "wall", "wall": "west", "y_offset": 2.4, "name": "PLATFORM 2 — LATE SERVICE", "color": "#82d4ff"},
			{"kind": "asset", "asset": "station_clock", "zone": "platform", "anchor": "wall", "wall": "north"},
			{"kind": "asset", "asset": "fluorescent_lamp", "zone": "platform", "anchor": "ceiling"},
			{"kind": "asset", "asset": "subway_car", "zone": "platform", "placement": "explicit", "position": [3.2, 0, -2.5], "name": "stopped subway car", "interaction": {"type": "inspect", "message": "Empty stainless steel doors reflect the flickering overhead tube."}},
			{"kind": "asset", "asset": "park_bench", "id": "platform_bench", "zone": "platform", "placement": "explicit", "position": [-2.4, 0, -2.5], "name": "wooden platform bench"},
			{"kind": "asset", "asset": "cassette_tape", "zone": "platform", "anchor": "on_object", "target_id": "platform_bench", "name": "forgotten cassette", "memory_core": true, "interaction": {"type": "sound", "sound": "tick", "readable_text": "Return ticket stamped for tomorrow morning."}},
		],
	}


static func _greenhouse(tod: String, weather: String, mood: String) -> Dictionary:
	return {
		"layout": {
			"kind": "courtyard",
			"zones": [
				{
					"id": "sun_atrium", "name": "Glass Conservatory",
					"center": [0.0, 0.0, 0.0], "size": [14.0, 5.2, 16.0],
					"floor_material": "stone", "wall_material": "brick", "ceiling_material": "metal",
					"roof_kind": "skylight", "windows_per_wall": 3, "grass_density": 0.45,
					"water_patch": [-3.6, -4.5, 3.2, 3.2],
					"portals": [{"to_zone": "garden_terrace", "wall": "north", "offset": 0.0, "width": 3.0, "height": 3.0, "style": "arch"}],
				},
				{
					"id": "garden_terrace", "name": "Open Stone Terrace",
					"center": [0.0, 0.0, -13.0], "size": [12.0, 2.4, 10.0], "open_sky": true,
					"floor_material": "moss", "wall_material": "stone", "ceiling_material": "stone",
					"roof_kind": "open", "windows_per_wall": 0, "grass_density": 0.7,
					"portals": [],
				},
			],
		},
		"prefabs": [
			{
				"id": "brass_watering_can", "name": "Hammered Brass Watering Can", "footprint": 0.22, "height": 0.32,
				"parts": [
					_part("cylinder", [0, 0.14, 0], [0.24, 0.28, 0.22], "brass"),
					_part("tube", [0.16, 0.2, 0], [0.04, 0.28, 0.04], "brass", "", {"rot": [0, 0, -52]}),
				],
			},
		],
		"lighting": {"time_of_day": tod if tod != "" else "dawn", "ambient_energy": 0.55},
		"weather": {"kind": weather if weather != "" else "drizzle", "intensity": 0.5, "through_roof": true},
		"mood": mood if mood != "" else "serene",
		"atmosphere": {"fog_density": 0.015, "sound": "rain"},
		"objects": [
			{"kind": "fountain", "zone": "sun_atrium", "placement": "center", "id": "center_fountain"},
			{"kind": "asset", "asset": "potted_plant", "zone": "sun_atrium", "count": 6, "placement": "along_walls"},
			{"kind": "asset", "asset": "potted_cactus", "zone": "sun_atrium", "count": 2, "anchor": "on_object", "target_id": "workbench"},
			{"kind": "asset", "asset": "work_table", "id": "workbench", "zone": "sun_atrium", "placement": "explicit", "position": [3.6, 0, -1.5]},
			{"kind": "asset", "asset": "chair_wooden", "zone": "sun_atrium", "anchor": "around_object", "target_id": "workbench"},
			{"kind": "asset", "asset": "oil_lantern", "zone": "sun_atrium", "anchor": "on_object", "target_id": "workbench"},
			{"kind": "custom", "prefab": "brass_watering_can", "zone": "sun_atrium", "anchor": "on_object", "target_id": "workbench", "name": "brass watering can", "memory_core": true, "interaction": {"type": "inspect", "message": "Warm water drips slowly from the spout, though nobody has lifted it today."}},
			{"kind": "asset", "asset": "park_bench", "zone": "garden_terrace", "count": 2, "placement": "along_walls"},
			{"kind": "asset", "asset": "oak_tree", "zone": "garden_terrace", "count": 3, "placement": "scatter", "behaviors": ["sway"]},
		],
	}


static func _kitchen(tod: String, weather: String, mood: String) -> Dictionary:
	return {
		"layout": {
			"kind": "room",
			"zones": [
				{
					"id": "kitchen_main", "name": "Warm Family Kitchen",
					"center": [0.0, 0.0, 0.0], "size": [9.0, 3.4, 10.0],
					"floor_material": "tile_checkered", "wall_material": "plaster", "ceiling_material": "plaster",
					"roof_kind": "flat", "windows_per_wall": 2,
					"portals": [{"to_zone": "pantry_nook", "wall": "west", "offset": -1.0, "width": 1.6, "height": 2.4, "style": "doorway"}],
				},
				{
					"id": "pantry_nook", "name": "Sunlit Pantry",
					"center": [-6.5, 0.0, -1.0], "size": [4.0, 3.4, 4.5],
					"floor_material": "wood", "wall_material": "wood", "ceiling_material": "plaster",
					"roof_kind": "flat", "windows_per_wall": 1, "portals": [],
				},
			],
		},
		"lighting": {
			"time_of_day": tod if tod != "" else "dawn",
			"ambient_energy": 0.55,
			"lights": [{"kind": "lamp", "position": [0, 2.9, 0], "color": "#ffd9a2", "energy": 2.4, "range": 10.0}],
		},
		"weather": {"kind": weather if weather != "" else "none", "intensity": 0.4},
		"mood": mood if mood != "" else "nostalgic",
		"atmosphere": {"fog_density": 0.01, "sound": "tick"},
		"objects": [
			{"kind": "asset", "asset": "dining_table", "id": "kitchen_table", "zone": "kitchen_main", "placement": "center"},
			{"kind": "asset", "asset": "chair_dining", "zone": "kitchen_main", "count": 4, "anchor": "around_object", "target_id": "kitchen_table"},
			{"kind": "asset", "asset": "pie", "zone": "kitchen_main", "anchor": "on_object", "target_id": "kitchen_table"},
			{"kind": "asset", "asset": "coffee_mug", "zone": "kitchen_main", "count": 2, "anchor": "on_object", "target_id": "kitchen_table"},
			{"kind": "asset", "asset": "plate", "zone": "kitchen_main", "count": 2, "anchor": "on_object", "target_id": "kitchen_table"},
			{"kind": "asset", "asset": "kitchen_stove", "zone": "kitchen_main", "anchor": "wall", "wall": "north", "y_offset": 0.0, "name": "whistling kettle", "memory_core": true, "interaction": {"type": "sound", "sound": "wind", "message": "The kettle hums softly, though the burner underneath is dark."}},
			{"kind": "asset", "asset": "fridge", "zone": "kitchen_main", "anchor": "wall", "wall": "east", "y_offset": 0.0, "name": "humming refrigerator", "interaction": {"type": "inspect", "message": "Warm condensation clouds the enamel door handle."}},
			{"kind": "asset", "asset": "kitchen_sink", "zone": "kitchen_main", "placement": "along_walls", "wall": "south"},
			{"kind": "asset", "asset": "kitchen_counter", "id": "kitchen_prep", "zone": "kitchen_main", "placement": "explicit", "position": [2.2, 0, -3.8]},
			{"kind": "asset", "asset": "coffee_maker", "zone": "kitchen_main", "anchor": "on_object", "target_id": "kitchen_prep"},
			{"kind": "asset", "asset": "pendant_lamp", "zone": "kitchen_main", "anchor": "ceiling"},
			{"kind": "asset", "asset": "wall_clock", "zone": "kitchen_main", "anchor": "wall", "wall": "west"},
			{"kind": "asset", "asset": "open_bookcase", "id": "pantry_shelf", "zone": "pantry_nook", "placement": "along_walls", "count": 2},
			{"kind": "asset", "asset": "canned_food", "zone": "pantry_nook", "count": 3, "anchor": "on_object", "target_id": "pantry_shelf"},
		],
	}


static func _arcade(tod: String, weather: String, mood: String) -> Dictionary:
	return {
		"layout": {
			"kind": "hall",
			"zones": [
				{
					"id": "neon_hall", "name": "Neon Arcade Hall",
					"center": [0.0, 0.0, 0.0], "size": [12.0, 4.0, 14.0],
					"floor_material": "carpet", "wall_material": "concrete", "ceiling_material": "concrete",
					"roof_kind": "flat", "windows_per_wall": 0,
					"portals": [],
				},
			],
		},
		"lighting": {
			"time_of_day": tod if tod != "" else "night",
			"ambient_energy": 0.34,
			"lights": [
				{"kind": "glow", "position": [-3.0, 2.5, -2.0], "color": "#ff48b0", "energy": 2.4, "range": 12.0, "flicker": 0.08},
				{"kind": "glow", "position": [3.0, 2.5, -4.0], "color": "#38ecff", "energy": 2.4, "range": 12.0, "flicker": 0.06},
			],
		},
		"weather": {"kind": weather if weather != "" else "none", "intensity": 0.2},
		"mood": mood if mood != "" else "feverish",
		"atmosphere": {"fog_density": 0.02, "sound": "drone"},
		"objects": [
			{"kind": "asset", "asset": "arcade_cabinet", "zone": "neon_hall", "count": 4, "placement": "rows", "name": "arcade cabinet", "interaction": {"type": "toggle_light"}},
			{"kind": "asset", "asset": "pinball_machine", "zone": "neon_hall", "count": 2, "placement": "along_walls", "wall": "west"},
			{"kind": "asset", "asset": "claw_machine", "zone": "neon_hall", "placement": "corner"},
			{"kind": "asset", "asset": "air_hockey", "zone": "neon_hall", "placement": "explicit", "position": [2.8, 0, -1.5]},
			{"kind": "asset", "asset": "vending_machine", "zone": "neon_hall", "placement": "along_walls", "wall": "east"},
			{"kind": "asset", "asset": "kitchen_counter", "id": "prize_counter", "zone": "neon_hall", "placement": "explicit", "position": [3.5, 0, -4.8], "name": "prize counter"},
			{"kind": "asset", "asset": "handheld_console", "zone": "neon_hall", "anchor": "on_object", "target_id": "prize_counter"},
			{"kind": "asset", "asset": "soda_can", "zone": "neon_hall", "count": 2, "anchor": "on_object", "target_id": "prize_counter"},
			{"kind": "asset", "asset": "ceiling_lamp_panel", "zone": "neon_hall", "anchor": "ceiling"},
			{"kind": "asset", "asset": "exit_sign", "zone": "neon_hall", "anchor": "wall", "wall": "south"},
			{"kind": "display_case", "zone": "neon_hall", "placement": "explicit", "position": [-3.4, 0, -4.6], "name": "golden token trophy", "memory_core": true, "interaction": {"type": "inspect", "message": "Your initials flash at the top of the high-score table, repeating every three seconds."}},
		],
	}


static func _observatory(tod: String, weather: String, mood: String) -> Dictionary:
	return {
		"layout": {
			"kind": "room",
			"zones": [
				{
					"id": "dome_chamber", "name": "Brass Observatory Dome",
					"center": [0.0, 0.0, 0.0], "size": [14.0, 6.2, 14.0],
					"floor_material": "marble", "wall_material": "stone", "ceiling_material": "metal",
					"roof_kind": "skylight", "windows_per_wall": 2, "portals": [],
				},
			],
		},
		"prefabs": [
			{
				"id": "great_telescope", "name": "Great Brass Refractor", "footprint": 1.6, "height": 3.4,
				"parts": [
					_part("cylinder", [0, 0.8, 0], [0.85, 1.6, 0.65], "stone"),
					_part("tube", [0, 2.4, -0.4], [0.38, 3.6, 0.38], "brass", "", {"rot": [48, 0, 0]}),
					_part("cylinder", [0, 3.55, -1.65], [0.46, 0.25, 0.46], "glass_dark", "#88ccff", {"rot": [48, 0, 0], "emission_color": "#5ca8ff", "emission_energy": 0.9, "animate": "spin"}),
				],
			},
			{
				"id": "star_chart", "name": "Framed Star Chart", "footprint": 0.6, "height": 1.2,
				"parts": [
					_part("art_canvas", [0, 0, 0], [1.4, 1.0, 0.05], "brass", "#0b1a36", {"art": "constellation", "pattern_color": "#ffd97d", "emission_energy": 0.9}),
				],
			},
		],
		"lighting": {"time_of_day": tod if tod != "" else "night", "ambient_energy": 0.35},
		"weather": {"kind": weather if weather != "" else "dust", "intensity": 0.45, "through_roof": false},
		"mood": mood if mood != "" else "calm",
		"atmosphere": {"fog_density": 0.01, "sound": "tick"},
		"objects": [
			{"kind": "custom", "prefab": "great_telescope", "zone": "dome_chamber", "placement": "center", "name": "brass telescope", "memory_core": true, "interaction": {"type": "inspect", "message": "Through the lens, the stars do not form constellations; they spell the outline of a window."}},
			{"kind": "custom", "prefab": "star_chart", "zone": "dome_chamber", "anchor": "wall", "wall": "west", "y_offset": 1.8, "name": "celestial map"},
			{"kind": "asset", "asset": "bookshelf_tall", "zone": "dome_chamber", "placement": "along_walls", "wall": "north", "count": 3},
			{"kind": "asset", "asset": "study_desk", "id": "astronomer_desk", "zone": "dome_chamber", "placement": "explicit", "position": [3.5, 0, 2.0]},
			{"kind": "asset", "asset": "chair_wooden", "zone": "dome_chamber", "anchor": "around_object", "target_id": "astronomer_desk"},
			{"kind": "asset", "asset": "open_book", "zone": "dome_chamber", "anchor": "on_object", "target_id": "astronomer_desk"},
			{"kind": "asset", "asset": "candle_cluster", "zone": "dome_chamber", "anchor": "on_object", "target_id": "astronomer_desk"},
			{"kind": "asset", "asset": "pendant_lamp", "zone": "dome_chamber", "anchor": "ceiling"},
		],
	}
