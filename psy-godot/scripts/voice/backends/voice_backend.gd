class_name VoiceBackend
extends Node
## Where the voices' lines come from. VoiceSystem talks only to this interface:
##   DirectorVoiceBackend  the local voice director (LLM agents over AgentRelay, TTS)
##   OfflineVoiceBackend   scripted lines from data/voices, no network
## Coroutines (call with await): call_start / call_reply / call_end / fetch_audio.

## A new line to play.
signal utterance(u: VoiceUtterance)
## {"event": "start"|"end", "id", "topic", "participants", "end_reason"...}
signal conversation_changed(info: Dictionary)
signal error_reported(source: String, message: String)
## The backend stopped working (the director became unreachable).
signal lost(reason: String)
## A real telephone call changed state (Milestone 3B): {"phone_call_id", "session_id",
## "state", "detail", "line"?, "player_text"?, "result_id"?, "transcript"?}
signal phone_event(item: Dictionary)
## The Voice Council (Milestone 7): {"type": "council", "event": "contribution"|"strike"|"done",
## "council_id", "contribution"? | "strike"? | "contributions"+"struck"+"members"}
signal council_event(item: Dictionary)

var personas: Dictionary = {}
var config: VoiceConfig


func backend_name() -> String:
	return "none"


func is_ready() -> bool:
	return false


func start_session(_context: Dictionary) -> void:
	pass


func send_event(_kind: String, _detail: String = "", _data: Dictionary = {}, _importance: float = -1.0) -> void:
	pass


func start_conversation(_topic: String, _participants: Array = [], _turns: int = 4, _background: bool = false) -> void:
	pass


func stop_all() -> void:
	pass


func silence(_seconds: float) -> void:
	pass


func address(_agent: StringName, _prompt: String = "") -> void:
	pass


## Say this exact line, as this voice, to the listener (offline backend). The
## director writes its own line from it instead.
func say(agent: StringName, text: String) -> void:
	address(agent, text)


## The voices each add something to a memory that is forming. Results arrive
## as council_event items, ending with "done". -> {"ok", "error"}
func convene_council(_council_id: String, _description: String) -> Dictionary:
	return {"ok": false, "error": "not supported"}


## -> {"ok", "call_id", "agent", "line": VoiceUtterance, "error"}
func call_start(_agent: StringName = &"") -> Dictionary:
	return {"ok": false, "error": "not supported"}


## -> {"ok", "line": VoiceUtterance, "done": bool, "error"}
func call_reply(_call_id: String, _text: String) -> Dictionary:
	return {"ok": false, "error": "not supported"}


## -> {"ok", "transcript": String, "answers": Array, "error"}
func call_end(_call_id: String) -> Dictionary:
	return {"ok": false, "error": "not supported"}


## Real speech for a line, or null (the caller plays the placeholder voice).
## -> {"stream": AudioStream, "streamer": VoiceAudioStreamer or null, "info": String}
func fetch_audio(_u: VoiceUtterance) -> Dictionary:
	return {}


func status() -> Dictionary:
	return {"backend": backend_name()}


# --- Real telephone calls (Milestone 3B). Only the voice director can place them. ---

func session_id() -> String:
	return ""


## -> {"ready": bool, "provider", "reason", "simulated", "tts", "limits"}
func phone_capabilities() -> Dictionary:
	return {"ready": false, "provider": "none", "reason": "no voice director", "simulated": false}


## Consent step 1. -> {"ok", "request_id", "masked_number", "confirm_token", "error"}
func phone_request(_number: String, _sim_scenario: String = "") -> Dictionary:
	return {"ok": false, "error": "real telephone calls need the voice director"}


## Consent step 2: the call is placed. -> {"ok", "phone_call_id", "state", ...}
func phone_confirm(_request_id: String, _confirm_token: String) -> Dictionary:
	return {"ok": false, "error": "not supported"}


func phone_cancel(_phone_call_id: String) -> Dictionary:
	return {"ok": false, "error": "not supported"}


func phone_status(_phone_call_id: String) -> Dictionary:
	return {"ok": false, "error": "not supported"}


func phone_ack(_phone_call_id: String, _result_id: String) -> Dictionary:
	return {"ok": false, "error": "not supported"}


func phone_sim_say(_phone_call_id: String, _text: String) -> Dictionary:
	return {"ok": false, "error": "not supported"}
