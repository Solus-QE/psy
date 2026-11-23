class_name PerceptionOverride
extends RefCounted
## A described perception laid over the game's own (the Perception Studio).
## Never saved: nothing here touches PerceptionSettings or settings.cfg.
##
## PerceptionDirector blends each family toward target(f) by `blend` before the
## comfort settings scale it, so reduced motion / distortion and the effect
## intensity still apply. compare(true) eases back to the plain room while
## held; release() fades the whole thing out.

const FADE_IN := 4.0
const FADE_OUT := 3.0
const COMPARE_TIME := 0.6
## A described state never outlives this (seconds).
const MAX_HOLD := 600.0
## Seconds for a family to glide across its whole range to a new target.
const RETARGET_TIME := 1.5

var targets: Dictionary = {}
## What is shown: eases toward targets, so a refined reading glides in.
var shown: Dictionary = {}
var blend: float = 0.0
var active: bool = false
var comparing: bool = false
var held: float = 0.0
## Coming back from a comparison: return quickly, not with the slow fade-in.
var _returning: bool = false


func apply(p_targets: Dictionary) -> void:
	targets = {}
	for f: String in PerceptionProfile.FAMILIES:
		targets[f] = clampf(float(p_targets.get(f, 0.0)), 0.0, 1.0)
	if blend <= 0.01:
		shown = targets.duplicate()
	active = true
	held = 0.0
	_returning = false


## Change one family while active (the studio's sliders).
func set_target(family: String, value: float) -> void:
	if family in PerceptionProfile.FAMILIES:
		targets[family] = clampf(value, 0.0, 1.0)


func release() -> void:
	active = false
	comparing = false


func clear() -> void:
	release()
	blend = 0.0
	targets = {}
	shown = {}


func compare(on: bool) -> void:
	if comparing and not on:
		_returning = true
	comparing = on and active


func target(family: String) -> float:
	return float(shown.get(family, 0.0))


func is_visible() -> bool:
	return active or blend > 0.0


## The overall intensity the described state implies, for the shaders that
## read psy_intensity directly (wallpaper crawl, saturation, vignette...).
func intensity_hint() -> float:
	var m := 0.0
	for f: String in shown:
		m = maxf(m, float(shown[f]))
	return 0.35 * m


func update(delta: float) -> void:
	if active:
		held += delta
		if held >= MAX_HOLD:
			release()
	var want := 1.0 if (active and not comparing) else 0.0
	var time := FADE_OUT
	if comparing:
		time = COMPARE_TIME
	elif want > blend:
		time = COMPARE_TIME if _returning else FADE_IN
	blend = move_toward(blend, want, delta / time)
	for f: String in targets:
		shown[f] = move_toward(float(shown.get(f, 0.0)), float(targets[f]), delta / RETARGET_TIME)
	if blend >= 1.0:
		_returning = false
	if not active and blend <= 0.0:
		targets = {}
		shown = {}
		_returning = false
