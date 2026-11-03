class_name InteractionRay
extends RayCast3D
## Finds the Interactable under the crosshair. World geometry (layer 1) blocks
## the ray so objects cannot be used through walls.

var current: Interactable


func _ready() -> void:
	collide_with_areas = true
	collide_with_bodies = true
	collision_mask = 1 | Interactable.LAYER
	if owner is CollisionObject3D:
		add_exception(owner as CollisionObject3D)


func _physics_process(_delta: float) -> void:
	var hit := get_collider() if is_colliding() else null
	current = hit as Interactable if (hit is Interactable and (hit as Interactable).enabled) else null


func get_prompt() -> String:
	return ("[E] " + current.get_prompt()) if current else ""


func try_interact(by: Node) -> bool:
	if current == null:
		return false
	current.interact(by)
	return true
