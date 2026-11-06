class_name VoiceAudioStreamer
extends Node
## Plays a line while the director is still synthesising it: reads the
## chunked audio/l16 (24 kHz mono) response with HTTPClient and pushes frames
## into an AudioStreamGenerator. open() returns once the first audio arrives
## (or fails, and the caller falls back to whole files / the placeholder).

signal first_data(ok: bool)
signal finished

const RATE := 24000.0

var generator: AudioStreamGenerator
var done: bool = false
var failed: bool = false
var frames_pushed: int = 0
var _client := HTTPClient.new()
var _path: String = ""
var _headers := PackedStringArray()
var _state: int = 0 # 0 connecting, 1 requesting, 2 reading, 3 done
var _pending := PackedVector2Array()
var _odd_byte := PackedByteArray()
var _playback: AudioStreamGeneratorPlayback
var _started_at: int = 0
var _got_first: bool = false
var _deadline: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


## `url`: http:// (local director) or https:// (the hosted site, which also
## needs `headers`: the desktop link token).
func open(url: String, wait: float, headers: PackedStringArray = PackedStringArray()) -> bool:
	generator = AudioStreamGenerator.new()
	generator.mix_rate = RATE
	generator.buffer_length = 2.0
	_headers = headers
	var tls := url.begins_with("https://")
	if not tls and not url.begins_with("http://"):
		return false
	var parts := url.trim_prefix("https://").trim_prefix("http://").split("/", true, 1)
	var hostport := parts[0].split(":")
	_path = "/" + (parts[1] if parts.size() > 1 else "")
	var port := int(hostport[1]) if hostport.size() > 1 else (443 if tls else 80)
	if _client.connect_to_host(hostport[0], port, TLSOptions.client() if tls else null) != OK:
		return false
	_deadline = Time.get_ticks_msec() + int(wait * 1000.0)
	var ok: bool = await first_data
	return ok


## Start feeding a player that is already playing `generator`.
func attach(player: Node) -> void:
	_playback = player.get_stream_playback() as AudioStreamGeneratorPlayback
	_started_at = Time.get_ticks_msec()


## True once everything has been received and played out.
func is_finished() -> bool:
	if not done:
		return false
	if not _pending.is_empty():
		return false
	return Time.get_ticks_msec() - _started_at > int(frames_pushed / RATE * 1000.0) + 250


func _first(ok: bool) -> void:
	if not _got_first:
		_got_first = true
		first_data.emit(ok)


func _process(_delta: float) -> void:
	if _state < 3:
		_poll_http()
	if not _got_first and Time.get_ticks_msec() > _deadline:
		failed = true
		_state = 3
		_first(false)
	_feed()
	if done and _playback != null and is_finished():
		set_process(false)
		finished.emit()


func _poll_http() -> void:
	_client.poll()
	var status := _client.get_status()
	match status:
		HTTPClient.STATUS_CONNECTED:
			if _state == 0:
				_client.request(HTTPClient.METHOD_GET, _path, _headers)
				_state = 1
			elif _state == 1 and _client.has_response():
				_end(false) # a response without a body (204: no audio for this line)
			elif _state == 2:
				_end(true) # body complete
		HTTPClient.STATUS_BODY:
			if _client.get_response_code() != 200:
				_end(false)
				return
			_state = 2
			var chunk := _client.read_response_body_chunk()
			if not chunk.is_empty():
				_add_pcm(chunk)
				_first(true)
		HTTPClient.STATUS_CANT_CONNECT, HTTPClient.STATUS_CANT_RESOLVE, HTTPClient.STATUS_CONNECTION_ERROR, HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
			_end(false)
		HTTPClient.STATUS_DISCONNECTED:
			if _state >= 1:
				_end(_got_first)


func _end(ok: bool) -> void:
	_state = 3
	done = true
	failed = not ok and not _got_first
	_first(ok and _got_first)


func _add_pcm(bytes: PackedByteArray) -> void:
	if not _odd_byte.is_empty():
		bytes = _odd_byte + bytes
		_odd_byte = PackedByteArray()
	if bytes.size() % 2 == 1:
		_odd_byte = bytes.slice(bytes.size() - 1)
		bytes = bytes.slice(0, bytes.size() - 1)
	var n := bytes.size() / 2
	var frames := PackedVector2Array()
	frames.resize(n)
	for i in n:
		var v := bytes.decode_s16(i * 2) / 32768.0
		frames[i] = Vector2(v, v)
	_pending.append_array(frames)


func _feed() -> void:
	if _playback == null or _pending.is_empty():
		return
	var room := _playback.get_frames_available()
	if room <= 0:
		return
	var n := mini(room, _pending.size())
	_playback.push_buffer(_pending.slice(0, n))
	frames_pushed += n
	_pending = _pending.slice(n)
