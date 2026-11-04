@tool
class_name MiniatureCity
extends ProcProp
## A seeded, brick-built toy city on a studded baseplate. Each building is a
## merged mesh using brick_city.gdshader; per-building instance uniforms give
## it a colour, height and breathing phase. The breathing itself is driven
## entirely by the global psy_onset / psy_intensity uniforms.
## Origin: centre of the baseplate's underside (sits on the desk surface).
##
## Milestone 4 (psy_fx_city, after the watch): the city is alive. Buildings
## lean toward you and their windows turn to face you (brick_city.gdshader);
## tiny headlights crawl the roads in time with the breath; the tower clock
## runs backwards in lurches like the wristwatch; a murmur of very small voices
## rises when you lean close; and while the city is out of your sight its
## skyline quietly rearranges (per-building `growth`, the tower turns), so it is
## never quite the same when you look back.

const PITCH := 0.008 # stud spacing
const BRICK := 0.0096 # brick height
const PLATE := 0.0032 # plate height
const STUD_R := 0.0024
const STUD_H := 0.0017
const CELL := 20 # studs per city block incl. road
const ROAD := 4

const BRICK_SHADER := preload("res://shaders/world/brick_city.gdshader")
const LIGHTS_SHADER := preload("res://shaders/world/city_lights.gdshader")
const CAR_LIGHTS := 24
## The city counts as unobserved beyond this angle from the view direction (cos).
const UNSEEN_COS := 0.3

@export var seed_value: int = 1891:
	set(v):
		seed_value = v
		if is_inside_tree():
			rebuild()
@export var studs_x: int = 80
@export var studs_z: int = 60

var _rng := RandomNumberGenerator.new()
var _brick_mat: ShaderMaterial
var _free_studs: Dictionary = {} # Vector2i -> true for exposed baseplate studs
var _buildings: Array[MeshInstance3D] = []
var _growth: Dictionary = {} # MeshInstance3D -> [current, target]
var _tower: MeshInstance3D
var _tower_yaw_target: float = 0.0
var _murmur: AudioStreamPlayer3D
var _hand_offset: float = 0.0
var _rearrange_in: float = 4.0
## Times the skyline changed while unobserved (tests, debug).
var rearrangements: int = 0
## Whether the player's view currently includes the city.
var observed: bool = true

const PALETTE := [
	Color(0.55, 0.08, 0.06), # dark red
	Color(0.75, 0.67, 0.48), # tan
	Color(0.52, 0.44, 0.32), # dark tan
	Color(0.58, 0.6, 0.62), # light bluish grey
	Color(0.36, 0.38, 0.4), # dark bluish grey
	Color(0.85, 0.84, 0.8), # white
	Color(0.42, 0.5, 0.44), # sand green
	Color(0.38, 0.45, 0.58), # sand blue
]


func _build(r: Node3D) -> void:
	_rng.seed = seed_value
	_brick_mat = ShaderMaterial.new()
	_brick_mat.shader = BRICK_SHADER
	_free_studs.clear()
	_buildings.clear()
	_growth.clear()
	for x in studs_x:
		for z in studs_z:
			_free_studs[Vector2i(x, z)] = true

	var size := Vector2(studs_x * PITCH, studs_z * PITCH)
	var plate_mat := MatLib.surface(Color(0.13, 0.3, 0.13), 0.35, 0.0, 0.05, 0.0)
	ProcGeo.box(r, Vector3(size.x, PLATE, size.y), Vector3(0, PLATE * 0.5, 0), plate_mat)

	_build_roads(r)
	var cells_x := studs_x / CELL
	var cells_z := studs_z / CELL
	for cx in cells_x:
		for cz in cells_z:
			var landmark := cx == cells_x / 2 and cz == cells_z / 2
			_build_block(r, cx * CELL + ROAD / 2, cz * CELL + ROAD / 2, CELL - ROAD, landmark)
	_build_baseplate_studs(r, plate_mat)
	_build_car_lights(r)
	if is_runtime():
		_murmur = AudioStreamPlayer3D.new()
		_murmur.name = "Murmur"
		_murmur.stream = ProcAudio.get_stream(&"city_murmur")
		_murmur.position = Vector3(0, 0.08, 0)
		_murmur.unit_size = 0.35
		_murmur.max_distance = 3.5
		_murmur.volume_db = -80.0
		_murmur.autoplay = true
		r.add_child(_murmur)

	add_interactable(r, Vector3(size.x, 0.45, size.y), Vector3(0, 0.22, 0), "Look closer",
			"A city built from toy bricks. You don't remember building it.",
			"The buildings are breathing. Slowly. In time with you.")


# --- Coordinates -----------------------------------------------------------

## Local position (on the plate top) of the corner of stud cell (sx, sz).
func _stud_corner(sx: int, sz: int) -> Vector3:
	return Vector3((sx - studs_x * 0.5) * PITCH, PLATE, (sz - studs_z * 0.5) * PITCH)


func _claim(sx: int, sz: int, w: int, d: int) -> void:
	for x in range(sx, sx + w):
		for z in range(sz, sz + d):
			_free_studs.erase(Vector2i(x, z))


# --- Roads ----------------------------------------------------------------

func _build_roads(r: Node3D) -> void:
	var mb := MeshBuilder.new()
	var asphalt := Color(0.16, 0.16, 0.17, 0.0)
	var line := Color(0.85, 0.7, 0.15, 0.0)
	var cells_x := studs_x / CELL
	var cells_z := studs_z / CELL
	# Roads along Z (between columns of blocks) and along X.
	for i in cells_x + 1:
		var sx := clampi(i * CELL - ROAD / 2, 0, studs_x - ROAD / 2)
		var w := ROAD if (i > 0 and i < cells_x) else ROAD / 2
		if i == 0:
			sx = 0
		_road_strip(mb, sx, 0, w, studs_z, asphalt, line, true)
	for j in cells_z + 1:
		var sz := clampi(j * CELL - ROAD / 2, 0, studs_z - ROAD / 2)
		var d := ROAD if (j > 0 and j < cells_z) else ROAD / 2
		if j == 0:
			sz = 0
		_road_strip(mb, 0, sz, studs_x, d, asphalt, line, false)
	# A few parked cars
	for k in 10:
		var along_z := _rng.randf() < 0.5
		var c: Color = PALETTE[_rng.randi() % PALETTE.size()]
		c.a = 0.0
		var p: Vector3
		if along_z:
			var col := _rng.randi_range(1, cells_x - 1)
			p = _stud_corner(col * CELL - 1, _rng.randi_range(2, studs_z - 6))
			mb.add_box(p + Vector3(0, PLATE, 0), p + Vector3(PITCH * 2, PLATE + BRICK, PITCH * 4), c)
		else:
			var row := _rng.randi_range(1, cells_z - 1)
			p = _stud_corner(_rng.randi_range(2, studs_x - 6), row * CELL - 1)
			mb.add_box(p + Vector3(0, PLATE, 0), p + Vector3(PITCH * 4, PLATE + BRICK, PITCH * 2), c)
	# Roads stay still (no breathing): plain vertex-colour material.
	var mi := MeshInstance3D.new()
	mi.name = "Roads"
	mi.mesh = mb.build()
	mi.material_override = MatLib.vertex_colored(0.6)
	r.add_child(mi)


func _road_strip(mb: MeshBuilder, sx: int, sz: int, w: int, d: int, asphalt: Color, line: Color, along_z: bool) -> void:
	var a := _stud_corner(sx, sz)
	var b := _stud_corner(sx + w, sz + d)
	mb.add_box(a, b + Vector3(0, PLATE, 0), asphalt)
	_claim(sx, sz, w, d)
	if w < ROAD and along_z or d < ROAD and not along_z:
		return
	var steps := (d if along_z else w) / 3
	for s in steps:
		if s % 2 == 0:
			continue
		if along_z:
			var p := _stud_corner(sx, sz + s * 3) + Vector3(w * PITCH * 0.5 - 0.0006, PLATE, 0)
			mb.add_box(p, p + Vector3(0.0012, 0.0003, PITCH * 2.0), line)
		else:
			var p := _stud_corner(sx + s * 3, sz) + Vector3(0, PLATE, d * PITCH * 0.5 - 0.0006)
			mb.add_box(p, p + Vector3(PITCH * 2.0, 0.0003, 0.0012), line)


# --- Blocks and buildings ---------------------------------------------------

func _build_block(r: Node3D, sx: int, sz: int, span: int, landmark: bool) -> void:
	if landmark:
		_build_clock_tower(r, sx + span / 2 - 3, sz + span / 2 - 3)
		# low buildings around the tower
		_build_building(r, sx, sz, 5, span, _rng.randi_range(4, 7))
		_build_building(r, sx + span - 5, sz, 5, span, _rng.randi_range(4, 7))
		return
	var centre := Vector2(studs_x, studs_z) * 0.5
	var dist := (Vector2(sx + span * 0.5, sz + span * 0.5) - centre).length() / centre.length()
	if _rng.randf() < 0.18:
		_build_park(r, sx, sz, span)
		return
	# split the block into lots
	var lots: Array[Rect2i] = [Rect2i(sx, sz, span, span)]
	for i in _rng.randi_range(1, 3):
		var lot: Rect2i = lots.pop_at(_rng.randi() % lots.size())
		var horizontal := lot.size.x >= lot.size.y
		var length := lot.size.x if horizontal else lot.size.y
		if length < 8:
			lots.append(lot)
			continue
		var cut := _rng.randi_range(4, length - 4)
		if horizontal:
			lots.append(Rect2i(lot.position.x, lot.position.y, cut, lot.size.y))
			lots.append(Rect2i(lot.position.x + cut, lot.position.y, lot.size.x - cut, lot.size.y))
		else:
			lots.append(Rect2i(lot.position.x, lot.position.y, lot.size.x, cut))
			lots.append(Rect2i(lot.position.x, lot.position.y + cut, lot.size.x, lot.size.y - cut))
	for lot in lots:
		var base := lerpf(26.0, 6.0, dist)
		var bricks := int(clampf(base * _rng.randf_range(0.5, 1.3), 3.0, 34.0))
		_build_building(r, lot.position.x + 1, lot.position.y + 1, lot.size.x - 2, lot.size.y - 2, bricks)


func _build_building(r: Node3D, sx: int, sz: int, w: int, d: int, bricks: int) -> void:
	if w < 2 or d < 2:
		return
	_claim(sx, sz, w, d)
	var mb := MeshBuilder.new()
	var origin := _stud_corner(sx, sz) + Vector3(w * PITCH * 0.5, 0, d * PITCH * 0.5)
	var hw := w * PITCH * 0.5
	var hd := d * PITCH * 0.5
	var height := bricks * BRICK
	var roof := Color(0.3, 0.3, 0.32, 0.0)
	var trim := Color(0.8, 0.78, 0.72, 0.0)
	var wall := Color(1, 1, 1, 1)
	var tiered := bricks > 14 and w >= 6 and d >= 6 and _rng.randf() < 0.65
	var top_hw := hw
	var top_hd := hd
	if tiered:
		var h1 := int(bricks * _rng.randf_range(0.45, 0.65)) * BRICK
		mb.add_box(Vector3(-hw, 0, -hd), Vector3(hw, h1, hd), wall)
		mb.add_box(Vector3(-hw - 0.0008, h1, -hd - 0.0008), Vector3(hw + 0.0008, h1 + PLATE, hd + 0.0008), trim)
		top_hw = hw - PITCH
		top_hd = hd - PITCH
		mb.add_box(Vector3(-top_hw, h1 + PLATE, -top_hd), Vector3(top_hw, height, top_hd), wall)
		_add_studs(mb, -hw, -hd, w, d, h1 + PLATE, trim, true)
	else:
		mb.add_box(Vector3(-hw, 0, -hd), Vector3(hw, height, hd), wall)
	mb.add_box(Vector3(-top_hw, height, -top_hd), Vector3(top_hw, height + PLATE, top_hd), roof)
	_add_studs(mb, -top_hw, -top_hd, int(round(top_hw * 2.0 / PITCH)), int(round(top_hd * 2.0 / PITCH)), height + PLATE, roof, false)
	# door on a random facade
	var door := Color(0.12, 0.07, 0.04, 0.0)
	mb.add_box(Vector3(-PITCH, 0, hd), Vector3(PITCH, BRICK * 2.0, hd + 0.0008), door)
	if _rng.randf() < 0.4:
		# chimney
		var cx := _rng.randf_range(-top_hw + PITCH, top_hw - PITCH * 2)
		mb.add_box(Vector3(cx, height + PLATE, -top_hd + PITCH), Vector3(cx + PITCH, height + PLATE + BRICK * 2.0, -top_hd + PITCH * 2.0), Color(0.45, 0.1, 0.07, 0.0))
	var color: Color = PALETTE[_rng.randi() % PALETTE.size()]
	var mi := _make_building_instance(r, mb, color, height + PLATE, _rng.randf() * TAU)
	mi.position = origin


func _build_clock_tower(r: Node3D, sx: int, sz: int) -> void:
	_claim(sx, sz, 6, 6)
	var mb := MeshBuilder.new()
	var hw := 3 * PITCH
	var height := 40 * BRICK
	mb.add_box(Vector3(-hw, 0, -hw), Vector3(hw, height, hw), Color(1, 1, 1, 1))
	var trim := Color(0.8, 0.78, 0.72, 0.0)
	mb.add_box(Vector3(-hw - 0.001, height, -hw - 0.001), Vector3(hw + 0.001, height + PLATE, hw + 0.001), trim)
	# clock faces on all four sides
	var face := Color(0.9, 0.88, 0.8, 0.0)
	var fy := height - BRICK * 4.0
	mb.add_box(Vector3(-PITCH * 1.5, fy - PITCH * 1.5, hw), Vector3(PITCH * 1.5, fy + PITCH * 1.5, hw + 0.0008), face)
	mb.add_box(Vector3(-PITCH * 1.5, fy - PITCH * 1.5, -hw - 0.0008), Vector3(PITCH * 1.5, fy + PITCH * 1.5, -hw), face)
	mb.add_box(Vector3(hw, fy - PITCH * 1.5, -PITCH * 1.5), Vector3(hw + 0.0008, fy + PITCH * 1.5, PITCH * 1.5), face)
	mb.add_box(Vector3(-hw - 0.0008, fy - PITCH * 1.5, -PITCH * 1.5), Vector3(-hw, fy + PITCH * 1.5, PITCH * 1.5), face)
	# Hands: alpha 0.5 = hour, 0.25 = minute; brick_city.gdshader turns them.
	mb.add_box(Vector3(-0.0005, fy, hw + 0.0008), Vector3(0.0005, fy + PITCH * 0.8, hw + 0.0012), Color(0.05, 0.05, 0.05, 0.5))
	mb.add_box(Vector3(-0.0004, fy, hw + 0.0012), Vector3(0.0004, fy + PITCH * 1.2, hw + 0.0016), Color(0.05, 0.05, 0.05, 0.25))
	# spire
	var spire := Color(0.25, 0.35, 0.3, 0.0)
	mb.add_cylinder(Vector3(0, height + PLATE, 0), hw * 0.95, BRICK * 8.0, spire, 4, 0.0)
	var mi := _make_building_instance(r, mb, Color(0.52, 0.44, 0.32), height + BRICK * 8.0, 1.3)
	mi.position = _stud_corner(sx, sz) + Vector3(hw, 0, hw)
	mi.name = "ClockTower"
	mi.set_instance_shader_parameter(&"hand_pivot_y", fy)
	_tower = mi


func _build_park(r: Node3D, sx: int, sz: int, span: int) -> void:
	var mb := MeshBuilder.new()
	var trunk := Color(0.3, 0.18, 0.08, 0.0)
	var leaves := Color(0.1, 0.3, 0.1, 0.0)
	var path := Color(0.7, 0.65, 0.5, 0.0)
	var half := span * PITCH * 0.5
	var off := Vector3(-half, 0, -half)
	# a diagonal path of tan tiles
	for i in span - 1:
		var p := off + Vector3(i * PITCH, 0, i * PITCH)
		mb.add_box(p, p + Vector3(PITCH * 2, PLATE, PITCH * 2), path)
	for k in _rng.randi_range(4, 8):
		var tx := _rng.randi_range(1, span - 2)
		var tz := _rng.randi_range(1, span - 2)
		if absi(tx - tz) < 3:
			continue
		var base := off + Vector3((tx + 0.5) * PITCH, 0, (tz + 0.5) * PITCH)
		mb.add_cylinder(base, PITCH * 0.3, BRICK * 2.0, trunk, 6)
		var s := _rng.randf_range(0.8, 1.3)
		mb.add_cylinder(base + Vector3(0, BRICK * 2.0, 0), PITCH * 1.6 * s, BRICK * 2.5 * s, leaves, 8, PITCH * 0.6 * s)
		mb.add_cylinder(base + Vector3(0, BRICK * 4.0 * s, 0), PITCH * 1.1 * s, BRICK * 2.0 * s, leaves, 8, 0.0)
	var mi := _make_building_instance(r, mb, Color(0.1, 0.3, 0.1), BRICK * 6.0, _rng.randf() * TAU)
	mi.position = _stud_corner(sx, sz) + Vector3(half, 0, half)
	mi.name = "Park"


func _add_studs(mb: MeshBuilder, x0: float, z0: float, nx: int, nz: int, y: float, color: Color, rim_only: bool) -> void:
	for i in nx:
		for j in nz:
			if rim_only and i > 0 and j > 0 and i < nx - 1 and j < nz - 1:
				continue
			var c := Vector3(x0 + (i + 0.5) * PITCH, y, z0 + (j + 0.5) * PITCH)
			mb.add_cylinder(c, STUD_R, STUD_H, color, 8)


func _make_building_instance(r: Node3D, mb: MeshBuilder, color: Color, height: float, phase: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mb.build()
	mi.material_override = _brick_mat
	r.add_child(mi)
	mi.set_instance_shader_parameter(&"brick_color", color)
	mi.set_instance_shader_parameter(&"building_height", height)
	mi.set_instance_shader_parameter(&"phase_offset", phase)
	mi.set_instance_shader_parameter(&"window_seed", _rng.randf() * 100.0)
	_buildings.append(mi)
	_growth[mi] = [1.0, 1.0]
	return mi


func _build_baseplate_studs(r: Node3D, mat: Material) -> void:
	var stud := CylinderMesh.new()
	stud.top_radius = STUD_R
	stud.bottom_radius = STUD_R
	stud.height = STUD_H
	stud.radial_segments = 10
	stud.rings = 1
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = stud
	mm.instance_count = _free_studs.size()
	var i := 0
	for key: Vector2i in _free_studs:
		var p := _stud_corner(key.x, key.y) + Vector3(PITCH * 0.5, STUD_H * 0.5, PITCH * 0.5)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, p))
		i += 1
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "BaseplateStuds"
	mmi.multimesh = mm
	mmi.material_override = mat
	r.add_child(mmi)


# --- Alive (Milestone 4) ------------------------------------------------------------

## Tiny headlights on the roads: one MultiMesh, moved entirely in the shader.
func _build_car_lights(r: Node3D) -> void:
	var box := BoxMesh.new()
	box.size = Vector3(0.0028, 0.0016, 0.0036)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = box
	mm.instance_count = CAR_LIGHTS
	var cells_x := studs_x / CELL
	var cells_z := studs_z / CELL
	var len_z := studs_z * PITCH
	var len_x := studs_x * PITCH
	for i in CAR_LIGHTS:
		var along_z := i % 2 == 0
		var dir := 1.0 if _rng.randf() < 0.5 else -1.0
		var lane := (PITCH * 0.9) * (1.0 if dir > 0.0 else -1.0)
		var origin: Vector3
		var basis := Basis.IDENTITY
		var length := len_z
		if along_z:
			var col := _rng.randi_range(1, maxi(1, cells_x - 1))
			origin = _stud_corner(col * CELL, 0) + Vector3(lane, PLATE * 2.0, 0)
			if dir < 0.0:
				origin.z += len_z
		else:
			var row := _rng.randi_range(1, maxi(1, cells_z - 1))
			origin = _stud_corner(0, row * CELL) + Vector3(0, PLATE * 2.0, lane)
			basis = Basis(Vector3.UP, PI * 0.5)
			length = len_x
			if dir < 0.0:
				origin.x += len_x
		mm.set_instance_transform(i, Transform3D(basis, origin))
		mm.set_instance_custom_data(i, Color(length, _rng.randf_range(0.6, 1.4), _rng.randf(), dir))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "CarLights"
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = LIGHTS_SHADER
	mmi.material_override = mat
	r.add_child(mmi)


func _process(delta: float) -> void:
	if not is_runtime() or _tower == null or not is_instance_valid(_tower):
		return
	var d := PerceptionDirector.current
	var city := d.fx("city") if d else 0.0
	_brick_mat.set_shader_parameter(&"tower_world", _tower.global_position)
	# The tower clock: real time until the watch, then backwards in lurches.
	if GameState.watch_active:
		_hand_offset -= delta * (90.0 + 2400.0 * maxf(0.0, sin(Time.get_ticks_msec() / 1100.0)) * city)
	var t := Time.get_time_dict_from_system()
	var secs: float = t.hour * 3600.0 + t.minute * 60.0 + t.second + _hand_offset
	_tower.set_instance_shader_parameter(&"minute_angle", TAU * fposmod(secs / 3600.0, 1.0))
	_tower.set_instance_shader_parameter(&"hour_angle", TAU * fposmod(secs / 43200.0, 1.0))
	# Murmur: only once alive, only up close (the 3D attenuation does the rest).
	if _murmur:
		_murmur.volume_db = lerpf(-60.0, -18.0, clampf(city, 0.0, 1.0)) if city > 0.02 else -80.0
	observed = _is_observed()
	_rearrange(delta, city)


func _is_observed() -> bool:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return false
	var to := global_position + Vector3(0, 0.12, 0) - cam.global_position
	if to.length() > 9.0:
		return false
	return to.normalized().dot(-cam.global_transform.basis.z) > UNSEEN_COS


## While nobody is looking, the skyline changes. Growth only moves while
## unobserved, so the change is never seen happening.
func _rearrange(delta: float, city: float) -> void:
	if city < 0.15 or _buildings.is_empty():
		return
	if observed:
		return
	for mi: MeshInstance3D in _growth:
		var g: Array = _growth[mi]
		if not is_equal_approx(g[0], g[1]):
			g[0] = move_toward(g[0], g[1], delta * 0.6)
			mi.set_instance_shader_parameter(&"growth", g[0])
	_tower.rotation.y = rotate_toward(_tower.rotation.y, _tower_yaw_target, delta * 1.5)
	_rearrange_in -= delta
	if _rearrange_in > 0.0:
		return
	_rearrange_in = lerpf(9.0, 3.0, clampf(city, 0.0, 1.0)) * _rng.randf_range(0.7, 1.3)
	rearrangements += 1
	for k in _rng.randi_range(2, 4):
		var mi := _buildings[_rng.randi() % _buildings.size()]
		if mi == _tower:
			continue
		_growth[mi][1] = clampf(_rng.randf_range(0.55, 1.6) * lerpf(1.0, 1.15, city), 0.5, 1.8)
	if _rng.randf() < 0.35:
		_tower_yaw_target += PI * 0.5 * (1.0 if _rng.randf() < 0.5 else -1.0)


## Skyline signature for tests: sum of current growth values + tower yaw.
func skyline_signature() -> float:
	var s := _tower.rotation.y if _tower else 0.0
	for mi: MeshInstance3D in _growth:
		s += float(_growth[mi][0]) * (1.0 + _buildings.find(mi) * 0.01)
	return s
