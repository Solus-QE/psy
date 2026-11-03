class_name TelephonyBridge
extends Node
## EXTENSION POINT: places a real phone call to the player and streams the
## conversation back. A concrete bridge would talk to a telephony/voice
## service; the transcript is what MemoryGenerator turns into a memory.

signal call_started(number: String)
signal transcript_received(text: String, is_final: bool)
signal call_ended(full_transcript: String)


func is_available() -> bool:
	return false


## Returns true if the call was initiated.
func place_call(_number: String, _agent: VoiceAgent = null) -> bool:
	return false


func hang_up() -> void:
	pass
