class_name BlinkController
extends Node
## Left mouse button blinks. The eyes close, GameState resolves the blink
## (world shift + entity approach) while the screen is black, then reopen.

signal blink_started
signal blink_finished(shifted: bool)
## Emitted after request_transition() reopens the eyes.
signal transition_finished

@export var overlay: BlinkOverlay

var busy: bool = false
var _cooldown_until: float = 0.0


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"blink") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		request_blink()
		get_viewport().set_input_as_handled()


func can_blink() -> bool:
	return not busy and GameState.phase != GameState.Phase.AWAKENING \
			and not get_tree().paused and Time.get_ticks_msec() / 1000.0 >= _cooldown_until


## Returns true if a blink started. Await `blink_finished` to know when done.
func request_blink() -> bool:
	if not can_blink():
		return false
	_run_blink()
	return true


func _run_blink() -> void:
	var cfg := GameState.config
	busy = true
	blink_started.emit()
	await overlay.close(cfg.blink_close_time)
	var before := GameState.current_world
	GameState.commit_blink()
	var shifted := GameState.current_world != before
	await get_tree().create_timer(cfg.blink_hold_time + (0.12 if shifted else 0.0)).timeout
	await overlay.open(cfg.blink_open_time * (1.6 if shifted else 1.0))
	busy = false
	_cooldown_until = Time.get_ticks_msec() / 1000.0 + cfg.blink_cooldown
	blink_finished.emit(shifted)


## A slow, deliberate blink that runs `action` while the eyes are closed
## instead of resolving a normal blink (no entity approach, no world cycle).
## Used to step into and out of generated memories. Returns false if busy.
func request_transition(action: Callable, close_time: float = 0.7, hold_time: float = 0.45,
		open_time: float = 1.3) -> bool:
	if not can_blink():
		return false
	_run_transition(action, close_time, hold_time, open_time)
	return true


func _run_transition(action: Callable, close_time: float, hold_time: float, open_time: float) -> void:
	busy = true
	await overlay.close(close_time)
	action.call()
	await get_tree().create_timer(hold_time).timeout
	await overlay.open(open_time)
	busy = false
	_cooldown_until = Time.get_ticks_msec() / 1000.0 + GameState.config.blink_cooldown
	transition_finished.emit()
