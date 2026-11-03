class_name Player
extends CharacterBody3D
## First-person controller: WASD, mouse look, gravity, collisions, interaction
## and the wristwatch. Visual modifiers (fov_offset, shake_offset) are written
## by the PerceptionDirector; the player itself knows nothing about effects.

signal prompt_changed(text: String)

@export var walk_speed: float = 2.4
@export var sprint_speed: float = 4.2
@export var acceleration: float = 10.0
@export var air_control: float = 2.0
@export var jump_velocity: float = 3.6
@export var mouse_sensitivity: float = 0.0022
@export var base_fov: float = 72.0
@export var head_bob_amount: float = 0.025

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var interaction_ray: InteractionRay = $Head/Camera3D/InteractionRay
@onready var wristwatch: Wristwatch = $Head/Camera3D/Wristwatch

## Movement can be disabled (waking, cutscenes) independently of looking.
var movement_enabled: bool = true
var look_enabled: bool = true
## Written each frame by the PerceptionDirector.
var fov_offset: float = 0.0
var shake_offset: Vector3 = Vector3.ZERO

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var _bob_time: float = 0.0
var _head_base_y: float = 0.0
var _last_prompt: String = ""


func _ready() -> void:
	_head_base_y = head.position.y
	camera.fov = base_fov


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and look_enabled and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		rotate_y(-motion.relative.x * mouse_sensitivity)
		head.rotate_x(-motion.relative.y * mouse_sensitivity)
		head.rotation.x = clampf(head.rotation.x, deg_to_rad(-85.0), deg_to_rad(85.0))
	elif event.is_action_pressed(&"watch"):
		wristwatch.toggle()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"interact"):
		if wristwatch.can_wind():
			wristwatch.wind()
		else:
			interaction_ray.try_interact(self)
		get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= _gravity * delta

	var input_dir := Vector2.ZERO
	if movement_enabled:
		input_dir = Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")
		if Input.is_action_just_pressed(&"jump") and is_on_floor():
			velocity.y = jump_velocity

	var wish := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y))
	wish.y = 0.0
	wish = wish.normalized()
	var speed := sprint_speed if Input.is_action_pressed(&"sprint") else walk_speed
	var accel := acceleration if is_on_floor() else air_control
	var target := wish * speed
	velocity.x = move_toward(velocity.x, target.x, accel * speed * delta)
	velocity.z = move_toward(velocity.z, target.z, accel * speed * delta)
	move_and_slide()

	_update_head_bob(delta)


func _process(_delta: float) -> void:
	camera.fov = clampf(base_fov + fov_offset, 20.0, 150.0)
	camera.h_offset = shake_offset.x
	camera.v_offset = shake_offset.y
	camera.rotation.z = shake_offset.z
	var prompt := wristwatch.get_prompt()
	if prompt == "":
		prompt = interaction_ray.get_prompt()
	if prompt != _last_prompt:
		_last_prompt = prompt
		prompt_changed.emit(prompt)


func _update_head_bob(delta: float) -> void:
	var horizontal := Vector2(velocity.x, velocity.z).length()
	if is_on_floor() and horizontal > 0.2:
		_bob_time += delta * horizontal * 2.4
	else:
		_bob_time = lerpf(_bob_time, roundf(_bob_time / PI) * PI, delta * 4.0)
	head.position.y = _head_base_y + sin(_bob_time) * head_bob_amount


func teleport(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO


func set_look(yaw: float, pitch: float) -> void:
	rotation.y = yaw
	head.rotation.x = pitch


func get_look_forward() -> Vector3:
	var f := -global_transform.basis.z
	f.y = 0.0
	return f.normalized() if f.length() > 0.001 else Vector3.FORWARD


func get_eye_position() -> Vector3:
	return camera.global_position
