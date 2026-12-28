extends Node3D
## Scene glue: HUD, rebinding panel, track/car visuals, chase and first-person cameras.
## Physics stays in the RustyACCar extension (see scripts/car_controller.gd).

const ControlsPanel := preload("res://scripts/controls_panel.gd")
const EngineAudio := preload("res://scripts/engine_audio.gd")
const DrivingHud := preload("res://scripts/driving_hud.gd")
## First-person eye in the car's local frame (Godot: -Z forward, +X right): a hood camera
## just above the bonnet at the windshield base, looking over the front of the car.
@export var eye: Vector3 = Vector3(0.0, 1.00, -0.80)

@onready var car: Node3D = $Car
@onready var camera: Camera3D = $Camera3D
@onready var hud: CanvasLayer = $TouchControls
@onready var physics_note: Label = $TouchControls/Root/PhysicsNote
@onready var pick_btn: Button = $TouchControls/Root/PickDataBtn
@onready var hint_label: Label = $TouchControls/Root/HintLabel
@onready var track_node: Node3D = $Track

var _keys_btn: Button
var _menu_btn: Button
var _panel
var _audio
var _hud_draw
var _first_person: bool = false
var _car_model_visual: bool = false

func _ready() -> void:
	if hud.has_signal("controls_changed"):
		hud.controls_changed.connect(_on_controls)
	if pick_btn:
		pick_btn.visible = false
		pick_btn.pressed.connect(_on_pick_data)
	_setup_controls_ui()
	_setup_track()
	_setup_car_visual()
	# Procedural engine sound (AC's FMOD banks are not shipped).
	_audio = EngineAudio.new()
	_audio.cylinders = 6
	add_child(_audio)
	# AC-style driving HUD (rpm / gear / speed / fuel / lap time / pedal bars) over the view.
	_hud_draw = DrivingHud.new()
	var hud_root: Control = hud.get_node("Root")
	hud_root.add_child(_hud_draw)
	hud_root.move_child(_hud_draw, 0)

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
	# Back to the main menu (Esc works too).
	_menu_btn = Button.new()
	_menu_btn.text = "主菜单"
	_menu_btn.anchor_left = 1.0
	_menu_btn.anchor_right = 1.0
	_menu_btn.offset_left = -330.0
	_menu_btn.offset_right = -180.0
	_menu_btn.offset_top = 16.0
	_menu_btn.offset_bottom = 58.0
	_menu_btn.focus_mode = Control.FOCUS_NONE
	root.add_child(_menu_btn)
	_menu_btn.pressed.connect(_back_to_menu)
	_panel = ControlsPanel.new()
	_panel.visible = false
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -370.0
	_panel.offset_right = 370.0
	_panel.offset_top = -345.0
	_panel.offset_bottom = 345.0
	root.add_child(_panel)
	_panel.setup(car.controls)

func _back_to_menu() -> void:
	get_tree().change_scene_to_file("res://scenes/menu.tscn")

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		if _panel != null and _panel.visible:
			return
		_back_to_menu()

func _toggle_panel() -> void:
	_panel.visible = not _panel.visible
	if not _panel.visible:
		_panel.cancel_capture()

## Track visuals: with an AC track loaded, the real kn5 models + textures on desktop
## (coloured physics meshes on mobile / if kn5 import fails); otherwise the box oval stays.
func _setup_track() -> void:
	camera.far = 9000.0
	if not (car and car.has_method("has_track") and car.has_track()):
		return
	for child in track_node.get_children():
		child.queue_free()
	var tris := 0
	var t0 := Time.get_ticks_msec()
	if not OS.has_feature("mobile"):
		tris = int(car.build_track_kn5_visual(track_node))
	if tris > 0:
		print("track visual: kn5 %d tris in %d ms" % [tris, Time.get_ticks_msec() - t0])
	else:
		tris = int(car.build_track_visual(track_node))
		print("track visual: physics meshes %d tris in %d ms" % [tris, Time.get_ticks_msec() - t0])

## Car visuals: the car's real kn5 model on desktop; the box stand-in otherwise.
func _setup_car_visual() -> void:
	var visual: Node3D = car.get_node_or_null("Visual")
	if visual == null or OS.has_feature("mobile"):
		return
	var t0 := Time.get_ticks_msec()
	# Import into a fresh child first, so the boxes stay if the kn5 cannot be read.
	var model := Node3D.new()
	model.name = "Model"
	var tris := int(car.build_car_kn5_visual(model))
	if tris > 0:
		visual.add_child(model)
		for child in visual.get_children():
			if child != model:
				child.queue_free()
		_car_model_visual = true
		print("car visual: kn5 %d tris in %d ms" % [tris, Time.get_ticks_msec() - t0])
	else:
		model.free()

func _on_controls(steer: float, throttle: float, brake: float) -> void:
	if car and car.has_method("set_controls"):
		car.set_controls(steer, throttle, brake)

func _on_pick_data() -> void:
	if car and car.has_method("pick_car_data"):
		car.pick_car_data()

func _update_camera(delta: float) -> void:
	var xf: Transform3D = car.global_transform
	var visual: Node3D = car.get_node_or_null("Visual")
	if _first_person:
		# Cockpit view: camera at the driver's eye, fixed to the car (interpolated pose).
		camera.global_transform = Transform3D(xf.basis.orthonormalized(), xf * eye)
		camera.fov = 72.0
		if visual:
			# The box stand-in would block the view; the kn5 model shows its own cockpit.
			visual.visible = _car_model_visual
	else:
		if visual:
			visual.visible = true
		# Chase camera behind the car (Godot forward is -Z, so +Z is behind).
		var target := xf.origin + xf.basis * Vector3(0, 8, 12)
		# Frame-rate independent smoothing (same feel at 60 / 120 / 144 Hz).
		camera.global_position = camera.global_position.lerp(target, 1.0 - exp(-5.0 * delta))
		camera.look_at(xf.origin + Vector3(0, 1, 0), Vector3.UP)
		camera.fov = 60.0

func _process(delta: float) -> void:
	if car and camera:
		# Fresh interpolated car pose first, so the camera and the car model agree this frame.
		if car.has_method("update_visual"):
			car.update_visual()
		if car.has_method("consume_camera_toggle") and car.consume_camera_toggle():
			_first_person = not _first_person
		_update_camera(delta)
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
	if car and car.has_method("get_state"):
		var st: Dictionary = car.get_state()
		if not st.is_empty():
			if _audio:
				_audio.update_engine(delta, float(st.get("rpm", 900.0)), float(st.get("gas", 0.0)))
			if _hud_draw:
				_hud_draw.set_state(st)
