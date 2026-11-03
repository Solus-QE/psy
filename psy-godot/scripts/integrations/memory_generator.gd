class_name MemoryGenerator
extends RefCounted
## EXTENSION POINT: natural language -> MemorySpec.
##
## The real implementation will send the player's spoken description to an
## LLM and parse a structured response. This placeholder is a deterministic
## keyword heuristic so the pipeline can be exercised end to end offline.

func generate(description: String) -> MemorySpec:
	var spec := MemorySpec.new()
	var text := description.to_lower()
	spec.source_description = description
	spec.seed_value = hash(text)
	spec.title = description.substr(0, 40) if description != "" else "An empty memory"
	if "sea" in text or "ocean" in text or "lake" in text:
		spec.terrain_kind = "water"
		spec.ground_color = Color(0.05, 0.12, 0.18)
	elif "hill" in text or "mountain" in text:
		spec.terrain_kind = "hills"
	elif "room" in text or "house" in text:
		spec.terrain_kind = "interior"
	if "night" in text or "dark" in text:
		spec.sky_color = Color(0.02, 0.02, 0.05)
		spec.light_energy = 0.25
	if "fog" in text or "mist" in text:
		spec.fog_density = 0.04
	var rng := RandomNumberGenerator.new()
	rng.seed = spec.seed_value
	for word: String in ["tower", "tree", "house", "stone"]:
		if word in text:
			for i in rng.randi_range(1, 4):
				spec.landmarks.append({"kind": word, "position": Vector3(rng.randf_range(-30, 30), 0, rng.randf_range(-30, -5)), "scale": rng.randf_range(0.7, 1.6)})
	return spec
