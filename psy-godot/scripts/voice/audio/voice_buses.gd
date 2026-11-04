class_name VoiceBuses
extends RefCounted
## Audio buses for the voices, created at runtime (the project has no bus
## layout file, so nothing else is affected):
##
##   Master ◀─ Voices (compressor) ◀─ VoiceDirect      light room
##                                 ◀─ VoiceWhisper     high-pass, close reverb, chorus
##                                 ◀─ VoiceDistort     pitched down, overdrive, long reverb
##                                 ◀─ VoiceBackground  muffled, distant, ducked
##                                 ◀─ VoiceMuffled     muffled like the background but never ducked:
##                                                     foreground lines of a "background" voice (the Tenant)
##          ◀─ VoicePhone (band-limited telephone line)

const VOICES := &"Voices"
const BUS_FOR := {"direct": &"VoiceDirect", "whisper": &"VoiceWhisper", "distort": &"VoiceDistort", "background": &"VoiceBackground"}
const PHONE := &"VoicePhone"
## Foreground lines of a persona whose bus is "background". Putting them on
## VoiceBackground made the voice duck itself (the bus drops 8 dB whenever a
## foreground line plays, including that one) and become inaudible.
const MUFFLED := &"VoiceMuffled"


static func ensure(config: VoiceConfig = null) -> void:
	if AudioServer.get_bus_index(VOICES) == -1:
		_add(VOICES, &"Master", [_compressor()])
		_add(&"VoiceDirect", VOICES, [_reverb(0.35, 0.12)])
		_add(&"VoiceWhisper", VOICES, [_hpf(220.0), _chorus(), _reverb(0.2, 0.22)])
		var shift := AudioEffectPitchShift.new()
		shift.pitch_scale = 0.88
		var dist := AudioEffectDistortion.new()
		dist.mode = AudioEffectDistortion.MODE_OVERDRIVE
		dist.drive = 0.15
		dist.post_gain = -4.0
		_add(&"VoiceDistort", VOICES, [shift, dist, _reverb(0.8, 0.3)])
		_add(&"VoiceBackground", VOICES, [_lpf(1700.0), _reverb(0.7, 0.45)])
		_add(MUFFLED, VOICES, [_lpf(3200.0), _reverb(0.55, 0.3)])
		var phone_dist := AudioEffectDistortion.new()
		phone_dist.mode = AudioEffectDistortion.MODE_CLIP
		phone_dist.drive = 0.25
		phone_dist.post_gain = -2.0
		_add(PHONE, &"Master", [_hpf(320.0), _lpf(3300.0), phone_dist])
	# Voices / phone levels are owned by AudioSettings (player settings + the
	# config offsets); the background level is the ducking base.
	if config:
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index(&"VoiceBackground"), config.background_volume_db)


static func bus_for(name: String) -> StringName:
	return BUS_FOR.get(name, &"VoiceDirect")


## More grit and space as perception intensifies (0..1).
static func set_intensity(intensity: float) -> void:
	var idx := AudioServer.get_bus_index(&"VoiceDistort")
	if idx == -1:
		return
	var dist := AudioServer.get_bus_effect(idx, 1) as AudioEffectDistortion
	if dist:
		dist.drive = lerpf(0.1, 0.55, clampf(intensity, 0.0, 1.0))
	var rev := AudioServer.get_bus_effect(idx, 2) as AudioEffectReverb
	if rev:
		rev.wet = lerpf(0.25, 0.55, clampf(intensity, 0.0, 1.0))


## Lower the background chatter while something important is said.
static func duck_background(amount_db: float, base_db: float) -> void:
	var idx := AudioServer.get_bus_index(&"VoiceBackground")
	if idx != -1:
		AudioServer.set_bus_volume_db(idx, base_db + amount_db)


static func _add(name: StringName, send: StringName, effects: Array) -> void:
	var idx := AudioServer.bus_count
	AudioServer.add_bus(idx)
	AudioServer.set_bus_name(idx, name)
	AudioServer.set_bus_send(idx, send)
	for e: AudioEffect in effects:
		AudioServer.add_bus_effect(idx, e)


static func _compressor() -> AudioEffectCompressor:
	var c := AudioEffectCompressor.new()
	c.threshold = -16.0
	c.ratio = 3.0
	return c


static func _reverb(room: float, wet: float) -> AudioEffectReverb:
	var r := AudioEffectReverb.new()
	r.room_size = room
	r.wet = wet
	r.dry = 1.0 - wet * 0.5
	r.damping = 0.6
	return r


static func _hpf(hz: float) -> AudioEffectHighPassFilter:
	var f := AudioEffectHighPassFilter.new()
	f.cutoff_hz = hz
	return f


static func _lpf(hz: float) -> AudioEffectLowPassFilter:
	var f := AudioEffectLowPassFilter.new()
	f.cutoff_hz = hz
	return f


static func _chorus() -> AudioEffectChorus:
	var c := AudioEffectChorus.new()
	c.wet = 0.3
	c.dry = 0.85
	return c
