class_name Wristwatch
extends Node3D
## First-person wristwatch viewmodel (child of the camera).
## Q raises/lowers it; E while raised winds it, which starts the
## altered-perception sequence via GameState.activate_watch().

signal raised_changed(is_raised: bool)
signal wound

const RAISED_POS := Vector3(0.075, -0.105, -0.3)
const LOWERED_POS := Vector3(0.2, -0.5, -0.2)
const WIND_DURATION := 2.4

var raised: bool = false
var winding: bool = false

var _dial: Node3D
var _hour: Node3D
var _minute: Node3D
var _second: Node3D
var _crown: Node3D
var _light: OmniLight3D
var _tick: AudioStreamPlayer
var _wind_sound: AudioStreamPlayer
var _tween: Tween
var _base_secs: float = 0.0
var _offset: float = 0.0
var _spin: float = 0.0
var _last_second: int = -1


func _ready() -> void:
	_build()
	position = LOWERED_POS
	visible = false
	var t := Time.get_time_dict_from_system()
	_base_secs = t.hour * 3600.0 + t.minute * 60.0 + t.second
	_tick = AudioStreamPlayer.new()
	_tick.stream = ProcAudio.get_stream(&"watch_tick")
	_tick.volume_db = -18.0
	add_child(_tick)
	_wind_sound = AudioStreamPlayer.new()
	_wind_sound.stream = ProcAudio.get_stream(&"wind_up")
	_wind_sound.volume_db = -8.0
	add_child(_wind_sound)


func _build() -> void:
	var z := (-RAISED_POS).normalized()
	var x := Vector3.UP.cross(z).normalized()
	var y := z.cross(x)
	basis = Basis(x, y, z)

	var skin := MatLib.surface(Color(0.55, 0.4, 0.32), 0.6, 0.0, 0.1, 0.0, 30.0)
	var wool := MatLib.surface(Color(0.06, 0.06, 0.08), 0.95, 0.0, 0.35, 0.0, 60.0)
	var cuff := MatLib.surface(Color(0.7, 0.67, 0.6), 0.9, 0.0, 0.2, 0.0, 40.0)
	var leather := MatLib.surface(Color(0.12, 0.06, 0.03), 0.5, 0.0, 0.4, 0.0, 80.0)
	var gold := MatLib.surface(Color(0.85, 0.65, 0.3), 0.25, 1.0, 0.05, 0.0)
	var face := MatLib.surface(Color(0.86, 0.82, 0.7), 0.5, 0.0, 0.05, 0.0, 80.0)
	var black := MatLib.surface(Color(0.02, 0.02, 0.02), 0.4, 0.0, 0.0, 0.0)
	var red := MatLib.surface(Color(0.5, 0.05, 0.04), 0.4, 0.0, 0.0, 0.0)

	# Forearm runs along the arm node's +X, towards the lower right.
	var arm := ProcGeo.node(self, "Arm", Vector3.ZERO, Vector3(0, 0, -41))
	ProcGeo.cylinder(arm, 0.031, 0.42, Vector3(0.18, 0, -0.033), skin, Vector3(0, 0, -90), 16, 0.036)
	ProcGeo.cylinder(arm, 0.046, 0.34, Vector3(0.28, 0, -0.033), wool, Vector3(0, 0, -90), 16, 0.05)
	ProcGeo.cylinder(arm, 0.044, 0.025, Vector3(0.11, 0, -0.033), cuff, Vector3(0, 0, -90), 16)
	ProcGeo.sphere(arm, 0.05, Vector3(-0.065, 0.0, -0.035), skin, Vector3(1.1, 0.75, 0.85), 14)
	ProcGeo.box(arm, Vector3(0.019, 0.07, 0.072), Vector3(0, 0, -0.033), leather)

	_dial = ProcGeo.node(self, "Dial")
	ProcGeo.cylinder(_dial, 0.019, 0.009, Vector3(0, 0, 0.0045), gold, Vector3(90, 0, 0), 32)
	ProcGeo.cylinder(_dial, 0.0165, 0.001, Vector3(0, 0, 0.0095), face, Vector3(90, 0, 0), 32)
	for i in 12:
		var a := TAU * i / 12.0
		ProcGeo.box(_dial, Vector3(0.0012, 0.0035 if i % 3 == 0 else 0.002, 0.0004),
				Vector3(sin(a) * 0.0135, cos(a) * 0.0135, 0.0101), black, Vector3(0, 0, -rad_to_deg(a)))
	_hour = ProcGeo.node(_dial, "Hour", Vector3(0, 0, 0.0104))
	ProcGeo.box(_hour, Vector3(0.0016, 0.0085, 0.0004), Vector3(0, 0.0035, 0), black)
	_minute = ProcGeo.node(_dial, "Minute", Vector3(0, 0, 0.0108))
	ProcGeo.box(_minute, Vector3(0.0011, 0.0125, 0.0004), Vector3(0, 0.0055, 0), black)
	_second = ProcGeo.node(_dial, "Second", Vector3(0, 0, 0.0112))
	ProcGeo.box(_second, Vector3(0.0005, 0.0145, 0.0003), Vector3(0, 0.005, 0), red)
	ProcGeo.cylinder(_dial, 0.0012, 0.0012, Vector3(0, 0, 0.0114), gold, Vector3(90, 0, 0), 8)
	ProcGeo.cylinder(_dial, 0.0172, 0.0008, Vector3(0, 0, 0.0118), MatLib.shader_mat(MatLib.GLASS, {"room_field": 0.0}), Vector3(90, 0, 0), 32)
	_crown = ProcGeo.node(_dial, "Crown", Vector3(0.0205, 0, 0.0045))
	ProcGeo.cylinder(_crown, 0.0028, 0.005, Vector3.ZERO, gold, Vector3(0, 0, 90), 10)
	for sy: float in [-1.0, 1.0]:
		ProcGeo.box(_dial, Vector3(0.008, 0.006, 0.004), Vector3(0, sy * 0.02, 0.003), gold)

	# The watch rides on the camera: it must not follow the room's warp field.
	for gi in find_children("*", "GeometryInstance3D", true, false):
		var sm := (gi as GeometryInstance3D).material_override as ShaderMaterial
		if sm:
			sm.set_shader_parameter("room_field", 0.0)

	_light = OmniLight3D.new()
	_light.position = Vector3(-0.02, 0.06, 0.12)
	_light.light_color = Color(1.0, 0.85, 0.65)
	_light.light_energy = 0.25
	_light.omni_range = 0.45
	_light.light_cull_mask = 0xFFFFF
	add_child(_light)


func _process(delta: float) -> void:
	if not visible:
		return
	if GameState.watch_active and not winding:
		# Time no longer behaves: the watch runs backwards in lurches.
		_offset -= delta * (2.0 + 30.0 * maxf(0.0, sin(Time.get_ticks_msec() / 900.0)))
	_offset += _spin * delta
	var secs := _base_secs + Time.get_ticks_msec() / 1000.0 + _offset
	var whole := floori(secs)
	_second.rotation.z = -TAU * fposmod(float(whole), 60.0) / 60.0
	_minute.rotation.z = -TAU * fposmod(secs / 60.0, 60.0) / 60.0
	_hour.rotation.z = -TAU * fposmod(secs / 3600.0, 12.0) / 12.0
	if whole != _last_second:
		_last_second = whole
		if raised and _spin < 1.0:
			_tick.play()


func toggle() -> void:
	set_raised(not raised)


func set_raised(value: bool) -> void:
	if winding or value == raised:
		return
	raised = value
	if _tween:
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if raised:
		visible = true
		_tween.tween_property(self, "position", RAISED_POS, 0.35)
	else:
		_tween.tween_property(self, "position", LOWERED_POS, 0.3)
		_tween.tween_callback(func() -> void: visible = false)
	raised_changed.emit(raised)


func can_wind() -> bool:
	return raised and not winding and not GameState.watch_active and GameState.phase == GameState.Phase.NORMAL


func get_prompt() -> String:
	return "[E] Wind the watch" if can_wind() else ""


## Wind the crown; the hands spin out of control, then perception shifts.
func wind() -> void:
	if not can_wind():
		return
	winding = true
	_wind_sound.play()
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(_crown, "rotation:x", TAU * 6.0, WIND_DURATION * 0.6)
	tw.tween_property(self, "_spin", 4000.0, WIND_DURATION).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	tw.tween_property(self, "position", RAISED_POS + Vector3(0, 0.02, 0.06), WIND_DURATION)
	await tw.finished
	_spin = 0.0
	winding = false
	GameState.activate_watch()
	GameState.narrate("The hands won't stop turning. Backwards.", 4.0)
	wound.emit()
	var back := create_tween()
	back.tween_property(self, "position", RAISED_POS, 0.6)
