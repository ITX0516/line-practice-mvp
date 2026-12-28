extends Node3D

const ControlsPanel := preload("res://scripts/controls_panel.gd")

@onready var car: Node3D = $Car
@onready var camera: Camera3D = $Camera3D
@onready var hud: CanvasLayer = $TouchControls
@onready var physics_note: Label = $TouchControls/Root/PhysicsNote
@onready var pick_btn: Button = $TouchControls/Root/PickDataBtn
@onready var hint_label: Label = $TouchControls/Root/HintLabel
@onready var track_node: Node3D = $Track

var _keys_btn: Button
var _panel

func _ready() -> void:
	if hud.has_signal("controls_changed"):
		hud.controls_changed.connect(_on_controls)
	if pick_btn:
		pick_btn.visible = false
		pick_btn.pressed.connect(_on_pick_data)
	_setup_controls_ui()
	_setup_track()

## "键位设置" button (top right) and the rebinding panel it toggles.
func _setup_controls_ui() -> void:
	var root: Control = hud.get_node("Root")
	_keys_btn = Button.new()
	_keys_btn.text = "键位设置"
	_keys_btn.anchor_left = 1.0
	_keys_btn.anchor_right = 1.0
	_keys_btn.offset_left = -170.0
	_keys_btn.offset_right = -20.0
	_keys_btn.offset_top = 16.0
	_keys_btn.offset_bottom = 58.0
	_keys_btn.focus_mode = Control.FOCUS_NONE
	root.add_child(_keys_btn)
	_keys_btn.pressed.connect(_toggle_panel)
	_panel = ControlsPanel.new()
	_panel.visible = false
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -370.0
	_panel.offset_right = 370.0
	_panel.offset_top = -290.0
	_panel.offset_bottom = 290.0
	root.add_child(_panel)
	_panel.setup(car.controls)

func _toggle_panel() -> void:
	_panel.visible = not _panel.visible
	if not _panel.visible:
		_panel.cancel_capture()

## With a real AC track loaded, replace the procedural box oval with the track's own meshes.
func _setup_track() -> void:
	camera.far = 9000.0
	if car and car.has_method("has_track") and car.has_track():
		for child in track_node.get_children():
			child.queue_free()
		var tris: int = car.build_track_visual(track_node)
		print("track visual: ", tris, " tris, ", track_node.get_child_count(), " surfaces")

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
	if hint_label and car and car.has_method("get_hint_text"):
		var hint: String = car.get_hint_text()
		if hint_label.text != hint:
			hint_label.text = hint
