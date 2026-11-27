class_name LucidImagineOverlay
extends CanvasLayer
## Interactive Imagination-to-3D composer (Studio mode from the main menu,
## or [G] in the story after the first memory forms).
##
## Sends natural-language prompts through the two-stage AI Spatial Architect
## (when the proxy is running) with automatic Compositional v2 offline fallback,
## arms the bedroom's Landscape Painting, and optionally steps straight inside.
##
## Two modes (tabs at the top):
##   Imagine a place      the above
##   Show what you saw    the Perception Studio: describe an experience and the
##                        room shows it (PerceptionStudio, PerceptionLegend)

signal manifested(ok: bool, info: Dictionary)

const PRESETS := [
	["Neon Diner", "A rain-lashed 1950s neon diner along an empty highway at 2 AM, chrome espresso counter, red leather booths, checkerboard floor, and a buzzing OPEN ALL NIGHT menu sign"],
	["Subway Platform", "An abandoned underground tiled subway station at midnight with turnstiles, yellow platform edge, flickering fluorescent lamps, Mosaic sign reading PLATFORM 9, and wet concrete"],
	["Glass Conservatory", "A misty Victorian botanical greenhouse conservatory with spiral brass stairs to a mezzanine, iron arches, koi water basin, and tropical ferns under a twilight skylight"],
	["1980s Arcade", "An empty 1980s neon arcade after closing, glowing CRT cabinets in rows, patterned carpet, glass prize counter, potted palms, and a buzzing HIGH SCORE banner"],
	["Observatory", "A domed rooftop astronomical observatory made of dark oak and brass, floor-to-ceiling bookshelves, desk with celestial star map canvas, candlelight, and open night sky"],
	["Lakeside Pier", "A quiet wooden pier stretching out over black mirror water in gentle dusk snowfall, warm amber brass lanterns along the pilings, a moored rowboat, and watching stone figures"],
]

const PERCEPTION_PRESETS := [
	["Breathing room", "The walls were slowly breathing in and out, and the floor rippled like water."],
	["Everything far away", "The far side of the room kept sliding away, everything looked tiny and miles away down a long tunnel."],
	["Migraine aura", "A shimmering zigzag pattern spread across everything, with coloured fringes on the edges and a halo around the lamp."],
	["Kaleidoscope", "Every surface filled with kaleidoscopic geometric patterns and the colours were incredibly vivid."],
	["Afterimages", "When I turned my head things left trails and afterimages that lingered, slightly doubled."],
	["The city woke up", "The little city on the desk was alive, the buildings leaned toward me and glowed."],
]

enum Mode { PLACE, PERCEPTION }

var memory_system: MemorySystem
var player: Player
var studio: PerceptionStudio
var mode: Mode = Mode.PLACE
## The voices add to what you imagine (the Voice Council). Off: the place exactly as described.
var council_enabled: bool = true

var _root: Control
var _panel: PanelContainer
var _prompt_edit: TextEdit
var _engine_lbl: Label
var _status_lbl: Label
var _auto_enter: CheckBox
var _generate_btn: Button
var _close_btn: Button
var _busy: bool = false
var _close_count: int = 0
var _proxy_ok: bool = false
var _held_player: bool = false
var _prev_move: bool = true
var _prev_look: bool = true
var _dim: ColorRect
var _place_view: Control
var _perc_view: Control
var _tab_place: Button
var _tab_perc: Button
var _perc_edit: TextEdit
var _perc_status: Label
var _perc_engine: Label
var _perc_show_btn: Button
var _perc_refine_btn: Button
var _perc_clear_btn: Button
var _perc_close_after: CheckBox
var _sliders: Dictionary = {} # family -> HSlider
var _syncing: bool = false


func _ready() -> void:
	layer = 22
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	_root.visible = false


func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.theme = UiStyle.menu_theme()
	add_child(_root)

	_dim = ColorRect.new()
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.color = Color(0.02, 0.022, 0.032, 0.78)
	_root.add_child(_dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)
	_place_view = center

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(640, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.062, 0.075, 0.96)
	style.border_color = Color(0.76, 0.56, 0.34, 0.72)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(26)
	_panel.add_theme_stylebox_override(&"panel", style)
	center.add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 14)
	_panel.add_child(vbox)

	var title := UiStyle.label("IMAGINE A PLACE", 24, UiStyle.BONE)
	vbox.add_child(title)

	_prompt_edit = TextEdit.new()
	_prompt_edit.custom_minimum_size = Vector2(0, 118)
	_prompt_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_prompt_edit.placeholder_text = "A place, with one detail that matters"
	_prompt_edit.gui_input.connect(_on_edit_gui_input)
	vbox.add_child(_prompt_edit)

	var options := _disclosure(vbox, "Examples and options")
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override(&"h_separation", 8)
	grid.add_theme_constant_override(&"v_separation", 8)
	options.add_child(grid)
	for entry: Array in PRESETS:
		var btn := Button.new()
		btn.text = str(entry[0])
		btn.custom_minimum_size = Vector2(220, 34)
		var text_val: String = str(entry[1])
		btn.pressed.connect(func() -> void:
			_prompt_edit.text = text_val
			_prompt_edit.grab_focus())
		grid.add_child(btn)

	_auto_enter = CheckBox.new()
	_auto_enter.text = "Step inside as soon as it's ready"
	options.add_child(_auto_enter)
	_engine_lbl = UiStyle.label("", 14, UiStyle.EMBER)
	options.add_child(_engine_lbl)

	_status_lbl = UiStyle.label("", 15, Color(0.84, 0.80, 0.72))
	_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_lbl.custom_minimum_size = Vector2(0, 28)
	vbox.add_child(_status_lbl)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override(&"separation", 12)
	vbox.add_child(actions)

	_close_btn = Button.new()
	_close_btn.text = "Return to Room (Esc)"
	_close_btn.custom_minimum_size = Vector2(180, 42)
	_close_btn.pressed.connect(close)
	actions.add_child(_close_btn)

	_generate_btn = Button.new()
	_generate_btn.text = "Bring it to life"
	_generate_btn.custom_minimum_size = Vector2(210, 42)
	_generate_btn.pressed.connect(_on_visualize_pressed)
	actions.add_child(_generate_btn)

	_build_perception_view()
	_build_tabs()
	_set_mode(mode)


func _disclosure(parent: VBoxContainer, label: String) -> VBoxContainer:
	var toggle := Button.new()
	toggle.text = "▸ " + label
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle.toggle_mode = true
	parent.add_child(toggle)
	var content := VBoxContainer.new()
	content.hide()
	parent.add_child(content)
	toggle.toggled.connect(func(opened: bool) -> void:
		toggle.text = ("▾ " if opened else "▸ ") + label
		content.visible = opened)
	return content


func _build_tabs() -> void:
	var bar := HBoxContainer.new()
	bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	bar.offset_top = 18
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.add_theme_constant_override(&"separation", 6)
	_root.add_child(bar)
	_tab_place = Button.new()
	_tab_place.text = "Imagine a place"
	_tab_place.toggle_mode = true
	_tab_place.custom_minimum_size = Vector2(200, 36)
	_tab_place.pressed.connect(func() -> void: _set_mode(Mode.PLACE))
	bar.add_child(_tab_place)
	_tab_perc = Button.new()
	_tab_perc.text = "Show what you saw"
	_tab_perc.toggle_mode = true
	_tab_perc.custom_minimum_size = Vector2(200, 36)
	_tab_perc.pressed.connect(func() -> void: _set_mode(Mode.PERCEPTION))
	bar.add_child(_tab_perc)


func _build_perception_view() -> void:
	var holder := MarginContainer.new()
	holder.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	holder.offset_left = -560
	holder.add_theme_constant_override(&"margin_top", 66)
	holder.add_theme_constant_override(&"margin_bottom", 20)
	holder.add_theme_constant_override(&"margin_right", 20)
	_root.add_child(holder)
	_perc_view = holder

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.062, 0.075, 0.93)
	style.border_color = Color(0.76, 0.56, 0.34, 0.72)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(20)
	panel.add_theme_stylebox_override(&"panel", style)
	holder.add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override(&"separation", 10)
	scroll.add_child(v)

	v.add_child(UiStyle.label("SHOW SOMEONE WHAT YOU SAW", 20, UiStyle.BONE))
	var sub := UiStyle.label("Describe what you saw or felt: what moved, changed size, colour or distance. The room shows it, and marks which words did what.", 14, Color(0.74, 0.71, 0.65))
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(sub)

	_perc_engine = UiStyle.label("", 13, UiStyle.EMBER)
	_perc_engine.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_perc_engine)

	_perc_edit = TextEdit.new()
	_perc_edit.custom_minimum_size = Vector2(0, 96)
	_perc_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_perc_edit.placeholder_text = "e.g. the walls were breathing and the far side of the room kept sliding away..."
	_perc_edit.gui_input.connect(_on_perc_edit_gui_input)
	v.add_child(_perc_edit)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override(&"h_separation", 6)
	grid.add_theme_constant_override(&"v_separation", 6)
	_disclosure(v, "Examples").add_child(grid)
	for entry: Array in PERCEPTION_PRESETS:
		var b := Button.new()
		b.text = str(entry[0])
		b.custom_minimum_size = Vector2(160, 30)
		var t: String = str(entry[1])
		b.pressed.connect(func() -> void:
			_perc_edit.text = t
			_perc_edit.grab_focus())
		grid.add_child(b)

	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 8)
	v.add_child(row)
	_perc_show_btn = Button.new()
	_perc_show_btn.text = "Show me"
	_perc_show_btn.custom_minimum_size = Vector2(140, 38)
	_perc_show_btn.pressed.connect(func() -> void: _on_show_pressed(false))
	row.add_child(_perc_show_btn)
	_perc_refine_btn = Button.new()
	_perc_refine_btn.text = "Refine"
	_perc_refine_btn.tooltip_text = "Change what is shown: \"less colour, more breathing\""
	_perc_refine_btn.custom_minimum_size = Vector2(110, 38)
	_perc_refine_btn.pressed.connect(func() -> void: _on_show_pressed(true))
	row.add_child(_perc_refine_btn)
	_perc_clear_btn = Button.new()
	_perc_clear_btn.text = "Back to normal"
	_perc_clear_btn.custom_minimum_size = Vector2(150, 38)
	_perc_clear_btn.pressed.connect(func() -> void:
		if studio:
			studio.clear())
	row.add_child(_perc_clear_btn)

	var options := _disclosure(v, "Adjust effects")
	_perc_close_after = CheckBox.new()
	_perc_close_after.text = "Close the studio to look around"
	_perc_close_after.button_pressed = true
	options.add_child(_perc_close_after)

	_perc_status = UiStyle.label("", 14, Color(0.84, 0.80, 0.72))
	_perc_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_perc_status)

	var sg := GridContainer.new()
	sg.columns = 2
	sg.add_theme_constant_override(&"h_separation", 10)
	options.add_child(sg)
	for f: String in PerceptionFamilies.all():
		var l := UiStyle.label(PerceptionFamilies.label(f), 13, PerceptionFamilies.color(f))
		l.tooltip_text = PerceptionFamilies.explains(f)
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.custom_minimum_size = Vector2(180, 0)
		sg.add_child(l)
		var sl := HSlider.new()
		sl.min_value = 0.0
		sl.max_value = 1.0
		sl.step = 0.01
		sl.custom_minimum_size = Vector2(260, 22)
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var fam := f
		sl.value_changed.connect(func(val: float) -> void:
			if not _syncing and studio:
				studio.set_family(fam, val))
		sg.add_child(sl)
		_sliders[f] = sl

	var foot := UiStyle.label("It shows a description, not a diagnosis.", 12, UiStyle.BONE_DIM)
	v.add_child(foot)

	var close_btn := Button.new()
	close_btn.text = "Look around (Esc)"
	close_btn.custom_minimum_size = Vector2(180, 38)
	close_btn.pressed.connect(close)
	v.add_child(close_btn)


func _set_mode(m: Mode) -> void:
	mode = m
	if _place_view == null:
		return
	var perc := m == Mode.PERCEPTION
	_place_view.visible = not perc
	_perc_view.visible = perc
	_dim.color.a = 0.22 if perc else 0.78
	_tab_place.button_pressed = not perc
	_tab_perc.button_pressed = perc
	if is_open():
		if perc:
			_perc_edit.grab_focus()
		else:
			_prompt_edit.grab_focus()
	_sync_perception()


func _sync_perception() -> void:
	if _perc_view == null:
		return
	var has := studio != null and not studio.reading.is_empty()
	_perc_refine_btn.visible = has
	_perc_clear_btn.visible = has
	_perc_refine_btn.disabled = not has or (studio != null and studio.busy)
	_perc_show_btn.disabled = studio == null or studio.busy
	_perc_clear_btn.disabled = not has
	_syncing = true
	for f: String in _sliders:
		var sl: HSlider = _sliders[f]
		sl.editable = has
		sl.value = float(studio.reading.families.get(f, 0.0)) if has else 0.0
	_syncing = false
	if _perc_engine:
		_perc_engine.visible = GameState.current_world != GameState.WORLD_ROOM
		_perc_engine.text = "Outside the bedroom only colour, fringes and trails can show."


func _on_perc_edit_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ENTER and (event.ctrl_pressed or event.meta_pressed):
		_on_show_pressed(false)
		get_viewport().set_input_as_handled()


func _on_show_pressed(refine: bool) -> void:
	if studio == null or studio.busy:
		return
	var text := _perc_edit.text.strip_edges()
	if text == "":
		text = str(PERCEPTION_PRESETS[0][1])
		_perc_edit.text = text
	studio.prefer_llm = _proxy_ok
	_perc_status.text = "Reading what you saw..."
	_sync_perception()
	var r: Dictionary = await studio.describe(text, refine)
	_sync_perception()
	if r.is_empty():
		_perc_status.text = "Couldn't read that. Try naming what moved, changed size, colour or distance."
		return
	_perc_status.text = str(r.summary)
	if _perc_close_after.button_pressed:
		await get_tree().create_timer(0.3, true).timeout
		close()


func is_open() -> bool:
	return _root != null and _root.visible


## Open on the Perception Studio tab.
func open_perception(prefill: String = "") -> void:
	mode = Mode.PERCEPTION
	if prefill != "" and _perc_edit and _perc_edit.text.strip_edges() == "":
		_perc_edit.text = prefill
	open()


func open(prefill: String = "") -> void:
	if _root == null or GameState.is_ending():
		return
	if prefill != "" and _prompt_edit.text.strip_edges() == "":
		_prompt_edit.text = prefill
	_root.visible = true
	_hold_player(true)
	_status_lbl.text = ""
	_set_mode(mode)
	_probe_proxy()


func close() -> void:
	if _root == null or not _root.visible:
		return
	_close_count += 1
	_root.visible = false
	_hold_player(false)


func _unhandled_input(event: InputEvent) -> void:
	if is_open() and event.is_action_pressed(&"ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


func _on_edit_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ENTER and (event.ctrl_pressed or event.meta_pressed):
		_on_visualize_pressed()
		get_viewport().set_input_as_handled()


func _hold_player(hold: bool) -> void:
	if player:
		if hold and not _held_player:
			_held_player = true
			_prev_move = player.movement_enabled
			_prev_look = player.look_enabled
			player.movement_enabled = false
			player.look_enabled = false
		elif not hold and _held_player:
			_held_player = false
			player.movement_enabled = _prev_move
			player.look_enabled = _prev_look
	if hold:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif not get_tree().paused:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _probe_proxy() -> void:
	var url := LlmMemoryGenerator.default_url()
	var health := url.substr(0, url.find("/v1/")) + "/health" if url.find("/v1/") != -1 else url
	var http := HTTPRequest.new()
	http.timeout = 2.5
	add_child(http)
	if http.request(health, ServiceEndpoints.auth_headers()) != OK:
		http.queue_free()
		_set_engine_status(false)
		return
	var reply: Array = await http.request_completed
	http.queue_free()
	var alive: bool = int(reply[0]) == HTTPRequest.RESULT_SUCCESS and int(reply[1]) == 200
	_set_engine_status(alive)


func _set_engine_status(proxy_alive: bool) -> void:
	_proxy_ok = proxy_alive
	if _engine_lbl == null:
		return
	if proxy_alive:
		_engine_lbl.text = "The AI is listening: it will fill in what you leave out."
		_engine_lbl.add_theme_color_override(&"font_color", Color(0.55, 0.9, 0.65))
	else:
		_engine_lbl.text = "Offline: the place is built from the words you use."
		_engine_lbl.add_theme_color_override(&"font_color", UiStyle.EMBER)
	_sync_perception()


func _on_visualize_pressed() -> void:
	if _busy or memory_system == null:
		return
	var desc := _prompt_edit.text.strip_edges()
	if desc == "":
		desc = PRESETS[0][1]
		_prompt_edit.text = desc

	_busy = true
	var close_count := _close_count
	_generate_btn.disabled = true
	_status_lbl.text = "Imagining it..."

	if memory_system.is_inside():
		memory_system.leave()
		var t := 0.0
		while memory_system.is_inside() and t < 3.0:
			await get_tree().process_frame
			t += get_process_delta_time()

	var voices := get_node_or_null("../Integrations/VoiceAgents") as VoiceSystem if council_enabled else null
	var status := func(t: String) -> void:
		_status_lbl.text = t
	var r: Dictionary = await MemoryFormation.form(self, memory_system, desc,
		{"medium": "lucid_studio"}, _proxy_ok, voices, status)
	var world := memory_system.current
	if not bool(r.get("ok", false)) or world == null:
		_busy = false
		_generate_btn.disabled = false
		_status_lbl.text = "Could not shape a scene from that prompt yet. Try adding a room, objects, or lighting."
		manifested.emit(false, {})
		return

	var world_id := world.world_id
	var info := {
		"source": str(r.source),
		"title": world.spec.title() if world.spec else "Memory",
		"zones": (world.spec.data.layout.get("zones", []) as Array).size() if world.spec else 0,
		"prefabs": (world.spec.data.get("prefabs", []) as Array).size() if world.spec else 0,
		"objects": int(world.manifest.get("objects_total", 0)),
		"authored": (r.get("authored", []) as Array).size(),
	}
	var llm_err := ""
	for e: String in r.get("errors", PackedStringArray()):
		if e.begins_with("LLM"):
			llm_err = e

	# The build details are for the console (and the demo), not the player.
	print("[Studio] \"%s\": %d zone(s), %d prefab(s), %d objects, %d by the voices, source %s%s" % [
		info.title, maxi(1, int(info.zones)), int(info.prefabs), int(info.objects), int(info.authored), info.source,
		" (fallback: %s)" % llm_err if llm_err != "" else ""])
	var voices_note := " The voices added %d thing%s of their own." % [int(info.authored), "" if int(info.authored) == 1 else "s"] \
			if int(info.authored) > 0 else ""
	_status_lbl.text = "\"%s\" is ready.%s" % [info.title, voices_note]
	manifested.emit(true, info)
	var step_in := _auto_enter.button_pressed
	await get_tree().create_timer(0.35, true).timeout
	_busy = false
	_generate_btn.disabled = false
	if memory_system.current == null or memory_system.current.world_id != world_id:
		return
	if is_open() and _close_count == close_count:
		close()
		if step_in and memory_system.enter(true):
			return
	if not GameState.is_ending():
		GameState.narrate("\"%s\" waits behind the landscape painting." % info.title, 4.0)
