class_name ProcAudio
extends RefCounted
## Synthesised placeholder sounds (no external assets). Streams are cached.
## Replace with recorded audio later by swapping what these return.

const RATE := 22050

static var _cache: Dictionary = {}


static func get_stream(id: StringName) -> AudioStreamWAV:
	if not _cache.has(id):
		_cache[id] = _create(id)
	return _cache[id]


## Release cached streams (called on shutdown so nothing outlives the engine).
static func clear_cache() -> void:
	_cache.clear()


static func _create(id: StringName) -> AudioStreamWAV:
	match id:
		&"tick": return _to_wav(_knock(2300.0, 3400.0, 0.06))
		&"tock": return _to_wav(_knock(1700.0, 2600.0, 0.07))
		&"watch_tick": return _to_wav(_knock(4200.0, 6100.0, 0.025))
		&"wind_up": return _to_wav(_ratchet(1.8))
		&"breath": return _to_wav(_breath(5.0), true)
		&"wind": return _to_wav(_wind(8.0), true)
		&"rain": return _to_wav(_rain(4.0), true)
		&"thunder": return _to_wav(_thunder(6.0))
		&"fire": return _to_wav(_fire(4.0), true)
		&"drone": return _to_wav(_drone(6.0), true)
		&"phone_ring": return _to_wav(_phone_ring(), true)
		&"line_hiss": return _to_wav(_line_hiss(4.0), true)
	push_warning("ProcAudio: unknown sound '%s'" % id)
	return _to_wav(PackedFloat32Array([0.0]))


static func _to_wav(samples: PackedFloat32Array, loop: bool = false) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.data = data
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = samples.size()
	return wav


## Crossfades the tail into the head so a loop has no click.
static func _make_loopable(s: PackedFloat32Array, fade_seconds: float) -> PackedFloat32Array:
	var n := int(fade_seconds * RATE)
	var out_len := s.size() - n
	var out := PackedFloat32Array()
	out.resize(out_len)
	for i in out_len:
		out[i] = s[i]
	for i in n:
		var t := float(i) / n
		out[i] = s[out_len + i] * (1.0 - t) + s[i] * t
	return out


static func _knock(f1: float, f2: float, length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(f1)
	for i in n:
		var t := float(i) / RATE
		var env := exp(-t * 90.0)
		s[i] = (sin(TAU * f1 * t) * 0.6 + sin(TAU * f2 * t) * 0.3 + rng.randf_range(-1, 1) * 0.4 * exp(-t * 400.0)) * env * 0.8
	return s


static func _ratchet(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var click_t := 0.0
	var next_click := 0.0
	for i in n:
		var t := float(i) / RATE
		if t >= next_click:
			click_t = 0.0
			next_click = t + lerpf(0.09, 0.03, t / length)
		click_t += 1.0 / RATE
		s[i] = (rng.randf_range(-1, 1) * 0.5 + sin(TAU * 3800.0 * t) * 0.5) * exp(-click_t * 250.0) * 0.6
	return s


static func _breath(period: float) -> PackedFloat32Array:
	var n := int(period * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var p := float(i) / n
		var env := 0.0
		var bright := 0.0
		if p < 0.38:
			env = sin(PI * p / 0.38) * 0.8
			bright = 0.18
		elif p > 0.45 and p < 0.92:
			env = sin(PI * (p - 0.45) / 0.47)
			bright = 0.1
		var white := rng.randf_range(-1, 1)
		lp += (white - lp) * (0.05 + bright)
		lp2 += (lp - lp2) * 0.3
		s[i] = (lp - lp2 * 0.6) * env * 1.6
	return s


static func _wind(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 21
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		var gust := 0.55 + 0.3 * sin(t * 0.7) + 0.15 * sin(t * 1.9 + 1.0)
		lp += (rng.randf_range(-1, 1) - lp) * (0.01 + 0.03 * gust)
		s[i] = lp * 6.0 * gust
	return _make_loopable(s, 1.0)


static func _rain(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 31
	var lp := 0.0
	var drop := 0.0
	for i in n:
		var white := rng.randf_range(-1, 1)
		lp += (white - lp) * 0.5
		if rng.randf() < 0.002:
			drop = rng.randf_range(0.3, 0.8)
		drop *= 0.985
		s[i] = (white - lp) * 0.35 + white * drop * 0.4
	return _make_loopable(s, 0.5)


static func _thunder(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 41
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / RATE
		var crack := exp(-t * 18.0) * 0.6
		var rumble := (1.0 - exp(-t * 6.0)) * exp(-t * 0.7) * (0.7 + 0.3 * sin(t * 5.0 + sin(t * 1.3) * 3.0))
		var white := rng.randf_range(-1, 1)
		lp += (white - lp) * 0.02
		lp2 += (lp - lp2) * 0.05
		s[i] = clampf(white * crack * 0.5 + lp2 * 14.0 * rumble + lp * 3.0 * rumble, -1.0, 1.0)
	return s


static func _fire(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 51
	var lp := 0.0
	var pop := 0.0
	for i in n:
		var white := rng.randf_range(-1, 1)
		lp += (white - lp) * 0.04
		if rng.randf() < 0.0008:
			pop = rng.randf_range(0.4, 1.0)
		pop *= 0.93
		s[i] = lp * 2.5 + white * pop * 0.6
	return _make_loopable(s, 0.5)


static func _drone(length: float) -> PackedFloat32Array:
	# Frequencies chosen so every partial completes whole cycles in `length`.
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / RATE
		var v := sin(TAU * 55.0 * t) * 0.4 + sin(TAU * 55.5 * t) * 0.3 + sin(TAU * 82.5 * t) * 0.2 \
				+ sin(TAU * 110.5 * t) * 0.12 * (0.5 + 0.5 * sin(TAU * t / length * 2.0))
		s[i] = v * 0.5
	return s


## Old electromechanical bell: two seconds of a 20 Hz hammered bell, four of silence.
static func _phone_ring() -> PackedFloat32Array:
	var n := int(6.0 * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / RATE
		var cycle := fmod(t, 6.0)
		if cycle > 2.0:
			continue
		var strike := fmod(t * 20.0, 1.0)
		var env := exp(-strike * 5.0) * minf(1.0, cycle / 0.02) * minf(1.0, (2.0 - cycle) / 0.05)
		var v := sin(TAU * 1130.0 * t) * 0.5 + sin(TAU * 1690.0 * t) * 0.3 + sin(TAU * 2610.0 * t) * 0.15
		s[i] = v * env * 0.55
	return s


## Telephone line: band-limited hiss with sparse crackle.
static func _line_hiss(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var lp := 0.0
	var hp := 0.0
	for i in n:
		var w := rng.randf_range(-1.0, 1.0)
		lp += (w - lp) * 0.25
		hp = lp - hp * 0.0 - (lp * 0.02)
		var crackle := rng.randf_range(-1.0, 1.0) * 0.6 if rng.randf() < 0.0008 else 0.0
		s[i] = hp * 0.08 + crackle
	return _make_loopable(s, 0.2)
