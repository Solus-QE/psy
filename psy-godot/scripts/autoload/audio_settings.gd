extends Node
## Player audio settings (autoload "AudioSettings"), edited in the pause menu
## and saved to user://settings.cfg.
##
## Buses:  Master ◀─ Ambience   every sound that is not a voice (weather, fire,
##                              clock, wind, the phone ring...). Players left on
##                              "Master" are moved here when they enter the tree.
##                 ◀─ Voices    the AI voices (VoiceBuses)
##                 ◀─ VoicePhone the telephone line
##                 ◀─ Music     the title screen's music (MainMenu)
## Optionally the ambience dips while a voice is speaking (VoiceStage reports it).

signal changed

const PATH := "user://settings.cfg"
const AMBIENCE := &"Ambience"
const MUSIC := &"Music"
## Linear volume per channel. Voices and phone may go above 1 (a boost).
const DEFAULTS := {"master": 1.0, "ambience": 0.6, "voices": 1.25, "phone": 1.0, "music": 0.8, "duck_ambience": true}
const RANGES := {"master": 1.0, "ambience": 1.0, "voices": 1.6, "phone": 1.6, "music": 1.0}
const DUCK_DB := -7.0

var values: Dictionary = DEFAULTS.duplicate()
var _voice_cfg: VoiceConfig
var _duck_target := 0.0
var _duck := 0.0
## Extra dB on the ambience bus, owned by a scene (the title screen lowers the
## room under its music). Not saved.
var _ambience_offset := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_voice_cfg = load("res://config/voice_config.tres") as VoiceConfig
	for bus: StringName in [AMBIENCE, MUSIC]:
		if AudioServer.get_bus_index(bus) == -1:
			var idx := AudioServer.bus_count
			AudioServer.add_bus(idx)
			AudioServer.set_bus_name(idx, bus)
			AudioServer.set_bus_send(idx, &"Master")
	VoiceBuses.ensure()
	_load()
	apply()
	get_tree().node_added.connect(_route)
	for n in get_tree().root.find_children("*", "", true, false):
		_route(n)


## Anything still on Master is ambience/effects. Voice players set their own bus.
func _route(n: Node) -> void:
	if n is AudioStreamPlayer or n is AudioStreamPlayer2D or n is AudioStreamPlayer3D:
		if n.get("bus") == &"Master":
			n.set("bus", AMBIENCE)


func get_value(key: String) -> Variant:
	return values.get(key, DEFAULTS.get(key))


func set_value(key: String, v: Variant) -> void:
	if not DEFAULTS.has(key):
		return
	values[key] = clampf(float(v), 0.0, RANGES[key]) if RANGES.has(key) else v
	apply()
	_save()
	changed.emit()


func reset() -> void:
	values = DEFAULTS.duplicate()
	apply()
	_save()
	changed.emit()


func apply() -> void:
	_set_bus(&"Master", float(values.master), 0.0)
	_set_bus(AMBIENCE, float(values.ambience), _duck + _ambience_offset)
	_set_bus(MUSIC, float(values.music), 0.0)
	_set_bus(VoiceBuses.VOICES, float(values.voices), _voice_cfg.master_volume_db if _voice_cfg else 0.0)
	_set_bus(VoiceBuses.PHONE, float(values.phone), _voice_cfg.phone_volume_db if _voice_cfg else 0.0)


func set_ambience_offset(db: float) -> void:
	_ambience_offset = db
	apply()


## Called by VoiceStage: true while a foreground voice or the phone speaks.
func set_voice_active(active: bool) -> void:
	_duck_target = DUCK_DB if active and bool(values.duck_ambience) else 0.0


func _process(delta: float) -> void:
	if not is_equal_approx(_duck, _duck_target):
		# Dip quickly, recover slowly.
		var speed := 30.0 if _duck_target < _duck else 6.0
		_duck = move_toward(_duck, _duck_target, speed * delta)
		_set_bus(AMBIENCE, float(values.ambience), _duck + _ambience_offset)


func _set_bus(bus: StringName, linear: float, offset_db: float) -> void:
	var idx := AudioServer.get_bus_index(bus)
	if idx == -1:
		return
	AudioServer.set_bus_mute(idx, linear <= 0.001)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear, 0.001)) + offset_db)


func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	for key: String in DEFAULTS:
		var v: Variant = cfg.get_value("audio", key, DEFAULTS[key])
		values[key] = clampf(float(v), 0.0, RANGES[key]) if RANGES.has(key) else bool(v)


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.load(PATH)
	for key: String in values:
		cfg.set_value("audio", key, values[key])
	cfg.save(PATH)
