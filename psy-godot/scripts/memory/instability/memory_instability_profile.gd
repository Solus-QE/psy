class_name MemoryInstabilityProfile
extends Resource
## Designer tunables for how a memory decays while the player is inside it.
## The default lives in res://config/memory_instability_default.tres; a spec's
## "instability" block scales it (rate, collapse, max_level).

## Seconds inside the memory before anything starts to slip.
@export var grace_seconds: float = 40.0
## Seconds (after the grace period) to go from stable to fully unstable.
@export var ramp_seconds: float = 200.0
## Shape of the ramp: >1 starts slow and accelerates.
@export var curve_exponent: float = 1.6
## Ceiling of the level (0..1).
@export_range(0.0, 1.0) var max_level: float = 1.0
## Collapse the memory (return to the room) once it has been at max_level for collapse_hold_seconds.
@export var collapse_enabled: bool = true
@export var collapse_hold_seconds: float = 6.0
## Per-effect strength multipliers, keyed by effect id
## (surface, post, lights, fog, drift, audio, room_bleed). Missing keys = 1.
@export var effect_weights: Dictionary = {
	"surface": 1.0, "post": 1.0, "lights": 1.0, "fog": 1.0, "drift": 1.0, "audio": 1.0, "room_bleed": 1.0,
}


## Named stages of deterioration (keyframes on the level). Empty = defaults().
@export var stages: Array[MemoryDecayStage] = []

const CHANNELS := ["blur", "translucency", "deform", "detail_loss", "relocate", "audio_fragment",
		"persistence", "merge", "merge_light", "merge_audio"]


## The default stage table (also written out in memory_instability_default.tres).
static func default_stages() -> Array[MemoryDecayStage]:
	var out: Array[MemoryDecayStage] = []
	out.append(MemoryDecayStage.make("lucid", "Lucid", 0.0, {
		"blur": 0.0, "translucency": 0.0, "deform": 0.0, "detail_loss": 0.0, "relocate": 0.0,
		"audio_fragment": 0.0, "persistence": 0.0, "merge": 0.0, "merge_light": 0.0, "merge_audio": 0.0}))
	out.append(MemoryDecayStage.make("fading", "Fading", 0.12, {
		"blur": 0.05, "audio_fragment": 0.0, "merge_audio": 0.05}))
	out.append(MemoryDecayStage.make("slipping", "Slipping", 0.35, {
		"blur": 0.4, "translucency": 0.15, "deform": 0.12, "detail_loss": 0.1, "relocate": 0.25,
		"audio_fragment": 0.3, "persistence": 0.15, "merge": 0.05, "merge_light": 0.05, "merge_audio": 0.3}))
	out.append(MemoryDecayStage.make("merging", "Merging", 0.6, {
		"blur": 0.65, "translucency": 0.55, "deform": 0.45, "detail_loss": 0.5, "relocate": 0.7,
		"audio_fragment": 0.6, "persistence": 0.4, "merge": 0.45, "merge_light": 0.4, "merge_audio": 0.65}))
	out.append(MemoryDecayStage.make("unravelling", "Unravelling", 0.85, {
		"blur": 0.85, "translucency": 0.8, "deform": 0.8, "detail_loss": 0.85, "relocate": 1.0,
		"audio_fragment": 0.9, "persistence": 0.6, "merge": 0.92, "merge_light": 0.85, "merge_audio": 0.95}))
	out.append(MemoryDecayStage.make("unravelling", "Unravelling", 1.0, {
		"blur": 1.0, "translucency": 0.95, "deform": 1.0, "detail_loss": 1.0, "merge": 1.0,
		"merge_light": 1.0, "merge_audio": 1.0, "persistence": 0.7}))
	return out


func stage_list() -> Array[MemoryDecayStage]:
	if stages.is_empty():
		stages = default_stages()
	return stages


## Index of the stage the level is in (the last stage whose start <= level).
func stage_index_at(level: float) -> int:
	var list := stage_list()
	var idx := 0
	for i in list.size():
		if level >= list[i].start_level - 0.00001 and (i == 0 or list[i].id != list[i - 1].id):
			idx = i
	return idx


## Channel values at `level`: each channel eases (smoothstep) between the
## keyframes of consecutive stages; a channel a stage leaves out holds.
func channels_at(level: float) -> Dictionary:
	var list := stage_list()
	var out := {}
	for c: String in CHANNELS:
		var prev_level := 0.0
		var prev_value := 0.0
		var value := 0.0
		var done := false
		for st: MemoryDecayStage in list:
			if not st.channels.has(c):
				continue
			var v := float(st.channels[c])
			if level <= st.start_level:
				var span := st.start_level - prev_level
				var t := 1.0 if span <= 0.00001 else clampf((level - prev_level) / span, 0.0, 1.0)
				value = lerpf(prev_value, v, smoothstep(0.0, 1.0, t))
				done = true
				break
			prev_level = st.start_level
			prev_value = v
		out[c] = value if done else prev_value
	return out


func weight(effect_id: String) -> float:
	return float(effect_weights.get(effect_id, 1.0))


## Level (0..max_level) after `t` effective seconds inside the memory.
func level_at(t: float) -> float:
	var x := clampf((t - grace_seconds) / maxf(ramp_seconds, 0.01), 0.0, 1.0)
	return pow(x, maxf(curve_exponent, 0.01)) * max_level


## Effective seconds needed to reach `level` (inverse of level_at).
func time_for(level: float) -> float:
	var x := pow(clampf(level / maxf(max_level, 0.001), 0.0, 1.0), 1.0 / maxf(curve_exponent, 0.01))
	return grace_seconds + x * ramp_seconds
