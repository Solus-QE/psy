class_name MemoryProceduralArt
extends RefCounted
## Pure-code procedural 3D signage (Label3D) and 2D artwork (ImageTexture)
## for compositional memory prefabs. Zero external assets required.

const TEX_SIZE := 128

static var _art_cache: Dictionary = {}


## Builds a crisp 3D sign / nameplate inside `parent` sized to `size` [w, h, d].
static func add_sign_text(parent: Node3D, text: String, pos: Vector3, rot_deg: Vector3,
		size: Vector3, part: Dictionary) -> Label3D:
	var holder := Node3D.new()
	holder.position = pos
	holder.rotation_degrees = rot_deg
	parent.add_child(holder)

	var col := MemorySpec.col(str(part.get("color", "")), Color(0.95, 0.90, 0.78))
	var emit_e := float(part.get("emission_energy", 0.0))
	var emit_col := MemorySpec.col(str(part.get("emission_color", "")), col)
	var bg_mat: Material
	if emit_e > 0.2:
		var smat := StandardMaterial3D.new()
		smat.albedo_color = Color(0.06, 0.07, 0.09)
		smat.roughness = 0.92
		bg_mat = smat
	else:
		bg_mat = MemoryMaterials.part_mat({
			"material": str(part.get("material", "dark_wood")),
			"color": "",
			"emission_energy": 0.0,
		})
	var backing_d := maxf(0.02, minf(size.z, 0.14))
	ProcGeo.box(holder, Vector3(size.x, size.y, backing_d), Vector3(0, 0, backing_d * 0.5), bg_mat)

	var clean_txt := text.strip_edges().left(80)
	var lbl := Label3D.new()
	lbl.text = clean_txt
	lbl.position = Vector3(0, 0, -0.022)
	lbl.rotation_degrees = Vector3(0, 180, 0)
	lbl.double_sided = false
	lbl.pixel_size = 0.004
	var base_fs := clampf(size.y * 110.0, 26.0, 88.0)
	if clean_txt.length() > 14:
		base_fs = minf(base_fs, clampf((size.x / 0.004) / maxf(float(clean_txt.length()) * 0.42, 6.0), 26.0, base_fs))
	lbl.font_size = maxi(24, int(round(base_fs)))
	lbl.width = maxf(180.0, size.x / maxf(lbl.pixel_size, 0.001) * 0.90)
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.modulate = emit_col if emit_e > 0.2 else col
	lbl.outline_modulate = Color(0.03, 0.03, 0.04, 0.95)
	lbl.outline_size = 10
	lbl.shaded = emit_e <= 0.2
	lbl.render_priority = 2
	holder.add_child(lbl)
	return lbl


## Builds a framed procedural canvas/poster/screen quad with a cached ImageTexture.
static func add_art_canvas(parent: Node3D, art_kind: String, pos: Vector3, rot_deg: Vector3,
		size: Vector3, part: Dictionary) -> MeshInstance3D:
	var holder := Node3D.new()
	holder.position = pos
	holder.rotation_degrees = rot_deg
	parent.add_child(holder)

	var backing_d := maxf(0.02, minf(size.z, 0.10))
	var frame_mat := MemoryMaterials.get_mat(str(part.get("material", "dark_wood")), "dark_wood")
	ProcGeo.box(holder, Vector3(size.x + 0.06, size.y + 0.06, backing_d), Vector3(0, 0, backing_d * 0.5), frame_mat)

	var c1 := MemorySpec.col(str(part.get("color", "")), Color(0.18, 0.28, 0.44))
	var c2 := MemorySpec.col(str(part.get("pattern_color", "")), Color(0.86, 0.62, 0.36))
	var emit_e := float(part.get("emission_energy", 0.0))
	var tex := _get_art_texture(art_kind, c1, c2)

	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.roughness = 0.45 if emit_e <= 0.1 else 0.15
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	if emit_e > 0.05:
		mat.emission_enabled = true
		mat.emission_texture = tex
		mat.emission = MemorySpec.col(str(part.get("emission_color", "")), Color.WHITE)
		mat.emission_energy_multiplier = minf(emit_e, 3.0)
	var quad_mi := ProcGeo.quad(holder, Vector2(size.x, size.y), Vector3(0, 0, -0.008), mat, Vector3(0, 180, 0))
	var headline := str(part.get("text", "")).strip_edges().left(48)
	if art_kind == "text_poster" and headline != "":
		var poster_lbl := Label3D.new()
		poster_lbl.text = headline
		poster_lbl.position = Vector3(0, size.y * 0.28, -0.015)
		poster_lbl.rotation_degrees = Vector3(0, 180, 0)
		poster_lbl.double_sided = false
		poster_lbl.pixel_size = 0.003
		poster_lbl.font_size = maxi(20, int(clampf(size.y * 65.0, 22.0, 56.0)))
		poster_lbl.width = maxf(140.0, size.x / maxf(poster_lbl.pixel_size, 0.001) * 0.86)
		poster_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		poster_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		poster_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		poster_lbl.modulate = c2.lightened(0.25)
		poster_lbl.outline_modulate = Color(0.05, 0.05, 0.06, 0.9)
		poster_lbl.outline_size = 6
		poster_lbl.shaded = emit_e <= 0.2
		poster_lbl.render_priority = 2
		holder.add_child(poster_lbl)
	return quad_mi


static func _get_art_texture(art_kind: String, c1: Color, c2: Color) -> ImageTexture:
	var key := "%s|%s|%s" % [art_kind, c1.to_html(false), c2.to_html(false)]
	if _art_cache.has(key):
		return _art_cache[key]
	var img := Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGB8)
	var bg := c1.darkened(0.45)
	for py in TEX_SIZE:
		var v := float(py) / float(TEX_SIZE - 1)
		for px in TEX_SIZE:
			var u := float(px) / float(TEX_SIZE - 1)
			img.set_pixel(px, py, _sample_art(art_kind, u, v, c1, c2, bg))
	var tex := ImageTexture.create_from_image(img)
	_art_cache[key] = tex
	return tex


static func _sample_art(kind: String, u: float, v: float, c1: Color, c2: Color, bg: Color) -> Color:
	var cx := u - 0.5
	var cy := v - 0.5
	var r := sqrt(cx * cx + cy * cy)
	match kind:
		"horizon":
			if v < 0.58:
				var sun := 1.0 - smoothstep(0.11, 0.14, Vector2(u - 0.5, v - 0.42).length())
				var sky := bg.lerp(c2 * 0.85, pow(v / 0.58, 1.4))
				return sky.lerp(c2.lightened(0.35), sun)
			var wave := sin(u * 26.0 + v * 12.0) * 0.04
			return c1.darkened(0.15 + wave + (v - 0.58) * 0.5)
		"grid":
			var gx := absf(fposmod(u * 10.0, 1.0) - 0.5)
			var gy := absf(fposmod(v * 10.0, 1.0) - 0.5)
			var line := 1.0 if (gx > 0.44 or gy > 0.44) else 0.0
			return bg.lerp(c2, line * 0.85)
		"radial":
			var ang := atan2(cy, cx)
			var rays := 0.5 + 0.5 * cos(ang * 12.0)
			var rings := 0.5 + 0.5 * sin(r * 38.0)
			return bg.lerp(c1, rays * 0.6).lerp(c2, rings * (1.0 - smoothstep(0.15, 0.55, r)))
		"waves":
			var band := sin(u * 12.0 + sin(v * 9.0) * 1.4) * 0.5 + 0.5
			var crest := smoothstep(0.76, 0.92, band)
			return bg.lerp(c1, band * 0.8).lerp(c2, crest)
		"stripes":
			var bar := 1.0 if int(floor((u + v * 0.35) * 9.0)) % 2 == 0 else 0.0
			return c1.lerp(c2, bar)
		"constellation":
			var sky_c := bg.lerp(c1 * 0.5, v)
			var h := fposmod(sin(floor(u * 18.0) * 12.9898 + floor(v * 18.0) * 78.233) * 43758.5, 1.0)
			if h > 0.965:
				return c2.lightened(0.4)
			return sky_c
		"portrait_silhouette":
			var head := Vector2(u - 0.5, (v - 0.32) * 0.85).length() < 0.14
			var torso := Vector2((u - 0.5) * 0.72, v - 0.75).length() < 0.28 and v > 0.44
			if head or torso:
				return Color(0.04, 0.04, 0.05)
			return bg.lerp(c2 * 0.5, 1.0 - smoothstep(0.15, 0.65, r))
		"cityscape":
			var sky_c := bg.lerp(c1 * 0.75, pow(clampf(v / 0.75, 0.0, 1.0), 1.3))
			var moon := 1.0 - smoothstep(0.06, 0.085, Vector2(u - 0.76, v - 0.22).length())
			sky_c = sky_c.lerp(c2.lightened(0.4), moon * 0.9)
			var col_idx := floorf(u * 13.0)
			var bh := 0.26 + 0.44 * fposmod(sin(col_idx * 41.7 + 3.1) * 4375.3, 1.0)
			if v > (1.0 - bh):
				var b_tone := c1.darkened(0.62)
				var wx := fposmod(u * 26.0, 1.0)
				var wy := fposmod(v * 34.0, 1.0)
				var win_hash := fposmod(sin(floorf(u * 26.0) * 19.3 + floorf(v * 34.0) * 73.1) * 9127.4, 1.0)
				if wx > 0.25 and wx < 0.75 and wy > 0.25 and wy < 0.72 and win_hash > 0.42:
					return c2.lightened(0.15)
				return b_tone
			return sky_c
		"botanical":
			var paper := Color(0.90, 0.86, 0.76).lerp(c1.lightened(0.55), 0.25)
			var border := absf(cx) > 0.43 or absf(cy) > 0.43
			if border:
				return c1.darkened(0.35)
			var stem := absf(cx - sin(v * 6.0) * 0.025) < 0.012 and v > 0.18 and v < 0.88
			var leaf_y := fposmod((v - 0.22) * 5.0, 1.0)
			var leaf_side := signf(cx)
			var in_leaf := absf(cx) > 0.015 and absf(cx) < 0.22 and absf(leaf_y - 0.5 - absf(cx) * 1.15) < 0.11 and v > 0.24 and v < 0.82
			var bloom := Vector2(u - 0.5, v - 0.20).length() < 0.085
			if bloom:
				return c2.lightened(0.2)
			if stem or in_leaf:
				return c1.darkened(0.25) if in_leaf and leaf_side > 0.0 else c1
			return paper
		"circuit_screen":
			var scr := bg.darkened(0.55)
			var gx := absf(fposmod(u * 8.0, 1.0) - 0.5)
			var gy := absf(fposmod(v * 8.0, 1.0) - 0.5)
			if gx > 0.47 or gy > 0.47:
				scr = scr.lerp(c1 * 0.5, 0.5)
			var frame_edge := absf(cx) > 0.45 or absf(cy) > 0.45
			if frame_edge:
				return c1.lightened(0.2)
			var wave_y := 0.42 + 0.16 * sin(u * 18.0) * cos(u * 5.0)
			if absf(v - wave_y) < 0.018:
				return c2.lightened(0.3)
			if v > 0.72 and v < 0.88:
				var bar_id := floorf(u * 10.0)
				var bar_h := 0.04 + 0.12 * fposmod(sin(bar_id * 17.3) * 1234.5, 1.0)
				if fposmod(u * 10.0, 1.0) > 0.2 and fposmod(u * 10.0, 1.0) < 0.8 and v > (0.88 - bar_h):
					return c1.lerp(c2, bar_id / 10.0)
			return scr
		"stained_rose":
			if r > 0.46:
				return Color(0.05, 0.05, 0.06)
			var ang := atan2(cy, cx)
			var sector := floorf((ang + PI) / (TAU / 12.0))
			var lead := absf(fposmod((ang + PI) / (TAU / 12.0), 1.0) - 0.5) > 0.44 or absf(r - 0.16) < 0.018 or absf(r - 0.32) < 0.018 or r > 0.43
			if lead:
				return Color(0.06, 0.06, 0.07)
			var jewel := c1.lerp(c2, 0.5 + 0.5 * sin(sector * 2.1 + r * 8.0))
			return jewel.lightened(0.25 if r < 0.16 else 0.05)
		"text_poster":
			var paper := c1.darkened(0.25)
			if v < 0.28:
				return c1.darkened(0.5)
			var disc := Vector2(u - 0.5, v - 0.54).length()
			if disc < 0.17:
				return c2
			if v > 0.78 and fposmod(v * 22.0, 1.0) < 0.35 and absf(cx) < 0.36:
				return c2.lightened(0.2)
			return paper
	return c1.lerp(c2, 0.5 + 0.5 * sin((u + v) * 8.0))


static func clear_cache() -> void:
	_art_cache.clear()
