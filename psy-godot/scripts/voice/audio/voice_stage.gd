class_name VoiceStage
extends Node3D
## Where the voices are heard. Each line gets its own 3D player placed
## relative to the listener according to the persona (at the ear, behind,
## circling, far off in the dark, inside the grandfather clock...) and routed
## through the voice buses. Three lanes control overlap:
##   phone       one at a time, not positional, telephone bus
##   foreground  `max_foreground` at once; one more may overlap near the end of a line
##   background  `max_background` quiet murmurs, ducked while anything else speaks
## Lines start in arrival order once their audio (TTS or placeholder) is ready.

signal line_started(u: VoiceUtterance, length: float)
signal line_finished(u: VoiceUtterance)
signal line_dropped(u: VoiceUtterance, reason: String)

## Anything with get_eye_position() / get_look_forward() (the Player).
@export var listener: Node3D
var config: VoiceConfig
## While true (a phone call), only the phone lane plays.
var phone_only: bool = false

var _queues := {"phone": [], "fg": [], "bg": []}
var _active: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()
var lines_played: int = 0
var max_concurrent_seen: int = 0

## Milestone 4: the last few voice lines that can be replayed (already decoded
## TTS or placeholder audio; never streaming generators). WhisperField reuses
## them as echoes inside deteriorating memories, so no new TTS is requested.
const RECENT_LIMIT := 6
static var recent_streams: Array[AudioStream] = []


static func _remember(stream: AudioStream) -> void:
	if stream == null or stream is AudioStreamGenerator or recent_streams.has(stream):
		return
	recent_streams.append(stream)
	while recent_streams.size() > RECENT_LIMIT:
		recent_streams.pop_front()


func _ready() -> void:
	VoiceBuses.ensure(config)


func _exit_tree() -> void:
	stop_all()


func lane_of(u: VoiceUtterance) -> String:
	if u.is_phone():
		return "phone"
	return "bg" if u.is_background() else "fg"


## Queue a line. Its audio arrives later through set_audio().
func enqueue(u: VoiceUtterance, persona: VoicePersona) -> Dictionary:
	var entry := {"u": u, "persona": persona, "lane": lane_of(u), "stream": null, "streamer": null,
		"ready": false, "player": null, "started": 0, "length": 0.0, "placement": "", "anchor": null,
		"angle": _rng.randf() * TAU, "dir": Vector3.ZERO, "audio": ""}
	var q: Array = _queues[entry.lane]
	q.append(entry)
	var limit := config.queue_limit if config else 8
	while q.size() > limit:
		var dropped: Dictionary = q.pop_front()
		_free_streamer(dropped)
		line_dropped.emit(dropped.u, "queue full")
	return entry


## `kind`: "tts", "stream" or "placeholder" (for the log).
func set_audio(entry: Dictionary, stream: AudioStream, streamer: Node = null, kind: String = "tts") -> void:
	entry.stream = stream
	entry.streamer = streamer
	entry.audio = kind
	entry.ready = true


func is_idle() -> bool:
	return _active.is_empty() and _queues.phone.is_empty() and _queues.fg.is_empty() and _queues.bg.is_empty()


func active_count(lane: String = "") -> int:
	if lane == "":
		return _active.size()
	return _active.filter(func(e: Dictionary) -> bool: return e.lane == lane).size()


func queued_count() -> int:
	return _queues.phone.size() + _queues.fg.size() + _queues.bg.size()


func stop_all() -> void:
	for e in _active:
		_stop_entry(e)
	_active.clear()
	for lane: String in _queues:
		for e: Dictionary in _queues[lane]:
			_free_streamer(e)
		_queues[lane].clear()


func stop_agent(agent: StringName) -> void:
	for e in _active.duplicate():
		if e.u.agent == agent:
			_stop_entry(e)
			_active.erase(e)
			line_finished.emit(e.u)


func _process(_delta: float) -> void:
	_finish_done()
	_start_ready()
	for e in _active:
		_place(e)
	var important := _active.any(func(e: Dictionary) -> bool: return e.lane != "bg")
	VoiceBuses.duck_background(-8.0 if important else 0.0, config.background_volume_db if config else -9.0)
	AudioSettings.set_voice_active(important)
	max_concurrent_seen = maxi(max_concurrent_seen, _active.size())


func _finish_done() -> void:
	var now := Time.get_ticks_msec()
	for e in _active.duplicate():
		var done := false
		var elapsed := (now - int(e.started)) / 1000.0
		if e.streamer != null and is_instance_valid(e.streamer):
			done = e.streamer.is_finished() or elapsed > 30.0
		else:
			var p: Node = e.player
			done = p == null or not is_instance_valid(p) or not p.playing or elapsed > float(e.length) + 2.0
		if done:
			_stop_entry(e)
			_active.erase(e)
			line_finished.emit(e.u)


func _start_ready() -> void:
	_start_lane("phone", 1)
	if phone_only:
		return
	var fg_max := config.max_foreground if config else 1
	var fg_active := _active.filter(func(e: Dictionary) -> bool: return e.lane == "fg")
	var fg_cap := fg_max
	if fg_active.size() >= fg_max and fg_active.size() < fg_max + 1:
		# Controlled overlap: the next voice may cut in near the end of a line.
		var e: Dictionary = fg_active.back()
		var progress := (Time.get_ticks_msec() - int(e.started)) / 1000.0 / maxf(float(e.length), 0.1)
		if progress >= (config.overlap_after if config else 0.7):
			fg_cap = fg_max + 1
	_start_lane("fg", fg_cap)
	_start_lane("bg", config.max_background if config else 2)


func _start_lane(lane: String, cap: int) -> void:
	var q: Array = _queues[lane]
	while not q.is_empty() and q[0].ready and active_count(lane) < cap:
		var e: Dictionary = q.pop_front()
		if e.stream == null:
			line_dropped.emit(e.u, "no audio")
			continue
		_start(e)


func _start(e: Dictionary) -> void:
	var u: VoiceUtterance = e.u
	var persona: VoicePersona = e.persona
	var player: Node
	if e.lane == "phone":
		var p2 := AudioStreamPlayer.new()
		p2.bus = VoiceBuses.PHONE
		player = p2
	else:
		var p3 := AudioStreamPlayer3D.new()
		p3.bus = _bus_for(u, persona)
		p3.max_distance = 80.0
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p3.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		e.placement = _resolve_placement(e)
		p3.unit_size = _unit_size(e.placement)
		player = p3
	player.set("stream", e.stream)
	player.set("volume_db", persona.volume_db if persona else 0.0)
	player.set("pitch_scale", persona.pitch if persona else 1.0)
	add_child(player)
	e.player = player
	_place(e)
	player.call("play")
	if e.streamer != null and is_instance_valid(e.streamer):
		e.streamer.attach(player)
		e.length = u.reading_time()
	else:
		e.length = e.stream.get_length() / maxf(persona.pitch if persona else 1.0, 0.1)
		_remember(e.stream)
	e.started = Time.get_ticks_msec()
	_active.append(e)
	lines_played += 1
	line_started.emit(u, maxf(float(e.length), u.reading_time() * 0.8))


func _bus_for(u: VoiceUtterance, persona: VoicePersona) -> StringName:
	if u.is_background():
		return VoiceBuses.bus_for("background")
	if u.delivery == "whisper" or u.delivery == "breathy":
		return VoiceBuses.bus_for("whisper")
	if persona and persona.bus == "background":
		return VoiceBuses.MUFFLED # foreground: muffled, but not ducked by its own line
	return VoiceBuses.bus_for(persona.bus if persona else "direct")


func _resolve_placement(e: Dictionary) -> String:
	var persona: VoicePersona = e.persona
	var placement := persona.placement if persona else "orbit"
	if e.u.is_background() and not placement.begins_with("anchor:"):
		placement = "distant" if placement != "behind" else "behind"
	if placement.begins_with("anchor:"):
		var anchor := _find_anchor(placement.trim_prefix("anchor:"))
		if anchor:
			e.anchor = anchor
			return placement
		placement = persona.fallback_placement
	if placement == "distant":
		var a := _rng.randf() * TAU
		e.dir = Vector3(sin(a), 0.05, cos(a))
	return placement


func _find_anchor(script_class: String) -> Node3D:
	var stack: Array[Node] = [get_tree().current_scene if get_tree().current_scene else get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var s: Script = n.get_script()
		if s != null and s.get_global_name() == StringName(script_class) and n is Node3D:
			return n
		stack.append_array(n.get_children())
	return null


func _unit_size(placement: String) -> float:
	match placement:
		"ear_left", "ear_right": return 0.8
		"behind": return 2.5
		"distant": return 14.0
	if placement.begins_with("anchor:"):
		return 4.0
	return 3.0


func _place(e: Dictionary) -> void:
	var p := e.player as Node3D
	if p == null or listener == null or not is_instance_valid(listener):
		return
	var eye: Vector3 = listener.call("get_eye_position") if listener.has_method("get_eye_position") else listener.global_position
	var fwd: Vector3 = listener.call("get_look_forward") if listener.has_method("get_look_forward") else -listener.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var right := fwd.cross(Vector3.UP).normalized()
	var pos := eye
	match e.placement:
		"ear_left":
			pos = eye - right * 0.35 + fwd * 0.05
		"ear_right":
			pos = eye + right * 0.35 + fwd * 0.05
		"behind":
			pos = eye - fwd * 1.8 + right * 0.4
		"distant":
			pos = eye + (e.dir as Vector3) * 18.0 + Vector3.UP * 1.5
		"orbit":
			var a: float = e.angle + (Time.get_ticks_msec() - int(e.started)) / 1000.0 * 0.35
			pos = eye + Vector3(sin(a), 0.1, cos(a)) * 2.6
		_:
			if e.anchor != null and is_instance_valid(e.anchor) and (e.anchor as Node3D).is_inside_tree():
				pos = (e.anchor as Node3D).global_position + Vector3.UP * 1.9
	p.global_position = pos


func _stop_entry(e: Dictionary) -> void:
	var p: Node = e.player
	if p != null and is_instance_valid(p):
		p.call("stop")
		p.queue_free()
	_free_streamer(e)


func _free_streamer(e: Dictionary) -> void:
	var s: Node = e.get("streamer")
	if s != null and is_instance_valid(s):
		s.queue_free()
	e.streamer = null
