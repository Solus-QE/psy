class_name NarrativeDevPanel
extends CanvasLayer
## Developer interface for persistent narrative memory (F10, debug builds only).
## Inspect the stored records, earlier memories and their fragments, what each
## voice would be told, the progression stage and the room's traces; force a
## stage, simulate past playthroughs, preview contamination, rebuild a stored
## memory, export or erase. Opening the panel pauses the game.

@export var memory_system: MemorySystem
@export var voice_system: VoiceSystem

const EXPORT_PATH := "user://narrative_export.json"

var _root: Control
var _info: RichTextLabel
var _stage: OptionButton
var _reference: OptionButton
var _filter: LineEdit
var _records: ItemList
var _record_ids: Array[String] = []
var _detail: TextEdit
var _memories: ItemList
var _memory_ids: Array[String] = []
var _memory_detail: TextEdit
var _voices: RichTextLabel
var _contam: RichTextLabel
var _status: Label
var _erase_armed: int = 0
var _erase_button: Button


func _ready() -> void:
	layer = 86
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not OS.is_debug_build():
		queue_free()
		return
	_build_ui()
	visible = false
	MemoryStore.narrative_recorded.connect(func(_r: Dictionary) -> void:
		if visible:
			_refresh_info())


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(&"debug_narrative_panel"):
		if visible:
			close()
		else:
			open()
		get_viewport().set_input_as_handled()
	elif visible and event.is_action_pressed(&"pause"):
		close()
		get_viewport().set_input_as_handled()


func open() -> void:
	if get_tree().paused:
		return
	visible = true
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	refresh()


func close() -> void:
	visible = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func refresh() -> void:
	_refresh_info()
	_refresh_records()
	_refresh_memories()
	_refresh_voices()
	_stage.select(MemoryStore.stage_override + 1 if MemoryStore.stage_override >= 0 else 0)


# --- Views ------------------------------------------------------------------------------

func _refresh_info() -> void:
	var h := MemoryStore.history
	var st := MemoryStore.current_stage()
	var p := h.pressures()
	var lines := PackedStringArray()
	lines.append("[b]session[/b] %s  (#%d)    [b]playthrough[/b] %s" % [MemoryStore.session_id, MemoryStore.session_count(), MemoryStore.playthrough_id])
	lines.append("[b]stage[/b] %d %s%s    score %.2f    voice reference chance %.2f" % [MemoryStore.stage_index(), st.display_name,
		"  [color=#ffb070](override)[/color]" if MemoryStore.stage_override >= 0 else "", MemoryStore.progress_score(),
		MemoryStore.reference_chance()])
	lines.append("[b]counters[/b] %s" % JSON.stringify(h.counters()))
	lines.append("[b]pressures[/b] memory %.2f · entity %.2f    [b]records[/b] %d    [b]store[/b] %s (loaded from %s)" % [
		p.memory, p.entity, h.size(), MemoryStore.path(), MemoryStore.loaded_from])
	var room := _room_traces()
	if room:
		var t := room.traces.map(func(x: Dictionary) -> String: return "%s: %s (%s)" % [x.type, x.get("label", ""), x.get("anchor", "")])
		lines.append("[b]room traces[/b] %s" % (", ".join(PackedStringArray(t)) if not t.is_empty() else "none"))
	if memory_system and memory_system.current:
		lines.append("[b]current memory[/b] %s  record %s  echoes %s" % [memory_system.current.spec.title(),
			memory_system.current_record_id, JSON.stringify(memory_system.current.manifest.get("echo_fragments", []))])
	var pats := h.patterns()
	if not pats.is_empty():
		lines.append("[b]patterns[/b] " + "; ".join(PackedStringArray(pats.map(func(x: Dictionary) -> String: return str(x.text)))))
	_info.text = "\n".join(lines)


func _refresh_records() -> void:
	_records.clear()
	_record_ids.clear()
	var f := _filter.text.strip_edges().to_lower()
	var recs := MemoryStore.history.records()
	for i in range(recs.size() - 1, -1, -1):
		var r: Dictionary = recs[i]
		var summary := _summary(r)
		if f != "" and not (String(r.kind).contains(f) or summary.to_lower().contains(f)):
			continue
		_records.add_item("%s  %-18s %s" % [Time.get_datetime_string_from_unix_time(int(r.t), true).substr(5, 11), r.kind, summary.left(90)])
		_record_ids.append(r.id)
	_detail.text = ""


func _refresh_memories() -> void:
	_memories.clear()
	_memory_ids.clear()
	var mems := MemoryStore.history.memories()
	for i in range(mems.size() - 1, -1, -1):
		var r: Dictionary = mems[i]
		var tags := PackedStringArray()
		if r.playthrough == MemoryStore.playthrough_id:
			tags.append("this playthrough")
		if bool(r.data.get("synthetic", false)):
			tags.append("simulated")
		if not (r.data.get("injected", []) as Array).is_empty():
			tags.append("%d echoes" % (r.data.injected as Array).size())
		if bool(r.data.get("spec_pruned", false)):
			tags.append("spec pruned")
		_memories.add_item("%s  [%s]%s" % [str(r.data.get("title", "?")), str(r.data.get("source", "")),
			("  (" + ", ".join(tags) + ")") if not tags.is_empty() else ""])
		_memory_ids.append(r.id)
	_memory_detail.text = ""


func _refresh_voices() -> void:
	var lines := PackedStringArray()
	var personas: Dictionary = voice_system.personas if voice_system else VoicePersona.load_all()
	var preview := NarrativeRecall.build(MemoryStore.history, MemoryStore.current_stage(), personas, "preview")
	lines.append("[b]Sent at session start[/b] (VoiceSystem.last_narrative)")
	lines.append(_narrative_text(voice_system.last_narrative if voice_system else {}))
	lines.append("\n[b]Preview: what a new session would offer now[/b]")
	lines.append(_narrative_text(preview))
	_voices.text = "\n".join(lines)


func _narrative_text(n: Dictionary) -> String:
	if n.is_empty():
		return "  (nothing)"
	var out := PackedStringArray()
	out.append("  stage %s · awareness %.2f · reference chance %.2f" % [n.get("stage_name", ""), float(n.get("awareness", 0)),
		float(n.get("reference_chance", 0))])
	for s: Variant in n.get("shared", []):
		out.append("  shared: " + _esc(str(s)))
	for s: Variant in n.get("patterns", []):
		out.append("  pattern: " + _esc(str(s)))
	var per: Dictionary = n.get("per_agent", {})
	for aid: String in per:
		out.append("  [color=#c9a8ff]%s[/color]" % aid)
		for it: Dictionary in per[aid]:
			out.append("    [%s] %s" % [it.get("slot", ""), _esc(str(it.get("text", "")))])
	return "\n".join(out)


func _summary(r: Dictionary) -> String:
	var d: Dictionary = r.data
	match String(r.kind):
		"memory_formed": return "%s (%s, %d fragments, %d injected)" % [d.get("title", ""), d.get("source", ""),
			(d.get("fragments", []) as Array).size(), (d.get("injected", []) as Array).size()]
		"phone_description", "voice_line": return str(d.get("text", "")).replace("\n", " ")
		"memory_interaction", "echo_noticed": return "%s in %s%s" % [d.get("label", ""), d.get("title", ""),
			(" (from " + str(d.get("source_title", d.get("echo_of", ""))) + ")") if str(d.get("source_title", d.get("echo_of", ""))) != "" else ""]
		"playthrough_ended": return "%s · %d blinks · %ds" % [d.get("outcome", ""), int(d.get("blinks", 0)), int(d.get("duration", 0))]
		"room_trace": return "%s: %s from %s" % [d.get("type", ""), d.get("label", ""), d.get("title", "")]
	return JSON.stringify(d).left(120)


# --- Actions ----------------------------------------------------------------------------

func _on_stage(i: int) -> void:
	MemoryStore.set_stage_override(i - 1)
	var room := _room_traces()
	if room:
		room.roll()
	_say("Stage %s. Room traces re-rolled; the next memory uses this stage." % MemoryStore.current_stage().display_name)
	refresh()


func _on_reference(i: int) -> void:
	MemoryStore.reference_override = [-1.0, 0.0, 0.5, 1.0][i]
	_say("Voice reference chance %.2f (applies to the next voice session; offline voices now)." % MemoryStore.reference_chance())
	if voice_system:
		voice_system.offline.start_session(voice_system.session_context())
	refresh()


func _simulate(n: int) -> void:
	var examples := MemorySystem.list_examples()
	for i in n:
		var file: String = examples[(MemoryStore.history.counter("playthroughs_completed") + i) % examples.size()]
		var res := MemorySpecValidator.validate(FileAccess.get_file_as_string(MemorySystem.EXAMPLES_DIR.path_join(file)))
		if not res.ok:
			continue
		res.spec.title = "%s (simulated %d)" % [res.spec.title, MemoryStore.history.counter("playthroughs_completed") + 1]
		MemoryStore.simulate_playthrough(res.spec, "entity_arrived" if i % 3 == 2 else "quit")
	if MemoryStore.stage_override < 0:
		MemoryStore.set_stage_override(-1)
	_say("Simulated %d past playthrough(s). Stage now %s." % [n, MemoryStore.current_stage().display_name])
	refresh()


func _preview_contamination() -> void:
	var res := MemorySpecValidator.validate(FileAccess.get_file_as_string(MemorySystem.EXAMPLES_DIR.path_join("snowbound_orchard_dusk.json")))
	if not res.ok:
		return
	var plan := MemoryStore.plan_contamination(res.spec, true)
	var lines := PackedStringArray(["[b]Contamination preview[/b] (snowbound orchard example, forced, stage %s)" % MemoryStore.current_stage().id])
	if (plan.injected as Array).is_empty():
		lines.append("  nothing injected: %s" % plan.reason)
	for inj: Dictionary in plan.injected:
		lines.append("  %s  %s  from \"%s\"  entry %d  %s" % [inj.type, inj.label, inj.title, int(inj.entry_index), _esc(str(inj.get("familiar", "")))])
	var ranked := ContaminationPlanner.rank(MemoryStore.history.past_memories(MemoryStore.playthrough_id), MemoryStore.history.touches())
	lines.append("\n[b]Ranked fragments[/b] (earlier playthroughs)")
	for c: Dictionary in ranked.slice(0, 14):
		lines.append("  %.2f  %s  %s  (%s)%s" % [c.score, c.fragment.type, c.fragment.label, c.title, "  touched %d" % c.touched if int(c.touched) > 0 else ""])
	_contam.text = "\n".join(lines)


func _rebuild() -> void:
	var sel := _memories.get_selected_items()
	if sel.is_empty() or memory_system == null:
		_say("Select a memory first.")
		return
	if memory_system.is_inside():
		_say("Leave the current memory first.")
		return
	var res := memory_system.load_record(_memory_ids[sel[0]])
	_say("Rebuilt: painting armed." if res.ok else "Rebuild failed: " + "; ".join(res.errors.slice(0, 2)))
	refresh()


func _force_trace(type: String) -> void:
	var room := _room_traces()
	if room == null:
		_say("The room is not loaded.")
		return
	var t := room.force(type)
	if type == "sound" and not t.is_empty():
		room.play_sound_trace()
	_say("Trace %s: %s" % [type, ("%s from %s" % [t.get("label", ""), t.get("title", "")]) if not t.is_empty() else "nothing usable in the history"])
	refresh()


func _export() -> void:
	var f := FileAccess.open(EXPORT_PATH, FileAccess.WRITE)
	if f == null:
		_say("Cannot write %s" % EXPORT_PATH)
		return
	f.store_string(JSON.stringify(MemoryStore.history.export(), "\t"))
	_say("Exported to %s" % ProjectSettings.globalize_path(EXPORT_PATH))


func _erase() -> void:
	if Time.get_ticks_msec() > _erase_armed:
		_erase_armed = Time.get_ticks_msec() + 4000
		_erase_button.text = "Really erase everything?"
		get_tree().create_timer(4.0, true).timeout.connect(func() -> void: _erase_button.text = "Erase history")
		return
	_erase_armed = 0
	_erase_button.text = "Erase history"
	MemoryStore.erase_narrative()
	_say("History erased.")
	refresh()


func _room_traces() -> RoomContamination:
	return get_tree().root.find_child("RoomContamination", true, false) as RoomContamination


func _say(text: String) -> void:
	_status.text = text


static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")


# --- UI ---------------------------------------------------------------------------------

func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.35)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 12
	panel.offset_top = 12
	panel.offset_bottom = -12
	panel.offset_right = -12
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.055, 0.07, 0.96)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(14)
	panel.add_theme_stylebox_override(&"panel", sb)
	_root.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 8)
	panel.add_child(box)
	box.add_child(UiStyle.label("Narrative memory  ·  F10 to close", 22))
	_info = _rich(110)
	box.add_child(_info)

	var row := HBoxContainer.new()
	box.add_child(row)
	row.add_child(_caption("Stage:"))
	_stage = OptionButton.new()
	_stage.add_item("From history")
	for s: NarrativeStage in MemoryStore.progression.stages:
		_stage.add_item("%s (≥ %.1f)" % [s.display_name, s.min_score])
	_stage.item_selected.connect(_on_stage)
	row.add_child(_stage)
	row.add_child(_caption("  Voice references:"))
	_reference = OptionButton.new()
	for t in ["From stage", "Never", "Half the time", "Always"]:
		_reference.add_item(t)
	_reference.item_selected.connect(_on_reference)
	row.add_child(_reference)
	_button(row, "Simulate 1 playthrough", func() -> void: _simulate(1))
	_button(row, "Simulate 5", func() -> void: _simulate(5))
	_button(row, "Refresh", refresh)

	var row2 := HBoxContainer.new()
	box.add_child(row2)
	row2.add_child(_caption("Room traces:"))
	_button(row2, "Re-roll", func() -> void:
		var r := _room_traces()
		if r:
			r.roll()
		refresh())
	for t in ["object", "painting", "sound", "text"]:
		_button(row2, t.capitalize(), _force_trace.bind(t))
	row2.add_child(_caption("   Memories:"))
	var cb := CheckBox.new()
	cb.text = "Contaminate"
	cb.button_pressed = memory_system.contamination_enabled if memory_system else true
	cb.toggled.connect(func(on: bool) -> void:
		if memory_system:
			memory_system.contamination_enabled = on)
	row2.add_child(cb)
	_button(row2, "Force on next memory", func() -> void:
		if memory_system:
			memory_system.force_contamination = true
		_say("The next memory will carry fragments regardless of the stage's chance."))
	_button(row2, "Export JSON", _export)
	_erase_button = _button(row2, "Erase history", _erase)

	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(tabs)

	var rec_tab := VBoxContainer.new()
	rec_tab.name = "Records"
	tabs.add_child(rec_tab)
	_filter = LineEdit.new()
	_filter.placeholder_text = "Filter by kind or text (memory_formed, echo, phone...)"
	_filter.text_changed.connect(func(_t: String) -> void: _refresh_records())
	rec_tab.add_child(_filter)
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rec_tab.add_child(split)
	_records = ItemList.new()
	_records.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_records.add_theme_font_size_override(&"font_size", 12)
	_records.item_selected.connect(func(i: int) -> void:
		_detail.text = JSON.stringify(MemoryStore.history.get_record(_record_ids[i]), "  "))
	split.add_child(_records)
	_detail = _code()
	split.add_child(_detail)

	var mem_tab := VBoxContainer.new()
	mem_tab.name = "Memories"
	tabs.add_child(mem_tab)
	var mrow := HBoxContainer.new()
	mem_tab.add_child(mrow)
	_button(mrow, "Rebuild selected (arm the painting)", _rebuild)
	var msplit := HSplitContainer.new()
	msplit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mem_tab.add_child(msplit)
	_memories = ItemList.new()
	_memories.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_memories.add_theme_font_size_override(&"font_size", 12)
	_memories.item_selected.connect(func(i: int) -> void:
		var r := MemoryStore.history.get_record(_memory_ids[i])
		var d: Dictionary = r.get("data", {})
		_memory_detail.text = "fragments:\n%s\n\ninjected into it:\n%s\n\nspec:\n%s" % [JSON.stringify(d.get("fragments", []), "  "),
			JSON.stringify(d.get("injected", []), "  "), JSON.stringify(d.get("spec", "(pruned)"), "  ")])
	msplit.add_child(_memories)
	_memory_detail = _code()
	msplit.add_child(_memory_detail)

	_voices = _rich(0)
	_voices.name = "Voices"
	tabs.add_child(_voices)

	var c_tab := VBoxContainer.new()
	c_tab.name = "Contamination"
	tabs.add_child(c_tab)
	var crow := HBoxContainer.new()
	c_tab.add_child(crow)
	_button(crow, "Preview fragments for a new memory", _preview_contamination)
	_contam = _rich(0)
	_contam.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c_tab.add_child(_contam)

	_status = Label.new()
	_status.add_theme_font_size_override(&"font_size", 13)
	_status.add_theme_color_override(&"font_color", Color(0.65, 0.9, 0.7))
	box.add_child(_status)


func _rich(min_h: int) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.selection_enabled = true
	r.custom_minimum_size = Vector2(0, min_h)
	r.add_theme_font_size_override(&"normal_font_size", 12)
	r.add_theme_font_size_override(&"bold_font_size", 12)
	return r


func _code() -> TextEdit:
	var t := TextEdit.new()
	t.editable = false
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.add_theme_font_size_override(&"font_size", 11)
	return t


func _caption(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override(&"font_size", 13)
	l.add_theme_color_override(&"font_color", Color(0.75, 0.72, 0.66))
	return l


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	parent.add_child(b)
	return b
