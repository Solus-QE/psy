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
var readable_text: String = ""
var is_memory_core: bool = false
var use_count: int = 0
var _audio: AudioStreamPlayer3D


func get_prompt() -> String:
	if not enabled:
		return ""
	if custom_prompt != "":
		return custom_prompt
	if is_memory_core:
		return "Focus on the %s" % subject_name()
	if readable_text != "" and action == "inspect":
		return "Read the %s" % subject_name()
	match action:
		"toggle_light":
			var sname := subject_name().to_lower()
			var kname := target.kind.to_lower() if target else ""
			var combined := sname + " " + kname
			var is_flame := false
			for w: String in ["candle", "lantern", "fire", "torch", "hearth", "flame", "brazier", "match"]:
				if combined.contains(w):
					is_flame = true
					break
			if is_flame:
				return "Snuff the flame" if target and target.lit else "Light it"
			return ("Turn off the %s" if target and target.lit else "Turn on the %s") % subject_name()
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
	if readable_text != "" and action == "inspect":
		if message == "":
			message = "\"%s\"" % readable_text
		elif not message.contains(readable_text):
			message = "%s\n\"%s\"" % [message, readable_text]
		MemoryStore.record_event("memory_note_read", {"name": subject_name(), "text": readable_text.left(120)})
	super.interact(by)
	if is_memory_core and target:
		var p: Node = target.get_parent()
		while p and not (p is MemoryWorld):
			p = p.get_parent()
		if p is MemoryWorld:
			var mw := p as MemoryWorld
			if not mw.core_recovered:
				mw.core_recovered = true
				MemoryStore.record_event("memory_core_recovered", {
					"name": subject_name(),
					"kind": target.kind,
					"object_id": target.object_id,
				})
		GameState.notify_interaction("memory_core", subject_name())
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
