class_name MemorySpec
extends RefCounted
## A validated, normalised memory scene specification.
##
## Only MemorySpecValidator creates these, so every field the builder reads is
## present and within range. `data` stays JSON-compatible (colours as
## "#rrggbb", vectors as arrays) so it can be saved to MemoryStore as is.

var data: Dictionary = {}
var warnings: PackedStringArray = []


## Validate untrusted input (JSON text or Dictionary). Returns the result; on
## success `result.spec` is wrapped by `MemorySpec.from_result(result)`.
static func parse(raw: Variant) -> MemoryValidationResult:
	return MemorySpecValidator.validate(raw)


static func from_result(res: MemoryValidationResult) -> MemorySpec:
	if not res.ok:
		return null
	var s := MemorySpec.new()
	s.data = res.spec
	s.warnings = res.warnings
	return s


func to_dict() -> Dictionary:
	return data.duplicate(true)


func to_json() -> String:
	return JSON.stringify(data, "\t", false)


# --- Typed accessors -----------------------------------------------------------

func title() -> String:
	return data.title


func layout_kind() -> String:
	return data.layout.kind


func is_interior() -> bool:
	return MemorySchema.is_interior(layout_kind())


func size() -> Vector3:
	return vec3(data.layout.size)


func objects() -> Array:
	return data.objects


func total_instances() -> int:
	var n := 0
	for o: Dictionary in data.objects:
		n += int(o.count)
	return n


func count_of_kind(kind: String) -> int:
	var n := 0
	for o: Dictionary in data.objects:
		if o.kind == kind:
			n += int(o.count)
	return n


## "#rrggbb" -> Color, or `fallback` when unset.
static func col(v: Variant, fallback: Color = Color.WHITE) -> Color:
	if v is String and (v as String).length() == 7:
		return Color.html(v)
	return fallback


static func has_col(v: Variant) -> bool:
	return v is String and (v as String).length() == 7


static func vec3(v: Variant, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	if v is Array and (v as Array).size() == 3:
		return Vector3(v[0], v[1], v[2])
	return fallback


static func has_vec(v: Variant) -> bool:
	return v is Array and not (v as Array).is_empty()
