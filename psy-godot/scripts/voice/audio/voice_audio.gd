class_name VoiceAudio
extends RefCounted
## Audio helpers for voice lines.


## RIFF/WAV (PCM 8/16-bit) -> AudioStreamWAV. Returns null for anything else.
static func wav_to_stream(bytes: PackedByteArray) -> AudioStreamWAV:
	if bytes.size() < 44 or bytes.slice(0, 4).get_string_from_ascii() != "RIFF" \
			or bytes.slice(8, 12).get_string_from_ascii() != "WAVE":
		return null
	var channels := 1
	var rate := 24000
	var bits := 16
	var data := PackedByteArray()
	var i := 12
	while i + 8 <= bytes.size():
		var cid := bytes.slice(i, i + 4).get_string_from_ascii()
		var size := bytes.decode_u32(i + 4)
		var start := i + 8
		if cid == "fmt " and start + 16 <= bytes.size():
			if bytes.decode_u16(start) != 1:
				return null # not PCM
			channels = bytes.decode_u16(start + 2)
			rate = bytes.decode_u32(start + 4)
			bits = bytes.decode_u16(start + 14)
		elif cid == "data":
			data = bytes.slice(start, mini(start + size, bytes.size()))
			break
		i = start + size + (size & 1)
	if data.is_empty() or (bits != 16 and bits != 8) or channels < 1 or channels > 2:
		return null
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS if bits == 16 else AudioStreamWAV.FORMAT_8_BITS
	wav.mix_rate = rate
	wav.stereo = channels == 2
	wav.data = data
	return wav


## Raw mono s16le -> AudioStreamWAV.
static func pcm_to_stream(pcm: PackedByteArray, rate: int = 24000) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = pcm
	return wav


static func stream_length(stream: AudioStream) -> float:
	if stream == null:
		return 0.0
	return stream.get_length()
