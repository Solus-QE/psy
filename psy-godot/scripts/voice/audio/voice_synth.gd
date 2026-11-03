class_name VoiceSynth
extends RefCounted
## Placeholder voice used when there is no TTS audio (mock mode, no key,
## budget reached, director offline). It is not speech: syllable-timed
## glottal buzz and breath noise shaped by vowel formants, with the persona's
## pitch, breathiness and pace, so each voice stays recognisable and
## unintelligible, like something talking through a wall. Results are cached.

const RATE := 16000
const MAX_SECONDS := 10.0
const CACHE_SIZE := 48
## [F1, F2] in Hz for a, e, i, o, u, schwa.
const VOWELS := [[730.0, 1090.0], [530.0, 1840.0], [300.0, 2250.0], [570.0, 840.0], [320.0, 900.0], [500.0, 1500.0]]

static var _cache: Dictionary = {}
static var _order: Array[String] = []
static var _vowel_re: RegEx
static var _token_re: RegEx


static func clear_cache() -> void:
	_cache.clear()
	_order.clear()


## `params`: {"f0": Hz, "breath": 0..1, "rate": syllables/s} (persona audio.synth).
static func generate(text: String, params: Dictionary, delivery: String = "speak") -> AudioStreamWAV:
	var key := "%s|%s|%s" % [text, str(params), delivery]
	if _cache.has(key):
		return _cache[key]
	var wav := _render(text, params, delivery)
	_cache[key] = wav
	_order.append(key)
	while _order.size() > CACHE_SIZE:
		_cache.erase(_order.pop_front())
	return wav


static func _plan(text: String, rate: float, rng: RandomNumberGenerator) -> Array:
	## -> [[kind, seconds, vowel index, pitch multiplier]]  kind: 0 syllable, 1 gap, 2 breath
	if _vowel_re == null:
		_vowel_re = RegEx.create_from_string("[aeiouy]+")
		_token_re = RegEx.create_from_string("<[a-z \\-]+>|[^\\s<]+")
	var plan: Array = []
	var syl := 1.0 / maxf(rate, 1.0)
	for m in _token_re.search_all(text.to_lower()):
		var tok := m.get_string()
		if tok.begins_with("<"):
			match tok:
				"<laugh>", "<giggle>", "<chuckle>", "<snicker>":
					for i in 4:
						plan.append([0, syl * 0.45, 0, 1.35 - i * 0.05])
						plan.append([1, syl * 0.15, 0, 1.0])
				"<sigh>", "<breath>", "<exhales>", "<heavy breath>":
					plan.append([2, 0.7, 5, 1.0])
				"<long pause>":
					plan.append([1, 0.9, 0, 1.0])
				_:
					plan.append([1, 0.3, 0, 1.0])
			continue
		var n := maxi(1, _vowel_re.search_all(tok).size())
		for i in mini(n, 5):
			plan.append([0, syl * rng.randf_range(0.7, 1.3), rng.randi() % VOWELS.size(), rng.randf_range(0.94, 1.08)])
		var pause := 0.07
		if tok.ends_with(",") or tok.ends_with(";"):
			pause = 0.25
		elif tok.ends_with(".") or tok.ends_with("?") or tok.ends_with("!"):
			pause = 0.45
		elif tok.ends_with("..."):
			pause = 0.7
		plan.append([1, pause * rng.randf_range(0.8, 1.3), 0, 1.0])
	return plan


static func _render(text: String, params: Dictionary, delivery: String) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(text + str(params))
	var f0 := clampf(float(params.get("f0", 140.0)), 50.0, 500.0)
	var breath := clampf(float(params.get("breath", 0.4)), 0.0, 1.0)
	var rate := clampf(float(params.get("rate", 4.0)), 1.5, 8.0)
	var level := 0.8
	match delivery:
		"whisper":
			breath = 1.0
		"breathy":
			breath = maxf(breath, 0.75)
		"mumble":
			rate *= 0.85
			level = 0.6
		"murmur":
			breath = maxf(breath, 0.6)
			level = 0.45
	var voiced := 1.0 - breath * 0.85
	var plan := _plan(text, rate, rng)
	var total := 0.0
	for seg: Array in plan:
		total += seg[1]
	total = minf(total + 0.25, MAX_SECONDS)
	var n := int(total * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var pos := 0
	var phase := 0.0
	# Two resonators (F1, F2) shared by buzz and noise, retuned per syllable.
	var y1a := 0.0
	var y2a := 0.0
	var y1b := 0.0
	var y2b := 0.0
	var t_global := 0.0
	for seg: Array in plan:
		var len_s: int = int(float(seg[1]) * RATE)
		if pos + len_s >= n:
			len_s = n - pos - 1
		if len_s <= 0:
			break
		var kind: int = seg[0]
		if kind == 1:
			pos += len_s
			continue
		var formants: Array = VOWELS[seg[2]]
		var fa: float = formants[0] * rng.randf_range(0.9, 1.1)
		var fb: float = formants[1] * rng.randf_range(0.9, 1.1)
		var ra := exp(-PI * 90.0 / RATE)
		var rb := exp(-PI * 140.0 / RATE)
		var b1a := 2.0 * ra * cos(TAU * fa / RATE)
		var b1b := 2.0 * rb * cos(TAU * fb / RATE)
		var b2a := -ra * ra
		var b2b := -rb * rb
		var pitch_mul: float = seg[3]
		var seg_voiced := voiced if kind == 0 else 0.0
		var seg_noise := (0.15 + breath) if kind == 0 else 0.9
		for i in len_s:
			var x := float(i) / len_s
			var env := minf(1.0, x / 0.12) * minf(1.0, (1.0 - x) / 0.35)
			var decl := 1.12 - 0.25 * (t_global / total)
			var f := f0 * pitch_mul * decl * (1.0 + 0.02 * sin(t_global * 31.0))
			phase = fmod(phase + f / RATE, 1.0)
			var src := (1.0 - 2.0 * phase) * seg_voiced + rng.randf_range(-1.0, 1.0) * seg_noise
			var ya := (1.0 - ra) * src + b1a * y1a + b2a * y2a
			y2a = y1a
			y1a = ya
			var yb := (1.0 - rb) * src + b1b * y1b + b2b * y2b
			y2b = y1b
			y1b = yb
			out[pos + i] = (ya + yb * 0.6) * env
			t_global += 1.0 / RATE
		pos += len_s
	var peak := 0.0001
	for i in n:
		peak = maxf(peak, absf(out[i]))
	var data := PackedByteArray()
	data.resize(n * 2)
	var g := level / peak
	for i in n:
		data.encode_s16(i * 2, int(clampf(out[i] * g, -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	return wav
