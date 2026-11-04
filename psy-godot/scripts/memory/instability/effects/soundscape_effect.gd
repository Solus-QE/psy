class_name SoundscapeEffect
extends MemoryInstabilityEffect
## The soundscape detunes and a low drone rises underneath it.
##
## Milestone 4: the memory's own sounds run through the MemoryAmbience bus,
## which muffles, echoes and warbles with the "blur" and "audio_fragment"
## channels; loops stutter (short repeats) and drop out in soft gaps, like a
## recording that is wearing through. Whispers gather (WhisperField), and once
## the memory is slipping some of them are echoes of the voices you heard in
## the room, already decoded, replayed through the memory's distortion.

var _drone: AudioStreamPlayer
var _time: float = 0.0
var _base_db: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _next_stutter: float = 3.0
var _gap: Dictionary = {} # AudioStreamPlayer -> remaining gap seconds
var whispers: WhisperField
## Stutters performed (tests).
var stutters: int = 0


func effect_id() -> String:
	return "audio"


func setup(p_world: MemoryWorld) -> void:
	super.setup(p_world)
	AmbienceBuses.ensure()
	_rng.seed = 5150
	_drone = AudioStreamPlayer.new()
	_drone.stream = ProcAudio.get_stream(&"drone")
	_drone.volume_db = -60.0
	_drone.autoplay = true
	_drone.bus = AmbienceBuses.MEMORY
	add_child(_drone)
	for a in world.ambient_players:
		_base_db[a] = a.volume_db
		a.bus = AmbienceBuses.MEMORY
	whispers = WhisperField.new()
	whispers.name = "Whispers"
	whispers.echo_bus = AmbienceBuses.MEMORY
	add_child(whispers)
	AmbienceBuses.set_memory_fragmentation(0.0, 0.0)


func apply(level: float, delta: float) -> void:
	_time += delta
	var s := strength(level)
	var inst := world.instability
	var frag := clampf(inst.channel("audio_fragment") * weight, 0.0, 1.0)
	var blur := inst.channel("blur")
	var room := inst.channel("merge_audio")
	AmbienceBuses.set_memory_fragmentation(blur, frag)
	_drone.volume_db = lerpf(-60.0, -12.0, sqrt(s)) - room * 6.0
	_drone.pitch_scale = 1.0 - 0.2 * s
	for a: AudioStreamPlayer in _base_db:
		if not is_instance_valid(a):
			continue
		a.pitch_scale = maxf(0.3, 1.0 - 0.22 * s + sin(_time * 0.7) * 0.04 * s)
		# The memory's own sound recedes as the room's comes through.
		var db := float(_base_db[a]) - 6.0 * s - 14.0 * room * room
		var gap := float(_gap.get(a, 0.0))
		if gap > 0.0:
			_gap[a] = gap - delta
			db -= 24.0 * clampf(gap / 0.25, 0.0, 1.0)
		a.volume_db = move_toward(a.volume_db, db, delta * 60.0)
	_fragment(delta, frag)
	if whispers.listener == null:
		whispers.listener = world.player
	whispers.density = smoothstep(0.1, 0.7, level) * (1.0 - room * 0.5)
	whispers.echo_chance = frag * 0.6


## Stutter (jump back a fraction of a second and repeat) and soft dropouts.
func _fragment(delta: float, frag: float) -> void:
	if frag <= 0.02 or _base_db.is_empty() or delta <= 0.0:
		return
	_next_stutter -= delta
	if _next_stutter > 0.0:
		return
	_next_stutter = lerpf(9.0, 1.2, frag) * _rng.randf_range(0.6, 1.4)
	var a: AudioStreamPlayer = _base_db.keys()[_rng.randi() % _base_db.size()]
	if not is_instance_valid(a) or not a.playing:
		return
	if _rng.randf() < 0.6:
		var pos := a.get_playback_position()
		var back := _rng.randf_range(0.08, 0.35)
		var length := a.stream.get_length() if a.stream else 0.0
		a.seek(fposmod(pos - back, maxf(length, 0.01)))
		stutters += 1
	else:
		_gap[a] = _rng.randf_range(0.25, 0.8)


func suspend() -> void:
	AmbienceBuses.set_memory_fragmentation(0.0, 0.0)
