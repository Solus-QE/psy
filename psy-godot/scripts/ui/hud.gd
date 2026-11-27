class_name Hud
extends CanvasLayer
## Crosshair, interaction prompt, narration subtitles and control hints.

## Seconds into the night before the watch hint (if the watch is still unwound).
const WATCH_HINT_DELAY := 16.0

var _prompt: Label
var _narration: Label
var _hint: Label
var _memory_badge: Label
var _crosshair: ColorRect
var _narration_tween: Tween
var _hint_tween: Tween


func _ready() -> void:
	layer = 10
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_crosshair = ColorRect.new()
	_crosshair.color = Color(0.9, 0.85, 0.75, 0.55)
	_crosshair.size = Vector2(4, 4)
	_crosshair.set_anchors_preset(Control.PRESET_CENTER)
	_crosshair.position = -_crosshair.size * 0.5
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_crosshair)

	_prompt = UiStyle.label("", 22)
	_prompt.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.offset_left = -300
	_prompt.offset_right = 300
	_prompt.offset_top = 40
	_prompt.offset_bottom = 70
	root.add_child(_prompt)

	_narration = UiStyle.label("", 26, Color(0.95, 0.9, 0.82))
	_narration.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_narration.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_narration.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_narration.offset_left = -480
	_narration.offset_right = 480
	_narration.offset_top = -170
	_narration.offset_bottom = -90
	_narration.modulate.a = 0.0
	root.add_child(_narration)

	_hint = UiStyle.label("", 18, Color(0.75, 0.72, 0.66))
	_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_hint.offset_left = 24
	_hint.offset_right = 900
	_hint.offset_top = -60
	_hint.offset_bottom = -24
	_hint.modulate.a = 0.0
	root.add_child(_hint)

	_memory_badge = UiStyle.label("", 15, Color(0.84, 0.79, 0.7))
	_memory_badge.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_memory_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_memory_badge.offset_left = -460
	_memory_badge.offset_right = -24
	_memory_badge.offset_top = 20
	_memory_badge.offset_bottom = 86
	_memory_badge.visible = false
	root.add_child(_memory_badge)

	GameState.narration.connect(show_narration)
	GameState.phase_changed.connect(_on_phase_changed)
	GameState.world_changed.connect(func(_w: StringName, _p: StringName) -> void: refresh_memory_badge())
	GameState.player_interacted.connect(func(subj: String, _t: String) -> void:
		if subj == "memory_core":
			refresh_memory_badge())
	GameState.relic_attuned.connect(func(_a: String, _n: int) -> void: refresh_memory_badge())
	GameState.memory_core_collected.connect(func(_l: String, _n: int) -> void: refresh_memory_badge())
	GameState.ending_resolved.connect(func(_o: StringName) -> void: refresh_memory_badge())
	GameState.state_reset.connect(refresh_memory_badge)


func set_prompt(text: String) -> void:
	_prompt.text = text


func show_narration(text: String, duration: float = 4.0) -> void:
	_narration.text = text
	if _narration_tween:
		_narration_tween.kill()
	_narration_tween = create_tween()
	_narration_tween.tween_property(_narration, "modulate:a", 1.0, 0.4)
	_narration_tween.tween_interval(duration)
	_narration_tween.tween_property(_narration, "modulate:a", 0.0, 1.2)


func show_hint(text: String, duration: float = 8.0, delay: float = 0.0) -> void:
	if _hint_tween:
		_hint_tween.kill()
	_hint_tween = create_tween()
	_hint_tween.tween_interval(delay)
	_hint_tween.tween_callback(func() -> void: _hint.text = text)
	_hint_tween.tween_property(_hint, "modulate:a", 1.0, 0.6)
	_hint_tween.tween_interval(duration)
	_hint_tween.tween_property(_hint, "modulate:a", 0.0, 1.5)


func _on_phase_changed(phase: GameState.Phase) -> void:
	match phase:
		GameState.Phase.NORMAL:
			# One thing at a time: moving first, the watch once the room has had a moment.
			if GameState.lucid_imagine_mode:
				show_hint("WASD move  ·  Mouse look  ·  E interact  ·  G imagine", 10.0, 0.5)
			else:
				show_hint("WASD move  ·  Mouse look  ·  E interact", 7.0, 0.5)
				_hint_watch_later()
		GameState.Phase.ALTERED:
			show_hint("Left mouse: blink", 10.0, 5.0)
		GameState.Phase.ENDING:
			_crosshair.visible = false
			if _hint_tween:
				_hint_tween.kill()
			_hint.modulate.a = 0.0
	refresh_memory_badge()


## The watch hint, if the player hasn't found it on their own.
func _hint_watch_later() -> void:
	await get_tree().create_timer(WATCH_HINT_DELAY, false).timeout
	if GameState.phase == GameState.Phase.NORMAL and GameState.current_world == GameState.WORLD_ROOM \
			and not GameState.watch_active:
		show_hint("Q  check your watch", 8.0)


func refresh_memory_badge() -> void:
	if _memory_badge == null:
		return
	var ms := get_tree().root.find_child("MemorySystem", true, false) as MemorySystem
	if ms and ms.is_inside() and ms.current:
		if ms.current.opening_memory:
			if _hint_tween:
				_hint_tween.kill()
			_hint.modulate.a = 0.0
			if not ms.current.core_recovered:
				_memory_badge.visible = false
				return
		var title := ms.current.spec.title() if ms.current.spec else "Memory"
		var core_line := ""
		if ms.current.core_recovered:
			core_line = "Memory Core: Attuned"
			_memory_badge.add_theme_color_override(&"font_color", Color(1.0, 0.84, 0.48))
		elif ms.current.memory_core_name != "":
			core_line = "Seek the Memory Core: %s" % ms.current.memory_core_name
			_memory_badge.add_theme_color_override(&"font_color", Color(0.84, 0.79, 0.7))
		var imagine_hint := "  ·  [G] Re-Imagine" if GameState.lucid_imagine_mode else ""
		_memory_badge.text = ("%s\n%s%s" % [title, core_line, imagine_hint]).strip_edges()
		_memory_badge.visible = true
	elif GameState.ending_outcome != &"":
		_memory_badge.visible = false
	elif GameState.current_world == GameState.WORLD_PLAINS and (GameState.is_altered() or GameState.is_ending()):
		var relics_n := GameState.plains_relics_attuned.size()
		var cores_n := GameState.memory_cores_recovered.size()
		_memory_badge.add_theme_color_override(&"font_color",
			Color(0.95, 0.80, 0.48) if relics_n >= 3 else Color(0.84, 0.79, 0.7))
		_memory_badge.text = "Switchboard Prairie\nVoices Attuned: %d / 3  ·  Memory Cores: %d" % [relics_n, cores_n]
		_memory_badge.visible = true
	elif GameState.lucid_imagine_mode and not GameState.is_ending():
		_memory_badge.add_theme_color_override(&"font_color", Color(0.82, 0.76, 0.66))
		_memory_badge.text = "Studio  ·  [G] imagine a place"
		_memory_badge.visible = true
	else:
		_memory_badge.visible = false
