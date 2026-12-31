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
## Debug: print interior-part match results and per-frame steer/gear animation state.
@export var debug_interior: bool = false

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
## AC's native camera views (rustyAC DrivingCamera / CameraDrivableManager): the five
## drivable views in AC's F1 order, then the cockpit, and back to the first chase view.
const CAM_VIEWS := ["chase", "chase2", "bonnet", "bumper", "dash", "cockpit"]
## chase_cam.ini as shipped: (distance, height, pitch rad) behind the rear axle midpoint.
const CHASE_CAM := [[3.0, 1.4, 0.034906], [3.9, 1.9, -0.017453]]
const ACC_GX_MUL := 0.4
const ACC_GZ_MUL := -0.2
const CHASE_FILTER := 3.0
var _cam_index: int = 0
var _cam_info: Dictionary = {}
var _chase_offset := Vector3.ZERO
var _chase_snap := true
var _prev_local_vel := Vector3.ZERO
var _g_local := Vector3.ZERO
## Last pose on a valid track surface (asphalt/kerbs): RESET and the falling auto-reset put
## the car back there instead of the start grid.
var _last_safe_pos := Vector3.INF
var _last_safe_yaw := 0.0
var _safe_timer := 0.0
var _pad_was_active := false
var _car_model_visual: bool = false
## Original KN5 steering pivots and their rest transforms. Driver/shift animations
## require the original animation assets and remain separate pending work.
var _steering_parts: Array[Node3D] = []
var _steering_rest: Array[Transform3D] = []
var _loading_layer: CanvasLayer
var _loading_note: Label
var _loading_bar: ProgressBar
var _loading_text := ""
var _load_failure: String = ""
var _track_visual_source: String = ""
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
	_apply_render_quality()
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
	if not car.is_loaded():
		_show_load_failure("911 车辆物理加载失败。请打开日志查看原因。\n" + str(car.get("_load_error")))
		return
	if car.expects_track() and not car.has_track():
		_show_load_failure("Spa 赛道加载失败。请检查应用存储空间并打开日志查看原因。")
		return
	if car and car.has_method("get_camera_info"):
		_cam_info = car.get_camera_info()
		Log.info("cameras (AC native): %s" % str(_cam_info))
	_set_loading("生成赛道画面…")
	await get_tree().process_frame
	var t1 := Time.get_ticks_msec()
	await _setup_track()
	Log.info("stage track visual: %d ms" % (Time.get_ticks_msec() - t1))
	if car.expects_track() and _track_visual_source.is_empty():
		_show_load_failure("Spa 赛道模型加载失败。请打开日志查看原因。")
		return
	_set_loading("生成车辆画面…")
	await get_tree().process_frame
	var t2 := Time.get_ticks_msec()
	_setup_car_visual()
	Log.info("stage car visual: %d ms" % (Time.get_ticks_msec() - t2))
	if str(car.get("_model")) == "ks_porsche_911_gt3_r_2016" and not _car_model_visual:
		_show_load_failure("911 赛车模型加载失败。请打开日志查看原因。")
		return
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

## Keep the loading cover up on failure instead of exposing the fixture car/oval.
func _show_load_failure(message: String) -> void:
	_load_failure = message
	Log.info("PRODUCT_LOAD_FAILED: " + message)
	car.set_physics_process(false)
	_loading_note.text = "加载失败\n" + message
	_loading_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_loading_bar.visible = false
	var back: Button = Button.new()
	back.text = "返回菜单 / 查看日志"
	back.custom_minimum_size = Vector2(0, 54)
	back.pressed.connect(_back_to_menu)
	_loading_note.get_parent().add_child(back)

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
## AUTO / CAMERA / MENU buttons, HUD + timing panels). On by default everywhere so the
## desktop shows exactly what the phone shows (mouse clicks work too; keyboard and gamepad
## still drive); `--no-touch-ui` on desktop restores the old desktop HUD and arrow buttons.
func _setup_touch_ui() -> void:
	var args: PackedStringArray = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	_touch_ui = not ("--no-touch-ui" in args)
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
	_ios_ui.camera_pressed.connect(_next_camera)
	_ios_ui.menu_pressed.connect(_back_to_menu)
	_ios_ui.auto_toggled.connect(_on_auto_toggled)
	_ios_ui.reset_pressed.connect(_reset_car)

## RESET button / falling off the map: back to the last on-track pose (or the spawn slot
## when the car has never been on a valid surface).
func _reset_car() -> void:
	if car == null:
		return
	if _last_safe_pos != Vector3.INF and car.has_method("reset_to"):
		car.reset_to(_last_safe_pos, _last_safe_yaw)
		Log.info("car reset to last track pose %s yaw %.2f" % [str(_last_safe_pos), _last_safe_yaw])
	elif car.has_method("reset_car"):
		car.reset_car()
		Log.info("car reset to spawn")
	_chase_snap = true
	_prev_local_vel = Vector3.ZERO
	_g_local = Vector3.ZERO

## Gamepad buttons / sticks: hide the touch controls while the pad is in use.
func _poll_gamepad_activity() -> bool:
	var pads: PackedInt32Array = Input.get_connected_joypads()
	for dev in pads:
		for b in range(0, 32):
			if Input.is_joy_button_pressed(dev, b):
				return true
		for a in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y, JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y, JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]:
			if absf(Input.get_joy_axis(dev, a)) > 0.25:
				return true
	return false

func _on_auto_toggled(on: bool) -> void:
	if car and car.has_method("set_auto_gearbox"):
		car.set_auto_gearbox(on)

func _back_to_menu() -> void:
	if _audio != null:
		_audio.shutdown()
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
	var args: PackedStringArray = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	# 1) `--kn5-visual` on desktop: the full AC track models + textures (AC install, 1.5M tris).
	# 2) Default everywhere: the compact real track pack (track_data/spa_visual: the same AC
	#    models simplified to ~25 % triangles, 256 px textures) so desktop and phone show the
	#    real Spa (road, kerbs, barriers, trees, grass) with a small APK.
	# 3) Fallback: the coloured physics meshes (what the car drives on).
	var kn5_visual: bool = ("--kn5-visual" in args) and not OS.has_feature("mobile")
	if kn5_visual:
		tris = int(car.build_track_kn5_visual(track_node))
		if tris > 0:
			_track_visual_source = "kn5"
	if tris <= 0 and car.has_method("build_track_pack_visual"):
		var pack_map := {"lite": "spa_visual", "perf": "spa_visual_perf", "full": "spa_visual_full"}
		var pack_name: String = pack_map.get(Game.track_quality, "spa_visual")
		tris = int(await car.build_track_pack_visual(track_node, pack_name))
		if tris <= 0 and pack_name != "spa_visual":
			Log.info("track visual: %s pack not found, falling back to lite" % pack_name)
			tris = int(await car.build_track_pack_visual(track_node, "spa_visual"))
		if tris > 0:
			_track_visual_source = "pack:" + pack_name
			print("track visual: pack %s %d tris in %d ms" % [pack_name, tris, Time.get_ticks_msec() - t0])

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
		# AC's model placement against the physics body (car.ini GRAPHICS_OFFSET /
		# GRAPHICS_PITCH_ROTATION): the AC cameras (bonnet, dash, driver eyes) are defined in
		# this model frame, so the model has to sit exactly where AC puts it.
		if not _cam_info.is_empty():
			model.transform = Transform3D(
				Basis(Vector3.RIGHT, float(_cam_info.get("model_pitch", 0.0))),
				_cam_info.get("model_offset", Vector3.ZERO))
		visual.add_child(model)
		for child in visual.get_children():
			if child != model:
				child.queue_free()
		_car_model_visual = true
		print("car visual: kn5 %d tris in %d ms" % [tris, Time.get_ticks_msec() - t0])
		_find_interior_parts(model)
	else:
		model.free()

## Importer metadata identifies authored pivots, including dummy parents (STEER_HR/LR).
func _find_interior_parts(model: Node3D) -> void:
	_steering_parts.clear()
	_steering_rest.clear()
	for child: Node in model.get_children():
		if child is Node3D and str(child.get_meta("ac_part", "")) == "steering":
			_steering_parts.append(child)
			_steering_rest.append(child.transform)
	if debug_interior:
		print("interior: %d authored steering pivots" % _steering_parts.size())

## rustyAC render/car.rs rotates the original pivot around AC +Z using the actual
## physics steering-wheel angle. AC +Z becomes Godot -Z in the converted local frame.
func _update_interior(st: Dictionary) -> void:
	var angle: float = float(st.get("steer_angle_rad", 0.0))
	var rotation: Transform3D = Transform3D(Basis(Vector3.FORWARD, angle), Vector3.ZERO)
	for i: int in _steering_parts.size():
		_steering_parts[i].transform = _steering_rest[i] * rotation

func _on_controls(steer: float, throttle: float, brake: float) -> void:
	if car and car.has_method("set_controls"):
		car.set_controls(steer, throttle, brake)

func _on_pick_data() -> void:
	if car and car.has_method("pick_car_data"):
		car.pick_car_data()

## CAMERA button / C key / pad Y: cycles AC's own camera views like the game's F1 key
## (rustyAC DrivingCamera::f1): chase -> chase2 -> bonnet -> bumper -> dash -> cockpit.
func _next_camera() -> void:
	_cam_index = (_cam_index + 1) % CAM_VIEWS.size()
	_chase_snap = true

func _update_gforces(delta: float, st: Dictionary) -> void:
	if st.is_empty() or delta <= 0.0001:
		return
	var vel: Vector3 = st.get("velocity", Vector3.ZERO)
	var b: Basis = car.global_transform.basis.orthonormalized()
	var lv: Vector3 = b.inverse() * vel
	var acc: Vector3 = (lv - _prev_local_vel) / delta
	_prev_local_vel = lv
	_g_local = _g_local.lerp(acc / 9.81, clampf(delta * 8.0, 0.0, 1.0))

## Port of rustyAC's DrivingCamera (crates/rustyac-game/src/render/scene.rs): the camera
## positions, fields of view and the chase camera's g-force lag come from the car's own AC
## data (car.ini / dash_cam.ini, read by the bridge) and AC's chase_cam.ini constants.
func _update_camera(delta: float) -> void:
	var xf: Transform3D = car.global_transform
	var b: Basis = xf.basis.orthonormalized()
	var visual: Node3D = car.get_node_or_null("Visual")
	var view: String = CAM_VIEWS[_cam_index]
	var first_person: bool = view == "bonnet" or view == "bumper" or view == "dash" or view == "cockpit"
	if visual:
		# The box stand-in would block a first-person view; the kn5 model shows its own
		# bonnet / cockpit.
		visual.visible = _car_model_visual if first_person else true
	if _cam_info.is_empty():
		# No car camera data: plain chase fallback.
		camera.global_position = xf.origin + b * Vector3(0, 6.0, 9.5)
		camera.look_at(xf.origin + Vector3(0, 0.9, 0), Vector3.UP)
		camera.fov = 60.0
		return
	var fov := 60.0
	match view:
		"chase", "chase2":
			var i := 0 if view == "chase" else 1
			var dist: float = CHASE_CAM[i][0]
			var height: float = CHASE_CAM[i][1]
			var pitch: float = CHASE_CAM[i][2]
			var kmh: float = car.get_speed_kmh() if car.has_method("get_speed_kmh") else 0.0
			var k: float = clampf(kmh * 0.1, 0.0, 1.0)
			# AC body axes: x left, z forward. _g_local is Godot local (x right, -z forward).
			var gx: float = clampf(-_g_local.x * ACC_GX_MUL, -0.5, 0.5)
			var gz: float = clampf(-_g_local.z * ACC_GZ_MUL, -0.5, 0.5)
			var target := Vector3(-gx * k, height, dist - gz * k)
			var rear: Vector3 = _cam_info.get("rear_axle", Vector3.ZERO)
			if _chase_snap or kmh < 2.0 or (_chase_offset - target).length() > 2.0:
				_chase_offset = target
				_chase_snap = false
			else:
				_chase_offset = _chase_offset.lerp(target, clampf(delta * CHASE_FILTER, 0.0, 1.0))
			var eye_local: Vector3 = rear + _chase_offset
			# A point 4 m ahead of the rear axle.
			var look_local: Vector3 = rear + Vector3(0.0, 0.0, -4.0)
			camera.global_position = xf * eye_local
			camera.look_at(xf * look_local, Vector3.UP)
			camera.rotate_object_local(Vector3.RIGHT, -pitch)
			fov = 60.0
		"bonnet", "bumper":
			var key := "bonnet" if view == "bonnet" else "bumper"
			var pos: Vector3 = _cam_info.get(key, Vector3.ZERO)
			var pitch2: float = float(_cam_info.get(key + "_pitch", 0.0))
			camera.global_transform = Transform3D(b * Basis(Vector3.RIGHT, -pitch2), xf * pos)
			fov = 60.0
		"dash":
			camera.global_transform = Transform3D(b, xf * _cam_info.get("dash", Vector3.ZERO))
			fov = float(_cam_info.get("onboard_fov", 54.0))
		"cockpit":
			var eye_pitch: float = float(_cam_info.get("eye_pitch", 0.0))
			camera.global_transform = Transform3D(b * Basis(Vector3.RIGHT, -eye_pitch), xf * _cam_info.get("eye", Vector3.ZERO))
			fov = float(_cam_info.get("onboard_fov", 54.0))
	camera.fov = fov

func _process(delta: float) -> void:
	var st: Dictionary = {}
	if car and car.has_method("get_state"):
		st = car.get_state()
	if car and camera:
		# Fresh interpolated car pose first, so the camera and the car model agree this frame.
		if car.has_method("update_visual"):
			car.update_visual()
		# Remember the last pose on a valid track surface (asphalt/kerbs): the RESET button
		# puts the car back there. Nothing resets automatically: leaving the track is the
		# player's call (the ground never drops the car into the void, see SafeTrackGround).
		if not st.is_empty() and car.has_method("is_loaded") and car.is_loaded():
			var pos: Vector3 = car.global_position
			var vel: Vector3 = st.get("velocity", Vector3.ZERO)
			var upright: bool = car.global_transform.basis.y.y > 0.5
			_safe_timer += delta
			if _safe_timer > 0.2:
				_safe_timer = 0.0
				if bool(st.get("on_track", false)) and upright and absf(vel.y) < 2.0:
					var fwd: Vector3 = -car.global_transform.basis.z
					_last_safe_pos = pos
					_last_safe_yaw = atan2(-fwd.x, -fwd.z)
		_update_gforces(delta, st)
		if car.has_method("consume_camera_toggle") and car.consume_camera_toggle():
			_next_camera()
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
	if not st.is_empty():
		_update_interior(st)
		if _audio:
			_audio.update_engine(delta, float(st.get("rpm", 900.0)), float(st.get("gas", 0.0)),
				float(st.get("slip", 0.0)), bool(st.get("on_track", true)))
		if _hud_draw:
			_hud_draw.set_state(st)
		if _ios_ui != null:
			_ios_ui.set_state(st)
	if _ios_ui != null:
		var pad_active: bool = _poll_gamepad_activity()
		if pad_active and not _pad_was_active:
			_ios_ui.set_pad_active(true)
		_pad_was_active = pad_active
	if _ios_ui != null and car and car.has_method("set_touch_controls"):
		car.set_touch_controls(_ios_ui.steer, _ios_ui.throttle, _ios_ui.brake,
			1.0 if _ios_ui.handbrake else 0.0, _ios_ui.consume_gear_up(), _ios_ui.consume_gear_down())

## Apply the render quality preset ("low"/"med"/"high") to the environment and shadows.
## low: shadows disabled, no bloom/glow. med: shadows to 140 m, bloom on (scene defaults).
## high: shadows to 240 m, stronger glow.
func _apply_render_quality() -> void:
	var env_node := get_node_or_null("WorldEnvironment")
	if env_node == null:
		return
	var env := env_node.environment as Environment
	if env == null:
		return
	var q := Game.render_quality
	match q:
		"low":
			env.glow_enabled = false
			env.fog_enabled = false
		"med":
			env.glow_enabled = true
			env.fog_enabled = true
		"high":
			env.glow_enabled = true
			env.fog_enabled = true
			env.glow_intensity = 0.45
			env.glow_bloom = 0.10
	var sun := get_node_or_null("Sun") as DirectionalLight3D
	if sun != null:
		match q:
			"low":
				sun.shadow_enabled = false
			"med":
				sun.shadow_enabled = true
				sun.directional_shadow_max_distance = 140.0
				sun.directional_shadow_split_1 = 0.15
				sun.directional_shadow_split_2 = 0.35
			"high":
				sun.shadow_enabled = true
				sun.directional_shadow_max_distance = 240.0
				sun.directional_shadow_split_1 = 0.12
				sun.directional_shadow_split_2 = 0.30
