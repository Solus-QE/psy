class_name PerceptionDirector
extends Node
## The single bridge from gameplay state to perception rendering.
##
## Reads GameState, smooths it into render values, publishes them as global
## shader uniforms (psy_*) and lets every node in the "perception_effect"
## group contribute. To add a new effect, create a node with
##     func update_effect(director: PerceptionDirector, delta: float) -> void
## and add it to the "perception_effect" group (PostEffect does this for you).
## Effects can read intensity/onset/ending/breath_phase/entity, the staged
## family weights (fx("breathe"), fx("space")...) and the event pulse, and
## push camera modifiers with add_fov() / add_shake().
##
## Staging (Milestone 4): PerceptionProfile gives every effect family its own
## onset range on intensity, so the room changes in layers. Families are
## pre-multiplied by the player's comfort settings (PerceptionSettings):
## motion families (breathe, scale, space, trails, city) by the motion scale,
## image families (color, chroma, pattern) by the distortion scale.
##
## Events: pulse() adds to psy_event, a decaying "lurch" every room shader
## and post effect reacts to. Blinks, irregular clock ticks, the telephone,
## interactions and a collapsing memory pulse it. focus_at() makes the last
## object you touched look larger for a few seconds (psy_focus).
##
## Described perception (Perception Studio): `override` lays a described state
## over the game's own. Each family blends toward it before the comfort
## settings scale it, and the published intensity / onset follow, so the
## shaders that read them directly agree. The game's own state keeps running
## underneath (game_intensity) and returns when the override is released.

const GROUP := &"perception_effect"
## Shared breathing period (seconds). Audio loops and shaders follow it.
const BREATH_PERIOD := 5.0
const PROFILE_PATH := "res://config/perception_profile.tres"
const MOTION_FAMILIES := ["breathe", "scale", "space", "trails", "city"]

## The director in the running scene (for systems that only need to pulse it).
static var current: PerceptionDirector

@export var player: Player

var profile: PerceptionProfile
var intensity: float = 0.0
var onset: float = 0.0
var ending: float = 0.0
var entity: float = 0.0
var breath_phase: float = 0.0
## Decaying event pulse (0..~1), published as psy_event.
var event: float = 0.0
## family -> published weight (0..~1.5)
var families: Dictionary = {}
## The described state laid over the game's (never saved).
var override := PerceptionOverride.new()
## Intensity driven by the game alone (intensity = this, blended with override).
var game_intensity: float = 0.0
var _game_onset: float = 0.0
var _last_limited_pulse: float = -100.0

var _fov: float = 0.0
var _shake: Vector3 = Vector3.ZERO
var _hitch: float = 0.0
var _focus := Vector4.ZERO
var _focus_left: float = 0.0
var _phone: Node
var _ring_clock: float = -1.0


func _ready() -> void:
	current = self
	profile = load(PROFILE_PATH) as PerceptionProfile
	if profile == null:
		profile = PerceptionProfile.new()
	GameState.state_reset.connect(reset)
	GameState.blink_committed.connect(_on_blink)
	reset()
	_connect_late.call_deferred()


func _exit_tree() -> void:
	if current == self:
		current = null


func _connect_late() -> void:
	var ms := get_tree().get_first_node_in_group(MemorySystem.GROUP) as MemorySystem
	if ms:
		ms.memory_collapsed.connect(func(_id: StringName, reason: String) -> void:
			if reason == "collapsed":
				pulse(profile.pulse_collapse))
	var phones := get_tree().root.find_children("*", "InGameTelephonyBridge", true, false)
	if not phones.is_empty():
		_phone = phones[0]
		_phone.ringing.connect(func(_a: StringName) -> void: _ring_clock = 0.0)


func reset() -> void:
	intensity = 0.0
	game_intensity = 0.0
	onset = 0.0
	_game_onset = 0.0
	override.clear()
	ending = 0.0
	entity = 0.0
	event = 0.0
	_hitch = 0.0
	_focus = Vector4.ZERO
	_focus_left = 0.0
	for f: String in PerceptionProfile.FAMILIES:
		families[f] = 0.0
	_publish()


## Staged weight of an effect family (already scaled by the comfort settings).
func fx(family: String) -> float:
	return float(families.get(family, 0.0))


## Add an event pulse (0..1). Pulses stack but are soft-clipped.
func pulse(amount: float) -> void:
	event = minf(1.2, event + amount * (1.0 - event * 0.5))


## A pulse at most once every `min_gap` seconds (for player-driven tools,
## which could otherwise strobe the room). Returns whether it pulsed.
func pulse_limited(amount: float, min_gap: float = 2.0) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_limited_pulse < min_gap:
		return false
	_last_limited_pulse = now
	pulse(amount)
	return true


## A temporal hitch: the shared breathing rhythm stalls for a moment.
func hitch(amount: float) -> void:
	_hitch = clampf(_hitch + amount, 0.0, 1.0)


## The object at `world_pos` is perceived larger for profile.focus_seconds.
func focus_at(world_pos: Vector3) -> void:
	_focus = Vector4(world_pos.x, world_pos.y, world_pos.z, 1.0)
	_focus_left = profile.focus_seconds
	pulse(profile.pulse_interact)


static func pulse_current(amount: float) -> void:
	if current:
		current.pulse(amount)


func add_fov(degrees: float) -> void:
	_fov += degrees


func add_shake(offset: Vector3) -> void:
	_shake += offset


func breath() -> float:
	return sin(breath_phase)


func _on_blink(_count: int, shifted: bool) -> void:
	if shifted and GameState.watch_active:
		pulse(profile.pulse_blink)


func _process(delta: float) -> void:
	var rate := 0.5 if GameState.is_ending() else 0.08
	var target := GameState.perception_target
	var forced := PerceptionSettings.forced_intensity()
	if forced >= 0.0 and not GameState.is_ending():
		target = forced
		rate = 0.5
	game_intensity = move_toward(game_intensity, target, delta * rate)
	_game_onset = move_toward(_game_onset, 1.0 if (GameState.watch_active or forced > 0.0) else 0.0, delta / 6.0)
	if override.active and GameState.is_ending():
		override.release() # the ending is never overridden
	override.update(delta)
	var ob := override.blend
	intensity = lerpf(game_intensity, maxf(game_intensity * 0.4, override.intensity_hint()), ob) if ob > 0.0 else game_intensity
	onset = maxf(_game_onset, ob * override.target("city")) if ob > 0.0 else _game_onset
	ending = move_toward(ending, 1.0 if GameState.is_ending() else 0.0, delta / 3.5)
	var proximity := GameState.entity_proximity() if GameState.world_shift_count > 0 else 0.0
	entity = lerpf(entity, proximity, 1.0 - exp(-delta * 2.0))
	_hitch = move_toward(_hitch, 0.0, delta * 1.6)
	var tempo := (1.0 + ending * 1.3) * (1.0 - 0.85 * _hitch)
	breath_phase = fmod(breath_phase + TAU / BREATH_PERIOD * tempo * delta, TAU * 1000.0)
	event = move_toward(event, 0.0, delta * profile.pulse_decay * (0.5 + event))
	_update_phone(delta)
	_update_families()
	if _focus_left > 0.0:
		_focus_left -= delta
		_focus.w = clampf(_focus_left / maxf(profile.focus_seconds, 0.01), 0.0, 1.0) * intensity
	else:
		_focus.w = 0.0
	_publish()

	_fov = 0.0
	_shake = Vector3.ZERO
	for e in get_tree().get_nodes_in_group(GROUP):
		if e.has_method(&"update_effect"):
			e.update_effect(self, delta)
	if player:
		player.fov_offset = _fov
		player.shake_offset = _shake


func _update_phone(delta: float) -> void:
	if _ring_clock < 0.0 or _phone == null:
		return
	if _phone.state != InGameTelephonyBridge.State.RINGING:
		_ring_clock = -1.0
		return
	# The bell rings for 2 s every 6 s; the room flinches with each burst.
	var before := fmod(_ring_clock, 6.0)
	_ring_clock += delta
	if fmod(_ring_clock, 6.0) < before or _ring_clock <= delta:
		pulse(profile.pulse_phone * maxf(0.3, intensity * 2.0))


func _update_families() -> void:
	var motion := PerceptionSettings.motion_scale()
	var image := PerceptionSettings.distortion_scale()
	var ob := override.blend
	for f: String in PerceptionProfile.FAMILIES:
		var w := profile.weight(f, game_intensity)
		w = maxf(w, ending * profile.ending_boost * 0.8)
		if f == "city":
			w *= _game_onset
		if ob > 0.0:
			w = lerpf(w, override.target(f), ob)
		w *= PerceptionSettings.family_weight(f) * (motion if f in MOTION_FAMILIES else image)
		families[f] = w


func _publish() -> void:
	ShaderGlobals.publish(&"psy_intensity", intensity)
	ShaderGlobals.publish(&"psy_onset", onset)
	ShaderGlobals.publish(&"psy_ending", ending)
	ShaderGlobals.publish(&"psy_entity", entity)
	ShaderGlobals.publish(&"psy_breath_phase", breath_phase)
	ShaderGlobals.publish(&"psy_event", event * PerceptionSettings.motion_scale())
	ShaderGlobals.publish(&"psy_focus", _focus)
	for f: String in families:
		if f == "trails":
			continue # driven on the CPU (AfterimageFx), not a shader global
		ShaderGlobals.publish(StringName("psy_fx_" + f), float(families[f]))
