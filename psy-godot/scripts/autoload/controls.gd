extends Node
## Registers the game's input actions at startup (autoload "Controls").
## Doing it in code keeps project.godot readable and guarantees the bindings
## exist even when the project is opened fresh. Existing actions with the same
## name (e.g. rebinds added in the editor) are left untouched.

const KEY_BINDINGS := {
	&"move_forward": [KEY_W, KEY_UP],
	&"move_back": [KEY_S, KEY_DOWN],
	&"move_left": [KEY_A, KEY_LEFT],
	&"move_right": [KEY_D, KEY_RIGHT],
	&"sprint": [KEY_SHIFT],
	&"jump": [KEY_SPACE],
	&"interact": [KEY_E],
	&"watch": [KEY_Q],
	&"pause": [KEY_ESCAPE],
	&"restart": [KEY_R],
	&"perception_compare": [KEY_TAB],
	&"toggle_debug": [KEY_F3],
	&"debug_activate_watch": [KEY_F4],
	&"debug_force_ending": [KEY_F8],
	&"debug_memory_panel": [KEY_F6],
	&"debug_voice_panel": [KEY_F7],
	&"debug_perception_panel": [KEY_F9],
	&"debug_narrative_panel": [KEY_F10],
}

const MOUSE_BINDINGS := {
	&"blink": [MOUSE_BUTTON_LEFT],
}


func _enter_tree() -> void:
	for action: StringName in KEY_BINDINGS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for code: Key in KEY_BINDINGS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = code
			InputMap.action_add_event(action, ev)
	for action: StringName in MOUSE_BINDINGS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for button: MouseButton in MOUSE_BINDINGS[action]:
			var ev := InputEventMouseButton.new()
			ev.button_index = button
			InputMap.action_add_event(action, ev)
