@tool
class_name RoomShell
extends ProcProp
## Walls, floor, ceiling, doorway + corridor, window opening, wainscoting,
## mouldings and rug of the Victorian bedroom. Interior spans
## x [-HALF_W, HALF_W], z [-HALF_D, HALF_D], y [0, HEIGHT].


func _init() -> void:
	perceived_scale_weight = 0.0 # architecture: its size never wavers

const HALF_W := 3.0
const HALF_D := 2.5
const HEIGHT := 3.4
const T := 0.2
const DOOR_Z0 := 0.7
const DOOR_Z1 := 1.7
const DOOR_H := 2.2
const WIN_X0 := 0.6
const WIN_X1 := 1.8
const WIN_Y0 := 0.9
const WIN_Y1 := 2.5
const CORR_END := 6.0
const CORR_H := 2.4
const WAINSCOT_H := 0.85


func _build(r: Node3D) -> void:
	var paper := MatLib.get_mat(&"wallpaper")
	var plaster := MatLib.get_mat(&"plaster")
	var floor_mat := MatLib.get_mat(&"floor")

	# Floor and ceiling (room + corridor).
	ProcGeo.subdivide(ProcGeo.box_minmax(r, Vector3(-HALF_W - T, -0.1, -HALF_D - T), Vector3(HALF_W + T, 0, HALF_D + T), floor_mat, true), 3.0)
	var ceiling := ProcGeo.box_minmax(r, Vector3(-HALF_W - T, HEIGHT, -HALF_D - T), Vector3(HALF_W + T, HEIGHT + 0.1, HALF_D + T), MatLib.get_mat(&"plaster_ceiling"), true)
	ProcGeo.subdivide(ceiling, 3.0)
	ProcGeo.box_minmax(r, Vector3(HALF_W + T, -0.1, DOOR_Z0 - T), Vector3(CORR_END + T, 0, DOOR_Z1 + T), floor_mat, true)
	ProcGeo.box_minmax(r, Vector3(HALF_W + T, CORR_H, DOOR_Z0 - T), Vector3(CORR_END + T, CORR_H + 0.1, DOOR_Z1 + T), plaster, true)

	# North wall with window opening.
	_wall(r, Vector3(-HALF_W - T, 0, -HALF_D - T), Vector3(WIN_X0, HEIGHT, -HALF_D), paper)
	_wall(r, Vector3(WIN_X1, 0, -HALF_D - T), Vector3(HALF_W + T, HEIGHT, -HALF_D), paper)
	_wall(r, Vector3(WIN_X0, 0, -HALF_D - T), Vector3(WIN_X1, WIN_Y0, -HALF_D), paper)
	_wall(r, Vector3(WIN_X0, WIN_Y1, -HALF_D - T), Vector3(WIN_X1, HEIGHT, -HALF_D), paper)
	# South and west walls.
	_wall(r, Vector3(-HALF_W - T, 0, HALF_D), Vector3(HALF_W + T, HEIGHT, HALF_D + T), paper)
	_wall(r, Vector3(-HALF_W - T, 0, -HALF_D), Vector3(-HALF_W, HEIGHT, HALF_D), paper)
	# East wall with doorway.
	_wall(r, Vector3(HALF_W, 0, -HALF_D), Vector3(HALF_W + T, HEIGHT, DOOR_Z0), paper)
	_wall(r, Vector3(HALF_W, 0, DOOR_Z1), Vector3(HALF_W + T, HEIGHT, HALF_D), paper)
	_wall(r, Vector3(HALF_W, DOOR_H, DOOR_Z0), Vector3(HALF_W + T, HEIGHT, DOOR_Z1), paper)

	# Corridor.
	_wall(r, Vector3(HALF_W + T, 0, DOOR_Z0 - T), Vector3(CORR_END, CORR_H, DOOR_Z0), paper)
	_wall(r, Vector3(HALF_W + T, 0, DOOR_Z1), Vector3(CORR_END, CORR_H, DOOR_Z1 + T), paper)
	_wall(r, Vector3(CORR_END, 0, DOOR_Z0 - T), Vector3(CORR_END + T, CORR_H, DOOR_Z1 + T), paper)
	_build_end_door(r)

	_build_wainscot(r)
	_build_mouldings(r)

	# Rug and ceiling rose.
	ProcGeo.plane(r, Vector2(3.0, 2.2), Vector3(0.2, 0.006, -0.2), MatLib.get_mat(&"rug"))
	ProcGeo.cylinder(r, 0.28, 0.04, Vector3(0, HEIGHT - 0.02, 0), plaster, Vector3.ZERO, 24)
	ProcGeo.cylinder(r, 0.12, 0.08, Vector3(0, HEIGHT - 0.06, 0), plaster, Vector3.ZERO, 16)


func _wall(r: Node3D, from: Vector3, to: Vector3, mat: Material) -> void:
	# Subdivided so the walls can breathe as a membrane (psy_room.gdshaderinc).
	ProcGeo.subdivide(ProcGeo.box_minmax(r, from, to, mat, true), 4.0)


func _build_end_door(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"mahogany_y")
	var x := CORR_END - 0.04
	ProcGeo.box_minmax(r, Vector3(x, 0, DOOR_Z0 + 0.05), Vector3(CORR_END, 2.05, DOOR_Z1 - 0.05), wood)
	# panels
	for zc: float in [DOOR_Z0 + 0.3, DOOR_Z1 - 0.3]:
		ProcGeo.box(r, Vector3(0.02, 0.7, 0.3), Vector3(x - 0.005, 1.45, zc), wood)
		ProcGeo.box(r, Vector3(0.02, 0.6, 0.3), Vector3(x - 0.005, 0.5, zc), wood)
	ProcGeo.sphere(r, 0.03, Vector3(x - 0.05, 1.0, DOOR_Z1 - 0.15), MatLib.get_mat(&"brass"))
	# light leaking under the door
	ProcGeo.box_minmax(r, Vector3(x - 0.012, 0.0, DOOR_Z0 + 0.08), Vector3(x - 0.008, 0.012, DOOR_Z1 - 0.08), MatLib.get_mat(&"door_glow"))
	var leak := add_light(r, Vector3(x - 0.15, 0.05, (DOOR_Z0 + DOOR_Z1) * 0.5), Color(1.0, 0.8, 0.55), 0.35, 1.6, false, 0.15, 2.0)
	leak.light_volumetric_fog_energy = 2.0
	add_interactable(r, Vector3(0.2, 2.0, 0.9), Vector3(x - 0.1, 1.0, (DOOR_Z0 + DOOR_Z1) * 0.5),
			"Try the door",
			"Locked. Someone is breathing on the other side.",
			"The handle is warm. It breathes when you do.")


func _build_wainscot(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"mahogany")
	var wood_z := MatLib.get_mat(&"mahogany_z")
	var wood_y := MatLib.get_mat(&"mahogany_y")
	var th := 0.025
	# North (z = -HALF_D) and south (z = HALF_D) runs along X.
	for side: float in [-1.0, 1.0]:
		var z: float = side * HALF_D - side * th * 0.5
		ProcGeo.box(r, Vector3(HALF_W * 2.0, WAINSCOT_H, th), Vector3(0, WAINSCOT_H * 0.5, z), wood)
		ProcGeo.box(r, Vector3(HALF_W * 2.0, 0.05, 0.05), Vector3(0, WAINSCOT_H, side * HALF_D - side * 0.025), wood)
		ProcGeo.box(r, Vector3(HALF_W * 2.0, 0.16, 0.04), Vector3(0, 0.08, side * HALF_D - side * 0.02), wood)
		var sx := -HALF_W + 0.3
		while sx < HALF_W:
			ProcGeo.box(r, Vector3(0.06, WAINSCOT_H - 0.2, 0.035), Vector3(sx, WAINSCOT_H * 0.5 + 0.05, side * HALF_D - side * 0.0275), wood_y)
			sx += 0.6
	# West run along Z.
	var xw := -HALF_W + th * 0.5
	ProcGeo.box(r, Vector3(th, WAINSCOT_H, HALF_D * 2.0), Vector3(xw, WAINSCOT_H * 0.5, 0), wood_z)
	ProcGeo.box(r, Vector3(0.05, 0.05, HALF_D * 2.0), Vector3(-HALF_W + 0.025, WAINSCOT_H, 0), wood_z)
	ProcGeo.box(r, Vector3(0.04, 0.16, HALF_D * 2.0), Vector3(-HALF_W + 0.02, 0.08, 0), wood_z)
	# East runs, interrupted by the doorway.
	for seg: Vector2 in [Vector2(-HALF_D, DOOR_Z0), Vector2(DOOR_Z1, HALF_D)]:
		var length: float = seg.y - seg.x
		var zc: float = (seg.x + seg.y) * 0.5
		ProcGeo.box(r, Vector3(th, WAINSCOT_H, length), Vector3(HALF_W - th * 0.5, WAINSCOT_H * 0.5, zc), wood_z)
		ProcGeo.box(r, Vector3(0.05, 0.05, length), Vector3(HALF_W - 0.025, WAINSCOT_H, zc), wood_z)
		ProcGeo.box(r, Vector3(0.04, 0.16, length), Vector3(HALF_W - 0.02, 0.08, zc), wood_z)
	# Door architrave.
	ProcGeo.box(r, Vector3(0.04, DOOR_H + 0.1, 0.1), Vector3(HALF_W - 0.02, (DOOR_H + 0.1) * 0.5, DOOR_Z0 - 0.05), wood_y)
	ProcGeo.box(r, Vector3(0.04, DOOR_H + 0.1, 0.1), Vector3(HALF_W - 0.02, (DOOR_H + 0.1) * 0.5, DOOR_Z1 + 0.05), wood_y)
	ProcGeo.box(r, Vector3(0.04, 0.12, DOOR_Z1 - DOOR_Z0 + 0.2), Vector3(HALF_W - 0.02, DOOR_H + 0.06, (DOOR_Z0 + DOOR_Z1) * 0.5), wood_z)


func _build_mouldings(r: Node3D) -> void:
	var plaster := MatLib.get_mat(&"plaster")
	var y := HEIGHT - 0.06
	ProcGeo.box(r, Vector3(HALF_W * 2.0, 0.12, 0.1), Vector3(0, y, -HALF_D + 0.05), plaster)
	ProcGeo.box(r, Vector3(HALF_W * 2.0, 0.12, 0.1), Vector3(0, y, HALF_D - 0.05), plaster)
	ProcGeo.box(r, Vector3(0.1, 0.12, HALF_D * 2.0), Vector3(-HALF_W + 0.05, y, 0), plaster)
	ProcGeo.box(r, Vector3(0.1, 0.12, HALF_D * 2.0), Vector3(HALF_W - 0.05, y, 0), plaster)
	# picture rail
	var wood := MatLib.get_mat(&"mahogany")
	var wood_z := MatLib.get_mat(&"mahogany_z")
	var py := 2.75
	ProcGeo.box(r, Vector3(HALF_W * 2.0, 0.03, 0.025), Vector3(0, py, -HALF_D + 0.0125), wood)
	ProcGeo.box(r, Vector3(HALF_W * 2.0, 0.03, 0.025), Vector3(0, py, HALF_D - 0.0125), wood)
	ProcGeo.box(r, Vector3(0.025, 0.03, HALF_D * 2.0), Vector3(-HALF_W + 0.0125, py, 0), wood_z)
