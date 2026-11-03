@tool
class_name GrandfatherClock
extends ProcProp
## Longcase clock: real-time hands and a pendulum synced to its tick. After
## the watch is wound it loses its grip on time. Local front faces +Z.

var _pendulum: Node3D
var _hour: Node3D
var _minute: Node3D
var _ticker: ClockTicker
var _drift: float = 0.0
var _base_secs: float = 0.0


func _build(r: Node3D) -> void:
	var wood := MatLib.get_mat(&"mahogany_y")
	var wood_x := MatLib.get_mat(&"mahogany")
	var brass := MatLib.get_mat(&"brass")
	var black := MatLib.get_mat(&"black")
	ProcGeo.box(r, Vector3(0.56, 0.5, 0.33), Vector3(0, 0.25, 0), wood)
	ProcGeo.box(r, Vector3(0.6, 0.05, 0.36), Vector3(0, 0.52, 0), wood_x)
	ProcGeo.box(r, Vector3(0.44, 1.18, 0.26), Vector3(0, 1.13, -0.01), wood)
	ProcGeo.box(r, Vector3(0.24, 0.8, 0.008), Vector3(0, 1.1, 0.124), MatLib.get_mat(&"glass"))
	ProcGeo.box(r, Vector3(0.3, 0.86, 0.02), Vector3(0, 1.1, 0.11), wood)
	ProcGeo.box(r, Vector3(0.6, 0.05, 0.36), Vector3(0, 1.74, 0), wood_x)
	ProcGeo.box(r, Vector3(0.54, 0.56, 0.32), Vector3(0, 2.02, 0), wood)
	ProcGeo.box(r, Vector3(0.62, 0.1, 0.36), Vector3(0, 2.35, 0), wood_x)
	for sx: float in [-1.0, 0.0, 1.0]:
		ProcGeo.sphere(r, 0.035, Vector3(sx * 0.25, 2.44, 0.05), brass)
	# pendulum (behind the trunk glass, so the trunk interior must be dark)
	ProcGeo.box(r, Vector3(0.22, 0.84, 0.01), Vector3(0, 1.1, 0.03), MatLib.get_mat(&"soot"))
	_pendulum = ProcGeo.node(r, "Pendulum", Vector3(0, 1.62, 0.07))
	ProcGeo.box(_pendulum, Vector3(0.012, 0.62, 0.005), Vector3(0, -0.31, 0), brass)
	ProcGeo.cylinder(_pendulum, 0.065, 0.012, Vector3(0, -0.64, 0), brass, Vector3(90, 0, 0), 20)
	# dial
	var face_z := 0.165
	ProcGeo.cylinder(r, 0.185, 0.012, Vector3(0, 2.02, face_z), brass, Vector3(90, 0, 0), 28)
	ProcGeo.cylinder(r, 0.17, 0.01, Vector3(0, 2.02, face_z + 0.004), MatLib.get_mat(&"clock_face"), Vector3(90, 0, 0), 28)
	for i in 12:
		var a := TAU * i / 12.0
		ProcGeo.box(r, Vector3(0.008, 0.028 if i % 3 == 0 else 0.016, 0.002),
				Vector3(sin(a) * 0.145, 2.02 + cos(a) * 0.145, face_z + 0.01), black, Vector3(0, 0, -rad_to_deg(a)))
	_hour = ProcGeo.node(r, "HourHand", Vector3(0, 2.02, face_z + 0.012))
	ProcGeo.box(_hour, Vector3(0.012, 0.09, 0.003), Vector3(0, 0.035, 0), black)
	_minute = ProcGeo.node(r, "MinuteHand", Vector3(0, 2.02, face_z + 0.015))
	ProcGeo.box(_minute, Vector3(0.008, 0.14, 0.003), Vector3(0, 0.055, 0), black)
	ProcGeo.sphere(r, 0.01, Vector3(0, 2.02, face_z + 0.018), brass)
	if is_runtime():
		ProcGeo.static_box(r, Vector3(0.6, 2.45, 0.36), Vector3(0, 1.22, 0))
		_ticker = ClockTicker.new()
		_ticker.name = "Ticker"
		_ticker.position = Vector3(0, 1.4, 0.15)
		r.add_child(_ticker)
		_ticker.volume_db = -6.0
		var t := Time.get_time_dict_from_system()
		_base_secs = t.hour * 3600.0 + t.minute * 60.0 + t.second
	add_interactable(r, Vector3(0.5, 0.6, 0.2), Vector3(0, 1.9, 0.2), "Listen to the clock",
			"It's later than it should be.",
			"The pendulum still swings, but it no longer keeps your time.")
	_update_hands()


func _process(delta: float) -> void:
	if not is_runtime() or _pendulum == null:
		return
	if GameState.watch_active:
		_drift -= delta * (40.0 + 300.0 * GameState.perception_target)
	_pendulum.rotation.z = 0.13 * (_ticker.swing() if _ticker else 0.0)
	_update_hands()


func _update_hands() -> void:
	if _hour == null:
		return
	var secs := _base_secs + Time.get_ticks_msec() / 1000.0 + _drift
	var minutes := fposmod(secs / 60.0, 60.0)
	var hours := fposmod(secs / 3600.0, 12.0)
	_minute.rotation.z = -TAU * minutes / 60.0
	_hour.rotation.z = -TAU * hours / 12.0
