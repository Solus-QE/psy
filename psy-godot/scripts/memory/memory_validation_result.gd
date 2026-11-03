class_name MemoryValidationResult
extends RefCounted
## Outcome of MemorySpecValidator.validate(). `ok` is false only for fatal
## problems; recoverable problems are fixed and reported as warnings.

var ok: bool = false
var errors: PackedStringArray = []
var warnings: PackedStringArray = []
## Normalised, JSON-compatible specification (empty when not ok).
var spec: Dictionary = {}
var _suppressed: int = 0


func error(msg: String) -> void:
	errors.append(msg)


func warn(msg: String) -> void:
	if warnings.size() >= MemorySchema.MAX_WARNINGS:
		_suppressed += 1
		return
	warnings.append(msg)


func suppressed_warnings() -> int:
	return _suppressed


func summary() -> String:
	var lines := PackedStringArray()
	lines.append("valid" if ok else "INVALID")
	for e in errors:
		lines.append("error: " + e)
	for w in warnings:
		lines.append("warning: " + w)
	if _suppressed > 0:
		lines.append("(%d more warnings suppressed)" % _suppressed)
	return "\n".join(lines)
