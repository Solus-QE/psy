class_name ViewUtil
extends RefCounted
## "Is the player looking at this?" for systems that change things only while
## they are unobserved (the desk city, the Imagined City's districts).
## A cone test from the camera; nothing checks whether something is in the way.


## True when `point` is within `max_dist` of the camera and inside the cone
## whose half-angle has cosine `cos_limit` around the view direction.
static func is_seen(cam: Camera3D, point: Vector3, cos_limit: float, max_dist: float) -> bool:
	if cam == null or not cam.is_inside_tree():
		return false
	var to := point - cam.global_position
	var d := to.length()
	if d > max_dist:
		return false
	if d < 0.001:
		return true
	return (to / d).dot(-cam.global_transform.basis.z) > cos_limit
