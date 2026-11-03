class_name MemorySpec
extends Resource
## EXTENSION POINT: a structured description of an imagined place, produced
## from natural language by a MemoryGenerator and turned into an explorable
## GameWorld by MemoryWorldBuilder. Serialisable for MemoryStore.

@export var title: String = "Untitled memory"
@export_multiline var source_description: String = ""
@export var seed_value: int = 0
@export_enum("flat", "hills", "water", "interior") var terrain_kind: String = "flat"
@export var ground_color: Color = Color(0.2, 0.22, 0.15)
@export var sky_color: Color = Color(0.3, 0.32, 0.35)
@export var fog_density: float = 0.01
@export var light_color: Color = Color(1, 0.95, 0.85)
@export var light_energy: float = 0.8
## Each landmark: {"kind": "tower"/"tree"/"house"/"stone", "position": Vector3, "scale": float}
@export var landmarks: Array[Dictionary] = []
@export var mood: String = "uneasy"


func to_dict() -> Dictionary:
	return {
		"title": title, "source_description": source_description, "seed": seed_value,
		"terrain_kind": terrain_kind, "ground_color": ground_color.to_html(), "sky_color": sky_color.to_html(),
		"fog_density": fog_density, "light_color": light_color.to_html(), "light_energy": light_energy,
		"landmarks": landmarks.map(func(l: Dictionary) -> Dictionary:
			var p: Vector3 = l.get("position", Vector3.ZERO)
			return {"kind": l.get("kind", "stone"), "position": [p.x, p.y, p.z], "scale": l.get("scale", 1.0)}),
		"mood": mood,
	}
