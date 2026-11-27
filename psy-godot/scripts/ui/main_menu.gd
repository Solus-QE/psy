class_name MainMenu
extends Node
## Introductory sequence and title screen (the project's main scene).
##
## Before the title screen wakes into the bedroom, a three-part opening plays:
##   1. Headphones prelude — animated stereo headphone emblem with left/right
##      acoustic ripples and real 3D stereo-panned ticks and whispers.
##   2. Studio ident (studio_ident: ce|sure or Ricky 2) — for ce|sure the
##      vertical bar '|' slashes down first; the words cleave out from either
##      side, pull into sharp focus, and burn away into embers.
##   3. The psy overture — a brass wristwatch dial winds backward in the dark;
##      three rapid eyelid blinks flash to the stormy prairie as the figure in
##      the grass jumps from the horizon -> mid-field -> right in front of your
##      eyes before you gasp awake in the Victorian bedroom title screen.
##
## Music: your own track plays (looped) and fades out while you wake. Drop
## opening.mp4, opening.ogg, opening.mp3, or opening.wav into assets/music/ or
## the project root (container formats like .mp4 are auto-extracted via ffmpeg).
##
## Automated runs (test flags, --skip-menu) go straight to the game.

const SCENE := "res://scenes/main_menu.tscn"
const GAME_SCENE := "res://scenes/main.tscn"
const ROOM_SCENE := preload("res://scenes/worlds/victorian_room.tscn")
## Studio idents for the opening: the logo, where its words split (UV span of the bar
## or gap between them) and whether the '|' bar slashes down between them.
## Pick one with studio_ident.
const STUDIO_IDENTS := {
	"cesure": {"logo": preload("res://assets/ui/cesure_logo.png"), "bar": Vector2(0.345, 0.367), "show_bar": true},
	"ricky2": {"logo": preload("res://assets/ui/ricky2_logo.png"), "bar": Vector2(0.7275, 0.7471), "show_bar": false},
}
const CESURE_SHADER := preload("res://shaders/ui/cesure_logo.gdshader")
const OVERTURE_SHADER := preload("res://shaders/ui/intro_overture.gdshader")
const VEIL_SHADER := preload("res://shaders/ui/menu_veil.gdshader")
const BLINK_SHADER := preload("res://shaders/ui/blink.gdshader")

const MUSIC_DIR := "res://assets/music"
const MUSIC_PATHS := [
	"res://assets/music/opening.ogg", "res://assets/music/opening.mp3", "res://assets/music/opening.wav",
	"res://opening.ogg", "res://opening.mp3", "res://opening.wav",
]
const AUDIO_EXTS := ["ogg", "mp3", "wav"]
## Container/codec formats Godot cannot decode directly; auto-extracted to .ogg via ffmpeg when present.
const CONTAINER_EXTS := ["mp4", "m4a", "aac", "flac", "webm", "mov", "mkv", "opus"]
const SKIP_FLAGS := ["--smoke-test", "--memory-test", "--voice-test", "--phone-test", "--perception-test",
	"--narrative-test", "--council-test", "--city-test", "--skip-menu"]
## Resting eyelid closure: heavy eyes.
const LID_REST := 0.1
const NUMBER_WORDS := ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
	"eleven", "twelve"]

enum State { INTRO, MENU, SETTINGS, LEAVING }

@export var title_text: String = "PSY"
@export var tagline: String = "every blink brings it closer"
## Which studio ident opens the game (a key of STUDIO_IDENTS). Set back to "cesure" to restore it.
@export var studio_ident: String = "ricky2"
## Overrides MUSIC_PATHS when set (drag any imported audio file here).
@export var music: AudioStream
@export_range(-40.0, 6.0, 0.5) var music_volume_db: float = -3.0
## Seconds the music keeps fading out after "Wake", over the eyes opening.
@export var music_tail: float = 7.0
## The ambience of the room under the music (dB on top of the player's setting).
@export var room_ambience_db: float = -4.0
## Used by tests to exercise the full menu even when --smoke-test is passed.
var force_full_menu: bool = false

@onready var camera: Camera3D = $Camera
var room: Node3D

var state: State = State.INTRO
var _ui: Control
var _column: VBoxContainer
var _title_holder: Control
var _title_main: Label
var _ghost_r: Label
var _ghost_c: Label
var _title_font: FontVariation
var _rule: ColorRect
var _tagline: Label
var _items: Array[MenuItem] = []
var _echo: Label
var _footer: Label
var _settings_view: Control
var _settings: SettingsPanel
var _veil: ShaderMaterial
var _lids: ShaderMaterial

## Pre-title sequence layer (Headphones -> ce|sure -> Watch/Prairie Overture)
var _pre_layer: CanvasLayer
var _pre_root: Control
var _hp_box: VBoxContainer
var _hp_emblem: HeadphonesEmblem
var _cesure_holder: Control
var _cesure_mat: ShaderMaterial
var _ident_has_bar: bool = true
var _overture_rect: ColorRect
var _overture_mat: ShaderMaterial

var _music_player: AudioStreamPlayer
var _music_tween: Tween
var _music_started: bool = false
var _music_fading_out: bool = false
var _hover_sfx: AudioStreamPlayer
var _select_sfx: AudioStreamPlayer
var _ear_left: AudioStreamPlayer3D
var _ear_right: AudioStreamPlayer3D
var _ear_whisper: AudioStreamPlayer3D
var _sfx_ratchet: AudioStreamPlayer
var _sfx_rev: AudioStreamPlayer
var _sfx_thunder: AudioStreamPlayer
var _sfx_drone: AudioStreamPlayer
var _sfx_whisper_close: AudioStreamPlayer

var _intro_tweens: Array[Tween] = []
var _cam_base: Transform3D
var _lid_base: float = 0.0
var _blink: float = 0.0
var _t: float = 0.0
var _next_blink: float = 9.0
var _glitch: float = 0.0
var _glitch_off: float = 0.0
var _breath_phase: float = 0.0
var _mute_focus: bool = false
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	get_tree().paused = false
	if not force_full_menu and _should_skip():
		set_process(false)
		get_tree().change_scene_to_file.call_deferred(GAME_SCENE)
		return
	MemoryStore.awaiting_wake = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_rng.randomize()
	room = ROOM_SCENE.instantiate()
	add_child(room)
	_quiet_room()
	_cam_base = camera.transform
	camera.make_current()
	_build_veil()
	_build_ui()
	_build_pre_sequence()
	_build_lids()
	_build_audio()
	AudioSettings.set_ambience_offset(room_ambience_db)
	_play_intro()


static func _should_skip() -> bool:
	for a in OS.get_cmdline_user_args():
		if a in SKIP_FLAGS or a.begins_with("--restart-e2e="):
			return true
	return false


## The backdrop is scenery: it must not roll narrative traces or record
## anything (the game's own room does that once you wake).
func _quiet_room() -> void:
	if room == null:
		return
	var trace := room.get_node_or_null(^"RoomContamination")
	if trace:
		room.remove_child(trace)
		trace.free()


func _exit_tree() -> void:
	for tw in _intro_tweens:
		if tw and tw.is_valid():
			tw.kill()
	_intro_tweens.clear()
	if _music_tween and _music_tween.is_valid():
		_music_tween.kill()
	if MemoryStore.narrative_erased.is_connected(_refresh_echo):
		MemoryStore.narrative_erased.disconnect(_refresh_echo)
	ShaderGlobals.publish(&"psy_fx_breathe", 0.0)
	ShaderGlobals.publish(&"psy_breath_phase", 0.0)
	AudioSettings.set_ambience_offset(0.0)
	if state != State.LEAVING and is_instance_valid(_music_player):
		_music_player.queue_free()


# --- Building ---------------------------------------------------------------------------

func _build_veil() -> void:
	var layer := CanvasLayer.new()
	layer.name = "Veil"
	layer.layer = 1
	add_child(layer)
	var copy := BackBufferCopy.new()
	copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	layer.add_child(copy)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_veil = ShaderMaterial.new()
	_veil.shader = VEIL_SHADER
	_veil.set_shader_parameter(&"fade", 1.0)
	rect.material = _veil
	layer.add_child(rect)


func _build_pre_sequence() -> void:
	_pre_layer = CanvasLayer.new()
	_pre_layer.name = "PreSequence"
	_pre_layer.layer = 20
	add_child(_pre_layer)

	_pre_root = Control.new()
	_pre_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pre_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pre_layer.add_child(_pre_root)

	var black := ColorRect.new()
	black.color = Color(0.008, 0.007, 0.01, 1.0)
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pre_root.add_child(black)

	# Act III: Overture shader rect (watch dial -> stormy prairie & entity)
	_overture_rect = ColorRect.new()
	_overture_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overture_mat = ShaderMaterial.new()
	_overture_mat.shader = OVERTURE_SHADER
	_overture_mat.set_shader_parameter(&"watch_reveal", 0.0)
	_overture_mat.set_shader_parameter(&"watch_angle", 0.0)
	_overture_mat.set_shader_parameter(&"watch_warp", 0.0)
	_overture_mat.set_shader_parameter(&"prairie_stage", 0)
	_overture_mat.set_shader_parameter(&"lightning", 0.0)
	_overture_mat.set_shader_parameter(&"fade", 1.0)
	_overture_rect.material = _overture_mat
	_overture_rect.visible = false
	_pre_root.add_child(_overture_rect)

	# Act I: Headphones card
	var hp_center := CenterContainer.new()
	hp_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	hp_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pre_root.add_child(hp_center)

	_hp_box = VBoxContainer.new()
	_hp_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_hp_box.add_theme_constant_override(&"separation", 14)
	_hp_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_box.modulate.a = 0.0
	hp_center.add_child(_hp_box)

	_hp_emblem = HeadphonesEmblem.new()
	_hp_emblem.custom_minimum_size = Vector2(360, 136)
	_hp_emblem.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_hp_box.add_child(_hp_emblem)

	var hp_font := FontVariation.new()
	hp_font.base_font = UiStyle.serif()
	hp_font.spacing_glyph = 5
	var hp_title := UiStyle.label("USE HEADPHONES FOR THE BEST EXPERIENCE", 22, UiStyle.BONE)
	hp_title.add_theme_font_override(&"font", hp_font)
	hp_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_box.add_child(hp_title)

	var hp_sub := UiStyle.label("voices and footsteps move around you in the dark", 17, UiStyle.BONE_DIM)
	hp_sub.add_theme_font_override(&"font", UiStyle.serif_italic())
	hp_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_box.add_child(hp_sub)

	# Act II: ce|sure studio ident
	var cs_center := CenterContainer.new()
	cs_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	cs_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pre_root.add_child(cs_center)

	var cs_box := VBoxContainer.new()
	cs_box.alignment = BoxContainer.ALIGNMENT_CENTER
	cs_box.add_theme_constant_override(&"separation", 18)
	cs_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cs_center.add_child(cs_box)

	_cesure_holder = Control.new()
	_cesure_holder.custom_minimum_size = Vector2(540, 149)
	_cesure_holder.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_cesure_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cs_box.add_child(_cesure_holder)

	var cs_rect := ColorRect.new()
	cs_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	cs_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cesure_mat = ShaderMaterial.new()
	_cesure_mat.shader = CESURE_SHADER
	var ident: Dictionary = STUDIO_IDENTS.get(studio_ident, STUDIO_IDENTS["cesure"])
	_cesure_mat.set_shader_parameter(&"logo_tex", ident["logo"])
	_cesure_mat.set_shader_parameter(&"bar_x0", ident["bar"].x)
	_cesure_mat.set_shader_parameter(&"bar_x1", ident["bar"].y)
	_cesure_mat.set_shader_parameter(&"show_bar", ident["show_bar"])
	_ident_has_bar = ident["show_bar"]
	_cesure_mat.set_shader_parameter(&"bar_slash", 0.0)
	_cesure_mat.set_shader_parameter(&"cleave", 0.0)
	_cesure_mat.set_shader_parameter(&"blur_amount", 1.0)
	_cesure_mat.set_shader_parameter(&"sheen_pos", -0.3)
	_cesure_mat.set_shader_parameter(&"shear", 0.0)
	_cesure_mat.set_shader_parameter(&"ember_pulse", 0.0)
	_cesure_mat.set_shader_parameter(&"dissolve", 0.0)
	cs_rect.material = _cesure_mat
	_cesure_holder.add_child(cs_rect)


func _build_lids() -> void:
	var layer := CanvasLayer.new()
	layer.name = "Lids"
	layer.layer = 50
	add_child(layer)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lids = ShaderMaterial.new()
	_lids.shader = BLINK_SHADER
	rect.material = _lids
	layer.add_child(rect)
	_apply_lids()


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "UI"
	layer.layer = 10
	add_child(layer)
	_ui = Control.new()
	_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui.theme = UiStyle.menu_theme()
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_ui)

	_column = VBoxContainer.new()
	_column.anchor_top = 0.5
	_column.anchor_bottom = 0.5
	_column.offset_left = 112
	_column.offset_right = 760
	_column.offset_top = -250
	_column.offset_bottom = 270
	_column.add_theme_constant_override(&"separation", 0)
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_column)

	_title_font = FontVariation.new()
	_title_font.base_font = UiStyle.serif()
	_title_font.spacing_glyph = 26
	_title_holder = Control.new()
	_title_holder.custom_minimum_size = Vector2(620, 150)
	_title_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(_title_holder)
	_ghost_r = _title_label(Color(1.0, 0.18, 0.12, 0.42), true)
	_ghost_c = _title_label(Color(0.15, 0.75, 1.0, 0.36), true)
	_title_main = _title_label(UiStyle.BONE, false)

	var rule_holder := Control.new()
	rule_holder.custom_minimum_size = Vector2(0, 22)
	rule_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(rule_holder)
	_rule = ColorRect.new()
	_rule.color = Color(UiStyle.EMBER, 0.7)
	_rule.position = Vector2(6, 8)
	_rule.size = Vector2(0, 1)
	_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rule_holder.add_child(_rule)

	_tagline = UiStyle.label(tagline, 21, Color(0.74, 0.69, 0.62))
	_tagline.add_theme_font_override(&"font", UiStyle.serif_italic())
	_tagline.add_theme_constant_override(&"outline_size", 4)
	_column.add_child(_tagline)

	_column.add_child(_spacer(56))
	for entry: Array in [["Wake", _on_wake], ["Studio", _on_imagine], ["Settings", _open_settings], ["Quit", _on_quit]]:
		var item := MenuItem.new(entry[0], 32)
		item.chosen.connect(entry[1])
		item.button.focus_entered.connect(_on_item_focus)
		_column.add_child(item)
		_items.append(item)
	for i in _items.size():
		var b := _items[i].button
		b.focus_neighbor_top = b.get_path_to(_items[(i - 1 + _items.size()) % _items.size()].button)
		b.focus_neighbor_bottom = b.get_path_to(_items[(i + 1) % _items.size()].button)

	_column.add_child(_spacer(34))
	_echo = UiStyle.label("", 17, Color(0.62, 0.5, 0.45))
	_echo.add_theme_font_override(&"font", UiStyle.serif_italic())
	_column.add_child(_echo)
	_refresh_echo()
	MemoryStore.narrative_erased.connect(_refresh_echo)

	_footer = UiStyle.label("best played in the dark, with headphones", 15, Color(0.55, 0.52, 0.48))
	_footer.add_theme_font_override(&"font", UiStyle.serif_italic())
	_footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_footer.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_footer.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_footer.offset_right = -40
	_footer.offset_bottom = -30
	_footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_ui.add_child(_footer)

	_build_settings_view()
	for c: CanvasItem in [_title_holder, _rule, _tagline, _echo, _footer]:
		c.modulate.a = 0.0
	for item in _items:
		item.modulate.a = 0.0


func _title_label(color: Color, ghost: bool) -> Label:
	var l := Label.new()
	l.text = title_text
	l.add_theme_font_override(&"font", _title_font)
	l.add_theme_font_size_override(&"font_size", 128)
	l.add_theme_color_override(&"font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ghost:
		var mat := CanvasItemMaterial.new()
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		l.material = mat
	else:
		l.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.6))
		l.add_theme_constant_override(&"outline_size", 10)
		l.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.55))
		l.add_theme_constant_override(&"shadow_offset_x", 0)
		l.add_theme_constant_override(&"shadow_offset_y", 6)
		l.add_theme_constant_override(&"shadow_outline_size", 28)
	_title_holder.add_child(l)
	return l


func _spacer(h: float) -> Control:
	var s := Control.new()
	s.custom_minimum_size = Vector2(0, h)
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return s


func _build_settings_view() -> void:
	_settings_view = Control.new()
	_settings_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_settings_view.visible = false
	_settings_view.modulate.a = 0.0
	_ui.add_child(_settings_view)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_settings_view.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override(&"panel", UiStyle.glass_panel())
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 18)
	panel.add_child(box)
	var header := UiStyle.label("Settings", 38)
	header.add_theme_font_override(&"font", _title_font)
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(header)
	_settings = SettingsPanel.new()
	box.add_child(_settings)
	var back := Button.new()
	back.text = "Back"
	back.add_theme_font_size_override(&"font_size", 22)
	back.custom_minimum_size = Vector2(240, 42)
	back.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(_close_settings)
	box.add_child(back)


func _build_audio() -> void:
	_hover_sfx = _sfx(&"watch_tick", -13.0)
	_select_sfx = _sfx(&"inhale", -4.0)
	_sfx_ratchet = _sfx(&"wind_up", -8.0)
	_sfx_rev = _sfx(&"tick_rev", -6.0)
	_sfx_thunder = _sfx(&"thunder_far", -7.0)
	_sfx_drone = _sfx(&"drone", -18.0)
	_sfx_whisper_close = _sfx(&"whisper_b", -9.0)

	# 3D binaural players attached to the camera for the headphones check
	_ear_left = _sfx_3d(&"tick", Vector3(-1.2, 0.0, -0.2), -5.0)
	_ear_right = _sfx_3d(&"tock", Vector3(1.2, 0.0, -0.2), -5.0)
	_ear_whisper = _sfx_3d(&"whisper_a", Vector3(-1.3, 0.0, 0.35), -8.0)

	var stream := music if music else _find_music()
	if stream == null:
		return
	if "loop" in stream:
		stream.set("loop", false)
	elif stream is AudioStreamWAV:
		stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	_music_player = AudioStreamPlayer.new()
	_music_player.name = "TitleMusic"
	_music_player.stream = stream
	_music_player.bus = AudioSettings.MUSIC
	_music_player.volume_db = -48.0
	_music_player.autoplay = false
	_music_player.finished.connect(_on_music_finished)
	# Lives at the root so it can fade out cleanly when leaving the menu.
	get_tree().root.add_child.call_deferred(_music_player)


func _sfx(id: StringName, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = ProcAudio.get_stream(id)
	p.volume_db = db
	add_child(p)
	return p


func _sfx_3d(id: StringName, pos: Vector3, db: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = ProcAudio.get_stream(id)
	p.position = pos
	p.volume_db = db
	p.unit_size = 2.5
	p.panning_strength = 1.6
	camera.add_child(p)
	return p


static func _find_music() -> AudioStream:
	for p: String in MUSIC_PATHS:
		var s := _load_audio_file(p)
		if s:
			return s
	for dir_path: String in [MUSIC_DIR, "res://"]:
		for ext: String in CONTAINER_EXTS:
			var p := dir_path.path_join("opening." + ext)
			if FileAccess.file_exists(p):
				var converted := _extract_to_ogg(p)
				if converted:
					return converted
	var dir := DirAccess.open(MUSIC_DIR)
	if dir:
		var files := dir.get_files()
		for f: String in files:
			if f.get_extension().to_lower() in AUDIO_EXTS:
				var s := _load_audio_file(MUSIC_DIR.path_join(f))
				if s:
					return s
		for f: String in files:
			if f.get_extension().to_lower() in CONTAINER_EXTS:
				var converted := _extract_to_ogg(MUSIC_DIR.path_join(f))
				if converted:
					return converted
	return null


static func _load_audio_file(path: String) -> AudioStream:
	if ResourceLoader.exists(path):
		var res := load(path) as AudioStream
		if res:
			return res
	if not FileAccess.file_exists(path):
		return null
	match path.get_extension().to_lower():
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"mp3":
			return AudioStreamMP3.load_from_file(path)
		"wav":
			return AudioStreamWAV.load_from_file(path)
	return null


static func _extract_to_ogg(src_path: String) -> AudioStream:
	var src_global := ProjectSettings.globalize_path(src_path)
	var dst_path := MUSIC_DIR.path_join("opening.ogg")
	var dst_global := ProjectSettings.globalize_path(dst_path)
	if OS.has_feature("standalone"):
		dst_path = "user://opening_music.ogg"
		dst_global = ProjectSettings.globalize_path(dst_path)
	var code := OS.execute("ffmpeg", ["-y", "-v", "error", "-i", src_global, "-vn", "-c:a", "libvorbis", "-q:a", "6", dst_global])
	if code == 0 and FileAccess.file_exists(dst_path):
		return AudioStreamOggVorbis.load_from_file(dst_path)
	push_warning("MainMenu: found %s, which Godot cannot decode directly. Install ffmpeg or convert once: ffmpeg -i \"%s\" -vn -c:a libvorbis -q:a 6 assets/music/opening.ogg" % [src_path, src_path.get_file()])
	return null


# --- Intro Sequence ---------------------------------------------------------------------

func _play_intro() -> void:
	state = State.INTRO
	_lid_base = 0.0
	_apply_lids()

	var seq := create_tween().set_parallel()

	# --- Act I: Headphones Prelude (0.0s .. 3.4s) ---
	seq.tween_property(_hp_box, ^"modulate:a", 1.0, 0.85).set_delay(0.25).set_trans(Tween.TRANS_SINE)
	seq.tween_callback(_cue_left_ear).set_delay(0.85)
	seq.tween_callback(_cue_right_ear).set_delay(1.50)
	seq.tween_callback(_cue_whisper_sweep).set_delay(2.05)
	seq.tween_property(_hp_box, ^"modulate:a", 0.0, 0.55).set_delay(2.90).set_trans(Tween.TRANS_SINE)

	# --- Act II: ce|sure Studio Ident (3.55s .. 7.35s) ---
	seq.tween_callback(_cue_cesure_slash).set_delay(3.55)
	seq.tween_method(_set_cesure_slash, 0.0, 1.0, 0.52).set_delay(3.55).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	seq.tween_method(_set_cesure_cleave, 0.0, 1.0, 1.15).set_delay(4.10).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	seq.tween_method(_set_cesure_blur, 1.0, 0.0, 1.05).set_delay(4.10).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	seq.tween_method(_set_cesure_sheen, -0.3, 1.35, 1.25).set_delay(4.45).set_trans(Tween.TRANS_SINE)
	seq.tween_method(_set_cesure_dissolve, 0.0, 1.0, 0.75).set_delay(6.40).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

	# --- Act III: The psy Overture (7.35s .. 11.25s) ---
	seq.tween_callback(_cue_overture_start).set_delay(7.35)
	seq.tween_method(_set_overture_reveal, 0.0, 1.0, 0.65).set_delay(7.35).set_trans(Tween.TRANS_SINE)
	seq.tween_method(_set_overture_angle, 0.0, 1.05, 0.65).set_delay(7.35)
	seq.tween_callback(_cue_overture_wind).set_delay(8.05)
	seq.tween_method(_set_overture_angle, 1.05, -24.0, 3.05).set_delay(8.05).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	seq.tween_method(_set_overture_warp, 0.0, 1.0, 2.8).set_delay(8.05).set_trans(Tween.TRANS_SINE)
	seq.tween_callback(_cue_prairie_blink.bind(1)).set_delay(8.95)
	seq.tween_callback(_cue_prairie_blink.bind(2)).set_delay(9.75)
	seq.tween_callback(_cue_prairie_blink.bind(3)).set_delay(10.45)
	seq.tween_callback(_cue_wake_slam).set_delay(11.10)

	# --- Act IV: Waking into the 3D Victorian Bedroom Title Screen (11.45s .. 15.6s) ---
	var lids := create_tween()
	lids.tween_interval(11.45)
	lids.tween_method(_set_lid_base, 1.0, 0.45, 1.35).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	lids.tween_method(_set_lid_base, 0.45, 0.72, 0.50).set_trans(Tween.TRANS_SINE)
	lids.tween_method(_set_lid_base, 0.72, LID_REST, 1.65).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	seq.tween_method(_set_veil_fade, 1.0, 0.0, 2.9).set_delay(11.35)
	seq.tween_method(_title_reveal, 0.0, 1.0, 2.2).set_delay(12.4)
	seq.tween_property(_rule, ^"size:x", 300.0, 1.3).set_delay(13.6).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	seq.tween_property(_rule, ^"modulate:a", 1.0, 0.6).set_delay(13.6)
	seq.tween_property(_tagline, ^"modulate:a", 1.0, 1.4).set_delay(13.85)
	for i in _items.size():
		seq.tween_property(_items[i], ^"modulate:a", 1.0, 0.85).set_delay(14.3 + i * 0.15)
	seq.tween_property(_echo, ^"modulate:a", 1.0, 2.0).set_delay(15.0)
	seq.tween_property(_footer, ^"modulate:a", 1.0, 1.8).set_delay(14.8)
	seq.chain().tween_callback(_on_intro_done)
	_intro_tweens = [seq, lids]


func _cue_left_ear() -> void:
	_ear_left.play()
	_hp_emblem.pulse_left()


func _cue_right_ear() -> void:
	_ear_right.play()
	_hp_emblem.pulse_right()


func _cue_whisper_sweep() -> void:
	_ear_whisper.position = Vector3(-1.3, 0.0, 0.35)
	_ear_whisper.play()
	_hp_emblem.pulse_whisper()
	var tw := create_tween()
	tw.tween_property(_ear_whisper, ^"position:x", 1.3, 0.85).set_trans(Tween.TRANS_SINE)
	_intro_tweens.append(tw)


func _cue_cesure_slash() -> void:
	if _ident_has_bar:
		_hover_sfx.pitch_scale = 0.78
		_hover_sfx.play()
	_sfx_drone.volume_db = -20.0
	_sfx_drone.play()


func _cue_cesure_shear() -> void:
	_sfx_rev.play()
	var tw := create_tween().set_parallel()
	tw.tween_method(_set_cesure_ember, 0.0, 1.0, 0.08)
	tw.tween_method(_set_cesure_ember, 1.0, 0.15, 0.65).set_delay(0.08).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	var sh := create_tween()
	sh.tween_method(_set_cesure_shear, 0.0, 1.0, 0.05)
	sh.tween_method(_set_cesure_shear, 1.0, -0.65, 0.06)
	sh.tween_method(_set_cesure_shear, -0.65, 0.25, 0.05)
	sh.tween_method(_set_cesure_shear, 0.25, 0.0, 0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_intro_tweens.append(tw)
	_intro_tweens.append(sh)


func _cue_overture_start() -> void:
	_cesure_holder.visible = false
	_overture_rect.visible = true
	_hover_sfx.pitch_scale = 1.0
	_hover_sfx.play()


func _cue_overture_wind() -> void:
	_sfx_ratchet.play()


func _cue_prairie_blink(stage_num: int) -> void:
	var tw := create_tween()
	tw.tween_property(self, ^"_blink", 1.0, 0.07).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_callback(_apply_prairie_stage.bind(stage_num))
	tw.tween_interval(0.04)
	tw.tween_property(self, ^"_blink", 0.0, 0.14).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_intro_tweens.append(tw)


func _apply_prairie_stage(stage_num: int) -> void:
	_overture_mat.set_shader_parameter(&"prairie_stage", stage_num)
	_overture_mat.set_shader_parameter(&"lightning", 1.0)
	var ltw := create_tween()
	ltw.tween_method(_set_overture_lightning, 1.0, 0.15, 0.55).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_intro_tweens.append(ltw)
	if stage_num == 1:
		_sfx_thunder.play()
	elif stage_num == 2:
		_hover_sfx.pitch_scale = 0.85
		_hover_sfx.play()
	elif stage_num == 3:
		_sfx_rev.play()
		_sfx_whisper_close.play()


func _cue_wake_slam() -> void:
	_lid_base = 1.0
	_blink = 0.0
	_apply_lids()
	_select_sfx.play()
	_sfx_drone.stop()
	if _pre_layer:
		_pre_layer.visible = false
	_start_menu_music()


func _start_menu_music() -> void:
	if _music_started or not is_instance_valid(_music_player):
		return
	_music_started = true
	_music_fading_out = false
	_music_player.volume_db = -48.0
	_music_player.play(0.0)
	_fade_music_to(music_volume_db, 7.0)


func _on_music_finished() -> void:
	if state == State.LEAVING or not _music_started or not is_instance_valid(_music_player):
		return
	_music_fading_out = false
	_music_player.volume_db = -48.0
	_music_player.play(0.0)
	_fade_music_to(music_volume_db, 2.0)


func _fade_music_to(target_db: float, duration: float) -> void:
	if not is_instance_valid(_music_player):
		return
	if _music_tween and _music_tween.is_valid():
		_music_tween.kill()
	_music_tween = create_tween()
	_music_tween.tween_property(_music_player, ^"volume_db", target_db, maxf(duration, 0.05)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _set_cesure_slash(v: float) -> void:
	_cesure_mat.set_shader_parameter(&"bar_slash", v)


func _set_cesure_cleave(v: float) -> void:
	_cesure_mat.set_shader_parameter(&"cleave", v)


func _set_cesure_blur(v: float) -> void:
	_cesure_mat.set_shader_parameter(&"blur_amount", v)


func _set_cesure_sheen(v: float) -> void:
	_cesure_mat.set_shader_parameter(&"sheen_pos", v)


func _set_cesure_shear(v: float) -> void:
	_cesure_mat.set_shader_parameter(&"shear", v)


func _set_cesure_ember(v: float) -> void:
	_cesure_mat.set_shader_parameter(&"ember_pulse", v)


func _set_cesure_dissolve(v: float) -> void:
	_cesure_mat.set_shader_parameter(&"dissolve", v)


func _set_overture_reveal(v: float) -> void:
	_overture_mat.set_shader_parameter(&"watch_reveal", v)


func _set_overture_angle(v: float) -> void:
	_overture_mat.set_shader_parameter(&"watch_angle", v)


func _set_overture_warp(v: float) -> void:
	_overture_mat.set_shader_parameter(&"watch_warp", v)


func _set_overture_lightning(v: float) -> void:
	_overture_mat.set_shader_parameter(&"lightning", v)


## The title surfaces like a bad signal (steady when flashes are limited).
func _title_reveal(v: float) -> void:
	var a := v
	if v < 0.75 and not bool(PerceptionSettings.get_value("limit_flashes")):
		a *= 0.45 + 0.55 * float(int(v * 29.0) % 3 != 0)
	_title_holder.modulate.a = a


func _skip_intro() -> void:
	for tw in _intro_tweens:
		if tw and tw.is_valid():
			tw.kill()
	_intro_tweens.clear()
	for p: Node in [_ear_left, _ear_right, _ear_whisper, _sfx_ratchet, _sfx_rev, _sfx_thunder, _sfx_drone, _sfx_whisper_close]:
		if p and p.has_method(&"stop"):
			p.call(&"stop")
	if _pre_layer:
		_pre_layer.visible = false
	_lid_base = LID_REST
	_blink = 0.0
	_apply_lids()
	_set_veil_fade(0.0)
	_title_holder.modulate.a = 1.0
	_rule.size.x = 300.0
	_rule.modulate.a = 1.0
	_tagline.modulate.a = 1.0
	for item in _items:
		item.modulate.a = 1.0
	_echo.modulate.a = 1.0
	_footer.modulate.a = 1.0
	_start_menu_music()
	_on_intro_done()


func _on_intro_done() -> void:
	_intro_tweens.clear()
	if _pre_layer:
		_pre_layer.visible = false
	if state == State.INTRO:
		state = State.MENU
		_focus_item(0)


## Focus a menu line without its hover tick.
func _focus_item(i: int) -> void:
	_mute_focus = true
	_items[i].button.grab_focus()
	_mute_focus = false


func _refresh_echo() -> void:
	var n := MemoryStore.history.counter("playthroughs_completed") if MemoryStore.history else 0
	if n <= 0:
		_echo.text = ""
	elif n == 1:
		_echo.text = "You have been here before."
	else:
		_echo.text = "You have been here %s times before." % (NUMBER_WORDS[n] if n < NUMBER_WORDS.size() else str(n))


# --- Frame ------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_t += delta
	var reduced := bool(PerceptionSettings.get_value("reduced_motion"))
	var m := 0.35 if reduced else 1.0
	_drift_camera(m)
	_breath_phase += delta * TAU / 7.5
	ShaderGlobals.publish(&"psy_breath_phase", _breath_phase)
	ShaderGlobals.publish(&"psy_fx_breathe", 0.55 * m)
	_animate_title(delta)
	if state == State.MENU or state == State.SETTINGS:
		_next_blink -= delta
		if _next_blink <= 0.0:
			_next_blink = _rng.randf_range(8.0, 16.0)
			_idle_blink()
	_update_music_loop_fade()
	_apply_lids()


func _update_music_loop_fade() -> void:
	if not _music_started or state == State.LEAVING or not is_instance_valid(_music_player):
		return
	if not _music_player.playing or _music_fading_out or _music_player.stream == null:
		return
	var length := _music_player.stream.get_length()
	if length <= 0.5:
		return
	var fade_dur := minf(2.0, length * 0.4)
	var pos := _music_player.get_playback_position()
	if pos >= length - fade_dur:
		_music_fading_out = true
		_fade_music_to(-48.0, maxf(length - pos, 0.2))


## A slow push-in with a handheld, breathing sway.
func _drift_camera(m: float) -> void:
	var push := smoothstep(0.0, 40.0, _t) * 0.35
	var yaw := (sin(_t * 0.13) * 0.016 + sin(_t * 0.071 + 1.7) * 0.011) * m
	var pitch := (sin(_t * 0.11 + 0.4) * 0.007 + sin(_t * 0.23) * 0.003) * m
	var bob := Vector3(sin(_t * 0.09) * 0.04, sin(_t * 0.2 + 0.8) * 0.012, cos(_t * 0.07) * 0.03) * m
	var basis := _cam_base.basis * Basis.from_euler(Vector3(pitch, yaw, 0.0))
	camera.transform = Transform3D(basis, _cam_base.origin + _cam_base.basis * (bob + Vector3(0, 0, -push)))


func _animate_title(delta: float) -> void:
	var dist := 0.3 if bool(PerceptionSettings.get_value("reduced_distortion")) else 1.0
	_glitch -= delta
	if _glitch <= 0.0 and state != State.INTRO and _rng.randf() < delta * 0.2:
		_glitch = _rng.randf_range(0.06, 0.14)
		_glitch_off = _rng.randf_range(5.0, 12.0) * (1.0 if _rng.randf() < 0.5 else -1.0)
	var off := 1.8 + 0.9 * sin(_t * 0.9)
	if _glitch > 0.0:
		off += _glitch_off
	_ghost_r.position = Vector2(-off, 0.7 * sin(_t * 1.3)) * dist
	_ghost_c.position = Vector2(off, -0.7 * sin(_t * 1.1)) * dist
	var spacing := roundi(26.0 + 4.0 * sin(_t * 0.37))
	if _title_font.spacing_glyph != spacing:
		_title_font.spacing_glyph = spacing


func _idle_blink() -> void:
	var tw := create_tween()
	tw.tween_property(self, ^"_blink", 1.0, 0.11).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_interval(0.06)
	tw.tween_property(self, ^"_blink", 0.0, 0.28).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _set_lid_base(v: float) -> void:
	_lid_base = v


func _set_veil_fade(v: float) -> void:
	_veil.set_shader_parameter(&"fade", v)


func _apply_lids() -> void:
	var drowse := 0.0
	if state == State.MENU or state == State.SETTINGS:
		drowse = 0.035 * (1.0 + sin(_t * 0.43)) + 0.015 * sin(_t * 1.1)
	var c := clampf(maxf(_lid_base + drowse, _blink), 0.0, 1.0)
	_lids.set_shader_parameter(&"closure", c)


# --- Input & actions ----------------------------------------------------------------------

## Any key, click or button during the intro skips to the menu.
func _input(event: InputEvent) -> void:
	if state != State.INTRO:
		return
	if (event is InputEventKey or event is InputEventMouseButton or event is InputEventJoypadButton) \
			and event.is_pressed() and not event.is_echo():
		_skip_intro()
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if state == State.INTRO:
		return
	if state == State.SETTINGS and (event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"pause")):
		_close_settings()
		get_viewport().set_input_as_handled()
	elif state == State.MENU and get_viewport().gui_get_focus_owner() == null \
			and (event.is_action_pressed(&"ui_down") or event.is_action_pressed(&"ui_up")):
		_focus_item(0)
		get_viewport().set_input_as_handled()


func _on_item_focus() -> void:
	if state == State.MENU and not _mute_focus:
		_hover_sfx.pitch_scale = _rng.randf_range(0.92, 1.08)
		_hover_sfx.play()


func _on_wake() -> void:
	if state != State.MENU:
		return
	GameState.lucid_imagine_mode = false
	_begin_exit_to_game()


func _on_imagine() -> void:
	if state != State.MENU:
		return
	GameState.lucid_imagine_mode = true
	_begin_exit_to_game()


func _begin_exit_to_game() -> void:
	state = State.LEAVING
	_select_sfx.play()
	var focus := get_viewport().gui_get_focus_owner()
	if focus:
		focus.release_focus()
	_fade_music_out()
	var tw := create_tween().set_parallel()
	tw.tween_property(_ui, ^"modulate:a", 0.0, 1.1).set_trans(Tween.TRANS_SINE)
	tw.tween_method(_set_lid_base, _lid_base, 1.0, 1.7).set_delay(0.35).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_method(_set_veil_fade, 0.0, 0.6, 1.8).set_delay(0.3)
	tw.chain().tween_interval(0.6)
	tw.chain().tween_callback(_enter_game)


func _fade_music_out() -> void:
	_music_started = false
	if not is_instance_valid(_music_player):
		return
	if _music_tween and _music_tween.is_valid():
		_music_tween.kill()
	var p := _music_player
	if not p.is_inside_tree():
		p.queue_free()
		return
	var tw := p.create_tween()
	tw.tween_property(p, ^"volume_db", -60.0, maxf(music_tail, 0.5)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_callback(p.queue_free)


func _enter_game() -> void:
	MemoryStore.awaiting_wake = false
	get_tree().change_scene_to_file(GAME_SCENE)


func _open_settings() -> void:
	if state != State.MENU:
		return
	state = State.SETTINGS
	_settings.reset_transient()
	_settings_view.visible = true
	var tw := create_tween().set_parallel()
	tw.tween_property(_column, ^"modulate:a", 0.0, 0.35)
	tw.tween_property(_settings_view, ^"modulate:a", 1.0, 0.45).set_delay(0.1)
	tw.tween_method(_set_veil_fade, 0.0, 0.45, 0.5)
	tw.chain().tween_callback(_on_settings_opened)


func _on_settings_opened() -> void:
	_column.visible = false
	var first := _settings.find_children("*", "HSlider", true, false)
	if not first.is_empty():
		(first[0] as Control).grab_focus()


func _close_settings() -> void:
	if state != State.SETTINGS:
		return
	state = State.MENU
	_column.visible = true
	var tw := create_tween().set_parallel()
	tw.tween_property(_settings_view, ^"modulate:a", 0.0, 0.3)
	tw.tween_property(_column, ^"modulate:a", 1.0, 0.45).set_delay(0.1)
	tw.tween_method(_set_veil_fade, 0.45, 0.0, 0.5)
	tw.chain().tween_callback(_on_settings_closed)
	_focus_item(2)


func _on_settings_closed() -> void:
	_settings_view.visible = false


func _on_quit() -> void:
	if state != State.MENU:
		return
	state = State.LEAVING
	var tw := create_tween().set_parallel()
	tw.tween_property(_ui, ^"modulate:a", 0.0, 0.6)
	tw.tween_method(_set_lid_base, _lid_base, 1.0, 0.8).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	if is_instance_valid(_music_player):
		tw.tween_property(_music_player, ^"volume_db", -50.0, 0.9)
	tw.chain().tween_callback(get_tree().quit)


## Procedural headphones emblem for the opening card: draws a minimalist pair
## of over-ear headphones and animates left/right acoustic ripple arcs and a
## binaural waveform filament synced to the 3D audio test cues.
class HeadphonesEmblem extends Control:
	var _left: float = 0.0
	var _right: float = 0.0
	var _wave: float = 0.0
	var _phase: float = 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _process(delta: float) -> void:
		_phase += delta * 9.0
		if _left > 0.001 or _right > 0.001 or _wave > 0.001:
			queue_redraw()

	func pulse_left() -> void:
		var tw := create_tween()
		tw.tween_method(_set_left, 1.0, 0.0, 0.75).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	func pulse_right() -> void:
		var tw := create_tween()
		tw.tween_method(_set_right, 1.0, 0.0, 0.75).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	func pulse_whisper() -> void:
		var tw := create_tween()
		tw.tween_method(_set_wave, 0.0, 1.0, 0.25)
		tw.tween_method(_set_wave, 1.0, 0.0, 0.75).set_trans(Tween.TRANS_SINE)

	func _set_left(v: float) -> void:
		_left = v
		queue_redraw()

	func _set_right(v: float) -> void:
		_right = v
		queue_redraw()

	func _set_wave(v: float) -> void:
		_wave = v
		queue_redraw()

	func _draw() -> void:
		var c := size * 0.5 + Vector2(0.0, 8.0)
		var bone := Color(UiStyle.BONE, 0.88)
		var dim := Color(UiStyle.BONE_DIM, 0.45)
		var ember := UiStyle.EMBER

		# Headband arc
		draw_arc(c + Vector2(0.0, -4.0), 42.0, PI * 1.05, PI * 1.95, 48, bone, 2.0, true)
		draw_arc(c + Vector2(0.0, -4.0), 46.0, PI * 1.18, PI * 1.82, 36, dim, 1.0, true)

		# Left and right ear cups
		var lc := c + Vector2(-42.0, 8.0)
		var rc := c + Vector2(42.0, 8.0)
		var l_col := bone.lerp(ember, _left * 0.85)
		var r_col := bone.lerp(ember, _right * 0.85)
		draw_arc(lc, 13.0, PI * 0.5, PI * 1.5, 24, l_col, 2.2, true)
		draw_line(lc + Vector2(0.0, -13.0), lc + Vector2(0.0, 13.0), l_col, 2.2, true)
		draw_arc(rc, 13.0, -PI * 0.5, PI * 0.5, 24, r_col, 2.2, true)
		draw_line(rc + Vector2(0.0, -13.0), rc + Vector2(0.0, 13.0), r_col, 2.2, true)

		# Left acoustic ripple rings
		if _left > 0.01:
			var prog := 1.0 - _left
			for i in 3:
				var rad := 20.0 + prog * 34.0 + i * 11.0
				var a := _left * (1.0 - i * 0.28)
				draw_arc(lc, rad, PI * 0.72, PI * 1.28, 24, Color(ember, a), 1.5, true)

		# Right acoustic ripple rings
		if _right > 0.01:
			var prog := 1.0 - _right
			for i in 3:
				var rad := 20.0 + prog * 34.0 + i * 11.0
				var a := _right * (1.0 - i * 0.28)
				draw_arc(rc, rad, -PI * 0.28, PI * 0.28, 24, Color(ember, a), 1.5, true)

		# Binaural whisper filament between the ear cups
		if _wave > 0.01:
			var pts := PackedVector2Array()
			var steps := 32
			for i in steps + 1:
				var u := float(i) / float(steps)
				var x := lerpf(lc.x + 6.0, rc.x - 6.0, u)
				var env := sin(u * PI)
				var y := lc.y + sin(u * TAU * 2.5 - _phase) * 9.0 * env * _wave
				pts.append(Vector2(x, y))
			draw_polyline(pts, Color(ember, 0.75 * _wave), 1.4, true)


## One line of the title menu: a dim word that warms when chosen, pushed
## right by an ember hairline. Mouse hover and keyboard/pad focus are the same.
class MenuItem extends HBoxContainer:
	signal chosen

	var button: Button
	var _marker: Control
	var _lit: float = 0.0
	var _tw: Tween

	func _init(text: String, font_size: int) -> void:
		add_theme_constant_override(&"separation", 0)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_marker = Control.new()
		_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_marker.draw.connect(_draw_marker)
		add_child(_marker)
		button = Button.new()
		button.text = text
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.focus_mode = Control.FOCUS_ALL
		button.add_theme_font_override(&"font", UiStyle.serif())
		button.add_theme_font_size_override(&"font_size", font_size)
		button.add_theme_color_override(&"font_color", UiStyle.BONE_DIM)
		for c: StringName in [&"font_hover_color", &"font_focus_color", &"font_pressed_color", &"font_hover_pressed_color"]:
			button.add_theme_color_override(c, Color(1.0, 0.95, 0.86))
		button.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.75))
		button.add_theme_constant_override(&"outline_size", 5)
		var empty := StyleBoxEmpty.new()
		empty.content_margin_top = 4
		empty.content_margin_bottom = 4
		empty.content_margin_right = 24
		for s: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"focus", &"disabled"]:
			button.add_theme_stylebox_override(s, empty)
		button.mouse_entered.connect(button.grab_focus)
		button.focus_entered.connect(_light.bind(true))
		button.focus_exited.connect(_light.bind(false))
		button.pressed.connect(chosen.emit)
		add_child(button)

	func _light(on: bool) -> void:
		if _tw:
			_tw.kill()
		_tw = create_tween()
		_tw.tween_method(_set_lit, _lit, 1.0 if on else 0.0, 0.4 if on else 0.3) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	func _set_lit(v: float) -> void:
		_lit = v
		_marker.custom_minimum_size = Vector2(46.0 * v, 0)
		_marker.queue_redraw()

	func _draw_marker() -> void:
		if _lit <= 0.01:
			return
		var y := _marker.size.y * 0.5 + 2.0
		var end := maxf(0.0, _marker.size.x - 14.0)
		_marker.draw_line(Vector2(0, y), Vector2(end, y), Color(UiStyle.EMBER, 0.85 * _lit), 1.0, true)
		_marker.draw_circle(Vector2(end, y), 2.2, Color(1.0, 0.75, 0.55, _lit), true, -1.0, true)
