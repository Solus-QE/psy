class_name TextPhoneInput
extends PhoneInputSource
## Typed answers from the PhoneCallUI text box.

var ui: PhoneCallUI


func kind() -> String:
	return "text"


func is_available() -> bool:
	return ui != null


func start() -> void:
	if ui and not ui.submitted.is_connected(_on_submitted):
		ui.submitted.connect(_on_submitted)
	if ui:
		ui.set_input_enabled(true)


func stop() -> void:
	if ui:
		ui.set_input_enabled(false)


func _on_submitted(text: String) -> void:
	final_text.emit(text)
