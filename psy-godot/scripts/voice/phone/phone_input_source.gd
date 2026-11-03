class_name PhoneInputSource
extends Node
## How the player answers the phone. TextPhoneInput (typing) is the only
## implementation today; MicrophonePhoneInput marks where speech-to-text goes,
## and a real telephony bridge would feed transcripts the same way.

signal partial_text(text: String)
signal final_text(text: String)


func kind() -> String:
	return "none"


func is_available() -> bool:
	return false


func start() -> void:
	pass


func stop() -> void:
	pass
