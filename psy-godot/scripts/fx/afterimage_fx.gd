class_name AfterimageFx
extends Node
## Drives AfterimageEffect (motion trails / visual persistence) from the
## PerceptionDirector: the "trails" family in the room, plus the
## "persistence" channel of a deteriorating memory, both scaled by the
## player's motion comfort setting. The history is dropped on every world
## change so one world never smears into the next.

@export var player: Player

var effect: AfterimageEffect
## Combined trail amount this frame (0..1), readable by tests and the overlay.
var amount: float = 0.0


func _ready() -> void:
	add_to_group(PerceptionDirector.GROUP)
	GameState.world_changed.connect(func(_a: StringName, _b: StringName) -> void: reset())
	GameState.state_reset.connect(reset)
	if RenderingServer.get_rendering_device() == null:
		return # headless / compatibility renderer: trails are simply absent
	effect = AfterimageEffect.new()
	effect.enabled = false
	var comp := Compositor.new()
	comp.compositor_effects = [effect]
	_attach.call_deferred(comp)


func _attach(comp: Compositor) -> void:
	if player and player.camera:
		player.camera.compositor = comp


func reset() -> void:
	if effect:
		effect.reset_next = true


func update_effect(d: PerceptionDirector, delta: float) -> void:
	var memory := float(MemoryInstability.active_channels.get("persistence", 0.0)) * PerceptionSettings.motion_scale()
	amount = clampf(maxf(d.fx("trails"), memory) + d.ending * 0.4 * PerceptionSettings.motion_scale(), 0.0, 1.0)
	if effect == null:
		return
	effect.enabled = amount > 0.01
	# Subtle peripheral/highlight trails normally so camera motion stays readable;
	# heavier retention is reserved for ending overload.
	var ending_boost := clampf(d.ending, 0.0, 1.0)
	var per_60 := lerpf(0.28, 0.66, amount) + ending_boost * 0.18
	effect.persistence = pow(clampf(per_60, 0.0, 0.88), clampf(delta * 60.0, 0.1, 4.0))
	effect.strength = clampf(lerpf(0.0, 0.38, amount) + ending_boost * 0.42, 0.0, 0.85)
