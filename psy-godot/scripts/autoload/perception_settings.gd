extends Node
## Visual comfort and perception tuning (autoload "PerceptionSettings").
##
## Player settings (pause menu, saved in user://settings.cfg [perception]):
##   effect_intensity    0..1.5 multiplier on every psychedelic effect
##   reduced_motion      geometry/camera/screen motion scaled to MOTION_REDUCED
##   reduced_distortion  colour splits, tearing, ghosting scaled to DISTORTION_REDUCED
##   limit_flashes       ON by default: no luminance change faster than ~3 Hz
##                       (lightning, ending inversion, light dropouts, tearing)
##
## Development overrides (F9 panel, saved in [perception_dev]):
##   weight_<family>     per effect family multiplier (see PerceptionProfile.FAMILIES)
##   memory_decay_speed  multiplier on how fast generated memories deteriorate
##   transition_speed    multiplier on soundscape / memory transition durations (>1 = slower)
##   force_intensity     -1 = off, else overrides GameState.perception_target (0..1)
##
## Publishes psy_motion_scale, psy_distortion_scale and psy_flash_safe.

signal changed

const PATH := "user://settings.cfg"
const MOTION_REDUCED := 0.25
const DISTORTION_REDUCED := 0.3
const DEFAULTS := {
	"effect_intensity": 1.0, "reduced_motion": false, "reduced_distortion": false, "limit_flashes": true,
}
const DEV_DEFAULTS := {
	"memory_decay_speed": 1.0, "transition_speed": 1.0, "force_intensity": -1.0,
	"weight_breathe": 1.0, "weight_scale": 1.0, "weight_pattern": 1.0, "weight_color": 1.0,
	"weight_chroma": 1.0, "weight_space": 1.0, "weight_trails": 1.0, "weight_city": 1.0,
}
const RANGES := {
	"effect_intensity": [0.0, 1.5], "memory_decay_speed": [0.0, 10.0], "transition_speed": [0.25, 4.0],
	"force_intensity": [-1.0, 1.0],
}

var values: Dictionary = DEFAULTS.duplicate()
var dev: Dictionary = DEV_DEFAULTS.duplicate()
var _persist: bool = true


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load()
	apply()


# --- Queries ------------------------------------------------------------------------

func motion_scale() -> float:
	return (MOTION_REDUCED if bool(values.reduced_motion) else 1.0) * float(values.effect_intensity)


func distortion_scale() -> float:
	return (DISTORTION_REDUCED if bool(values.reduced_distortion) else 1.0) * float(values.effect_intensity)


func limit_flashes() -> bool:
	return bool(values.limit_flashes)


func intensity_scale() -> float:
	return float(values.effect_intensity)


func family_weight(family: String) -> float:
	return float(dev.get("weight_" + family, 1.0))


func memory_decay_speed() -> float:
	return float(dev.memory_decay_speed)


## Duration multiplier for transitions (soundscape crossfades, memory blinks).
func transition_scale() -> float:
	return float(dev.transition_speed)


func forced_intensity() -> float:
	return float(dev.force_intensity)


# --- Mutation -----------------------------------------------------------------------

func get_value(key: String) -> Variant:
	if values.has(key):
		return values[key]
	return dev.get(key)


func set_value(key: String, v: Variant) -> void:
	if DEFAULTS.has(key):
		values[key] = _clean(key, v, DEFAULTS[key])
	elif DEV_DEFAULTS.has(key):
		dev[key] = _clean(key, v, DEV_DEFAULTS[key])
	else:
		return
	apply()
	_save()
	changed.emit()


func reset_player() -> void:
	values = DEFAULTS.duplicate()
	apply()
	_save()
	changed.emit()


func reset_dev() -> void:
	dev = DEV_DEFAULTS.duplicate()
	apply()
	_save()
	changed.emit()


## Tests: run with the defaults regardless of what the player saved. With
## persist = false nothing is written to disk for the rest of the session.
func use_defaults(persist: bool = false) -> void:
	_persist = persist
	values = DEFAULTS.duplicate()
	dev = DEV_DEFAULTS.duplicate()
	apply()
	changed.emit()


func apply() -> void:
	ShaderGlobals.publish(&"psy_motion_scale", motion_scale())
	ShaderGlobals.publish(&"psy_distortion_scale", distortion_scale())
	ShaderGlobals.publish(&"psy_flash_safe", 1.0 if limit_flashes() else 0.0)


func _clean(key: String, v: Variant, default: Variant) -> Variant:
	if default is bool:
		return bool(v)
	var f := float(v)
	if RANGES.has(key):
		f = clampf(f, RANGES[key][0], RANGES[key][1])
	elif key.begins_with("weight_"):
		f = clampf(f, 0.0, 3.0)
	return f


func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	for key: String in DEFAULTS:
		values[key] = _clean(key, cfg.get_value("perception", key, DEFAULTS[key]), DEFAULTS[key])
	for key: String in DEV_DEFAULTS:
		dev[key] = _clean(key, cfg.get_value("perception_dev", key, DEV_DEFAULTS[key]), DEV_DEFAULTS[key])


func _save() -> void:
	if not _persist:
		return
	var cfg := ConfigFile.new()
	cfg.load(PATH)
	for key: String in values:
		cfg.set_value("perception", key, values[key])
	for key: String in dev:
		cfg.set_value("perception_dev", key, dev[key])
	cfg.save(PATH)
