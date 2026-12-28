extends CharacterBody3D
## Custom arcade vehicle for mobile line practice.
## NOT rustyAC / Assetto Corsa physics. rustyAC needs AC-format car.ini data (not bundled).

@export var max_speed: float = 28.0
@export var accel: float = 18.0
@export var brake_force: float = 28.0
@export var coast_drag: float = 4.0
@export var turn_rate: float = 1.35
@export var grip: float = 10.0

var throttle_input: float = 0.0
var brake_input: float = 0.0
var steer_input: float = 0.0
var speed: float = 0.0

func _physics_process(delta: float) -> void:
	# Keyboard fallback for desktop smoke test
	var k_throttle := Input.get_action_strength("ui_up")
	var k_brake := Input.get_action_strength("ui_down")
	var k_steer := Input.get_axis("ui_left", "ui_right")
	var th := maxf(throttle_input, k_throttle)
	var br := maxf(brake_input, k_brake)
	var st := steer_input
	if absf(k_steer) > 0.01:
		st = k_steer

	if br > 0.01:
		speed = move_toward(speed, 0.0, brake_force * br * delta)
	elif th > 0.01:
		speed = move_toward(speed, max_speed, accel * th * delta)
	else:
		speed = move_toward(speed, 0.0, coast_drag * delta)

	var steer_scale := clampf(speed / maxf(max_speed * 0.35, 0.01), 0.2, 1.0)
	rotation.y -= st * turn_rate * steer_scale * delta

	var forward := -transform.basis.z
	var desired := forward * speed
	velocity.x = move_toward(velocity.x, desired.x, grip * delta * max_speed)
	velocity.z = move_toward(velocity.z, desired.z, grip * delta * max_speed)
	velocity.y = 0.0
	move_and_slide()
	# Keep on ground plane
	global_position.y = 0.35

func set_controls(steer: float, throttle: float, brake: float) -> void:
	steer_input = clampf(steer, -1.0, 1.0)
	throttle_input = clampf(throttle, 0.0, 1.0)
	brake_input = clampf(brake, 0.0, 1.0)

func get_speed_kmh() -> float:
	return absf(speed) * 3.6
