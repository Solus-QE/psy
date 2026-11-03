class_name VoiceAgent
extends RefCounted
## EXTENSION POINT: an AI voice (the clock, the city, the caller...).
##
## Subclass and override receive() to send utterances to an LLM / TTS
## backend. speak() routes text into the game (subtitles today, audio later).
## Each agent remembers things in its own MemoryStore namespace, so what it
## learns survives closing the game.

signal spoke(agent_id: StringName, text: String)

var agent_id: StringName
var persona: String
var memory_namespace: String


func _init(id: StringName = &"agent", persona_text: String = "") -> void:
	agent_id = id
	persona = persona_text
	memory_namespace = "voice/%s" % id


## Called when the player (or another agent) says something to this agent.
## Default: no-op. Real agents should call speak() asynchronously.
func receive(_utterance: String, _context: Dictionary = {}) -> void:
	pass


func speak(text: String) -> void:
	spoke.emit(agent_id, text)


func remember(key: String, value: Variant) -> void:
	MemoryStore.remember(memory_namespace, key, value)


func recall(key: String, default: Variant = null) -> Variant:
	return MemoryStore.recall(memory_namespace, key, default)
