class_name CityDistrict
extends RefCounted
## One block of the Imagined City. A memory district is built from one past
## memory (its title on a sign, its mood's light, its objects in a plaza, the
## colour of the voices that shaped it); the others are anonymous streets.
## DistrictAttention changes it while you aren't looking.

var record_id: String = ""
var title: String = ""
var mood: String = ""
var salience: float = 0.0
var is_memory: bool = false
## Index of the CityPlan block it occupies.
var block: int = -1
var center: Vector3 = Vector3.ZERO
var half_size: Vector2 = Vector2.ZERO
var root: Node3D
var buildings: Array[MeshInstance3D] = []
## MeshInstance3D -> [current growth, target growth]
var growth: Dictionary = {}
var objects: Array[Node3D] = []
## Node3D -> its home position (reworks move objects away from it; watching brings them back)
var object_home: Dictionary = {}
var body: StaticBody3D
var sign: Label3D
var light: OmniLight3D
## Voices that added something to this memory (Voice Council), and the colour of the first.
var authors: Array = []
var author_color: Color = Color(0, 0, 0, 0)

# Attention state.
var stability: float = 0.6
var unseen: float = 0.0
var rework_in: float = 5.0
var reworks: int = 0
var last_voice: String = ""
var crumbled: bool = false
var dissolve: float = 0.0


func set_growth_target(mi: MeshInstance3D, target: float) -> void:
	if growth.has(mi):
		growth[mi][1] = target


## Sum of current growth and object offsets: changes whenever the district does.
func signature() -> float:
	var s := 0.0
	var i := 1
	for mi: MeshInstance3D in growth:
		s += float(growth[mi][0]) * (1.0 + i * 0.01)
		i += 1
	for o: Node3D in objects:
		if is_instance_valid(o):
			s += (o.position - (object_home.get(o, o.position) as Vector3)).length() * 0.1
	return s
