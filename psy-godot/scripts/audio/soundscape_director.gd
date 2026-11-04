class_name SoundscapeDirector
extends Node
## Smooth, unsettling transitions between soundscapes. Worlds swap instantly
## while the eyes are closed (only the active world is in the tree), so on
## every world change:
##   - the outgoing world's ambient loops keep playing as an "afterimage" on
##     a reverberant, muffled bus and fade away, so the old place lingers;
##   - the whole Ambience bus is muffled and dipped, then opens again, so the
##     new place swims up out of the dark instead of cutting in;
##   - entering or leaving a memory adds a slow intake of breath.
## Durations scale with PerceptionSettings.transition_scale().

@export var world_manager: WorldManager
## Seconds for the new soundscape to open fully.
@export var open_seconds: float = 1.3
## Seconds for the afterimage of the old one to fade.
@export var afterimage_seconds: float = 2.2

var transitions: int = 0
var last_afterimage_count: int = 0
var _captured: Array[Dictionary] = []
var _closed: float = 0.0
var _afterimages: Array[AudioStreamPlayer] = []
var _inhale: AudioStreamPlayer
var _previous: StringName = &""


func _ready() -> void:
	AmbienceBuses.ensure()
	_inhale = AudioStreamPlayer.new()
	_inhale.stream = ProcAudio.get_stream(&"inhale")
	_inhale.volume_db = -12.0
	_inhale.bus = AmbienceBuses.AMBIENCE
	add_child(_inhale)
	if world_manager:
		world_manager.world_exiting.connect(_on_world_exiting)
		# world_entered fires after the swap, so the outgoing world's sounds
		# have been captured by then (world_changed may run before the swap).
		world_manager.world_entered.connect(_on_world_entered)


func _exit_tree() -> void:
	AmbienceBuses.set_transition(0.0)


func _on_world_exiting(w: GameWorld) -> void:
	_captured = w.soundscape_streams()


func _on_world_entered(w: GameWorld) -> void:
	var id := w.world_id
	var previous := _previous
	_previous = id
	transitions += 1
	var scale := PerceptionSettings.transition_scale()
	_closed = 1.0
	AmbienceBuses.set_transition(_closed)
	last_afterimage_count = 0
	for c: Dictionary in _captured:
		if last_afterimage_count >= 4:
			break
		var a := AudioStreamPlayer.new()
		a.stream = c.stream
		a.bus = AmbienceBuses.AFTERIMAGE
		a.volume_db = float(c.volume_db) + 2.0
		a.pitch_scale = float(c.pitch) * 0.97
		add_child(a)
		a.play(float(c.position))
		var tw := a.create_tween()
		tw.tween_property(a, "volume_db", -60.0, afterimage_seconds * scale).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		tw.parallel().tween_property(a, "pitch_scale", float(c.pitch) * 0.82, afterimage_seconds * scale)
		tw.tween_callback(a.queue_free)
		_afterimages.append(a)
		last_afterimage_count += 1
	_captured.clear()
	if GameState.is_memory_world(id) or GameState.is_memory_world(previous):
		_inhale.play()


func _process(delta: float) -> void:
	for i in range(_afterimages.size() - 1, -1, -1):
		if not is_instance_valid(_afterimages[i]):
			_afterimages.remove_at(i)
	if _closed <= 0.0:
		return
	_closed = maxf(0.0, _closed - delta / maxf(open_seconds * PerceptionSettings.transition_scale(), 0.05))
	AmbienceBuses.set_transition(smoothstep(0.0, 1.0, _closed))


## 0 = open, 1 = fully muffled (tests).
func closed_amount() -> float:
	return _closed
