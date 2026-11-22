class_name LucidImagineOverlay
extends CanvasLayer
## Interactive Imagination-to-3D composer ("Lucid Memory" mode from main menu,
## or opened anytime in Story/Lucid mode via [G] outside ending/calls).
##
## Sends natural-language prompts through the two-stage AI Spatial Architect
## (when the proxy is running) with automatic Compositional v2 offline fallback,
## arms the bedroom's Landscape Painting, and optionally steps straight inside.

signal manifested(ok: bool, info: Dictionary)

const PRESETS := [
	["Neon Diner", "A rain-lashed 1950s neon diner along an empty highway at 2 AM, chrome espresso counter, red leather booths, checkerboard floor, and a buzzing OPEN ALL NIGHT menu sign"],
	["Subway Platform", "An abandoned underground tiled subway station at midnight with turnstiles, yellow platform edge, flickering fluorescent lamps, Mosaic sign reading PLATFORM 9, and wet concrete"],
	["Glass Conservatory", "A misty Victorian botanical greenhouse conservatory with spiral brass stairs to a mezzanine, iron arches, koi water basin, and tropical ferns under a twilight skylight"],
	["1980s Arcade", "An empty 1980s neon arcade after closing, glowing CRT cabinets in rows, patterned carpet, glass prize counter, potted palms, and a buzzing HIGH SCORE banner"],
	["Observatory", "A domed rooftop astronomical observatory made of dark oak and brass, floor-to-ceiling bookshelves, desk with celestial star map canvas, candlelight, and open night sky"],
	["Lakeside Pier", "A quiet wooden pier stretching out over black mirror water in gentle dusk snowfall, warm amber brass lanterns along the pilings, a moored rowboat, and watching stone figures"],
]

var memory_system: MemorySystem
var player: Player

var _root: Control
var _panel: PanelContainer
var _prompt_edit: TextEdit
var _engine_lbl: Label
var _status_lbl: Label
var _auto_enter: CheckBox
var _generate_btn: Button
var _close_btn: Button
var _busy: bool = false
var _proxy_ok: bool = false
var _held_player: bool = false
var _prev_move: bool = true
var _prev_look: bool = true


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

	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.02, 0.022, 0.032, 0.78)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(760, 0)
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

	var title := UiStyle.label("LUCID MEMORY  ·  IMAGINATION STUDIO", 24, UiStyle.BONE)
	vbox.add_child(title)

	var sub := UiStyle.label("Describe any place, architectural layout, signage, lighting, or personal object. The engine materializes an explorable 3D memory around it.", 15, Color(0.74, 0.71, 0.65))
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(sub)

	_engine_lbl = UiStyle.label("Checking Spatial Architect proxy...", 14, UiStyle.EMBER)
	vbox.add_child(_engine_lbl)

	_prompt_edit = TextEdit.new()
	_prompt_edit.custom_minimum_size = Vector2(0, 118)
	_prompt_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_prompt_edit.placeholder_text = "e.g. A rain-soaked 1950s highway diner with an espresso bar, red leather booths, checkerboard floor, and a buzzing OPEN ALL NIGHT sign..."
	_prompt_edit.gui_input.connect(_on_edit_gui_input)
	vbox.add_child(_prompt_edit)

	var preset_hdr := UiStyle.label("Quick Prompts (click to fill):", 13, Color(0.68, 0.65, 0.6))
	vbox.add_child(preset_hdr)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override(&"h_separation", 8)
	grid.add_theme_constant_override(&"v_separation", 8)
	vbox.add_child(grid)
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
	_auto_enter.text = "Step straight inside the painting once manifested"
	_auto_enter.button_pressed = true
	vbox.add_child(_auto_enter)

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
	_generate_btn.text = "Visualize in 3D"
	_generate_btn.custom_minimum_size = Vector2(210, 42)
	_generate_btn.pressed.connect(_on_visualize_pressed)
	actions.add_child(_generate_btn)


func is_open() -> bool:
	return _root != null and _root.visible


func open(prefill: String = "") -> void:
	if _root == null or GameState.is_ending():
		return
	if prefill != "" and _prompt_edit.text.strip_edges() == "":
		_prompt_edit.text = prefill
	_root.visible = true
	_hold_player(true)
	_status_lbl.text = ""
	_prompt_edit.grab_focus()
	_probe_proxy()


func close() -> void:
	if _root == null or not _root.visible:
		return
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
		_engine_lbl.text = "Spatial Architect AI: Connected (2-Stage Planner + Compositional v2 Builder)"
		_engine_lbl.add_theme_color_override(&"font_color", Color(0.55, 0.9, 0.65))
	else:
		_engine_lbl.text = "Spatial Architect: Instant Procedural v2 Mode (run tools/memory_proxy/memory_proxy.py for LLM mode)"
		_engine_lbl.add_theme_color_override(&"font_color", UiStyle.EMBER)


func _on_visualize_pressed() -> void:
	if _busy or memory_system == null:
		return
	var desc := _prompt_edit.text.strip_edges()
	if desc == "":
		desc = PRESETS[0][1]
		_prompt_edit.text = desc

	_busy = true
	_generate_btn.disabled = true
	_status_lbl.text = "Composing architecture, prefabs, and spatial layout..."

	if memory_system.is_inside():
		memory_system.leave()
		var t := 0.0
		while memory_system.is_inside() and t < 3.0:
			await get_tree().process_frame
			t += get_process_delta_time()

	var gens: Array[MemoryGenerator] = []
	if _proxy_ok:
		gens.append(LlmMemoryGenerator.new())
	gens.append(HeuristicMemoryGenerator.new())

	var ok := false
	var info := {}
	var llm_err := ""
	for gen in gens:
		if gen is LlmMemoryGenerator:
			_status_lbl.text = "Spatial Architect AI is planning & sculpting your world..."
		var r: Dictionary = await gen.generate(desc, self)
		if not r.ok:
			if gen is LlmMemoryGenerator:
				llm_err = str(r.error)
				_status_lbl.text = "AI proxy hiccupped (%s); composing offline v2 instead..." % llm_err.left(64)
			continue
		var res := memory_system.load_spec(r.raw, {"medium": "lucid_studio", "source": str(r.source)})
		if res.ok and memory_system.current != null:
			ok = true
			var w := memory_system.current
			var m := w.manifest
			var zc := (w.spec.data.layout.get("zones", []) as Array).size() if w.spec else 0
			var pc := (w.spec.data.get("prefabs", []) as Array).size() if w.spec else 0
			info = {
				"source": str(r.source),
				"title": w.spec.title() if w.spec else "Memory",
				"zones": zc,
				"prefabs": pc,
				"objects": int(m.get("objects_total", 0)),
			}
			break
		elif gen is LlmMemoryGenerator and not res.errors.is_empty():
			llm_err = "; ".join(res.errors.slice(0, 2))

	_busy = false
	_generate_btn.disabled = false
	if not ok:
		_status_lbl.text = "Could not shape a scene from that prompt yet. Try adding a room, objects, or lighting."
		manifested.emit(false, info)
		return

	var note := " [fallback: %s]" % llm_err.left(54) if llm_err != "" else ""
	_status_lbl.text = "Manifested \"%s\" — %d zone(s), %d bespoke prefab(s), %d objects (%s)%s." % [
		info.title, maxi(1, int(info.zones)), int(info.prefabs), int(info.objects), info.source, note
	]
	manifested.emit(true, info)
	var step_in := _auto_enter.button_pressed
	await get_tree().create_timer(0.35, true).timeout
	close()
	if step_in:
		if GameState.phase == GameState.Phase.AWAKENING:
			GameState.finish_waking()
		memory_system.enter(true)
	else:
		GameState.narrate("\"%s\" waits behind the landscape painting." % info.title, 4.0)
