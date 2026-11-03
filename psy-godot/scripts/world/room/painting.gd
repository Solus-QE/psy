@tool
class_name Painting
extends ProcProp
## Framed oil painting hung on a wall. Local: the canvas faces +Z.

enum Kind { LANDSCAPE, PORTRAIT }

@export var kind: Kind = Kind.LANDSCAPE:
	set(v):
		kind = v
		if is_inside_tree():
			rebuild()
@export var canvas_size: Vector2 = Vector2(1.0, 0.7):
	set(v):
		canvas_size = v
		if is_inside_tree():
			rebuild()


func _build(r: Node3D) -> void:
	var frame := MatLib.get_mat(&"gold")
	var fw := 0.07
	var w := canvas_size.x
	var h := canvas_size.y
	ProcGeo.box(r, Vector3(w, h, 0.02), Vector3(0, 0, 0.01), MatLib.get_mat(&"soot"))
	ProcGeo.box(r, Vector3(w + fw * 2.0, fw, 0.05), Vector3(0, h * 0.5 + fw * 0.5, 0.025), frame)
	ProcGeo.box(r, Vector3(w + fw * 2.0, fw, 0.05), Vector3(0, -h * 0.5 - fw * 0.5, 0.025), frame)
	ProcGeo.box(r, Vector3(fw, h, 0.05), Vector3(w * 0.5 + fw * 0.5, 0, 0.025), frame)
	ProcGeo.box(r, Vector3(fw, h, 0.05), Vector3(-w * 0.5 - fw * 0.5, 0, 0.025), frame)
	var mat := MatLib.get_mat(&"painting_landscape" if kind == Kind.LANDSCAPE else &"painting_portrait")
	ProcGeo.quad(r, canvas_size, Vector3(0, 0, 0.022), mat)
	if kind == Kind.LANDSCAPE:
		var it := add_interactable(r, Vector3(w, h, 0.1), Vector3(0, 0, 0.06), "Study the painting",
				"Open grassland under a storm. There is a figure on the horizon.",
				"The figure in the painting is closer than it was.")
		if it:
			# MemorySystem turns this into the way into a generated memory.
			it.add_to_group(&"memory_portal")
	else:
		add_interactable(r, Vector3(w, h, 0.1), Vector3(0, 0, 0.06), "Study the portrait",
				"A portrait. The face has been scraped away.",
				"It has eyes now. They follow the window, not you.")
