class_name DebugOverlay
extends CanvasLayer
## Development-only readout of game state (F3). Never shown in release builds.

@export var director: PerceptionDirector

var _label: Label


func _ready() -> void:
	layer = 90
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not OS.is_debug_build():
		queue_free()
		return
	_label = Label.new()
	_label.add_theme_font_size_override(&"font_size", 14)
	_label.add_theme_color_override(&"font_color", Color(0.6, 1.0, 0.7))
	_label.add_theme_color_override(&"font_outline_color", Color.BLACK)
	_label.add_theme_constant_override(&"outline_size", 4)
	_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_label.offset_left = -330
	_label.offset_top = 12
	_label.offset_right = -12
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_label)
	visible = GameState.config.debug_overlay_visible


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"toggle_debug"):
		visible = not visible
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if not visible or _label == null:
		return
	var cfg := GameState.config
	var lines := PackedStringArray([
		"[DEV]  F3 toggle · F4 wind watch · F6 memories · F9 perception · F8 force ending",
		"phase            %s" % GameState.Phase.keys()[GameState.phase],
		"world            %s" % GameState.current_world,
		"blinks           %d  (world shifts %d)" % [GameState.blink_count, GameState.world_shift_count],
		"entity distance  %.1f m  (arrives at %.1f)" % [GameState.entity_distance, cfg.entity_arrival_distance],
		"blinks remaining %d" % GameState.blinks_remaining(),
		"perception tgt   %.2f" % GameState.perception_target,
		"storm            %.2f" % GameState.storm_progress,
	])
	if director:
		lines.append("render  int %.2f  onset %.2f  end %.2f  ent %.2f" % [director.intensity, director.onset, director.ending, director.entity])
		lines.append("fx  br %.2f col %.2f ca %.2f pat %.2f" % [director.fx("breathe"), director.fx("color"), director.fx("chroma"), director.fx("pattern")])
		lines.append("    size %.2f trail %.2f space %.2f city %.2f  ev %.2f" % [director.fx("scale"), director.fx("trails"), director.fx("space"), director.fx("city"), director.event])
	var memories := get_tree().get_first_node_in_group(&"memory_system") as MemorySystem
	if memories and memories.current:
		lines.append("memory           %s  instability %.2f%s" % [memories.current.world_id, memories.current_level(),
				"  (inside)" if memories.is_inside() else ""])
		var inst := memories.current.instability
		if inst:
			lines.append("  stage %s  blur %.2f  fade %.2f  merge %.2f" % [inst.stage_name(), inst.channel("blur"),
					inst.channel("translucency"), inst.channel("merge")])
			var merge := inst.effect_of(RoomMergeEffect) as RoomMergeEffect
			if merge:
				lines.append("  room fragments %d / %d" % [merge.visible_count(), merge.fragments.size()])
	lines.append("sessions (memory) %d" % MemoryStore.session_count())
	lines.append("narrative  stage %s  score %.1f  records %d  %s" % [MemoryStore.current_stage().id, MemoryStore.progress_score(),
			MemoryStore.history.size(), MemoryStore.playthrough_id])
	lines.append("fps %d" % Engine.get_frames_per_second())
	_label.text = "\n".join(lines)
