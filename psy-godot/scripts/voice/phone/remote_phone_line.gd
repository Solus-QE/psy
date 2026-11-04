class_name RemotePhoneLine
extends Node
## Game side of a real telephone call (Milestone 3B). The voice director places
## the call (Twilio ConversationRelay, or its simulator) and owns the dialogue;
## this node only mirrors the call's state for the UI:
##   - "phone" items from the director's long-poll stream (fast; captions), and
##   - a status poll every `phone_status_poll` s as a backup, so a missed item
##     or a dropped stream never leaves the call hanging.
## Three failed polls in a row end the call locally as failed. Items for other
## calls or other game sessions are ignored. The game never holds a credential:
## it sends the number once, gets back a masked copy and a one-time token.

signal state_changed(state: String, detail: String)
signal caller_line(speaker: String, color: Color, text: String)
signal player_line(text: String)
## Terminal state; `transcript` and `result_id` are set only when completed.
signal finished(state: String, detail: String, transcript: String, result_id: String)

const TERMINAL := ["completed", "failed", "canceled", "no_answer", "busy"]
const STATUS_TEXT := {
	"dialing": "Dialling your telephone...",
	"ringing": "Your phone is ringing. Answer it.",
	"answered": "Connected.",
	"speaking": "On the line: the caller is speaking.",
	"listening": "On the line: listening. Speak into your phone.",
	"completed": "The caller hung up.",
	"failed": "The line went dead.",
	"canceled": "Call canceled.",
	"no_answer": "No one answered.",
	"busy": "The line was busy.",
}

var backend: VoiceBackend
var poll_interval: float = 2.0
var phone_call_id: String = ""
var state: String = ""
var detail: String = ""
var masked_number: String = ""
var simulated: bool = false
var _poll_left: float = 0.0
var _poll_failures: int = 0
var _polling: bool = false
var _done: bool = true


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


static func normalize_number(raw: String) -> String:
	var n := raw.strip_edges()
	for c in [" ", "-", "(", ")", "."]:
		n = n.replace(c, "")
	if n.begins_with("00"):
		n = "+" + n.substr(2)
	return n


static func is_valid_number(raw: String) -> bool:
	var re := RegEx.new()
	re.compile("^\\+[1-9][0-9]{7,14}$")
	return re.search(normalize_number(raw)) != null


func is_active() -> bool:
	return not _done


func status_text() -> String:
	return STATUS_TEXT.get(state, state)


## Consent step 1: the number goes to the local director, which validates it
## and returns a one-time confirmation token (nothing is dialled yet).
func request(number: String, sim_scenario: String = "") -> Dictionary:
	if backend == null:
		return {"ok": false, "error": "no voice director"}
	if not is_valid_number(number):
		return {"ok": false, "error": "Enter the number in international format, starting with + and the country code."}
	return await backend.phone_request(normalize_number(number), sim_scenario)


## Consent step 2: the player confirmed. The call is placed.
func confirm(req: Dictionary) -> Dictionary:
	var r: Dictionary = await backend.phone_confirm(str(req.get("request_id", "")), str(req.get("confirm_token", "")))
	if not r.ok:
		return r
	phone_call_id = str(r.get("phone_call_id", ""))
	masked_number = str(r.get("masked_number", req.get("masked_number", "")))
	state = ""
	_done = false
	_poll_failures = 0
	_poll_left = poll_interval
	if not backend.phone_event.is_connected(_on_item):
		backend.phone_event.connect(_on_item)
	_apply(r)
	return r


func cancel() -> void:
	if _done or phone_call_id == "":
		return
	var r: Dictionary = await backend.phone_cancel(phone_call_id)
	if r.ok:
		_apply(r)
	else:
		_finish_local("canceled", "canceled (%s)" % str(r.get("error", "")).left(80))


## Simulated phone only: what the player "says" into the phone.
func sim_say(text: String) -> Dictionary:
	if _done:
		return {"ok": false, "error": "no call"}
	return await backend.phone_sim_say(phone_call_id, text)


func ack(result_id: String) -> Dictionary:
	return await backend.phone_ack(phone_call_id, result_id)


func _on_item(item: Dictionary) -> void:
	if _done or str(item.get("phone_call_id", "")) != phone_call_id:
		return
	if str(item.get("session_id", "")) != backend.session_id():
		return
	var line: Variant = item.get("line")
	if line is Dictionary:
		var color := Color.from_string(str(line.get("color", "#9ec8e8")), Color(0.62, 0.78, 0.91))
		caller_line.emit(str(line.get("name", "")), color, str(line.get("text", "")))
	var said := str(item.get("player_text", ""))
	if said != "":
		player_line.emit(said)
	_apply(item)


func _apply(snap: Dictionary) -> void:
	if _done:
		return
	var st := str(snap.get("state", ""))
	if st == "":
		return
	var changed := st != state
	state = st
	detail = str(snap.get("detail", ""))
	if changed:
		state_changed.emit(state, detail)
	if st in TERMINAL:
		_done = true
		if backend.phone_event.is_connected(_on_item):
			backend.phone_event.disconnect(_on_item)
		var completed := st == "completed"
		finished.emit(st, detail, str(snap.get("transcript", "")) if completed else "",
			str(snap.get("result_id", "")) if completed else "")


func _finish_local(st: String, why: String) -> void:
	_apply({"state": st, "detail": why})


func _process(delta: float) -> void:
	if _done or _polling or phone_call_id == "":
		return
	_poll_left -= delta
	if _poll_left > 0.0:
		return
	_poll_left = poll_interval
	_polling = true
	var r: Dictionary = await backend.phone_status(phone_call_id)
	_polling = false
	if _done:
		return
	if r.ok:
		_poll_failures = 0
		_apply(r)
	else:
		_poll_failures += 1
		if _poll_failures >= 3:
			_finish_local("failed", "the voice director stopped answering (%s)" % str(r.get("error", "")).left(80))
