extends Node3D

@onready var car: Node3D = $Car
@onready var camera: Camera3D = $Camera3D
@onready var hud: CanvasLayer = $TouchControls
@onready var physics_note: Label = $TouchControls/Root/PhysicsNote
@onready var pick_btn: Button = $TouchControls/Root/PickDataBtn

func _ready() -> void:
	if hud.has_signal("controls_changed"):
		hud.controls_changed.connect(_on_controls)
	if pick_btn:
		pick_btn.visible = false
		pick_btn.pressed.connect(_on_pick_data)

func _on_controls(steer: float, throttle: float, brake: float) -> void:
	if car and car.has_method("set_controls"):
		car.set_controls(steer, throttle, brake)

func _on_pick_data() -> void:
	if car and car.has_method("pick_car_data"):
		car.pick_car_data()

func _process(_delta: float) -> void:
	if car and camera:
		# Chase camera behind the car (Godot forward is -Z, so +Z is behind).
		var target := car.global_position + car.global_transform.basis * Vector3(0, 8, 12)
		camera.global_position = camera.global_position.lerp(target, 0.08)
		camera.look_at(car.global_position + Vector3(0, 1, 0), Vector3.UP)
	if car and hud and hud.has_method("set_speed_kmh"):
		hud.set_speed_kmh(car.get_speed_kmh())
	if car and physics_note and car.has_method("get_hud_text"):
		physics_note.text = car.get_hud_text()
	if pick_btn and car and car.has_method("needs_car_data"):
		pick_btn.visible = car.needs_car_data()
