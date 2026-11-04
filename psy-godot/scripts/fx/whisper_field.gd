class_name WhisperField
extends Node3D
## Whispers at the edge of hearing: short unintelligible phrases placed close
## to the listener, mostly behind them, on the AmbienceWhisper bus.
##
## Sources, all generated offline and cached (no TTS request is ever made):
##   - ProcAudio whisper_a/b/c (formant-shaped breath noise)
##   - VoiceSynth in "whisper" delivery (the voice system's own placeholder
##     synthesiser), rendered once per phrase
##   - echoes: inside a deteriorating memory, fragments of voice lines that
##     already played this session (VoiceStage.recent_streams), pitched down
##     and sent through the memory's distortion bus
##
## The owner sets `density` (0..1) every frame: the room from perception
## intensity, a memory from its deterioration stage. 0 = silent.

const POOL := 3
const PHRASES := ["it isn't yours", "count the windows", "still here", "don't blink", "he keeps the time",
		"you built it", "the room remembers", "behind you"]

## 0..1, set by the owner.
var density: float = 0.0
## 0..1: chance that a whisper is an echo of a real voice line (memories only).
var echo_chance: float = 0.0
## Bus for echoes (MemoryAmbience inside a memory).
var echo_bus: StringName = AmbienceBuses.WHISPER
var listener: Node3D
var whispers_played: int = 0

var _players: Array[AudioStreamPlayer3D] = []
var _streams: Array[AudioStream] = []
var _rng := RandomNumberGenerator.new()
var _cooldown: float = 6.0


func _ready() -> void:
	AmbienceBuses.ensure()
	_rng.randomize()
	for i in POOL:
		var p := AudioStreamPlayer3D.new()
		p.bus = AmbienceBuses.WHISPER
		p.unit_size = 1.2
		p.max_distance = 12.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		add_child(p)
		_players.append(p)
	for id: StringName in [&"whisper_a", &"whisper_b", &"whisper_c"]:
		_streams.append(ProcAudio.get_stream(id))


func _process(delta: float) -> void:
	if density <= 0.001 or listener == null or not is_instance_valid(listener):
		return
	_cooldown -= delta
	if _cooldown > 0.0:
		return
	# 1 whisper per ~40 s at low density, every ~5 s at full.
	_cooldown = lerpf(40.0, 5.0, clampf(density, 0.0, 1.0)) * _rng.randf_range(0.6, 1.4)
	whisper()


## Play one whisper now (also used by tests). Returns false if all voices are busy.
func whisper() -> bool:
	var p: AudioStreamPlayer3D = null
	for c in _players:
		if not c.playing:
			p = c
			break
	if p == null or listener == null:
		return false
	var echo := echo_chance > 0.0 and not VoiceStage.recent_streams.is_empty() and _rng.randf() < echo_chance
	if echo:
		p.stream = VoiceStage.recent_streams[_rng.randi() % VoiceStage.recent_streams.size()]
		p.bus = echo_bus
		p.pitch_scale = _rng.randf_range(0.72, 0.88)
		p.volume_db = lerpf(-24.0, -15.0, density)
	else:
		p.stream = _pick_stream()
		p.bus = AmbienceBuses.WHISPER
		p.pitch_scale = _rng.randf_range(0.88, 1.06)
		p.volume_db = lerpf(-22.0, -11.0, density)
	var fwd := -listener.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	# Mostly behind, a little to one side, at ear height.
	var dir := fwd.rotated(Vector3.UP, PI + _rng.randf_range(-1.3, 1.3))
	var ear: Vector3 = listener.get_eye_position() if listener.has_method(&"get_eye_position") else listener.global_position
	p.global_position = ear + dir * _rng.randf_range(0.5, 1.4) + Vector3(0, _rng.randf_range(-0.25, 0.15), 0)
	if echo:
		# Only a fragment: start somewhere inside the line.
		p.play(_rng.randf_range(0.0, maxf(0.0, p.stream.get_length() - 1.5)))
		get_tree().create_timer(_rng.randf_range(0.9, 1.6)).timeout.connect(func() -> void:
			if is_instance_valid(p) and p.is_inside_tree():
				p.stop())
	else:
		p.play()
	whispers_played += 1
	return true


func _pick_stream() -> AudioStream:
	if _rng.randf() < 0.45:
		var text: String = PHRASES[_rng.randi() % PHRASES.size()]
		# Few distinct f0 values so VoiceSynth's cache keeps the cost to one render per phrase.
		var f0: float = [120.0, 150.0, 185.0][_rng.randi() % 3]
		return VoiceSynth.generate(text, {"f0": f0, "breath": 1.0, "rate": 3.6}, "whisper")
	return _streams[_rng.randi() % _streams.size()]
