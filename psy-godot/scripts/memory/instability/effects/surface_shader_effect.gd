class_name SurfaceShaderEffect
extends MemoryInstabilityEffect
## Publishes the psy_memory_instability global uniform that every memory
## surface (memory_surface.gdshader) reads: faces shear, colours drift toward
## a bleached sepia and, past half instability, holes dissolve into the world.


## Last value written to the global uniform (readable without querying the renderer).
var published: float = 0.0


func effect_id() -> String:
	return "surface"


func apply(level: float, _delta: float) -> void:
	published = strength(level)
	RenderingServer.global_shader_parameter_set(MemoryInstability.GLOBAL_UNIFORM, published)


func suspend() -> void:
	published = 0.0
	RenderingServer.global_shader_parameter_set(MemoryInstability.GLOBAL_UNIFORM, 0.0)
