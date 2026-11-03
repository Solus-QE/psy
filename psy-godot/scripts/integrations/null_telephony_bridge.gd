class_name NullTelephonyBridge
extends TelephonyBridge
## Default bridge used until telephony is configured. Logs and does nothing.


func place_call(number: String, agent: VoiceAgent = null) -> bool:
	print_verbose("[Telephony] Not configured; would call %s with agent %s." % [number, agent.agent_id if agent else &"-"])
	return false
