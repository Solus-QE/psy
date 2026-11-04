class_name MemoryStormFlasher
extends Node
## Lightning for stormy memories: brief flashes of the sky and ambient light
## followed by delayed thunder.

var _next: float = 4.0
var _flash: float = 0.0
var _target: float = 0.0
var _thunder: AudioStreamPlayer
var _rng := RandomNumberGenerator.new()
var _base_ambient: float = -1.0


func _ready() -> void:
	_rng.randomize()
	_thunder = AudioStreamPlayer.new()
	_thunder.stream = ProcAudio.get_stream(&"thunder")
	_thunder.volume_db = -8.0
	add_child(_thunder)


func _process(delta: float) -> void:
	var world := get_parent().get_parent() as MemoryWorld
	if world == null or world.env == null:
		return
	if _base_ambient < 0.0:
		_base_ambient = world.env.ambient_light_energy
	_next -= delta
	if _next <= 0.0:
		_next = _rng.randf_range(4.0, 11.0)
		_target = _rng.randf_range(0.6, 1.0) * (0.45 if PerceptionSettings.limit_flashes() else 1.0)
		if not PerceptionSettings.limit_flashes():
			_flash = _target
			_target = 0.0
		var delay := _rng.randf_range(0.6, 3.0)
		get_tree().create_timer(delay).timeout.connect(func() -> void:
			if is_inside_tree():
				_thunder.pitch_scale = _rng.randf_range(0.8, 1.1)
				_thunder.play())
	if _target > 0.0:
		# Flash-safe: a >= 0.25 s swell instead of an instant strobe.
		_flash = move_toward(_flash, _target, delta / 0.25 * _target)
		if _flash >= _target - 0.001:
			_target = 0.0
	else:
		_flash = maxf(0.0, _flash - delta * (1.5 if PerceptionSettings.limit_flashes() else 4.0))
	world.env.ambient_light_energy = _base_ambient + _flash * 2.5
	ShaderGlobals.publish(&"psy_lightning", _flash)


func _exit_tree() -> void:
	ShaderGlobals.publish(&"psy_lightning", 0.0)
