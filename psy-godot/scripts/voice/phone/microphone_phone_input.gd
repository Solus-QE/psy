class_name MicrophonePhoneInput
extends PhoneInputSource
## EXTENSION POINT (not implemented): spoken answers.
## Plan: an AudioStreamMicrophone on a bus with AudioEffectCapture; collect
## PCM while the player talks (simple energy VAD), send it to a speech-to-text
## endpoint on the local voice director (never with a key in the game), emit
## partial_text while it streams and final_text when the player stops.
## Requires audio/driver/enable_input=true in project settings.


func kind() -> String:
	return "microphone"


func is_available() -> bool:
	return false
