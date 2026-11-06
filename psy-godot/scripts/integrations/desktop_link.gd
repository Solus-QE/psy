class_name DesktopLink
extends Node
## "Connect to the voices" for the downloaded game (pause menu).
##
##   1. a random code; the browser opens https://secret.cesure.xyz/link?c=CODE
##   2. the player signs in there (Cloudflare Access: invited emails only) and
##      presses Allow; the site keeps a signed token for this code for 5 minutes
##   3. this node polls /dapi/link?c=CODE, receives the token once, saves it
##      (user://link.cfg) and points the voices and the memory generator at the site
##
## The token only says who the player is. The API keys never leave the home
## computer. Disconnect deletes the token and goes back to the local or
## offline voices.

signal status_changed(text: String)
signal linked(email: String)

const POLL_SECONDS := 2.0
const GIVE_UP_SECONDS := 300.0

var busy: bool = false
var _code: String = ""
var _cancel: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func is_linked() -> bool:
	return ServiceEndpoints.token() != ""


func status_text() -> String:
	if busy:
		return "Waiting for you to press Allow in your browser..."
	if is_linked():
		return "Connected as %s" % ServiceEndpoints.linked_email()
	return "Not connected: the voices are your own, quieter ones."


func start() -> void:
	if busy:
		return
	busy = true
	_cancel = false
	_code = ServiceEndpoints.new_link_code()
	OS.shell_open("%s/link?c=%s" % [ServiceEndpoints.site(), _code])
	status_changed.emit(status_text())
	var waited := 0.0
	while not _cancel and waited < GIVE_UP_SECONDS and is_inside_tree():
		await get_tree().create_timer(POLL_SECONDS, true).timeout
		waited += POLL_SECONDS
		var r := await _poll()
		if r.get("ok", false):
			ServiceEndpoints.save_link(str(r.get("token", "")), str(r.get("email", "")))
			busy = false
			_apply()
			status_changed.emit(status_text())
			linked.emit(ServiceEndpoints.linked_email())
			return
		if int(r.get("code", 0)) not in [202, 0, 429, 502, 503]:
			break
	busy = false
	status_changed.emit("Not connected (the sign-in was not completed). Try again." if not _cancel else status_text())


func cancel() -> void:
	_cancel = true


func disconnect_link() -> void:
	_cancel = true
	busy = false
	ServiceEndpoints.clear_link()
	_apply()
	status_changed.emit(status_text())


func _poll() -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = 8.0
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(http)
	if http.request("%s/dapi/link?c=%s" % [ServiceEndpoints.site(), _code]) != OK:
		http.queue_free()
		return {}
	var reply: Array = await http.request_completed
	http.queue_free()
	if reply[0] != HTTPRequest.RESULT_SUCCESS:
		return {}
	var d: Variant = JSON.parse_string((reply[3] as PackedByteArray).get_string_from_utf8())
	var out: Dictionary = d if d is Dictionary else {}
	out["code"] = reply[1]
	if reply[1] != 200:
		out["ok"] = false
	return out


## Point the voices at the site (linked) or back at the local services.
func _apply() -> void:
	var vs := get_tree().root.find_child("VoiceAgents", true, false) as VoiceSystem
	if vs:
		vs.use_director_url(ServiceEndpoints.voice_url(vs.config.director_url))
