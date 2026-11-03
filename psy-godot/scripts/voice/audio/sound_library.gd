class_name SoundLibrary
extends RefCounted
## Non-speech sounds for the voice system (phone ring, line hiss...). Real
## recordings win: drop res://assets/audio/sfx/<id>.ogg (or .wav/.mp3) into
## the project and it is used instead of the synthesised ProcAudio fallback.
## These are never generated with TTS.

const ASSET_DIR := "res://assets/audio/sfx"
const EXTENSIONS := ["ogg", "wav", "mp3"]

static var _cache: Dictionary = {}


static func get_stream(id: StringName) -> AudioStream:
	if _cache.has(id):
		return _cache[id]
	var stream: AudioStream = null
	for ext: String in EXTENSIONS:
		var path := "%s/%s.%s" % [ASSET_DIR, id, ext]
		if ResourceLoader.exists(path):
			stream = load(path) as AudioStream
			if stream:
				break
	if stream == null:
		stream = ProcAudio.get_stream(id)
	_cache[id] = stream
	return stream


static func is_asset(id: StringName) -> bool:
	return get_stream(id) != null and get_stream(id).resource_path.begins_with(ASSET_DIR)


static func clear_cache() -> void:
	_cache.clear()
