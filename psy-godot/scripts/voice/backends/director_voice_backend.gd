class_name DirectorVoiceBackend
extends VoiceBackend
## Talks to the local voice director (tools/voice_director/voice_director.py).
## Events go out as small POSTs; lines come back over one long-poll request
## (the director answers as soon as something is said, so the game never
## polls the LLM and costs nothing while the voices are quiet). Audio is
## fetched per line, streamed while it is synthesised when possible.
## The game holds no credentials: only the director's localhost URL.

signal health_checked(ok: bool, info: Dictionary)
## The director was restarted under us (its stream started over): the owner
## should send a fresh session context.
signal resynced

const MAX_BODY := 512 * 1024
const MAX_AUDIO := 16 * 1024 * 1024

var base_url: String = ""
var health: Dictionary = {}
var failures: int = 0
var last_error: String = ""
var _seq: int = 0
var _running: bool = false
var _session_id: String = ""
## Identifies this game to a shared (hosted) director: only one game at a time
## holds the voices; another one is told "busy" (409) and stays offline.
var client_id: String = Crypto.new().generate_random_bytes(8).hex_encode()


func _init(url: String = "") -> void:
	base_url = url.rstrip("/")


func backend_name() -> String:
	return "director"


func is_ready() -> bool:
	return _running


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


## -> {"ok", "code", "data": Dictionary, "body": PackedByteArray, "headers", "error"}
func request(method: int, path: String, body: Variant = null, timeout: float = -1.0, max_bytes: int = MAX_BODY) -> Dictionary:
	if not is_inside_tree():
		return {"ok": false, "code": 0, "data": {}, "error": "not in tree"}
	var http := HTTPRequest.new()
	http.timeout = timeout if timeout > 0.0 else (config.request_timeout if config else 6.0)
	http.body_size_limit = max_bytes
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(http)
	var headers := PackedStringArray(["Content-Type: application/json"])
	headers.append_array(_client_headers())
	var payload := JSON.stringify(body) if body != null else ""
	var err := http.request(base_url + path, headers, method, payload)
	if err != OK:
		http.queue_free()
		return {"ok": false, "code": 0, "data": {}, "error": "request failed to start (%d)" % err}
	var reply: Array = await http.request_completed
	http.queue_free()
	var result: int = reply[0]
	var code: int = reply[1]
	var bytes: PackedByteArray = reply[3]
	if result != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "code": code, "data": {}, "error": "director unreachable (%s)" % LlmMemoryGenerator._result_name(result)}
	var data: Dictionary = {}
	var content_type := ""
	for h: String in reply[2]:
		if h.to_lower().begins_with("content-type:"):
			content_type = h.substr(13).strip_edges().to_lower()
	if content_type.begins_with("application/json"):
		var parsed: Variant = JSON.parse_string(bytes.get_string_from_utf8())
		if parsed is Dictionary:
			data = parsed
	var ok := code >= 200 and code < 300 and (data.is_empty() or bool(data.get("ok", true)))
	var error := "" if ok else str(data.get("error", "HTTP %d" % code)).left(300)
	if code == 409:
		error = "the voices are with another listener (offline voices until they are free)"
	elif code == 401 or code == 403:
		error = "not signed in to the voices (pause menu: Connect)" if ServiceEndpoints.remote_mode() == "desktop" \
				else "not allowed (HTTP %d)" % code
	return {"ok": ok, "code": code, "data": data, "body": bytes, "headers": reply[2], "error": error}


## Who this game is (X-Psy-Client) and, when linked, the desktop token.
func _client_headers() -> PackedStringArray:
	var h := PackedStringArray(["X-Psy-Client: " + client_id])
	h.append_array(ServiceEndpoints.auth_headers())
	return h


func probe() -> bool:
	var r := await request(HTTPClient.METHOD_GET, "/health", null, 2.0)
	health = r.data if r.ok else {}
	if not r.ok:
		last_error = r.error
	health_checked.emit(r.ok, health)
	return r.ok


func start_session(context: Dictionary) -> void:
	var r := await request(HTTPClient.METHOD_POST, "/v1/session", context)
	if not r.ok:
		_fail("session", r.error)
		return
	_session_id = str(r.data.get("session_id", ""))
	# Only lines from now on.
	var s := await request(HTTPClient.METHOD_GET, "/v1/stream?after=0&wait=0")
	_seq = int(s.data.get("seq", 0)) if s.ok else 0
	if not _running:
		_running = true
		_poll_loop()


func stop() -> void:
	_running = false


## The director restarted: send the session context again and remember the
## new session id (real phone calls are bound to it).
func resync_session(context: Dictionary) -> void:
	var r := await request(HTTPClient.METHOD_POST, "/v1/session", context)
	if r.ok:
		_session_id = str(r.data.get("session_id", ""))


func _poll_loop() -> void:
	while _running and is_inside_tree():
		var wait := config.stream_wait if config else 15.0
		var r := await request(HTTPClient.METHOD_GET, "/v1/stream?after=%d&wait=%d" % [_seq, int(wait)], null, wait + 8.0)
		if not _running:
			return
		if not r.ok:
			if _fail("stream", r.error):
				return
			await get_tree().create_timer(1.0, true).timeout
			continue
		failures = 0
		var server_seq := int(r.data.get("seq", _seq))
		if server_seq < _seq:
			# The director restarted: its stream starts again from zero.
			_seq = 0
			error_reported.emit("connection", "voice director restarted; resynchronising")
			await probe()
			resynced.emit()
			continue
		_seq = maxi(_seq, server_seq)
		for item: Variant in r.data.get("items", []):
			if item is Dictionary:
				_handle(item)


func _handle(item: Dictionary) -> void:
	match str(item.get("type", "")):
		"utterance":
			utterance.emit(VoiceUtterance.from_dict(item))
		"conversation":
			conversation_changed.emit(item)
		"error":
			error_reported.emit(str(item.get("source", "director")), str(item.get("message", "")))
		"phone":
			phone_event.emit(item)
		"council":
			council_event.emit(item)


## Counts a failure; returns true (and emits lost) once the limit is reached.
func _fail(what: String, error: String) -> bool:
	failures += 1
	last_error = "%s: %s" % [what, error]
	error_reported.emit("connection", last_error)
	var limit := config.max_failures if config else 3
	if failures >= limit and _running:
		_running = false
		lost.emit(last_error)
		return true
	return false


func _post(path: String, body: Dictionary) -> Dictionary:
	var r := await request(HTTPClient.METHOD_POST, path, body)
	if not r.ok:
		if r.code == 0:
			_fail(path, r.error)
		else:
			error_reported.emit("director", "%s: %s" % [path, r.error])
	return r


func send_event(kind: String, detail: String = "", data: Dictionary = {}, importance: float = -1.0) -> void:
	var body := {"kind": kind, "detail": detail.left(300), "data": data}
	if importance >= 0.0:
		body["importance"] = importance
	await _post("/v1/events", body)


func start_conversation(topic: String, participants: Array = [], turns: int = 4, background: bool = false) -> void:
	await _post("/v1/conversations", {"topic": topic, "participants": participants.map(func(x: Variant) -> String: return str(x)),
		"turns": turns, "background": background})


func stop_all() -> void:
	await _post("/v1/stop", {})


func silence(seconds: float) -> void:
	await _post("/v1/silence", {"seconds": seconds})


func address(agent: StringName, prompt: String = "") -> void:
	await _post("/v1/address", {"agent": String(agent), "prompt": prompt})


func say(agent: StringName, text: String) -> void:
	await _post("/v1/address", {"agent": String(agent), "prompt": text})


func convene_council(council_id: String, description: String) -> Dictionary:
	var r := await request(HTTPClient.METHOD_POST, "/v1/council", {"council_id": council_id, "description": description.left(1200)}, 10.0)
	if not r.ok:
		return {"ok": false, "error": r.error}
	return {"ok": true, "error": "", "members": r.data.get("members", [])}


func call_start(agent: StringName = &"") -> Dictionary:
	var r := await request(HTTPClient.METHOD_POST, "/v1/call/start", {"agent": String(agent)}, 40.0)
	if not r.ok:
		return {"ok": false, "error": r.error}
	return {"ok": true, "call_id": str(r.data.get("call_id", "")), "agent": StringName(str(r.data.get("agent", ""))),
		"line": VoiceUtterance.from_dict(r.data.get("line", {}))}


func typed_phone_opening(agent: StringName) -> Dictionary:
	if not bool(health.get("typed_phone_opening", false)):
		return {}
	var r := await request(HTTPClient.METHOD_POST, "/v1/call/start",
		{"agent": String(agent), "opening_only": true}, 3.0)
	if not r.ok or not r.data.has("line"):
		return {}
	return await fetch_audio(VoiceUtterance.from_dict(r.data.line))


func call_reply(call_id: String, text: String) -> Dictionary:
	var r := await request(HTTPClient.METHOD_POST, "/v1/call/reply", {"call_id": call_id, "text": text}, 40.0)
	if not r.ok:
		return {"ok": false, "error": r.error}
	return {"ok": true, "line": VoiceUtterance.from_dict(r.data.get("line", {})), "done": bool(r.data.get("done", false))}


func call_end(call_id: String) -> Dictionary:
	var r := await request(HTTPClient.METHOD_POST, "/v1/call/end", {"call_id": call_id})
	if not r.ok:
		return {"ok": false, "error": r.error}
	return {"ok": true, "transcript": str(r.data.get("transcript", "")), "answers": r.data.get("answers", [])}


func fetch_audio(u: VoiceUtterance) -> Dictionary:
	if u.audio_status == "none" or u.audio_status == "error":
		return {}
	var wait := config.audio_wait_limit if config else 7.0
	var tts: Dictionary = health.get("tts", {})
	if (config == null or config.use_streaming_audio) and bool(tts.get("streaming", false)):
		var started := Time.get_ticks_msec()
		var streamer := VoiceAudioStreamer.new()
		add_child(streamer)
		if await streamer.open(base_url + "/v1/audio/%s?stream=1" % u.id.uri_encode(), wait, _client_headers()):
			return {"stream": streamer.generator, "streamer": streamer, "info": "stream"}
		streamer.queue_free()
		# Streaming failed: try the whole file with the time that is left.
		wait -= (Time.get_ticks_msec() - started) / 1000.0
		if wait < 0.5:
			return {}
	var r := await request(HTTPClient.METHOD_GET, "/v1/audio/%s" % u.id.uri_encode(), null, wait, MAX_AUDIO)
	if r.code != 200 or r.body.is_empty():
		return {}
	var stream := VoiceAudio.wav_to_stream(r.body)
	if stream == null:
		error_reported.emit("audio", "unreadable audio for %s" % u.id)
		return {}
	return {"stream": stream, "streamer": null, "info": "wav"}


func session_id() -> String:
	return _session_id


func _phone(method: int, path: String, body: Variant = null, timeout: float = 8.0) -> Dictionary:
	var r := await request(method, path, body, timeout)
	var out: Dictionary = r.data.duplicate()
	out["ok"] = r.ok
	if not r.ok:
		out["error"] = r.error if r.error != "" else "HTTP %d" % r.code
		out["code"] = str(r.data.get("code", "unreachable" if r.code == 0 else "error"))
	return out


func phone_capabilities() -> Dictionary:
	var r := await _phone(HTTPClient.METHOD_GET, "/v1/phone", null, 3.0)
	if not r.ok:
		return {"ready": false, "provider": "none", "reason": r.error, "simulated": false}
	return r


func phone_request(number: String, sim_scenario: String = "") -> Dictionary:
	return await _phone(HTTPClient.METHOD_POST, "/v1/phone/request",
		{"number": number, "session_id": _session_id, "sim_scenario": sim_scenario})


func phone_confirm(request_id: String, confirm_token: String) -> Dictionary:
	return await _phone(HTTPClient.METHOD_POST, "/v1/phone/confirm",
		{"request_id": request_id, "confirm_token": confirm_token, "session_id": _session_id}, 15.0)


func phone_cancel(phone_call_id: String) -> Dictionary:
	return await _phone(HTTPClient.METHOD_POST, "/v1/phone/cancel", {"phone_call_id": phone_call_id, "session_id": _session_id}, 15.0)


func phone_status(phone_call_id: String) -> Dictionary:
	return await _phone(HTTPClient.METHOD_GET, "/v1/phone/%s?session_id=%s" % [phone_call_id.uri_encode(), _session_id.uri_encode()], null, 4.0)


func phone_ack(phone_call_id: String, result_id: String) -> Dictionary:
	return await _phone(HTTPClient.METHOD_POST, "/v1/phone/ack",
		{"phone_call_id": phone_call_id, "result_id": result_id, "session_id": _session_id})


func phone_sim_say(phone_call_id: String, text: String) -> Dictionary:
	return await _phone(HTTPClient.METHOD_POST, "/v1/phone/sim_say",
		{"phone_call_id": phone_call_id, "text": text, "session_id": _session_id})


func status() -> Dictionary:
	return {"backend": "director", "url": base_url, "session": _session_id, "seq": _seq, "failures": failures,
		"last_error": last_error, "health": health}
