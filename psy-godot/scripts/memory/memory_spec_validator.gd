class_name MemorySpecValidator
extends RefCounted
## Validates and normalises an untrusted memory specification against
## MemorySchema. Accepts JSON text or an already-parsed Dictionary.
##
## Fatal (ok = false): unparsable JSON, oversized input, non-object root,
## unsupported schema_version. Everything else is repaired with a warning:
## wrong types fall back to defaults, numbers are clamped, unknown enum values
## are mapped through aliases or replaced, unknown keys are ignored, strings
## are truncated, budgets are enforced. The output only ever contains
## JSON-compatible values that MemoryWorldBuilder knows how to read.


static func validate_text(text: String) -> MemoryValidationResult:
	var res := MemoryValidationResult.new()
	if text.to_utf8_buffer().size() > MemorySchema.MAX_JSON_BYTES:
		res.error("Specification is larger than %d bytes." % MemorySchema.MAX_JSON_BYTES)
		return res
	var json := JSON.new()
	var err := json.parse(text)
	if err != OK:
		# LLMs sometimes wrap JSON in prose or code fences; try the outermost object.
		var a := text.find("{")
		var b := text.rfind("}")
		var recovered := false
		if a >= 0 and b > a:
			var inner := JSON.new()
			if inner.parse(text.substr(a, b - a + 1)) == OK:
				json = inner
				recovered = true
				res.warn("Extracted the JSON object from surrounding text.")
		if not recovered:
			res.error("JSON parse error at line %d: %s" % [json.get_error_line(), json.get_error_message()])
			return res
	return _validate_into(json.data, res)


static func validate(raw: Variant) -> MemoryValidationResult:
	if raw is String:
		return validate_text(raw)
	return _validate_into(raw, MemoryValidationResult.new())


static func _validate_into(raw: Variant, res: MemoryValidationResult) -> MemoryValidationResult:
	if not raw is Dictionary:
		res.error("The specification root must be a JSON object, got %s." % type_string(typeof(raw)))
		return res
	var d: Dictionary = raw
	if not d.has("schema_version"):
		res.warn("schema_version missing; assuming %d." % MemorySchema.VERSION)
	else:
		var v: Variant = d.schema_version
		if not (v is int or v is float) or int(v) < MemorySchema.MIN_VERSION or int(v) > MemorySchema.VERSION or (v is float and is_nan(v)):
			res.error("Unsupported schema_version %s (expected %d..%d)." % [str(v), MemorySchema.MIN_VERSION, MemorySchema.VERSION])
			return res
	var spec: Dictionary = _norm(MemorySchema.root(), _infer_missing(d, res), "", res)
	_semantic_pass(spec, res)
	res.spec = spec
	res.ok = res.errors.is_empty()
	return res


# --- Generic walker -------------------------------------------------------------

static func _norm(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult) -> Variant:
	match String(f.type):
		"object": return _norm_object(f, v, path, res)
		"array": return _norm_array(f, v, path, res)
		"enum_array": return _norm_enum_array(f, v, path, res)
		"enum": return _norm_enum(f, v, path, res)
		"float": return _norm_number(f, v, path, res, false)
		"int": return _norm_number(f, v, path, res, true)
		"bool": return _norm_bool(f, v, path, res)
		"string": return _norm_string(f, v, path, res)
		"color": return _norm_color(f, v, path, res)
		"vec": return _norm_vec(f, v, path, res)
	return null


static func _norm_object(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult) -> Dictionary:
	var src: Dictionary = {}
	if v is Dictionary:
		src = v
	elif v != null:
		res.warn("%s: expected an object, got %s; using defaults." % [_p(path), type_string(typeof(v))])
	var out := {}
	var fields: Dictionary = f.fields
	for k: String in fields:
		out[k] = _norm(fields[k], src.get(k), _join(path, k), res)
	for k in src:
		if not fields.has(str(k)):
			res.warn("%s: unknown field '%s' ignored." % [_p(path), str(k).left(40)])
	return out


static func _norm_array(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult) -> Array:
	var out: Array = []
	if v == null:
		return out
	if not v is Array:
		res.warn("%s: expected an array; ignored." % _p(path))
		return out
	var arr: Array = v
	if arr.size() > f.max_items:
		res.warn("%s: %d entries, only the first %d are used." % [_p(path), arr.size(), f.max_items])
	for i in mini(arr.size(), f.max_items):
		var item: Variant = _norm(f.items, arr[i], "%s[%d]" % [path, i], res)
		if item is Dictionary and (item as Dictionary).get("kind", "x") == "":
			res.warn("%s[%d]: dropped (missing or unknown kind)." % [path, i])
			continue
		out.append(item)
	return out


static func _norm_enum_array(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult) -> Array:
	var out: Array = []
	if v == null:
		return out
	var items: Array = v if v is Array else [v]
	for item in items:
		var e := _match_enum(item, f.values, "")
		if e == "":
			res.warn("%s: unknown value '%s' ignored." % [_p(path), str(item).left(40)])
		elif not e in out and out.size() < f.max_items:
			out.append(e)
	return out


static func _norm_enum(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult) -> String:
	if v == null:
		return f.default
	var e := _match_enum(v, f.values, f.aliases)
	if e == "":
		if f.default == "":
			res.warn("%s: unknown value '%s'." % [_p(path), str(v).left(40)])
		else:
			res.warn("%s: unknown value '%s', using '%s'." % [_p(path), str(v).left(40), f.default])
		return f.default
	return e


static func _match_enum(v: Variant, values: Array, alias_group: String) -> String:
	if not v is String and not v is StringName:
		return ""
	var s := String(v).strip_edges().to_lower().replace(" ", "_").replace("-", "_")
	if s in values:
		return s
	var aliases: Dictionary = MemorySchema.ALIASES.get(alias_group, {})
	if aliases.has(s):
		return aliases[s]
	if s.ends_with("es") and s.left(-2) in values:
		return s.left(-2)
	if s.ends_with("s") and s.left(-1) in values:
		return s.left(-1)
	if s.ends_with("s") and aliases.has(s.left(-1)):
		return aliases[s.left(-1)]
	return ""


static func _norm_number(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult, as_int: bool) -> Variant:
	var x: float
	if v == null:
		return f.default
	if v is bool:
		res.warn("%s: expected a number, got a boolean; using default." % _p(path))
		return f.default
	if v is int or v is float:
		x = float(v)
	elif v is String and (v as String).is_valid_float():
		x = (v as String).to_float()
		res.warn("%s: number given as text." % _p(path))
	else:
		res.warn("%s: expected a number; using default." % _p(path))
		return f.default
	if is_nan(x) or is_inf(x):
		res.warn("%s: not a finite number; using default." % _p(path))
		return f.default
	var c := clampf(x, float(f.min), float(f.max))
	if not is_equal_approx(c, x):
		res.warn("%s: %s clamped to %s." % [_p(path), str(snappedf(x, 0.001)), str(snappedf(c, 0.001))])
	if as_int:
		return int(round(c))
	return c


static func _norm_bool(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult) -> bool:
	if v == null:
		return f.default
	if v is bool:
		return v
	if v is String:
		var s := (v as String).to_lower()
		if s in ["true", "yes", "1"]:
			return true
		if s in ["false", "no", "0"]:
			return false
	if v is int or v is float:
		return float(v) != 0.0
	res.warn("%s: expected true/false; using default." % _p(path))
	return f.default


static func _norm_string(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult) -> String:
	if v == null:
		return f.default
	if not v is String:
		res.warn("%s: expected text; using default." % _p(path))
		return f.default
	var src: String = v
	# Cut before sanitising so hostile megabyte strings cost nothing.
	var s := _sanitize(src.left(f.max_len * 2))
	if src.length() > f.max_len * 2 or s.length() > f.max_len:
		res.warn("%s: text truncated to %d characters." % [_p(path), f.max_len])
		s = s.left(f.max_len)
	return s


## Drops control characters (keeps newlines).
static func _sanitize(s: String) -> String:
	var parts := PackedStringArray()
	for i in s.length():
		var c := s.unicode_at(i)
		if c == 10 or c >= 32 and c != 127:
			parts.append(char(c))
	return "".join(parts).strip_edges()


static func _norm_color(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult) -> String:
	if v == null or (v is String and (v as String).strip_edges() == ""):
		return f.default
	if v is String:
		var s := (v as String).strip_edges()
		if not s.begins_with("#"):
			s = "#" + s
		if s.length() == 7 and s.substr(1).is_valid_hex_number():
			return s.to_lower()
		if Color.html_is_valid(s):
			return "#" + Color.html(s).to_html(false)
		# Named colours ("crimson", "white"...).
		var named := Color.from_string(String(v).strip_edges(), Color(0, 0, 0, 0))
		if named.a > 0.0:
			return "#" + named.to_html(false)
	elif v is Array and (v as Array).size() >= 3:
		var a: Array = v
		var ok := true
		for i in 3:
			ok = ok and (a[i] is float or a[i] is int) and not is_nan(float(a[i]))
		if ok:
			var scale := 255.0 if (float(a[0]) > 1.0 or float(a[1]) > 1.0 or float(a[2]) > 1.0) else 1.0
			return "#" + Color(clampf(a[0] / scale, 0, 1), clampf(a[1] / scale, 0, 1), clampf(a[2] / scale, 0, 1)).to_html(false)
	res.warn("%s: invalid colour '%s' ignored." % [_p(path), str(v).left(40)])
	return f.default


static func _norm_vec(f: Dictionary, v: Variant, path: String, res: MemoryValidationResult) -> Array:
	if v == null:
		return f.default.duplicate()
	var src: Array = []
	if v is Array:
		src = v
	elif v is Dictionary:
		for k in ["x", "y", "z"].slice(0, f.n):
			src.append((v as Dictionary).get(k, 0.0))
	if src.size() != f.n:
		res.warn("%s: expected %d numbers; ignored." % [_p(path), f.n])
		return f.default.duplicate()
	var out: Array = []
	var clamped := false
	for i in f.n:
		var x: Variant = src[i]
		if not (x is float or x is int) or x is bool or is_nan(float(x)) or is_inf(float(x)):
			res.warn("%s: component %d is not a number; ignored." % [_p(path), i])
			return f.default.duplicate()
		var c := clampf(float(x), float(f.min[i]), float(f.max[i]))
		clamped = clamped or not is_equal_approx(c, float(x))
		out.append(c)
	if clamped:
		res.warn("%s: clamped into range." % _p(path))
	return out


# --- Intent recovery (needs the raw input, where "omitted" is still visible) --------

## Fills fields whose absence the defaults would misread. Works on a shallow copy;
## the generic walker still type-checks everything afterwards.
static func _infer_missing(d: Dictionary, res: MemoryValidationResult) -> Dictionary:
	var out := d.duplicate()
	# Objects with a position but no placement mean "put it here", not "scatter".
	if out.get("objects") is Array:
		var objs: Array = []
		for i in (out.objects as Array).size():
			var o: Variant = out.objects[i]
			if o is Dictionary and o.has("position") and not o.has("placement") and o.position is Array and not (o.position as Array).is_empty():
				o = (o as Dictionary).duplicate()
				o.placement = "explicit"
			objs.append(o)
		out.objects = objs
	# A missing layout kind defaults to an open field, which is wrong for a small
	# space or one that was given walls and a roof.
	var layout: Variant = out.get("layout")
	if layout is Dictionary and not (layout as Dictionary).has("kind"):
		var arch: Variant = out.get("architecture")
		var roofed: bool = arch is Dictionary and (arch.get("roof") is Dictionary and str(arch.roof.get("kind", "")) not in ["", "none"] or arch.has("wall_material") or arch.has("windows"))
		var size: Variant = layout.get("size")
		var small: bool = size is Array and size.size() == 3 and (size[0] is float or size[0] is int) and (size[2] is float or size[2] is int) and maxf(float(size[0]), float(size[2])) <= 24.0
		var kind := "room" if roofed or small else "field"
		res.warn("layout.kind missing; using '%s'." % kind)
		layout = (layout as Dictionary).duplicate()
		layout.kind = kind
		out.layout = layout
	# Weather explicitly falling "through the roof" of an interior needs holes.
	var weather: Variant = out.get("weather")
	layout = out.get("layout")
	if weather is Dictionary and weather.get("through_roof") == true and str(weather.get("kind", "none")) != "none" \
			and layout is Dictionary and str(layout.get("kind", "")) in MemorySchema.INTERIOR_LAYOUTS and str(layout.get("kind")) != "cave":
		var arch: Dictionary = out.get("architecture") if out.get("architecture") is Dictionary else {}
		var roof: Dictionary = arch.get("roof") if arch.get("roof") is Dictionary else {}
		var holes: Variant = roof.get("holes", 0.0)
		if str(roof.get("kind", "")) != "broken" and not ((holes is float or holes is int) and float(holes) > 0.0):
			res.warn("weather falls through the roof, but the roof has no holes; using a broken roof.")
			roof = roof.duplicate()
			roof.kind = "broken"
			roof.holes = 0.35
			arch = arch.duplicate()
			arch.roof = roof
			out.architecture = arch
	return out


# --- Cross-field rules ----------------------------------------------------------

static func _semantic_pass(spec: Dictionary, res: MemoryValidationResult) -> void:
	var layout: Dictionary = spec.layout
	var has_zones: bool = layout.has("zones") and layout.zones is Array and not (layout.zones as Array).is_empty()
	var interior := MemorySchema.is_interior(layout.kind)
	if (layout.size as Array).is_empty():
		layout.size = MemorySchema.default_size(layout.kind)
	if interior and not has_zones and layout.terrain != "flat":
		res.warn("layout.terrain: interiors are flat; '%s' ignored." % layout.terrain)
		layout.terrain = "flat"

	# Validate multi-zone architectural blocks (if present).
	var zone_map: Dictionary = {}
	if has_zones:
		var valid_zones: Array = []
		for zi in (layout.zones as Array).size():
			var z: Dictionary = layout.zones[zi]
			var zid := str(z.get("id", "")).strip_edges()
			if zid == "":
				zid = "zone_%d" % zi
				z.id = zid
			if zone_map.has(zid):
				res.warn("layout.zones[%d]: duplicate zone id '%s' ignored." % [zi, zid])
				continue
			zone_map[zid] = z
			valid_zones.append(z)
		layout.zones = valid_zones
		var min_x := INF
		var max_x := -INF
		var min_z := INF
		var max_z := -INF
		var max_h := 3.6
		var any_open := false
		for z: Dictionary in valid_zones:
			if bool(z.open_sky) or z.roof_kind == "open":
				any_open = true
			var zc: Array = z.center
			var zs: Array = z.size
			min_x = minf(min_x, float(zc[0]) - float(zs[0]) * 0.5)
			max_x = maxf(max_x, float(zc[0]) + float(zs[0]) * 0.5)
			min_z = minf(min_z, float(zc[2]) - float(zs[2]) * 0.5)
			max_z = maxf(max_z, float(zc[2]) + float(zs[2]) * 0.5)
			max_h = maxf(max_h, float(zc[1]) + float(zs[1]))
			var good_portals: Array = []
			for pt: Dictionary in z.portals:
				var tz := str(pt.get("to_zone", ""))
				if tz == "" or tz == z.id or not zone_map.has(tz):
					res.warn("zone '%s': portal to unknown/self zone '%s' ignored." % [z.id, tz])
					continue
				good_portals.append(pt)
			z.portals = good_portals
		if not valid_zones.is_empty():
			var req_w := maxf(absf(min_x), absf(max_x)) * 2.0 + 2.0
			var req_d := maxf(absf(min_z), absf(max_z)) * 2.0 + 2.0
			var cur_sz: Array = layout.size
			layout.size = [
				clampf(maxf(float(cur_sz[0]), req_w), 3.0, 120.0),
				clampf(maxf(float(cur_sz[1]), max_h), 2.5, 40.0),
				clampf(maxf(float(cur_sz[2]), req_d), 6.0, 120.0),
			]
		if any_open and interior:
			layout.kind = "courtyard"
			interior = false

	var roof: Dictionary = spec.architecture.roof
	if not interior and not has_zones and roof.kind != "none":
		# Exteriors are open to the sky; the default "flat" is silently dropped.
		if roof.kind != "flat":
			res.warn("architecture.roof: exteriors have no roof; '%s' ignored." % roof.kind)
		roof.kind = "none"
		roof.holes = 0.0
	if roof.kind == "broken" and roof.holes <= 0.0:
		roof.holes = 0.35
	if layout.kind == "cave":
		roof.kind = "none"
	if spec.architecture.columns.rows > 0 and not layout.kind in ["hall", "courtyard", "corridor", "room"]:
		res.warn("architecture.columns: ignored for layout '%s'." % layout.kind)
		spec.architecture.columns.rows = 0

	if spec.seed == 0:
		spec.seed = absi(hash(str(spec.title) + str(spec.source_description))) % 2147483646 + 1

	# Validate custom compositional prefabs.
	var prefab_map: Dictionary = {}
	var valid_prefabs: Array = []
	for pi in (spec.prefabs as Array).size():
		var pf: Dictionary = spec.prefabs[pi]
		var pid := str(pf.get("id", "")).strip_edges()
		if pid == "" or (pf.parts as Array).is_empty():
			res.warn("prefabs[%d]: missing id or parts; skipped." % pi)
			continue
		if prefab_map.has(pid):
			res.warn("prefabs[%d]: duplicate id '%s' ignored." % [pi, pid])
			continue
		pf.id = pid
		prefab_map[pid] = pf
		valid_prefabs.append(pf)
	spec.prefabs = valid_prefabs

	# First object pass: normalize custom/asset refs, core uniqueness, and index object IDs.
	var kept_objects: Array = []
	var obj_ids: Dictionary = {}
	var core_claimed := false
	for i in (spec.objects as Array).size():
		var o: Dictionary = spec.objects[i]
		var p := "objects[%d]" % i
		if o.kind == "asset" or str(o.asset) != "":
			var raw_aid := str(o.asset) if str(o.asset) != "" else str(o.name)
			var aid := MemoryAssetCatalog.resolve_id(raw_aid)
			if o.kind == "asset" and aid == "":
				res.warn("%s: unknown catalog asset '%s'; dropped." % [p, raw_aid])
				continue
			o.asset = aid
			if aid != "":
				var meta := MemoryAssetCatalog.get_entry(aid)
				var ma := str(meta.get("anchor", "floor"))
				if o.anchor == "floor" and ma in ["wall", "ceiling"]:
					o.anchor = ma
		if o.id != "":
			obj_ids[o.id] = o
		if o.zone != "" and not zone_map.is_empty() and not zone_map.has(o.zone):
			res.warn("%s: unknown zone '%s'; placing globally." % [p, o.zone])
			o.zone = ""
		if o.kind == "custom" and not prefab_map.has(o.prefab):
			res.warn("%s: custom prefab '%s' not found; falling back to 'display_case'." % [p, o.prefab])
			o.kind = "display_case"
			o.prefab = ""
		if bool(o.memory_core):
			if core_claimed:
				res.warn("%s: duplicate memory_core ignored (only one per memory)." % p)
				o.memory_core = false
			else:
				core_claimed = true
				if o.interaction.type == "none":
					o.interaction.type = "inspect"
		kept_objects.append(o)
	spec.objects = kept_objects

	var total := 0
	for i in (spec.objects as Array).size():
		var o: Dictionary = spec.objects[i]
		var p := "objects[%d]" % i
		if o.placement == "explicit" and (o.position as Array).is_empty() and o.anchor == "floor":
			res.warn("%s: placement 'explicit' without a position; scattering instead." % p)
			o.placement = "scatter"
		if o.anchor in ["on_object", "around_object", "hanging"]:
			if o.target_id == "" or o.target_id == o.id or not obj_ids.has(o.target_id) or _creates_anchor_cycle(o.id, o.target_id, obj_ids):
				res.warn("%s: anchor '%s' missing or cyclic target_id '%s'; placing on floor." % [p, o.anchor, o.target_id])
				o.anchor = "floor"
				o.target_id = ""
		if "watch_player" in o.behaviors and "slow_turn" in o.behaviors:
			res.warn("%s: slow_turn dropped; watch_player only moves while unseen." % p)
			o.behaviors.erase("slow_turn")
		var it: Dictionary = o.interaction
		var pf: Dictionary = prefab_map.get(o.prefab, {}) if o.prefab != "" else {}
		var prefab_lights: bool = not pf.is_empty() and _prefab_has_lights(pf)
		var asset_id := str(o.asset) if str(o.asset) != "" else MemoryAssetCatalog.upgrade_id_for_kind(o.kind, o)
		var asset_lights: bool = asset_id != "" and MemoryAssetCatalog.get_entry(asset_id).has("light")
		if it.type == "toggle_light" and not o.kind in MemorySchema.LIGHT_OBJECT_KINDS and not prefab_lights and not asset_lights:
			res.warn("%s: toggle_light needs a light object (%s); using inspect." % [p, o.kind])
			it.type = "inspect"
		var prefab_openable: bool = not pf.is_empty() and bool(pf.get("openable", false))
		if it.type == "open" and not o.kind in MemorySchema.OPENABLE_KINDS and not prefab_openable:
			res.warn("%s: open is only supported on %s or openable custom prefabs; using inspect." % [p, ", ".join(MemorySchema.OPENABLE_KINDS)])
			it.type = "inspect"
		if it.type == "sound" and it.sound == "none":
			it.sound = "drone"
		total += int(o.count)
	if total > MemorySchema.MAX_TOTAL_INSTANCES:
		var factor := float(MemorySchema.MAX_TOTAL_INSTANCES) / total
		res.warn("objects: %d instances requested, scaled down to fit the budget of %d." % [total, MemorySchema.MAX_TOTAL_INSTANCES])
		for o: Dictionary in spec.objects:
			o.count = maxi(1, floori(o.count * factor))


static func _prefab_has_lights(pf: Dictionary) -> bool:
	for pt: Dictionary in pf.get("parts", []):
		if bool(pt.get("is_light", false)) or float(pt.get("emission_energy", 0.0)) >= 0.8 or str(pt.get("material", "")) == "neon":
			return true
	return false


static func _creates_anchor_cycle(root_id: String, next_id: String, obj_ids: Dictionary) -> bool:
	if root_id == "":
		return false
	var cur := next_id
	var seen := {root_id: true}
	var guard := 0
	while cur != "" and guard < 16:
		if seen.has(cur):
			return true
		seen[cur] = true
		var parent_obj: Dictionary = obj_ids.get(cur, {})
		cur = str(parent_obj.get("target_id", ""))
		guard += 1
	return false


static func _join(path: String, k: String) -> String:
	return k if path == "" else path + "." + k


static func _p(path: String) -> String:
	return path if path != "" else "(root)"
