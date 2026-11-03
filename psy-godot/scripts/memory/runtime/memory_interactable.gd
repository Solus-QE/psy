class_name MemoryInteractable
extends Interactable
## Interactable for generated objects. The action is one of the whitelisted
## MemorySchema.INTERACTIONS; the narration (message / altered_message) is
## handled by the Interactable base class.

const SOUND_IDS := {"rain": &"rain", "wind": &"wind", "fire": &"fire", "drone": &"drone", "breath": &"breath", "tick": &"tick"}

var action: String = "inspect"
var target: MemoryObject
var sound_id: String = ""
var custom_prompt: String = ""
var use_count: int = 0
var _audio: AudioStreamPlayer3D


func get_prompt() -> String:
	if not enabled:
		return ""
	if custom_prompt != "":
		return custom_prompt
	match action:
		"toggle_light":
			return "Snuff the flame" if target and target.lit else "Light it"
		"open":
			return "Close" if target and target.is_open else "Open"
		"pick_up":
			return "Take it"
		"sound":
			return "Listen"
	return prompt


func interact(by: Node) -> void:
	if not enabled:
		return
	use_count += 1
	match action:
		"toggle_light":
			if target:
				target.set_lit(not target.lit)
		"open":
			if target:
				target.toggle_open()
		"sound":
			_play_sound()
	super.interact(by)
	if action == "pick_up" and target:
		target.pick_up()
		enabled = false
		MemoryStore.record_event("memory_object_taken", {"kind": target.kind, "name": target.display_name})


func _play_sound() -> void:
	if not SOUND_IDS.has(sound_id):
		return
	if _audio == null:
		_audio = AudioStreamPlayer3D.new()
		_audio.stream = ProcAudio.get_stream(SOUND_IDS[sound_id])
		_audio.unit_size = 4.0
		_audio.volume_db = -4.0
		add_child(_audio)
	_audio.play()
	# Looping streams are cut short so a single press is a single sound.
	get_tree().create_timer(3.0).timeout.connect(func() -> void:
		if is_instance_valid(_audio):
			_audio.stop())


func subject_name() -> String:
	if target and target.display_name != "":
		return target.display_name
	return super.subject_name()
