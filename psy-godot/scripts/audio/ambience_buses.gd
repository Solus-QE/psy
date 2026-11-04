class_name AmbienceBuses
extends RefCounted
## Runtime audio buses for the Milestone 4 soundscape (no bus layout file, like
## VoiceBuses). Everything sends into "Ambience", so the player's ambience
## volume and the voice ducking (AudioSettings) still apply.
##
##   Ambience (AudioSettings)  + [0] Transition low-pass, [1] Transition amplify
##       ◀─ MemoryAmbience    a deteriorating memory's own sounds:
##                            low-pass · delay/echo · chorus · light distortion
##       ◀─ RoomBleed         the Victorian room heard inside a memory:
##                            low-pass that opens as the room merges · reverb
##       ◀─ AmbienceWhisper   procedural whispers: high-pass · chorus · close reverb
##       ◀─ Afterimage        the world you just left, fading: reverb · low-pass

const AMBIENCE := &"Ambience"
const MEMORY := &"MemoryAmbience"
const ROOM_BLEED := &"RoomBleed"
const WHISPER := &"AmbienceWhisper"
const AFTERIMAGE := &"Afterimage"

## Effect indices.
const MEM_LPF := 0
const MEM_DELAY := 1
const MEM_CHORUS := 2
const MEM_DIST := 3
const BLEED_LPF := 0
const AMB_TRANSITION_LPF := 0
const AMB_TRANSITION_AMP := 1


static func ensure() -> void:
	if AudioServer.get_bus_index(AMBIENCE) == -1:
		_add(AMBIENCE, &"Master", [])
	var amb := AudioServer.get_bus_index(AMBIENCE)
	if not _has_transition(amb):
		var lpf := AudioEffectLowPassFilter.new()
		lpf.cutoff_hz = 20000.0
		AudioServer.add_bus_effect(amb, lpf, AMB_TRANSITION_LPF)
		AudioServer.add_bus_effect(amb, AudioEffectAmplify.new(), AMB_TRANSITION_AMP)
	if AudioServer.get_bus_index(MEMORY) == -1:
		var lpf := AudioEffectLowPassFilter.new()
		lpf.cutoff_hz = 20000.0
		var delay := AudioEffectDelay.new()
		delay.dry = 1.0
		delay.tap1_active = true
		delay.tap1_delay_ms = 310.0
		delay.tap1_level_db = -60.0
		delay.tap2_active = true
		delay.tap2_delay_ms = 470.0
		delay.tap2_level_db = -60.0
		delay.feedback_active = true
		delay.feedback_delay_ms = 620.0
		delay.feedback_level_db = -60.0
		var chorus := AudioEffectChorus.new()
		chorus.wet = 0.0
		chorus.dry = 1.0
		var dist := AudioEffectDistortion.new()
		dist.mode = AudioEffectDistortion.MODE_LOFI
		dist.drive = 0.0
		dist.post_gain = 0.0
		_add(MEMORY, AMBIENCE, [lpf, delay, chorus, dist])
	if AudioServer.get_bus_index(ROOM_BLEED) == -1:
		var lpf := AudioEffectLowPassFilter.new()
		lpf.cutoff_hz = 400.0
		var rev := AudioEffectReverb.new()
		rev.room_size = 0.55
		rev.wet = 0.35
		rev.dry = 0.85
		_add(ROOM_BLEED, AMBIENCE, [lpf, rev])
	if AudioServer.get_bus_index(WHISPER) == -1:
		var hpf := AudioEffectHighPassFilter.new()
		hpf.cutoff_hz = 300.0
		var chorus := AudioEffectChorus.new()
		chorus.wet = 0.4
		var rev := AudioEffectReverb.new()
		rev.room_size = 0.25
		rev.wet = 0.3
		_add(WHISPER, AMBIENCE, [hpf, chorus, rev])
	if AudioServer.get_bus_index(AFTERIMAGE) == -1:
		var rev := AudioEffectReverb.new()
		rev.room_size = 0.9
		rev.damping = 0.6
		rev.wet = 0.6
		rev.dry = 0.4
		var lpf := AudioEffectLowPassFilter.new()
		lpf.cutoff_hz = 2400.0
		_add(AFTERIMAGE, AMBIENCE, [rev, lpf])


## How far the memory's own sound has come apart (0 = intact).
static func set_memory_fragmentation(blur: float, fragment: float) -> void:
	var idx := AudioServer.get_bus_index(MEMORY)
	if idx == -1:
		return
	var lpf := AudioServer.get_bus_effect(idx, MEM_LPF) as AudioEffectLowPassFilter
	if lpf:
		# 20 kHz -> about 700 Hz: the memory goes muffled, as if heard through water.
		lpf.cutoff_hz = lerpf(20000.0, 700.0, pow(clampf(maxf(blur * 0.6, fragment), 0.0, 1.0), 0.7))
	var delay := AudioServer.get_bus_effect(idx, MEM_DELAY) as AudioEffectDelay
	if delay:
		var db := lerpf(-60.0, -7.0, clampf(fragment, 0.0, 1.0))
		delay.tap1_level_db = db
		delay.tap2_level_db = db - 4.0
		delay.feedback_level_db = lerpf(-60.0, -9.0, clampf(fragment, 0.0, 1.0))
	var chorus := AudioServer.get_bus_effect(idx, MEM_CHORUS) as AudioEffectChorus
	if chorus:
		chorus.wet = clampf(fragment * 0.7, 0.0, 0.7)
	var dist := AudioServer.get_bus_effect(idx, MEM_DIST) as AudioEffectDistortion
	if dist:
		dist.drive = clampf(fragment * 0.35, 0.0, 0.35)


## 0 = the room is a muffled presence behind the walls, 1 = fully here.
static func set_room_presence(presence: float) -> void:
	var idx := AudioServer.get_bus_index(ROOM_BLEED)
	if idx == -1:
		return
	var lpf := AudioServer.get_bus_effect(idx, BLEED_LPF) as AudioEffectLowPassFilter
	if lpf:
		lpf.cutoff_hz = lerpf(350.0, 16000.0, pow(clampf(presence, 0.0, 1.0), 1.6))


## World-change transition on the Ambience bus: `closed` 0 = open, 1 = muffled + dipped.
static func set_transition(closed: float) -> void:
	var idx := AudioServer.get_bus_index(AMBIENCE)
	if idx == -1 or not _has_transition(idx):
		return
	var c := clampf(closed, 0.0, 1.0)
	var lpf := AudioServer.get_bus_effect(idx, AMB_TRANSITION_LPF) as AudioEffectLowPassFilter
	lpf.cutoff_hz = lerpf(20000.0, 380.0, pow(c, 0.5))
	var amp := AudioServer.get_bus_effect(idx, AMB_TRANSITION_AMP) as AudioEffectAmplify
	amp.volume_db = -12.0 * c


static func _has_transition(idx: int) -> bool:
	return AudioServer.get_bus_effect_count(idx) >= 2 \
			and AudioServer.get_bus_effect(idx, AMB_TRANSITION_LPF) is AudioEffectLowPassFilter \
			and AudioServer.get_bus_effect(idx, AMB_TRANSITION_AMP) is AudioEffectAmplify


static func _add(bus: StringName, send: StringName, effects: Array) -> void:
	var idx := AudioServer.bus_count
	AudioServer.add_bus(idx)
	AudioServer.set_bus_name(idx, bus)
	AudioServer.set_bus_send(idx, send)
	for e: AudioEffect in effects:
		AudioServer.add_bus_effect(idx, e)
