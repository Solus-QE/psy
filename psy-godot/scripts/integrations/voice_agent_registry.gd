class_name VoiceAgentRegistry
extends Node
## EXTENSION POINT: owns the active VoiceAgents and routes their speech to the
## narration channel. Agents can talk to each other via relay().

var _agents: Dictionary = {} # StringName -> VoiceAgent


func register(agent: VoiceAgent) -> void:
	_agents[agent.agent_id] = agent
	agent.spoke.connect(_on_agent_spoke)


func get_agent(id: StringName) -> VoiceAgent:
	return _agents.get(id)


func agents() -> Array:
	return _agents.values()


## Deliver one agent's line to another (objects "communicating with one another").
func relay(from_id: StringName, to_id: StringName, text: String) -> void:
	var target: VoiceAgent = _agents.get(to_id)
	if target:
		target.receive(text, {"from": from_id})


func _on_agent_spoke(agent_id: StringName, text: String) -> void:
	GameState.narrate("%s: %s" % [String(agent_id).capitalize(), text], 4.0)
