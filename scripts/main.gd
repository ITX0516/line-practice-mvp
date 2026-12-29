extends Node3D
## Scene glue: HUD, rebinding panel, track/car visuals, chase and first-person cameras.
## Physics stays in the RustyACCar extension (see scripts/car_controller.gd).

const ControlsPanel := preload("res://scripts/controls_panel.gd")
const EngineAudio := preload("res://scripts/engine_audio.gd")
const DrivingHud := preload("res://scripts/driving_hud.gd")
const IosControls := preload("res://scripts/ios_controls.gd")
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
var _loading_layer: CanvasLayer
var _loading_note: Label
var _loading_bar: ProgressBar
var _loading_text := ""
var _ios_ui
var _touch_ui := false

func _ready() -> void:
	if hud.has_signal("controls_changed"):
		hud.controls_changed.connect(_on_controls)
	if pick_btn:
		pick_btn.visible = false
		pick_btn.pressed.connect(_on_pick_data)
	_setup_controls_ui()
	_setup_touch_ui()
	Log.info("main scene: car=%s track_mode=%s difficulty=%d touch_ui=%s" % [str(Game.car_model), str(Game.track_mode), Game.difficulty, str(_touch_ui)])
	# Everything heavy (unpacking / loading Spa, loading the car, building the visuals) runs
	# behind this screen, yielding between stages so the text can update.
	_show_loading("准备载入…")
	await get_tree().process_frame
	await get_tree().process_frame
	var t0 := Time.get_ticks_msec()
	if car and car.has_method("load_physics"):
		await car.load_physics(_set_loading)
	Log.info("stage load_physics: %d ms" % (Time.get_ticks_msec() - t0))
	_set_loading("生成赛道画面…")
	await get_tree().process_frame
	var t1 := Time.get_ticks_msec()
	_setup_track()
	Log.info("stage track visual: %d ms" % (Time.get_ticks_msec() - t1))
	_set_loading("生成车辆画面…")
	await get_tree().process_frame
	var t2 := Time.get_ticks_msec()
	_setup_car_visual()
	Log.info("stage car visual: %d ms" % (Time.get_ticks_msec() - t2))
	# Procedural engine sound (AC's FMOD banks are not shipped).
	_audio = EngineAudio.new()
	_audio.cylinders = 6
	add_child(_audio)
	# AC-style driving HUD (rpm / gear / speed / fuel / lap time / pedal bars) over the view.
	# The touch UI (iOS port) draws its own HUD panel and timing panel instead.
	if not _touch_ui:
		_hud_draw = DrivingHud.new()
		var hud_root: Control = hud.get_node("Root")
		hud_root.add_child(_hud_draw)
		hud_root.move_child(_hud_draw, 0)
	if _ios_ui != null and car and car.controls != null:
		_ios_ui.auto_gearbox = car.controls.auto_gearbox
	await get_tree().process_frame
	_hide_loading()
	Log.info("main scene ready in %d ms" % (Time.get_ticks_msec() - t0))

func _show_loading(text: String) -> void:
	_loading_layer = CanvasLayer.new()
	_loading_layer.layer = 20
	add_child(_loading_layer)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.06, 0.08)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_loading_layer.add_child(bg)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_CENTER)
	v.offset_left = -380.0
	v.offset_right = 380.0
	v.offset_top = -70.0
	v.offset_bottom = 70.0
	_loading_layer.add_child(v)
	var title := Label.new()
	title.text = "Line Practice"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 38)
	v.add_child(title)
	_loading_note = Label.new()
	_loading_note.text = text
	_loading_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_loading_note.add_theme_font_size_override("font_size", 22)
	_loading_note.add_theme_color_override("font_color", Color(0.72, 0.77, 0.84))
	v.add_child(_loading_note)
	_loading_bar = ProgressBar.new()
	_loading_bar.custom_minimum_size = Vector2(0, 24)
	_loading_bar.min_value = 0.0
	_loading_bar.max_value = 100.0
	_loading_bar.value = 0.0
	_loading_bar.show_percentage = true
	_loading_bar.indeterminate = true
	v.add_child(_loading_bar)
	_loading_text = text

## Updates the loading screen text and (when `progress` is 0..1) the progress bar; a
## negative `progress` makes the bar indeterminate (physics load, visual build).
func _set_loading(text: String, progress: float = -1.0) -> void:
	if _loading_note != null:
		_loading_note.text = text
	if _loading_bar != null:
		if progress >= 0.0:
			_loading_bar.indeterminate = false
			_loading_bar.value = clampf(progress, 0.0, 1.0) * 100.0
		elif not _loading_bar.indeterminate:
			_loading_bar.indeterminate = true
	if text != _loading_text:
		_loading_text = text
		if not text.contains("%"):
			Log.info("loading: " + text)

func _hide_loading() -> void:
	if _loading_layer != null:
		_loading_layer.queue_free()
		_loading_layer = null
		_loading_note = null
		_loading_bar = null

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

## Touch layer ported from the rustyAC iOS port (wheel, analogue pedals, gear / handbrake /
## AUTO / CAMERA / MENU buttons, HUD + timing panels). Shown on phones / touch screens (or
## with `--touch-ui` on desktop for testing); the old arrow buttons are hidden then.
func _setup_touch_ui() -> void:
	_touch_ui = OS.has_feature("mobile") or DisplayServer.is_touchscreen_available() \
		or "--touch-ui" in OS.get_cmdline_args() or "--touch-ui" in OS.get_cmdline_user_args()
	if not _touch_ui:
		return
	var root: Control = hud.get_node("Root")
	for path in ["LeftBtn", "RightBtn", "BrakeBtn", "ThrottleBtn", "SpeedLabel", "PhysicsNote", "HintLabel"]:
		var n := root.get_node_or_null(path)
		if n != null:
			n.visible = false
	if _menu_btn != null:
		_menu_btn.visible = false
	if _keys_btn != null:
		# Top-centre on touch UI: the left holds the HUD, the right the CAMERA / MENU buttons.
		_keys_btn.anchor_left = 0.5
		_keys_btn.anchor_right = 0.5
		_keys_btn.offset_left = -60.0
		_keys_btn.offset_right = 60.0
		_keys_btn.offset_top = 16.0
		_keys_btn.offset_bottom = 56.0
		_keys_btn.text = "设置"
	_ios_ui = IosControls.new()
	root.add_child(_ios_ui)
	root.move_child(_ios_ui, 0)
	_ios_ui.camera_pressed.connect(func() -> void: _first_person = not _first_person)
	_ios_ui.menu_pressed.connect(_back_to_menu)
	_ios_ui.auto_toggled.connect(_on_auto_toggled)

func _on_auto_toggled(on: bool) -> void:
	if car and car.has_method("set_auto_gearbox"):
		car.set_auto_gearbox(on)

func _back_to_menu() -> void:
	get_tree().change_scene_to_file("res://scenes/menu.tscn")

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		if _panel != null and _panel.visible:
			return
		_back_to_menu()

func _toggle_panel() -> void:
	_panel.visible = not _panel.visible
	if _ios_ui != null:
		_ios_ui.set_enabled(not _panel.visible)
	if not _panel.visible:
		_panel.cancel_capture()
		if _ios_ui != null and car and car.controls != null:
			_ios_ui.auto_gearbox = car.controls.auto_gearbox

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
	var force_physics_visual: bool = "--physics-visual" in OS.get_cmdline_args() or "--physics-visual" in OS.get_cmdline_user_args()
	if not OS.has_feature("mobile") and not force_physics_visual:
		tris = int(car.build_track_kn5_visual(track_node))
	if tris > 0:
		print("track visual: kn5 %d tris in %d ms" % [tris, Time.get_ticks_msec() - t0])
	else:
		tris = int(car.build_track_visual(track_node))
		print("track visual: physics meshes %d tris in %d ms" % [tris, Time.get_ticks_msec() - t0])

## Car visuals: the car's real kn5 model (bundled for the Porsche, or the AC install on
## desktop); the box stand-in only when no kn5 can be read.
func _setup_car_visual() -> void:
	var visual: Node3D = car.get_node_or_null("Visual")
	if visual == null:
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
				_audio.update_engine(delta, float(st.get("rpm", 900.0)), float(st.get("gas", 0.0)),
					float(st.get("slip", 0.0)), bool(st.get("on_track", true)))
			if _hud_draw:
				_hud_draw.set_state(st)
			if _ios_ui != null:
				_ios_ui.set_state(st)
	if _ios_ui != null and car and car.has_method("set_touch_controls"):
		car.set_touch_controls(_ios_ui.steer, _ios_ui.throttle, _ios_ui.brake,
			1.0 if _ios_ui.handbrake else 0.0, _ios_ui.consume_gear_up(), _ios_ui.consume_gear_down())
