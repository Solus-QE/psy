class_name MemorySchema
extends RefCounted
## The authoritative scene-specification schema for generated memories.
##
## Everything a memory can contain is declared here as data: enums, numeric
## ranges, string limits and budgets. MemorySpecValidator walks this tree to
## normalise untrusted input (hand-written JSON or LLM output), and
## to_json_schema() exports the same rules as a JSON Schema for the LLM
## (schemas/memory_scene.schema.json, regenerate with
## `godot --headless --path . --script res://tools/export_memory_schema.gd`).
##
## Safety: no field is ever interpreted as code, a script, a class name or a
## resource path. Every kind/material/sound is a whitelist lookup.

const MIN_VERSION := 1
const VERSION := 2

# --- Budgets ------------------------------------------------------------------
const MAX_JSON_BYTES := 131072
const MAX_ZONES := 8
const MAX_PREFABS := 32
const MAX_PARTS_PER_PREFAB := 32
const MAX_OBJECT_ENTRIES := 96
const MAX_TOTAL_INSTANCES := 480
const MAX_PER_ENTRY := 40
const MAX_LIGHTS := 20
const MAX_WARNINGS := 240

# --- Enumerations ---------------------------------------------------------------
const LAYOUTS := ["hall", "room", "corridor", "cave", "field", "courtyard", "shore"]
const INTERIOR_LAYOUTS := ["hall", "room", "corridor", "cave"]
const TERRAINS := ["flat", "hills", "dunes"]
const ROOFS := ["none", "flat", "vaulted", "gabled", "broken", "skylight", "open"]
const ZONE_WALLS := ["north", "south", "east", "west"]
const WALL_SIDES := ["any", "north", "south", "east", "west"]
const PORTAL_STYLES := ["doorway", "arch", "window", "open"]
const WINDOW_STYLES := ["none", "square", "arched", "slit"]
const STYLES := ["gothic", "victorian", "rustic", "industrial", "ruined", "modern", "natural"]
const MOODS := ["calm", "melancholy", "uneasy", "dread", "nostalgic", "serene", "feverish"]
const TIMES := ["dawn", "day", "dusk", "night", "void"]
const WEATHER := ["none", "rain", "drizzle", "storm", "snow", "ash", "dust", "leaves"]
const SOUNDS := ["none", "rain", "wind", "fire", "drone", "breath", "tick"]
const LIGHT_KINDS := ["candle", "lamp", "fire", "glow", "shaft"]
const PLACEMENTS := ["scatter", "explicit", "rows", "ring", "along_walls", "center", "path"]
const ANCHORS := ["floor", "wall", "ceiling", "on_object", "around_object", "hanging"]
const INTERACTIONS := ["inspect", "none", "toggle_light", "open", "sound", "pick_up"]
const BEHAVIORS := ["watch_player", "sway", "bob", "flicker", "slow_turn"]
const PATTERNS := ["", "plain", "blocks", "planks", "tiles", "organic", "water", "snow", "stained_glass", "circuit", "stripes", "terrazzo", "velvet", "checkered"]
const PART_SHAPES := ["box", "cylinder", "cone", "sphere", "capsule", "prism", "torus", "arch", "tube", "stairs", "pane", "sign_text", "art_canvas", "wedge", "ramp", "ring", "foliage", "slats"]
const PART_ARTS := ["none", "horizon", "grid", "radial", "waves", "stripes", "constellation", "portrait_silhouette", "cityscape", "botanical", "circuit_screen", "stained_rose", "text_poster"]
const PART_ANIMS := ["none", "sway", "spin", "pendulum", "flicker", "hover"]
const MATERIALS := [
	"default", "stone", "marble", "brick", "plaster", "wood", "dark_wood", "painted_wood", "metal", "rust",
	"concrete", "cobblestone", "tile", "tile_checkered", "terracotta", "ceramic", "brass", "copper", "chrome", "neon",
	"carpet", "leather", "paper", "foliage", "asphalt", "terrazzo", "circuit", "velvet", "striped_fabric",
	"grass", "dirt", "mud", "sand", "snow", "ice", "water", "moss",
	"fabric", "bone", "glass_dark", "gold",
	"victorian_wallpaper", "victorian_floor", "victorian_mahogany", "victorian_rug",
]
## Object kinds the builder can construct. "custom" renders a named entry from
## root.prefabs; expanded architectural/everyday archetypes are built in alongside
## the classic props and Milestone 1 Victorian furniture.
const OBJECT_KINDS := [
	"custom", "asset",
	"statue", "pew", "altar", "column", "broken_pillar", "candle", "candelabra", "chandelier",
	"lantern", "lamp_post", "bonfire", "tree_bare", "tree_leafy", "tree_pine", "rock", "bench",
	"table", "well", "fence", "gravestone", "crate", "barrel", "swing", "boat", "rubble",
	"fountain", "door", "mirror",
	"counter", "shelf", "sofa", "desk", "staircase", "archway", "potted_plant", "bar_stool",
	"display_case", "computer_terminal", "sign_board",
	"chair", "bed", "armchair", "bookshelf", "wardrobe", "grandfather_clock",
]
const LIGHT_OBJECT_KINDS := ["candle", "candelabra", "chandelier", "lantern", "lamp_post", "bonfire", "computer_terminal", "sign_board"]
const OPENABLE_KINDS := ["door", "crate"]
const VICTORIAN_PROP_KINDS := ["chair", "bed", "armchair", "bookshelf", "wardrobe", "grandfather_clock"]

## Loose synonyms an LLM (or a person) is likely to write. Applied after
## lower-casing and replacing spaces/hyphens with underscores.
const ALIASES := {
	"layout": {
		"cathedral": "hall", "church": "hall", "chapel": "hall", "nave": "hall", "abbey": "hall",
		"temple": "hall", "ballroom": "hall", "library": "hall", "museum": "hall",
		"bedroom": "room", "kitchen": "room", "house": "room", "apartment": "room", "attic": "room",
		"hallway": "corridor", "tunnel": "corridor", "passage": "corridor", "subway": "corridor",
		"cavern": "cave", "grotto": "cave", "mine": "cave",
		"forest": "field", "woods": "field", "meadow": "field", "plain": "field", "plains": "field",
		"prairie": "field", "desert": "field", "orchard": "field", "hills": "field",
		"garden": "courtyard", "cemetery": "courtyard", "graveyard": "courtyard", "plaza": "courtyard",
		"square": "courtyard", "cloister": "courtyard",
		"beach": "shore", "lake": "shore", "sea": "shore", "coast": "shore", "pier": "shore",
		"harbor": "shore", "harbour": "shore", "ocean": "shore",
	},
	"object": {
		"sculpture": "statue", "angel": "statue", "figure": "statue", "bench_pew": "pew",
		"pillar": "column", "tree": "tree_leafy", "oak": "tree_leafy", "birch": "tree_bare",
		"dead_tree": "tree_bare", "bare_tree": "tree_bare", "apple_tree": "tree_bare",
		"pine": "tree_pine", "fir": "tree_pine", "stone": "rock", "boulder": "rock",
		"grave": "gravestone", "tombstone": "gravestone", "headstone": "gravestone",
		"lamp": "lantern", "streetlight": "lamp_post", "street_lamp": "lamp_post",
		"box": "crate", "clock": "grandfather_clock", "shelf": "shelf", "bookcase": "bookshelf",
		"campfire": "bonfire", "fire": "bonfire", "debris": "rubble", "rowboat": "boat",
		"sofa": "sofa", "couch": "sofa", "desk": "desk", "candlestick": "candle",
		"island": "counter", "bar": "counter", "stool": "bar_stool", "plant": "potted_plant",
		"stairs": "staircase", "arch": "archway", "sign": "sign_board", "terminal": "computer_terminal",
		"computer": "computer_terminal", "case": "display_case",
	},
	"weather": {"raining": "rain", "thunderstorm": "storm", "snowing": "snow", "mist": "none", "fog": "none", "clear": "none"},
	"time_of_day": {"morning": "dawn", "sunrise": "dawn", "noon": "day", "afternoon": "day", "evening": "dusk",
		"sunset": "dusk", "twilight": "dusk", "midnight": "night", "dark": "night"},
	"material": {"timber": "wood", "oak": "wood", "iron": "metal", "steel": "metal", "granite": "stone",
		"cobble": "cobblestone", "earth": "dirt", "soil": "dirt", "cloth": "fabric", "linen": "fabric",
		"wallpaper": "victorian_wallpaper", "floorboards": "victorian_floor", "mahogany": "victorian_mahogany",
		"rug": "victorian_rug", "glass": "glass_dark", "checkered": "tile_checkered",
		"checkerboard": "tile_checkered", "porcelain": "ceramic", "clay": "terracotta",
		"bronze": "copper", "suede": "leather", "stainless": "chrome", "leaf": "foliage", "leaves": "foliage"},
}

static var _root: Dictionary = {}


# --- Field constructors -----------------------------------------------------------

static func f_enum(values: Array, default: String, desc: String, alias_group: String = "") -> Dictionary:
	return {"type": "enum", "values": values, "default": default, "desc": desc, "aliases": alias_group}


static func f_float(min_v: float, max_v: float, default: float, desc: String) -> Dictionary:
	return {"type": "float", "min": min_v, "max": max_v, "default": default, "desc": desc}


static func f_int(min_v: int, max_v: int, default: int, desc: String) -> Dictionary:
	return {"type": "int", "min": min_v, "max": max_v, "default": default, "desc": desc}


static func f_bool(default: bool, desc: String) -> Dictionary:
	return {"type": "bool", "default": default, "desc": desc}


static func f_str(max_len: int, default: String, desc: String) -> Dictionary:
	return {"type": "string", "max_len": max_len, "default": default, "desc": desc}


## Colour as "#rrggbb". `default` "" means "not set, use the builder's preset".
static func f_color(default: String, desc: String) -> Dictionary:
	return {"type": "color", "default": default, "desc": desc}


## Vector of `n` numbers. An empty default means "not set, the builder decides".
static func f_vec(n: int, min_v: Array, max_v: Array, default: Array, desc: String) -> Dictionary:
	return {"type": "vec", "n": n, "min": min_v, "max": max_v, "default": default, "desc": desc}


static func f_obj(fields: Dictionary, desc: String) -> Dictionary:
	return {"type": "object", "fields": fields, "desc": desc}


static func f_arr(item: Dictionary, max_items: int, desc: String) -> Dictionary:
	return {"type": "array", "items": item, "max_items": max_items, "desc": desc}


static func f_enum_arr(values: Array, max_items: int, desc: String) -> Dictionary:
	return {"type": "enum_array", "values": values, "max_items": max_items, "desc": desc}


# --- The schema --------------------------------------------------------------------

## Root field definition (an object). Built once and cached.
static func root() -> Dictionary:
	if not _root.is_empty():
		return _root
	var interaction := f_obj({
		"type": f_enum(INTERACTIONS, "inspect", "What pressing E on the object does. toggle_light works on light objects or lit custom prefabs, open on door/crate/openable prefabs."),
		"prompt": f_str(48, "", "Short verb phrase under the crosshair, e.g. 'Touch the statue'."),
		"message": f_str(300, "", "Narrated when interacting. Second person, past or present tense."),
		"altered_message": f_str(300, "", "Used instead of message after the wristwatch has been wound."),
		"readable_text": f_str(240, "", "Optional diegetic sign/letter/plaque text revealed when examined."),
		"sound": f_enum(SOUNDS, "none", "Sound played by the 'sound' interaction."),
	}, "Optional interaction. Defaults to inspect with a generic description.")
	var part := f_obj({
		"shape": f_enum(PART_SHAPES, "box", "Primitive shape, wedge/ramp, ring, foliage, slats, signage, art canvas, stairs or tube."),
		"pos": f_vec(3, [-8.0, -4.0, -8.0], [8.0, 10.0, 8.0], [0.0, 0.5, 0.0], "Local [x, y, z] metres from the prefab origin on the ground."),
		"rot": f_vec(3, [-180.0, -180.0, -180.0], [180.0, 180.0, 180.0], [0.0, 0.0, 0.0], "Local Euler rotation in degrees."),
		"size": f_vec(3, [0.02, 0.02, 0.02], [16.0, 16.0, 16.0], [0.5, 0.5, 0.5], "Dimensions [w, h, d] in metres (for cylinders/cones: x=bottom diameter, z=top diameter, y=height)."),
		"material": f_enum(MATERIALS, "default", "Surface material preset.", "material"),
		"color": f_color("", "Optional base albedo #rrggbb."),
		"pattern": f_enum(PATTERNS, "", "Procedural surface pattern override."),
		"pattern_color": f_color("", "Optional secondary pattern colour #rrggbb."),
		"roughness": f_float(-1.0, 1.0, -1.0, "Optional roughness override (-1 uses preset)."),
		"metallic": f_float(-1.0, 1.0, -1.0, "Optional metallic override (-1 uses preset)."),
		"emission_color": f_color("", "Optional emissive tint #rrggbb."),
		"emission_energy": f_float(0.0, 8.0, 0.0, "Emissive brightness (0 = unlit)."),
		"text": f_str(80, "", "Short visible 3D text when shape is 'sign_text' (or headline when art is 'text_poster')."),
		"art": f_enum(PART_ARTS, "none", "Procedural 2D artwork when shape is 'art_canvas'."),
		"animate": f_enum(PART_ANIMS, "none", "Subtle part motion."),
		"is_light": f_bool(false, "Marks this part as a toggleable light emitter position."),
	}, "One geometric part of a compositional custom prefab.")
	var prefab := f_obj({
		"id": f_str(48, "", "Unique prefab ID referenced by objects[].prefab when kind is 'custom'."),
		"name": f_str(48, "", "Human-readable name, e.g. 'espresso counter'."),
		"footprint": f_float(0.15, 6.0, 0.6, "Approx radius on the floor in metres."),
		"height": f_float(0.15, 12.0, 1.2, "Approx height in metres."),
		"openable": f_bool(false, "Whether this prefab supports an opening interaction."),
		"parts": f_arr(part, MAX_PARTS_PER_PREFAB, "Compositional geometry parts (max %d)." % MAX_PARTS_PER_PREFAB),
	}, "A bespoke multi-part 3D assembly.")
	var portal := f_obj({
		"to_zone": f_str(48, "", "Destination zone id that this opening connects into."),
		"wall": f_enum(ZONE_WALLS, "north", "Wall of this zone containing the opening."),
		"offset": f_float(-20.0, 20.0, 0.0, "Metres along the wall from its centre."),
		"width": f_float(1.0, 12.0, 2.2, "Opening width in metres."),
		"height": f_float(1.6, 8.0, 2.6, "Opening height in metres."),
		"style": f_enum(PORTAL_STYLES, "doorway", "doorway/arch/open are walkable passages; window is glazed."),
	}, "Architectural connection between connected zones.")
	var zone := f_obj({
		"id": f_str(48, "", "Unique zone identifier (referenced by portals and objects[].zone)."),
		"name": f_str(48, "", "Descriptive room/area label."),
		"center": f_vec(3, [-50.0, -8.0, -50.0], [50.0, 20.0, 50.0], [0.0, 0.0, 0.0], "Zone floor centre [x, floor_y, z] in metres."),
		"size": f_vec(3, [2.5, 2.5, 2.5], [40.0, 20.0, 40.0], [10.0, 4.0, 10.0], "Zone [width, height, depth] in metres."),
		"open_sky": f_bool(false, "True for courtyards/porches/terraces open to the sky."),
		"floor_material": f_enum(MATERIALS, "default", "Zone floor material.", "material"),
		"wall_material": f_enum(MATERIALS, "default", "Zone wall material.", "material"),
		"wall_color": f_color("", "Optional zone wall color #rrggbb. Overrides the overall wall color."),
		"ceiling_material": f_enum(MATERIALS, "default", "Zone ceiling/roof material.", "material"),
		"roof_kind": f_enum(ROOFS, "flat", "Roof style: flat, vaulted, gabled, broken, skylight, open."),
		"windows_per_wall": f_int(0, 4, 1, "Decorative windows placed on outer walls that lack portals."),
		"grass_density": f_float(0.0, 1.0, 0.0, "Procedural floor grass tufts inside/around this zone."),
		"water_patch": f_vec(4, [-18.0, -18.0, 0.0, 0.0], [18.0, 18.0, 18.0, 18.0], [0.0, 0.0, 0.0, 0.0], "Optional indoor/courtyard water basin [local_x, local_z, width, depth]; 0 width = none."),
		"portals": f_arr(portal, 4, "Walkable doorways/arches/windows on this zone's walls."),
	}, "One connected room or exterior enclave.")
	var object := f_obj({
		"kind": f_enum(OBJECT_KINDS, "", "Object type ('custom' uses root.prefabs; built-ins also supported).", "object"),
		"prefab": f_str(48, "", "Prefab ID from root.prefabs when kind is 'custom'."),
		"asset": f_str(48, "", "Catalog 3D model ID from asset_catalog.json when kind is 'asset'."),
		"id": f_str(48, "", "Optional unique ID so other objects can sit on or around this one."),
		"zone": f_str(48, "", "Optional zone ID inside layout.zones."),
		"name": f_str(48, "", "Optional display name, e.g. 'chrome espresso machine'."),
		"count": f_int(1, MAX_PER_ENTRY, 1, "How many instances to place."),
		"placement": f_enum(PLACEMENTS, "scatter", "scatter: random free spots; rows: grid/aisle; ring: circle facing centre; along_walls: perimeter; center: middle; path: spawn to far end; explicit: at `position`."),
		"anchor": f_enum(ANCHORS, "floor", "floor, wall, ceiling, on_object (stack on target_id), around_object (circle target_id), hanging (above target_id)."),
		"target_id": f_str(48, "", "Object ID to anchor onto/around/above when anchor uses a parent object."),
		"wall": f_enum(WALL_SIDES, "any", "Wall side when anchor is 'wall'."),
		"y_offset": f_float(-4.0, 12.0, 0.0, "Vertical offset in metres above floor/parent surface."),
		"facing_deg": f_float(-360.0, 360.0, 0.0, "Explicit facing yaw in degrees."),
		"position": f_vec(3, [-60.0, 0.0, -60.0], [60.0, 30.0, 60.0], [], "Metres from layout/zone centre: [x, height above floor, z]."),
		"rotation_y": f_float(-360.0, 360.0, 0.0, "Extra rotation around the vertical axis in degrees."),
		"scale": f_float(0.2, 4.0, 1.0, "Uniform size multiplier (ignored for Victorian furniture)."),
		"material": f_enum(MATERIALS, "default", "Surface material.", "material"),
		"color": f_color("", "Optional tint as #rrggbb."),
		"anchored": f_bool(false, "If true the object never drifts when the memory destabilises."),
		"memory_core": f_bool(false, "True for the single focal personal detail anchored in the far reaches of the memory."),
		"interaction": interaction,
		"behaviors": f_enum_arr(BEHAVIORS, 4, "Ambient behaviours: watch_player, sway, bob, flicker, slow_turn."),
	}, "A group of objects of one kind or custom prefab.")
	var light := f_obj({
		"kind": f_enum(LIGHT_KINDS, "candle", "candle/lamp/fire are warm point lights, glow is a coloured point light, shaft is a beam from above."),
		"position": f_vec(3, [-60.0, 0.0, -60.0], [60.0, 40.0, 60.0], [], "Optional [x, height, z]; omitted lights are spread along the space."),
		"color": f_color("", "Optional colour #rrggbb."),
		"energy": f_float(-1.0, 8.0, -1.0, "Brightness; -1 uses the kind's preset."),
		"range": f_float(0.5, 30.0, 6.0, "Reach in metres."),
		"flicker": f_float(0.0, 1.0, 0.2, "0 steady, 1 guttering."),
	}, "An extra light source.")
	_root = f_obj({
		"schema_version": f_int(MIN_VERSION, VERSION, VERSION, "Schema version (1 or 2)."),
		"title": f_str(80, "Untitled memory", "Short evocative title."),
		"source_description": f_str(1200, "", "The description this memory was generated from."),
		"seed": f_int(0, 2147483647, 0, "Random seed; 0 derives one from the text."),
		"mood": f_enum(MOODS, "uneasy", "Overall emotional tone; tints light and colour."),
		"layout": f_obj({
			"kind": f_enum(LAYOUTS, "field", "hall/room/corridor/cave are interiors; field/courtyard/shore are exteriors.", "layout"),
			"size": f_vec(3, [3.0, 2.5, 6.0], [120.0, 40.0, 120.0], [], "[width, height, depth] in metres (width >= 3). Height is wall height for interiors. Omit for a sensible default."),
			"terrain": f_enum(TERRAINS, "flat", "Ground shape for exteriors (interiors are always flat)."),
			"ground_material": f_enum(MATERIALS, "default", "Ground/floor material for exteriors.", "material"),
			"zones": f_arr(zone, MAX_ZONES, "Optional multi-room/multi-area connected architectural zones (max %d)." % MAX_ZONES),
		}, "The overall space."),
		"prefabs": f_arr(prefab, MAX_PREFABS, "Custom multi-part 3D prefabs reusable by objects (max %d)." % MAX_PREFABS),
		"architecture": f_obj({
			"style": f_enum(STYLES, "gothic", "Architectural style."),
			"wall_material": f_enum(MATERIALS, "default", "Walls.", "material"),
			"wall_color": f_color("", "Optional interior wall color #rrggbb."),
			"floor_material": f_enum(MATERIALS, "default", "Interior floor.", "material"),
			"roof": f_obj({
				"kind": f_enum(ROOFS, "flat", "Roof shape. broken is a vaulted roof with holes."),
				"material": f_enum(MATERIALS, "default", "Roof material.", "material"),
				"holes": f_float(0.0, 0.9, 0.0, "Fraction of the roof missing (0..0.9). Rain/snow falls through holes."),
			}, "Interior roof."),
			"columns": f_obj({
				"rows": f_int(0, 4, 0, "Rows of columns along the length (halls)."),
				"per_row": f_int(0, 16, 0, "Columns per row; 0 picks from the length."),
				"material": f_enum(MATERIALS, "default", "Column material.", "material"),
			}, "Colonnades."),
			"windows": f_obj({
				"per_side": f_int(0, 12, 0, "Windows on each long wall."),
				"style": f_enum(WINDOW_STYLES, "arched", "Window shape."),
				"stained": f_bool(false, "Stained glass that glows."),
				"glow_color": f_color("", "Glass colour #rrggbb."),
			}, "Wall openings."),
		}, "Built structure (interiors and courtyards)."),
		"lighting": f_obj({
			"time_of_day": f_enum(TIMES, "dusk", "Sun/sky preset. void is a black sky with no sun.", "time_of_day"),
			"day_night_cycle": f_bool(false, "Alternate daylight and night in the same place."),
			"ambient_color": f_color("", "Fill-light colour."),
			"ambient_energy": f_float(0.0, 2.0, 0.4, "Fill-light strength."),
			"sun_color": f_color("", "Override the sun/moon colour."),
			"sun_energy": f_float(-1.0, 3.0, -1.0, "Override sun/moon brightness; -1 uses the preset."),
			"sky_top_color": f_color("", "Sky zenith colour."),
			"sky_horizon_color": f_color("", "Sky horizon colour."),
			"lights": f_arr(light, MAX_LIGHTS, "Extra point lights (budget %d including lit objects)." % MAX_LIGHTS),
		}, "Lighting."),
		"weather": f_obj({
			"kind": f_enum(WEATHER, "none", "Precipitation or airborne particles.", "weather"),
			"intensity": f_float(0.0, 1.0, 0.5, "0..1."),
			"through_roof": f_bool(true, "Interiors: let precipitation fall through roof holes."),
		}, "Weather."),
		"atmosphere": f_obj({
			"fog_density": f_float(0.0, 0.2, 0.02, "0 clear, 0.05 thick, 0.2 opaque."),
			"fog_color": f_color("", "Fog colour."),
			"saturation": f_float(0.0, 2.0, 1.0, "Colour saturation."),
			"contrast": f_float(0.5, 1.5, 1.0, "Contrast."),
			"tint": f_color("", "Whole-screen colour tint."),
			"sound": f_enum(SOUNDS, "none", "Ambient loop."),
			"sound_volume": f_float(0.0, 1.0, 0.5, "Ambient loop volume."),
		}, "Air, colour grading and ambience."),
		"objects": f_arr(object, MAX_OBJECT_ENTRIES, "Object groups (max %d entries, %d instances in total)." % [MAX_OBJECT_ENTRIES, MAX_TOTAL_INSTANCES]),
		"instability": f_obj({
			"rate": f_float(0.25, 4.0, 1.0, "How fast the memory decays relative to the default."),
			"collapse": f_bool(true, "Whether the memory collapses when fully unstable."),
			"max_level": f_float(0.2, 1.0, 1.0, "Ceiling of the instability level."),
		}, "Decay of the memory over time."),
		"spawn": f_obj({
			"position": f_vec(3, [-60.0, 0.0, -60.0], [60.0, 30.0, 60.0], [], "Where the player appears [x, height, z]; omit for the near end."),
			"facing_deg": f_float(-360.0, 360.0, 0.0, "Initial yaw in degrees; 0 looks toward -z (the far end)."),
		}, "Player entry point."),
	}, "A generated, explorable memory.")
	return _root


## Default size per layout kind, used when layout.size is omitted.
static func default_size(layout_kind: String) -> Array:
	match layout_kind:
		"hall": return [22.0, 13.0, 44.0]
		"room": return [8.0, 3.6, 10.0]
		"corridor": return [4.5, 4.0, 36.0]
		"cave": return [26.0, 9.0, 34.0]
		"courtyard": return [36.0, 7.0, 36.0]
		"shore": return [80.0, 30.0, 80.0]
	return [90.0, 30.0, 90.0]


static func is_interior(layout_kind: String) -> bool:
	return layout_kind in INTERIOR_LAYOUTS


# --- JSON Schema export ------------------------------------------------------------

static func to_json_schema() -> Dictionary:
	var s := _field_to_json(root())
	s["$schema"] = "https://json-schema.org/draft/2020-12/schema"
	s["$id"] = "res://schemas/memory_scene.schema.json"
	s["title"] = "Memory scene specification v%d" % VERSION
	s["required"] = ["schema_version", "title", "layout", "objects"]
	return s


static func _field_to_json(f: Dictionary) -> Dictionary:
	var out := {}
	match String(f.type):
		"enum":
			out = {"type": "string", "enum": f.values}
			if f.default != "":
				out["default"] = f.default
		"float":
			out = {"type": "number", "minimum": f.min, "maximum": f.max, "default": f.default}
		"int":
			out = {"type": "integer", "minimum": f.min, "maximum": f.max, "default": f.default}
		"bool":
			out = {"type": "boolean", "default": f.default}
		"string":
			out = {"type": "string", "maxLength": f.max_len}
		"color":
			out = {"type": "string", "pattern": "^#[0-9a-fA-F]{6}$"}
		"vec":
			out = {"type": "array", "items": {"type": "number"}, "minItems": f.n, "maxItems": f.n}
		"object":
			var props := {}
			for k: String in f.fields:
				props[k] = _field_to_json(f.fields[k])
			out = {"type": "object", "properties": props, "additionalProperties": false}
			if f.fields.has("kind") and f.fields.kind.type == "enum" and f.fields.kind.default == "":
				out["required"] = ["kind"]
		"array":
			out = {"type": "array", "items": _field_to_json(f.items), "maxItems": f.max_items}
		"enum_array":
			out = {"type": "array", "items": {"type": "string", "enum": f.values}, "maxItems": f.max_items, "uniqueItems": true}
	if f.has("desc") and f.desc != "":
		out["description"] = f.desc
	return out
