class_name SurfaceShaderEffect
extends MemoryInstabilityEffect
## Publishes the global uniforms every memory surface (memory_surface.gdshader)
## reads:
##   psy_memory_instability  faces shear, colours drift toward a bleached sepia
##                           and, past half instability, holes dissolve
##   psy_memory_blur         textures lose clarity (the "blur" channel)
##   psy_memory_deform       architecture sags and bends (the "deform" channel)
##   psy_memory_persistence  afterimage strength (the "persistence" channel)
## psy_memory_merge / psy_merge_origin are published by RoomMergeEffect.

## Last value written to psy_memory_instability (readable without querying the renderer).
var published: float = 0.0
var published_blur: float = 0.0
var published_deform: float = 0.0


func effect_id() -> String:
	return "surface"


func apply(level: float, _delta: float) -> void:
	published = strength(level)
	var inst := world.instability
	published_blur = clampf(inst.channel("blur") * weight, 0.0, 1.0) * PerceptionSettings.distortion_scale()
	published_deform = clampf(inst.channel("deform") * weight, 0.0, 1.0) * PerceptionSettings.motion_scale()
	if not world.is_inside_tree():
		return # adjusted from outside (dev panel): publish once the player is inside
	ShaderGlobals.publish(MemoryInstability.GLOBAL_UNIFORM, published)
	ShaderGlobals.publish(&"psy_memory_blur", published_blur)
	ShaderGlobals.publish(&"psy_memory_deform", published_deform)
	ShaderGlobals.publish(&"psy_memory_persistence", inst.channel("persistence"))


func suspend() -> void:
	published = 0.0
	published_blur = 0.0
	published_deform = 0.0
	for g: StringName in MemoryInstability.MEMORY_GLOBALS:
		ShaderGlobals.publish(g, 0.0)
