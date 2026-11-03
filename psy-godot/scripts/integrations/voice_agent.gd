class_name VoiceAgent
extends RefCounted
## An AI voice (the clockmaker, the child, the caller...). Personas live in
## data/voices/*.json (VoicePersona); the voice director runs the actual
## agent (LLM + AgentRelay identity), and VoiceSystem plays what it says.
##
## receive() is how the game (or another agent) talks *to* a voice: it is
## forwarded to the director as an event. speak() is emitted when one of this
## voice's lines starts playing. Each agent remembers things in its own
## MemoryStore namespace, so what it learns survives closing the game.

signal spoke(agent_id: StringName, text: String)
## Something was said to this agent (VoiceSystem forwards it to the backend).
signal heard(agent_id: StringName, text: String, context: Dictionary)

var agent_id: StringName
var persona: String
var memory_namespace: String
## Full persona data when loaded from data/voices.
var persona_data: VoicePersona


func _init(id: StringName = &"agent", persona_text: String = "") -> void:
	agent_id = id
	persona = persona_text
	memory_namespace = "voice/%s" % id


## Called when the player (or another agent) says something to this agent.
## context: {"from": "<speaker>"} (default: the listener).
func receive(utterance: String, context: Dictionary = {}) -> void:
	heard.emit(agent_id, utterance, context)


func speak(text: String) -> void:
	spoke.emit(agent_id, text)


func remember(key: String, value: Variant) -> void:
	MemoryStore.remember(memory_namespace, key, value)


func recall(key: String, default: Variant = null) -> Variant:
	return MemoryStore.recall(memory_namespace, key, default)
