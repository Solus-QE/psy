@tool
class_name DeskTelephone
extends ProcProp
## Antique brass-and-bakelite rotary telephone on a slim mahogany stand.
## Lets the player answer incoming calls or dial the crossed switchboard line
## directly at any point to describe another imagined memory.

var _bell_left: MeshInstance3D
var _interactable: Interactable
var _phone: Node


func _build(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"mahogany")
	var wood_y := MatLib.get_mat(&"mahogany_y")
	var brass := MatLib.get_mat(&"brass")
	var black := MatLib.get_mat(&"black")
	var dial := MatLib.get_mat(&"clock_face")

	# Slim tall stand
	var stand_h := 0.78
	ProcGeo.box(r, Vector3(0.36, 0.03, 0.36), Vector3(0, stand_h - 0.015, 0), wood)
	ProcGeo.box(r, Vector3(0.32, 0.06, 0.32), Vector3(0, stand_h - 0.06, 0), wood)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			ProcGeo.cylinder(r, 0.018, stand_h - 0.08, Vector3(sx * 0.13, (stand_h - 0.08) * 0.5, sz * 0.13), wood_y, Vector3.ZERO, 8, 0.014)

	# Rotary telephone housing + cradle + bells + handset
	var y := stand_h
	ProcGeo.box(r, Vector3(0.18, 0.07, 0.17), Vector3(0, y + 0.035, 0), black)
	ProcGeo.box(r, Vector3(0.15, 0.04, 0.12), Vector3(0, y + 0.085, -0.02), black)
	# Rotary dial inclined forward (+Z)
	ProcGeo.cylinder(r, 0.046, 0.014, Vector3(0, y + 0.072, 0.055), brass, Vector3(48, 0, 0), 16)
	ProcGeo.cylinder(r, 0.034, 0.016, Vector3(0, y + 0.075, 0.058), dial, Vector3(48, 0, 0), 16)
	# Cradle forks + receiver handset
	for sx: float in [-1.0, 1.0]:
		ProcGeo.cylinder(r, 0.009, 0.055, Vector3(sx * 0.045, y + 0.125, -0.02), brass, Vector3.ZERO, 8)
	ProcGeo.cylinder(r, 0.016, 0.22, Vector3(0, y + 0.155, -0.02), black, Vector3(0, 0, 90), 10)
	for sx: float in [-1.0, 1.0]:
		ProcGeo.cylinder(r, 0.032, 0.045, Vector3(sx * 0.10, y + 0.142, -0.02), black, Vector3(0, 0, 22 * sx), 12)
	# Brass bell cups at front corners
	_bell_left = ProcGeo.sphere(r, 0.026, Vector3(-0.06, y + 0.08, 0.02), brass, Vector3(1, 0.65, 1), 10)
	ProcGeo.sphere(r, 0.026, Vector3(0.06, y + 0.08, 0.02), brass, Vector3(1, 0.65, 1), 10)

	if is_runtime():
		ProcGeo.static_box(r, Vector3(0.36, stand_h + 0.16, 0.36), Vector3(0, (stand_h + 0.16) * 0.5, 0))
	_interactable = add_interactable(r, Vector3(0.34, 0.35, 0.34), Vector3(0, y + 0.12, 0.02),
			"Pick up the telephone", "")
	if _interactable:
		_interactable.interacted.connect(_on_interacted)


func _on_interacted(_by: Node) -> void:
	var p := _get_telephony()
	if p and p.has_method("dial_from_room"):
		if not p.call("dial_from_room"):
			GameState.narrate("Only static drifts from the earpiece, like wind across wire.", 3.5)
	else:
		GameState.narrate("A cold dial tone hums faintly behind the plastic.", 3.5)


func _get_telephony() -> Node:
	if is_instance_valid(_phone):
		return _phone
	if not is_inside_tree():
		return null
	_phone = get_tree().root.find_child("Telephony", true, false)
	return _phone


func _process(_delta: float) -> void:
	if Engine.is_editor_hint() or not is_inside_tree():
		return
	var p := _get_telephony()
	if _interactable and p:
		var st := int(p.get("state"))
		# State.RINGING == 1
		_interactable.prompt = "Answer the telephone" if st == 1 else "Pick up the telephone"
