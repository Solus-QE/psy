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
