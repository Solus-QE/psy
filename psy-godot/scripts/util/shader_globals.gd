class_name ShaderGlobals
extends RefCounted
## Thin wrapper around the global shader uniforms (project.godot
## [shader_globals]). Every write goes through publish(), which also keeps the
## last value on the CPU: reading it back from the renderer is slow and only
## meant for the editor, and impossible in headless runs. Tests, the debug
## overlay and the dev panel read value() instead.

static var values: Dictionary = {}


static func publish(name: StringName, value: Variant) -> void:
	values[name] = value
	RenderingServer.global_shader_parameter_set(name, value)


## Last published value, or `default` if this session never published it.
static func value(name: StringName, default: Variant = null) -> Variant:
	return values.get(name, default)
