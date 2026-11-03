class_name HeuristicMemoryGenerator
extends MemoryGenerator
## Offline, deterministic keyword -> specification mapper. It understands a
## limited vocabulary (places, weather, time of day, ~30 object words) and
## always produces a complete schema-v1 specification, so the pipeline can be
## exercised without a network or an LLM. Unknown words are simply ignored.

## [keywords, layout, style, roof, terrain]
const PLACES := [
	[["cathedral", "church", "chapel", "abbey", "temple", "nave", "monastery"], "hall", "gothic", "vaulted", "flat"],
	[["library", "ballroom", "museum", "theatre", "theater", "great hall", "manor"], "hall", "victorian", "flat", "flat"],
	[["cave", "cavern", "grotto", "mine", "underground"], "cave", "natural", "none", "flat"],
	[["tunnel", "corridor", "hallway", "subway", "passage"], "corridor", "industrial", "flat", "flat"],
	[["bedroom", "kitchen", "living room", "nursery", "attic", "apartment", "cabin", "house", "room"], "room", "victorian", "flat", "flat"],
	[["beach", "shore", "ocean", "sea", "lake", "pier", "harbor", "harbour", "coast", "dock"], "shore", "natural", "none", "flat"],
	[["courtyard", "cemetery", "graveyard", "cloister", "plaza", "square", "garden"], "courtyard", "gothic", "none", "flat"],
	[["desert", "dune", "dunes"], "field", "natural", "none", "dunes"],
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
]


func name() -> String:
	return "offline heuristic"


func generate(description: String, host: Node) -> Dictionary:
	if host and host.is_inside_tree():
		await host.get_tree().process_frame
	return {"ok": true, "raw": build_spec(description), "error": "", "source": name()}


static func build_spec(description: String) -> Dictionary:
	var text := " " + description.to_lower().replace(",", " ").replace(".", " ") + " "
	var place: Array = ["field", "natural", "none", "flat"]
	for p: Array in PLACES:
		if _has(text, p[0]):
			place = [p[1], p[2], p[3], p[4]]
			break
	var layout: String = place[0]
	var interior := MemorySchema.is_interior(layout)
	var ruined := _has(text, ["abandoned", "ruin", "ruined", "collapsed", "broken", "crumbling", "derelict",
			"through the ceiling", "through the roof", "fell through"])
	var roof: String = place[2]
	var holes := 0.0
	if interior and ruined and layout != "cave":
		roof = "broken"
		holes = 0.4

	var weather := "none"
	if _has(text, ["storm", "thunder", "lightning"]):
		weather = "storm"
	elif _has(text, ["rain", "raining", "rainfall", "downpour", "wet"]):
		weather = "rain"
	elif _has(text, ["drizzle"]):
		weather = "drizzle"
	elif _has(text, ["snow", "snowing", "blizzard", "winter", "frost", "frozen"]):
		weather = "snow"
	elif _has(text, ["ash", "embers", "burning", "smoke"]):
		weather = "ash"
	elif _has(text, ["autumn", "leaves", "leaf"]):
		weather = "leaves"
	elif _has(text, ["dust", "dusty"]):
		weather = "dust"

	var tod := "void" if layout == "cave" else "dusk"
	if _has(text, ["night", "midnight", "moon", "stars", "dark"]):
		tod = "night"
	elif _has(text, ["dawn", "sunrise", "morning"]):
		tod = "dawn"
	elif _has(text, ["noon", "sunlit", "sunny", "afternoon", "bright", "summer", "daylight"]):
		tod = "day"
	elif _has(text, ["dusk", "sunset", "evening", "twilight"]):
		tod = "dusk"

	var mood := "uneasy"
	if _has(text, ["watch", "stare", "staring", "follow", "eyes", "someone", "something"]):
		mood = "dread"
	elif _has(text, ["childhood", "grandmother", "grandfather", "mother", "father", "home", "remember when"]):
		mood = "nostalgic"
	elif ruined or _has(text, ["empty", "alone", "lonely", "lost"]):
		mood = "melancholy"
	elif _has(text, ["peace", "quiet", "calm", "gentle"]):
		mood = "serene"

	var watching := _has(text, ["watch", "stare", "staring", "follow", "eyes", "looked at me", "turned"])
	var objects: Array = []
	var size: Array = MemorySchema.default_size(layout)
	for o: Array in OBJECTS:
		if not _has(text, o[0]):
			continue
		var kind: String = o[1]
		var placement: String = o[3]
		var entry := {"kind": kind, "count": o[2], "placement": placement, "behaviors": (o[4] as Array).duplicate(),
				"interaction": {"type": o[5]}}
		if placement == "far_end":
			entry.placement = "explicit"
			entry.position = [0.0, 0.0, -size[2] * 0.5 + 4.0]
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

	# Furnish places that name themselves but not their contents.
	var kinds := objects.map(func(o: Dictionary) -> String: return o.kind)
	if layout == "hall" and place[1] == "gothic":
		if not "pew" in kinds:
			objects.append({"kind": "pew", "count": 12, "placement": "rows"})
		if not "altar" in kinds:
			objects.append({"kind": "altar", "placement": "explicit", "position": [0.0, 0.0, -size[2] * 0.5 + 4.0]})
		if not "candle" in kinds:
			objects.append({"kind": "candle", "count": 6, "placement": "along_walls", "behaviors": ["flicker"], "interaction": {"type": "toggle_light"}})
	if _has(text, ["tree", "trees", "forest", "woods", "orchard"]):
		var tree := "tree_leafy"
		if weather == "snow" or _has(text, ["dead", "bare", "winter", "orchard", "leafless"]):
			tree = "tree_bare"
		elif _has(text, ["pine", "fir", "forest", "spruce"]):
			tree = "tree_pine"
		var many := _has(text, ["forest", "woods"])
		objects.append({"kind": tree, "count": 30 if many else 16, "placement": "rows" if _has(text, ["orchard"]) else "scatter",
				"behaviors": ["sway"]})
	if layout == "shore" and not "boat" in kinds:
		objects.append({"kind": "boat", "count": 1, "placement": "scatter", "behaviors": ["bob"]})

	var columns := {"rows": 2 if (layout == "hall" and place[1] == "gothic") or _has(text, ["column", "pillar"]) and interior else 0}
	var windows := {"per_side": 0}
	if layout == "hall":
		windows = {"per_side": 5, "style": "arched", "stained": place[1] == "gothic"}
	elif layout in ["room", "corridor"]:
		windows = {"per_side": 1 if layout == "room" else 3, "style": "square"}

	var title := description.strip_edges().get_slice(".", 0)
	if title.length() > 60:
		title = title.left(57).strip_edges() + "..."
	if title == "":
		title = "An empty memory"
	var spec := {
		"schema_version": MemorySchema.VERSION,
		"title": title,
		"source_description": description.left(1200),
		"seed": 0,
		"mood": mood,
		"layout": {"kind": layout, "terrain": place[3]},
		"architecture": {"style": place[1], "roof": {"kind": roof, "holes": holes}, "columns": columns, "windows": windows},
		"lighting": {"time_of_day": tod},
		"weather": {"kind": weather, "intensity": 0.6, "through_roof": true},
		"atmosphere": {"fog_density": 0.06 if _has(text, ["fog", "mist", "haze", "smoke"]) else 0.02,
				"sound": "drone" if mood == "dread" else "none"},
		"objects": objects,
	}
	return spec


static var _regex_cache: Dictionary = {}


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
