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
		# Milestone 4 soundscape
		&"tick_rev": return _to_wav(_reverse(_knock(2300.0, 3400.0, 0.09)))
		&"whisper_a": return _to_wav(_whisper(2.6, 101))
		&"whisper_b": return _to_wav(_whisper(3.4, 202))
		&"whisper_c": return _to_wav(_whisper(1.8, 303))
		&"city_murmur": return _to_wav(_city_murmur(6.0), true)
		&"wind_gust": return _to_wav(_wind_gust(5.0))
		&"thunder_far": return _to_wav(_thunder_far(8.0))
		&"grass_rustle": return _to_wav(_grass_rustle(4.0), true)
		&"inhale": return _to_wav(_inhale(1.8))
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


# --- Milestone 4 -----------------------------------------------------------------

static func _reverse(s: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(s.size())
	for i in s.size():
		out[i] = s[s.size() - 1 - i]
	return out


## Two-pole resonator state: [y1, y2]. Returns the filtered sample.
static func _reson(x: float, freq: float, q: float, st: PackedFloat32Array) -> float:
	var w := TAU * freq / RATE
	var r := clampf(1.0 - w / (2.0 * q), 0.5, 0.9995)
	var y := (1.0 - r) * x + 2.0 * r * cos(w) * st[0] - r * r * st[1]
	st[1] = st[0]
	st[0] = y
	return y


## Unintelligible whispering: breath noise through two formant resonators that
## jump per syllable, with sibilant bursts between syllables. Not speech, and
## never TTS: it costs nothing at runtime and is cached like every ProcAudio sound.
static func _whisper(length: float, seed_v: int) -> PackedFloat32Array:
	const FORMANTS := [[730.0, 1090.0], [530.0, 1840.0], [300.0, 2250.0], [570.0, 840.0], [440.0, 1020.0]]
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var f1 := PackedFloat32Array([0.0, 0.0])
	var f2 := PackedFloat32Array([0.0, 0.0])
	var hp := 0.0
	var syl_left := 0
	var syl_len := 1
	var vowel: Array = FORMANTS[0]
	var sib_left := 0
	var i := 0
	while i < n:
		if syl_left <= 0:
			syl_len = int(rng.randf_range(0.11, 0.24) * RATE)
			syl_left = syl_len
			vowel = FORMANTS[rng.randi() % FORMANTS.size()]
			if rng.randf() < 0.45:
				sib_left = int(rng.randf_range(0.04, 0.1) * RATE)
			if rng.randf() < 0.12:
				# a breath-pause between words
				var gap := int(rng.randf_range(0.08, 0.22) * RATE)
				for g in mini(gap, n - i):
					s[i + g] = 0.0
				i += gap
				continue
		var white := rng.randf_range(-1.0, 1.0)
		var p := 1.0 - float(syl_left) / syl_len
		var env := sin(PI * clampf(p, 0.0, 1.0))
		var voiced := _reson(white, vowel[0], 6.0, f1) * 1.4 + _reson(white, vowel[1], 9.0, f2)
		hp += (white - hp) * 0.3
		var sib := 0.0
		if sib_left > 0:
			sib = (white - hp) * 0.35 * sin(PI * clampf(float(sib_left) / (0.1 * RATE), 0.0, 1.0))
			sib_left -= 1
		var phrase := sin(PI * float(i) / n)
		s[i] = (voiced * env * 2.2 + sib) * (0.35 + 0.65 * phrase) * 0.6
		syl_left -= 1
		i += 1
	return s


## A tiny city, alive: far-off chatter of very small voices, a cart rattle and a
## thin bell. Barely audible, only up close to the desk.
static func _city_murmur(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1891
	var f := PackedFloat32Array([0.0, 0.0])
	for k in 70:
		var start := rng.randi_range(0, n - 1)
		var dur := int(rng.randf_range(0.04, 0.12) * RATE)
		var f0 := rng.randf_range(520.0, 980.0)
		var formant := rng.randf_range(1800.0, 3200.0)
		var amp := rng.randf_range(0.05, 0.16)
		f[0] = 0.0
		f[1] = 0.0
		for j in dur:
			var idx := (start + j) % n
			var t := float(j) / RATE
			var buzz := sin(TAU * f0 * t) + 0.5 * sin(TAU * f0 * 2.0 * t)
			var e := sin(PI * float(j) / dur)
			s[idx] += _reson(buzz, formant, 5.0, f) * e * amp * 3.0
	# bell, twice per loop (whole cycles keep the loop clean)
	for b in 2:
		var start := int(n * (0.2 + b * 0.5))
		for j in int(1.4 * RATE):
			var idx := (start + j) % n
			var t := float(j) / RATE
			s[idx] += (sin(TAU * 2637.0 * t) + 0.4 * sin(TAU * 3951.0 * t)) * exp(-t * 3.5) * 0.05
	# soft hum of the streets
	var lp := 0.0
	for i in n:
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.02
		s[i] += lp * 0.4
	return _make_loopable(s, 0.4)


## One gust: wind swelling and fading, with a thin whistle that bends.
static func _wind_gust(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 61
	var lp := 0.0
	var wf := PackedFloat32Array([0.0, 0.0])
	for i in n:
		var p := float(i) / n
		var env := pow(sin(PI * p), 1.6)
		var white := rng.randf_range(-1.0, 1.0)
		lp += (white - lp) * (0.02 + 0.06 * env)
		var whistle := _reson(white, 620.0 + 380.0 * sin(PI * p) + 60.0 * sin(p * 23.0), 40.0, wf)
		s[i] = (lp * 5.0 + whistle * 0.5) * env
	return s


## Thunder too far away to have a crack: a long, low roll.
static func _thunder_far(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 71
	var lp := 0.0
	var lp2 := 0.0
	var lp3 := 0.0
	for i in n:
		var t := float(i) / RATE
		var env := (1.0 - exp(-t * 1.5)) * exp(-t * 0.45) * (0.75 + 0.25 * sin(t * 3.1 + sin(t * 0.9) * 2.0))
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.012
		lp2 += (lp - lp2) * 0.03
		lp3 += (lp2 - lp3) * 0.08
		s[i] = clampf(lp3 * 26.0 * env, -1.0, 1.0)
	return s


## Grass hissing in the wind: high noise in quick, uneven waves.
static func _grass_rustle(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 81
	var lp := 0.0
	var am := 0.0
	for i in n:
		var t := float(i) / RATE
		var white := rng.randf_range(-1.0, 1.0)
		lp += (white - lp) * 0.35
		var hi := white - lp
		am += (rng.randf() - am) * 0.0015
		var waves := 0.55 + 0.25 * sin(t * 2.3) + 0.2 * sin(t * 5.7 + 1.0)
		s[i] = hi * (0.25 + am) * waves * 0.5
	return _make_loopable(s, 0.5)


## A slow, deep intake of breath with a low swell under it (memory transitions).
static func _inhale(length: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 91
	var lp := 0.0
	for i in n:
		var p := float(i) / n
		var t := float(i) / RATE
		var env := smoothstep(0.0, 0.7, p) * (1.0 - smoothstep(0.85, 1.0, p))
		lp += (rng.randf_range(-1.0, 1.0) - lp) * (0.04 + 0.2 * p)
		var tone := sin(TAU * (48.0 + 20.0 * p) * t) * 0.25 * env
		s[i] = (lp * 1.8 * env + tone) * 0.7
	return s
